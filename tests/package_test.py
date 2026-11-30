import pathlib
import subprocess
import tempfile
import unittest
import zipfile


class PackageTest(unittest.TestCase):
    def test_zip_contains_only_installable_source(self):
        with tempfile.TemporaryDirectory() as folder:
            output = pathlib.Path(folder) / "plugin build.zip"
            with zipfile.ZipFile(output, "w") as archive:
                archive.writestr("stale-settings.lua", "must not survive a rebuild")
            script = pathlib.Path("scripts/package.py").resolve()
            subprocess.run(["python3", str(script), output.name], cwd=folder, check=True)
            with zipfile.ZipFile(output) as archive:
                self.assertEqual(set(archive.namelist()), {
                    "ReadwiseBooks.koplugin/_meta.lua",
                    "ReadwiseBooks.koplugin/main.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_http.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_history.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_source.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_sync.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_worker.lua",
                    "ReadwiseBooks.koplugin/readwisebooks_settings.lua",
                    "ReadwiseBooks.koplugin/README.md",
                    "ReadwiseBooks.koplugin/LICENSE",
                })
                self.assertIsNone(archive.testzip())
                for name in archive.namelist():
                    self.assertEqual(archive.read(name), pathlib.Path(name.split("/", 1)[1]).read_bytes())


if __name__ == "__main__":
    unittest.main()
