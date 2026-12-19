// Bluetooth Low Energy transport + ELM327 protocol driver.
// Works with Web Bluetooth in Bluefy (iPhone/iPad), Chrome/Edge (Android, desktop).
import { hex2 } from './pids.js';

// GATT services used by common BLE OBD-II adapters (Vgate, Veepeak, OBDLink CX,
// Konnwei, generic "OBDII"/"V-LINK" clones, etc.)
export const BLE_SERVICES = [
  0xfff0, 0xffe0, 0x18f0, 0xffb0, 0xfee0, 0xae30, 0xbeef,
  'e7810a71-73ae-499d-8c15-faa9aef0c3f2',
  '0000fff0-0000-1000-8000-00805f9b34fb',
  '49535343-fe7d-4ae5-8fa9-9fafd205e455',
  '6e400001-b5a3-f393-e0a9-e50e24dcca9e',
];

const sleep = ms => new Promise(r => setTimeout(r, ms));

export class BleTransport {
  constructor() { this.onData = null; this.onDisconnect = null; this.name = 'OBD adapter'; }

  static available() { return !!(navigator.bluetooth && navigator.bluetooth.requestDevice); }

  async connect() {
    if (!BleTransport.available()) {
      throw new Error('Web Bluetooth is not available in this browser. On iPhone or iPad open this page in the Bluefy browser. On Android, Windows, Mac or Linux use Chrome or Edge.');
    }
    this.device = await navigator.bluetooth.requestDevice({ acceptAllDevices: true, optionalServices: BLE_SERVICES });
    this.name = this.device.name || 'OBD adapter';
    this.device.addEventListener('gattserverdisconnected', () => this.onDisconnect && this.onDisconnect());
    this.server = await this.device.gatt.connect();

    let services = [];
    try { services = await this.server.getPrimaryServices(); } catch { /* some stacks need explicit UUIDs */ }
    if (!services.length) {
      for (const s of BLE_SERVICES) {
        try { services.push(await this.server.getPrimaryService(s)); } catch { /* not present */ }
      }
    }
    // Try the best-known OBD services first, in BLE_SERVICES order.
    const rank = s => {
      const i = BLE_SERVICES.findIndex(u => { try { return BluetoothUUID.getService(u) === s.uuid; } catch { return false; } });
      return i < 0 ? 99 : i;
    };
    services.sort((a, b) => rank(a) - rank(b));
    for (const svc of services) {
      let chars;
      try { chars = await svc.getCharacteristics(); } catch { continue; }
      const rx = chars.find(c => c.properties.notify || c.properties.indicate);
      const tx = chars.find(c => c.properties.writeWithoutResponse || c.properties.write);
      if (rx && tx) { this.rx = rx; this.tx = tx; break; }
    }
    if (!this.rx) {
      try { this.device.gatt.disconnect(); } catch { }
      throw new Error('Connected, but this device does not expose an OBD serial service. Make sure you picked the OBD adapter (often named OBDII, V-LINK, IOS-Vlink, Vgate or OBDBLE). Classic Bluetooth-only adapters do not work in web browsers.');
    }
    await this.rx.startNotifications();
    const dec = new TextDecoder();
    this.rx.addEventListener('characteristicvaluechanged', e => {
      const v = e.target.value;
      this.onData && this.onData(dec.decode(new Uint8Array(v.buffer, v.byteOffset, v.byteLength)));
    });
  }

  async write(str) {
    const bytes = new TextEncoder().encode(str);
    for (let i = 0; i < bytes.length; i += 20) {
      const chunk = bytes.slice(i, i + 20);
      if (this.tx.properties.writeWithoutResponse && this.tx.writeValueWithoutResponse) await this.tx.writeValueWithoutResponse(chunk);
      else if (this.tx.writeValueWithResponse) await this.tx.writeValueWithResponse(chunk);
      else await this.tx.writeValue(chunk);
    }
  }

