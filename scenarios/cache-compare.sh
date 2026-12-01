#!/bin/zsh
# 캐시 효과 측정: 같은 부하를 캐시 켬/끔으로 돌려 적중률 · DB 트랜잭션 수 · 지연을 비교한다. Mac에서 실행.
# 사용법: scenarios/cache-compare.sh <on|off> <라벨>   (off는 미리 CACHE_DISABLED=1 config/deploy.sh web 으로 끈 상태)
set -uo pipefail
ROOT=${0:A:h:h}; MODE=$1; OUT=$ROOT/evidence/cache/$2; mkdir -p $OUT
S=(ssh -F $ROOT/config/.generated/ssh_config)
LB=$(${TF_BIN:-$(command -v terraform || echo ~/.local/bin/terraform)} -chdir=$ROOT/terraform output -raw service_url | grep -oE '[0-9.]+')
W1=$(python3 -c "import json;print(json.load(open('$ROOT/config/.generated/private_ips.json'))['web-1'])")
PRI=$(for n in db-1 db-2; do [[ $($S $n "sudo -u postgres psql -qAtc 'SELECT pg_is_in_recovery()'" 2>/dev/null) == f ]] && echo $n; done | head -1)
snap() { # 캐시 적중 · 실패, DB 커밋 수
  local c d
  c=$(print -r -- "$(grep '^CACHE_PASSWORD=' $ROOT/config/.generated/secrets.env | cut -d= -f2)" | $S cache-1 'read -r p; REDISCLI_AUTH=$p valkey-cli -h $(hostname -I | cut -d" " -f1) info stats | grep -E "^keyspace_(hits|misses):" | tr -d "\r" | tr "\n" " "' 2>/dev/null)
  d=$($S $PRI "sudo -u postgres psql -qAt -d laundry -c \"SELECT xact_commit FROM pg_stat_database WHERE datname='laundry'\"" 2>/dev/null)
  echo "$c xact_commit:$d"
}
run() { # $1=이름 $2=BASE $3=rate $4=시간
  local b a; b=$(snap)
  timeout 400 $S loadgen-1 "cd ~/load && k6 run -q -e BASE=$2 -e STAGES=$3 -e STEP=$4 ramp.js" > $OUT/$1.json 2>/dev/null
  a=$(snap); echo "$1 before: $b" >> $OUT/stats.txt; echo "$1 after:  $a" >> $OUT/stats.txt
}
echo "mode=$MODE primary=$PRI $(date -u +%FT%TZ)" > $OUT/stats.txt
run lb-50 http://$LB 50 170s
run web1-800 http://$W1 800 50s
cat $OUT/stats.txt
