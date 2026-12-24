<div align="center">

<a href="https://github.com/brijesh28-dev/ProPcRemote/raw/refs/heads/main/docs/assets/ProPcRemote_launch.mp4"><img src="docs/assets/hero-banner.png" alt="Pro PC Remote — Protocol v3 Encrypted PC & Mobile Companion" width="100%" /></a>

<br/>

<a href="https://github.com/brijesh28-dev/ProPcRemote/raw/refs/heads/main/docs/assets/ProPcRemote_launch.mp4"><img src="https://img.shields.io/badge/%E2%96%B6%20WATCH%20LAUNCH%20VIDEO-30s%20PRODUCT%20DEMO-EF4444?style=for-the-badge&logoColor=white" alt="Watch the 30-second Pro PC Remote Launch Video" /></a>&nbsp;
<a href="https://github.com/brijesh28-dev/ProPcRemote/releases/latest"><img src="https://img.shields.io/badge/DOWNLOAD%20LATEST-v1.0.1-22C55E?style=for-the-badge&logo=github&logoColor=white" alt="Download Pro PC Remote v1.0.1" /></a>

<br/><br/>

[![CI](https://github.com/brijesh28-dev/ProPcRemote/actions/workflows/ci.yml/badge.svg)](https://github.com/brijesh28-dev/ProPcRemote/actions/workflows/ci.yml)
[![Release v1.0.1](https://img.shields.io/badge/Release-v1.0.1-22C55E?style=flat-square&logo=github)](https://github.com/brijesh28-dev/ProPcRemote/releases/tag/v1.0.1)
[![.NET 10](https://img.shields.io/badge/.NET-10.0--windows-512BD4?style=flat-square&logo=dotnet)](PC/ProPcRemote.csproj)
[![Flutter](https://img.shields.io/badge/Flutter-Dart%203-02569B?style=flat-square&logo=flutter)](Mobile/pubspec.yaml)
[![Protocol v3](https://img.shields.io/badge/Protocol-v3%20E2E-18181B?style=flat-square)](#protocol-v3--security)
[![License: MIT](https://img.shields.io/badge/License-MIT-52525B?style=flat-square)](LICENSE)

**End-to-end encrypted Windows 10/11 companion host, headless CLI, and Flutter mobile remote over local Wi-Fi or hotspot.**

[Download Windows Installer (`v1.0.1`)](https://github.com/brijesh28-dev/ProPcRemote/releases/download/v1.0.1/ProPcRemote-v1.0.1-windows-setup.exe) ·
[Download Android APK (`v1.0.1`)](https://github.com/brijesh28-dev/ProPcRemote/releases/download/v1.0.1/ProPcRemote-v1.0.1-android.apk) ·
[All Releases](https://github.com/brijesh28-dev/ProPcRemote/releases)

</div>

---

> [!TIP]
> **New here? Start with the 30-second launch video:** [▶ Watch `ProPcRemote_launch.mp4` (30s demo)](https://github.com/brijesh28-dev/ProPcRemote/raw/refs/heads/main/docs/assets/ProPcRemote_launch.mp4) — shows live pairing, trackpad control, and encrypted file transfer between Windows and Android.

## Visual Overview

<div align="center">
  <img src="docs/assets/demo-overview.gif" alt="Pro PC Remote Desktop Control Deck and Mobile Companion Demo" width="100%" />
</div>

---

## Downloads (`v1.0.1`)

| Platform | Package | Notes |
| :--- | :--- | :--- |
| **Windows 10/11 (x64)** | [`ProPcRemote-v1.0.1-windows-setup.exe`](https://github.com/brijesh28-dev/ProPcRemote/releases/download/v1.0.1/ProPcRemote-v1.0.1-windows-setup.exe) | Self-contained Inno Setup 6 installer (WPF host + tray app + firewall setup) |
| **Android (API 23+)** | [`ProPcRemote-v1.0.1-android.apk`](https://github.com/brijesh28-dev/ProPcRemote/releases/download/v1.0.1/ProPcRemote-v1.0.1-android.apk) | Release Flutter APK with adaptive vector icon & hardware-backed key storage |

---

## Protocol v3 & Security

<div align="center">
  <img src="docs/assets/protocol-v3-flow.gif" alt="Protocol v3 Mutual Handshake and Priority Binary Channels" width="100%" />
</div>

1. **Discovery (`UDP 45555`)**: Mobile discovers LAN hosts via `PROPC_DISCOVER` / `PROPC_ACK`, scans the pairing QR payload, or connects to a saved PC profile with **Wake-on-LAN (WoL)** support.
2. **Mutual Identity Handshake (`TCP 45556`)**: Protocol v3 (`HELLO3` → `WELCOME3` → `AUTH3` → `READY3`) binds static identity keys, ephemeral X25519 keys, device ID, capabilities, and nonces into an HKDF-SHA256 transcript (`AES-256-GCM`), with backward-compatible Protocol v2 support.
3. **Prioritized Binary Framing (`BinaryFrameCodec`)**: Replaces double-Base64 lines with length-prefixed encrypted binary frames across three lanes so bulk transfers never stall cursor or presentation input:
   - `0x01` **Control** — Auth confirmation, commands, responses, and policy updates
   - `0x02` **Input (Priority)** — 60 Hz mouse deltas, keyboard chords, and presentation slides
   - `0x03` **Bulk** — 4x pipelined 1 MB file chunks with SHA-256 integrity checks

See [docs/PROTOCOL_V3.md](docs/PROTOCOL_V3.md) and [docs/PROTOCOL_V2.md](docs/PROTOCOL_V2.md) for wire layouts and shared test vectors.

---

## Features

### Windows Companion & Headless CLI (`PC/`)
- **WPF Control Deck & System Tray**: Dark (`IsoDark`) and Light (`IsoLight`) themes, multi-resolution vector app & tray branding, live CPU/RAM/Disk/GPU/battery telemetry, clickable LAN IPv4 chips, and bridge pause/disconnect controls.
- **Device Trust & Policy Gates**: 6-digit PIN + QR pairing, DPAPI-encrypted 5-device allowlist with per-device permissions, Safe Mode, and toggleable `AllowInput`, `AllowFileAccess`, `AllowPowerControls`, and `RestrictFilesToUserProfile` guards.
- **Persistent Activity Log**: Category, date, time-window, session, and keyword filters with clipboard copy and `.txt` / `.log` / `.csv` export.
- **Headless CLI (`propcremote-cli`)**: Run `serve --safe-mode --user-files-only`, inspect `sysinfo`, generate `pin` / `qr --json`, and manage `devices` / `revoke` from any terminal.

### Mobile Companion (`Mobile/`)
- **60 Hz Trackpad & Keyboard**: Smooth 1-finger delta coalescing, 2-finger scroll & right-click, Drag Lock, optional instant tap-to-click, sticky `Ctrl`/`Alt`/`Shift`/`Win` modifier chords, F1–F12 keys, composed text input (sent on Submit/Send), and phone clipboard paste.
- **Presentation Mode & Custom Macro Deck**: Slide navigation / blackout deck inside the touchpad workspace with persistent stopwatch timer plus validated, confirmation-aware multi-key shortcut tiles (`CustomMacro`).
- **System Controls & Screen Snapshot**: Quick power/lock actions (gated consistently by confirmation dialog & biometrics), audio/brightness sliders, running window/app manager, Wi-Fi disconnect warning, and on-demand refreshable PC screen snapshot viewer.
- **Files, Share-to-PC & Wake-on-LAN**: Browse Windows drives (current-folder filtering), download into Android Downloads with SHA-256 verification status, upload immediately via `file_picker` or Android **Share-to-PC** (`SEND` and `SEND_MULTIPLE`, queued FIFO without blocking dialogs), manage resumable transfers bound to the original PC & folder, and wake saved PCs over LAN.

---

## Quick Start (Build From Source)

### Prerequisites
- **Windows Host & CLI**: Windows 10/11 (x64), [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) (`net10.0-windows`), [Inno Setup 6](https://jrsoftware.org/isinfo.php) (for installer packaging).
- **Mobile Client**: [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart `^3.11.5`), Android SDK (API 23+ `minSdk`).

### Windows Host, CLI & Installer

```powershell
# Run architecture guard & xUnit tests
./scripts/check_architecture.ps1
dotnet test PC/Tests/ProPcRemote.Tests.csproj -c Release

# Launch WPF app or headless CLI
dotnet run --project PC/ProPcRemote.csproj
dotnet run --project PC/Cli/ProPcRemote.Cli.csproj -- status

# Publish self-contained win-x64 binaries & compile Inno Setup installer
dotnet publish PC/ProPcRemote.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o PC/Dist
dotnet publish PC/Cli/ProPcRemote.Cli.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o PC/Cli/Dist
iscc PC/Setup.iss
```

### Mobile (Flutter)

```powershell
cd Mobile
flutter pub get

# Static analysis, unit/widget tests & Release APK
flutter analyze --fatal-infos
flutter test
flutter build apk --release
```

---

## Project Structure

```text
ProPcRemote/
├── PC/                         # Windows host (.NET 10 WPF + WinForms tray)
│   ├── Assets/                 # Multi-res .ico, tray .ico, 1024px .png & .svg
│   ├── Backend/                # CryptoService, PairingService, CommandDispatcher, SystemControllers
│   ├── Cli/                    # Headless CLI (propcremote-cli)
│   ├── Tests/                  # xUnit unit & loopback protocol integration tests
│   ├── Themes/                 # IsoDark & IsoLight WPF resource dictionaries
│   ├── NetworkServer.cs        # Protocol v2/v3 TCP & UDP transport
│   └── Setup.iss               # Inno Setup 6 installer script
├── Mobile/                     # Cross-platform Flutter client (Riverpod 3.x MVVM)
│   ├── android/ & ios/         # Adaptive vector launcher icons & iOS AppIcon set
│   ├── assets/icon/            # Master SVG & 1024x1024 mobile icon assets
│   ├── lib/core/               # Protocol v2/v3 codecs, crypto, storage & services
│   ├── lib/data/               # Transport, WoL, file repositories & transfer queue
│   ├── lib/presentation/       # Dashboard, Touchpad, Presentation, Controls, Macros, Files, Settings
│   └── test/                   # Unit, crypto, transport, ViewModel & widget tests
├── docs/
│   ├── assets/                 # README banner & animated showcase GIFs
│   ├── PROTOCOL_V2.md          # Protocol v2 specification
│   └── PROTOCOL_V3.md          # Protocol v3 specification & binary framing
├── scripts/
│   └── check_architecture.ps1  # Cross-repo architecture fitness check
└── .github/workflows/ci.yml    # Automated .NET 10 & Flutter CI
```

---

## Documentation & Policies

- [Protocol v3 Specification](docs/PROTOCOL_V3.md) — Mutual identity handshake, HKDF schedule, and prioritized binary framing.
- [Protocol v2 Specification](docs/PROTOCOL_V2.md) — Legacy encrypted line protocol.
- [Security Policy](SECURITY.md) — Threat model, LAN safeguards, Safe Mode guarantees, and vulnerability reporting.
- [Contributing Guide](CONTRIBUTING.md) — Architecture boundaries, local test gates, and PR checklist.

---

## License

Released under the [MIT License](LICENSE).
