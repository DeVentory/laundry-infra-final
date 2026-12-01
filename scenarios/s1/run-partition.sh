#!/bin/zsh
# S1: 주 DB 서버 네트워크 단절(서버 다운과 같은 효과) 주입과 측정. Mac에서 실행.
# 사용법: scenarios/s1/run-partition.sh <라벨> <주 서버 이름 db-1|db-2> [단절 초=60]
# 1) loadgen에서 0.2초마다 쓰기 프로브(LB 경유) 2) 주 서버 5432 인바운드 차단 3) 감시 · 승격 4) 차단 해제 → 펜싱 확인
set -uo pipefail
ROOT=${0:A:h:h:h}; LABEL=$1; P=$2; HOLD=${3:-60}
S=(ssh -F $ROOT/config/.generated/ssh_config)
OUT=$ROOT/evidence/s1/$LABEL; mkdir -p $OUT
LB=$(${TF_BIN:-$(command -v terraform || echo ~/.local/bin/terraform)} -chdir=$ROOT/terraform output -raw service_url | grep -oE '[0-9.]+')
timeout 20 $S loadgen-1 'cat > /tmp/probe-writes.sh && chmod +x /tmp/probe-writes.sh && rm -f /tmp/probe.log' < $ROOT/scenarios/s1/probe-writes.sh \
  || { echo "loadgen 준비 실패(이전 로그가 섞일 수 있어 중단)"; exit 1; }
timeout 20 $S loadgen-1 "nohup /tmp/probe-writes.sh $LB $((HOLD + 60)) /tmp/probe.log >/dev/null 2>&1 &"
sleep 15
echo "단절 시작(UTC) $(timeout 20 $S $P 'date -u +%T.%3N; sudo iptables -I INPUT -p tcp --dport 5432 -j DROP' )" | tee $OUT/timeline.txt
sleep $HOLD
echo "단절 해제(UTC) $(timeout 20 $S $P 'date -u +%T.%3N; sudo iptables -D INPUT -p tcp --dport 5432 -j DROP' )" | tee -a $OUT/timeline.txt
sleep 50
timeout 30 $S loadgen-1 'cat /tmp/probe.log' > $OUT/probe.log
timeout 30 $S ops-1 'sudo tail -n 60 /var/log/laundry-failover.log; sudo cat /var/lib/laundry-failover/state' > $OUT/failover.log
for n in web-1 web-2; do timeout 30 $S $n "sudo journalctl -u laundry --since '-3min' --no-pager -o short-precise | grep -v STATS | tail -n 40" > $OUT/app-$n.log; done
echo "수집 완료: $OUT"
