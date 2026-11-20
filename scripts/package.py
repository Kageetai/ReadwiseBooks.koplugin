"""Package an explicit source allowlist; never include settings or local files."""
import pathlib
import sys
import zipfile

root = pathlib.Path(__file__).resolve().parent.parent
output = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "dist/readwisebook-0.2.19.zip"
output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for name in ("_meta.lua", "main.lua", "readwisebook_http.lua", "readwisebook_history.lua", "readwisebook_source.lua", "readwisebook_sync.lua", "readwisebook_worker.lua", "readwisebook_settings.lua", "README.md", "LICENSE"):
        archive.write(root / name, "readwisebook.koplugin/" + name)
print(output)
