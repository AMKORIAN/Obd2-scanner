# Drivewell

Drivewell is a local-first OBD-II dashboard for reading standard engine and emissions data from a serial ELM327 adapter. The interface is designed for phones and desktops, and scan history stays in that browser's local storage.

## Start Drivewell

1. Install Node.js if it is not already available.
2. On your computer, open a terminal in this folder and run `node serve.mjs`.
3. Keep your phone and computer on the same Wi-Fi network. The terminal prints an address such as `http://192.168.1.20:8765`; open it in Safari on your iPhone for the dashboard and sample report.
4. In Safari, tap **Share → Add to Home Screen** to keep the dashboard on your home screen.

The computer runs the local web server, so leave its terminal open while using Drivewell. If Windows asks whether Node.js can accept connections on your private network, allow access while on your home Wi-Fi. Press Ctrl+C in the terminal when finished. The local Wi-Fi address uses HTTP and is for the dashboard/sample report; the BLE browser API requires HTTPS.

## iPhone scanner support

The Vgate iCar Pro 2S advertises as `IOS‑Vlink`. Drivewell now includes a Web Bluetooth connection for that BLE device. To scan on iPhone, open Drivewell from an **HTTPS** address in the Bluefy browser, tap **Scan my car**, and select `IOS‑Vlink`. Safari itself does not provide websites with Bluetooth access; Bluefy supplies Web Bluetooth and requires HTTPS. The local Wi-Fi HTTP address above cannot connect to the scanner. Host these static Drivewell files on an HTTPS site you control to use BLE from Bluefy. Scan history remains in that browser's local storage.

The BLE connection uses the Vgate/ELM BLE GATT characteristics for notifications and commands. Adapter firmware variants may expose a different service, so a connection still needs confirmation against the physical scanner.

For desktop serial access, open [http://localhost:8765](http://localhost:8765) on the computer running the server.

## Adapter and vehicle notes

- Supports serial ELM327-style adapters exposed as a Windows COM port, including many Bluetooth Classic adapters and USB adapters.
- Bluetooth Low Energy adapters that use a vendor-specific GATT service and do not expose a serial port are not supported by this version.
- Standard OBD-II engine and emissions services are read: stored, pending, and permanent trouble codes; readiness status; VIN where the vehicle provides it; and common live PIDs.
- Some adapters use a serial speed other than 38400 baud. If the connection fails, check the adapter documentation and Windows COM port settings.
- The scan only sends read commands. It does not erase codes or change vehicle settings.
- This cannot scan every module. ABS, airbags, transmission, and other systems may need a vehicle-specific scan tool. A trouble code is a diagnostic lead, not a confirmed failed part.
- Do not use live readings while driving. Park safely before connecting or operating the app.

## Privacy

Drivewell makes no third-party network requests. On your phone, the page is served directly from your computer over your home Wi-Fi. Scan summaries are saved in this browser's local storage. The sample report is illustrative and is clearly labeled in the interface.
