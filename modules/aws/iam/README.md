# `modules/aws/iam`

- **담당:** EKS / **리뷰(부담당):** CI/CD
- **적용 단계:** Phase 1 (`enable_cluster_resources` 와 무관하게 항상 생성)

## 만드는 것

| 리소스 | 이름 (`modules/naming`) | 붙는 정책 |
| --- | --- | --- |
| EKS 클러스터 역할 | `names.eks_cluster_role` (`...-sec-app-iam-eks-cluster`) | `AmazonEKSClusterPolicy` |
| ng-system 노드 역할 | `names.eks_node_role` (`...-sec-app-iam-eks-node`) | WorkerNode, CNI, ECR ReadOnly, SSM, ECR Public 읽기 |
| Karpenter 앱 노드 역할 | `names.karpenter_node_role` (`...-sec-app-iam-karpenter-node`) | WorkerNode, CNI, ECR ReadOnly, SSM |

- 이름은 모듈 안에서 `modules/naming` 을 호출해 받습니다 (`modules/aws/vpc` 와 같은 방식).
- 태그 11개는 `local.tags`(`var.*`)로 직접 붙입니다.
- 출력 ARN 은 정책 연결이 끝난 뒤 넘어가도록 `depends_on` 을 둡니다.

## 출력

`eks_cluster_role_arn`, `eks_node_role_arn`, `karpenter_node_role_arn`, `karpenter_node_role_name`

## 참고

팀 README 기준으로는 Karpenter SQS·EventBridge 도 이 모듈 범위지만, 위치가 아직 미정이라 지금은 `modules/aws/eks` 에 있습니다.
