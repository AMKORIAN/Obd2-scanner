# Pulse OBD

A professional Bluetooth OBD-II scanner that runs in the browser. Built for a 2006 Toyota Kluger 3.3 V6 (3MZ-FE), and works with most petrol cars from 1996 onward.

## Features
- **Bluetooth LE connection** to ELM327-compatible adapters (Vgate, Veepeak, OBDLink CX, Konnwei, generic "OBDII" / "V-LINK"), using Web Bluetooth.
- **Live data:** reads every Mode 01 PID your car supports (RPM, speed, load, coolant, fuel trims, O2/A/F sensors, MAF, MAP, timing, catalyst temps, voltage…), with search, categories, sparklines, a 4-channel live chart and CSV recording/export.
- **Trouble codes:** stored (03), pending (07) and permanent (0A) codes, plain-English descriptions, likely causes, fixes and Kluger V6 tips, freeze frame (02) and readiness monitors.
- **Clear codes** (04) with a confirmation sheet, an automatic rescan, and a "came back after clearing" flag so you know whether a repair worked.
- **Engine health score** from fuel trims, idle quality, MAF airflow, cooling, charging voltage, catalyst activity, codes and readiness, with per-system scores and concrete suggestions.
- **Driving coach:** a trip score (A+ to F) with a list of what you do wrong (harsh acceleration and braking, cold-engine revving, speeding, long idling, flooring it, labouring the engine, jerky inputs) and what you do well, plus trip history and trends.
- **Trip recording and export:** every trip is stored on the device (IndexedDB) with all sensor readings once a second, driving events, codes and the health score. Open any trip to replay its charts. Export everything as a ZIP (HTML report with charts, a CSV per trip, code history, live session, full backup), or a single trip's CSV/report. Backups can be restored. The live chart can be saved as a PNG.
- **Extras:** automatic 0–100 km/h timer, voice coach, overheating and charging alerts, live fuel economy, a 3MZ-FE service planner (including the timing belt), an adapter terminal, keep-screen-awake while driving, and a **demo car** to try everything without the car.

## Use it
1. Host it over HTTPS (GitHub Pages works: Settings → Pages → Deploy from branch → `main` / root).
2. **iPhone/iPad:** open the URL in **Bluefy** (Safari has no Web Bluetooth). **Android/PC:** Chrome or Edge.
3. Plug in the adapter, turn the ignition ON, tap **Connect adapter**, pick the adapter (the Vgate iCar Pro 2S shows up as `IOS-Vlink`). Don't pair it in iOS Settings.

Add `?demo` to the URL to start the simulator straight away.

## Files
`index.html`, `css/app.css`, `js/elm.js` (BLE + ELM327 protocol), `js/pids.js` (PID decoding), `js/dtc.js` (code database), `js/analysis.js` (health + driving), `js/sim.js` (demo car), `js/db.js` (on-device storage), `js/export.js` (reports, CSV, ZIP), `js/app.js` (UI). No build step and no dependencies.

The health and driving scores are heuristics, not a replacement for a mechanic. Don't operate the phone while driving.
