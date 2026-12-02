#!/usr/bin/env bash
# ==============================================================================
# VetCore 관리 EC2(Amazon Linux 2023) 부트스트랩 및 K8s 운영 도구 설치 스크립트
# - 용도 1: 신규 관리 EC2 생성 시 Terraform user_data 로 전달 (root 실행)
# - 용도 2: 기존 관리 EC2에 SSM 접속 후 수동 1회 실행 (bash setup-mgmt-ec2.sh)
# - 특징:
#   * Terraform / TFLint 미포함 (로컬 PC 실행 원칙 준수)
#   * MySQL 8.4 공식 클라이언트(mysql, mysqldump) 설치 (기존 관리 EC2·RDS 8.4 맞춤, DB 접속 정보·스키마 미포함)
#   * 버전 고정(Pinning) + SHA-256 체크섬 검증 + 멱등성(중복 실행 안전)
#   * 기본 K9s --readonly 별칭 및 /etc/profile.d 적용
# ==============================================================================
set -euo pipefail

# -----------------------------
# 고정 버전 (필요 시 환경변수로 오버라이드 가능)
# -----------------------------
KUBECTL_VERSION="${KUBECTL_VERSION:-v1.35.11}"
HELM_VERSION="${HELM_VERSION:-v3.22.1}"
K9S_VERSION="${K9S_VERSION:-v0.51.0}"
KUSTOMIZE_VERSION="${KUSTOMIZE_VERSION:-v5.8.3}"
KUBECONFORM_VERSION="${KUBECONFORM_VERSION:-v0.8.0}"
ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.4}"
ARGO_ROLLOUTS_VERSION="${ARGO_ROLLOUTS_VERSION:-v1.10.2}"

INSTALL_MYSQL_CLIENT="${INSTALL_MYSQL_CLIENT:-true}"
INSTALL_DOCKER="${INSTALL_DOCKER:-false}"
BIN_DIR="/usr/local/bin"

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  SUDO="sudo"
fi

case "$(uname -m)" in
  x86_64|amd64) ARCH="amd64" ;;
  aarch64|arm64) ARCH="arm64" ;;
  *)
    echo "[ERROR] 지원하지 않는 CPU 아키텍처입니다: $(uname -m)" >&2
    exit 1
    ;;
esac

if [ -r /etc/os-release ] && ! grep -qi "Amazon Linux 2023" /etc/os-release; then
  echo "[WARN] Amazon Linux 2023 환경이 아닙니다. dnf 패키지명이 다를 수 있습니다." >&2
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

verify_sha256_file() {
  local expected="$1"
  local target="$2"
  local actual
  actual="$(sha256sum "${target}" | awk '{print $1}')"
  if [ "${expected}" != "${actual}" ]; then
    echo "[ERROR] SHA-256 검증 실패: ${target} (expected=${expected}, actual=${actual})" >&2
    exit 1
  fi
}

# -----------------------------
# 1. OS 기본 패키지 및 MySQL 8.4 클라이언트 (AL2023 dnf)
#    참고: AL2023은 curl-minimal 기본 탑재이므로 curl 재설치를 피함
# -----------------------------
log "1/7 AL2023 필수 패키지 확인 및 설치"
PKGS=(git jq tar gzip unzip shadow-utils)
if [ "${INSTALL_DOCKER}" = "true" ]; then
  PKGS+=(docker)
fi

${SUDO} dnf install -y "${PKGS[@]}" >/dev/null

if [ "${INSTALL_MYSQL_CLIENT}" = "true" ]; then
  if command -v mysql >/dev/null 2>&1 && mysql --version 2>/dev/null | grep -q "8\.4\." && command -v mysqldump >/dev/null 2>&1; then
    log "1/7 MySQL 8.4 클라이언트(mysql, mysqldump) 이미 설치됨 (건너뜀)"
  else
    log "1/7 MySQL 8.4 공식 저장소 등록 및 클라이언트(mysql-community-client) 설치"
    # 기존 mariadb105가 설치되어 있으면 파일 충돌 방지를 위해 제거
    if rpm -q mariadb105 >/dev/null 2>&1; then
      ${SUDO} dnf remove -y mariadb105 >/dev/null
    fi
    # MySQL 공식 저장소 등록 (기본 저장소가 8.4 LTS)
    # 주의: DB 접속 정보와 스키마는 user_data 및 state 평문 노출 방지를 위해 포함하지 않음
    if ! rpm -q mysql84-community-release >/dev/null 2>&1; then
      ${SUDO} dnf install -y https://dev.mysql.com/get/mysql84-community-release-el9-1.noarch.rpm >/dev/null
    fi
    ${SUDO} dnf install -y mysql-community-client >/dev/null
  fi
fi

if [ "${INSTALL_DOCKER}" = "true" ]; then
  ${SUDO} systemctl enable --now docker
  for u in ec2-user ssm-user; do
    if id "${u}" >/dev/null 2>&1; then
      ${SUDO} usermod -aG docker "${u}" || true
    fi
  done
fi

