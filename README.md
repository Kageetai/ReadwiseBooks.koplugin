# Readwise Books for KOReader

Version **0.2.18** syncs native KOReader reading statistics and explicit completion
to Readwise Books over REST. Target: **KOReader v2026.07.1**, Android / Palma 2.
Automatic uploads are **off by default**. Sync now works with that switch off.
Your existing access token stays compatible.

## Install or upgrade

Close KOReader. Extract `dist/readwisebook-0.2.18.zip` into KOReader's `plugins/`
folder, keeping its `readwisebook.koplugin/` directory intact. Restart KOReader.

Or run from this repository with USB debugging enabled:

```sh
adb shell mkdir -p /sdcard/koreader/plugins/readwisebook.koplugin &&
adb push main.lua _meta.lua readwisebook_http.lua readwisebook_history.lua readwisebook_source.lua readwisebook_sync.lua readwisebook_worker.lua readwisebook_settings.lua /sdcard/koreader/plugins/readwisebook.koplugin/ &&
adb shell rm -f /sdcard/koreader/plugins/readwisebook.koplugin/readwisebook_mcp.lua
```

These eight Lua files are the complete runtime plugin. The Android path above is
an assumption; use your actual KOReader directory if different. Tests, Git files,
and desktop dependencies do not belong on the device.

## Changes in 0.2.18

Settings saves now write and verify a sibling temporary file, then atomically
replace the primary file. Failed writes leave the previous primary intact.
Valid backups are preserved; missing-primary recovery keeps the token, mappings,
acknowledgments, and preferences. Sync verifies the primary file directly before
remote writes, rather than accepting a fallback backup as a successful save.

This addresses a reproduced failure path in KOReader's native writer: it can
rename an older primary to `.old` before writing the replacement, then ignore a
write failure. An interrupted or failed save can leave only `.old`. The exact
trigger of the earlier device incident could not be established retrospectively.

Token and page-threshold dialogs now report save failures and preserve the
previous preference. Isolated cache-file tests on the Palma passed normal
saves, aged backups, fallback recovery, and preservation after a failed rename.
File data is synced before publishing; directory sync remains best effort on
filesystems that do not support it. Keep the settings files during upgrades.

## Changes in 0.2.17

**Mark books as finished** controls whether a book marked finished in KOReader
moves to Readwise's **Finished** shelf with its saved completion date on the next
sync. It defaults to on and works with automatic uploads and manual Sync now.
It is separate from **Mark new books as reading**.

With it off, completion dates stay saved locally without holding up session
uploads or leaving a completed run waiting on finished-date updates. Re-enabling
sends eligible saved dates on the next sync. Older completions cannot overwrite
a newer confirmed completion or synced reread. Native reread boundaries and
session duplicate safeguards remain unchanged.

## Changes in 0.2.16

**Mark new books as reading** controls whether newly recorded reading moves a
book to Readwise's **Currently reading** shelf on its next reading upload.
It defaults to on, preserving the previous behavior. It works with automatic
uploads and with Sync now while Automatic uploads is off.

Opening a book alone does not move it. Historical imports do not move shelves.
With this option off, sessions and explicit finished-book updates still upload;
existing shelves and start dates are not reset. Already finished books retain
the Start reread safeguard. Re-enabling applies to later eligible reading uploads
and does not replay already uploaded sessions or retroactively change old books.

## Changes in 0.2.15

Before creating a new book, sync now checks for likely same-author title
variants: `&` versus `and`, punctuation/spacing, and a colon subtitle present
on only one title. Likely matches require a choice in **Resolve books**, even
when there is only one candidate. They are never linked automatically.

Choices show the origin category, shelf, and Readwise ID so you can distinguish
an owned ebook from other copies. A unique valid ISBN still takes priority. An exact title requires a choice
when another plausible same-author copy exists. Saved mappings remain unchanged.

A separate tested maintenance helper, `scripts/migrate_sessions.lua`, supports
journaled session migration between known book IDs. It is excluded from the
plugin ZIP and is not a new automatic sync feature. It verifies copies before
removing originals, and never automatically resends an uncertain copy. Normal
sync still has no session-deletion action.

