# 세탁실 예약 서비스 인프라 (인프라 설계 및 구축 최종 과제)

고시원 세탁실(세탁기 · 건조기) 예약 웹 서비스를 Solid Cloud(Apache CloudStack)에 Terraform으로 구축하고, 가용성(1순위)과 보안(2순위)을 측정으로 검증했다. 자세한 내용은 [`docs/REPORT.md`](docs/REPORT.md).

## 구성

- VPC 1개(Redundant VPC, 가상 라우터 이중화 설정) · 계층 3개(web / data / ops) · 계층별 ACL(인바운드 최소 허용, 이그레스 전체 거부 + 미러 · NTP만, ops 계층만 LB 주소 TCP 80 추가)
- web 2대(nginx + Node.js) ← 가상 라우터 LB, PostgreSQL 16 주 · 대기(비동기 복제, 자동 승격 + 펜싱), Valkey 캐시
- ops-1: 배스천, Prometheus + blackbox · Alertmanager, 15분 백업, 페일오버 감시 / loadgen-1: k6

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
      o1["ops-1 Small<br/>배스천 · Prometheus · Alertmanager<br/>백업 · 페일오버 감시"]
      lg["loadgen-1 Medium<br/>k6"]
    end
  end
  user -- "공인 IP-1 :80 (가상 라우터 LB, 라운드로빈)" --> w1 & w2
  user -- "공인 IP-2 :2222 → ops-1:22 (관리자 /32만)" --> o1
  w1 & w2 -- "5432 (주 서버를 앱이 직접 탐색)" --> db1 & db2
  w1 & w2 -- 6379 --> c1
  db1 <-. "WAL 스트리밍(비동기, 슬롯)" .-> db2
  o1 -- "감시 · 승격 · 펜싱 · pg_dump" --> db1 & db2
  lg -- "부하(LB 경유 또는 web 직접)" --> w1 & w2
