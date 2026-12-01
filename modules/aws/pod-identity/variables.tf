# =============================================================================
# modules/aws/pod-identity/variables.tf — 입력 변수
# 다른 모듈에서 받는 값(클러스터, Karpenter 노드 역할·큐) + Karpenter 네임스페이스, ESO 시크릿 범위
# 공통 변수 11개는 common_variables.tf
# =============================================================================

# -----------------------------------------------------------------------------
# 다른 모듈에서 받는 값
# -----------------------------------------------------------------------------
variable "cluster_name" {
  description = "module.eks.cluster_name (eks-pod-identity-agent 애드온 생성 후 전달됨)"
  type        = string
}

variable "cluster_arn" {
  description = "module.eks.cluster_arn (Karpenter eks:DescribeCluster 대상)"
  type        = string
}

variable "karpenter_node_role_arn" {
  description = "module.iam.karpenter_node_role_arn (Karpenter iam:PassRole 대상)"
  type        = string
}

variable "karpenter_interruption_queue_arn" {
  description = "module.eks.karpenter_interruption_queue_arn"
  type        = string
}

variable "application_log_group_arn" {
  description = "module.eks.application_log_group_arn (fluent_bit 쓰기 대상)"
  type        = string
}

# -----------------------------------------------------------------------------
# 설정 — namespace / service account 는 gitops Helm values 와 정확히 같아야 함
# -----------------------------------------------------------------------------
variable "lbc_namespace" {
  type    = string
  default = "kube-system"
}

variable "lbc_service_account" {
  type    = string
  default = "aws-load-balancer-controller"
}

variable "karpenter_namespace" {
  description = "Karpenter Helm 설치 네임스페이스 (gitops platform/aws/karpenter와 같게)"
  type        = string
  default     = "kube-system"
}

variable "karpenter_service_account" {
  type    = string
  default = "karpenter"
}

variable "eso_namespace" {
  type    = string
  default = "external-secrets"
}

variable "eso_service_account" {
  type    = string
  default = "external-secrets"
}

variable "db_backup_namespace" {
  description = "DB 덤프·복원 CronJob 네임스페이스"
  type        = string
  default     = "vetcore-prod"
}

variable "db_backup_service_account" {
  type    = string
  default = "vetcore-db-backup"
}

variable "monitoring_namespace" {
  description = "Grafana 네임스페이스 (kube-prometheus-stack)"
  type        = string
  default     = "monitoring"
}

variable "monitoring_service_account" {
  description = "Grafana SA (gitops grafana.serviceAccount.name 과 같게)"
  type        = string
  default     = "kube-prometheus-stack-grafana"
}

variable "eso_secret_prefixes" {
  description = "ESO가 읽을 Secrets Manager 이름 패턴"
  type        = list(string)
  default     = ["vetcore/prod/*"]
}

variable "fluent_bit_namespace" {
  description = "Fluent Bit 설치 네임스페이스 (gitops aws-for-fluent-bit 와 같게)"
  type        = string
  default     = "monitoring"
}

variable "fluent_bit_service_account" {
  description = "Fluent Bit ServiceAccount 이름"
  type        = string
  default     = "aws-for-fluent-bit"
}
