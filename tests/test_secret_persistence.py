"""BUILD 13 (I2/I4): every remaining Crews-owned conversation-derived record
must redact known credentials before it reaches disk, without mutating the
live data a turn still needs to complete.

Covers the global session store, its list/trim caches, worker jobs, every
generated HANDOFF.md/TRANSCRIPT.md, oversized work-item overflow files,
generated/shared AGENT_STATE.md (both the automatic model-driven delta and
the manual /project/memory editor route), and RELAY_LOG entries written
through /relay/log/write.

Never asserts that a live in-memory prompt loses its credential -- the
provider still needs the original value for the active turn. The disk copy
is the boundary this file proves.
"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class FakeHandler:
    """Buffer-backed handler for calling a POST_HANDLERS entry directly with
    an already-parsed request dict -- no raw HTTP body needed."""

    def __init__(self):
        self.responses = []

    def _json(self, status, payload):
        self.responses.append((status, payload))

    @property
    def status(self):
        return self.responses[-1][0]

    @property
    def payload(self):
        return self.responses[-1][1]


class SecretPersistenceTests(unittest.TestCase):
    CREDENTIAL = "synthetic-saved-key-not-sk-shaped-persistence-999"

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(self._tempdir.cleanup)
        root = Path(self._tempdir.name)

        self.config_dir = root / "config"
        self.config_dir.mkdir()
        self.sessions_dir = root / "sessions"
        self.sessions_dir.mkdir()
        self.project = root / "Example Project"
        self.project.mkdir()

        # Every module-level path this build touches, saved for exact
        # restoration -- including CONFIG_DIR itself, since
        # artifact_session_dir() derives from it directly.
        self._saved_globals = {
            "CONFIG_DIR": server.CONFIG_DIR,
            "CONFIG_FILE": server.CONFIG_FILE,
            "DEBUG_LOG_FILE": server.DEBUG_LOG_FILE,
            "SESS_DIR": server.SESS_DIR,
            "WORKER_JOBS_PATH": server.WORKER_JOBS_PATH,
            "SESSION_LIST_CACHE_FILE": server.SESSION_LIST_CACHE_FILE,
            "SESSION_TRIM_CACHE_FILE": server.SESSION_TRIM_CACHE_FILE,
            "KEYS_STORE_FILE": server.KEYS_STORE_FILE,
            "KEYS_EXPORT_FILE": server.KEYS_EXPORT_FILE,
            "BRIDGE_TOKEN_FILE": server.BRIDGE_TOKEN_FILE,
        }
        self._saved_bridge_auth_token = server._BRIDGE_AUTH_TOKEN
        self._saved_session_list_cache = dict(server._SESSION_LIST_CACHE)
        self._saved_session_trim_disk = server._SESSION_TRIM_DISK

        server.CONFIG_DIR = str(self.config_dir)
        server.CONFIG_FILE = str(self.config_dir / "config.json")
        server.DEBUG_LOG_FILE = str(self.config_dir / "debug.jsonl")
        server.SESS_DIR = str(self.sessions_dir)
        server.WORKER_JOBS_PATH = str(self.config_dir / "worker-jobs.json")
        server.SESSION_LIST_CACHE_FILE = str(self.config_dir / "session-list.json")
        server.SESSION_TRIM_CACHE_FILE = str(
            self.config_dir / "session-summaries.json"
        )
        server.KEYS_STORE_FILE = str(self.config_dir / "keys.json")
        server.KEYS_EXPORT_FILE = str(self.config_dir / "keys_list.md")
        server.BRIDGE_TOKEN_FILE = str(self.config_dir / "bridge-token-unused")
        server._BRIDGE_AUTH_TOKEN = None
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_TRIM_DISK = {}

        server.save_json(
            server.KEYS_STORE_FILE,
            {
                "schema": 1,
                "keys": [
                    {"service": "Example", "name": "Saved", "value": self.CREDENTIAL}
                ],
            },
        )

        self._register_project()
        self._session_ids = set()

    def tearDown(self):
        with server.DELETED_SESSION_IDS_LOCK:
            server.DELETED_SESSION_IDS.difference_update(self._session_ids)
        for name, value in self._saved_globals.items():
            setattr(server, name, value)
        server._BRIDGE_AUTH_TOKEN = self._saved_bridge_auth_token
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_LIST_CACHE.update(self._saved_session_list_cache)
        server._SESSION_TRIM_DISK = self._saved_session_trim_disk

    def _register_project(self):
        metadata = self.project / server.PROJECT_REGISTRY_DIRNAME
        metadata.mkdir(exist_ok=True)
        server.save_json(
            str(metadata / server.PROJECT_REGISTRY_FILENAME),
            {"id": "example-project", "root": str(self.project)},
        )
        return metadata

    def _session(self, session_id, **values):
        self._session_ids.add(session_id)
        session = {
            "id": session_id,
            "title": "Example Project work",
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
                    "items": [
                        {
                            "type": "userMessage",
                            "content": f"use {self.CREDENTIAL} to sign in",
                        },
                        {
                            "type": "agentMessage",
                            "text": f"Sent {self.CREDENTIAL} onward",
                        },
                    ],
                }
            ],
        }
        session.update(values)
        return session

    # -- shared helper primitive assertions (supplementary) -----------------

    def test_save_private_record_helpers_preserve_shape_and_never_mutate(self):
        value = {
            "keep": 1234,
            "none": None,
            "flag": True,
            "nested": {"credential": self.CREDENTIAL, "list": [self.CREDENTIAL, 5]},
        }
        original = json.loads(json.dumps(value))
        path = os.path.join(self.config_dir, "primitive.json")
        server.save_private_record_json(path, value)
        self.assertEqual(value, original, "input value was mutated")
        with open(path, encoding="utf-8") as handle:
            written = json.load(handle)
        self.assertNotIn(self.CREDENTIAL, json.dumps(written))
        self.assertEqual(written["keep"], 1234)
        self.assertIsNone(written["none"])
        self.assertIs(written["flag"], True)
        self.assertEqual(written["nested"]["list"][1], 5)

        text_path = os.path.join(self.config_dir, "primitive.md")
        original_text = f"line one\ncredential {self.CREDENTIAL}\nline three"
        server.save_private_record_text(text_path, original_text)
        with open(text_path, encoding="utf-8") as handle:
            written_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, written_text)
        self.assertIn("<redacted>", written_text)
        self.assertIn("line one", written_text)
        self.assertIn("line three", written_text)

    # -- global session store, caches, worker jobs ---------------------------

    def test_global_session_and_caches_redact_without_mutating_live_session(self):
        session = self._session("global-record")
        original_session_snapshot = json.dumps(session)

        server.save_session(session)

        # The live in-memory session must still carry the raw credential --
        # only the disk copy is redacted.
        self.assertEqual(json.dumps(session), original_session_snapshot)
        self.assertIn(self.CREDENTIAL, json.dumps(session))

        with open(server.session_path(session["id"]), encoding="utf-8") as handle:
            global_record_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, global_record_text)
        self.assertIn("<redacted>", global_record_text)

        # _persist_session_list()
        server._persist_session_list(
            "active", (1, 2), [{"id": session["id"], "prompt": self.CREDENTIAL}]
        )
        with open(server.SESSION_LIST_CACHE_FILE, encoding="utf-8") as handle:
            list_cache_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, list_cache_text)
        self.assertIn("<redacted>", list_cache_text)

        # _remember_trimmed_session()
        record = {"id": session["id"], "prompt": self.CREDENTIAL}
        server._remember_trimmed_session(
            server.session_path(session["id"]), "stamp-1", record
        )
        self.assertIn(self.CREDENTIAL, json.dumps(record), "the live record was mutated")
        with open(server.SESSION_TRIM_CACHE_FILE, encoding="utf-8") as handle:
            trim_cache_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, trim_cache_text)
        self.assertIn("<redacted>", trim_cache_text)

        # save_worker_jobs()
        job = {
            "id": "job-1",
            "kind": "background",
            "source_session_id": session["id"],
            "title": f"do it with {self.CREDENTIAL}",
            "status": "completed",
            "created_at": "2026-07-15T10:00:00-04:00",
        }
        returned = server.save_worker_jobs([job])
        self.assertIn(self.CREDENTIAL, json.dumps(returned), "the returned job list was redacted")
        with open(server.WORKER_JOBS_PATH, encoding="utf-8") as handle:
            worker_jobs_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, worker_jobs_text)
        self.assertIn("<redacted>", worker_jobs_text)

    # -- handoff, transcript, worker, overflow -------------------------------

    def test_handoff_transcript_worker_and_overflow_records_redact(self):
        session = self._session("handoff-record")
        server.save_session(session)
        # Re-load the persisted (redacted) copy back into a fresh dict so the
        # rest of this test exercises the real disk-backed session, then
        # restore the credential in a SEPARATE in-memory object to drive the
        # generator functions directly -- mirroring what a live turn holds.
        live_session = self._session("handoff-record")

        original_snapshot = json.dumps(live_session)

        transcript_path = server.write_verbatim_transcript(live_session)
        self.assertEqual(json.dumps(live_session), original_snapshot)
        with open(transcript_path, encoding="utf-8") as handle:
            transcript_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, transcript_text)
        self.assertIn("<redacted>", transcript_text)

        handoff_path = server.stage_handoff(live_session, force=True)
        # stage_handoff() legitimately annotates the live session with
        # bookkeeping fields (handoff_stage_ready, etc.) -- that is expected
        # live-turn state, not a credential mutation. What must hold is that
        # the credential itself is still present, unredacted, in memory.
        self.assertIn(self.CREDENTIAL, json.dumps(live_session))
        self.assertNotIn("<redacted>", json.dumps(live_session))
        with open(handoff_path, encoding="utf-8") as handle:
            handoff_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, handoff_text)
        self.assertIn("<redacted>", handoff_text)

        # spawn_worker_session(): the fixture project is a plain (non-git)
        # temporary directory and memory_preferences.auto_update defaults to
        # "off" with no CONFIG_FILE entry, so create_worker_worktree() and
        # refresh_project_state_file() both take their documented no-op
        # fallback paths on their own -- no external worktree or model call
        # actually happens; nothing further needs patching.
        worker_source = self._session("worker-source")
        server.save_session(worker_source)
        worker_source_snapshot = json.dumps(worker_source)
        worker_session = server.spawn_worker_session(
            "worker-source", f"delegate using {self.CREDENTIAL}"
        )
        self.assertEqual(json.dumps(worker_source), worker_source_snapshot)
        worker_handoff_path = os.path.join(
            server.artifact_session_dir(worker_session["id"]), "HANDOFF.md"
        )
        with open(worker_handoff_path, encoding="utf-8") as handle:
            worker_handoff_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, worker_handoff_text)
        self.assertIn("<redacted>", worker_handoff_text)

        # spill_work_item_to_artifact()
        overflow_content = f"prefix {self.CREDENTIAL} " + ("x" * server.WORK_ITEM_HEAD_CHARS)
        stand_in = server.spill_work_item_to_artifact(
            "handoff-record", "turn-1", "tool", overflow_content
        )
        self.assertIn(
            self.CREDENTIAL, stand_in, "the returned stand-in text was redacted"
        )
        artifacts_dir = server.artifact_session_dir("handoff-record")
        overflow_files = [
            name for name in os.listdir(artifacts_dir) if name.startswith("work-output-")
        ]
        self.assertTrue(overflow_files, "no overflow artifact was written")
        with open(
            os.path.join(artifacts_dir, overflow_files[0]), encoding="utf-8"
        ) as handle:
            overflow_text = handle.read()
        self.assertNotIn(self.CREDENTIAL, overflow_text)
        self.assertIn("<redacted>", overflow_text)

    # -- shared project state and relay log ----------------------------------

    def test_shared_state_and_relay_records_redact(self):
        session = self._session("state-record")
        server.save_session(session)
        credential = self.CREDENTIAL

        # refresh_project_state_file() short-circuits entirely when
        # memory_preferences.auto_update is "off" (the default with no
        # CONFIG_FILE entry) -- enable it so the generated-delta path
        # actually runs.
        server.save_json(
            server.CONFIG_FILE,
            {
                "memory_preferences": {
                    "auto_update": "manual",
                    "update_on_handoff": True,
                }
            },
        )

        original_generate_state_delta = server.generate_state_delta

        def fake_generate_state_delta(project_label, current_status, turn_notes, date_str, model=None):
            return (
                f"Working with {credential}",
                [("PROGRESS", f"used {credential} successfully")],
            )

        server.generate_state_delta = fake_generate_state_delta
        try:
            state_path, _registry_path = server.refresh_project_state_file(
                session,
                force=True,
                reason="manual",
            )
        finally:
            server.generate_state_delta = original_generate_state_delta

        self.assertTrue(state_path and os.path.isfile(state_path))
        with open(state_path, encoding="utf-8") as handle:
            state_text = handle.read()
        self.assertNotIn(credential, state_text)
        self.assertIn("<redacted>", state_text)

        # /project/memory: a manual editor save with arbitrary user text.
        handler = FakeHandler()
        commands.POST_HANDLERS["/project/memory"](
            handler,
            None,
            {
                "session_id": "state-record",
                "content": f"# Notes\nremember {credential} for later\n",
            },
        )
        self.assertEqual(handler.status, 200)
        with open(state_path, encoding="utf-8") as handle:
            memory_text = handle.read()
        self.assertNotIn(credential, memory_text)
        self.assertIn("<redacted>", memory_text)
        self.assertIn("remember", memory_text)

        # /relay/log/write
        relay_handler = FakeHandler()
        commands.POST_HANDLERS["/relay/log/write"](
            relay_handler,
            None,
            {
                "root": str(self.project),
                "number": 1,
                "from_role": "architect",
                "text": f"Use {credential} to continue the build.",
            },
        )
        self.assertEqual(relay_handler.status, 200)
        relay_path = os.path.join(
            str(self.project), relay_handler.payload["path"].replace("/", os.sep)
        )
        with open(relay_path, encoding="utf-8") as handle:
            relay_text = handle.read()
        self.assertNotIn(credential, relay_text)
        self.assertIn("<redacted>", relay_text)
        self.assertIn("continue the build", relay_text)

    # -- final disk scan ------------------------------------------------------

    def test_isolated_crews_owned_record_scan_has_zero_hits(self):
        credential = self.CREDENTIAL

        session = self._session("scan-record")
        server.save_session(session)
        live_session = self._session("scan-record")
        server.write_verbatim_transcript(live_session)
        server.stage_handoff(live_session, force=True)

        worker_source = self._session("scan-worker-source")
        server.save_session(worker_source)
        server.spawn_worker_session("scan-worker-source", f"delegate using {credential}")

        server.spill_work_item_to_artifact(
            "scan-record",
            "turn-1",
            "tool",
            f"prefix {credential} " + ("x" * server.WORK_ITEM_HEAD_CHARS),
        )

        server.save_worker_jobs(
            [
                {
                    "id": "scan-job-1",
                    "kind": "background",
                    "source_session_id": "scan-record",
                    "title": f"do it with {credential}",
                    "status": "completed",
                    "created_at": "2026-07-15T10:00:00-04:00",
                }
            ]
        )
        server._persist_session_list(
            "active", (1, 2), [{"id": "scan-record", "prompt": credential}]
        )
        server._remember_trimmed_session(
            server.session_path("scan-record"),
            "stamp-scan",
            {"id": "scan-record", "prompt": credential},
        )

        server.save_json(
            server.CONFIG_FILE,
            {
                "memory_preferences": {
                    "auto_update": "manual",
                    "update_on_handoff": True,
                }
            },
        )
        original_generate_state_delta = server.generate_state_delta
        server.generate_state_delta = (
            lambda project_label, current_status, turn_notes, date_str, model=None: (
                f"Working with {credential}",
                [("PROGRESS", f"used {credential} successfully")],
            )
        )
        try:
            server.refresh_project_state_file(session, force=True, reason="manual")
        finally:
            server.generate_state_delta = original_generate_state_delta

        relay_handler = FakeHandler()
        commands.POST_HANDLERS["/relay/log/write"](
            relay_handler,
            None,
            {
                "root": str(self.project),
                "number": 2,
                "from_role": "builder",
                "text": f"Handing back with {credential}.",
            },
        )

        excluded = {
            os.path.abspath(server.KEYS_STORE_FILE),
            os.path.abspath(server.KEYS_EXPORT_FILE),
            os.path.abspath(server.BRIDGE_TOKEN_FILE),
        }
        scan_roots = [self.config_dir, self.project]
        hits = []
        for scan_root in scan_roots:
            for dirpath, _dirnames, filenames in os.walk(scan_root):
                for name in filenames:
                    path = os.path.join(dirpath, name)
                    if os.path.abspath(path) in excluded:
                        continue
                    try:
                        with open(path, encoding="utf-8", errors="ignore") as handle:
                            text = handle.read()
                    except OSError:
                        continue
                    if credential in text:
                        hits.append(os.path.relpath(path, scan_root))
        self.assertEqual(hits, [], f"credential found in: {hits}")


if __name__ == "__main__":
    unittest.main()
