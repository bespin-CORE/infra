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
| CloudFront | 배포 (5xx → 공지 페이지: 500·502·503 캐시 1초, 504 10초 / `/notice/*` → S3 / `/resources/*` 엣지 캐시) | `cloudfront` | 2차 |
| CloudFront | 캐시 정책 `/resources/*` (Host·쿼리만 캐시 키, 쿠키 제외) | – (prefix + `-pub-web-cp-static`) | 2차 |
| 보안 그룹 | ALB SG 인바운드 443 ← CloudFront VPC origin 관리형 SG | – | 2차 |
| 공지 페이지 | notice 버킷 정책 (이 배포의 OAC 만 읽기, HTTP 거부) | – | 2차 |
| DNS | Alias A·AAAA (apex, www, health-aws) → CloudFront. health-aws 는 Route 53 헬스체크 전용 이름이라 단순 Alias 로 둠 (failover 레코드로 바꾸면 전환 뒤 GCP 를 검사하게 됨). `create_apex_www_alias = false` 면 apex·www 는 만들지 않음 (aws/traffic failover 레코드가 맡음) | – | 2차 |
| WAF | Web ACL (us-east-1, `CLOUDFRONT`) + S3 로그 설정, 배포에 연결 | `waf_web_acl` | 1차 (연결은 2차) |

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

## DR failover 레코드로 넘기기 (`create_apex_www_alias`)

Route 53 은 같은 이름·타입에 단순 레코드와 failover 레코드를 같이 둘 수 없습니다.
그래서 apex·www 를 aws/traffic 의 failover 레코드(apex Primary → CloudFront / Secondary → GCP LB, www → apex Alias)로 넘길 때는
이 모듈이 만든 apex·www Alias 를 먼저 지워야 합니다. 한 번의 apply 로 하면 삭제·생성 순서가 보장되지 않아 두 번에 나눕니다.

1. 조용한 시간에 진행 (두 apply 사이 수 분 동안 apex·www 가 응답하지 않음)
2. `create_apex_www_alias = false` 로 바꾼 뒤 `terraform apply -target=module.edge` → apex·www A·AAAA 삭제
3. 바로 이어서 전체 apply → traffic 의 failover 레코드 생성
4. 확인: `dig +short bespin-core.cloud`, `curl -I https://www.bespin-core.cloud`

- 레코드가 없는 동안 조회한 리졸버는 "없음" 응답을 SOA 의 negative TTL(기본 900초) 동안 캐시합니다. 영향을 줄이려면 15분 이상 전에 SOA TTL 을 낮춰 둡니다.
- CloudFront 대체 도메인·인증서는 그대로라 배포 변경은 없습니다.
- 되돌릴 때는 반대 순서 (traffic failover 레코드 삭제 → `create_apex_www_alias = true` apply).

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
- 아직 없는 것 (후속): CloudFront 액세스 로그(traffic logs 버킷 `cloudfront/`), Route 53 헬스체크·알람(DR).

## 운영 도구 내부 진입 (`ops.tf`, B안)

Grafana·Argo CD 같은 운영 도구는 CloudFront 를 거치지 않고 **VPC 안에서만** 접속합니다.

```text
관리 EC2(SSM)·VPN → *.ops.bespin-core.cloud (PHZ, VPC 안에서만 조회) → 운영 내부 ALB (LBC 생성) → 운영 도구 파드
```

| 리소스 | 이름 | 단계 |
| --- | --- | --- |
| PHZ (VPC 연결) | `ops.bespin-core.cloud` | 1차 |
| ACM (서울) + 공개 영역 DNS 검증 | `*.ops.bespin-core.cloud`, 태그 `...-pub-cmn-acm-ops` | 1차 |
| 운영 ALB SG (443 ← 관리 EC2 SG·`ops_allowed_cidrs`, → VPC 안 3000·8080) | `vetcore-aws-prod-pri-cmn-sg-alb-ops` | 1차 |
| PHZ 와일드카드 `*.ops` → 운영 ALB Alias | – | 2차 (`edge_create_ops_dns = true`) |

이름: naming tier 는 `web`·`app`·`db`·`cmn` 만 허용이라 운영 도구는 `cmn` + 접미사 `-ops` 로 조합합니다 (naming 키 추가는 후속).

gitops 운영 Ingress 에 맞출 값:

