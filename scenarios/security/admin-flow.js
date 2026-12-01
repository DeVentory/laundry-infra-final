// 관리자 화면 버튼 시험(헤드리스). 비밀번호는 파일에서 읽어 브라우저 세션 저장소에만 넣고 출력하지 않는다.
// 사용: PWCORE=<playwright-core 경로> node scenarios/security/admin-flow.js <LB 주소> config/.generated/secrets.env   (비밀번호는 출력하지 않음, 시험 사용자 630호 · HTML 태그 호실만 다룸)
const fs = require('fs'); const { chromium } = require(process.env.PWCORE);
const LB = process.argv[2];
const m = fs.readFileSync(process.argv[3], 'utf8').match(/^ADMIN_PASSWORD=(.*)$/m);
const PW = m ? m[1].trim().replace(/^['"]|['"]$/g, '') : '';
const log = (...a) => console.log(a.join(' '));
(async () => {
  if (!PW) { log('비밀번호 줄 없음'); return; }
  const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
  const p = await b.newPage(); const errs = []; const dialogs = [];
  p.on('pageerror', e => errs.push(e.message));
  p.on('dialog', d => { dialogs.push(d.message()); d.dismiss(); });
  await p.goto(`http://${LB}/admin`);
  await p.evaluate(pw => sessionStorage.setItem('admin_password', pw), PW);
  await p.reload();
  await p.waitForSelector('#admin-panel:not(.hidden)', { timeout: 60000 });
  log('관리자 화면 진입');
  await p.waitForSelector('button[data-action="edit"]', { timeout: 90000 });
  log('사용자 카드 수정 버튼 수', (await p.$$('button[data-action="edit"]')).length);
  // 1) 수정 전에 저장된 HTML 태그 호실: 모달 설명에 글자 그대로 나오는지(HTML로 해석되지 않는지)
  const tagBtn = await p.$('button[data-action="edit"][data-room^="<b>"]');
  log('HTML 태그 호실 카드 있음', !!tagBtn);
  if (tagBtn) {
    await tagBtn.click();
    const d = await p.evaluate(() => { const e = document.getElementById('edit-modal-desc'); return { text: e.textContent, bTags: e.querySelectorAll('b').length }; });
    log('HTML 태그 호실 수정 모달:', JSON.stringify(d));
    await p.click('#edit-cancel-btn');
  }
  // 2) 630호(화면 시험 사용자): 이름 수정 → 삭제
  const ed = await p.$('button[data-action="edit"][data-room="630호"]');
  log('630호 카드 있음', !!ed);
  if (ed) {
    await ed.click();
    const v = await p.inputValue('#edit-name-input');
    log('630호 수정 모달에 현재 이름 채워짐', v.startsWith('UI시험'));
    await p.fill('#edit-name-input', v + '수정');
    const r1 = p.waitForResponse(x => x.request().method() === 'PATCH');
    await p.click('#edit-confirm-btn');
    log('이름 수정 PATCH', (await r1).status());
    await p.waitForTimeout(1000);
    await p.click('button[data-action="delete"][data-room="630호"]');
    await p.waitForSelector('#delete-modal-overlay:not(.hidden)');
    const r2 = p.waitForResponse(x => x.request().method() === 'DELETE');
    await p.click('#delete-confirm-btn');
    log('630호 시험 사용자 삭제', (await r2).status());
  }
  // 3) HTML 태그 호실 시험 사용자 정리
  await p.waitForTimeout(1000);
  const del = await p.$('button[data-action="delete"][data-room^="<b>"]');
  if (del) {
    await del.click();
    await p.waitForSelector('#delete-modal-overlay:not(.hidden)');
    const r3 = p.waitForResponse(x => x.request().method() === 'DELETE');
    await p.click('#delete-confirm-btn');
    log('HTML 태그 호실 시험 사용자 삭제', (await r3).status());
  }
  log('대화상자(alert 등)', dialogs.length ? dialogs.join('|') : '없음', '/ 페이지 오류', errs.length ? errs.join('|') : '없음');
  await b.close();
})().catch(e => { console.log('오류', e.message); process.exit(1); });
