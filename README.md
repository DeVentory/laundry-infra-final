# 세탁실 예약 서비스 인프라 (인프라 설계 및 구축 최종 과제)

고시원 세탁실(세탁기 · 건조기) 예약 웹 서비스를 Solid Cloud(Apache CloudStack)에 Terraform으로 구축하고, 가용성(1순위)과 보안(2순위)을 측정으로 검증했다. 자세한 내용은 [`docs/REPORT.md`](docs/REPORT.md).

## 구성

- VPC 1개(가상 라우터 이중화) · 계층 3개(web / data / ops) · 계층별 ACL(인바운드 최소 허용, 이그레스 전체 거부 + 미러 · NTP만, ops 계층만 LB 주소 TCP 80 추가)
- web 2대(nginx + Node.js) ← 가상 라우터 LB, PostgreSQL 16 주 · 대기(비동기 복제, 자동 승격 + 펜싱), Valkey 캐시
- ops-1: 배스천, Prometheus + blackbox, 15분 백업, 페일오버 감시 / loadgen-1: k6

### 구성도

```mermaid
flowchart LR
  user["사용자 (학교 VPN)"]
  subgraph VPC["VPC 192.168.0.0/16 · Redundant VPC offering (Redundant: true, 라우터 대수는 직접 확인 못 함)"]
    subgraph web["web 계층 192.168.10.0/24 · ACL"]
      w1["web-1 Small<br/>nginx + Node 앱"]
      w2["web-2 Small<br/>nginx + Node 앱"]
    end
    subgraph data["data 계층 192.168.20.0/24 · ACL"]
      db1["db-1 Medium<br/>PostgreSQL 16"]
      db2["db-2 Medium<br/>PostgreSQL 16"]
      c1["cache-1 Small<br/>Valkey 7.2"]
    end
    subgraph ops["ops 계층 192.168.30.0/24 · ACL"]
      o1["ops-1 Small<br/>배스천 · Prometheus · 백업 · 페일오버 감시"]
      lg["loadgen-1 Medium<br/>k6"]
    end
  end
  user -- "공인 IP-1 :80 (가상 라우터 LB, 라운드로빈)" --> w1 & w2
  user -- "공인 IP-2 :2222 → ops-1:22 (관리자 /32만)" --> o1
  w1 & w2 -- "5432 (주 서버를 앱이 직접 탐색)" --> db1 & db2
  w1 & w2 -- 6379 --> c1
  db1 <-. "WAL 스트리밍(비동기, 슬롯)" .-> db2
  o1 -- "감시 · 승격 · 펜싱 · pg_dump" --> db1 & db2
  o1 -- "수집 9100 · 9187, blackbox" --> w1 & w2 & db1 & db2 & c1
  lg -- "부하(LB 경유 또는 web 직접)" --> w1 & w2
```

요청 · 배포 · 시나리오 대응 흐름도는 리포트 2.3절.

## 주요 수치

| 항목 | 목표 | 측정값 |
| --- | --- | --- |
| 가용성(평상시 30분, 초당 50건) | 월 99.5% | 100%(360/360), 요청 90,499건 실패 0 |
| 조회 p95(평상시) | 200ms 이하 | 8.9ms |
| DB 주 서버 다운 시 쓰기 중단 | 30초 이내 | 14.9초 → 개선 후 4.4\~6.5초(3회), 응답받은 쓰기 손실 0건 |
| 백업 복원 RTO / RPO | — / 15분 | 약 4초 / 최대 15분(서버 장애는 측정상 손실 0, 비동기 복제라 보장은 아님) |
| 처리 한계 | — | web 1대 초당 1,600건(p95 26ms), LB 경유 운영 한계 초당 약 400건(판단) |
| 비밀 값 교체 중 실패 | — | 22건 → 개선 후 4건, 이전 비밀번호 거부 확인 |
| 탐지 · 알림 | — | 규칙 7개, web 한 대 중지 24초 · 대기 DB 중지 53초 만에 알림, 해결 알림 확인(외부 전달은 이그레스 정책상 불가) |
| DB 전송 구간 암호화 | — | 앱 · 복제 연결 TLSv1.3, 비암호화 접속 거부(`hostssl`) |
| 캐시 효과 | — | 적중률 99.3\~99.9%, DB 커밋 약 1/6\~1/10, web-1 직접 초당 800건에서 조회 p95 394.6 → 22.4ms |