| 어노테이션·필드 | 값 |
| --- | --- |
| `alb.ingress.kubernetes.io/group.name` | 운영 Ingress 끼리 같은 값 (ALB 1개 공유) |
| `alb.ingress.kubernetes.io/load-balancer-name` | `vetcore-aws-prod-pri-cmn-alb-ops` (32자) |
| `alb.ingress.kubernetes.io/security-groups` | `vetcore-aws-prod-pri-cmn-sg-alb-ops` |
| `alb.ingress.kubernetes.io/manage-backend-security-group-rules` | `"true"` (**필수**: SG 를 직접 지정하면 이 값이 있어야 LBC 가 노드·파드 쪽 인바운드 규칙을 추가함. 없으면 ALB → 파드가 막혀 타깃 unhealthy) |
| `alb.ingress.kubernetes.io/target-type` | `ip` (**필수**: 운영 ALB SG 아웃바운드는 파드 포트 3000·8080 만 허용. 기본값 `instance` 는 NodePort 로 가서 실패하고 ClusterIP 서비스는 대상이 될 수 없음) |
| `alb.ingress.kubernetes.io/scheme` | `internal` |
| `alb.ingress.kubernetes.io/listen-ports` | `[{"HTTPS": 443}]` |
| `alb.ingress.kubernetes.io/healthcheck-path` | Grafana `/api/health`, Argo CD `/healthz` (권장: 기본 `/` 는 Grafana 가 302 로그인 리다이렉트를 줘서 unhealthy 가능) |
| `spec.tls.hosts`, `spec.rules.host` | `grafana.ops.bespin-core.cloud` 등 (인증서는 `*.ops` 로 자동 탐색) |

`manage-backend-security-group-rules`·`target-type: ip` 는 `ops.tf` 의 SG 설계(아웃바운드는 Terraform, 파드 쪽 인바운드는 LBC)가 전제로 하는 값이라
컨트롤러 기본값이 바뀌어도 Ingress 에 명시합니다. 운영 도구 포트가 3000·8080 이 아니면 `ops_target_ports` 를 함께 바꿉니다.

**Argo CD 백엔드 프로토콜**: argocd-server 는 기본적으로 자체 TLS(HTTPS)로 응답합니다. ALB 가 HTTP 로 붙으면 HTTPS 로 리다이렉트(307)해
브라우저는 무한 리다이렉트, `/healthz` 헬스체크는 unhealthy 가 됩니다. 둘 중 하나를 고릅니다.

| 방법 | 설정 위치 | 값 |
| --- | --- | --- |
| A. Argo CD 를 HTTP 로 (권장) | gitops `platform/aws/argocd/values.yaml` | `configs.params."server.insecure": true` (TLS 는 ALB 의 ACM `*.ops` 에서 종료, Ingress 는 Grafana 와 동일) |
| B. ALB → Argo CD 를 HTTPS 로 | **Argo CD Ingress 에만** | `alb.ingress.kubernetes.io/backend-protocol: HTTPS`, `alb.ingress.kubernetes.io/healthcheck-protocol: HTTPS` |

B 의 어노테이션은 그 Ingress 의 경로에만 적용되므로 Grafana Ingress 에는 넣지 않습니다 (Grafana 는 HTTP).

**운영 ALB 확인 (2차)**: `edge_create_ops_dns = true` 일 때 Terraform 은 이름으로 찾은 운영 ALB 가
internal·같은 VPC·운영 ALB SG 부착 조건을 지키는지 확인하고, 아니면 plan 을 실패시킵니다 (와일드카드 레코드 미생성).
1차 apply 로 운영 ALB SG 가 먼저 있어야 plan 단계에서 확인됩니다 (SG 가 없으면 확인이 apply 단계로 미뤄짐).

**운영 ALB 를 지우거나 다시 만들 때**: `edge_create_ops_dns = true` 상태에서 운영 ALB 가 없어지면 다음 aws-prod plan 전체가
`couldn't find resource` 로 실패해 다른 변경까지 막힙니다. 먼저 `edge_create_ops_dns = false` 로 apply 한 뒤 작업합니다.

**운영 경로 철거 순서**: ① `edge_create_ops_dns = false` apply (와일드카드 삭제) → ② gitops 운영 Ingress 삭제 (LBC 가 운영 ALB 삭제)
→ ③ 운영 ALB SG·PHZ·ACM 제거 apply. 운영 ALB 가 남아 있으면 운영 ALB SG 삭제가 실패합니다.

순서: 1차 apply → 운영 Ingress 배포(운영 ALB 생성) → `edge_create_ops_dns = true` 로 2차 apply.
운영 도구가 늘어도 Ingress `host` 만 추가하면 되고 와일드카드 레코드는 그대로입니다.

## WAF (`waf.tf`)

```text
사용자 → CloudFront [WAF Web ACL, us-east-1] → VPC origin → 내부 ALB → web 파드
                       └ 규칙에 걸린 요청 로그 → traffic 모듈 aws-waf-logs-* 버킷 (us-east-1)
```

