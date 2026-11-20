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

## Reduce redundant history-check saves — 0.2.3

- User reported visible device slowdown. Confirmed synchronous HTTP runs inside the UI timer callback; scheduled work is not a separate worker.
- A synthetic 12,000-row already-acknowledged scan performed 120 full-state saves, serializing about 22 MB, even though it created no new upload work. The host persistence adapter encoded and decoded state; this is not a device or disk benchmark.
- Only batches that create new manifests now trigger that batch's durable save. All save barriers before remote writes and all confirmed-upload acknowledgments remain intact.
- A regression first failed on the redundant save, then passed alongside all 81 Lua tests. The same synthetic scan performs zero saves after the change.
- Real-device responsiveness remains unmeasured. HTTP requests still block the UI while in flight; initial backlog processing and full source scans still cost work.

## Background HTTP — 0.2.4

- Sync and the read-only connection test now run HTTP in one KOReader subprocess at a time. The main process polls only available pipe bytes; no modal input trap or blocking network fallback is used.
- Verified the native subprocess/pipe APIs against KOReader v2026.07.1's base revision `6e4bc81af4e04f78d81677a323a780a71b29702a`. No new runtime dependency is bundled.
- Only HTTP results cross the pipe. All state, completion capture, durable pre-write barriers, and acknowledgments remain in the parent; reading recorded while waiting is preserved.
- Pause, suspend, disconnect, and token replacement cancel in-flight work. Cancellation, malformed responses, and the 20-second worker deadline leave uncertain writes available for reconciliation rather than blind replay.
- Added real host subprocess/pipe regressions for UI continuation, large output, null/status/retry transport, sanitized errors, cancellation/reaping, stale callbacks, startup failure, timeout, and malformed output. Integration regressions cover serialized requests, lifecycle cancellation, concurrent reading, durable pre-POST uncertainty, and no automatic replay after cancellation.
- Focused independent review found a native process-group initialization race. The delayed-initialization regression failed before the fix; direct termination of the still-owned child PID fixes it. Follow-up review found no blockers.
- All 95 Lua tests pass. Packaging includes the new worker file; built `dist/readwisebook-0.2.4.zip`. Device responsiveness and lifecycle acceptance remain unverified. Native history scans and durable settings writes still run in the main process.

## Explicit automatic/manual uploads and completion feedback — 0.2.5

- User approved retaining existing automatic triggers while making the switch control Automatic uploads only. Sync now works while off, authorizes one run without changing the saved flag, reports its result, and leaves no automatic retry.
- Native reading markers and explicit completion dates are saved locally even with Automatic uploads off. Start reread is also available in manual mode; earlier builds' uncaptured completion dates cannot be recovered.
- Sync status distinguishes active or scheduled work from idle and completed checks. Both clean and held-item completion explicitly say no uploads are running and show whether automatic uploads are on. A manual run displays its final result; automatic runs remain quiet.
- Sync now becomes Stop current sync during a run or a pending connectivity request. Stopping, suspend, and disconnect clear manual authorization while preserving pending data and uncertain-upload safeguards.
- Focused review found that deferred connectivity callbacks could restart a stopped run. A regression reproduced it; stop generations now invalidate those callbacks, and waiting-for-Wi-Fi status remains visible.
- All 102 Lua tests pass, including manual success, held items, failure without automatic follow-up, local completion capture, stop, and stale connectivity callbacks. Follow-up independent review found no blockers. Rebuilt `dist/readwisebook-0.2.5.zip`. Palma acceptance remains unverified.

## Normal backward page movement — 0.2.6

- Removed the blanket backward-navigation rejection. Existing grouping already splits when the next page starts before the previous fraction ends; each resulting session keeps valid non-decreasing positions and all its recorded reading time.
- Native rows, fingerprints, frozen manifests, acknowledgments, and uncertain-upload safeguards remain unchanged. Sync now reconsiders reading previously held solely for backward navigation without resetting settings.
- Regression coverage checks repeated backward movements and active time, recovery of older held rows beside acknowledged reading, completion release, retry/restart without duplicate uploads, and a backward movement across a real SQLite scan boundary. Genuine overlap and invalid-position checks still pass.
- All 105 Lua tests pass. Rebuilt `dist/readwisebook-0.2.6.zip`. No authenticated account writes or Palma acceptance test were performed for this change.

## Controlled retries and native-statistics recovery — 0.2.7

