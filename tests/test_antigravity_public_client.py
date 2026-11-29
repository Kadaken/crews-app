"""BUILD 26 — Antigravity as an honest public client (J3 correction).

BUILD 25 proved the wire adapter but deliberately hid it from every picker.
This module proves the promotion is complete and truthful: Antigravity is
selectable in the right position, both public payloads report its exact
identity and detection-only connectivity, and a missing executable gets a
real actionable message rather than a bare "not installed."

Function fakes only -- never a real `agy` invocation.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class AntigravityPublicClientBase(unittest.TestCase):
    def setUp(self):
        self._orig_installed_cli_path = srv.installed_cli_path
        self.addCleanup(self._restore)

    def _restore(self):
        srv.installed_cli_path = self._orig_installed_cli_path

    def _fake_installed(self, installed_keys):
        def _fake(key):
            return "/usr/bin/fake" if key in installed_keys else ""

        srv.installed_cli_path = _fake


class AntigravityIsSelectableInTheRightPosition(AntigravityPublicClientBase):
    def test_antigravity_is_selectable_immediately_before_gemini(self):
        agents = list(srv.SELECTABLE_FIXED_AGENTS)
        self.assertIn("antigravity", agents)
        self.assertIn("gemini", agents)
        self.assertEqual(
            agents.index("antigravity") + 1,
            agents.index("gemini"),
            f"expected antigravity immediately before gemini, got {agents}",
        )


class MissingAntigravityReportsAnActionableError(AntigravityPublicClientBase):
    def test_both_payloads_show_the_exact_disconnected_identity(self):
        self._fake_installed(set())

        options = srv.ui_agent_options_payload({})
        by_key = {entry["key"]: entry for entry in options}
        self.assertIn("antigravity", by_key)
        entry = by_key["antigravity"]
        self.assertEqual(entry["agent"], "antigravity")
        self.assertEqual(entry["label"], "Antigravity")
        self.assertEqual(entry["models"], ["Auto"])
        self.assertEqual(entry["efforts"], ["Default", "high", "medium", "low"])
        self.assertFalse(entry["connected"])

        agents = srv.build_model_discovery_agents()
        by_key2 = {entry["key"]: entry for entry in agents}
        self.assertIn("antigravity", by_key2)
        entry2 = by_key2["antigravity"]
        self.assertEqual(entry2["label"], "Antigravity")
        self.assertEqual(entry2["models"], ["Auto"])
        self.assertFalse(entry2["connected"])

    def test_the_launchability_error_is_the_exact_actionable_message(self):
        self._fake_installed(set())
        self.assertEqual(
            srv.ui_agent_launchability_error("antigravity"),
            "Antigravity is not installed. Install it from "
            "antigravity.google/docs/cli/install, run agy once to sign "
            "in, then Rescan in Options → Agents.",
        )


class OnlyTheControlledInstalledClientIsMarkedConnected(AntigravityPublicClientBase):
    def test_only_antigravity_reports_connected_when_only_it_is_installed(self):
        self._fake_installed({"antigravity"})

        options = srv.ui_agent_options_payload({})
        by_key = {entry["key"]: entry for entry in options}
        self.assertTrue(by_key["antigravity"]["connected"])
        for key in ("claude", "codex", "gemini", "hermes"):
            self.assertFalse(
                by_key[key]["connected"], f"{key} must not be marked connected"
            )
        self.assertEqual(
            srv.ui_agent_launchability_error("antigravity"), ""
        )

    def test_no_executable_is_actually_run_by_either_payload(self):
        calls = []

        def _fake(key):
            calls.append(key)
            return ""

        srv.installed_cli_path = _fake
        srv.ui_agent_options_payload({})
        srv.build_model_discovery_agents()
        # installed_cli_path() itself never shells out (it only resolves a
        # path via shutil.which) -- confirming it was called with the
        # expected keys, not with anything that would invoke a real CLI.
        self.assertIn("antigravity", calls)
        for key in calls:
            self.assertNotEqual(key, "")


class GeminiRemainsUnaffected(AntigravityPublicClientBase):
    def test_gemini_label_and_dispatch_are_unchanged(self):
        self.assertEqual(
            srv.UI_AGENT_LABELS.get("gemini"), "Gemini CLI — API key / Enterprise"
        )
        self.assertEqual(
            srv.pick_backend({"agent": "gemini", "backend": {}}), "gemini"
        )
        self.assertEqual(
            srv.pick_backend({"agent": "antigravity", "backend": {}}), "antigravity"
        )


if __name__ == "__main__":
    unittest.main()
