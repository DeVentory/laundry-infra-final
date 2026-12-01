// ─── 다크모드 ──────────────────────────────────────────────────────────────

function initDarkMode() {
  const saved = localStorage.getItem('dark_mode');
  const isDark = saved === null ? true : saved === 'true';
  document.documentElement.setAttribute('data-theme', isDark ? 'dark' : 'light');
  updateDarkToggleIcon(isDark);
}

function toggleDarkMode() {
  const isDark = document.documentElement.getAttribute('data-theme') === 'dark';
  const next = !isDark;
  document.documentElement.setAttribute('data-theme', next ? 'dark' : 'light');
  localStorage.setItem('dark_mode', next);
  updateDarkToggleIcon(next);
}

function updateDarkToggleIcon(isDark) {
  const btn = document.getElementById('dark-toggle-btn');
  if (btn) btn.textContent = isDark ? '☀️' : '🌙';
}

initDarkMode();

const START_HOUR = 7;
const END_HOUR = 22;
const TOTAL_MIN = (END_HOUR - START_HOUR) * 60;

const MACHINE_LABELS = { washer: '세탁기', dryer: '건조기', both: '세탁+건조' };
// 서버 값은 HTML에 그대로 끼워 넣지 않는다: 기계 종류는 정해진 목록만 클래스 이름에 쓰고, 나머지 글자는 escHtml · textContent로(12/01)
const safeMachine = m => (m in MACHINE_LABELS ? m : 'unknown');
const MACHINE_COLORS = { washer: '#4A90D9', dryer: '#E8834A', both: '#7C5CBF' };
const SESSION_KEY = 'laundry_session';

let state = {
  currentDate: todayISO(),
  reservations: [],
  cancelTargetId: null
};

let todayAtLoad = '';

// ─── 세션 관리 ─────────────────────────────────────────────────────────────

function getSession() {
  try { return JSON.parse(localStorage.getItem(SESSION_KEY)); } catch { return null; }
}
function setSession(data) { localStorage.setItem(SESSION_KEY, JSON.stringify(data)); }
function clearSession() { localStorage.removeItem(SESSION_KEY); }

// ─── 초기화 ────────────────────────────────────────────────────────────────

document.addEventListener('DOMContentLoaded', () => {
  const session = getSession();
  if (session) {
    startApp(session);
  } else {
    showLoginScreen();
  }
});

function showLoginScreen() {
  document.getElementById('login-screen').classList.remove('hidden');
  document.getElementById('app').classList.add('hidden');

  buildRoomSelect();
  document.getElementById('login-form').addEventListener('submit', handleLogin);
}

function buildRoomSelect() {
  const sel = document.getElementById('login-room');
  for (let i = 601; i <= 630; i++) {
    const opt = document.createElement('option');
    opt.value = `${i}호`;
    opt.textContent = `${i}호`;
    sel.appendChild(opt);
  }
}

function startApp(session) {
  document.getElementById('login-screen').classList.add('hidden');
  document.getElementById('app').classList.remove('hidden');

  // 헤더에 사용자 정보 표시
  document.getElementById('user-badge').textContent = session.room;

  todayAtLoad = todayISO();
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && todayISO() !== todayAtLoad) {
      location.reload();
    }
  });

  buildDateTabs();
  buildTimeAxis();
  setupTimeSelects();
  setupEventListeners(session);
  loadReservations(state.currentDate);

  // 현재 시각선 1분마다 갱신
  setInterval(renderNowLine, 60_000);
}

function setupEventListeners(session) {
  document.getElementById('btn-reserve').addEventListener('click', () => openReservationModal(session));
  document.getElementById('logout-btn').addEventListener('click', handleLogout);
  document.getElementById('dark-toggle-btn').addEventListener('click', toggleDarkMode);

  document.getElementById('modal-overlay').addEventListener('click', e => {
    if (e.target.id === 'modal-overlay') closeAllModals();
  });

  document.querySelectorAll('.modal-close').forEach(btn => {
    btn.addEventListener('click', closeAllModals);
  });

  document.getElementById('reservation-form').addEventListener('submit', e => handleSubmit(e, session));
  document.getElementById('cancel-confirm-btn').addEventListener('click', () => handleCancel(session));
  document.getElementById('cancel-close-btn').addEventListener('click', closeAllModals);

  // 기기 선택 라디오
  document.querySelectorAll('#machine-group input[type=radio]').forEach(radio => {
    radio.addEventListener('change', () => {
      document.querySelectorAll('#machine-group .radio-label').forEach(label => {
        label.classList.toggle('active', label.querySelector('input').checked);
      });
      document.getElementById('machine-hint').classList.toggle('hidden', radio.value !== 'both');
      const duration = parseInt(document.querySelector('#duration-group input:checked').value);
      updateStartOptions(duration);
    });
  });

  // 이용 시간(duration) 라디오
  document.querySelectorAll('#duration-group input[type=radio]').forEach(radio => {
    radio.addEventListener('change', () => {
      document.querySelectorAll('#duration-group .radio-label').forEach(label => {
        label.classList.toggle('active', label.querySelector('input').checked);
      });
      updateStartOptions(parseInt(radio.value));
    });
  });

  // 이름 변경
  document.getElementById('change-name-btn').addEventListener('click', () => openChangeNameModal(session));
  document.getElementById('change-name-confirm-btn').addEventListener('click', () => handleChangeName(session));
}

