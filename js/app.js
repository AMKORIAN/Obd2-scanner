import { BleTransport, ELM327, decodeDTC, errText } from './elm.js';
import { SimTransport } from './sim.js';
import { PIDS, SIGNALS, STATIC_PIDS, SPECIAL_PIDS, FAST_PIDS, decodePid, parseMonitors } from './pids.js';
import { describeDTC, SEVERITY_LABEL } from './dtc.js';
import { DriveAnalyzer, HealthAnalyzer, EVENT_TYPES, fuelLph, fmtDur } from './analysis.js';
import * as db from './db.js';
import { samplesCSV, toCSV, buildReport, makeZip, saveFile, fileStamp } from './export.js';

export const APP_VERSION = '1.4 (Bluefy fix)';
// ---------------------------------------------------------------- utilities
const $ = s => document.querySelector(s);
const $$ = s => [...document.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const num = (v, dp = 0) => Number.isFinite(v) ? v.toLocaleString(undefined, { minimumFractionDigits: dp, maximumFractionDigits: dp }) : '–';
const store = {
  get(k, d) { try { const v = localStorage.getItem('pulse.' + k); return v ? JSON.parse(v) : d; } catch { return d; } },
  set(k, v) { try { localStorage.setItem('pulse.' + k, JSON.stringify(v)); } catch { } },
};
const scoreColor = s => s >= 85 ? 'var(--ok)' : s >= 68 ? '#a5d63f' : s >= 55 ? 'var(--warn)' : 'var(--crit)';

let toastTimer;
function toast(msg, ms = 2600) {
  const t = $('#toast'); t.textContent = msg; t.classList.add('show');
  clearTimeout(toastTimer); toastTimer = setTimeout(() => t.classList.remove('show'), ms);
}
function modal(html, buttons) {
  return new Promise(res => {
    const m = $('#modal'), sh = $('#modalSheet');
    sh.innerHTML = html + '<div class="row" style="margin-top:6px">' + buttons.map((b, i) =>
      `<button class="btn ${b.cls || ''}" data-i="${i}" style="flex:1">${esc(b.label)}</button>`).join('') + '</div>';
    m.classList.add('show');
    sh.querySelectorAll('button[data-i]').forEach(b => b.addEventListener('click', () => {
      m.classList.remove('show'); res(buttons[+b.dataset.i].value);
    }));
  });
}
let lastSpeak = 0;
function speak(text, force) {
  if (!settings.voice || !('speechSynthesis' in window)) return;
  const now = Date.now();
  if (!force && now - lastSpeak < 7000) return;
  lastSpeak = now;
  try { const u = new SpeechSynthesisUtterance(text); u.rate = 1.03; speechSynthesis.speak(u); } catch { }
}

// ---------------------------------------------------------------- state
const settings = Object.assign({ speedLimit: 110, voice: false, wake: true, carName: '2006 Toyota Kluger 3.3 V6' }, store.get('settings', {}));
const S = {
  elm: null, transport: null, connected: false, demo: false,
  supported: new Set(), dead: new Set(), fails: {},
  values: {}, vt: {}, hist: {}, static: {},
  vin: null, cal: null, voltage: null,
  dtc: { stored: [], pending: [], permanent: [] }, scanned: false, monitors: null, freeze: null,
  logging: false, logRows: [], view: 'dash', chartSel: store.get('chartSel', ['rpm', 'speed']),
  term: [], cat: 'All', filter: '',
};
const drive = new DriveAnalyzer(settings);
const health = new HealthAnalyzer();
let wakeLock = null;

// ---------------------------------------------------------------- navigation
function show(view) {
  S.view = view;
  $$('.view').forEach(v => v.classList.toggle('active', v.id === 'view-' + view));
  $$('nav.tabs button').forEach(b => b.classList.toggle('active', b.dataset.tab === (view === 'trip' ? 'drive' : view)));
  window.scrollTo({ top: 0 });
  renderAll(true);
}
$$('nav.tabs button').forEach(b => b.addEventListener('click', () => show(b.dataset.tab)));
$$('[data-goto]').forEach(b => b.addEventListener('click', () => show(b.dataset.goto)));

function setStatus(kind, text) {
  const p = $('#statusPill');
  p.className = 'pill ' + kind;
  $('#statusText').textContent = text;
  $('#btnConnect').textContent = S.connected ? 'Disconnect' : 'Connect';
  $('#btnConnect').className = 'btn sm ' + (S.connected ? 'ghost' : 'primary');
}
const setStep = t => { $('#connStep').textContent = t; };

// ---------------------------------------------------------------- terminal log
function termLog(cmd, resp) {
  S.term.push({ cmd, resp, t: Date.now() });
  if (S.term.length > 300) S.term.splice(0, S.term.length - 300);
  if (S.view === 'more') renderTerm();
}
function renderTerm() {
  const el = $('#term');
  el.innerHTML = S.term.slice(-120).map(l => `<span class="tx">&gt; ${esc(l.cmd)}</span>\n<span class="rx">${esc(l.resp)}</span>`).join('\n');
  el.scrollTop = el.scrollHeight;
}

// ---------------------------------------------------------------- connect
async function connect(demo) {
  if (S.connected) return disconnect();
  if (!demo && !BleTransport.available()) {
    await modal(`<h2>Bluetooth isn't available here</h2><p>This browser can't talk to Bluetooth devices.</p>
      <ul><li><b>iPhone / iPad:</b> install the free <b>Bluefy</b> browser from the App Store and open this page in it.</li>
      <li><b>Android, Windows, Mac, Linux:</b> use Chrome or Edge.</li></ul><p>You can still explore everything with the demo car.</p>`,
      [{ label: 'Close', value: 0 }, { label: 'Try demo car', cls: 'primary', value: 1 }]).then(v => v && connect(true));
    return;
  }
  const t = demo ? new SimTransport() : new BleTransport();
  setStatus('busy', 'Connecting…');
  $('#btnConnect2').disabled = $('#btnDemo').disabled = true;
  try {
    setStep(demo ? 'Starting demo car' : 'Choose your OBD adapter');
    await t.connect();
    const elm = new ELM327(t, termLog);
    t.onDisconnect = () => onLost(elm);
    await elm.init(setStep);
    Object.assign(S, { elm, transport: t, demo, connected: true, dead: new Set(), fails: {}, values: {}, vt: {}, hist: {}, static: {}, timeouts: 0,
      dtc: { stored: [], pending: [], permanent: [] }, scanned: false, monitors: null, freeze: null, vin: null, cal: null });
    feed.length = 0; alertState.last = '';
    setStep('Reading which sensors your car supports');
    S.supported = await elm.getSupported();
    for (const p of STATIC_PIDS) if (S.supported.has(p)) {
      const d = await elm.queryPid(p).catch(() => null);
      const v = d && decodePid(p, d);
      if (v) Object.assign(S.static, v);
    }
    setStep('Reading vehicle info');
    S.vin = await elm.readInfo(2).catch(() => null);
    S.cal = await elm.readInfo(4).catch(() => null);
    S.voltage = await elm.readVoltage();
    if (S.voltage && !S.supported.has(0x42)) setValue('volts', S.voltage, Date.now());
    setStep('');
    health.reset();
    startTrip();
    setStatus(demo ? 'demo on' : 'on', demo ? 'Demo' : 'Live');
    $('#welcome').hidden = true; $('#dashLive').hidden = false;
    buildLiveList();
    requestWake();
    toast(`Connected to ${t.name} · ${S.supported.size} PIDs`);
    if (t.layout) termLog('CONNECT', `${t.name} via ${t.layout}`);
    pollLoop(elm);
    scanCodes(true);
  } catch (e) {
    try { await t.disconnect(); } catch { }
    S.connected = false;
    setStatus('', 'Offline'); setStep('');
    console.error('connect failed', e);
    termLog('CONNECT', 'FAILED: ' + errText(e) + (t.layout ? ' [' + t.layout + ']' : ''));
    if (e && (e.name === 'NotFoundError' || /cancel/i.test(e.message || ''))) toast('No adapter selected');
    else await modal(`<h2>Couldn't connect</h2><p>${esc(errText(e))}</p><p class="small">App version ${APP_VERSION}</p><ul>
      <li>Make sure the ignition is ON.</li><li>Unplug the adapter for 5 s and plug it back in.</li>
      <li>Close every other tab or app that uses the adapter (other OBD apps, the old Kluger reader page in Bluefy). It accepts only one connection at a time.</li>
      <li>On iPhone, if the adapter shows under Settings → Bluetooth → My Devices, tap ⓘ → Forget This Device, then connect only from this page.</li>
      <li>If the app is open on another phone or computer, close that tab or turn off its Bluetooth. A computer that's still connected blocks the phone.</li>
      <li>Fully close Bluefy (swipe it away) and open it again.</li></ul>`, [{ label: 'OK', cls: 'primary' }]);
  } finally {
    $('#btnConnect2').disabled = $('#btnDemo').disabled = false;
  }
}

async function disconnect() {
  const t = S.transport;
  S.connected = false;
  endTrip(true);
  try { await t?.disconnect(); } catch { }
  afterDisconnect();
}
function onLost(elm) {
  if (S.elm !== elm || !S.connected) return;
  S.connected = false;
  endTrip(true);
  afterDisconnect();
  speak('Adapter disconnected', true);
  toast('Adapter disconnected');
}
function afterDisconnect() {
  S.elm = null;
  setStatus('', 'Offline');
  releaseWake();
  renderAll(true);
}
$('#btnConnect').addEventListener('click', () => connect(false));
$('#btnConnect2').addEventListener('click', () => connect(false));
$('#btnDemo').addEventListener('click', () => connect(true));

// ---------------------------------------------------------------- polling
const MED_PIDS = [0x05, 0x06, 0x07, 0x08, 0x09, 0x0F, 0x42, 0x03, 0x15, 0x19, 0x0E, 0x49, 0x5E, 0x44];
async function pollPid(elm, p) {
  let d;
  try { d = await elm.queryPid(p); }
  catch (e) { S.timeouts = (S.timeouts || 0) + 1; if (S.timeouts > 6) throw e; return; }
  S.timeouts = 0;
  if (!d) { S.fails[p] = (S.fails[p] || 0) + 1; if (S.fails[p] > 4) S.dead.add(p); return; }
  S.fails[p] = 0;
  const v = decodePid(p, d);
  if (v) { const now = Date.now(); for (const k in v) setValue(k, v[k], now); }
}
function setValue(k, v, now) {
  S.values[k] = v; S.vt[k] = now;
  if (typeof v === 'number') {
    const h = S.hist[k] || (S.hist[k] = []);
    h.push([now, v]);
    if (h.length > 900) h.splice(0, h.length - 900);
  }
}

async function pollLoop(elm) {
  const ok = p => S.supported.has(p) && !S.dead.has(p);
  // MAP is only needed every cycle when there is no MAF sensor
  const fast = FAST_PIDS.filter(p => S.supported.has(p) && !(p === 0x0B && S.supported.has(0x10)));
  const med = MED_PIDS.filter(p => S.supported.has(p) && !fast.includes(p));
  const slow = [...S.supported].filter(p => PIDS[p] && !SPECIAL_PIDS.has(p) && !STATIC_PIDS.has(p) && !fast.includes(p) && !med.includes(p));
  let cycle = 0, mi = 0, si = 0, lastRender = 0;
  try {
    while (S.connected && S.elm === elm) {
      for (const p of fast) if (ok(p)) await pollPid(elm, p);
      for (let i = 0; i < 2 && med.length; i++) { const p = med[mi++ % med.length]; if (ok(p)) await pollPid(elm, p); }
      const nSlow = (S.view === 'live' || S.logging) ? 3 : 1;
      for (let i = 0; i < nSlow && slow.length; i++) { const p = slow[si++ % slow.length]; if (ok(p)) await pollPid(elm, p); }
      if (cycle % 30 === 0 && S.supported.has(0x01)) {
        const d = await elm.queryPid(0x01).catch(() => null);
        if (d) S.monitors = parseMonitors(d);
      }
      if (!S.supported.has(0x42) && cycle % 15 === 0) {
        const v = await elm.readVoltage();
        if (v) setValue('volts', v, Date.now());
      }
      const now = Date.now();
      const snap = { ...S.values };
      const lph = fuelLph(snap);
      if (Number.isFinite(lph)) {
        setValue('fuelLph', lph, now);
        if (snap.speed > 3) setValue('economy', lph / snap.speed * 100, now);
      }
      health.ingest(snap, now);
      for (const e of drive.ingest(snap, now)) onDriveEvent(e);
      recordSample(now);
      checkAlerts(snap);
      if (S.logging) S.logRows.push({ t: now, ...Object.fromEntries(Object.entries(S.values).filter(([, v]) => typeof v === 'number')) });
      if (now - lastRender > 250) { lastRender = now; renderAll(); }
      cycle++;
      if (S.demo) await sleep(60);
    }
  } catch (e) {
    console.warn('poll loop stopped', e);
    if (S.elm === elm && S.connected) {
      S.connected = false; endTrip(true); afterDisconnect();
      toast('Lost contact with the adapter');
    }
  }
}

// ---------------------------------------------------------------- alerts & coach
const alertState = {};
function checkAlerts(v) {
  const bar = $('#alertBar');
  let msg = '', cls = '';
  if (v.coolant >= 110) { msg = `🔥 Engine overheating (${num(v.coolant)} °C). Pull over safely and switch off.`; }
  else if (v.coolant >= 105) { msg = `🌡️ Engine running hot (${num(v.coolant)} °C). Watch the temperature.`; cls = 'warn'; }
  else if (v.rpm > 500 && v.volts && v.volts < 12.8) { msg = `🔋 Charging voltage low (${num(v.volts, 1)} V). Possible alternator fault.`; cls = 'warn'; }
  bar.className = msg ? 'show ' + cls : '';
  bar.textContent = msg;
  if (msg && alertState.last !== msg.slice(0, 6)) { speak(msg.replace(/[^\w .,°()]/g, '').replace('°', ' degrees'), true); }
  alertState.last = msg ? msg.slice(0, 6) : '';
}
const SPOKEN = {
  harshAccel: 'Easy on the accelerator.', harshBrake: 'Harsh braking.', overRev: 'High revs.',
  coldRev: 'Engine is still cold. Keep the revs down.', coldLoad: 'Go easy until the engine warms up.',
  speeding: 'You are over your speed limit.', longIdle: 'Long idle. Consider switching off.',
  fullThrottle: 'Full throttle.', lugging: 'The engine is labouring.', jerky: '',
};
const feed = [];
function onDriveEvent(e) {
  if (e.type === 'zeroTo100') {
    feed.unshift({ t: e.t, txt: `⏱️ 0–100 km/h in ${e.value.toFixed(1)} s` });
    const best = store.get('best0100', null);
    if (!best || e.value < best) { store.set('best0100', e.value); toast(`New personal best 0–100: ${e.value.toFixed(1)} s`); }
    speak(`Zero to one hundred in ${e.value.toFixed(1)} seconds`);
  } else {
    const def = EVENT_TYPES[e.type];
    feed.unshift({ t: e.t, txt: `${def.icon} ${def.label}${e.value ? ' · ' + (e.type.startsWith('harsh') ? Math.abs(e.value).toFixed(1) + ' m/s²' : num(e.value)) : ''}` });
    if (SPOKEN[e.type]) speak(SPOKEN[e.type]);
  }
  if (feed.length > 60) feed.length = 60;
}

// ---------------------------------------------------------------- wake lock
async function requestWake() {
  if (!settings.wake || !('wakeLock' in navigator)) return;
  try { wakeLock = await navigator.wakeLock.request('screen'); } catch { }
}
function releaseWake() { try { wakeLock?.release(); } catch { } wakeLock = null; }
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible' && S.connected) requestWake(); });

// ---------------------------------------------------------------- SVG helpers
const ARC = 2 * Math.PI * 48 * 0.75, CIRC = 2 * Math.PI * 48;
const GAUGES = {
  rpm: { label: 'Engine RPM', unit: 'rpm', min: 0, max: 7000, warn: 4500, crit: 5800, dp: 0 },
  speed: { label: 'Speed', unit: 'km/h', min: 0, max: 200, dp: 0 },
  coolant: { label: 'Coolant', unit: '°C', min: 40, max: 130, warn: 105, crit: 110, low: 70, dp: 0 },
  load: { label: 'Engine load', unit: '%', min: 0, max: 100, warn: 85, dp: 0 },
};
function initGauges() {
  $$('.gauge').forEach(el => {
    const g = GAUGES[el.dataset.g];
    el.innerHTML = `<svg viewBox="0 0 120 108"><defs><linearGradient id="gg-${el.dataset.g}" x1="0" x2="1"><stop offset="0" stop-color="#3fb6ff"/><stop offset="1" stop-color="#7c5cff"/></linearGradient></defs>
      <circle class="arc-bg" cx="60" cy="60" r="48" fill="none" stroke-width="9" stroke-linecap="round" stroke-dasharray="${ARC} ${CIRC}" transform="rotate(135 60 60)"/>
      <circle class="arc" cx="60" cy="60" r="48" fill="none" stroke="url(#gg-${el.dataset.g})" stroke-width="9" stroke-linecap="round" stroke-dasharray="0 ${CIRC}" transform="rotate(135 60 60)"/>
      ${g.crit ? `<circle cx="60" cy="60" r="56" fill="none" stroke="rgba(255,77,94,.55)" stroke-width="2.5" stroke-dasharray="${ARC * (g.max - g.crit) / (g.max - g.min)} ${CIRC}" transform="rotate(${135 + 270 * (g.crit - g.min) / (g.max - g.min)} 60 60)"/>` : ''}
      </svg><div class="val">–</div><div class="unit">${g.unit}</div><div class="lbl">${g.label}</div>`;
  });
}
function updateGauges() {
  $$('.gauge').forEach(el => {
    const k = el.dataset.g, g = GAUGES[k], v = S.values[k];
    const arc = el.querySelector('.arc');
    const f = Number.isFinite(v) ? Math.max(0, Math.min(1, (v - g.min) / (g.max - g.min))) : 0;
    arc.setAttribute('stroke-dasharray', `${f * ARC} ${CIRC}`);
    let color = `url(#gg-${k})`;
    if (Number.isFinite(v)) {
      if (g.crit && v >= g.crit) color = 'var(--crit)';
      else if (g.warn && v >= g.warn) color = 'var(--warn)';
      else if (g.low && v < g.low) color = '#3fb6ff';
    }
    arc.setAttribute('stroke', color);
    el.querySelector('.val').textContent = num(v, g.dp);
  });
}
function ring(svg, score, size = 60) {
  const r = 26, c = 2 * Math.PI * r;
  const f = Number.isFinite(score) ? score / 100 : 0;
  svg.innerHTML = `<circle cx="30" cy="30" r="${r}" fill="none" stroke="var(--card2)" stroke-width="6"/>
    <circle cx="30" cy="30" r="${r}" fill="none" stroke="${Number.isFinite(score) ? scoreColor(score) : 'var(--card2)'}" stroke-width="6" stroke-linecap="round"
      stroke-dasharray="${f * c} ${c}" transform="rotate(-90 30 30)" style="transition:stroke-dasharray .6s"/>
    <text x="30" y="35" text-anchor="middle" fill="var(--text)" font-size="15" font-weight="800">${Number.isFinite(score) ? score : '–'}</text>`;
}

// ---------------------------------------------------------------- dashboard
const TILES = [
  { k: 'throttle', l: 'Throttle', u: '%' },
  { k: 'volts', l: 'Battery / charging', u: 'V', dp: 2, cls: v => S.values.rpm > 500 ? (v < 13 ? 'crit' : v < 13.4 ? 'warn' : 'ok') : (v < 12.2 ? 'warn' : '') },
  { k: 'economy', l: 'Fuel economy now', u: 'L/100km', dp: 1, alt: () => Number.isFinite(S.values.fuelLph) ? [num(S.values.fuelLph, 2), 'L/h'] : null },
  { k: 'tripEco', l: 'Trip average', u: 'L/100km', dp: 1, get: () => drive.summary().economy },
  { k: 'tripDist', l: 'Trip distance', u: 'km', dp: 1, get: () => drive.trip.distKm },
  { k: 'fuelLevel', l: 'Fuel level', u: '%' },
  { k: 'trim1', l: 'Fuel trim B1 (S+L)', u: '%', dp: 1, get: () => sum2(S.values.stft1, S.values.ltft1), cls: v => Math.abs(v) > 20 ? 'crit' : Math.abs(v) > 10 ? 'warn' : 'ok' },
  { k: 'trim2', l: 'Fuel trim B2 (S+L)', u: '%', dp: 1, get: () => sum2(S.values.stft2, S.values.ltft2), cls: v => Math.abs(v) > 20 ? 'crit' : Math.abs(v) > 10 ? 'warn' : 'ok' },
  { k: 'iat', l: 'Intake air', u: '°C' },
  { k: 'maf', l: 'Air flow (MAF)', u: 'g/s', dp: 1 },
  { k: 'map', l: 'Manifold pressure', u: 'kPa' },
  { k: 'timing', l: 'Ignition timing', u: '°', dp: 1 },
  { k: 'ambient', l: 'Outside air', u: '°C' },
  { k: 'cat11', l: 'Catalyst B1', u: '°C' },
  { k: 'oilTemp', l: 'Oil temperature', u: '°C' },
  { k: 'runtime', l: 'Engine run time', u: '', get: () => S.values.runtime, fmt: v => fmtDur(v) },
];
const sum2 = (a, b) => Number.isFinite(a) && Number.isFinite(b) ? a + b : (Number.isFinite(a) ? a : NaN);
function renderDash() {
  updateGauges();
  const html = [];
  for (const t of TILES) {
    let v = t.get ? t.get() : S.values[t.k];
    let txt, unit = t.u;
    if (!Number.isFinite(v)) {
      const alt = t.alt && t.alt();
      if (alt) { [txt, unit] = alt; }
      else if (t.get && ['tripDist', 'tripEco'].includes(t.k)) txt = '–';
      else continue;
    } else txt = t.fmt ? t.fmt(v) : num(v, t.dp || 0);
    const cls = Number.isFinite(v) && t.cls ? t.cls(v) : '';
    html.push(`<div class="tile ${cls}"><div class="k">${t.l}</div><div class="v">${txt}<small>${unit}</small></div></div>`);
  }
  $('#tiles').innerHTML = html.join('');
  const h = healthCache;
  ring($('#miniHealth'), h ? h.score : NaN);
  $('#miniHealthTxt').textContent = h ? `${h.grade} · ${h.findings.filter(f => f.sev === 'crit' || f.sev === 'warn').length} to check` : 'Analysing…';
  const d = drive.summary();
  const driving = d.distKm > 0.2;
  ring($('#miniDrive'), driving ? d.score : NaN);
  $('#miniDriveTxt').textContent = driving ? `${d.grade} · ${d.issues.reduce((a, i) => a + i.count, 0)} events` : 'Start driving';
}

// ---------------------------------------------------------------- live data
const CHART_COLORS = ['#3fb6ff', '#ff9f43', '#2ed47a', '#ff6b9a'];
function liveSignals() {
  const list = [];
  for (const p of [...S.supported].sort((a, b) => a - b)) {
    if (!PIDS[p] || SPECIAL_PIDS.has(p)) continue;
    for (const s of PIDS[p].signals) list.push({ ...s, pid: p, cat: PIDS[p].cat });
  }
  list.push({ k: 'fuelLph', name: 'Fuel consumption (calculated)', short: 'Fuel flow', unit: 'L/h', dp: 2, cat: 'Fuel', pid: -1 });
  list.push({ k: 'economy', name: 'Instant fuel economy (calculated)', short: 'Economy', unit: 'L/100km', dp: 1, cat: 'Fuel', pid: -1 });
  if (!S.supported.has(0x42)) list.push({ k: 'volts', name: 'Battery voltage (at adapter)', short: 'Voltage', unit: 'V', dp: 2, cat: 'Electrical', pid: -1 });
  return list;
}
function buildLiveList() {
  const sigs = liveSignals();
  S.liveSigs = sigs;
  $('#pidCount').textContent = [...S.supported].filter(p => !SPECIAL_PIDS.has(p)).length;
  const cats = ['All', ...new Set(sigs.map(s => s.cat))];
  $('#catChips').innerHTML = cats.map(c => `<div class="chip ${c === S.cat ? 'active' : ''}" data-cat="${esc(c)}">${esc(c)}</div>`).join('');
  $$('#catChips .chip').forEach(ch => ch.addEventListener('click', () => { S.cat = ch.dataset.cat; buildLiveList(); }));
  const f = S.filter.toLowerCase();
  const vis = sigs.filter(s => (S.cat === 'All' || s.cat === S.cat) && (!f || (s.name + ' ' + s.short + ' ' + s.cat).toLowerCase().includes(f)));
  $('#pidList').innerHTML = vis.map(s => `<div class="prow ${S.chartSel.includes(s.k) ? 'sel' : ''}" data-k="${s.k}">
    <div class="n">${esc(s.name)}<small>${s.pid >= 0 ? 'PID ' + s.pid.toString(16).toUpperCase().padStart(2, '0') + ' · ' : ''}${esc(s.cat)}</small></div>
    <div class="pv" data-v>–</div>${s.text ? '<div></div>' : '<canvas width="176" height="56"></canvas>'}</div>`).join('')
    || '<div class="empty">No sensors match.</div>';
  $$('#pidList .prow').forEach(r => r.addEventListener('click', () => {
    const k = r.dataset.k;
    if (SIGNALS[k]?.text) return;
    const i = S.chartSel.indexOf(k);
    if (i >= 0) S.chartSel.splice(i, 1); else { S.chartSel.push(k); if (S.chartSel.length > 4) S.chartSel.shift(); }
    store.set('chartSel', S.chartSel);
    $$('#pidList .prow').forEach(x => x.classList.toggle('sel', S.chartSel.includes(x.dataset.k)));
    renderLive();
  }));
  renderLive();
}
$('#pidSearch').addEventListener('input', e => { S.filter = e.target.value; buildLiveList(); });

const EXTRA_META = {
  fuelLph: { name: 'Fuel consumption (calculated)', short: 'Fuel flow', unit: 'L/h', dp: 2 },
  economy: { name: 'Instant fuel economy (calculated)', short: 'Economy', unit: 'L/100km', dp: 1 },
  volts: { name: 'Battery voltage', short: 'Voltage', unit: 'V', dp: 2 },
};
function sigMeta(k) {
  return SIGNALS[k] || EXTRA_META[k] || { name: k, unit: '', dp: 1 };
}
sigMeta.event = k => EVENT_TYPES[k]?.label || k;
function renderLive() {
  $$('#pidList .prow').forEach(r => {
    const k = r.dataset.k, s = sigMeta(k), v = S.static[k] ?? S.values[k];
    const el = r.querySelector('[data-v]');
    el.innerHTML = v === undefined ? '–' : (typeof v === 'string' ? `<span style="font-size:13px">${esc(v)}</span>` : `${num(v, s.dp ?? 1)}<small>${esc(s.unit || '')}</small>`);
    const cv = r.querySelector('canvas');
    if (cv) spark(cv, S.hist[k]);
  });
  drawChart();
}
function spark(cv, h) {
  const ctx = cv.getContext('2d'), W = cv.width, H = cv.height;
  ctx.clearRect(0, 0, W, H);
  if (!h || h.length < 2) return;
  const pts = h.slice(-80);
  let mn = Infinity, mx = -Infinity;
  for (const [, v] of pts) { mn = Math.min(mn, v); mx = Math.max(mx, v); }
  if (mx - mn < 1e-6) { mx += 1; mn -= 1; }
  ctx.strokeStyle = '#3fb6ff'; ctx.lineWidth = 2.5; ctx.beginPath();
  pts.forEach(([, v], i) => { const x = i / (pts.length - 1) * W, y = H - 4 - (v - mn) / (mx - mn) * (H - 8); i ? ctx.lineTo(x, y) : ctx.moveTo(x, y); });
  ctx.stroke();
}
// Draws several series on one canvas, each with its own scale. Returns legend HTML.
function drawLines(cv, series, t0, t1, showLast) {
  const dpr = window.devicePixelRatio || 1;
  const W = cv.clientWidth, H = cv.clientHeight;
  if (!W) return '';
  if (cv.width !== Math.round(W * dpr) || cv.height !== Math.round(H * dpr)) { cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr); }
  const ctx = cv.getContext('2d');
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, W, H);
  ctx.strokeStyle = 'rgba(255,255,255,.06)'; ctx.lineWidth = 1;
  for (let i = 1; i < 4; i++) { ctx.beginPath(); ctx.moveTo(0, H * i / 4); ctx.lineTo(W, H * i / 4); ctx.stroke(); }
  const span = Math.max(1, t1 - t0);
  const legend = [];
  for (const { k, pts, color } of series) {
    const s = sigMeta(k);
    const h = pts.filter(([t]) => t >= t0 && t <= t1);
    let mn = Infinity, mx = -Infinity;
    for (const [, v] of h) { mn = Math.min(mn, v); mx = Math.max(mx, v); }
    const shown = showLast ? (h.length ? `${num(mn, s.dp ?? 1)}–${num(mx, s.dp ?? 1)}` : '–') : num(S.values[k], s.dp ?? 1);
    legend.push(`<span style="--c:${color}">${esc(s.short || s.name)} <b>${shown}</b> ${esc(s.unit || '')}</span>`);
    if (h.length < 2) continue;
    if (Number.isFinite(s.min) && Number.isFinite(s.max) && mx - mn < (s.max - s.min) * 0.05) { const c = (mx + mn) / 2, r = (s.max - s.min) * 0.05; mn = c - r; mx = c + r; }
    if (mx - mn < 1e-6) { mx += 1; mn -= 1; }
    const step = Math.max(1, Math.floor(h.length / (W * 1.5)));
    ctx.strokeStyle = color; ctx.lineWidth = 2; ctx.lineJoin = 'round'; ctx.beginPath();
    let first = true;
    for (let i = 0; i < h.length; i += step) {
      const [t, v] = h[i];
      const x = (t - t0) / span * W, y = H - 8 - (v - mn) / (mx - mn) * (H - 16);
      first ? ctx.moveTo(x, y) : ctx.lineTo(x, y); first = false;
    }
    ctx.stroke();
  }
  return legend.join('');
}
function drawChart() {
  const now = Date.now();
  $('#legend').innerHTML = drawLines($('#chart'), S.chartSel.map((k, i) => ({ k, pts: S.hist[k] || [], color: CHART_COLORS[i % 4] })), now - 120000, now, false);
  $('#chartHint').style.display = S.chartSel.length ? 'none' : '';
}
$('#btnChartPng').addEventListener('click', () => {
  const src = $('#chart');
  if (!src.width) return toast('Open the chart first');
  const pad = 40, out = document.createElement('canvas');
  out.width = src.width; out.height = src.height + pad * 2;
  const ctx = out.getContext('2d');
  ctx.fillStyle = '#0b0f14'; ctx.fillRect(0, 0, out.width, out.height);
  ctx.drawImage(src, 0, pad);
  const dpr = window.devicePixelRatio || 1;
  ctx.font = `${13 * dpr}px -apple-system, Segoe UI, sans-serif`;
  let x = 10 * dpr;
  S.chartSel.forEach((k, i) => {
    const m = sigMeta(k), label = `${m.short || m.name} ${num(S.values[k], m.dp ?? 1)} ${m.unit || ''}`;
    ctx.fillStyle = CHART_COLORS[i % 4]; ctx.fillText(label, x, pad * 0.65); x += ctx.measureText(label).width + 18 * dpr;
  });
  ctx.fillStyle = '#8b9bb0';
  ctx.fillText(`${settings.carName} · last 2 minutes · ${new Date().toLocaleString()}`, 10 * dpr, out.height - pad * 0.35);
  out.toBlob(b => b && saveFile(b, `pulse-chart-${fileStamp(Date.now())}.png`), 'image/png');
});
$('#btnRecord').addEventListener('click', () => {
  S.logging = !S.logging;
  if (S.logging) { S.logRows = []; toast('Recording all sensor data…'); }
  else toast(`Recorded ${S.logRows.length} samples. Tap Export CSV to save.`);
  $('#recDot').classList.toggle('on', S.logging);
  $('#recDot').textContent = S.logging ? 'Stop' : '● Record';
});
$('#btnExport').addEventListener('click', () => {
  const rows = S.logRows.length ? S.logRows : histToRows();
  if (!rows.length) return toast('Nothing to export yet');
  saveFile(new Blob([samplesCSV(rows.map(r => { const { t, ...v } = r; return { t, v }; }), sigMeta)], { type: 'text/csv' }), `pulse-live-${fileStamp(Date.now())}.csv`);
});
function histToRows() {
  const m = new Map();
  for (const [k, h] of Object.entries(S.hist)) for (const [t, v] of h) { const tt = Math.round(t / 500) * 500; if (!m.has(tt)) m.set(tt, { t: tt }); m.get(tt)[k] = v; }
  return [...m.values()].sort((a, b) => a.t - b.t);
}

