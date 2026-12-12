# =============================================================================
# modules/gcp/traffic/main.tf — GCP 외부 HTTPS LB · 공지 버킷 · Certificate Manager
# - Phase 1 (enable_app_backend = false): 전역 IP, 공지 버킷, DNS 인증/인증서, LB(기본=공지)
#   → 이 단계에서 lb_ip_address 와 cert_dns_auth_records 를 ① 파트(Route 53)에 전달 가능
# - Phase 2 (enable_app_backend = true): GKE vetcore-web NEG + 헬스체크 + 백엔드 서비스 연결
# - DR 전환 완료 시 serve_app = true 로 변경하면 기본 경로가 공지 → WEB NEG 로 전환됨
# =============================================================================

# -----------------------------------------------------------------------------
# 1. 전역 고정 IP (Route 53 Secondary 레코드 대상)
# -----------------------------------------------------------------------------

resource "google_compute_global_address" "lb" {
  project = var.gcp_project_id
  name    = local.n.gcp_lb_ip
  labels  = local.labels
}

# -----------------------------------------------------------------------------
# 2. 정적 공지 페이지 (GCS 버킷 + Backend Bucket)
# -----------------------------------------------------------------------------

resource "google_storage_bucket" "notice" {
  project                     = var.gcp_project_id
  name                        = local.n.gcp_notice_bucket
  location                    = var.notice_bucket_location
  uniform_bucket_level_access = true
  public_access_prevention    = "inherited"
  force_destroy               = var.notice_force_destroy
  labels                      = local.labels

  website {
    main_page_suffix = "index.html"
    not_found_page   = "index.html"
  }
}

resource "google_storage_bucket_iam_member" "notice_public" {
  bucket = google_storage_bucket.notice.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}

resource "google_storage_bucket_object" "notice_index" {
  bucket        = google_storage_bucket.notice.name
  name          = "index.html"
  source        = "${path.module}/notice/index.html"
  content_type  = "text/html; charset=utf-8"
  cache_control = var.notice_cache_control
}

# 429 대기 페이지 (공지와 같은 디자인). Cloud Armor 요청 수 제한에 걸리면 URL map 오류 응답 정책이 이 파일을 보여 줌
resource "google_storage_bucket_object" "notice_busy" {
  bucket        = google_storage_bucket.notice.name
  name          = "busy.html"
  source        = "${path.module}/notice/busy.html"
  content_type  = "text/html; charset=utf-8"
  cache_control = var.notice_cache_control
}

resource "google_compute_backend_bucket" "notice" {
  project     = var.gcp_project_id
  name        = local.n.gcp_notice_backend
  bucket_name = google_storage_bucket.notice.name
  enable_cdn  = var.enable_notice_cdn
}

# -----------------------------------------------------------------------------
# 3. Certificate Manager (DNS 인증 + Google-managed SSL 인증서 + Certificate Map)
# -----------------------------------------------------------------------------

resource "google_certificate_manager_dns_authorization" "this" {
  for_each = local.cert_domain_map

  project = var.gcp_project_id
  name    = local.cert_dnsauth_names[each.key]
  domain  = each.value
  labels  = local.labels

  lifecycle {
    # project(최대 16자)와 san_prefixes 길이 조합에 따라 이름이 길어질 수 있어 plan 단계에서 차단
    precondition {
      condition     = length(local.cert_dnsauth_names[each.key]) <= local.cert_name_max_length
      error_message = "DNS 인증 이름 ${local.cert_dnsauth_names[each.key]} 이 ${local.cert_name_max_length}자를 넘습니다. san_prefixes 접두사를 줄이세요."
    }
  }
}

resource "google_certificate_manager_certificate" "this" {
  project = var.gcp_project_id
  name    = local.n.gcp_cert
  labels  = local.labels

  managed {
    domains            = local.cert_domains
    dns_authorizations = [for auth in google_certificate_manager_dns_authorization.this : auth.id]
  }
}

