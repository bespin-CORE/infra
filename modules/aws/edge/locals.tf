# =============================================================================
# modules/aws/edge/locals.tf — 이름(naming), 공통 태그 11개, 인증서 도메인, DNS 검증 레코드
# =============================================================================

# [네이밍 모듈] 이름의 단일 소스 (modules/aws/vpc·traffic 과 같은 방식: 모듈 안에서 직접 호출)
module "naming" {
  source = "../../naming"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

locals {
  # 이름은 전부 modules/naming 키 (gitops Ingress 의 load-balancer-name·security-groups 와 같은 값)
  names = {
    alb           = module.naming.names.alb           # pri-web-alb (LBC 가 만듦, 여기서는 조회만)
    alb_sg        = module.naming.names.alb_sg        # pri-web-sg-alb
    acm_alb       = module.naming.names.acm_alb       # pub-web-acm-alb (서울)
    acm_cf        = module.naming.names.acm_cf        # pub-web-acm-cf (us-east-1)
    cloudfront    = module.naming.names.cloudfront    # pub-web-cf
    cf_vpc_origin = module.naming.names.cf_vpc_origin # pri-web-cf-vpco
    waf_web_acl   = module.naming.names.waf_web_acl   # pub-web-waf (us-east-1, CLOUDFRONT)
  }

  # 11개 공통 태그 (tflint aws_resource_missing_tags 검사를 위해 var.* 로 직접 조합)
  tags = {
    project     = var.project
    env         = var.env
    cloud       = var.cloud
    dr_role     = var.dr_role
    team        = var.team
    owner       = var.owner
    cost_center = var.cost_center
    managed_by  = var.managed_by
    tier        = var.tier
    lifecycle   = var.lifecycle_tag
    part        = var.part
  }

  cf_sans  = [for p in var.cf_san_prefixes : "${p}.${var.domain_name}"]
  alb_sans = [for p in var.alb_san_prefixes : "${p}.${var.domain_name}"]

  # 검증 레코드를 만들 도메인 전체 (두 인증서 합집합). 변수만으로 계산해서 plan 때 for_each 키가 정해짐
  validation_domains = toset(distinct(concat([var.domain_name], local.cf_sans, local.alb_sans)))

  # 도메인 → 검증 CNAME. 같은 계정·같은 도메인이면 두 리전 인증서의 CNAME 이 같으므로 첫 번째 것만 씀
  validation_options = {
    for domain, opts in {
      for o in concat(
        tolist(aws_acm_certificate.cf.domain_validation_options),
        tolist(aws_acm_certificate.alb.domain_validation_options),
      ) : o.domain_name => o...
    } : domain => opts[0]
  }

  # 503 공지 페이지 (modules/aws/traffic 의 notice 버킷, us-east-1). 버킷이 없으면 공지 연결 생략
  has_notice           = var.notice_bucket_name != null
  notice_bucket_domain = local.has_notice ? "${var.notice_bucket_name}.s3.us-east-1.amazonaws.com" : null
  notice_object_key    = "notice/index.html"
  notice_busy_key      = "notice/busy.html" # 429 대기 페이지 (WAF 요청 수 제한 차단 때 불러옴)
  # 5xx 코드 → 공지 페이지 캐시 시간(초). 순간 오류(500·502·503)는 1초 → 뒤쪽이 회복되면 바로 정상 응답.
  # 타임아웃(504)은 10초 → 진짜 장애 때 요청마다 오리진 대기(읽기 최대 30초)를 되풀이하지 않음 (결정 Q46)
  notice_error_ttl = { "500" = 1, "502" = 1, "503" = 1, "504" = 10 }

  # CloudFront origin ID (배포 안에서만 쓰는 이름)
  cf_origin_alb    = "vetcore-web-alb"
  cf_origin_notice = "vetcore-notice-s3"

  # /resources/* 캐시 정책 이름. naming 모듈에 cache policy 항목이 없어 prefix + 접미사로 조합
  cf_static_cache_policy = "${module.naming.prefix}-pub-web-cp-static"

  # 운영 도구 내부 진입 (ops.tf). naming tier 에 ops 가 없어 cmn + 접미사 -ops 로 조합
  ops_domain   = "${var.ops_subdomain}.${var.domain_name}" # ops.bespin-core.cloud
  ops_wildcard = "*.${local.ops_domain}"                   # *.ops.bespin-core.cloud
  ops_names = {
    alb_ops    = "${module.naming.prefix}-pri-cmn-alb-ops"    # LBC load-balancer-name (ALB 이름 32자 제한, 딱 32자)
    alb_ops_sg = "${module.naming.prefix}-pri-cmn-sg-alb-ops" # gitops 운영 Ingress security-groups
    acm_ops    = "${module.naming.prefix}-pub-cmn-acm-ops"
  }
  ops_tags = merge(local.tags, { tier = "cmn" })

  # *.ops 인증서 검증 CNAME (도메인 → 검증 옵션)
  ops_validation_options = {
    for o in aws_acm_certificate.ops.domain_validation_options : o.domain_name => o
  }

  # CloudFront 를 가리키는 Alias 레코드 (apex + cf_san_prefixes)
  # - create_apex_www_alias = false 면 apex·www 는 빼고 만듦 (aws/traffic 의 failover 레코드가 맡음)
  # - CloudFront 대체 도메인(cf_aliases)에서는 빼지 않음: failover Primary 가 여전히 이 배포를 가리킴
  cf_aliases          = concat([var.domain_name], local.cf_sans)
  cf_alias_skip_names = var.create_apex_www_alias ? [] : [var.domain_name, "www.${var.domain_name}"]
  cf_alias_records = merge([
    for name in local.cf_aliases : {
      "${name}_A"    = { name = name, type = "A" }
      "${name}_AAAA" = { name = name, type = "AAAA" }
    } if !contains(local.cf_alias_skip_names, name)
  ]...)
}
