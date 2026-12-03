import gzip, zlib, socket, time, sys
mode = sys.argv[1]
frame = gzip.compress(b'{"a":1}') if mode.startswith('gzip') else zlib.compress(b'{"a":1}')
enc = 'gzip' if mode.startswith('gzip') else 'deflate'
trail = b'\x00' * 64 if 'zero' in mode else b'TRAILING-GARBAGE'
s = socket.create_connection(('127.0.0.1', 18087), timeout=3)
hdr = f'POST /nope HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Encoding: {enc}\r\nTransfer-Encoding: chunked\r\n\r\n'
s.sendall(hdr.encode())
s.sendall(b'%x\r\n' % len(frame) + frame + b'\r\n')
time.sleep(0.5)
s.sendall(b'%x\r\n' % len(trail) + trail + b'\r\n0\r\n\r\n')
try: print(mode, '응답:', s.recv(200).split(b'\r\n')[0])
except Exception as e: print(mode, '응답 없음', e)