# -----------------------------
# 2. kubectl (v1.35.x)
# -----------------------------
if command -v kubectl >/dev/null 2>&1 && kubectl version --client 2>/dev/null | grep -q "${KUBECTL_VERSION}"; then
  log "2/7 kubectl ${KUBECTL_VERSION} 이미 설치됨 (건너뜀)"
else
  log "2/7 kubectl ${KUBECTL_VERSION} 설치"
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl" -o "${TMP_DIR}/kubectl"
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl.sha256" -o "${TMP_DIR}/kubectl.sha256"
  verify_sha256_file "$(cat "${TMP_DIR}/kubectl.sha256")" "${TMP_DIR}/kubectl"
  ${SUDO} install -m 0755 "${TMP_DIR}/kubectl" "${BIN_DIR}/kubectl"
fi

# -----------------------------
# 3. Helm v3
# -----------------------------
if command -v helm >/dev/null 2>&1 && helm version --short 2>/dev/null | grep -q "${HELM_VERSION}"; then
  log "3/7 helm ${HELM_VERSION} 이미 설치됨 (건너뜀)"
else
  log "3/7 helm ${HELM_VERSION} 설치"
  HELM_TGZ="helm-${HELM_VERSION}-linux-${ARCH}.tar.gz"
  curl -fsSL "https://get.helm.sh/${HELM_TGZ}" -o "${TMP_DIR}/${HELM_TGZ}"
  curl -fsSL "https://get.helm.sh/${HELM_TGZ}.sha256sum" -o "${TMP_DIR}/helm.sha256sum"
  verify_sha256_file "$(awk '{print $1}' "${TMP_DIR}/helm.sha256sum")" "${TMP_DIR}/${HELM_TGZ}"
  tar -xzf "${TMP_DIR}/${HELM_TGZ}" -C "${TMP_DIR}"
  ${SUDO} install -m 0755 "${TMP_DIR}/linux-${ARCH}/helm" "${BIN_DIR}/helm"
fi

# -----------------------------
# 4. K9s
# -----------------------------
if command -v k9s >/dev/null 2>&1 && k9s version 2>/dev/null | grep -q "${K9S_VERSION}"; then
  log "4/7 k9s ${K9S_VERSION} 이미 설치됨 (건너뜀)"
else
  log "4/7 k9s ${K9S_VERSION} 설치"
  K9S_TGZ="k9s_Linux_${ARCH}.tar.gz"
  curl -fsSL "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/${K9S_TGZ}" -o "${TMP_DIR}/${K9S_TGZ}"
  curl -fsSL "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/checksums.sha256" -o "${TMP_DIR}/k9s.sha256"
  verify_sha256_file "$(grep " ${K9S_TGZ}$" "${TMP_DIR}/k9s.sha256" | awk '{print $1}')" "${TMP_DIR}/${K9S_TGZ}"
  tar -xzf "${TMP_DIR}/${K9S_TGZ}" -C "${TMP_DIR}" k9s
  ${SUDO} install -m 0755 "${TMP_DIR}/k9s" "${BIN_DIR}/k9s"
fi

# -----------------------------
# 5. Kustomize & Kubeconform (GitOps 정적 검증용)
# -----------------------------
if command -v kustomize >/dev/null 2>&1 && kustomize version 2>/dev/null | grep -q "${KUSTOMIZE_VERSION}"; then
  log "5/7 kustomize ${KUSTOMIZE_VERSION} 이미 설치됨 (건너뜀)"
else
  log "5/7 kustomize ${KUSTOMIZE_VERSION} 설치"
  KUST_TGZ="kustomize_${KUSTOMIZE_VERSION}_linux_${ARCH}.tar.gz"
  curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/${KUST_TGZ}" -o "${TMP_DIR}/${KUST_TGZ}"
  curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/checksums.txt" -o "${TMP_DIR}/kustomize.sha256"
  verify_sha256_file "$(grep " ${KUST_TGZ}$" "${TMP_DIR}/kustomize.sha256" | awk '{print $1}')" "${TMP_DIR}/${KUST_TGZ}"
  tar -xzf "${TMP_DIR}/${KUST_TGZ}" -C "${TMP_DIR}" kustomize
  ${SUDO} install -m 0755 "${TMP_DIR}/kustomize" "${BIN_DIR}/kustomize"
fi

if command -v kubeconform >/dev/null 2>&1 && kubeconform -v 2>/dev/null | grep -q "${KUBECONFORM_VERSION#v}"; then
  log "5/7 kubeconform ${KUBECONFORM_VERSION} 이미 설치됨 (건너뜀)"
else
  log "5/7 kubeconform ${KUBECONFORM_VERSION} 설치"
  KC_TGZ="kubeconform-linux-${ARCH}.tar.gz"
  curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/${KC_TGZ}" -o "${TMP_DIR}/${KC_TGZ}"
  curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/CHECKSUMS" -o "${TMP_DIR}/kubeconform.sha256"
  verify_sha256_file "$(grep " ${KC_TGZ}$" "${TMP_DIR}/kubeconform.sha256" | awk '{print $1}')" "${TMP_DIR}/${KC_TGZ}"
  tar -xzf "${TMP_DIR}/${KC_TGZ}" -C "${TMP_DIR}" kubeconform
  ${SUDO} install -m 0755 "${TMP_DIR}/kubeconform" "${BIN_DIR}/kubeconform"