```

수집 · 감시 경로는 그림에서 생략했다. ops-1이 9100(node exporter)은 VM 7대 모두, 9187(postgres exporter)은 DB 2대에서 수집하고, blackbox는 LB(`/`, `/healthz`)와 web 2대(`/healthz`)를 5초마다 본다(`config/deploy.sh` ops 단계).

요청 · 배포 · 시나리오 대응 흐름도는 리포트 2.3절.

## 주요 수치

| 항목 | 목표 | 측정값 |
| --- | --- | --- |
| 가용성(평상시 초당 50건 30분, 11/30 구성 · 최종 구성 각 1회) | 월 99.5% | LB 감시 360/360 · 360/360, 서버 오류 0(30분 표본이라 월 목표 달성 증명은 아님) |
| 조회 p95(평상시) | 200ms 이하 | 8.9ms · 최종 구성 11.9ms |
| DB 주 서버 네트워크 단절 시 쓰기 중단 | 30초 이내 | 약 15초 → 개선 후 4.4～6.5초(3회, 마지막 회차 6.5초), 응답받은 쓰기 손실 0건(비동기 손실 구간은 시험 못 함) |
| 백업 복원 / RPO | — / 15분 | 복원 작업 약 4초(앱 전환 제외) / 최대 15분 |
| 처리 한계 | — | web 1대 초당 1,600건(p95 26ms). LB 경유는 쉬었다 몰리면 무너지는 것으로 보임(추정) → 운영 기준 초당 약 400건(판단) |
| 비밀 값 교체 중 실패 | 단순 방식보다 줄이기 | 22건 → 개선 후 3～4건(최종 스크립트 3건), 이전 비밀번호 거부 확인 |
| 앱 권한 시험 | 사칭 · 남의 예약 삭제 · HTML 저장 거부 | 수정 전 모두 허용 → 수정 후 모두 거부 |
| 탐지 · 알림 | — | 규칙 7개, web 한 대 중지 24초 · 대기 DB 중지 53초 만에 알림, 해결 알림 확인(외부 전달은 이그레스 정책상 불가) |
| DB 전송 구간 암호화 | — | 앱 · 복제 연결 TLSv1.3, 비암호화 접속 거부(`hostssl`) |
| 캐시 효과 | — | 적중률 99.3～99.9%, DB 커밋 약 1/6～1/10, web-1 직접 초당 800건 1회 측정에서 조회 p95 394.6 → 22.4ms(조건마다 1회라 배율은 불안정) |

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

- 필요: macOS(zsh · BSD sed), Terraform ≥ 1.5, Node.js · npm, Python 3, openssl · curl(k6 내려받기에 인터넷 필요), 학교 VPN, gitleaks(`gitleaks git` 하위 명령이 있는 8.x). Docker는 필요 없다(tflint 컨테이너 실행 때만). Pillow · pdftotext · checkov · tflint는 제출 · 공개 · 정적 분석용이라 재현에는 필요 없다.
- `terraform.tfvars` 작성:
  - `admin_cidr`: Mac의 VPN 주소(10.8.0.x)가 아니라 **클라우드가 보는 출발지**를 /32로 넣는다. 이 학교 VPN에서는 `10.0.x.x/32`였다(콘솔 이벤트의 로그인 출발지로 확인). 틀리면 plan · apply는 통과하고 `deploy.sh`의 첫 SSH와 healthz가 시간 초과로 끝난다.
  - `name_prefix`: 영문 소문자 · 숫자 · 하이픈만(VM 이름 뒤에 붙음, 예: 학번 숫자).
- 자원 한도: 기본 구성은 VM 7대, 10 vCPU · 20GiB, 루트 디스크 7 × 20GiB = 140GiB, 공인 IP 2개(Terraform이 만드는 LB · 관리용, VPC 기본 Source NAT 주소는 별도)다. apply 전에 콘솔 대시보드에서 VM · vCPU · 메모리 · 주 스토리지의 남은 한도를 확인하고, `terraform/policies/limits.json`의 budget(작성자 계정 기준 16 vCPU · 32GiB)을 본인 남은 한도로 고친다.
- 준비 대기와 재실행: apply 뒤 cloud-init이 최대 약 10분 걸린다. `config/deploy.sh all`의 대기 단계(`wait`)는 VM마다 한 번만 확인하므로, 실패하면 몇 분 뒤 다시 실행한다. `all`은 다시 실행해도 안전하다(비밀번호를 새로 만들지 않음). 실측: apply 약 4.5분 + cloud-init 약 2.5분 + deploy 34초(명령 사이 수동 확인 시간 제외, 리포트 3.1절).
- 접속 범위: LB "공인" 주소는 학교 VPN 안쪽 주소이고 `admin_cidr`와 VPC 안에서만 열린다. 확인하는 사람도 VPN을 써야 한다.
- 관리자 페이지 `/admin` 비밀번호는 `config/.generated/secrets.env`의 `ADMIN_PASSWORD`다.
- `web_count`는 변수상 2～4지만 `deploy.sh` · 시나리오 스크립트는 web-1 · web-2만 다루므로 **2만 지원**한다.
- Solid Cloud 전용 값: zone `DKU`, 템플릿 `Ubuntu_24.04`, 오퍼링 Small · Medium, apt 미러 `10.0.x.x`(이그레스 거부 때문에 필수), `scripts/cs_expunge.py`의 API 주소. 다른 CloudStack에서는 `variables.tf`, `policies/limits.json`, `config/roles/db.sh`의 pg_hba 대역(192.168.10/20/30.0/24)을 함께 고친다.
- SSH: `terraform.tfvars`의 `ssh_public_keys`와 짝인 개인 키가 기본 위치(`~/.ssh/id_*`) 또는 ssh-agent에 있어야 한다(`config/.generated/ssh_config`는 `BatchMode yes`).
- Terraform 경로: 스크립트는 `TF_BIN` → PATH의 `terraform` → `~/.local/bin/terraform` 순으로 찾는다.
- apply 뒤 `terraform/tf.plan`은 지운다(API 키가 들어 있음, 저장소 제외 대상).
- 확인: `curl http://<LB 공인 IP>/healthz` → `{"status":"ok", ...}`
- 시나리오 재현: `scenarios/s1/run-partition.sh`(DB 단절), `scenarios/s4/run-rotation.sh`(비밀번호 교체), `scenarios/security/app-authz.sh <LB> <결과 파일>`(앱 권한 시험)
- 정리: `ALLOW_DESTROY=1 scripts/plan-check.sh -destroy` → `cd terraform && terraform apply tf.plan` → `rm tf.plan`. 실패해서 Destroyed로 남은 VM은 `python3 -I scripts/cs_expunge.py terraform/terraform.tfvars <VM ID>`로 완전히 지운다. 다시 만들 때는 `config/.generated/known_hosts`를 지운다.

### 운영 변수 · 페일오버 뒤 복구

