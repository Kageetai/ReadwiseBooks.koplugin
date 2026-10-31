# KOReader → Readwise Books plugin design

## Purpose and agreed scope

Use KOReader on a Boox Palma 2 as the reading source. Send books, reading sessions, reading dates, and completion to Readwise Books. Record offline and upload when connected. Hardcover and the earlier desktop import script are outside this plugin's scope.

Target the latest stable KOReader Android release. GitHub's latest release endpoint reported v2026.07.1 on 2026-10-31; verify the installed version during device testing. Do not silently target nightly-only interfaces.

Use a personal Readwise access token, following Endle/readwisereader: enter it in a settings dialog or edit the plugin's Lua settings file. Send `Authorization: Token <token>`. Keep credentials out of logs, fixtures, and distributable ZIPs.

## Approach

Recommended: a standalone `readwisebook.koplugin` Lua plugin, using KOReader's existing HTTP, JSON, settings, network, and statistics facilities. Connect to the same Streamable HTTP MCP service used by the official Readwise CLI. No Node.js installation or desktop relay on the device.

Extending Endle/readwisereader would combine article download/highlight features with an unrelated book-session feature. A desktop relay adds an always-available dependency. Neither is needed for this scope. These are design recommendations, not choices the user has separately approved.

First implementation milestone: prove token authentication and MCP initialization/list/read calls from KOReader's Lua HTTP stack, including JSON/SSE responses and timeouts. If the transport cannot work reliably on the target, stop and revise the design before building around it. Do not use undocumented Books REST endpoints as a fallback.

## Settings and book identity

Store plugin settings in `settings/readwisebook.lua`, separate from `readwisereader.lua`. Provide token entry, connection test, per-book tracking toggle, Sync now, queue status, and retry failed items. Do not automatically read another plugin's credential file.

Match existing Books entries by ISBN, then title and author; save the chosen Books ID against the local document identity. Offer an explicit choice for multiple candidates. Create an entry only after matching has ruled out an existing one. Initial book linking may require connectivity; locally recorded sessions remain queued until it succeeds.

## Recording

Use KOReader's persisted `statistics.sqlite3` as the reading-history source, without duplicating raw reading events or altering the statistics schema. The raw `page_stat_data` table stores book ID, page, start timestamp, duration, and the page count for that layout. Read raw rows rather than the rescaled `page_stat` view, which may expand rows and divide integer durations. Use native statistics' recorded durations, including its idle-time caps and skipped short visits.

Reconstruct export spans from persisted rows in chronological order. Native statistics do not persist exact open/close/suspend session boundaries, exact reader percentage endpoints, or original device/timezone on each row. Export reconstructed statistical spans rather than claiming exact original sessions. Fractional positions inferred from each raw row's page and total_pages are estimates; they must be tested across layout changes, fixed/reflowable formats, and backwards navigation. Explicit completion remains a document-status event, not something inferred from the last statistics row.

Native statistics normally flush every 50 page changes, on settings save, on close, on suspend, and on layout changes. The active page's zero-duration placeholder is not persisted; close finalizes it, while suspend does not finalize it in the same way. Before exports, integrate with native flush methods after their lifecycle handlers; verify event ordering and do not manufacture an extra statistics page turn just to force a duration. Unflushed activity can be lost on a crash, just as with KOReader itself. Do not add an independent 30-second session checkpoint or claim crash-proof recovery.

Merge only consecutive, unexported spans for the same book, device/source, local day, and compatible positional interpretation. Adopt the native calendar's gap rule of at most `max(30, statistics.min_sec)` seconds; split on intervening activity in another book, clock anomalies, and uncertain layout/position interpretation. Sum recorded durations instead of counting small gaps as reading. For overlapping spans, verify/reconcile source overlap rather than double counting it. Split at local midnight and Readwise's 24-hour limit. Derive paused time as interval duration minus recorded active time only when nonnegative and validated. Never extend an already uploaded session: the exposed update tool cannot change its timing or progress.

Represent reconstructed sessions with start/end timestamps, recorded duration, estimated start/end fractions, current source-device identity only where justified, and timezone when available. Do not invent historical timezone/device attribution; report the limitation if the statistics database has been merged from multiple devices. If rows have no usable layout denominator, retain them as unsent and explain the missing data.

Build Readwise `ebook` sessions using `percent_at_start` and `percent_at_end` in [0,1]. Never set `publish_to_feed` to true. Do not promise live in-progress session updates: the exposed API creates finished sessions. At a page-triggered upload, export a frozen selection of persisted native rows; later reading belongs to the next export selection.

## Queue and uploads

Keep only book mappings, completed-source acknowledgments, completion events, and a small in-flight upload manifest in plugin state. A manifest records selected source-row keys/fingerprints, deterministic grouping boundaries, and destination IDs when acknowledged; reconstruct payloads from native statistics. Persist the selection before network requests so an uncertain retry cannot regroup it differently. Do not copy the raw statistics into a second queue. A transient network error leaves source rows eligible for retry; an authentication error stops uploads until credentials are fixed. Bound requests and batch sizes to avoid long freezes in the reader. If selected source data is deleted or changed before acknowledgment, report it rather than reconstructing a different session under the same pending identity.