// ---------------------------------------------------------------- codes
async function scanCodes(silent) {
  const elm = S.elm;
  if (!elm) return toast('Connect to the car first');
  const btn = $('#btnScan'); btn.disabled = true; btn.textContent = 'Scanning…';
  try {
    S.dtc.stored = await elm.readDTCs(3);
    S.dtc.pending = await elm.readDTCs(7).catch(() => []);
    S.dtc.permanent = await elm.readDTCs(0x0A).catch(() => []);
    const d = await elm.queryPid(0x01).catch(() => null);
    if (d) S.monitors = parseMonitors(d);
    S.freeze = null;
    const fd = await elm.queryFreeze(0x02).catch(() => null);
    if (fd && (fd[0] || fd[1])) {
      const fr = { code: decodeDTC(fd[0], fd[1]), values: {} };
      for (const p of [0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11]) {
        if (!S.supported.has(p)) continue;
        const v = await elm.queryFreeze(p).catch(() => null);
        const dec = v && decodePid(p, v);
        if (dec) Object.assign(fr.values, dec);
      }
      S.freeze = fr;
    }
    S.scanned = true;
    db.put('scans', { t: Date.now(), type: 'scan', demo: S.demo, stored: [...S.dtc.stored], pending: [...S.dtc.pending], permanent: [...S.dtc.permanent],
      mil: !!(S.monitors && S.monitors.mil), freeze: S.freeze, monitors: S.monitors && S.monitors.monitors }).then(renderScanHistory).catch(dbFail);
    const n = S.dtc.stored.length + S.dtc.pending.length;
    if (!silent) toast(n ? `Found ${n} code${n > 1 ? 's' : ''}` : 'No trouble codes found 🎉');
    else if (S.dtc.stored.length) toast(`⚠️ ${S.dtc.stored.length} trouble code${S.dtc.stored.length > 1 ? 's' : ''} stored. See the Codes tab.`, 4000);
  } catch (e) {
    toast('Scan failed: ' + e.message, 4000);
  } finally {
    btn.disabled = false; btn.textContent = 'Scan for codes';
    renderCodes(); renderAll(true);
  }
}
async function clearCodes() {
  if (!S.elm) return toast('Connect to the car first');
  const spd = await S.elm.queryPid(0x0D).catch(() => null);
  if (spd && spd[0] > 0) {
    await modal('<h2>Stop the car first</h2><p>For safety, codes can only be cleared when the car is stationary (0 km/h).</p>', [{ label: 'OK', cls: 'primary' }]);
    return;
  }
  const go = await modal(`<h2>Clear trouble codes?</h2>
    <p>This turns off the check-engine light and erases:</p>
    <ul><li>All stored and pending codes</li><li>Freeze-frame data</li><li>Readiness monitors, which reset to "incomplete" until you've driven for a few days</li></ul>
    <p class="small">For best results switch the engine <b>off</b> and leave the ignition <b>ON</b>. If the fault is still there, the code will come back, which is how you'll know whether a repair worked.</p>`,
    [{ label: 'Cancel', value: false }, { label: 'Clear codes', cls: 'danger', value: true }]);
  if (!go) return;
  const btn = $('#btnClear'); btn.disabled = true; btn.textContent = 'Clearing…';
  try {
    const before = [...S.dtc.stored, ...S.dtc.pending];
    const r = await S.elm.clearDTCs();
    if (r.refused) {
      await modal('<h2>The ECU refused</h2><p>Many cars only allow clearing with the engine stopped. Switch the engine off, turn the ignition back to ON (without starting), then try again.</p>', [{ label: 'OK', cls: 'primary' }]);
      return;
    }
    if (!r.ok) { toast('No confirmation from the ECU. Rescanning…'); }
    await sleep(1500);
    await scanCodes(true);
    store.set('lastClear', { t: Date.now(), codes: before });
    await db.put('scans', { t: Date.now() - 1, type: 'clear', demo: S.demo, stored: before, pending: [], permanent: [] }).catch(dbFail);
    renderScanHistory();
    toast(S.dtc.stored.length ? 'Some codes came straight back. The fault is still active.' : '✅ Codes cleared. Drive normally and rescan later.', 4500);
  } catch (e) { toast('Clear failed: ' + e.message, 4000); }
  finally { btn.disabled = false; btn.textContent = 'Clear codes'; }
}
$('#btnScan').addEventListener('click', () => scanCodes(false));
$('#btnClear').addEventListener('click', clearCodes);

