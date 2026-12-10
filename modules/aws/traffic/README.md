# `modules/aws/traffic`

CloudFront 입구 계층과 연동되는 **S3 스토리지 및 수명주기(Lifecycle)** 리소스를 관리하는 모듈입니다.

## 관리 대상 리소스

1. **서울 통합 로그 버킷 (`ap-northeast-2`)**
   * 대상: `cloudtrail/` (365일), `alb/` (180일), `vpc-flow/` (180일), `cloudfront/` (180일)
   * 버전 관리 비활성화(`Disabled`) + Prefix별 만료 + 미완료 멀티파트 업로드 7일 정리
   * CloudTrail, VPC Flow·CloudFront v2(`delivery.logs.amazonaws.com`), ALB 액세스 로그 쓰기 버킷 정책 포함
   * **CloudTrail 트레일** (`names.cloudtrail` = `vetcore-aws-prod-sec-cmn-trail`): 모든 리전 + 글로벌 서비스 이벤트, 관리 이벤트 읽기·쓰기 전체, 로그 파일 무결성 검증. `cloudtrail/` 경로로 기록하며 버킷 정책 적용 후 생성됩니다
2. **`us-east-1` CloudFront WAF 로그 버킷 (`aws-waf-logs-*`)**
   * `SSE-S3`(`AES256`) + 버전 관리 비활성화 + 180일 만료 + 미완료 멀티파트 7일 정리
   * `delivery.logs.amazonaws.com` (`us-east-1` WAF Vended Logs `arn:aws:logs:us-east-1:...`) 쓰기 정책 포함
3. **`us-east-1` 503 장애 공지 정적 페이지 버킷**
   * 버전 관리 활성화(`Enabled`) + 현재 버전 만료 금지 + 이전 버전 30일 정리 + 삭제 마커·멀티파트 정리
   * 추후 CloudFront 배포 및 OAC 구성 시 OAC 읽기 권한 버킷 정책을 추가 연결합니다.

4. **Route 53 헬스체크 · DR failover 레코드 (`dns.tf`, Q39)**
   * 알람용 헬스체크 `…-pub-web-r53-hc-alarm`: `health-aws.<도메인>/dr-health` HTTPS 30초 × 3회, 레코드 미부착 → ⑤ us-east-1 CloudWatch 알람 대상 (`create_alarm_health_check`).
     밤 teardown 때는 `alarm_health_check_enabled = false`로 **disabled**만 바꿈 (지우면 ID가 바뀌어 ⑤ 알람의 `HealthCheckId` 차원이 끊김). 순서는 envs/aws-prod README "NAT 끄기·켜기 순서"
   * 알람 `…-pub-web-r53-hc-alarm-status` (us-east-1, `aws.us_east_1` provider): `AWS/Route53` `HealthCheckStatus` 1분 Minimum < 1 이 3번 연속이면 ALARM, 지표 없음은 `notBreaching` (teardown 때 disabled 로 지표가 끊겨도 울리지 않음).
     `alarm_sns_topic_arn`(us-east-1)이 있으면 ALARM·OK 를 그 주제로 보내고, `null` 이면 알람만 만들고 `actions_enabled = false`. `create_alarm_health_check = true` 일 때만 생성
   * 전환용 헬스체크 `…-pub-web-r53-hc-primary`: apex Primary 에 부착, **항상 `disabled = true`** (항상 정상 → 자동 전환 없음). 전환 때 `invert_healthcheck` 만 true → 항상 비정상 → Secondary
   * `enable_failover_dns = true`: apex A Primary(CloudFront Alias) / Secondary(GCP LB IP, TTL 60), `www` → apex Alias, `dr.` → GCP LB (전환 전 시험)
   * AAAA 는 만들지 않음 (GCP LB IPv4 전용, 전환 뒤 IPv6 로 AWS 에 남는 경로 방지)
   * GCP Certificate Manager DNS 인증 CNAME (`gcp_cert_dns_auth_records`, failover 와 별개로 먼저 등록 가능)

## Route 53 · DR failover 운영

### 처음 켜기 (apex·www 를 edge 단순 Alias → failover 레코드로)

Route 53 은 같은 이름·타입에 단순 레코드와 failover 레코드를 같이 둘 수 없어 apply 를 두 번에 나눕니다.
(edge README "DR failover 레코드로 넘기기"와 같은 절차)

1. tfvars: `traffic_gcp_lb_ip`, `traffic_gcp_cert_dns_auth_records`, `traffic_create_alarm_health_check = true` 를 먼저 넣고 apply 해도 됨 (레코드 충돌 없음)
2. SOA 확인, 필요하면 15분 이상 전에 negative TTL 낮추기 (기본 900초)
   `aws route53 list-resource-record-sets --hosted-zone-id <영역 ID> --query "ResourceRecordSets[?Type=='SOA']"`
3. 조용한 시간에 tfvars `traffic_enable_failover_dns = true` →
   `terraform apply -target=module.edge` (edge 의 apex·www A·AAAA 삭제) → 바로 이어서 전체 apply (failover·www·dr 레코드 생성)
4. 확인: `dig +short bespin-core.cloud`, `curl -I https://www.bespin-core.cloud`, `curl -I https://dr.bespin-core.cloud`

### DR 전환 (지휘 ① 승인 후)

실수 방지를 위해 두 값을 **같이** 넣어야 plan 이 통과합니다. tfvars 에는 저장하지 않습니다.

```bash
make plan DIR=envs/aws-prod OUT=switch.tfplan \
  EXTRA="-var=enable_cluster_resources=true -var=traffic_dr_failover_active=true -var=traffic_dr_failover_confirm=SWITCH-TO-GCP"
# 기대 plan: 0 to add, 2 to change, 0 to destroy
#   - aws_route53_health_check.failover  invert_healthcheck false → true   (AWS 리소스 변경은 이것 하나)
#   - terraform_data.dr_switch_guard     input false → true                 (state 전용, AWS 변경 없음)
terraform -chdir=envs/aws-prod apply switch.tfplan
```

- `dr_failover_active = true` 만 넣으면 `dr_switch_guard` precondition 으로 plan 실패
- 전환 상태에서 다른 apply 를 할 때도 같은 두 `-var` 를 붙여야 함 (빠뜨리면 plan 에 invert true → false = 복귀가 보임)
- 복귀: 두 `-var` 없이 plan → 위와 반대로 2 change(헬스체크 invert true → false, 가드 input true → false) 확인 후 apply. AWS 리소스 변경은 헬스체크 하나뿐이어야 함
- 콘솔에서 헬스체크를 직접 바꾸면 다음 plan 에 drift 로 보임 (drift.yml 로 확인)
