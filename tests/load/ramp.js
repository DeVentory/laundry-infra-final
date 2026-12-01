// 부하 시험: 도착률(초당 요청 수)을 단계적으로 올려 처리 한계와 병목을 찾는다. loadgen-1에서 실행.
// k6 run -e BASE=http://10.0.x.x -e STAGES=20,50,100,200,300 -e STEP=60s ramp.js
import http from 'k6/http';
import { check } from 'k6';
import { Rate } from 'k6/metrics';

const BASE = __ENV.BASE || 'http://10.0.x.x';
const STEP = __ENV.STEP || '60s';
const RATES = (__ENV.STAGES || '20,50,100,200,300').split(',').map(Number);
const serverErrors = new Rate('server_errors'); // 5xx · 연결 실패만(409 충돌은 정상 응답)

export const options = {
  discardResponseBodies: true,
  scenarios: {
    ramp: {
      executor: 'ramping-arrival-rate',
      startRate: RATES[0], timeUnit: '1s',
      preAllocatedVUs: 200, maxVUs: 1000,
      // 단계마다 10초에 걸쳐 올리고 STEP 동안 유지
      stages: RATES.flatMap(r => [{ target: r, duration: '10s' }, { target: r, duration: STEP }]),
    },
  },
  thresholds: {
    'http_req_duration{kind:read}': ['p(95)<500'],
    server_errors: ['rate<0.01'],
  },
};

let registered = false;   // VU별 상태(k6는 VU마다 모듈을 따로 실행)

function day(offset) {
  const d = new Date(Date.now() + 9 * 3600e3 + offset * 86400e3); // KST
  return d.toISOString().slice(0, 10);
}

export default function () {
  const r = Math.random();
  let res;
  if (r < 0.9) {            // 90% 조회(오늘~D+3)
    res = http.get(`${BASE}/api/reservations?date=${day(Math.floor(Math.random() * 4))}`, { tags: { kind: 'read' }, timeout: '5s' });
  } else if (r < 0.95) {    // 5% 로그인(신규 호실 등록 = 쓰기)
    const room = `k6-${__VU}-${__ITER}`;
    res = http.post(`${BASE}/api/login`, JSON.stringify({ room, name: 'load' }),
      { headers: { 'Content-Type': 'application/json' }, tags: { kind: 'write' }, timeout: '5s' });
  } else {                  // 5% 예약 생성(대부분 409 충돌, 잠금 경합 포함)
    // 예약은 등록된 호실 · 이름만 가능(12/01 앱 권한 확인 추가) → VU마다 처음 한 번 등록
    if (!registered) {
      const lr = http.post(`${BASE}/api/login`, JSON.stringify({ room: `k6-${__VU}`, name: 'load' }),
        { headers: { 'Content-Type': 'application/json' }, tags: { kind: 'write' }, timeout: '5s' });
      serverErrors.add(lr.status === 0 || lr.status >= 500);
      registered = lr.status === 200;   // 실패하면 다음 반복에서 다시 등록(예약이 403으로만 끝나 쓰기 부하가 줄어드는 것 방지)
    }
    const h = 7 + Math.floor(Math.random() * 14);
    const t = `${String(h).padStart(2, '0')}:00`, e = `${String(h + 1).padStart(2, '0')}:00`;
    res = http.post(`${BASE}/api/reservations`, JSON.stringify({ room: `k6-${__VU}`, name: 'load', date: day(1 + Math.floor(Math.random() * 2)), start_time: t, end_time: e, machine: Math.random() < 0.5 ? 'washer' : 'dryer' }),
      { headers: { 'Content-Type': 'application/json' }, tags: { kind: 'write' }, timeout: '5s' });
  }
  serverErrors.add(res.status === 0 || res.status >= 500);
  check(res, { 'not 5xx': x => x.status > 0 && x.status < 500 });
}

export function handleSummary(data) {
  return { stdout: JSON.stringify({ metrics: data.metrics }, null, 0) };
}
