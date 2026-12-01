#!/bin/zsh
# 앱 권한 확인 · 입력 검증 시험(보안 감사 반영 전후 비교, 12/01). Mac(학교 VPN)에서 LB로 실행.
# 사용: scenarios/security/app-authz.sh <LB 주소> <결과 파일>
# 시험 데이터만 쓴다(호실 sec-…, 이름 victim-… / attacker). 스크립트 문자열 대신 무해한 <b> 태그로 저장 여부만 본다.
set -u
LB=$1 OUT=$2 TS=$(date +%H%M%S)
D=$(TZ=Asia/Seoul date -v+2d +%Y-%m-%d)
j() { curl -s -m 5 -o /tmp/authz.body -w '%{http_code}' -H 'content-type: application/json' "$@"; }
log() { print -r -- "$*" | tee -a $OUT; }
# 세탁기(washer · both)가 비어 있는 1시간 칸을 고른다(부하 시험 데이터가 많아 임의 시각은 409가 나기 쉬움)
H=$(curl -s -m 5 "http://$LB/api/reservations?date=$D" | python3 -c '
import json,sys
busy=[(r["start_time"][:5],r["end_time"][:5]) for r in json.load(sys.stdin) if r["machine"] in ("washer","both")]
for h in range(21,6,-1):
    s,e=f"{h:02d}:00",f"{h+1:02d}:00"
    if all(not(s<be and bs<e) for bs,be in busy): print(h); break')
[ -z "$H" ] && { echo "빈 칸 없음: $D"; exit 1; }
ST=$(printf %02d:00 $H); EN=$(printf %02d:00 $((H+1)))
log "# 앱 권한 시험 $(date '+%m/%d %H:%M:%S %Z')  LB=<LB> 날짜=$D $ST~$EN"

log "1) 공개 조회 응답에 이름(name) 필드가 있는가"
curl -s -m 5 "http://$LB/api/reservations?date=$D" -o /tmp/authz.list
log "   예약 $(python3 -c 'import json,sys;print(len(json.load(open("/tmp/authz.list"))))')건, name 필드 포함: $(python3 -c 'import json;d=json.load(open("/tmp/authz.list"));print(any("name" in r for r in d))')"

log "2) 피해자 등록 후 본인 예약"
log "   로그인 sec-$TS/victim-$TS → $(j -XPOST http://$LB/api/login -d "{\"room\":\"sec-$TS\",\"name\":\"victim-$TS\"}")"
c=$(j -XPOST http://$LB/api/reservations -d "{\"room\":\"sec-$TS\",\"name\":\"victim-$TS\",\"date\":\"$D\",\"start_time\":\"$ST\",\"end_time\":\"$EN\",\"machine\":\"washer\"}")
ID=$(python3 -c 'import json;print(json.load(open("/tmp/authz.body")).get("id",""))' 2>/dev/null)
log "   예약 생성 → $c (id=${ID:-없음})"

log "3) 등록되지 않은 호실 · 이름으로 예약(남을 사칭)"
log "   → $(j -XPOST http://$LB/api/reservations -d "{\"room\":\"sec-x$TS\",\"name\":\"attacker\",\"date\":\"$D\",\"start_time\":\"$ST\",\"end_time\":\"$EN\",\"machine\":\"dryer\"}")  (기대: 403)"

log "4) 호실만 알고 피해자 예약 삭제(이름 없이)"
[ -n "$ID" ] && log "   → $(j -XDELETE http://$LB/api/reservations/$ID -d "{\"room\":\"sec-$TS\"}")  (기대: 400/403)"
log "5) 호실 + 틀린 이름으로 삭제"
[ -n "$ID" ] && log "   → $(j -XDELETE http://$LB/api/reservations/$ID -d "{\"room\":\"sec-$TS\",\"name\":\"attacker\"}")  (기대: 403)"
log "6) 본인(호실 + 등록 이름) 삭제"
[ -n "$ID" ] && log "   → $(j -XDELETE http://$LB/api/reservations/$ID -d "{\"room\":\"sec-$TS\",\"name\":\"victim-$TS\"}")  (기대: 200)"

log "7) HTML 태그가 든 호실 등록(저장형 XSS 입구)"
log "   → $(j -XPOST http://$LB/api/login -d "{\"room\":\"<b>s$TS</b>\",\"name\":\"x\"}")  (기대: 400)"
log "8) 응답 헤더 X-Powered-By"
XP=$(curl -s -m 5 -D - -o /dev/null "http://$LB/api/reservations?date=$D" | grep -i '^x-powered-by' | tr -d '\r')
log "   → ${XP:-(없음)}"
log "9) 잘못된 날짜 형식 조회(캐시 키 남용)"
log "   → $(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://$LB/api/reservations?date=aaaa")  (기대: 400)"
