// Demo car: an ELM327 + engine simulator modelled loosely on a 3.3 L V6 SUV
// with a 5-speed automatic. It implements the same interface as BleTransport,
// so the whole app (parser, analysers, UI) runs exactly as it would on the car.
import { hex2 } from './pids.js';

const DRIVE = [ // [seconds, target km/h, accel m/s², note]
  [25, 0, 0], [2, 0, 0, 'coldrev'], [10, 0, 0], [14, 50, 1.6], [25, 55, 1], [6, 0, 2.5], [8, 0, 0],
  [9, 100, 3.8], [35, 115, 1], [20, 100, 1], [4, 30, 4.5], [12, 60, 1.5], [25, 60, 1],
  [8, 0, 2], [200, 0, 0], [15, 80, 2.2], [40, 80, 1], [10, 0, 1.6], [10, 0, 0],
];
const GEARS = [3.94, 2.19, 1.41, 1.02, 0.74];
const FINAL = 3.33, TYRE_M = 2.24; // final drive, tyre circumference (m)

function encodeDTCs(list) {
  const out = [];
  for (const c of list) {
    const t = 'PCBU'.indexOf(c[0]);
    out.push((t << 6) | (parseInt(c[1], 16) << 4) | parseInt(c[2], 16), parseInt(c.slice(3), 16));
  }
  return out;
}

export class SimTransport {
  constructor() {
    this.onData = null; this.onDisconnect = null; this.name = 'Demo Kluger (simulated)';
    this.stored = ['P0171', 'P0420']; this.pending = ['P0442']; this.permanent = ['P0420'];
    this.clearedAt = 0; this.mil = true;
    this.s = { t: 0, speed: 0, rpm: 0, coolant: 24, iat: 28, ambient: 24, throttle: 15, load: 0, maf: 0, map: 101,
      gear: 0, fuel: 62, runtime: 0, cat: 120, o2phase: 0, ltft1: 11.7, ltft2: 3.9, stft1: 0, stft2: 0, distClr: 1843, warmups: 37 };
    this.seg = 0; this.segT = 0;
    this.freeze = null;
  }

  async connect() {
    this.timer = setInterval(() => this.step(0.1), 100);
  }
  async disconnect() { clearInterval(this.timer); this.onDisconnect && this.onDisconnect(); }

  step(dt) {
    const s = this.s;
    s.t += dt; s.runtime += dt;
    this.segT += dt;
    let [dur, target, acc, note] = DRIVE[this.seg];
    if (this.segT > dur) { this.seg = (this.seg + 1) % DRIVE.length; this.segT = 0;[dur, target, acc, note] = DRIVE[this.seg]; }
    const prev = s.speed;
    const dv = target - s.speed;
    const maxDv = Math.max(acc, 0.8) * 3.6 * dt;
    s.speed = Math.max(0, s.speed + Math.max(-maxDv, Math.min(maxDv, dv)));
    const a = (s.speed - prev) / 3.6 / dt;
    // gear selection
    const ms = s.speed / 3.6;
    let gear = 0;
    const up = [0, 18, 33, 50, 68];
    for (let g = 0; g < 5; g++) if (s.speed > up[g] + (a > 2 ? 12 : 0)) gear = g;
    s.gear = gear;
    const wheelRps = ms / TYRE_M;
    const idle = s.coolant < 60 ? 1050 - s.coolant * 4 : 700;
    let rpm = Math.max(idle, wheelRps * GEARS[gear] * FINAL * 60 * (s.speed < 12 ? 1.25 : 1));
    if (note === 'coldrev') rpm = 3600;
    s.rpm += (rpm - s.rpm) * Math.min(1, dt * 4) + (Math.random() - 0.5) * 18;
    // throttle demand
    const drag = 0.012 * ms * ms + 0.15 * ms;
    let thr = 14 + Math.max(0, a) * 15 + drag * 0.9 + (note === 'coldrev' ? 25 : 0);
    if (a < -0.3) thr = 13;
    thr = Math.min(88, thr);
    s.throttle += (thr - s.throttle) * Math.min(1, dt * 6);
    const loadT = Math.min(100, 18 + (s.throttle - 14) * 1.25 + (a > 0 ? a * 6 : 0));
    s.load += (Math.max(12, a < -0.3 ? 8 : loadT) - s.load) * Math.min(1, dt * 5);
    s.map = Math.min(100, 25 + s.load * 0.78);
    s.maf = Math.max(1.8, (s.rpm / 120) * (s.map * 1000 / (287.05 * (s.iat + 273.15))) * 0.0033 * (0.45 + s.load / 250) * 1000) * (1 - 0.08); // slightly under-reading MAF
    // temperatures
    s.coolant += (s.coolant < 88 ? 0.35 + s.load / 250 : (89 + s.load / 25 - s.coolant) * 0.05) * dt * 3;
    s.iat += ((s.speed < 5 ? 42 : 30) - s.iat) * dt * 0.02;
    s.cat += ((s.coolant < 60 ? 300 : 480 + s.load * 3.2) - s.cat) * dt * 0.05;
    s.fuel = Math.max(5, s.fuel - s.maf * dt / (14.7 * 745) / 72 * 100);
    // fuel trims: bank 1 lean (vacuum leak story to match P0171)
    const closed = s.coolant > 45 && a > -1;
    s.stft1 = closed ? 2.3 * Math.sin(s.t * 2.7) + (Math.random() - 0.5) * 3 + (s.speed < 3 ? 4 : 0) : 0;
    s.stft2 = closed ? 1.8 * Math.sin(s.t * 3.1 + 1) + (Math.random() - 0.5) * 2.5 : 0;
    s.o2phase += dt * (1.2 + Math.random());
    this.closed = closed;
    // a cleared P0171 comes back as pending after a while: the fault is still there
    if (this.clearedAt && s.t - this.clearedAt > 90 && !this.pending.includes('P0171')) this.pending.push('P0171');
  }

