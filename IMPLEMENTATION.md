# Implementation progress — PLAN.md

## Scope and decisions

- Existing repository contains the design only; there is no implementation or baseline test suite.
- Preserve the user's uncommitted PLAN.md revisions.
- Master refreshed with `git pull --ff-only origin master`; work on `feat/connection-probe` in the current checkout, per user preference.
- Device target confirmed by user: latest KOReader 2026.07.01 (release tag v2026.07.1).
- Ruling: deliver the plan's first milestone as an installable read-only probe. Device transport verification is the gate before sync implementation; host fixtures cannot establish Palma TLS/HTTP reliability. Cost: this build cannot upload reading history yet.
- Scope reaches plugin metadata, settings/menu entry points, MCP and HTTPS transport, fixture tests, packaging, and setup/device instructions. No existing callers or fixtures need migration. No native statistics or remote records are modified.
- The first build used MCP. After successful device authentication, the user requested REST if it covered the plan. REST_API.md records the comparison; REST replaces MCP in 0.1.1.

## Progress

- [x] Verify upstream stable release, plugin/network/settings APIs, official MCP endpoint, and authentication.
- [x] MCP tests fail with missing client, then pass with JSON/SSE discovery and read-only Books calls.
- [x] HTTP tests fail with missing adapter, then pass with verified TLS request configuration, no redirects, bounded bodies, sanitized errors, restored timeouts.
- [x] Plugin tests fail with missing entry point, then pass with token persistence and deferred connection action.
- [x] Packaging test fails with missing packager, then passes with exact source allowlist and file integrity.
- [x] Independent code review: one important TLS hostname issue found in stable LuaSec. Fixed with plugin-local verified TLS factory before headers, keeping globals untouched. New failing tests passed after fix; full suite 28/28.
- [x] Final review and verified ZIP (28 Lua tests, packaging integrity test, LuaJIT syntax checks, and diff whitespace check).
- [x] Palma 2 MCP connection test passed, reported by user.
- [ ] Palma 2 REST connection test (0.1.1, reuses existing token).
- [ ] Implement statistics/book identity/durable upload queue only after transport gate.
- [ ] Sync device acceptance and explicitly selected live test book.

No credentials or live reading writes were used during development.

## Review decision

Ruling: fixed REST endpoint requires the exact `readwise.io` DNS Subject Alternative Name; do not fall back to Common Name. Cost: a future certificate without a usable SAN will fail closed instead of sending credentials.

## REST switch — 0.1.1

- REST covers the planned remote operations, retaining documented API limitations and pending live behavioral tests; see REST_API.md.
- Removed the MCP client, JSON-RPC/SSE parsing, discovery requests, and session/protocol headers. The connection test makes one REST GET; no generic client or unused write methods were added.
- Preserved token/state storage, network policy, certificate trust and hostname verification, timeouts, response limits, and sanitized failures.
- Updated entry point, fixtures, source allowlist, upgrade instructions, and plan without dropping the user's prior scope changes.
- REST tests failed against the old adapter before implementation; the revised suite and packaging check pass.
- Independent REST review found no blockers. Final verification: 26 Lua tests, packaging integrity test, LuaJIT syntax checks, and whitespace check passed; 0.1.1 ZIP contains four source/setup files and no MCP module.
- REST device verification and authenticated writes remain untested. The previous MCP test does not establish REST success.

## Sync implementation — 0.2.0

REST device connection confirmed by user. Continue in the existing checkout/branch.
PLAN.md is the binding design. Scope: REST requests; read-only native history and
span reconstruction; book matching; durable per-part reconciliation; completion
and rereads; global controls and bounded lifecycle scheduling; tests and ZIP.

Tasks:
- [x] Generalize the verified REST request for books/sessions (tests RED → GREEN).
- [x] Read and reconstruct native source rows without altering statistics.
- [x] Match books and persist/reconcile bounded upload manifests.
- [x] Integrate completion, rereads, settings, and lifecycle scheduling.
- [x] Verify fixtures, real SQLite integration, self-review, and installable delivery.
- [ ] Independent review: attempted, unavailable because the reviewer hit its usage limit.
- [ ] Device acceptance: authenticated writes, progress, completion, and lifecycle behavior.

