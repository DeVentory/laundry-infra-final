const express = require('express');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

// 필수 환경 변수가 없으면 약한 기본값으로 뜨지 않고 바로 종료한다
const missingEnv = ['DB_HOSTS', 'DB_PASSWORD', 'ADMIN_PASSWORD'].filter(k => !process.env[k]);
if (missingEnv.length) {
  console.error(`❌ 환경 변수가 설정되지 않았습니다: ${missingEnv.join(', ')}`);
  process.exit(1);
}

const app = express();
app.disable('x-powered-by');
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD;
// DB: 주 서버를 직접 찾아 연결(db.js), 캐시: Valkey 조회 캐시(cache.js, 없어도 동작)
const db = require('./db');
const cache = require('./cache');
const query = db.query;

// Express 4는 async 핸들러의 예외를 잡지 않으므로 감싸서 500으로 응답한다
const wrap = fn => (req, res, next) => fn(req, res, next).catch(err => {
  console.error('❌', req.method, req.path, err.message);
  if (!res.headersSent) res.status(500).json({ error: '서버 오류가 발생했습니다' });
});

// 관리자 비밀번호 비교: 길이 · 내용과 무관하게 같은 시간이 걸리도록 해시 뒤 timingSafeEqual(보안 감사 반영, 12/01)
const sha = v => crypto.createHash('sha256').update(String(v ?? '')).digest();
const isAdminPassword = v => typeof v === 'string' && crypto.timingSafeEqual(sha(v), sha(ADMIN_PASSWORD));

// 입력 형식: 호실은 영문 · 숫자 · 한글 · 하이픈 20자 이내(HTML · 스크립트 문자를 막음), 이름은 30자 이내
const ROOM_RE = /^[0-9A-Za-z가-힣-]{1,20}$/;
const NAME_MAX = 30;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const validRoom = v => typeof v === 'string' && ROOM_RE.test(v.trim());
const validName = v => typeof v === 'string' && v.trim().length > 0 && v.trim().length <= NAME_MAX;

// 쓰기 요청의 본인 확인: 호실과 이름이 등록된 거주자와 일치해야 한다.
// 이름은 공개 조회에 나오지 않으므로(아래 GET) 호실을 아는 것만으로는 남의 예약을 만들거나 지울 수 없다.
async function isResident(room, name) {
  const { rows } = await query('SELECT 1 FROM users WHERE room = $1 AND name = $2', [room, name]);
  return rows.length > 0;
}

function requireAdmin(req, res, next) {
  if (!isAdminPassword(req.headers['x-admin-password'])) {
    return res.status(401).json({ error: '관리자 비밀번호가 올바르지 않습니다' });
  }
  next();
}

// ─── 날짜 유틸 ────────────────────────────────────────────────────────────

function todayKST() {
  return new Date().toLocaleDateString('sv-SE', { timeZone: 'Asia/Seoul' });
}

function addDays(isoDate, n) {
  const d = new Date(isoDate + 'T00:00:00');
  d.setDate(d.getDate() + n);
  return d.toLocaleDateString('sv-SE');
}

// ─── 오래된 예약 정리 (7일 이전) ──────────────────────────────────────────

async function cleanup() {
  const cutoff = addDays(todayKST(), -7);
  try {
    await query('DELETE FROM reservations WHERE date < $1', [cutoff]);
    await cache.invalidateAll();
    console.log(`🧹 cleanup: ${cutoff} 이전 예약 정리 완료`);
  } catch (err) {
    console.error('⚠️ cleanup 실패:', err.message);
  }
}

db.rediscover().then(cleanup).catch(err => console.error('⚠️ 시작 시 DB 연결 실패:', err.message));

// ─── 미들웨어 ─────────────────────────────────────────────────────────────

app.use(require('./stats').start(db));
app.use(express.json());

