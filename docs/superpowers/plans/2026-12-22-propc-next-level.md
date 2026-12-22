# ProPcRemote Next-Level Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver trustworthy Protocol v3 security, low-latency prioritized input/transfer transport, multi-PC + multi-client support, and top community-requested remote features (Wake-on-LAN, Presentation Mode, Custom Macro Deck, Clipboard Sync, Share-to-PC) across both Windows PC Host/CLI and Flutter Mobile.

**Architecture:** Both endpoints share a Noise-inspired Protocol v3 identity-bound handshake (`DH(e,e) || DH(e,s_peer) || DH(s_local,e_peer)`) with `HKDF-SHA256`, per-device permission enforcement on the Windows host, and priority-lane TX queues separating real-time input/control traffic from bulk `BIN3` file chunks. Mobile follows feature-first Riverpod 3.x MVVM (`core/` -> `data/` -> `presentation/`) while Windows Host & CLI share `Backend` services (`PairingService`, `IRemotePolicyStore`, `CommandDispatcher`, `NetworkServer`).

**Tech Stack:** .NET 10 (`net10.0-windows`, NSec.Cryptography/libsodium, WPF + WinForms, xUnit), Flutter (`sdk: ^3.11.5`, Dart 3, `flutter_riverpod ^3.3.2`, `cryptography`, `shared_preferences`, `flutter_test`).