// ─── 로그인 / 로그아웃 ─────────────────────────────────────────────────────

async function handleLogin(e) {
  e.preventDefault();
  const room = document.getElementById('login-room').value.trim();
  const name = document.getElementById('login-name').value.trim();

  if (!room || !name) {
    showToast('호실과 이름을 입력해주세요', 'error');
    return;
  }

  const btn = document.getElementById('login-btn');
  btn.disabled = true;
  btn.textContent = '확인 중...';

  try {
    const res = await fetch('/api/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ room, name })
    });

    const json = await res.json();
    if (!res.ok) {
      showToast(json.error, 'error');
      return;
    }

    setSession(json);
    startApp(json);
    showToast(json.isNew ? `${room} 등록 완료! 환영합니다 😊` : `${name}님, 환영합니다!`, 'success');
  } catch {
    showToast('서버에 연결할 수 없습니다', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = '시작하기';
  }
}

// 다른 기기 · 관리자가 이름을 바꿔 이 브라우저의 로그인 정보가 맞지 않으면 다시 로그인하게 한다(12/01)
function handleStaleSession(json) {
  if (json && json.code === 'SESSION_STALE') {
    showToast(json.error, 'error');
    setTimeout(handleLogout, 1500);
    return true;
  }
  return false;
}

function handleLogout() {
  clearSession();
  // 탭, 이벤트 리스너 초기화를 위해 페이지 새로고침
  location.reload();
}

// ─── 날짜 탭 ───────────────────────────────────────────────────────────────

function buildDateTabs() {
  const container = document.getElementById('date-tabs');
  container.innerHTML = '';
  const dayNames = ['일', '월', '화', '수', '목', '금', '토'];
  const labelNames = ['오늘', '내일', '모레', '글피'];

  for (let i = 0; i < 4; i++) {
    const date = addDays(state.currentDate, i);
    const d = new Date(date + 'T00:00:00');
    const tab = document.createElement('button');
    tab.className = 'date-tab' + (i === 0 ? ' active' : '');
    tab.innerHTML = `
      <span class="tab-name">${labelNames[i]}</span>
      <span class="tab-date">${d.getMonth() + 1}/${d.getDate()}(${dayNames[d.getDay()]})</span>
    `;
    tab.addEventListener('click', () => {
      document.querySelectorAll('.date-tab').forEach(t => t.classList.remove('active'));
      tab.classList.add('active');
      state.currentDate = date;
      loadReservations(date);
    });
    container.appendChild(tab);
  }
}

// ─── 시간 축 ───────────────────────────────────────────────────────────────

function buildTimeAxis() {
  const axis = document.getElementById('axis-bar');
  const hours = [7, 10, 13, 16, 19, 22];

  hours.forEach((h, i) => {
    const tick = document.createElement('div');
    tick.className = 'axis-tick';
    tick.textContent = String(h).padStart(2, '0') + '시';

    if (i === 0) {
      tick.style.left = '0';
    } else if (i === hours.length - 1) {
      tick.style.right = '0';
    } else {
      tick.style.left = ((h - START_HOUR) / (END_HOUR - START_HOUR) * 100) + '%';
      tick.style.transform = 'translateX(-50%)';
    }
    axis.appendChild(tick);
  });
}

// ─── 시간 선택 셀렉트 ──────────────────────────────────────────────────────

function setupTimeSelects() {
  document.getElementById('start-time').addEventListener('change', updateEndTimeDisplay);
  updateStartOptions(3); // 기본 3시간
}

