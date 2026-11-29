"""BUILD 31 (K1), corrected — read-only storage measurement.

ui_storage_summary_payload() must report exact byte counts for app data
(everything under CONFIG_DIR) and project mirrors (each unique
REGISTERED project root's own .crews directory, never the
project's own source files, and never a merely-recent root that was
never registered). "Registered" means config.json's "projects" mapping
-- config["projects"][key] = {"root": ..., ...} -- NOT the separate,
looser "recent_projects" MRU list, which can both miss registered roots
and include roots that were never registered at all.

Also proves: no following symlinks, no double-counting a root registered
more than once, tolerating a file that disappears or becomes unreadable
mid-walk, ignoring malformed registry entries, and never writing,
deleting or migrating anything -- confirmed by an untouched filesystem
manifest before and after every call.
"""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


def _write(path, size_bytes):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"x" * size_bytes)


def _filesystem_manifest(root):
    """path -> (size, mtime_ns) for every real file under root, symlinks
    included as their own lstat so a swapped symlink target would show up
    too. Used to prove a read-only measurement changes nothing at all."""
    manifest = {}
    for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
        for filename in filenames:
            path = os.path.join(dirpath, filename)
            info = os.lstat(path)
            manifest[path] = (info.st_size, info.st_mtime_ns, info.st_mode)
    return manifest


class StorageSummaryPayloadTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

        self.config_dir = self.root / "config"
        self.config_dir.mkdir()
        self.project_a = self.root / "project-a"
        self.project_b = self.root / "project-b"
        self.project_a.mkdir()
        self.project_b.mkdir()

        self._old_config_dir = srv.CONFIG_DIR
        self._old_config_file = srv.CONFIG_FILE
        srv.CONFIG_DIR = str(self.config_dir)
        srv.CONFIG_FILE = str(self.config_dir / "config.json")
        self.addCleanup(self._restore)

    def _restore(self):
        srv.CONFIG_DIR = self._old_config_dir
        srv.CONFIG_FILE = self._old_config_file

    def _write_config(self, projects, recent_projects=None):
        """`projects` is config.json's real registry shape: a dict of
        {key: {"root": ..., ...}}. `recent_projects` is the separate MRU
        list -- omitted by default since most tests here only care about
        the registry."""
        config = {"projects": projects}
        if recent_projects is not None:
            config["recent_projects"] = recent_projects
        srv.save_json(srv.CONFIG_FILE, config)

    def test_exact_byte_fields_for_app_and_project_mirrors(self):
        _write(self.config_dir / "config.json", 0)  # overwritten below
        _write(self.config_dir / "sessions" / "one.json", 100)
        _write(self.config_dir / "sessions" / "two.json", 250)

        _write(self.project_a / ".crews" / "project.json", 40)
        _write(self.project_a / ".crews" / "chats" / "a.json", 60)
        _write(self.project_b / ".crews" / "project.json", 77)

        self._write_config(
            {
                "proj-a": {"root": str(self.project_a)},
                "proj-b": {"root": str(self.project_b)},
            }
        )
        # config.json itself now counts toward app_bytes -- measure it for
        # the exact expectation instead of hardcoding its JSON length.
        config_bytes = os.path.getsize(srv.CONFIG_FILE)

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["app_bytes"], 100 + 250 + config_bytes)
        self.assertEqual(summary["project_mirror_bytes"], 40 + 60 + 77)
        self.assertEqual(
            summary["total_bytes"],
            summary["app_bytes"] + summary["project_mirror_bytes"],
        )

    def test_only_registered_roots_count_not_merely_recent_ones(self):
        # The decisive conflict case: project_a is registered (in
        # "projects") but NOT in "recent_projects"; project_b is recent
        # but was NEVER registered. Only project_a's mirror may count.
        _write(self.project_a / ".crews" / "project.json", 40)
        _write(self.project_b / ".crews" / "project.json", 999_000)
        self._write_config(
            {"proj-a": {"root": str(self.project_a)}},
            recent_projects=[str(self.project_b)],
        )

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_entry_without_a_root_field_falls_back_to_the_mapping_key(self):
        # The registry's existing shape: a project can be keyed by its own
        # path with no separate "root" field inside the entry.
        _write(self.project_a / ".crews" / "project.json", 40)
        self._write_config({str(self.project_a): {}})

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_root_field_wins_over_a_differently_named_mapping_key(self):
        _write(self.project_a / ".crews" / "project.json", 40)
        self._write_config(
            {"some-opaque-project-id": {"root": str(self.project_a)}}
        )

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_unique_registered_roots_are_not_double_counted(self):
        _write(self.project_a / ".crews" / "project.json", 40)
        self._write_config(
            {
                "proj-a": {"root": str(self.project_a)},
                "proj-a-again": {"root": str(self.project_a) + os.sep},
                "proj-a-once-more": {"root": str(self.project_a)},
            }
        )

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_malformed_registry_entries_are_ignored_without_raising(self):
        _write(self.project_a / ".crews" / "project.json", 40)
        self._write_config(
            {
                "good": {"root": str(self.project_a)},
                "not-a-dict": "just a string",
                "empty-root": {"root": ""},
                "nonexistent": {"root": str(self.root / "never-created")},
                "whitespace-key-and-no-root": {},
            }
        )

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_ordinary_project_files_outside_the_registry_dir_are_excluded(
        self,
    ):
        _write(self.project_a / ".crews" / "project.json", 40)
        _write(self.project_a / "README.md", 5000)
        _write(self.project_a / "src" / "main.py", 9000)
        self._write_config({"proj-a": {"root": str(self.project_a)}})

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 40)

    def test_missing_or_unreadable_file_is_tolerated_not_raised(self):
        gone = self.project_a / ".crews" / "will-vanish.json"
        _write(gone, 30)
        kept = self.project_a / ".crews" / "kept.json"
        _write(kept, 70)
        self._write_config({"proj-a": {"root": str(self.project_a)}})

        real_getsize = os.path.getsize

        def _flaky_getsize(path):
            if os.path.basename(str(path)) == "will-vanish.json":
                raise OSError("vanished mid-scan")
            return real_getsize(path)

        with mock.patch("os.path.getsize", side_effect=_flaky_getsize):
            summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 70)

    def test_directory_symlink_is_not_followed(self):
        real_target = self.root / "outside-mirror"
        _write(real_target / "big.bin", 999_000)
        link = self.project_a / ".crews" / "linked-dir"
        link.parent.mkdir(parents=True, exist_ok=True)
        os.symlink(real_target, link, target_is_directory=True)
        _write(self.project_a / ".crews" / "project.json", 10)
        self._write_config({"proj-a": {"root": str(self.project_a)}})

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 10)

    def test_file_symlink_is_not_followed(self):
        real_target = self.root / "outside-mirror" / "secret.bin"
        _write(real_target, 500_000)
        link = self.project_a / ".crews" / "linked-file.bin"
        link.parent.mkdir(parents=True, exist_ok=True)
        os.symlink(real_target, link)
        _write(self.project_a / ".crews" / "project.json", 10)
        self._write_config({"proj-a": {"root": str(self.project_a)}})

        summary = srv.ui_storage_summary_payload()

        self.assertEqual(summary["project_mirror_bytes"], 10)

    def test_measurement_leaves_the_filesystem_byte_for_byte_unchanged(self):
        _write(self.config_dir / "sessions" / "one.json", 111)
        _write(self.project_a / ".crews" / "project.json", 22)
        _write(self.project_a / "README.md", 33)
        self._write_config({"proj-a": {"root": str(self.project_a)}})

        before = _filesystem_manifest(self.root)
        srv.ui_storage_summary_payload()
        srv.ui_storage_summary_payload()
        after = _filesystem_manifest(self.root)

        self.assertEqual(before, after)


if __name__ == "__main__":
    unittest.main()
