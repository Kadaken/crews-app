"""BUILD 61: every Claude and Codex turn Crews starts carries a hard 200k
auto-compact cap. An owner value may only lower it.

These capture what the production launch paths really hand to the child:
the Claude subprocess environment (ClaudeStreamSession, fresh and resumed)
and the Codex argv (stream_codex, fresh and resumed).
"""
import json
import os
import sys
import tempfile
import unittest
import unittest.mock
from threading import Event

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

CLAUDE_KEY = "CLAUDE_CODE_AUTO_COMPACT_WINDOW"


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.config = os.path.join(self.tmp.name, "config.json")
        self.set_owner(None)
        env = {k: v for k, v in os.environ.items() if k != CLAUDE_KEY}
        p = unittest.mock.patch.dict(os.environ, env, clear=True)
        p.start()
        self.addCleanup(p.stop)
        c = unittest.mock.patch.object(srv, "CONFIG_FILE", self.config)
        c.start()
        self.addCleanup(c.stop)

    def set_owner(self, value):
        data = {} if value is None else {"auto_compact_limit": value}
        with open(self.config, "w") as handle:
            json.dump(data, handle)

    def claude_env(self, resume):
        captured = {}

        class Proc:
            stdin = stdout = None
            stderr = iter(())

            def poll(self):
                return 0

        def fake_popen(cmd, **kwargs):
            captured["env"] = kwargs.get("env")
            return Proc()

        with unittest.mock.patch.object(srv.subprocess, "Popen", fake_popen):
            srv.ClaudeStreamSession(["claude", "-p"], "/tmp", "uuid-1", resume, "wb1")
        return captured["env"]

    def codex_argv(self, thread_id):
        captured = {}

        class Control:
            cancel = Event()
            session_id = "t"

            def set_process(self, process):
                pass

        class Proc:
            stdout = []
            returncode = 0

            def wait(self):
                pass

        def fake_run(command, cwd, control):
            captured["argv"] = list(command)
            return Proc()

        session = {"id": "s1", "cwd": "/tmp", "backend": {"thread_id": thread_id}}
        patches = [
            unittest.mock.patch.object(srv, "run_process", fake_run),
            unittest.mock.patch.object(srv, "codex_launch_cwd", return_value="/tmp"),
            unittest.mock.patch.object(srv, "auto_update_codex_before_turn", return_value={}),
            unittest.mock.patch.object(srv, "codex_thread_rollout_bytes", return_value=0),
            unittest.mock.patch.object(srv, "maybe_emit_unsafe_permissions_notice"),
            unittest.mock.patch.object(srv, "disabled_mcp_servers", return_value={}),
            unittest.mock.patch.object(srv, "safe_permissions_enabled", return_value=False),
            unittest.mock.patch.object(srv, "codex_sandbox_mode", return_value="workspace-write"),
            unittest.mock.patch.object(srv, "codex_live_usage_from_rollout_tail", return_value=None),
            unittest.mock.patch.object(srv, "emit_usage"),
            unittest.mock.patch.object(srv, "update_context"),
            unittest.mock.patch.object(srv, "update_codex_context_from_rollout"),
            unittest.mock.patch.object(srv, "codex_turn_usage_delta", return_value=({}, {})),
            unittest.mock.patch.object(srv, "codex_thread_rollout_path", return_value=""),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        try:
            srv.stream_codex(session, "hi", "gpt-5.5", lambda e: None, Control())
        except Exception:
            pass
        return captured["argv"]

    @staticmethod
    def codex_limit(argv):
        prefix = "model_auto_compact_token_limit="
        found = [argv[i + 1] for i, a in enumerate(argv[:-1]) if a == "-c" and argv[i + 1].startswith(prefix)]
        return found


class Claude(Base):
    def test_fresh_turn_gets_the_200k_cap(self):
        self.assertEqual(self.claude_env(False).get(CLAUDE_KEY), "200000")

    def test_resumed_turn_keeps_the_cap(self):
        self.assertEqual(self.claude_env(True).get(CLAUDE_KEY), "200000")

    def test_lower_owner_value_reaches_claude(self):
        self.set_owner(120000)
        self.assertEqual(self.claude_env(False).get(CLAUDE_KEY), "120000")
        self.assertEqual(self.claude_env(True).get(CLAUDE_KEY), "120000")

    def test_bad_values_resolve_to_200k(self):
        for bad in ("abc", 0, -5, 200001, 900000, "", None, True, 1.5):
            self.set_owner(bad)
            self.assertEqual(self.claude_env(False).get(CLAUDE_KEY), "200000", bad)

    def test_an_inherited_higher_value_cannot_raise_it(self):
        os.environ[CLAUDE_KEY] = "900000"
        self.assertEqual(self.claude_env(False).get(CLAUDE_KEY), "200000")


class Codex(Base):
    def test_fresh_turn_gets_the_200k_cap(self):
        argv = self.codex_argv("")
        self.assertEqual(self.codex_limit(argv), ["model_auto_compact_token_limit=200000"])

    def test_resumed_turn_keeps_the_cap_before_resume(self):
        argv = self.codex_argv("thread-abc")
        self.assertIn("resume", argv)
        self.assertEqual(self.codex_limit(argv), ["model_auto_compact_token_limit=200000"])
        self.assertLess(
            argv.index("model_auto_compact_token_limit=200000"), argv.index("resume")
        )

    def test_lower_owner_value_reaches_codex(self):
        self.set_owner(90000)
        for thread in ("", "thread-abc"):
            self.assertEqual(
                self.codex_limit(self.codex_argv(thread)),
                ["model_auto_compact_token_limit=90000"],
            )

    def test_bad_values_resolve_to_200k(self):
        for bad in ("abc", 0, -5, 200001, "", None, True):
            self.set_owner(bad)
            self.assertEqual(
                self.codex_limit(self.codex_argv("")),
                ["model_auto_compact_token_limit=200000"],
                bad,
            )


class Delegate(Base):
    """delegate_agent starts the CLIs through subprocess.run; it must be capped too."""

    def delegate(self, agent):
        captured = {}

        class Done:
            returncode = 0
            stdout = "ok"

        def fake_run(command, **kwargs):
            captured["argv"] = list(command)
            captured["env"] = kwargs.get("env")
            return Done()

        patches = [
            unittest.mock.patch.object(srv.subprocess, "run", fake_run),
            unittest.mock.patch.object(srv.shutil, "which", return_value="/usr/bin/x"),
            unittest.mock.patch.object(srv, "local_tool_policy_error", return_value=""),
            unittest.mock.patch.object(srv, "protected_local_path_error", return_value=""),
            unittest.mock.patch.object(srv, "protected_command_reason", return_value=""),
            unittest.mock.patch.object(srv, "maybe_emit_unsafe_permissions_notice"),
            unittest.mock.patch.object(srv, "maybe_emit_claude_trust_preflight"),
            unittest.mock.patch.object(srv, "safe_permissions_enabled", return_value=False),
            unittest.mock.patch.object(srv, "codex_sandbox_mode", return_value="workspace-write"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        srv.local_tool_result(
            "delegate_agent",
            {"agent": agent, "prompt": "do it", "cwd": "/tmp"},
            "/tmp",
            lambda e: None,
            type("C", (), {"cancel": Event(), "session_id": "t"})(),
        )
        return captured

    def test_delegated_claude_gets_the_cap(self):
        self.assertEqual(self.delegate("claude")["env"].get(CLAUDE_KEY), "200000")

    def test_delegated_claude_owner_value_and_bad_values(self):
        self.set_owner(70000)
        self.assertEqual(self.delegate("claude")["env"].get(CLAUDE_KEY), "70000")
        self.set_owner(999999)
        self.assertEqual(self.delegate("claude")["env"].get(CLAUDE_KEY), "200000")

    def test_delegated_claude_inherited_higher_value_rejected(self):
        os.environ[CLAUDE_KEY] = "900000"
        self.assertEqual(self.delegate("claude")["env"].get(CLAUDE_KEY), "200000")

    def test_delegated_codex_gets_one_cap_before_the_prompt(self):
        argv = self.delegate("codex")["argv"]
        self.assertEqual(self.codex_limit(argv), ["model_auto_compact_token_limit=200000"])
        self.assertLess(argv.index("model_auto_compact_token_limit=200000"), argv.index("do it"))

    def test_delegated_codex_owner_value_and_bad_values(self):
        self.set_owner(60000)
        self.assertEqual(
            self.codex_limit(self.delegate("codex")["argv"]),
            ["model_auto_compact_token_limit=60000"],
        )
        self.set_owner(-1)
        self.assertEqual(
            self.codex_limit(self.delegate("codex")["argv"]),
            ["model_auto_compact_token_limit=200000"],
        )

    def test_gemini_delegation_is_unchanged(self):
        got = self.delegate("gemini")
        self.assertEqual(got["argv"][:2], ["gemini", "-p"])
        self.assertEqual(self.codex_limit(got["argv"]), [])
        self.assertNotIn(CLAUDE_KEY, got["env"] or {})


if __name__ == "__main__":
    unittest.main()
