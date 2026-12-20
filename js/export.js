// Export helpers: CSV, SVG charts, a self-contained HTML report, and a tiny ZIP writer.

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const csvCell = v => {
  if (v === null || v === undefined) return '';
  if (typeof v === 'number') return Number.isFinite(v) ? String(+v.toFixed(4)) : '';
  const s = String(v);
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
export const toCSV = (header, rows) => '\ufeff' + [header, ...rows].map(r => r.map(csvCell).join(',')).join('\r\n');
const localTime = t => new Date(t).toLocaleString();
const isoLocal = t => { const d = new Date(t); const p = n => String(n).padStart(2, '0'); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
export const fileStamp = t => isoLocal(t).replace(/[: ]/g, '-');

// samples: [{t, v:{key:number}}]; meta(k) -> {name, unit}
export function samplesCSV(samples, meta) {
  const keys = [...new Set(samples.flatMap(s => Object.keys(s.v)))].sort();
  const header = ['time', 'seconds', ...keys.map(k => { const m = meta(k); return m.unit ? `${m.name} (${m.unit})` : m.name; })];
  const t0 = samples.length ? samples[0].t : 0;
  return toCSV(header, samples.map(s => [isoLocal(s.t), ((s.t - t0) / 1000).toFixed(1), ...keys.map(k => s.v[k])]));
}

// ---------------------------------------------------------------- SVG charts
export function svgChart(points, { title = '', unit = '', color = '#2d7ff9', width = 720, height = 180, t0, t1 } = {}) {
  const pts = points.filter(p => Number.isFinite(p[1]));
  if (pts.length < 2) return '';
  const step = Math.max(1, Math.ceil(pts.length / 600));
  const ds = pts.filter((_, i) => i % step === 0);
  t0 ??= pts[0][0]; t1 ??= pts[pts.length - 1][0];
  let mn = Infinity, mx = -Infinity;
  for (const [, v] of pts) { mn = Math.min(mn, v); mx = Math.max(mx, v); }
  if (mx - mn < 1e-6) { mx += 1; mn -= 1; }
  const L = 46, R = 10, T = 24, B = 22, W = width - L - R, H = height - T - B;
  const x = t => L + (t - t0) / Math.max(1, t1 - t0) * W;
  const y = v => T + H - (v - mn) / (mx - mn) * H;
  const avg = pts.reduce((a, p) => a + p[1], 0) / pts.length;
  const fmt = v => Math.abs(v) >= 100 ? v.toFixed(0) : Math.abs(v) >= 10 ? v.toFixed(1) : v.toFixed(2);
  const dur = (t1 - t0) / 60000;
  const ticks = [0, 0.25, 0.5, 0.75, 1].map(f => `<text x="${L + f * W}" y="${height - 6}" font-size="10" text-anchor="middle" fill="#7a8899">${dur >= 2 ? (dur * f).toFixed(0) + ' min' : (dur * 60 * f).toFixed(0) + ' s'}</text>`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="100%" style="max-width:${width}px;display:block">
<text x="${L}" y="15" font-size="12" font-weight="600" fill="#1d2633">${esc(title)}${unit ? ` (${esc(unit)})` : ''}</text>
<text x="${width - R}" y="15" font-size="11" text-anchor="end" fill="#7a8899">min ${fmt(Math.min(...pts.map(p => p[1])))} · avg ${fmt(avg)} · max ${fmt(Math.max(...pts.map(p => p[1])))}</text>
<rect x="${L}" y="${T}" width="${W}" height="${H}" fill="#f6f8fb" stroke="#e3e8ef"/>
${[0, 0.5, 1].map(f => `<line x1="${L}" x2="${L + W}" y1="${T + H * f}" y2="${T + H * f}" stroke="#e3e8ef"/><text x="${L - 4}" y="${T + H * f + 3}" font-size="10" text-anchor="end" fill="#7a8899">${fmt(mx - (mx - mn) * f)}</text>`).join('')}
<polyline fill="none" stroke="${color}" stroke-width="1.6" stroke-linejoin="round" points="${ds.map(([t, v]) => `${x(t).toFixed(1)},${y(v).toFixed(1)}`).join(' ')}"/>
${ticks}</svg>`;
}

// ---------------------------------------------------------------- HTML report
const CHART_KEYS = ['speed', 'rpm', 'coolant', 'load', 'throttle', 'maf', 'stft1', 'ltft1', 'stft2', 'ltft2', 'volts', 'iat', 'timing', 'economy', 'fuelLph', 'o2v1', 'o2v5'];
const COLORS = ['#2d7ff9', '#e8590c', '#2b8a3e', '#7048e8', '#c2255c', '#0b7285'];

export function buildReport({ vehicle, health, dtc, scans, trips, tripSamples, live, liveKeys, meta, generated = Date.now() }) {
  const sevColor = { crit: '#e03131', warn: '#f08c00', info: '#1c7ed6', ok: '#2b8a3e' };
  const chartsFor = (series, keys, t0, t1) => keys.filter(k => series[k] && series[k].length > 1)
    .map((k, i) => svgChart(series[k], { title: meta(k).name, unit: meta(k).unit, color: COLORS[i % COLORS.length], t0, t1 })).join('');
  const seriesFromSamples = samples => {
    const s = {};
    for (const smp of samples) for (const [k, v] of Object.entries(smp.v)) (s[k] ||= []).push([smp.t, v]);
    return s;
  };
  const fmtNum = (v, d = 1) => Number.isFinite(v) ? v.toFixed(d) : '–';
  const fmtDur = s => { s = Math.round(s || 0); const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60); return h ? `${h} h ${m} min` : m ? `${m} min ${s % 60} s` : `${s} s`; };

  let html = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Pulse OBD report · ${esc(vehicle.name)}</title>
<style>body{font:14px/1.5 -apple-system,Segoe UI,Roboto,sans-serif;color:#1d2633;max-width:900px;margin:0 auto;padding:24px;background:#fff}
h1{font-size:24px;margin:0}h2{font-size:18px;margin:32px 0 10px;padding-bottom:6px;border-bottom:2px solid #e3e8ef}h3{font-size:15px;margin:22px 0 8px}
table{border-collapse:collapse;width:100%;margin:6px 0 12px;font-size:13px}th,td{text-align:left;padding:6px 8px;border-bottom:1px solid #e3e8ef;vertical-align:top}th{background:#f6f8fb;font-weight:600}
.muted{color:#6b7a8c}.pill{display:inline-block;padding:1px 8px;border-radius:99px;font-size:12px;font-weight:600;background:#eef2f7}
.score{font-size:30px;font-weight:800}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:8px}
.box{border:1px solid #e3e8ef;border-radius:10px;padding:10px}.box .k{font-size:12px;color:#6b7a8c}.box .v{font-size:18px;font-weight:700}
.trip{page-break-inside:avoid;border:1px solid #e3e8ef;border-radius:12px;padding:14px;margin:14px 0}
@media print{h2{page-break-after:avoid}.trip{break-inside:avoid}}</style></head><body>
<h1>Pulse OBD vehicle report</h1>
<div class="muted">${esc(vehicle.name)}${vehicle.vin ? ' · VIN ' + esc(vehicle.vin) : ''}${vehicle.protocol ? ' · ' + esc(vehicle.protocol) : ''}<br>Generated ${esc(localTime(generated))}</div>`;

  // Health
  if (health) {
    html += `<h2>Engine health</h2><div class="score">${health.score}/100 <span class="pill">${esc(health.grade)}</span></div>
<table><tr><th>System</th><th>Score</th></tr>${Object.entries(health.sub).map(([k, v]) => `<tr><td>${esc(k)}</td><td>${v === null ? '<span class="muted">no data</span>' : v}</td></tr>`).join('')}</table>
<table><tr><th>Status</th><th>Finding</th><th>Advice</th></tr>${health.findings.map(f => `<tr><td><b style="color:${sevColor[f.sev]}">${f.sev.toUpperCase()}</b></td><td>${esc(f.title)}${f.detail ? `<div class="muted">${esc(f.detail)}</div>` : ''}</td><td>${esc(f.advice || '')}</td></tr>`).join('')}</table>`;
  }

  // Codes
  html += `<h2>Trouble codes</h2>`;
  const codeRows = [];
  for (const [type, list] of Object.entries(dtc.current || {})) for (const c of list) codeRows.push([c, type]);
  html += codeRows.length ? `<table><tr><th>Code</th><th>Type</th><th>Description</th><th>Suggested fix</th></tr>${codeRows.map(([c, type]) => { const d = dtc.describe(c); return `<tr><td><b>${esc(c)}</b></td><td>${esc(type)}</td><td>${esc(d.title)}</td><td>${esc(d.fix)}</td></tr>`; }).join('')}</table>`
    : `<p class="muted">${dtc.scanned ? 'No trouble codes at the last scan.' : 'Not scanned in this session.'}</p>`;
  if (scans.length) {
    html += `<h3>Scan history</h3><table><tr><th>Date</th><th>Action</th><th>Stored</th><th>Pending</th><th>Permanent</th></tr>${scans.map(s => `<tr><td>${esc(localTime(s.t))}</td><td>${s.type === 'clear' ? 'Cleared codes' : 'Scan'}${s.demo ? ' (demo)' : ''}</td><td>${esc((s.stored || []).join(', ') || '–')}</td><td>${esc((s.pending || []).join(', ') || '–')}</td><td>${esc((s.permanent || []).join(', ') || '–')}</td></tr>`).join('')}</table>`;
  }

  // Trips
  html += `<h2>Trips (${trips.length})</h2>`;
  if (trips.length) {
    html += `<table><tr><th>Date</th><th>Distance</th><th>Time</th><th>Score</th><th>Economy</th><th>Main issues</th></tr>${trips.map(t => `<tr><td>${esc(localTime(t.start))}${t.demo ? ' <span class="pill">demo</span>' : ''}</td><td>${fmtNum(t.distKm)} km</td><td>${fmtDur(t.durS)}</td><td>${t.score ?? '–'} ${esc(t.grade || '')}</td><td>${t.economy ? fmtNum(t.economy) + ' L/100km' : '–'}</td><td>${esc(Object.entries(t.counts || {}).map(([k, n]) => `${meta.event(k)} ×${n}`).join(', ') || '–')}</td></tr>`).join('')}</table>`;
    for (const t of trips) {
      const samples = tripSamples[t.id];
      html += `<div class="trip"><h3>Trip · ${esc(localTime(t.start))}${t.demo ? ' (demo)' : ''}</h3>
<div class="grid">${[['Score', `${t.score ?? '–'} ${t.grade || ''}`], ['Distance', fmtNum(t.distKm) + ' km'], ['Time', fmtDur(t.durS)], ['Avg speed', fmtNum(t.avgSpeed, 0) + ' km/h'], ['Max speed', fmtNum(t.maxSpeed, 0) + ' km/h'], ['Fuel used', fmtNum(t.fuelL, 2) + ' L'], ['Economy', t.economy ? fmtNum(t.economy) + ' L/100km' : '–'], ['Max RPM', fmtNum(t.maxRpm, 0)], ['Idle', fmtNum(t.idlePct, 0) + ' %'], ['Engine health', t.health ?? '–']].map(([k, v]) => `<div class="box"><div class="k">${k}</div><div class="v">${esc(v)}</div></div>`).join('')}</div>`;
      if (t.events && t.events.length) html += `<h3>Driving events</h3><table><tr><th>Time</th><th>Event</th></tr>${t.events.map(e => `<tr><td>${esc(new Date(e.t).toLocaleTimeString())}</td><td>${esc(meta.event(e.type))}${Number.isFinite(e.value) ? ' · ' + fmtNum(e.value, Math.abs(e.value) >= 100 ? 0 : 1) : ''}</td></tr>`).join('')}</table>`;
      if (t.codes && (t.codes.stored?.length || t.codes.pending?.length)) html += `<p><b>Codes during this trip:</b> ${esc([...(t.codes.stored || []), ...(t.codes.pending || []).map(c => c + ' (pending)')].join(', '))}</p>`;
      if (samples && samples.length > 1) html += `<h3>Sensor charts</h3>` + chartsFor(seriesFromSamples(samples), CHART_KEYS, samples[0].t, samples[samples.length - 1].t);
      else html += `<p class="muted">No sensor recording stored for this trip.</p>`;
      html += `</div>`;
    }
  } else html += `<p class="muted">No trips recorded yet.</p>`;

  // Live session
  if (live && Object.keys(live).length) {
    const keys = [...new Set([...(liveKeys || []), ...CHART_KEYS])];
    html += `<h2>Live session charts</h2><p class="muted">The current connection's recent history.</p>` + chartsFor(live, keys);
  }
  html += `<p class="muted" style="margin-top:30px">Health scores and driving ratings are heuristics, not a mechanic's diagnosis.</p></body></html>`;
  return html;
}

// ---------------------------------------------------------------- ZIP (store, no compression)
const CRC_TABLE = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
function crc32(buf) { let c = 0xFFFFFFFF; for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xFF] ^ (c >>> 8); return (c ^ 0xFFFFFFFF) >>> 0; }

export function makeZip(files) {
  const enc = new TextEncoder();
  const parts = [], central = [];
  let offset = 0;
  const now = new Date();
  const dosTime = (now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1);
  const dosDate = ((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate();
  for (const f of files) {
    const name = enc.encode(f.name);
    const data = typeof f.data === 'string' ? enc.encode(f.data) : f.data;
    const crc = crc32(data);
    const lh = new DataView(new ArrayBuffer(30));
    lh.setUint32(0, 0x04034b50, true); lh.setUint16(4, 20, true); lh.setUint16(6, 0x0800, true); lh.setUint16(8, 0, true);
    lh.setUint16(10, dosTime, true); lh.setUint16(12, dosDate, true); lh.setUint32(14, crc, true);
    lh.setUint32(18, data.length, true); lh.setUint32(22, data.length, true); lh.setUint16(26, name.length, true); lh.setUint16(28, 0, true);
    parts.push(new Uint8Array(lh.buffer), name, data);
    const ch = new DataView(new ArrayBuffer(46));
    ch.setUint32(0, 0x02014b50, true); ch.setUint16(4, 20, true); ch.setUint16(6, 20, true); ch.setUint16(8, 0x0800, true); ch.setUint16(10, 0, true);
    ch.setUint16(12, dosTime, true); ch.setUint16(14, dosDate, true); ch.setUint32(16, crc, true);
    ch.setUint32(20, data.length, true); ch.setUint32(24, data.length, true); ch.setUint16(28, name.length, true);
    ch.setUint32(42, offset, true);
    central.push(new Uint8Array(ch.buffer), name);
    offset += 30 + name.length + data.length;
  }
  const cdSize = central.reduce((a, b) => a + b.length, 0);
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true); end.setUint16(8, files.length, true); end.setUint16(10, files.length, true);
  end.setUint32(12, cdSize, true); end.setUint32(16, offset, true);
  return new Blob([...parts, ...central, new Uint8Array(end.buffer)], { type: 'application/zip' });
}

// ---------------------------------------------------------------- save a file
export async function saveFile(blob, name) {
  const file = new File([blob], name, { type: blob.type });
  const touch = matchMedia('(pointer: coarse)').matches;
  if (touch && navigator.canShare && navigator.canShare({ files: [file] })) {
    try { await navigator.share({ files: [file], title: name }); return true; } catch (e) { if (e.name === 'AbortError') return false; }
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(file); a.download = name;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 10000);
  return true;
}
