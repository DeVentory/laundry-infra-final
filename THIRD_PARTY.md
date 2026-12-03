# 사용한 오픈소스

| 이름 | 버전 | 라이선스 | 출처 | 용도 |
| --- | --- | --- | --- | --- |
| Valkey (valkey-server) | 7.2.13+dfsg1-0ubuntu0.1 | BSD-3-Clause (패키지 copyright 파일 확인) | Ubuntu 24.04 noble-updates/universe | 조회 캐시 |
| PostgreSQL (postgresql-16) | 16.15-0ubuntu0.24.04.1 | PostgreSQL License | Ubuntu 24.04 | 주 · 대기 DB |
| prometheus-postgres-exporter | 0.15.0-1ubuntu0.3 | Apache-2.0 | Ubuntu 24.04 | DB 지표 수집 |
| nginx | 1.24.0-2ubuntu7.21 | BSD-2-Clause | Ubuntu 24.04 | 리버스 프록시 |
| Node.js (nodejs) | 18.19.1+dfsg-6ubuntu5 | MIT | Ubuntu 24.04 | 앱 실행 |
| Prometheus | 2.45.3+ds-2ubuntu0.3 | Apache-2.0 | Ubuntu 24.04 | 지표 수집 · 저장 |
| prometheus-blackbox-exporter | 0.24.0-2ubuntu0.3 | Apache-2.0 | Ubuntu 24.04 | LB · web 외부 감시 |
| prometheus-node-exporter | 1.7.0-1ubuntu0.3 | Apache-2.0 | Ubuntu 24.04 | VM 지표 |
| k6 | v2.4.0 | AGPL-3.0 | github.com/grafana/k6 릴리스(SHA-256 확인) | 부하 시험 도구. 실행만 하고 수정 · 배포하지 않으며 제출물에 넣지 않음 |
| express | 4.22.3 | MIT | npm | 앱 웹 프레임워크 |
| pg (node-postgres) | 8.23.1 | MIT | npm | PostgreSQL 클라이언트 |
| redis (node-redis) | 4.7.1 | MIT | npm | Valkey(Redis 호환) 클라이언트 |
| npm 하위 의존성 89개 | package-lock.json 기준(12/03 의존성 갱신 뒤, 직접 의존성 3개 제외, ms는 두 버전이 함께 있어 각각 셈) | MIT 82 · ISC 5 · BSD-3-Clause 1 · Apache-2.0 1 (각 package.json의 license 필드 집계) | npm | 위 패키지의 의존성. node_modules는 제출물에 넣지 않음 |
| 세탁실 예약 앱 원본 | 2026-09-29 커밋 | MIT (본인 저작) | 본인 저장소 laundry-reservation | 서비스 앱(이력 없이 복사 후 수정) |
| Terraform | 1.17.1 | BUSL-1.1 (HashiCorp, 오픈소스 아님 · 개인 · 학습용 사용) | releases.hashicorp.com 공식 zip(SHA-256 확인) | 인프라 배포 도구. 제출물에 넣지 않음 |
| cloudstack/cloudstack provider | 0.5.0 | Apache-2.0 (provider 패키지의 LICENSE 확인) | registry.terraform.io | CloudStack 자원 관리 |
| Ubuntu 24.04 이미지 · cloud-init | Solid Cloud 템플릿 Ubuntu_24.04 | 각 패키지 라이선스(주로 GPL · MIT · Apache) | Solid Cloud 제공 | VM 운영체제 · 초기 설정 |
| postgresql-client-16 | 16.15-0ubuntu0.24.04.1 | PostgreSQL License | Ubuntu 24.04 | ops-1 백업 · 감시 |
| bc | 1.07.1-3ubuntu4 | GPL-3.0 | Ubuntu 24.04 | 백업 소요 시간 계산 |
| tflint | 11/11 실행분은 버전 기록 없음(컨테이너) · 0.66.0(12/01, 공식 컨테이너 ghcr.io/terraform-linters/tflint, ruleset.terraform 0.17.0) | MPL-2.0 | github.com/terraform-linters/tflint | 정적 분석. 제출물에 넣지 않음 |
| Checkov | 3.2.255(11/11, 컨테이너) · 3.4.11(12/01, Homebrew) | Apache-2.0 | github.com/bridgecrewio/checkov | 정적 분석(사용자 정책). 제출물에 넣지 않음 |
| Trivy | 0.56.2(11/11, 컨테이너) · 0.76.2(12/01, Homebrew) | Apache-2.0 | github.com/aquasecurity/trivy | 정적 분석. 제출물에 넣지 않음 |
| gitleaks | 8.30.1 | MIT | Homebrew | 시크릿 스캔 · 커밋 전 훅 |
| marked | 12.0.2(CDN 주소에 고정) | MIT | cdn.jsdelivr.net | 리포트 HTML 렌더(PDF 생성용) |
| mermaid | 10.9.8(CDN 주소에 고정) | MIT | cdn.jsdelivr.net | 리포트 도식 렌더 |
| Pillow | 12.2.0 | MIT-CMU (HPND) | PyPI | 공개용 캡처 범례 가림 |
| prometheus-alertmanager | 0.26.0+ds-1ubuntu0.3 | Apache-2.0 | Ubuntu 24.04 | 알림 전달(ops-1) |
| markdownlint-cli2 | 0.24.2(공식 컨테이너) | MIT | github.com/DavidAnson/markdownlint-cli2 | 문서 형식 검사. 제출물에 넣지 않음 |
| lychee | 0.24.2(공식 컨테이너 lycheeverse/lychee) | Apache-2.0 / MIT | github.com/lycheeverse/lychee | 문서 링크 검사. 제출물에 넣지 않음 |
