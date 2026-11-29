"""BUILD 32 (L4), corrected — preserve and report corrupt durable state.

A malformed CONFIG_FILE used to be silently replaced by defaults, and its
exact bytes destroyed the moment any ordinary save happened next. A
malformed SESS_DIR/*.json session record used to be silently omitted from
every session list forever, with no report. This module proves the fix:
the exact malformed bytes always survive, either untouched at their
original path (preservation failed) or moved byte-for-byte into one
private, non-.json recovery copy (preservation succeeded); every valid
peer keeps working; and the app-visible warning is honest, path-free, and
never claims a copy that doesn't actually exist on disk.

Corrected from the rejected `b1833ff`: the read, health judgment,
recovery-name calculation, and rename all now happen under one held lock
(_quarantine_if_unhealthy), so a concurrent legitimate save or manual
repair can never be swept into a recovery copy named from stale bytes.
"Healthy" is now a structural definition (a dict for config; a dict with
a non-empty "id" for a session), not merely "syntactically valid JSON" --
covering `[]`, `null`, a bare string, a number, and (for a session) `{}`
or a blank id. Both the session-list scan (load_session_record) and a
direct conversation open (load_session) share the exact same validator
and preservation call.
"""
import io
import json
import os
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

MALFORMED_CONFIG_BYTES = b'{"broken": tru SENTINEL_CONFIG_BYTES_9f2a not json}'
MALFORMED_SESSION_BYTES = b'{"id": "bad", broke SENTINEL_SESSION_BYTES_7c31'

# Structurally invalid but syntactically valid JSON -- BUILD 32's blind spot.
STRUCTURAL_CONFIG_PAYLOADS = [
    ("empty-list", b"[]"),
    ("null", b"null"),
    ("string", b'"just a string, not an object"'),
    ("number", b"42"),
]
STRUCTURAL_SESSION_PAYLOADS = [
    ("empty-object", b"{}"),
    ("blank-id", b'{"id": ""}'),
    ("empty-list", b"[]"),
    ("null", b"null"),
    ("string", b'"just a string, not an object"'),
]


class CorruptStateRecoveryTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.config_dir = self.root / "config"
        self.config_dir.mkdir()
        self.sess_dir = self.config_dir / "sessions"
        self.sess_dir.mkdir()

        self._patched = {
            "CONFIG_DIR": str(self.config_dir),
            "CONFIG_FILE": str(self.config_dir / "config.json"),
            "SESS_DIR": str(self.sess_dir),
            "SESSION_LIST_CACHE_FILE": str(self.config_dir / "session-list.json"),
        }
        self._originals = {name: getattr(srv, name) for name in self._patched}
        for name, value in self._patched.items():
            setattr(srv, name, value)
        self.addCleanup(self._restore)

        self._clear_in_memory_state()

    def _restore(self):
        for name, value in self._originals.items():
            setattr(srv, name, value)
        self._clear_in_memory_state()

    def _clear_in_memory_state(self):
        with srv._SESSION_LIST_CACHE_LOCK:
            srv._SESSION_LIST_CACHE.clear()
        with srv._SESSION_RECORD_CACHE_LOCK:
            srv._SESSION_RECORD_CACHE.clear()
        with srv._MALFORMED_LIVE_PATHS_LOCK:
            srv._MALFORMED_LIVE_PATHS.clear()

    def _config_recovery_files(self):
        return list(self.config_dir.glob(f"config.json{srv.CORRUPT_RECOVERY_MARKER}*"))

    def _session_recovery_files(self, stem):
        return list(self.sess_dir.glob(f"{stem}.json{srv.CORRUPT_RECOVERY_MARKER}*"))

    def _assert_no_leaked_content(self, warning):
        self.assertNotIn(str(self.root), warning)
        self.assertNotIn(os.path.expanduser("~"), warning)
        self.assertNotIn("SENTINEL", warning)
        self.assertNotIn("Expecting", warning)
        self.assertNotIn("json.decoder", warning)
        self.assertNotIn(".json", warning)
        self.assertNotIn("/", warning)

    # -- (1) config: destructive today, preserved and survived after -----

    def test_malformed_config_preserved_exactly_once_and_survives_a_later_save(
        self,
    ):
        Path(srv.CONFIG_FILE).write_bytes(MALFORMED_CONFIG_BYTES)

        # Today's baseline, unconditionally still true: a bare load silently
        # defaults with no report at all. This is the destructive tolerance
        # this build must add a preservation step ahead of, not remove.
        self.assertEqual(srv.load_json(srv.CONFIG_FILE, {}), {})
        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), MALFORMED_CONFIG_BYTES)

        outcome = srv.check_config_for_corruption()
        self.assertEqual(outcome, "preserved")

        recovery = self._config_recovery_files()
        self.assertEqual(len(recovery), 1)
        self.assertEqual(recovery[0].read_bytes(), MALFORMED_CONFIG_BYTES)
        self.assertFalse(Path(srv.CONFIG_FILE).exists())

        # An ordinary workspace save creates a SEPARATE, valid config.
        srv.ui_save_workspace_state_payload({"tabs": [], "active_index": 0})
        self.assertTrue(Path(srv.CONFIG_FILE).exists())
        fresh = srv.load_json(srv.CONFIG_FILE, None)
        self.assertIsInstance(fresh, dict)

        # The recovery copy is untouched by that later save.
        self.assertEqual(recovery[0].read_bytes(), MALFORMED_CONFIG_BYTES)

    # -- (1b) structurally invalid (but syntactically valid) config -------

    def test_structurally_invalid_config_preserved_and_app_state_stays_clean(
        self,
    ):
        for label, payload in STRUCTURAL_CONFIG_PAYLOADS:
            with self.subTest(label=label):
                self._clear_in_memory_state()
                for stale in self._config_recovery_files():
                    stale.unlink()
                Path(srv.CONFIG_FILE).write_bytes(payload)

                outcome = srv.check_config_for_corruption()
                self.assertEqual(outcome, "preserved")

                recovery = self._config_recovery_files()
                self.assertEqual(len(recovery), 1)
                self.assertEqual(recovery[0].read_bytes(), payload)
                self.assertFalse(Path(srv.CONFIG_FILE).exists())

                # /app-state's own logic: config detection already ran, so
                # this reads clean defaults and returns a normal dict --
                # never an AttributeError from .get() on a list/None/str/int.
                state = srv.ui_app_state_payload()
                self.assertIsInstance(state, dict)
                self.assertIsInstance(state.get("agent_options"), list)

                # A later normal config save doesn't touch the recovery copy.
                srv.ui_save_workspace_state_payload(
                    {"tabs": [], "active_index": 0}
                )
                self.assertEqual(recovery[0].read_bytes(), payload)

    # -- (2) session: preserved once, peers unaffected, new saves work ----

    def test_malformed_session_preserved_once_peers_listed_new_session_savable(
        self,
    ):
        bad_path = self.sess_dir / "bad-session.json"
        bad_path.write_bytes(MALFORMED_SESSION_BYTES)
        good = {
            "id": "good-session",
            "title": "Good",
            "agent": "claude",
            "cwd": "/tmp",
            "turns": [],
            "user_created": True,
        }
        srv.save_json(str(self.sess_dir / "good-session.json"), good)

        sessions = srv.ui_list_sessions_payload(scope="all")
        ids = {row.get("id") for row in sessions if isinstance(row, dict)}
        self.assertIn("good-session", ids)

        self.assertFalse(bad_path.exists())
        recovery = self._session_recovery_files("bad-session")
        self.assertEqual(len(recovery), 1)
        self.assertEqual(recovery[0].read_bytes(), MALFORMED_SESSION_BYTES)

        srv.save_json(
            str(self.sess_dir / "new-session.json"),
            {"id": "new-session", "turns": [], "user_created": True},
        )
        self.assertTrue((self.sess_dir / "new-session.json").exists())

    # -- (2b) structurally invalid (but syntactically valid) sessions -----

    def test_structurally_invalid_sessions_preserved_reported_peers_unaffected(
        self,
    ):
        good = {
            "id": "good-session",
            "title": "Good",
            "agent": "claude",
            "cwd": "/tmp",
            "turns": [],
            "user_created": True,
        }
        srv.save_json(str(self.sess_dir / "good-session.json"), good)

        for label, payload in STRUCTURAL_SESSION_PAYLOADS:
            with self.subTest(label=label):
                self._clear_in_memory_state()
                stem = f"structural-{label}"
                for stale in self._session_recovery_files(stem):
                    stale.unlink()
                bad_path = self.sess_dir / f"{stem}.json"
                bad_path.write_bytes(payload)

                sessions = srv.ui_list_sessions_payload(scope="all")
                ids = {
                    row.get("id") for row in sessions if isinstance(row, dict)
                }
                self.assertIn("good-session", ids)
                self.assertNotIn(stem, ids)

                self.assertFalse(bad_path.exists())
                recovery = self._session_recovery_files(stem)
                self.assertEqual(len(recovery), 1)
                self.assertEqual(recovery[0].read_bytes(), payload)

                self.assertTrue(
                    any(
                        "recovery" in w or "damaged" in w
                        for w in srv.corrupt_state_warning_summary()
                    )
                )

    # -- (2c) a direct open (load_session) of a damaged record ------------

    def test_direct_load_session_raises_clean_domain_error_after_preservation(
        self,
    ):
        good = {
            "id": "peer-session",
            "title": "Peer",
            "agent": "claude",
            "cwd": "/tmp",
            "turns": [],
            "user_created": True,
        }
        srv.save_json(str(self.sess_dir / "peer-session.json"), good)
        srv.save_json(
            str(self.sess_dir / "damaged-session.json"),
            {"id": "damaged-session", "turns": [], "user_created": True},
        )

        sessions_before = srv.ui_list_sessions_payload(scope="all")
        self.assertTrue(
            any(
                isinstance(row, dict) and row.get("id") == "damaged-session"
                for row in sessions_before
            )
        )

        # The file is replaced with invalid bytes after the session was
        # already listed once (as any real edited-on-disk corruption would
        # be), then opened directly -- the code path a click on the chat
        # actually runs, not the list scan.
        Path(self.sess_dir / "damaged-session.json").write_bytes(
            MALFORMED_SESSION_BYTES
        )

        with self.assertRaises(srv.SessionRecordDamaged) as ctx:
            srv.load_session("damaged-session")
        message = str(ctx.exception)
        self._assert_no_leaked_content(message)
        self.assertNotIn("Expecting value", message)

        recovery = self._session_recovery_files("damaged-session")
        self.assertEqual(len(recovery), 1)
        self.assertEqual(recovery[0].read_bytes(), MALFORMED_SESSION_BYTES)
        self.assertFalse((self.sess_dir / "damaged-session.json").exists())

        # No session was silently recreated at that path.
        self.assertFalse((self.sess_dir / "damaged-session.json").exists())

        # The peer is completely unaffected and still opens normally.
        self.assertEqual(srv.load_session("peer-session").get("id"), "peer-session")

        warnings = srv.corrupt_state_warning_summary()
        self.assertTrue(any("recovery" in w for w in warnings))

    # -- (3) repeated / concurrent reads create no duplicate copies -------

    def test_repeated_and_concurrent_detection_creates_no_duplicate_copies(
        self,
    ):
        bad_path = self.sess_dir / "flaky.json"
        bad_path.write_bytes(MALFORMED_SESSION_BYTES)

        results = []
        results_lock = threading.Lock()
        barrier = threading.Barrier(4)

        def attempt():
            barrier.wait()
            _value, outcome = srv._quarantine_if_unhealthy(
                str(bad_path),
                srv._locked_arbitrary_json_path(str(bad_path)),
                srv._session_is_healthy,
            )
            with results_lock:
                results.append(outcome)

        threads = [threading.Thread(target=attempt) for _ in range(4)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        # Exactly one thread does the rename; by the time any other thread
        # gets the lock the file is already gone, so it correctly reads as
        # "nothing here" (None) rather than fabricating a second copy --
        # either outcome ("already_preserved" or None, if it lost the race
        # entirely) is a legitimate "did nothing" result. What matters is
        # exactly one preservation, never more.
        self.assertEqual(results.count("preserved"), 1)
        self.assertEqual(
            results.count("already_preserved") + results.count(None), 3
        )
        recovery = self._session_recovery_files("flaky")
        self.assertEqual(len(recovery), 1)
        self.assertEqual(recovery[0].read_bytes(), MALFORMED_SESSION_BYTES)

        # A later, separate call against the (now-missing) original path
        # finds nothing left to quarantine -- no second copy appears.
        _value, again = srv._quarantine_if_unhealthy(
            str(bad_path),
            srv._locked_arbitrary_json_path(str(bad_path)),
            srv._session_is_healthy,
        )
        self.assertIsNone(again)
        self.assertEqual(len(self._session_recovery_files("flaky")), 1)

    # -- (4) a concurrent VALID replacement must never be quarantined -----

    def test_deterministic_lock_order_never_quarantines_a_replacement_installed_at_lock_entry(
        self,
    ):
        # THE regression oracle for the lock-order fix -- deterministic,
        # not probabilistic. locked_config() is patched so its own
        # __enter__ is the moment a "concurrent" legitimate write lands:
        # it installs a distinct, valid replacement config the instant the
        # lock is acquired, before yielding control back to whatever code
        # is inside `with lock_cm:`.
        #
        # Against the rejected `b1833ff`, the detector read and hashed the
        # malformed bytes BEFORE ever asking for the lock, and entered the
        # lock only to perform the rename. So by the time __enter__ here
        # runs (mid-rename-attempt), the detector already has the STALE
        # malformed bytes and a recovery name computed from them; when the
        # lock's __enter__ swaps in the valid replacement, the detector's
        # subsequent os.rename() sweeps that fresh valid file into a
        # recovery copy named from the old, superseded bytes -- exactly
        # the bug. This test must fail against `b1833ff` for that reason.
        #
        # Against the corrected `ba5f65f`, check_config_for_corruption()
        # enters the lock FIRST; __enter__ installs the valid replacement;
        # only then does the detector read (seeing the valid replacement,
        # not the malformed bytes), judge it healthy, and return doing
        # nothing at all.
        malformed = MALFORMED_CONFIG_BYTES
        Path(srv.CONFIG_FILE).write_bytes(malformed)
        valid_replacement_object = {
            "recent_projects": ["/tmp/replacement"],
            "marker": "REPLACEMENT_INSTALLED_AT_LOCK_ENTRY",
        }
        valid_replacement_bytes = json.dumps(valid_replacement_object).encode(
            "utf-8"
        )

        class _ReplaceOnEnterLock:
            """Stands in for locked_config()'s returned context manager.
            __enter__ is where a real lock's caller would normally start
            doing its locked work -- here, that's where the "other writer"
            deposits its already-valid replacement."""

            def __enter__(self):
                Path(srv.CONFIG_FILE).write_bytes(valid_replacement_bytes)
                return self

            def __exit__(self, exc_type, exc, tb):
                return False

        with mock.patch(
            "crews_server.locked_config",
            return_value=_ReplaceOnEnterLock(),
        ):
            outcome = srv.check_config_for_corruption()

        self.assertIsNone(outcome)
        self.assertEqual(
            Path(srv.CONFIG_FILE).read_bytes(), valid_replacement_bytes
        )
        self.assertEqual(srv.load_json(srv.CONFIG_FILE, None), valid_replacement_object)
        self.assertEqual(self._config_recovery_files(), [])
        self.assertEqual(srv.corrupt_state_warning_summary(), [])
        self.assertFalse(srv._save_blocked_by_known_corruption(srv.CONFIG_FILE))

    def test_concurrent_valid_replacement_is_never_swept_into_a_recovery_copy(
        self,
    ):
        # An ADDITIONAL stress check, not the regression oracle (see
        # test_deterministic_lock_order_never_quarantines_a_replacement_
        # installed_at_lock_entry above for the deterministic proof). A
        # Barrier only starts both threads together; it does not force the
        # specific read-before-lock interleaving that would expose the bug,
        # so this test alone could pass a broken implementation by
        # scheduler luck. It still checks invariants that must hold under
        # locked_config()'s real, current, correct behavior.
        Path(srv.CONFIG_FILE).write_bytes(MALFORMED_CONFIG_BYTES)
        valid_payload = {"recent_projects": ["/tmp/replacement"]}

        start = threading.Barrier(2)
        errors = []

        def detector():
            start.wait()
            srv.check_config_for_corruption()

        def writer():
            start.wait()
            try:
                with srv.locked_config():
                    srv.save_json(srv.CONFIG_FILE, dict(valid_payload))
            except Exception as error:  # noqa: BLE001
                errors.append(error)

        threads = [threading.Thread(target=detector), threading.Thread(target=writer)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        self.assertEqual(errors, [])

        # Whichever ran first, the writer's valid payload is what's live
        # now (the detector never fires again on its own afterward).
        self.assertEqual(srv.load_json(srv.CONFIG_FILE, None), valid_payload)

        # If a recovery copy exists at all, it can ONLY be the original
        # malformed bytes -- never the writer's valid replacement, under
        # any interleaving.
        for recovery in self._config_recovery_files():
            self.assertEqual(recovery.read_bytes(), MALFORMED_CONFIG_BYTES)

    # -- (5) preservation failure: original exact, future saves refused --

    def test_preservation_failure_leaves_original_exact_and_blocks_future_saves(
        self,
    ):
        Path(srv.CONFIG_FILE).write_bytes(MALFORMED_CONFIG_BYTES)

        with mock.patch("os.rename", side_effect=OSError("simulated rename failure")):
            outcome = srv.check_config_for_corruption()
        self.assertEqual(outcome, "failed")

        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), MALFORMED_CONFIG_BYTES)
        self.assertEqual(self._config_recovery_files(), [])

        with self.assertRaises(RuntimeError):
            srv.save_json(srv.CONFIG_FILE, {"fresh": True})

        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), MALFORMED_CONFIG_BYTES)

    def test_preservation_failure_leaves_structural_config_exact(self):
        payload = b"[]"
        Path(srv.CONFIG_FILE).write_bytes(payload)

        with mock.patch("os.rename", side_effect=OSError("simulated rename failure")):
            outcome = srv.check_config_for_corruption()
        self.assertEqual(outcome, "failed")

        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), payload)
        with self.assertRaises(RuntimeError):
            srv.save_json(srv.CONFIG_FILE, {"fresh": True})
        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), payload)

    def test_preservation_failure_leaves_structural_session_exact(self):
        payload = b"{}"
        bad_path = self.sess_dir / "structural-fail.json"
        bad_path.write_bytes(payload)

        with mock.patch("os.rename", side_effect=OSError("simulated rename failure")):
            _value, outcome = srv._quarantine_if_unhealthy(
                str(bad_path),
                srv._locked_arbitrary_json_path(str(bad_path)),
                srv._session_is_healthy,
            )
        self.assertEqual(outcome, "failed")
        self.assertEqual(bad_path.read_bytes(), payload)
        with self.assertRaises(RuntimeError):
            srv.save_json(str(bad_path), {"id": "sneaky-overwrite"})
        self.assertEqual(bad_path.read_bytes(), payload)

    # -- (6) warning wording: correct counts, no leaked content ------------

    def test_warning_wording_counts_and_contains_no_leaked_content(self):
        self.assertEqual(srv.corrupt_state_warning_summary(), [])

        Path(srv.CONFIG_FILE).write_bytes(MALFORMED_CONFIG_BYTES)
        srv.check_config_for_corruption()

        warnings = srv.corrupt_state_warning_summary()
        self.assertEqual(len(warnings), 1)
        self.assertIn("1 recovery copy", warnings[0])
        self.assertIn("kept", warnings[0])
        self.assertIn("left alone", warnings[0])
        self._assert_no_leaked_content(warnings[0])

        bad_session = self.sess_dir / "bad.json"
        bad_session.write_bytes(MALFORMED_SESSION_BYTES)
        srv.ui_list_sessions_payload(scope="all")

        warnings_plural = srv.corrupt_state_warning_summary()
        self.assertEqual(len(warnings_plural), 1)
        self.assertIn("2 recovery copies", warnings_plural[0])
        self._assert_no_leaked_content(warnings_plural[0])

        other_bad = self.sess_dir / "other-bad.json"
        other_bad.write_bytes(b"{ not json SENTINEL_OTHER_BAD_4b21")
        with mock.patch("os.rename", side_effect=OSError("simulated")):
            srv._quarantine_if_unhealthy(
                str(other_bad),
                srv._locked_arbitrary_json_path(str(other_bad)),
                srv._session_is_healthy,
            )

        warnings_with_failure = srv.corrupt_state_warning_summary()
        self.assertEqual(len(warnings_with_failure), 2)
        self.assertTrue(
            any("could not make a recovery" in w for w in warnings_with_failure)
        )
        self.assertFalse(
            any(
                "recovered" in w or "repaired" in w or "parsed" in w
                for w in warnings_with_failure
            )
        )
        for warning in warnings_with_failure:
            self._assert_no_leaked_content(warning)

    # -- (7) missing files / permission errors / malformed cache unchanged -

    def test_missing_permission_and_malformed_cache_keep_existing_behavior(
        self,
    ):
        self.assertFalse(Path(srv.CONFIG_FILE).exists())
        self.assertIsNone(srv.check_config_for_corruption())
        self.assertEqual(srv.corrupt_state_warning_summary(), [])

        cache_path = self.config_dir / "some-disposable-cache.json"
        cache_path.write_bytes(b"not json at all SENTINEL_CACHE_1a90")
        self.assertEqual(
            srv.load_json(str(cache_path), {"default": True}), {"default": True}
        )
        self.assertTrue(cache_path.exists())
        self.assertEqual(srv.corrupt_state_warning_summary(), [])

        Path(srv.CONFIG_FILE).write_bytes(b'{"ok": true}')
        with mock.patch("builtins.open", side_effect=PermissionError("denied")):
            outcome = srv.check_config_for_corruption()
        self.assertIsNone(outcome)
        self.assertEqual(Path(srv.CONFIG_FILE).read_bytes(), b'{"ok": true}')

    # -- (8) valid 4.18-shaped state with unknown fields: never quarantined

    def test_valid_4_18_shaped_state_with_unknown_fields_is_never_quarantined(
        self,
    ):
        config_payload = {
            "recent_projects": ["/tmp/a"],
            "projects": {"a": {"root": "/tmp/a"}},
            "some_future_4_18_only_field": {"nested": True, "value": 42},
        }
        Path(srv.CONFIG_FILE).write_text(json.dumps(config_payload), encoding="utf-8")

        self.assertIsNone(srv.check_config_for_corruption())
        self.assertEqual(srv.corrupt_state_warning_summary(), [])
        self.assertEqual(srv.load_json(srv.CONFIG_FILE, {}), config_payload)

        with srv.locked_config():
            current = srv.load_json(srv.CONFIG_FILE, {}) or {}
            current["touched_by_test"] = True
            srv.save_json(srv.CONFIG_FILE, current)
        resaved = srv.load_json(srv.CONFIG_FILE, {})
        for key, value in config_payload.items():
            self.assertEqual(resaved.get(key), value)
        self.assertTrue(resaved.get("touched_by_test"))

        session_payload = {
            "id": "sess-418",
            "agent": "claude",
            "cwd": "/tmp",
            "turns": [],
            "user_created": True,
            "some_future_4_18_only_field": "kept",
        }
        session_path = self.sess_dir / "sess-418.json"
        srv.save_json(str(session_path), session_payload)

        sessions = srv.ui_list_sessions_payload(scope="all")
        self.assertTrue(
            any(
                isinstance(row, dict) and row.get("id") == "sess-418"
                for row in sessions
            )
        )
        self.assertEqual(srv.corrupt_state_warning_summary(), [])
        reloaded = srv.load_json(str(session_path), {})
        self.assertEqual(reloaded.get("some_future_4_18_only_field"), "kept")
        self.assertEqual(srv.load_session("sess-418").get("id"), "sess-418")


