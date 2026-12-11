# Pro PC Remote — Mobile App

Cross-platform Flutter companion client for [Pro PC Remote](../README.md).

## Tech Stack
- **Flutter / Dart 3** (`sdk: ^3.11.5`)
- **State & DI**: `flutter_riverpod` 3.x (feature-first MVVM under `lib/presentation/` + core services under `lib/core/`)
- **Security**: Protocol v2 (`X25519` + `HKDF-SHA256` + `AES-256-GCM`) via `cryptography`, `flutter_secure_storage`, and `local_auth` biometrics

## Run Checks

```powershell
flutter pub get
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter build apk --debug
```

See the root [README.md](../README.md) and [Protocol v2 Specification](../docs/PROTOCOL_V2.md) for architecture and wire protocol documentation.