// 헬스 체크: 이 web 서버가 주 DB에 쿼리할 수 있는지. 캐시 상태는 참고용(캐시 장애는 서비스 장애가 아님)
app.get('/healthz', async (req, res) => {
  try {
    // 붙어 있는 서버가 쓰기 가능한 주 서버가 아니면(대기 · 펜싱) 다시 찾은 뒤 결과를 알린다
    const writable = await db.verifyPrimary();
    if (!writable) await query('SELECT 1');   // 재탐색 뒤 새 주 서버로 확인(실패하면 503)
    res.json({ status: 'ok', web: os.hostname(), db: db.currentHost(), cache: cache.status(), switched: !writable });
  } catch (err) {
    console.error('❌ healthz:', err.message);   // 오류 내용(내부 주소가 들어갈 수 있음)은 응답에 싣지 않고 로그에만
    res.status(503).json({ status: 'db_unavailable', web: os.hostname() });
  }
});
app.use(express.static(path.join(__dirname, 'public')));

app.get('/admin', (req, res) => {
  res.sendFile(path.join(__dirname, 'views', 'admin.html'));
});

// ─── API ──────────────────────────────────────────────────────────────────

// POST /api/login
app.post('/api/login', wrap(async (req, res) => {
  if (typeof req.body.room !== 'string' || typeof req.body.name !== 'string') {
    return res.status(400).json({ error: '호실과 이름을 입력해주세요' });
  }
  const room = req.body.room.trim();
  const name = req.body.name.trim();

  if (!room || !name) return res.status(400).json({ error: '호실과 이름을 입력해주세요' });
  if (!validRoom(room) || !validName(name)) return res.status(400).json({ error: '입력 형식이 올바르지 않습니다' });

  // 없으면 등록, 있으면 기존 값 반환을 한 문장으로(왕복 1회)
  const upsert = () => query(
    `WITH ins AS (
       INSERT INTO users (room, name) VALUES ($1, $2) ON CONFLICT (room) DO NOTHING RETURNING room, name
     )
     SELECT room, name, true AS is_new FROM ins
     UNION ALL
     SELECT room, name, false FROM users WHERE room = $1 AND NOT EXISTS (SELECT 1 FROM ins)`,
    [room, name]
  );
  // 같은 호실이 동시에 등록되면 이 문장의 스냅샷에서 상대 행이 안 보여 빈 결과가 될 수 있다 → 한 번 더 조회
  let { rows: [u] } = await upsert();
  if (!u) ({ rows: [u] } = await upsert());

  if (u.is_new) return res.json({ room, name, isNew: true });

  if (u.name !== name) {
    return res.status(403).json({ error: '이미 등록된 호실입니다. 이름을 확인해주세요' });
  }

  const existing = u;
  res.json({ room: existing.room, name: existing.name, isNew: false });
}));

// GET /api/reservations?date=YYYY-MM-DD
app.get('/api/reservations', wrap(async (req, res) => {
  const { date } = req.query;
  if (typeof date !== 'string' || !DATE_RE.test(date)) return res.status(400).json({ error: '날짜를 입력해주세요' });

  const cached = await cache.getReservations(date);
  if (cached) {
    res.set('X-Cache', 'HIT');
    return res.json(cached);
  }

  const { rows } = await query(
    // 이름은 본인 확인에 쓰이므로 공개 조회에 싣지 않는다(보안 감사 반영, 12/01)
    'SELECT id, room, date, start_time, end_time, machine FROM reservations WHERE date = $1 ORDER BY start_time',
    [date]
  );
  await cache.setReservations(date, rows);
  res.set('X-Cache', 'MISS');
  res.json(rows);
}));

