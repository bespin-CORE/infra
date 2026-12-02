# =============================================================================
# VetCore Infra Makefile
# - 로컬 검증(fmt/validate/tflint)과 읽기 전용 plan 실행을 돕는 헬퍼
# - terraform apply 타깃은 v0.3/v0.4 규칙에 따라 의도적으로 제공하지 않음
#   (apply는 항상 사람이 직접 수동 실행)
# =============================================================================

# 레시피를 bash로 실행 (set -o pipefail 등 bash 기능 사용)
SHELL := /usr/bin/env bash
# 인자 없이 make 실행 시 help 출력
.DEFAULT_GOAL := help

# tfstate/tfvars 보관 버킷 (?= 이므로 환경변수·명령행으로 덮어쓰기 가능)
AWS_STATE_BUCKET ?= vetcore-aws-prod-sec-cmn-s3-tfstate
GCP_STATE_BUCKET ?= vetcore-gcp-prod-sec-cmn-gcs-tfstate

# 4 roots: bootstrap (per cloud) + one env root per cloud calling modules/<cloud>/*
# 검증·tflint 대상 Terraform 루트 디렉터리 4개
ROOT_DIRS := bootstrap/aws bootstrap/gcp envs/aws-prod envs/gcp-prod

# tflint 를 단독으로 한 번 더 돌릴 Child Module 폴더 (.tf 없는 폴더는 SKIP)
# - 루트에서 검사하면 모듈 안 var.* 태그를 건너뛰어 태그 누락을 못 잡음 (modules/aws/vpc/README.md "태그")
MODULE_DIRS := $(sort $(wildcard modules/aws/* modules/gcp/*))

# Every file holding the shared common variables (roots + child modules)
# 공통 변수 파일 목록 (check-common-vars에서 내용 동일 여부 비교)
# - modules/naming/common_variables.tf 포함: 모든 루트가 호출하는 naming 모듈도 같은 공통 변수를
#   받으므로, 여기만 따로 수정돼 태그·이름이 어긋나는 것을 해시 비교로 잡기 위함 (PR #7 리뷰 ⑤)
COMMON_VAR_FILES := $(wildcard bootstrap/*/common_variables.tf envs/*/common_variables.tf modules/aws/*/common_variables.tf modules/gcp/*/common_variables.tf modules/naming/common_variables.tf)

# PHASE=1 -> enable_cluster_resources=false (base resources before clusters are up)
# PHASE=2 -> enable_cluster_resources=true (after EKS/GKE clusters are provisioned via Terraform & running)
# PHASE=1: 클러스터 미기동·기반 리소스 단계 / PHASE=2: EKS·GKE 생성 및 기동 후 연동 단계
# 기본값 2: EKS 생성 단계 진입 (팀 결정). 클러스터 전 기반 리소스만 볼 때는 PHASE=1 을 명시
# - AWS: 클러스터가 있는데 PHASE=1 이면 envs/aws-prod/guards.tf phase_down_guard 가 plan 을 막음
PHASE ?= 2
# PHASE 값으로 enable_cluster_resources 변수 플래그 생성 (2면 true, 그 외 false)
CLUSTER_FLAG = -var=enable_cluster_resources=$(if $(filter 2,$(PHASE)),true,false)

# 파일이 아닌 명령 타깃 선언 (동명 파일이 있어도 항상 실행)
.PHONY: help check fmt fmt-check check-common-vars validate validate-all tflint clean \
	plan plan-bootstrap-aws plan-bootstrap-gcp plan-aws plan-gcp \
	plan-aws-phase1 plan-aws-phase2 plan-gcp-phase1 plan-gcp-phase2

# help: 사용 가능한 타깃 요약 출력 (기본 타깃)
help:
	@echo "VetCore Infra Makefile (4 roots: bootstrap/aws, bootstrap/gcp, envs/aws-prod, envs/gcp-prod)"
	@echo "  make check                  - fmt-check, check-common-vars, validate, tflint (roots + modules)"
	@echo "  make fmt | fmt-check        - terraform fmt (-check) -recursive"
	@echo "  make check-common-vars      - verify identical common_variables.tf across roots and child modules"
	@echo "  make validate               - terraform init -backend=false && validate for the 4 roots"
	@echo "  make plan-aws [PHASE=1|2]   - read-only plan for envs/aws-prod (default PHASE=2 -> enable_cluster_resources=true)"
	@echo "  make plan-gcp [PHASE=1|2]   - read-only plan for envs/gcp-prod (default PHASE=2)"
	@echo "  make plan-aws-phase1|plan-aws-phase2|plan-gcp-phase1|plan-gcp-phase2"
	@echo "  make plan-bootstrap-aws|plan-bootstrap-gcp"
	@echo "  make plan DIR=<root> [OUT=] - generic read-only plan (apply is always manual, never via make)"
	@echo "  make clean                  - remove .terraform/ working dirs"

# fmt: 전체 .tf 파일을 terraform fmt로 재귀 정렬 (파일 수정됨)
fmt:
	terraform fmt -recursive

# fmt-check: 포맷 위반만 검사, 파일 수정 없음 (CI·커밋 전 확인용)
fmt-check:
	terraform fmt -check -recursive

# check-common-vars: 모든 common_variables.tf의 sha256이 하나로 같은지 검사
# 하나라도 다르면 해시 목록 출력 후 실패(exit 1)
# - 초기 스캐폴드(.gitkeep만 있는 레포)에서는 파일 목록이 비어 sha256sum이 stdin을 기다리며
#   멈추므로, 목록이 비면 SKIP 후 exit 0 (파일이 생기면 자동으로 전체 검사로 전환)
check-common-vars:
	@set -euo pipefail; \
	if [ -z "$(strip $(COMMON_VAR_FILES))" ]; then \
		echo "SKIP: common_variables.tf 파일이 아직 없습니다 (초기 스캐폴드 상태)."; exit 0; \
	fi; \
	hashes=$$(sha256sum $(COMMON_VAR_FILES) | awk '{print $$1}' | sort -u); \
	if [ "$$(echo "$$hashes" | wc -l)" -ne 1 ]; then \
		echo "ERROR: common_variables.tf differs!"; sha256sum $(COMMON_VAR_FILES); exit 1; \
	fi; \
	echo "OK: $(words $(COMMON_VAR_FILES)) common_variables.tf files identical ($$hashes)"

# validate: 4개 루트마다 init -backend=false(원격 state 미접속) 후 terraform validate
# 자격증명 없이 로컬에서 문법·참조 검증 가능
# - .tf 파일이 아직 없는 루트(초기 스캐폴드)는 SKIP: 빈 디렉터리 init/validate 실패로 CI가 막히는 것 방지
validate:
	@set -euo pipefail; \
	for dir in $(ROOT_DIRS); do \
		if ! ls "$$dir"/*.tf >/dev/null 2>&1; then \
			echo "SKIP: $$dir 에 .tf 파일이 아직 없습니다."; continue; \
		fi; \
		echo "==> Validating $$dir"; \
		terraform -chdir="$$dir" init -backend=false -input=false >/dev/null; \
		terraform -chdir="$$dir" validate; \
	done

# validate-all: validate의 별칭
validate-all: validate

# tflint: 설치돼 있으면 각 루트에 tflint 실행(로컬 모듈 포함), 없으면 SKIP
# - 루트 4개 다음에 MODULE_DIRS 의 모듈 폴더를 하나씩 단독 검사 (모듈 리소스 태그 검사용)
# - set -euo pipefail: 앞 루트에서 위반이 나오면 즉시 실패 → 뒤 루트의 성공·SKIP이
#   앞 루트 실패를 덮어(exit 0) 가리는 일이 없게 함 (PR #7 리뷰 ②)
# - --config="$$PWD/.tflint.hcl": --chdir 로 루트 안에서 실행하면 tflint가 그 루트 디렉터리의
#   .tflint.hcl 을 찾아 레포 루트 설정(플러그인·태그 규칙)이 적용되지 않음 → 절대경로로 명시
# - 플러그인 설치는 사전에 `tflint --init --config="$$PWD/.tflint.hcl"` 필요 (CI는 plan.yml에서 수행)
# - .tf 파일이 없는 루트(초기 스캐폴드)는 SKIP
tflint:
	@set -euo pipefail; \
	if ! command -v tflint >/dev/null 2>&1; then \
		echo "SKIP: tflint is not installed in this environment."; exit 0; \
	fi; \
	for dir in $(ROOT_DIRS); do \
		if ! ls "$$dir"/*.tf >/dev/null 2>&1; then echo "SKIP: $$dir 에 .tf 파일이 아직 없습니다."; continue; fi; \
		echo "==> tflint $$dir"; \
		tflint --chdir="$$dir" --config="$$PWD/.tflint.hcl" --call-module-type=local; \
	done; \
	for dir in $(MODULE_DIRS); do \
		if ! ls "$$dir"/*.tf >/dev/null 2>&1; then continue; fi; \
		echo "==> tflint $$dir (module)"; \
		tflint --chdir="$$dir" --config="$$PWD/.tflint.hcl"; \
	done

# check: 커밋 전 전체 로컬 검증 묶음 (fmt-check → common-vars → validate → tflint)
check: fmt-check check-common-vars validate tflint

# clean: 모든 .terraform/ 작업 디렉터리 삭제 (provider 캐시 초기화)
clean:
	find . -type d -name .terraform -prune -exec rm -rf {} +

# tfvars 3-tier layout:
#   Tier 1 (repo, public): tfvars/common.tfvars
#   Tier 2 (state bucket): tfvars/<cloud>-common.tfvars      -> $(DIR)/<cloud>-common.tfvars
#   Tier 3 (state bucket): tfvars/<root-name>/terraform.tfvars -> $(DIR)/terraform.tfvars
# (root-name: bootstrap-aws, bootstrap-gcp, aws-prod, gcp-prod)
# plan: 범용 읽기 전용 plan. 사용: make plan DIR=<루트> [OUT=파일] [EXTRA=추가옵션]
# - 버킷에서 tfvars 2개(Tier 2·3)를 받아옴 (SKIP_FETCH=1이면 다운로드 생략, 로컬 파일 사용)
# - 받아온 tfvars는 종료 시(정상/오류 모두) trap으로 자동 삭제 (SKIP_FETCH=1 시 로컬 파일 보존)
# - -lock=false: state 잠금을 잡지 않아 다른 작업을 막지 않음
# - OUT 지정 시 plan 결과를 파일로 저장 (apply는 수동)
plan:
	@set -euo pipefail; \
	case "$(DIR)" in \
		bootstrap/aws) cloud=aws; key=bootstrap-aws ;; \
		bootstrap/gcp) cloud=gcp; key=bootstrap-gcp ;; \
		envs/aws-prod) cloud=aws; key=aws-prod ;; \
		envs/gcp-prod) cloud=gcp; key=gcp-prod ;; \
		*) echo "Usage: make plan DIR=<bootstrap/aws|bootstrap/gcp|envs/aws-prod|envs/gcp-prod> [OUT=plan.tfplan] [EXTRA=...]"; exit 1 ;; \
	esac; \
	test -f tfvars/common.tfvars || (echo "ERROR: tfvars/common.tfvars missing"; exit 1); \
	if [ "$${SKIP_FETCH:-0}" != "1" ]; then \
		trap 'rm -f "$(DIR)/'"$$cloud"'-common.tfvars" "$(DIR)/terraform.tfvars"' EXIT; \
		if [ "$$cloud" = "aws" ]; then \
			aws s3 cp "s3://$(AWS_STATE_BUCKET)/tfvars/aws-common.tfvars" "$(DIR)/aws-common.tfvars"; \
			aws s3 cp "s3://$(AWS_STATE_BUCKET)/tfvars/$$key/terraform.tfvars" "$(DIR)/terraform.tfvars"; \
		else \
			gcloud storage cp "gs://$(GCP_STATE_BUCKET)/tfvars/gcp-common.tfvars" "$(DIR)/gcp-common.tfvars"; \
			gcloud storage cp "gs://$(GCP_STATE_BUCKET)/tfvars/$$key/terraform.tfvars" "$(DIR)/terraform.tfvars"; \
		fi; \
	fi; \
	test -f "$(DIR)/$$cloud-common.tfvars" || (echo "ERROR: $(DIR)/$$cloud-common.tfvars missing"; exit 1); \
	test -f "$(DIR)/terraform.tfvars" || (echo "ERROR: $(DIR)/terraform.tfvars missing"; exit 1); \
	out_flag=""; if [ -n "$(OUT)" ]; then out_flag="-out=$(OUT)"; fi; \
	if [ "$$cloud" = "aws" ]; then bucket="$(AWS_STATE_BUCKET)"; else bucket="$(GCP_STATE_BUCKET)"; fi; \
	terraform -chdir="$(DIR)" init -input=false -backend-config="bucket=$$bucket" >/dev/null; \
	terraform -chdir="$(DIR)" plan -lock=false -var-file=../../tfvars/common.tfvars -var-file=$$cloud-common.tfvars -var-file=terraform.tfvars $(EXTRA) $$out_flag

# plan-bootstrap-aws: bootstrap/aws 루트 plan
plan-bootstrap-aws:
	$(MAKE) plan DIR=bootstrap/aws

# plan-bootstrap-gcp: bootstrap/gcp 루트 plan
plan-bootstrap-gcp:
	$(MAKE) plan DIR=bootstrap/gcp

# plan-aws: envs/aws-prod plan, PHASE에 따라 enable_cluster_resources 전달
plan-aws:
	$(MAKE) plan DIR=envs/aws-prod EXTRA="$(CLUSTER_FLAG)"

# plan-gcp: envs/gcp-prod plan, PHASE에 따라 enable_cluster_resources 전달
plan-gcp:
	$(MAKE) plan DIR=envs/gcp-prod EXTRA="$(CLUSTER_FLAG)"

# plan-aws-phase1/2: PHASE 고정 단축 타깃 (1=클러스터 전, 2=클러스터 후)
plan-aws-phase1:
	$(MAKE) plan-aws PHASE=1

plan-aws-phase2:
	$(MAKE) plan-aws PHASE=2

# plan-gcp-phase1/2: GCP용 PHASE 고정 단축 타깃
plan-gcp-phase1:
	$(MAKE) plan-gcp PHASE=1

plan-gcp-phase2:
	$(MAKE) plan-gcp PHASE=2
