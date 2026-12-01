#!/bin/bash
# 쓰기 가용성 측정: LB로 0.2초마다 새 호실 등록(INSERT)을 보내고 결과를 기록한다. loadgen-1에서 실행.
# 사용법: probe-writes.sh <LB 주소> <초> <출력 파일>
LB=$1; DUR=$2; OUT=$3; RUN=$(date +%s)
end=$(( $(date +%s) + DUR )); i=0
while [ $(date +%s) -lt $end ]; do
  i=$((i+1)); room="s1-$RUN-$i"
  t=$(date '+%F %T.%3N')
  r=$(curl -s -m 3 -o /tmp/probe.body -w '%{http_code} %{time_total}' -XPOST "http://$LB/api/login" \
      -H 'content-type: application/json' -d "{\"room\":\"$room\",\"name\":\"probe\"}")
  echo "$t $room $r" >> "$OUT"
  sleep 0.2
done
