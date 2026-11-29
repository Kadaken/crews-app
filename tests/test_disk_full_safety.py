"""BUILD 30 — disk-full failures must be atomic and self-cleaning.

save_json()'s same-directory temp + os.replace() pattern already survives
a failure cleanly: it removes its own temp and re-raises. save_text_atomic()
and the write_file/edit_file local tools did not -- a full disk left a
half-written `.tmp-*`/`.crews-*.tmp` file behind forever, and the two
local tools surfaced a raw exception instead of the plain disk-full
condition a turn can act on. This module proves the fix with real
temporary directories and failure injection at the exact os.replace()
call, never a real full disk.
"""
import errno
import os
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


def _enospc_replace_once_for(target_path):
    """A fake os.replace() that raises ENOSPC only when its destination is
    the given target, otherwise delegates to the real os.replace()."""
    real_replace = os.replace

    def _fake_replace(src, dst):
        if os.path.abspath(str(dst)) == os.path.abspath(str(target_path)):
            raise OSError(errno.ENOSPC, "No space left on device")
        return real_replace(src, dst)

    return _fake_replace


def _enospc_chmod_once_for_crews_tmp():
    """A fake os.chmod() that raises ENOSPC only for a `.crews-*.tmp`
    path, otherwise delegates to the real os.chmod(). Proves the
    executable bit is applied to the temp BEFORE the replace, not to the
    already-replaced destination afterward."""
    real_chmod = os.chmod

    def _fake_chmod(path, mode):
        name = os.path.basename(str(path))
        if ".crews-" in name and name.endswith(".tmp"):
            raise OSError(errno.ENOSPC, "No space left on device")
        return real_chmod(path, mode)

    return _fake_chmod


def _enospc_fsync_once():
    def _fake_fsync(fd):
        raise OSError(errno.ENOSPC, "No space left on device")

    return _fake_fsync


def _no_matching_tmp_files(directory, prefix):
    return [
        name
        for name in os.listdir(directory)
        if name.startswith(prefix) and (".tmp-" in name or ".crews-" in name)
    ]


class DiskFullSafetyBase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)


class SaveTextAtomicCleansUpAndReraises(DiskFullSafetyBase):
    def test_enospc_removes_the_temp_and_reraises_leaving_target_unchanged(
        self,
    ):
        target = self.root / "state.md"
        target.write_text("original content\n", encoding="utf-8")

        with mock.patch(
            "os.replace", side_effect=_enospc_replace_once_for(target)
        ):
            with self.assertRaises(OSError) as ctx:
                srv.save_text_atomic(str(target), "new content that must not land")
            self.assertEqual(ctx.exception.errno, errno.ENOSPC)

        self.assertEqual(target.read_text(encoding="utf-8"), "original content\n")
        leftovers = _no_matching_tmp_files(self.root, "state.md")
        self.assertEqual(leftovers, [], f"temp file(s) left behind: {leftovers}")

    def test_enospc_on_a_new_target_leaves_it_absent_and_cleans_up(self):
        target = self.root / "new-state.md"
        self.assertFalse(target.exists())

        with mock.patch(
            "os.replace", side_effect=_enospc_replace_once_for(target)
        ):
            with self.assertRaises(OSError):
                srv.save_text_atomic(str(target), "content")

        self.assertFalse(target.exists())
        leftovers = _no_matching_tmp_files(self.root, "new-state.md")
        self.assertEqual(leftovers, [])

    def test_successful_write_is_exact_and_leaves_no_temp(self):
        target = self.root / "ok.md"
        srv.save_text_atomic(str(target), "hello world")
        self.assertEqual(target.read_text(encoding="utf-8"), "hello world\n")
        self.assertEqual(_no_matching_tmp_files(self.root, "ok.md"), [])

    def test_successful_write_under_private_app_data_stays_mode_0600(self):
        # ensure_private_file()/ensure_private_parent() only apply their
        # 0600 mode inside CONFIG_DIR (is_private_app_data_path()) -- patch
        # it to this isolated tempdir so the removed post-replace chmod's
        # replacement (the temp's pre-replace private mode, carried through
        # os.replace()) is actually exercised.
        original_config_dir = srv.CONFIG_DIR
        srv.CONFIG_DIR = str(self.root)
        self.addCleanup(setattr, srv, "CONFIG_DIR", original_config_dir)

        target = self.root / "private.md"
        srv.save_text_atomic(str(target), "hello world")
        self.assertEqual(target.read_text(encoding="utf-8"), "hello world\n")
        self.assertEqual(_no_matching_tmp_files(self.root, "private.md"), [])
        self.assertEqual(os.stat(target).st_mode & 0o777, 0o600)


