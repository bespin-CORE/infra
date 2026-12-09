#!/usr/bin/env bash
# ==============================================================================
# VetCore GCP 관리 VM(Ubuntu 24.04 LTS) 부트스트랩 및 GKE·GitOps 도구 설치 스크립트
# - 용도 1: 신규 관리 VM 생성 시 Terraform metadata_startup_script 로 전달 (root 실행)
# - 용도 2: 기존 관리 VM에 IAP SSH 접속 후 수동 1회 실행 (bash scripts/setup-mgmt-vm.sh)
# - 특징:
#   * Terraform / TFLint 미포함 (로컬 PC 실행 원칙 준수)
#   * gcloud + gke-gcloud-auth-plugin + kubectl·helm·k9s·kustomize·kubeconform·argocd·mysql-client 설치
#   * 버전 고정(Pinning) + SHA-256 체크섬 검증 + 멱등성(중복 실행 안전)
#   * 기본 K9s --readonly 별칭 및 /etc/profile.d + /etc/bash.bashrc 적용
# ==============================================================================
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# -----------------------------
# 고정 버전 (필요 시 환경변수로 오버라이드 가능)
# -----------------------------
KUBECTL_VERSION="${KUBECTL_VERSION:-v1.35.11}"
HELM_VERSION="${HELM_VERSION:-v3.22.1}"
K9S_VERSION="${K9S_VERSION:-v0.51.0}"
KUSTOMIZE_VERSION="${KUSTOMIZE_VERSION:-v5.8.3}"
KUBECONFORM_VERSION="${KUBECONFORM_VERSION:-v0.8.0}"
ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.4}"

INSTALL_MYSQL_CLIENT="${INSTALL_MYSQL_CLIENT:-true}"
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

if [ -r /etc/os-release ] && ! grep -qi "ubuntu" /etc/os-release; then
  echo "[WARN] Ubuntu 환경이 아닙니다. apt 패키지명이 다를 수 있습니다." >&2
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
# 1. OS 기본 패키지·MySQL 클라이언트 (Ubuntu apt)
# -----------------------------
log "1/8 Ubuntu 기본 패키지 확인 및 설치"
PKGS=(curl ca-certificates gnupg apt-transport-https git jq tar gzip unzip)
if [ "${INSTALL_MYSQL_CLIENT}" = "true" ]; then
  PKGS+=(mysql-client)
fi

${SUDO} apt-get update -qq
${SUDO} apt-get install -y -qq "${PKGS[@]}" >/dev/null

# -----------------------------
# 2. Google Cloud CLI & gke-gcloud-auth-plugin (GKE kubectl 인증 필수)
# -----------------------------
if command -v gcloud >/dev/null 2>&1 && command -v gke-gcloud-auth-plugin >/dev/null 2>&1; then
  log "2/8 gcloud 및 gke-gcloud-auth-plugin 이미 설치됨 (건너뜀)"
else
  log "2/8 Google Cloud CLI / gke-gcloud-auth-plugin 설치"
  if [ ! -f /usr/share/keyrings/cloud.google.gpg ]; then
    curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
      | ${SUDO} gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg
  fi
  if [ ! -f /etc/apt/sources.list.d/google-cloud-sdk.list ]; then
    echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
      | ${SUDO} tee /etc/apt/sources.list.d/google-cloud-sdk.list >/dev/null
  fi
  ${SUDO} apt-get update -qq
  ${SUDO} apt-get install -y -qq google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin >/dev/null
fi

# -----------------------------
# 3. kubectl (v1.35.x)
# -----------------------------
if command -v kubectl >/dev/null 2>&1 && kubectl version --client 2>/dev/null | grep -q "${KUBECTL_VERSION}"; then
  log "3/8 kubectl ${KUBECTL_VERSION} 이미 설치됨 (건너뜀)"
