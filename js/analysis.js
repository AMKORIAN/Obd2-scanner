// Engine-health and driving-behaviour analysis.
// Heuristics are tuned for a petrol 3.3 L V6 (3MZ-FE) with an automatic gearbox,
// but they stay sensible for most petrol cars.

import { describeDTC } from './dtc.js';

export const ENGINE = { displacementL: 3.3, idleWarmMin: 600, idleWarmMax: 800, afr: 14.7, fuelDensity: 745 };

const mean = a => a.length ? a.reduce((x, y) => x + y, 0) / a.length : NaN;
const std = a => { if (a.length < 2) return 0; const m = mean(a); return Math.sqrt(mean(a.map(x => (x - m) ** 2))); };
const push = (arr, v, max) => { arr.push(v); if (arr.length > max) arr.shift(); };

// Air mass flow (g/s): MAF if present, otherwise speed-density estimate from MAP + IAT.
export function airFlow(v) {
  if (Number.isFinite(v.maf)) return v.maf;
  if (Number.isFinite(v.map) && Number.isFinite(v.rpm)) {
    const T = (Number.isFinite(v.iat) ? v.iat : 25) + 273.15;
    return (v.map * 1000 / (287.05 * T)) * (ENGINE.displacementL / 1000) * 0.85 * (v.rpm / 120) * 1000;
  }
  return NaN;
}
export function fuelLph(v) {
  if (Number.isFinite(v.fuelRate)) return v.fuelRate;
  // Deceleration fuel cut: injectors are off although air still flows.
  if (typeof v.fuelsys === 'string' && /decel/.test(v.fuelsys) && (v.speed || 0) > 10 && (v.load || 0) < 30) return 0;
  const a = airFlow(v);
  if (!Number.isFinite(a)) return NaN;
  const lambda = Number.isFinite(v.lambdaCmd) ? v.lambdaCmd : 1;
  return a * 3600 / (ENGINE.afr * lambda * ENGINE.fuelDensity);
}

// ---------------------------------------------------------------------------
// Driving coach
// ---------------------------------------------------------------------------
export const EVENT_TYPES = {
  harshAccel: { label: 'Harsh acceleration', penalty: 4, icon: '🚀', cool: 6,
    tip: 'Build speed progressively. Rapid launches burn up to 40% more fuel and wear the engine mounts, CV joints and tyres.' },
  harshBrake: { label: 'Harsh braking', penalty: 5, icon: '🛑', cool: 6,
    tip: 'Look further ahead and lift off earlier. Hard braking wears pads and rotors fast and suggests following too closely.' },
  overRev: { label: 'High RPM (over 4,500)', penalty: 3, icon: '📈', cool: 15,
    tip: 'The V6 makes plenty of torque from 3,000 to 4,000 rpm. Sustained high revs raise oil temperature and fuel use.' },
  coldRev: { label: 'Revving a cold engine', penalty: 5, icon: '🥶', cool: 30,
    tip: 'Keep under 3,000 rpm until the coolant passes 60 °C. Cold oil is thick and most engine wear happens in the first minutes.' },
  coldLoad: { label: 'Heavy throttle on a cold engine', penalty: 3, icon: '❄️', cool: 30,
    tip: 'Drive gently for the first few kilometres. There is no need to idle to warm up, just avoid big throttle openings.' },
  speeding: { label: 'Over your speed limit', penalty: 5, icon: '⚠️', cool: 60,
    tip: 'Above 100 km/h aerodynamic drag rises steeply. 110 instead of 120 km/h saves about 10–15% fuel on this SUV.' },
  longIdle: { label: 'Long idling (over 3 min)', penalty: 3, icon: '⏱️', cool: 0,
    tip: 'Idling uses about 1.5–2 L/h on this V6 and builds carbon. Switch off if you are waiting more than a minute or two.' },
  fullThrottle: { label: 'Flooring it (wide-open throttle)', penalty: 2, icon: '🔥', cool: 10,
    tip: 'At wide-open throttle the ECU runs rich for protection, which is bad for economy. Use it only when you truly need it.' },
  jerky: { label: 'Jerky throttle inputs', penalty: 1, icon: '〰️', cool: 8,
    tip: 'Smooth pedal inputs keep the gearbox from hunting between gears and make for a much nicer ride for passengers.' },
  lugging: { label: 'Labouring the engine (low RPM, high load)', penalty: 2, icon: '🐢', cool: 15,
    tip: 'Heavy load at very low RPM stresses the bearings. On hills, ease off and let the gearbox shift down.' },
};