- Retry failed items now confirms a bounded retry of selected uncertain reading-session parts. A fresh, fully paginated lookup must find no match or overlap; exact matches are acknowledged. Runtime-only permission is consumed before the durable pre-POST save and never survives a run or restart. Another lost response requires new consent. Uncertain book creation remains reconciliation-only.
- Confirmation explains that a delayed earlier write can still cause a duplicate; Readwise supplies no server-side session deduplication.
- Planning now collapses identical fingerprints before overlap detection, preferring eligible rows over context. Native statistics, frozen manifests, fingerprint identities, and prior acknowledgments are preserved.
- Page-zero rows retain their recorded time with zero progress, including midnight splits. Negative pages, invalid totals, and genuine partial overlaps remain held.
- Regression coverage includes retry confirmation and offline continuation, one-shot/selected-part permissions, retry/restart after lost response, matches/ambiguity/overlap, failed pagination, persistence barriers, duplicate context at a real SQLite batch boundary, page-zero time, and read-only native-source integrity.
- All 115 Lua tests pass; focused independent review found no blockers. Built `dist/readwisebook-0.2.7.zip`. No device/account changes or authenticated writes were performed; Palma acceptance remains unverified.

## Batched uploads, shared checkpoints, and book exclusions — 0.2.8

- Session POSTs now send up to ten prepared parts for one book from the same frozen manifest, preserving cross-manifest chronology, completion/reread boundaries, overlap checks, and per-part retry permissions.
- The existing call barrier saves all selected uncertainty markers once before HTTP. Result counts must align with input; per-item success/rejection/uncertainty is retained. Confirmed IDs are checkpointed together before complete-source acknowledgments, which are also saved together. Lost/truncated responses remain reconciliation-only unless explicitly approved for retry.
- Avoided redundant pre-request saves and repeated currently-reading shelf patches when status and start date are already set. A 25-session host fixture measured 25 POSTs/102 saves in 0.2.7 versus 3 POSTs/11 saves now; no on-device speed claim is made.
- Added persistent Exclude books checkboxes for discovered stable book identities. Exclusion stops current work, skips creation/sessions/completion/retry prompts/held totals, and retains local history, manifests, acknowledgment state, and existing remote records. Re-inclusion preserves uncertainty safeguards.
- Excluded rows still separate sessions but do not participate in overlap detection. A new real-SQLite regression caught excluded long spans hiding included overlap context across batches; the source now retains the longest included span instead.
- Regression coverage includes batch limits/save bounds, mixed partial results and restart, lost/truncated results, independent midnight parts, cross-manifest ordering, completion/reread barriers, exclusion UI/persistence, safe re-inclusion, skipped book/completion writes, and cross-batch overlap integrity.
- All 126 Lua tests pass. Focused review and the scan-context delta review found no blockers. Built `dist/readwisebook-0.2.8.zip`; native sources and Readwise records were not changed. Palma acceptance and live batched POSTs remain unverified.

## User-selected history range — 0.2.9

- Fresh installations choose Future only, Last 30 days, Last 365 days, or Entire history before any first upload. Prior sync activity migrates to Entire history. Sync history also allows changing the range later, stopping active requests first.
- Store one fixed start timestamp; selecting the same mode preserves it. Seek native SQL rows at the cutoff and filter planning, frozen parts, completions, retry permissions, book linking, and status consistently. Include whole spans/parts by start time and completions by occurrence time; never clip or rebuild frozen uploads.
- Narrowing preserves old queued work, uncertain outcomes, native statistics, and destination acknowledgments. Widening safely reconsiders it. Unselected old work does not leave a run perpetually held.
- Review found older completion events could overwrite a newer finished date or synced reread when widening. Supersede those locally using newer confirmed completion/readthrough markers; if a newer local readthrough lacks confirmation, consult the complete remote session list before applying an older completion. Failed lookups hold safely.
- All 141 Lua tests pass, covering cutoffs and exact boundaries, fixed dates/restart, first-run selection/cancel, legacy migration, frozen uncertainty, re-inclusion, SQL seeking, and completion replay/failure. Independent follow-up review found no blockers. Hardware and live API acceptance remain required.

## Contained same-page native spans — 0.2.10

