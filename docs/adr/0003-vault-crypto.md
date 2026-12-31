# ADR 0003 — Local vault uses AES-256-GCM with per-file nonces

Status: accepted

## Context
Vault files must be confidential and tamper-evident, with no plaintext cache where practical.

## Decision
Container layout: magic `AEGV`, version, key-version byte, nonce length, 12-byte random nonce, 16-byte tag, ciphertext. AES-256-GCM via the `cryptography` package. Header bytes are authenticated as AAD. Key material is random and stored in platform secure storage (`flutter_secure_storage`); keys are never written to the database or logs.

## Consequences
- Any flipped byte fails authentication (`VaultAuthException`) instead of yielding plaintext.
- Losing secure storage means the vault is unrecoverable; this is documented in the app.