export class DriveAnalyzer {
  constructor(settings) { this.settings = settings; this.reset(); }

  reset() {
    this.trip = {
      start: Date.now(), end: Date.now(), distKm: 0, fuelL: 0, movingS: 0, idleS: 0, maxSpeed: 0, maxRpm: 0,
      events: [], counts: {}, best0100: null, speedSum: 0,
    };
    this.speedHist = []; this.thrHist = [];
    this.last = {}; this.lastT = 0; this.idleStart = null; this.idleFlagged = false;
    this.overRevSince = null; this.speedSince = null; this.lugSince = null;
    this.launch = null;
    this.ecoS = 0;
  }

  _event(type, t, extra = {}) {
    const def = EVENT_TYPES[type];
    if (def.cool && this.last[type] && t - this.last[type] < def.cool * 1000) return null;
    this.last[type] = t;
    const e = { type, t, ...extra };
    this.trip.events.push(e);
    this.trip.counts[type] = (this.trip.counts[type] || 0) + 1;
    return e;
  }

  // values: latest decoded signals; returns list of new events
  ingest(v, t) {
    const out = [];
    if (!Number.isFinite(v.speed) || !Number.isFinite(v.rpm)) return out;
    const dt = this.lastT ? Math.min(5, (t - this.lastT) / 1000) : 0;
    this.lastT = t;
    const tr = this.trip;
    tr.end = t;
    if (v.rpm < 300) { this.idleStart = null; return out; } // engine off

    tr.distKm += v.speed * dt / 3600;
    const lph = fuelLph(v);
    if (Number.isFinite(lph)) tr.fuelL += lph * dt / 3600;
    tr.maxSpeed = Math.max(tr.maxSpeed, v.speed);
    tr.maxRpm = Math.max(tr.maxRpm, v.rpm);
    if (v.speed > 2) { tr.movingS += dt; tr.speedSum += v.speed * dt; if (v.rpm < 2500 && (v.load || 0) < 70) this.ecoS += dt; }
    else tr.idleS += dt;

    push(this.speedHist, { t, v: v.speed }, 40);
    const thr = Number.isFinite(v.pedalD) ? v.pedalD : v.throttle;
    if (Number.isFinite(thr)) push(this.thrHist, { t, v: thr }, 20);

    // acceleration over the last ~1-2.5 s
    const ref = [...this.speedHist].reverse().find(s => t - s.t >= 1000 && t - s.t <= 2500);
    if (ref) {
      const a = (v.speed - ref.v) / 3.6 / ((t - ref.t) / 1000);
      if (a > 3.0) { const e = this._event('harshAccel', t, { value: a }); if (e) out.push(e); }
      if (a < -3.5) { const e = this._event('harshBrake', t, { value: a }); if (e) out.push(e); }
    }
    // throttle jerk
    const tref = [...this.thrHist].reverse().find(s => t - s.t >= 400 && t - s.t <= 1200);
    if (tref && Number.isFinite(thr) && Math.abs(thr - tref.v) > 35) { const e = this._event('jerky', t); if (e) out.push(e); }

    const cold = Number.isFinite(v.coolant) && v.coolant < 60;
    if (cold && v.rpm > 3000) { const e = this._event('coldRev', t, { value: v.rpm }); if (e) out.push(e); }
    if (cold && (v.load || 0) > 75 && v.speed > 5) { const e = this._event('coldLoad', t); if (e) out.push(e); }

    if (v.rpm > 4500) { this.overRevSince ??= t; if (t - this.overRevSince > 1500) { const e = this._event('overRev', t, { value: v.rpm }); if (e) out.push(e); } }
    else this.overRevSince = null;

    const limit = this.settings.speedLimit || 110;
    if (v.speed > limit) { this.speedSince ??= t; if (t - this.speedSince > 8000) { const e = this._event('speeding', t, { value: v.speed }); if (e) out.push(e); } }
    else this.speedSince = null;

    if ((v.load || 0) > 90 && v.rpm > 2500) { const e = this._event('fullThrottle', t); if (e) out.push(e); }

    if (v.rpm < 1300 && (v.load || 0) > 80 && v.speed > 15) { this.lugSince ??= t; if (t - this.lugSince > 2000) { const e = this._event('lugging', t); if (e) out.push(e); } }
    else this.lugSince = null;

    if (v.speed < 1) {
      this.idleStart ??= t;
      if (!this.idleFlagged && t - this.idleStart > 180000) { this.idleFlagged = true; const e = this._event('longIdle', t); if (e) out.push(e); }
    } else { this.idleStart = null; this.idleFlagged = false; }

    // automatic 0-100 km/h timer
    if (v.speed < 1) this.launch = { t, armed: true };
    else if (this.launch && this.launch.armed && v.speed >= 100) {
      const s = (t - this.launch.t) / 1000;
      if (s > 3 && s < 40) { if (!tr.best0100 || s < tr.best0100) tr.best0100 = s; out.push({ type: 'zeroTo100', t, value: s }); }
      this.launch.armed = false;
    }
    return out;
  }

