#!/bin/bash
# loadgen-1에서 실행: 단계별 도착률로 k6를 돌리고 결과를 <폴더>/stage-<rate>.json에 남긴다. 실패율 1% 넘으면 다음 단계 중단.
# 사용법: run-stages.sh <BASE URL> <폴더> <단계(초)> <rate> [<rate> ...]
cd ~/load; BASE=$1; DIR=$2; STEP=$3; shift 3; mkdir -p $DIR
for r in "$@"; do s=$(date -u +%FT%TZ); k6 run -q -e BASE=$BASE -e STAGES=$r -e STEP=$STEP ramp.js > $DIR/stage-$r.json 2>/dev/null; e=$(date -u +%FT%TZ); echo "$r $s $e" >> $DIR/stages.log
  python3 -c "import json,sys;r=open('$DIR/stage-$r.json').read();m=json.loads(r[r.index('{\"metrics'):])['metrics'];sys.exit(1 if m['server_errors']['values']['rate']>0.01 else 0)" || { echo "stop at $r" >> $DIR/stages.log; break; }
done; echo done >> $DIR/stages.log