function renderCodes() {
  const m = S.monitors, d = S.dtc;
  const box = $('#milBox');
  box.classList.toggle('on', !!(m && m.mil));
  if (!S.scanned) {
    $('#milTitle').textContent = S.connected ? 'Ready to scan' : 'Not scanned yet';
    $('#milSub').textContent = S.connected ? 'Tap Scan to read the engine computer.' : 'Connect, then scan for trouble codes.';
  } else {
    $('#milTitle').textContent = m && m.mil ? 'Check-engine light is ON' : (d.stored.length ? 'Codes stored' : 'Check-engine light is off');
    const lc = store.get('lastClear', null);
    $('#milSub').textContent = `${d.stored.length} stored · ${d.pending.length} pending · ${d.permanent.length} permanent` +
      (lc ? ` · last cleared ${new Date(lc.t).toLocaleDateString()}` : '');
  }
  const map = new Map();
  for (const [type, list] of Object.entries(d)) for (const c of list) { if (!map.has(c)) map.set(c, []); map.get(c).push(type); }
  const lc = store.get('lastClear', null);
  let html = '';
  if (S.scanned && !map.size) html = `<div class="card empty"><div class="big">✅</div><div style="font-weight:700;color:var(--text)">No trouble codes</div><div class="small">Your engine computer reports no faults.${lc && lc.codes.length ? ` The codes you cleared (${esc(lc.codes.join(', '))}) haven't returned.` : ''}</div></div>`;
  for (const [code, types] of map) {
    const info = describeDTC(code);
    const back = lc && lc.codes.includes(code) ? '<span class="badge sev3">Came back after clearing</span>' : '';
    html += `<div class="card dtc s${info.severity}" style="margin-top:12px">
      <div class="row"><span class="code">${esc(code)}</span>${types.map(t => `<span class="badge ${t}">${t}</span>`).join('')}<span class="badge sev${info.severity}">${SEVERITY_LABEL[info.severity]} priority</span>${back}</div>
      <div style="font-weight:650;margin-top:6px">${esc(info.title)}</div>
      ${info.causes.length ? `<div class="small muted" style="margin-top:8px">Likely causes</div><ul>${info.causes.map(c => `<li>${esc(c)}</li>`).join('')}</ul>` : ''}
      ${types.length === 1 && types[0] === 'permanent' ? '<div class="note">🔒 Permanent codes can\'t be erased by any scanner. The ECU removes this one by itself once its self-test passes on a later drive.</div>' : ''}
      <div class="fix">💡 ${esc(info.fix)}</div>
      ${info.note ? `<div class="note">🚙 <b>Kluger V6 tip:</b> ${esc(info.note)}</div>` : ''}
      <div style="margin-top:10px"><a class="small" target="_blank" rel="noopener" href="https://www.google.com/search?q=${encodeURIComponent(code + ' Toyota Kluger 3MZ-FE')}">Search ${esc(code)} for this car ↗</a></div>
    </div>`;
  }
  $('#dtcList').innerHTML = html;
  // freeze frame
  if (S.freeze) {
    const rows = Object.entries(S.freeze.values).map(([k, v]) => { const s = SIGNALS[k] || {}; return `<div>${esc(s.name || k)}</div><div>${typeof v === 'number' ? num(v, s.dp ?? 1) + ' ' + esc(s.unit || '') : esc(v)}</div>`; }).join('');
    $('#freezeBox').innerHTML = `<div style="margin-bottom:10px">Recorded when <b class="mono">${esc(S.freeze.code)}</b> was set</div><div class="kv">${rows}</div>`;
  } else if (S.scanned) $('#freezeBox').innerHTML = '<div class="muted small">No freeze frame stored.</div>';
  // monitors
  if (m) {
    const inc = m.monitors.filter(x => !x.complete).length;
    $('#monBox').innerHTML = `<div class="small muted" style="margin-bottom:6px">${inc ? `${inc} not yet complete. Drive a mix of city and highway over a few days.` : 'All complete: ready for an emissions or roadworthy test.'}</div>` +
      m.monitors.map(x => `<div class="mon"><span>${esc(x.name)}</span><span class="st ${x.complete ? 'ok' : 'no'}">${x.complete ? 'Complete ✓' : 'Incomplete'}</span></div>`).join('');
  }
  const badge = $('#codesBadge');
  const n = d.stored.length + d.pending.length;
  badge.textContent = n; badge.classList.toggle('show', n > 0);
}