class RecoveryNoticeAcknowledgmentTests(unittest.TestCase):
    """BUILD 41: dismiss and durably acknowledge the preserved-recovery
    notice. The copies themselves are recovery evidence and must survive
    restarts untouched -- only a separate, private acknowledgment file
    (keyed by an opaque snapshot identity of the CURRENT inventory) may
    ever silence the notice, and only for that exact inventory."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.config_dir = self.root / "config"
        self.config_dir.mkdir()
        self.sess_dir = self.config_dir / "sessions"
        self.sess_dir.mkdir()

        self._patched = {
            "CONFIG_DIR": str(self.config_dir),
            "CONFIG_FILE": str(self.config_dir / "config.json"),
            "SESS_DIR": str(self.sess_dir),
            "SESSION_LIST_CACHE_FILE": str(self.config_dir / "session-list.json"),
            "BRIDGE_TOKEN_FILE": str(self.config_dir / "bridge-token"),
        }
        self._originals = {name: getattr(srv, name) for name in self._patched}
        for name, value in self._patched.items():
            setattr(srv, name, value)
        self._original_token = srv._BRIDGE_AUTH_TOKEN
        srv._BRIDGE_AUTH_TOKEN = None
        self.addCleanup(self._restore)
        self._clear_in_memory_state()

    def _restore(self):
        for name, value in self._originals.items():
            setattr(srv, name, value)
        srv._BRIDGE_AUTH_TOKEN = self._original_token
        self._clear_in_memory_state()

    def _clear_in_memory_state(self):
        with srv._SESSION_LIST_CACHE_LOCK:
            srv._SESSION_LIST_CACHE.clear()
        with srv._SESSION_RECORD_CACHE_LOCK:
            srv._SESSION_RECORD_CACHE.clear()
        with srv._MALFORMED_LIVE_PATHS_LOCK:
            srv._MALFORMED_LIVE_PATHS.clear()

    def _preserve_a_malformed_config(self, payload=MALFORMED_CONFIG_BYTES):
        Path(srv.CONFIG_FILE).write_bytes(payload)
        srv.check_config_for_corruption()

    def _post(self, path, body, authorized=True):
        handler = object.__new__(srv.Handler)
        raw = json.dumps(body).encode("utf-8")
        handler.path = path
        handler.headers = {"Content-Length": str(len(raw))}
        if authorized:
            handler.headers[srv.BRIDGE_AUTH_HEADER] = srv.bridge_auth_token()
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler.do_POST()
        return json.loads(handler.wfile.getvalue().decode("utf-8"))

    def _get_sessions(self):
        handler = object.__new__(srv.Handler)
        handler.path = "/sessions"
        handler.headers = {srv.BRIDGE_AUTH_HEADER: srv.bridge_auth_token()}
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler.do_GET()
        return json.loads(handler.wfile.getvalue().decode("utf-8"))

    def test_current_copy_notice_has_an_opaque_64_hex_identity(self):
        self._preserve_a_malformed_config()
        notice_id = srv.corrupt_state_recovery_notice_id()
        self.assertRegex(notice_id, r"^[0-9a-f]{64}$")
        sessions_response = self._get_sessions()
        self.assertEqual(
            sessions_response.get("corrupt_state_recovery_notice_id"), notice_id
        )

    def test_no_notice_id_when_there_is_nothing_to_show(self):
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), "")
        self.assertEqual(
            self._get_sessions().get("corrupt_state_recovery_notice_id"), ""
        )

    def test_acknowledgment_removes_the_notice_and_survives_a_fresh_disk_read(
        self,
    ):
        self._preserve_a_malformed_config()
        notice_id = srv.corrupt_state_recovery_notice_id()
        self.assertTrue(notice_id)

        result = self._post("/state/recovery/seen", {"notice_id": notice_id})
        self.assertTrue(result.get("ok"), result)

        self.assertEqual(srv.corrupt_state_recovery_notice_id(), "")
        self.assertEqual(srv.corrupt_state_warning_summary(), [])
        self.assertEqual(
            self._get_sessions().get("corrupt_state_recovery_notice_id"), ""
        )

        # Simulated fresh-process reload: nothing here is cached in memory
        # -- re-reading the acknowledgment straight from disk still holds.
        self.assertEqual(srv._acknowledged_recovery_identity(), notice_id)
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), "")

    def test_acknowledgment_never_touches_archive_bytes_or_good_live_data(
        self,
    ):
        self._preserve_a_malformed_config()
        recovery_files = self._config_recovery_files()
        self.assertEqual(len(recovery_files), 1)
        recovery_bytes_before = recovery_files[0].read_bytes()

        srv.save_json(srv.CONFIG_FILE, {"good": "live-data"})

        notice_id = srv.corrupt_state_recovery_notice_id()
        self._post("/state/recovery/seen", {"notice_id": notice_id})

        self.assertEqual(recovery_files[0].read_bytes(), recovery_bytes_before)
        self.assertEqual(srv.load_json(srv.CONFIG_FILE, {}), {"good": "live-data"})

    def test_a_new_copy_reappears_even_with_an_unchanged_count(self):
        self._preserve_a_malformed_config()
        first_id = srv.corrupt_state_recovery_notice_id()
        self._post("/state/recovery/seen", {"notice_id": first_id})
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), "")

        # Replace the single recovery copy with a DIFFERENT one -- count
        # stays at 1, but this is genuinely new, unacknowledged corruption.
        recovery_files = self._config_recovery_files()
        self.assertEqual(len(recovery_files), 1)
        recovery_files[0].unlink()
        Path(srv.CONFIG_FILE).write_bytes(
            b'{"different": tru SENTINEL_DIFFERENT_INVENTORY_1a2b}'
        )
        srv.check_config_for_corruption()

        second_id = srv.corrupt_state_recovery_notice_id()
        self.assertTrue(second_id)
        self.assertNotEqual(second_id, first_id)
        warnings = srv.corrupt_state_warning_summary()
        self.assertEqual(len(warnings), 1)

    def test_stale_or_invalid_requests_never_hide_the_current_notice(self):
        self._preserve_a_malformed_config()
        current = srv.corrupt_state_recovery_notice_id()

        invalid_shape = self._post("/state/recovery/seen", {"notice_id": "not-hex"})
        self.assertFalse(invalid_shape.get("ok"))
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), current)

        stale = self._post("/state/recovery/seen", {"notice_id": "0" * 64})
        self.assertFalse(stale.get("ok"))
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), current)
        self.assertEqual(len(srv.corrupt_state_warning_summary()), 1)

    def test_an_acknowledgment_write_failure_leaves_the_notice_visible(self):
        self._preserve_a_malformed_config()
        current = srv.corrupt_state_recovery_notice_id()

        with mock.patch(
            "crews_server.save_json", side_effect=OSError("simulated disk full")
        ):
            result = self._post("/state/recovery/seen", {"notice_id": current})
        self.assertFalse(result.get("ok"))
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), current)
        self.assertEqual(len(srv.corrupt_state_warning_summary()), 1)

    def test_unresolved_preservation_failure_stays_visible_after_acknowledging_the_copy_notice(
        self,
    ):
        self._preserve_a_malformed_config()
        current = srv.corrupt_state_recovery_notice_id()
        self._post("/state/recovery/seen", {"notice_id": current})

        other_bad = self.sess_dir / "other-bad.json"
        other_bad.write_bytes(b"{ not json SENTINEL_OTHER_BAD_9f01")
        with mock.patch("os.rename", side_effect=OSError("simulated")):
            srv._quarantine_if_unhealthy(
                str(other_bad),
                srv._locked_arbitrary_json_path(str(other_bad)),
                srv._session_is_healthy,
            )

        warnings = srv.corrupt_state_warning_summary()
        self.assertEqual(len(warnings), 1)
        self.assertIn("could not make a recovery", warnings[0])

    def test_endpoint_requires_the_normal_bridge_auth_token(self):
        self._preserve_a_malformed_config()
        current = srv.corrupt_state_recovery_notice_id()

        result = self._post(
            "/state/recovery/seen", {"notice_id": current}, authorized=False
        )
        self.assertEqual(result.get("error"), "unauthorized")
        # Rejected before ever reaching the handler -- the notice must
        # still be showing afterward.
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), current)

    # -- START 61 correction: one shared snapshot per response ----------

    def test_sessions_response_keeps_the_identity_that_belongs_to_the_displayed_inventory(
        self,
    ):
        self._preserve_a_malformed_config()
        original_snapshot = srv._corrupt_state_recovery_snapshot
        shown_identity = original_snapshot()[1]
        calls = {"count": 0}

        def _snapshot_then_new_copy():
            calls["count"] += 1
            result = original_snapshot()
            if calls["count"] == 1:
                # A second recovery copy is preserved immediately AFTER
                # this one-and-only snapshot call the response will use.
                (self.sess_dir / "new.json.corrupt-recovery-injected").write_bytes(
                    b"a second, later recovery copy"
                )
            return result

        with mock.patch.object(
            srv, "_corrupt_state_recovery_snapshot", _snapshot_then_new_copy
        ):
            response = self._get_sessions()

        self.assertEqual(calls["count"], 1, "the response must scan only once")
        self.assertIn("kept 1 recovery copy", response["corrupt_state_warnings"][0])
        self.assertEqual(
            response["corrupt_state_recovery_notice_id"], shown_identity
        )

        # The identity actually shown is now stale -- a second copy
        # genuinely exists -- so posting it must be rejected, and the
        # real, current (two-copy) notice must remain visible afterward.
        reject = self._post("/state/recovery/seen", {"notice_id": shown_identity})
        self.assertFalse(reject.get("ok"))
        real_current = srv.corrupt_state_recovery_notice_id()
        self.assertTrue(real_current)
        self.assertNotEqual(real_current, shown_identity)

    def test_acknowledged_original_then_a_new_arrival_shows_its_own_warning_and_identity_together(
        self,
    ):
        self._preserve_a_malformed_config()
        first_id = srv.corrupt_state_recovery_notice_id()
        self._post("/state/recovery/seen", {"notice_id": first_id})

        empty_response = self._get_sessions()
        self.assertEqual(empty_response.get("corrupt_state_warnings"), [])
        self.assertEqual(
            empty_response.get("corrupt_state_recovery_notice_id"), ""
        )

        # A genuinely new, unacknowledged copy arrives.
        recovery_files = self._config_recovery_files()
        recovery_files[0].unlink()
        Path(srv.CONFIG_FILE).write_bytes(
            b'{"different": tru SENTINEL_NEW_ARRIVAL_9c31}'
        )
        srv.check_config_for_corruption()

        response = self._get_sessions()
        # An empty warning list paired with a dismissible id (or the
        # reverse) would mean the two fields disagree about what is
        # actually being shown -- they must always arrive together.
        self.assertTrue(response.get("corrupt_state_recovery_notice_id"))
        self.assertEqual(len(response.get("corrupt_state_warnings")), 1)
        self.assertIn("kept 1 recovery copy", response["corrupt_state_warnings"][0])

    def test_a_vanished_entry_between_glob_and_stat_is_excluded_not_counted(self):
        self._preserve_a_malformed_config()
        recovery_files = self._config_recovery_files()
        self.assertEqual(len(recovery_files), 1)
        target_path = str(recovery_files[0])
        real_stat = os.stat

        def _vanish_the_recovery_entry(path, *args, **kwargs):
            if str(path) == target_path:
                raise FileNotFoundError(2, "No such file or directory", str(path))
            return real_stat(path, *args, **kwargs)

        with mock.patch("os.stat", side_effect=_vanish_the_recovery_entry):
            count, _identity = srv._corrupt_state_recovery_snapshot()

        self.assertEqual(count, 0)
        # This is a race in the SNAPSHOT's own accounting only -- the
        # real archive on disk is completely untouched.
        self.assertTrue(recovery_files[0].exists())

    def test_a_non_vanish_stat_failure_fails_closed_with_safe_text_and_leaves_acknowledgment_unchanged(
        self,
    ):
        self._preserve_a_malformed_config()
        good_id = srv.corrupt_state_recovery_notice_id()
        recovery_files = self._config_recovery_files()
        target_path = str(recovery_files[0])
        real_stat = os.stat

        def _permission_denied(path, *args, **kwargs):
            if str(path) == target_path:
                raise PermissionError(13, "Permission denied", str(path))
            return real_stat(path, *args, **kwargs)

        with mock.patch("os.stat", side_effect=_permission_denied):
            sessions_response = self._get_sessions()
            self.assertFalse(sessions_response.get("ok"))
            self.assertNotIn("Traceback", sessions_response.get("error", ""))
            self.assertNotIn(str(self.root), sessions_response.get("error", ""))

            ack_response = self._post(
                "/state/recovery/seen", {"notice_id": good_id}
            )
            self.assertFalse(ack_response.get("ok"))
            self.assertNotIn("Traceback", ack_response.get("error", ""))
            self.assertNotIn(str(self.root), ack_response.get("error", ""))

        # The failed attempt must never have touched the acknowledgment
        # file -- the real, good identity is still exactly what it was.
        self.assertEqual(srv._acknowledged_recovery_identity(), "")
        self.assertEqual(srv.corrupt_state_recovery_notice_id(), good_id)

    def _config_recovery_files(self):
        return list(self.config_dir.glob(f"config.json{srv.CORRUPT_RECOVERY_MARKER}*"))


if __name__ == "__main__":
    unittest.main()