  async disconnect() { try { this.device && this.device.gatt.disconnect(); } catch { } }
}

const ERR_RE = /NO DATA|UNABLE TO CONNECT|CAN ERROR|BUS ERROR|BUS BUSY|BUS INIT:\s*\.*ERROR|STOPPED|FB ERROR|DATA ERROR|BUFFER FULL|LV RESET|ACT ALERT|<RX ERROR|^\?$|^ERROR/m;
export const isError = r => ERR_RE.test(r);
const hexBytes = s => { const o = []; for (let i = 0; i + 1 < s.length; i += 2) o.push(parseInt(s.substr(i, 2), 16)); return o; };

// Split an ELM response into messages (arrays of bytes). Handles spaced/unspaced
// output, ISO-TP multi-frame ("014" / "0:..." / "1:...") and multiple ECUs.
export function parseMessages(resp) {
  const lines = resp.split('\n').map(l => l.replace(/\s+/g, '').toUpperCase()).filter(Boolean);
  const msgs = [];
  let multi = null;
  for (const l of lines) {
    if (/^[0-9A-F]{3}$/.test(l)) { multi = { len: parseInt(l, 16), bytes: [] }; msgs.push(multi); continue; }
    const m = l.match(/^([0-9A-F]):([0-9A-F]*)$/);
    if (m) {
      if (!multi) { multi = { len: 0, bytes: [] }; msgs.push(multi); }
      multi.bytes.push(...hexBytes(m[2]));
      continue;
    }
    if (!/^[0-9A-F]+$/.test(l) || l.length % 2) continue;
    multi = null;
    msgs.push({ len: 0, bytes: hexBytes(l) });
  }
  return msgs.map(m => m.len ? m.bytes.slice(0, m.len) : m.bytes);
}

export function decodeDTC(a, b) {
  const type = 'PCBU'[a >> 6];
  return type + ((a >> 4) & 3) + (a & 0xF).toString(16).toUpperCase() + hex2(b);
}

export class ELM327 {
  constructor(transport, log) {
    this.t = transport;
    this.log = log || (() => { });
    this.buf = '';
    this.pending = null;
    this.queue = Promise.resolve();
    this.isCAN = true;
    this.protocol = '';
    this.protocolName = '';
    this.version = '';
    transport.onData = s => this._onData(s);
  }

  _onData(s) {
    this.buf += s;
    const idx = this.buf.indexOf('>');
    if (idx >= 0) {
      const resp = this.buf.slice(0, idx);
      this.buf = this.buf.slice(idx + 1);
      if (this.pending) { const p = this.pending; this.pending = null; clearTimeout(p.timer); p.resolve(resp); }
    }
  }