// POST /api/reservations
app.post('/api/reservations', wrap(async (req, res) => {
  const { room, name, date, start_time, end_time, machine } = req.body;

  if (!room || !name || !date || !start_time || !end_time || !machine) {
    return res.status(400).json({ error: '모든 항목을 입력해주세요' });
  }
  // 타입 검사: JSON 배열 · 숫자를 보내면 정규식 · 문자열 비교를 우회해 이중 예약처럼 보이는 행이 생길 수 있다
  if (![room, name, date, start_time, end_time, machine].every(v => typeof v === 'string') ||
      !['washer', 'dryer', 'both'].includes(machine) || !validRoom(room) || !validName(name)) {
    return res.status(400).json({ error: '입력 형식이 올바르지 않습니다' });
  }

  // 형식 검사: 문자열 비교로 범위를 확인하므로 형식이 다르면(예: 끝 공백) 잠금 키 · 충돌 검사를 피해 이중 예약이 될 수 있다
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}$/.test(start_time) || !/^\d{2}:\d{2}$/.test(end_time)) {
    return res.status(400).json({ error: '날짜는 YYYY-MM-DD, 시간은 HH:MM 형식이어야 합니다' });
  }

  const today = todayKST();
  const maxDate = addDays(today, 3);
  if (date < today || date > maxDate) {
    return res.status(400).json({ error: '예약 가능 기간은 오늘부터 D+3일까지입니다' });
  }

  if (start_time < '07:00' || end_time > '22:00' || start_time >= end_time) {
    return res.status(400).json({ error: '시간을 올바르게 입력해주세요 (07:00~22:00)' });
  }

  if (date === today) {
    const nowKST = new Date().toLocaleTimeString('sv-SE', { timeZone: 'Asia/Seoul' }).slice(0, 5);
    if (start_time <= nowKST) {
      return res.status(400).json({ error: '이미 지난 시간은 예약할 수 없습니다' });
    }
  }

  if (!await isResident(room.trim(), name.trim())) {
    // 호실은 있는데 이름만 다르면(다른 기기 · 관리자가 이름을 바꿈) 화면이 다시 로그인하게 코드를 붙인다
    return res.status(403).json({ error: '로그인 정보가 바뀌었거나 등록되지 않았습니다. 다시 로그인해주세요', code: 'SESSION_STALE' });
  }

  // 웹 서버가 여러 대라 "조회 후 삽입" 사이에 다른 서버가 끼어들 수 있다(이중 예약).
  // DB 함수 create_reservation이 날짜별 잠금 · 충돌 확인 · 삽입을 한 번에 처리한다(schema.sql). 위 거주자 확인까지 합쳐 왕복 2회.
  const { rows: [{ result }] } = await query(
    'SELECT create_reservation($1, $2, $3, $4, $5, $6) AS result',
    [room.trim(), name.trim(), date, start_time, end_time, machine]
  );
  if (result.conflict) {
    const c = result.conflict;
    const label = c.machine === 'washer' ? '세탁기' : '건조기';
    return res.status(409).json({ error: `${label}가 ${c.start_time}~${c.end_time}에 이미 예약되어 있습니다 (${c.room})` });
  }
  const created = result.created;
  await cache.invalidate(date);
  res.status(201).json(created);
}));

// DELETE /api/reservations/:id
app.delete('/api/reservations/:id', wrap(async (req, res) => {
  const id = parseInt(req.params.id, 10);
  const { room, name } = req.body;
  if (!validRoom(room) || !validName(name)) return res.status(400).json({ error: '호실과 이름을 입력해주세요' });

  const { rows: [reservation] } = await query('SELECT * FROM reservations WHERE id = $1', [id]);

  if (!reservation) return res.status(404).json({ error: '예약을 찾을 수 없습니다' });
  // 호실만 비교하면 공개 조회로 알 수 있는 호실 · 순번 id로 남의 예약을 지울 수 있다 → 등록된 이름까지 확인
  if (reservation.room !== room.trim()) {
    return res.status(403).json({ error: '본인 예약만 취소할 수 있습니다' });
  }
  if (!await isResident(room.trim(), name.trim())) {
    return res.status(403).json({ error: '로그인 정보가 바뀌었습니다. 다시 로그인해주세요', code: 'SESSION_STALE' });
  }

  await query('DELETE FROM reservations WHERE id = $1', [id]);
  await cache.invalidate(reservation.date);
  res.json({ success: true });
}));