class LocalToolWriteFileIsDiskFullSafe(DiskFullSafetyBase):
    def _emit_collector(self):
        events = []
        return events, events.append

    def test_enospc_returns_the_plain_disk_full_result_and_leaves_target_unchanged(
        self,
    ):
        target = self.root / "existing.txt"
        target.write_text("kept exactly as-is", encoding="utf-8")
        events, emit = self._emit_collector()

        with mock.patch(
            "os.replace", side_effect=_enospc_replace_once_for(target)
        ):
            result = srv.local_tool_result(
                "write_file",
                {"path": str(target), "content": "this must never land"},
                str(self.root),
                emit,
                srv.TurnControl(),
            )

        self.assertIn("ERROR:", result)
        self.assertIn("disk is full", result)
        self.assertNotIn("Traceback", result)
        self.assertNotIn(".tmp", result)
        self.assertNotIn("OSError", result)
        self.assertEqual(target.read_text(encoding="utf-8"), "kept exactly as-is")
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"],
            [],
            "no fileChange event may be emitted on a failed write",
        )
        self.assertEqual(_no_matching_tmp_files(self.root, "existing.txt"), [])

    def test_enospc_on_a_new_target_leaves_it_absent(self):
        target = self.root / "brand-new.txt"
        self.assertFalse(target.exists())
        events, emit = self._emit_collector()

        with mock.patch(
            "os.replace", side_effect=_enospc_replace_once_for(target)
        ):
            result = srv.local_tool_result(
                "write_file",
                {"path": str(target), "content": "never written"},
                str(self.root),
                emit,
                srv.TurnControl(),
            )

        self.assertIn("disk is full", result)
        self.assertFalse(target.exists())
        self.assertEqual(_no_matching_tmp_files(self.root, "brand-new.txt"), [])
        self.assertEqual([e for e in events if e.get("kind") == "fileChange"], [])

    def test_successful_write_is_exact_with_no_temp_left(self):
        target = self.root / "written.txt"
        events, emit = self._emit_collector()

        result = srv.local_tool_result(
            "write_file",
            {"path": str(target), "content": "exact content"},
            str(self.root),
            emit,
            srv.TurnControl(),
        )

        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(target.read_text(encoding="utf-8"), "exact content")
        self.assertEqual(_no_matching_tmp_files(self.root, "written.txt"), [])
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"],
            events,
        )
        self.assertTrue(events, "a successful write must emit a fileChange event")

    def test_successful_write_executable_true_sets_the_executable_bits(self):
        target = self.root / "script.sh"
        events, emit = self._emit_collector()
        control = srv.TurnControl()
        control.visible_prompt = srv.LOCAL_TOOL_CONFIRMATION_PHRASE

        result = srv.local_tool_result(
            "write_file",
            {
                "path": str(target),
                "content": "#!/bin/sh\necho hi\n",
                "executable": True,
            },
            str(self.root),
            emit,
            control,
        )

        self.assertTrue(result.startswith("OK:"))
        self.assertTrue(os.stat(target).st_mode & 0o111)
        self.assertEqual(_no_matching_tmp_files(self.root, "script.sh"), [])

    def test_enospc_at_executable_chmod_leaves_target_and_mode_unchanged(
        self,
    ):
        target = self.root / "existing-script.sh"
        target.write_text("original script contents", encoding="utf-8")
        original_mode = os.stat(target).st_mode & 0o777
        events, emit = self._emit_collector()
        control = srv.TurnControl()
        control.visible_prompt = srv.LOCAL_TOOL_CONFIRMATION_PHRASE

        with mock.patch(
            "os.chmod", side_effect=_enospc_chmod_once_for_crews_tmp()
        ):
            result = srv.local_tool_result(
                "write_file",
                {
                    "path": str(target),
                    "content": "this must never land",
                    "executable": True,
                },
                str(self.root),
                emit,
                control,
            )

        self.assertIn("ERROR:", result)
        self.assertIn("disk is full", result)
        self.assertNotIn("Traceback", result)
        self.assertNotIn(".tmp", result)
        self.assertEqual(
            target.read_text(encoding="utf-8"), "original script contents"
        )
        self.assertEqual(os.stat(target).st_mode & 0o777, original_mode)
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"], []
        )
        self.assertEqual(
            _no_matching_tmp_files(self.root, "existing-script.sh"), []
        )

    def test_enospc_at_fsync_leaves_target_unchanged(self):
        target = self.root / "fsync-existing.txt"
        target.write_text("kept exactly as-is", encoding="utf-8")
        events, emit = self._emit_collector()

        with mock.patch("os.fsync", side_effect=_enospc_fsync_once()):
            result = srv.local_tool_result(
                "write_file",
                {"path": str(target), "content": "must never land either"},
                str(self.root),
                emit,
                srv.TurnControl(),
            )

        self.assertIn("ERROR:", result)
        self.assertIn("disk is full", result)
        self.assertNotIn("Traceback", result)
        self.assertNotIn(".tmp", result)
        self.assertEqual(target.read_text(encoding="utf-8"), "kept exactly as-is")
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"], []
        )
        self.assertEqual(_no_matching_tmp_files(self.root, "fsync-existing.txt"), [])