function isSlotConflict(startMin, duration, machine) {
  const startTime = minToTime(startMin);
  const endTime = minToTime(startMin + duration * 60);
  const machinesToCheck = machine === 'both' ? ['washer', 'dryer'] : [machine];
  return machinesToCheck.some(m =>
    state.reservations.some(r =>
      (r.machine === m || r.machine === 'both') &&
      !(r.end_time <= startTime || r.start_time >= endTime)
    )
  );
}

function nowMinKST() {
  const now = new Date();
  return now.getHours() * 60 + now.getMinutes();
}

function updateStartOptions(duration) {
  const machine = document.querySelector('#machine-group input:checked').value;
  const startSel = document.getElementById('start-time');
  const prevValue = startSel.value;
  const maxStart = END_HOUR * 60 - duration * 60;
  const isToday = state.currentDate === todayAtLoad;
  const currentMin = isToday ? nowMinKST() : -1;

  startSel.innerHTML = '';
  let firstAvailable = null;
  for (let m = START_HOUR * 60; m <= maxStart; m += 30) {
    const timeStr = minToTime(m);
    const isPast = m <= currentMin;
    const conflict = !isPast && isSlotConflict(m, duration, machine);
    const opt = document.createElement('option');
    opt.value = timeStr;
    if (isPast) {
      opt.textContent = `${timeStr} (지난 시간)`;
      opt.disabled = true;
    } else if (conflict) {
      opt.textContent = `${timeStr} (예약됨)`;
      opt.disabled = true;
    } else {
      opt.textContent = timeStr;
    }
    if (!isPast && !conflict && firstAvailable === null) firstAvailable = timeStr;
    if (timeStr === prevValue && !isPast && !conflict) opt.selected = true;
    startSel.appendChild(opt);
  }

  // 이전 선택값이 비활성화됐으면 첫 번째 가능한 시간으로 이동
  if (!startSel.value || startSel.options[startSel.selectedIndex]?.disabled) {
    startSel.value = firstAvailable || '';
  }
  updateEndTimeDisplay();
}

function updateEndTimeDisplay() {
  const startTime = document.getElementById('start-time').value;
  const duration = parseInt(document.querySelector('#duration-group input:checked').value);
  const endMin = timeToMin(startTime) + duration * 60;
  document.getElementById('end-time-result').textContent = minToTime(endMin);
}

// ─── 데이터 로드 ───────────────────────────────────────────────────────────

async function loadReservations(date) {
  try {
    const res = await fetch(`/api/reservations?date=${date}`);
    if (!res.ok) throw new Error();
    state.reservations = await res.json();
    render();
  } catch {
    showToast('데이터를 불러오지 못했습니다', 'error');
  }
}

// ─── 렌더링 ────────────────────────────────────────────────────────────────

function render() {
  const session = getSession();
  renderBar('washer', 'washer-bar');
  renderBar('dryer', 'dryer-bar');
  renderNowLine();
  renderList(session);
}

function renderNowLine() {
  // 오늘 탭일 때만 표시
  const isToday = state.currentDate === todayAtLoad;
  ['washer-bar', 'dryer-bar'].forEach(barId => {
    const bar = document.getElementById(barId);
    bar.querySelectorAll('.time-now-line').forEach(el => el.remove());
    if (!isToday) return;

    const now = new Date();
    const nowMin = now.getHours() * 60 + now.getMinutes();
    if (nowMin < START_HOUR * 60 || nowMin > END_HOUR * 60) return;

    const left = ((nowMin - START_HOUR * 60) / TOTAL_MIN) * 100;
    const line = document.createElement('div');
    line.className = 'time-now-line';
    line.style.left = left + '%';
    bar.appendChild(line);
  });
}

function roomColor(room) {
  const num = parseInt(room) || 0;
  const hue = (num * 137.508) % 360;
  return `hsl(${hue}, 60%, 48%)`;
}