| 변수 | 쓰는 곳 | 뜻 |
| --- | --- | --- |
| `DB_PRIMARY_NAME=db-1\|db-2` | `deploy.sh db/ops` | 주 서버를 직접 지정(기본은 실제 상태로 판별, 판별 불가면 멈춤) |
| `FORCE_REBUILD=yes` | `deploy.sh db` | 쓰기 가능한 주 서버(읽기 전용 · 복구 중이 아니고 데이터가 있는 서버)를 대기로 다시 만드는 것을 허용(기본은 멈춤). 이미 같은 주 서버를 따라가는 대기 서버는 설정만 다시 읽고, 펜싱된 서버 · 다른 서버를 따르던 대기 · 빈 서버 · PostgreSQL이 멈춘 서버는 이 값 없이도 다시 만든다 |
| `RESET_FAILOVER_STATE=yes\|auto\|no` | `deploy.sh ops` | 감시 상태 파일(주 · 대기)을 다시 씀. 기본 auto = 실제 판정과 다를 때만 |

페일오버 뒤에는 `config/deploy.sh db`(이전 주 서버가 펜싱돼 있으면 자동 판별해 새 주 서버의 대기로 다시 만듦) → `config/deploy.sh ops`(감시 상태 자동 갱신) 순서로 실행한다. DB 한 대가 응답하지 않으면 판별이 멈추므로 상태를 확인한 뒤 `DB_PRIMARY_NAME`을 지정한다. `deploy.sh ops`는 대기로 지정할 서버가 실제 대기(복구 중)가 아니면 멈춘다(12/02 추가: 순서를 바꿔 `ops`를 먼저 돌리면 다음 장애 때 두 DB가 모두 읽기 전용이 되는 경로를 막음). 감시 상태를 그대로 두고 설정만 다시 적용하려면 `RESET_FAILOVER_STATE=no`.

- 부하 시험: `tests/load/ramp.js`(k6). 예: `ssh -F config/.generated/ssh_config loadgen-1 'cd ~/load && k6 run -e BASE=http://<LB> -e STAGES=50 -e STEP=60s ramp.js'`

## 저장소 구조

```text
├─ README.md          소개, 주요 수치, 실행 방법
├─ docs/              REPORT.md, REPORT.pdf, design.md(설계안), worklog.md(작업 일지)
├─ terraform/         인프라 코드, 정책(policies/check_plan.py + 단위 시험)
├─ app/               애플리케이션(Node.js)
├─ config/            VM 설정 코드(deploy.sh, roles/), 비밀번호 교체 스크립트
├─ tests/load/        k6 부하 시나리오
├─ tests/failover/    펜싱 경로 모의 시험(클라우드 접속 없음)
├─ scenarios/         S1 · S4 재현 · 분석 스크립트
├─ scripts/           정책 검사 실행, CloudStack 조회
├─ evidence/          측정 원본 · 로그, 시연 영상(demo/)
├─ ai-log.md          AI 활용 기록
└─ THIRD_PARTY.md     사용한 오픈소스와 라이선스
```

## 시연 영상

`evidence/demo/demo.mp4`(약 2분 13초, 12/05 촬영). 서비스 접속, LB 분산, 서비스 기능(로그인 → 예약 → 같은 시간 막힘 → 취소), S1 · S4 장애 때 Prometheus 기록(리포트 부록 c7～c9와 같은 데이터), 알림 규칙, `terraform plan` + 정책 검사, 시크릿 검사를 보여 준다. 인프라는 바꾸지 않았고, 서비스 기능 장면에서만 605호로 예약 1건을 만들고 취소했다(사용자 1명 등록). AI가 만든 녹화 스크립트(`evidence/demo/record.js`, `record-app.js`)로 자동 촬영했다. 화면에 내부 IP와 학번이 보여 공개 저장소에는 넣지 않았다(제출 zip에만 있음).

## 공개 저장소

<https://github.com/DeVentory/laundry-infra-final> — LMS 제출본과 같은 내용. 작업 저장소의 커밋 이력은 올리지 않고 가린 사본을 새 저장소에 올렸으며(이후 갱신은 커밋으로 쌓음), 문서 · 증거의 내부 IP와 학번을 가렸다(`MASK_SID=<학번> python3 scripts/make_public_export.py <폴더>`). Terraform 코드는 동작에 필요한 값을 그대로 둔다. 12/02 점검 스크립트에 나눠 적은 학번이 남은 것을 발견해, 이력까지 가린 사본으로 저장소를 다시 만들었다(리포트 5.5절).