class LocalToolEditFileIsDiskFullSafe(DiskFullSafetyBase):
    def _emit_collector(self):
        events = []
        return events, events.append

    def test_enospc_returns_the_plain_disk_full_result_and_leaves_target_unchanged(
        self,
    ):
        target = self.root / "editable.txt"
        target.write_text("keep this line unique-anchor exactly", encoding="utf-8")
        events, emit = self._emit_collector()

        with mock.patch(
            "os.replace", side_effect=_enospc_replace_once_for(target)
        ):
            result = srv.local_tool_result(
                "edit_file",
                {
                    "path": str(target),
                    "old_text": "unique-anchor",
                    "new_text": "must-not-appear",
                },
                str(self.root),
                emit,
                srv.TurnControl(),
            )

        self.assertIn("ERROR:", result)
        self.assertIn("disk is full", result)
        self.assertNotIn("Traceback", result)
        self.assertNotIn(".tmp", result)
        self.assertEqual(
            target.read_text(encoding="utf-8"),
            "keep this line unique-anchor exactly",
        )
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"], []
        )
        self.assertEqual(_no_matching_tmp_files(self.root, "editable.txt"), [])

    def test_successful_edit_replaces_the_exact_single_match(self):
        target = self.root / "edit-ok.txt"
        target.write_text("before unique-anchor after", encoding="utf-8")
        events, emit = self._emit_collector()

        result = srv.local_tool_result(
            "edit_file",
            {
                "path": str(target),
                "old_text": "unique-anchor",
                "new_text": "replaced",
            },
            str(self.root),
            emit,
            srv.TurnControl(),
        )

        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(target.read_text(encoding="utf-8"), "before replaced after")
        self.assertEqual(_no_matching_tmp_files(self.root, "edit-ok.txt"), [])
        self.assertTrue(events)

    def test_editing_an_executable_script_preserves_its_exact_mode(self):
        # BUILD 38: edit_file used to replace the target with a fresh
        # 0644 temp file, silently dropping an existing 0755 script's
        # executable bit on every successful edit.
        target = self.root / "script.sh"
        target.write_text("#!/bin/sh\necho unique-anchor\n", encoding="utf-8")
        os.chmod(target, 0o755)
        events, emit = self._emit_collector()

        result = srv.local_tool_result(
            "edit_file",
            {
                "path": str(target),
                "old_text": "unique-anchor",
                "new_text": "replaced",
            },
            str(self.root),
            emit,
            srv.TurnControl(),
        )

        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(
            target.read_text(encoding="utf-8"), "#!/bin/sh\necho replaced\n"
        )
        self.assertEqual(stat.S_IMODE(os.stat(target).st_mode), 0o755)
        self.assertEqual(_no_matching_tmp_files(self.root, "script.sh"), [])

    def test_editing_a_non_executable_file_preserves_its_exact_mode(self):
        # Preservation must be exact, not "make everything executable" --
        # an ordinary 0640 file must stay non-executable after an edit.
        target = self.root / "config.ini"
        target.write_text("value=unique-anchor\n", encoding="utf-8")
        os.chmod(target, 0o640)
        events, emit = self._emit_collector()

        result = srv.local_tool_result(
            "edit_file",
            {
                "path": str(target),
                "old_text": "unique-anchor",
                "new_text": "replaced",
            },
            str(self.root),
            emit,
            srv.TurnControl(),
        )

        self.assertTrue(result.startswith("OK:"))
        self.assertEqual(target.read_text(encoding="utf-8"), "value=replaced\n")
        self.assertEqual(stat.S_IMODE(os.stat(target).st_mode), 0o640)
        self.assertEqual(_no_matching_tmp_files(self.root, "config.ini"), [])

    def test_enospc_at_mode_preservation_chmod_leaves_target_and_mode_unchanged(
        self,
    ):
        target = self.root / "mode-preserve.sh"
        target.write_text("#!/bin/sh\necho unique-anchor\n", encoding="utf-8")
        os.chmod(target, 0o750)
        original_mode = stat.S_IMODE(os.stat(target).st_mode)
        events, emit = self._emit_collector()

        with mock.patch(
            "os.chmod", side_effect=_enospc_chmod_once_for_crews_tmp()
        ):
            result = srv.local_tool_result(
                "edit_file",
                {
                    "path": str(target),
                    "old_text": "unique-anchor",
                    "new_text": "must-not-appear",
                },
                str(self.root),
                emit,
                srv.TurnControl(),
            )

        self.assertIn("ERROR:", result)
        self.assertIn("disk is full", result)
        self.assertNotIn("Traceback", result)
        self.assertNotIn(".tmp", result)
        self.assertEqual(
            target.read_text(encoding="utf-8"), "#!/bin/sh\necho unique-anchor\n"
        )
        self.assertEqual(stat.S_IMODE(os.stat(target).st_mode), original_mode)
        self.assertEqual(
            [e for e in events if e.get("kind") == "fileChange"], []
        )
        self.assertEqual(_no_matching_tmp_files(self.root, "mode-preserve.sh"), [])


if __name__ == "__main__":
    unittest.main()