function renderBar(machine, barId) {
  const bar = document.getElementById(barId);
  bar.innerHTML = '';
  const relevant = state.reservations.filter(r => r.machine === machine || r.machine === 'both');

  relevant.forEach(r => {
    const startMin = timeToMin(r.start_time) - START_HOUR * 60;
    const endMin = timeToMin(r.end_time) - START_HOUR * 60;
    const left = (startMin / TOTAL_MIN) * 100;
    const width = ((endMin - startMin) / TOTAL_MIN) * 100;

    const block = document.createElement('div');
    block.className = 'timeline-block';
    block.style.cssText = `left:${left}%;width:${width}%;background:${roomColor(r.room)}`;
    block.title = `${r.room}: ${r.start_time}~${r.end_time}`;

    const label = document.createElement('span');
    label.className = 'block-label';
    label.textContent = r.room;
    block.appendChild(label);

    block.addEventListener('mouseenter', e => showBlockTooltip(e, r));
    block.addEventListener('mousemove', e => moveBlockTooltip(e));
    block.addEventListener('mouseleave', hideBlockTooltip);
    block.addEventListener('touchstart', e => { e.preventDefault(); showBlockTooltip(e.touches[0], r); }, { passive: false });
    block.addEventListener('touchend', hideBlockTooltip);

    bar.appendChild(block);
  });
}

function showBlockTooltip(e, r) {
  const tooltip = document.getElementById('timeline-tooltip');
  // 서버 값은 textContent로만 넣는다(innerHTML에 넣으면 저장형 XSS, 보안 감사 반영 12/01)
  const line = document.createElement('div');
  line.textContent = `${r.room} · ${r.start_time} ~ ${r.end_time}`;
  const sub = document.createElement('span');
  sub.style.cssText = 'opacity:0.75;font-weight:500';
  sub.textContent = MACHINE_LABELS[r.machine] || r.machine;
  tooltip.replaceChildren(line, sub);
  tooltip.classList.remove('hidden');
  moveBlockTooltip(e);
}

function moveBlockTooltip(e) {
  const tooltip = document.getElementById('timeline-tooltip');
  const x = e.clientX;
  const y = e.clientY;
  const tipW = tooltip.offsetWidth;
  const margin = 12;
  const clampedX = Math.min(Math.max(x, tipW / 2 + margin), window.innerWidth - tipW / 2 - margin);
  tooltip.style.left = clampedX + 'px';
  tooltip.style.top = (y - tooltip.offsetHeight - 12) + 'px';
}

function hideBlockTooltip() {
  document.getElementById('timeline-tooltip').classList.add('hidden');
}

function renderList(session) {
  const list = document.getElementById('reservation-list');

  if (state.reservations.length === 0) {
    list.innerHTML = '<div class="empty-state">예약이 없습니다</div>';
    return;
  }

  list.innerHTML = state.reservations.map(r => {
    const isOwn = session && r.room === session.room;
    const color = roomColor(r.room);
    const m = safeMachine(r.machine);
    return `
      <div class="reservation-card card-${m}" style="border-left: 4px solid ${color}">
        <div class="card-info">
          <div class="card-top">
            <span class="card-room" style="color:${color}">${escHtml(r.room)}</span>
          </div>
          <div class="card-time">${escHtml(r.start_time)} ~ ${escHtml(r.end_time)}</div>
          <span class="card-machine badge-${m}">${escHtml(MACHINE_LABELS[m] || r.machine)}</span>
        </div>
        ${isOwn ? `<button class="cancel-btn" data-id="${Number(r.id)}" data-start="${escHtml(r.start_time)}" data-end="${escHtml(r.end_time)}" data-machine="${m}">취소</button>` : ''}
      </div>
    `;
  }).join('');
}

// ─── 모달 ──────────────────────────────────────────────────────────────────

function openReservationModal(session) {
  document.getElementById('reservation-form').reset();
  document.getElementById('modal-user-info').textContent = `${session.room}으로 예약됩니다`;
  document.querySelectorAll('#machine-group .radio-label').forEach((label, i) => {
    label.classList.toggle('active', i === 0);
  });
  document.getElementById('machine-hint').classList.add('hidden');
  document.querySelectorAll('#duration-group .radio-label').forEach((label, i) => {
    label.classList.toggle('active', i === 0);
  });
  updateStartOptions(3);
  document.getElementById('reservation-modal').classList.add('active');
  document.getElementById('modal-overlay').classList.add('active');
}

function openChangeNameModal(session) {
  document.getElementById('change-name-hint').textContent = `현재 이름: ${session.name}`;
  document.getElementById('new-name-input').value = '';
  document.getElementById('change-name-modal').classList.add('active');
  document.getElementById('modal-overlay').classList.add('active');
  setTimeout(() => document.getElementById('new-name-input').focus(), 100);
}

// 취소 버튼: 문자열 onclick 대신 data-* 속성 + 이벤트 위임(12/01)
document.addEventListener('click', e => {
  const btn = e.target.closest('#reservation-list .cancel-btn');
  if (btn) openCancelModal(Number(btn.dataset.id), btn.dataset.start, btn.dataset.end, btn.dataset.machine);
});