- Ignore a shorter native row fully contained by a valid included row for the same book, page, and layout total. Export the unchanged containing span once, retaining its fingerprint and source references. Covered rows remain native and unacknowledged, so no server success is invented.
- Scan equal-start rows by descending duration, with a matching three-field cursor. Review caught a container appearing after more than one scan of same-start artifacts; the regression now verifies the longest row is considered first. A covered same-start artifact avoids a changed-source warning only when its containing fingerprint is already confirmed and exactly matches the saved source acknowledgment.
- Frozen manifests and uncertain writes are not rebuilt. Remote overlap checks, partial/incompatible native overlap holds, source-change holds, and existing acknowledgments remain intact.
- All 150 Lua tests pass. Added synthetic regressions for the device's 15-second/4-second overlap, equal starts, mismatched pages/layouts/books, context/cutoffs/exclusions, scan boundaries, large equal-start groups, restart/no resend, frozen uncertainty, remote overlap, and the narrow source-acknowledgment exception. Focused follow-up review found no blockers. Built `dist/readwisebook-0.2.10.zip`; device acceptance and live writes remain untested.

## Fresh exclusion catalog — 0.2.11

- Build Exclude books from one current native statistics row per book whenever the menu opens, rather than persistent sync metadata. Books with deleted statistics disappear even when their book-table records remain. Current native titles and newly recorded books appear without a sync.
- Reuse the read-only source query and stable identity mapping. The menu ignores sync range and exclusions when listing books, deduplicates stable identities, and leaves active scan state untouched. No polling timer or network calls were added. Query failures and empty history produce disabled explanatory entries.
- Retain saved exclusions, metadata, frozen work, and acknowledgments. If statistics return, the existing exclusion remains checked. File-browser History and Reading statistics are separate lists.
- All 153 Lua tests pass, including menu refresh/removal/reappearance/error and a real SQLite deletion with retained book metadata, cutoff-independent listing, and unchanged scan state. Focused review found no blockers. Built `dist/readwisebook-0.2.11.zip`; Palma acceptance remains untested.

## Current native exclusion count — 0.2.12

- Status intersects saved exclusion keys with the current native catalog, counting each identity once. Both completed-manual-sync and Sync status popups use this shared path. No exclusion settings are changed; missing statistics reports an unavailable count. No network calls or timers were added.
- Added regressions for refreshed/empty catalogs, duplicate native identities, preserved settings, no HTTP, and query failure. All 155 Lua tests pass. Built `dist/readwisebook-0.2.12.zip`; the new popup still needs Palma acceptance.
- At the user's explicit request, removed stale exclusions from the Palma using a temporary self-removing startup patch over ADB. Comparison and settings writes stayed on-device; no database or token was exported. Reload verification matched the expected complete settings table: 21 stale keys removed, 3 exclusions retained. Temporary helper and report were removed. No runtime update was installed during cleanup.

## Normal Tools menu placement — 0.2.13

- Added KOReader's native `sorting_hint = "tools"` to the menu entry. The target version's MenuSorter adds NEW only when the hint is absent; this gives fresh and existing installations a normal Readwise Books entry under Tools. No onboarding or global menu behavior was changed.
- All 155 Lua tests and packaging checks pass. Built `dist/readwisebook-0.2.13.zip`; on-device menu acceptance remains untested.

## Preserve original menu placement — 0.2.14

- Removed the Tools sorting hint at the user's request. Set the native menu item's `new` marker and explicit stable ID, bypassing automatic NEW text while retaining KOReader's original orphan-menu placement. Other plugins and menu settings remain untouched.
- All 155 Lua tests and packaging checks pass. Built `dist/readwisebook-0.2.14.zip`; on-device menu acceptance remains untested.

## Destination choices and owned-ebook migration — 0.2.15

- Recognize conservative same-author title variants: ampersand/and, ASCII punctuation/spacing, and an optional colon subtitle on one title. Require Resolve books selection for likely matches, including a singleton or an exact title with another plausible copy. A unique validated ISBN retains priority. Choice labels distinguish owned ebooks, other copies, shelves, and IDs. Existing saved mappings are unchanged automatically.
- Added a separate maintenance helper outside the runtime ZIP. It snapshots validated finished ebook sessions to a durable journal, writes uncertainty before batched copies, reconciles exact destination matches, and never automatically resends an uncertain absent copy. It verifies all copies before deleting the original IDs and verifies both books afterward. DELETE is supported only for sessions in the HTTP wrapper; ordinary sync has no deletion action.
- Review caught a failed-preflight retry hazard; snapshots are assigned only after source validation, and retrying the same invalid journal is covered. Regression coverage also includes uncertain/lost responses, duplicate destination records, partial deletion, destination selection, title variants, author/subtitle distinctions, deleted candidates, and the exact-title/owned-alternative case.
- At the user's explicit request, migrated all 80 sessions from 8779211 to owned ebook 8870437 entirely on the Palma. Final read-back found zero active source sessions and exactly 80 unique destination copies. Persisted the live plugin mapping to 8870437 without clearing native acknowledgments. Automatic uploads was temporarily paused and restored to its prior enabled state. Temporary code and reports were removed; the credential-free recovery journal remains in device settings. Empty book entries were not deleted, and the separate catalog copy was untouched.
- All 168 Lua tests, syntax, packaging, ZIP integrity, and workflow checks pass. Built `dist/readwisebook-0.2.15.zip`. Focused migration review found no remaining blockers; future-choice UI acceptance on the Palma remains untested. The installed runtime remains 0.2.14 until the user installs the new ZIP.