Follow native KOSync upload triggers, researched against v2026.07.1 on 2026-10-31:

- Automatic sync is opt-in. Optional during-reading uploads use a configurable number of changed pages, disabled by default, matching KOSync. Count actual page changes rather than taps.
- Once that threshold is reached, schedule an upload after 10 seconds with no further page change. Each additional page change restarts that delay. Do not use a five-minute upload timer.
- Suppress noninteractive upload attempts within 25 seconds of the preceding attempt, matching KOSync. This throttles network attempts only: local recording and completion events must still be saved. A suppressed attempt leaves all data queued.
- On document close, push if already online; otherwise persist for later without requiring a connection.
- On suspend and manual Sync now, use KOReader's NetworkMgr policy to request connectivity, as KOSync does; respect device capabilities and the user's existing Wi-Fi settings. Save first and bound network work so suspend never depends on finishing the upload.
- On network connection, schedule queue draining after 0.5 seconds. On network disconnecting, attempt a final push without requesting connectivity.
- KOSync pulls on book open and approximately one second after resume. Our plugin is one-way: do not import remote reading positions. On open/resume, attempt queued uploads if already online; a resulting NetworkConnected event handles reconnection separately. This is an intentional adaptation, not native KOSync behavior.

Android cannot be assumed to run the plugin while KOReader is stopped or the device sleeps; deferred work resumes when KOReader runs online again. Reuse event and scheduling patterns, not KOSync's credentials or its sync-server endpoint.

Unlike KOSync's latest-position queue, do not replace unsent reading history with the last position for a book/day. Compatible native spans may be merged as described above. Do not silently expire source acknowledgments or skip older eligible history at a 200-entry cap. Acknowledge source rows only after per-item server success is confirmed; authentication failures leave history unsent and show an actionable error. Native statistics remain subject to the user's own deletion/reset/sync operations.

Map first actual reading to `currently_reading` and preserve the first recorded start date. Map explicit KOReader completion to `finished` with its occurrence date. Upload earlier sessions before completion. Opening a completed book alone must not start a reread or reset its status. Explicit new reading after completion needs a separate local read-through marker; Readwise's book-level dates cannot represent all reread dates, so preserve local read-through boundaries and avoid claiming native reread-count support.

The session-create schema exposes no client idempotency key. Before retrying an uncertain request, query sessions and reconcile by target book, exact timestamps, ebook fractions, and device. Save acknowledged destination IDs. If the outcome remains ambiguous, retain the item for review instead of blindly resending it. This reduces duplicates but does not claim server-guaranteed exactly-once delivery.

## Validation and delivery

Test timing, idle periods, lifecycle transitions, fractional progress, state recovery, multi-item partial failures, expired/invalid credentials, and uncertain request outcomes using fixtures. Verify matching against an existing library and no writes during a connection test. Keep account credentials out of tests.

With an explicitly selected test book, verify authenticated session creation and read-back, completion dates, no feed publication, and a repeated sync with no additional sessions. Do not create fake reading history just to test connectivity.

Deliver an installable source ZIP and brief setup instructions. Device acceptance on the Palma 2 must cover reading offline, suspend/resume, process restart, reconnect, and completion. Host-side tests cannot establish those device behaviors.

Initial scope is newly recorded reading after tracking is enabled. Historical statistics backfill, highlight export, two-way reading-position sync, public feed posts, and library deletion are not included.

Potential future improvement: optionally pull reading positions from Readwise Books on open/resume, similar to KOSync, after verifying which Books API fields expose usable current progress. This is deferred, not permanently ruled out; do not implement pull or conflict-resolution machinery in the first version.

## Implementation defaults after design review

- If KOReader statistics are disabled or unavailable, pause recording with an actionable explanation; do not substitute wall time.
- No independent active-reading checkpoint: reuse native persistence and export native recorded history. Save only synchronization bookkeeping and explicit completion events separately.
- Reconcile uncertain book creation as well as uncertain session creation before retrying; never blindly recreate a book or apply a default shelf to it.
- Leave native source records unchanged across clock anomalies and backwards navigation. Validate decreasing fractions against the API before enabling their upload; retain their unsent status with a clear error.
- Provide an explicit Start reread action. Existing remote completion must not be downgraded merely because the plugin lacks prior local state.
- The Books update schema has no directly writable current-progress field. Live testing must verify how created sessions affect the book's displayed progress; do not claim that behavior solely from session field support.

## Evidence

- Token reference: https://github.com/Endle/readwisereader
- Readwise transport: https://github.com/readwiseio/readwise-cli/blob/master/src/mcp.ts
- Books/session field support: authenticated CLI tool schemas inspected on 2026-10-31.
- KOReader statistics: https://github.com/koreader/koreader/blob/master/plugins/statistics.koplugin/main.lua
- KOReader stable releases: https://github.com/koreader/koreader/releases/latest
- Native upload triggers: https://github.com/koreader/koreader/blob/v2026.07.1/plugins/kosync.koplugin/main.lua
- Native queue behavior: https://github.com/koreader/koreader/blob/v2026.07.1/plugins/kosync.koplugin/KOSyncQueue.lua
