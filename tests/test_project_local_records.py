import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402


class ProjectLocalRecordTests(unittest.TestCase):
    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self._tempdir.name)
        self.project = self.root / "Example Project"
        self.project.mkdir()
        (self.project / "project.godot").write_text("[application]\n", encoding="utf-8")
        self.sessions = self.root / "global-sessions"
        self.sessions.mkdir()

        self._old_config_file = server.CONFIG_FILE
        self._old_debug_log_file = server.DEBUG_LOG_FILE
        self._old_sess_dir = server.SESS_DIR
        server.CONFIG_FILE = str(self.root / "config.json")
        server.DEBUG_LOG_FILE = str(self.root / "debug.jsonl")
        server.SESS_DIR = str(self.sessions)
        self._session_ids = set()

    def tearDown(self):
        with server.DELETED_SESSION_IDS_LOCK:
            server.DELETED_SESSION_IDS.difference_update(self._session_ids)
        server.CONFIG_FILE = self._old_config_file
        server.DEBUG_LOG_FILE = self._old_debug_log_file
        server.SESS_DIR = self._old_sess_dir
        self._tempdir.cleanup()

    def _register_project(self):
        metadata = self.project / server.PROJECT_REGISTRY_DIRNAME
        metadata.mkdir(exist_ok=True)
        server.save_json(
            str(metadata / server.PROJECT_REGISTRY_FILENAME),
            {"id": "example-project", "root": str(self.project)},
        )
        return metadata

    def _session(self, session_id="codex-terminal:record-1", **values):
        self._session_ids.add(session_id)
        session = {
            "id": session_id,
            "title": "Example Project terminal work",
            "agent": "codex",
            "origin": "codex-terminal",
            "cwd": str(self.project),
            "project_root": str(self.project),
            "created_at": "2026-07-15T10:00:00-04:00",
            "updated_at": "2026-07-15T10:05:00-04:00",
            "backend": {"model": "gpt-5"},
            "turns": [
                {
                    "id": "turn-1",
                    "status": "completed",
                    "items": [{"type": "agentMessage", "text": "Complete output"}],
                }
            ],
        }
        session.update(values)
        return session

    def _record_paths(self, session):
        key = server.project_record_session_key(session["id"])
        metadata = self.project / server.PROJECT_REGISTRY_DIRNAME
        chats = metadata / server.PROJECT_RECORD_CHATS_DIRNAME
        handoff_dir = metadata / server.PROJECT_RECORD_HANDOFFS_DIRNAME / key
        return {
            "key": key,
            "metadata": metadata,
            "chats": chats,
            "session": chats / f"{key}.json",
            "source": chats / f"{key}.source.jsonl",
            "handoff_dir": handoff_dir,
            "handoff": handoff_dir / "HANDOFF.md",
            "gitignore": metadata / ".gitignore",
        }

    def test_registered_save_mirrors_complete_session_handoff_and_native_source(self):
        self._register_project()
        handoff_source = self.root / "global-artifacts" / "HANDOFF.md"
        handoff_source.parent.mkdir()
        handoff_source.write_text("# Continue Example Project\n", encoding="utf-8")
        native_source = self.root / "native" / "rollout.jsonl"
        native_source.parent.mkdir()
        native_source.write_text('{"type":"message","text":"first"}\n', encoding="utf-8")
        session = self._session(
            source_path=str(native_source),
            handoff_stage_artifact=str(handoff_source),
            handoff_artifact=str(self.root / "missing-handoff.md"),
        )

        server.save_session(session)

        paths = self._record_paths(session)
        # Ask where the session lives rather than guessing the file name: a
        # session id may contain a colon, which Windows cannot put in a file
        # name, so the name on disk is not always the id.
        global_record = json.loads(
            Path(server.session_path(session["id"])).read_text(encoding="utf-8")
        )
        mirrored_record = json.loads(paths["session"].read_text(encoding="utf-8"))
        self.assertEqual(mirrored_record, global_record)
        self.assertEqual(
            mirrored_record["handoff_stage_artifact"], str(handoff_source)
        )
        self.assertEqual(paths["handoff"].read_text(encoding="utf-8"), "# Continue Example Project\n")
        self.assertEqual(paths["source"].read_bytes(), native_source.read_bytes())
        gitignore_lines = {
            line.strip()
            for line in paths["gitignore"].read_text(encoding="utf-8").splitlines()
        }
        self.assertIn("*", gitignore_lines)

        # Windows has no owner-only permission bit: asking for one changes
        # nothing but a read-only flag, so there is no mode here to assert on.
        # Privacy there is the folder's access list, set by restrict_dir_to_owner.
        # What must hold on BOTH systems is that the mirror actually exists.
        for directory in (
            paths["metadata"],
            paths["chats"],
            paths["handoff_dir"].parent,
            paths["handoff_dir"],
        ):
            self.assertTrue(directory.is_dir())
            if os.name != "nt":
                self.assertEqual(directory.stat().st_mode & 0o777, 0o700)
        for path in (
            paths["session"],
            paths["source"],
            paths["handoff"],
            paths["gitignore"],
        ):
            self.assertTrue(path.is_file())
            if os.name != "nt":
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)

        source_inode = paths["source"].stat().st_ino
        server.save_session(session)
        self.assertEqual(paths["source"].stat().st_ino, source_inode)

        native_source.write_text(
            '{"type":"message","text":"first"}\n'
            '{"type":"message","text":"second"}\n',
            encoding="utf-8",
        )
        server.save_session(session)
        self.assertEqual(paths["source"].read_bytes(), native_source.read_bytes())

        session["handoff_stage_artifact"] = str(paths["handoff"])
        server.save_session(session)
        self.assertEqual(paths["handoff"].read_text(encoding="utf-8"), "# Continue Example Project\n")

    def test_only_registered_or_explicit_matching_project_chats_are_mirrored(self):
        ordinary = self._session("ordinary-terminal")
        server.save_session(ordinary)
        self.assertTrue((self.sessions / "ordinary-terminal.json").is_file())
        self.assertFalse(
            (self.project / server.PROJECT_REGISTRY_DIRNAME).exists()
        )

        explicit = self._session(
            "explicit-project-chat",
            project_chat=True,
        )
        server.save_session(explicit)
        self.assertTrue(self._record_paths(explicit)["session"].is_file())

        mismatched = self._session(
            "mismatched-project-chat",
            project_chat=True,
            project_root=str(self.root / "different-project"),
        )
        server.save_session(mismatched)
        self.assertFalse(self._record_paths(mismatched)["session"].is_file())

    def test_mirror_uses_the_post_merge_authoritative_payload(self):
        self._register_project()
        session = self._session("rename-race")
        server.save_session(session)
        stale = server.load_session(session["id"])
        current = dict(stale)
        current.update(
            {
                "title": "User-renamed Example Project",
                "preview": "User-renamed Example Project",
                "user_renamed": True,
                "updated_at": "2026-07-15T10:06:00-04:00",
            }
        )
        server.save_json(str(self.sessions / "rename-race.json"), current)
        stale["updated_at"] = "2026-07-15T10:07:00-04:00"
        stale["turns"].append({"id": "turn-2", "status": "completed", "items": []})

        server.save_session(stale)

        global_record = server.load_session(session["id"])
        mirrored_record = json.loads(
            self._record_paths(session)["session"].read_text(encoding="utf-8")
        )
        self.assertEqual(mirrored_record, global_record)
        self.assertEqual(mirrored_record["title"], "User-renamed Example Project")
        self.assertEqual(mirrored_record["turns"][-1]["id"], "turn-2")

    def test_explicit_stored_root_wins_over_heuristic_duplicate_name_inference(self):
        self._register_project()
        duplicate = self.root / "duplicate" / "Example Project"
        duplicate.mkdir(parents=True)
        duplicate_metadata = duplicate / server.PROJECT_REGISTRY_DIRNAME
        duplicate_metadata.mkdir()
        server.save_json(
            str(duplicate_metadata / server.PROJECT_REGISTRY_FILENAME),
            {"id": "duplicate", "root": str(duplicate)},
        )
        session = self._session("explicit-root")

        with mock.patch.object(
            server,
            "infer_project_root",
            return_value=str(duplicate),
        ) as infer:
            summary = server.ui_session_summary(session)
            server.save_session(session)

        infer.assert_not_called()
        self.assertEqual(summary["project_root"], str(self.project.resolve()))
        self.assertTrue(self._record_paths(session)["session"].is_file())
        duplicate_key = server.project_record_session_key(session["id"])
        self.assertFalse(
            (
                duplicate_metadata
                / server.PROJECT_RECORD_CHATS_DIRNAME
                / f"{duplicate_key}.json"
            ).exists()
        )

    def test_terminal_cwd_controls_mirror_and_summary_despite_matching_title(self):
        self._register_project()
        cwd_project = self.root / "Terminal Workspace"
        cwd_project.mkdir()
        (cwd_project / "project.godot").write_text(
            "[application]\n",
            encoding="utf-8",
        )
        cwd_metadata = cwd_project / server.PROJECT_REGISTRY_DIRNAME
        cwd_metadata.mkdir()
        server.save_json(
            str(cwd_metadata / server.PROJECT_REGISTRY_FILENAME),
            {"project_id": "terminal-workspace", "root": str(cwd_project)},
        )
        session = self._session(
            "terminal-cwd-wins",
            title="Example Project",
            cwd=str(cwd_project),
            project_root="",
        )

        with mock.patch.object(
            server,
            "infer_project_root",
            return_value=str(self.project),
        ) as infer:
            summary = server.ui_session_summary(session)
            server.save_session(session)

        infer.assert_not_called()
        self.assertEqual(summary["project_root"], str(cwd_project.resolve()))
        key = server.project_record_session_key(session["id"])
        cwd_mirror = (
            cwd_metadata
            / server.PROJECT_RECORD_CHATS_DIRNAME
            / f"{key}.json"
        )
        title_match_mirror = (
            self.project
            / server.PROJECT_REGISTRY_DIRNAME
            / server.PROJECT_RECORD_CHATS_DIRNAME
            / f"{key}.json"
        )
        self.assertTrue(cwd_mirror.is_file())
        self.assertFalse(title_match_mirror.exists())

    def test_symlinked_record_directories_are_refused_without_losing_global_save(self):
        external_metadata = self.root / "external-metadata"
        external_metadata.mkdir()
        server.save_json(
            str(external_metadata / server.PROJECT_REGISTRY_FILENAME),
            {"id": "unsafe", "root": str(self.project)},
        )
        (self.project / server.PROJECT_REGISTRY_DIRNAME).symlink_to(
            external_metadata,
            target_is_directory=True,
        )
        session = self._session("symlinked-metadata", project_chat=True)

        server.save_session(session)

        self.assertTrue((self.sessions / "symlinked-metadata.json").is_file())
        self.assertFalse((external_metadata / "chats").exists())

    def test_symlinked_chats_parent_is_refused_without_losing_global_save(self):
        metadata = self._register_project()
        external_chats = self.root / "external-chats"
        external_chats.mkdir()
        (metadata / server.PROJECT_RECORD_CHATS_DIRNAME).symlink_to(
            external_chats,
            target_is_directory=True,
        )
        session = self._session("symlinked-chats")

        server.save_session(session)

        self.assertTrue((self.sessions / "symlinked-chats.json").is_file())
        self.assertEqual(list(external_chats.iterdir()), [])

    def test_project_mirrors_redact_known_credentials_and_stay_git_ignored(self):
        # BUILD 12 (I2/I4): the highest-risk Crews-owned copy sits inside the
        # user's own project and can be committed and pushed. A saved-key
        # value (not a recognizable sk-... shape, to prove the loaded-literal
        # path, not just the regex) must never reach any of the three
        # project-local mirrors, and the whole metadata folder must be
        # invisible to Git by default.
        metadata = self._register_project()
        subprocess.run(["git", "init", "-q"], cwd=str(self.project), check=True)

        credential = "synthetic-saved-key-not-sk-shaped-777"

        old_keys_store = server.KEYS_STORE_FILE
        old_keys_export = server.KEYS_EXPORT_FILE
        old_bridge_token_file = server.BRIDGE_TOKEN_FILE
        old_bridge_auth_token = server._BRIDGE_AUTH_TOKEN
        server.KEYS_STORE_FILE = str(self.root / "keys.json")
        server.KEYS_EXPORT_FILE = str(self.root / "keys_list.md")
        server.BRIDGE_TOKEN_FILE = str(self.root / "bridge-token-unused")
        server._BRIDGE_AUTH_TOKEN = None
        server.save_json(
            server.KEYS_STORE_FILE,
            {
                "schema": 1,
                "keys": [
                    {"service": "Example", "name": "Saved", "value": credential}
                ],
            },
        )

        try:
            handoff_source = self.root / "global-artifacts" / "HANDOFF.md"
            handoff_source.parent.mkdir()
            handoff_source.write_text(
                f"# Continue\ncredential: {credential}\n", encoding="utf-8"
            )
            native_source = self.root / "native" / "rollout.jsonl"
            native_source.parent.mkdir()
            native_source.write_text(
                json.dumps({"type": "message", "text": f"key is {credential}"})
                + "\n",
                encoding="utf-8",
            )
            session = self._session(
                "credential-mirror",
                source_path=str(native_source),
                handoff_stage_artifact=str(handoff_source),
                turns=[
                    {
                        "id": "turn-1",
                        "status": "completed",
                        "prompt": f"use {credential} to sign in",
                        "items": [
                            {
                                "type": "agentMessage",
                                "text": f"Sent {credential} onward",
                            }
                        ],
                    }
                ],
            )

            server.save_session(session)

            # The live in-memory session dict passed by the caller must never
            # be redacted in place -- only the mirror copy is.
            live_text = json.dumps(session)
            self.assertIn(credential, live_text)
            self.assertNotIn("<redacted>", live_text)

            paths = self._record_paths(session)

            mirrored_session_text = paths["session"].read_text(encoding="utf-8")
            self.assertNotIn(credential, mirrored_session_text)
            self.assertIn("<redacted>", mirrored_session_text)

            mirrored_handoff_text = paths["handoff"].read_text(encoding="utf-8")
            self.assertNotIn(credential, mirrored_handoff_text)
            self.assertIn("<redacted>", mirrored_handoff_text)

            mirrored_source_text = paths["source"].read_text(encoding="utf-8")
            self.assertNotIn(credential, mirrored_source_text)
            self.assertIn("<redacted>", mirrored_source_text)

            # Provider-owned originals are byte-for-byte untouched.
            self.assertIn(credential, handoff_source.read_text(encoding="utf-8"))
            self.assertIn(credential, native_source.read_text(encoding="utf-8"))

            for path in (paths["session"], paths["handoff"], paths["source"]):
                self.assertTrue(path.is_file())
                if os.name != "nt":
                    self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            for directory in (
                paths["metadata"],
                paths["chats"],
                paths["handoff_dir"],
            ):
                if os.name != "nt":
                    self.assertEqual(directory.stat().st_mode & 0o777, 0o700)

            # Only the text-copy mirrors (handoff, native source) have a
            # no-op-on-unchanged contract; the session JSON mirror always
            # rewrites via save_json(), same as before this build.
            handoff_inode = paths["handoff"].stat().st_ino
            source_inode = paths["source"].stat().st_ino
            server.save_session(session)
            self.assertEqual(paths["handoff"].stat().st_ino, handoff_inode)
            self.assertEqual(paths["source"].stat().st_ino, source_inode)

            # Scoped to the Crews metadata folder: setUp's own
            # project.godot fixture file is the user's real project content
            # and is correctly untracked/unignored, not Crews's concern.
            status = subprocess.run(
                ["git", "status", "--short", "--", server.PROJECT_REGISTRY_DIRNAME],
                cwd=str(self.project),
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertEqual(status.stdout.strip(), "")

            for tracked in (
                metadata / server.PROJECT_REGISTRY_FILENAME,
                paths["gitignore"],
                paths["session"],
                paths["handoff"],
                paths["source"],
            ):
                check = subprocess.run(
                    ["git", "check-ignore", "-q", str(tracked)],
                    cwd=str(self.project),
                )
                self.assertEqual(check.returncode, 0, f"not git-ignored: {tracked}")
        finally:
            server.KEYS_STORE_FILE = old_keys_store
            server.KEYS_EXPORT_FILE = old_keys_export
            server.BRIDGE_TOKEN_FILE = old_bridge_token_file
            server._BRIDGE_AUTH_TOKEN = old_bridge_auth_token

    def test_delete_removes_only_the_session_mirror(self):
        metadata = self._register_project()
        source = self.root / "native" / "session.jsonl"
        source.parent.mkdir()
        source.write_text('{"message":"keep globally until delete"}\n', encoding="utf-8")
        handoff = self.root / "global-artifacts" / "HANDOFF.md"
        handoff.parent.mkdir()
        handoff.write_text("# Handoff\n", encoding="utf-8")
        session = self._session(
            "delete-records",
            source_path=str(source),
            handoff_artifact=str(handoff),
        )
        server.save_session(session)
        paths = self._record_paths(session)
        unrelated = paths["chats"] / "unrelated.json"
        unrelated.write_text("{}\n", encoding="utf-8")

        server.ui_delete_session(session["id"])

        self.assertFalse((self.sessions / "delete-records.json").exists())
        self.assertFalse(paths["session"].exists())
        self.assertFalse(paths["source"].exists())
        self.assertFalse(paths["handoff_dir"].exists())
        self.assertTrue(unrelated.is_file())
        self.assertTrue(metadata.is_dir())
        self.assertTrue((metadata / server.PROJECT_REGISTRY_FILENAME).is_file())
        self.assertTrue(paths["gitignore"].is_file())


if __name__ == "__main__":
    unittest.main()
