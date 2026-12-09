# =============================================================================
# modules/naming — 이름·태그 계산 (리소스 생성 없음)
# - 무엇: 팀 네이밍 규칙 문서의 이름 패턴과 필수 태그를 한곳에서 계산해 출력
# - 왜: 각 모듈이 이름 문자열을 직접 조합하면 규칙 위반·오타가 생기므로 단일 소스로 관리
# - 이름 패턴: <project>-<cloud>-<env>-<zone>-<tier>-<resource>[-suffix]
#     zone: pub(퍼블릭) / pri(프라이빗) / sec(보안·데이터)
#     tier: web / app / db / cmn(공통)
# - 새 리소스를 추가할 때: names 맵에 키를 추가하고 모듈에서 module.naming.names.<키> 로 참조
# =============================================================================
locals {
  # 공통 접두사: 예) vetcore-aws-prod
  prefix = "${var.project}-${var.cloud}-${var.env}"

  # S3·GCS 버킷 이름은 전 세계에서 하나여야 해서 팀 접미사를 붙임 (규칙 2.3, 계정 ID 금지)
  bucket_suffix = "kdt5aws2"

  # 필수 태그 11개 중 provider 기본값 9개 (tier·lifecycle 은 리소스별)
  # GCP default_labels 용. AWS provider default_tags 는 tflint 가 값을 읽을 수 있도록
  # 루트 providers.tf 에서 var.* 로 직접 적음 (module 출력은 tflint 가 평가하지 못함)
  common_meta = {
    project     = lower(var.project)
    env         = lower(var.env)
    cloud       = lower(var.cloud)
    dr_role     = lower(var.dr_role)
    team        = lower(var.team)
    owner       = lower(var.owner)
    cost_center = lower(var.cost_center)
    managed_by  = lower(var.managed_by)
    part        = lower(var.part)
  }

  # 허용되는 tier 값 목록 (이 4개 외 tier 는 tier_tags 에서 키가 없어 plan 시 오류로 드러남)
  tiers = toset(["web", "app", "db", "cmn"])

  # tier 별 리소스 태그: { db = { tier = "db", lifecycle = "permanent" }, ... }
  # 주의: module 출력이라 tflint aws_resource_missing_tags 가 검사하지 못함.
  #   Child Module 은 tier·lifecycle 을 var.tier·var.lifecycle_tag 로 직접 붙이는 것을 권장
  # provider 기본 태그로는 리소스마다 다른 tier 를 줄 수 없어 리소스 tags 에서 따로 병합
  tier_tags = {
    for t in local.tiers : t => {
      tier      = t
      lifecycle = lower(var.lifecycle_tag)
    }
  }

  # Standard resource names (naming-convention & 2nd mentoring 17-root spec)
  # 표준 리소스 이름 맵. 접두사(local.prefix) 대신 var.project 로 시작하는 항목은
  # 서비스 이름 길이 제한(GCP SA 6~30자 등)이나 경로형 이름(ECR·Secrets Manager) 규칙 때문에 축약한 것
  names = {
    # AWS Common / Network (VPC·서브넷·NAT·VPN·관리용 EC2·tfstate·CI 역할)
    vpc                = "${local.prefix}-pri-cmn-vpc"
    igw                = "${local.prefix}-pub-cmn-igw"
    public_subnet_base = "${local.prefix}-pub-cmn-sub"
    app_subnet_base    = "${local.prefix}-pri-app-sub"
    db_subnet_base     = "${local.prefix}-sec-db-sub"
    public_rt          = "${local.prefix}-pub-cmn-rt"
    private_rt         = "${local.prefix}-pri-cmn-rt"
    # [인수인계] 네이밍 규칙 수정본 3.1: NAT 는 AZ별(2a/2c) 이중화, 이름 끝에 AZ 접미사(2a/2c) 사용
    natgw_a   = "${local.prefix}-pub-cmn-nat-2a"
    natgw_c   = "${local.prefix}-pub-cmn-nat-2c"
    nat_eip_a = "${local.prefix}-pub-cmn-eip-nat-2a"
    nat_eip_c = "${local.prefix}-pub-cmn-eip-nat-2c"
    # [인수인계] 네이밍 규칙 수정본 3.1: DB 서브넷 전용 라우팅 테이블 (NAT 경로 없이 격리)
    db_rt             = "${local.prefix}-sec-db-rt"
    vgw               = "${local.prefix}-pri-cmn-vgw"
    vpn_gcp           = "${local.prefix}-pri-cmn-vpn-gcp"
    cgw_gcp_base      = "${local.prefix}-pri-cmn-cgw-gcp"
    ec2_mgmt          = "${local.prefix}-pri-cmn-ec2-mgmt"
    ec2_mgmt_sg       = "${local.prefix}-pri-cmn-sg-mgmt"
    ec2_mgmt_role     = "${local.prefix}-sec-cmn-iam-mgmt"
    dnsfw_rds         = "${local.prefix}-pri-cmn-dnsfw-rds"
    tfstate_s3        = "${var.project}-aws-${var.env}-sec-cmn-s3-tfstate-${local.bucket_suffix}"
    tfstate_kms_alias = "alias/${var.project}-aws-${var.env}-sec-cmn-kms-tfstate"
    ci_plan_role      = "${local.prefix}-sec-cmn-iam-ci-plan"
    ci_push_role      = "${local.prefix}-sec-cmn-iam-ci-push"
    ecr_was           = "${var.project}/was"
    ecr_web           = "${var.project}/web"

    # AWS IAM & EKS Pod Identity (EKS is created manually; IAM/Pod Identity managed by Terraform)
    # EKS 클러스터·노드 역할과 컨트롤러(LBC·Karpenter·ESO 등)별 Pod Identity 역할 이름
    eks_cluster             = "${local.prefix}-pri-app-eks"
    eks_cluster_role        = "${local.prefix}-sec-app-iam-eks-cluster"
    eks_node_role           = "${local.prefix}-sec-app-iam-eks-node"
    karpenter_node_role     = "${local.prefix}-sec-app-iam-karpenter-node"
    karpenter_sqs           = "${local.prefix}-sec-app-sqs-karpenter"
    pod_identity_lbc        = "${local.prefix}-sec-app-iam-lbc"
    pod_identity_karpenter  = "${local.prefix}-sec-app-iam-karpenter"
    pod_identity_db_backup  = "${local.prefix}-sec-app-iam-dbbackup"
    pod_identity_eso        = "${local.prefix}-sec-app-iam-eso"
    pod_identity_monitoring = "${local.prefix}-sec-app-iam-monitoring"
    pod_identity_fluent_bit = "${local.prefix}-sec-app-iam-fluentbit"

    # AWS DB & Cache (RDS·ElastiCache·Secrets Manager 경로형 이름)
    rds_mysql                = "${local.prefix}-sec-db-rds-primary"
    rds_sng                  = "${local.prefix}-sec-db-rds-sng"
    rds_pg                   = "${local.prefix}-sec-db-rds-pg"
    rds_sg                   = "${local.prefix}-sec-db-sg-rds"
    rds_kms_alias            = "alias/${local.prefix}-sec-db-kms-rds"
    rds_dump_role            = "${local.prefix}-sec-db-iam-dump"
    redis_session            = "${local.prefix}-sec-app-redis-session"
    redis_sng                = "${local.prefix}-sec-app-redis-sng"
    redis_sg                 = "${local.prefix}-sec-app-sg-redis"
    aws_secret_db_app        = "${var.project}/${var.env}/db/app"
    aws_secret_db_repl       = "${var.project}/${var.env}/db/repl"
    aws_secret_mail          = "${var.project}/${var.env}/mail"
    aws_secret_redis         = "${var.project}/${var.env}/redis"
    aws_secret_monitoring_rw = "${var.project}/${var.env}/monitoring/remote-write"

    # AWS Edge / Web (ALB·ACM·WAF·CloudFront·Route 53 헬스체크)
    # 11/28 결정(Q22): 프라이빗 서브넷 안 리소스는 pri → 내부 ALB·ALB SG·VPC origin 은 pri
    # 내부 ALB 는 LBC 가 만들고(gitops Ingress load-balancer-name), Terraform 은 data 조회만 함
    alb            = "${local.prefix}-pri-web-alb"
    alb_sg         = "${local.prefix}-pri-web-sg-alb"
    acm_alb        = "${local.prefix}-pub-web-acm-alb"
    acm_cf         = "${local.prefix}-pub-web-acm-cf"
    r53_hc_primary = "${local.prefix}-pub-web-r53-hc-primary"
    waf_web_acl    = "${local.prefix}-pub-web-waf"
    cloudfront     = "${local.prefix}-pub-web-cf"
    cf_vpc_origin  = "${local.prefix}-pri-web-cf-vpco"

    # AWS Observability (CloudWatch Alarms & SNS — managed infra only; Grafana+VM handles Pod/APM)
    sns_alert          = "${local.prefix}-sec-cmn-sns-alert"
    cw_r53hc           = "${local.prefix}-sec-cmn-cw-r53hc"
    cw_alb_5xx         = "${local.prefix}-sec-web-cw-alb-5xx"
    cw_rds_cpu         = "${local.prefix}-sec-db-cw-rds-cpu"
    cw_rds_storage     = "${local.prefix}-sec-db-cw-rds-storage"
    cw_rds_connections = "${local.prefix}-sec-db-cw-rds-conn"
    cw_vpn_tunnel_base = "${local.prefix}-sec-cmn-cw-vpn"

    # AWS CloudTrail (modules/aws/traffic)
    cloudtrail = "${local.prefix}-sec-cmn-trail"

    # GCP Common / Network / VPN (DR 대기 사이트 네트워크·HA VPN)
    tfstate_gcs         = "${var.project}-gcp-${var.env}-sec-cmn-gcs-tfstate-${local.bucket_suffix}"
    gcp_app_subnet      = "${local.prefix}-pri-app-sub-asne3"
    gcp_mgmt_subnet     = "${local.prefix}-pri-cmn-sub-asne3"
    gcp_psa             = "${local.prefix}-sec-db-psa"
    gcp_nat_router      = "${local.prefix}-pri-cmn-router-nat"
    gcp_nat             = "${local.prefix}-pri-cmn-nat-asne3"
    gcp_fw_iap_ssh      = "${local.prefix}-pri-cmn-fw-allow-iap"
    gcp_fw_allow_hc     = "${local.prefix}-pri-cmn-fw-allow-hc"
    gcp_vm_mgmt         = "${local.prefix}-pri-cmn-vm-mgmt"
    gcp_havpn           = "${local.prefix}-pri-cmn-havpn"
    gcp_vpn_router      = "${local.prefix}-pri-cmn-router-vpn"
    gcp_peer_aws        = "${local.prefix}-pri-cmn-peer-aws"
    gcp_vpn_tunnel_base = "${local.prefix}-pri-cmn-vpn-aws"
    gcp_ar_repo         = "${local.prefix}-pri-cmn-ar"

    # GCP DB & Secrets (Cloud SQL 대기 DB·DMS 복제·덤프 버킷)
    gcp_sql_mysql                 = "${local.prefix}-sec-db-sql-standby"
    gcp_dms_src_rds               = "${local.prefix}-sec-db-dms-src-rds"
    gcp_dms_dst_sql               = "${local.prefix}-sec-db-dms-dst-sql"
    gcp_dms_job                   = "${local.prefix}-sec-db-dms-job"
    gcp_dump_bucket               = "${local.prefix}-sec-db-gcs-dump-${local.bucket_suffix}"
    gcp_secret_db_app             = "${var.project}-${var.env}-db-app"
    gcp_secret_mail               = "${var.project}-${var.env}-mail"
    gcp_secret_monitoring_grafana = "${var.project}-${var.env}-monitoring-grafana"

    # GCP Web / Edge & Cloud Monitoring (외부 LB·공지 페이지·인증서·업타임 알림)
    gcp_lb_ip           = "${local.prefix}-pub-web-lb-ip"
    gcp_lb_url_map      = "${local.prefix}-pub-web-lb"
    gcp_lb_http_proxy   = "${local.prefix}-pub-web-lb-http"
    gcp_lb_https_proxy  = "${local.prefix}-pub-web-lb-https"
    gcp_lb_fr80         = "${local.prefix}-pub-web-lb-fr80"
    gcp_lb_fr443        = "${local.prefix}-pub-web-lb-fr443"
    gcp_notice_bucket   = "${local.prefix}-pub-web-gcs-notice-${local.bucket_suffix}"
    gcp_notice_backend  = "${local.prefix}-pub-web-lb-bb-notice"
    gcp_lb_bs_app       = "${local.prefix}-pub-web-lb-bs-app"
    gcp_lb_hc_app       = "${local.prefix}-pub-web-lb-hc-app"
    gcp_armor_policy    = "${local.prefix}-pub-web-armor"
    gcp_cert            = "${local.prefix}-pub-web-cert"
    gcp_cert_map        = "${local.prefix}-pub-web-cert-map"
    gcp_cert_dnsauth    = "${local.prefix}-pub-web-cert-dnsauth"
    gcp_uptime_dr       = "${local.prefix}-pub-web-uptime-dr"
    gcp_alert_uptime_dr = "${local.prefix}-sec-web-alert-uptime-dr"
    gcp_alert_dms_lag   = "${local.prefix}-sec-db-alert-dms-lag"
    gcp_alert_vpn       = "${local.prefix}-sec-cmn-alert-vpn"

    # GCP Service Accounts & WIF (shortened per 6~30 / 32 char limit)
    # SA ID 6~30자, WIF 풀·프로바이더 ID 32자 제한 때문에 zone·tier 토큰을 생략한 축약형
    gcp_sa_gke_node = "${var.project}-${var.env}-gke-node"
    gcp_sa_eso      = "${var.project}-${var.env}-eso"
    gcp_sa_grafana  = "${var.project}-${var.env}-grafana"
    gcp_sa_ci_push  = "${var.project}-${var.env}-ci-push"
    gcp_sa_ci_plan  = "${var.project}-${var.env}-ci-plan"
    gcp_wif_pool    = "${var.project}-${var.env}-wif-pool"
    gcp_wif_github  = "${var.project}-${var.env}-wif-github"
  }
}
