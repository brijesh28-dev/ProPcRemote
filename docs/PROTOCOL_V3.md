# Pro PC Remote — Protocol v3 Specification (Draft)

Protocol v3 replaces the Protocol v2 ephemeral-only handshake and Base64-in-Base64 line framing with a **Noise-style mutually authenticated handshake**, **version/capability negotiation**, and **length-prefixed binary frames**.

---

## 1. Security Goals

1. **Identity Binding (fixes P0 #1):** Both endpoints prove possession of their static long-term identity key during the handshake (static-ephemeral DH mixed into HKDF, or Ed25519 signature over the full handshake transcript). Presenting a victim PC's public identity key without the private key MUST fail.
2. **MITM-Resistant PIN Pairing (fixes P0 #2):** In PIN mode, an active man-in-the-middle MUST NOT be able to mount an offline dictionary attack against a captured proof. QR pairing (`qrSecret`, 128-bit) is the default; PIN pairing uses a PAKE (e.g., SPAKE2 or CPace) or requires out-of-band SAS/matching-code confirmation on both screens.
3. **No Plain-Text Token Wipe (fixes P1):** Unauthenticated `AUTH_FAIL` messages never erase stored pairing tokens. Tokens are only cleared after explicit user action or an authenticated revocation message.
4. **No Stored QR PIN:** Any PIN included in a QR payload is ephemeral and never persisted to disk.
5. **Transcript Binding:** Protocol version, negotiated capabilities, auth mode, device ID, device name, static keys, ephemeral keys, and both nonces are bound into the HKDF transcript.

---

## 2. Handshake Overview

Pattern: **Noise-style `XX`/`IK` with optional PAKE for PIN pairing.**

```mermaid
sequenceDiagram
    participant M as Mobile Client
    participant S as PC Host (TCP 45556)
    M->>S: HELLO3(version=3, caps, mobEphPub, mobNonce)
    S->>M: WELCOME3(version=3, caps, pcIdPub, pcEphPub, srvNonce, authMethods, pcSigOverTranscript)
    Note over M: Verify pcIdPub matches pinned key (if known) and verify pcSig over transcript.<br/>Derive session keys via HKDF-SHA256(es || ee || ss, salt=srvNonce||mobNonce, info="ProPcRemote-v3").
    M->>S: AUTH3(deviceId, deviceName, mobIdPub, authMode, authProofOrPakeMsg, mobSigOverTranscript)
    Note over S: Verify mobSig (or accept new device per policy/approval) and authProof/PAKE.<br/>Reject mismatched versions or missing required capabilities clearly.
    S->>M: [ENC3] READY3(serverConfirm, newPairToken?, grantedPermissions, negotiatedCaps)
```

### Canonical Transcript

```text
ProPcRemote-v3
|<version>
|<negotiatedCaps>
|<authMode>
|<deviceId>
|<deviceName>
|<pcIdPubB64>
|<mobIdPubB64>
|<pcEphPubB64>
|<mobEphPubB64>
|<srvNonceB64>
|<mobNonceB64>
```

### Key Schedule (HKDF-SHA256)

```text
ikm  = DH(e_m, e_s) || DH(e_m, s_s) || DH(s_m, e_s)   (32B each, all-zero rejected)
salt = srvNonce (16B) || mobNonce (16B)
info = UTF8("ProPcRemote-v3")
okm  = HKDF-Expand(HKDF-Extract(salt, ikm), info, 96)
kM2P = okm[0..32]
kP2M = okm[32..64]
kConfirm = okm[64..96]
```

### Auth Modes

| Value | Name | Usage |
| :--- | :--- | :--- |
| `0` | `pairToken` | Reconnect with 32-byte token bound to `(deviceId, mobIdPub)`. |
| `1` | `pinPake` | First-time pairing using 6-digit PIN via PAKE (CPace/SPAKE2) + desktop approval prompt. |
| `2` | `qrSecret` | Default first-time pairing using 128-bit single-use QR secret. |

---

## 3. Binary Frame Format (Encrypted)

Replaces double-Base64 `ENC2:` lines with length-prefixed binary frames to eliminate ~78% overhead on file transfers:

```text
[uint32_be length][uint8 version=3][uint8 channel][uint64_be seq][12B nonce][16B gcmTag][ciphertext]
```

- **Channels:**
  - `0x01`: Control (`REQ`/`RSP`, auth confirmation, policy updates)
  - `0x02`: Input (`MOUSE`, `KEY`) — prioritized so bulk transfers never stall the pointer
  - `0x03`: Bulk (`FILE` chunks, resumable offsets)
- **Cipher:** `AES-256-GCM` with AAD `UTF8("v3|<dir>|<channel>|<seq>")` where `<dir>` is `M2P` or `P2M`.
- **Replay Protection:** Strictly monotonic `seq` per `(dir, channel)`.

---

## 4. Shared Test Vectors

See [PROTOCOL_V3_VECTORS.json](PROTOCOL_V3_VECTORS.json) for canonical inputs and expected outputs to be verified by both `PC/Tests` (C#) and `Mobile/test` (Dart) before enabling v3 on either side.
