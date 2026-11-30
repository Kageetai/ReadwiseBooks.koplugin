# Release preparation

The repository remains private. These instructions prepare a later public release;
they do not authorize changing visibility, publishing a release, or submitting to
plugin catalogs.

## Prepared repository metadata

- Description: Sync KOReader reading statistics and finished-book dates to Readwise Books.
- Topics: `koreader-plugin`, `koreader`, `readwise`, `reading-statistics`.
- License: `GPL-3.0-or-later`.
- Plugin directory: `ReadwiseBooks.koplugin`.

Apply the description and topics when publishing is separately authorized.

## Validate a release candidate

1. Run the checks in `.github/workflows/ci.yml`, including real SQLite fixtures.
2. Run `python3 tests/package_test.py` and `python3 scripts/package.py`.
3. Install the resulting ZIP on a test device. Check the detected model, Readwise
   profile timezone/date attribution, manual sync, restart/reconciliation,
   suspend/resume, and an upgrade preserving settings. Check a timezone other than
   Europe/Berlin. Do not claim Kobo/Kindle compatibility without device checks.
4. Keep `_meta.lua`, the main.lua version text, the default ZIP filename, README,
   and CHANGELOG aligned. Include LICENSE in every distributed ZIP.

## Later, with explicit publication approval

1. Review the repository and its history for material unsuitable for public access.
2. Make the repository public and apply the metadata above.
3. Publish a stable GitHub Release tagged `v0.2.20`, with
   `dist/ReadwiseBooks-0.2.20.zip` attached. A committed ZIP or CI build alone is
   not a GitHub Release. Use the matching CHANGELOG entry as release notes.
4. Replace the README's preparation notice with release-download instructions.
5. After Storefront's next catalog rebuild, refresh its catalog and verify search,
   installation, and upgrading. Verify App Store separately.

Storefront discovers repositories by the `koreader-plugin` topic or `.koplugin`
name and requires a usable release. App Store searches GitHub topics. Catalog
refresh timing is controlled by each store; discovery is not immediate or guaranteed.

Sources: [Storefront catalog builder](https://github.com/ultimatejimmy/storefront.koplugin/blob/main/tools/build_catalog.py),
[App Store discovery](https://github.com/omer-faruq/appstore.koplugin/blob/main/README.md).
