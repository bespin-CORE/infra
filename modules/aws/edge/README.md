# `modules/aws/edge`

외부 사용자가 들어오는 경로를 만듭니다.

```text
사용자 → Route 53 (bespin-core.cloud) → CloudFront (us-east-1 ACM) → VPC origin → 내부 ALB (서울 ACM, LBC 생성) → web 파드
                                          └ ALB 5xx → 503 공지 페이지 (traffic 모듈 notice 버킷, OAC)
```

## 관리 대상

| 구분 | 리소스 | 이름 (`modules/naming`) | 단계 |
| --- | --- | --- | --- |
| 인증서 | ACM (서울, ALB용) + DNS 검증 | `acm_alb` | 1차 |
| 인증서 | ACM (us-east-1, CloudFront용) + DNS 검증 | `acm_cf` | 1차 |
| 보안 그룹 | ALB SG (아웃바운드: VPC 안 web 파드 포트) | `alb_sg` | 1차 |
| 공지 페이지 | `notice/index.html` 업로드 + OAC | – | 1차 |
| CloudFront | VPC origin (→ 내부 ALB 443) | `cf_vpc_origin` | 2차 |
| CloudFront | 배포 (5xx → 공지 페이지, `/notice/*` → S3) | `cloudfront` | 2차 |
| 보안 그룹 | ALB SG 인바운드 443 ← CloudFront VPC origin 관리형 SG | – | 2차 |
| 공지 페이지 | notice 버킷 정책 (이 배포의 OAC 만 읽기, HTTP 거부) | – | 2차 |
| DNS | Alias A·AAAA (apex, www) → CloudFront | – | 2차 |

- ALB 는 이 모듈이 만들지 않습니다. gitops `overlays/aws-prod/ingress.yaml` 을 보고 LBC 가 만들고, 이 모듈은 이름(`alb`)으로 조회만 합니다.
- Route 53 호스팅 영역은 콘솔로 만든 것을 `data` 로 조회만 합니다 (지우면 도메인 NS 위임이 깨짐).
- 503 공지 버킷은 `modules/aws/traffic` 이 만들고, 이 모듈은 OAC·버킷 정책·파일만 연결합니다.

## 2단계 apply

CloudFront 는 ALB 가 있어야 만들 수 있어서 두 번에 나눕니다.

1. `edge_create_cloudfront = false` (기본값) 로 apply → ACM 2개 발급(검증 1~5분), ALB SG, 공지 파일
2. gitops Ingress 배포 → LBC 가 내부 ALB `vetcore-aws-prod-pri-web-alb` 생성 (Ingress 가 SG 를 이름, 인증서를 `tls.hosts` 로 찾음)
3. `edge_create_cloudfront = true` 로 apply → VPC origin, CloudFront, ALB SG 인바운드, 공지 버킷 정책, Alias 레코드

ALB 가 없는데 `true` 로 plan 하면 `reading ELBv2 Load Balancers: couldn't find resource` 로 실패합니다.

2차 apply 전 확인 (이 모듈은 ALB 를 이름으로만 찾고, 리스너·타깃 상태는 보지 않음):

```bash
aws elbv2 describe-load-balancers --names vetcore-aws-prod-pri-web-alb --query 'LoadBalancers[0].State.Code'   # active
aws elbv2 describe-target-health --target-group-arn <Ingress 타깃 그룹 ARN> --query 'TargetHealthDescriptions[].TargetHealth.State'   # healthy
```

Alias 레코드는 ALB SG 인바운드(CloudFront → 443)와 공지 버킷 정책이 끝난 뒤에 만들어집니다 (`depends_on`).
같은 이름 레코드가 영역에 이미 있으면 덮어쓰지 않고 실패합니다 (`allow_overwrite = false`).

## 끄기·삭제 순서

`edge_create_cloudfront = false` 는 롤백이 아니라 **철거**입니다. Alias 레코드가 지워져 도메인이 응답하지 않습니다.
(이전 레코드를 복구하지 않음. 2026-12 기준 영역에는 NS·SOA 만 있어 복구할 값도 없음)

모듈 전체를 지울 때는 LBC 가 만든 ALB 가 ALB SG 를 쓰고 있으므로 순서를 지킵니다.

1. `edge_create_cloudfront = false` → apply (Alias·CloudFront·VPC origin 삭제)
2. gitops Ingress 삭제 → LBC 가 ALB 삭제 (`aws elbv2 describe-load-balancers` 로 사라졌는지 확인)
3. edge 모듈 제거 → apply (ALB SG·ACM 삭제. ALB 가 남아 있으면 SG 삭제가 멈춤)

## gitops Ingress 와 맞춰야 하는 값

| Ingress 어노테이션·필드 | 이 모듈 |
| --- | --- |
| `alb.ingress.kubernetes.io/load-balancer-name` | `names.alb` (`pri-web-alb`) 로 조회 |
| `alb.ingress.kubernetes.io/security-groups` | `names.alb_sg` (`pri-web-sg-alb`) |
| `alb.ingress.kubernetes.io/scheme: internal` | VPC origin 전용 (인터넷에 직접 열지 않음) |
| `alb.ingress.kubernetes.io/listen-ports: HTTPS 443` | VPC origin `https-only` 443 |
| `spec.tls.hosts` | 서울 ACM 도메인 (`alb_san_prefixes`: www, health-aws) |

## 설계 메모

- CloudFront → ALB 는 HTTPS 이고 ALB DNS 이름은 인증서에 없으므로, origin request policy 를 관리형 `AllViewer` 로 두어 Host 헤더(`bespin-core.cloud` 등)를 ALB 로 넘깁니다. CloudFront 는 Host 기준으로 ALB 인증서를 검증합니다.
- `aws_s3_object` 는 객체 태그 한도(10개) 때문에 11개 공통 태그 대신 provider 기본 태그 9개만 붙습니다 (`tflint-ignore`).
- 아직 없는 것 (후속): WAF(`waf_web_acl`, 로그 버킷은 traffic 에 있음), CloudFront 액세스 로그(traffic logs 버킷 `cloudfront/`), Route 53 헬스체크·알람(DR).
