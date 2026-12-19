// SAE J1979 Mode 01 PID definitions.
// Each PID decodes into one or more "signals" keyed by a short id so the UI,
// the analysers and the CSV logger can refer to values by name.

const u16 = d => d[0] * 256 + d[1];
const s16 = d => { const v = u16(d); return v > 32767 ? v - 65536 : v; };
const pct = d => d[0] * 100 / 255;
const trim = d => (d[0] - 128) * 100 / 128;
const temp = d => d[0] - 40;
export const hex2 = n => n.toString(16).toUpperCase().padStart(2, '0');

const FUEL_SYS = {
  0: 'Off', 1: 'Open loop (warming up)', 2: 'Closed loop', 4: 'Open loop (load/decel)',
  8: 'Open loop (system fault)', 16: 'Closed loop (feedback fault)'
};
const SEC_AIR = { 1: 'Upstream', 2: 'Downstream of catalyst', 4: 'From outside / off', 8: 'Pump on for diagnostics' };
export const OBD_STD = {
  1: 'OBD-II (CARB)', 2: 'OBD (EPA)', 3: 'OBD and OBD-II', 4: 'OBD-I', 5: 'Not OBD compliant',
  6: 'EOBD (Europe)', 7: 'EOBD and OBD-II', 8: 'EOBD and OBD', 9: 'EOBD, OBD and OBD-II',
  10: 'JOBD (Japan)', 11: 'JOBD and OBD-II', 12: 'JOBD and EOBD', 13: 'JOBD, EOBD and OBD-II',
  17: 'EMD', 18: 'EMD+', 19: 'HD OBD-C', 20: 'HD OBD', 21: 'WWH OBD', 23: 'HD EOBD-I',
  24: 'HD EOBD-I N', 25: 'HD EOBD-II', 26: 'HD EOBD-II N', 28: 'OBDBr-1', 29: 'OBDBr-2',
  30: 'KOBD (Korea)', 31: 'IOBD I', 32: 'IOBD II', 33: 'HD EOBD-VI'
};
export const FUEL_TYPE = {
  0: 'Not available', 1: 'Petrol', 2: 'Methanol', 3: 'Ethanol', 4: 'Diesel', 5: 'LPG', 6: 'CNG',
  7: 'Propane', 8: 'Electric', 9: 'Bifuel petrol', 12: 'Bifuel LPG', 17: 'Hybrid petrol',
  19: 'Hybrid diesel', 20: 'Hybrid electric'
};

export const SENSOR_LOC = ['Bank 1 Sensor 1', 'Bank 1 Sensor 2', 'Bank 1 Sensor 3', 'Bank 1 Sensor 4',
  'Bank 2 Sensor 1', 'Bank 2 Sensor 2', 'Bank 2 Sensor 3', 'Bank 2 Sensor 4'];
const SHORT_LOC = ['B1S1', 'B1S2', 'B1S3', 'B1S4', 'B2S1', 'B2S2', 'B2S3', 'B2S4'];