// ---------------------------------------------------------------- health
let healthCache = null, lastHealth = 0;
function computeHealth() {
  healthCache = health.evaluate({ stored: S.dtc.stored, pending: S.dtc.pending, permanent: S.dtc.permanent, monitors: S.monitors, scanned: S.scanned });
  return healthCache;
}
function renderHealth() {
  const h = healthCache || computeHealth();
  ring($('#healthRing'), S.connected || S.scanned ? h.score : NaN);
  $('#healthGrade').textContent = S.connected || S.scanned ? `${h.grade} · ${h.score}/100` : '–';
  $('#healthConf').textContent = !S.connected && !S.scanned ? 'Connect and drive to start the analysis.' :
    h.confidence < 0.6 ? `Confidence ${Math.round(h.confidence * 100)}%. Keep the engine running until warm, idle a little and drive to refine the score.` :
      `Confidence ${Math.round(h.confidence * 100)}%. Based on this session's data and the ECU's fault memory.`;
  $('#healthBars').innerHTML = Object.entries(h.sub).map(([k, v]) => `<div class="bar"><div class="top"><span>${esc(k)}</span><span class="muted">${v === null ? 'no data yet' : v + '/100'}</span></div>
    <div class="track"><div class="fill" style="width:${v ?? 0}%;background:${v === null ? 'transparent' : scoreColor(v)}"></div></div></div>`).join('');
  const icon = { ok: '✓', info: 'i', warn: '!', crit: '!!' };
  $('#healthFindings').innerHTML = h.findings.map(f => `<div class="finding ${f.sev}"><div class="ic">${icon[f.sev]}</div><div>
    <div class="t">${esc(f.title)}</div>${f.detail ? `<div class="d">${esc(f.detail)}</div>` : ''}${f.advice ? `<div class="a">→ ${esc(f.advice)}</div>` : ''}</div></div>`).join('') || '<div class="muted">No data yet.</div>';
}

