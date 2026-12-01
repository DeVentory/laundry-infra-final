#!/usr/bin/env python3
"""Mac(VPN)에서 LB로 0.2초마다 쓰기(신규 호실 등록)를 보내 기록한다. 사용법: probe_local.py <LB> <초> <출력>"""
import datetime, json, sys, time, urllib.request
lb, dur, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
run = int(time.time()); end = time.time() + dur; i = 0
with open(out, 'w') as f:
    while time.time() < end:
        i += 1; room = f"s4-{run}-{i}"
        t = datetime.datetime.now(datetime.timezone.utc).strftime('%F %T.%f')[:-3]
        req = urllib.request.Request(f"http://{lb}/api/login", data=json.dumps({'room': room, 'name': 'probe'}).encode(),
                                     headers={'Content-Type': 'application/json'})
        s = time.time()
        try:
            code = urllib.request.urlopen(req, timeout=3).status
        except urllib.error.HTTPError as e:
            code = e.code
        except Exception:
            code = 0
        f.write(f"{t} {room} {code:03d} {time.time()-s:.3f}\n"); f.flush()
        time.sleep(0.2)
