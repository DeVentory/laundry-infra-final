#!/usr/bin/env python3
"""ops-1에서 실행: Prometheus 즉시 조회. 사용법: python3 - <질의> [<질의> ...] (표준 입력으로 스크립트 전달)"""
import json, sys, urllib.parse, urllib.request
for q in sys.argv[1:]:
    url = 'http://127.0.0.1:9090/api/v1/query?' + urllib.parse.urlencode({'query': q})
    res = json.load(urllib.request.urlopen(url, timeout=20))['data']['result']
    for r in res:
        print(q, r['metric'].get('instance', ''), r['value'][1])
    if not res:
        print(q, '(결과 없음)')
