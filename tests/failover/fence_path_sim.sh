#!/bin/zsh
# 펜싱 경로 모의 시험(클라우드 접속 없음). 12/02 2차 독립 검토 지적 F01 재현과 deploy.sh 안전장치 확인용.
# 실제 코드 원문을 그대로 떼어 쓴다: config/roles/ops.sh의 감시 스크립트 · 상태 파일 갱신 블록, config/deploy.sh의 detect_primary · ops().
# psql은 흉내 스크립트로 바꾸고, DB 두 대의 상태(응답 · 복구 모드 · 읽기 전용)를 파일로 둔다.
# 사용: tests/failover/fence_path_sim.sh
set -uo pipefail
ROOT=${0:A:h:h:h}
S=$(mktemp -d); trap 'rm -rf $S' EXIT
mkdir -p $S/bin $S/db
IP1=198.51.100.11; IP2=198.51.100.12   # 문서용 예시 주소(RFC 5737)

# 1) 원문 추출
awk "/^cat > \/usr\/local\/bin\/laundry-failover <<'FO'/{f=1;next} /^FO\$/{f=0} f" $ROOT/config/roles/ops.sh \
  | sed "s#^STATE=.*#STATE=$S/state#; s#^LOG=.*#LOG=$S/fo.log#" > $S/watchdog.sh
awk '/^want=\$\(printf/{f=1} f{print} f&&/^fi$/{exit}' $ROOT/config/roles/ops.sh \
  | sed "s#/var/lib/laundry-failover/state#$S/state#g" > $S/reset.sh
awk '/^detect_primary\(\) \{/{f=1} f{print} f&&/^\}/{exit}' $ROOT/config/deploy.sh > $S/deploy_funcs.zsh
awk '/^ops\(\) \{/{f=1} f{print} f&&/^\}/{exit}' $ROOT/config/deploy.sh >> $S/deploy_funcs.zsh

# 2) psql 흉내: db/<IP> 파일의 up · recovery · ro 값으로 답한다
cat > $S/bin/psql <<'EOF'
#!/bin/bash
h=""; c=""
while [ $# -gt 0 ]; do case $1 in -h) h=$2; shift 2;; -c) c=$2; shift 2;; *) shift;; esac; done
D=$SIMDIR/db/$h; [ -f $D ] || exit 2; source $D; [ "$up" = 1 ] || exit 2
case $c in
  *pg_is_in_recovery*) echo $recovery;;
  *current_setting*) echo $ro;;
  *"ALTER SYSTEM SET default_transaction_read_only = on"*) sed -i '' 's/^ro=.*/ro=on/' $D;;
  *pg_reload_conf*) echo t;;
  *pg_promote*) sed -i '' 's/^recovery=.*/recovery=f/' $D; echo t;;
esac
EOF
chmod +x $S/bin/psql
export SIMDIR=$S PATH=$S/bin:$PATH

setdb() { printf 'up=%s\nrecovery=%s\nro=%s\n' $2 $3 $4 > $S/db/$1; }
ipn() { [[ $1 == db-1 ]] && echo $IP1 || echo $IP2; }
# deploy.sh의 db_role과 같은 판정 순서(standby → fenced → primary)
db_role() { local up recovery ro; source $S/db/$(ipn $1); [[ $up == 1 ]] || return 0
  if [[ $recovery == t ]]; then echo standby; elif [[ $ro == on ]]; then echo fenced; else echo primary; fi; }
ip_of() { ipn $1; }
# deploy.sh ops()가 부르는 것들: 실제 원격 실행 대신 상태 파일 갱신 블록만 돌린다(ops는 하위 셸에서 불러 환경 변수가 남지 않게)
run_role() { shift 2; local kv; for kv in "$@"; do export "$kv"; done; bash $S/reset.sh >/dev/null; }
GEN=$S; echo "{\"db-1\":\"$IP1\",\"db-2\":\"$IP2\"}" > $S/private_ips.json
TF=(echo http://198.51.100.70)
source $S/deploy_funcs.zsh

after_failover() { setdb $IP1 1 f on; setdb $IP2 1 f off; printf 'PRIMARY=%s\nSTANDBY=\nFENCE=%s\n' $IP2 $IP1 > $S/state; }
second_failure() {   # 주 서버 db-2 장애 → 3초 뒤 복귀
  setdb $IP2 0 f off
  INTERVAL=0.2 THRESHOLD=3 CHECK_TIMEOUT=1 bash $S/watchdog.sh & local w=$!
  sleep 3; setdb $IP2 1 f off; sleep 2; kill $w 2>/dev/null; wait $w 2>/dev/null
  local up recovery ro; for ip in $IP1 $IP2; do source $S/db/$ip; echo "    $ip 복구 모드=$recovery 읽기 전용=$ro"; done
}
show() { echo "    상태 파일: $(tr '\n' ' ' < $S/state)"; }

echo "## 1. 안전장치가 없던 판(d7e7e54)의 동작: 펜싱 서버를 대기로 기록한 경우"
after_failover
DB_PRIMARY=$IP2 DB_STANDBY=$IP1 RESET_FAILOVER_STATE=auto bash $S/reset.sh >/dev/null; show
second_failure

echo "## 2. 지금 코드: 페일오버 직후 deploy.sh ops"
after_failover
( ops ) 2>&1 | sed 's/^/    /'; echo "    종료 코드 ${pipestatus[1]}"; show

echo "## 3. 지금 코드: RESET_FAILOVER_STATE=no(감시 상태 유지, 설정만 다시 적용)"
after_failover
( RESET_FAILOVER_STATE=no ops ) 2>&1 | sed 's/^/    /'; show

echo "## 4. 지금 코드: README 순서(deploy.sh db로 db-1을 대기로 다시 만든 뒤 ops) → 다음 장애"
after_failover; setdb $IP1 1 t off
( ops ) 2>&1 | sed 's/^/    /'; show
second_failure
