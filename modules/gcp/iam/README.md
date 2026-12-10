# `modules/gcp/iam`

- **담당:** EKS·GKE / **리뷰(부담당):** CI/CD
- **적용 단계:** SA·권한은 Phase 1, Workload Identity 바인딩은 Phase 2 (`enable_workload_identity = var.enable_cluster_resources`)
- 프로젝트 전체 권한(`roles/editor`·`roles/viewer` 등)은 주지 않습니다.

## 서비스 계정 2개와 권한

| 키 | 이름 (`modules/naming`) | 쓰는 곳 | 권한 (범위) | AWS 대응 |
| --- | --- | --- | --- | --- |
| `gke_node` | `names.gcp_sa_gke_node` (`vetcore-prod-gke-node`) | GKE 노드 (`modules/gcp/gke`) | `roles/container.defaultNodeServiceAccount` (프로젝트, 로그·지표 쓰기용 GKE 최소 역할)<br>`roles/artifactregistry.reader` (**앱 저장소 1개만**) | EKS 노드 역할 |
| `eso` | `names.gcp_sa_eso` (`vetcore-prod-eso`) | KSA `external-secrets/external-secrets` | `roles/secretmanager.secretAccessor` (**IAM 조건으로 `vetcore-prod-db-app`·`vetcore-prod-mail`·`vetcore-prod-slack` 만**)<br>`roles/iam.workloadIdentityUser` (이 KSA 1개만) | pod-identity `eso` |

- ESO 시크릿 범위는 시크릿별 바인딩 대신 IAM 조건(`resource.name.startsWith(".../secrets/<ID>/")`)으로 좁힙니다. 시크릿이 아직 없어도 적용할 수 있습니다.
- Valkey 시크릿(`vetcore-prod-redis`)은 GCP 에 없어 넣지 않습니다.

## 만들지 않는 것

| 항목 | 이유 |
| --- | --- |
| Grafana SA (`names.gcp_sa_grafana`) | 모니터링 담당 범위. GCP 는 Cloud Monitoring 콘솔만 사용 |
| DB 덤프 SA (gitops `vetcore-prod-dr-dbbackup`) | 데이터 담당 범위 (Cloud SQL·GCS 버킷과 같이 `modules/gcp/db`) |
| CI SA (`ci_plan`·`ci_push`) | `bootstrap/gcp`·registry 담당 |

## 입력

- 루트: `var.gcp_project_id`
- `module.registry`: Artifact Registry 저장소 `{ location, name }` (없으면 null → 이미지 pull 권한 없음)
- `module.gke`: `workload_identity_pool` (Phase 2)

WI 풀(`<project>.svc.id.goog`)은 Workload Identity 를 켠 GKE 클러스터가 생겨야 존재합니다. 그래서 gke 의 `workload_identity_pool` 출력은 클러스터 속성에서 읽어, 바인딩이 클러스터 생성 뒤에 만들어지게 합니다.

## 출력

`gke_node_sa_email`, `eso_sa_email`

## 루트 연결 예시 (`envs/gcp-prod/main.tf`)

```hcl
module "iam" {
  source = "../../modules/gcp/iam"

  # 공통 11개
  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "cmn"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  gcp_project_id               = var.gcp_project_id
  artifact_registry_repository = null # registry 모듈 적용 뒤 { location = ..., name = ... }

  enable_workload_identity = var.enable_cluster_resources
  workload_identity_pool   = var.enable_cluster_resources ? module.gke[0].workload_identity_pool : null
}
```