  pidBytes(pid) {
    const s = this.s, c = v => Math.max(0, Math.min(255, Math.round(v)));
    const w = v => { v = Math.max(0, Math.min(65535, Math.round(v))); return [v >> 8, v & 255]; };
    const trimB = v => c(v * 128 / 100 + 128);
    switch (pid) {
      case 0x01: {
        const n = this.stored.length;
        const cleared = !!this.clearedAt;
        // continuous: misfire, fuel, components available + complete. Non-continuous: cat, evap, O2, O2 heater
        return [(this.mil ? 0x80 : 0) | n, 0x07, 0x65, cleared ? 0x65 : 0x04];
      }
      case 0x03: return [this.closed ? 2 : 1, 0];
      case 0x04: return [c(s.load * 2.55)];
      case 0x05: return [c(s.coolant + 40)];
      case 0x06: return [trimB(s.stft1)];
      case 0x07: return [trimB(this.clearedAt ? Math.min(s.ltft1, (s.t - this.clearedAt) * 0.12) : s.ltft1)];
      case 0x08: return [trimB(s.stft2)];
      case 0x09: return [trimB(this.clearedAt ? Math.min(s.ltft2, (s.t - this.clearedAt) * 0.04) : s.ltft2)];
      case 0x0B: return [c(s.map)];
      case 0x0C: return w(s.rpm * 4);
      case 0x0D: return [c(s.speed)];
      case 0x0E: return [c((s.speed < 2 ? 10 : 34 - s.load * 0.25) * 2 + 128)];
      case 0x0F: return [c(s.iat + 40)];
      case 0x10: return w(s.maf * 100);
      case 0x11: return [c(s.throttle * 2.55)];
      case 0x13: return [0x33];
      case 0x15: return [c((0.62 + 0.22 * Math.sin(s.o2phase * 2.1)) * 200), 0xFF]; // worn cat: rear sensor switching
      case 0x19: return [c((0.68 + 0.05 * Math.sin(s.o2phase * 0.4)) * 200), 0xFF];
      case 0x1C: return [3];
      case 0x1F: return w(s.runtime);
      case 0x21: return w(this.mil ? 412 : 0);
      case 0x24: return [...w((1 + s.stft1 / 300) * 32768), ...w(3.3 * 8192)];
      case 0x28: return [...w((1 + s.stft2 / 300) * 32768), ...w(3.3 * 8192)];
      case 0x2E: return [c(s.coolant > 70 && s.speed > 20 ? 40 * 2.55 : 0)];
      case 0x2F: return [c(s.fuel * 2.55)];
      case 0x30: return [this.clearedAt ? 0 : s.warmups];
      case 0x31: return w(this.clearedAt ? 0 : s.distClr);
      case 0x33: return [101];
      case 0x3C: return w((s.cat + 40) * 10);
      case 0x3D: return w((s.cat - 15 + 40) * 10);
      case 0x41: return [0, 0x07, 0x65, 0x61];
      case 0x42: return w((s.rpm > 400 ? 14.05 + Math.random() * 0.1 : 12.4) * 1000);
      case 0x43: return w(s.load * 0.85 * 2.55);
      case 0x44: return w((this.closed ? 1 : 0.92) * 32768);
      case 0x45: return [c((s.throttle - 14) / 0.74 * 2.55)];
      case 0x46: return [c(s.ambient + 40)];
      case 0x47: return [c((s.throttle + 16) * 2.55)];
      case 0x49: return [c((s.throttle * 0.9 + 1) * 2.55)];
      case 0x4A: return [c((s.throttle * 0.9 + 17) * 2.55)];
      case 0x4C: return [c((s.throttle - 10) * 2.55)];
      case 0x4D: return w(this.mil ? 5520 : 0);
      case 0x4E: return w(this.clearedAt ? (s.t - this.clearedAt) / 60 : 9100);
      default: return null;
    }
  }

