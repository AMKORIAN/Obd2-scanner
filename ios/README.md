# Kluger Drive

A CarPlay-style iPhone app for a 2006 Toyota Kluger 3.3 V6, with Apple Maps and the Pulse OBD scanner built in. Runs on iOS 17 or later, in either orientation.

## Install
1. On the Mac, install Xcode from the App Store. Open it once, accept the licence and tick **iOS** if it offers a list of platforms. Then open `KlugerDrive.xcodeproj`.
2. In Xcode > Settings > Accounts, add your Apple Account.
3. Click **KlugerDrive** at the top of the file list, then **Signing & Capabilities**, and choose your name as the Team. If Xcode says the bundle identifier is taken, change it to something unique.
4. Plug in the iPhone, trust the Mac, and turn on **Settings > Privacy & Security > Developer Mode** on the phone. The switch appears after Xcode has seen the phone.
5. Choose the iPhone at the top of Xcode and press the play button.
6. The first time, allow yourself on the phone under **Settings > General > VPN & Device Management**.

With a free Apple Account the app stops opening after 7 days. Press play in Xcode again to renew it; trips and settings are kept.

## What's where
- `KlugerDrive/Core`: OBD protocol, sensor decoding, scoring, demo car, voice phrases and route tracking. No UI, checked by `tests/main.swift`.
- `KlugerDrive/Services`: Bluetooth, navigation, music, contacts, calendar, weather, trips.
- `KlugerDrive/UI`: the screens.
- `KlugerDrive/Resources/dtc.json`: exported from the web scanner's `js/dtc.js`.
- `scripts/shots.sh`: takes the simulator screenshots.
