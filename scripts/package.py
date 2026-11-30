"""Package an explicit source allowlist; never include settings or local files."""
import pathlib
import sys
import zipfile

root = pathlib.Path(__file__).resolve().parent.parent
output = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "dist/ReadwiseBooks-0.2.20.zip"
output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for name in ("_meta.lua", "main.lua", "readwisebooks_http.lua", "readwisebooks_history.lua", "readwisebooks_source.lua", "readwisebooks_sync.lua", "readwisebooks_worker.lua", "readwisebooks_settings.lua", "README.md", "LICENSE"):
        archive.write(root / name, "ReadwiseBooks.koplugin/" + name)
print(output)