  score() {
    const tr = this.trip;
    let pen = 0;
    for (const [k, n] of Object.entries(tr.counts)) pen += EVENT_TYPES[k].penalty * n;
    const exposure = Math.max(1, tr.distKm / 8);
    let s = 100 - pen / Math.sqrt(exposure);
    if (tr.movingS > 120 && this.ecoS / tr.movingS > 0.8) s += 2;
    s = Math.round(Math.max(0, Math.min(100, s)));
    return s;
  }

  summary() {
    const tr = this.trip;
    const score = this.score();
    const issues = Object.entries(tr.counts).map(([k, n]) => ({ type: k, count: n, ...EVENT_TYPES[k], impact: EVENT_TYPES[k].penalty * n }))
      .sort((a, b) => b.impact - a.impact);
    const good = [];
    if (tr.distKm > 1) {
      if (!tr.counts.harshBrake) good.push('Smooth, well-anticipated braking');
      if (!tr.counts.harshAccel && !tr.counts.fullThrottle) good.push('Progressive acceleration');
      if (!tr.counts.speeding) good.push('Kept to your speed limit');
      if (!tr.counts.coldRev && !tr.counts.coldLoad) good.push('Gentle with the engine while it warmed up');
      if (!tr.counts.overRev) good.push('Stayed out of the high-RPM zone');
      if (tr.movingS > 60 && this.ecoS / tr.movingS > 0.75) good.push('Spent most of the drive in the efficient RPM band');
    }
    const avgSpeed = tr.movingS ? tr.speedSum / tr.movingS : 0;
    const economy = tr.distKm > 0.3 ? tr.fuelL / tr.distKm * 100 : null;
    return {
      score, grade: grade(score), issues, good, distKm: tr.distKm, fuelL: tr.fuelL, economy, avgSpeed,
      maxSpeed: tr.maxSpeed, maxRpm: tr.maxRpm, durS: (tr.end - tr.start) / 1000, idleS: tr.idleS, movingS: tr.movingS,
      idlePct: (tr.idleS + tr.movingS) ? tr.idleS / (tr.idleS + tr.movingS) * 100 : 0,
      ecoPct: tr.movingS ? this.ecoS / tr.movingS * 100 : 0, best0100: tr.best0100, start: tr.start, end: tr.end, counts: { ...tr.counts },
    };
  }
}

export function grade(s) {
  return s >= 93 ? 'A+' : s >= 85 ? 'A' : s >= 77 ? 'B' : s >= 68 ? 'C' : s >= 55 ? 'D' : 'F';
}