## Optional reading-shelf promotion — 0.2.16

- Added Mark new books as reading, enabled by default to preserve existing behavior. Actual locally recorded reading promotes its destination to Currently reading on an eligible reading upload, including manual sync with Automatic uploads off. Merely opening a book and importing old statistics do not promote it.
- Disabling skips only the automatic reading-status PATCH. Native capture, session uploads, finished-book safeguards, explicit completion, and existing start dates retain their behavior. Toggle changes stop active work, persist the preference, and resume only when Automatic uploads is enabled. Re-enabling applies to later uploads without replaying acknowledgments.
- Added regression coverage for default/on/off, manual mode, fresh destination creation, preserved start dates, re-enabling, finished/reread safety, explicit completion, and menu persistence without uploads. An exposed host SQLite fixture finalization race was corrected by explicitly closing setup statements.
- All 173 Lua tests and packaging checks pass. Built `dist/readwisebook-0.2.16.zip`; the setting has not been tested or installed on the Palma.

## Optional Finished shelf updates — 0.2.17

- Added Mark books as finished, default on and independent of reading-shelf promotion and Automatic uploads. Explicit KOReader completion moves the book to Finished with its captured date on the next eligible automatic/manual sync.
- Disabled completion sync keeps dates and local reread boundaries intact, but skips the remote update, chronological completion barrier, and pending/held completion counts. Session uploads can finish cleanly. Re-enabling sends eligible saved dates; existing supersession checks prevent older events from overwriting newer confirmed completions or synced rereads.
- Added regression coverage for default/on/off manual sync, completion-only events without metadata/mapping, close-book flags, restart/re-enable without repeated updates, later reading across a disabled completion, and independent checkbox persistence with no network calls. Focused review found no blockers.
- All 178 Lua tests and packaging checks pass. Built `dist/readwisebook-0.2.17.zip`; the new setting has not been installed or tested on the Palma.

## Atomic settings persistence — 0.2.18

- Reproduced the missing-primary/valid-backup symptom using the target KOReader LuaSettings implementation with an injected replacement-write failure. Its native backup moves an aged primary to `.old` before replacement; flush ignores the write result. The precise trigger of the earlier incident is not recoverable from current evidence. Current Palma files were valid and free space ample.
- Added a plugin-local settings wrapper. It serializes to a sibling temporary file, checks write/flush/file-fsync/close/readback, copies only a valid aged primary to a staged backup without moving the primary, and atomically publishes verified replacements. Failed writes preserve the previous primary; corrupt/missing-primary recovery preserves the valid backup and settings. Directory fsync is best effort as in native KOReader. No global settings code was patched.
- All normal plugin writes use the wrapper. Remote-write barriers verify the primary directly, without LuaSettings backup fallback. Token and page-threshold save failures are reported and their unsaved preference changes rolled back. The eighth runtime file is included in the ZIP and ADB instructions.
- Added 17 real-file fault-injection tests plus three integration regressions: failed temp open/write/flush/fsync/close, partial writes/readback mismatch, rename and backup failure, serialization failure, backup cadence/recovery, primary-only verification, and safe UI preference failures. A scratch-only Palma probe passed actual native dump/load, file sync, aged backup, fallback recovery, and failed-rename preservation; temporary probe files were removed and real settings were untouched by the probe.
- All 198 Lua tests, syntax, packaging, ZIP integrity, and workflow checks pass. Built `dist/readwisebook-0.2.18.zip`. Focused review found no data-preservation blocker. The full updated plugin has not been installed on the Palma; the earlier progress-accuracy investigation remains deferred.