Pre-flight: source fingerprints and part boundaries must survive restart; row
acknowledgments follow all-part success. Completion must wait for prior rows.
Historical attribution is a user decision, not inferred from the database.

User confirmed all history belongs to this Palma 2 in Europe/Berlin. This profile
is used explicitly; it must be revisited if the database/device/timezone changes.

Final author review checked the stable native schema, raw-row readonly queries,
native close/suspend behavior, status-control cache path, settings durability,
REST batching/status rules, and uncertain-result handling. Fixes/tests cover
completion waiting for native close, completion/reread ordering, cross-batch
overlap context, changed acknowledged rows, and ISBN checksum validation.

Ruling: completion captured in an open document waits for native close before
upload; this avoids racing its unpersisted active page. Cost: completion may stay
queued while that document remains open. A new process releases the old wait
because native unflushed activity cannot be recovered independently.

Ruling: book/session creates whose outcomes remain uncertain are never force
replayed, even after a zero-match lookup. Cost: a genuinely unsent request may
need later reconciliation or manual review instead of automatic recreation.

No credentials or authenticated reading writes were used on the host. Sync is
off by default and enabling includes all eligible native history. No separate
per-book testing toggle was added. Delivery does not claim device acceptance.

Final verification: 61 Lua tests passed with Europe/Berlin timezone and the real
SQLite fixture enabled, including paginated backlog drain, native close ordering,
independent midnight-part recovery, lost-response reconciliation, persistence
failure before mutation, and crash before row acknowledgment. Packaging integrity,
LuaJIT syntax, and whitespace checks passed. Source ZIP: dist/readwisebook-0.2.0.zip.

## Independent-review fixes — 0.2.1

- Confirmed the three reported findings against stable KOReader and wrote failing regressions before fixing them.
- Stable document digest identity now survives metadata corrections. Existing 0.2.0 metadata keys are retained as digest aliases rather than rewriting or losing prior acknowledgments, mappings, read-throughs, or frozen manifests. Conflicting aliases are held for review.
- Native close invalidates source scanning before releasing completion. Pending parts are processed chronologically per book, and a completion barrier waits until the new scan covers its timestamp.
- Native close's finalized tuple supplies the first-page reading marker without a manufactured page turn. Short/disabled visits do not create markers; a completion recorded before native close remains attached to the read-through.
- Regression coverage includes a real SQLite title/author correction against 205 acknowledged 0.2.0 source rows and zero additional remote writes.
- 69 Lua tests and packaging integrity pass. Rebuilt source ZIP: dist/readwisebook-0.2.1.zip.
- Follow-up independent review completed with no blockers, including a final focused review of digest recovery and safe holding of legacy history without a digest. Authenticated writes and Palma lifecycle acceptance remain unverified.

## Queue status simplification — 0.2.2

- User requested Working, Caught up, and Needs attention instead of technical queue counters.
- Reused the existing InfoMessage popup. Paused remains explicit when the global flag is off. Long held-book lists scroll at readable size.
- Caught up requires a completed in-process scan/check, no pending sessions or completion events, and no held-book reasons. It is not inferred from empty partial counters or persisted across restarts.
- New reading, completion, and native-close rescans invalidate the finished-check indicator. Runtime reports scheduled/running checks and offline, authentication, disabled-statistics, and storage problems.
- Held books group all known reasons, including uncertain uploads alongside other book warnings; none are hidden by the former twelve-book display cap.
- Status remains read-only. Upload safeguards and persisted queue formats are unchanged. The popup explicitly instructs reopening it to refresh.
- 80 Lua tests pass, including status state transitions, held native history without a frozen queue, short/paused states, uncertainty, all-book visibility, and storage/auth/network actions. Re-enabling invalidates pre-pause checks; errors explicitly distinguish active, finished, and interrupted checks. Packaging checks pass; rebuilt dist/readwisebook-0.2.2.zip.
- Independent status review and final delta review found no blockers. Popup rendering on the Palma remains unverified; no device/account mutations were performed for this UI change.

## Device smoke test — 2026-11-19

- User tested on the Palma 2 and confirmed changes appearing in Readwise Books.
- Detailed suspend/restart, duplicate-prevention, and completion acceptance checks are not separately confirmed by this smoke test.