// ---------------------------------------------------------------------------
// Engine health
// ---------------------------------------------------------------------------
export class HealthAnalyzer {
  constructor() { this.reset(); }
  reset() {
    this.start = Date.now();
    this.trim1 = []; this.trim2 = []; this.ltft1 = []; this.ltft2 = [];
    this.trimHigh1 = []; this.trimIdle1 = []; this.trimHigh2 = []; this.trimIdle2 = [];
    this.idleRpm = []; this.idleMaf = []; this.idleLoad = [];
    this.volts = []; this.coolantMax = -99; this.coolantFirst = null; this.warmAt = null; this.runSeconds = 0;
    this.rearO2 = [[], []]; this.iatDelta = [];
    this.lastT = 0; this.restVolts = null;
  }

  ingest(v, t) {
    const dt = this.lastT ? Math.min(5, (t - this.lastT) / 1000) : 0;
    this.lastT = t;
    if (Number.isFinite(v.volts) && Number.isFinite(v.rpm)) {
      if (v.rpm > 500) push(this.volts, v.volts, 600); else this.restVolts = v.volts;
    }
    if (!Number.isFinite(v.rpm) || v.rpm < 400) return;
    this.runSeconds += dt;
    if (Number.isFinite(v.coolant)) {
      if (this.coolantFirst === null) this.coolantFirst = v.coolant;
      this.coolantMax = Math.max(this.coolantMax, v.coolant);
      if (this.warmAt === null && v.coolant >= 75) this.warmAt = this.runSeconds;
    }
    const warm = Number.isFinite(v.coolant) && v.coolant >= 75;
    const closed = typeof v.fuelsys !== 'string' || /^Closed/.test(v.fuelsys);
    const idle = Number.isFinite(v.speed) && v.speed < 1;
    if (idle) this.stoppedSince ??= t; else this.stoppedSince = null;
    const settledIdle = idle && t - this.stoppedSince > 4000 && v.rpm < 1300;
    if (warm && closed) {
      if (Number.isFinite(v.stft1) && Number.isFinite(v.ltft1)) {
        const tt = v.stft1 + v.ltft1; push(this.trim1, tt, 2000); push(this.ltft1, v.ltft1, 2000);
        push(idle ? this.trimIdle1 : (v.rpm > 2000 ? this.trimHigh1 : []), tt, 800);
      }
      if (Number.isFinite(v.stft2) && Number.isFinite(v.ltft2)) {
        const tt = v.stft2 + v.ltft2; push(this.trim2, tt, 2000); push(this.ltft2, v.ltft2, 2000);
        push(idle ? this.trimIdle2 : (v.rpm > 2000 ? this.trimHigh2 : []), tt, 800);
      }
    }
    if (warm && settledIdle) {
      push(this.idleRpm, v.rpm, 600);
      if (Number.isFinite(v.maf)) push(this.idleMaf, v.maf, 600);
      if (Number.isFinite(v.load)) push(this.idleLoad, v.load, 600);
    }
    if (warm && Number.isFinite(v.speed) && v.speed > 40) {
      // only steady cruising in closed loop: decel fuel cut drives the rear O2 to ~0 V and would look like a bad cat
      if (closed && (v.load || 0) > 18) {
        if (Number.isFinite(v.o2v1)) push(this.rearO2[0], v.o2v1, 400);
        if (Number.isFinite(v.o2v5)) push(this.rearO2[1], v.o2v5, 400);
      }
      if (Number.isFinite(v.iat) && Number.isFinite(v.ambient)) push(this.iatDelta, v.iat - v.ambient, 400);
    }
  }

