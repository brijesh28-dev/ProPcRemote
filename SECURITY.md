# Security Policy

## Scope & Threat Model

**Pro PC Remote** is designed for controlling a trusted personal Windows PC from an authorized mobile device on a **local network** (UDP `45555` discovery, TCP `45556` encrypted transport). It is **not** intended for direct exposure to the public internet without a VPN or SSH tunnel.

## Implemented Safeguards

- **Authenticated Ephemeral Key Exchange (Protocol v2)**:
  - Each TCP session exchanges fresh ephemeral X25519 keys (`WELCOME2` / `AUTH2`) bound into an HMAC-SHA256 transcript alongside both persistent identity keys and fresh random nonces.
  - All-zero / low-order X25519 peer public keys are rejected on both PC and Mobile.
  - Directional `AES-256-GCM` keys (`M2P` / `P2M`) and `authMacKey` are derived with `HKDF-SHA256`, using `[4B salt][8B big-endian seq]` nonces and sequence AAD binding to defeat replay and tampering.
- **Credential & Host Controls**:
  - 6-digit pairing PINs expire automatically (`DefaultPinLifetime` = 10 minutes), QR payloads carry a random 128-bit `qrSecret`, and persistent device tokens live in a DPAPI-encrypted 5-device allowlist (`paired_devices.dat`).
  - Failed pre-auth attempts trigger escalating rate-limiting; concurrent unauthenticated sockets are capped (`SemaphoreSlim(16,16)`), timed out at 10s, and bounded (`64 KB` pre-auth / `16 MB` post-auth).
  - Mobile secrets live in hardware-backed `flutter_secure_storage` with `android:allowBackup="false"`, and optional biometric lock gates app unlock and destructive PC actions.
  - Safe Mode blocks shell/power/file-mutation commands and force-kills; host path checks block `%LOCALAPPDATA%\ProPcRemote`, symlinks/junctions, DOS device paths, UNC paths, and optionally restrict file access to `%USERPROFILE%`.

## Reporting a Vulnerability

Please do **not** open a public issue for unpatched security vulnerabilities. Instead:

1. Report privately via **GitHub Security Advisories** (`Security` tab → `Report a vulnerability`) on `https://github.com/brijesh28-dev/ProPcRemote`, or contact the maintainer listed in git commits.
2. Include reproduction steps, affected files/versions, and proof of concept if safe to share.

We aim to acknowledge reports within 72 hours and ship a tested fix before public disclosure.
