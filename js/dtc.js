// Diagnostic Trouble Code knowledge base.
// Generic SAE J2012 descriptions plus Toyota-specific codes, with extra
// guidance tuned for the 2006 Toyota Kluger / Highlander 3.3 L V6 (3MZ-FE).

const D = `
P0010|Intake camshaft position actuator circuit (Bank 1)
P0011|Intake camshaft timing over-advanced or system performance (Bank 1)
P0012|Intake camshaft timing over-retarded (Bank 1)
P0013|Exhaust camshaft position actuator circuit (Bank 1)
P0014|Exhaust camshaft timing over-advanced (Bank 1)
P0016|Crankshaft / camshaft position correlation (Bank 1 Sensor A)
P0017|Crankshaft / camshaft position correlation (Bank 1 Sensor B)
P0018|Crankshaft / camshaft position correlation (Bank 2 Sensor A)
P0020|Intake camshaft position actuator circuit (Bank 2)
P0021|Intake camshaft timing over-advanced or system performance (Bank 2)
P0022|Intake camshaft timing over-retarded (Bank 2)
P0030|HO2S heater control circuit (Bank 1 Sensor 1)
P0031|HO2S heater control circuit low (Bank 1 Sensor 1)
P0032|HO2S heater control circuit high (Bank 1 Sensor 1)
P0036|HO2S heater control circuit (Bank 1 Sensor 2)
P0037|HO2S heater control circuit low (Bank 1 Sensor 2)
P0038|HO2S heater control circuit high (Bank 1 Sensor 2)
P0050|HO2S heater control circuit (Bank 2 Sensor 1)
P0051|HO2S heater control circuit low (Bank 2 Sensor 1)
P0052|HO2S heater control circuit high (Bank 2 Sensor 1)
P0056|HO2S heater control circuit (Bank 2 Sensor 2)
P0057|HO2S heater control circuit low (Bank 2 Sensor 2)
P0058|HO2S heater control circuit high (Bank 2 Sensor 2)
P0068|MAP / MAF / throttle position correlation
P0087|Fuel rail / system pressure too low
P0088|Fuel rail / system pressure too high
P0093|Fuel system leak detected, large leak
P0100|Mass air flow (MAF) circuit malfunction
P0101|Mass air flow (MAF) circuit range / performance
P0102|Mass air flow (MAF) circuit low input
P0103|Mass air flow (MAF) circuit high input
P0104|Mass air flow (MAF) circuit intermittent
P0105|Manifold absolute pressure / barometric pressure circuit
P0106|MAP / barometric pressure circuit range / performance
P0107|MAP / barometric pressure circuit low input
P0108|MAP / barometric pressure circuit high input
P0110|Intake air temperature circuit malfunction
P0111|Intake air temperature circuit range / performance
P0112|Intake air temperature circuit low input
P0113|Intake air temperature circuit high input
P0115|Engine coolant temperature circuit malfunction
P0116|Engine coolant temperature circuit range / performance
P0117|Engine coolant temperature circuit low input
P0118|Engine coolant temperature circuit high input
P0119|Engine coolant temperature circuit intermittent
P0120|Throttle / pedal position sensor A circuit malfunction
P0121|Throttle / pedal position sensor A range / performance
P0122|Throttle / pedal position sensor A circuit low input
P0123|Throttle / pedal position sensor A circuit high input
P0125|Insufficient coolant temperature for closed-loop fuel control
P0128|Coolant thermostat (coolant temperature below regulating temperature)
P0130|O2 sensor circuit malfunction (Bank 1 Sensor 1)
P0131|O2 sensor circuit low voltage (Bank 1 Sensor 1)
P0132|O2 sensor circuit high voltage (Bank 1 Sensor 1)
P0133|O2 sensor circuit slow response (Bank 1 Sensor 1)
P0134|O2 sensor circuit no activity detected (Bank 1 Sensor 1)
P0135|O2 sensor heater circuit malfunction (Bank 1 Sensor 1)
P0136|O2 sensor circuit malfunction (Bank 1 Sensor 2)
P0137|O2 sensor circuit low voltage (Bank 1 Sensor 2)
P0138|O2 sensor circuit high voltage (Bank 1 Sensor 2)
P0139|O2 sensor circuit slow response (Bank 1 Sensor 2)
P0140|O2 sensor circuit no activity detected (Bank 1 Sensor 2)
P0141|O2 sensor heater circuit malfunction (Bank 1 Sensor 2)
P0150|O2 sensor circuit malfunction (Bank 2 Sensor 1)
P0151|O2 sensor circuit low voltage (Bank 2 Sensor 1)
P0152|O2 sensor circuit high voltage (Bank 2 Sensor 1)
P0153|O2 sensor circuit slow response (Bank 2 Sensor 1)
P0154|O2 sensor circuit no activity detected (Bank 2 Sensor 1)
P0155|O2 sensor heater circuit malfunction (Bank 2 Sensor 1)
P0156|O2 sensor circuit malfunction (Bank 2 Sensor 2)
P0157|O2 sensor circuit low voltage (Bank 2 Sensor 2)
P0158|O2 sensor circuit high voltage (Bank 2 Sensor 2)
P0159|O2 sensor circuit slow response (Bank 2 Sensor 2)
P0160|O2 sensor circuit no activity detected (Bank 2 Sensor 2)
P0161|O2 sensor heater circuit malfunction (Bank 2 Sensor 2)
P0170|Fuel trim malfunction (Bank 1)
P0171|System too lean (Bank 1)
P0172|System too rich (Bank 1)
P0173|Fuel trim malfunction (Bank 2)
P0174|System too lean (Bank 2)
P0175|System too rich (Bank 2)
P0180|Fuel temperature sensor A circuit
P0190|Fuel rail pressure sensor circuit
P0200|Injector circuit malfunction
P0201|Injector circuit malfunction, cylinder 1
P0202|Injector circuit malfunction, cylinder 2
P0203|Injector circuit malfunction, cylinder 3
P0204|Injector circuit malfunction, cylinder 4
P0205|Injector circuit malfunction, cylinder 5
P0206|Injector circuit malfunction, cylinder 6
P0217|Engine over-temperature condition
P0219|Engine over-speed condition
P0220|Throttle / pedal position sensor B circuit
P0221|Throttle / pedal position sensor B range / performance
P0222|Throttle / pedal position sensor B circuit low input
P0223|Throttle / pedal position sensor B circuit high input
P0230|Fuel pump primary circuit malfunction
P0261|Cylinder 1 injector circuit low
P0264|Cylinder 2 injector circuit low
P0267|Cylinder 3 injector circuit low
P0270|Cylinder 4 injector circuit low
P0273|Cylinder 5 injector circuit low
P0276|Cylinder 6 injector circuit low
P0300|Random / multiple cylinder misfire detected
P0301|Cylinder 1 misfire detected
P0302|Cylinder 2 misfire detected
P0303|Cylinder 3 misfire detected
P0304|Cylinder 4 misfire detected
P0305|Cylinder 5 misfire detected
P0306|Cylinder 6 misfire detected
P0325|Knock sensor 1 circuit malfunction (Bank 1)
P0326|Knock sensor 1 circuit range / performance (Bank 1)
P0327|Knock sensor 1 circuit low input (Bank 1)
P0328|Knock sensor 1 circuit high input (Bank 1)
P0330|Knock sensor 2 circuit malfunction (Bank 2)
P0332|Knock sensor 2 circuit low input (Bank 2)
P0333|Knock sensor 2 circuit high input (Bank 2)
P0335|Crankshaft position sensor A circuit malfunction
P0336|Crankshaft position sensor A circuit range / performance
P0339|Crankshaft position sensor A circuit intermittent
P0340|Camshaft position sensor circuit malfunction (Bank 1)
P0341|Camshaft position sensor circuit range / performance (Bank 1)
P0345|Camshaft position sensor A circuit (Bank 2)
P0351|Ignition coil A primary / secondary circuit
P0352|Ignition coil B primary / secondary circuit
P0353|Ignition coil C primary / secondary circuit
P0354|Ignition coil D primary / secondary circuit
P0355|Ignition coil E primary / secondary circuit
P0356|Ignition coil F primary / secondary circuit
P0400|Exhaust gas recirculation flow malfunction
P0401|Exhaust gas recirculation flow insufficient
P0402|Exhaust gas recirculation flow excessive
P0410|Secondary air injection system malfunction
P0420|Catalyst system efficiency below threshold (Bank 1)
P0421|Warm-up catalyst efficiency below threshold (Bank 1)
P0430|Catalyst system efficiency below threshold (Bank 2)
P0431|Warm-up catalyst efficiency below threshold (Bank 2)
P0440|Evaporative emission control system malfunction
P0441|Evaporative emission control system incorrect purge flow
P0442|Evaporative emission control system leak detected (small leak)
P0443|EVAP purge control valve circuit malfunction
P0446|EVAP vent control circuit malfunction
P0450|EVAP pressure sensor malfunction
P0451|EVAP pressure sensor range / performance
P0452|EVAP pressure sensor low input
P0453|EVAP pressure sensor high input
P0455|Evaporative emission control system leak detected (large leak)
P0456|Evaporative emission control system leak detected (very small leak)
P0460|Fuel level sensor circuit malfunction
P0461|Fuel level sensor circuit range / performance
P0462|Fuel level sensor circuit low input
P0463|Fuel level sensor circuit high input
P0480|Cooling fan 1 control circuit malfunction
P0481|Cooling fan 2 control circuit malfunction
P0500|Vehicle speed sensor malfunction
P0501|Vehicle speed sensor range / performance
P0502|Vehicle speed sensor low input
P0503|Vehicle speed sensor intermittent / erratic / high
P0505|Idle air control system malfunction
P0506|Idle control system RPM lower than expected
P0507|Idle control system RPM higher than expected
P0510|Closed throttle position switch malfunction
P0520|Engine oil pressure sensor / switch circuit
P0560|System voltage malfunction
P0562|System voltage low
P0563|System voltage high
P0600|Serial communication link malfunction
P0601|Internal control module memory checksum error
P0603|Internal control module keep-alive memory (KAM) error
P0604|Internal control module RAM error
P0605|Internal control module ROM error
P0606|ECM / PCM processor fault
P0607|Control module performance
P0617|Starter relay circuit high
P0630|VIN not programmed or mismatch (ECM/PCM)
P0657|Actuator supply voltage circuit / open
P0700|Transmission control system malfunction
P0705|Transmission range sensor circuit malfunction (PRNDL input)
P0710|Transmission fluid temperature sensor circuit malfunction
P0711|Transmission fluid temperature sensor range / performance
P0712|Transmission fluid temperature sensor low input
P0713|Transmission fluid temperature sensor high input
P0715|Input / turbine speed sensor circuit malfunction
P0717|Input / turbine speed sensor circuit no signal
P0720|Output speed sensor circuit malfunction
P0725|Engine speed input circuit malfunction
P0740|Torque converter clutch circuit malfunction
P0741|Torque converter clutch circuit performance or stuck off
P0742|Torque converter clutch circuit stuck on
P0750|Shift solenoid A malfunction
P0751|Shift solenoid A performance or stuck off
P0752|Shift solenoid A stuck on
P0755|Shift solenoid B malfunction
P0756|Shift solenoid B performance or stuck off
P0757|Shift solenoid B stuck on
P0760|Shift solenoid C malfunction
P0765|Shift solenoid D malfunction
P0770|Shift solenoid E malfunction
P0771|Shift solenoid E performance or stuck off
P0773|Shift solenoid E electrical
P0850|Park / neutral switch input circuit
P1100|BARO sensor circuit (Toyota)
P1120|Accelerator pedal position sensor circuit (Toyota)
P1121|Accelerator pedal position sensor range / performance (Toyota)
P1125|Throttle control motor circuit (Toyota)
P1126|Magnetic clutch circuit (Toyota ETCS)
P1127|ETCS actuator power source circuit (Toyota)
P1128|Throttle control motor lock (Toyota)
P1129|Electric throttle control system (Toyota)
P1130|Air/fuel ratio sensor circuit range / performance (Bank 1 Sensor 1, Toyota)
P1133|Air/fuel ratio sensor circuit response (Bank 1 Sensor 1, Toyota)
P1135|Air/fuel ratio sensor heater circuit (Bank 1 Sensor 1, Toyota)
P1150|Air/fuel ratio sensor circuit range / performance (Bank 2 Sensor 1, Toyota)
P1153|Air/fuel ratio sensor circuit response (Bank 2 Sensor 1, Toyota)
P1155|Air/fuel ratio sensor heater circuit (Bank 2 Sensor 1, Toyota)
P1300|Igniter circuit malfunction, No. 1 (Toyota)
P1305|Igniter circuit malfunction, No. 2 (Toyota)
P1310|Igniter circuit malfunction, No. 3 (Toyota)
P1315|Igniter circuit malfunction, No. 4 (Toyota)
P1320|Igniter circuit malfunction, No. 5 (Toyota)
P1325|Igniter circuit malfunction, No. 6 (Toyota)
P1335|Crankshaft position sensor circuit, no signal while running (Toyota)
P1346|VVT sensor / camshaft position sensor circuit range / performance (Bank 1, Toyota)
P1349|Variable valve timing (VVT-i) system malfunction (Bank 1, Toyota)
P1351|VVT sensor / camshaft position sensor circuit range / performance (Bank 2, Toyota)
P1354|Variable valve timing (VVT-i) system malfunction (Bank 2, Toyota)
P1500|Starter signal circuit (Toyota)
P1520|Stop lamp switch signal malfunction (Toyota)
P1565|Cruise control main switch circuit (Toyota)
P1600|ECM battery back-up supply malfunction (Toyota)
P1605|Knock control CPU (Toyota)
P1630|Traction control system (Toyota)
P1633|ECM / ETCS circuit (Toyota)
P1645|Body ECU malfunction (Toyota)
P1656|Oil control valve (VVT-i OCV) circuit (Bank 1, Toyota)
P1663|Oil control valve (VVT-i OCV) circuit (Bank 2, Toyota)
P1725|Input turbine speed sensor circuit (Toyota)
P1730|Counter gear speed sensor circuit (Toyota)
P1760|Linear solenoid for line pressure control (Toyota)
P1780|Park / neutral position switch malfunction (Toyota)
U0001|High speed CAN communication bus
U0073|Control module communication bus off
U0100|Lost communication with ECM / PCM
U0101|Lost communication with TCM
U0121|Lost communication with ABS control module
U0140|Lost communication with body control module
U0155|Lost communication with instrument cluster
`;

