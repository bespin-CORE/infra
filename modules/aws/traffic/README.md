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
