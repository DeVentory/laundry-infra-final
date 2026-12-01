#!/bin/zsh
# S4: 유출된 DB 비밀번호 교체를 쓰기 부하 중에 실행하고 영향(실패 건수 · 구간)을 잰다. Mac에서 실행.
# 사용법: scenarios/s4/run-rotation.sh <naive|rolling>
set -uo pipefail
ROOT=${0:A:h:h:h}; MODE=$1; OUT=$ROOT/evidence/s4/rotation-$MODE${RUN_SUFFIX:-}; mkdir -p $OUT; rm -f $OUT/timeline.txt
S=(ssh -F $ROOT/config/.generated/ssh_config)
LB=$(${TF_BIN:-$(command -v terraform || echo ~/.local/bin/terraform)} -chdir=$ROOT/terraform output -raw service_url | grep -oE '[0-9.]+')
# 프로브는 Mac(VPN)에서 보낸다(사용자 위치에서 본 영향). 12/01 처음 측정 때는 ops 계층이 LB로 나갈 수 없었고, 이후 ops→LB:80을 허용함
python3 $ROOT/scenarios/s4/probe_local.py $LB 90 $OUT/probe.log &
PROBE=$!
sleep 15
$ROOT/config/rotate-db-password.sh $MODE $OUT
wait $PROBE
python3 - $OUT <<'PY'
import sys, collections
rows=[l.split() for l in open(sys.argv[1]+'/probe.log') if l.strip()]
bad=[r for r in rows if r[3]!='200']
print(f"요청 {len(rows)} · 성공 {len(rows)-len(bad)} · 실패 {len(bad)} {dict(collections.Counter(r[3] for r in bad))}")
if bad: print(f"첫 실패 {bad[0][1]} · 마지막 실패 {bad[-1][1]}")
PY
