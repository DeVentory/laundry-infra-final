// DB 연결 계층: 주 서버(쓰기 가능)를 직접 찾아 연결한다.
//
// node-postgres(pg 8.x)는 libpq의 다중 호스트 · target_session_attrs를 지원하지 않는다.
// 그래서 DB_HOSTS의 각 서버에 `SELECT pg_is_in_recovery()`를 물어 false(=주 서버)인 곳에 풀을 만든다.
// 연결 오류나 읽기 전용 오류가 나면 주 서버를 다시 찾고 한 번만 재시도한다.
const { Pool } = require('pg');

const HOSTS = (process.env.DB_HOSTS || '').split(',').map(h => h.trim()).filter(Boolean);
const BASE = {
  port: Number(process.env.DB_PORT || 5432),
  database: process.env.DB_NAME || 'laundry',
  user: process.env.DB_USER || 'laundry',
  password: process.env.DB_PASSWORD,
  connectionTimeoutMillis: Number(process.env.DB_CONNECT_TIMEOUT_MS || 2000),
  // 응답 없는 서버(네트워크 단절)에서 쿼리가 TCP 재전송 동안 몇 분씩 묶이지 않도록 클라이언트 쪽 시간 제한(S1 개선, 11/30)
  query_timeout: Number(process.env.DB_QUERY_TIMEOUT_MS || 2000),
  // 서버 쪽 제한을 클라이언트 제한보다 짧게: 클라이언트가 포기한 쓰기가 나중에 서버에서 커밋되어 재시도가 자기 예약과 충돌(409)하는 것을 줄인다
  statement_timeout: Number(process.env.DB_STATEMENT_TIMEOUT_MS || 1500),
  // 전송 구간 암호화(12/01): 서버는 Ubuntu 기본 자체 서명 인증서라 인증서 검증은 하지 않는다(암호화만, 서버 신원 확인은 남은 일)
  ssl: process.env.DB_SSL === '0' ? false : { rejectUnauthorized: false },
  max: Number(process.env.DB_POOL_MAX || 10),
  // 유휴 연결을 닫기까지의 시간(0 = 닫지 않음). 부하 시험에서 연결 재생성 비용을 비교하려고 설정으로 뺐다
  idleTimeoutMillis: Number(process.env.DB_IDLE_TIMEOUT_MS ?? 10000),
};

// 주 서버를 다시 찾아야 하는 오류: 연결 실패 · 종료, 읽기 전용(대기 서버), 복구 중
const RETRYABLE_CODES = new Set(['ECONNREFUSED', 'ECONNRESET', 'ETIMEDOUT', 'EHOSTUNREACH', 'EPIPE',
  '57P01', '57P02', '57P03', '25006', '08000', '08003', '08006']);
const isRetryable = err => RETRYABLE_CODES.has(err.code) ||
  /Connection terminated|timeout exceeded when trying to connect|Query read timeout|Cannot use a pool after calling end/i.test(err.message || '');

let current = null;      // { host, pool }
let discovering = null;  // 동시에 여러 요청이 다시 찾지 않도록 하나만 진행

async function probe(host) {
  const pool = new Pool({ ...BASE, host, max: 1 });
  pool.on('error', () => {});
  try {
    // 대기 서버이거나, 감시 스크립트가 읽기 전용으로 막은(펜싱) 이전 주 서버면 고르지 않는다
    const { rows: [r] } = await pool.query(
      "SELECT pg_is_in_recovery() AS standby, current_setting('default_transaction_read_only') = 'on' AS fenced");
    return !r.standby && !r.fenced;
  } catch {
    return false;
  } finally {
    await pool.end().catch(() => {});
  }
}

async function discover() {
  for (const host of HOSTS) {
    if (await probe(host)) {
      if (current?.host === host) return current;
      const old = current;
      const pool = new Pool({ ...BASE, host });
      pool.on('error', err => console.error(`⚠️ PostgreSQL(${host}) 연결 오류:`, err.message));
      current = { host, pool };
      console.log(`🗄️ 주 DB 서버: ${host}`);
      if (old) old.pool.end().catch(() => {});
      return current;
    }
  }
  if (current) current.pool.end().catch(() => {});   // 못 찾으면 이전 풀도 정리(풀 누수 방지)
  current = null;
  throw Object.assign(new Error('쓰기 가능한 DB 서버를 찾지 못했습니다'), { code: 'NO_PRIMARY' });
}

// failedPool: 오류가 난 풀. 이미 다른 요청이 새 풀로 바꿨으면 그 풀을 그대로 쓴다(풀이 겹겹이 새는 것 방지).
function rediscover(failedPool) {
  if (failedPool && current && current.pool !== failedPool) return Promise.resolve(current);
  if (!discovering) discovering = discover().finally(() => { discovering = null; });
  return discovering;
}

async function getPool() {
  return (current || await rediscover()).pool;
}

// 계측(APP_STATS=1일 때 stats.js가 2초마다 기록): 쿼리 수 · 최대/합계 소요 시간
const qstat = { n: 0, sumMs: 0, maxMs: 0 };
function poolState() {
  const p = current?.pool;
  return p ? { total: p.totalCount, idle: p.idleCount, waiting: p.waitingCount } : null;
}
async function timed(pool, text, params) {
  const t = performance.now();
  try { return await pool.query(text, params); }
  finally { const ms = performance.now() - t; qstat.n++; qstat.sumMs += ms; if (ms > qstat.maxMs) qstat.maxMs = ms; }
}

// 단일 쿼리. 주 서버 전환으로 실패하면 다시 찾아 한 번 재시도한다.
async function query(text, params) {
  const pool = await getPool();
  try {
    return await timed(pool, text, params);
  } catch (err) {
    if (!isRetryable(err)) throw err;
    return timed((await rediscover(pool)).pool, text, params);
  }
}

// 트랜잭션. 재시도는 하지 않는다(중간까지 반영된 작업을 다시 하면 안 되므로). 오류면 다음 요청이 주 서버를 다시 찾게 한다.
async function transaction(fn) {
  let client;
  try {
    client = await (await getPool()).connect();
  } catch (err) {
    if (isRetryable(err)) current = null;
    throw err;
  }
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    if (isRetryable(err)) current = null;
    client.release(err);   // 오류 난 연결은 풀로 돌려보내지 않고 버린다
    client = null;
    throw err;
  } finally {
    if (client) client.release();
  }
}

const currentHost = () => current?.host || null;

// 지금 붙어 있는 서버가 여전히 쓰기 가능한 주 서버인지 확인한다(펜싱 · 대기 전환 감지). 아니면 다시 찾는다.
const WRITABLE_SQL = "SELECT NOT pg_is_in_recovery() AND current_setting('default_transaction_read_only') = 'off' AS ok";
async function verifyPrimary() {
  const pool = await getPool();
  let ok = false;
  try { ok = (await pool.query(WRITABLE_SQL)).rows[0].ok; } catch { ok = false; }
  if (!ok) await rediscover(pool);
  return ok;
}
if (process.env.DB_VERIFY_INTERVAL_MS !== '0') {
  setInterval(() => verifyPrimary().catch(() => {}), Number(process.env.DB_VERIFY_INTERVAL_MS || 5000)).unref();
}

module.exports = { query, transaction, currentHost, rediscover, verifyPrimary, HOSTS, qstat, poolState };