export const DTC_DESC = {};
for (const line of D.trim().split('\n')) {
  const [code, desc] = line.split('|');
  DTC_DESC[code.trim()] = desc.trim();
}

// Detailed guidance: severity 1 (low) .. 3 (stop driving soon)
const G = (severity, causes, fix, note) => ({ severity, causes, fix, note });
export const DTC_GUIDE = {
  P0171: G(2, ['Vacuum leak (cracked PCV hose, intake gasket, brake booster hose)', 'Dirty or failing MAF sensor', 'Weak fuel pump or clogged fuel filter', 'Leaking exhaust before the A/F sensor'],
    'Clean the MAF sensor with MAF cleaner, then check all vacuum hoses and the PCV valve. Watch the long-term fuel trim on the Live tab: above +10% at idle that drops at higher RPM points to a vacuum leak.',
    'On the 3MZ-FE V6, the PCV hose under the throttle body and the intake plenum gasket are common lean-leak spots. P0171 and P0174 together usually mean one shared cause (MAF, PCV, fuel pressure).'),
  P0174: G(2, ['Vacuum leak', 'Dirty MAF sensor', 'Low fuel pressure', 'Intake gasket leak on bank 2'],
    'Same diagnosis path as P0171. If only bank 2 is lean, inspect the bank-2 intake runner gasket and injectors.', 'Bank 2 on the 3MZ-FE is the front (radiator-side) bank. Bank 1 holds cylinder 1 and sits at the rear (firewall side).'),
  P0172: G(2, ['Leaking injector', 'Fuel pressure regulator fault', 'Faulty A/F sensor', 'Very dirty air filter'],
    'Check the air filter first, then look at fuel trims. Strongly negative trims (below -10%) confirm the engine is getting too much fuel.'),
  P0175: G(2, ['Leaking injector on bank 2', 'Fuel pressure too high', 'A/F sensor bank 2'], 'Same diagnosis path as P0172 for bank 2.'),
  P0300: G(3, ['Worn spark plugs', 'Failing ignition coil', 'Vacuum leak', 'Low fuel pressure', 'Low compression'],
    'Avoid hard acceleration. Misfires overheat and destroy the catalytic converter. Check plugs and coils first.', 'The 3MZ-FE uses six coil-on-plug coils. Swapping a suspect coil to another cylinder and seeing if the misfire moves is a cheap test.'),
  P0420: G(1, ['Catalytic converter aging', 'Downstream O2 sensor fault', 'Exhaust leak', 'Engine running rich or misfiring for a long time'],
    'Fix any misfire or fuel-trim problem first. Check the rear O2 sensor voltage on the Live tab: a healthy cat gives a steady 0.6–0.8 V, a worn one makes it switch rapidly like the front sensor.',
    'Bank 1 is the rear manifold catalyst on the Kluger V6.'),
  P0430: G(1, ['Catalytic converter aging (bank 2)', 'Rear O2 sensor bank 2', 'Exhaust leak'], 'See P0420.'),
  P0440: G(1, ['Loose or worn fuel cap', 'Cracked EVAP hose', 'Charcoal canister / vent valve'], 'Tighten the fuel cap until it clicks, clear the code, and drive a few days.'),
  P0441: G(1, ['Purge valve (VSV) stuck', 'EVAP hose blocked or disconnected'], 'Inspect the purge VSV near the intake and its hoses.'),
  P0442: G(1, ['Fuel cap seal worn', 'Small EVAP hose crack', 'Canister leak'], 'Replace the fuel cap first (cheap and the most common cause), then smoke-test the EVAP system.'),
  P0446: G(1, ['Vent valve / canister close valve', 'Blocked vent'], 'Check the canister vent valve and its filter.'),
  P0455: G(1, ['Fuel cap missing / not tightened', 'Disconnected EVAP hose'], 'Check the fuel cap first.'),
  P0456: G(1, ['Fuel cap seal', 'Tiny EVAP leak'], 'Replace the fuel cap and re-test.'),
  P0128: G(1, ['Thermostat stuck open', 'Coolant temperature sensor'], 'Engine takes too long to warm up, which costs fuel and wears the engine. Replace the thermostat (use a genuine Toyota part).'),
  P0115: G(2, ['Coolant temperature sensor or wiring'], 'Check the ECT sensor connector, then the sensor itself.'),
  P0217: G(3, ['Low coolant', 'Failed fan', 'Water pump / thermostat', 'Head gasket'], 'Stop driving and let the engine cool. Check the coolant level only when the engine is cold.'),
  P0011: G(2, ['Low or dirty engine oil', 'VVT-i oil control valve (OCV) sticking', 'OCV filter clogged'], 'Check the oil level and change the oil. Then clean or replace the bank-1 OCV.'),
  P0021: G(2, ['Low or dirty engine oil', 'VVT-i oil control valve (bank 2)'], 'Check the oil level and change the oil. Then clean or replace the bank-2 OCV.'),
  P1349: G(2, ['Low/old engine oil', 'VVT-i OCV stuck', 'Timing belt jumped a tooth'], 'Change the oil, check the OCV. If the timing belt is overdue, inspect it urgently.', 'The 3MZ-FE has a timing belt (not a chain). Replace it about every 150,000 km. Overdue belts are a real risk.'),
  P1354: G(2, ['Low/old engine oil', 'VVT-i OCV bank 2', 'Timing belt alignment'], 'See P1349.'),
  P1135: G(2, ['A/F sensor heater failed (very common on Toyota)', 'EFI or A/F heater fuse', 'Wiring'], 'Usually needs a new front A/F sensor (Denso). Check the fuse first.'),
  P1155: G(2, ['A/F sensor heater failed (bank 2)', 'Fuse / wiring'], 'Usually needs a new front A/F sensor for bank 2.'),
  P1130: G(2, ['A/F sensor bank 1 failing', 'Exhaust leak'], 'Replace the bank-1 A/F sensor if the fuel trims and the sensor reading are erratic.'),
  P1150: G(2, ['A/F sensor bank 2 failing', 'Exhaust leak'], 'Replace the bank-2 A/F sensor if the fuel trims and the sensor reading are erratic.'),
  P0101: G(2, ['Dirty MAF sensor', 'Air leak after MAF', 'Clogged air filter'], 'Clean the MAF with MAF-specific cleaner (never touch the wires) and replace the air filter.'),
  P0505: G(1, ['Dirty throttle body', 'Vacuum leak'], 'Clean the throttle body and run an idle relearn.'),
  P0500: G(2, ['Vehicle speed sensor', 'ABS sensor wiring'], 'Check that the speedometer works. If not, test the VSS.'),
  P0700: G(2, ['A transmission fault is stored in the TCM'], 'Ask a workshop to read the transmission computer codes. Check the ATF level and condition.'),
  P0562: G(2, ['Weak alternator', 'Bad battery terminals', 'Battery failing'], 'Check the charging voltage on the Dashboard. It should be 13.5–14.7 V with the engine running.'),
  P0335: G(3, ['Crank sensor or wiring', 'Damaged reluctor'], 'The engine may stall or not start. Get it inspected.'),
  P0340: G(2, ['Cam sensor or wiring', 'Timing belt alignment'], 'Inspect the sensor and check the timing belt condition.'),
};
for (let c = 1; c <= 6; c++) {
  DTC_GUIDE['P030' + c] = G(3, [`Ignition coil cylinder ${c}`, `Spark plug cylinder ${c}`, `Injector cylinder ${c}`, 'Low compression on that cylinder'],
    `Swap the cylinder-${c} coil with a neighbour, clear the code and drive. If the misfire moves, replace the coil. If not, check the plug and the injector.`,
    'Cylinders 1, 3 and 5 are on bank 1 (rear), cylinders 2, 4 and 6 on bank 2 (front). The rear plugs need the intake plenum removed.');
}

