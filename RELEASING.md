# Release checklist

Follow [Creating a release](README.md#creating-a-release) to tag the version,
build the draft, and publish the tested ZIP.

## Repository metadata

- Description: Sync KOReader reading statistics and finished-book dates to Readwise Books.
- Topics: `koreader-plugin`, `koreader`, `readwise`, `reading-statistics`.
- License: `GPL-3.0-or-later`.
- Plugin directory: `readwisebooks.koplugin`.

## Validate a release candidate

1. Run the checks in `.github/workflows/ci.yml`, including real SQLite fixtures.
2. Run `python3 tests/package_test.py` and `python3 scripts/package.py`.
3. Install the resulting ZIP on a test device. Check the detected model, Readwise
   profile timezone/date attribution, manual sync, restart/reconciliation,
   suspend/resume, and an upgrade preserving settings. Check a timezone other than
   Europe/Berlin. Do not claim Kobo/Kindle compatibility without device checks.
4. Check that the draft tag and changelog match the version in `_meta.lua`.
   Verify that the attached ZIP contains LICENSE.

## After publishing

1. Verify the download from the README's latest release link while signed out.
2. After Storefront's next catalog rebuild, refresh its catalog and verify search,
   installation, and upgrading. Verify App Store separately.

Storefront discovers repositories by the `koreader-plugin` topic or `.koplugin`
name and requires a usable release. App Store searches GitHub topics. Catalog
refresh timing is controlled by each store; discovery is not immediate or guaranteed.

Sources: [Storefront catalog builder](https://github.com/ultimatejimmy/storefront.koplugin/blob/main/tools/build_catalog.py),
[App Store discovery](https://github.com/omer-faruq/appstore.koplugin/blob/main/README.md).