// Service planner for the 3MZ-FE
const MAINT = [
  { k: 'oil', n: 'Engine oil & filter (5W-30)', every: 10000 },
  { k: 'air', n: 'Engine air filter', every: 40000 },
  { k: 'cabin', n: 'Cabin (pollen) filter', every: 20000 },
  { k: 'plugs', n: 'Spark plugs (iridium)', every: 100000 },
  { k: 'belt', n: 'Timing belt + water pump', every: 150000, note: 'Critical: the 3MZ-FE uses a belt' },
  { k: 'coolant', n: 'Coolant (Toyota Super Long Life)', every: 80000 },
  { k: 'atf', n: 'Automatic transmission fluid', every: 60000 },
  { k: 'brake', n: 'Brake fluid', every: 40000 },
  { k: 'throttle', n: 'Throttle body clean', every: 40000 },
  { k: 'drivebelt', n: 'Drive (serpentine) belt check', every: 40000 },
];
const maint = store.get('maint', { odo: null, last: {} });
function renderMaint() {
  if (Number.isFinite(S.values.odometer) && !maint.odo) maint.odo = Math.round(S.values.odometer);
  $('#odoInput').value = maint.odo ?? '';
  $('#maintList').innerHTML = MAINT.map(m => {
    const last = maint.last[m.k];
    let status = '<span class="muted small">Enter the km when last done</span>', pct = 0, col = 'var(--card2)';
    if (maint.odo && Number.isFinite(last)) {
      const used = maint.odo - last, left = m.every - used;
      pct = Math.max(0, Math.min(100, used / m.every * 100));
      col = left < 0 ? 'var(--crit)' : left < m.every * 0.1 ? 'var(--warn)' : 'var(--ok)';
      status = left < 0 ? `<b style="color:var(--crit)">Overdue by ${num(-left)} km</b>` : `<span class="small">${num(left)} km left</span>`;
    }
    return `<div class="maint"><div><div>${esc(m.n)}</div><div class="small muted">Every ${num(m.every)} km${m.note ? ' · ' + esc(m.note) : ''} · ${status}</div></div>
      <input type="number" inputmode="numeric" placeholder="last km" data-m="${m.k}" value="${Number.isFinite(last) ? last : ''}">
      <div class="track"><div class="fill" style="width:${pct}%;background:${col}"></div></div></div>`;
  }).join('');
  $$('#maintList input').forEach(i => i.addEventListener('change', () => {
    const v = parseFloat(i.value); if (Number.isFinite(v)) maint.last[i.dataset.m] = v; else delete maint.last[i.dataset.m];
    store.set('maint', maint); renderMaint();
  }));
}
$('#odoInput').addEventListener('change', e => { const v = parseFloat(e.target.value); maint.odo = Number.isFinite(v) ? v : null; store.set('maint', maint); renderMaint(); });

