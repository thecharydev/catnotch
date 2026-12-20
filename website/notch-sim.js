/**
 * CatNotch Website — Native Simulation & Pure Geometry Module
 * Mirrors CatNotchCore (NotchLayout, NotchSize, NotchHover, Characters)
 * and CatNotch views (GlanceViews, UsageViews, CompanionView, ClaudeViews).
 */
(() => {
  'use strict';

  const LAYOUT = {
    tile: 136,
    gap: 10,
    side: 12,
    topGap: 6,
    bottom: 12,
    ear: 8,
    openEar: 19,
    closedRadius: 14,
    openRadius: 24,
    closedFallback: { width: 240, height: 30 },
    cutoutWidth: 168,
    closedHeight: 32,
    wingMax: 64,
    idleWing: 30,
    closedInset: 8,
    companionWidth: 236,
    companionDayWidth: 330,
    musicWidth: 328,
    usageMessageWidth: 236,
    timeWidth: 160,
    homeMinWidth: 320,
    nextEventLine: 20,
    deskContent: { width: 696, height: 136 }, // 720px shell
    calendarWidth: 580,
    remindersWidth: 392,
    filesWidth: 640,
    screenshotsHeight: 240,
    claudeWidth: 420,
    claudePermission: 96,
    claudeCommandGrow: 82,
    claudeQuestion: 76,
    claudeFinished: 44,
    claudeHeading: 26,
    claudeRow: 40,
    claudeRowsMax: 5
  };

  // Native Characters.swift outlines & colors
  const CHARACTERS = {
    ghost: {
      label: 'Ghost',
      body: '#f4f2fa',
      accent: '#f4f2fa',
      face: { x: 50, y: 48, scale: 0.95 },
      squareEyes: false,
      outline: 'M17 50C17 31.78 31.78 17 50 17C68.22 17 83 31.78 83 50V81.5Q72 93.5 61 81.5Q50 93.5 39 81.5Q28 93.5 17 81.5Z'
    },
    catppuccin: {
      label: 'Catppuccin cat',
      body: '#1e1e2e',
      accent: '#cba6f7',
      face: { x: 50, y: 50, scale: 1 },
      squareEyes: false,
      outline: 'M14 24 Q14 11 20 14 L36 25 Q50 20 63 24 L77 12 Q83 10 83 21 Q88 33 89 52 Q89 67 79 78 Q76 87 77 100 L23 100 Q24 87 21 78 Q11 67 11 52 Q11 38 14 24 Z'
    },
    claude: {
      label: 'Claude Code',
      body: '#d77757',
      accent: '#d77757',
      face: { x: 50, y: 44, scale: 1 },
      squareEyes: true,
      outline: 'M20 25H80V70H20ZM8 42H20V58H8ZM80 42H92V58H80ZM28 70H36V84H28ZM40 70H48V84H40ZM52 70H60V84H52ZM64 70H72V84H64Z'
    },
    cat: {
      label: 'Cat',
      body: '#ff8c42',
      accent: '#ff8c42',
      face: { x: 50, y: 58, scale: 1 },
      squareEyes: false,
      outline: 'M50 20A36 36 0 1 1 50 92A36 36 0 1 1 50 20ZM24.72 44.64A4.5 4.5 0 0 1 17.35 40.67L20.21 16.66A4.5 4.5 0 0 1 26.86 13.26L42.3 21.83A4.5 4.5 0 0 1 43.02 29.21L24.72 44.64ZM82.65 40.67A4.5 4.5 0 0 1 75.28 44.64L56.98 29.21A4.5 4.5 0 0 1 57.7 21.83L73.14 13.26A4.5 4.5 0 0 1 79.79 16.66L82.65 40.67Z'
    },
    blob: {
      label: 'Blob',
      body: '#2fcb7a',
      accent: '#2fcb7a',
      face: { x: 49.5, y: 50, scale: 1 },
      squareEyes: false,
      outline: 'M93.92 50C94.18 51.9 94.24 53.9 93.99 55.79C93.73 57.68 93.18 59.61 92.39 61.36C91.6 63.1 90.48 64.78 89.27 66.27C88.07 67.76 86.58 69.08 85.14 70.29C83.7 71.49 82.1 72.5 80.62 73.5C79.14 74.49 77.64 75.34 76.24 76.24C74.84 77.15 73.51 78 72.2 78.93C70.88 79.86 69.66 80.83 68.36 81.8C67.06 82.76 65.78 83.82 64.39 84.74C63 85.67 61.55 86.63 60.01 87.35C58.47 88.08 56.82 88.73 55.15 89.1C53.48 89.47 51.71 89.64 50 89.57C48.29 89.5 46.55 89.16 44.91 88.68C43.27 88.21 41.67 87.47 40.16 86.72C38.65 85.96 37.24 85.02 35.86 84.13C34.48 83.24 33.19 82.29 31.89 81.37C30.58 80.46 29.32 79.56 28.03 78.63C26.74 77.71 25.44 76.82 24.16 75.84C22.88 74.86 21.57 73.87 20.36 72.74C19.15 71.62 17.95 70.42 16.91 69.1C15.88 67.79 14.92 66.35 14.15 64.85C13.38 63.35 12.76 61.73 12.29 60.1C11.81 58.48 11.52 56.78 11.29 55.1C11.06 53.41 10.98 51.71 10.91 50C10.83 48.29 10.83 46.59 10.83 44.84C10.84 43.1 10.85 41.34 10.93 39.53C11.02 37.72 11.09 35.86 11.34 33.99C11.59 32.12 11.88 30.16 12.43 28.31C12.99 26.46 13.69 24.56 14.66 22.88C15.64 21.21 16.86 19.58 18.27 18.27C19.69 16.96 21.4 15.84 23.17 15.03C24.93 14.22 26.95 13.71 28.89 13.43C30.83 13.15 32.9 13.21 34.82 13.36C36.74 13.5 38.66 13.92 40.43 14.28C42.2 14.65 43.87 15.16 45.46 15.54C47.06 15.93 48.52 16.31 50 16.58C51.48 16.85 52.87 17.02 54.32 17.17C55.77 17.32 57.22 17.36 58.71 17.49C60.2 17.62 61.74 17.7 63.28 17.95C64.81 18.19 66.39 18.5 67.91 18.98C69.43 19.46 70.95 20.08 72.38 20.83C73.81 21.58 75.19 22.5 76.5 23.5C77.81 24.5 79.03 25.63 80.22 26.81C81.41 27.99 82.54 29.25 83.65 30.57C84.76 31.89 85.85 33.26 86.89 34.72C87.93 36.18 88.98 37.69 89.9 39.31C90.82 40.92 91.73 42.64 92.4 44.42C93.07 46.2 93.66 48.1 93.92 50Z'
    }
  };

  function hexToRgb(hex) {
    const clean = hex.replace('#', '');
    const n = parseInt(clean, 16);
    return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255 };
  }

  function autoInk(bodyHex) {
    if (bodyHex === '#1e1e2e') return '#cba6f7'; // Catppuccin cat Mauve face
    const { r, g, b } = hexToRgb(bodyHex);
    const lin = (c) => {
      const s = c / 255;
      return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    };
    const lum = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
    return lum < 0.13 ? '#f7f5f2' : '#1e1a33';
  }

  // Companion Simulation (blink, pointer look, hop/cheer)
  class CompanionSim {
    constructor() {
      this.px = 0;
      this.py = 0;
      this.strength = 0;
      this.blinkTimer = 2.4;
      this.blinkProgress = 0; // 0 = open, >0 = blinking
      this.hopTimer = 0;
      this.burstUntil = 0;
      this.lastTime = performance.now();
    }

    poke() {
      this.hopTimer = 0.55;
      this.blinkProgress = 0.14;
    }

    burst() {
      this.burstUntil = performance.now() + 1800;
      this.hopTimer = 0.45;
    }

    setPointer(dx, dy, strength) {
      this.px += (dx - this.px) * 0.22;
      this.py += (dy - this.py) * 0.22;
      this.strength += (strength - this.strength) * 0.22;
    }

    step(now, reducedMotion) {
      const dt = Math.min(0.1, (now - this.lastTime) / 1000);
      this.lastTime = now;
      if (reducedMotion) {
        return { lookX: 0, lookY: 0, blink: 0, hopY: 0, scaleY: 1, tilt: 0, excited: false };
      }

      this.blinkTimer -= dt;
      if (this.blinkTimer <= 0) {
        this.blinkProgress = 0.18;
        this.blinkTimer = 2.6 + Math.random() * 3.2;
      }
      if (this.blinkProgress > 0) {
        this.blinkProgress = Math.max(0, this.blinkProgress - dt);
      }

      if (this.hopTimer > 0) {
        this.hopTimer = Math.max(0, this.hopTimer - dt);
      }

      const excited = now < this.burstUntil;
      const idleBob = Math.sin(now / 650) * 1.4;
      const hopPhase = this.hopTimer > 0 ? Math.sin((this.hopTimer / 0.55) * Math.PI) : 0;
      const burstBob = excited ? Math.abs(Math.sin(now / 140)) * 5 : 0;
      const hopY = -hopPhase * 10 - burstBob + idleBob;
      const tilt = (this.px * this.strength * 5) + (excited ? Math.sin(now / 110) * 4 : 0);
      const blink = this.blinkProgress > 0 ? Math.sin((this.blinkProgress / 0.18) * Math.PI) : 0;

      return {
        lookX: this.px * this.strength * 3.6,
        lookY: this.py * this.strength * 2.6,
        blink,
        hopY,
        scaleY: 1 + hopPhase * 0.06,
        tilt,
        excited
      };
    }
  }

  function drawCompanionSVG(container, charKey, pose) {
    const ch = CHARACTERS[charKey] || CHARACTERS.ghost;
    const ink = autoInk(ch.body);
    const eyeH = Math.max(1.2, (ch.squareEyes ? 11 : 10) * (1 - pose.blink * 0.88));
    const eyeY = ch.face.y - 3 + pose.lookY;
    const leftEyeX = ch.face.x - 10 + pose.lookX;
    const rightEyeX = ch.face.x + 10 + pose.lookX;
    const mouthY = ch.face.y + 8 + pose.lookY * 0.5;
    const mouthX = ch.face.x + pose.lookX * 0.5;

    const eyesMarkup = ch.squareEyes
      ? `<rect x="${(leftEyeX - 3.2).toFixed(1)}" y="${(eyeY - eyeH / 2).toFixed(1)}" width="6.4" height="${eyeH.toFixed(1)}" rx="1" fill="${ink}" />
         <rect x="${(rightEyeX - 3.2).toFixed(1)}" y="${(eyeY - eyeH / 2).toFixed(1)}" width="6.4" height="${eyeH.toFixed(1)}" rx="1" fill="${ink}" />`
      : `<ellipse cx="${leftEyeX.toFixed(1)}" cy="${eyeY.toFixed(1)}" rx="3.4" ry="${(eyeH / 2).toFixed(1)}" fill="${ink}" />
         <ellipse cx="${rightEyeX.toFixed(1)}" cy="${eyeY.toFixed(1)}" rx="3.4" ry="${(eyeH / 2).toFixed(1)}" fill="${ink}" />`;

    const mouthMarkup = pose.excited
      ? `<path d="M${(mouthX - 4).toFixed(1)} ${mouthY.toFixed(1)} Q${mouthX.toFixed(1)} ${(mouthY + 5).toFixed(1)} ${(mouthX + 4).toFixed(1)} ${mouthY.toFixed(1)}" fill="none" stroke="${ink}" stroke-width="2.2" stroke-linecap="round" />`
      : charKey === 'catppuccin'
        ? `<polygon points="${mouthX},${mouthY + 1} ${mouthX - 4},${mouthY - 2.5} ${mouthX - 4},${mouthY + 4.5}" fill="#f5c2e7" />
           <polygon points="${mouthX},${mouthY + 1} ${mouthX + 4},${mouthY - 2.5} ${mouthX + 4},${mouthY + 4.5}" fill="#f5c2e7" />`
        : `<path d="M${(mouthX - 3.5).toFixed(1)} ${mouthY.toFixed(1)} Q${mouthX.toFixed(1)} ${(mouthY + 2.8).toFixed(1)} ${(mouthX + 3.5).toFixed(1)} ${mouthY.toFixed(1)}" fill="none" stroke="${ink}" stroke-width="2" stroke-linecap="round" />`;

    const strokeAttr = charKey === 'catppuccin' ? 'stroke="#45475a" stroke-width="2.5"' : '';
    container.innerHTML = `
      <g transform="translate(0, ${pose.hopY.toFixed(2)}) rotate(${pose.tilt.toFixed(2)} 50 55) scale(1, ${pose.scaleY.toFixed(3)})">
        <path d="${ch.outline}" fill="${ch.body}" ${strokeAttr} />
        ${eyesMarkup}
        ${mouthMarkup}
      </g>
    `;
  }

  // 3D Dotted Globe Lattice (UsageViews.swift)
  const GLOBE_DOTS = (() => {
    const dots = [];
    for (let ring = 0; ring < 9; ring++) {
      const lat = ((ring + 0.5) / 9) * Math.PI - Math.PI / 2;
      const count = Math.max(4, Math.round(24 * Math.cos(lat)));
      for (let i = 0; i < count; i++) {
        dots.push({ lat, lon: (i / count) * 2 * Math.PI });
      }
    }
    return dots;
  })();

  function drawOrb(canvas, fraction, tintHex, timeSec) {
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth || 60;
    const h = canvas.clientHeight || 60;
    if (canvas.width !== w * dpr || canvas.height !== h * dpr) {
      canvas.width = w * dpr;
      canvas.height = h * dpr;
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const { r, g, b } = hexToRgb(tintHex);
    const yaw = timeSec * 0.55;
    const tilt = 0.35;
    const cx = w / 2;
    const cy = h / 2;
    const scale = w * 0.44;
    const unit = w / 64;

    const projected = GLOBE_DOTS.map((dot) => {
      const x = Math.cos(dot.lat) * Math.cos(dot.lon);
      const wy = Math.sin(dot.lat);
      const z = Math.cos(dot.lat) * Math.sin(dot.lon);
      const x1 = x * Math.cos(yaw) + z * Math.sin(yaw);
      const z1 = -x * Math.sin(yaw) + z * Math.cos(yaw);
      const px = cx + x1 * scale;
      const py = cy - (wy * Math.cos(tilt) - z1 * Math.sin(tilt)) * scale;
      const pz = wy * Math.sin(tilt) + z1 * Math.cos(tilt);
      const near = (pz + 1) / 2;
      const level = -1 + 2 * fraction + Math.sin(dot.lon * 3 + timeSec * 2.2) * 0.05;
      const above = wy > level;
      const rad = above
        ? Math.max(0.25 * unit, (0.25 + 0.4 * near) * unit)
        : Math.max(0.25 * unit, (0.4 + 0.75 * near) * unit);
      const shade = above ? 0.7 - 0.3 * near : 0.5 - 0.48 * near;
      const alpha = above ? 0.22 : 1;
      return { px, py, pz, rad, shade, alpha };
    });

    projected.sort((a, bDot) => a.pz - bDot.pz);
    for (const d of projected) {
      const k = 1 - Math.min(1, Math.max(0, d.shade));
      ctx.fillStyle = `rgba(${Math.round(r * k)}, ${Math.round(g * k)}, ${Math.round(b * k)}, ${d.alpha})`;
      ctx.beginPath();
      ctx.arc(d.px, d.py, d.rad, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  // Day-Wave SVG (GlanceViews.swift ClockMode)
  function renderDayWave(svgEl, now, accentHex) {
    if (!svgEl) return;
    const w = 180;
    const horizon = 24;
    const amp = 15;
    const mins = now.getHours() * 60 + now.getMinutes();
    const tNow = mins / 1440;
    const up = mins >= 360 && mins < 1080;
    const yAt = (t) => horizon + amp * Math.cos(2 * Math.PI * t);

    let fullPath = '';
    let elapsedPath = '';
    let dayFill = `M ${(w * 0.25).toFixed(1)} ${horizon}`;
    const steps = 60;
    for (let i = 0; i <= steps; i++) {
      const t = i / steps;
      const x = (w * t).toFixed(1);
      const y = yAt(t).toFixed(1);
      fullPath += (i === 0 ? `M ${x} ${y}` : ` L ${x} ${y}`);
      if (t <= tNow) {
        elapsedPath += (i === 0 ? `M ${x} ${y}` : ` L ${x} ${y}`);
      }
    }
    for (let i = 15; i <= 45; i++) {
      const t = i / steps;
      dayFill += ` L ${(w * t).toFixed(1)} ${yAt(t).toFixed(1)}`;
    }
    dayFill += ` L ${(w * 0.75).toFixed(1)} ${horizon} Z`;

    const hx = (w * tNow).toFixed(1);
    const hy = yAt(tNow).toFixed(1);
    const marker = up
      ? `<circle cx="${hx}" cy="${hy}" r="4.5" fill="${accentHex}" />`
      : `<circle cx="${hx}" cy="${hy}" r="4.2" fill="rgba(255,255,255,0.9)" /><circle cx="${Number(hx) + 2}" cy="${Number(hy) - 1.5}" r="4.2" fill="#0d0f14" />`;

    svgEl.innerHTML = `
      <defs>
        <linearGradient id="dayGrad" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="${accentHex}" stop-opacity="0.24" />
          <stop offset="100%" stop-color="${accentHex}" stop-opacity="0" />
        </linearGradient>
      </defs>
      <path d="${dayFill}" fill="url(#dayGrad)" />
      <line x1="0" y1="${horizon}" x2="${w}" y2="${horizon}" stroke="rgba(255,255,255,0.22)" stroke-width="1" />
      <path d="${fullPath}" fill="none" stroke="rgba(255,255,255,0.14)" stroke-width="2" stroke-linecap="round" />
      <path d="${elapsedPath}" fill="none" stroke="${accentHex}" stroke-opacity="0.85" stroke-width="2" stroke-linecap="round" />
      <circle cx="${(w * 0.25).toFixed(1)}" cy="${horizon}" r="1.6" fill="rgba(255,255,255,0.45)" />
      <text x="${(w * 0.25 - 4).toFixed(1)}" y="${horizon - 4}" text-anchor="end" fill="rgba(255,255,255,0.4)" font-size="8" font-weight="500">6 AM</text>
      <circle cx="${(w * 0.75).toFixed(1)}" cy="${horizon}" r="1.6" fill="rgba(255,255,255,0.45)" />
      <text x="${(w * 0.75 + 4).toFixed(1)}" y="${horizon - 4}" text-anchor="start" fill="rgba(255,255,255,0.4)" font-size="8" font-weight="500">6 PM</text>
      ${marker}
    `;
  }

  // Simulated Data
  const TRACKS = [
    {
      title: 'My Name Is Billa',
      artist: 'Mani Sharma',
      duration: 30,
      elapsed: 0,
      tint: '#cba6f7',
      artwork: 'assets/art-billa.jpg',
      audio: 'assets/audio-billa.mp3',
      gradient: 'linear-gradient(135deg, #cba6f7 0%, #f5c2e7 45%, #313244 100%)'
    },
    {
      title: 'Midnight City',
      artist: 'M83',
      duration: 30,
      elapsed: 0,
      tint: '#89b4fa',
      artwork: 'assets/art-midnight-city.jpg',
      audio: 'assets/audio-midnight-city.mp3',
      gradient: 'linear-gradient(135deg, #89b4fa 0%, #74c7ec 50%, #1e1e2e 100%)'
    },
    {
      title: 'Cornfield Chase',
      artist: 'Hans Zimmer',
      duration: 30,
      elapsed: 0,
      tint: '#a6e3a1',
      artwork: 'assets/art-cornfield-chase.jpg',
      audio: 'assets/audio-cornfield-chase.mp3',
      gradient: 'linear-gradient(135deg, #a6e3a1 0%, #94e2d5 50%, #181825 100%)'
    }
  ];

  const USAGE_PROVIDERS = [
    {
      id: 'claude',
      name: 'Claude',
      limits: [
        { label: 'SESSION', short: '5h', used: 25, resetsIn: '2h 14m' },
        { label: 'WEEK', short: '7d', used: 51, resetsIn: '3d 11h' }
      ]
    },
    {
      id: 'codex',
      name: 'Codex',
      limits: [
        { label: 'SESSION', short: '5h', used: 12, resetsIn: '4h 05m' }
      ]
    },
    {
      id: 'antigravity',
      name: 'Antigravity',
      limits: [
        { label: 'SESSION', short: 'Quota', used: 38, resetsIn: '1h 48m' }
      ]
    }
  ];

  function buildInitialEvents() {
    const now = new Date();
    const y = now.getFullYear();
    const m = now.getMonth();
    const d = now.getDate();
    return [
      { id: 'ev-1', title: 'Design Standup', dayOffset: 0, startHour: 11, startMin: 0, endHour: 11, endMin: 30, color: '#cba6f7', join: true },
      { id: 'ev-2', title: 'Release Check-in', dayOffset: 0, startHour: 15, startMin: 0, endHour: 15, endMin: 45, color: '#a6e3a1', join: false },
      { id: 'ev-3', title: 'CatNotch Beta Triage', dayOffset: 1, startHour: 10, startMin: 0, endHour: 10, endMin: 45, color: '#fab387', join: true },
      { id: 'ev-4', title: 'Accessibility Audit', dayOffset: 3, startHour: 14, startMin: 0, endHour: 15, endMin: 0, color: '#89b4fa', join: true },
      { id: 'ev-5', title: 'SwiftUI Motion Review', dayOffset: -2, startHour: 16, startMin: 0, endHour: 16, endMin: 30, color: '#f5c2e7', join: false }
    ].map((ev) => {
      const start = new Date(y, m, d + ev.dayOffset, ev.startHour, ev.startMin);
      const end = new Date(y, m, d + ev.dayOffset, ev.endHour, ev.endMin);
      return { ...ev, start, end };
    });
  }

  const REMINDERS = [
    { group: 'Overdue', overdue: true, items: [{ id: 'r1', title: 'Verify 2.0.8 cask checksum', when: 'Yesterday', color: '#f38ba8' }] },
    { group: 'Today', overdue: false, items: [{ id: 'r2', title: 'Drink water', when: '4:00 PM', color: '#cba6f7' }, { id: 'r3', title: 'Stretch break', when: '5:30 PM', color: '#a6e3a1' }] },
    { group: 'Later', overdue: false, items: [{ id: 'r4', title: 'Update changelog notes', when: 'Tomorrow, 10:00 AM', color: '#89b4fa' }] }
  ];

  const INITIAL_SHELF = [
    { id: 'f1', name: 'mockup.png', gradient: 'linear-gradient(135deg,#3b82f6,#a855f7)', ext: 'PNG' },
    { id: 'f2', name: 'poster.png', gradient: 'linear-gradient(135deg,#facc15,#f97316)', ext: 'PNG' },
    { id: 'f3', name: 'icon.png', gradient: 'linear-gradient(135deg,#22c55e,#14b8a6)', ext: 'PNG' },
    { id: 'f4', name: 'notes.md', gradient: 'linear-gradient(135deg,#cba6f7,#89b4fa)', ext: 'MD' }
  ];

  const INITIAL_SCREENSHOTS = [
    { id: 's1', name: 'Screenshot 14.22', gradient: 'linear-gradient(135deg,#1e1e2e,#cba6f7)', ext: 'SHOT' },
    { id: 's2', name: 'Screenshot 14.18', gradient: 'linear-gradient(135deg,#181825,#89b4fa)', ext: 'SHOT' },
    { id: 's3', name: 'Screenshot 13.50', gradient: 'linear-gradient(135deg,#313244,#a6e3a1)', ext: 'SHOT' },
    { id: 's4', name: 'Screenshot 12.09', gradient: 'linear-gradient(135deg,#1e1e2e,#fab387)', ext: 'SHOT' },
    { id: 's5', name: 'Screenshot 11.40', gradient: 'linear-gradient(135deg,#181825,#f5c2e7)', ext: 'SHOT' },
    { id: 's6', name: 'Screenshot 10.15', gradient: 'linear-gradient(135deg,#313244,#74c7ec)', ext: 'SHOT' }
  ];

  const AI_SESSIONS = [
    { id: 'ai-1', title: 'Add hover intent tests', project: 'catnotch', activity: 'Running xcodebuild test', source: 'CLI', state: 'working' },
    { id: 'ai-2', title: 'Refactor NotchHover', project: 'catnotch', activity: 'Waiting for approval', source: 'VS Code', state: 'waiting' },
    { id: 'ai-3', title: 'Audit responsive layout', project: 'website', activity: 'Compacting context', source: 'Antigravity', state: 'compacting' },
    { id: 'ai-4', title: 'Check release workflow', project: 'catnotch', activity: 'You: verify cask sha256', source: 'Codex', state: 'done' },
    { id: 'ai-5', title: 'Update privacy notes', project: 'docs', activity: 'You: keep it concise', source: 'CLI', state: 'idle' }
  ];

  const PERMISSION_SCENARIOS = {
    'claude-permission': {
      id: 'req-perm-1',
      kind: 'permission',
      app: 'claude',
      badge: 'CLI',
      tool: 'Bash',
      project: 'catnotch',
      always: true,
      command: 'xcodebuild test -project macos/CatNotch.xcodeproj -scheme CatNotch -destination \'platform=macOS\'\n# Runs Swift Testing suite in CatNotchCoreTests\n# Safe read-only verification on local workspace'
    },
    'claude-question': {
      id: 'req-q-1',
      kind: 'question',
      app: 'claude',
      badge: 'VS Code',
      project: 'catnotch',
      question: 'Which appearance mode should be the default for new installs?',
      options: [
        { label: 'Black', description: 'Solid black matching the hardware notch' },
        { label: 'Glass', description: 'Smoked behind-window blur with Mocha tint' },
        { label: 'Transparent', description: 'Flat Catppuccin Mocha base at 70% opacity' }
      ]
    },
    'codex-notice': {
      id: 'req-codex-1',
      kind: 'codex-question',
      app: 'codex',
      badge: 'Codex',
      project: 'catnotch',
      question: 'Apply migration to CatNotchStore v2 schema?',
      options: [{ label: 'Yes, migrate' }, { label: 'Keep v1' }]
    },
    'antigravity-permission': {
      id: 'req-ag-1',
      kind: 'permission',
      app: 'antigravity',
      badge: 'Antigravity',
      tool: 'Run Command',
      project: 'website',
      always: false,
      command: 'git diff --stat website/\n# Inspect pending website changes before staging'
    }
  };

  // Native NotchHover & LeaveIntent Math
  const HOVER_CONST = {
    leaveReach: 16,
    leaveReachBelow: 48,
    leaveReachSide: 8,
    stillMs: 700,
    settleMs: 900
  };

  function distanceToRects(px, py, rects) {
    const belowScale = HOVER_CONST.leaveReach / HOVER_CONST.leaveReachBelow;
    const sideScale = HOVER_CONST.leaveReach / HOVER_CONST.leaveReachSide;
    let min = Infinity;
    for (const r of rects) {
      const dx = Math.max(r.left - px, 0, px - r.right) * sideScale;
      const dy = Math.max(0, r.top - py, (py - r.bottom) * belowScale);
      const d = Math.hypot(dx, dy);
      if (d < min) min = d;
    }
    return min;
  }

  window.CatNotchSim = {
    LAYOUT,
    CHARACTERS,
    TRACKS,
    USAGE_PROVIDERS,
    REMINDERS,
    INITIAL_SHELF,
    INITIAL_SCREENSHOTS,
    AI_SESSIONS,
    PERMISSION_SCENARIOS,
    HOVER_CONST,
    CompanionSim,
    buildInitialEvents,
    drawCompanionSVG,
    drawOrb,
    renderDayWave,
    distanceToRects
  };
})();
