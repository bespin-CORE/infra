# =============================================================================
# modules/aws/eks/variables.tf — 입력 변수
# 다른 모듈에서 받는 값(역할 ARN, 서브넷, SG) + 클러스터·ng-system 설정
# 공통 변수 11개는 common_variables.tf
# =============================================================================

# -----------------------------------------------------------------------------
# 다른 모듈에서 받는 값
# -----------------------------------------------------------------------------
variable "cluster_role_arn" {
  description = "module.iam.eks_cluster_role_arn"
  type        = string
}

variable "node_role_arn" {
  description = "module.iam.eks_node_role_arn"
  type        = string
}

variable "karpenter_node_role_arn" {
  description = "module.iam.karpenter_node_role_arn (EC2_LINUX 액세스 항목)"
  type        = string
}

variable "subnet_ids" {
  description = "프라이빗 앱 서브넷 2a, 2c (module.vpc.private_app_subnet_ids)"
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "Multi-AZ를 위해 프라이빗 앱 서브넷이 2개 이상 필요합니다."
  }
}

variable "mgmt_sg_id" {
  description = "관리 EC2 보안 그룹 (클러스터 API 443 허용 대상)"
  type        = string
}

variable "mgmt_iam_role_arn" {
  description = "관리 EC2 IAM 역할. 클러스터 관리자 액세스 항목에 자동으로 들어감 (키: mgmt_ec2)"
  type        = string
}

variable "admin_principal_arns" {
  description = "추가 클러스터 관리자 IAM 사용자·역할 ARN 목록. 관리 EC2 역할은 자동 포함 (중복은 distinct 로 제거)"
  type        = list(string)
  default     = []
}

variable "viewer_principal_arns" {
  description = "클러스터 읽기 전용 IAM 사용자·역할 ARN 목록 (AmazonEKSAdminViewPolicy). 관리자 목록에도 있으면 관리자 권한만 적용"
  type        = list(string)
  default     = []
}

# -----------------------------------------------------------------------------
# 클러스터
# -----------------------------------------------------------------------------
variable "cluster_version" {
  description = "EKS 버전. 올릴 때는 PR로 이 값만 한 단계씩"
  type        = string
  default     = "1.35"
}

variable "deletion_protection" {
  description = "클러스터 삭제 방지 (운영 true, 테스트 중에만 false)"
  type        = bool
  default     = true
}

variable "endpoint_public_access" {
  description = "EKS API 퍼블릭 엔드포인트 (기본 false: Private Only). 최초 구축 때만 임시로 true + public_access_cidrs 제한"
  type        = bool
  default     = false
}

variable "public_access_cidrs" {
  description = "endpoint_public_access = true 일 때 허용할 공인 CIDR (0.0.0.0/0 지양)"
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.public_access_cidrs, "0.0.0.0/0")
    error_message = "0.0.0.0/0 은 허용하지 않습니다. 사무실·집 공인 IP/32 로 제한하세요."
  }

  # 퍼블릭을 켜고 목록을 비우면 AWS 가 0.0.0.0/0(전체 공개)으로 처리하므로 막음
  validation {
    condition     = !var.endpoint_public_access || length(var.public_access_cidrs) > 0
    error_message = "endpoint_public_access = true 이면 public_access_cidrs 가 최소 1개 필요합니다 (비우면 AWS 가 0.0.0.0/0 으로 엽니다)."
  }
}

variable "application_log_retention_days" {
  description = "앱 로그 그룹(/aws/eks/<클러스터>/application, Fluent Bit) 보관 일수 (14~30일)"
  type        = number
  default     = 30

  validation {
    condition     = var.application_log_retention_days >= 14 && var.application_log_retention_days <= 30
    error_message = "application_log_retention_days 는 14~30 사이여야 합니다."
  }
}

variable "service_ipv4_cidr" {
  description = "Service ClusterIP 대역 (VPC 10.10.0.0/16, GCP 대역과 겹치지 않게)"
  type        = string
  default     = "172.20.0.0/16"
}

variable "enabled_cluster_log_types" {
  description = "CloudWatch Logs로 보낼 컨트롤 플레인 로그"
  type        = list(string)
  default     = ["api", "audit", "authenticator"]
}

variable "log_retention_days" {
  description = "컨트롤 플레인 로그 보관 일수"
  type        = number
  default     = 30
}

variable "addon_versions" {
  description = "애드온 버전 고정. 키: vpc-cni, kube-proxy, eks-pod-identity-agent, coredns, metrics-server, aws-ebs-csi-driver (비우면 생성 시점 기본값)"
  type        = map(string)
  default     = {}
}

# -----------------------------------------------------------------------------
# ng-system
# -----------------------------------------------------------------------------
variable "ng_system_release_version" {
  description = "ng-system AMI 릴리스 버전 고정 (null이면 생성 시점 최신)"
  type        = string
  default     = null
}

variable "ng_system_instance_types" {
  type    = list(string)
  default = ["m6i.large"]
}

variable "ng_system_disk_size" {
  description = "루트 볼륨 gp3 크기 (GiB)"
  type        = number
  default     = 30
}

variable "ng_system_min_size" {
  description = "저녁에 desired 0으로 내려 비용을 아끼려면 0"
  type        = number
  default     = 2
}

variable "ng_system_max_size" {
  type    = number
  default = 3
}

variable "ng_system_desired_size" {
  description = "노드 대수 (Terraform이 관리. CLI로 바꿔도 다음 apply 때 이 값으로 돌아감)"
  type        = number
  default     = 2
}

variable "ng_system_taint" {
  description = "node-role=system:NoSchedule. Karpenter NodePool이 동작하기 전에는 false"
  type        = bool
  default     = true
}
