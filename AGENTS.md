# ProPcRemote Agent Routing & Stack Guide

## Detected Repository Stack
- **Mobile (`Mobile/`)**: Flutter (`sdk: ^3.11.5`, Dart 3), `flutter_riverpod` (`^3.3.2`), `mobile_scanner`, `cryptography`, `local_auth`, `shared_preferences`, Android/iOS, `flutter test`.
- **PC Host & CLI (`PC/`, `PC/Cli/`)**: .NET 10 (`net10.0-windows`) C# WPF + WinForms (`AllowUnsafeBlocks`), TCP server (`NetworkServer.cs`), crypto/pairing (`CryptoService.cs`, `PairingService.cs`), Windows input/media/system controllers, Inno Setup (`PC/Setup.iss`).

## Intent -> Skill Routing Table

| Intent / Task | Scope | Skill to Read & Announce | Notes / Trigger |
| :--- | :--- | :--- | :--- |
| Multi-step feature design, refactor, or architecture plan | Global | `writing-plans` | Outline edge cases, files to touch, and checks before editing. |
| New feature or bugfix implementation | Global | `test-driven-development` | Write failing test first (Dart or .NET), then implement. |
| Bug, crash, connection failure, or failing test | Global | `systematic-debugging` | Reproduce -> trace evidence -> failing test -> root-cause fix -> verify. |
| Claiming any task done, fixed, or passing | Global | `verification-before-completion` | Run `flutter test` / `flutter analyze` / `dotnet build` after final edit. |
| Checking library APIs, Riverpod/package usage, or SDK flags | Global | `context7-mcp` | Query live Context7 docs via `context7` MCP (`resolve-library-id` -> `query-docs`). |
| Discovering or adding a missing capability/skill | Global | `find-skills` | Use when a new stack/tool workflow is needed. |
| Gemini API / Gemini Live / multimodal SDK work | Plugin | `gemini-api-dev` (or sibling `gemini-api` skills) | Only if integrating Gemini APIs. |
| Flutter feature layout, MVVM layers, folder/package boundaries | Project | `flutter-architecture` | Use for `Mobile/lib/` structure, screens, repositories, services. |
| Flutter state, Riverpod 3.x `Notifier`/`AsyncNotifier`, DI overrides | Project | `state-management-riverpod` | Use for providers, `ref.watch`/`ref.read`/`ref.listen`, `ProviderScope`. |
| Flutter unit/widget/integration tests & fakes | Project | `testing-strategy` | Use for `Mobile/test/`, `ProviderContainer` overrides, and fakes. |
| .NET 10, WPF, WinForms, Windows P/Invoke, or MSBuild APIs | Project | `microsoft-docs` | Use for `PC/` C#/.NET/Windows questions and API verification. |
| Auditing crypto, pairing, auth, TCP framing, or unsafe/config footguns | Project | `sharp-edges` | Use when modifying `CryptoService`, `PairingService`, `NetworkServer`, `local_auth`, or `cryptography`. |
| Live web UI inspection or browser E2E testing | MCP | `playwright` MCP | Already configured globally if web verification is needed. |
