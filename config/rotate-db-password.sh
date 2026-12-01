#!/bin/zsh
# S4 대응: 앱 DB 비밀번호 교체. 새 값을 만들고 DB · web 2대 · ops-1(백업)에 반영한다. 값은 출력하지 않는다.
# 사용법: config/rotate-db-password.sh <naive|rolling> <결과 폴더>
#   naive  : web 2대를 동시에 새 비밀번호로 재시작한 뒤 DB 비밀번호 변경(순서 고려 없음, 개선 전)
#   rolling: DB 비밀번호 먼저 변경 → web을 한 대씩 재시작하고 healthz 확인 후 다음(개선 후)
set -euo pipefail
ROOT=${0:A:h:h}; GEN=$ROOT/config/.generated; MODE=$1; OUT=$2; mkdir -p $OUT
S=(ssh -F $GEN/ssh_config)
ts() { python3 -c 'import datetime;print(datetime.datetime.now(datetime.timezone.utc).strftime("%H:%M:%S.%f")[:-3])'; }
log() { echo "$(ts) $*" | tee -a $OUT/timeline.txt; }
primary() { for n in db-1 db-2; do [[ $($S $n "sudo -u postgres psql -qAtc \"SELECT NOT pg_is_in_recovery() AND current_setting('default_transaction_read_only')='off'\"" 2>/dev/null) == t ]] && { echo $n; return; }; done; return 1; }

umask 077
OLD=$(grep '^DB_APP_PASSWORD=' $GEN/secrets.env | cut -d= -f2)
NEW=$(openssl rand -base64 33 | tr -d '/+=' | cut -c1-32)
cp $GEN/secrets.env $GEN/secrets.env.prev-$(date +%Y%m%d%H%M%S)   # 이전 값 보관(덮어쓰지 않음)
cp $GEN/secrets.env $GEN/secrets.env.prev
# secrets.env는 DB 변경이 성공한 뒤에 바꾼다(중간 실패 시 로컬 값만 새 값이 되는 것 방지)
commit_local() { { grep -v '^DB_APP_PASSWORD=' $GEN/secrets.env.prev; printf 'DB_APP_PASSWORD=%s\n' "$NEW"; } > $GEN/secrets.env.tmp && mv $GEN/secrets.env.tmp $GEN/secrets.env; }
P=$(primary) || { echo "쓰기 가능한 주 DB를 찾지 못함 → 교체 안 함"; exit 1; }
log "교체 시작 mode=$MODE primary=$P (값은 secrets.env, 이전 값은 secrets.env.prev)"

set_db() { print -r -- "ALTER ROLE laundry PASSWORD '$NEW';" | $S $P 'sudo -u postgres psql -qAt -v ON_ERROR_STOP=1' >/dev/null 2>&1 \
  && { commit_local; log "DB 역할 비밀번호 변경 완료($P), 로컬 secrets.env 갱신"; } \
  || { log "DB 비밀번호 변경 실패 → 중단(로컬 · web 값은 그대로)"; exit 1; }; }
set_web() { # $1=web 이름: app.env의 DB_PASSWORD만 바꾸고 재시작
  # 값은 표준 입력으로 sudo 아래 셸에 넘긴다(sudo 명령줄 · 로그에 남지 않게)
  # printf는 셸 내장이라 값이 어떤 프로세스의 명령줄에도 오르지 않는다(sed 인자로 넘기지 않음)
  print -r -- "$NEW" | $S $1 'sudo bash -c '"'"'read -r v; f=/etc/laundry/app.env; { grep -v "^DB_PASSWORD=" $f; printf "DB_PASSWORD=%s\n" "$v"; } > $f.tmp && chown --reference=$f $f.tmp && chmod --reference=$f $f.tmp && mv $f.tmp $f && systemctl restart laundry'"'"'' 2>/dev/null
  log "$1 앱 재시작(새 비밀번호)"
}
wait_health() { for i in {1..40}; do $S $1 'curl -fs -m 2 localhost/healthz' >/dev/null 2>&1 && { log "$1 healthz 정상"; return 0; }; sleep 0.5; done; log "$1 healthz 실패(20초)"; return 1; }

if [[ $MODE == naive ]]; then
  set_web web-1 & set_web web-2 & wait
  sleep 5   # 운영자가 DB 변경을 뒤늦게 하는 상황
  set_db
  wait_health web-1 || true; wait_health web-2 || true
else
  set_db
  for w in web-1 web-2; do set_web $w; wait_health $w; done
fi
# 백업 계정 파일 갱신
print -r -- "$NEW" | $S ops-1 'read -r v; echo "*:5432:laundry:laundry:$v" | sudo tee /root/.pgpass >/dev/null; sudo chmod 600 /root/.pgpass' 2>/dev/null && log "ops-1 백업 접속 정보 갱신"
# 이전 비밀번호가 거부되는지 확인(값은 표준 입력으로만 전달)
r=$(print -r -- "$OLD" | $S ops-1 "read -r v; PGPASSWORD=\$v PGSSLMODE=require PGCONNECT_TIMEOUT=3 psql -h $(python3 -c "import json;print(json.load(open('$GEN/private_ips.json'))['$P'])") -U laundry -d laundry -qAtc 'select 1' 2>&1 | tail -1" 2>/dev/null)
log "이전 비밀번호 접속 시도: ${r:0:80}"
log "교체 완료"