resource "google_certificate_manager_certificate_map" "this" {
  project = var.gcp_project_id
  name    = local.n.gcp_cert_map
  labels  = local.labels
}

resource "google_certificate_manager_certificate_map_entry" "this" {
  for_each = local.cert_domain_map

  project      = var.gcp_project_id
  name         = local.cert_map_entry_names[each.key]
  map          = google_certificate_manager_certificate_map.this.name
  certificates = [google_certificate_manager_certificate.this.id]
  hostname     = each.value
  labels       = local.labels

  lifecycle {
    precondition {
      condition     = length(local.cert_map_entry_names[each.key]) <= local.cert_name_max_length
      error_message = "Certificate Map Entry 이름 ${local.cert_map_entry_names[each.key]} 이 ${local.cert_name_max_length}자를 넘습니다. san_prefixes 접두사를 줄이세요."
    }
  }
}

# -----------------------------------------------------------------------------
# 4. GKE WEB 독립형 NEG 백엔드 (Phase 2: GKE + vetcore-web 배포 후 활성화)
# -----------------------------------------------------------------------------

data "google_compute_network_endpoint_group" "web" {
  count = var.enable_app_backend ? 1 : 0

  project = var.gcp_project_id
  name    = var.web_neg_name
  zone    = var.web_neg_zone
}

resource "google_compute_health_check" "app" {
  count = var.enable_app_backend ? 1 : 0

  project             = var.gcp_project_id
  name                = local.n.gcp_lb_hc_app
  check_interval_sec  = 10
  timeout_sec         = 5
  healthy_threshold   = 2
  unhealthy_threshold = 3

  http_health_check {
    port         = var.app_port
    request_path = var.health_check_path
  }
}

resource "google_compute_backend_service" "app" {
  count = var.enable_app_backend ? 1 : 0

  project                 = var.gcp_project_id
  name                    = local.n.gcp_lb_bs_app
  protocol                = "HTTP"
  load_balancing_scheme   = "EXTERNAL_MANAGED"
  timeout_sec             = 30
  session_affinity        = "GENERATED_COOKIE"
  affinity_cookie_ttl_sec = var.session_affinity_ttl_sec
  health_checks           = [google_compute_health_check.app[0].id]
  # enable_armor = true 면 armor.tf 정책, false 면 외부에서 받은 정책(없으면 미연결)
  security_policy = var.enable_armor ? google_compute_security_policy.armor[0].self_link : var.cloud_armor_policy_self_link

  backend {
    group                 = data.google_compute_network_endpoint_group.web[0].self_link
    balancing_mode        = "RATE"
    max_rate_per_endpoint = var.max_rate_per_endpoint
  }

  # LB 요청 로그 (Cloud Armor preview 결과 = jsonPayload.previewSecurityPolicy 도 여기에 남음)
  log_config {
    enable      = true
    sample_rate = 1.0
  }

  lifecycle {
    precondition {
      condition     = !(var.enable_armor && var.cloud_armor_policy_self_link != null)
      error_message = "enable_armor = true 와 cloud_armor_policy_self_link 는 같이 쓸 수 없습니다 (정책은 하나만 연결)."
    }
  }
}

# -----------------------------------------------------------------------------
# 5. HTTPS / HTTP(리다이렉트) 프록시 및 전달 규칙
# -----------------------------------------------------------------------------