  supportedBitmap(base) {
    const list = [];
    for (let p = base + 1; p <= base + 32; p++) if (this.pidBytes(p) || (p === base + 32 && base < 0x40)) list.push(p);
    const b = [0, 0, 0, 0];
    for (const p of list) { const i = p - base - 1; b[i >> 3] |= 0x80 >> (i & 7); }
    return b;
  }

  respond(cmd) {
    cmd = cmd.replace(/\s/g, '').toUpperCase();
    if (cmd.startsWith('AT')) {
      if (cmd === 'ATZ' || cmd === 'ATI') return 'ELM327 v1.5';
      if (cmd === 'ATRV') return (this.s.rpm > 400 ? 14.1 : 12.5).toFixed(1) + 'V';
      if (cmd === 'ATDPN') return 'A6';
      if (cmd === 'ATDP') return 'AUTO, ISO 15765-4 (CAN 11/500)';
      return 'OK';
    }
    const fmt = bytes => bytes.map(hex2).join(' ');
    const mode = parseInt(cmd.slice(0, 2), 16);
    const pid = parseInt(cmd.slice(2, 4), 16);
    if (mode === 1) {
      if (pid % 0x20 === 0) return pid <= 0x40 ? fmt([0x41, pid, ...this.supportedBitmap(pid)]) : 'NO DATA';
      const b = this.pidBytes(pid);
      return b ? fmt([0x41, pid, ...b]) : 'NO DATA';
    }
    if (mode === 2) {
      if (!this.freeze) return 'NO DATA';
      if (pid === 0x02) return fmt([0x42, 0x02, 0x00, ...encodeDTCs([this.freeze.dtc])]);
      const v = this.freeze.pids[pid];
      return v ? fmt([0x42, pid, 0x00, ...v]) : 'NO DATA';
    }
    if (mode === 3 || mode === 7 || mode === 0x0A) {
      const list = mode === 3 ? this.stored : mode === 7 ? this.pending : this.permanent;
      return fmt([0x40 + mode, list.length, ...encodeDTCs(list)]);
    }
    if (mode === 4) {
      this.stored = []; this.pending = []; this.mil = false; this.freeze = null; this.clearedAt = this.s.t;
      return '44';
    }
    if (mode === 9 && pid === 0x02) {
      const vin = [...'DEMOKLUGER3MZFE06'].map(ch => ch.charCodeAt(0));
      const all = [0x49, 0x02, 0x01, ...vin];
      const lines = ['014'];
      lines.push('0: ' + fmt(all.slice(0, 6)));
      for (let i = 6, n = 1; i < all.length; i += 7, n++) {
        const chunk = all.slice(i, i + 7); while (chunk.length < 7) chunk.push(0);
        lines.push(n + ': ' + fmt(chunk));
      }
      return lines.join('\r');
    }
    if (mode === 9 && pid === 0x04) {
      const cal = [...'34706000'.padEnd(16, '\0')].map(ch => ch.charCodeAt(0));
      const all = [0x49, 0x04, 0x01, ...cal];
      return ['013', '0: ' + fmt(all.slice(0, 6)), '1: ' + fmt(all.slice(6, 13)), '2: ' + fmt(all.slice(13, 20))].join('\r');
    }
    return 'NO DATA';
  }

  async write(str) {
    if (!this.freeze && this.stored.length) {
      // snapshot taken "when P0171 set": warm idle, lean
      this.freeze = { dtc: 'P0171', pids: { 0x03: [2, 0], 0x04: [56], 0x05: [128], 0x06: [158], 0x07: [158], 0x0B: [33], 0x0C: [0x0A, 0xF0], 0x0D: [0], 0x0E: [148], 0x0F: [75], 0x10: [0x01, 0x18], 0x11: [38] } };
    }
    const cmd = str.replace(/\r/g, '');
    const delay = cmd.startsWith('AT') ? 15 : 35 + Math.random() * 25;
    setTimeout(() => this.onData && this.onData(this.respond(cmd) + '\r\r>'), delay);
  }
}