else
  log "3/8 kubectl ${KUBECTL_VERSION} 설치"
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl" -o "${TMP_DIR}/kubectl"
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl.sha256" -o "${TMP_DIR}/kubectl.sha256"
  verify_sha256_file "$(cat "${TMP_DIR}/kubectl.sha256")" "${TMP_DIR}/kubectl"
  ${SUDO} install -m 0755 "${TMP_DIR}/kubectl" "${BIN_DIR}/kubectl"
fi

# -----------------------------
# 4. Helm v3
# -----------------------------
if command -v helm >/dev/null 2>&1 && helm version --short 2>/dev/null | grep -q "${HELM_VERSION}"; then
  log "4/8 helm ${HELM_VERSION} 이미 설치됨 (건너뜀)"
else
  log "4/8 helm ${HELM_VERSION} 설치"
  HELM_TGZ="helm-${HELM_VERSION}-linux-${ARCH}.tar.gz"
  curl -fsSL "https://get.helm.sh/${HELM_TGZ}" -o "${TMP_DIR}/${HELM_TGZ}"
  curl -fsSL "https://get.helm.sh/${HELM_TGZ}.sha256sum" -o "${TMP_DIR}/helm.sha256sum"
  verify_sha256_file "$(awk '{print $1}' "${TMP_DIR}/helm.sha256sum")" "${TMP_DIR}/${HELM_TGZ}"
  tar -xzf "${TMP_DIR}/${HELM_TGZ}" -C "${TMP_DIR}"
  ${SUDO} install -m 0755 "${TMP_DIR}/linux-${ARCH}/helm" "${BIN_DIR}/helm"
fi

# -----------------------------
# 5. K9s
# -----------------------------
if command -v k9s >/dev/null 2>&1 && k9s version 2>/dev/null | grep -q "${K9S_VERSION}"; then
  log "5/8 k9s ${K9S_VERSION} 이미 설치됨 (건너뜀)"
else
  log "5/8 k9s ${K9S_VERSION} 설치"
  K9S_TGZ="k9s_Linux_${ARCH}.tar.gz"
  curl -fsSL "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/${K9S_TGZ}" -o "${TMP_DIR}/${K9S_TGZ}"
  curl -fsSL "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/checksums.sha256" -o "${TMP_DIR}/k9s.sha256"
  verify_sha256_file "$(grep " ${K9S_TGZ}$" "${TMP_DIR}/k9s.sha256" | awk '{print $1}')" "${TMP_DIR}/${K9S_TGZ}"
  tar -xzf "${TMP_DIR}/${K9S_TGZ}" -C "${TMP_DIR}" k9s
  ${SUDO} install -m 0755 "${TMP_DIR}/k9s" "${BIN_DIR}/k9s"
fi

# -----------------------------
# 6. Kustomize & Kubeconform (GitOps 정적 검증용)
# -----------------------------
if command -v kustomize >/dev/null 2>&1 && kustomize version 2>/dev/null | grep -q "${KUSTOMIZE_VERSION}"; then
  log "6/8 kustomize ${KUSTOMIZE_VERSION} 이미 설치됨 (건너뜀)"
else
  log "6/8 kustomize ${KUSTOMIZE_VERSION} 설치"
  KUST_TGZ="kustomize_${KUSTOMIZE_VERSION}_linux_${ARCH}.tar.gz"
  curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/${KUST_TGZ}" -o "${TMP_DIR}/${KUST_TGZ}"
  curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/checksums.txt" -o "${TMP_DIR}/kustomize.sha256"
  verify_sha256_file "$(grep " ${KUST_TGZ}$" "${TMP_DIR}/kustomize.sha256" | awk '{print $1}')" "${TMP_DIR}/${KUST_TGZ}"
  tar -xzf "${TMP_DIR}/${KUST_TGZ}" -C "${TMP_DIR}" kustomize
  ${SUDO} install -m 0755 "${TMP_DIR}/kustomize" "${BIN_DIR}/kustomize"
fi

if command -v kubeconform >/dev/null 2>&1 && kubeconform -v 2>/dev/null | grep -q "${KUBECONFORM_VERSION#v}"; then
  log "6/8 kubeconform ${KUBECONFORM_VERSION} 이미 설치됨 (건너뜀)"
