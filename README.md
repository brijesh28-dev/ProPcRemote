# Pro PC Remote

[![CI](https://github.com/brijesh28-dev/ProPcRemote/actions/workflows/ci.yml/badge.svg)](https://github.com/brijesh28-dev/ProPcRemote/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![.NET 10](https://img.shields.io/badge/.NET-10.0--windows-512BD4)](PC/ProPcRemote.csproj)
[![Flutter](https://img.shields.io/badge/Flutter-Dart%203-02569B)](Mobile/pubspec.yaml)

**Pro PC Remote** is an open-source, end-to-end encrypted remote control suite for **Windows 10/11** and **Android/Flutter**. It lets you control your Windows PC over your local network with a multi-touch trackpad, full keyboard & modifier chords, media/volume/display controls, running app management, system telemetry, screen capture, and chunked bi-directional file transfers—all protected by **Protocol v2** (X25519 + HKDF-SHA256 + AES-256-GCM).

---

## Features

### Windows Companion & CLI (`PC/`)
- **WPF Desktop Host + System Tray**: Live connection state, pause/disconnect controls, PIN countdown & one-click copy, clickable LAN IPv4 addresses, paired device allowlist with individual revocation, filterable/exportable logs, and Windows startup toggle (`asInvoker`).
- **Headless CLI (`propcremote-cli`)**: Run the encrypted server headless (`serve --safe-mode --user-files-only`), inspect live system telemetry (`sysinfo`), generate pairing PINs/QRs (`pin`, `qr --json`), and manage paired devices (`devices`, `revoke`).
- **Granular Host Controls & Safe Mode**: Core Audio COM master volume/mute, brightness & screen sleep, running process inspection/focus/close/kill, clipboard sync, screenshot capture, and chunked atomic file transfers.
- **Safety Policies**: Safe Mode, toggleable `AllowInput`, `AllowFileAccess`, `AllowPowerControls`, optional `RestrictFilesToUserProfile`, and symlink/junction/sensitive-directory guards (`%LOCALAPPDATA%\ProPcRemote` blocked).

### Mobile Companion (`Mobile/`)
- **Multi-Touch Trackpad & Keyboard**: 1-finger pointer movement (60 Hz delta coalescing), 2-finger vertical scroll & right-click, Drag Lock, `Ctrl`/`Alt`/`Shift`/`Win` sticky ModifierBar chords, expandable F1–F12 keys, and phone clipboard paste.
- **System Controls Hub**: Favoritable actions, search across categories and commands, live PC screenshot preview modal (`InteractiveViewer`), running app manager, audio/mute sliders, and biometric + dialog confirmation gates for destructive actions.
- **File Browser & Chunked Transfers**: Browse Windows drives, create folders, rename, delete, inspect file metadata, download to phone storage, upload files from phone via `file_picker`, and track pauseable transfers.
- **Security & UX**: Hardware-backed credential storage (`flutter_secure_storage`), optional biometric app unlock (`local_auth`), Dark & Light Material themes (`AppPalette`), `Reduce Motion` accessibility support, QR pairing + Manual IP fallback, and Protocol v2 diagnostics viewer.

---

## Architecture

```mermaid
flowchart LR
    Mobile["Mobile App (Flutter + Riverpod MVVM)"] <-->|"UDP 45555 Discovery\n(PROPC_DISCOVER / PROPC_ACK)"| PCNet["PC NetworkServer (.NET 10)"]
    Mobile <-->|"TCP 45556 Protocol v2\nWELCOME2 / AUTH2 + AES-256-GCM"| PCNet
    PCNet --> Dispatcher["CommandDispatcher\n(Ordered Input Channel + Policy Gates)"]
    Dispatcher --> Sys["Input / Core Audio / Display / Apps / File I/O"]
    PCNet <--> Pairing["PairingService\n(DPAPI 5-Device Allowlist + PIN/QR)"]
```

1. **Discovery & Pairing**: Mobile broadcasts `PROPC_DISCOVER` over UDP `45555` (or scans a v2 QR payload / enters LAN IP manually).
2. **Encrypted Session (Protocol v2)**: Every TCP connection on port `45556` runs a fresh ephemeral X25519 key exchange (`WELCOME2` → `AUTH2`) paired with HMAC-SHA256 transcript verification and directional HKDF-SHA256 `AES-256-GCM` keys (`M2P` / `P2M`). See [docs/PROTOCOL_V2.md](docs/PROTOCOL_V2.md) for byte layouts and wire framing.

---

## Quick Start

### Prerequisites
- **Windows Host & CLI**: Windows 10/11 (x64), [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) (`net10.0-windows`).
- **Mobile App**: [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart SDK `^3.11.5`), Android SDK (API 23+ `minSdk` for biometric hardware storage).

### 1. Run & Test the Windows Host & CLI

```powershell
# Run PC unit & loopback integration tests (xUnit)
dotnet test PC/Tests/ProPcRemote.Tests.csproj

# Launch the WPF Windows companion app
dotnet run --project PC/ProPcRemote.csproj

# Or run headless CLI subcommands
dotnet run --project PC/Cli/ProPcRemote.Cli.csproj -- status
dotnet run --project PC/Cli/ProPcRemote.Cli.csproj -- qr --json
dotnet run --project PC/Cli/ProPcRemote.Cli.csproj -- serve --safe-mode
```

### 2. Analyze, Test & Build the Mobile App

```powershell
cd Mobile
flutter pub get

# Static analysis & widget/unit tests
flutter analyze --fatal-infos
flutter test

# Build Android debug APK
flutter build apk --debug
```

---

## Project Structure

```text
ProPcRemote/
├── PC/                         # Windows host (.NET 10 WPF + WinForms tray)
│   ├── Backend/                # CryptoService, PairingService, CommandDispatcher, SystemControllers
│   ├── Cli/                    # Headless CLI tool (propcremote-cli)
│   ├── Tests/                  # xUnit unit & loopback protocol integration tests
│   ├── Themes/                 # Fluent-inspired Light & Dark WPF resource dictionaries
│   ├── NetworkServer.cs        # Bounded-frame TCP/UDP Protocol v2 transport
│   ├── MainWindow.xaml(.cs)    # Desktop dashboard, pairing QR, device allowlist & logs
│   └── Setup.iss               # Inno Setup 6 installer script
├── Mobile/                     # Cross-platform Flutter client (Riverpod 3.x MVVM)
│   ├── lib/core/               # Cryptography, Protocol v2 codec, CredentialStore, NetworkService, Themes
│   ├── lib/presentation/       # Dashboard, Touchpad, Controls, Files, Settings & QR Scanner UI
│   └── test/                   # Unit, ViewModel, crypto, storage migration & widget tests
├── docs/
│   └── PROTOCOL_V2.md          # Wire protocol & cryptographic specification
├── .github/
│   ├── workflows/ci.yml        # Automated .NET & Flutter CI
│   └── ISSUE_TEMPLATE/         # Bug & feature templates
├── CONTRIBUTING.md
├── SECURITY.md
├── CODE_OF_CONDUCT.md
└── LICENSE
```

---

## Documentation

- [Protocol v2 Specification](docs/PROTOCOL_V2.md) — Key exchange, directional AES-256-GCM framing, auth modes, and command namespaces.
- [Security Policy](SECURITY.md) — Threat model, LAN safeguards, Safe Mode guarantees, and vulnerability reporting.
- [Contributing Guide](CONTRIBUTING.md) — Architecture rules, local test gates, and pull request workflow.

---

## License

Released under the [MIT License](LICENSE).