## Changes in 0.2.14

Readwise Books keeps its original main-menu placement alongside other external
plugins, without the **NEW:** prefix. This replaces the Tools placement in 0.2.13.

## Changes in 0.2.13

Readwise Books appears under **Tools** without KOReader's automatic **NEW:**
prefix, including on fresh installations.

## Changes in 0.2.12

The completed-sync popup and Sync status count only excluded books currently
present in KOReader Reading statistics. Hidden exclusions for removed history
no longer inflate the number. The count refreshes when the popup is built,
without network requests or changes to saved exclusions. If statistics cannot
be read, the popup reports that the count is unavailable.

## Changes in 0.2.11

**Exclude books** refreshes from current KOReader Reading statistics every time
you open the list. Books whose statistics were removed disappear, and new or
renamed entries appear without running sync first. No timer or network request
is needed. Reopen the list after changing statistics.

Saved exclusions and sync bookkeeping remain intact. If a removed book's
statistics return, its saved exclusion applies again. Removing entries from the
file browser's History list alone does not remove their Reading statistics.

## Changes in 0.2.10

Contained native records on the same book, page, and total-page count now count
once using the full containing span. For example, a 4-second record entirely
inside a 15-second record uploads as 15 seconds, not 19. Same-start records are
scanned longest first, including across scan boundaries.

Native statistics, fingerprints, and frozen uploads stay unchanged. The smaller
record is skipped while covered; it is not marked uploaded. Existing confirmed
uploads are not resent. Partial overlaps, different pages/layouts/books, and
uncertain or overlapping remote uploads retain their safeguards.

After upgrading, run **Sync now** to reconsider reading held only for contained
same-page overlaps. Keep `settings/readwisebook.lua`; no reset is needed.

## Changes in 0.2.9

The first upload asks which history to include:

- **Future only (from now)**
- **Last 30 days**
- **Last 365 days**
- **Entire history**

The chosen start date stays fixed; it is not a rolling window. Selecting the
same option again keeps that date. New reading after that date remains eligible.
Existing installations with prior sync activity keep Entire history on upgrade.

Change **Readwise Books → Sync history** later to narrow or widen the range.
Changing it stops the current run; choose Sync now to continue, or automatic
uploads resume when enabled. Older queued work is skipped, not deleted or marked
uploaded. Widening the range makes it eligible again with the usual duplicate
checks. Already uploaded sessions and native statistics are unchanged.

A native reading span is included only when it starts on or after the chosen
date; spans crossing the cutoff are skipped whole. Already prepared sessions use
their saved start date and are never clipped or rebuilt to fit a new cutoff.
Saved finished-date events use their occurrence date. Older completion events
cannot overwrite a newer synced completion or reread when widening the range.

## Changes in 0.2.8

- Session uploads batch up to ten prepared sessions for the same book. Batches
  respect completion/reread boundaries, earlier pending work, and overlap checks.
  Every selected item is durably marked uncertain before HTTP. Per-item results
  are saved before completed native rows are acknowledged.
- One pre-request save now covers the whole batch. Confirmed IDs and source
  acknowledgments each use a batch-wide checkpoint. Already-current reading
  shelves are not patched repeatedly for every session.
- **Exclude books** lists books currently present in Reading statistics. Checked entries are excluded from
  book creation, reading uploads, completion updates, retry prompts, and holds.
  Check **KOReader Quickstart Guide** to skip the manual. Open a book to discover
  with statistics enabled if it is not yet listed.

Changing exclusions stops the current run. With Automatic uploads off, choose
Sync now to continue with other books. Exclusions persist across restarts; native
history, saved acknowledgments, queued work, and existing Readwise records stay
intact. Uncheck a book to make its pending history eligible again; uncertain
uploads still require reconciliation or explicit retry approval.

