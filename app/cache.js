// 조회 캐시(cache-aside): Valkey(Redis 호환)에 날짜별 예약 목록을 짧게 저장한다.
// 캐시는 필수 의존이 아니다. 연결이 안 되거나 오류가 나면 DB로 바로 간다.
const { createClient } = require('redis');

const URL = process.env.CACHE_URL; // 예: redis://:비밀번호@192.168.20.x:6379
const TTL = Number(process.env.CACHE_TTL_SECONDS || 30);
let client = null;
let ready = false;

if (URL) {
  client = createClient({
    url: URL,
    socket: { connectTimeout: 1000, reconnectStrategy: retries => Math.min(retries * 500, 5000) },
    disableOfflineQueue: true, // 끊겨 있을 때 명령을 쌓지 않고 바로 실패 → DB로 간다
  });
  client.on('ready', () => { ready = true; console.log('🧊 캐시 연결됨'); });
  client.on('end', () => { ready = false; });
  client.on('error', err => {
    if (ready) console.error('⚠️ 캐시 오류:', err.message);
    ready = false;
  });
  client.connect().catch(() => {});
}

// v2: 공개 조회에서 이름을 뺀 뒤(12/01) 옛 형식(이름 포함) 캐시가 나가지 않도록 키 이름을 바꿈
const key = date => `reservations:v2:${date}`;

async function getReservations(date) {
  if (!ready) return null;
  try {
    const v = await client.get(key(date));
    return v ? JSON.parse(v) : null;
  } catch { return null; }
}

async function setReservations(date, rows) {
  if (!ready) return;
  try { await client.set(key(date), JSON.stringify(rows), { EX: TTL }); } catch { /* 캐시 실패는 무시 */ }
}

async function invalidate(...dates) {
  if (!ready) return;
  try { await client.del(dates.filter(Boolean).map(key)); } catch { /* TTL이 지나면 사라진다 */ }
}

// 여러 날짜에 걸친 변경(이름 변경 · 거주자 삭제 등)은 날짜별 캐시를 모두 지운다.
async function invalidateAll() {
  if (!ready) return;
  try {
    const keys = [];
    for await (const k of client.scanIterator({ MATCH: 'reservations:*', COUNT: 100 })) keys.push(...[].concat(k));
    if (keys.length) await client.del(keys);
  } catch { /* TTL이 지나면 사라진다 */ }
}

const status = () => (URL ? (ready ? 'up' : 'down') : 'disabled');

module.exports = { getReservations, setReservations, invalidate, invalidateAll, status };
