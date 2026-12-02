# `modules/aws/pod-identity`

- **담당:** EKS / **리뷰(부담당):** CI/CD
- **적용 단계:** Phase 2 (`enable_cluster_resources = true`)
- IRSA(OIDC) 대신 EKS Pod Identity (`pods.eks.amazonaws.com` 신뢰, `sts:TagSession` 포함)

## 역할 6종 (팀 README 기준)

| 키 | 이름 (`modules/naming`) | 서비스 계정 (기본값) | 권한 |
| --- | --- | --- | --- |
| `lbc` | `names.pod_identity_lbc` | `kube-system/aws-load-balancer-controller` | LBC 공식 정책 (`policies/lbc.json`) |
| `karpenter` | `names.pod_identity_karpenter` | `kube-system/karpenter` | Karpenter v1 공식 정책 + SQS 읽기 |
| `eso` | `names.pod_identity_eso` | `external-secrets/external-secrets` | `eso_secret_prefixes` 시크릿 읽기 |
| `db_backup` | `names.pod_identity_db_backup` (`...-iam-dbbackup`) | `vetcore-prod/vetcore-db-backup` | 없음 (GCP WIF 가 이 역할을 신뢰) |
| `monitoring` | `names.pod_identity_monitoring` | `monitoring/kube-prometheus-stack-grafana` | CloudWatch 지표·로그 읽기 (서울 + us-east-1) |
| `fluent_bit` | `names.pod_identity_fluent_bit` (`...-iam-fluentbit`) | `monitoring/aws-for-fluent-bit` | 앱 로그 그룹 쓰기 |

- EBS CSI 역할은 `modules/aws/eks` 에 있습니다 (애드온과 함께 연결해야 하고, 여기 두면 eks ↔ pod-identity 가 서로 참조하게 됨).
- 네임스페이스·서비스 계정은 gitops Helm values 와 정확히 같아야 합니다 (루트 `eks_*_namespace`, `eks_*_service_account`).

## 출력

`role_arns`(맵), `db_backup_role_arn`
