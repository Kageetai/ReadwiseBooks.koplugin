import pathlib
import subprocess
import tempfile
import unittest
import zipfile


class PackageTest(unittest.TestCase):
    def test_zip_contains_only_installable_source(self):
        with tempfile.TemporaryDirectory() as folder:
            output = pathlib.Path(folder) / "plugin.zip"
            subprocess.run(["python3", "scripts/package.py", str(output)], check=True)
            with zipfile.ZipFile(output) as archive:
                self.assertEqual(set(archive.namelist()), {
                    "readwisebook.koplugin/_meta.lua",
                    "readwisebook.koplugin/main.lua",
                    "readwisebook.koplugin/readwisebook_http.lua",
                    "readwisebook.koplugin/readwisebook_history.lua",
                    "readwisebook.koplugin/readwisebook_source.lua",
                    "readwisebook.koplugin/readwisebook_sync.lua",
                    "readwisebook.koplugin/README.md",
                })
                self.assertIsNone(archive.testzip())
                for name in archive.namelist():
                    self.assertEqual(archive.read(name), pathlib.Path(name.split("/", 1)[1]).read_bytes())


if __name__ == "__main__":
    unittest.main()
