# KOReader → Readwise Books plugin design

## Purpose and agreed scope

Use KOReader on a Boox Palma 2 as the reading source. Send books, reading sessions, reading dates, and completion to Readwise Books. Use one global enable setting for automatic tracking and uploads across all books, including existing native reading history. Record offline and upload when connected while KOReader is running. Hardcover and the earlier desktop import script are outside this plugin's scope.

Target the latest stable KOReader Android release. GitHub's latest release endpoint reported v2026.07.1 on 2026-10-31; verify the installed version during device testing. Do not silently target nightly-only interfaces.

Use a personal Readwise access token, following Endle/readwisereader: enter it in a settings dialog or edit the plugin's Lua settings file. Send `Authorization: Token <token>`. Keep credentials out of logs, fixtures, and distributable ZIPs.

## Approach

Use a standalone `readwisebook.koplugin` Lua plugin with KOReader's existing HTTP, JSON, settings, network, and statistics facilities. Connect directly to the documented Readwise Books REST API at `https://readwise.io/books/api/v1/`. No MCP, Node.js installation, or desktop relay is needed on the device.

Extending Endle/readwisereader would combine article download/highlight features with an unrelated book-session feature. A desktop relay adds an always-available dependency. Neither is needed for this scope. The user approved a standalone plugin and the switch to REST after checking API coverage.

First implementation milestone: prove token authentication with a read-only `GET /books?limit=1` from KOReader's Lua HTTPS stack, including JSON validation and timeouts. If the transport cannot work reliably on the target, stop and revise the design before building around it. Use only documented REST endpoints. See [REST_API.md](REST_API.md) for the complete operation mapping and remaining behavioral checks.

## Settings and book identity

Store plugin settings in `settings/readwisebook.lua`, separate from `readwisereader.lua`. Provide token entry, connection test, one global Enable Readwise sync toggle, Sync now, queue status, and retry failed items. Do not automatically read another plugin's credential file.

Token replacement assumes the same Readwise account and preserves pending work, book mappings, and acknowledgments. Warn in the token settings that switching accounts is unsupported: pending work will use the new credentials and existing destination IDs may no longer be valid. Account detection and migration are outside this version. Leave native statistics unchanged.

Match existing Books entries by ISBN, then title and author; save the chosen Books ID against the local document identity. Offer an explicit choice for multiple candidates. Create an entry only after matching has ruled out an existing one. Link books automatically when the match is unambiguous. Initial book linking may require connectivity; locally recorded sessions remain queued until it succeeds. A book needing a choice must not block uploads for other books. Historical books may have only statistics metadata available; retain them as pending if that is insufficient for safe matching or creation.

## Recording

Use KOReader's persisted `statistics.sqlite3` as the reading-history source, without duplicating raw reading events or altering the statistics schema. The raw `page_stat_data` table stores book ID, page, start timestamp, duration, and the page count for that layout. Read raw rows rather than the rescaled `page_stat` view, which may expand rows and divide integer durations. Use native statistics' recorded durations, including its idle-time caps and skipped short visits.

Keep tracking simple: one global `enabled` flag, off until the user opts in. Enabling includes all books with native statistics, including reading from before installation; no per-book toggles, tracking intervals, or enable timestamps. While enabled, select unacknowledged rows automatically and record explicit completion events. Connection tests remain read-only, and manual uploads also respect the global setting.

Disabling simply pauses sync: save the global flag, stop uploads and new plugin completion-event recording, and retain pending work and acknowledgments. No discard warning, cutoff, or enable timestamp is needed. Re-enabling resumes pending uploads and includes all unacknowledged native reading history, including reading recorded while disabled. KOReader statistics and already uploaded Readwise records remain unchanged. Completion events occurring while disabled are not captured by the plugin and must not be invented from reading statistics.

Import historical sessions in chronological order per book, using the same validation and retry rules as new reading. Check for existing matching Readwise sessions before creating historical ones; hold ambiguous overlaps for review rather than duplicate another import. Do not infer historical completion dates or rereads from page statistics, or change a finished book to currently reading merely because old sessions are imported. Historical timezone, device, and progress limitations still apply; if required API fields cannot be supplied honestly, leave the affected history pending with an explanation.

Reconstruct export spans from persisted rows in chronological order. Native statistics do not persist exact open/close/suspend session boundaries, exact reader percentage endpoints, or original device/timezone on each row. Export reconstructed statistical spans rather than claiming exact original sessions. Fractional positions inferred from each raw row's page and total_pages are estimates; they must be tested across layout changes, fixed/reflowable formats, and backwards navigation. Explicit completion remains a document-status event, not something inferred from the last statistics row.

