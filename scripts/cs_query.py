#!/usr/bin/env python3
"""읽기 전용 CloudStack API 조회. 키는 출력하지 않는다.
사용법: python3 -I scripts/cs_query.py <tfvars> <command> [key=value ...] [--fields a,b,c]"""
import sys, json, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cs_expunge import load_keys, call
args = sys.argv[3:]; fields = None
if "--fields" in args:
    i = args.index("--fields"); fields = args[i+1].split(","); args = args[:i] + args[i+2:]
cmd = sys.argv[2]
assert cmd.startswith(("list", "query")), "읽기 전용 명령만 허용"
k, s = load_keys(sys.argv[1])
r = call(k, s, cmd, **dict(a.split("=", 1) for a in args))
body = next(iter(r.values())) if "error" not in r else r
if fields and isinstance(body, dict):
    for key, val in body.items():
        if isinstance(val, list):
            for item in val:
                print({f: item.get(f) for f in fields})
else:
    print(json.dumps(body, ensure_ascii=False)[:3000])