  evaluate(ctx) {
    // ctx: { stored, pending, permanent, monitors, voltage }
    const F = [];
    const add = (system, sev, title, detail, advice, deduct) => F.push({ system, sev, title, detail, advice, deduct });

    // --- Fault codes
    const stored = ctx.stored || [], pending = ctx.pending || [];
    if (ctx.scanned) {
      const sevPts = { 1: 8, 2: 12, 3: 20 };
      const pts = stored.reduce((a, c) => a + sevPts[describeDTC(c).severity], 0);
      if (stored.length) add('Fault codes', 'crit', `${stored.length} stored trouble code${stored.length > 1 ? 's' : ''}`, stored.join(', '), 'Open the Codes tab for causes and fixes. Clear the codes only after a repair, then drive to confirm they stay away.', Math.min(35, pts));
      if (pending.length) add('Fault codes', 'warn', `${pending.length} pending code${pending.length > 1 ? 's' : ''}`, pending.join(', '), 'Pending codes are faults the ECU has seen once. They become stored if seen again on the next drive.', Math.min(15, pending.length * 5));
      if (ctx.monitors && ctx.monitors.mil) add('Fault codes', 'crit', 'Check-engine light is ON', '', 'Fix the stored codes. Driving with the light on hides any new fault.', 5);
      if (!stored.length && !pending.length) add('Fault codes', 'ok', 'No trouble codes', '', '', 0);
    } else add('Fault codes', 'info', 'Codes not scanned yet', '', 'Open the Codes tab and press Scan.', 0);

    // --- Readiness
    if (ctx.monitors) {
      const inc = ctx.monitors.monitors.filter(m => !m.complete).map(m => m.name);
      if (inc.length) add('Emissions', 'info', `${inc.length} readiness monitor${inc.length > 1 ? 's' : ''} incomplete`, inc.join(', '), 'Normal right after clearing codes or a battery change. They complete after a few days of mixed city and highway driving. A roadworthy or emissions test may fail until they do.', 0);
      else add('Emissions', 'ok', 'All readiness monitors complete', '', '', 0);
    }

    // --- Fuel trims
    const t1 = mean(this.trim1), t2 = mean(this.trim2);
    const enough = this.trim1.length > 40;
    if (enough) {
      for (const [bank, tt, idle, high] of [[1, t1, this.trimIdle1, this.trimHigh1], [2, t2, this.trimIdle2, this.trimHigh2]]) {
        if (!Number.isFinite(tt)) continue;
        const a = Math.abs(tt);
        const lean = tt > 0;
        const mi = mean(idle), mh = mean(high);
        let hint = '';
        if (lean && idle.length > 20 && high.length > 20) {
          hint = mi - mh > 6 ? ' Trim is much higher at idle than at speed, a classic sign of a vacuum leak.' : (mh > mi + 4 ? ' Trim rises with load, pointing at fuel delivery (pump, filter, injectors) or a dirty MAF.' : '');
        }
        if (a > 20) add('Fuel & air', 'crit', `Bank ${bank} running very ${lean ? 'lean' : 'rich'} (${fmtS(tt)}%)`, `The ECU is ${lean ? 'adding' : 'removing'} ${a.toFixed(0)}% fuel to compensate.${hint}`, lean ? 'Check for vacuum leaks (PCV hose, intake gasket), clean the MAF and test fuel pressure.' : 'Check for leaking injectors, fuel pressure and the A/F sensor.', 22);
        else if (a > 10) add('Fuel & air', 'warn', `Bank ${bank} running ${lean ? 'lean' : 'rich'} (${fmtS(tt)}%)`, `Total fuel trim is outside the ideal ±10% window.${hint}`, lean ? 'Start with a MAF clean and a vacuum hose check. Expect P0171/P0174 if this gets worse.' : 'Check the air filter, injectors and the A/F sensor.', 10);
        else add('Fuel & air', 'ok', `Bank ${bank} fuel trim healthy (${fmtS(tt)}%)`, '', '', 0);
      }
      if (Number.isFinite(t1) && Number.isFinite(t2) && Math.abs(t1 - t2) > 8) add('Fuel & air', 'warn', 'Bank-to-bank fuel trim imbalance', `Bank 1 ${fmtS(t1)}% vs bank 2 ${fmtS(t2)}%.`, 'A difference this large points at one bank only: an intake runner gasket, an injector or the A/F sensor on the worse bank.', 6);
    } else add('Fuel & air', 'info', 'Collecting fuel trim data', `Needs a warm engine (75 °C+) in closed loop. ${this.trim1.length}/40 samples.`, '', 0);

    // --- MAF sanity at idle
    if (this.idleMaf.length > 20) {
      const m = mean(this.idleMaf);
      const lo = ENGINE.displacementL * 0.65, hi = ENGINE.displacementL * 1.6;
      if (m < lo) add('Fuel & air', 'warn', `Low airflow reading at idle (${m.toFixed(1)} g/s)`, `A healthy ${ENGINE.displacementL} L engine usually reads about ${lo.toFixed(1)}–${hi.toFixed(1)} g/s at warm idle.`, 'A dirty MAF under-reads airflow. Clean it with MAF cleaner (CRC or similar) and check the air box for leaks after the sensor.', 6);
      else if (m > hi) add('Fuel & air', 'info', `High airflow at idle (${m.toFixed(1)} g/s)`, 'Could be accessory load (A/C, headlights) or a high idle.', '', 0);
      else add('Fuel & air', 'ok', `Airflow at idle normal (${m.toFixed(1)} g/s)`, '', '', 0);
    }

    // --- Idle quality
    if (this.idleRpm.length > 30) {
      const m = mean(this.idleRpm), s = std(this.idleRpm);
      if (s > 60) add('Ignition & idle', 'warn', `Unstable idle (±${s.toFixed(0)} rpm)`, `Average ${m.toFixed(0)} rpm.`, 'Rough idle often comes from worn spark plugs, a weak coil, a vacuum leak or a dirty throttle body. Plugs on this V6 are due about every 100,000 km.', 10);
      else add('Ignition & idle', 'ok', `Smooth idle (${m.toFixed(0)} ±${s.toFixed(0)} rpm)`, '', '', 0);
      if (m > ENGINE.idleWarmMax + 100) add('Ignition & idle', 'warn', `High warm idle (${m.toFixed(0)} rpm)`, `Expected about ${ENGINE.idleWarmMin}–${ENGINE.idleWarmMax} rpm when warm, with no A/C.`, 'Check for vacuum leaks and clean the throttle body.', 5);
      if (m < ENGINE.idleWarmMin - 80) add('Ignition & idle', 'warn', `Low idle (${m.toFixed(0)} rpm)`, '', 'Clean the throttle body and check the idle airflow. A low idle can stall the engine at the lights.', 5);
      const l = mean(this.idleLoad);
      if (Number.isFinite(l) && l > 38) add('Ignition & idle', 'info', `High load at idle (${l.toFixed(0)}%)`, 'Usually the A/C compressor, power steering or electrical load.', 'If the A/C was off, check for a dragging accessory or a slipping belt.', 0);
    } else add('Ignition & idle', 'info', 'Collecting idle data', 'Let the warm engine idle for about 30 s (in P or at the lights).', '', 0);

    // --- Cooling
    if (this.coolantMax > -99) {
      if (this.coolantMax >= 110) add('Cooling', 'crit', `Engine overheating (${this.coolantMax.toFixed(0)} °C)`, 'Normal operating temperature is about 85–98 °C.', 'Stop safely and let it cool. Check the coolant level (only when cold), the radiator fans, water pump and hoses. Continued overheating can warp the aluminium heads.', 35);
      else if (this.coolantMax >= 105) add('Cooling', 'warn', `Running hot (${this.coolantMax.toFixed(0)} °C peak)`, '', 'Check the coolant level and that both radiator fans run when the A/C is on.', 12);
      else if (this.warmAt === null && this.runSeconds > 900 && this.coolantMax < 70) add('Cooling', 'warn', 'Engine not reaching operating temperature', `Only ${this.coolantMax.toFixed(0)} °C after ${(this.runSeconds / 60).toFixed(0)} min.`, 'The thermostat is probably stuck open (P0128 may follow). This hurts fuel economy and engine life.', 10);
      else if (this.warmAt !== null) add('Cooling', 'ok', `Cooling normal (peak ${this.coolantMax.toFixed(0)} °C)`, `Warmed up in ${fmtDur(this.warmAt)}.`, '', 0);
      else add('Cooling', 'info', `Warming up (${this.coolantMax.toFixed(0)} °C)`, '', '', 0);
    }

    // --- Electrical
    const vRun = this.volts.length > 5 ? mean(this.volts) : null;
    if (vRun) {
      if (vRun < 13.0) add('Electrical', 'crit', `Low charging voltage (${vRun.toFixed(2)} V)`, 'With the engine running the alternator should give 13.5–14.7 V.', 'Have the alternator and battery load-tested. Check the battery terminals and the drive belt.', 18);
      else if (vRun < 13.4) add('Electrical', 'warn', `Weak charging voltage (${vRun.toFixed(2)} V)`, '', 'Check the battery terminals for corrosion and test the alternator output.', 8);
      else if (vRun > 15.0) add('Electrical', 'crit', `Over-charging (${vRun.toFixed(2)} V)`, '', 'The voltage regulator may be failing, which can boil the battery. Get the alternator checked.', 15);
      else add('Electrical', 'ok', `Charging system healthy (${vRun.toFixed(2)} V)`, '', '', 0);
    }
    const rest = this.restVolts;
    if (rest) {
      if (rest < 12.2) add('Electrical', 'warn', `Battery low at rest (${rest.toFixed(2)} V)`, 'A healthy, charged battery rests at about 12.5–12.8 V.', 'Charge it and have it load-tested. Batteries over 4–5 years old often fail without warning.', 8);
      else add('Electrical', 'ok', `Battery resting voltage OK (${rest.toFixed(2)} V)`, '', '', 0);
    }

    // --- Catalyst (rear O2 activity)
    for (const [i, arr] of this.rearO2.entries()) {
      if (arr.length < 90) continue;
      const s = std(arr);
      if (s > 0.15) add('Emissions', 'warn', `Bank ${i + 1} catalytic converter may be weak`, `The rear O2 sensor is fluctuating a lot (σ ${s.toFixed(2)} V). A healthy cat keeps it steady.`, 'Fix any misfire or fuel-trim issue first. A P0420/P0430 code will follow if efficiency keeps dropping.', 8);
      else add('Emissions', 'ok', `Bank ${i + 1} catalyst looks efficient`, '', '', 0);
    }
    if (this.iatDelta.length > 60 && mean(this.iatDelta) > 25) add('Fuel & air', 'info', 'Intake air much hotter than outside', `+${mean(this.iatDelta).toFixed(0)} °C above ambient at speed.`, 'Hot intake air costs power. Check that the air intake snorkel is connected and the air box is sealed.', 0);

    // --- Scoring
    const systems = ['Fault codes', 'Fuel & air', 'Ignition & idle', 'Cooling', 'Electrical', 'Emissions'];
    const sub = {};
    for (const s of systems) {
      const items = F.filter(f => f.system === s);
      const d = items.reduce((x, f) => x + f.deduct, 0);
      sub[s] = items.length && items.some(f => f.sev !== 'info') ? Math.max(0, 100 - d * 2) : null;
    }
    const total = F.reduce((x, f) => x + f.deduct, 0);
    const score = Math.max(0, Math.min(100, Math.round(100 - total)));
    const order = { crit: 0, warn: 1, info: 2, ok: 3 };
    F.sort((a, b) => order[a.sev] - order[b.sev] || b.deduct - a.deduct);
    const confidence = Math.min(1, (this.trim1.length / 40 + this.idleRpm.length / 30 + (this.warmAt !== null ? 1 : 0) + (ctx.scanned ? 1 : 0)) / 4);
    return { score, grade: grade(score), sub, findings: F, confidence };
  }
}

const fmtS = v => (v > 0 ? '+' : '') + v.toFixed(1);
export function fmtDur(s) {
  s = Math.round(s);
  const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), ss = s % 60;
  return h ? `${h}h ${m}m` : m ? `${m}m ${ss}s` : `${ss}s`;
}
