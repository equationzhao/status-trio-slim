# Status Trio Slim

Status Trio Slim is a macOS menu bar monitor for Apple Silicon Macs. The outer ring shows battery charge, the center shows the power source, and the dots below show Wi-Fi status. Hover over the icon to open the hardware and battery panel.

- **Power.** See charger input, battery charging or discharge, and system power in watts. Click the battery heading for battery health, temperature, cycle count, and recent high-energy apps. The leaf toggles Low Power Mode. Automatic Low Power Mode uses a 25% threshold by default.
- **Hardware.** The four cards show CPU and GPU utilization, memory use, and SSD capacity. The row below shows network traffic, fan speed, and disk throughput. Click a card or a reading to inspect its details.
- **Sampling.** With the panel closed, hardware history samples at most once every five seconds. Opening the panel switches to its configured cadence. Wi-Fi signal events update the indicator directly, and disk totals and per-volume rates share one device read per sample.

## Build and install

Use Xcode with the macOS 26 SDK or later. The deployment target is macOS 13. To compile the app executable from the repository root, run `swift build -c release --product StatusTrio`.

To build the installable app with Low Power Mode controls, use an Apple Development or Developer ID Application signing identity. The app and its privileged helper must use the same Apple Developer team. For a personal build, set `clientTeamIdentifier` in `Sources/PowerHelperProtocol/PowerHelperProtocol.swift` to your Team ID, then use the SHA-1 hash of the matching signing identity from your keychain.

```sh
security find-identity -v -p codesigning
CODE_SIGN_IDENTITY='<signing identity SHA-1>' bash scripts/build-slim.sh
```

Move `dist/Status Trio Slim.app` to `/Applications` and open it. When macOS requests approval for the power helper, allow it in **System Settings → General → Login Items**. Open **Settings…** at the bottom of the panel to adjust battery and hardware monitoring preferences.

## Development

The project uses Swift Package Manager. `Sources/StatusTrioCore` contains the menu bar UI and monitoring code. `Sources/StatusTrioPowerHelper` implements privileged power operations and shares its XPC protocol with the app through `Sources/PowerHelperProtocol`. The bundled defaults are in `Support/SlimDefaults.plist`.

Run the included regression tests with `swift test`.

## Credits

Based on Status Trio v1.10.5 by lingyired, distributed under the Apache License 2.0. The AppleSiliconDDC-derived code includes its MIT license in `Sources/DDCPrivateAPI`. [Upstream source](https://github.com/lingyired/status-trio/tree/83653ac4981045f2b0bd08800a222ca3e9acf473) · [License](LICENSE) · [Notices](NOTICE)