// PATCH /api/users/name
app.patch('/api/users/name', wrap(async (req, res) => {
  const { room, oldName, newName } = req.body;
  if (!validRoom(room) || typeof oldName !== 'string' || !validName(newName)) {
    return res.status(400).json({ error: '정보를 올바르게 입력해주세요' });
  }
  const trimmedNew = newName.trim();

  if (!room || !oldName || !trimmedNew) {
    return res.status(400).json({ error: '정보를 올바르게 입력해주세요' });
  }

  const { rows: [user] } = await query('SELECT * FROM users WHERE room = $1', [room]);

  if (!user) return res.status(404).json({ error: '등록된 거주자를 찾을 수 없습니다' });
  if (user.name !== oldName) return res.status(403).json({ error: '현재 이름 정보가 일치하지 않습니다' });

  await query('UPDATE users SET name = $1 WHERE room = $2', [trimmedNew, room]);
  await query('UPDATE reservations SET name = $1 WHERE room = $2', [trimmedNew, room]);
  await cache.invalidateAll();

  res.json({ success: true, name: trimmedNew });
}));

// ─── 관리자 API ───────────────────────────────────────────────────────────

// POST /api/admin/login
app.post('/api/admin/login', (req, res) => {
  if (!isAdminPassword(req.body.password)) {
    return res.status(401).json({ error: '비밀번호가 올바르지 않습니다' });
  }
  res.json({ success: true });
});

// GET /api/admin/users
app.get('/api/admin/users', requireAdmin, wrap(async (req, res) => {
  const { rows: users } = await query('SELECT * FROM users');
  const { rows: reservations } = await query('SELECT room, date FROM reservations');

  const today = todayKST();
  const result = users.map(u => {
    const userRes = reservations.filter(r => r.room === u.room);
    return {
      ...u,
      total_count: userRes.length,
      upcoming_count: userRes.filter(r => r.date >= today).length
    };
  });

  res.json(result);
}));

// PATCH /api/admin/users/:room
app.patch('/api/admin/users/:room', requireAdmin, wrap(async (req, res) => {
  const room = req.params.room;   // Express가 이미 한 번 디코딩한다(두 번 풀면 '%'에서 500)
  if (!validName(req.body.name)) return res.status(400).json({ error: '이름을 입력해주세요(30자 이내)' });
  const name = req.body.name.trim();

  const { rows: [user] } = await query('SELECT * FROM users WHERE room = $1', [room]);
  if (!user) return res.status(404).json({ error: '등록된 거주자를 찾을 수 없습니다' });

  await query('UPDATE users SET name = $1 WHERE room = $2', [name, room]);
  await query('UPDATE reservations SET name = $1 WHERE room = $2', [name, room]);
  await cache.invalidateAll();

  res.json({ success: true });
}));

// DELETE /api/admin/users/:room
app.delete('/api/admin/users/:room', requireAdmin, wrap(async (req, res) => {
  const room = req.params.room;   // Express가 이미 한 번 디코딩한다(두 번 풀면 '%'에서 500)
  const { deleteReservations } = req.body;

  const { rows: [user] } = await query('SELECT * FROM users WHERE room = $1', [room]);
  if (!user) return res.status(404).json({ error: '등록된 거주자를 찾을 수 없습니다' });

  await query('DELETE FROM users WHERE room = $1', [room]);
  if (deleteReservations) {
    await query('DELETE FROM reservations WHERE room = $1', [room]);
    await cache.invalidateAll();
  }

  res.json({ success: true });
}));

// GET /api/admin/reservations
app.get('/api/admin/reservations', requireAdmin, wrap(async (req, res) => {
  const { rows } = await query('SELECT * FROM reservations ORDER BY date, start_time');
  res.json(rows);
}));

// DELETE /api/admin/reservations/:id
app.delete('/api/admin/reservations/:id', requireAdmin, wrap(async (req, res) => {
  const id = parseInt(req.params.id, 10);

  const { rows: [reservation] } = await query('SELECT * FROM reservations WHERE id = $1', [id]);
  if (!reservation) return res.status(404).json({ error: '예약을 찾을 수 없습니다' });

  await query('DELETE FROM reservations WHERE id = $1', [id]);
  await cache.invalidate(reservation.date);
  res.json({ success: true });
}));

// ─── 서버 시작 ────────────────────────────────────────────────────────────

const PORT = process.env.PORT || 3000;
const HOST = process.env.LISTEN_HOST || '127.0.0.1'; // nginx 뒤에서만 받는다
app.listen(PORT, HOST, () => {
  console.log(`🧺 세탁실 예약 서버: http://localhost:${PORT}`);
});
