import gzip, zlib, socket, time, sys
enc, trail = sys.argv[1], bytes.fromhex(sys.argv[2])
frame = gzip.compress(b'{"a":1}') if enc == 'gzip' else zlib.compress(b'{"a":1}')
s = socket.create_connection(('127.0.0.1', 18087), timeout=3)
s.sendall(f'POST /nope HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Encoding: {enc}\r\nTransfer-Encoding: chunked\r\n\r\n'.encode())
s.sendall(b'%x\r\n' % len(frame) + frame + b'\r\n'); time.sleep(0.5)
try: s.sendall(b'%x\r\n' % len(trail) + trail + b'\r\n0\r\n\r\n'); print(enc, sys.argv[2], '응답:', s.recv(200).split(b'\r\n')[0])
except Exception as e: print(enc, sys.argv[2], '응답 없음', type(e).__name__)