Native statistics normally flush every 50 page changes, on settings save, on close, on suspend, and on layout changes. The active page's zero-duration placeholder is not persisted; close finalizes it, while suspend does not finalize it in the same way. Before exports, integrate with native flush methods after their lifecycle handlers; verify event ordering and do not manufacture an extra statistics page turn just to force a duration. Unflushed activity can be lost on a crash, just as with KOReader itself. Do not add an independent 30-second session checkpoint or claim crash-proof recovery.

Merge only consecutive, unexported spans for the same book, device/source, local day, and compatible positional interpretation. Adopt the native calendar's gap rule of at most `max(30, statistics.min_sec)` seconds; split on intervening activity in another book, clock anomalies, and uncertain layout/position interpretation. Sum recorded durations instead of counting small gaps as reading. For overlapping spans, verify/reconcile source overlap rather than double counting it. Split at local midnight and the plugin's conservative 24-hour cap. Derive paused time as interval duration minus recorded active time only when nonnegative and validated. Never extend an already uploaded session: the session update endpoint cannot change its timing or progress.

Represent reconstructed sessions with start/end timestamps, recorded duration, estimated start/end fractions, current source-device identity only where justified, and timezone when available. Do not invent historical timezone/device attribution; report the limitation if the statistics database has been merged from multiple devices. If rows have no usable layout denominator, retain them as unsent and explain the missing data.

Build Readwise `ebook` sessions using `percent_at_start` and `percent_at_end` in [0,1]. Never set `publish_to_feed` to true. Do not promise live in-progress session updates: the REST API creates finished sessions. At a page-triggered upload, export a frozen selection of persisted native rows; later reading belongs to the next export selection.

## Queue and uploads

Keep only the global enabled flag, book mappings, completed-source acknowledgments, completion events, and a small in-flight upload manifest in plugin state. A manifest records selected source-row keys/fingerprints, deterministic grouping boundaries, and destination IDs when acknowledged; reconstruct payloads from native statistics. Persist the selection before network requests so an uncertain retry cannot regroup it differently. Do not copy the raw statistics into a second queue. A transient network error leaves pending parts eligible for retry under their persisted grouping; an authentication error stops uploads until credentials are fixed. Bound requests and batch sizes to avoid long freezes in the reader. Continue draining successful batches while enabled and online, yielding between batches; a large historical backlog must not require repeated manual syncs. If selected source data is deleted or changed before acknowledgment, report it rather than reconstructing a different session under the same pending identity.

When midnight or the 24-hour limit splits a source row, record every part's fixed boundaries and its association with a destination session in the manifest before sending any part. Persist success and the destination ID separately for each session, retaining successful parts across retries and restarts. Mark a source row complete only when every part has confirmed success; until then, keep it reserved by the manifest so another selection cannot regroup or resend its successful parts. Reconcile uncertain parts independently using the retry rules below. For example, if the first half of a midnight-crossing row succeeds and the second fails, retry or reconcile only the second half. Remove the manifest only after completed-source acknowledgments have been durably saved.

While globally enabled, follow native KOSync upload triggers, researched against v2026.07.1 on 2026-10-31:

- The global enable setting opts into automatic tracking and sync together; there is no separate automatic-sync toggle. On enable, schedule queue draining if already online. Optional during-reading uploads use a configurable number of changed pages, disabled by default, matching KOSync. Count actual page changes rather than taps.
- Once that threshold is reached, schedule an upload after 10 seconds with no further page change. Each additional page change restarts that delay. Do not use a five-minute upload timer.
- Suppress noninteractive upload attempts within 25 seconds of the preceding attempt, matching KOSync. This throttles network attempts only: local recording and completion events must still be saved. A suppressed attempt leaves all data queued.
- On document close, push if already online; otherwise persist for later without requiring a connection.
- On suspend and manual Sync now, use KOReader's NetworkMgr policy to request connectivity, as KOSync does; respect device capabilities and the user's existing Wi-Fi settings. Save first and bound network work so suspend never depends on finishing the upload.
- While enabled, on network connection, schedule queue draining after 0.5 seconds. On network disconnecting, attempt a final push without requesting connectivity.
- KOSync pulls on book open and approximately one second after resume. Our plugin is one-way: do not import remote reading positions. On open/resume, attempt queued uploads if already online; a resulting NetworkConnected event handles reconnection separately. This is an intentional adaptation, not native KOSync behavior.

Android cannot be assumed to run the plugin while KOReader is stopped or the device sleeps; deferred work resumes when KOReader runs online again. Reuse event and scheduling patterns, not KOSync's credentials or its sync-server endpoint.

Unlike KOSync's latest-position queue, do not replace unsent reading history with the last position for a book/day. Compatible native spans may be merged as described above. Do not silently expire source acknowledgments or skip older eligible history at a 200-entry cap. Acknowledge source rows only after server success is confirmed for all their parts; authentication failures leave history unsent and show an actionable error. Native statistics remain subject to the user's own deletion/reset/sync operations.