A host fixture with 25 separate sessions dropped from 25 POST requests and 102
full-state saves to 3 POSTs and 11 saves. This measures work avoided, not Palma
timing; the initial import still needs KOReader awake and online.

## Changes in 0.2.7

- **Retry failed items** asks before retrying uncertain reading sessions. After
  confirmation, it fetches the full current session list and resends each selected
  missing session at most once. Matches are acknowledged; overlaps, ambiguous
  matches, and failed lookups stay held. Ordinary Sync now never grants retries.
- Exact duplicate statistics with the same book identity, page, start, duration,
  and total pages count once, including duplicates across scan boundaries.
- Page-zero rows keep their reading time at zero progress. Negative pages,
  invalid totals, and genuine overlapping spans remain held.

No native statistics are changed, and no settings reset is needed. Retrying an
uncertain write cannot be guaranteed duplicate-free: an earlier upload could
appear after the check. Permission expires with this run; another lost response
requires another explicit confirmation. Uncertain book creation is still only
reconciled, never recreated automatically.

## Changes in 0.2.6

Going back to earlier pages starts a separate reconstructed session instead of
holding that reading. All recorded reading time is retained, and positions within
each uploaded session remain non-decreasing. Reading previously held only for
backward navigation is reconsidered by Sync now; no settings reset is needed.
Already uploaded reading stays acknowledged. Other holds still apply.

## Changes in 0.2.5

- **Automatic uploads** controls the existing automatic triggers. With it off,
  **Sync now** runs once without changing the switch. Native reading and finished
  dates continue to be saved locally.
- Each manual run reports its result: done with nothing uploading, finished with
  books on hold, or stopped with an error. It leaves no automatic retry scheduled.
- **Sync status** says whether work is running, scheduled, or idle, and whether
  automatic uploads are on. Held items do not mean an upload is still running.
- During a run or while waiting for Wi-Fi, the action becomes **Stop current
  sync**. Stopping also cancels pending requests to sync after connecting.

There is no new schedule or timer. Android still needs KOReader open and awake.

## Changes in 0.2.4

Sync and connection-test HTTP requests run in a KOReader subprocess, with one
request at a time. Page turns and menus can continue while the network waits.
Sync bookkeeping stays in the main process. Pausing, suspending, disconnecting,
or replacing the token cancels an in-flight request; interrupted uploads remain
uncertain and are reconciled before any retry. A worker deadline also bounds DNS
and other network stalls. There is no fallback to blocking HTTP on the UI thread.
History scans and durable saves still run in the main process and may cost time.

On the Palma, choose Sync now and turn pages or open menus while it works. Try
sleep/wake and pause/resume during syncing, then check that uploads resume without
duplicates. Keep `settings/readwisebook.lua`; this upgrade needs no state reset.

## Changes in 0.2.3

Checking already-uploaded history no longer rewrites and reloads the full sync
state for every batch. New uploads still save their recovery information before
any remote write. Pause Readwise sync to compare reading responsiveness; pending
work is preserved.

## Changes in 0.2.2

Sync status now uses plain language:

- **Working:** a check/upload is running or waiting to start. Keep KOReader open
  and online, or follow the displayed action if reading is waiting for book close.
- **Caught up:** a complete check finished, with no pending uploads, finished-date
  updates, or held books. The popup says Done and shows the last check time.
- **Needs attention:** a check stopped or some books remain held. When scanning
  finished, it explicitly says Finished checking; the remaining books are listed.
- **Idle:** no uploads are running. Choose Sync now to check pending reading.

Held books are grouped by title, including separate reasons when more than one
thing blocks a book. The list scrolls when long. There are no raw-record counters,
partial queue totals, or API terminology. Reopen the popup to refresh its snapshot.
A restart or new reading requires another check before Caught up can appear.
Opening status does not upload, discard, or force-retry anything.

## Changes in 0.2.1

- Document digests anchor upload identity across title/author corrections. Existing
  0.2.0 keys remain aliases so mappings, acknowledgments, and manifests stay valid.
- Native close invalidates the active scan before completion is released. Earlier
  late-flushed rows upload first, including rows behind the previous cursor.