resource "google_compute_url_map" "https" {
  project = var.gcp_project_id
  name    = local.n.gcp_lb_url_map

  default_service = (var.enable_app_backend && var.serve_app) ? google_compute_backend_service.app[0].id : google_compute_backend_bucket.notice.id

  # DR 런북 스모크 테스트용: apex·www 는 공지 페이지로 두고 dr.<domain> 만 GKE WEB 백엔드로 보냄
  # - 전환(serve_app = true) 전에 GKE 쪽을 먼저 확인하기 위한 경로 (인증서 SAN 에 dr 포함 필요)
  dynamic "host_rule" {
    for_each = var.enable_app_backend ? [1] : []
    content {
      hosts        = ["dr.${var.domain_name}"]
      path_matcher = "dr-app"
    }
  }

  dynamic "path_matcher" {
    for_each = var.enable_app_backend ? [1] : []
    content {
      name            = "dr-app"
      default_service = google_compute_backend_service.app[0].id
    }
  }

  # 앱이 5xx(과부하·장애)를 내면 그 요청만 공지 페이지로 바꿔 보여 줌 (응답 코드는 503)
  # - URL map 단위 정책 → path_matcher(dr-app)는 따로 정하지 않았으므로 dr.<domain> 에도 그대로 적용
  # - 백엔드 서비스가 붙어 있을 때만 의미 있음 (공지 버킷만 있는 Phase 1 은 생략) → enable_app_backend 일 때만
  # - 4xx·429 는 바꾸지 않음 (앱이 이미 안내 화면을 줌). 세션 쿠키·파드 세션도 건드리지 않음
  # - 응답 코드가 503 으로 같아 Uptime Check·/dr-health 판정(200/5xx)은 그대로. 원래 코드(500 등)는 LB 로그에서 확인
  # - 전역 외부 애플리케이션 LB(EXTERNAL_MANAGED) 전용 기능
  dynamic "default_custom_error_response_policy" {
    for_each = var.enable_app_backend ? [1] : []
    content {
      error_service = google_compute_backend_bucket.notice.id

      error_response_rule {
        match_response_codes   = ["5xx"]
        path                   = "/${google_storage_bucket_object.notice_index.name}"
        override_response_code = 503
      }

      # 429 (Cloud Armor 요청 수 제한 초과) → 대기 페이지. 응답 코드는 429 그대로
      #   앱이 내는 429(예약 동시 처리 초과)도 코드가 같아 이 페이지로 바뀜 (안내 내용은 같은 뜻)
      error_response_rule {
        match_response_codes   = ["429"]
        path                   = "/${google_storage_bucket_object.notice_busy.name}"
        override_response_code = 429
      }
    }
  }

  lifecycle {
    precondition {
      condition     = !var.serve_app || var.enable_app_backend
      error_message = "serve_app = true 는 enable_app_backend = true (Phase 2) 일 때만 사용할 수 있습니다."
    }

    # dr.<domain> host_rule 이 생기는데 인증서에 dr 이 없으면 스모크 테스트가 TLS 오류로 실패
    precondition {
      condition     = !var.enable_app_backend || contains(var.san_prefixes, "dr")
      error_message = "enable_app_backend = true 면 dr.<domain> 경로가 생기므로 san_prefixes 에 \"dr\" 이 있어야 합니다."
    }
  }
}

resource "google_compute_target_https_proxy" "this" {
  project         = var.gcp_project_id
  name            = local.n.gcp_lb_https_proxy
  url_map         = google_compute_url_map.https.id
  certificate_map = "//certificatemanager.googleapis.com/${google_certificate_manager_certificate_map.this.id}"
}

resource "google_compute_global_forwarding_rule" "https" {
  project               = var.gcp_project_id
  name                  = local.n.gcp_lb_fr443
  ip_address            = google_compute_global_address.lb.address
  port_range            = "443"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  target                = google_compute_target_https_proxy.this.id
  labels                = local.labels
}

resource "google_compute_url_map" "http_redirect" {
  project = var.gcp_project_id
  name    = "${local.n.gcp_lb_url_map}-http-redirect"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

resource "google_compute_target_http_proxy" "this" {
  project = var.gcp_project_id
  name    = local.n.gcp_lb_http_proxy
  url_map = google_compute_url_map.http_redirect.id
}

resource "google_compute_global_forwarding_rule" "http" {
  project               = var.gcp_project_id
  name                  = local.n.gcp_lb_fr80
  ip_address            = google_compute_global_address.lb.address
  port_range            = "80"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  target                = google_compute_target_http_proxy.this.id
  labels                = local.labels
}
