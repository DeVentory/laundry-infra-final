const express = require(process.argv[2] + '/node_modules/express');
const app = express();
app.use(express.json());            // app/server.js:82 과 같은 설정
app.get('/healthz', (q, s) => s.send('ok'));
app.listen(18087, '127.0.0.1', () => console.log('listening'));
