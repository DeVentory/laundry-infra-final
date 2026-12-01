import socket,time,sys,statistics
def m(h,p,n=25):
    out=[]
    for _ in range(n):
        t=time.perf_counter()
        try:
            s=socket.create_connection((h,p),timeout=3); out.append((time.perf_counter()-t)*1000); s.close()
        except Exception: out.append(3000)
        time.sleep(0.1)
    out.sort(); return f"{h}:{p} p50={out[len(out)//2]:.1f}ms p95={out[int(len(out)*.95)-1]:.1f}ms max={out[-1]:.1f}ms"
print(sys.argv[1], m('192.168.20.x',5432), '|', m('192.168.20.x',6379), '|', m('127.0.0.1',3000))
