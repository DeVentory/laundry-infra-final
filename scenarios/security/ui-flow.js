// 헤드리스 Chrome으로 사용자 화면 흐름 시험: 로그인 → (API로 예약 생성) → 내일 탭 → 툴팁 → 내 예약 취소
// 사용: PWCORE=<playwright-core 경로> node scenarios/security/ui-flow.js <LB 주소>   (시스템 Chrome을 헤드리스로 씀, 시험 호실 630호 · 이름 UI시험NNNN)
const { chromium } = require(process.env.PWCORE);
const LB = process.argv[2], ROOM = '630호', NAME = 'UI시험' + Date.now() % 10000;
const out = []; const log = (...a) => { const s = a.join(' '); out.push(s); console.log(s); };
(async () => {
  const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
  const p = await b.newPage(); const errs = [];
  p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
  await p.goto(`http://${LB}/`);
  // 같은 호실이 이미 다른 이름으로 등록돼 있으면 403이므로 API로 먼저 등록해 이름을 맞춘다
  let r = await p.evaluate(async ([room, name]) => (await fetch('/api/login', {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({room,name})})).status, [ROOM, NAME]);
  log('API 등록', r);
  if (r === 403) { log('630호가 다른 이름으로 이미 있음 → 중단'); await b.close(); return; }
  await p.selectOption('#login-room', ROOM); await p.fill('#login-name', NAME); await p.click('#login-btn');
  await p.waitForSelector('#app:not(.hidden)', { timeout: 5000 }); log('화면 로그인 성공, 배지:', await p.textContent('#user-badge'));
  const D = await p.evaluate(() => new Date(Date.now() + 9*3600e3 + 86400e3).toISOString().slice(0,10));
  // 빈 칸 찾아 예약(API, 화면과 같은 출처)
  const res = await p.evaluate(async ([room, name, date]) => {
    const list = await (await fetch(`/api/reservations?date=${date}`)).json();
    const busy = list.filter(x => ['washer','both'].includes(x.machine)).map(x => [x.start_time.slice(0,5), x.end_time.slice(0,5)]);
    for (let h = 21; h >= 7; h--) { const s = `${String(h).padStart(2,'0')}:00`, e = `${String(h+1).padStart(2,'0')}:00`;
      if (busy.every(([bs, be]) => !(s < be && bs < e))) {
        const rr = await fetch('/api/reservations', {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({room,name,date,start_time:s,end_time:e,machine:'washer'})});
        return { status: rr.status, body: await rr.json(), hasName: list.some(x => 'name' in x) }; } }
    return null; }, [ROOM, NAME, D]);
  log('예약 생성', res && res.status, '조회 응답에 name 필드', res && res.hasName);
  await p.reload(); await p.waitForSelector('#app:not(.hidden)');
  await p.click('#date-tabs .date-tab:nth-child(2)'); await p.waitForTimeout(800);
  const blocks = await p.$$('#washer-bar .timeline-block');
  let mine = null; for (const bl of blocks) { if ((await bl.textContent()).includes(ROOM)) mine = bl; }
  log('내일 세탁기 블록 수', blocks.length, '내 블록', !!mine);
  if (mine) { await mine.hover(); await p.waitForTimeout(300);
    const tip = await p.evaluate(() => { const t = document.getElementById('timeline-tooltip'); return { visible: !t.classList.contains('hidden'), text: t.textContent, children: t.children.length, hasBR: t.innerHTML.includes('<br') }; });
    log('툴팁', JSON.stringify(tip)); }
  const cancelBtns = await p.$$('#reservation-list .cancel-btn'); log('내 예약 취소 버튼 수', cancelBtns.length);
  if (cancelBtns.length) { await cancelBtns[0].click(); await p.waitForSelector('#cancel-modal:not(.hidden)', { timeout: 3000 }).catch(()=>{});
    const resp = p.waitForResponse(x => x.url().includes('/api/reservations/') && x.request().method() === 'DELETE');
    await p.click('#cancel-confirm-btn'); const rr = await resp; log('화면 취소 DELETE 응답', rr.status(), '요청 본문', rr.request().postData()); }
  const left = await p.evaluate(async ([room, date]) => (await (await fetch(`/api/reservations?date=${date}`)).json()).filter(x => x.room === room).length, [ROOM, D]);
  log('취소 뒤 남은 내 예약', left);
  // 옛 세션 시험: 다른 기기에서 이름이 바뀐 상황 → 이 화면에서 취소하면 다시 로그인하게 되는지
  const NEW = NAME + 'B';
  const r2 = await p.evaluate(async ([room, name, date]) => (await fetch('/api/reservations', {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({room,name,date,start_time:'21:00',end_time:'22:00',machine:'washer'})})).status, [ROOM, NAME, D]);
  const r3 = await p.evaluate(async ([room, o, n]) => (await fetch('/api/users/name', {method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({room,oldName:o,newName:n})})).status, [ROOM, NAME, NEW]);
  log('옛 세션 시험 준비: 예약', r2, '/ 다른 곳에서 이름 변경', r3);
  await p.reload(); await p.waitForSelector('#app:not(.hidden)'); await p.click('#date-tabs .date-tab:nth-child(2)'); await p.waitForTimeout(800);
  const c2 = await p.$$('#reservation-list .cancel-btn');
  if (c2.length) { await c2[0].click(); await p.waitForTimeout(300);
    const resp2 = p.waitForResponse(x => x.url().includes('/api/reservations/') && x.request().method() === 'DELETE');
    await p.click('#cancel-confirm-btn'); const rr2 = await resp2; const body2 = await rr2.json();
    log('옛 이름으로 취소', rr2.status(), body2.code || '', '/', body2.error);
    await p.waitForSelector('#login-screen:not(.hidden)', { timeout: 5000 }).then(() => log('→ 로그인 화면으로 돌아감')).catch(() => log('→ 로그인 화면으로 가지 않음'));
    await p.selectOption('#login-room', ROOM); await p.fill('#login-name', NEW); await p.click('#login-btn');
    await p.waitForSelector('#app:not(.hidden)'); await p.click('#date-tabs .date-tab:nth-child(2)'); await p.waitForTimeout(800);
    const c3 = await p.$$('#reservation-list .cancel-btn'); if (c3.length) { await c3[0].click(); await p.waitForTimeout(300);
      const resp3 = p.waitForResponse(x => x.url().includes('/api/reservations/') && x.request().method() === 'DELETE');
      await p.click('#cancel-confirm-btn'); log('새 이름으로 다시 로그인 뒤 취소', (await resp3).status()); } }
  const left2 = await p.evaluate(async ([room, date]) => (await (await fetch(`/api/reservations?date=${date}`)).json()).filter(x => x.room === room).length, [ROOM, D]);
  log('옛 세션 시험 뒤 남은 내 예약', left2);
  const cancelDesc = await p.evaluate(() => ({ html: document.getElementById('cancel-desc').innerHTML.includes('<strong>'), onclick: document.querySelectorAll('[onclick]').length }));
  log('취소 모달 구성(strong 요소 · 남은 onclick 속성 수)', JSON.stringify(cancelDesc));
  log('브라우저 오류', errs.length ? errs.join(' | ') : '없음');
  await b.close();
})().catch(e => { console.log('오류', e.message); process.exit(1); });
