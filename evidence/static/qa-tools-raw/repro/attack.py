import gzip, http.client
body = gzip.compress(b'{"a":1}') + b'TRAILING-GARBAGE'
c = http.client.HTTPConnection('127.0.0.1', 18087, timeout=3)
c.request('POST', '/nope', body=body, headers={'Content-Type': 'application/json', 'Content-Encoding': 'gzip'})
r = c.getresponse(); print('응답', r.status)
