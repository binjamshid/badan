# backend/ — active (A9 / ADR-0010)

BADAN's MVP shipped with zero backend (ADR-0002). That posture is now narrowly amended: the
AI coach (A9) is an explicitly opt-in, feature-gated exception — see D-22 (`docs/DECISIONS.md`)
and ADR-0010. Every other surface (ingestion, scores, export generation) is still zero-network,
unchanged.

`api/` — the AI-coach backend: a FastAPI proxy in front of a hosted LLM
(OpenRouter, `gpt-4o`). The coach stores no user health data or conversation history —
retrieval stays on-device; this service only ever sees a query plus whatever
minimal context the client assembled for that one request. Optional accounts now carry
entitlement assertions and referrals under ADR-0014; methodology footprints are separately
stored under ADR-0011. Neither surface stores health readings or conversation history.
Deployed to the founder's own VPS
as an isolated service (see `infra/badan-api.service`, `infra/nginx/badan-api.conf`) —
separate systemd unit, separate unprivileged user, separate nginx vhost from every other
service on that host.

Persistent state beneath `BADAN_DATA_DIR` comprises `device_tokens.db` (tokens and attested
keys/counters), `footprints.db`, `accounts.db`, and the durable account-subject HMAC salt
(`BADAN_ACCOUNT_HASH_SALT` or `account_subject_salt`). Recovery must preserve the salt with
the account database; losing it silently changes account identity. See
[`docs/runbooks/disaster-recovery.md`](../docs/runbooks/disaster-recovery.md) for the isolated
synthetic rehearsal and production ownership boundary.

Stored entitlements are unverified client assertions: SIWA authenticates an account,
not a store purchase. A single-platform payload or product allowlist does not prove ownership.
All app features are now free and the current iOS client sends no purchase status, so these
rows come only from older app releases. No receipt-verification or grant/revocation policy is
introduced here.

`workers/` — still dormant. No scheduled/background server-side work exists yet.
