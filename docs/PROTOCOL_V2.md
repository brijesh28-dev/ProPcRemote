# Pro PC Remote — Protocol v2 Specification

Protocol v2 provides authenticated ephemeral forward-secret transport encryption between the **Flutter Mobile client** and the **Windows .NET 10 host**.

---

## 1. Transport & Limits

| Property | Value | Defined In |
| :--- | :--- | :--- |
| UDP Discovery Port | `45555` (`PROPC_DISCOVER` → `PROPC_ACK:<hostname>:<tcpPort>`) | `PC/NetworkServer.cs` |
| TCP Command Port | `45556` (configurable / ephemeral in tests) | `PC/NetworkServer.cs` |
| Pre-Auth Concurrency | `SemaphoreSlim(16, 16)` | `PC/NetworkServer.cs` |
| Pre-Auth Timeout | `10s` | `PC/NetworkServer.cs` |
| Max Pre-Auth Line | `64 KB` | `PC/NetworkServer.cs`, `protocol_v2_codec.dart` |
| Max Post-Auth Line | `16 MB` | `PC/NetworkServer.cs`, `protocol_v2_codec.dart` |
| Pairing PIN Lifetime | `10 minutes` (`DefaultPinLifetime`) | `PC/Backend/PairingService.cs` |
| Paired Device Cap | `5` devices (DPAPI encrypted `paired_devices.dat`) | `PC/Backend/PairingService.cs` |

---

## 2. Handshake & Key Derivation

```mermaid
sequenceDiagram
    participant M as Mobile Client
    participant S as PC Host (TCP 45556)
    Note over M,S: Both generate fresh ephemeral X25519 keys per TCP session
    S->>M: WELCOME2:<pcIdPubB64>:<pcEphPubB64>:<serverNonceB64>
    Note over M: Salt = serverNonce (16B) || clientNonce (16B)
    Note over M: Reject all-zero shared secret; HKDF-SHA256(info="ProPcRemote-v2") -> kM2P(32) | kP2M(32) | authMacKey(32)
    M->>S: AUTH2:<devId>:<devName>:<mobileIdPubB64>:<mobileEphPubB64>:<clientNonceB64>:<authMode>:<clientProofB64>
    Note over S: Reject all-zero shared secret, verify HMAC("C2S|" + transcript + "|", secret)
    S->>M: Encrypted ENC packet -> READY2:<serverProofB64>:<newPairTokenB64>
    Note over M: Decrypt & verify HMAC("S2C|" + transcript + "|", secret), store newPairToken
```

### Transcript & Proofs
- **Transcript string**:
  ```text
  <deviceId>|<mobileIdPubB64>|<pcIdPubB64>|<pcEphPubB64>|<mobileEphPubB64>|<serverNonceB64>|<clientNonceB64>
  ```
- **Auth Modes (`authMode`)**:
  - `"0"`: Reconnect using previously issued 32-byte `pairToken` bound to `(deviceId, mobileIdPubB64)`.
  - `"1"`: First-time or fallback pairing using 6-digit rotating PIN (`UTF-8` bytes), optionally gated by interactive PC approval dialog (`RequirePinApproval`).
  - `"2"`: QR code pairing using 128-bit Base64Url `qrSecret` rotated cleanly on pairing.
- **Proof Calculation**:
  ```text
  HMAC-SHA256(authMacKey, UTF8("<label>|<transcript>|") || authSecretBytes)
  ```
  where `<label>` is `"C2S"` from Mobile and `"S2C"` from PC.

---

## 3. Encrypted Frame Format (`ENC:`)

Post-auth frames are Base64 payloads wrapped per line:

```text
ENC:<seq>:<base64([nonce 12B][tag 16B][ciphertext NB])>\n
```

- **Cipher**: `AES-256-GCM`
- **Directional Keys**: Mobile transmits under `kM2P` and receives under `kP2M`; PC does the inverse.
- **Nonce (`12 B`)**: `[4-byte random TX session salt][8-byte big-endian strictly monotonic seq]`
- **AAD**: `UTF8("v2|<dir>|<seq>")` where `<dir>` is `"M2P"` or `"P2M"`.
- **Replay Defense**: Both endpoints maintain monotonic `_rxSeq` and reject `seq <= _rxSeq` or nonce/sequence mismatches.

---

## 4. Command & Query Namespaces

Plaintext frames inside decrypted `ENC:` payloads optionally begin with `REQ:<id>:` to request a correlated `RSP:<id>:...` reply:

| Prefix | Examples | Execution Path & Notes |
| :--- | :--- | :--- |
| `MOUSE:` | `MOVE:<dx>:<dy>`, `LCLICK`, `LDOWN`, `LUP`, `RCLICK`, `MCLICK`, `DCLICK`, `SCROLL:<delta>` | Ordered per-client `Channel` (bounded `256`, drop-oldest); fire-and-forget unless prefixed with `REQ:` |
| `KEY:` | `TYPE:<text>`, `PRESS:<key>`, `CHORD:<mods>|<key>`, `COPY`, `PASTE`, `ALTTAB`, `TASKMANAGER`, `F1`–`F12` | Ordered per-client `Channel`; gated by `AllowInput` |
| `GET:` | `SYSINFO`, `CLIPBOARD`, `SCREENSHOT`, `APPS`, `PROCESSES`, `DISPLAYS` | Thread-pool worker returning `RSP:SYSINFO:...`, `RSP:APPS:...`, `RSP:PROCESSES:...`, `RSP:DISPLAYS:...`, etc. |
| `SET:` | `CLIPBOARD:<txt>`, `VOLUME:<0-100>`, `MUTE:<0|1>`, `BRIGHTNESS:<0-100>`, `DISPLAY:<id>` | Core Audio COM, WMI display brightness, and target display selection |
| `APP:` | `FOCUS:<pid>`, `CLOSE:<pid>`, `KILL:<pid>`, `LAUNCH:<appKey>` | `APP:KILL` blocked under `SafeMode` |
| `FILE:` | `LIST:<path>`, `INBOX`, `QUICK`, `INFO:<path>`, `HASH:<path>`, `PARTSIZE:<path>`, `GET:<path>`, `GETCHUNK:<path>\|<off>\|<len>`, `PUTCHUNK:<path>\|<off>\|<last>\|<b64>`, `PUTDONE:<path>\|<sha256>`, `TRANSFER_ACK:<id>\|<status>\|<done>\|<bps>\|<peak>`, `OPEN:<path>`, `MKDIR:<path>`, `RENAME:...`, `DELETE:...` | `4x` pipelined `1 MB` slices up to `512 MB`; SHA-256 verified; guarded against `%LOCALAPPDATA%\ProPcRemote`, symlinks/junctions, UNC, DOS device paths |
| `FILE_OFFER:` / `FILE_OFFER_CANCEL:` | `<id>\|<sizeBytes>\|<sha256>\|<pcPathB64>\|<nameB64>` | Server-pushed PC → Phone file transfer offer over encrypted `ENC2:` channel |
| `CMD:` | `Lock`, `Sleep`, `Restart`, `Shutdown`, `PlayPause`, `NextTrack`, `PrevTrack`, `TurnOffDisplay`, `SetPowerMode\|<Saver\|Balanced\|Performance>`, `CommandPrompt`, `PowerShell`, `EmptyRecycleBin`, `KillUnresponsive`, `TaskManager`, `ToggleWifi`, `ToggleBluetooth`, `Screenshot` | Destructive/shell commands blocked under `SafeMode` or `AllowPowerControls=false` |
