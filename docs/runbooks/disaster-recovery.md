# Runbook — disaster recovery

Scope: current local iOS/Android health stores and narrowly scoped optional backend state.
This document describes requirements, not proof of production backups or authority to read
records, copy secrets, deploy or restore a live service. Rehearsals use synthetic accounts
and health fixtures in isolated directories.

## State and privacy boundaries

| State | Location / recovery requirement |
|---|---|
| iOS health stores | Application Support/BADAN: badan.db, badan_sensitive.db, SQLite sidecars, vaulted encrypted documents and required device-only Keychain key. Main uses OS Data Protection; sensitive uses SQLCipher (D-23). The database directory is excluded from OS backup. |
| Android health stores | Application-private BADAN directory: badan.db, badan_sensitive.db and sidecars. Sensitive SQLCipher requires its device Keystore-protected key. Manifest backup is disabled; a copied encrypted file without its key is not portable recovery. |
| User-selected export | CSV/JSON or sensitive .badanenc artifact, manifest and checksums. Retain the passphrase independently. Check scope and redactions rather than assuming every table/setting is included. |
| BADAN backup restore | The shipped picker validates/previews a backup; committing into live stores is not implemented. Apple Health/GPX/TCX/CSV ingestion is a separate feature, not full BADAN restore. |
| Backend device state | BADAN_DATA_DIR/device_tokens.db: token hashes plus attested keys, budgets and assertion counters. Losing/restoring stale counters changes continuity/replay behavior; live recovery needs a separately approved plan. |
| Methodology telemetry | BADAN_DATA_DIR/footprints.db: bucketed methodology only, no health readings, with retention enforced on writes; separate from account/key identity. |
| Optional accounts | BADAN_DATA_DIR/accounts.db: account/session hashes, referrals and client-reported entitlement state. No health history. |
| Account subject salt | Original BADAN_ACCOUNT_HASH_SALT or BADAN_DATA_DIR/account_subject_salt. Required alongside accounts.db; a newly generated salt silently resolves the same Apple subject to a different account. Keep it in approved secret storage, never a repository/log. |

ADR-0010/0011/0014 do not add health sync or cloud backup. Restoring an account cannot
restore local readings. Device loss without a durable chosen export can therefore still
mean permanent health-history loss. Upstream re-fetch recovers only data still supplied,
not manual logs or every provenance/settings record.

## Local-device incident triage

1. Preserve app files and keys; do not reset, reseed, purge or reinstall as a diagnostic
   shortcut. Engineering rehearsals never inspect real records.
2. Record build/platform, symptom, available space and content-free Diagnostics status.
   Distinguish locked/unavailable keys, migration failure, provider permissions and actual
   corruption. Protected-data unavailability is not proof of corruption.
3. Verify synthetic export checksums, row counts, sample markers, scope and redactions.
   Sensitive export must leave only ciphertext; correct passphrase succeeds while wrong
   passphrase/tampering fail.
4. State what is recoverable. Preview-only restore is not a completed restore. Do not invent
   device-only key recovery or weaken encryption to open an unreadable file.

## Backend backup and restore requirements

CoTeam owns server operations. Agree production RPO/RTO, retention, encrypted storage,
secret custody and restore authority first; none is asserted as implemented here.

- Inventory the configured data directory and salt source without printing secret values.
  Preserve the exact salt securely with account recovery state.
- Use SQLite online backup, or an approved service-stop/checkpoint procedure. Copying a
  live .db while ignoring WAL is not consistent backup.
- Files have independent transactions. Coordinate approved quiescence for cross-file
  continuity, preserve schema/version/permissions, and do not mix arbitrary snapshot dates.
- Account state and authentication material need encrypted, restricted backup even though
  they contain no health readings.
- Restore to an isolated directory without network listeners/upstream calls first. Require
  the original salt before lookup; silent creation by load_subject_salt is not successful
  identity-preserving recovery.
- Check integrity/schema and synthetic same-account resolution, referral state, entitlement,
  sessions and attested key/counter continuity. The app's features must keep working during an outage.
- Record measured results and failed controls. Live replacement, token/counter invalidation
  and service restart require separate approval. Keep the recoverable original.

## Runnable synthetic account rehearsal

From an isolated checkout with test dependencies provisioned:

```sh
PYTHONDONTWRITEBYTECODE=1 python -m pytest backend/api/tests/test_recovery.py -q -p no:cacheprovider
```

This uses temporary SQLite backups and fake subjects/salts. It proves account/referral/
entitlement continuity with the original salt and shows that a different salt changes
identity. It does not prove production backup availability, retention, whole-service
recovery, physical-device key migration or OS backup exclusion.

## Unresolved limitations

- Complete BADAN backup import remains preview-only; export is not a proven full-app round trip.
- Device-only keys limit portability; synthetic migration does not authorize real-user
  database/key operations.
- Ambient-copy backup exclusion requires resource read-back and signed-device verification.
- Production RPO/RTO, monitoring and full recovery rehearsal remain unverified locally.
- Stored account entitlements are unverified client assertions from older app releases. SIWA
  authenticates an account, not a purchase; recovery must not invent verification or change them.
