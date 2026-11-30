<!--
제목: 커밋 메시지 형식 (예: infra(aws): EKS 노드그룹 추가)
public 레포입니다. 계정 ID·ARN·엔드포인트·IP·키·Notion URL은 적지 않습니다.
destroy·replace(forces replacement)가 있으면 아래 경고 줄에 리소스 이름을 적고, 없으면 줄을 지웁니다.
-->

> ⚠️ **destroy / replace**: 

## 요약
<!-- 1~3줄 -->

Closes #

## 대상
- 루트: [ ] `bootstrap/aws` [ ] `bootstrap/gcp` [ ] `envs/aws-prod` [ ] `envs/gcp-prod`
- 바꾼 모듈: `modules/<cloud>/<area>` (예: `modules/aws/traffic`)
- Phase: [ ] 1 [ ] 2 [ ] 무관 (aws `enable_cloudfront`·`enable_failover_dns`·`use_vpc_origin_sg`, gcp `enable_cluster_resources`)
- AWS↔GCP로 넘기는 값(tfvars·`TF_VAR_`)이 바뀌면 상대 클라우드 담당에게 알림: [ ] 해당 없음 [ ] 알림
- [ ] 리뷰어로 부담당 지정 (destroy·replace가 있으면 추가 승인자도 지정)
- [ ] DR 설정 · DNS(Route 53 레코드·헬스체크) · state/backend · IAM 포함 → 추가 승인자 지정 권장 (필수 승인은 1명)

## 변경 내용
<!-- 무엇을, 왜. 콘솔에서 먼저 만든 리소스를 import하는 경우 그렇다고 적습니다 -->
-

## Terraform plan 요약
<!-- 전체 plan은 붙이지 않습니다. 민감 값은 **** -->
```
Plan: 0 to add, 0 to change, 0 to destroy

추가:
변경:
삭제·교체:
```

## 검증
- [ ] `make check` 통과 (fmt · common_variables 해시 · 4루트 validate · tflint)
- [ ] `make plan-aws` / `make plan-gcp PHASE=?` 결과를 위 요약에 반영
- [ ] tfvars·커밋 대상에 시크릿 없음

## 비용 · 위험도 · 롤백
- 월 비용 변화: 없음 / 약 $__ 증가 (근거: )
- 위험도: 낮음 / 중간 / 높음
- 롤백 방법: <!-- 예: revert PR → plan 확인 → apply -->

## 리뷰 체크
- [ ] 필수 태그·라벨 포함 (네이밍·태그 규칙 문서), GCP 라벨 소문자
- [ ] `0.0.0.0/0`은 LB 80·443 외에 없음, DB 퍼블릭 접근 없음
- [ ] 다른 파트 모듈을 건드리지 않음 (건드렸으면 그 담당도 리뷰어로)
- [ ] 컨트롤러가 만드는 리소스(LBC ALB, GKE NEG)는 `data` 조회만

## apply 기록
<!-- main rebase → plan 재확인 → 승인 (승인 뒤 push하면 승인이 풀림) → 팀 채널 "apply 시작: <루트>" (같은 클라우드 루트는 한 번에 한 명) → 승인된 SHA로 `plan -out=apply.tfplan` → `apply apply.tfplan` → 이 PR에 "apply 완료" 코멘트 → 바로 Squash Merge -->
- [ ] apply 완료 (작성자 1명만 실행)
