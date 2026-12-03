# 12/03 도구 기반 품질 점검 원본 출력

요약과 판정은 `../qa-tools-1.txt`, 의존성 분석은 `../dependency-audit.txt`에 있다. 이 폴더는 원본 출력이다(12/03 독립 검증에서 "원본 미보관" 지적을 받고 추가).

- 대상: 커밋 a35a5b6을 `git archive`로 푼 사본(추적 파일 260개, tfvars · state · `.generated` 없음). 출력의 `repo/`는 그 사본, `emb/`는 `config/roles/ops.sh`의 here-doc(감시 · 백업 · 알림 수신 스크립트, 알림 규칙, alertmanager.yml)을 떼어 낸 파일이다. 임시 폴더 경로는 이 두 이름으로 바꿨다.
- 실행 방법(요지):
  - ShellCheck `koalaman/shellcheck:stable -s bash -f gcc`(역할 스크립트 4, bash 2, emb 스크립트 2), zsh 파일은 `zsh -n`
  - `pipx run ruff check --no-cache --select E,F,B,S`, `pipx run bandit`
  - `semgrep/semgrep` `--metrics=off --config p/javascript p/nodejs p/owasp-top-ten p/python p/secrets p/terraform`
  - `npm audit --package-lock-only --omit=dev`, `ghcr.io/google/osv-scanner scan source -r`
  - checkov 3.4.11(`--external-checks-dir policies/checkov`), trivy 0.76.2 `config`, tflint 컨테이너(`--recursive`)
  - `promtool check rules`, `amtool check-config`(prom 공식 컨테이너, 네트워크 없음)
  - trufflehog 3.100.1 `filesystem --no-verification`(요약 줄만), lychee `--offline --include-fragments`
- `npm-audit-before.txt` · `osv-before.txt`는 갱신 전, `npm-audit-after.txt` · `osv-after.txt`는 갱신 뒤 잠금 파일 결과다.
- `repro/`: GHSA-27r3-jxmh-p828 로컬 재현 시도. `run-repro.sh`가 같은 14가지 요청을 다시 보내며, `repro-output.txt`는 12/03 13:14 다시 실행한 원본이다(14회 모두 프로세스 유지). 처음 시도(같은 날 오전)는 같은 스크립트들을 하나씩 실행했고 결과가 같았다.
