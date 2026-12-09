# `modules/gcp/gke`

- **담당:** EKS·GKE / **리뷰(부담당):** CI/CD
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:1cadc4464497ff90284c24f4251a589e1f0f16712b4a28cef8bfe099e0972435 -->

- **적용 단계:** Phase 2 (`enable_cluster_resources = true`). [gcp-prod 적용 순서](../../../envs/gcp-prod/README.md)에 따라 첫 적용은 `terraform apply -target=module.gke -target=module.iam` 으로 GKE 와 ESO Workload Identity 바인딩을 함께 생성합니다. 바인딩 생성이 완료된 뒤 ESO 를 설치하고, GitOps 부트스트랩으로 NEG 가 생성된 뒤 전체 `terraform apply` 를 실행합니다.

<!-- /coderabbit-ai-generated:v1 -->
- **선행:** `modules/gcp/vpc`(서브넷·보조 대역·Cloud NAT), `modules/gcp/iam`(노드 GSA)

GCP DR(Pilot Light) 대기 클러스터입니다. **최소 구성**과 **`modules/aws/eks` 와 같은 구조**(클러스터 + 시스템 노드 + 앱 노드)를 목표로 합니다.

## 만드는 것

| 구분 | 내용 |
| --- | --- |
| 클러스터 | GKE Standard, **존 1개**(`asia-northeast3-a`), 릴리스 채널(기본 REGULAR), 기본 노드 풀 제거, `deletion_protection` |
| 네트워크 | VPC-native(앱 서브넷 + `pods`·`services` 보조 대역), Dataplane V2(NetworkPolicy) |
| 접근 | 프라이빗 노드 + 프라이빗 엔드포인트(기본), Master Authorized Networks (`private_endpoint_enforcement_enabled = true`, 관리 VM + 노드·파드 대역만) |
| 인증 | Workload Identity (`<project>.svc.id.goog`), 노드는 `GKE_METADATA` |
| 로그·지표 | Cloud Logging(SYSTEM + WORKLOADS), Cloud Monitoring(SYSTEM), Managed Prometheus 끔 |
| 노드 `np-system` | 1대 고정, `node-role=system` 라벨, 테인트 토글(기본 끔), Shielded VM, COS_CONTAINERD, pd-balanced 30GB |
| 노드 `np-app` | Cluster Autoscaler `min 0 / max 6`(기본값), `node-role=app` 라벨, `node-role=app:NoSchedule` 테인트(기본 켬). 평시 0대 유지 |

만들지 않는 것: 노드 자동 프로비저닝(NAP), Karpenter·KEDA·Argo Rollouts·LB Controller·모니터링 스택 (gitops `platform/gcp` 는 Argo CD·ESO 만)

## EKS 와 대응

| AWS (`modules/aws/eks`) | GCP (이 모듈) |
| --- | --- |
| EKS 클러스터 (`...-pri-app-eks`) | GKE 클러스터 (`...-pri-app-gke`) |
| `ng-system` 관리형 노드 그룹 | `np-system` 노드 풀 |
| Karpenter NodePool (앱 노드) | `np-app` 노드 풀 (GKE Cluster Autoscaler `min 0 / max 6`) |
| `eks_ng_system_enabled` | `np_system_enabled` |
| `ng_system_taint` | `np_system_taint` |
| 엔드포인트 Private Only + 관리 EC2 SG → 443 | 프라이빗 엔드포인트 + Master Authorized Networks(관리 VM 대역) |
| Pod Identity | Workload Identity |
| vpc-cni NetworkPolicy | Dataplane V2 |
| metrics-server·EBS CSI 애드온 | 기본 내장 (HPA·PD CSI) |
| Fluent Bit → CloudWatch Logs | Cloud Logging (WORKLOADS) |
| IMDSv2 | `GKE_METADATA` + `disable-legacy-endpoints` |

## 이름

| 키 | 값 |
| --- | --- |
| 클러스터 | `...-pri-app-gke` (`vetcore-gcp-prod-pri-app-gke`) |
| 노드 풀 | `...-pri-app-np-system` / `...-pri-app-np-app` |
| 노드 GSA | `names.gcp_sa_gke_node` (iam 모듈에서 생성) |

`modules/naming` 에 GKE 키가 없어 같은 규칙으로 `locals.tf` 에서 조합합니다. naming 에 키를 추가하면 그쪽으로 옮깁니다.

## 입력 (다른 모듈에서)

- `module.vpc`: `network_self_link`, `app_subnet_self_link`, `gke_pods_range_name`, `gke_services_range_name`, `mgmt_subnet_cidr`, `app_subnet_cidr`
- `module.iam`: 노드 GSA 이메일 (권한: `roles/container.defaultNodeServiceAccount`, `roles/artifactregistry.reader`)
- 루트: `var.gcp_project_id`, `var.vpc_gke_pods_cidr` (`pods_cidr`)

## 노드 내리고 올리기

- `np-system`: 루트 `gke_np_system_enabled = false` → 0대. Cloud NAT(`vpc_enable_nat = false`)를 끄기 전에 먼저 내립니다.
- `np-app`: Cluster Autoscaler(`min 0 / max 6`)로 동작합니다. 평소 0대로 대기하며, DR 전환 시 **gitops `replicas 0 → 2`(피크 시 `4~6`) PR 머지만으로 노드가 자동 증설**됩니다(`terraform apply` 불필요). 복귀 때는 `replicas → 0` PR 머지 후 유휴 노드가 자동 축소됩니다.
- 클러스터 삭제: `gke_deletion_protection = false` 로 먼저 apply 한 뒤 삭제합니다.

## 루트 연결 예시 (`envs/gcp-prod/main.tf`)

```hcl
module "gke" {
  count  = var.enable_cluster_resources ? 1 : 0
  source = "../../modules/gcp/gke"

  # 공통 11개
  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "app"
  lifecycle_tag = var.lifecycle_tag
  part          = "k8s"

  gcp_project_id             = var.gcp_project_id
  network_self_link          = module.vpc.network_self_link
  subnet_self_link           = module.vpc.app_subnet_self_link
  pods_range_name            = module.vpc.gke_pods_range_name
  services_range_name        = module.vpc.gke_services_range_name
  mgmt_subnet_cidr           = module.vpc.mgmt_subnet_cidr
  app_subnet_cidr            = module.vpc.app_subnet_cidr
  pods_cidr                  = var.vpc_gke_pods_cidr
  node_service_account_email = module.iam.gke_node_sa_email

  np_system_enabled     = var.gke_np_system_enabled
  np_app_min_node_count = var.gke_np_app_min_node_count
  np_app_max_node_count = var.gke_np_app_max_node_count
  deletion_protection   = var.gke_deletion_protection
}
```

## 접속 (관리 VM 에서)

```bash
gcloud container clusters get-credentials <cluster_name> --zone <cluster_location> --internal-ip
```
