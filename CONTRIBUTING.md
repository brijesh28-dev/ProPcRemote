# Contributing to Pro PC Remote

Thank you for contributing to **Pro PC Remote**!

## Development Setup

### Windows Companion (`PC/`)
- **SDK**: [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) on Windows 10/11 (`net10.0-windows`).
- Run unit and loopback integration tests:
  ```powershell
  dotnet test PC/Tests/ProPcRemote.Tests.csproj
  ```
- Build headless CLI:
  ```powershell
  dotnet build PC/Cli/ProPcRemote.Cli.csproj -c Release
  ```

### Mobile Client (`Mobile/`)
- **SDK**: Flutter stable (Dart `^3.11.5`) + Android SDK (API 23+ `minSdk`).
- Note for Windows contributors on multi-drive setups (e.g., Pub cache on `C:\` and workspace on `S:\` or `D:\`): [Mobile/android/gradle.properties](Mobile/android/gradle.properties) sets `kotlin.incremental=false` to avoid Kotlin's cross-drive incremental cache root crash.
- Run static analysis and tests:
  ```powershell
  cd Mobile
  flutter analyze --fatal-infos
  flutter test
  ```

## Architecture & Coding Guidelines

- **PC Host**:
  - Keep input dispatch fast and ordered via the per-client `Channel` in [PC/Backend/CommandDispatcher.cs](PC/Backend/CommandDispatcher.cs).
  - Never bypass path/symlink/secret-directory guards (`%LOCALAPPDATA%\ProPcRemote`) in [PC/Backend/SystemControllers.cs](PC/Backend/SystemControllers.cs).
  - Preserve Protocol v2 transcript and bounds checks across [PC/NetworkServer.cs](PC/NetworkServer.cs) and [PC/Backend/PairingService.cs](PC/Backend/PairingService.cs).
- **Mobile**:
  - Feature-first MVVM with **Riverpod 3.x** (`Notifier` / `AsyncNotifier`) and context-free dependency injection via [Mobile/lib/core/providers/app_providers.dart](Mobile/lib/core/providers/app_providers.dart).
  - Use `context.palette` (`AppPalette` `ThemeExtension`) so Dark and Light modes stay consistent.
  - Store secrets only in `CredentialStore` (`flutter_secure_storage`), never in plaintext `SharedPreferences`.

## Pull Request Checklist

1. Add or update unit/widget/integration tests covering your changes.
2. Verify all local checks pass before opening a PR:
   - `dotnet test PC/Tests/ProPcRemote.Tests.csproj`
   - `flutter analyze --fatal-infos`
   - `flutter test`
3. Keep wire-protocol changes synchronized between C# (`PC/`) and Dart (`Mobile/`) and update [docs/PROTOCOL_V2.md](docs/PROTOCOL_V2.md).
