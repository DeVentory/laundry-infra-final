// 부하 시험용 계측: APP_STATS=1이면 2초마다 이벤트 루프 지연 · DB 풀 상태 · 쿼리 시간 · 처리 중 요청 수를 한 줄로 남긴다.
const { monitorEventLoopDelay } = require('perf_hooks');

function start(db) {
  if (process.env.APP_STATS !== '1') return (req, res, next) => next();
  const h = monitorEventLoopDelay({ resolution: 10 });
  h.enable();
  let inflight = 0, done = 0;
  setInterval(() => {
    const q = db.qstat;
    if (done || inflight || q.n) {
      console.log('STATS ' + JSON.stringify({
        t: new Date().toISOString(), req: done, inflight,
        lag_p99_ms: +(h.percentile(99) / 1e6).toFixed(1), lag_max_ms: +(h.max / 1e6).toFixed(1),
        pool: db.poolState(), q_n: q.n, q_avg_ms: q.n ? +(q.sumMs / q.n).toFixed(1) : 0, q_max_ms: +q.maxMs.toFixed(1),
      }));
    }
    h.reset(); done = 0; q.n = 0; q.sumMs = 0; q.maxMs = 0;
  }, 2000).unref();
  return (req, res, next) => { inflight++; res.on('finish', () => { inflight--; done++; }); res.on('close', () => { if (!res.writableFinished) inflight--; }); next(); };
}

module.exports = { start };
