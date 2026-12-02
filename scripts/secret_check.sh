#!/bin/zsh
# 제출 전 시크릿 점검: 로컬 저장소(이력 · 작업 폴더)와 공개용 사본을 gitleaks와 패턴 검색으로 확인한다. 값은 출력하지 않는다(--redact).
# 사용법: scripts/secret_check.sh [<공개용 사본 폴더(git 저장소)>]
set -uo pipefail
ROOT=${0:A:h:h}; cd $ROOT
clean() { sed $'s/\x1b\\[[0-9;]*m//g' | grep -E 'commits scanned|scanned ~|leaks found|no leaks' | sed -E 's/^[0-9:APM ]+(INF|WRN) //'; }
echo "# 시크릿 점검 $(date '+%F %T') · 커밋 $(git rev-parse --short HEAD) · gitleaks $(gitleaks version)"
echo "## 1) 로컬 저장소 이력(git log 전체)"; gitleaks git --no-banner --redact . 2>&1 | clean
echo "## 2) 로컬 작업 폴더(추적 안 하는 파일 포함)"
R=$(mktemp); gitleaks dir --no-banner --redact --exit-code 0 --report-format json --report-path $R . >/dev/null 2>&1; python3 - $R <<'PY'
import json,sys,subprocess,collections
d=json.load(open(sys.argv[1])); c=collections.Counter(x['File'] for x in d)
print(f'탐지 {len(d)}건, 파일 {len(c)}개')
for f,n in sorted(c.items()):
    ign=subprocess.run(['git','check-ignore','-q',f]).returncode==0
    print(f'  {n}건 · {f} · ' + ('저장소 제외(.gitignore) → 제출 · 공개 대상 아님' if ign else '⚠️ 추적 대상'))
PY
rm -f $R
echo "## 3) 추적 파일 이름 검사(tfstate · 실제 tfvars · .env · 키 · 비밀 파일)"
git ls-files | grep -E '\.tfstate|terraform\.tfvars$|\.auto\.tfvars$|(^|/)\.env|\.pem$|\.key$|id_(rsa|ed25519)|secrets\.env|\.generated/' || echo "  0개"
if [[ -n ${1:-} ]]; then
  P=$1; echo "## 4) 공개용 사본: $P"
  echo "  이력: $(cd $P && gitleaks git --no-banner --redact . 2>&1 | clean | tr '\n' ' ')"
  echo "  파일: $(gitleaks dir --no-banner --redact $P 2>&1 | clean | tr '\n' ' ')"
  echo "  남은 내부 IP(terraform 코드 제외): $(grep -rIlE '(10\.[0-9]+\.[0-9]+\.[1-9][0-9]*|192\.168\.[0-9]+\.[1-9][0-9]*)' --exclude-dir=terraform --exclude-dir=.git $P | wc -l | tr -d ' ')개 파일"
  # 학번은 코드에 적지 않고 MASK_SID 환경 변수로 받는다. 붙어 있는 형태와 숫자 사이에 다른 글자가 낀 나뉜 형태를 모두 찾고, 공개 저장소의 모든 커밋도 본다(12/02 사고 뒤 보강)
  SID=${MASK_SID:-}
  if [[ $SID =~ '^[0-9]{8}$' ]]; then
    SP="${SID[1,4]}[^0-9]{0,8}${SID[5,8]}"
    echo "  학번(텍스트, 나뉜 형태 포함): $(grep -rIlE "$SP" --exclude-dir=.git $P | wc -l | tr -d ' ')개 파일 · PDF 글자: $(for f in $(find $P -name '*.pdf'); do pdftotext $f - | grep -cE "$SP"; done | paste -sd+ - | bc)건 · 이력(모든 커밋): $(cd $P && for c in $(git rev-list --all); do git grep -IlE "$SP" $c -- . ; done | wc -l | tr -d ' ')건"
  else
    echo "  학번: MASK_SID 환경 변수가 없어 건너뜀"
  fi
  echo "  로컬 경로: $(grep -rIlE "$HOME|/private/tmp/"'clau''de-' --exclude-dir=.git $P | wc -l | tr -d ' ')개 파일 · 커밋 작성자: $(cd $P && git log --format='%ae' | sort -u | tr '\n' ' ')"
fi