**Spec:** [PROTOCOL_V3.md](file:///s:/MyWORK/ProPcRemote/docs/PROTOCOL_V3.md) and [PROTOCOL_V3_VECTORS.json](file:///s:/MyWORK/ProPcRemote/docs/PROTOCOL_V3_VECTORS.json).

## Global Constraints

- Both C# (`PC/ProPcRemote.csproj`, `PC/Cli/ProPcRemote.Cli.csproj`, `PC/Tests/ProPcRemote.Tests.csproj`) and Dart (`Mobile/`) must compile cleanly (`dotnet build`, `flutter analyze`) and pass all unit/widget tests (`dotnet test`, `flutter test`).
- Preserve Protocol v2 backward compatibility for existing tests (`CryptoServiceTests`, `NetworkServerTests`, `crypto_service_test.dart`) while upgrading live handshakes to Protocol v3 (`HELLO3`/`WELCOME3`/`AUTH3`/`READY3`) and enforcing identity proof.
- Never persist QR-delivered ephemeral PINs to disk or allow unauthenticated `AUTH_FAIL` to wipe stored pairing tokens.
- Keep `View` widgets dumb (`ConsumerWidget`) and keep `dart:io`/socket/crypto primitives out of `presentation/`.
- Every new PC command or macro action must respect `SafeModeEnabled` and per-device permissions (`AllowInput`, `AllowFiles`, `AllowPower`, `AllowApps`).

## Review Focus

1. **Impostor server offline PIN attack:** An active MITM presenting a victim PC's `pcIdPub` without holding the PC's static private key `s_s` must derive completely different session/proof keys and fail verification (`impostor_pin_recovery_test.dart` must pass).
2. **Headless CLI unapproved PIN pairing:** `propcremote-cli serve` must require interactive terminal confirmation (showing device name, IP, and 6-digit SAS code) unless `--auto-approve-pin` is explicitly passed, and timeout/deny cleanly.
3. **Input latency under 512 MB file transfer:** High-frequency `MOUSE:MOVE` and `KEY:` frames must preempt queued `PUTCHUNK`/`GETCHUNK` binary frames in both Mobile and PC TX queues.
4. **Wake-on-LAN & Multi-PC resilience:** Sending WoL magic packets with malformed MAC strings or missing network permissions must fail gracefully with a user-facing status message, never throwing unhandled exceptions.
5. **Android Share-to-PC & Intent safety:** Untrusted text/URIs from `ACTION_SEND` must be sanitized/validated before queuing uploads or clipboard pushes, and `PendingIntent`/exported Activity filters must only accept expected share MIME types.

---

### Task 1: Protocol v3 Identity-Bound Key Derivation & Shared Vectors

**Files:**
- Modify: `PC/Backend/CryptoService.cs`
- Modify: `Mobile/lib/core/security/crypto_service.dart`
- Modify: `docs/PROTOCOL_V3_VECTORS.json`
- Test: `PC/Tests/CryptoServiceTests.cs`, `Mobile/test/crypto_service_test.dart`

**Interfaces:**
- Produces (C#): `CryptoService.DeriveSessionKeysV3(CryptoService staticIdentity, byte[] peerStaticPub, byte[] peerEphemeralPub, byte[] salt, bool isServer, out string sasCode)`
- Produces (Dart): `Future<String> CryptoService.deriveSessionKeysV3({required List<int> peerStaticPublicKeyBytes, required List<int> peerEphemeralPublicKeyBytes, required List<int> salt, bool isServer = false})` (returns 6-digit SAS verification code).

- [ ] **Step 1: Write failing C# & Dart cross-language vector tests for `DeriveSessionKeysV3`**
- [ ] **Step 2: Run tests to verify failure (`DeriveSessionKeysV3` not defined)**
- [ ] **Step 3: Implement `DeriveSessionKeysV3` (C#) and `deriveSessionKeysV3` (Dart)** mixing `DH(e_local, e_peer) || DH(e_local, s_peer) || DH(s_local, e_peer)` into `HKDF-SHA256(info="ProPcRemote-v3")` -> `kM2P (32B) | kP2M (32B) | authMacKey (32B) | sasBytes (4B -> 6-digit SAS)` and rejecting any low-order all-zero DH output.
- [ ] **Step 4: Populate `docs/PROTOCOL_V3_VECTORS.json` with deterministic test vector outputs and verify both C# and Dart produce identical keys, proofs, and SAS codes.**
- [ ] **Step 5: Run `dotnet test` and `flutter test test/crypto_service_test.dart` -> PASS.**

---

### Task 2: Protocol v3 Handshake (`WELCOME3` / `AUTH3` / `READY3`), SAS Approval & CLI Prompt

**Files:**
- Modify: `PC/Backend/PairingService.cs`
- Modify: `PC/NetworkServer.cs`
- Modify: `PC/Cli/Program.cs`
- Modify: `Mobile/lib/core/security/protocol_v2_codec.dart` (add v3 codec helpers or create `Mobile/lib/core/security/protocol_v3_codec.dart`)
- Modify: `Mobile/lib/data/transport/pairing_handshake.dart`
- Modify: `Mobile/lib/core/services/network_service.dart`
- Test: `Mobile/test/core/impostor_pin_recovery_test.dart`, `PC/Tests/NetworkServerTests.cs`

**Interfaces:**
- Produces (C#): `PairingService.ExportPcIdentityPrivateKey()`, `PendingPairRequest(..., string SasCode = "")`, `ProtocolV3Codec` helpers.
- Produces (Dart): `HandshakeStepOutcome.sasCode`, `PairingHandshakeCoordinator` handling `WELCOME3:` -> `AUTH3:` -> `READY3:` (while preserving `WELCOME2:` compatibility).

- [ ] **Step 1: Update `Mobile/test/core/impostor_pin_recovery_test.dart` to target `WELCOME3:`/`AUTH3:` (asserting impostor cannot derive `authMacKey` or recover PIN offline) and add a `NetworkServerTests` test verifying impostor identity rejection and SAS mismatch.**
- [ ] **Step 2: Implement `WELCOME3:<pcIdPubB64>:<pcEphPubB64>:<serverNonceB64>:<caps>` and `AUTH3:<devId>:<devName>:<mobIdPubB64>:<mobEphPubB64>:<clientNonceB64>:<authMode>:<proofB64>` across PC & Mobile.**
- [ ] **Step 3: Require interactive Y/N + 6-digit SAS confirmation in `PC/Cli/Program.cs` (`RequirePinApproval = true` unless `--auto-approve-pin`), and display SAS code in `MainWindow.xaml.cs` approval dialog.**
- [ ] **Step 4: Omit plaintext `pin` persistence on QR scan in `NetworkService` and `PairingService.BuildQrPayload` (QR uses `qrSecret` by default).**
- [ ] **Step 5: Run `flutter test test/core/impostor_pin_recovery_test.dart` and `dotnet test` -> PASS.**

---

### Task 3: Per-Device Permissions, Firewall Hygiene & Android Release Config

**Files:**
- Modify: `PC/Backend/PairingService.cs`, `PC/Backend/Contracts/IRemotePolicyStore.cs`, `PC/Backend/CommandDispatcher.cs`, `PC/NetworkServer.cs`
- Modify: `PC/MainWindow.xaml.cs` (Paired devices permission toggles + tray notification on connect with quick disconnect)
- Modify: `Mobile/android/app/build.gradle.kts`, `Mobile/android/app/src/main/AndroidManifest.xml`, `Mobile/android/app/src/main/kotlin/.../MainActivity.kt`
- Test: `PC/Tests/CommandDispatcherTests.cs`, `PC/Tests/PairingServiceTests.cs`

**Interfaces:**
- Produces (C#): `DevicePermissions(bool AllowInput = true, bool AllowFiles = true, bool AllowPower = true, bool AllowApps = true)` on `PairedDeviceRecord` and `NetworkServer` session policy check.

- [ ] **Step 1: Write unit tests in `PairingServiceTests.cs` and `CommandDispatcherTests.cs` verifying per-device permission persistence and blocking (e.g. guest phone with `AllowInput=false, AllowPower=false` gets `RSP:BLOCKED:PERMISSION_DENIED` while media works).**
- [ ] **Step 2: Implement `DevicePermissions` on `PairedDeviceRecord`, enforce per-session permissions in `NetworkServer`/`CommandDispatcher`, and add Private-profile restriction (`profile=private`) + one-time check in `TryAddFirewallRules()`.**
- [ ] **Step 3: Allow multiple simultaneous authenticated devices in `NetworkServer.cs` (stop disconnecting existing clients on new login, track active input owner, fire tray balloon notification with Disconnect action).**
- [ ] **Step 4: Update Android `applicationId` to `dev.brijesh.propcremote`, move `MainActivity.kt` package accordingly, and wire `keystore.properties` release signing (falling back safely to debug only when `keystore.properties` is absent for local dev builds).**
- [ ] **Step 5: Run `dotnet test` and `flutter analyze` -> PASS.**

---

### Task 4: Priority-Lane TX Queues (Zero Input Jitter Under Bulk File Transfers)

**Files:**
- Modify: `Mobile/lib/data/transport/remote_socket_transport.dart`
- Modify: `PC/NetworkServer.cs`
- Test: `Mobile/test/data/remote_socket_transport_test.dart`, `PC/Tests/NetworkServerTests.cs`

**Interfaces:**
- Produces (Dart): `RemoteSocketTransport.sendPriorityLine(String payload)` / priority scheduling ahead of `_bulkTxQueue`.
- Produces (C#): `NetworkServer` dual-channel priority outbound pump (`_priorityTxChannels` drained before `_bulkTxChannels`).

- [ ] **Step 1: Write tests verifying that when bulk binary chunks are queued, a priority control/input frame is dispatched before remaining bulk frames.**
- [ ] **Step 2: Split `RemoteSocketTransport` TX serialization into a priority queue (text commands, `MOUSE:`, `KEY:`, `PING`) and a bulk queue (`sendBinaryPutChunk`), draining priority first between socket writes.**
- [ ] **Step 3: Split `PC/NetworkServer.cs` per-client outbound channel into priority vs bulk `Channel`s drained by `ProcessOutboundAsync` with priority preference, and replace empty swallowed `catch {}` blocks with `_log` diagnostics.**
- [ ] **Step 4: Run `flutter test test/data/remote_socket_transport_test.dart` and `dotnet test` -> PASS.**

---

### Task 5: Persistent Resumable Transfer Queue (Survives App Restart)

**Files:**
- Modify: `Mobile/lib/presentation/files/files_viewmodel.dart`
- Modify: `Mobile/lib/data/repositories/transfer_queue_service.dart`
- Test: `Mobile/test/features/group8_files_test.dart`

**Interfaces:**
- Produces (Dart): `FilesViewModel` persists active/paused/failed transfer items to `SharedPreferences` (`saved_transfer_queue_v1`) and restores resumable `.propc.part` items on startup.

- [ ] **Step 1: Write unit test in `Mobile/test/features/group8_files_test.dart` verifying queued/interrupted transfers serialize to `SharedPreferences` and restore cleanly across `ProviderContainer` rebuilds.**
- [ ] **Step 2: Wire `SharedPreferences` save/restore of `FilesState.transfers` (debounced on progress milestones and immediate on enqueue/pause/complete/fail) in `FilesViewModel`.**
- [ ] **Step 3: Run `flutter test test/features/group8_files_test.dart` -> PASS.**

---

### Task 6: Wake-on-LAN & Saved Multi-PC Quick Switcher

**Files:**
- Create: `Mobile/lib/data/transport/wol_service.dart`
- Create: `Mobile/lib/core/models/saved_pc_profile.dart`
- Modify: `PC/NetworkServer.cs`, `PC/Backend/PairingService.cs`, `PC/Backend/SystemControllers.cs` (include primary MAC address in `PROPC_ACK`/QR/SYSINFO)
- Modify: `Mobile/lib/core/services/network_service.dart`, `Mobile/lib/presentation/dashboard/components/connection_card.dart`
- Test: `Mobile/test/core/wol_and_saved_pcs_test.dart`

**Interfaces:**
- Produces (Dart): `WolService.buildMagicPacket(String macAddress)` (102 bytes: 6x `0xFF` + 16x 6-byte MAC) + `WolService.wake(String macAddress, {String broadcastIp})`, `SavedPcProfile` persistence + `NetworkService.switchSavedPc(String pcIdPub)` + `NetworkService.wakeSavedPc(String pcIdPub)`.

- [ ] **Step 1: Write unit tests for `WolService.buildMagicPacket` (valid MAC formats `AA:BB:CC:DD:EE:FF` / `AA-BB-...`, invalid MAC rejection) and `SavedPcProfile` multi-PC storage/switching.**
- [ ] **Step 2: Advertise primary NIC MAC address in PC QR payload & `SYSINFO`, and implement `WolService` + `SavedPcProfile` list in `NetworkService`.**
- [ ] **Step 3: Add Saved PCs quick-switch chips & "Wake PC (WoL)" action in `ConnectionCard` (Dashboard) when offline or multiple PCs are saved.**
- [ ] **Step 4: Run `flutter test test/core/wol_and_saved_pcs_test.dart` and `dotnet test` -> PASS.**

---

### Task 7: Presentation Mode, Custom Macro Deck, Clipboard Sync & Android Share-to-PC

**Files:**
- Create: `Mobile/lib/core/models/custom_macro.dart`
- Create: `Mobile/lib/presentation/touchpad/components/presentation_panel.dart`
- Create: `Mobile/lib/presentation/controls/components/macro_deck_section.dart`
- Modify: `Mobile/lib/presentation/touchpad/touchpad_screen.dart`, `Mobile/lib/presentation/touchpad/touchpad_viewmodel.dart`
- Modify: `Mobile/lib/presentation/controls/system_controls_screen.dart`, `Mobile/lib/presentation/controls/controls_viewmodel.dart`
- Modify: `Mobile/lib/presentation/dashboard/components/quick_actions_section.dart` (1-tap Push/Pull Clipboard)
- Modify: `Mobile/android/app/src/main/AndroidManifest.xml`, `Mobile/android/app/src/main/kotlin/.../MainActivity.kt`, `Mobile/lib/presentation/main_screen.dart` (`ACTION_SEND` share sheet receiver)
- Test: `Mobile/test/features/macros_and_presentation_test.dart`

**Interfaces:**
- Produces (Dart): `CustomMacro` (`id`, `label`, `steps: List<String>`, `iconName`, `requiresConfirmation`), `PresentationPanel` (Start F5, End Esc, Next Right, Prev Left, Blackout B, live elapsed timer), `MethodChannel("com.propc.remote/share")` for Android share sheet text/file ingestion.

- [ ] **Step 1: Write widget/unit tests in `Mobile/test/features/macros_and_presentation_test.dart` verifying Presentation Mode controls, Custom Macro creation/persistence/execution (including Safe Mode / dangerous confirmation), and Share-to-PC payload handling.**
- [ ] **Step 2: Implement `PresentationPanel` inside `TouchpadScreen` mode switcher (`Touchpad` / `Keyboard` / `Hybrid` / `Present`), with elapsed presentation timer and laser/slide gestures.**
- [ ] **Step 3: Implement `CustomMacro` model + `MacroDeckSection` in `SystemControlsScreen` with built-in templates ("Movie Night", "Screenshot Snip", "Lock & Mute") and custom macro editor dialog.**
- [ ] **Step 4: Add 1-tap Clipboard Push/Pull quick action on Dashboard and Android `ACTION_SEND` intent filter + `MainActivity.kt` share channel wired into `MainScreen` (pushes shared text/URL to PC clipboard or queues shared file upload).**
- [ ] **Step 5: Run `flutter test` and `flutter analyze` -> PASS.**

---

### Task 8: Full Verification, Release Builds & Clean Commit

**Files:**
- Verify all modified files in `PC/` and `Mobile/`

- [ ] **Step 1: Run `dotnet test PC/Tests/ProPcRemote.Tests.csproj` (all tests pass, 0 skipped).**
- [ ] **Step 2: Run `dotnet build PC/ProPcRemote.csproj -c Release` and `dotnet build PC/Cli/ProPcRemote.Cli.csproj -c Release`.**
- [ ] **Step 3: Run `flutter analyze` and `flutter test` in `Mobile/` (all tests pass including `impostor_pin_recovery_test.dart`).**
- [ ] **Step 4: Run `flutter build apk --release` (if Android SDK is configured in environment; otherwise report exact environment result).**
- [ ] **Step 5: Stage and commit cleanly on `main`.**
