# 루트 전용 변수. 공통 변수는 common_variables.tf (중복 선언 금지), 모듈 입력은 <모듈명>_*

# 기본 provider 리전. 주 사이트는 서울(ap-northeast-2)
# - tfvars 로 덮어쓸 수 있지만, backend.tf 의 state 리전과 CI(OIDC) 리전도 서울이므로 바꾸지 않는 것을 권장
variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "ap-northeast-2"
}

variable "vpc_enable_nat" {
  description = "false면 NAT만 삭제하고 EIP(공인 IP)는 유지. 다시 true면 같은 공인·사설 IP로 NAT 생성. 끄기 전에 EKS 노드부터 내려야 함"
  type        = bool
  default     = true
}

variable "vpc_enable_mgmt_ec2" {
  description = "관리 EC2 인스턴스 생성 여부 (SG·IAM 역할은 항상 만듦)"
  type        = bool
  default     = true
}

variable "vpc_mgmt_instance_type" {
  description = "관리 EC2 인스턴스 타입"
  type        = string
  default     = "t3.micro"
}

variable "vpc_mgmt_root_volume_size_gb" {
  description = "관리 EC2 루트 gp3 크기 (GiB)"
  type        = number
  default     = 30
}

variable "vpc_mgmt_extra_managed_policy_arns" {
  description = "관리 EC2 역할 추가 정책 (예: [\"arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPowerUser\"])"
  type        = list(string)
  default     = []
}

variable "vpc_mgmt_install_k8s_tools" {
  description = "관리 EC2 최초 부팅 때 scripts/setup-mgmt-ec2.sh 실행 (kubectl·helm·k9s·kustomize·kubeconform·mysql client)"
  type        = bool
  default     = true
}

