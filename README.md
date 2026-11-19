# Readwise Books for KOReader

Version **0.2.2** syncs native KOReader reading statistics and explicit completion
to Readwise Books over REST. Target: **KOReader v2026.07.1**, Android / Palma 2.
Sync is **off by default**. Your existing access token stays compatible.

## Install or upgrade

Close KOReader. Extract `dist/readwisebook-0.2.2.zip` into KOReader's `plugins/`
folder, keeping its `readwisebook.koplugin/` directory intact. Restart KOReader.

Or run from this repository with USB debugging enabled:

```sh
adb shell mkdir -p /sdcard/koreader/plugins/readwisebook.koplugin &&
adb push main.lua _meta.lua readwisebook_http.lua readwisebook_history.lua readwisebook_source.lua readwisebook_sync.lua /sdcard/koreader/plugins/readwisebook.koplugin/ &&
adb shell rm -f /sdcard/koreader/plugins/readwisebook.koplugin/readwisebook_mcp.lua
```

These six Lua files are the complete runtime plugin. The Android path above is
an assumption; use your actual KOReader directory if different. Tests, Git files,
and desktop dependencies do not belong on the device.

## Changes in 0.2.2

Queue status now uses plain language:

- **Working:** a check/upload is running or waiting to start. Keep KOReader open
  and online, or follow the displayed action if reading is waiting for book close.
- **Caught up:** a complete check finished, with no pending uploads, finished-date
  updates, or held books. The popup says Done and shows the last check time.
- **Needs attention:** a check stopped or some books remain held. When scanning
  finished, it explicitly says Finished checking; the remaining books are listed.
- **Paused:** you disabled sync. Reading and queued work remain stored.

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
3. Choose **Enable Readwise sync** when ready to upload. This includes existing
   native history across **all books**, not only the open book.
4. Keep KOReader running online while its backlog drains. **Queue status** shows
   Working, Caught up, or Needs attention, with held books listed underneath.
5. Use **Resolve books** when multiple library entries need a destination choice.
   The choice applies only to book identity; there are no per-book tracking toggles.

**Sync now** requests connectivity under KOReader policy and respects the global
flag. **Retry failed items** retries known failures and reconciles uncertain
results. Authentication errors require replacing the token first. An ambiguous
or unmatched uncertain create remains pending rather than risking duplicates.
There is no force-resend or automatic deletion of remote history.

Disabling sync pauses uploads and completion capture. Pending work survives,
and re-enabling includes native reading recorded while paused. Completion events
that occurred while disabled are not invented later.

Automatic triggers cover opening/resuming, closing, reconnecting, and a best-effort
step before disconnecting. Suspend saves bookkeeping and requests connectivity
under KOReader policy; uploads resume while KOReader runs. Android does not keep
this plugin executing while KOReader is stopped or the device sleeps.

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

Compatible spans merge without counting gaps as reading. Midnight, layout, book,
completion, and reread boundaries split spans. Overlaps, missing denominators,
backwards navigation needing API validation, changed source rows, and uncertain
matches remain unsent with an explanation. Other linkable books can continue.
Historical imports do not infer completion dates or rereads.

The plugin freezes row fingerprints and part boundaries before mutation. Each
confirmed session part is saved separately. A lost response is reconciled by
reading remote sessions; it is not blindly replayed. This reduces duplicates but
is not a server-guaranteed exactly-once protocol. A lookup finding zero or multiple
matches for an uncertain write remains pending for later reconciliation/review.

Credentials, mappings, acknowledgments, manifests, read-throughs, and completion
events live in **`settings/readwisebook.lua`**, outside the plugin directory.
Keep this file across upgrades: deleting acknowledgments can make history eligible
for re-import. It contains a plaintext token, so protect its backups. Replacing a
token assumes the same account; switching accounts is unsupported.

Requests verify certificate trust and the fixed Readwise hostname, reject
redirects, and retain the 5-second socket / 15-second response budgets and 2 MiB
response cap. DNS can exceed socket timeouts. Each scheduled step makes at most
one network request; steps yield and observe endpoint rate limits. Requests remain
synchronous and can briefly pause the interface. Disable KOReader's HTTP proxy.

No public feed posts, highlight export, library deletion, or position pulls.
The Books API is experimental. Displayed progress effects and decreasing-fraction
acceptance need live validation; the implementation does not assume them.

## Device acceptance still required

Host tests do not establish device lifecycle or authenticated-write behavior.
Choose an existing book as your reference for comparing sessions and completion.
**Global enable also makes all other native history eligible**; there is no
isolated per-book upload switch.

- Read offline, close the document, reconnect, and leave KOReader running.
- Check that real reading sessions appear with plausible time and estimated
  fractions and that no feed post was created.
- Run Sync now again and restart KOReader; confirmed sessions must not multiply.
- Pause sync, restart, read more, and re-enable; pending history must resume.
- Test suspend/resume and reconnect while reading.
- Mark a book finished while enabled, close it, then verify the completion date.
- Test Start reread separately from merely opening a completed book.
- Compare displayed progress in Readwise; API field support alone does not prove it.

Share Queue status errors or unexpected behavior. Do not share your token or the
settings file. No authenticated writes were performed during host development.
Independent review identified three issues in 0.2.0: mutable upload identity,
close-flush ordering, and single-page reading status. Version 0.2.1 addresses
those findings with regression coverage. Follow-up independent review found no
blockers, including the final legacy-identity safeguard. The current release passes all 80 Lua tests; the independent status review found no blockers.

## Development

GitHub Actions runs `CI / Tests and validation` on pull requests, pushes to
`main`/`master`, and manual runs. It checks Lua/Python syntax, all 80 Lua tests
(including real SQLite fixtures), ZIP contents and integrity, and whitespace.
The tests use fixtures and require no Readwise token or device. The workflow
downloads pinned LuaJSON and SQLite adapter revisions; LPeg and LuaJIT come
from Ubuntu packages. Device lifecycle checks still need the Palma.

```sh
luajit tests/run.lua
python3 tests/package_test.py
python3 scripts/package.py
```

Lua tests need KOReader's LuaJSON library and LPeg. Host verification uses LuaJSON
commit `6ecaf9bea8b121a9ffca5a470a2080298557b55d` and LPeg 1.1.0 outside the repo.
Set `LUA_PATH` and `LUA_CPATH` when these are not installed globally. Optional real
SQLite coverage uses the upstream `lua-ljsqlite3/init.lua` file specified with
`READWISEBOOK_SQLITE_MODULE`; it creates only a temporary fixture database.

The ZIP is built from an explicit source allowlist and excludes local settings,
credentials, tests, and development dependencies. Design: PLAN.md; REST coverage:
REST_API.md; implementation/review record: IMPLEMENTATION.md.