  // Send one command and resolve with the cleaned response text. Commands are serialised.
  send(cmd, timeout = 3000) {
    const run = async () => {
      // After a timeout the adapter may still send a late reply: let it arrive and discard it.
      if (this.stale) { this.stale = false; await sleep(350); }
      this.buf = '';
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => { this.pending = null; this.stale = true; reject(new Error('Timeout waiting for ' + cmd)); }, timeout);
        this.pending = { resolve, timer };
        this.t.write(cmd + '\r').catch(e => { clearTimeout(timer); this.pending = null; reject(e); });
      });
    };
    const runClean = () => run().then(raw => {
      const clean = raw.replace(/\0/g, '').split(/[\r\n]+/).map(l => l.trim())
        .filter(l => l && l.replace(/\s/g, '') !== cmd.replace(/\s/g, '') && !/^SEARCHING/i.test(l) && !/^BUS INIT/i.test(l))
        .join('\n');
      this.log(cmd, clean);
      return clean;
    });
    const p = this.queue.then(runClean, runClean);
    this.queue = p.catch(() => { });
    return p;
  }

  async init(onStep = () => { }) {
    onStep('Resetting adapter');
    try { this.version = await this.send('ATZ', 6000); } catch { await sleep(500); this.version = await this.send('ATZ', 6000).catch(() => ''); }
    await sleep(200);
    onStep('Configuring adapter');
    for (const c of ['ATE0', 'ATL0', 'ATS0', 'ATH0', 'ATAT1', 'ATST64', 'ATSP0']) {
      await this.send(c, 2000).catch(() => { });
    }
    const ati = await this.send('ATI').catch(() => '');
    if (ati) this.version = ati;
    onStep('Talking to the engine computer (this can take 10 s)');
    const r = await this.send('0100', 20000);
    if (isError(r) || !/41\s*00/i.test(r.replace(/\s/g, ''))) {
      throw new Error("The adapter works but the car's computer did not answer. Turn the ignition to ON (or start the engine) and try again.");
    }
    const dpn = await this.send('ATDPN').catch(() => '');
    this.protocol = dpn.replace(/^A/i, '').trim().charAt(0).toUpperCase();
    this.isCAN = /[6-9A-C]/.test(this.protocol);
    this.protocolName = (await this.send('ATDP').catch(() => '')).replace(/^AUTO,\s*/i, '');
  }

  async queryAll(mode, pid, extra = '', timeout = 3000) {
    const r = await this.send(hex2(mode) + hex2(pid) + extra, timeout);
    if (isError(r)) return [];
    const out = [];
    for (const m of parseMessages(r)) if (m[0] === mode + 0x40 && m[1] === pid) out.push(m.slice(2));
    return out;
  }

  async queryPid(pid) {
    const all = await this.queryAll(1, pid);
    return all.length ? all[0] : null;
  }

  async queryFreeze(pid, frame = 0) {
    const all = await this.queryAll(2, pid, hex2(frame));
    return all.length ? all[0].slice(1) : null;
  }

  async getSupported() {
    const set = new Set();
    for (let base = 0; base <= 0xE0; base += 0x20) {
      if (base > 0 && !set.has(base)) break;
      const all = await this.queryAll(1, base, '', 5000);
      if (!all.length) break;
      for (const d of all) {
        for (let i = 0; i < 32; i++) if (d[i >> 3] & (0x80 >> (i & 7))) set.add(base + i + 1);
      }
    }
    return set;
  }

  async readDTCs(mode) {
    const r = await this.send(hex2(mode), 8000);
    if (/NO DATA/.test(r)) return [];
    if (isError(r)) throw new Error('Could not read codes: ' + r);
    const out = new Set();
    for (const m of parseMessages(r)) {
      if (m[0] !== mode + 0x40) continue;
      let b = m.slice(1);
      if (this.isCAN) b = b.slice(1);
      for (let i = 0; i + 1 < b.length; i += 2) {
        if (b[i] === 0 && b[i + 1] === 0) continue;
        out.add(decodeDTC(b[i], b[i + 1]));
      }
    }
    return [...out];
  }

  async clearDTCs() {
    const r = await this.send('04', 8000);
    const msgs = parseMessages(r);
    if (msgs.some(m => m[0] === 0x7F && m[1] === 0x04)) return { ok: false, refused: true, raw: r };
    return { ok: msgs.some(m => m[0] === 0x44), refused: false, raw: r };
  }

  async readInfo(pid) {
    const r = await this.send('09' + hex2(pid), 6000);
    if (isError(r)) return null;
    const bytes = [];
    for (const m of parseMessages(r)) {
      if (m[0] !== 0x49 || m[1] !== pid) continue;
      bytes.push(...m.slice(3));
    }
    const s = bytes.filter(b => b >= 0x20 && b < 0x7F).map(b => String.fromCharCode(b)).join('').trim();
    return s || null;
  }

  async readVoltage() {
    const r = await this.send('ATRV').catch(() => '');
    const m = r.match(/(\d+(\.\d+)?)\s*V/i);
    return m ? parseFloat(m[1]) : null;
  }
}