variable "vpc_dns_fault_injection_enabled" {
  description = "DR 리허설 장애 주입: true면 RDS 주소 이름 조회를 NXDOMAIN 으로 막음 (DNS Firewall 을 VPC에 연결). 평소·리허설 종료 후 false"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# 2-Phase 스위치 (Makefile PHASE=1|2 가 -var=enable_cluster_resources 로 덮어씀)
#   false(Phase 1): module.eks·module.pod_identity 를 만들지 않음 (iam 역할만 생성)
#   true (Phase 2): EKS 클러스터 + ng-system + 애드온 → Pod Identity
# -----------------------------------------------------------------------------
variable "enable_cluster_resources" {
  description = "true 면 EKS 클러스터·Pod Identity 생성 (Phase 2). 첫 적용은 apply -target=module.eks 권장"
  type        = bool
  default     = false
}

variable "eks_allow_cluster_destroy" {
  description = "true 일 때만 클러스터가 있는 상태에서 enable_cluster_resources=false(EKS·Pod Identity 삭제)를 허용 (guards.tf phase_down_guard)"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# modules/aws/eks · modules/aws/pod-identity (eks_ 접두사)
#   노드·NAT 내리고 올리기
#     내릴 때: ⓪ kubectl delete nodepool --all (Karpenter 노드 정리)
#              ① eks_ng_system_enabled=false → apply (노드 0대)
#              ② vpc_enable_nat=false        → apply, -target 금지 (노드가 남아 있으면 guards.tf 가 plan 을 막음)
#     올릴 때: 둘 다 true → apply 한 번 (NAT·경로 생성 후 노드가 올라옴)
# -----------------------------------------------------------------------------
variable "eks_ng_system_enabled" {
  description = "false면 ng-system 노드 0대. NAT가 꺼져 있으면 true로 할 수 없음"
  type        = bool
  default     = true

  validation {
    # Phase 1(enable_cluster_resources=false)에는 노드 그룹이 없으므로 검사하지 않음
    condition     = !var.enable_cluster_resources || !var.eks_ng_system_enabled || var.vpc_enable_nat
    error_message = "NAT가 꺼진 상태(vpc_enable_nat=false)에서는 노드를 켤 수 없습니다. 인터넷 경로 없이 노드가 뜨면 조인에 실패합니다. vpc_enable_nat=true 도 같이 지정하세요."
  }
}

variable "eks_cluster_version" {
  description = "EKS 버전. 올릴 때는 PR로 이 값만 한 단계씩"
  type        = string
  default     = "1.35"
}

variable "eks_endpoint_public_access" {
  description = "EKS API 퍼블릭 엔드포인트. 기본 false(Private Only). 최초 구축 때만 임시로 true + eks_public_access_cidrs"
  type        = bool
  default     = false
}

variable "eks_public_access_cidrs" {
  description = "eks_endpoint_public_access = true 일 때 허용할 공인 IP CIDR (예: [\"1.2.3.4/32\"])"
  type        = list(string)
  default     = []
}

variable "eks_application_log_retention_days" {
  description = "앱 로그 그룹(Fluent Bit) 보관 일수 (14~30)"
  type        = number
  default     = 30
}

variable "eks_deletion_protection" {
  description = "클러스터 삭제 방지 (운영 true, 테스트 중에만 false)"
  type        = bool
  default     = true
}

variable "eks_addon_versions" {
  description = "애드온 버전 고정. 키: vpc-cni, kube-proxy, eks-pod-identity-agent, coredns, metrics-server, aws-ebs-csi-driver"
  type        = map(string)
  default     = {}
}

variable "eks_admin_principal_arns" {
  description = "추가 클러스터 관리자 IAM 사용자·역할 ARN 목록. 관리 EC2 역할은 자동 포함 (중복은 distinct 로 제거)"
  type        = list(string)
  default     = []
}

variable "eks_viewer_principal_arns" {
  description = "클러스터 읽기 전용 IAM 사용자·역할 ARN 목록 (AmazonEKSAdminViewPolicy, 변경 불가). 관리자 목록과 겹치면 관리자 권한만 적용"
  type        = list(string)
  default     = []
}

variable "eks_ng_system_release_version" {
  description = <<-EOT
    ng-system AMI 릴리스 버전 고정. 확인:
    aws ssm get-parameter --name /aws/service/eks/optimized-ami/1.35/amazon-linux-2023/x86_64/standard/recommended/release_version --query Parameter.Value --output text
    null이면 생성 시점 최신 (운영 전에는 고정)
  EOT
  type        = string
  default     = null
}

variable "eks_ng_system_instance_types" {
  type    = list(string)
  default = ["m6i.large"]
}

variable "eks_ng_system_disk_size" {
  description = "GiB"
  type        = number
  default     = 30
}

variable "eks_ng_system_min_size" {
  description = "최소 노드 수. eks_ng_system_enabled=false 면 자동으로 0"
  type        = number
  default     = 2
}

variable "eks_ng_system_max_size" {
  type    = number
  default = 3
}

variable "eks_ng_system_desired_size" {
  description = "노드 대수 (Terraform이 관리. CLI로 바꿔도 다음 apply 때 이 값으로 돌아감)"
  type        = number
  default     = 2
}

variable "eks_ng_system_taint" {
  description = "node-role=system:NoSchedule. Karpenter NodePool이 동작하기 전에는 false"
  type        = bool
  default     = true
}

variable "eks_karpenter_namespace" {
  description = "Karpenter Helm 설치 네임스페이스 (gitops platform/aws/karpenter와 같게)"
  type        = string
  default     = "kube-system"
}

variable "eks_karpenter_service_account" {
  type    = string
  default = "karpenter"
}

variable "eks_lbc_namespace" {
  type    = string
  default = "kube-system"
}

variable "eks_lbc_service_account" {
  type    = string
  default = "aws-load-balancer-controller"
}

variable "eks_eso_namespace" {
  type    = string
  default = "external-secrets"
}

variable "eks_eso_service_account" {
  type    = string
  default = "external-secrets"
}

variable "eks_db_backup_namespace" {
  type    = string
  default = "vetcore-prod"
}

variable "eks_db_backup_service_account" {
  type    = string
  default = "vetcore-db-backup"
}

variable "eks_monitoring_namespace" {
  type    = string
  default = "monitoring"
}

variable "eks_monitoring_service_account" {
  type    = string
  default = "kube-prometheus-stack-grafana"
}

variable "eks_fluent_bit_namespace" {
  type    = string
  default = "monitoring"
}

variable "eks_fluent_bit_service_account" {
  type    = string
  default = "aws-for-fluent-bit"
}

variable "eks_eso_secret_prefixes" {
  description = "ESO가 읽을 Secrets Manager 이름 패턴. dev 쓰면 vetcore/dev/* 추가"
  type        = list(string)
  default     = ["vetcore/prod/*"]
}

# -----------------------------------------------------------------------------
# modules/aws/traffic — S3 버킷 및 수명주기(Lifecycle)
# -----------------------------------------------------------------------------
variable "traffic_bucket_suffix" {
  description = "S3 버킷 전역 고유 접미사 (modules/naming bucket_suffix 와 동일)"
  type        = string
  default     = "kdt5aws2"
}

variable "traffic_log_retention_days" {
  description = "서울 통합 로그 버킷 Prefix별 보관 일수 (4회차 멘토링 사고 추적 기준)"
  type        = map(number)
  default = {
    cloudtrail = 365
    alb        = 180
    vpc-flow   = 180
    cloudfront = 180
  }
}

variable "traffic_waf_log_retention_days" {
  description = "us-east-1 CloudFront WAF 로그 버킷 보관 일수"
  type        = number
  default     = 180
}

variable "traffic_notice_noncurrent_retention_days" {
  description = "us-east-1 503 정적 공지 페이지 버킷 이전 버전 보관 일수"
  type        = number
  default     = 30
}

variable "traffic_abort_incomplete_multipart_days" {
  description = "미완료 멀티파트 업로드 자동 정리 일수"
  type        = number
  default     = 7
}

variable "traffic_enable_waf_bucket" {
  description = "us-east-1 CloudFront WAF 전용 S3 버킷(aws-waf-logs-*) 생성 여부"
  type        = bool
  default     = true
}

variable "traffic_enable_notice_bucket" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 생성 여부"
  type        = bool
  default     = true
}

# Route 53 헬스체크·DR failover 레코드 (modules/aws/traffic dns.tf)
# - 모두 기본값이 있어 기존 tfvars 를 고치지 않아도 plan 이 통과함 (기본값 = 지금 상태, 변경 없음)
variable "traffic_create_alarm_health_check" {
  description = "알람용 헬스체크(health-aws/dr-health) 생성. ⑤ CloudWatch 알람 대상"
  type        = bool
  default     = false
}

variable "traffic_alarm_health_check_enabled" {
  description = "알람용 헬스체크 켜기·끄기 (#77). 밤 teardown 때 false → 거짓 알림 방지. 켤 때는 노드·파드 Ready, health-aws/dr-health 200 확인 뒤 별도 apply"
  type        = bool
  default     = true

  validation {
    # 노드를 끈 채 알람을 켜 두면 매번 거짓 알림 → plan 에서 막음 (헬스체크를 안 만드는 환경은 검사 안 함)
    condition     = !var.traffic_alarm_health_check_enabled || !var.traffic_create_alarm_health_check || var.eks_ng_system_enabled
    error_message = "노드가 꺼진 상태(eks_ng_system_enabled=false)에서는 알람용 헬스체크를 켤 수 없습니다. teardown 때는 traffic_alarm_health_check_enabled=false 도 같이 지정하세요."
  }
}

variable "traffic_enable_failover_dns" {
  description = "apex failover·www → apex·dr. 레코드 + 전환용 헬스체크. true 면 edge 의 apex·www Alias 를 끔 (켤 때 apply 2회, edge README)"
  type        = bool
  default     = false
}

variable "traffic_gcp_lb_ip" {
  description = "GCP 외부 HTTPS LB 고정 IP (gcp-prod 출력 traffic_lb_ip_address)"
  type        = string
  default     = null
}

variable "traffic_gcp_cert_dns_auth_records" {
  description = "GCP Certificate Manager DNS 인증 CNAME (gcp-prod 출력 traffic_cert_dns_auth_records 그대로)"
  type = map(object({
    name = string
    type = string
    data = string
  }))
  default = {}
}

# 전환 스위치: tfvars 에 넣지 않고 apply 때 -var 로만 (modules/aws/traffic README "DR 전환")
variable "traffic_dr_failover_active" {
  description = "true 면 apex → GCP 전환. traffic_dr_failover_confirm 과 함께 -var 로만 사용"
  type        = bool
  default     = false
}

variable "traffic_dr_failover_confirm" {
  description = "전환 확인 문구 (\"SWITCH-TO-GCP\")"
  type        = string
  default     = ""
}

# -----------------------------------------------------------------------------
# modules/aws/edge — ACM·ALB SG·CloudFront (edge_ 접두사)
# -----------------------------------------------------------------------------
variable "edge_domain_name" {
  description = "Route 53 호스팅 영역 도메인 (콘솔로 만든 영역을 조회만 함)"
  type        = string
  default     = "bespin-core.cloud"
}

variable "edge_create_cloudfront" {
  description = "CloudFront 2단계 스위치. gitops Ingress 로 내부 ALB(pri-web-alb)가 생긴 뒤 true"
  type        = bool
  default     = false
}

# -----------------------------------------------------------------------------
# modules/aws/registry — ECR·CI push 역할 (registry_ 접두사)
# - 모두 기본값이 있어 기존 tfvars(S3 tfvars/aws-prod/terraform.tfvars)를 고치지 않아도 plan 이 통과함
# -----------------------------------------------------------------------------

# null 이면 모듈이 https://token.actions.githubusercontent.com 공급자를 계정에서 조회
variable "registry_github_oidc_provider_arn" {
  description = "GitHub Actions OIDC 공급자 ARN (null 이면 URL 로 조회)"
  type        = string
  default     = null
}

# 아래 3개 조합(repo:<org>/<repo>:ref:refs/heads/<branch>)만 ECR push 역할을 맡을 수 있음
variable "registry_github_org" {
  description = "ECR push 를 허용할 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

variable "registry_app_repo_name" {
  description = "이미지를 빌드·push 하는 GitHub 앱 레포 이름"
  type        = string
  default     = "app"
}

variable "registry_allowed_branch" {
  description = "ECR push 를 허용할 브랜치 이름"
  type        = string
  default     = "main"
}

# 수명주기 정책 값 (자세한 이유는 modules/aws/registry/variables.tf)
variable "registry_keep_tagged_images" {
  description = "레포별로 보관할 태그 이미지 최대 개수"
  type        = number
  default     = 20
}

variable "registry_untagged_expire_days" {
  description = "태그 없는 이미지를 지우기까지의 일수"
  type        = number
  default     = 7
}

variable "edge_ops_allowed_cidrs" {
  description = "운영 ALB 443 허용 CIDR (VPN 클라이언트 대역 등, 키는 규칙 이름). 관리 EC2 SG 는 자동 허용"
  type        = map(string)
  default     = {}
}

variable "edge_create_ops_dns" {
  description = "운영 ALB(pri-cmn-alb-ops)가 LBC 로 생성된 뒤 true → PHZ *.ops 와일드카드 레코드"
  type        = bool
  default     = false
}

variable "edge_enable_waf" {
  description = "CloudFront WAF(us-east-1) 생성 여부. 로그는 traffic 의 aws-waf-logs-* 버킷"
  type        = bool
  default     = true
}

variable "edge_waf_mode" {
  description = "WAF 모드. count: 집계·로그만 (오탐 확인), block: 차단. 로그로 오탐을 확인한 뒤 block 으로 전환"
  type        = string
  default     = "count"
}

variable "edge_waf_rate_limit_mode" {
  description = "WAF 요청 수 제한 동작. count: 집계·로그만, block: 429 대기 페이지로 차단 (관리형 규칙 edge_waf_mode 와 따로)"
  type        = string
  default     = "count"
}

variable "edge_waf_rate_limit_window_sec" {
  description = "WAF 요청 수를 세는 구간(초). 60·120·300·600"
  type        = number
  default     = 60
}

variable "edge_waf_rate_limit_per_ip" {
  description = "WAF IP 하나당 구간 요청 수 한도. 기본 300 (modules/aws/edge/variables.tf 설명 참고)"
  type        = number
  default     = 300
}

variable "edge_waf_rate_limit_total" {
  description = "WAF 전체(모든 IP 합계) 구간 요청 수 한도. 기본 72000(60초) = 1,200 RPS (k6 18차 실측, modules/aws/edge/variables.tf 설명 참고)"
  type        = number
  default     = 72000
}

variable "edge_waf_login_rate_limit" {
  description = "WAF POST /login 을 IP 하나가 구간 안에 보낼 수 있는 횟수. 기본 20 (modules/aws/edge/variables.tf 설명 참고)"
  type        = number
  default     = 20
}

variable "edge_waf_login_rate_limit_window_sec" {
  description = "WAF 로그인 시도 수를 세는 구간(초). 60·120·300·600"
  type        = number
  default     = 300
}

variable "edge_waf_exempt_cidrs" {
  description = "WAF 예외(모든 규칙 건너뜀) 출발지 IPv4 CIDR = 부하 테스트 k6 출발지. 공개 레포라 커밋하지 않고 -var·tfvars 로만 넘김"
  type        = list(string)
  default     = []
  sensitive   = true
}

# -----------------------------------------------------------------------------
# modules/aws/vpn — GCP HA VPN 연결 (값 전달 순서는 modules/aws/vpn/README.md)
# -----------------------------------------------------------------------------

variable "vpn_amazon_side_asn" {
  description = "VGW BGP ASN. envs/gcp-prod vpn_aws_asn 과 같은 값"
  type        = number
  default     = 64512
}

variable "vpn_gcp_router_asn" {
  description = "GCP Cloud Router ASN. envs/gcp-prod vpn_gcp_router_asn 과 같은 값"
  type        = number
  default     = 65010
}

variable "vpn_connection_count" {
  description = "VPN 연결 수. 1 = 터널 2개(12/8 팀 결정), 2 = 터널 4개. envs/gcp-prod 의 vpn_aws_tunnels 개수(연결 수 × 2)와 맞춤"
  type        = number
  default     = 1
}

variable "vpn_gcp_interface_ips" {
  description = "envs/gcp-prod 출력 vpn_ha_vpn_interface_ips (버킷 tfvars). 비우면 VGW 만 생성"
  type        = list(string)
  default     = []
}

variable "vpn_inside_cidrs" {
  description = "터널 내부 BGP /30 4개 [a1, a2, b1, b2] (연결 1개면 앞 2개 a1·a2 만 사용). GCP 쪽은 AWS 출력(tunnels_for_gcp)으로 받음"
  type        = list(string)
  default     = ["169.254.10.0/30", "169.254.10.4/30", "169.254.11.0/30", "169.254.11.4/30"]
}

variable "vpn_preshared_keys" {
  description = "터널별 PSK, 터널 수만큼 (연결 1개면 [a1, a2]). 버킷 tfvars 로만 전달 (커밋 금지). envs/gcp-prod vpn_shared_secrets 와 같은 값"
  type        = list(string)
  default     = []
  sensitive   = true
}

variable "vpn_gcp_psa_cidr" {
  description = "GCP PSA 대역 (envs/gcp-prod 출력 vpc_psa_cidr). RDS SG 3306 허용 출발지. null 이면 규칙 없음"
  type        = string
  default     = null
}

# -----------------------------------------------------------------------------
# 알림 SNS 주제 (DR 알림 2단계)
# - SNS 주제·Amazon Q Developer in chat applications(Slack) 연결은 콘솔에서 이미 만든 것을 씀 (Terraform 이 만들지 않음)
# - 모두 기본값 null: 버킷 tfvars 에 값이 없어도 CI 읽기 전용 plan 이 깨지지 않고, 알림만 꺼진 상태가 됨
# - 실제 ARN(계정 ID 포함)은 버킷 tfvars 에만 넣고 레포에는 커밋하지 않음
# -----------------------------------------------------------------------------
variable "alerts_warning_sns_topic_arn" {
  description = "서울(ap-northeast-2) Warning SNS 주제 ARN. RDS·Valkey 알람 4종씩의 알림 대상. null 이면 알람만 만들고 알림은 보내지 않음"
  type        = string
  default     = null

  validation {
    condition     = var.alerts_warning_sns_topic_arn == null || can(regex("^arn:aws:sns:ap-northeast-2:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alerts_warning_sns_topic_arn))
    error_message = "alerts_warning_sns_topic_arn 은 ap-northeast-2 의 표준 SNS 주제 ARN 이어야 합니다."
  }
}

variable "alerts_critical_sns_topic_arn" {
  description = "서울(ap-northeast-2) Critical SNS 주제 ARN. alerts_health_sns_topic_arn 이 null 일 때 AWS Health(EC2·ELB·RDS·EKS) 규칙과 시연용 규칙의 대상. 둘 다 null 이면 규칙을 만들지 않음. 값이 있으면 이 주제의 정책을 Terraform 이 관리함 (aws-health-alerts.tf)"
  type        = string
  default     = null

  validation {
    condition     = var.alerts_critical_sns_topic_arn == null || can(regex("^arn:aws:sns:ap-northeast-2:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alerts_critical_sns_topic_arn))
    error_message = "alerts_critical_sns_topic_arn 은 ap-northeast-2 의 표준 SNS 주제 ARN 이어야 합니다."
  }
}

variable "alerts_us_east_1_critical_sns_topic_arn" {
  description = "us-east-1 Critical SNS 주제 ARN. Route 53 HealthCheckStatus 알람의 대상이고, alerts_us_east_1_health_sns_topic_arn 이 null 이면 AWS Health(ROUTE53·CLOUDFRONT) 규칙의 대상도 됨. victoria_metrics_probe 에 쓰는 기존 us-east-1 주제를 그대로 써도 됨. null 이면 알람은 알림 없이 두고, 두 변수 모두 null 이면 규칙은 만들지 않음. 값이 있으면 이 주제의 정책을 Terraform 이 관리함"
  type        = string
  default     = null

  validation {
    condition     = var.alerts_us_east_1_critical_sns_topic_arn == null || can(regex("^arn:aws:sns:us-east-1:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alerts_us_east_1_critical_sns_topic_arn))
    error_message = "alerts_us_east_1_critical_sns_topic_arn 은 us-east-1 의 표준 SNS 주제 ARN 이어야 합니다."
  }
}

variable "alerts_health_sns_topic_arn" {
  description = "서울(ap-northeast-2) AWS Health 전용 SNS 주제 ARN. AWS Health(EC2·ELB·RDS·EKS) 규칙과 시연용 규칙의 대상. AWS Health(CSP 장애)를 우리 서비스 알림과 다른 Slack 채널로 나누기 위함. null 이면 alerts_critical_sns_topic_arn 으로 보냄. 값이 있으면 이 주제의 정책을 Terraform 이 관리함 (aws-health-alerts.tf)"
  type        = string
  default     = null

  validation {
    condition     = var.alerts_health_sns_topic_arn == null || can(regex("^arn:aws:sns:ap-northeast-2:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alerts_health_sns_topic_arn))
    error_message = "alerts_health_sns_topic_arn 은 ap-northeast-2 의 표준 SNS 주제 ARN 이어야 합니다."
  }

  # 같은 주제를 넣으면 정책 리소스 2개가 한 주제를 관리하게 되고, 나중에 null 로 되돌릴 때 Critical 의 EventBridge 허용까지 지워짐
  validation {
    condition     = var.alerts_health_sns_topic_arn == null || var.alerts_health_sns_topic_arn != var.alerts_critical_sns_topic_arn
    error_message = "alerts_health_sns_topic_arn 에는 alerts_critical_sns_topic_arn 과 다른 주제를 넣어야 합니다."
  }
}

variable "alerts_us_east_1_health_sns_topic_arn" {
  description = "us-east-1 AWS Health 전용 SNS 주제 ARN. AWS Health(ROUTE53·CLOUDFRONT) 규칙의 대상 (Route 53 HealthCheckStatus 알람은 Critical 에 그대로 남음). AWS Health(CSP 장애)를 우리 서비스 알림과 다른 Slack 채널로 나누기 위함. null 이면 alerts_us_east_1_critical_sns_topic_arn 으로 보냄. 값이 있으면 이 주제의 정책을 Terraform 이 관리함 (aws-health-alerts.tf)"
  type        = string
  default     = null

  validation {
    condition     = var.alerts_us_east_1_health_sns_topic_arn == null || can(regex("^arn:aws:sns:us-east-1:[0-9]{12}:[A-Za-z0-9_-]{1,256}$", var.alerts_us_east_1_health_sns_topic_arn))
    error_message = "alerts_us_east_1_health_sns_topic_arn 은 us-east-1 의 표준 SNS 주제 ARN 이어야 합니다."
  }

  # 같은 주제를 넣으면 정책 리소스 2개가 한 주제를 관리하게 되고, 나중에 null 로 되돌릴 때 Critical 의 EventBridge 허용까지 지워짐
  validation {
    condition     = var.alerts_us_east_1_health_sns_topic_arn == null || var.alerts_us_east_1_health_sns_topic_arn != var.alerts_us_east_1_critical_sns_topic_arn
    error_message = "alerts_us_east_1_health_sns_topic_arn 에는 alerts_us_east_1_critical_sns_topic_arn 과 다른 주제를 넣어야 합니다."
  }
}

# -----------------------------------------------------------------------------
# Amazon Athena 운영 로그 분석 (athena-ops.tf)
# - 둘 다 안전한 기본값이 있어 버킷 tfvars 를 수정하지 않아도 plan/apply 통과
# -----------------------------------------------------------------------------
variable "athena_bytes_scanned_cutoff_bytes" {
  description = "Athena 운영 Workgroup 쿼리당 최대 스캔 상한(바이트). 기본 1GB(1073741824)로 SELECT * 실수 과금 방지"
  type        = number
  default     = 1073741824

  validation {
    condition     = var.athena_bytes_scanned_cutoff_bytes >= 10485760
    error_message = "athena_bytes_scanned_cutoff_bytes 는 AWS Athena 최소 허용치인 10MB(10485760) 이상이어야 합니다."
  }
}

variable "athena_results_force_destroy" {
  description = "Athena 쿼리 결과 전용 S3 버킷 및 Workgroup 강제 삭제 허용 여부 (운영 기본 false, PoC 정리 시에만 true)"
  type        = bool
  default     = false
}

variable "vpc_enable_flow_logs" {
  description = "VPC Flow Logs 를 서울 통합 로그 버킷(vpc-flow/)으로 수집할지 여부"
  type        = bool
  default     = true
}

variable "vpc_flow_log_traffic_type" {
  description = "Flow Logs 수집 대상: REJECT(거부만, 기본·비용 최소) · ACCEPT · ALL"
  type        = string
  default     = "REJECT"

  validation {
    condition     = contains(["REJECT", "ACCEPT", "ALL"], var.vpc_flow_log_traffic_type)
    error_message = "vpc_flow_log_traffic_type 은 REJECT, ACCEPT, ALL 중 하나여야 합니다."
  }
}
