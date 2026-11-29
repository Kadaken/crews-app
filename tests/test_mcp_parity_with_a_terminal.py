"""An Crews session gets the MCP servers a terminal session gets.

Measured 2026-09-03 on this machine. A plain `claude -p` in a scratch folder
saw NINE servers. The same CLI launched by Crews saw ONE.

The cause was `--strict-mcp-config`. It exists so the curated list is the ONLY
list -- which is how the codex MCP, which hangs Claude's startup handshake, was
kept out. But strict also discards every claude.ai account connector: those are
fetched from the account and appear in no file on this machine, so a curated
file can never contain them. Declaring them by URL does not work either -- they
come back needing authentication, with no tools.

So strict is gone, and what must NOT load is said by name in Claude's own
per-project settings instead. Verified after the change: seven servers in this
project (six connectors plus Crews's own batch tools), with codex and the two
heavy game toolkits correctly absent.
"""
import json
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class StrictIsGone(unittest.TestCase):
    def test_no_launch_passes_strict_any_more(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            source = fh.read()
        self.assertNotIn('"--strict-mcp-config"', source)
        self.assertIn('command += ["--mcp-config", mcp_config]', source)

    def test_the_reason_is_written_down_where_it_will_be_read(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            source = fh.read()
        self.assertIn("claude.ai account connector", source)


class WhatMustNotLoadIsNamed(unittest.TestCase):
    def test_the_hanging_server_is_still_kept_out(self):
        # The whole reason strict was there. It must survive its removal.
        self.assertIn("codex", srv.CLAUDE_MCP_DENYLIST)
        disabled = srv.claude_mcp_servers_to_disable(
            "/tmp", {"crews-batch": {}}
        )
        available = srv.claude_mcp_servers_available_for_cwd("/tmp")
        if "codex" in available:
            self.assertIn("codex", disabled)

    def test_nothing_is_kept_and_disabled_at_once(self):
        # A name in both places is a contradiction, and which wins is the
        # client's business, not ours.
        keeping = {"godot": {}, "crews-batch": {}}
        disabled = srv.claude_mcp_servers_to_disable("/tmp", keeping)
        self.assertFalse(set(disabled) & set(keeping))

    def test_a_connector_is_never_disabled_because_it_is_in_no_file(self):
        # claude.ai connectors come from the account. They cannot appear in
        # the list of things read out of ~/.claude.json, so they cannot be
        # switched off by accident.
        available = srv.claude_mcp_servers_available_for_cwd("/tmp")
        self.assertFalse([n for n in available if n.startswith("claude.ai")])

    def test_the_exclusions_are_per_project_not_global(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            source = fh.read()
        self.assertIn('project["disabledMcpServers"] = wanted', source)

    def test_taking_something_away_is_not_gated_on_safe_mode(self):
        # The trust patch beside it is, and rightly: that GRANTS something.
        # This takes away, and the first thing it takes away is the server
        # that hangs the handshake.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        start = source.index("def apply_claude_mcp_exclusions(")
        block = source[start : start + 1400]
        self.assertNotIn("if safe_permissions_enabled():", block)


class TheSessionRelaunchesWhenItsToolsChange(unittest.TestCase):
    def test_the_config_path_changes_with_the_set(self):
        # The resident process' launch signature is the command line, so the
        # PATH has to change or a switch flipped in the Tools panel would not
        # reach a session that is already running. Before, only a scope change
        # did.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("fingerprint = hashlib.sha256(", source)
        self.assertIn('f".{scope}.{fingerprint}.json"', source)

    def test_old_config_files_do_not_pile_up(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("def _prune_stale_mcp_configs(", source)


class ScopeStillHolds(unittest.TestCase):
    """The heavy toolkits still only load where they are used. Godot ships
    ~200 tools; a trading chat must not carry them."""

    def test_a_game_project_keeps_its_toolkit(self):
        game = tempfile.mkdtemp(prefix="crews-scope-")
        with open(os.path.join(game, "project.godot"), "w") as handle:
            handle.write("[application]\n")
        self.assertEqual(srv.claude_mcp_scope_for_cwd(game), "game")
        self.assertTrue(srv.mcp_server_allowed_for_scope("godot", "game"))

    def test_an_ordinary_project_does_not(self):
        plain = tempfile.mkdtemp(prefix="crews-scope-")
        self.assertEqual(srv.claude_mcp_scope_for_cwd(plain), "lean")
        self.assertFalse(srv.mcp_server_allowed_for_scope("godot", "lean"))


if __name__ == "__main__":
    unittest.main()
