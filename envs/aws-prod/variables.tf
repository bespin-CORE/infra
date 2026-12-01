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