| 우선순위 | 규칙 | 내용 | WCU |
| --- | --- | --- | --- |
| 5 | `AllowLoadTestSource` | 부하 테스트(k6) 출발지 허용. `waf_exempt_cidrs` 가 있을 때만 생김 | 소량 |
| 10 | `AWSManagedRulesAmazonIpReputationList` | 알려진 악성 IP·봇 | 25 |
| 20 | `RateLimitPerIp` | IP 하나당 요청 수 제한 (`/notice/*` 제외) | 소량 |
| 21 | `RateLimitTotal` | 전체(모든 IP 합계) 요청 수 제한, 전체 용량 보호 (`/notice/*`·정적 경로·`/dr-health` 제외) | 소량 |
| 30 | `AWSManagedRulesCommonRuleSet` | OWASP 일반 (XSS, LFI, 본문 8KB 초과 등) | 700 |
| 40 | `AWSManagedRulesKnownBadInputsRuleSet` | Log4Shell 등 알려진 공격 패턴 | 200 |
| 50 | `AWSManagedRulesSQLiRuleSet` | SQL 인젝션 | 200 |
| 60 | `AWSManagedRulesUnixRuleSet` | OS 명령 주입 (`;whoami` 같은 셸 명령, 쿼리·본문·헤더) | 100 |

### 요청 수 제한 (priority 20·21)

관리형 규칙은 요청 **내용**만 보므로, 정상 형태의 대량 요청(로그인 무차별 대입, 반복 조회, 과부하)은 요청 수 제한 규칙으로 막습니다.

| 변수 (root `edge_` 접두사) | 기본 | 설명 |
| --- | --- | --- |
| `waf_rate_limit_mode` | `count` | `count`: 집계·로그만, `block`: **429 대기 페이지**로 차단. 관리형 규칙(`waf_mode`)과 따로 바꿈 |
| `waf_rate_limit_window_sec` | `60` | 요청 수를 세는 구간(초). 60·120·300·600 |
| `waf_rate_limit_per_ip` | `300` | IP 하나당 한도(60초). 페이지 한 번에 요청 4~5건, 활발한 사용자 1명 약 100건/분 + 한 IP 뒤 여러 명 여유 |
| `waf_rate_limit_total` | `72000` | 전체 한도(60초) = 1,200 RPS. `/notice/`·`/resources/`·`/webjars/`·`/dr-health` 는 세지 않음(동적 요청 기준 = k6 측정과 같음). k6 18차(12/12): large 노드 구성에서 ramp·spike·45분 유지 모두 통과한 운영 목표, 한계는 약 1,300 RPS. GCP 는 미측정이라 같은 값을 쓰되 GCP 실측(k6 2차) 뒤 확인 |
| `waf_login_rate_limit` · `waf_login_rate_limit_window_sec` | `20` · `300` | `POST /login` 을 IP 하나당 5분에 20번까지(priority 22). URI를 URL 디코딩한 뒤 비교해 `/%6cogin`·`/log%69n`도 같은 로그인 한도에 집계. 비밀번호 대입 방어, 모드는 `waf_rate_limit_mode` 와 같음 |

- 기본 한도는 부하 테스트(k6)가 확실히 넘도록 둔 임시 값입니다. count 모드에서 규칙별 걸린 수를 보고 확정합니다.
- 진행 순서: count 로 부하 테스트(용량·알람·로그) → 한도 확정 → `block` 으로 짧게 동작 확인(429·대기 페이지) → 다시 `count` 로 두고 평소 트래픽으로 오탐 분석 → `block` 전환 (DR 리허설 뒤, 결정 Q45)
- **429 대기 페이지**: WAF 응답 본문은 최대 4KB 라 디자인 페이지(6KB 넘음)를 직접 넣지 못합니다.
  WAF 는 작은 응답(`notice/busy-waf.html`)만 주고, 그 안의 스크립트가 `/notice/busy.html`(S3, 5xx 공지와 같은 디자인)을 불러와 **같은 주소에서** 화면을 바꿉니다. 응답 코드는 429 그대로이고, "다시 시도" 버튼은 원래 주소를 다시 불러옵니다.
  차단 모드는 WAF 로그와 `notice_bucket_name`이 모두 필요합니다. 해제 시간은 요청량에 따라 달라지므로 고정된 복구 시간을 안내하지 않습니다. 전체 한도에서는 `/dr-health`를 정확히 일치하는 경로로 제외해 트래픽 제한이 DR 장애 경보를 유발하지 않게 합니다.
  그래서 `/notice/*` 요청은 요청 수에 넣지 않습니다 (대기 페이지까지 막히지 않게).
- 앱 자체의 429(예약 동시 처리 초과)는 WAF 와 상관없이 앱 화면이 그대로 나옵니다.