## 실행 방법

```bash
(cd app && npm ci)                              # 앱 의존성(Mac에서 묶어 VM으로 보냄)
cd terraform && terraform init
cp terraform.tfvars.example terraform.tfvars    # API 키는 직접 입력
../scripts/plan-check.sh                        # fmt · validate · plan · 정책 검사(P1~P8)
terraform apply -parallelism=1 tf.plan
cd .. && config/deploy.sh all                   # cloud-init 대기 → DB 복제 · 캐시 · 앱 · 모니터링 · 백업 · 감시 · k6
git config core.hooksPath .githooks             # 커밋 전 gitleaks 검사
```

- 필요: macOS(zsh · BSD sed), Terraform ≥ 1.5(스크립트는 `~/.local/bin/terraform` 경로 사용), Node.js · npm, Python 3, openssl · curl(k6 내려받기에 인터넷 필요), 학교 VPN, gitleaks
- SSH: `terraform.tfvars`의 `ssh_public_keys`와 짝인 개인 키가 기본 위치(`~/.ssh/id_*`) 또는 ssh-agent에 있어야 한다(`config/.generated/ssh_config`는 `BatchMode yes`).
- Terraform 경로: 스크립트는 `TF_BIN` → PATH의 `terraform` → `~/.local/bin/terraform` 순으로 찾는다.
- apply 뒤 `terraform/tf.plan`은 지운다(API 키가 들어 있음, 저장소 제외 대상).
- 확인: `curl http://<LB 공인 IP>/healthz` → `{"status":"ok", ...}`
- 시나리오 재현: `scenarios/s1/run-partition.sh`(DB 단절), `scenarios/s4/run-rotation.sh`(비밀번호 교체)

### 운영 변수 · 페일오버 뒤 복구

| 변수 | 쓰는 곳 | 뜻 |
| --- | --- | --- |
| `DB_PRIMARY_NAME=db-1\|db-2` | `deploy.sh db/ops` | 주 서버를 직접 지정(기본은 실제 상태로 판별, 판별 불가면 멈춤) |
| `FORCE_REBUILD=yes` | `deploy.sh db` | 데이터가 있는 서버를 대기로 다시 만드는 것을 허용(기본은 멈춤) |
| `RESET_FAILOVER_STATE=yes\|auto\|no` | `deploy.sh ops` | 감시 상태 파일(주 · 대기)을 다시 씀. 기본 auto = 실제 판정과 다를 때만 |

페일오버 뒤에는 `config/deploy.sh db`(이전 주 서버가 펜싱돼 있으면 자동 판별해 새 주 서버의 대기로 다시 만듦) → `config/deploy.sh ops`(감시 상태 자동 갱신) 순서로 실행한다. DB 한 대가 응답하지 않으면 판별이 멈추므로 상태를 확인한 뒤 `DB_PRIMARY_NAME`을 지정한다.

- 부하 시험: `tests/load/ramp.js`(k6)

## 저장소 구조

```text
├─ README.md          소개, 주요 수치, 실행 방법
├─ docs/              REPORT.md, REPORT.pdf, design.md(설계안), worklog.md(작업 일지)
├─ terraform/         인프라 코드, 정책(policies/check_plan.py + 단위 시험)
├─ app/               애플리케이션(Node.js)
├─ config/            VM 설정 코드(deploy.sh, roles/), 비밀번호 교체 스크립트
├─ tests/load/        k6 부하 시나리오
├─ scenarios/         S1 · S4 재현 · 분석 스크립트
├─ scripts/           정책 검사 실행, CloudStack 조회
├─ evidence/          측정 원본 · 로그
├─ ai-log.md          AI 활용 기록
└─ THIRD_PARTY.md     사용한 오픈소스와 라이선스
```

## 공개 저장소

<https://github.com/DeVentory/laundry-infra-final> — LMS 제출본과 같은 내용. 공개용으로 커밋 이력을 하나로 합치고, 문서 · 증거의 내부 IP와 학번을 가렸다(`scripts/make_public_export.py`). Terraform 코드는 동작에 필요한 값을 그대로 둔다.