// ---------------------------------------------------------------- drive
function renderDrive() {
  const d = drive.summary();
  const active = d.distKm > 0.2 || d.issues.length;
  ring($('#driveRing'), active ? d.score : NaN);
  $('#driveGrade').textContent = active ? `${d.grade} · ${d.score}/100` : '–';
  $('#driveSub').textContent = active ? verdict(d.score) : (S.connected ? 'Waiting for the car to move…' : 'Connect and drive to get rated.');
  const best = store.get('best0100', null);
  $('#best0100').textContent = best ? `Best 0–100: ${best.toFixed(1)} s` : '';
  const tiles = [
    ['Distance', num(d.distKm, 1), 'km'], ['Time', fmtDur(d.durS), ''], ['Avg speed', num(d.avgSpeed), 'km/h'],
    ['Max speed', num(d.maxSpeed), 'km/h'], ['Fuel used', num(d.fuelL, 2), 'L'], ['Economy', d.economy ? num(d.economy, 1) : '–', 'L/100km'],
    ['Idle time', num(d.idlePct), '%'], ['Eco zone', num(d.ecoPct), '%'], ['Max RPM', num(d.maxRpm), 'rpm'],
  ];
  $('#tripTiles').innerHTML = tiles.map(([k, v, u]) => `<div class="tile"><div class="k">${k}</div><div class="v">${v}<small>${u}</small></div></div>`).join('');
  $('#issueList').innerHTML = d.issues.length ? d.issues.map(i => `<div class="issue"><div class="em">${i.icon}</div><div style="flex:1"><div class="row nowrap"><b>${esc(i.label)}</b><span class="cnt">×${i.count}</span></div><div class="small muted" style="margin-top:3px">${esc(i.tip)}</div></div></div>`).join('')
    : `<div class="muted">${d.distKm > 1 ? 'Nothing to improve. Flawless so far! 🏆' : 'Nothing yet. Keep driving.'}</div>`;
  $('#goodList').innerHTML = d.good.length ? d.good.map(g => `<li>${esc(g)}</li>`).join('') : '<li class="muted">Drive at least 1 km to see this.</li>';
  $('#eventFeed').innerHTML = feed.length ? feed.map(f => `<div><span class="muted">${new Date(f.t).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })}</span> · ${esc(f.txt)}</div>`).join('') : '<div class="muted">Events appear here as they happen.</div>';
  renderTripHistory();
}
function renderTripHistory() {
  const trips = tripsCache;
  $('#tripHistory').innerHTML = trips.length ? trips.slice(0, 50).map(t => `<div class="trip" data-trip="${t.id}"><div class="gr" style="color:${Number.isFinite(t.score) ? scoreColor(t.score) : 'var(--muted)'}">${esc(t.grade || '–')}</div>
    <div><div><b>${num(t.distKm, 1)} km</b> · ${fmtDur(t.durS || 0)}${t.economy ? ' · ' + num(t.economy, 1) + ' L/100km' : ''}</div><div class="small muted">${new Date(t.start).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })}${t.demo ? ' · demo' : ''}${t.sampleCount ? ' · ' + fmtDur(t.sampleCount) + ' recorded' : ''}</div></div>
    <div class="chev">›</div></div>`).join('') + trendLine(trips) + (trips.length > 50 ? `<div class="small muted" style="margin-top:8px">Showing the latest 50 of ${trips.length} trips. All of them are included in exports.</div>` : '')
    : '<div class="muted">No saved trips yet. Trips are saved automatically when you disconnect or tap "Save trip & start new".</div>';
  $$('#tripHistory .trip').forEach(el => el.addEventListener('click', () => openTrip(+el.dataset.trip)));
}
function verdict(s) {
  return s >= 93 ? 'Outstanding. Smooth, safe and efficient.' : s >= 85 ? 'Great driving with only minor things to polish.' : s >= 77 ? 'Good, with a few habits worth working on.' :
    s >= 68 ? 'Fair. Look at the list below.' : s >= 55 ? 'Aggressive driving is costing you fuel and wear.' : 'Very aggressive. Please ease off.';
}
function trendLine(trips) {
  const real = trips.filter(t => t.distKm > 1 && Number.isFinite(t.score)).slice(0, 10);
  if (real.length < 4) return '';
  const recent = real.slice(0, 3).reduce((a, t) => a + t.score, 0) / 3;
  const older = real.slice(3).reduce((a, t) => a + t.score, 0) / (real.length - 3);
  const diff = recent - older;
  return `<div class="small" style="margin-top:10px;color:${diff >= 0 ? 'var(--ok)' : 'var(--warn)'}">${diff >= 0 ? '📈' : '📉'} Your last 3 trips average ${Math.round(recent)}, ${Math.abs(Math.round(diff))} points ${diff >= 0 ? 'better' : 'worse'} than before.</div>`;
}

// ---------------------------------------------------------------- trip recording (IndexedDB)
const rec = { trip: null, buf: [], lastSample: 0, lastFlush: 0, lastCheckpoint: 0, count: 0, warned: false };
let tripsCache = [];
function dbFail(e) {
  console.warn('storage error', e);
  if (!rec.warned) { rec.warned = true; toast("Couldn't save data on this device. Is private browsing on?", 4500); }
}
async function loadTrips() {
  try { tripsCache = (await db.getAll('trips')).filter(t => !t.active).sort((a, b) => b.start - a.start); }
  catch (e) { dbFail(e); }
}
function startTrip() {
  drive.reset(); feed.length = 0;
  const now = Date.now();
  rec.trip = { id: now, start: now, active: true, demo: S.demo, car: settings.carName, vin: S.vin, protocol: S.elm?.protocolName };
  Object.assign(rec, { buf: [], count: 0, lastSample: 0, lastFlush: now, lastCheckpoint: now });
  db.put('trips', rec.trip).catch(dbFail);
}
function recordSample(now) {
  if (!rec.trip || now - rec.lastSample < 1000) return;
  rec.lastSample = now;
  const v = {};
  for (const [k, x] of Object.entries(S.values)) if (typeof x === 'number' && Number.isFinite(x) && now - (S.vt[k] || 0) < 15000) v[k] = +x.toFixed(4);
  rec.buf.push({ tripId: rec.trip.id, t: now, v });
  rec.count++;
  if (now - rec.lastFlush > 10000) flushSamples();
  if (now - rec.lastCheckpoint > 30000) { rec.lastCheckpoint = now; db.put('trips', tripRecord(true)).catch(dbFail); }
}
function flushSamples() {
  const b = rec.buf; rec.buf = []; rec.lastFlush = Date.now();
  return db.putMany('samples', b).catch(dbFail);
}
function tripRecord(active) {
  const d = drive.summary();
  delete d.issues; delete d.good;
  return {
    ...rec.trip, ...d, active, end: Date.now(), events: drive.trip.events.slice(), sampleCount: rec.count,
    codes: { stored: [...S.dtc.stored], pending: [...S.dtc.pending], permanent: [...S.dtc.permanent] },
    health: healthCache && (S.connected || S.scanned) ? healthCache.score : null,
    findings: healthCache ? healthCache.findings.filter(f => f.sev === 'crit' || f.sev === 'warn').map(f => f.title) : [],
  };
}
async function endTrip(silent) {
  if (!rec.trip) return false;
  const r = tripRecord(false), id = rec.trip.id;
  rec.trip = null;
  const keep = r.distKm >= 0.05 || r.sampleCount >= 30;
  const flushed = flushSamples();
  try {
    if (keep) await db.put('trips', r);
    else { await flushed; await db.deleteTrip(id); }
  } catch (e) { dbFail(e); }
  drive.reset(); feed.length = 0;
  await loadTrips();
  if (!silent && keep) toast('Trip saved');
  if (S.view === 'drive') renderDrive();
  return keep;
}
$('#btnNewTrip').addEventListener('click', async () => {
  const saved = await endTrip();
  if (S.connected) startTrip();
  if (!saved) toast('New trip started');
  renderDrive();
});
window.addEventListener('pagehide', () => { if (rec.trip) endTrip(true); });

// Finish trips left open by a closed tab, and move old trip summaries into the database.
async function initStorage() {
  try {
    for (const t of await db.getAll('trips')) if (t.active) await db.put('trips', { ...t, active: false });
    const old = store.get('trips', null);
    if (old && old.length) {
      await db.putMany('trips', old.map(t => ({ ...t, id: t.start, active: false, sampleCount: 0 })));
      localStorage.removeItem('pulse.trips');
    }
  } catch (e) { dbFail(e); }
  await loadTrips();
  renderAll(true);
  renderScanHistory();
}