Map new actual reading while enabled to `currently_reading` and preserve the first recorded start date; historical imports alone must not reset an existing shelf or overwrite existing book-level dates. Map explicit KOReader completion to `finished` with its occurrence date. Upload earlier sessions before completion. Opening a completed book alone must not start a reread or reset its status. Explicit new reading after completion needs a separate local read-through marker; Readwise's book-level dates cannot represent all reread dates, so preserve local read-through boundaries and avoid claiming native reread-count support.

Readwise documents that repeating `POST /sessions` creates a second session; unlike book creation, session creation does not automatically match an existing record. Do not rely on server-side duplicate prevention. Persist confirmed destination IDs and source acknowledgments across restarts, and never resend confirmed sessions. Before retrying an uncertain request (for example, the server saved it but the response was lost), query sessions and reconcile by target book, exact timestamps, ebook fractions, and device. If a single matching session is found, save its ID and acknowledge it instead of creating another. If the outcome remains ambiguous or the lookup fails, retain the item for review or a later lookup instead of blindly resending it. This reduces duplicates but does not claim server-guaranteed exactly-once delivery.

## Validation and delivery

Test timing, idle periods, lifecycle transitions, fractional progress, state recovery, multi-item partial failures, expired/invalid credentials, and uncertain request outcomes using fixtures. Verify matching against an existing library and no writes during a connection test. Keep account credentials out of tests.

Keep tracking tests small: first enable includes historical rows across multiple books without per-book setup; offline reading uploads automatically on reconnect and a historical backlog drains in bounded batches. Verify existing-session matching and that historical imports do not downgrade finished books. Verify disable → restart → re-enable preserves pending work, sends nothing while disabled, and later includes reading recorded while disabled, including late-flushed rows. Completion events already pending must survive the pause.

Test a midnight-crossing row with first-part success, second-part failure, and restart: only the remaining part may be sent, and the row becomes complete only after both parts succeed. Cover an uncertain second-part result and a crash before saving the final row acknowledgment. Include a lost-response fixture where the server created the session: after restart, reconciliation must acknowledge that existing session without another create call. An ambiguous match or failed lookup must not trigger a create call, and repeated sync must skip confirmed uploads. Verify replacing the token for the same account preserves pending work and acknowledgments.

With an explicitly selected test book, verify authenticated session creation and read-back, completion dates, no feed publication, and a repeated sync with no additional sessions. Do not create fake reading history just to test connectivity.

Deliver an installable source ZIP and brief setup instructions. Device acceptance on the Palma 2 must cover reading offline, suspend/resume, process restart, reconnect, and completion. Host-side tests cannot establish those device behaviors.

Initial scope includes existing native statistics and newly recorded reading across all books, subject to source-data limitations. Highlight export, two-way reading-position sync, public feed posts, and library deletion are not included.

Potential future improvement: optionally pull reading positions from Readwise Books on open/resume, similar to KOSync, after verifying which Books API fields expose usable current progress. This is deferred, not permanently ruled out; do not implement pull or conflict-resolution machinery in the first version.

## Implementation defaults after design review

- If KOReader statistics are disabled or unavailable, pause recording with an actionable explanation; do not substitute wall time.
- No independent active-reading checkpoint: reuse native persistence and export native recorded history. Save only synchronization bookkeeping and explicit completion events separately.
- Reconcile uncertain book creation as well as uncertain session creation before retrying; never blindly recreate a book or apply a default shelf to it.
- Leave native source records unchanged across clock anomalies and backwards navigation. Validate decreasing fractions against the API before enabling their upload; retain their unsent status with a clear error.
- Provide an explicit Start reread action. Existing remote completion must not be downgraded merely because the plugin lacks prior local state.
- The REST Books update schema has no directly writable current-progress field. Live testing must verify how created sessions affect the book's displayed progress; do not claim that behavior solely from session field support.

## Evidence

- Documented session duplicate behavior: https://readwise.io/books_api (Bringing a reading history in: repeated session creates record a second session).

- Token reference: https://github.com/Endle/readwisereader
- REST transport and book/session fields: https://readwise.io/books_api (reviewed 2026-11-16; operation mapping in REST_API.md).
- KOReader statistics: https://github.com/koreader/koreader/blob/master/plugins/statistics.koplugin/main.lua
- KOReader stable releases: https://github.com/koreader/koreader/releases/latest
- Native upload triggers: https://github.com/koreader/koreader/blob/v2026.07.1/plugins/kosync.koplugin/main.lua
- Native queue behavior: https://github.com/koreader/koreader/blob/v2026.07.1/plugins/kosync.koplugin/KOSyncQueue.lua