### 부하 테스트 예외 (priority 5)

- `waf_exempt_cidrs`(root `edge_waf_exempt_cidrs`, 기본 빈 목록)에 k6 출발지 IPv4 CIDR 을 넣으면 IP 세트와 allow 규칙이 생깁니다. allow 는 평가를 끝내므로 그 IP 는 요청 수 제한·관리형 규칙 어디에도 걸리지 않습니다.
- 공개 레포라 IP 는 커밋하지 않고 `-var`·tfvars 로만 넘깁니다(변수 `sensitive`, plan 출력에도 가려짐).
- 429·대기 페이지를 k6 로 확인할 때는 빈 목록으로 apply 해서 예외를 잠시 뺍니다.
- 예외 IP 요청은 전체 한도(`RateLimitTotal`)에도 세지 않으니, 전체 한도는 k6 를 뺀 실사용 트래픽 기준입니다.

`waf_mode` (root `edge_waf_mode`):

| 값 | 관리형 규칙 그룹 | 용도 |
| --- | --- | --- |
| `count` (기본) | `override_action { count }` | 차단 없이 집계·로그만. 오탐 확인 기간 |
| `block` | `override_action { none }` (그룹 기본 동작 = 차단) | 오탐 확인 후 전환 |

- 로그는 규칙에 걸린 요청(BLOCK·COUNT)만 남기고, `authorization`·`cookie` 헤더는 가립니다.
- 로그 경로: `s3://aws-waf-logs-.../AWSLogs/<계정>/WAFLogs/us-east-1/<Web ACL 이름>/...` (버킷 정책은 traffic 모듈)
- 로그 on/off 는 root 에서 `traffic_enable_waf_bucket` 로 정해집니다 (`waf_logging_enabled`). `block` 은 로그가 켜져 있을 때만 허용합니다 (validation).
- 지표: CloudWatch (us-east-1) `AWS/WAFV2`, 규칙별 `metric_name` = `<Web ACL 이름>-<규칙>`
- 요청 샘플(sampled requests)은 끕니다. 샘플에는 `redacted_fields` 가 적용되지 않아 `authorization`·`cookie` 값이 그대로 보이기 때문입니다.
  콘솔 WAF 화면의 "Sampled requests" 는 비어 있는 게 정상이고, 요청 내용은 S3 로그(가림 적용)로 봅니다.
- CloudFront 배포가 없으면(`create_cloudfront = false`) Web ACL 만 만들고, 배포가 생기면 `web_acl_id` 로 연결됩니다.

**count 모드의 한계 (규칙 그룹 단위 count)**: `override_action { count }` 는 그룹 안에서 **처음 걸린 규칙 하나만** 기록하고 그 그룹 평가를 멈춥니다.
정상 요청이 그룹 안 규칙 A·B 에 모두 걸리면 로그에는 A 만 보입니다. A 만 예외(`rule_action_override` count)로 두고 block 으로 바꾸면 B 가 그 요청을 차단합니다.
그래서 예외 규칙을 추가했으면 **block 전환 전에 count 로 다시 한 번 확인**합니다 (예외 추가 → count 기간 재확인 → block).

**block 전환 전 확인**: count 기간(1~2주)에 정상 요청이 걸린 규칙을 찾습니다.
특히 `CommonRuleSet` 의 `SizeRestrictions_BODY`(본문 8KB 초과)는 파일 업로드·큰 JSON API 를 막을 수 있습니다.
오탐 규칙은 해당 규칙만 `rule_action_override` 로 count 로 두는 방식으로 후속 PR 에서 조정합니다.

| 확인할 것 | 방법 |
| --- | --- |
| 규칙별 건수 (기간 전체) | CloudWatch (us-east-1) `AWS/WAFV2` → `CountedRequests`, 차원 `WebACL`·`Rule`=`metric_name` |
| 어떤 요청이 걸렸는지 | S3 WAF 로그 (`terminatingRuleId`, `nonTerminatingMatchingRules[].ruleId`, `ruleGroupList[]`) |
| 로그가 쌓이는지 | apply 후 S3 `AWSLogs/<계정>/WAFLogs/` 에 객체가 생기는지 (걸린 요청이 있을 때만 생김) |

```bash
# 규칙별 COUNT 건수 (일 단위, 최근 14일) — 기간 전체 건수는 샘플이 아니라 지표로 봄
aws cloudwatch get-metric-statistics --region us-east-1 --namespace AWS/WAFV2   --metric-name CountedRequests   --dimensions Name=WebACL,Value=<Web ACL 이름> Name=Rule,Value=<metric_name>   --start-time <14일 전 ISO8601> --end-time <지금 ISO8601> --period 86400 --statistics Sum
```
