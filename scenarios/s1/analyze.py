#!/usr/bin/env python3
"""S1 결과 분석: 쓰기 프로브 로그에서 중단 구간 · 실패 수, 새 주 서버의 행과 대조해 손실 수를 낸다.
사용법: python3 analyze.py <결과 폴더> <새 주 서버 이름>"""
import subprocess, sys, pathlib, collections
out = pathlib.Path(sys.argv[1]); newp = sys.argv[2]
rows = [l.split() for l in open(out / 'probe.log') if l.strip()]
# 형식: 날짜 시각 room code time
ok = [r for r in rows if r[3] == '200']; bad = [r for r in rows if r[3] != '200']
print(f"요청 {len(rows)} · 성공 {len(ok)} · 실패 {len(bad)} {dict(collections.Counter(r[3] for r in bad))}")
if bad:
    print(f"첫 실패 {bad[0][1]} · 마지막 실패 {bad[-1][1]}")
    nxt = [r for r in rows if r[1] > bad[-1][1] and r[3] == '200']
    if nxt: print(f"실패 뒤 첫 성공 {nxt[0][1]}")
slow = [r for r in ok if float(r[4]) > 1.0]
print(f"성공했지만 1초 넘게 걸린 요청 {len(slow)}건" + (f" (최대 {max(float(r[4]) for r in slow):.2f}s)" if slow else ''))
run = rows[0][2].split('-')[1]
ssh = ['ssh', '-F', str(pathlib.Path(__file__).resolve().parents[2] / 'config/.generated/ssh_config'), newp,
       f"sudo -u postgres psql -qAt -d laundry -c \"SELECT room FROM users WHERE room LIKE 's1-{run}-%'\""]
present = set(subprocess.run(ssh, capture_output=True, text=True, timeout=60).stdout.split())
acked = {r[2] for r in ok}
lost = sorted(acked - present)
print(f"성공 응답 {len(acked)}건 중 새 주 서버({newp})에 없는 것 {len(lost)}건 {lost[:5]}")
print(f"실패 응답이었지만 실제로는 저장된 것 {len({r[2] for r in bad} & present)}건")
