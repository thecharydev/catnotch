/**
 * CatNotch Website — State Engine, Hover Intent & Native View Controllers
 */
(() => {
  'use strict';

  const Sim = window.CatNotchSim;
  if (!Sim) return;

  const { LAYOUT, CHARACTERS, TRACKS, USAGE_PROVIDERS, REMINDERS, HOVER_CONST } = Sim;
  const reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
  const isTouchDevice = () => window.matchMedia('(max-width: 768px)').matches || ('ontouchstart' in window && navigator.maxTouchPoints > 0);

  const STYLES = ['black', 'transparent', 'glass'];
  const PAGE_ORDER = ['home', 'desk', 'calendar', 'reminders', 'files', 'claude'];
  const PAGE_TITLES = {
    home: 'Home',
    desk: 'Focus & tasks',
    calendar: 'Calendar',
    reminders: 'Reminders',
    files: 'Files',
    claude: 'AI sessions'
  };

  // =========================================================
  // CENTRAL STATE
  // =========================================================
  const nowInit = new Date();
  const state = {
    isOpen: false,
    peek: false,
    locked: false,
    pointerInside: false,
    activePage: 'home',
    style: 'glass',
    character: 'catppuccin',
    dayOpen: false,
    usageMode: 'orbs', // 'orbs' | 'rings'
    hoveredRingKey: null,
    trackIndex: 0,
    isPlaying: false,
    trackElapsed: TRACKS[0].elapsed,
    focus: {
      phase: 'idle', // 'idle' | 'running' | 'paused'
      total: 25 * 60,
      remaining: 25 * 60,
      sessionsToday: 0,
      minutesToday: 0
    },
    tasks: [
      { id: 't1', label: 'Reply to the design review', done: false, dueDay: 0 },
      { id: 't2', label: "Plan next week's release", done: false, dueDay: 0 },
      { id: 't3', label: 'Verify 2.0.8 Homebrew cask', done: true, dueDay: 0 }
    ],
    showDoneTasks: false,
    calendarMonth: new Date(nowInit.getFullYear(), nowInit.getMonth(), 1),
    selectedDate: null,
    events: Sim.buildInitialEvents(),
    shelf: Sim.INITIAL_SHELF.map((f) => ({ ...f })),
    selectedShelf: new Set(),
    showAllShelf: false,
    screenshots: Sim.INITIAL_SCREENSHOTS.map((s) => ({ ...s })),
    selectedShots: new Set(),
    showAllShots: false,
    aiSessions: Sim.AI_SESSIONS.map((s) => ({ ...s })),
    requests: [],
    finishedBanner: null,
    stripExpanded: false,
    stripHold: false,
    stripQuestionPicked: null,
    stripQuestionTyped: ''
  };

  // =========================================================
  // DOM REFERENCES
  // =========================================================
  const el = {
    stage: document.getElementById('notchStage'),
    shell: document.getElementById('notchShell'),
    toggle: document.getElementById('notchToggle'),
    body: document.getElementById('notchBody'),
    dock: document.getElementById('notchDock'),
    appsTray: document.getElementById('appsTray'),
    ambient: document.getElementById('notchAmbient'),
    mobileTitle: document.getElementById('mobilePageTitle'),
    mobileClose: document.getElementById('mobileCloseBtn'),
    pillBtns: document.querySelectorAll('.pill-btn[data-tab]'),
    pages: document.querySelectorAll('.notch-page'),
    lockBtn: document.getElementById('lockNotchBtn'),
    lockIcon: document.getElementById('lockIcon'),
    styleBtn: document.getElementById('styleToggleBtn'),
    closeBtn: document.getElementById('closeNotchBtn'),
    // Closed wings
    wingCompSvg: document.getElementById('wingCompanionSvg'),
    wingFocus: document.getElementById('wingFocus'),
    wingFocusArc: document.getElementById('wingFocusArc'),
    wingFocusTime: document.getElementById('wingFocusTime'),
    wingClock: document.getElementById('wingClock'),
    wingClockTime: document.getElementById('wingClockTime'),
    wingClockMeridiem: document.getElementById('wingClockMeridiem'),
    wingArt: document.getElementById('wingArt'),
    // Home
    tileCompanion: document.getElementById('tileCompanion'),
    heroCompanionBtn: document.getElementById('heroCompanionBtn'),
    companionSvg: document.getElementById('companionSvg'),
    drawerClockTime: document.getElementById('drawerClockTime'),
    drawerClockMeridiem: document.getElementById('drawerClockMeridiem'),
    drawerClockDate: document.getElementById('drawerClockDate'),
    drawerClockLight: document.getElementById('drawerClockLight'),
    clockWeekdayFull: document.getElementById('clockWeekdayFull'),
    clockDayMonth: document.getElementById('clockDayMonth'),
    dayWaveSvg: document.getElementById('dayWaveSvg'),
    clockWaveNote: document.getElementById('clockWaveNote'),
    albumArt: document.getElementById('albumArt'),
    musicTitle: document.getElementById('musicTitle'),
    musicArtist: document.getElementById('musicArtist'),
    musicEq: document.getElementById('musicEq'),
    prevTrackBtn: document.getElementById('prevTrackBtn'),
    playPauseBtn: document.getElementById('playPauseBtn'),
    playPauseIcon: document.getElementById('playPauseIcon'),
    nextTrackBtn: document.getElementById('nextTrackBtn'),
    musicScrubber: document.getElementById('musicScrubber'),
    scrubberFill: document.getElementById('scrubberFill'),
    scrubberThumb: document.getElementById('scrubberThumb'),
    elapsedTime: document.getElementById('elapsedTime'),
    remainingTime: document.getElementById('remainingTime'),
    usageModeToggle: document.getElementById('usageModeToggle'),
    usageContent: document.getElementById('usageContent'),
    nextEventLine: document.getElementById('nextEventLine'),
    // Desk
    focusRingProgress: document.getElementById('focusRingProgress'),
    focusPhaseLabel: document.getElementById('focusPhaseLabel'),
    focusTimerText: document.getElementById('focusTimerText'),
    focusStatsText: document.getElementById('focusStatsText'),
    focusStartBtn: document.getElementById('focusStartBtn'),
    focusResetBtn: document.getElementById('focusResetBtn'),
    taskAddForm: document.getElementById('taskAddForm'),
    taskInput: document.getElementById('taskInput'),
    tasksCount: document.getElementById('tasksCount'),
    tasksList: document.getElementById('tasksList'),
    tasksFooter: document.getElementById('tasksFooter'),
    toggleDoneBtn: document.getElementById('toggleDoneBtn'),
    clearDoneBtn: document.getElementById('clearDoneBtn'),
    // Calendar
    calMonthGrid: document.getElementById('calMonthGrid'),
    calDetailPane: document.getElementById('calDetailPane'),
    // Reminders
    remindersList: document.getElementById('remindersList'),
    // Files
    filesLayout: document.getElementById('filesLayout'),
    shelfWell: document.getElementById('shelfWell'),
    shelfHeader: document.getElementById('shelfHeader'),
    shelfSelCount: document.getElementById('shelfSelCount'),
    shelfSelectAllBtn: document.getElementById('shelfSelectAllBtn'),
    shelfRemoveBtn: document.getElementById('shelfRemoveBtn'),
    shelfExpandBtn: document.getElementById('shelfExpandBtn'),
    shelfItems: document.getElementById('shelfItems'),
    screenshotsCard: document.getElementById('screenshotsCard'),
    ssSelCount: document.getElementById('ssSelCount'),
    ssSelectAllBtn: document.getElementById('ssSelectAllBtn'),
    ssRemoveBtn: document.getElementById('ssRemoveBtn'),
    ssExpandBtn: document.getElementById('ssExpandBtn'),
    screenshotsList: document.getElementById('screenshotsList'),
    // AI Sessions & Strip
    csHeadingText: document.getElementById('csHeadingText'),
    csList: document.getElementById('csList'),
    claudeStripHost: document.getElementById('claudeStripHost'),
    claudeInlineMirror: document.getElementById('claudeInlineMirror'),
    // Bento & Hero
    heroOpenNotchBtn: document.getElementById('heroOpenNotchBtn'),
    bentoCompanionSvg: document.getElementById('bentoCompanionSvg'),
    companionCard: document.getElementById('companionCard')
  };

  // =========================================================
  // GEOMETRY & DYNAMIC SIZING (NotchLayout.swift)
  // =========================================================
  function calendarWeeksCount(monthDate) {
    const year = monthDate.getFullYear();
    const month = monthDate.getMonth();
    const firstDow = new Date(year, month, 1).getDay();
    const daysInMonth = new Date(year, month + 1, 0).getDate();
    return Math.ceil((firstDow + daysInMonth) / 7);
  }

  function usageTileWidth() {
    if (state.usageMode === 'rings') return 208;
    // Orbs: 24px padding + 72px per orb (Claude 5h + Claude 7d = 168px)
    return 24 + 72 * 2;
  }

  function currentStripHeight() {
    const req = state.requests[0];
    if (req) {
      if (req.kind === 'permission') {
        return LAYOUT.claudePermission + (state.stripExpanded ? LAYOUT.claudeCommandGrow : 0);
      }
      if (req.kind === 'question') {
        return state.stripExpanded ? 236 : LAYOUT.claudeQuestion;
      }
      return LAYOUT.claudeQuestion;
    }
    if (state.finishedBanner) return LAYOUT.claudeFinished;
    return 0;
  }

  function computeNotchDimensions() {
    if (!state.isOpen) {
      return { width: 248, height: LAYOUT.closedHeight };
    }

    const stripH = currentStripHeight();
    const stripOnly = state.peek && stripH > 0;
    let contentW = LAYOUT.claudeWidth - 2 * LAYOUT.side;
    let contentH = 0;

    if (!stripOnly) {
      switch (state.activePage) {
        case 'home': {
          const compW = state.dayOpen ? LAYOUT.companionDayWidth : LAYOUT.companionWidth;
          const uW = usageTileWidth();
          contentW = Math.max(LAYOUT.homeMinWidth - 2 * LAYOUT.side, compW + LAYOUT.gap + LAYOUT.musicWidth + LAYOUT.gap + uW);
          contentH = LAYOUT.tile + LAYOUT.nextEventLine + 6;
          break;
        }
        case 'desk':
          contentW = LAYOUT.deskContent.width;
          contentH = LAYOUT.deskContent.height;
          break;
        case 'calendar':
          contentW = LAYOUT.calendarWidth - 2 * LAYOUT.side;
          contentH = 40 + 22 * calendarWeeksCount(state.calendarMonth);
          break;
        case 'reminders':
          contentW = LAYOUT.remindersWidth - 2 * LAYOUT.side;
          contentH = LAYOUT.tile;
          break;
        case 'files':
          contentW = LAYOUT.filesWidth - 2 * LAYOUT.side;
          contentH = (state.showAllShots || state.showAllShelf) ? LAYOUT.screenshotsHeight : LAYOUT.tile;
          break;
        case 'claude': {
          const rows = Math.max(1, Math.min(state.aiSessions.length, LAYOUT.claudeRowsMax));
          contentW = LAYOUT.claudeWidth - 2 * LAYOUT.side;
          contentH = LAYOUT.claudeHeading + LAYOUT.claudeRow * rows;
          break;
        }
      }
    }

    if (stripH > 0) {
      contentW = stripOnly ? LAYOUT.claudeWidth - 2 * LAYOUT.side : Math.max(contentW, LAYOUT.claudeWidth - 2 * LAYOUT.side);
      contentH = stripOnly ? stripH : contentH + LAYOUT.gap + stripH;
    }

    const maxViewportW = Math.max(280, window.innerWidth - 110);
    const totalW = Math.min(contentW + 2 * LAYOUT.side, maxViewportW);
    const totalH = LAYOUT.closedHeight + LAYOUT.topGap + contentH + LAYOUT.bottom;
    return { width: totalW, height: totalH };
  }

  let settlingUntil = 0;
  let shrunkFromRect = null;
  let lastNotchWidth = 288;

  function applyStageState() {
    if (!el.stage) return;
    const prevW = lastNotchWidth;
    const { width, height } = computeNotchDimensions();

    if (state.isOpen && width < prevW - 20 && el.shell) {
      const r = el.shell.getBoundingClientRect();
      shrunkFromRect = { left: r.left, right: r.right, top: r.top, bottom: r.bottom + 44 };
    }
    if (Math.abs(width - prevW) > 4) {
      settlingUntil = performance.now() + HOVER_CONST.settleMs;
    }
    lastNotchWidth = width;

    el.stage.dataset.state = state.isOpen ? 'open' : 'closed';
    document.body.classList.toggle('is-notch-open', state.isOpen);
    el.stage.dataset.style = state.style;
    el.stage.dataset.page = state.activePage;
    el.stage.dataset.peek = String(state.peek);
    el.stage.dataset.locked = String(state.locked);
    el.stage.dataset.pointerInside = String(state.pointerInside);

    const accent = (CHARACTERS[state.character] || CHARACTERS.ghost).accent;
    el.stage.style.setProperty('--notch-width', `${width}px`);
    el.stage.style.setProperty('--notch-height', `${height}px`);
    el.stage.style.setProperty('--notch-accent', accent);

    el.toggle?.setAttribute('aria-expanded', String(state.isOpen));
    el.body?.setAttribute('aria-hidden', String(!state.isOpen));
    el.dock?.setAttribute('aria-hidden', String(!state.isOpen || state.peek));
    el.appsTray?.setAttribute('aria-hidden', String(!state.isOpen || state.peek));

    if (el.mobileTitle) {
      el.mobileTitle.textContent = state.peek ? 'AI Request' : (PAGE_TITLES[state.activePage] || 'CatNotch');
    }

    // Update ambient music glow
    if (el.ambient) {
      el.ambient.classList.toggle('is-active', state.isPlaying && state.activePage === 'home' && !state.peek);
    }
  }

  // =========================================================
  // HOVER INTENT ENGINE (NotchHover.swift + LeaveIntent)
  // =========================================================
  let stillTimer = null;
  let waitingLeave = false;
  let lastDist = 0;

  function clearLeaveTimers() {
    clearTimeout(stillTimer);
    stillTimer = null;
    waitingLeave = false;
  }

  function openNotch(peek = false) {
    clearLeaveTimers();
    state.isOpen = true;
    state.peek = peek;
    applyStageState();
  }

  function closeNotch() {
    clearLeaveTimers();
    shrunkFromRect = null;
    state.isOpen = false;
    state.peek = false;
    state.locked = false;
    state.pointerInside = false;
    updateLockUI();
    applyStageState();
  }

  function getInteractiveRects() {
    const rects = [];
    if (el.shell) rects.push(el.shell.getBoundingClientRect());
    if (el.dock && state.isOpen && !state.peek && (!state.locked || state.pointerInside)) {
      rects.push(el.dock.getBoundingClientRect());
    }
    if (el.appsTray && state.isOpen && !state.peek) {
      const tr = el.appsTray.getBoundingClientRect();
      if (tr.width > 0) rects.push(tr);
    }
    if (shrunkFromRect) rects.push(shrunkFromRect);
    return rects;
  }

  el.shell?.addEventListener('mouseenter', () => {
    if (isTouchDevice()) return;
    state.pointerInside = true;
    clearLeaveTimers();
    if (!state.isOpen) {
      openNotch(false);
    } else if (state.peek) {
      // Hovering a peeking notch promotes it cleanly or holds request
      applyStageState();
    } else {
      applyStageState();
    }
  });

  document.addEventListener('pointermove', (e) => {
    if (!state.isOpen || isTouchDevice()) return;
    const rects = getInteractiveRects();
    if (!rects.length) return;

    const d = Sim.distanceToRects(e.clientX, e.clientY, rects);
    const insideExact = d === 0;
    if (insideExact !== state.pointerInside) {
      state.pointerInside = insideExact;
      if (insideExact && shrunkFromRect) {
        const shellRect = el.shell.getBoundingClientRect();
        if (e.clientX >= shellRect.left && e.clientX <= shellRect.right && e.clientY <= shellRect.bottom + 40) {
          shrunkFromRect = null;
        }
      }
      applyStageState();
    }

    if (state.locked || state.stripHold) {
      clearLeaveTimers();
      return;
    }

    const settling = performance.now() < settlingUntil;
    if (d <= HOVER_CONST.leaveReach || settling) {
      clearLeaveTimers();
      lastDist = d;
      return;
    }

    if (!waitingLeave) {
      waitingLeave = true;
      lastDist = d;
      stillTimer = setTimeout(() => {
        if (!state.locked && !state.stripHold && state.isOpen) closeNotch();
      }, HOVER_CONST.stillMs);
      return;
    }

    if (d > lastDist + 2) {
      closeNotch();
    } else if (d < lastDist - 2) {
      clearTimeout(stillTimer);
      stillTimer = setTimeout(() => {
        if (!state.locked && !state.stripHold && state.isOpen) closeNotch();
      }, HOVER_CONST.stillMs);
    }
    lastDist = d;
  });

  // =========================================================
  // CONTROLS: TOGGLE, LOCK, STYLE, DOCK, KEYBOARD
  // =========================================================
  function updateLockUI() {
    if (!el.lockBtn || !el.lockIcon) return;
    el.lockBtn.setAttribute('aria-pressed', String(state.locked));
    el.lockBtn.title = state.locked ? 'Unlock' : 'Keep open';
    el.lockIcon.innerHTML = state.locked
      ? '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>'
      : '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M7 11V7a5 5 0 0 1 9.9-1"/>';
  }

  function setPage(page) {
    if (!PAGE_ORDER.includes(page)) return;
    state.activePage = page;
    state.peek = false;
    el.pillBtns.forEach((b) => {
      const active = b.dataset.tab === page;
      b.classList.toggle('is-active', active);
      b.setAttribute('aria-selected', String(active));
    });
    el.pages.forEach((p) => {
      p.classList.toggle('is-active', p.dataset.page === page);
    });
    applyStageState();
  }

  function setStyle(styleName) {
    if (!STYLES.includes(styleName)) return;
    state.style = styleName;
    if (el.styleBtn) {
      el.styleBtn.title = `Appearance: ${styleName.charAt(0).toUpperCase() + styleName.slice(1)}`;
    }
    document.querySelectorAll('[data-style-pick]').forEach((btn) => {
      btn.classList.toggle('is-active', btn.dataset.stylePick === styleName);
    });
    applyStageState();
  }

  el.toggle?.addEventListener('click', () => {
    if (state.isOpen) closeNotch();
    else openNotch(false);
  });

  el.mobileClose?.addEventListener('click', () => closeNotch());
  el.closeBtn?.addEventListener('click', () => closeNotch());

  el.lockBtn?.addEventListener('click', () => {
    state.locked = !state.locked;
    updateLockUI();
    if (state.locked) {
      clearLeaveTimers();
      openNotch(false);
    } else {
      applyStageState();
    }
  });

  el.styleBtn?.addEventListener('click', () => {
    const next = STYLES[(STYLES.indexOf(state.style) + 1) % STYLES.length];
    setStyle(next);
  });

  el.pillBtns.forEach((btn) => {
    btn.addEventListener('click', () => setPage(btn.dataset.tab));
  });

  el.heroOpenNotchBtn?.addEventListener('click', () => {
    state.locked = true;
    updateLockUI();
    openNotch(false);
    window.scrollTo({ top: 0, behavior: reducedMotionQuery.matches ? 'auto' : 'smooth' });
  });

  document.addEventListener('keydown', (e) => {
    if (!state.isOpen) return;
    const tag = document.activeElement?.tagName;
    const typing = tag === 'INPUT' || tag === 'TEXTAREA';

    if (e.key === 'Escape') {
      closeNotch();
      el.toggle?.focus();
      return;
    }

    if (typing) return;

    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      if (state.activePage === 'calendar' && state.selectedDate && !e.altKey) {
        const delta = e.key === 'ArrowLeft' ? -1 : 1;
        const nextDay = new Date(state.selectedDate);
        nextDay.setDate(nextDay.getDate() + delta);
        selectCalendarDate(nextDay);
        e.preventDefault();
        return;
      }
      const idx = PAGE_ORDER.indexOf(state.activePage);
      const step = e.key === 'ArrowLeft' ? -1 : 1;
      const nextIdx = Math.min(Math.max(idx + step, 0), PAGE_ORDER.length - 1);
      if (nextIdx !== idx) {
        setPage(PAGE_ORDER[nextIdx]);
        e.preventDefault();
      }
    }
  });

  // =========================================================
  // COMPANION, CLOCK & DAY WAVE
  // =========================================================
  const heroCompanionSim = new Sim.CompanionSim();
  const bentoCompanionSim = new Sim.CompanionSim();

  function renderWingCompanion() {
    if (!el.wingCompSvg) return;
    Sim.drawCompanionSVG(el.wingCompSvg, state.character, { lookX: 0, lookY: 0, blink: 0, hopY: 0, scaleY: 1, tilt: 0, excited: false });
  }

  function setCharacter(charKey) {
    if (!CHARACTERS[charKey]) return;
    state.character = charKey;
    document.querySelectorAll('[data-char]').forEach((b) => {
      b.classList.toggle('is-active', b.dataset.char === charKey);
    });
    renderWingCompanion();
    heroCompanionSim.poke();
    bentoCompanionSim.poke();
    applyStageState();
  }

  el.heroCompanionBtn?.addEventListener('click', (e) => {
    e.stopPropagation();
    heroCompanionSim.poke();
  });

  el.companionCard?.addEventListener('click', () => {
    bentoCompanionSim.poke();
  });

  el.tileCompanion?.addEventListener('click', () => {
    state.dayOpen = !state.dayOpen;
    el.tileCompanion.classList.toggle('is-day-open', state.dayOpen);
    applyStageState();
  });

  el.tileCompanion?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      el.tileCompanion.click();
    }
  });

  document.addEventListener('mousemove', (e) => {
    if (reducedMotionQuery.matches) return;
    if (state.isOpen && state.activePage === 'home' && el.companionSvg) {
      const r = el.companionSvg.getBoundingClientRect();
      if (r.width > 0) {
        const dx = (e.clientX - (r.left + r.width / 2)) / 68;
        const dy = (e.clientY - (r.top + r.height / 2)) / 68;
        const d = Math.hypot(dx, dy);
        heroCompanionSim.setPointer(dx / Math.max(1, d), dy / Math.max(1, d), d < 1 ? 1 : d > 3.5 ? 0 : (3.5 - d) / 2.5);
      }
    }
    if (el.bentoCompanionSvg && bentoVisible) {
      const r = el.bentoCompanionSvg.getBoundingClientRect();
      if (r.width > 0) {
        const dx = (e.clientX - (r.left + r.width / 2)) / 88;
        const dy = (e.clientY - (r.top + r.height / 2)) / 88;
        const d = Math.hypot(dx, dy);
        bentoCompanionSim.setPointer(dx / Math.max(1, d), dy / Math.max(1, d), d < 1 ? 1 : d > 4 ? 0 : (4 - d) / 3);
      }
    }
  });

  function formatSpan(mins) {
    return mins >= 60 ? `${Math.floor(mins / 60)}h ${String(mins % 60).padStart(2, '0')}m` : `${mins}m`;
  }

  function updateClocks() {
    const now = new Date();
    const h24 = now.getHours();
    const m = now.getMinutes();
    const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
    const mm = String(m).padStart(2, '0');
    const mer = h24 < 12 ? 'AM' : 'PM';
    const timeStr = `${h12}:${mm}`;

    if (el.wingClockTime) el.wingClockTime.textContent = timeStr;
    if (el.wingClockMeridiem) el.wingClockMeridiem.textContent = mer;
    if (el.drawerClockTime) el.drawerClockTime.textContent = timeStr;
    if (el.drawerClockMeridiem) el.drawerClockMeridiem.textContent = mer;

    const wkShort = now.toLocaleDateString([], { weekday: 'short' });
    const wkLong = now.toLocaleDateString([], { weekday: 'long' });
    const moShort = now.toLocaleDateString([], { month: 'short' });
    const dayNum = now.getDate();

    if (el.drawerClockDate) el.drawerClockDate.textContent = `${wkShort}, ${dayNum} ${moShort}`;
    if (el.clockWeekdayFull) el.clockWeekdayFull.textContent = wkLong;
    if (el.clockDayMonth) el.clockDayMonth.textContent = `${dayNum} ${moShort}`;

    const totalMin = h24 * 60 + m;
    const up = totalMin >= 360 && totalMin < 1080;
    const rem = up ? 1080 - totalMin : (360 - totalMin + 1440) % 1440;
    const icon = up ? '☀' : '☾';
    if (el.drawerClockLight) {
      el.drawerClockLight.innerHTML = `<span class="light-icon" aria-hidden="true">${icon}</span><span>${up ? `${formatSpan(rem)} left` : `Up in ${formatSpan(rem)}`}</span>`;
    }
    if (el.clockWaveNote) {
      el.clockWaveNote.textContent = up ? `${formatSpan(rem)} of daylight left` : `Sunrise in ${formatSpan(rem)}`;
    }
    const accent = (CHARACTERS[state.character] || CHARACTERS.ghost).accent;
    Sim.renderDayWave(el.dayWaveSvg, now, accent);
  }

  // =========================================================
  // NOW PLAYING & SCRUBBER
  // =========================================================
  function formatTrackTime(sec) {
    const s = Math.max(0, Math.floor(sec));
    const min = Math.floor(s / 60);
    const rem = s % 60;
    return `${min}:${String(rem).padStart(2, '0')}`;
  }

  function renderMusic() {
    const track = TRACKS[state.trackIndex];
    const pct = Math.min(100, Math.max(0, (state.trackElapsed / track.duration) * 100));

    if (el.musicTitle) el.musicTitle.textContent = track.title;
    if (el.musicArtist) el.musicArtist.textContent = track.artist;
    if (el.albumArt) {
      el.albumArt.style.backgroundImage = track.artwork ? `url('${track.artwork}')` : track.gradient;
      el.albumArt.style.backgroundSize = 'cover';
      el.albumArt.style.backgroundPosition = 'center';
      el.albumArt.classList.toggle('has-artwork', Boolean(track.artwork));
    }
    if (el.wingArt) {
      el.wingArt.style.backgroundImage = track.artwork ? `url('${track.artwork}')` : track.gradient;
      el.wingArt.style.backgroundSize = 'cover';
      el.wingArt.style.backgroundPosition = 'center';
      el.wingArt.classList.toggle('is-playing', state.isPlaying);
    }
    if (el.musicEq) el.musicEq.classList.toggle('is-paused', !state.isPlaying);
    if (el.playPauseBtn) el.playPauseBtn.setAttribute('aria-label', state.isPlaying ? 'Pause' : 'Play');
    if (el.playPauseIcon) {
      el.playPauseIcon.innerHTML = state.isPlaying
        ? '<path d="M6 19h4V5H6v14zm8-14v14h4V5h-4z"/>'
        : '<path d="M8 5v14l11-7z"/>';
    }
    if (el.scrubberFill) el.scrubberFill.style.width = `${pct}%`;
    if (el.scrubberThumb) el.scrubberThumb.style.left = `${pct}%`;
    if (el.elapsedTime) el.elapsedTime.textContent = formatTrackTime(state.trackElapsed);
    if (el.remainingTime) el.remainingTime.textContent = `-${formatTrackTime(track.duration - state.trackElapsed)}`;
    if (el.musicScrubber) {
      el.musicScrubber.setAttribute('aria-valuemax', String(track.duration));
      el.musicScrubber.setAttribute('aria-valuenow', String(Math.floor(state.trackElapsed)));
    }
    applyStageState();
  }

  // Audio player for real track playback
  const audio = new Audio();
  audio.preload = 'metadata';
  let loadedTrackIndex = -1;

  function syncAudioSource(resetTime = false) {
    const track = TRACKS[state.trackIndex];
    if (!track.audio) return;
    if (loadedTrackIndex !== state.trackIndex) {
      audio.src = track.audio;
      loadedTrackIndex = state.trackIndex;
    }
    if (resetTime) {
      audio.currentTime = 0;
    }
  }

  function togglePlayback() {
    state.isPlaying = !state.isPlaying;
    syncAudioSource(false);
    if (state.isPlaying) {
      audio.play().catch(() => {
        state.isPlaying = false;
        renderMusic();
      });
    } else {
      audio.pause();
    }
    renderMusic();
  }

  audio.addEventListener('loadedmetadata', () => {
    if (Number.isFinite(audio.duration) && audio.duration > 0) {
      TRACKS[state.trackIndex].duration = Math.round(audio.duration);
      renderMusic();
    }
  });

  audio.addEventListener('timeupdate', () => {
    if (!scrubbing && Number.isFinite(audio.currentTime)) {
      state.trackElapsed = audio.currentTime;
      renderMusic();
    }
  });

  audio.addEventListener('ended', () => {
    state.trackIndex = (state.trackIndex + 1) % TRACKS.length;
    state.trackElapsed = 0;
    syncAudioSource(true);
    if (state.isPlaying) {
      audio.play().catch(() => {
        state.isPlaying = false;
        renderMusic();
      });
    }
    renderMusic();
  });

  el.playPauseBtn?.addEventListener('click', togglePlayback);

  el.prevTrackBtn?.addEventListener('click', () => {
    state.trackIndex = (state.trackIndex - 1 + TRACKS.length) % TRACKS.length;
    state.trackElapsed = 0;
    syncAudioSource(true);
    if (state.isPlaying) {
      audio.play().catch(() => {
        state.isPlaying = false;
        renderMusic();
      });
    }
    heroCompanionSim.burst();
    renderMusic();
  });

  el.nextTrackBtn?.addEventListener('click', () => {
    state.trackIndex = (state.trackIndex + 1) % TRACKS.length;
    state.trackElapsed = 0;
    syncAudioSource(true);
    if (state.isPlaying) {
      audio.play().catch(() => {
        state.isPlaying = false;
        renderMusic();
      });
    }
    heroCompanionSim.burst();
    renderMusic();
  });

  // Scrubber drag
  let scrubbing = false;
  function scrubFromClientX(clientX) {
    if (!el.musicScrubber) return;
    const trackEl = el.musicScrubber.querySelector('.scrubber-track');
    if (!trackEl) return;
    const r = trackEl.getBoundingClientRect();
    const frac = Math.min(1, Math.max(0, (clientX - r.left) / r.width));
    state.trackElapsed = frac * TRACKS[state.trackIndex].duration;
    syncAudioSource(false);
    if (audio.readyState >= 1) {
      audio.currentTime = state.trackElapsed;
    }
    renderMusic();
  }

  el.musicScrubber?.addEventListener('pointerdown', (e) => {
    scrubbing = true;
    el.musicScrubber.classList.add('is-scrubbing');
    scrubFromClientX(e.clientX);
  });
  window.addEventListener('pointermove', (e) => {
    if (scrubbing) scrubFromClientX(e.clientX);
  });
  window.addEventListener('pointerup', () => {
    if (scrubbing) {
      scrubbing = false;
      el.musicScrubber?.classList.remove('is-scrubbing');
    }
  });

  // =========================================================
  // AI USAGE TILE (ORBS & ACTIVITY RINGS)
  // =========================================================
  let orbCanvases = [];

  function renderUsageTile() {
    if (!el.usageContent) return;
    orbCanvases = [];
    const accent = (CHARACTERS[state.character] || CHARACTERS.ghost).accent;

    if (state.usageMode === 'orbs') {
      const items = [
        { name: 'Claude', limit: USAGE_PROVIDERS[0].limits[0] },
        { name: 'Claude', limit: USAGE_PROVIDERS[0].limits[1] }
      ];
      el.usageContent.innerHTML = items.map((item, idx) => `
        <div class="usage-orb-item" data-orb-idx="${idx}" title="${item.name} ${item.limit.short}: ${100 - item.limit.used}% left · resets in ${item.limit.resetsIn}">
          <canvas class="usage-orb-canvas" width="58" height="58"></canvas>
          <div class="usage-pct">${item.limit.used}<span>%</span></div>
          <div class="usage-label">${item.name} ${item.limit.short}</div>
        </div>
      `).join('');

      el.usageContent.querySelectorAll('.usage-orb-canvas').forEach((canvas, idx) => {
        const frac = items[idx].limit.used / 100;
        const tint = items[idx].limit.used >= 85 ? '#ff5f2e' : accent;
        orbCanvases.push({ canvas, frac, tint });
        Sim.drawOrb(canvas, frac, tint, performance.now() / 1000);
      });
    } else {
      const claudeLimits = USAGE_PROVIDERS[0].limits;
      const activeLimit = claudeLimits.find((l) => l.short === state.hoveredRingKey) || claudeLimits[0];
      const r1 = 33;
      const r2 = 23;
      const c1 = 2 * Math.PI * r1;
      const c2 = 2 * Math.PI * r2;
      const o1 = c1 * (1 - claudeLimits[0].used / 100);
      const o2 = c2 * (1 - claudeLimits[1].used / 100);

      el.usageContent.innerHTML = `
        <div class="usage-rings-wrap">
          <div class="rings-svg-wrap">
            <svg viewBox="0 0 82 82" width="82" height="82" aria-hidden="true">
              <circle cx="41" cy="41" r="${r1}" fill="none" stroke="rgba(203,166,247,0.2)" stroke-width="7.5" />
              <circle cx="41" cy="41" r="${r1}" fill="none" stroke="${accent}" stroke-width="7.5" stroke-linecap="round" stroke-dasharray="${c1.toFixed(1)}" stroke-dashoffset="${o1.toFixed(1)}" transform="rotate(-90 41 41)" />
              <circle cx="41" cy="41" r="${r2}" fill="none" stroke="rgba(180,190,254,0.2)" stroke-width="7.5" />
              <circle cx="41" cy="41" r="${r2}" fill="none" stroke="#b4befe" stroke-width="7.5" stroke-linecap="round" stroke-dasharray="${c2.toFixed(1)}" stroke-dashoffset="${o2.toFixed(1)}" transform="rotate(-90 41 41)" />
            </svg>
            <div class="rings-center-readout">
              <div class="rings-center-pct" style="color:${accent}">${activeLimit.used}%</div>
              <div class="rings-center-lbl">${activeLimit.short}</div>
            </div>
          </div>
          <div class="rings-legend">
            ${claudeLimits.map((l, i) => `
              <div class="rings-legend-row" data-ring-key="${l.short}">
                <span class="rings-legend-dot" style="background:${i === 0 ? accent : '#b4befe'}"></span>
                <span>${l.short.toUpperCase()}</span>
                <span class="rings-legend-reset">in ${l.resetsIn}</span>
              </div>
            `).join('')}
          </div>
        </div>
      `;
      el.usageContent.querySelectorAll('.rings-legend-row').forEach((row) => {
        row.addEventListener('mouseenter', () => {
          state.hoveredRingKey = row.dataset.ringKey;
          renderUsageTile();
        });
      });
    }
    applyStageState();
  }

  el.usageModeToggle?.addEventListener('click', () => {
    state.usageMode = state.usageMode === 'orbs' ? 'rings' : 'orbs';
    renderUsageTile();
  });

  // =========================================================
  // DESK: FOCUS TIMER & TASKS
  // =========================================================
  function renderFocus() {
    const f = state.focus;
    const mins = Math.floor(f.remaining / 60);
    const secs = f.remaining % 60;
    const clockStr = `${String(mins).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
    const frac = f.phase === 'idle' ? 1 : f.remaining / f.total;
    const circ = 163.36;

    if (el.focusPhaseLabel) el.focusPhaseLabel.textContent = f.phase === 'paused' ? 'PAUSED' : 'FOCUS';
    if (el.focusTimerText) el.focusTimerText.textContent = clockStr;
    if (el.focusRingProgress) el.focusRingProgress.style.strokeDashoffset = String(circ * (1 - frac));
    if (el.focusStatsText) {
      el.focusStatsText.textContent = f.sessionsToday === 0
        ? 'No sessions today'
        : `Today: ${f.sessionsToday} ${f.sessionsToday === 1 ? 'session' : 'sessions'}, ${f.minutesToday} min`;
    }
    if (el.focusStartBtn) {
      el.focusStartBtn.textContent = f.phase === 'running' ? 'Pause' : f.phase === 'paused' ? 'Resume' : 'Start';
      el.focusStartBtn.classList.toggle('is-running', f.phase === 'running');
    }
    if (el.focusResetBtn) el.focusResetBtn.hidden = f.phase === 'idle';

    // Closed wing focus indicator
    const showWingFocus = f.phase === 'running';
    if (el.wingFocus) el.wingFocus.hidden = !showWingFocus;
    if (el.wingCompSvg) el.wingCompSvg.style.display = showWingFocus ? 'none' : 'block';
    if (el.wingFocusTime) el.wingFocusTime.textContent = clockStr;
    if (el.wingFocusArc) el.wingFocusArc.style.strokeDashoffset = String(37.7 * (1 - f.remaining / f.total));
  }

  el.focusStartBtn?.addEventListener('click', () => {
    const f = state.focus;
    if (f.phase === 'running') {
      f.phase = 'paused';
    } else {
      f.phase = 'running';
      heroCompanionSim.burst();
    }
    renderFocus();
  });

  el.focusResetBtn?.addEventListener('click', () => {
    state.focus.phase = 'idle';
    state.focus.remaining = state.focus.total;
    renderFocus();
  });

  function renderTasks() {
    if (!el.tasksList) return;
    const open = state.tasks.filter((t) => !t.done);
    const done = state.tasks.filter((t) => t.done);
    const visible = state.showDoneTasks ? [...open, ...done] : open;

    if (el.tasksCount) el.tasksCount.textContent = open.length ? String(open.length) : '';

    if (visible.length === 0) {
      el.tasksList.innerHTML = '<div style="font-size:12px;color:rgba(255,255,255,0.38);padding-top:6px;">Nothing left. Type the next thing above.</div>';
    } else {
      el.tasksList.innerHTML = visible.map((t) => `
        <div class="task-row ${t.done ? 'is-done' : ''}" data-task-id="${t.id}">
          <button type="button" class="task-check-btn" aria-label="${t.done ? 'Mark undone' : 'Mark done'}">${t.done ? '✓' : ''}</button>
          <span class="task-label">${escapeHtml(t.label)}</span>
          <button type="button" class="task-del-btn" aria-label="Delete task">✕</button>
        </div>
      `).join('');

      el.tasksList.querySelectorAll('.task-row').forEach((row) => {
        const id = row.dataset.taskId;
        row.querySelector('.task-check-btn')?.addEventListener('click', (e) => {
          e.stopPropagation();
          toggleTask(id);
        });
        row.querySelector('.task-label')?.addEventListener('click', () => toggleTask(id));
        row.querySelector('.task-del-btn')?.addEventListener('click', (e) => {
          e.stopPropagation();
          state.tasks = state.tasks.filter((x) => x.id !== id);
          renderTasks();
        });
      });
    }

    if (el.tasksFooter) {
      el.tasksFooter.style.display = done.length > 0 ? 'flex' : 'none';
    }
    if (el.toggleDoneBtn) {
      el.toggleDoneBtn.textContent = `${done.length} done${state.showDoneTasks ? ' · hide' : ''}`;
    }
  }

  function toggleTask(id) {
    const task = state.tasks.find((t) => t.id === id);
    if (!task) return;
    task.done = !task.done;
    if (task.done) heroCompanionSim.burst();
    renderTasks();
  }

  el.taskAddForm?.addEventListener('submit', (e) => {
    e.preventDefault();
    const val = el.taskInput?.value.trim();
    if (!val) return;
    state.tasks.unshift({ id: `t-${Date.now()}`, label: val, done: false, dueDay: 0 });
    el.taskInput.value = '';
    renderTasks();
  });

  el.toggleDoneBtn?.addEventListener('click', () => {
    state.showDoneTasks = !state.showDoneTasks;
    renderTasks();
  });

  el.clearDoneBtn?.addEventListener('click', () => {
    state.tasks = state.tasks.filter((t) => !t.done);
    state.showDoneTasks = false;
    renderTasks();
  });

  // =========================================================
  // CALENDAR (MonthGrid + Upcoming / DayPane)
  // =========================================================
  function sameDay(a, b) {
    return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
  }

  function selectCalendarDate(dateObj) {
    if (state.selectedDate && sameDay(state.selectedDate, dateObj)) {
      state.selectedDate = null;
    } else {
      state.selectedDate = dateObj;
      state.calendarMonth = new Date(dateObj.getFullYear(), dateObj.getMonth(), 1);
    }
    renderCalendar();
    applyStageState();
  }

  function renderCalendar() {
    if (!el.calMonthGrid || !el.calDetailPane) return;
    const now = new Date();
    const mDate = state.calendarMonth;
    const year = mDate.getFullYear();
    const month = mDate.getMonth();
    const monthName = mDate.toLocaleDateString([], { month: 'long' });
    const firstDow = new Date(year, month, 1).getDay();
    const daysInMonth = new Date(year, month + 1, 0).getDate();
    const atCurrentMonth = year === now.getFullYear() && month === now.getMonth();
    const showTodayBtn = !atCurrentMonth || (state.selectedDate && !sameDay(state.selectedDate, now));

    let cellsHtml = '';
    for (let i = 0; i < firstDow; i++) cellsHtml += '<span></span>';
    for (let d = 1; d <= daysInMonth; d++) {
      const cellDate = new Date(year, month, d);
      const isToday = sameDay(cellDate, now);
      const isSel = state.selectedDate && sameDay(cellDate, state.selectedDate);
      const isBusy = state.events.some((ev) => sameDay(ev.start, cellDate));
      cellsHtml += `<button type="button" class="cal-cell ${isToday ? 'is-today' : ''} ${isSel ? 'is-selected' : ''} ${isBusy ? 'is-busy' : ''}" data-day="${d}" aria-label="${cellDate.toDateString()}">${d}</button>`;
    }

    el.calMonthGrid.innerHTML = `
      <div class="cal-month-head">
        <div class="cal-month-title">${monthName} <span>${year}</span></div>
        ${showTodayBtn ? '<button type="button" class="cal-today-btn" id="calTodayBtn">TODAY</button>' : ''}
        <button type="button" class="cal-nav-btn" id="calPrevBtn" aria-label="Previous month">‹</button>
        <button type="button" class="cal-nav-btn" id="calNextBtn" aria-label="Next month">›</button>
      </div>
      <div class="cal-grid">
        ${['S', 'M', 'T', 'W', 'T', 'F', 'S'].map((l) => `<span class="cal-dow">${l}</span>`).join('')}
        ${cellsHtml}
      </div>
    `;

    el.calMonthGrid.querySelector('#calPrevBtn')?.addEventListener('click', () => {
      state.calendarMonth = new Date(year, month - 1, 1);
      state.selectedDate = null;
      renderCalendar();
      applyStageState();
    });
    el.calMonthGrid.querySelector('#calNextBtn')?.addEventListener('click', () => {
      state.calendarMonth = new Date(year, month + 1, 1);
      state.selectedDate = null;
      renderCalendar();
      applyStageState();
    });
    el.calMonthGrid.querySelector('#calTodayBtn')?.addEventListener('click', () => {
      state.calendarMonth = new Date(now.getFullYear(), now.getMonth(), 1);
      state.selectedDate = null;
      renderCalendar();
      applyStageState();
    });
    el.calMonthGrid.querySelectorAll('.cal-cell').forEach((btn) => {
      btn.addEventListener('click', () => {
        const d = Number(btn.dataset.day);
        selectCalendarDate(new Date(year, month, d));
      });
    });

    // Right pane: DayPane if selectedDate else Upcoming (Today / Tomorrow)
    if (state.selectedDate) {
      const sel = state.selectedDate;
      const dayEvs = state.events.filter((ev) => sameDay(ev.start, sel));
      const dayLabel = sel.toLocaleDateString([], { weekday: 'long', day: 'numeric', month: 'long' });
      el.calDetailPane.innerHTML = `
        <div class="cal-day-title">${dayLabel}</div>
        <div class="cal-day-counts">${dayEvs.length} ${dayEvs.length === 1 ? 'event' : 'events'}</div>
        ${dayEvs.map((ev) => renderEventRowHTML(ev, now)).join('')}
        <form class="cal-inline-task" id="calInlineTaskForm">
          <span style="color:rgba(255,255,255,0.4)">+</span>
          <input type="text" placeholder="Add a task" aria-label="Add task for selected day" />
        </form>
      `;
      el.calDetailPane.querySelector('#calInlineTaskForm')?.addEventListener('submit', (e) => {
        e.preventDefault();
        const inp = e.target.querySelector('input');
        const txt = inp?.value.trim();
        if (!txt) return;
        state.tasks.unshift({ id: `t-${Date.now()}`, label: txt, done: false, dueDay: 0 });
        inp.value = '';
        renderTasks();
      });
    } else {
      const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
      const tomorrow = new Date(today);
      tomorrow.setDate(tomorrow.getDate() + 1);
      const todayEvs = state.events.filter((ev) => sameDay(ev.start, today));
      const tomorrowEvs = state.events.filter((ev) => sameDay(ev.start, tomorrow));

      el.calDetailPane.innerHTML = `
        <div class="cal-group-kicker">TODAY</div>
        ${todayEvs.length ? todayEvs.map((ev) => renderEventRowHTML(ev, now)).join('') : '<div style="font-size:11px;color:rgba(255,255,255,0.5)">Nothing planned today</div>'}
        <div class="cal-group-kicker">TOMORROW</div>
        ${tomorrowEvs.length ? tomorrowEvs.map((ev) => renderEventRowHTML(ev, now)).join('') : '<div style="font-size:11px;color:rgba(255,255,255,0.5)">Nothing planned</div>'}
      `;
    }

    // NextEventLine on Home
    const nextEv = state.events.find((ev) => sameDay(ev.start, now));
    if (el.nextEventLine && nextEv) {
      const tStr = nextEv.start.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
      el.nextEventLine.innerHTML = `<strong>${escapeHtml(nextEv.title)}</strong> <span>at ${tStr}</span>`;
    }
  }

  function renderEventRowHTML(ev, now) {
    const startStr = ev.start.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    const endStr = ev.end.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    const past = ev.end <= now;
    return `
      <div class="cal-event-row ${past ? 'is-past' : ''}">
        <span class="cal-dot" style="background:${ev.color}"></span>
        <span class="cal-event-name">${escapeHtml(ev.title)}</span>
        <span class="cal-event-time">${startStr} – ${endStr}</span>
        ${ev.join && !past ? '<button type="button" class="cal-join-pill" onclick="this.textContent=\'Joined\'">Join</button>' : ''}
      </div>
    `;
  }

  // =========================================================
  // REMINDERS (Read-Only)
  // =========================================================
  function renderReminders() {
    if (!el.remindersList) return;
    el.remindersList.innerHTML = REMINDERS.map((g) => `
      <div class="rem-group-title ${g.overdue ? 'is-overdue' : ''}">${g.group}</div>
      ${g.items.map((item) => `
        <div class="rem-row">
          <span class="rem-ring" style="color:${item.color}"></span>
          <span class="rem-title">${escapeHtml(item.title)}</span>
          <span class="rem-when">${item.when}</span>
        </div>
      `).join('')}
    `).join('');
  }

  // =========================================================
  // FILES (SHELF + SCREENSHOTS + LOCAL DRAG & DROP)
  // =========================================================
  const EXPAND_SVG = '<svg viewBox="0 0 24 24" width="11" height="11" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15 3 21 3 21 9"/><polyline points="9 21 3 21 3 15"/><line x1="21" y1="3" x2="14" y2="10"/><line x1="3" y1="21" x2="10" y2="14"/></svg>';
  const MINIMIZE_SVG = '<svg viewBox="0 0 24 24" width="11" height="11" fill="none" stroke="currentColor" stroke-width="2"><polyline points="4 14 10 14 10 20"/><polyline points="20 10 14 10 14 4"/><line x1="14" y1="10" x2="21" y2="3"/><line x1="3" y1="21" x2="10" y2="14"/></svg>';

  function renderFiles() {
    if (!el.shelfItems || !el.screenshotsList) return;

    const showShelfHeader = state.showAllShelf || state.shelf.length > 0;
    if (el.shelfHeader) el.shelfHeader.hidden = !showShelfHeader;
    if (el.shelfSelCount) {
      el.shelfSelCount.hidden = state.selectedShelf.size === 0;
      el.shelfSelCount.textContent = String(state.selectedShelf.size);
    }
    if (el.shelfSelectAllBtn) el.shelfSelectAllBtn.hidden = state.shelf.length === 0;
    if (el.shelfRemoveBtn) {
      el.shelfRemoveBtn.hidden = state.shelf.length === 0;
      const removeTip = state.selectedShelf.size === 0 ? 'Remove all from the Notch' : `Remove ${state.selectedShelf.size} from the Notch`;
      el.shelfRemoveBtn.title = removeTip;
      el.shelfRemoveBtn.setAttribute('aria-label', removeTip);
    }
    if (el.shelfExpandBtn) {
      el.shelfExpandBtn.innerHTML = state.showAllShelf ? MINIMIZE_SVG : EXPAND_SVG;
      const expandTip = state.showAllShelf ? 'Minimize' : 'Show all';
      el.shelfExpandBtn.title = expandTip;
      el.shelfExpandBtn.setAttribute('aria-label', expandTip);
    }

    if (state.shelf.length === 0) {
      el.shelfItems.innerHTML = '<div class="shelf-empty">Drop files here</div>';
    } else {
      el.shelfItems.innerHTML = state.shelf.map((f) => `
        <div class="file-tile ${state.selectedShelf.has(f.id) ? 'is-selected' : ''}" data-shelf-id="${f.id}">
          <div class="file-thumb" style="${f.thumbUrl ? `background-image:url(${f.thumbUrl})` : `background:${f.gradient}`}">${f.thumbUrl ? '' : f.ext}</div>
          <button type="button" class="file-remove-x" aria-label="Remove ${escapeHtml(f.name)}">✕</button>
          <span class="file-name">${escapeHtml(f.name)}</span>
        </div>
      `).join('');

      el.shelfItems.querySelectorAll('.file-tile').forEach((tile) => {
        const id = tile.dataset.shelfId;
        tile.addEventListener('click', () => {
          if (state.selectedShelf.has(id)) state.selectedShelf.delete(id);
          else state.selectedShelf.add(id);
          renderFiles();
        });
        tile.querySelector('.file-remove-x')?.addEventListener('click', (e) => {
          e.stopPropagation();
          state.shelf = state.shelf.filter((x) => x.id !== id);
          state.selectedShelf.delete(id);
          renderFiles();
        });
      });
    }

    // Screenshots
    el.filesLayout?.classList.toggle('is-show-all-shots', state.showAllShots);
    el.filesLayout?.classList.toggle('is-show-all-shelf', state.showAllShelf);
    if (el.ssExpandBtn) {
      el.ssExpandBtn.innerHTML = state.showAllShots ? MINIMIZE_SVG : EXPAND_SVG;
      const expandTip = state.showAllShots ? 'Minimize' : 'Show all';
      el.ssExpandBtn.title = expandTip;
      el.ssExpandBtn.setAttribute('aria-label', expandTip);
    }
    if (el.ssSelCount) {
      el.ssSelCount.hidden = state.selectedShots.size === 0;
      el.ssSelCount.textContent = String(state.selectedShots.size);
    }
    if (el.ssRemoveBtn) {
      const removeTip = state.selectedShots.size === 0 ? 'Remove all from the Notch' : `Remove ${state.selectedShots.size} from the Notch`;
      el.ssRemoveBtn.title = removeTip;
      el.ssRemoveBtn.setAttribute('aria-label', removeTip);
    }

    if (state.screenshots.length === 0) {
      el.screenshotsList.innerHTML = '<div class="shelf-empty">No screenshots yet</div>';
    } else {
      el.screenshotsList.innerHTML = state.screenshots.map((s) => `
        <div class="file-tile ${state.selectedShots.has(s.id) ? 'is-selected' : ''}" data-shot-id="${s.id}">
          <div class="file-thumb" style="background:${s.gradient}">${s.ext}</div>
          <button type="button" class="file-remove-x" aria-label="Remove ${escapeHtml(s.name)}">✕</button>
          <span class="file-name">${escapeHtml(s.name)}</span>
        </div>
      `).join('');

      el.screenshotsList.querySelectorAll('.file-tile').forEach((tile) => {
        const id = tile.dataset.shotId;
        tile.addEventListener('click', () => {
          if (state.selectedShots.has(id)) state.selectedShots.delete(id);
          else state.selectedShots.add(id);
          renderFiles();
        });
        tile.querySelector('.file-remove-x')?.addEventListener('click', (e) => {
          e.stopPropagation();
          state.screenshots = state.screenshots.filter((x) => x.id !== id);
          state.selectedShots.delete(id);
          renderFiles();
        });
      });
    }
  }

  el.shelfSelectAllBtn?.addEventListener('click', () => {
    if (state.selectedShelf.size === state.shelf.length) state.selectedShelf.clear();
    else state.shelf.forEach((f) => state.selectedShelf.add(f.id));
    renderFiles();
  });

  el.shelfRemoveBtn?.addEventListener('click', () => {
    if (state.selectedShelf.size > 0) {
      state.shelf = state.shelf.filter((f) => !state.selectedShelf.has(f.id));
      state.selectedShelf.clear();
    } else {
      state.shelf = [];
    }
    renderFiles();
  });

  el.shelfExpandBtn?.addEventListener('click', () => {
    state.showAllShelf = !state.showAllShelf;
    if (state.showAllShelf) state.showAllShots = false;
    renderFiles();
    applyStageState();
  });

  el.ssExpandBtn?.addEventListener('click', () => {
    state.showAllShots = !state.showAllShots;
    if (state.showAllShots) state.showAllShelf = false;
    renderFiles();
    applyStageState();
  });

  el.ssSelectAllBtn?.addEventListener('click', () => {
    if (state.selectedShots.size === state.screenshots.length) state.selectedShots.clear();
    else state.screenshots.forEach((s) => state.selectedShots.add(s.id));
    renderFiles();
  });

  el.ssRemoveBtn?.addEventListener('click', () => {
    if (state.selectedShots.size > 0) {
      state.screenshots = state.screenshots.filter((s) => !state.selectedShots.has(s.id));
      state.selectedShots.clear();
    } else {
      state.screenshots = [];
    }
    renderFiles();
  });

  // Local HTML5 Drag & Drop onto Shelf (no backend upload)
  el.shelfWell?.addEventListener('dragover', (e) => {
    e.preventDefault();
    el.shelfWell.classList.add('is-drag-over');
  });
  el.shelfWell?.addEventListener('dragleave', () => {
    el.shelfWell.classList.remove('is-drag-over');
  });
  el.shelfWell?.addEventListener('drop', (e) => {
    e.preventDefault();
    el.shelfWell.classList.remove('is-drag-over');
    const files = Array.from(e.dataTransfer?.files || []);
    files.forEach((file) => {
      const ext = (file.name.split('.').pop() || 'FILE').toUpperCase().slice(0, 4);
      const isImg = file.type.startsWith('image/');
      const thumbUrl = isImg ? URL.createObjectURL(file) : null;
      state.shelf.push({
        id: `drop-${Date.now()}-${Math.random()}`,
        name: file.name,
        ext,
        thumbUrl,
        gradient: 'linear-gradient(135deg,#cba6f7,#89b4fa)'
      });
    });
    renderFiles();
  });

  // =========================================================
  // AI SESSIONS TAB
  // =========================================================
  const SPINNER_FRAMES = ['·', '✢', '✳', '∗', '✻', '✽'];
  let spinnerTick = 0;

  function renderAISessions() {
    if (!el.csList || !el.csHeadingText) return;
    el.csHeadingText.textContent = `AI sessions, ${state.aiSessions.length}`;
    if (state.aiSessions.length === 0) {
      el.csList.innerHTML = '<div style="font-size:11px;color:rgba(255,255,255,0.5);padding:6px 0;">No AI sessions yet. Start Claude Code in a terminal or VS Code, or a conversation in Antigravity or Codex.</div>';
      return;
    }
    el.csList.innerHTML = state.aiSessions.map((s) => {
      let glyph = '<span class="cs-dot-idle"></span>';
      if (s.state === 'working') glyph = `<span>${reducedMotionQuery.matches ? '✻' : SPINNER_FRAMES[spinnerTick % SPINNER_FRAMES.length]}</span>`;
      else if (s.state === 'compacting') glyph = '<span class="cs-dot-compacting"></span>';
      else if (s.state === 'waiting') glyph = '<span class="cs-dot-waiting"></span>';
      else if (s.state === 'done') glyph = '<span>✓</span>';

      return `
        <div class="cs-row" data-session-id="${s.id}">
          <div class="cs-glyph">${glyph}</div>
          <div class="cs-info">
            <div class="cs-title-line">
              <span class="cs-title">${escapeHtml(s.title)}</span>
              ${s.project !== s.title ? `<span class="cs-project">${escapeHtml(s.project)}</span>` : ''}
            </div>
            <div class="cs-activity">${escapeHtml(s.activity)}</div>
          </div>
          <span class="cs-badge">${s.source}</span>
          <button type="button" class="cs-action-btn" data-act="focus" title="Go to window (simulated)" aria-label="Focus ${escapeHtml(s.title)}">↗</button>
          <button type="button" class="cs-action-btn" data-act="hide" title="Hide session" aria-label="Hide ${escapeHtml(s.title)}">✕</button>
        </div>
      `;
    }).join('');

    el.csList.querySelectorAll('.cs-action-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        const id = btn.closest('.cs-row').dataset.sessionId;
        if (btn.dataset.act === 'hide') {
          state.aiSessions = state.aiSessions.filter((x) => x.id !== id);
          renderAISessions();
          applyStageState();
        } else {
          const sess = state.aiSessions.find((x) => x.id === id);
          if (sess) {
            sess.activity = 'Focused in editor (simulated)';
            renderAISessions();
          }
        }
      });
    });
  }

  // =========================================================
  // INTERACTIVE AI PERMISSION / PEEK MODE DEMO
  // =========================================================
  let finishedTimer = null;

  function renderStripHTML(req, count) {
    if (req) {
      const countBadge = count > 1 ? `<span class="strip-count">1 of ${count}</span>` : '';
      if (req.kind === 'permission') {
        const isAg = req.app === 'antigravity';
        return `
          <div class="claude-strip">
            <div class="strip-head">
              <span class="strip-dot"></span>
              <span class="strip-tool">${escapeHtml(req.tool)}</span>
              <span class="strip-project">${escapeHtml(req.project)}</span>
              <span class="cs-badge">${req.badge}</span>
              ${countBadge}
            </div>
            <div class="strip-cmd-box ${state.stripExpanded ? 'is-expanded' : ''}" data-strip-cmd title="Click or hover to expand command">${escapeHtml(req.command)}</div>
            <div class="strip-actions">
              ${!isAg ? '<button type="button" class="strip-icon-btn" data-strip-ans="pass" title="Ask in terminal">⌘</button>' : ''}
              <button type="button" class="strip-pill" data-strip-ans="deny">${isAg ? 'Decline' : 'Deny'}</button>
              ${req.always ? '<button type="button" class="strip-pill" data-strip-ans="always">Always allow</button>' : ''}
              <button type="button" class="strip-pill is-solid" data-strip-ans="allow">${isAg ? 'Approve once' : 'Allow'}</button>
            </div>
          </div>
        `;
      }

      if (req.kind === 'codex-question') {
        return `
          <div class="claude-strip">
            <div class="strip-head">
              <span class="strip-dot"></span>
              <span class="strip-project">${escapeHtml(req.project)}</span>
              <span class="cs-badge">${req.badge}</span>
              ${countBadge}
            </div>
            <div style="font-size:12px;font-weight:600;">${escapeHtml(req.question)}</div>
            <div class="strip-actions">
              <span style="font-size:11px;color:rgba(255,255,255,0.55);flex:1;">${req.options.map((o) => o.label).join(' · ')}</span>
              <button type="button" class="strip-pill is-solid" data-strip-ans="pass">Answer in Codex</button>
            </div>
          </div>
        `;
      }

      // Interactive Question
      return `
        <div class="claude-strip">
          <div class="strip-head">
            <span class="strip-dot"></span>
            <span class="strip-project">${escapeHtml(req.project)}</span>
            <span class="cs-badge">${req.badge}</span>
            ${countBadge}
            <button type="button" class="strip-icon-btn" data-strip-toggle title="Toggle full question">${state.stripExpanded ? '▴' : '▾'}</button>
          </div>
          <div style="font-size:12px;font-weight:600;">${escapeHtml(req.question)}</div>
          ${state.stripExpanded ? `
            <div class="strip-q-options">
              ${req.options.map((o) => `
                <button type="button" class="strip-q-opt ${state.stripQuestionPicked === o.label ? 'is-picked' : ''}" data-q-opt="${escapeHtml(o.label)}">
                  <strong>${escapeHtml(o.label)}</strong>
                  <span>${escapeHtml(o.description)}</span>
                </button>
              `).join('')}
            </div>
            <input type="text" class="strip-q-input" placeholder="Or type your own answer" value="${escapeHtml(state.stripQuestionTyped)}" />
            <div class="strip-actions">
              <button type="button" class="strip-pill" data-strip-ans="pass">Answer in terminal</button>
              <button type="button" class="strip-pill is-solid" data-strip-ans="send">Send</button>
            </div>
          ` : `
            <div class="strip-actions" style="justify-content:flex-start;">
              ${req.options.map((o) => `<button type="button" class="strip-pill" data-strip-ans="chip:${escapeHtml(o.label)}">${escapeHtml(o.label)}</button>`).join('')}
            </div>
          `}
        </div>
      `;
    }

    if (state.finishedBanner) {
      return `
        <div class="strip-finished">
          <span style="color:var(--accent-lavender)">✓</span>
          <span>${escapeHtml(state.finishedBanner)} finished</span>
        </div>
      `;
    }

    return '';
  }

  function bindStripEvents(root, req) {
    if (!root) return;
    root.querySelector('[data-strip-cmd]')?.addEventListener('click', () => {
      state.stripExpanded = !state.stripExpanded;
      renderStrip();
      applyStageState();
    });
    root.querySelector('[data-strip-toggle]')?.addEventListener('click', () => {
      state.stripExpanded = !state.stripExpanded;
      renderStrip();
      applyStageState();
    });
    root.querySelectorAll('[data-q-opt]').forEach((btn) => {
      btn.addEventListener('click', () => {
        state.stripQuestionPicked = btn.dataset.qOpt;
        state.stripQuestionTyped = '';
        renderStrip();
      });
    });
    const inp = root.querySelector('.strip-q-input');
    inp?.addEventListener('input', (e) => {
      state.stripQuestionTyped = e.target.value;
      state.stripQuestionPicked = null;
    });
    root.querySelectorAll('[data-strip-ans]').forEach((btn) => {
      btn.addEventListener('click', () => answerCurrentRequest(btn.dataset.stripAns, req));
    });
  }

  function renderStrip() {
    const req = state.requests[0] || null;
    const html = renderStripHTML(req, state.requests.length);

    if (el.claudeStripHost) {
      el.claudeStripHost.hidden = !html;
      el.claudeStripHost.innerHTML = html;
      bindStripEvents(el.claudeStripHost, req);
    }

    if (el.claudeInlineMirror) {
      if (html) {
        el.claudeInlineMirror.innerHTML = html;
        bindStripEvents(el.claudeInlineMirror, req);
      } else {
        el.claudeInlineMirror.innerHTML = '<div class="mirror-status">Click any scenario above to peek the notch open, or inspect the inline preview here.</div>';
      }
    }
  }

  function answerCurrentRequest(action, req) {
    if (!req) return;
    state.requests.shift();
    state.stripExpanded = false;
    state.stripQuestionPicked = null;
    state.stripQuestionTyped = '';

    if (state.requests.length === 0) {
      if (state.peek) {
        closeNotch();
      } else {
        applyStageState();
      }
      if (el.claudeInlineMirror) {
        el.claudeInlineMirror.innerHTML = `<div class="mirror-status">Responded with <strong>${escapeHtml(action)}</strong> for <strong>${escapeHtml(req.project)}</strong>. Notch returned to previous state.</div>`;
      }
    } else {
      renderStrip();
      applyStageState();
    }
    if (el.claudeStripHost && state.requests.length === 0) {
      el.claudeStripHost.hidden = true;
      el.claudeStripHost.innerHTML = '';
    }
  }

  function triggerScenario(key) {
    clearTimeout(finishedTimer);
    state.stripExpanded = false;
    state.finishedBanner = null;

    if (key === 'finished') {
      state.requests = [];
      state.finishedBanner = 'catnotch';
      renderStrip();
      openNotch(!state.isOpen);
      finishedTimer = setTimeout(() => {
        state.finishedBanner = null;
        renderStrip();
        if (state.peek) closeNotch();
        else applyStageState();
      }, 1500);
      return;
    }

    if (key === 'queue-two') {
      state.requests = [
        { ...Sim.PERMISSION_SCENARIOS['claude-permission'] },
        { ...Sim.PERMISSION_SCENARIOS['antigravity-permission'] }
      ];
    } else if (Sim.PERMISSION_SCENARIOS[key]) {
      state.requests = [{ ...Sim.PERMISSION_SCENARIOS[key] }];
    }

    renderStrip();
    openNotch(!state.isOpen);
  }

  document.querySelectorAll('[data-trigger-req]').forEach((btn) => {
    btn.addEventListener('click', () => triggerScenario(btn.dataset.triggerReq));
  });

  // =========================================================
  // BENTO & SHOWCASE INTERACTIONS
  // =========================================================
  document.querySelectorAll('[data-char]').forEach((btn) => {
    btn.addEventListener('click', () => setCharacter(btn.dataset.char));
  });

  document.querySelectorAll('[data-style-pick]').forEach((btn) => {
    btn.addEventListener('click', () => setStyle(btn.dataset.stylePick));
  });

  document.querySelectorAll('[data-bento-action]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const act = btn.dataset.bentoAction;
      if (act === 'toggle-music') {
        togglePlayback();
      } else if (act === 'toggle-focus') {
        state.focus.phase = state.focus.phase === 'running' ? 'paused' : 'running';
        renderFocus();
      } else if (act === 'open-usage') {
        state.locked = true;
        updateLockUI();
        setPage('home');
        openNotch(false);
      } else if (act === 'open-files') {
        state.locked = true;
        updateLockUI();
        setPage('files');
        openNotch(false);
      } else if (act === 'add-sample-file') {
        state.shelf.push({
          id: `sample-${Date.now()}`,
          name: 'release-notes.md',
          ext: 'MD',
          gradient: 'linear-gradient(135deg,#a6e3a1,#89b4fa)'
        });
        renderFiles();
        state.locked = true;
        updateLockUI();
        setPage('files');
        openNotch(false);
      } else if (act === 'open-calendar') {
        state.locked = true;
        updateLockUI();
        setPage('calendar');
        openNotch(false);
      } else if (act === 'open-reminders') {
        state.locked = true;
        updateLockUI();
        setPage('reminders');
        openNotch(false);
      }
    });
  });

  // Showcase tabs
  const captions = {
    glance: '<strong>Glance:</strong> Your companion with live clock and day wave, now playing with scrubber, and Claude/Codex/Antigravity usage orbs or rings.',
    desk: '<strong>Desk:</strong> A focus timer (1–60 minutes or custom) right beside your task list.',
    shelf: '<strong>Shelf:</strong> Drop files anywhere on the notch to park them with thumbnails, or catch screenshots as you take them.'
  };
  const showcaseTabs = document.querySelectorAll('.showcase-tab');
  const showcaseImgs = document.querySelectorAll('.showcase-img');
  const showcaseCaption = document.getElementById('showcaseCaption');

  showcaseTabs.forEach((tab) => {
    tab.addEventListener('click', () => {
      const view = tab.dataset.view;
      showcaseTabs.forEach((t) => {
        const active = t.dataset.view === view;
        t.classList.toggle('is-active', active);
        t.setAttribute('aria-selected', String(active));
      });
      showcaseImgs.forEach((img) => {
        img.classList.toggle('is-active', img.dataset.viewImg === view);
      });
      if (showcaseCaption && captions[view]) {
        showcaseCaption.innerHTML = captions[view];
      }
    });
  });

  // Copy terminal commands
  document.querySelectorAll('.copy-btn').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const targetId = btn.getAttribute('data-copy-target') || (btn.id === 'copyBtn' ? 'xattrCmd' : null);
      const target = targetId ? document.getElementById(targetId) : null;
      if (!target) return;
      const text = target.textContent.trim();
      try {
        if (navigator.clipboard?.writeText) {
          await navigator.clipboard.writeText(text);
        } else {
          const area = document.createElement('textarea');
          area.value = text;
          area.style.position = 'fixed';
          area.style.opacity = '0';
          document.body.appendChild(area);
          area.select();
          document.execCommand('copy');
          area.remove();
        }
        btn.textContent = 'Copied';
        setTimeout(() => { btn.textContent = 'Copy'; }, 1800);
      } catch {
        btn.textContent = 'Copy failed';
      }
    });
  });

  // =========================================================
  // TIMERS & ANIMATION LOOPS (Offscreen-aware)
  // =========================================================
  let bentoVisible = true;
  if ('IntersectionObserver' in window && el.companionCard) {
    new IntersectionObserver((entries) => {
      bentoVisible = entries[0]?.isIntersecting ?? true;
    }).observe(el.companionCard);
  }

  let lastFrame = 0;
  function animateFrame(now) {
    if (now - lastFrame >= 33) {
      lastFrame = now;
      const reduced = reducedMotionQuery.matches;

      if (state.isOpen && state.activePage === 'home' && !state.peek) {
        if (el.companionSvg) {
          const pose = heroCompanionSim.step(now, reduced);
          Sim.drawCompanionSVG(el.companionSvg, state.character, pose);
        }
        if (state.usageMode === 'orbs' && !reduced) {
          const tSec = now / 1000;
          for (const item of orbCanvases) {
            Sim.drawOrb(item.canvas, item.frac, item.tint, tSec);
          }
        }
      }

      if (bentoVisible && el.bentoCompanionSvg) {
        const pose = bentoCompanionSim.step(now, reduced);
        Sim.drawCompanionSVG(el.bentoCompanionSvg, state.character, pose);
      }
    }
    requestAnimationFrame(animateFrame);
  }

  // 1-second simulation tick (Focus timer + Music progress)
  setInterval(() => {
    if (state.isPlaying && !scrubbing) {
      const track = TRACKS[state.trackIndex];
      if (!track.audio) {
        state.trackElapsed += 1;
        if (state.trackElapsed >= track.duration) {
          state.trackIndex = (state.trackIndex + 1) % TRACKS.length;
          state.trackElapsed = 0;
        }
        renderMusic();
      }
    }

    if (state.focus.phase === 'running') {
      if (state.focus.remaining > 0) {
        state.focus.remaining -= 1;
      } else {
        state.focus.phase = 'idle';
        state.focus.remaining = state.focus.total;
        state.focus.sessionsToday += 1;
        state.focus.minutesToday += Math.round(state.focus.total / 60);
        heroCompanionSim.burst();
      }
      renderFocus();
    }
  }, 1000);

  // 150ms spinner tick for AI Sessions
  setInterval(() => {
    if (state.isOpen && state.activePage === 'claude' && !reducedMotionQuery.matches) {
      spinnerTick += 1;
      renderAISessions();
    }
  }, 150);

  // 15s clock refresh
  setInterval(updateClocks, 15000);

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // =========================================================
  // INITIALIZE
  // =========================================================
  renderWingCompanion();
  updateClocks();
  renderMusic();
  renderUsageTile();
  renderFocus();
  renderTasks();
  renderCalendar();
  renderReminders();
  renderFiles();
  renderAISessions();
  applyStageState();
  requestAnimationFrame(animateFrame);
})();