- A single page finalized by native close can mark new reading without an extra
  page turn. Native short visits and paused recording do not fabricate reading.

Keep `settings/readwisebook.lua` during upgrade; no reset or token re-entry is needed.

## Use

1. Ensure KOReader's **Reading statistics** plugin and recording are enabled.
2. Open **Readwise Books** in the main tools menu. Your token from 0.1.x is reused;
   **Test connection (read only)** still performs only a library GET.
3. Choose **Sync now** for one run, or enable **Automatic uploads** for the
   existing automatic triggers. On the first upload, choose your history range.
   Both modes cover **all included books** within that range.
4. Keep KOReader running online while its backlog drains. **Sync status** shows
   Working, Caught up, or Needs attention, with held books listed underneath.
5. Use **Resolve books** when multiple library entries need a destination choice.
   The choice applies only to book identity. Use **Exclude books** to skip titles
   such as the KOReader Quickstart Guide; checked titles are excluded.

**Sync now** requests connectivity under KOReader policy, even with Automatic
uploads off. Each run ends with a result message and no automatic retry.
**Retry failed items** retries known failures and reconciles uncertain results.
For uncertain sessions it asks for confirmation before checking and retrying
those absent from a complete Readwise lookup. Authentication errors require
replacing the token first. Ambiguous/overlapping sessions and unmatched uncertain
book creation remain held. There is no unconditional force-resend or automatic
deletion of remote history.

Turning Automatic uploads off stops the current run and preserves pending work.
Local reading and explicit completion capture continue, ready for the next manual
or automatic sync. Completion dates missed by older builds while disabled cannot
be recovered from statistics.

Automatic triggers cover enabling uploads, KOReader startup, opening/closing a
book, resume, reconnect, and marking a book finished. Failed automatic checks may
schedule a retry. Disconnecting or suspending cancels active requests and saves
bookkeeping. With Automatic uploads off, these events do not start uploads.
Android does not keep the plugin executing while KOReader is stopped or asleep.

During-reading uploads are optional: **Upload after page changes**, `0` by default,
counts actual page changes. After the threshold, each change restarts a ten-second
idle delay. Manual sync and closing do not need that threshold.

## Completion and rereading

Mark a book finished using KOReader's normal status controls. The plugin records
the occurrence time immediately, then waits for document close to let native
statistics finalize the active page. Earlier reading uploads before completion.
An existing finished remote book is not downgraded by importing old sessions.

For an intentional reread, open the book and choose **Start reread** before new
reading. This saves a local read-through boundary. New recorded reading can then
move the remote shelf to currently reading. Existing book-level dates are
preserved until a new explicit completion supplies its occurrence date; local
boundaries retain prior read-throughs. This does not provide native Readwise
reread counts. If KOReader freezes finished-book statistics, mark the book as
reading in KOReader and reopen it so native recording resumes.

## Source limits and recovery

History attribution is the user's confirmed **Palma 2 / Europe/Berlin** profile.
Keep the device timezone consistent. If this changes, update the implementation's
source profile before importing history from another device or timezone.

Durations come from persisted raw `page_stat_data`, including KOReader's idle
caps. The plugin never writes the statistics database. Session boundaries and
page fractions are reconstructed estimates, not exact original reader positions.
Native unflushed activity can be lost on a crash, as with KOReader itself.
Exact duplicate rows and contained same-page spans count once. Page-zero reading counts as time with zero
progress; the plugin does not invent a numbered-page position for it.

Compatible spans merge without counting gaps as reading. Midnight, layout, book,
completion, reread, and backward page movements split spans. Overlaps, missing
denominators, changed source rows, and uncertain matches remain unsent with an
explanation. Other linkable books can continue.
Historical imports do not infer completion dates or rereads.

The plugin freezes row fingerprints and part boundaries before mutation. Each
confirmed session part is saved separately. A lost response is reconciled by
reading remote sessions; it is not blindly replayed. This reduces duplicates but
is not a server-guaranteed exactly-once protocol. Zero matches stay pending unless
an explicit retry was approved for this run; multiple matches or overlaps always
stay held. Failed lookups never authorize resending.

