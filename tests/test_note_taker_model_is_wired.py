"""Options > Memory > "Ollama model" and "Note taker" actually control the
per-turn note writer. Found dead in the 2026-09-08 options audit: the typed
model name was saved and never read (a hardcoded model ran every time), and
the "Deterministic uses no model" switch never touched the per-turn path
either -- only a first-time-seed path nothing calls with note_taker='ollama'
branched on it.
"""
import os
import sys
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


def _session(**overrides):
    base = {
        "id": "s1",
        "agent": "claude",
        "cwd": "/tmp",
        "context": {},
        "turns": [],
    }
    base.update(overrides)
    return base


class TheTypedModelIsUsed(unittest.TestCase):
    def test_a_chosen_model_reaches_the_delta_call(self):
        prefs = {
            "auto_update": "smart",
            "note_taker": "ollama",
            "ollama_model": "qwen2.5-coder:32b",
            "update_on_handoff": True,
        }
        seen = {}

        def fake_generate(project_label, current_status, turn_notes, date_str, model):
            seen["model"] = model
            return "", []

        with mock.patch.object(srv, "memory_preferences", return_value=prefs), \
             mock.patch.object(srv, "infer_project_root", return_value="/tmp/proj"), \
             mock.patch.object(srv, "project_state_path", return_value="/tmp/proj/AGENT_STATE.md"), \
             mock.patch("os.path.isdir", return_value=True), \
             mock.patch("os.path.isfile", return_value=False), \
             mock.patch.object(srv, "read_project_registry", return_value=("", {})), \
             mock.patch.object(srv, "ensure_project_registry", return_value=""), \
             mock.patch.object(srv, "latest_turn_notes", return_value="did a thing"), \
             mock.patch.object(srv, "generate_state_delta", side_effect=fake_generate):
            srv.refresh_project_state_file(_session(), force=True, reason="turn_complete")
        self.assertEqual(seen.get("model"), "qwen2.5-coder:32b")

    def test_an_explicit_model_argument_still_wins(self):
        # No caller currently passes one, but the override order must hold if
        # one ever does.
        prefs = {"auto_update": "smart", "note_taker": "ollama", "ollama_model": "from-prefs"}
        seen = {}

        def fake_generate(project_label, current_status, turn_notes, date_str, model):
            seen["model"] = model
            return "", []

        with mock.patch.object(srv, "memory_preferences", return_value=prefs), \
             mock.patch.object(srv, "infer_project_root", return_value="/tmp/proj"), \
             mock.patch.object(srv, "project_state_path", return_value="/tmp/proj/AGENT_STATE.md"), \
             mock.patch("os.path.isdir", return_value=True), \
             mock.patch("os.path.isfile", return_value=False), \
             mock.patch.object(srv, "read_project_registry", return_value=("", {})), \
             mock.patch.object(srv, "ensure_project_registry", return_value=""), \
             mock.patch.object(srv, "latest_turn_notes", return_value="did a thing"), \
             mock.patch.object(srv, "generate_state_delta", side_effect=fake_generate):
            srv.refresh_project_state_file(
                _session(), force=True, model="explicit-wins", reason="turn_complete"
            )
        self.assertEqual(seen.get("model"), "explicit-wins")

    def test_the_default_matches_what_has_actually_always_run(self):
        # Not qwen3:8b -- that constant belongs to a different, unreached code
        # path. This is the model refresh_project_state_file has hardcoded
        # since before this preference existed.
        self.assertEqual(srv.DEFAULT_MEMORY_PREFERENCES["ollama_model"], srv.STATE_WRITER_MODEL)


class DeterministicMeansNoModel(unittest.TestCase):
    def test_fallback_mode_never_calls_ollama(self):
        prefs = {"auto_update": "smart", "note_taker": "fallback", "ollama_model": "whatever"}
        called = []

        with mock.patch.object(srv, "memory_preferences", return_value=prefs), \
             mock.patch.object(srv, "infer_project_root", return_value="/tmp/proj"), \
             mock.patch.object(srv, "project_state_path", return_value="/tmp/proj/AGENT_STATE.md"), \
             mock.patch("os.path.isdir", return_value=True), \
             mock.patch("os.path.isfile", return_value=False), \
             mock.patch.object(srv, "read_project_registry", return_value=("", {})), \
             mock.patch.object(srv, "ensure_project_registry", return_value=""), \
             mock.patch.object(srv, "latest_turn_notes", return_value="did a thing"), \
             mock.patch.object(srv, "generate_state_delta", side_effect=lambda *a: called.append(1)), \
             mock.patch.object(srv, "append_debug_event") as debug_event:
            srv.refresh_project_state_file(_session(), force=True, reason="turn_complete")
        self.assertEqual(called, [])
        # And it says WHY, not the generic "no delta" message that would read
        # as a model failure rather than a deliberate choice.
        reasons = [c.kwargs.get("detail", "") for c in debug_event.call_args_list]
        self.assertTrue(any("deterministic" in r for r in reasons), reasons)


if __name__ == "__main__":
    unittest.main()