// [pid, byteCount, category, signals]
// signal: { k, name, short, unit, f, min, max, dp, text }
const TABLE = [
  [0x03, 2, 'Fuel', [{ k: 'fuelsys', name: 'Fuel system status', short: 'Fuel loop', text: true, f: d => FUEL_SYS[d[0]] || ('0x' + hex2(d[0])) }]],
  [0x04, 1, 'Engine', [{ k: 'load', name: 'Calculated engine load', short: 'Load', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x05, 1, 'Engine', [{ k: 'coolant', name: 'Coolant temperature', short: 'Coolant', unit: '°C', f: temp, min: -40, max: 130, dp: 0 }]],
  [0x06, 1, 'Fuel', [{ k: 'stft1', name: 'Short-term fuel trim, Bank 1', short: 'STFT B1', unit: '%', f: trim, min: -25, max: 25, dp: 1 }]],
  [0x07, 1, 'Fuel', [{ k: 'ltft1', name: 'Long-term fuel trim, Bank 1', short: 'LTFT B1', unit: '%', f: trim, min: -25, max: 25, dp: 1 }]],
  [0x08, 1, 'Fuel', [{ k: 'stft2', name: 'Short-term fuel trim, Bank 2', short: 'STFT B2', unit: '%', f: trim, min: -25, max: 25, dp: 1 }]],
  [0x09, 1, 'Fuel', [{ k: 'ltft2', name: 'Long-term fuel trim, Bank 2', short: 'LTFT B2', unit: '%', f: trim, min: -25, max: 25, dp: 1 }]],
  [0x0A, 1, 'Fuel', [{ k: 'fuelpress', name: 'Fuel pressure (gauge)', short: 'Fuel press', unit: 'kPa', f: d => d[0] * 3, min: 0, max: 765, dp: 0 }]],
  [0x0B, 1, 'Air', [{ k: 'map', name: 'Intake manifold absolute pressure', short: 'MAP', unit: 'kPa', f: d => d[0], min: 0, max: 105, dp: 0 }]],
  [0x0C, 2, 'Engine', [{ k: 'rpm', name: 'Engine speed', short: 'RPM', unit: 'rpm', f: d => u16(d) / 4, min: 0, max: 7000, dp: 0 }]],
  [0x0D, 1, 'Vehicle', [{ k: 'speed', name: 'Vehicle speed', short: 'Speed', unit: 'km/h', f: d => d[0], min: 0, max: 200, dp: 0 }]],
  [0x0E, 1, 'Ignition', [{ k: 'timing', name: 'Ignition timing advance (cyl 1)', short: 'Timing', unit: '°', f: d => d[0] / 2 - 64, min: -10, max: 50, dp: 1 }]],
  [0x0F, 1, 'Air', [{ k: 'iat', name: 'Intake air temperature', short: 'IAT', unit: '°C', f: temp, min: -40, max: 100, dp: 0 }]],
  [0x10, 2, 'Air', [{ k: 'maf', name: 'Mass air flow rate', short: 'MAF', unit: 'g/s', f: d => u16(d) / 100, min: 0, max: 200, dp: 2 }]],
  [0x11, 1, 'Engine', [{ k: 'throttle', name: 'Throttle position (absolute)', short: 'Throttle', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x12, 1, 'Emissions', [{ k: 'secair', name: 'Commanded secondary air status', short: 'Sec. air', text: true, f: d => SEC_AIR[d[0]] || ('0x' + hex2(d[0])) }]],
  [0x13, 1, 'Oxygen', [{ k: 'o2present', name: 'Oxygen sensors present', short: 'O2 sensors', text: true, f: d => SHORT_LOC.filter((_, i) => d[0] & (1 << i)).join(', ') || 'none' }]],
  [0x1C, 1, 'Info', [{ k: 'obdstd', name: 'OBD standard', short: 'OBD std', text: true, f: d => OBD_STD[d[0]] || ('Type ' + d[0]) }]],
  [0x1E, 1, 'Info', [{ k: 'pto', name: 'Auxiliary input (PTO)', short: 'PTO', text: true, f: d => (d[0] & 1) ? 'Active' : 'Inactive' }]],
  [0x1F, 2, 'Engine', [{ k: 'runtime', name: 'Run time since engine start', short: 'Run time', unit: 's', f: u16, min: 0, max: 65535, dp: 0 }]],
  [0x21, 2, 'Diagnostics', [{ k: 'milDist', name: 'Distance travelled with MIL on', short: 'MIL dist', unit: 'km', f: u16, dp: 0 }]],
  [0x22, 2, 'Fuel', [{ k: 'frpRel', name: 'Fuel rail pressure (rel. to vacuum)', short: 'Rail press', unit: 'kPa', f: d => u16(d) * 0.079, dp: 1 }]],
  [0x23, 2, 'Fuel', [{ k: 'frpGauge', name: 'Fuel rail gauge pressure', short: 'Rail press', unit: 'kPa', f: d => u16(d) * 10, dp: 0 }]],
  [0x2C, 1, 'Emissions', [{ k: 'egrCmd', name: 'Commanded EGR', short: 'EGR cmd', unit: '%', f: pct, dp: 0 }]],
  [0x2D, 1, 'Emissions', [{ k: 'egrErr', name: 'EGR error', short: 'EGR err', unit: '%', f: trim, dp: 1 }]],
  [0x2E, 1, 'Emissions', [{ k: 'purge', name: 'Commanded evaporative purge', short: 'EVAP purge', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x2F, 1, 'Fuel', [{ k: 'fuelLevel', name: 'Fuel tank level', short: 'Fuel level', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x30, 1, 'Diagnostics', [{ k: 'warmups', name: 'Warm-ups since codes cleared', short: 'Warm-ups', unit: '', f: d => d[0], dp: 0 }]],
  [0x31, 2, 'Diagnostics', [{ k: 'clrDist', name: 'Distance since codes cleared', short: 'Dist. since clear', unit: 'km', f: u16, dp: 0 }]],
  [0x32, 2, 'Emissions', [{ k: 'evapPress', name: 'EVAP system vapour pressure', short: 'EVAP press', unit: 'Pa', f: d => s16(d) / 4, dp: 1 }]],
  [0x33, 1, 'Air', [{ k: 'baro', name: 'Barometric pressure', short: 'Baro', unit: 'kPa', f: d => d[0], min: 60, max: 110, dp: 0 }]],
  [0x3C, 2, 'Emissions', [{ k: 'cat11', name: 'Catalyst temperature B1S1', short: 'Cat B1S1', unit: '°C', f: d => u16(d) / 10 - 40, min: 0, max: 900, dp: 0 }]],
  [0x3D, 2, 'Emissions', [{ k: 'cat21', name: 'Catalyst temperature B2S1', short: 'Cat B2S1', unit: '°C', f: d => u16(d) / 10 - 40, min: 0, max: 900, dp: 0 }]],
  [0x3E, 2, 'Emissions', [{ k: 'cat12', name: 'Catalyst temperature B1S2', short: 'Cat B1S2', unit: '°C', f: d => u16(d) / 10 - 40, min: 0, max: 900, dp: 0 }]],
  [0x3F, 2, 'Emissions', [{ k: 'cat22', name: 'Catalyst temperature B2S2', short: 'Cat B2S2', unit: '°C', f: d => u16(d) / 10 - 40, min: 0, max: 900, dp: 0 }]],
  [0x42, 2, 'Electrical', [{ k: 'volts', name: 'Control module voltage', short: 'Voltage', unit: 'V', f: d => u16(d) / 1000, min: 8, max: 16, dp: 2 }]],
  [0x43, 2, 'Engine', [{ k: 'absLoad', name: 'Absolute load value', short: 'Abs load', unit: '%', f: d => u16(d) * 100 / 255, min: 0, max: 100, dp: 0 }]],
  [0x44, 2, 'Fuel', [{ k: 'lambdaCmd', name: 'Commanded air-fuel equivalence ratio', short: 'λ cmd', unit: 'λ', f: d => u16(d) * 2 / 65536, min: 0.7, max: 1.3, dp: 3 }]],
  [0x45, 1, 'Engine', [{ k: 'relThrottle', name: 'Relative throttle position', short: 'Rel throttle', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x46, 1, 'Air', [{ k: 'ambient', name: 'Ambient air temperature', short: 'Ambient', unit: '°C', f: temp, min: -20, max: 60, dp: 0 }]],
  [0x47, 1, 'Engine', [{ k: 'throttleB', name: 'Absolute throttle position B', short: 'Throttle B', unit: '%', f: pct, dp: 0 }]],
  [0x48, 1, 'Engine', [{ k: 'throttleC', name: 'Absolute throttle position C', short: 'Throttle C', unit: '%', f: pct, dp: 0 }]],
  [0x49, 1, 'Engine', [{ k: 'pedalD', name: 'Accelerator pedal position D', short: 'Pedal D', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x4A, 1, 'Engine', [{ k: 'pedalE', name: 'Accelerator pedal position E', short: 'Pedal E', unit: '%', f: pct, min: 0, max: 100, dp: 0 }]],
  [0x4B, 1, 'Engine', [{ k: 'pedalF', name: 'Accelerator pedal position F', short: 'Pedal F', unit: '%', f: pct, dp: 0 }]],
  [0x4C, 1, 'Engine', [{ k: 'throttleCmd', name: 'Commanded throttle actuator', short: 'Throttle cmd', unit: '%', f: pct, dp: 0 }]],
  [0x4D, 2, 'Diagnostics', [{ k: 'milTime', name: 'Time run with MIL on', short: 'MIL time', unit: 'min', f: u16, dp: 0 }]],
  [0x4E, 2, 'Diagnostics', [{ k: 'clrTime', name: 'Time since codes cleared', short: 'Time since clear', unit: 'min', f: u16, dp: 0 }]],
  [0x51, 1, 'Info', [{ k: 'fuelType', name: 'Fuel type', short: 'Fuel type', text: true, f: d => FUEL_TYPE[d[0]] || ('Type ' + d[0]) }]],
  [0x52, 1, 'Fuel', [{ k: 'ethanol', name: 'Ethanol fuel percentage', short: 'Ethanol', unit: '%', f: pct, dp: 0 }]],
  [0x53, 2, 'Emissions', [{ k: 'evapAbs', name: 'Absolute EVAP vapour pressure', short: 'EVAP abs', unit: 'kPa', f: d => u16(d) / 200, dp: 2 }]],
  [0x59, 2, 'Fuel', [{ k: 'frpAbs', name: 'Fuel rail absolute pressure', short: 'Rail abs', unit: 'kPa', f: d => u16(d) * 10, dp: 0 }]],
  [0x5A, 1, 'Engine', [{ k: 'relPedal', name: 'Relative accelerator pedal position', short: 'Rel pedal', unit: '%', f: pct, dp: 0 }]],
  [0x5B, 1, 'Electrical', [{ k: 'hybridSoc', name: 'Hybrid battery remaining life', short: 'Hybrid SoC', unit: '%', f: pct, dp: 0 }]],
  [0x5C, 1, 'Engine', [{ k: 'oilTemp', name: 'Engine oil temperature', short: 'Oil temp', unit: '°C', f: temp, min: -40, max: 150, dp: 0 }]],
  [0x5D, 2, 'Fuel', [{ k: 'injTiming', name: 'Fuel injection timing', short: 'Inj timing', unit: '°', f: d => u16(d) / 128 - 210, dp: 1 }]],
  [0x5E, 2, 'Fuel', [{ k: 'fuelRate', name: 'Engine fuel rate', short: 'Fuel rate', unit: 'L/h', f: d => u16(d) / 20, min: 0, max: 40, dp: 2 }]],
  [0x61, 1, 'Engine', [{ k: 'demandTorque', name: "Driver's demand engine torque", short: 'Demand tq', unit: '%', f: d => d[0] - 125, dp: 0 }]],
  [0x62, 1, 'Engine', [{ k: 'actualTorque', name: 'Actual engine torque', short: 'Actual tq', unit: '%', f: d => d[0] - 125, dp: 0 }]],
  [0x63, 2, 'Engine', [{ k: 'refTorque', name: 'Engine reference torque', short: 'Ref torque', unit: 'Nm', f: u16, dp: 0 }]],
  [0xA6, 4, 'Vehicle', [{ k: 'odometer', name: 'Odometer', short: 'Odometer', unit: 'km', f: d => ((d[0] * 16777216) + (d[1] << 16) + (d[2] << 8) + d[3]) / 10, dp: 1 }]],
];

// Narrowband O2 sensors 0x14-0x1B: voltage + trim
for (let i = 0; i < 8; i++) {
  TABLE.push([0x14 + i, 2, 'Oxygen', [
    { k: 'o2v' + i, name: `O2 sensor voltage ${SENSOR_LOC[i]}`, short: `O2 ${SHORT_LOC[i]}`, unit: 'V', f: d => d[0] / 200, min: 0, max: 1.275, dp: 3 },
    { k: 'o2t' + i, name: `O2 sensor fuel trim ${SENSOR_LOC[i]}`, short: `O2 trim ${SHORT_LOC[i]}`, unit: '%', f: d => d[1] === 0xFF ? null : (d[1] - 128) * 100 / 128, min: -25, max: 25, dp: 1 },
  ]]);
}
// Wideband (A/F) sensors 0x24-0x2B: lambda + voltage
for (let i = 0; i < 8; i++) {
  TABLE.push([0x24 + i, 4, 'Oxygen', [
    { k: 'wl' + i, name: `A/F sensor λ ${SENSOR_LOC[i]}`, short: `λ ${SHORT_LOC[i]}`, unit: 'λ', f: d => u16(d) * 2 / 65536, min: 0.5, max: 1.5, dp: 3 },
    { k: 'wv' + i, name: `A/F sensor voltage ${SENSOR_LOC[i]}`, short: `AFV ${SHORT_LOC[i]}`, unit: 'V', f: d => (d[2] * 256 + d[3]) * 8 / 65536, min: 0, max: 8, dp: 3 },
  ]]);
}
// Wideband (A/F) sensors 0x34-0x3B: lambda + current
for (let i = 0; i < 8; i++) {
  TABLE.push([0x34 + i, 4, 'Oxygen', [
    { k: 'wcl' + i, name: `A/F sensor λ ${SENSOR_LOC[i]} (current type)`, short: `λ ${SHORT_LOC[i]}`, unit: 'λ', f: d => u16(d) * 2 / 65536, min: 0.5, max: 1.5, dp: 3 },
    { k: 'wci' + i, name: `A/F sensor current ${SENSOR_LOC[i]}`, short: `AFmA ${SHORT_LOC[i]}`, unit: 'mA', f: d => (d[2] * 256 + d[3]) / 256 - 128, min: -5, max: 5, dp: 3 },
  ]]);
}

export const PIDS = {};
export const SIGNALS = {};
for (const [pid, bytes, cat, signals] of TABLE) {
  PIDS[pid] = { pid, bytes, cat, signals };
  for (const s of signals) SIGNALS[s.k] = { ...s, pid, cat };
}

// PIDs that describe the car rather than change while driving: read once.
export const STATIC_PIDS = new Set([0x13, 0x1C, 0x1D, 0x1E, 0x51, 0x63]);
// PIDs never polled as live data (support bitmaps / special decoding)
export const SPECIAL_PIDS = new Set([0x00, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0, 0xE0, 0x01, 0x02, 0x41, 0x4F, 0x50, 0x5F]);
// Polled every cycle (when supported)
export const FAST_PIDS = [0x0C, 0x0D, 0x04, 0x11, 0x10, 0x0B];

export function decodePid(pid, data) {
  const def = PIDS[pid];
  if (!def || !data || data.length < def.bytes) return null;
  const out = {};
  for (const s of def.signals) {
    try {
      const v = s.f(data);
      if (v !== null && v !== undefined && (s.text || Number.isFinite(v))) out[s.k] = v;
    } catch { /* ignore malformed */ }
  }
  return out;
}

// Monitor status (PID 01 / 41)
const CONT = ['Misfire', 'Fuel system', 'Comprehensive components'];
const SPARK = ['Catalyst', 'Heated catalyst', 'Evaporative system', 'Secondary air system',
  'A/C refrigerant', 'Oxygen sensor', 'Oxygen sensor heater', 'EGR / VVT system'];
const COMPRESSION = ['NMHC catalyst', 'NOx/SCR aftertreatment', 'Reserved', 'Boost pressure',
  'Reserved', 'Exhaust gas sensor', 'PM filter', 'EGR / VVT system'];

export function parseMonitors(d) {
  if (!d || d.length < 4) return null;
  const mil = !!(d[0] & 0x80);
  const count = d[0] & 0x7F;
  const diesel = !!(d[1] & 0x08);
  const names = diesel ? COMPRESSION : SPARK;
  const list = [];
  CONT.forEach((n, b) => {
    if (d[1] & (1 << b)) list.push({ name: n, complete: !(d[1] & (1 << (b + 4))), continuous: true });
  });
  names.forEach((n, b) => {
    if (d[2] & (1 << b)) list.push({ name: n, complete: !(d[3] & (1 << b)), continuous: false });
  });
  return { mil, count, diesel, monitors: list };
}
