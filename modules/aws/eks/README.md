# `modules/aws/eks`

- **담당:** EKS / **리뷰(부담당):** CI/CD
- **적용 단계:** Phase 2 (`enable_cluster_resources = true`). 첫 적용은 `terraform apply -target=module.eks` 권장

## 만드는 것

| 구분 | 내용 |
| --- | --- |
| 클러스터 | EKS 1.35, API 인증 모드, `bootstrap_self_managed_addons = false`, 엔드포인트 Private Only(기본), `deletion_protection` |
| 로그 | `/aws/eks/<클러스터>/cluster`(컨트롤 플레인), `/aws/eks/<클러스터>/application`(Fluent Bit) |
| 노드 | `ng-system` 관리형 노드 그룹 + 시작 템플릿(IMDSv2, gp3 암호화, `name_prefix` + `create_before_destroy`), `node-role=system` 라벨·테인트(토글) |
| 애드온 | vpc-cni(NetworkPolicy), kube-proxy, coredns, eks-pod-identity-agent, metrics-server, aws-ebs-csi-driver |
| 애드온 분산 | coredns·metrics-server·EBS CSI 컨트롤러 복제본 2개를 시스템 노드 2대에 1개씩 강제 분리(`system_pod_spread`, `DoNotSchedule`). 시스템 노드가 1대뿐이면 두 번째 복제본은 `Pending`으로 대기 |
| EBS CSI 역할 | `...-sec-app-iam-ebscsi` (`AmazonEBSCSIDriverPolicy`). 애드온에 Pod Identity 로 직접 연결. pod-identity 모듈에 두면 서로 참조하게 되어 여기에 둠 |
| 접근 | 관리 EC2 역할 + `admin_principal_arns` 에 ClusterAdmin Access Entry, Karpenter 노드 EC2_LINUX Access Entry, 관리 EC2 SG → API 443 |
| Karpenter | 중단 처리 SQS(`names.karpenter_sqs`) + EventBridge 규칙 4개, 클러스터 SG `karpenter.sh/discovery` 태그 |

## 이름

| 키 | 값 |
| --- | --- |
| 클러스터 | `names.eks_cluster` (`...-pri-app-eks`) |
| SQS | `names.karpenter_sqs` (`...-sec-app-sqs-karpenter`) |
| 노드 그룹 / 시작 템플릿 / 노드 EC2 | `...-pri-app-ng-system` / `...-pri-app-lt-ng-system` / `...-pri-app-ec2-system` |
| EventBridge 규칙 | `...-sec-app-evb-karpenter-<spot·rebalance·state·health>` |

`modules/naming` 에 없는 이름(노드 그룹·시작 템플릿·EventBridge)은 같은 규칙으로 `locals.tf` 에서 조합합니다. naming 에 키를 추가하면 그쪽으로 옮깁니다.

## 입력 (다른 모듈에서)

`module.iam` 역할 ARN 3개, `module.vpc` 의 `private_app_subnet_ids`·`mgmt_sg_id`·`mgmt_iam_role_arn`

## 노드 내리고 올리기

루트 `eks_ng_system_enabled = false` → 노드 0대. NAT 를 끄기 전에 먼저 노드를 내려야 하며, 루트 `guards.tf` 가 노드가 남아 있으면 `vpc_enable_nat = false` plan 을 막습니다.