const SYS = { P: 'Powertrain', B: 'Body', C: 'Chassis', U: 'Network' };
const PSUB = {
  0: 'Fuel and air metering / auxiliary emissions', 1: 'Fuel and air metering', 2: 'Fuel and air metering (injector circuit)',
  3: 'Ignition system or misfire', 4: 'Auxiliary emission controls', 5: 'Vehicle speed, idle control and auxiliary inputs',
  6: 'Computer and output circuits', 7: 'Transmission', 8: 'Transmission', 9: 'Transmission / control modules',
  A: 'Hybrid propulsion', B: 'Hybrid propulsion', C: 'Hybrid propulsion'
};

export function describeDTC(code) {
  const desc = DTC_DESC[code];
  const guide = DTC_GUIDE[code];
  const sys = SYS[code[0]] || 'Unknown';
  const manuf = code[1] === '1' || code[1] === '3';
  let fallback = `${sys} code`;
  if (code[0] === 'P') fallback = `${PSUB[code[2]] || 'Powertrain'} fault${manuf ? ' (manufacturer specific)' : ''}`;
  let severity = guide ? guide.severity : (code[0] === 'P' && code[2] === '3' ? 3 : 2);
  if (!guide && code[0] === 'P' && code[2] === '4') severity = 1;
  return {
    code,
    title: desc || fallback,
    known: !!desc,
    system: sys,
    manufacturer: manuf,
    severity,
    causes: guide ? guide.causes : [],
    fix: guide ? guide.fix : 'Look up this code for your exact model, and check wiring and connectors for the related sensor or actuator.',
    note: guide && guide.note,
  };
}

export const SEVERITY_LABEL = { 1: 'Low', 2: 'Moderate', 3: 'High' };