// ---------------------------------------------------------------- trip detail
const TV = { trip: null, samples: [], series: {}, sel: ['speed', 'rpm', 'coolant'] };
async function openTrip(id) {
  try {
    TV.trip = await db.get('trips', id);
    TV.samples = await db.samplesFor(id);
  } catch (e) { dbFail(e); return; }
  if (!TV.trip) return toast('Trip not found');
  TV.series = {};
  for (const s of TV.samples) for (const [k, v] of Object.entries(s.v)) (TV.series[k] ||= []).push([s.t, v]);
  TV.sel = TV.sel.filter(k => TV.series[k]);
  if (!TV.sel.length) TV.sel = ['speed', 'rpm', 'coolant'].filter(k => TV.series[k]);
  show('trip');
}
function renderTrip() {
  const t = TV.trip;
  if (!t) return;
  ring($('#tripRing'), Number.isFinite(t.score) ? t.score : NaN);
  $('#tripDate').textContent = new Date(t.start).toLocaleString([], { dateStyle: 'full', timeStyle: 'short' }) + (t.demo ? ' · demo' : '');
  $('#tripGrade').textContent = Number.isFinite(t.score) ? `${t.grade} · ${t.score}/100` : '–';
  $('#tripVerdict').textContent = Number.isFinite(t.score) ? verdict(t.score) : '';
  const tiles = [
    ['Distance', num(t.distKm, 1), 'km'], ['Time', fmtDur(t.durS || 0), ''], ['Avg speed', num(t.avgSpeed), 'km/h'],
    ['Max speed', num(t.maxSpeed), 'km/h'], ['Fuel used', num(t.fuelL, 2), 'L'], ['Economy', t.economy ? num(t.economy, 1) : '–', 'L/100km'],
    ['Idle time', num(t.idlePct), '%'], ['Eco zone', num(t.ecoPct), '%'], ['Max RPM', num(t.maxRpm), 'rpm'],
    ['Engine health', Number.isFinite(t.health) ? t.health : '–', '/100'], ['0–100 km/h', t.best0100 ? t.best0100.toFixed(1) : '–', 's'], ['Samples', num(TV.samples.length), ''],
  ];
  $('#tripDetailTiles').innerHTML = tiles.map(([k, v, u]) => `<div class="tile"><div class="k">${k}</div><div class="v">${v}<small>${u}</small></div></div>`).join('');
  const counts = Object.entries(t.counts || {}).sort((a, b) => EVENT_TYPES[b[0]].penalty * b[1] - EVENT_TYPES[a[0]].penalty * a[1]);
  $('#tripIssues').innerHTML = counts.length ? counts.map(([k, n]) => { const e = EVENT_TYPES[k]; return `<div class="issue"><div class="em">${e.icon}</div><div style="flex:1"><div class="row nowrap"><b>${esc(e.label)}</b><span class="cnt">×${n}</span></div><div class="small muted" style="margin-top:3px">${esc(e.tip)}</div></div></div>`; }).join('')
    : '<div class="muted">Nothing to improve on this trip. 🏆</div>';
  const ev = t.events || [];
  $('#tripEvents').innerHTML = ev.length ? ev.map(e => `<div><span class="muted">${new Date(e.t).toLocaleTimeString()}</span> · ${EVENT_TYPES[e.type]?.icon || ''} ${esc(EVENT_TYPES[e.type]?.label || e.type)}${Number.isFinite(e.value) ? ' · ' + (e.type.startsWith('harsh') ? Math.abs(e.value).toFixed(1) + ' m/s²' : num(e.value)) : ''}</div>`).join('') : '<div class="muted">No events.</div>';
  const c = t.codes || {};
  const codes = [...(c.stored || []).map(x => x + ' (stored)'), ...(c.pending || []).map(x => x + ' (pending)'), ...(c.permanent || []).map(x => x + ' (permanent)')];
  $('#tripCodes').innerHTML = `<div class="kv"><div>Trouble codes</div><div>${esc(codes.join(', ') || 'None')}</div><div>Engine health</div><div>${Number.isFinite(t.health) ? t.health + '/100' : '–'}</div></div>` +
    ((t.findings || []).length ? `<ul class="small" style="margin:10px 0 0;padding-left:18px;color:var(--muted)">${t.findings.map(f => `<li>${esc(f)}</li>`).join('')}</ul>` : '');
  const keys = Object.keys(TV.series).filter(k => TV.series[k].length > 1).sort((a, b) => (sigMeta(a).name || a).localeCompare(sigMeta(b).name || b));
  $('#tripChips').innerHTML = keys.map(k => `<div class="chip ${TV.sel.includes(k) ? 'active' : ''}" data-k="${k}">${esc(sigMeta(k).short || sigMeta(k).name || k)}</div>`).join('');
  $$('#tripChips .chip').forEach(ch => ch.addEventListener('click', () => {
    const k = ch.dataset.k, i = TV.sel.indexOf(k);
    if (i >= 0) TV.sel.splice(i, 1); else { TV.sel.push(k); if (TV.sel.length > 4) TV.sel.shift(); }
    renderTrip();
  }));
  $('#tripChartHint').textContent = keys.length ? 'Tap up to 4 sensors to chart them over the whole trip.' : 'No sensor recording stored for this trip (trips from before this update only kept a summary).';
  drawTripChart();
}
function drawTripChart() {
  const cv = $('#tripChart');
  const s0 = TV.samples[0], s1 = TV.samples[TV.samples.length - 1];
  const legend = drawLines(cv, TV.sel.map((k, i) => ({ k, pts: TV.series[k] || [], color: CHART_COLORS[i % 4] })), s0?.t, s1?.t, true);
  $('#tripLegend').innerHTML = legend;
}
$('#btnTripBack').addEventListener('click', () => show('drive'));
$('#btnTripDelete').addEventListener('click', async () => {
  const go = await modal('<h2>Delete this trip?</h2><p>Its score, events and full sensor recording will be removed from this device. This can\'t be undone.</p>',
    [{ label: 'Cancel', value: false }, { label: 'Delete trip', cls: 'danger', value: true }]);
  if (!go) return;
  await db.deleteTrip(TV.trip.id).catch(dbFail);
  await loadTrips();
  toast('Trip deleted');
  show('drive');
});
$('#btnTripCsv').addEventListener('click', () => {
  if (!TV.samples.length) return toast('This trip has no sensor recording');
  saveFile(new Blob([samplesCSV(TV.samples, sigMeta)], { type: 'text/csv' }), `pulse-trip-${fileStamp(TV.trip.start)}.csv`);
});
$('#btnTripReport').addEventListener('click', async () => {
  const html = buildReport({ ...(await reportBase()), trips: [TV.trip], tripSamples: { [TV.trip.id]: TV.samples }, live: null });
  saveFile(new Blob([html], { type: 'text/html' }), `pulse-trip-report-${fileStamp(TV.trip.start)}.html`);
});

// ---------------------------------------------------------------- scan history
async function renderScanHistory() {
  let scans = [];
  try { scans = (await db.getAll('scans')).sort((a, b) => b.t - a.t); } catch { return; }
  $('#scanHistory').innerHTML = scans.length ? scans.slice(0, 30).map(s => `<div class="scan"><div class="muted">${new Date(s.t).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })}</div>
    <div>${s.type === 'clear' ? `🧹 Cleared ${esc((s.stored || []).join(', ') || 'codes')}` : (s.stored.length || s.pending.length || s.permanent.length) ?
      [s.stored.length ? `<b>${esc(s.stored.join(', '))}</b>` : '', s.pending.length ? `${esc(s.pending.join(', '))} pending` : '', s.permanent.length ? `${esc(s.permanent.join(', '))} permanent` : ''].filter(Boolean).join(' · ') : '✅ No codes'}${s.demo ? ' <span class="muted">(demo)</span>' : ''}</div></div>`).join('')
    : '<div class="muted small">Every scan and clear is saved here.</div>';
}
async function codesCSV() {
  const scans = (await db.getAll('scans')).sort((a, b) => a.t - b.t);
  const rows = [];
  for (const s of scans) {
    const add = (code, type) => { const d = describeDTC(code); rows.push([new Date(s.t).toLocaleString(), s.type, s.demo ? 'yes' : '', code, type, d.title, SEVERITY_LABEL[d.severity], d.fix]); };
    if (s.type === 'clear') (s.stored || []).forEach(c => add(c, 'cleared'));
    else {
      s.stored.forEach(c => add(c, 'stored')); s.pending.forEach(c => add(c, 'pending')); s.permanent.forEach(c => add(c, 'permanent'));
      if (!s.stored.length && !s.pending.length && !s.permanent.length) rows.push([new Date(s.t).toLocaleString(), s.type, s.demo ? 'yes' : '', '', 'none', 'No codes', '', '']);
    }
  }
  return toCSV(['Date', 'Action', 'Demo', 'Code', 'Type', 'Description', 'Priority', 'Suggested fix'], rows);
}
$('#btnCodesCsv').addEventListener('click', async () => {
  try { saveFile(new Blob([await codesCSV()], { type: 'text/csv' }), `pulse-codes-${fileStamp(Date.now())}.csv`); } catch (e) { dbFail(e); }
});

