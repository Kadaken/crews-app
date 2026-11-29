"""BUILD 27 — complete the Antigravity handoff integration (Section J).

BUILD 26 correctly exposed Antigravity for onboarding and direct chats,
but it also made a connected Antigravity option visible in Delegate/
Handoff without adding "antigravity" to the backend handoff contract.
The UI offered a target that validate_handoff_plan() rejected as unknown,
and fixed/sequence handoff preferences could silently fall back to
another agent. This module proves the real handoff route -- not just the
validator helper -- accepts and preserves Antigravity correctly.

No `agy`, provider, installed app, port 8765, or real config/session tree
is used anywhere in this module.
"""
import json
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class AntigravityHandoffIntegrationBase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)

        self._orig_config_dir = srv.CONFIG_DIR
        self._orig_config_file = srv.CONFIG_FILE
        self._orig_debug_log = srv.DEBUG_LOG_FILE
        self._orig_sess_dir = srv.SESS_DIR

        srv.CONFIG_DIR = self._tmp.name
        srv.CONFIG_FILE = os.path.join(self._tmp.name, "config.json")
        srv.DEBUG_LOG_FILE = os.path.join(self._tmp.name, "debug.jsonl")
        srv.SESS_DIR = os.path.join(self._tmp.name, "sessions")
        os.makedirs(srv.SESS_DIR, exist_ok=True)

        self.project_root = os.path.join(self._tmp.name, "project")
        os.makedirs(self.project_root, exist_ok=True)

        self.addCleanup(self._restore)

    def _restore(self):
        srv.CONFIG_DIR = self._orig_config_dir
        srv.CONFIG_FILE = self._orig_config_file
        srv.DEBUG_LOG_FILE = self._orig_debug_log
        srv.SESS_DIR = self._orig_sess_dir

    def _write_config(self, config):
        with open(srv.CONFIG_FILE, "w", encoding="utf-8") as handle:
            json.dump(config, handle)

    def _source_session(self, agent="claude"):
        session = {
            "id": "source-session-1",
            "title": "Source chat",
            "agent": agent,
            "backend": {"model": "opus"},
            "cwd": self.project_root,
            "project_root": self.project_root,
            "origin": "local",
            "created_at": srv.now_iso(),
            "updated_at": srv.now_iso(),
            "turns": [],
        }
        srv.save_session(session)
        return session


class ValidateHandoffPlanAcceptsAntigravity(AntigravityHandoffIntegrationBase):
    def test_known_agent_keys_includes_antigravity(self):
        self.assertIn("antigravity", srv.known_agent_keys())

    def test_validation_does_not_reject_antigravity_as_unknown(self):
        source = self._source_session()
        state_path = os.path.join(self.project_root, srv.PROJECT_STATE_FILENAME)
        with open(state_path, "w", encoding="utf-8") as handle:
            handle.write("# Agent State\n")
        result = srv.validate_handoff_plan(
            source, "antigravity", "Continuation chat", state_path
        )
        self.assertNotIn(
            "Unknown target agent: antigravity",
            "; ".join(result["errors"]),
        )


class DefaultHandoffTargetPreservesAntigravity(AntigravityHandoffIntegrationBase):
    def test_a_fixed_preference_targeting_antigravity_is_never_replaced(self):
        self._write_config(
            {
                "handoff_preferences": {
                    "mode": "fixed",
                    "fixed_agent": "antigravity",
                    "prefer_cheap_models": True,
                }
            }
        )
        target, model, effort = srv.default_handoff_target("claude")
        self.assertEqual(target, "antigravity")
        self.assertEqual(model, "Auto")
        self.assertEqual(effort, "Default")

    def test_a_sequence_selects_antigravity_when_it_is_next(self):
        self._write_config(
            {
                "handoff_preferences": {
                    "mode": "sequence",
                    "sequence": ["claude", "antigravity", "codex"],
                    "prefer_cheap_models": True,
                }
            }
        )
        target, model, effort = srv.default_handoff_target("claude")
        self.assertEqual(target, "antigravity")
        self.assertEqual(model, "Auto")
        self.assertEqual(effort, "Default")


class TheRealDeployHandoffRouteAcceptsAntigravity(AntigravityHandoffIntegrationBase):
    def test_deploy_handoff_creates_an_antigravity_continuation(self):
        source = self._source_session(agent="claude")

        target_session = srv.deploy_handoff(
            source["id"], "antigravity", "Auto", "Default"
        )

        self.assertEqual(target_session["agent"], "antigravity")
        self.assertEqual(target_session["project_root"], self.project_root)
        self.assertEqual(target_session["cwd"], self.project_root)

        # Reload from disk -- proves the real persisted record, not just
        # the in-memory return value.
        reloaded = srv.load_session(target_session["id"])
        self.assertEqual(reloaded["agent"], "antigravity")
        self.assertEqual(reloaded["handoff_from"], source["id"])

        artifact_path = reloaded.get("handoff_artifact")
        self.assertTrue(artifact_path and os.path.isfile(artifact_path))


class UiCreateSessionUsesTheAntigravityFallbackTitle(
    AntigravityHandoffIntegrationBase
):
    def test_new_antigravity_is_the_fallback_title(self):
        session = srv.ui_create_session(
            "antigravity", "", "", self.project_root, ""
        )
        self.assertEqual(session["title"], "New Antigravity")
        self.assertEqual(session["agent"], "antigravity")


if __name__ == "__main__":
    unittest.main()