else
  log "6/8 kubeconform ${KUBECONFORM_VERSION} 설치"
  KC_TGZ="kubeconform-linux-${ARCH}.tar.gz"
  curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/${KC_TGZ}" -o "${TMP_DIR}/${KC_TGZ}"
  curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM_VERSION}/CHECKSUMS" -o "${TMP_DIR}/kubeconform.sha256"
  verify_sha256_file "$(grep " ${KC_TGZ}$" "${TMP_DIR}/kubeconform.sha256" | awk '{print $1}')" "${TMP_DIR}/${KC_TGZ}"
  tar -xzf "${TMP_DIR}/${KC_TGZ}" -C "${TMP_DIR}" kubeconform
  ${SUDO} install -m 0755 "${TMP_DIR}/kubeconform" "${BIN_DIR}/kubeconform"
fi

# -----------------------------
# 7. Argo CD CLI
# -----------------------------
if command -v argocd >/dev/null 2>&1 && (argocd version --client --short 2>/dev/null || argocd version --client 2>/dev/null) | grep -q "${ARGOCD_VERSION#v}"; then
  log "7/8 argocd CLI ${ARGOCD_VERSION} 이미 설치됨 (건너뜀)"
else
  log "7/8 argocd CLI ${ARGOCD_VERSION} 설치"
  ARGOCD_BIN="argocd-linux-${ARCH}"
  curl -fsSL "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/${ARGOCD_BIN}" -o "${TMP_DIR}/${ARGOCD_BIN}"
  curl -fsSL "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/cli_checksums.txt" -o "${TMP_DIR}/argocd.sha256"
  verify_sha256_file "$(grep " ${ARGOCD_BIN}$" "${TMP_DIR}/argocd.sha256" | awk '{print $1}')" "${TMP_DIR}/${ARGOCD_BIN}"
  ${SUDO} install -m 0755 "${TMP_DIR}/${ARGOCD_BIN}" "${BIN_DIR}/argocd"
fi

# -----------------------------
# 8. 전역 PATH, GKE Auth 플러그인 환경변수 및 안전 별칭 설정
# -----------------------------
log "8/8 전역 셸 설정(/etc/profile.d/vetcore-k8s.sh) 및 버전 확인"
${SUDO} tee /etc/profile.d/vetcore-k8s.sh >/dev/null <<'EOF'
export PATH="/usr/local/bin:$PATH"
export USE_GKE_GCLOUD_AUTH_PLUGIN=True
alias k='kubectl'
alias k9s='k9s --readonly'
EOF
${SUDO} chmod 0644 /etc/profile.d/vetcore-k8s.sh

# OS Login 동적 홈 디렉터리에도 적용되도록 /etc/bash.bashrc 에 연결
if [ -f /etc/bash.bashrc ] && ! grep -q "vetcore-k8s.sh" /etc/bash.bashrc 2>/dev/null; then
  echo '[ -f /etc/profile.d/vetcore-k8s.sh ] && source /etc/profile.d/vetcore-k8s.sh' | ${SUDO} tee -a /etc/bash.bashrc >/dev/null
fi

log "설치 완료:"
echo "  gcloud      : $(gcloud --version 2>&1 | head -n 1)"
echo "  gke-auth    : $(command -v gke-gcloud-auth-plugin)"
if [ "${INSTALL_MYSQL_CLIENT}" = "true" ]; then
  echo "  mysql       : $(mysql --version)"
fi
echo "  kubectl     : $(kubectl version --client --output=yaml | grep gitVersion || kubectl version --client)"
echo "  helm        : $(helm version --short)"
echo "  k9s         : $(k9s version 2>/dev/null | grep -i '^Version:' || k9s version | head -n 1)"
echo "  kustomize   : $(kustomize version)"
echo "  kubeconform : $(kubeconform -v)"
echo "  argocd      : $(argocd version --client --short 2>/dev/null || argocd version --client | head -n 1)"