// ---------------------------------------------------------------- export / backup
async function reportBase() {
  const scans = (await db.getAll('scans').catch(() => [])).sort((a, b) => b.t - a.t);
  return {
    vehicle: { name: settings.carName, vin: S.vin, protocol: S.elm?.protocolName },
    health: (S.connected || S.scanned) ? computeHealth() : null,
    dtc: { current: S.scanned ? S.dtc : null, scanned: S.scanned, describe: describeDTC },
    scans, meta: sigMeta, liveKeys: S.chartSel,
  };
}
async function gatherAll() {
  if (rec.trip) { await flushSamples(); await db.put('trips', tripRecord(true)).catch(dbFail); }
  const trips = (await db.getAll('trips')).sort((a, b) => b.start - a.start);
  const samples = {};
  for (const t of trips) samples[t.id] = await db.samplesFor(t.id);
  return { trips, samples };
}
function liveSeries() { const o = {}; for (const [k, h] of Object.entries(S.hist)) if (h.length > 1) o[k] = h; return o; }
async function makeReport(trips, samples) {
  const recent = trips.slice(0, 25);
  return buildReport({ ...(await reportBase()), trips, tripSamples: Object.fromEntries(recent.map(t => [t.id, samples[t.id]])), live: liveSeries() });
}
async function backupJSON(trips, samples) {
  return JSON.stringify({
    app: 'pulse-obd', version: 1, exported: new Date().toISOString(),
    settings, maint, best0100: store.get('best0100', null), lastClear: store.get('lastClear', null),
    trips, samples: Object.values(samples).flat(), scans: await db.getAll('scans'),
  });
}
async function busy(btn, fn) {
  const label = btn.textContent; btn.disabled = true; btn.textContent = 'Preparing…';
  try { await fn(); } catch (e) { console.error(e); toast('Export failed: ' + e.message, 4000); }
  finally { btn.disabled = false; btn.textContent = label; }
}
$('#btnExportAll').addEventListener('click', e => busy(e.target, async () => {
  const { trips, samples } = await gatherAll();
  const files = [{ name: 'report.html', data: await makeReport(trips, samples) }];
  files.push({ name: 'trips-summary.csv', data: toCSV(['Start', 'End', 'Demo', 'Distance (km)', 'Duration (s)', 'Score', 'Grade', 'Avg speed (km/h)', 'Max speed (km/h)', 'Fuel used (L)', 'Economy (L/100km)', 'Idle %', 'Max RPM', 'Engine health', 'Events', 'Codes'],
    trips.map(t => [new Date(t.start).toLocaleString(), t.end ? new Date(t.end).toLocaleString() : '', t.demo ? 'yes' : '', t.distKm, t.durS, t.score, t.grade, t.avgSpeed, t.maxSpeed, t.fuelL, t.economy, t.idlePct, t.maxRpm, t.health,
      Object.entries(t.counts || {}).map(([k, n]) => `${EVENT_TYPES[k]?.label || k} x${n}`).join('; '), [...(t.codes?.stored || []), ...(t.codes?.pending || [])].join(' ')])) });
  for (const t of trips) if (samples[t.id]?.length) files.push({ name: `trips/${fileStamp(t.start)}${t.demo ? '-demo' : ''}.csv`, data: samplesCSV(samples[t.id], sigMeta) });
  files.push({ name: 'codes-history.csv', data: await codesCSV() });
  const live = histToRows();
  if (live.length) files.push({ name: 'live-session.csv', data: samplesCSV(live.map(r => { const { t, ...v } = r; return { t, v }; }), sigMeta) });
  files.push({ name: 'backup.json', data: await backupJSON(trips, samples) });
  await saveFile(makeZip(files), `pulse-obd-export-${fileStamp(Date.now())}.zip`);
}));
$('#btnReport').addEventListener('click', e => busy(e.target, async () => {
  const { trips, samples } = await gatherAll();
  await saveFile(new Blob([await makeReport(trips, samples)], { type: 'text/html' }), `pulse-obd-report-${fileStamp(Date.now())}.html`);
}));
$('#btnBackup').addEventListener('click', e => busy(e.target, async () => {
  const { trips, samples } = await gatherAll();
  await saveFile(new Blob([await backupJSON(trips, samples)], { type: 'application/json' }), `pulse-obd-backup-${fileStamp(Date.now())}.json`);
}));
$('#btnImport').addEventListener('click', () => $('#importFile').click());
$('#importFile').addEventListener('change', async e => {
  const f = e.target.files[0]; e.target.value = '';
  if (!f) return;
  try {
    const data = JSON.parse(await f.text());
    if (data.app !== 'pulse-obd') throw new Error('This is not a Pulse OBD backup file');
    const have = new Set((await db.getAll('trips')).map(t => t.id));
    const newTrips = (data.trips || []).filter(t => !have.has(t.id));
    const ids = new Set(newTrips.map(t => t.id));
    await db.putMany('trips', newTrips.map(t => ({ ...t, active: false })));
    const smp = (data.samples || []).filter(s => ids.has(s.tripId));
    for (let i = 0; i < smp.length; i += 5000) await db.putMany('samples', smp.slice(i, i + 5000));
    await db.putMany('scans', data.scans || []);
    if (data.maint && !maint.odo) { Object.assign(maint, data.maint); store.set('maint', maint); }
    if (data.best0100 && !store.get('best0100', null)) store.set('best0100', data.best0100);
    await loadTrips(); renderScanHistory(); renderMore();
    toast(`Restored ${newTrips.length} trip${newTrips.length === 1 ? '' : 's'} and the code history`);
  } catch (err) { toast('Restore failed: ' + err.message, 4500); }
});
$('#btnWipe').addEventListener('click', async () => {
  const go = await modal('<h2>Delete all recorded data?</h2><p>This removes every trip, all sensor recordings and the code history from this device. Settings and the service planner stay. Export a backup first if you want to keep anything. This can\'t be undone.</p>',
    [{ label: 'Cancel', value: false }, { label: 'Delete everything', cls: 'danger', value: true }]);
  if (!go) return;
  try {
    await db.clearAll();
    if (rec.trip) { rec.trip.id = Date.now(); rec.buf = []; rec.count = 0; db.put('trips', rec.trip).catch(dbFail); }
  } catch (e) { dbFail(e); }
  store.set('best0100', null); localStorage.removeItem('pulse.lastClear');
  await loadTrips(); renderScanHistory(); renderMore();
  toast('All recorded data deleted');
});
async function renderDataStats() {
  try {
    const [nt, ns, nc] = await Promise.all([db.count('trips'), db.count('samples'), db.count('scans')]);
    $('#dataStats').textContent = `${nt} trip${nt === 1 ? '' : 's'} · ${num(ns)} sensor snapshots (${fmtDur(ns)} of recording) · ${nc} code scan${nc === 1 ? '' : 's'} saved on this device.`;
  } catch { $('#dataStats').textContent = 'Storage is not available in this browser, so trips cannot be saved.'; }
}

// ---------------------------------------------------------------- more / settings
function renderMore() {
  const rows = [
    ['App version', APP_VERSION],
    ['Status', S.connected ? (S.demo ? 'Demo car' : 'Connected') : 'Not connected'],
    ['Adapter', S.transport?.name], ['Bluetooth link', S.transport?.layout], ['Adapter firmware', S.elm?.version],
    ['Protocol', S.elm?.protocolName], ['VIN', S.vin], ['Calibration ID', S.cal],
    ['OBD standard', S.static.obdstd], ['Fuel type', S.static.fuelType], ['O2 sensors', S.static.o2present],
    ['Supported PIDs', S.supported.size ? S.supported.size : null],
    ['Battery (adapter)', S.voltage ? S.voltage.toFixed(1) + ' V' : null],
  ].filter(([, v]) => v !== undefined && v !== null && v !== '');
  $('#vehInfo').innerHTML = rows.map(([k, v]) => `<div>${esc(k)}</div><div class="mono" style="font-size:13px">${esc(v)}</div>`).join('');
  renderTerm();
  renderDataStats();
}
$('#setSpeed').value = settings.speedLimit;
$('#setVoice').checked = settings.voice;
$('#setWake').checked = settings.wake;
$('#setCar').value = settings.carName;
$('#carName').textContent = settings.carName;
const saveSettings = () => store.set('settings', settings);
$('#setSpeed').addEventListener('change', e => { settings.speedLimit = Math.max(30, parseInt(e.target.value) || 110); saveSettings(); });
$('#setVoice').addEventListener('change', e => { settings.voice = e.target.checked; saveSettings(); if (settings.voice) speak('Voice coach on', true); });
$('#setWake').addEventListener('change', e => { settings.wake = e.target.checked; saveSettings(); if (settings.wake && S.connected) requestWake(); else releaseWake(); });
$('#setCar').addEventListener('change', e => { settings.carName = e.target.value || 'My car'; $('#carName').textContent = settings.carName; saveSettings(); });
async function termSend() {
  const v = $('#termIn').value.trim();
  if (!v) return;
  if (!S.elm) return toast('Connect first');
  if (/^0?4$/.test(v.replace(/\s/g, ''))) return clearCodes();
  $('#termIn').value = '';
  try { await S.elm.send(v.toUpperCase(), 8000); } catch (e) { termLog(v, 'ERROR: ' + e.message); }
}
$('#termSend').addEventListener('click', termSend);
$('#termIn').addEventListener('keydown', e => { if (e.key === 'Enter') termSend(); });

// ---------------------------------------------------------------- render
function renderAll(force) {
  const now = Date.now();
  if (force || now - lastHealth > 3000) { lastHealth = now; computeHealth(); }
  if (S.view === 'dash') renderDash();
  else if (S.view === 'live') renderLive();
  else if (S.view === 'codes' && force) renderCodes();
  else if (S.view === 'health') { renderHealth(); if (force) renderMaint(); }
  else if (S.view === 'drive') renderDrive();
  else if (S.view === 'more' && force) renderMore();
  else if (S.view === 'trip' && force) renderTrip();
  if (force) { const n = S.dtc.stored.length + S.dtc.pending.length; $('#codesBadge').textContent = n; $('#codesBadge').classList.toggle('show', n > 0); }
}

initGauges();
renderAll(true);
initStorage();
if ('serviceWorker' in navigator && location.protocol === 'https:') navigator.serviceWorker.register('sw.js').catch(() => { });
if (new URLSearchParams(location.search).has('demo')) connect(true);
window.__pulse = { S, drive, health, rec, db };