Credentials, mappings, acknowledgments, manifests, read-throughs, and completion
events live in **`settings/readwisebook.lua`**, outside the plugin directory.
Keep this file across upgrades: deleting acknowledgments can make history eligible
for re-import. It contains a plaintext token, so protect its backups. Replacing a
token assumes the same account; switching accounts is unsupported.

Requests verify certificate trust and the fixed Readwise hostname, reject
redirects, and retain the 5-second socket / 15-second response budgets and 2 MiB
response cap. A 20-second worker deadline bounds stalls outside those budgets,
including DNS. Each step makes at most one background network request; steps
yield and observe endpoint rate limits. Disable KOReader's HTTP proxy.

No public feed posts, highlight export, library deletion, or position pulls.
The Books API is experimental. Displayed progress effects need live validation.
Backward movements use separate sessions; the plugin does not send decreasing
fractions within an individual session.

## Device acceptance still required

Host tests do not establish device lifecycle or authenticated-write behavior.
Choose an existing book as your reference for comparing sessions and completion.
**Manual and automatic sync use the same selected history range**.
Use Sync history to choose dates and Exclude books to skip titles.

- Choose Future only, read after that time, close the document, and run Sync now.
  Check that older reading stays absent. Restart and confirm the start date stays fixed.
- Widen the range and sync twice; previously uploaded sessions must not multiply.
- Read offline, close the document, reconnect, and leave KOReader running.
- Check that real reading sessions appear with plausible time and estimated
  fractions and that no feed post was created.
- Run Sync now again and restart KOReader; confirmed sessions must not multiply.
- Turn Automatic uploads off, restart, read more, and run Sync now. Reading must
  upload once, report the result, and leave Automatic uploads off.
- Test suspend/resume and reconnect while reading.
- Mark a book finished with Automatic uploads off, close it, then run Sync now
  and verify the original completion date.
- Test Start reread separately from merely opening a completed book.
- Compare displayed progress in Readwise; API field support alone does not prove it.

Share Sync status errors or unexpected behavior. Do not share your token or the
settings file. No authenticated writes were performed during host development.
Independent review identified three issues in 0.2.0: mutable upload identity,
close-flush ordering, and single-page reading status. Version 0.2.1 addresses
those findings with regression coverage. Follow-up independent review found no
blockers, including the final legacy-identity safeguard. The current release passes all 198 Lua tests; the independent status review found no blockers.

## Development

GitHub Actions runs `CI / Tests and validation` on pull requests, pushes to
`main`/`master`, and manual runs. It checks Lua/Python syntax, all Lua tests
(including real SQLite fixtures), ZIP contents and integrity, and whitespace.
The tests use fixtures and real host subprocess/pipe checks, with no Readwise token
or device required. The workflow
downloads pinned LuaJSON and SQLite adapter revisions; LPeg and LuaJIT come
from Ubuntu packages. Device lifecycle checks still need the Palma.

```sh
luajit tests/run.lua
python3 tests/package_test.py
python3 scripts/package.py
```

Packaging uses only Python 3's standard library. An optional first argument
selects the output path; the default is `dist/readwisebook-0.2.18.zip`.

Lua tests need KOReader's LuaJSON library and LPeg. Host verification uses LuaJSON
commit `6ecaf9bea8b121a9ffca5a470a2080298557b55d` and LPeg 1.1.0 outside the repo.
Set `LUA_PATH` and `LUA_CPATH` when these are not installed globally. Optional real
SQLite coverage uses the upstream `lua-ljsqlite3/init.lua` file specified with
`READWISEBOOK_SQLITE_MODULE`; it creates only a temporary fixture database.

The ZIP is built from an explicit source allowlist and excludes local settings,
credentials, tests, and development dependencies. Design: PLAN.md; REST coverage:
REST_API.md; implementation/review record: IMPLEMENTATION.md.