function openCancelModal(id, startTime, endTime, machine) {
  state.cancelTargetId = id;
  const machineLabel = MACHINE_LABELS[machine] || machine;
  const desc = document.getElementById('cancel-desc');
  const strong = document.createElement('strong');
  strong.textContent = `${startTime} ~ ${endTime}`;
  desc.replaceChildren(strong, ` ${machineLabel} 예약을`, document.createElement('br'), '정말 취소하시겠어요?');
  document.getElementById('cancel-modal').classList.add('active');
  document.getElementById('modal-overlay').classList.add('active');
}

function closeAllModals() {
  document.querySelectorAll('.modal').forEach(m => m.classList.remove('active'));
  document.getElementById('modal-overlay').classList.remove('active');
  state.cancelTargetId = null;
}

// ─── API 처리 ──────────────────────────────────────────────────────────────

async function handleSubmit(e, session) {
  e.preventDefault();
  const form = e.target;
  const duration = parseInt(form.duration.value);
  const end_time = minToTime(timeToMin(form.start_time.value) + duration * 60);

  const btn = document.getElementById('submit-btn');
  btn.disabled = true;
  btn.textContent = '처리 중...';

  try {
    const res = await fetch('/api/reservations', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        room: session.room,
        name: session.name,
        date: state.currentDate,
        start_time: form.start_time.value,
        end_time,
        machine: form.machine.value
      })
    });

    const json = await res.json();
    if (!res.ok) {
      if (handleStaleSession(json)) return;
      showToast(json.error, 'error');
      return;
    }

    closeAllModals();
    await loadReservations(state.currentDate);
    showToast('예약이 완료되었습니다!', 'success');
  } catch {
    showToast('서버 오류가 발생했습니다', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = '예약하기';
  }
}

async function handleChangeName(session) {
  const newName = document.getElementById('new-name-input').value.trim();
  if (!newName) { showToast('새 이름을 입력해주세요', 'error'); return; }

  const btn = document.getElementById('change-name-confirm-btn');
  btn.disabled = true;
  btn.textContent = '처리 중...';

  try {
    const res = await fetch('/api/users/name', {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ room: session.room, oldName: session.name, newName })
    });

    const json = await res.json();
    if (!res.ok) { showToast(json.error, 'error'); return; }

    session.name = json.name;
    setSession(session);
    closeAllModals();
    showToast('이름이 변경되었습니다', 'success');
  } catch {
    showToast('서버 오류가 발생했습니다', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = '변경하기';
  }
}

async function handleCancel(session) {
  const btn = document.getElementById('cancel-confirm-btn');
  btn.disabled = true;
  btn.textContent = '처리 중...';

  try {
    const res = await fetch(`/api/reservations/${state.cancelTargetId}`, {
      method: 'DELETE',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ room: session.room, name: session.name })
    });

    const json = await res.json();
    if (!res.ok) {
      if (handleStaleSession(json)) return;
      showToast(json.error, 'error');
      return;
    }

    closeAllModals();
    await loadReservations(state.currentDate);
    showToast('예약이 취소되었습니다', 'success');
  } catch {
    showToast('서버 오류가 발생했습니다', 'error');
  } finally {
    btn.disabled = false;
    btn.textContent = '취소 확인';
  }
}

// ─── 유틸 ──────────────────────────────────────────────────────────────────

function todayISO() {
  const d = new Date();
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

function addDays(isoDate, days) {
  const d = new Date(isoDate + 'T00:00:00');
  d.setDate(d.getDate() + days);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

function timeToMin(t) {
  const [h, m] = t.split(':').map(Number);
  return h * 60 + m;
}

function minToTime(m) {
  return `${pad(Math.floor(m / 60))}:${pad(m % 60)}`;
}

function pad(n) { return String(n).padStart(2, '0'); }

function escHtml(str) {
  return String(str).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

function showToast(msg, type = 'success') {
  const container = document.getElementById('toast-container');
  const toast = document.createElement('div');
  toast.className = `toast toast-${type}`;
  toast.textContent = msg;
  container.appendChild(toast);
  requestAnimationFrame(() => requestAnimationFrame(() => toast.classList.add('show')));
  setTimeout(() => {
    toast.classList.remove('show');
    setTimeout(() => toast.remove(), 300);
  }, 3000);
}