fi

# -----------------------------
# 6. Argo CD CLI & kubectl-argo-rollouts 플러그인 (GitOps / Canary 제어용)
# -----------------------------
if command -v argocd >/dev/null 2>&1 && (argocd version --client --short 2>/dev/null || argocd version --client 2>/dev/null) | grep -q "${ARGOCD_VERSION#v}"; then
  log "6/7 argocd CLI ${ARGOCD_VERSION} 이미 설치됨 (건너뜀)"
else
  log "6/7 argocd CLI ${ARGOCD_VERSION} 설치"
  ARGOCD_BIN="argocd-linux-${ARCH}"
  curl -fsSL "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/${ARGOCD_BIN}" -o "${TMP_DIR}/${ARGOCD_BIN}"
  curl -fsSL "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/cli_checksums.txt" -o "${TMP_DIR}/argocd.sha256"
  verify_sha256_file "$(grep " ${ARGOCD_BIN}$" "${TMP_DIR}/argocd.sha256" | awk '{print $1}')" "${TMP_DIR}/${ARGOCD_BIN}"
  ${SUDO} install -m 0755 "${TMP_DIR}/${ARGOCD_BIN}" "${BIN_DIR}/argocd"
fi

if command -v kubectl-argo-rollouts >/dev/null 2>&1 && (kubectl-argo-rollouts version --short 2>/dev/null || kubectl-argo-rollouts version 2>/dev/null) | grep -q "${ARGO_ROLLOUTS_VERSION#v}"; then
  log "6/7 kubectl-argo-rollouts ${ARGO_ROLLOUTS_VERSION} 이미 설치됨 (건너뜀)"
else
  log "6/7 kubectl-argo-rollouts ${ARGO_ROLLOUTS_VERSION} 설치"
  ROLLOUTS_BIN="kubectl-argo-rollouts-linux-${ARCH}"
  curl -fsSL "https://github.com/argoproj/argo-rollouts/releases/download/${ARGO_ROLLOUTS_VERSION}/${ROLLOUTS_BIN}" -o "${TMP_DIR}/${ROLLOUTS_BIN}"
  curl -fsSL "https://github.com/argoproj/argo-rollouts/releases/download/${ARGO_ROLLOUTS_VERSION}/argo-rollouts-checksums.txt" -o "${TMP_DIR}/rollouts.sha256"
  verify_sha256_file "$(grep " ${ROLLOUTS_BIN}$" "${TMP_DIR}/rollouts.sha256" | awk '{print $1}')" "${TMP_DIR}/${ROLLOUTS_BIN}"
  ${SUDO} install -m 0755 "${TMP_DIR}/${ROLLOUTS_BIN}" "${BIN_DIR}/kubectl-argo-rollouts"
fi

# -----------------------------
# 7. 전역 PATH 및 안전 별칭 설정 (K9s --readonly 기본 강제)
# -----------------------------
log "7/7 전역 셸 별칭(/etc/profile.d/vetcore-k8s.sh) 및 버전 확인"
${SUDO} tee /etc/profile.d/vetcore-k8s.sh >/dev/null <<'EOF'
export PATH="/usr/local/bin:$PATH"
alias k='kubectl'
alias k9s='k9s --readonly'
EOF
${SUDO} chmod 0644 /etc/profile.d/vetcore-k8s.sh

# 비대화형 SSM 세션(~/.bashrc) 호환
for home_dir in /home/ec2-user /home/ssm-user /root; do
  if [ -d "${home_dir}" ] && [ -f "${home_dir}/.bashrc" ]; then
    if ! grep -q "vetcore-k8s.sh" "${home_dir}/.bashrc" 2>/dev/null; then
      echo '[ -f /etc/profile.d/vetcore-k8s.sh ] && source /etc/profile.d/vetcore-k8s.sh' | ${SUDO} tee -a "${home_dir}/.bashrc" >/dev/null
    fi
  fi
done

log "설치 완료:"
echo "  aws         : $(aws --version 2>&1)"
if [ "${INSTALL_MYSQL_CLIENT}" = "true" ]; then
  echo "  mysql       : $(mysql --version)"
fi
echo "  kubectl     : $(kubectl version --client --output=yaml | grep gitVersion || kubectl version --client)"
echo "  helm        : $(helm version --short)"
echo "  k9s         : $(k9s version 2>/dev/null | grep -i '^Version:' || k9s version | head -n 1)"
echo "  kustomize   : $(kustomize version)"
echo "  kubeconform : $(kubeconform -v)"
echo "  argocd      : $(argocd version --client --short 2>/dev/null || argocd version --client | head -n 1)"
echo "  rollouts    : $(kubectl argo rollouts version --short 2>/dev/null || kubectl argo rollouts version 2>/dev/null | head -n 1)"
