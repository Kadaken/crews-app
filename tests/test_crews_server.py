import inspect
import io
import json
import os
import shutil
import stat
import sys
import threading
import tempfile
import time
import unittest
import urllib.error
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class ResponseStylePromptTests(unittest.TestCase):
    def test_response_style_includes_chat_status_structure(self):
        old_config_file = server.CONFIG_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            server.CONFIG_FILE = str(Path(tempdir) / "config.json")
            try:
                prompt = server.response_style_prompt()
            finally:
                server.CONFIG_FILE = old_config_file

        self.assertIn("Conversation/chat pane is for the user-facing result", prompt)
        self.assertIn("**Needed**", prompt)
        self.assertIn("**Done**", prompt)
        self.assertIn("**Left**", prompt)
        self.assertIn("Do not say a fix is still pending", prompt)


class TurnLimitTests(unittest.TestCase):
    """A ceiling that only exists when the owner asks for one.

    Crews runs every CLI with permissions bypassed and ships background jobs
    that run unwatched, and the only guard was a watchdog that kills after
    600s of SILENCE — which a turn that keeps talking never trips.
    """

    def test_no_limits_means_nothing_is_ever_stopped(self):
        self.assertEqual(server.turn_limit_breach(999, 99999, {}), "")
        self.assertEqual(server.turn_limit_breach(999, 99999, None), "")
        self.assertEqual(
            server.turn_limit_breach(999, 99999, {"turn_cost_limit_usd": 0}), ""
        )

    def test_a_blank_or_broken_setting_cannot_start_killing_turns(self):
        for value in ("", None, "abc", -5):
            self.assertEqual(
                server.turn_limit_breach(999, 99999, {"turn_cost_limit_usd": value}),
                "",
                msg=repr(value),
            )
            self.assertEqual(
                server.turn_limit_breach(999, 99999, {"turn_minutes_limit": value}),
                "",
                msg=repr(value),
            )

    def test_spend_ceiling_fires_at_the_limit_not_past_it(self):
        limits = {"turn_cost_limit_usd": 2.0}
        self.assertEqual(server.turn_limit_breach(1.99, 0, limits), "")
        self.assertIn("spend limit", server.turn_limit_breach(2.0, 0, limits))
        self.assertIn("$2.00", server.turn_limit_breach(2.5, 0, limits))

    def test_the_minute_mark_never_stops_a_turn(self):
        # Reversed 2026-09-08: it killed a turn at exactly 30 minutes, twice,
        # while the agent was only waiting on a CI watch it had started.
        limits = {"turn_minutes_limit": 10}
        self.assertEqual(server.turn_limit_breach(0, 600, limits), "")
        self.assertEqual(server.turn_limit_breach(0, 99999, limits), "")

    def test_the_minute_mark_is_said_in_minutes(self):
        limits = {"turn_minutes_limit": 10}
        self.assertEqual(server.turn_time_notice(599, limits), "")
        notice = server.turn_time_notice(600, limits)
        self.assertIn("10 minute mark", notice)
        self.assertIn("still running", notice)
        self.assertIn("Press Stop", notice)

    def test_a_blank_or_broken_minute_mark_says_nothing(self):
        for value in ("", None, "abc", -5, 0):
            self.assertEqual(
                server.turn_time_notice(99999, {"turn_minutes_limit": value}),
                "",
                msg=repr(value),
            )
        self.assertEqual(server.turn_time_notice(99999, None), "")

    def test_the_message_says_which_ceiling_and_what_it_was_set_to(self):
        # It goes straight in front of the owner, so a code is no use.
        message = server.turn_limit_breach(5, 0, {"turn_cost_limit_usd": 3})
        self.assertIn("$3.00", message)
        self.assertIn("$5.00", message)

    def test_spend_still_stops_when_a_minute_mark_is_also_set(self):
        limits = {"turn_cost_limit_usd": 1, "turn_minutes_limit": 1}
        self.assertIn("spend limit", server.turn_limit_breach(5, 9999, limits))


class EnforceTurnLimitsTests(unittest.TestCase):
    """The sweeper: what actually stops a turn that has gone too far.

    Separate from the Claude stall watchdog on purpose — that one is per-turn,
    Claude-only, and measures SILENCE. A turn that keeps talking never trips
    it, so nothing was watching what a turn cost or how long it ran.
    """

    def setUp(self):
        self._saved = dict(server.ACTIVE_TURNS)
        server.ACTIVE_TURNS.clear()
        self._config = server.CONFIG_FILE
        self._dir = tempfile.mkdtemp()
        server.CONFIG_FILE = os.path.join(self._dir, "config.json")

    def tearDown(self):
        server.ACTIVE_TURNS.clear()
        server.ACTIVE_TURNS.update(self._saved)
        server.CONFIG_FILE = self._config
        shutil.rmtree(self._dir, ignore_errors=True)

    def _limits(self, **prefs):
        with open(server.CONFIG_FILE, "w") as handle:
            json.dump({"display_preferences": prefs}, handle)

    def _turn(self, session_id, cost=0.0, age_seconds=0.0):
        control = server.TurnControl()
        control.cost_usd = cost
        control.started_at = time.monotonic() - age_seconds
        stopped = []
        # Records the REASON, not just that it happened: a ceiling that stops a
        # turn without saying which ceiling leaves the same "Turn stopped."
        # sentence that told the owner nothing 26 times in one chat.
        control.stop = lambda reason="": stopped.append(reason or True)
        server.ACTIVE_TURNS[session_id] = control
        return control, stopped

    def test_nothing_is_stopped_when_no_ceiling_is_set(self):
        self._limits()
        _, stopped = self._turn("s1", cost=999, age_seconds=99999)
        self.assertEqual(server.enforce_turn_limits(), 0)
        self.assertEqual(stopped, [])

    def test_a_turn_over_the_spend_ceiling_is_stopped(self):
        self._limits(turn_cost_limit_usd=2)
        control, stopped = self._turn("s1", cost=2.5)
        self.assertEqual(server.enforce_turn_limits(), 1)
        self.assertEqual(len(stopped), 1)
        self.assertIn("spend limit", stopped[0])
        self.assertIn("spend limit", control.limit_stopped)

    def test_a_turn_past_the_minute_mark_is_told_and_kept_running(self):
        self._limits(turn_minutes_limit=10)
        control, stopped = self._turn("s1", age_seconds=601)
        told = []
        self.assertEqual(
            server.enforce_turn_limits(
                emit_system=lambda sid, msg: told.append((sid, msg))
            ),
            0,
        )
        self.assertEqual(stopped, [])
        self.assertEqual(control.limit_stopped, "")
        self.assertEqual(len(told), 1)
        self.assertEqual(told[0][0], "s1")
        self.assertIn("10 minute mark", told[0][1])

    def test_the_minute_mark_is_said_once_not_every_sweep(self):
        self._limits(turn_minutes_limit=1)
        self._turn("s1", age_seconds=120)
        told = []
        for _ in range(5):
            server.enforce_turn_limits(
                emit_system=lambda sid, msg: told.append((sid, msg))
            )
        self.assertEqual(len(told), 1)

    def test_a_turn_is_never_stopped_twice(self):
        self._limits(turn_cost_limit_usd=1)
        _, stopped = self._turn("s1", cost=5)
        self.assertEqual(server.enforce_turn_limits(), 1)
        self.assertEqual(server.enforce_turn_limits(), 0)
        self.assertEqual(len(stopped), 1, 'stopped twice, or not at all')

    def test_only_the_breaching_turn_is_stopped(self):
        self._limits(turn_cost_limit_usd=2)
        _, over = self._turn("over", cost=9)
        _, under = self._turn("under", cost=0.5)
        self.assertEqual(server.enforce_turn_limits(), 1)
        self.assertEqual(len(over), 1)
        self.assertIn('spend limit', over[0])
        self.assertEqual(under, [])

    def test_the_owner_is_told_in_the_chat_that_asked_for_it(self):
        self._limits(turn_cost_limit_usd=1)
        self._turn("s1", cost=5)
        told = []
        server.enforce_turn_limits(emit_system=lambda sid, msg: told.append((sid, msg)))
        self.assertEqual(len(told), 1)
        self.assertEqual(told[0][0], "s1")
        self.assertIn("spend limit", told[0][1])

    def test_a_broken_notifier_still_stops_the_turn(self):
        # Telling the owner is secondary; stopping the spend is the point.
        self._limits(turn_cost_limit_usd=1)
        _, stopped = self._turn("s1", cost=5)

        def _boom(_sid, _msg):
            raise RuntimeError("no emitter")

        self.assertEqual(server.enforce_turn_limits(emit_system=_boom), 1)
        self.assertEqual(len(stopped), 1)
        self.assertIn('limit', stopped[0])


class TurnControlCostTests(unittest.TestCase):
    def test_cost_never_walks_backwards(self):
        # A client's reported cost is cumulative; a late partial reading must
        # not lower it and hand a turn back its headroom.
        control = server.TurnControl()
        control.note_cost(1.5)
        control.note_cost(0.2)
        self.assertEqual(control.cost_usd, 1.5)

    def test_junk_is_ignored_rather_than_crashing_a_turn(self):
        control = server.TurnControl()
        for value in (None, "abc", float("nan"), -3):
            control.note_cost(value)
        self.assertEqual(control.cost_usd, 0.0)


class StallWaitLabelTests(unittest.TestCase):
    """The stall warning has to name what the turn is blocked on.

    The real case: a turn sat on `gh run watch` for a 20-minute Windows CI
    build and every warning read "A tool or background task may be slow", so
    it was indistinguishable from a dead turn ("its stuck on absolutely
    nothing"). It was never on nothing.
    """

    def test_bash_is_named_by_its_command(self):
        label = server.stall_wait_label(
            "Bash", {"command": "gh run watch 31847311681 --exit-status"}
        )
        self.assertEqual(
            label, "Bash: gh run watch 31847311681 --exit-status"
        )

    def test_a_file_tool_is_named_by_its_path(self):
        self.assertEqual(
            server.stall_wait_label("Read", {"file_path": "/tmp/a.txt"}),
            "Read: /tmp/a.txt",
        )
        self.assertEqual(
            server.stall_wait_label("WebFetch", {"url": "https://example.com"}),
            "WebFetch: https://example.com",
        )

    def test_a_tool_with_nothing_to_show_still_gets_its_name(self):
        self.assertEqual(server.stall_wait_label("Glob", {}), "Glob")
        self.assertEqual(server.stall_wait_label("Glob", None), "Glob")
        self.assertEqual(server.stall_wait_label("", {}), "a tool")

    def test_a_long_or_multiline_command_stays_one_short_line(self):
        # A heredoc would otherwise bury the warning it is attached to.
        label = server.stall_wait_label(
            "Bash", {"command": "python - <<'PY'\nprint('x')\n" + "y" * 400}
        )
        self.assertNotIn("\n", label)
        self.assertLessEqual(len(label), len("Bash: ") + 90)
        self.assertTrue(label.endswith("…"))

    def test_whitespace_is_collapsed_not_kept(self):
        self.assertEqual(
            server.stall_wait_label("Bash", {"command": "  ls   -la  \n"}),
            "Bash: ls -la",
        )


class ClaudeBackgroundIdleTimeoutTests(unittest.TestCase):
    def test_only_pending_background_work_can_timeout(self):
        self.assertFalse(server.claude_background_idle_timed_out(0, 9999, 1800))
        self.assertFalse(server.claude_background_idle_timed_out(1, 1799, 1800))
        self.assertTrue(server.claude_background_idle_timed_out(1, 1800, 1800))
        self.assertTrue(server.claude_background_idle_timed_out(2, 2400, 1800))

    def test_timeout_can_be_disabled_or_ignores_bad_values(self):
        self.assertFalse(server.claude_background_idle_timed_out(1, 9999, 0))
        self.assertFalse(server.claude_background_idle_timed_out("bad", 9999, 1800))
        self.assertFalse(server.claude_background_idle_timed_out(1, "bad", 1800))
        self.assertFalse(server.claude_background_idle_timed_out(1, 9999, "bad"))


class ModelDiscoveryTests(unittest.TestCase):
    """Crews model/effort dropdowns. GET /client/models reads each installed
    CLI's own model registry — out of its program file, the same data that
    CLI's `/model` screen is built from — instead of the hardcoded
    UI_MODEL_OPTIONS/UI_EFFORT_OPTIONS tables, and refreshes when the
    update-checker (/client/updates) notices a CLI version change.

    v4.3.3 replaced --help scraping here. The excerpts below are captured
    from the real program files (claude 2.1.220, codex 0.145.0, gemini
    0.50.0), so a format change breaks these tests rather than silently
    emptying a dropdown. See crews_server.py's "Model/effort discovery"
    section."""

    def setUp(self):
        self._old_run_capture = server._run_capture
        self._old_visible_ollama_models = server.visible_ollama_models
        # Every discoverer reads the installed CLI's own program file
        # (v4.3.3). All three are neutralized here so these tests stay
        # deterministic on a machine that has the real CLIs; each reader has
        # its own test below, against a captured excerpt of the real format.
        self._old_codex_binary = server.codex_native_binary_path
        self._old_claude_bundle = server.claude_bundle_path
        self._old_gemini_bundles = server.gemini_bundle_paths
        server.codex_native_binary_path = lambda: ""
        server.claude_bundle_path = lambda: ""
        server.gemini_bundle_paths = lambda: []
        self._old_state = dict(server._MODEL_DISCOVERY_STATE)
        server._MODEL_DISCOVERY_STATE["agents"] = None
        server._MODEL_DISCOVERY_STATE["versions"] = {}
        server._MODEL_DISCOVERY_STATE["generated_at"] = ""
        server._MODEL_DISCOVERY_STATE["reason"] = ""

    def tearDown(self):
        server._run_capture = self._old_run_capture
        server.visible_ollama_models = self._old_visible_ollama_models
        server.codex_native_binary_path = self._old_codex_binary
        server.claude_bundle_path = self._old_claude_bundle
        server.gemini_bundle_paths = self._old_gemini_bundles
        server._MODEL_DISCOVERY_STATE.clear()
        server._MODEL_DISCOVERY_STATE.update(self._old_state)

    def _fail_every_cli(self, *_args, **_kwargs):
        return False, "command not found"

    def test_static_fallback_shape_when_no_cli_is_enumerable(self):
        """Every CLI's --help fails to run (not installed/PATH issue): every
        fixed-list agent must fall back to the hardcoded baseline and be
        marked static — never an empty models/efforts list."""
        server._run_capture = self._fail_every_cli
        server.visible_ollama_models = lambda: []

        agents = server.build_model_discovery_agents()
        by_key = {agent["key"]: agent for agent in agents}

        self.assertEqual(
            set(by_key.keys()),
            {*server.SELECTABLE_FIXED_AGENTS, "ollama"},
        )
        for key in server.SELECTABLE_FIXED_AGENTS:
            agent = by_key[key]
            self.assertTrue(agent["static"], f"{key} should be static on CLI failure")
            self.assertEqual(agent["model_source"], "static")
            self.assertEqual(agent["effort_source"], "static")
            self.assertEqual(agent["models"], server.UI_MODEL_OPTIONS.get(key))
            self.assertEqual(agent["efforts"], server.UI_EFFORT_OPTIONS.get(key))
            self.assertTrue(agent["models"], f"{key} models must never be empty")
            self.assertTrue(agent["efforts"], f"{key} efforts must never be empty")
            for required_field in (
                "key", "label", "agent", "models", "efforts",
                "default_model", "default_effort", "connected", "local",
            ):
                self.assertIn(required_field, agent)

        # Ollama has no installed models either, in this scenario — still
        # never an empty dropdown.
        self.assertEqual(by_key["ollama"]["models"], ["Default"])
        self.assertFalse(by_key["ollama"]["static"], "ollama is always dynamic")

    def test_claude_registry_gives_aliases_names_and_per_model_efforts(self):
        """v4.3.3: Claude's models are read from the bundle's own registry.

        The old code scraped three example words out of --help prose, which
        is not a list — it silently missed haiku, invented nothing about
        effort support, and gave no real names. The excerpt below is the
        actual shape found in claude 2.1.220."""
        excerpt = (
            'x{id:"claude-haiku-4-5",family:"haiku",display_name:"Haiku 4.5",'
            'capabilities:["mid_conv_system"],image_limits:{}},'
            '{id:"claude-sonnet-5",family:"sonnet",display_name:"Sonnet 5",'
            'capabilities:["effort","max_effort","xhigh_effort"],default_effort:"high"},'
            '{id:"claude-opus-5",family:"opus",display_name:"Opus 5",'
            'capabilities:["effort","max_effort","xhigh_effort"],default_effort:"high"},'
            '{id:"claude-fable-5",family:"fable",display_name:"Fable 5",'
            'capabilities:["effort","max_effort","xhigh_effort"],default_effort:"high"},'
            '{id:"claude-mythos-5",family:"mythos",display_name:"Mythos 5",capabilities:[]},'
            'latest_per_family:{fable:"claude-fable-5",opus:"claude-opus-5",'
            'sonnet:"claude-sonnet-5",haiku:"claude-haiku-4-5"},alias_migration:{}'
        )
        catalog = server._parse_claude_catalog(excerpt)
        self.assertEqual(
            [item["value"] for item in catalog], ["fable", "opus", "sonnet", "haiku"]
        )
        # Real names, from the same entry as the value sent to the CLI.
        self.assertEqual(
            [item["label"] for item in catalog],
            ["Fable 5", "Opus 5", "Sonnet 5", "Haiku 4.5"],
        )
        # mythos is in the registry but not in latest_per_family, so the CLI
        # takes no such alias — it must not reach the dropdown.
        self.assertNotIn("mythos", [item["value"] for item in catalog])

        options = server._options_from_catalog(
            "claude", catalog, extra_efforts=server.CLAUDE_EXTRA_EFFORTS
        )
        self.assertEqual(
            options["efforts_by_model"]["opus"],
            ["Ultracode", "max", "xhigh", "high", "medium", "low"],
        )
        # Haiku 4.5 has no effort capability at all. Offering it the same
        # ladder as Opus was the per-agent-effort bug.
        self.assertEqual(options["efforts_by_model"]["haiku"], ["Default"])

    def test_codex_catalog_honours_visibility_names_and_efforts(self):
        """v4.3.3: Codex's catalog says which models its own /model screen
        lists. Crews kept showing gpt-5.4/gpt-5.4-mini long after Codex marked
        them "hide" — while missing gpt-5.6 entirely."""
        excerpt = (
            '{"models":[{"slug": "gpt-5.6-sol","display_name": "GPT-5.6-Sol",'
            '"default_reasoning_level": "low","supported_reasoning_levels": ['
            '{"effort": "low"},{"effort": "high"},{"effort": "xhigh"},'
            '{"effort": "max"},{"effort": "ultra"}],"visibility": "list",'
            '"priority": 1,"model_messages": {"instructions_template": "slug ignore"}},'
            '{"slug": "gpt-5.5","display_name": "GPT-5.5",'
            '"supported_reasoning_levels": [{"effort": "low"},{"effort": "high"}],'
            '"visibility": "list","priority": 7,"model_messages": {}},'
            '{"slug": "gpt-5.4","display_name": "GPT-5.4",'
            '"supported_reasoning_levels": [{"effort": "high"}],'
            '"visibility": "hide","priority": 16,"model_messages": {}}]}'
        )
        catalog = server._parse_codex_catalog(excerpt)
        self.assertEqual(
            [item["value"] for item in catalog],
            ["gpt-5.6-sol", "gpt-5.5", "gpt-5.4"],
        )
        options = server._options_from_catalog("codex", catalog)
        # Hidden models are not offered...
        self.assertEqual(options["models"], ["gpt-5.6-sol", "gpt-5.5"])
        # ...but stay launchable, so a session already on one keeps working.
        self.assertIn("gpt-5.4", options["all_models"])
        self.assertEqual(options["model_labels"]["gpt-5.6-sol"], "GPT-5.6-Sol")
        # Sol's ladder goes two rungs past what Crews used to offer, and only
        # the levels the catalog actually declares are offered — this excerpt
        # omits "medium", so neither does the result.
        self.assertEqual(
            options["efforts_by_model"]["gpt-5.6-sol"],
            ["ultra", "max", "xhigh", "high", "low"],
        )
        self.assertEqual(options["efforts_by_model"]["gpt-5.5"], ["high", "low"])

    def test_gemini_catalog_read_from_its_own_valid_set(self):
        """v4.3.3: Gemini's list was purely hand-typed. It has a
        VALID_GEMINI_MODELS set of its own; "none" in it is a sentinel for
        "no preview build for this slot", not a model."""
        excerpt = (
            'packages/core/src/config/models.ts\n'
            'var PREVIEW_GEMINI_3_1_MODEL = "gemini-3.1-pro-preview";\n'
            'var DEFAULT_GEMINI_MODEL = "gemini-2.5-pro";\n'
            'var PREVIEW_GEMINI_FLASH_LITE_MODEL = "none";\n'
            'var VALID_GEMINI_MODELS = /* @__PURE__ */ new Set([\n'
            "  PREVIEW_GEMINI_3_1_MODEL,\n"
            "  PREVIEW_GEMINI_FLASH_LITE_MODEL,\n"
            "  DEFAULT_GEMINI_MODEL\n"
            "]);\n"
        )
        catalog = server._parse_gemini_catalog(excerpt)
        self.assertEqual(
            [item["value"] for item in catalog],
            ["Auto", "gemini-3.1-pro-preview", "gemini-2.5-pro"],
        )

    def test_launch_model_is_checked_against_the_live_catalog(self):
        """The bug behind "Crews lost gpt-5.6": even once a model reached the
        dropdown, every turn was rewritten back to the default because the
        launch allowlist was a separate hand-typed set."""
        server.visible_ollama_models = lambda: []
        server._MODEL_DISCOVERY_STATE["agents"] = [
            {
                "key": "codex",
                "models": ["gpt-5.6-sol", "gpt-5.5"],
                "all_models": ["gpt-5.6-sol", "gpt-5.5", "gpt-5.4"],
                "model_labels": {"gpt-5.6-sol": "GPT-5.6-Sol"},
                "model_source": "dynamic",
            }
        ]
        self.assertEqual(
            server.coerce_model("codex", "gpt-5.6-sol"), ("gpt-5.6-sol", False)
        )
        # Delisted but still real — launches unchanged.
        self.assertEqual(server.coerce_model("codex", "gpt-5.4"), ("gpt-5.4", False))
        # Not a model at all — swapped for the catalog's top entry.
        self.assertEqual(
            server.coerce_model("codex", "birdaloo"), ("gpt-5.6-sol", True)
        )
        # ...unless the user explicitly forced it from the Custom… box.
        self.assertEqual(
            server.coerce_model("codex", "birdaloo", allow_unverified=True),
            ("birdaloo", False),
        )
        # An unset default follows the catalog rather than a hardcoded name.
        self.assertEqual(server.default_model_for("codex"), "gpt-5.6-sol")

    def test_check_model_name_only_rejects_on_real_evidence(self):
        """The Custom… box stored anything typed and failed later at launch.
        It checks now — but only where there is an authoritative list; a
        static backup list is not evidence about what a CLI accepts."""
        server.visible_ollama_models = lambda: []
        server._MODEL_DISCOVERY_STATE["agents"] = [
            {
                "key": "codex",
                "models": ["gpt-5.6-sol"],
                "all_models": ["gpt-5.6-sol", "gpt-5.4"],
                "model_labels": {"gpt-5.6-sol": "GPT-5.6-Sol"},
                "model_source": "dynamic",
            },
            {
                "key": "hermes",
                "models": ["Default"],
                "all_models": ["Default"],
                "model_source": "static",
            },
        ]
        known = server.check_model_name("codex", "gpt-5.6-sol")
        self.assertTrue(known["known"])
        self.assertTrue(known["checkable"])
        self.assertEqual(known["label"], "GPT-5.6-Sol")

        junk = server.check_model_name("codex", "birdaloo")
        self.assertFalse(junk["known"])
        self.assertTrue(junk["checkable"])

        # Nothing authoritative to check against -> accepted, not refused.
        unknown_agent = server.check_model_name("hermes", "whatever")
        self.assertTrue(unknown_agent["known"])
        self.assertFalse(unknown_agent["checkable"])

    def test_model_cache_versions_changed_predicate(self):
        self.assertTrue(server.model_cache_versions_changed({}, {"claude": "2.1.217"}))
        self.assertFalse(
            server.model_cache_versions_changed(
                {"claude": "2.1.217"}, {"claude": "2.1.217"}
            )
        )
        self.assertTrue(
            server.model_cache_versions_changed(
                {"claude": "2.1.216"}, {"claude": "2.1.217"}
            )
        )
        self.assertTrue(
            server.model_cache_versions_changed(
                {"claude": "2.1.217"}, {"claude": "2.1.217", "codex": "1.0.0"}
            )
        )

    def test_note_client_versions_only_rebuilds_on_a_real_change(self):
        """This is the actual trigger wired into /client/updates: rebuild the
        model cache only when a scan's installed versions differ from what
        the cache was last built against, so a passive scan doesn't shell
        out to every CLI's --help on every poll."""
        server._run_capture = self._fail_every_cli
        server.visible_ollama_models = lambda: []
        rebuild_calls = []
        original_build = server.build_model_discovery_agents

        def counting_build():
            rebuild_calls.append(1)
            return original_build()

        server.build_model_discovery_agents = counting_build
        try:
            checks = [{"key": "claude", "installed": "2.1.217"}]
            triggered = server.note_client_versions_for_model_cache(checks)
            self.assertTrue(triggered, "first sighting of any version must rebuild")
            self.assertEqual(len(rebuild_calls), 1)

            triggered_again = server.note_client_versions_for_model_cache(checks)
            self.assertFalse(triggered_again, "same versions must not rebuild")
            self.assertEqual(len(rebuild_calls), 1)

            bumped = [{"key": "claude", "installed": "2.1.218"}]
            triggered_bump = server.note_client_versions_for_model_cache(bumped)
            self.assertTrue(triggered_bump, "a version bump must rebuild")
            self.assertEqual(len(rebuild_calls), 2)
        finally:
            server.build_model_discovery_agents = original_build

    def test_get_model_discovery_agents_caches_until_forced(self):
        server._run_capture = self._fail_every_cli
        server.visible_ollama_models = lambda: []
        rebuild_calls = []
        original_build = server.build_model_discovery_agents

        def counting_build():
            rebuild_calls.append(1)
            return original_build()

        server.build_model_discovery_agents = counting_build
        try:
            first = server.get_model_discovery_agents()
            second = server.get_model_discovery_agents()
            self.assertEqual(len(rebuild_calls), 1, "second call must hit the cache")
            self.assertIs(first, second)

            forced = server.get_model_discovery_agents(force=True)
            self.assertEqual(len(rebuild_calls), 2, "force=True must rebuild")
            self.assertIsNot(forced, first)
        finally:
            server.build_model_discovery_agents = original_build


class IncrementalSessionListTests(unittest.TestCase):
    """Rebuilding the list must only re-read the files that changed.

    The list was cached as one block against a folder-wide fingerprint, so a
    restart after any activity re-read and re-summarised all 360 stored
    records to draw it — 0.26s before the window could show anything."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.sess = server.SESS_DIR
        self.cache = server.SESSION_LIST_CACHE_FILE
        server.SESS_DIR = os.path.join(self.dir, "sessions")
        os.makedirs(server.SESS_DIR)
        server.SESSION_LIST_CACHE_FILE = os.path.join(self.dir, "session-list.json")
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        self.reads = []
        self.real_load = server.load_session_record
        server.load_session_record = self._counted
        for index in range(4):
            self._write(f"s{index}", f"title {index}")

    def _counted(self, path):
        self.reads.append(os.path.basename(str(path)))
        return self.real_load(path)

    def _write(self, session_id, title):
        server.save_json(
            os.path.join(server.SESS_DIR, f"{session_id}.json"),
            {"id": session_id, "title": title, "agent": "claude",
             "created_at": "2026-07-28T00:00:00Z",
             "updated_at": "2026-07-28T00:00:00Z", "native": True, "turns": []},
        )

    def _fresh_process(self):
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        self.reads = []

    def tearDown(self):
        server.load_session_record = self.real_load
        server.SESSION_LIST_CACHE_FILE = self.cache
        server.SESS_DIR = self.sess
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_only_the_changed_file_is_reread_after_a_restart(self):
        first = server.ui_list_sessions_payload("all")
        self.assertEqual(len(self.reads), 4)
        self._fresh_process()
        time.sleep(0.01)
        self._write("s2", "changed")
        second = server.ui_list_sessions_payload("all")
        self.assertEqual(self.reads, ["s2.json"], f"re-read {self.reads}")
        self.assertEqual(len(second), len(first))
        titles = {row["id"]: row["title"] for row in second}
        self.assertEqual(titles["s2"], "changed", "served a stale row")
        self.assertEqual(titles["s1"], "title 1", "lost an unchanged row")

    def test_a_new_session_appears(self):
        server.ui_list_sessions_payload("all")
        self._fresh_process()
        self._write("s9", "brand new")
        rows = server.ui_list_sessions_payload("all")
        self.assertIn("s9", {row["id"] for row in rows})
        self.assertEqual(self.reads, ["s9.json"])

    def test_a_deleted_session_disappears(self):
        server.ui_list_sessions_payload("all")
        self._fresh_process()
        os.unlink(os.path.join(server.SESS_DIR, "s1.json"))
        rows = server.ui_list_sessions_payload("all")
        self.assertNotIn("s1", {row["id"] for row in rows})
        self.assertEqual(self.reads, [], "re-read files to notice a deletion")

    def test_a_filtered_out_file_is_not_reread_either(self):
        """A file that is not in the list is still an answer worth keeping."""
        rows = server.ui_list_sessions_payload("terminal")
        self.assertEqual(rows, [], "fixture unexpectedly appears in terminal")
        self._fresh_process()
        server.ui_list_sessions_payload("terminal")
        self.assertEqual(self.reads, [], "re-read files that were filtered out")

    def test_each_scope_keeps_its_own_answers(self):
        every = server.ui_list_sessions_payload("all")
        terminal = server.ui_list_sessions_payload("terminal")
        self.assertEqual(len(every), 4)
        self.assertEqual(terminal, [])
        self._fresh_process()
        self.assertEqual(len(server.ui_list_sessions_payload("all")), 4)
        self.assertEqual(server.ui_list_sessions_payload("terminal"), [])


class SessionSummaryCacheTests(unittest.TestCase):
    """One session write must not re-summarise every session.

    Summarising a record is ~1ms and the list summarises ~107 of them, so a
    rebuild cost 0.126s. A rebuild happened whenever ANY session file was
    written — which is once per message sent — so that cost landed on the
    common path, not the rare one."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.path = os.path.join(self.dir, "session.json")
        server.save_json(self.path, {"id": "s1", "title": "first"})
        self.calls = []
        self.real = server.ui_session_summary
        server.ui_session_summary = self._counted
        server._SESSION_SUMMARY_CACHE.clear()

    def _counted(self, session):
        self.calls.append(session.get("title"))
        return {"id": session.get("id"), "title": session.get("title")}

    def tearDown(self):
        server.ui_session_summary = self.real
        server._SESSION_SUMMARY_CACHE.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_an_unchanged_file_is_summarised_once(self):
        record = {"id": "s1", "title": "first"}
        for _ in range(5):
            server.ui_session_summary_cached(self.path, record)
        self.assertEqual(len(self.calls), 1, "re-summarised an unchanged file")

    def test_an_edited_file_is_summarised_again(self):
        """The whole point: a real edit must reach the list."""
        server.ui_session_summary_cached(self.path, {"id": "s1", "title": "first"})
        time.sleep(0.01)
        server.save_json(self.path, {"id": "s1", "title": "second"})
        result = server.ui_session_summary_cached(
            self.path, {"id": "s1", "title": "second"}
        )
        self.assertEqual(result.get("title"), "second", "served a stale summary")
        self.assertEqual(len(self.calls), 2)

    def test_a_record_with_no_file_still_gets_a_summary(self):
        result = server.ui_session_summary_cached(
            os.path.join(self.dir, "gone.json"), {"id": "x", "title": "held"}
        )
        self.assertEqual(result.get("title"), "held")

    def test_each_file_is_cached_separately(self):
        other = os.path.join(self.dir, "other.json")
        server.save_json(other, {"id": "s2", "title": "other"})
        server.ui_session_summary_cached(self.path, {"id": "s1", "title": "first"})
        result = server.ui_session_summary_cached(other, {"id": "s2", "title": "other"})
        self.assertEqual(result.get("id"), "s2", "returned another file's summary")


class ProjectCountCacheTests(unittest.TestCase):
    """Counting each project's chats must only re-read what changed.

    It walked every stored session and summarised it — 0.16s, the entire cost
    of drawing the project list — on every call, and again after any restart
    where a single session file had been written."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.sess = server.SESS_DIR
        self.config = server.CONFIG_DIR
        server.SESS_DIR = os.path.join(self.dir, "sessions")
        os.makedirs(server.SESS_DIR)
        server.CONFIG_DIR = self.dir
        self.reads = []
        self.real_load = server.load_session_record
        server.load_session_record = self._counted
        commands._PROJECT_COUNT_CACHE["signature"] = None
        commands._PROJECT_COUNT_CACHE["value"] = None
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        self.root = os.path.join(self.dir, "proj")
        os.makedirs(self.root)
        for index in range(3):
            self._write(f"s{index}", f"chat {index}")

    def _counted(self, path):
        self.reads.append(os.path.basename(str(path)))
        return self.real_load(path)

    def _write(self, session_id, title, project_chat=True):
        server.save_json(
            os.path.join(server.SESS_DIR, f"{session_id}.json"),
            {"id": session_id, "title": title, "agent": "claude",
             "project_chat": project_chat, "project_root": self.root,
             "cwd": self.root, "native": True, "turns": [],
             "created_at": "2026-07-28T00:00:00Z",
             "updated_at": f"2026-07-28T00:00:0{session_id[-1]}Z"},
        )

    def _fresh_process(self):
        commands._PROJECT_COUNT_CACHE["signature"] = None
        commands._PROJECT_COUNT_CACHE["value"] = None
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        self.reads = []

    def tearDown(self):
        server.load_session_record = self.real_load
        server.CONFIG_DIR = self.config
        server.SESS_DIR = self.sess
        commands._PROJECT_COUNT_CACHE["signature"] = None
        commands._PROJECT_COUNT_CACHE["value"] = None
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_SUMMARY_CACHE.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_an_unchanged_folder_is_counted_once(self):
        first = commands._project_session_counts(server)
        self.reads = []
        second = commands._project_session_counts(server)
        self.assertEqual(first, second)
        self.assertEqual(self.reads, [], "re-read an unchanged folder")

    def test_only_the_changed_file_is_reread_after_a_restart(self):
        counts, _latest = commands._project_session_counts(server)
        self.assertEqual(counts.get(self.root), 3)
        self._fresh_process()
        time.sleep(0.01)
        self._write("s1", "edited")
        counts, latest = commands._project_session_counts(server)
        self.assertEqual(self.reads, ["s1.json"], f"re-read {self.reads}")
        self.assertEqual(counts.get(self.root), 3, "lost the unchanged chats")

    def test_a_new_chat_raises_the_count(self):
        commands._project_session_counts(server)
        self._fresh_process()
        self._write("s7", "seventh")
        counts, _latest = commands._project_session_counts(server)
        self.assertEqual(counts.get(self.root), 4)
        self.assertEqual(self.reads, ["s7.json"])

    def test_a_deleted_chat_lowers_the_count(self):
        commands._project_session_counts(server)
        self._fresh_process()
        os.unlink(os.path.join(server.SESS_DIR, "s0.json"))
        counts, _latest = commands._project_session_counts(server)
        self.assertEqual(counts.get(self.root), 2)
        self.assertEqual(self.reads, [], "re-read files to notice a deletion")

    def test_the_newest_chat_is_the_one_reported(self):
        _counts, latest = commands._project_session_counts(server)
        self.assertEqual(latest[self.root]["session_id"], "s2")

    def test_a_non_project_chat_is_not_reread_either(self):
        self._write("plain", "not a project chat", project_chat=False)
        commands._project_session_counts(server)
        self._fresh_process()
        counts, _latest = commands._project_session_counts(server)
        self.assertEqual(counts.get(self.root), 3, "counted a non-project chat")
        self.assertEqual(self.reads, [], "re-read a file that counts for nothing")


class NonBlockingAppUpdateTests(unittest.TestCase):
    """/app/update must answer instantly and never wait on the network.

    It reached the update address inline, so the first draw of the window
    paid a network round trip (0.27s on a good connection, unbounded on a
    bad one)."""

    def setUp(self):
        self.state = dict(server.APP_UPDATE_STATE)
        server.APP_UPDATE_STATE.update(
            {"checked_at": 0.0, "payload": None, "refreshing": False, "asset": None}
        )
        self.dir = tempfile.mkdtemp()
        self.cache = server.APP_UPDATE_CACHE_FILE
        server.APP_UPDATE_CACHE_FILE = os.path.join(self.dir, Path(self.cache).name)
        self.fetch = server.fetch_update_manifest

    def tearDown(self):
        for _ in range(200):
            if not server.APP_UPDATE_STATE.get("refreshing"):
                break
            time.sleep(0.01)
        server.fetch_update_manifest = self.fetch
        server.APP_UPDATE_CACHE_FILE = self.cache
        server.APP_UPDATE_STATE.clear()
        server.APP_UPDATE_STATE.update(self.state)
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_a_slow_network_does_not_slow_the_answer(self):
        started = threading.Event()

        def crawl(*_a, **_k):
            started.set()
            time.sleep(2.0)
            return {"version": "9.9.9"}, "https://example.invalid"

        server.fetch_update_manifest = crawl
        begin = time.monotonic()
        payload = server.app_update_status()
        elapsed = time.monotonic() - begin
        self.assertLess(elapsed, 0.5, f"blocked on the network for {elapsed:.2f}s")
        self.assertTrue(payload.get("pending"))
        started.wait(1.0)

    def test_a_saved_answer_survives_a_restart(self):
        server.save_json(
            server.APP_UPDATE_CACHE_FILE,
            {"ok": True, "installed": server.installed_app_version(),
             "latest": "4.9.9", "update_available": True},
        )
        server.fetch_update_manifest = lambda *_a, **_k: (_ for _ in ()).throw(
            OSError("offline")
        )
        payload = server.app_update_status()
        self.assertEqual(payload.get("latest"), "4.9.9")
        self.assertNotIn("pending", payload)

    def test_a_saved_answer_for_a_different_build_is_dropped(self):
        """After an update the saved answer describes the old build."""
        server.save_json(
            server.APP_UPDATE_CACHE_FILE,
            {"ok": True, "installed": "0.0.1", "latest": "4.9.9",
             "update_available": True},
        )
        server.fetch_update_manifest = lambda *_a, **_k: (_ for _ in ()).throw(
            OSError("offline")
        )
        payload = server.app_update_status()
        self.assertTrue(payload.get("pending"))
        self.assertFalse(payload.get("update_available"))

    def test_an_answer_from_the_unsigned_cache_is_ignored(self):
        server.save_json(
            os.path.join(self.dir, "app-update.json"),
            {"ok": True, "installed": server.installed_app_version(),
             "latest": "9.9.9", "update_available": True},
        )
        with mock.patch.object(server.threading, "Thread") as thread:
            payload = server.app_update_status()
        thread.return_value.start.assert_called_once()
        self.assertTrue(payload["pending"])
        self.assertFalse(payload["update_available"])

    def test_installing_uses_a_live_check_not_a_saved_one(self):
        """The asset URL and checksum must come from the live manifest."""
        source = inspect.getsource(server.install_app_update)
        self.assertIn("_fetch_app_update_status()", source)
        self.assertNotIn("= app_update_status()", source)


class ProjectFileMoveTests(unittest.TestCase):
    """Dragging a file onto a folder moves it (requested: "I need to be able
    to drag them to a folder from crews"). The dangerous parts are the ones
    worth pinning: it must not escape the project, and it must not silently
    replace anything."""

    def setUp(self):
        self.root = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.root, "art-reference"))
        os.makedirs(os.path.join(self.root, "models3d"))
        self.ship = os.path.join(self.root, "models3d", "ship.png")
        with open(self.ship, "wb") as handle:
            handle.write(b"pixels")

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def _move(self, source, folder):
        return commands._move_project_file(server, self.root, source, folder)

    def test_a_file_lands_in_the_folder(self):
        result = self._move(self.ship, os.path.join(self.root, "art-reference"))
        landed = os.path.join(self.root, "art-reference", "ship.png")
        self.assertTrue(result["moved"])
        self.assertEqual(result["path"], landed)
        self.assertTrue(os.path.isfile(landed))
        self.assertFalse(os.path.exists(self.ship))

    def test_a_godot_import_sidecar_travels_with_it(self):
        """Left behind, it points the engine at a file that is not there."""
        with open(f"{self.ship}.import", "wb") as handle:
            handle.write(b"[remap]")
        self._move(self.ship, os.path.join(self.root, "art-reference"))
        self.assertTrue(
            os.path.isfile(
                os.path.join(self.root, "art-reference", "ship.png.import")
            )
        )
        self.assertFalse(os.path.exists(f"{self.ship}.import"))

    def test_it_refuses_to_replace_an_existing_file(self):
        other = os.path.join(self.root, "art-reference", "ship.png")
        with open(other, "wb") as handle:
            handle.write(b"the one already there")
        with self.assertRaises(RuntimeError):
            self._move(self.ship, os.path.join(self.root, "art-reference"))
        with open(other, "rb") as handle:
            self.assertEqual(handle.read(), b"the one already there")
        self.assertTrue(os.path.isfile(self.ship), "lost the file it refused")

    def test_it_cannot_move_a_file_out_of_the_project(self):
        with tempfile.TemporaryDirectory() as outside:
            with self.assertRaises(RuntimeError):
                self._move(self.ship, outside)
        self.assertTrue(os.path.isfile(self.ship))

    def test_it_cannot_move_a_file_in_from_outside(self):
        with tempfile.TemporaryDirectory() as outside:
            stranger = os.path.join(outside, "stranger.png")
            with open(stranger, "wb") as handle:
                handle.write(b"x")
            with self.assertRaises(RuntimeError):
                self._move(stranger, os.path.join(self.root, "art-reference"))

    def test_dot_dot_does_not_escape_either(self):
        with self.assertRaises(RuntimeError):
            self._move(self.ship, "../../../../tmp")

    def test_dropping_a_file_on_its_own_folder_does_nothing(self):
        result = self._move(self.ship, os.path.join(self.root, "models3d"))
        self.assertFalse(result["moved"])
        self.assertTrue(os.path.isfile(self.ship))

    def test_a_folder_is_not_a_file_to_move(self):
        with self.assertRaises(RuntimeError):
            self._move(
                os.path.join(self.root, "models3d"),
                os.path.join(self.root, "art-reference"),
            )

    def test_the_destination_must_be_a_folder(self):
        with self.assertRaises(RuntimeError):
            self._move(self.ship, os.path.join(self.root, "art-reference", "nope"))


class OrphanedTurnSweepTests(unittest.TestCase):
    """A turn left mid-flight must never spin "Working" forever.

    Every client runs as a child of this server, so a restart kills them all.
    The sweep only ever looked at the NEWEST turn, so any turn the user had
    sent past stayed running: eight of them on the owner's machine, the oldest
    from June (reported: "also i think it hung")."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.sess = server.SESS_DIR
        server.SESS_DIR = self.dir

    def tearDown(self):
        server.SESS_DIR = self.sess
        shutil.rmtree(self.dir, ignore_errors=True)

    def _session(self, session_id, statuses):
        server.save_json(
            os.path.join(self.dir, f"{session_id}.json"),
            {
                "id": session_id,
                "agent": "claude",
                "turns": [
                    {"id": f"t{i}", "status": s, "items": []}
                    for i, s in enumerate(statuses)
                ],
            },
        )

    def _statuses(self, session_id):
        data = server.load_json(os.path.join(self.dir, f"{session_id}.json"), {})
        return [t["status"] for t in data["turns"]]

    def test_a_buried_running_turn_is_swept(self):
        """The case that left eight of them behind: the user sent again."""
        self._session("s", ["running", "completed"])
        self.assertEqual(server.reconcile_orphaned_turns(), 1)
        self.assertEqual(self._statuses("s"), ["interrupted", "completed"])

    def test_the_newest_running_turn_is_still_swept(self):
        self._session("s", ["completed", "running"])
        self.assertEqual(server.reconcile_orphaned_turns(), 1)
        self.assertEqual(self._statuses("s"), ["completed", "interrupted"])

    def test_several_stuck_turns_all_get_swept(self):
        self._session("s", ["running", "completed", "running", "completed"])
        self.assertEqual(server.reconcile_orphaned_turns(), 2)
        self.assertNotIn("running", self._statuses("s"))

    def test_finished_turns_are_left_alone(self):
        self._session("s", ["completed", "interrupted", "error"])
        self.assertEqual(server.reconcile_orphaned_turns(), 0)
        self.assertEqual(self._statuses("s"), ["completed", "interrupted", "error"])

    def test_it_converges(self):
        """A second start must not report the same turns again."""
        self._session("s", ["running", "completed", "running"])
        self.assertEqual(server.reconcile_orphaned_turns(), 2)
        self.assertEqual(server.reconcile_orphaned_turns(), 0)

    def test_a_session_with_no_turns_is_not_a_crash(self):
        self._session("empty", [])
        self.assertEqual(server.reconcile_orphaned_turns(), 0)


class AckBeforeWorkTests(unittest.TestCase):
    """Every client says what it thinks the task is before doing it.

    Requested: "I would like claude and codex and every other agent to tell me
    it understand what i want before it gets to work."

    The first wording asked politely and was IGNORED the moment there was real
    work to do — measured: a trivial question got the line, "create a file"
    did not, because the system prompt telling Claude not to narrate process
    outranked a request buried in the message. So it is a required format now,
    and for Claude it rides in the system prompt itself."""

    def test_the_forced_opener_is_gone(self):
        """Superseded 2026-08-12.

        Demanding a restatement on EVERY reply meant that when there was nothing
        accurate to restate the model produced a plausible-sounding line anyway.
        Observed: a reply opening "Understood: confirm the rule before I build
        it" when that had not been asked. It also compressed multi-part requests
        into one sentence before answering, and the answer then followed the
        compression rather than the original words.
        """
        text = server.ACK_BEFORE_WORK
        self.assertNotIn("Understood:", text)
        self.assertNotIn("ALWAYS begin your reply", text)
        self.assertIn("restatement", text.lower())

    def test_it_says_ask_rather_than_guess_when_unclear(self):
        self.assertIn("unclear", server.ACK_BEFORE_WORK)
        self.assertIn("question", server.ACK_BEFORE_WORK)

    def test_it_stays_cheap(self):
        """It rides on every turn, so length is a real cost."""
        words = len(server.ACK_BEFORE_WORK.split())
        self.assertLess(words, 90, f"{words} words on every turn is too much")

    def test_the_narration_rule_no_longer_carves_out_an_opener(self):
        """The carve-out existed only to protect the forced line. Both are gone."""
        self.assertNotIn("Understood:", server.CHAT_RESULT_DISCIPLINE)

    def test_claude_gets_it_through_the_system_prompt(self):
        self.assertIn(server.ACK_BEFORE_WORK, server.response_style_prompt())

    def test_the_other_clients_get_it_in_the_message(self):
        source = inspect.getsource(server.Handler.do_POST)
        self.assertIn('if agent_key != "claude":', source)
        self.assertIn("context_parts.append(ACK_BEFORE_WORK)", source)


class VisibleOpenRequestTests(unittest.TestCase):
    """A request to see a local item must cause a real desktop action."""

    def test_open_means_make_the_requested_item_visible(self):
        text = server.LIVE_MACHINE_WARNING
        self.assertIn("visibly appear on their desktop", text)
        self.assertIn("operating system's normal opener", text)

    def test_pronouns_resolve_from_conversation_and_current_view(self):
        text = server.LIVE_MACHINE_WARNING
        for word in ("it", "this", "that", "them"):
            self.assertIn(word, text)
        self.assertIn("current Crews view", text)

    def test_it_does_not_open_crews_instead_of_the_requested_item(self):
        self.assertIn("Do not substitute opening Crews itself", server.LIVE_MACHINE_WARNING)

    def test_it_does_not_treat_an_opener_exit_code_as_proof(self):
        text = server.LIVE_MACHINE_WARNING
        self.assertIn("only proves the request was sent", text)
        self.assertIn("does not prove a window appeared", text)

    def test_it_requires_a_desktop_read_back_before_claiming_success(self):
        text = server.LIVE_MACHINE_WARNING
        self.assertIn("verify the target is visible", text)
        self.assertIn("window listing", text)
        self.assertIn("screenshot", text)
        self.assertIn("could not be confirmed", text)

    def test_claude_gets_the_rule_through_its_system_prompt(self):
        source = inspect.getsource(server.stream_claude)
        self.assertIn("append_blocks.append(LIVE_MACHINE_WARNING)", source)

    def test_other_clients_get_the_rule_in_the_message(self):
        source = inspect.getsource(server.Handler.do_POST)
        self.assertIn("context_parts.append(LIVE_MACHINE_WARNING)", source)


class ContextLimitTests(unittest.TestCase):
    """The context bar must know how big the window really is.

    The 1M list was written when 4.6/4.7/4.8 were newest and never grew, so
    claude-opus-5 and claude-sonnet-5 fell through to 200k. A session five
    times inside its window reported 88% full (reported: "how the fuck can
    crews already be at 88 context limit when we'd be nowhere near that")."""

    def test_the_models_actually_in_use_get_a_million(self):
        for model in (
            "claude-opus-5",
            "claude-sonnet-5",
            "claude-fable-5",
            "claude-opus-4-8",
            "claude-sonnet-4-6",
        ):
            self.assertEqual(
                server.claude_context_limit(model), 1_000_000, model
            )

    def test_a_future_release_is_not_missed_again(self):
        """Matching the family, not each dated build."""
        for model in ("claude-opus-6", "claude-sonnet-7", "claude-mythos-5"):
            self.assertEqual(
                server.claude_context_limit(model), 1_000_000, model
            )

    def test_haiku_stays_small(self):
        self.assertEqual(
            server.claude_context_limit("claude-haiku-4-5-20251001"), 200_000
        )

    def test_bare_family_names_still_work(self):
        for model in ("opus", "sonnet", "fable"):
            self.assertEqual(server.claude_context_limit(model), 1_000_000)

    def test_something_unknown_is_assumed_small(self):
        """Guessing small overstates how full you are, which is the safe way
        to be wrong."""
        self.assertEqual(server.claude_context_limit("Codex"), 200_000)
        self.assertEqual(server.claude_context_limit(""), 200_000)

    def test_the_percentage_follows_the_limit(self):
        usage = {"input_tokens": 20_000, "cache_read_input_tokens": 160_000}
        big = server.context_from_claude_usage(usage, "claude-opus-5")
        small = server.context_from_claude_usage(usage, "claude-haiku-4-5")
        self.assertEqual(big["used"], small["used"])
        self.assertAlmostEqual(big["percent"], 18.0, places=1)
        self.assertAlmostEqual(small["percent"], 90.0, places=1)


class SiblingChatAwarenessTests(unittest.TestCase):
    """A new project chat must know earlier chats exist.

    Each chat is its own client session, so a fresh one starts blank. An agent
    that opens a project, reads its state file and recognises none of it can
    reasonably decide the state was wiped — reported exactly that: "even though
    I started a brand new codeop project chat... it's acting like it doesn't
    know them and telling me agent state was wiped"."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.sess = server.SESS_DIR
        server.SESS_DIR = self.dir
        server._SESSION_RECORD_CACHE.clear()

    def tearDown(self):
        server.SESS_DIR = self.sess
        server._SESSION_RECORD_CACHE.clear()
        shutil.rmtree(self.dir, ignore_errors=True)

    def _chat(self, session_id, root, project_chat=True):
        server.save_json(
            os.path.join(self.dir, f"{session_id}.json"),
            {
                "id": session_id,
                "agent": "claude",
                "project_chat": project_chat,
                "project_root": root,
                "cwd": root,
            },
        )
        return {
            "id": session_id,
            "project_chat": project_chat,
            "project_root": root,
            "cwd": root,
        }

    def test_it_counts_the_project_s_other_chats(self):
        mine = self._chat("a", self.dir)
        self._chat("b", self.dir)
        self._chat("c", self.dir)
        self.assertEqual(server.project_sibling_chat_count(mine), 2)

    def test_it_does_not_count_itself(self):
        mine = self._chat("only", self.dir)
        self.assertEqual(server.project_sibling_chat_count(mine), 0)

    def test_another_project_s_chats_are_not_counted(self):
        other = tempfile.mkdtemp()
        try:
            mine = self._chat("a", self.dir)
            self._chat("elsewhere", other)
            self.assertEqual(server.project_sibling_chat_count(mine), 0)
        finally:
            shutil.rmtree(other, ignore_errors=True)

    def test_a_loose_chat_has_no_siblings(self):
        loose = self._chat("loose", self.dir, project_chat=False)
        self.assertEqual(server.project_sibling_chat_count(loose), 0)

    def test_the_note_tells_the_agent_nothing_was_lost(self):
        mine = self._chat("a", self.dir)
        self._chat("b", self.dir)
        text = server.project_awareness_prompt(mine)
        self.assertIn("1 other chat", text)
        self.assertIn("NOT", text)
        self.assertIn("wiped", text)
        self.assertIn("never announce that state was lost", text)

    def test_a_project_s_first_chat_gets_no_such_note(self):
        """Nothing to explain, and a note about zero chats is noise."""
        mine = self._chat("first", self.dir)
        text = server.project_awareness_prompt(mine)
        self.assertNotIn("other chat", text)
        self.assertIn("PROJECT CHAT", text, "lost the rest of the note")

    def test_one_sibling_reads_as_singular(self):
        mine = self._chat("a", self.dir)
        self._chat("b", self.dir)
        self.assertIn("1 other chat,", server.project_awareness_prompt(mine))


class MissingWorkingFolderTests(unittest.TestCase):
    """A chat whose folder was deleted must still work.

    Every client failed with a bare `[Errno 2] No such file or directory` and
    the chat simply stopped (reported: "crews conversation yielded no
    response"). Thirty-seven stored sessions pointed at folders that no longer
    existed — scratch folders cleaned up, projects moved or renamed."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.home = os.path.expanduser("~")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_a_folder_that_exists_is_left_alone(self):
        where, note = server.usable_session_cwd({"cwd": self.dir})
        self.assertEqual(where, self.dir)
        self.assertEqual(note, "", "changed nothing but said it did")

    def test_a_missing_folder_falls_back_to_the_project(self):
        where, note = server.usable_session_cwd(
            {"cwd": "/nope/gone", "project_root": self.dir}
        )
        self.assertEqual(where, self.dir)
        self.assertIn("gone", note)
        self.assertIn(self.dir, note)

    def test_with_nothing_left_it_falls_back_home(self):
        where, note = server.usable_session_cwd({"cwd": "/nope/gone"})
        self.assertEqual(where, self.home)
        self.assertIn("home folder", note)

    def test_the_note_names_the_folder_that_vanished(self):
        _where, note = server.usable_session_cwd({"cwd": "/tmp/was-here-once"})
        self.assertIn("/tmp/was-here-once", note)

    def test_a_session_with_no_folder_at_all_still_runs(self):
        where, note = server.usable_session_cwd({})
        self.assertEqual(where, self.home)
        self.assertIn("unset", note)

    def test_a_dead_project_root_is_not_used_either(self):
        where, _note = server.usable_session_cwd(
            {"cwd": "/nope/gone", "project_root": "/also/gone"}
        )
        self.assertEqual(where, self.home)

    def test_the_send_path_repairs_before_launching(self):
        source = inspect.getsource(server.Handler.do_POST)
        self.assertIn("usable_session_cwd(session)", source)


class ProjectHasImagesTests(unittest.TestCase):
    """The Art view should only be offered when there is art.

    Requested: "can we make the app smart enough to know if there are images
    within a project or not? and it ONLY appears if there are"."""

    def setUp(self):
        self.root = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def _write(self, rel):
        path = os.path.join(self.root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as handle:
            handle.write(b"x")

    def _payload(self, mode="all"):
        return commands._project_files_payload(root=self.root, mode=mode)

    def test_a_project_with_no_pictures_says_so(self):
        self._write("lib/main.dart")
        self._write("README.md")
        self.assertFalse(self._payload()["has_images"])

    def test_one_picture_anywhere_is_enough(self):
        self._write("lib/main.dart")
        self._write("art/deep/down/here/ship.png")
        self.assertTrue(self._payload()["has_images"])

    def test_it_is_true_even_in_code_view_where_images_are_hidden(self):
        """Code filters images out — the answer must not depend on the view."""
        self._write("lib/main.dart")
        self._write("art/ship.png")
        payload = self._payload(mode="code")
        self.assertTrue(payload["has_images"])
        names = {e["name"] for e in payload["entries"] if not e["is_dir"]}
        self.assertNotIn("ship.png", names)

    def test_an_empty_project_offers_nothing(self):
        self.assertFalse(self._payload()["has_images"])

    def test_a_cut_short_walk_fails_open(self):
        """The pictures may simply be past the cap. Offering a view that turns
        out empty is a smaller wrong than hiding art the project really has."""
        old = commands._PROJECT_TREE_MAX_ENTRIES
        commands._PROJECT_TREE_MAX_ENTRIES = 2
        try:
            for index in range(10):
                self._write(f"src/file{index}.dart")
            payload = self._payload()
            self.assertTrue(payload["truncated"])
            self.assertTrue(payload["has_images"])
        finally:
            commands._PROJECT_TREE_MAX_ENTRIES = old


class AgentWrittenFileWatchTests(unittest.TestCase):
    """Files an agent writes without naming them must still show up.

    The viewer only lit up a file when a tool NAMED it — a Read, a Write, or
    a Bash `>` redirect. An agent that writes files by running a script names
    nothing, so its work was invisible until something happened to read the
    files back (reported: "I've yet to ever see any live coding or
    workings")."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def _write(self, rel, body=b"x"):
        # Split the relative path ourselves: os.path.join leaves an embedded "/"
        # alone, so on Windows the expected value would keep a stray forward
        # slash that the code under test correctly does not produce.
        path = os.path.join(self.dir, *rel.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as handle:
            handle.write(body)
        return path

    def test_a_file_a_script_created_is_reported(self):
        before = server.folder_file_times(self.dir)
        made = self._write("art/ship.png")
        changed = server.changed_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(changed, [made])

    def test_an_edited_file_is_reported(self):
        existing = self._write("art/ship.png", b"one")
        before = server.folder_file_times(self.dir)
        time.sleep(0.01)
        self._write("art/ship.png", b"two")
        changed = server.changed_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(changed, [existing])

    def test_untouched_files_are_not_reported(self):
        self._write("art/ship.png")
        before = server.folder_file_times(self.dir)
        changed = server.changed_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(changed, [])

    def test_build_output_is_not_watched(self):
        """A build would otherwise bury the files you care about."""
        before = server.folder_file_times(self.dir)
        for noisy in ("node_modules/pkg/a.js", "build/out.bin", ".git/objects/x"):
            self._write(noisy)
        real = self._write("art/ship.png")
        changed = server.changed_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(changed, [real])

    def test_a_flood_is_capped_newest_first(self):
        """One command can touch thousands of files; the viewer shows a few."""
        before = server.folder_file_times(self.dir)
        for index in range(40):
            self._write(f"out/file{index:02d}.txt")
            time.sleep(0.001)
        changed = server.changed_files_since(
            before, server.folder_file_times(self.dir), limit=8
        )
        self.assertEqual(len(changed), 8)
        self.assertIn("file39.txt", changed[0])

    def test_a_deleted_file_is_reported_as_deleted(self):
        gone = self._write("art/old.png")
        before = server.folder_file_times(self.dir)
        os.unlink(gone)
        deleted = server.deleted_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(deleted, [gone])

    def test_an_untouched_file_is_not_reported_as_deleted(self):
        self._write("art/kept.png")
        before = server.folder_file_times(self.dir)
        deleted = server.deleted_files_since(
            before, server.folder_file_times(self.dir)
        )
        self.assertEqual(deleted, [])

    def test_a_missing_folder_is_not_a_crash(self):
        self.assertEqual(server.folder_file_times("/nope/not/here"), {})
        self.assertEqual(server.folder_file_times(""), {})

    def test_the_watch_stays_cheap(self):
        """Measured at 25ms for 6,427 files -- it runs around every command."""
        for index in range(400):
            self._write(f"many/f{index}.txt")
        started = time.monotonic()
        server.folder_file_times(self.dir)
        elapsed = time.monotonic() - started
        self.assertLess(elapsed, 1.0, f"walk took {elapsed:.2f}s")

    def test_codex_commands_use_the_same_changed_file_watch(self):
        source = inspect.getsource(server.stream_codex)
        self.assertIn("command_snapshots[command_id] = folder_file_times(cwd)", source)
        self.assertIn("changed_files_since(before, after)", source)
        self.assertIn("deleted_files_since(before, after)", source)
        self.assertIn('"file_op": "write"', source)
        self.assertIn('"file_op": "delete"', source)
        self.assertIn('"file_path": path', source)


class ProjectImageViewTests(unittest.TestCase):
    """Pictures a project produces need somewhere to be seen.

    An agent wrote three ship PNGs and none of them showed up: Code filters
    images out, Docs is words, and All buries them among 1200 entries
    (reported: "even though it did that work....i dont see it")."""

    def test_images_mode_shows_pictures(self):
        for name in ("ship.png", "art.JPG", "logo.svg", "frame.webp"):
            self.assertTrue(
                commands._project_file_visible("images", name),
                f"{name} was hidden from the images view",
            )

    def test_images_mode_hides_everything_else(self):
        for name in ("main.dart", "README.md", "notes.txt", "game.tscn"):
            self.assertFalse(
                commands._project_file_visible("images", name),
                f"{name} leaked into the images view",
            )

    def test_code_still_hides_images(self):
        """The whole reason the images view exists."""
        self.assertFalse(commands._project_file_visible("code", "ship.png"))

    def test_all_still_shows_everything(self):
        self.assertTrue(commands._project_file_visible("all", "ship.png"))
        self.assertTrue(commands._project_file_visible("all", "main.dart"))

    def test_docs_is_unchanged(self):
        self.assertTrue(commands._project_file_visible("docs", "README.md"))
        self.assertFalse(commands._project_file_visible("docs", "ship.png"))

    def test_the_tree_serves_only_pictures_in_the_images_view(self):
        with tempfile.TemporaryDirectory() as folder:
            os.makedirs(os.path.join(folder, "art"))
            for rel in ("art/ship.png", "art/notes.md", "main.dart"):
                with open(os.path.join(folder, rel), "wb") as handle:
                    handle.write(b"x")
            payload = commands._project_files_payload(root=folder, mode="images")
            names = {
                entry["name"] for entry in payload["entries"] if not entry["is_dir"]
            }
            self.assertEqual(names, {"ship.png"})

    def test_an_unknown_mode_still_falls_back_to_all(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "main.dart"), "wb") as handle:
                handle.write(b"x")
            payload = commands._project_files_payload(root=folder, mode="nonsense")
            self.assertEqual(payload["mode"], "all")


class ContextRepairConvergenceTests(unittest.TestCase):
    """The startup repair must stop repairing.

    It reported "repaired 12 sessions" on every single start, forever: it
    rewrote each one with an identical context and returned True, because a
    transcript that genuinely exceeds the model's limit still trips the
    guards on the next pass. Two costs — 3.8s of startup work that changed
    nothing, and rewriting the files churned their modification times, which
    invalidated the session-list cache on every restart."""

    def _session(self, context):
        return {"id": "s", "agent": "claude", "context": dict(context)}

    def test_an_identical_replacement_is_not_a_repair(self):
        context = {"used": 833856, "limit": 200000, "percent": 100.0}
        session = self._session(context)
        old_meta = server.claude_session_metadata
        server.claude_session_metadata = lambda _p: {"context": dict(context)}
        try:
            with tempfile.NamedTemporaryFile(suffix=".jsonl", delete=False) as fh:
                path = fh.name
            self.assertFalse(
                server.repair_inflated_claude_context(session, path),
                "reported a repair while changing nothing",
            )
            self.assertEqual(session["context"], context)
        finally:
            server.claude_session_metadata = old_meta
            os.unlink(path)

    def test_a_genuinely_different_replacement_still_repairs(self):
        session = self._session({"used": 833856, "limit": 200000, "percent": 100.0})
        better = {"used": 120000, "limit": 200000, "percent": 60.0}
        old_meta = server.claude_session_metadata
        server.claude_session_metadata = lambda _p: {"context": dict(better)}
        try:
            with tempfile.NamedTemporaryFile(suffix=".jsonl", delete=False) as fh:
                path = fh.name
            self.assertTrue(server.repair_inflated_claude_context(session, path))
            self.assertEqual(session["context"], better)
        finally:
            server.claude_session_metadata = old_meta
            os.unlink(path)

    def test_a_healthy_session_is_left_alone(self):
        session = self._session({"used": 1000, "limit": 200000, "percent": 0.5})
        self.assertFalse(server.repair_inflated_claude_context(session, ""))

    def test_non_claude_sessions_are_ignored(self):
        session = {"id": "c", "agent": "codex",
                   "context": {"used": 999999, "limit": 1000, "percent": 100.0}}
        self.assertFalse(server.repair_inflated_claude_context(session, ""))


class SessionListCacheTests(unittest.TestCase):
    """The session list is rebuilt only when a session file actually changes.

    Building it costs ~145ms of summarising 342 records, paid on every launch,
    tab switch and background refresh. A stale list would be far worse than a
    slow one, so these tests care mostly about invalidation."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._old_dir = server.SESS_DIR
        server.SESS_DIR = self._tmp.name
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_RECORD_CACHE.clear()

    def tearDown(self):
        server.SESS_DIR = self._old_dir
        server._SESSION_LIST_CACHE.clear()
        server._SESSION_RECORD_CACHE.clear()
        self._tmp.cleanup()

    def _write(self, session_id, title="Session"):
        path = os.path.join(self._tmp.name, f"{session_id}.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(
                {"id": session_id, "title": title, "agent": "claude",
                 "cwd": "/tmp", "user_created": True, "turns": []},
                handle,
            )
        return path

    def test_an_unchanged_folder_is_not_rebuilt(self):
        self._write("a")
        first = server.ui_list_sessions_payload("all")
        second = server.ui_list_sessions_payload("all")
        self.assertIs(first, second, "rebuilt despite nothing changing")

    def test_a_new_session_appears(self):
        self._write("a")
        self.assertEqual(len(server.ui_list_sessions_payload("all")), 1)
        time.sleep(0.01)
        self._write("b")
        self.assertEqual(len(server.ui_list_sessions_payload("all")), 2)

    def test_a_deleted_session_disappears(self):
        path = self._write("a")
        self._write("b")
        self.assertEqual(len(server.ui_list_sessions_payload("all")), 2)
        os.remove(path)
        self.assertEqual(len(server.ui_list_sessions_payload("all")), 1)

    def test_an_edited_session_shows_its_new_title(self):
        self._write("a", title="Before")
        self.assertEqual(server.ui_list_sessions_payload("all")[0]["title"], "Before")
        time.sleep(0.01)
        self._write("a", title="After")
        server._SESSION_RECORD_CACHE.clear()
        self.assertEqual(server.ui_list_sessions_payload("all")[0]["title"], "After")

    def test_each_scope_is_cached_separately(self):
        self._write("a")
        every = server.ui_list_sessions_payload("all")
        primary = server.ui_list_sessions_payload("primary")
        self.assertIsNot(every, primary)

    def test_a_missing_folder_does_not_raise(self):
        server.SESS_DIR = os.path.join(self._tmp.name, "gone")
        self.assertEqual(server.ui_list_sessions_payload("all"), [])


class NonBlockingStatusTests(unittest.TestCase):
    """Nothing the UI draws may wait on a slow probe.

    Measured 2026-07-30: reading Claude's usage ran `claude -p /usage`, which
    spawns the whole CLI — a flat 2.0s on a request the UI blocks on to draw
    one chip. Probing connectors ran the Qwen MCP bridge at 1.7s, and the
    Options panel hit it every 15 seconds. Both now answer from what is known
    and refresh behind the scenes."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._old_file = server.USAGE_LIMIT_CACHE_FILE
        server.USAGE_LIMIT_CACHE_FILE = os.path.join(self._tmp.name, "limits.json")
        server.LIMIT_CACHE.clear()
        self._old_claude = server.claude_usage_limits
        self._old_bridge = server.run_qwen_mcp_bridge
        server.CONNECTOR_CACHE.update({"time": 0.0, "value": [], "refreshing": False})

    def tearDown(self):
        # These refresh in the background by design, so wait for any in-flight
        # one before removing the folder it writes into — otherwise the test
        # races its own subject.
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            with server.LIMIT_REFRESH_LOCK:
                busy = bool(server.LIMIT_REFRESHING)
            with server.CONNECTOR_REFRESH_LOCK:
                busy = busy or bool(server.CONNECTOR_CACHE.get("refreshing"))
            if not busy:
                break
            time.sleep(0.02)
        server.USAGE_LIMIT_CACHE_FILE = self._old_file
        server.claude_usage_limits = self._old_claude
        server.run_qwen_mcp_bridge = self._old_bridge
        server.LIMIT_CACHE.clear()
        server.CONNECTOR_CACHE.update({"time": 0.0, "value": [], "refreshing": False})
        self._tmp.cleanup()

    def test_usage_limits_never_waits_on_the_cli(self):
        started = []

        def slow():
            started.append(1)
            time.sleep(2.0)
            return {"agent_key": "claude", "provider": "Claude", "windows": []}

        server.claude_usage_limits = slow
        began = time.perf_counter()
        result = server.usage_limits("claude")
        elapsed = time.perf_counter() - began
        self.assertLess(elapsed, 0.3, f"blocked for {elapsed:.2f}s")
        self.assertEqual(result.get("agent_key"), "claude")

    def test_a_restart_shows_the_last_known_figure(self):
        server.save_json(
            server.USAGE_LIMIT_CACHE_FILE,
            {"claude": {"agent_key": "claude", "windows": [{"used_percent": 17}]}},
        )
        server.LIMIT_CACHE.clear()
        server.claude_usage_limits = lambda: {"agent_key": "claude", "windows": []}
        result = server.usage_limits("claude")
        self.assertEqual(result["windows"][0]["used_percent"], 17)

    def test_connectors_never_wait_unless_asked_to(self):
        def slow(*_args, **_kwargs):
            time.sleep(2.0)
            return {"connectors": [{"name": "x"}]}

        server.run_qwen_mcp_bridge = slow
        began = time.perf_counter()
        server.connector_statuses()
        self.assertLess(time.perf_counter() - began, 0.3, "blocked the panel")

    def test_the_refresh_button_still_waits(self):
        """force=True is the user pressing Refresh and watching a spinner."""
        server.run_qwen_mcp_bridge = lambda *a, **k: {"connectors": [{"name": "y"}]}
        value = server.connector_statuses(force=True)
        self.assertEqual(value, [{"name": "y"}])

    def test_a_failing_probe_does_not_wedge_the_panel(self):
        def boom(*_args, **_kwargs):
            raise RuntimeError("bridge down")

        server.run_qwen_mcp_bridge = boom
        self.assertEqual(server.connector_statuses(), [])
        server.connector_statuses(force=True)  # must not raise


class SessionTrimDiskCacheTests(unittest.TestCase):
    """Trimmed records for oversized sessions survive a bridge restart.

    The in-memory cache starts empty every restart, so the first listing paid
    the full cost again — 0.63s, exactly when the app is starting and asking
    for it. Measured: 15 oversized sessions account for 0.35s of the 0.42s
    cold build and serialise to 0.03MB, so only those are persisted."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._old_dir = server.SESS_DIR
        self._old_file = server.SESSION_TRIM_CACHE_FILE
        self._old_limit = server._SESSION_CACHE_MAX_BYTES
        # Boundary correction (2026-09-17): production never puts the
        # config-level trim cache inside SESS_DIR -- SESSION_TRIM_CACHE_FILE
        # lives beside config.json, one directory up from the session
        # records. Sharing one directory here put the cache's own JSON
        # where the real session scanner would see it, so a later listing
        # correctly quarantined it as an invalid session record and the
        # "saved copy" this class tests for was never actually there to
        # read. Two distinct locations under the same owned temp root,
        # matching the real topology, without changing production.
        sessions_dir = os.path.join(self._tmp.name, "sessions")
        os.makedirs(sessions_dir, exist_ok=True)
        server.SESS_DIR = sessions_dir
        server.SESSION_TRIM_CACHE_FILE = os.path.join(self._tmp.name, "sum.json")
        server._SESSION_CACHE_MAX_BYTES = 10  # everything counts as oversized
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_TRIM_DISK = None
        path = os.path.join(sessions_dir, "big.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(
                {"id": "big", "title": "Big", "agent": "claude", "cwd": "/tmp",
                 "user_created": True,
                 "turns": [{"id": "t1", "status": "completed", "prompt": "hello",
                            "items": [{"type": "agentMessage", "text": "x" * 500}]}]},
                handle,
            )
        self.path = path

    def tearDown(self):
        server.SESS_DIR = self._old_dir
        server.SESSION_TRIM_CACHE_FILE = self._old_file
        server._SESSION_CACHE_MAX_BYTES = self._old_limit
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_TRIM_DISK = None
        self._tmp.cleanup()

    def test_a_restart_reads_the_saved_copy_instead_of_the_file(self):
        server.local_session_records()
        # Simulate a restart: memory cleared, disk copy intact.
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_TRIM_DISK = None
        calls = []
        real = server.load_json

        def counting(path, default=None):
            if path == self.path:
                calls.append(path)
            return real(path, default)

        server.load_json = counting
        try:
            records = server.local_session_records()
        finally:
            server.load_json = real
        self.assertEqual(len(records), 1)
        self.assertEqual(calls, [], "re-read the session despite a saved copy")
        self.assertEqual(records[0][1]["_crews_summary"]["turn_count"], 1)

    def test_an_edited_session_is_re_read(self):
        server.local_session_records()
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_TRIM_DISK = None
        time.sleep(1.1)
        with open(self.path, "w", encoding="utf-8") as handle:
            json.dump(
                {"id": "big", "title": "Big", "agent": "claude", "cwd": "/tmp",
                 "user_created": True,
                 "turns": [{"id": "a", "status": "completed", "items": []},
                           {"id": "b", "status": "completed", "items": []}]},
                handle,
            )
        records = server.local_session_records()
        self.assertEqual(records[0][1]["_crews_summary"]["turn_count"], 2)

    def test_only_the_current_fingerprint_is_kept(self):
        server.local_session_records()
        server._SESSION_RECORD_CACHE.clear()
        server._SESSION_TRIM_DISK = None
        time.sleep(1.1)
        with open(self.path, "a", encoding="utf-8") as handle:
            handle.write(" ")
        server.local_session_records()
        stored = server.load_json(server.SESSION_TRIM_CACHE_FILE, {}) or {}
        self.assertEqual(len(stored), 1, "old fingerprints were not pruned")

    def test_a_corrupt_saved_copy_is_ignored(self):
        with open(server.SESSION_TRIM_CACHE_FILE, "w", encoding="utf-8") as handle:
            handle.write("not json at all")
        server._SESSION_TRIM_DISK = None
        records = server.local_session_records()
        self.assertEqual(len(records), 1)


class CodexLaunchDirectoryTests(unittest.TestCase):
    """A Codex turn runs where the session says to run.

    Reported: a session created with an explicit folder edited files in that
    folder's PARENT. stream_codex inferred a project root first and then wrote
    it back over session["cwd"], so the caller's directory was both ignored and
    lost. Claude and Hermes have always used session["cwd"] directly."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.parent = os.path.join(self._tmp.name, "repo")
        self.child = os.path.join(self.parent, "subfolder")
        os.makedirs(self.child)
        # A marker on the parent is what inference would latch onto.
        os.makedirs(os.path.join(self.parent, ".git"), exist_ok=True)

    def tearDown(self):
        self._tmp.cleanup()

    def test_an_explicit_folder_is_used_not_its_parent(self):
        session = {"id": "s", "agent": "codex", "cwd": self.child,
                   "project_root": self.parent}
        self.assertEqual(server.codex_launch_cwd(session), self.child)

    def test_a_worker_stays_inside_its_worktree(self):
        """Isolation must survive: a worker's cwd IS its worktree."""
        session = {"id": "w", "agent": "codex", "cwd": self.child,
                   "worktree_path": self.child, "project_root": self.parent}
        self.assertEqual(server.codex_launch_cwd(session), self.child)

    def test_a_session_with_no_folder_falls_back_to_inference(self):
        session = {"id": "n", "agent": "codex", "cwd": "",
                   "project_root": self.parent}
        self.assertEqual(server.codex_launch_cwd(session), self.parent)

    def test_a_folder_that_no_longer_exists_falls_back(self):
        session = {"id": "g", "agent": "codex",
                   "cwd": os.path.join(self._tmp.name, "deleted"),
                   "project_root": self.parent}
        self.assertEqual(server.codex_launch_cwd(session), self.parent)

    def test_junk_never_raises(self):
        for session in ({}, {"cwd": None}, {"cwd": "   "}):
            self.assertTrue(os.path.isabs(server.codex_launch_cwd(session)))


class TrimmedSessionCacheTests(unittest.TestCase):
    """Sessions too large to cache whole are cached WITHOUT their transcript,
    with the three summary fields precomputed.

    ui_session_summary() always knew how to read `_crews_summary` "so the list
    view never re-parses tens of MB to render one row" — but nothing wrote
    one, so it never happened. Measured 2026-07-30: 20 of 359 sessions held
    221MB of the 247MB total and were re-read on every listing, which is why
    the session list and project list each took ~0.5s every time.

    The bar these tests hold: a trimmed record must produce exactly what the
    full record produced. A faster list that says something different is not
    a fix."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._old_dir = server.SESS_DIR
        self._old_limit = server._SESSION_CACHE_MAX_BYTES
        server.SESS_DIR = self._tmp.name
        server._SESSION_RECORD_CACHE.clear()

    def tearDown(self):
        server.SESS_DIR = self._old_dir
        server._SESSION_CACHE_MAX_BYTES = self._old_limit
        server._SESSION_RECORD_CACHE.clear()
        self._tmp.cleanup()

    def _write(self, session_id, turns):
        path = os.path.join(self._tmp.name, f"{session_id}.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(
                {
                    "id": session_id,
                    "title": f"Session {session_id}",
                    "agent": "claude",
                    "cwd": "/tmp",
                    "user_created": True,
                    "turns": turns,
                },
                handle,
            )
        return path

    def _big_turns(self, count=6):
        return [
            {
                "id": f"turn-{index}",
                "created_at": f"2026-07-30T0{index}:00:00Z",
                "status": "completed",
                "prompt": f"prompt number {index}",
                "items": [{"type": "agentMessage", "text": "x" * 400}],
            }
            for index in range(count)
        ]

    def test_a_big_session_is_cached_without_its_transcript(self):
        self._write("big", self._big_turns())
        server._SESSION_CACHE_MAX_BYTES = 10  # force the trimmed path
        server.local_session_records()
        cached = list(server._SESSION_RECORD_CACHE.values())
        self.assertEqual(len(cached), 1)
        record = cached[0][1]
        self.assertNotIn("turns", record, "the transcript was kept")
        self.assertIn("_crews_summary", record, "no precomputed summary written")
        self.assertEqual(record["_crews_summary"]["turn_count"], 6)

    def test_the_summary_is_identical_either_way(self):
        """The whole point — trimming must not change what the list shows."""
        self._write("same", self._big_turns())
        server._SESSION_CACHE_MAX_BYTES = 10_000_000  # cache whole
        server._SESSION_RECORD_CACHE.clear()
        whole = [
            server.ui_session_summary(rec) for _p, rec in server.local_session_records()
        ]
        server._SESSION_CACHE_MAX_BYTES = 10  # cache trimmed
        server._SESSION_RECORD_CACHE.clear()
        server.local_session_records()  # first pass reads and trims
        trimmed = [
            server.ui_session_summary(rec) for _p, rec in server.local_session_records()
        ]
        self.assertEqual(
            json.dumps(trimmed, sort_keys=True), json.dumps(whole, sort_keys=True)
        )

    def test_full_still_returns_the_transcript(self):
        """Callers that genuinely need turns ask for full=True."""
        self._write("full", self._big_turns())
        server._SESSION_CACHE_MAX_BYTES = 10
        server.local_session_records()  # poison the cache with a trimmed copy
        records = server.local_session_records(full=True)
        self.assertEqual(len(records), 1)
        self.assertEqual(len(records[0][1]["turns"]), 6)

    def test_a_small_session_is_still_cached_whole(self):
        self._write("small", [{"id": "t", "status": "completed", "items": []}])
        server.local_session_records()
        record = list(server._SESSION_RECORD_CACHE.values())[0][1]
        self.assertIn("turns", record)

    def test_an_edited_session_is_re_read(self):
        path = self._write("edit", self._big_turns(2))
        server._SESSION_CACHE_MAX_BYTES = 10
        first = server.local_session_records()
        self.assertEqual(first[0][1]["_crews_summary"]["turn_count"], 2)
        time.sleep(1.1)
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(
                {"id": "edit", "title": "Session edit", "agent": "claude",
                 "cwd": "/tmp", "user_created": True, "turns": self._big_turns(5)},
                handle,
            )
        again = server.local_session_records()
        self.assertEqual(again[0][1]["_crews_summary"]["turn_count"], 5)


class CatalogPersistenceTests(unittest.TestCase):
    """Parsed client catalogs are cached to disk so a bridge restart doesn't
    re-scan ~475MB of client binaries (measured 4.48s cold, 0.00s from the
    saved copy). The risk this guards is the one that started this whole
    effort: a cached list going stale and quietly hiding a new model. The
    cache key is the file's own path+size+mtime, so an updated client rescans."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._old_file = server.PROGRAM_CATALOG_CACHE_FILE
        server.PROGRAM_CATALOG_CACHE_FILE = os.path.join(self._tmp.name, "cat.json")
        server._PROGRAM_CATALOG_CACHE.clear()
        self.path = os.path.join(self._tmp.name, "fake-cli")
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write("v1")

    def tearDown(self):
        server.PROGRAM_CATALOG_CACHE_FILE = self._old_file
        server._PROGRAM_CATALOG_CACHE.clear()
        self._tmp.cleanup()

    def test_the_file_is_only_parsed_once(self):
        calls = []

        def parser(text):
            calls.append(text)
            return [{"value": text, "listed": True}]

        first = server._cached_program_catalog("fake", self.path, parser)
        second = server._cached_program_catalog("fake", self.path, parser)
        self.assertEqual(first, second)
        self.assertEqual(len(calls), 1, "parsed more than once")

    def test_a_restart_reads_the_saved_copy_without_parsing(self):
        server._cached_program_catalog(
            "fake", self.path, lambda text: [{"value": text, "listed": True}]
        )
        # Simulate a fresh process: memory gone, disk cache intact.
        server._PROGRAM_CATALOG_CACHE.clear()
        calls = []

        def parser(text):
            calls.append(text)
            return []

        catalog = server._cached_program_catalog("fake", self.path, parser)
        self.assertEqual(catalog, [{"value": "v1", "listed": True}])
        self.assertEqual(calls, [], "re-parsed despite a valid saved copy")

    def test_an_updated_client_is_rescanned(self):
        """The whole point. A new client version must not serve the old list."""
        server._cached_program_catalog(
            "fake", self.path, lambda text: [{"value": text, "listed": True}]
        )
        server._PROGRAM_CATALOG_CACHE.clear()
        time.sleep(1.1)  # mtime has second resolution
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write("v2-with-a-new-model")
        catalog = server._cached_program_catalog(
            "fake", self.path, lambda text: [{"value": text, "listed": True}]
        )
        self.assertEqual(catalog, [{"value": "v2-with-a-new-model", "listed": True}])

    def test_one_entry_per_client_is_kept(self):
        server._cached_program_catalog("fake", self.path, lambda t: [{"value": t}])
        server._PROGRAM_CATALOG_CACHE.clear()
        time.sleep(1.1)
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write("v2")
        server._cached_program_catalog("fake", self.path, lambda t: [{"value": t}])
        stored = server.load_json(server.PROGRAM_CATALOG_CACHE_FILE, {}) or {}
        fake_keys = [k for k in stored if k.startswith("fake|")]
        self.assertEqual(len(fake_keys), 1, "old fingerprints were not pruned")

    def test_an_unreadable_file_yields_nothing_and_does_not_raise(self):
        self.assertEqual(
            server._cached_program_catalog("fake", "/no/such/file", lambda t: [{"x": 1}]),
            [],
        )


class ClientToolToggleTests(unittest.TestCase):
    """The Tools panel's switches. Global, not per project, because the cost
    of leaving a server connected was measured rather than assumed: all three
    of this machine's MCP servers together — Godot's ~200 tools included — add
    105 prompt tokens per Claude turn, identical across repeated runs. The
    clients defer tool schemas until used."""

    def setUp(self):
        self._old_config = server.CONFIG_FILE
        self._tmp = tempfile.TemporaryDirectory()
        server.CONFIG_FILE = os.path.join(self._tmp.name, "config.json")

    def tearDown(self):
        server.CONFIG_FILE = self._old_config
        self._tmp.cleanup()

    def test_nothing_is_off_to_begin_with(self):
        self.assertEqual(server.disabled_mcp_servers({}), {})

    def test_switching_off_persists_and_switching_on_clears_it(self):
        server.set_mcp_server_enabled("codex", "supabase", False)
        self.assertEqual(
            server.disabled_mcp_servers().get("codex"), {"supabase"}
        )
        server.set_mcp_server_enabled("codex", "supabase", True)
        self.assertEqual(server.disabled_mcp_servers().get("codex"), set())

    def test_switches_are_per_client_not_shared(self):
        server.set_mcp_server_enabled("codex", "blender", False)
        disabled = server.disabled_mcp_servers()
        self.assertEqual(disabled.get("codex"), {"blender"})
        self.assertNotIn("blender", disabled.get("claude") or set())

    def test_switching_off_twice_does_not_duplicate(self):
        server.set_mcp_server_enabled("codex", "godot", False)
        server.set_mcp_server_enabled("codex", "godot", False)
        self.assertEqual(server.disabled_mcp_servers().get("codex"), {"godot"})

    def test_a_missing_name_or_agent_is_refused(self):
        for agent, name in (("", "supabase"), ("codex", ""), ("", "")):
            with self.assertRaises(RuntimeError):
                server.set_mcp_server_enabled(agent, name, False)

    def test_malformed_stored_state_is_ignored_not_crashed(self):
        for junk in ({"disabled_mcp_servers": "nope"},
                     {"disabled_mcp_servers": {"codex": "nope"}},
                     {"disabled_mcp_servers": {"codex": None}}):
            self.assertIsInstance(server.disabled_mcp_servers(junk), dict)

    def test_the_payload_states_the_measured_token_cost(self):
        """The panel must say switching off doesn't save money — otherwise
        people turn things off for the wrong reason."""
        payload = server.client_tools_payload({})
        self.assertIn("105 tokens", payload["token_cost_note"])
        self.assertIn("Measured", payload["token_cost_note"])

    def test_a_client_hanging_server_is_marked_blocked(self):
        """Claude's `codex` MCP hangs its startup handshake, so Crews refuses
        it whatever the switch says — the UI shows that rather than a switch
        that appears to work."""
        self.assertIn("codex", server.CLAUDE_MCP_DENYLIST)
        # A fixed server list, so the result never depends on what this
        # machine's own ~/.claude.json happens to hold.
        with mock.patch.object(
            server, "claude_mcp_servers_available", return_value={"codex": {}, "files": {}}
        ):
            payload = server.client_tools_payload({})
        claude = next(c for c in payload["clients"] if c["key"] == "claude")
        blocked = {s["name"]: s["blocked"] for s in claude["servers"]}
        self.assertEqual(blocked, {"codex": True, "files": False})


class OrchestrationPolicyTests(unittest.TestCase):
    """The smart-mode policy injected on every Claude turn. Retuned for the
    Claude 5 family (v4.3.3): those models delegate readily, verify their own
    work unasked, and write long. The previous wording was written against
    models that needed the opposite encouragement.

    These assertions exist so a future edit can't quietly put the old
    direction back — each one cost real tokens to discover."""

    POLICY = None

    def setUp(self):
        self.POLICY = server.CLAUDE_SMART_ORCHESTRATION_PROMPT

    def test_delegation_is_capped_and_the_overhead_is_stated(self):
        self.assertIn("at most one worker", self.POLICY)
        # The reason matters: a bare cap reads as arbitrary and gets ignored.
        self.assertIn("multiply cost and time", self.POLICY)

    def test_subagents_are_not_for_verifying_own_work(self):
        self.assertIn("Do not use a subagent to review", self.POLICY)

    def test_delegated_work_is_not_redone(self):
        self.assertIn("commit to it", self.POLICY)
        self.assertIn("re-derive its findings", self.POLICY)

    def test_parallel_workers_are_launched_together(self):
        self.assertIn("send them in one message", self.POLICY)

    def test_the_over_verification_mandate_is_gone(self):
        """Telling these models to verify produces redundant passes, not
        better ones. The honesty rule replaces it."""
        for stale in ("verify its result", "verify the worker"):
            self.assertNotIn(stale, self.POLICY)

    def test_honesty_requirement_survived_the_retune(self):
        """Not claiming unverified work as done is a REPORTING rule, not a
        request for extra checking — it stays regardless of model."""
        self.assertIn("never present unverified work as done", self.POLICY)
        self.assertIn("what you verified and what you did not", self.POLICY)

    def test_scope_and_length_guidance_present(self):
        self.assertIn("at the scope intended", self.POLICY)
        self.assertIn("cannot happen", self.POLICY)
        self.assertIn("Lead with the outcome", self.POLICY)

    def test_routing_table_still_names_a_model_per_tier(self):
        for model in ("Haiku", "Sonnet", "Opus"):
            self.assertIn(model, self.POLICY)

    def test_policy_only_ships_in_smart_mode(self):
        """Direct mode must not carry the delegation policy — the user turned
        orchestration off."""
        self.assertTrue(server.CLAUDE_SMART_AGENTS_JSON.startswith("{"))
        self.assertIn("workbench-researcher", server.CLAUDE_SMART_AGENTS)


class SupportedAgentTests(unittest.TestCase):
    """Client availability is per machine and account, not a maintainer-wide
    retirement decision."""

    def test_supported_adapters_are_available_for_detection(self):
        for key in ("claude", "codex", "gemini", "hermes"):
            self.assertIn(key, server.SELECTABLE_FIXED_AGENTS)

    def test_gemini_read_paths_remain_available(self):
        self.assertEqual(server.normalize_ui_agent_key("gemini"), "gemini")
        self.assertTrue(server.UI_MODEL_OPTIONS.get("gemini"))
        self.assertTrue(server.UI_EFFORT_OPTIONS.get("gemini"))


class CodexVisibleWorkTests(unittest.TestCase):
    """v4.3.3. Reported: a 19-minute Codex turn on GPT-5.6 applied 20 patches
    across 6 files and the window showed nothing at all — "it didn't show me a
    single live code edit while it was doing all this".

    The items below are captured verbatim from a real `codex exec --json`
    stream (gpt-5.6-sol, 2026-07-28), so a change to Codex's stream format
    fails these rather than silently blanking the window again."""

    STARTED = {
        "id": "item_2",
        "type": "file_change",
        "changes": [{"path": "/home/tester/p/codeop-app/src/App.tsx", "kind": "update"}],
        "status": "in_progress",
    }
    COMPLETED = {
        "id": "item_2",
        "type": "file_change",
        "changes": [{"path": "/home/tester/p/codeop-app/src/App.tsx", "kind": "update"}],
        "status": "completed",
    }

    def test_edit_carries_the_path_the_code_pane_follows(self):
        """The whole bug in one assertion: without file_path the code pane
        never opens what the agent is editing. It was only ever set on the
        Claude path."""
        for started in (True, False):
            events = server.codex_file_change_events(self.STARTED, started=started)
            self.assertEqual(len(events), 1)
            self.assertEqual(
                events[0]["file_path"], "/home/tester/p/codeop-app/src/App.tsx"
            )

    def test_line_is_readable_not_raw_json(self):
        """It used to emit json.dumps(changes) straight into the work log."""
        started = server.codex_file_change_events(self.STARTED, started=True)[0]
        done = server.codex_file_change_events(self.COMPLETED, started=False)[0]
        self.assertEqual(started["content"], "Editing App.tsx")
        self.assertEqual(done["content"], "Edited App.tsx")
        for event in (started, done):
            self.assertNotIn("{", event["content"])

    def test_completed_pass_marks_the_write_as_landed(self):
        """'tool_done' is the UI's signal that the file is safe to re-read;
        the in-progress pass must not claim that."""
        self.assertEqual(
            server.codex_file_change_events(self.STARTED, started=True)[0]["kind"],
            "tool",
        )
        self.assertEqual(
            server.codex_file_change_events(self.COMPLETED, started=False)[0]["kind"],
            "tool_done",
        )

    def test_add_and_delete_read_correctly_and_junk_is_dropped(self):
        created = server.codex_file_change_events(
            {"changes": [{"path": "/a/new.ts", "kind": "add"}]}, started=False
        )
        self.assertEqual(created[0]["content"], "Created new.ts")
        removed = server.codex_file_change_events(
            {"changes": [{"path": "/a/old.ts", "kind": "delete"}]}, started=False
        )
        self.assertEqual(removed[0]["content"], "Deleted old.ts")
        # No changes, a non-list, a pathless entry -> nothing, never a crash.
        self.assertEqual(server.codex_file_change_events({}, started=False), [])
        self.assertEqual(
            server.codex_file_change_events({"changes": "nope"}, started=False), []
        )
        self.assertEqual(
            server.codex_file_change_events(
                {"changes": [{"kind": "update"}]}, started=False
            ),
            [],
        )

    def test_multi_file_patch_reports_every_file(self):
        events = server.codex_file_change_events(
            {
                "changes": [
                    {"path": "/a/screen.rs", "kind": "update"},
                    {"path": "/a/webrtc.ts", "kind": "update"},
                ]
            },
            started=False,
        )
        self.assertEqual(
            [event["content"] for event in events],
            ["Edited screen.rs", "Edited webrtc.ts"],
        )


class CodexTokenReportingTests(unittest.TestCase):
    """v4.3.3. Reported: "136.3k in?? that's impossible" — and it was, but not
    because of a counting error. Codex's `total_token_usage` is the running
    total for the WHOLE thread, and every model step re-sends the entire
    conversation, so it is the sum of all those re-sends. Printing it on a
    single message made one question look like it cost millions.

    Numbers below are from the real session that prompted it (thread
    019fab50): 69 steps, 6,153,606 total input, 97% of it cache re-reads."""

    def _rollout(self, tmpdir):
        path = os.path.join(tmpdir, "rollout-test.jsonl")
        with open(path, "w", encoding="utf-8") as handle:
            for last_in, total_in in ((14770, 14770), (33441, 136301)):
                handle.write(
                    json.dumps(
                        {
                            "type": "event_msg",
                            "payload": {
                                "type": "token_count",
                                "info": {
                                    "model_context_window": 258400,
                                    "last_token_usage": {
                                        "input_tokens": last_in,
                                        "cached_input_tokens": 29440,
                                        "output_tokens": 150,
                                    },
                                    "total_token_usage": {
                                        "input_tokens": total_in,
                                        "cached_input_tokens": 98816,
                                        "output_tokens": 2127,
                                    },
                                },
                            },
                        }
                    )
                    + "\n"
                )
        return path

    def test_message_shows_this_step_not_the_thread_total(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            path = self._rollout(tmpdir)
            old = server.codex_thread_rollout_path
            server.codex_thread_rollout_path = lambda _tid: path
            try:
                usage = server.codex_live_usage_from_rollout_tail("thread")
            finally:
                server.codex_thread_rollout_path = old
        # This step, which is what the bubble is about...
        self.assertEqual(usage["input_tokens"], 33441)
        self.assertEqual(usage["output_tokens"], 150)
        self.assertEqual(usage["cache_read_input_tokens"], 29440)
        # ...not the thread's running total, which is what it used to show.
        self.assertNotEqual(usage["input_tokens"], 136301)
        # The running total is still carried, just not as the message figure.
        self.assertEqual(usage["session_input_tokens"], 136301)
        self.assertEqual(usage["session_output_tokens"], 2127)


class CodexPlanUsageTests(unittest.TestCase):
    """Codex is billed against a plan, not per token, and its embedded model
    catalog carries no price fields at all — so a dollar figure for Codex
    could only come from hand-typed rates. What it does report, on every
    model step, is how much of the plan window is used. That is measured, so
    that is what gets shown."""

    def _rollout(self, tmpdir, percents):
        path = os.path.join(tmpdir, "rollout-plan.jsonl")
        with open(path, "w", encoding="utf-8") as handle:
            for percent in percents:
                handle.write(
                    json.dumps(
                        {
                            "type": "event_msg",
                            "payload": {
                                "rate_limits": {
                                    "primary": {
                                        "used_percent": percent,
                                        "window_minutes": 10080,
                                    }
                                }
                            },
                        }
                    )
                    + "\n"
                )
        return path

    def test_reads_first_and_latest_plan_usage(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            path = self._rollout(tmpdir, [1.0, 1.5, 2.25])
            self.assertEqual(
                server.codex_plan_usage_from_rollout(path), (1.0, 2.25)
            )

    def test_a_thread_that_reported_none_yields_nothing(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            path = os.path.join(tmpdir, "empty.jsonl")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write('{"type": "event_msg", "payload": {}}\n')
            self.assertEqual(
                server.codex_plan_usage_from_rollout(path), (None, None)
            )
        self.assertEqual(
            server.codex_plan_usage_from_rollout("/no/such/file"), (None, None)
        )

    def test_malformed_reports_never_raise(self):
        for value in (None, {}, {"primary": None}, {"primary": {}},
                      {"primary": {"used_percent": "nope"}}):
            self.assertIsNone(server.codex_plan_usage(value))

    def test_plan_percent_reaches_the_usage_event(self):
        events = []
        server.emit_usage(
            events.append,
            {
                "input_tokens": 1000,
                "output_tokens": 50,
                "plan_used_percent": 1.0,
                "plan_delta_percent": 0.0,
            },
        )
        self.assertEqual(events[0]["plan_used_percent"], 1.0)
        # The 6.1M-token session measured on 2026-07-28 moved the plan by 0.
        self.assertEqual(events[0]["plan_delta_percent"], 0.0)


class ToolCountTests(unittest.TestCase):
    """Reported: a card read "Tools 59" for a Codex turn that made 64 tool
    calls. `tool_count` was `len(tool_parts)` — every work-log entry,
    including the agent's reasoning and reports, under a label reading
    "Tools"."""

    ENTRIES = [
        {"type": "command", "content": "$ pnpm build"},
        {"type": "file", "content": "Edited App.tsx"},
        {"type": "reasoning", "content": "considering the layout"},
        {"type": "report", "content": "summary of work"},
        {"type": "note", "content": "app annotation"},
        {"type": "tool", "content": "Editing webrtc.ts"},
    ]

    def test_only_tool_invocations_are_counted(self):
        # 6 work-log entries, 3 of which are actual tool calls.
        self.assertEqual(len(self.ENTRIES), 6)
        self.assertEqual(server.count_tool_calls(self.ENTRIES), 3)

    def test_narration_never_counts_as_a_tool(self):
        for kind in ("reasoning", "report", "note", "system"):
            self.assertEqual(
                server.count_tool_calls([{"type": kind, "content": "x"}]),
                0,
                f"{kind} is narration, not a tool call",
            )

    def test_junk_entries_are_ignored(self):
        self.assertEqual(server.count_tool_calls(None), 0)
        self.assertEqual(server.count_tool_calls(["not a dict", 7, None]), 0)
        self.assertEqual(server.count_tool_calls([{}]), 0)


class CodexPerTurnUsageTests(unittest.TestCase):
    """Codex's `turn.completed` usage is the RUNNING TOTAL for the thread, not
    the turn. Measured on one thread with two one-word turns:

        turn 1  in=16674  out=6
        turn 2  in=34129  out=12     <- turn 1 + turn 2

    So every finished message showed everything before it added up. Reported
    as "over 349.8k in" for a short question; the stored history shows the
    same shape, turn figures that only climb (4.1M, 4.4M, 6.8M, 7.1M, 8.3M)."""

    def test_second_turn_reports_only_its_own_cost(self):
        first, running = server.codex_turn_usage_delta(
            None, {"input_tokens": 16674, "output_tokens": 6}
        )
        self.assertEqual(first["input_tokens"], 16674)
        self.assertEqual(first["output_tokens"], 6)

        second, running = server.codex_turn_usage_delta(
            running, {"input_tokens": 34129, "output_tokens": 12}
        )
        # 34129 - 16674, not 34129.
        self.assertEqual(second["input_tokens"], 17455)
        self.assertEqual(second["output_tokens"], 6)
        # The running total is still available, just not as the turn figure.
        self.assertEqual(second["session_input_tokens"], 34129)
        self.assertEqual(running["input_tokens"], 34129)

    def test_cached_and_reasoning_are_differenced_too(self):
        _first, running = server.codex_turn_usage_delta(
            None,
            {
                "input_tokens": 1000,
                "output_tokens": 10,
                "cache_read_input_tokens": 800,
                "reasoning_tokens": 5,
            },
        )
        second, _running = server.codex_turn_usage_delta(
            running,
            {
                "input_tokens": 2500,
                "output_tokens": 25,
                "cache_read_input_tokens": 2000,
                "reasoning_tokens": 12,
            },
        )
        self.assertEqual(second["input_tokens"], 1500)
        self.assertEqual(second["cache_read_input_tokens"], 1200)
        self.assertEqual(second["reasoning_tokens"], 7)

    def test_a_reset_thread_is_not_reported_as_negative(self):
        """Codex restarts a thread when it overflows; the totals start over.
        Differencing against the old, larger total would go negative."""
        _first, running = server.codex_turn_usage_delta(
            None, {"input_tokens": 900000, "output_tokens": 5000}
        )
        after_reset, running = server.codex_turn_usage_delta(
            running, {"input_tokens": 12000, "output_tokens": 40}
        )
        self.assertEqual(after_reset["input_tokens"], 12000)
        self.assertEqual(after_reset["output_tokens"], 40)
        self.assertEqual(running["input_tokens"], 12000)

    def test_no_field_ever_goes_negative(self):
        _first, running = server.codex_turn_usage_delta(
            None, {"input_tokens": 500, "output_tokens": 10, "cache_read_input_tokens": 400}
        )
        # Same totals again (a turn that used nothing new) -> zeros, not -0.
        same, _ = server.codex_turn_usage_delta(
            running, {"input_tokens": 500, "output_tokens": 10, "cache_read_input_tokens": 400}
        )
        for field in ("input_tokens", "output_tokens", "cache_read_input_tokens"):
            self.assertGreaterEqual(same[field], 0)
            self.assertEqual(same[field], 0)


class CodexCachedTokenTests(unittest.TestCase):
    """Codex names the field `cached_input_tokens`; emit_usage only knew
    Claude's `cache_read_input_tokens`, so every Codex turn reported zero
    cache. With the cached share invisible, a turn that is mostly the same
    context re-sent each step looks entirely newly-billed — that is what made
    "6153.6k in" read as impossible when 97% of it was cache.

    Payload captured from a real turn.completed (gpt-5.6-sol, 2026-07-28)."""

    def test_codex_cached_input_tokens_are_reported(self):
        events = []
        server.emit_usage(
            events.append,
            {
                "input_tokens": 48165,
                "cached_input_tokens": 30208,
                "cache_write_input_tokens": 0,
                "output_tokens": 171,
                "reasoning_output_tokens": 45,
            },
        )
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["input_tokens"], 48165)
        self.assertEqual(events[0]["cache_read_input_tokens"], 30208)
        self.assertEqual(events[0]["reasoning_tokens"], 45)

    def test_claude_field_name_still_wins_when_both_are_present(self):
        events = []
        server.emit_usage(
            events.append,
            {
                "input_tokens": 100,
                "output_tokens": 10,
                "cache_read_input_tokens": 40,
                "cached_input_tokens": 999,
            },
        )
        self.assertEqual(events[0]["cache_read_input_tokens"], 40)


class ContextUsageTests(unittest.TestCase):
    def test_context_reaches_100_only_when_used_tokens_reach_the_window(self):
        almost = {"id": "almost", "agent": "local"}
        full = {"id": "full", "agent": "local"}

        self.assertTrue(
            server.update_context(
                almost,
                {"input_tokens": 999, "model_context_window": 1000},
                "test-model",
            )
        )
        self.assertTrue(
            server.update_context(
                full,
                {"input_tokens": 1000, "model_context_window": 1000},
                "test-model",
            )
        )

        self.assertEqual(almost["context"]["percent"], 99.9)
        self.assertEqual(full["context"]["percent"], 100.0)

    def test_claude_alias_context_limit_fills_context_without_usage_limit(self):
        session = {"id": "claude-context", "agent": "claude", "backend": {"model": "opus"}}

        changed = server.update_context(
            session,
            {
                "input_tokens": 1000,
                "cache_creation_input_tokens": 2000,
                "cache_read_input_tokens": 3000,
            },
            "opus",
        )

        self.assertTrue(changed)
        self.assertEqual(session["context"]["used"], 6000)
        self.assertEqual(session["context"]["limit"], 1_000_000)
        self.assertAlmostEqual(session["context"]["percent"], 0.6)
        self.assertEqual(session["context"]["cache_total_tokens"], 5000)

    def test_non_claude_context_still_requires_explicit_limit(self):
        session = {"id": "local-context", "agent": "local", "backend": {"model": "qwen"}}

        changed = server.update_context(session, {"input_tokens": 1000}, "qwen")

        self.assertFalse(changed)
        self.assertNotIn("context", session)

    def test_gemini_context_limit_fills_context_without_usage_limit(self):
        session = {
            "id": "gemini-context",
            "agent": "gemini",
            "backend": {"model": "gemini-3-flash-preview"},
        }

        changed = server.update_context(
            session,
            {"input_tokens": 800_000, "output_tokens": 1000},
            "gemini-3-flash-preview",
        )

        self.assertTrue(changed)
        self.assertEqual(session["context"]["used"], 800_000)
        self.assertEqual(session["context"]["limit"], 1_000_000)
        self.assertAlmostEqual(session["context"]["percent"], 80.0)


class SessionRecordCacheTests(unittest.TestCase):
    """v4.3.0: session files are parsed once and re-read only when they
    actually change — the list endpoints used to re-parse all 300+ every
    call. Correctness must be identical to the uncached behaviour."""

    def setUp(self):
        self._old_dir = server.SESS_DIR
        self._temp = tempfile.TemporaryDirectory()
        server.SESS_DIR = self._temp.name
        server._SESSION_RECORD_CACHE.clear()

    def tearDown(self):
        server.SESS_DIR = self._old_dir
        server._SESSION_RECORD_CACHE.clear()
        self._temp.cleanup()

    def _write(self, session_id, title):
        path = os.path.join(self._temp.name, f"{session_id}.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump({"id": session_id, "title": title}, handle)
        return path

    def test_edits_are_picked_up_and_deletions_prune_the_cache(self):
        path = self._write("s1", "first")
        records = server.local_session_records()
        self.assertEqual([r[1]["title"] for r in records], ["first"])

        # A changed file must be re-read, not served stale.
        time.sleep(0.01)
        with open(path, "w", encoding="utf-8") as handle:
            json.dump({"id": "s1", "title": "second"}, handle)
        records = server.local_session_records()
        self.assertEqual([r[1]["title"] for r in records], ["second"])

        # A deleted file disappears and stops occupying the cache.
        os.unlink(path)
        self.assertEqual(server.local_session_records(), [])
        self.assertEqual(len(server._SESSION_RECORD_CACHE), 0)

    def test_unchanged_files_are_not_reparsed(self):
        self._write("s1", "cached")
        server.local_session_records()
        calls = []
        original = server.load_json

        def counting_load(path, default=None):
            calls.append(path)
            return original(path, default)

        server.load_json = counting_load
        try:
            server.local_session_records()
        finally:
            server.load_json = original
        self.assertEqual(calls, [], "unchanged session was re-parsed")


class ProjectAwarenessPromptTests(unittest.TestCase):
    """v3.9.7: project chats know they run inside Crews, which project they
    belong to, and that the viewer follows their file access."""

    def test_project_chat_gets_awareness_block(self):
        prompt = server.project_awareness_prompt(
            {
                "project_chat": True,
                "project_root": "/tmp/demo-root",
                "cwd": "/tmp/demo-root",
            }
        )
        self.assertIn("Crews", prompt)
        self.assertIn("/tmp/demo-root", prompt)
        self.assertIn("file viewer", prompt)

    def test_loose_chat_and_bad_input_get_nothing(self):
        self.assertEqual(server.project_awareness_prompt({"project_chat": False}), "")
        self.assertEqual(server.project_awareness_prompt({}), "")
        self.assertEqual(server.project_awareness_prompt(None), "")


class McpScopeTests(unittest.TestCase):
    """v4.1.0/4.1.3 token diet: heavy MCP toolkits load ONLY in the project
    types that use them — every chat used to carry godot's 222 tools."""

    def test_scope_by_project_type(self):
        self.assertEqual(server.claude_mcp_scope_for_cwd("/tmp/some-random-dir"), "lean")
        self.assertEqual(server.claude_mcp_scope_for_cwd(os.path.expanduser("~")), "home")

    def test_scope_reads_dependencies_not_folder_names(self):
        """v4.3.0 beta prep: a project earns the trading toolkit by DECLARING
        a broker library, not by being named after the author's project."""
        with tempfile.TemporaryDirectory() as tempdir:
            plain = os.path.join(tempdir, "trading tools")
            os.makedirs(os.path.join(plain, "backend"))
            # Named like the author's project but declaring nothing → lean.
            self.assertEqual(server.claude_mcp_scope_for_cwd(plain), "lean")
            with open(
                os.path.join(plain, "backend", "requirements.txt"), "w"
            ) as handle:
                handle.write("fastapi==0.1\nrobin-stocks==3.4.0\n")
            self.assertEqual(server.claude_mcp_scope_for_cwd(plain), "trading")

        with tempfile.TemporaryDirectory() as tempdir:
            # Any other name works the same way — no personal strings.
            other = os.path.join(tempdir, "somebody-elses-bot")
            os.makedirs(other)
            with open(os.path.join(other, "requirements.txt"), "w") as handle:
                handle.write("ccxt==4.0\n")
            self.assertEqual(server.claude_mcp_scope_for_cwd(other), "trading")

    def test_godot_projects_are_detected_by_their_project_file(self):
        with tempfile.TemporaryDirectory() as tempdir:
            with open(os.path.join(tempdir, "project.godot"), "w") as handle:
                handle.write("[application]\n")
            self.assertEqual(server.claude_mcp_scope_for_cwd(tempdir), "game")

    def test_heavy_toolkits_are_gated(self):
        self.assertTrue(server.mcp_server_allowed_for_scope("godot", "game"))
        self.assertFalse(server.mcp_server_allowed_for_scope("godot", "trading"))
        self.assertFalse(server.mcp_server_allowed_for_scope("godot", "home"))
        self.assertTrue(server.mcp_server_allowed_for_scope("robinhood-trading", "trading"))
        self.assertFalse(server.mcp_server_allowed_for_scope("robinhood-trading", "lean"))
        self.assertTrue(server.mcp_server_allowed_for_scope("local-delegate", "lean"))


class QwenFunctionDialectTests(unittest.TestCase):
    """v4.1.5: qwen3-coder emits tool calls as
    <function=NAME><parameter=k>v</parameter></function> plain text."""

    def test_function_dialect_parses_and_strips(self):
        # BUILD 40: `path` is argument syntax -- decorative whitespace
        # around it is still normalized. `content` is the file's own
        # payload -- the leading/trailing newlines here are NOT decoration,
        # they are literal bytes the model wrote around its content, and
        # must survive exactly.
        content = (
            "I'll create it.\n<function=write_file>\n"
            "<parameter=path>\nproof.txt\n</parameter>\n"
            "<parameter=content>\nQWEN 30B HAS HANDS\n</parameter>\n"
            "</function>\n</tool_call>"
        )
        calls, visible = server.extract_local_text_tool_calls(
            content, {"write_file", "read_file", "run_command"}
        )
        self.assertEqual(len(calls), 1)
        args = calls[0].get("function", {}).get("arguments") or calls[0].get("arguments")
        if isinstance(args, str):
            args = json.loads(args)
        self.assertEqual(args.get("path"), "proof.txt")
        self.assertEqual(args.get("content"), "\nQWEN 30B HAS HANDS\n")
        self.assertNotIn("<function=", visible)

    def test_plain_text_untouched(self):
        calls, visible = server.extract_local_text_tool_calls(
            "just an answer, no tools", {"write_file"}
        )
        self.assertEqual(calls, [])
        self.assertEqual(visible, "just an answer, no tools")


class WriteTypingSnapshotTests(unittest.TestCase):
    """v4.1.2 live-typing view: read a Write tool's input while the model is
    still generating it, without ever crashing on a mid-escape cut."""

    def test_full_and_partial_content(self):
        buf = '{"file_path": "/p/top5.md", "content": "line one\\nline t'
        path, content = server.claude_write_typing_snapshot(buf)
        self.assertEqual(path, "/p/top5.md")
        self.assertEqual(content, "line one\nline t")

    def test_cut_mid_escape_and_missing_fields(self):
        buf = '{"file_path": "/p/a.md", "content": "hello\\'
        path, content = server.claude_write_typing_snapshot(buf)
        self.assertEqual(path, "/p/a.md")
        self.assertEqual(content, "hello")
        self.assertEqual(server.claude_write_typing_snapshot('{"conte'), ("", ""))

    def test_unicode_and_quotes(self):
        buf = '{"file_path": "/p/b.md", "content": "say \\"hi\\" \\u00e9"'
        _path, content = server.claude_write_typing_snapshot(buf)
        self.assertEqual(content, 'say "hi" é')


class EmitUsageLiveFlagTests(unittest.TestCase):
    """v3.8.6: mid-turn usage snapshots carry live=True so the recorder
    skips the context meter; the final authoritative usage stays unflagged."""

    def test_live_snapshot_carries_live_flag(self):
        events = []
        server.emit_usage(events.append, {"input_tokens": 10, "output_tokens": 5}, live=True)
        self.assertTrue(events[0]["live"])
        self.assertEqual(events[0]["total_tokens"], 15)

    def test_final_usage_stays_unflagged(self):
        events = []
        server.emit_usage(events.append, {"input_tokens": 10, "output_tokens": 5})
        self.assertNotIn("live", events[0])


class CodexAutoUpdateCooldownTests(unittest.TestCase):
    """Codex self-updates at a safe launch boundary, not every turn.
    RE-CREATED after the 2026-07-24 restructure lost the original suite —
    covers the cooldown guard, which is the behaviour that keeps ordinary
    turns from waiting on the npm registry."""

    def setUp(self):
        self._old_state = dict(server.CODEX_AUTO_UPDATE_STATE)
        self._old_enabled = os.environ.get("CREWS_CODEX_AUTO_UPDATE")
        os.environ["CREWS_CODEX_AUTO_UPDATE"] = "1"

    def tearDown(self):
        server.CODEX_AUTO_UPDATE_STATE.clear()
        server.CODEX_AUTO_UPDATE_STATE.update(self._old_state)
        if self._old_enabled is None:
            os.environ.pop("CREWS_CODEX_AUTO_UPDATE", None)
        else:
            os.environ["CREWS_CODEX_AUTO_UPDATE"] = self._old_enabled

    def test_recent_check_short_circuits(self):
        server.CODEX_AUTO_UPDATE_STATE.update(
            {"checked_at": time.monotonic(), "installed": "x", "latest": "x"}
        )
        result = server.auto_update_codex_before_turn("some-session")
        self.assertFalse(result["checked"])
        self.assertEqual(result.get("reason"), "recent")

    def test_global_update_is_disabled_by_default(self):
        os.environ.pop("CREWS_CODEX_AUTO_UPDATE", None)
        result = server.auto_update_codex_before_turn("some-session")
        self.assertEqual(result.get("reason"), "disabled")


class SessionMessagesPayloadTests(unittest.TestCase):
    """Crews usage/cost strip (v3.8.4): the persisted-transcript payload must
    forward every usage field the turn stored, not just output/total tokens
    — this was the FINDINGS_OUTSIDE_SCOPE.md gap (found 2026-07-22)."""

    def test_persisted_agent_message_includes_full_usage_and_tool_count(self):
        old_sess_dir = server.SESS_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            try:
                self._write_session(
                    tempdir,
                    "usage-payload",
                    {
                        "id": "usage-payload",
                        "agent": "claude",
                        "turns": [
                            {
                                "id": "turn-1",
                                "created_at": "2026-07-22T00:00:00-04:00",
                                "completed_at": "2026-07-22T00:00:05-04:00",
                                "model": "claude-opus-4-8",
                                "status": "completed",
                                "usage": {
                                    "input_tokens": 1200,
                                    "output_tokens": 340,
                                    "total_tokens": 1540,
                                    "cache_creation_input_tokens": 50,
                                    "cache_read_input_tokens": 900,
                                },
                                "items": [
                                    {
                                        "type": "userMessage",
                                        "content": "Do the thing",
                                    },
                                    {
                                        "type": "commandExecution",
                                        "command": "ls",
                                        "aggregatedOutput": "a.txt",
                                    },
                                    {
                                        "type": "fileChange",
                                        "content": "Wrote a.txt",
                                    },
                                    {
                                        "type": "agentMessage",
                                        "text": "Done.",
                                    },
                                ],
                            }
                        ],
                    },
                )

                messages = server.ui_session_messages_payload("usage-payload")

                agent_messages = [m for m in messages if m["role"] == "assistant"]
                self.assertEqual(len(agent_messages), 1)
                payload = agent_messages[0]

                # The gap: input_tokens (and the cache fields) used to be
                # silently dropped even though turn["usage"] had them.
                self.assertEqual(payload["input_tokens"], 1200)
                self.assertEqual(payload["output_tokens"], 340)
                self.assertEqual(payload["total_tokens"], 1540)
                self.assertEqual(payload["cache_creation_input_tokens"], 50)
                self.assertEqual(payload["cache_read_input_tokens"], 900)

                # Tool-call count for the cost strip — one commandExecution
                # + one fileChange item in this turn.
                self.assertEqual(payload["tool_count"], 2)
            finally:
                server.SESS_DIR = old_sess_dir

    def test_missing_usage_defaults_every_field_to_zero(self):
        old_sess_dir = server.SESS_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            try:
                self._write_session(
                    tempdir,
                    "no-usage",
                    {
                        "id": "no-usage",
                        "agent": "claude",
                        "turns": [
                            {
                                "id": "turn-1",
                                "created_at": "2026-07-22T00:00:00-04:00",
                                "status": "completed",
                                "items": [
                                    {"type": "agentMessage", "text": "Hi."},
                                ],
                            }
                        ],
                    },
                )

                messages = server.ui_session_messages_payload("no-usage")
                payload = [m for m in messages if m["role"] == "assistant"][0]

                for key in (
                    "input_tokens",
                    "output_tokens",
                    "total_tokens",
                    "cache_creation_input_tokens",
                    "cache_read_input_tokens",
                    "tool_count",
                ):
                    self.assertEqual(payload[key], 0, key)
            finally:
                server.SESS_DIR = old_sess_dir

    @staticmethod
    def _write_session(directory, session_id, data):
        path = Path(directory) / f"{session_id}.json"
        path.write_text(json.dumps(data), encoding="utf-8")


class WorkspaceStateTests(unittest.TestCase):
    def test_workspace_state_ignores_accidental_empty_tab_writes(self):
        old_config_file = server.CONFIG_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            server.CONFIG_FILE = str(Path(tempdir) / "config.json")
            Path(server.CONFIG_FILE).write_text(
                json.dumps(
                    {
                        "active_workspace_index": 0,
                        "workspace_tabs": [
                            {
                                "title": "Wayfinder",
                                "agent": "claude",
                                "cwd": "~",
                                "model": "opus",
                                "effort": "high",
                                "session_id": "session-1",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            try:
                state = server.ui_save_workspace_state_payload(
                    {"tabs": [], "active_index": 0}
                )

                self.assertEqual(len(state["workspace_tabs"]), 1)
                self.assertEqual(state["workspace_tabs"][0]["session_id"], "session-1")
            finally:
                server.CONFIG_FILE = old_config_file

    def test_workspace_state_can_clear_tabs_explicitly(self):
        old_config_file = server.CONFIG_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            server.CONFIG_FILE = str(Path(tempdir) / "config.json")
            Path(server.CONFIG_FILE).write_text(
                json.dumps(
                    {
                        "active_workspace_index": 0,
                        "workspace_tabs": [
                            {
                                "title": "Wayfinder",
                                "agent": "claude",
                                "cwd": "~",
                                "session_id": "session-1",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            try:
                state = server.ui_save_workspace_state_payload(
                    {"tabs": [], "active_index": 0, "clear_tabs": True}
                )

                self.assertEqual(state["workspace_tabs"], [])
                self.assertEqual(state["active_workspace_index"], 0)
            finally:
                server.CONFIG_FILE = old_config_file


class KeyEnvWriteTests(unittest.TestCase):
    def test_saved_key_writes_to_env_without_returning_secret(self):
        old_store = server.KEYS_STORE_FILE
        old_export = server.KEYS_EXPORT_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            server.KEYS_STORE_FILE = str(root / "keys.json")
            server.KEYS_EXPORT_FILE = str(root / "keys_list.md")
            Path(server.KEYS_STORE_FILE).write_text(
                json.dumps(
                    {
                        "schema": 1,
                        "keys": [
                            {
                                "service": "OpenAI",
                                "name": "OPENAI_API_KEY",
                                "value": "sk-test-secret",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            env_path = root / "backend" / ".env"
            env_path.parent.mkdir()
            env_path.write_text("OPENAI_API_KEY=old-value\nOTHER=1\n", encoding="utf-8")
            try:
                result = server.ui_write_key_to_env_payload(
                    {
                        "service": "OpenAI",
                        "name": "OPENAI_API_KEY",
                        "target_path": str(env_path),
                    }
                )

                self.assertEqual(result["action"], "updated")
                self.assertEqual(result["env_name"], "OPENAI_API_KEY")
                self.assertNotIn("sk-test-secret", json.dumps(result))
                self.assertEqual(
                    env_path.read_text(encoding="utf-8"),
                    "OPENAI_API_KEY=sk-test-secret\nOTHER=1\n",
                )
            finally:
                server.KEYS_STORE_FILE = old_store
                server.KEYS_EXPORT_FILE = old_export

    def test_saved_key_can_create_env_entry(self):
        old_store = server.KEYS_STORE_FILE
        old_export = server.KEYS_EXPORT_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            server.KEYS_STORE_FILE = str(root / "keys.json")
            server.KEYS_EXPORT_FILE = str(root / "keys_list.md")
            Path(server.KEYS_STORE_FILE).write_text(
                json.dumps(
                    {
                        "schema": 1,
                        "keys": [
                            {
                                "service": "Anthropic",
                                "name": "ANTHROPIC_API_KEY",
                                "value": "test value with spaces",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            env_path = root / ".env"
            try:
                result = server.ui_write_key_to_env_payload(
                    {
                        "service": "Anthropic",
                        "name": "ANTHROPIC_API_KEY",
                        "target_path": str(env_path),
                    }
                )

                self.assertEqual(result["action"], "created")
                text = env_path.read_text(encoding="utf-8")
                self.assertIn("ANTHROPIC_API_KEY='test value with spaces'", text)
            finally:
                server.KEYS_STORE_FILE = old_store
                server.KEYS_EXPORT_FILE = old_export

    def test_env_writer_rejects_non_env_targets(self):
        with tempfile.TemporaryDirectory() as tempdir:
            with self.assertRaisesRegex(RuntimeError, "Target must be a .env file"):
                server.ui_write_env_value(
                    str(Path(tempdir) / "settings.txt"),
                    "OPENAI_API_KEY",
                    "sk-test-secret",
                )


class OrphanTurnReconcileTests(unittest.TestCase):
    def test_reconcile_every_nonterminal_turn(self):
        old_sess_dir = server.SESS_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            try:
                self._write_session(
                    tempdir,
                    "stuck",
                    {
                        "id": "stuck",
                        "turns": [{"id": "t1", "status": "running", "items": []}],
                    },
                )
                self._write_session(
                    tempdir,
                    "done",
                    {
                        "id": "done",
                        "turns": [{"id": "t1", "status": "completed", "items": []}],
                    },
                )
                self._write_session(
                    tempdir,
                    "old-running",
                    {
                        "id": "old-running",
                        "turns": [
                            {"id": "t1", "status": "running", "items": []},
                            {"id": "t2", "status": "completed", "items": []},
                        ],
                    },
                )

                # 2, not 1: "stuck" plus the BURIED running turn in
                # "old-running". Leaving that one alone is what left eight
                # turns spinning "Working" on the owner's machine (v4.5.2).
                self.assertEqual(server.reconcile_orphaned_turns(), 2)

                stuck = self._read_session(tempdir, "stuck")
                self.assertEqual(stuck["turns"][-1]["status"], "interrupted")
                self.assertIn("completed_at", stuck["turns"][-1])
                self.assertEqual(stuck["turns"][-1]["items"][-1]["tag"], "interrupted")

                done = self._read_session(tempdir, "done")
                self.assertEqual(done["turns"][-1]["status"], "completed")

                old_running = self._read_session(tempdir, "old-running")
                self.assertEqual(old_running["turns"][0]["status"], "interrupted")
                self.assertEqual(old_running["turns"][-1]["status"], "completed")
            finally:
                server.SESS_DIR = old_sess_dir

    @staticmethod
    def _write_session(directory, session_id, data):
        path = Path(directory) / f"{session_id}.json"
        path.write_text(json.dumps(data), encoding="utf-8")

    @staticmethod
    def _read_session(directory, session_id):
        path = Path(directory) / f"{session_id}.json"
        return json.loads(path.read_text(encoding="utf-8"))


class SessionLockingTests(unittest.TestCase):
    def test_save_session_preserves_concurrent_user_rename(self):
        old_sess_dir = server.SESS_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            try:
                self._write_session(
                    tempdir,
                    "rename-race",
                    {
                        "id": "rename-race",
                        "title": "Old title",
                        "updated_at": "2026-07-01T00:00:00-04:00",
                        "turns": [],
                    },
                )
                stale_turn_copy = server.load_session("rename-race")

                self._write_session(
                    tempdir,
                    "rename-race",
                    {
                        "id": "rename-race",
                        "title": "User title",
                        "preview": "User title",
                        "user_renamed": True,
                        "updated_at": "2026-07-01T00:00:10-04:00",
                        "turns": [],
                    },
                )

                stale_turn_copy["updated_at"] = "2026-07-01T00:00:20-04:00"
                stale_turn_copy["turns"].append(
                    {"id": "turn-1", "status": "completed", "items": []}
                )
                server.save_session(stale_turn_copy)

                saved = self._read_session(tempdir, "rename-race")
                self.assertEqual(saved["title"], "User title")
                self.assertTrue(saved["user_renamed"])
                self.assertEqual(saved["turns"][0]["id"], "turn-1")
            finally:
                server.SESS_DIR = old_sess_dir

    def test_session_lock_is_reentrant_for_nested_load_save(self):
        old_sess_dir = server.SESS_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            try:
                with server.locked_sessions("nested"):
                    server.save_session(
                        {
                            "id": "nested",
                            "title": "Nested",
                            "updated_at": "2026-07-01T00:00:00-04:00",
                            "turns": [],
                        }
                    )
                    loaded = server.load_session("nested")
                self.assertEqual(loaded["title"], "Nested")
            finally:
                server.SESS_DIR = old_sess_dir

    @staticmethod
    def _write_session(directory, session_id, data):
        path = Path(directory) / f"{session_id}.json"
        path.write_text(json.dumps(data), encoding="utf-8")

    @staticmethod
    def _read_session(directory, session_id):
        path = Path(directory) / f"{session_id}.json"
        return json.loads(path.read_text(encoding="utf-8"))


class TurnClaimContractTests(unittest.TestCase):
    """SESSION_TURN_CONTRACT.md §4: claim before persist; loser never writes;
    a failed start releases the slot and leaves no orphan turn on disk."""

    SESSION_ID = "turn-claim-race"

    def setUp(self):
        import io  # noqa: F401 (used by _post_send)

        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        self._session_path = self.sessions / f"{self.SESSION_ID}.json"
        self._session_path.write_text(
            json.dumps(
                {
                    "id": self.SESSION_ID,
                    "agent": "ollama",
                    "backend": {"model": "Default"},
                    "cwd": str(self.cwd),
                    "turns": [],
                }
            ),
            encoding="utf-8",
        )
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)

    def tearDown(self):
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        self._tempdir.cleanup()

    def _post_send(self, body):
        import io

        handler = object.__new__(server.Handler)
        raw = json.dumps(body).encode("utf-8")
        handler.path = "/send"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler._deny_unauthorized = lambda parsed: False
        handler._cors = lambda: None
        handler._json = lambda status, payload: None
        handler.do_POST()
        return handler.wfile.getvalue().decode("utf-8")

    def _disk_turns(self):
        return json.loads(self._session_path.read_text(encoding="utf-8")).get(
            "turns"
        ) or []

    def test_losing_sender_writes_nothing(self):
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS[self.SESSION_ID] = server.TurnControl()

        output = self._post_send({"session_id": self.SESSION_ID, "message": "hi"})

        self.assertIn("already has an active turn", output)
        self.assertEqual(self._disk_turns(), [], "loser persisted an orphan turn")

    def test_failed_start_releases_slot_and_leaves_no_orphan(self):
        data = json.loads(self._session_path.read_text(encoding="utf-8"))
        data["worker_job_id"] = "job-1"
        self._session_path.write_text(json.dumps(data), encoding="utf-8")

        original = server.mark_worker_job_status

        def boom(*args, **kwargs):
            raise RuntimeError("worker registry unavailable")

        server.mark_worker_job_status = boom
        try:
            output = self._post_send({"session_id": self.SESSION_ID, "message": "hi"})
        finally:
            server.mark_worker_job_status = original

        self.assertIn("could not start turn", output)
        with server.ACTIVE_LOCK:
            self.assertNotIn(
                self.SESSION_ID, server.ACTIVE_TURNS, "failed start wedged the slot"
            )
        self.assertEqual(self._disk_turns(), [], "failed start persisted an orphan turn")

    def test_a_turn_crash_never_leaks_a_secret_or_home_path_anywhere(self):
        # I3: a crashing turn's exception text fans out to three places --
        # the streamed /send error, the persisted turn note, and the
        # journal (stderr). All three must be scrubbed, not just the one
        # the user is looking at right now.
        import contextlib
        import io as io_module

        had_key = "OPENAI_API_KEY" in os.environ
        previous_key = os.environ.get("OPENAI_API_KEY")
        os.environ["OPENAI_API_KEY"] = "sk-test-synthetic-turncrash"

        original = server.run_turn

        def boom(session, prompt, model, emit, control):
            raise RuntimeError(
                "sk-test-synthetic-turncrash blew up reading "
                "/home/alice/private/input.txt"
            )

        server.run_turn = boom
        stderr_buffer = io_module.StringIO()
        try:
            with contextlib.redirect_stderr(stderr_buffer):
                output = self._post_send(
                    {"session_id": self.SESSION_ID, "message": "hi"}
                )
        finally:
            server.run_turn = original
            if had_key:
                os.environ["OPENAI_API_KEY"] = previous_key
            else:
                os.environ.pop("OPENAI_API_KEY", None)

        stderr_text = stderr_buffer.getvalue()
        turns = self._disk_turns()
        self.assertEqual(len(turns), 1)
        session_text = json.dumps(turns[0])
        note_texts = [
            item.get("text", "")
            for item in turns[0].get("items", [])
            if item.get("type") == "note"
        ]
        self.assertTrue(note_texts, "no note item was persisted")

        for surface_name, surface_text in (
            ("/send stream", output),
            ("saved session", session_text),
            ("stderr", stderr_text),
        ):
            self.assertNotIn(
                "sk-test-synthetic-turncrash", surface_text, surface_name
            )
            self.assertNotIn("/home/alice", surface_text, surface_name)
            self.assertIn("<redacted>", surface_text, surface_name)
            self.assertIn("~/private/input.txt", surface_text, surface_name)

    def test_winner_persists_and_releases(self):
        original = server.run_turn

        def fake_run_turn(session, prompt, model, emit, control):
            return "ok", "fake-model"

        server.run_turn = fake_run_turn
        try:
            output = self._post_send({"session_id": self.SESSION_ID, "message": "hi"})
        finally:
            server.run_turn = original

        self.assertIn('"type": "done"', output)
        turns = self._disk_turns()
        self.assertEqual(len(turns), 1)
        self.assertEqual(turns[0].get("status"), "completed")
        with server.ACTIVE_LOCK:
            self.assertNotIn(self.SESSION_ID, server.ACTIVE_TURNS)


class SelfUpdateTests(unittest.TestCase):
    """The in-place updater must be safe on a stranger's machine: only for
    AppImage installs, only against a checksummed asset, never mid-turn."""

    def test_asset_requires_https_and_a_real_checksum(self):
        good = {
            "assets": {
                "appimage": {
                    "url": "https://example.com/a.AppImage",
                    "sha256": "a" * 64,
                }
            }
        }
        self.assertIsNotNone(server._manifest_appimage_asset(good))

        for bad in (
            {"assets": {"appimage": {"url": "http://example.com/a", "sha256": "a" * 64}}},
            {"assets": {"appimage": {"url": "https://example.com/a", "sha256": "abc"}}},
            {"assets": {"appimage": {"url": "https://example.com/a"}}},
            {"assets": {}},
            {},
        ):
            self.assertIsNone(
                server._manifest_appimage_asset(bad), f"accepted a bad asset: {bad}"
            )

    def test_download_page_requires_credential_free_https(self):
        self.assertEqual(
            server.safe_update_download_url("https://example.com/releases/latest"),
            "https://example.com/releases/latest",
        )
        for unsafe in (
            "http://example.com/download",
            "file:///tmp/update",
            "https://user:password@example.com/download",
            "javascript:alert(1)",
        ):
            self.assertEqual(server.safe_update_download_url(unsafe), "")

    def test_no_appimage_means_no_in_place_update(self):
        previous = os.environ.pop("APPIMAGE", None)
        try:
            self.assertEqual(server.running_appimage_path(), "")
            result = server.install_app_update()
            self.assertFalse(result["ok"])
            self.assertIn("download", result["error"].lower())
        finally:
            if previous is not None:
                os.environ["APPIMAGE"] = previous

    def test_public_beta_in_place_update_is_disabled(self):
        self.assertFalse(server.APP_IN_PLACE_UPDATES_ENABLED)
        result = server.install_app_update()
        self.assertFalse(result["ok"])
        self.assertIn("signature", result["error"].lower())

    def test_update_check_failure_never_leaks_a_secret_or_home_path(self):
        # I3: an offline/failed update check is not a hard failure, but its
        # caught exception text still fans out to the returned payload AND
        # the persisted cache -- both must be scrubbed.
        with tempfile.TemporaryDirectory() as tempdir:
            cache_path = os.path.join(tempdir, "app-update.json")
            previous_cache_file = server.APP_UPDATE_CACHE_FILE
            previous_state = dict(server.APP_UPDATE_STATE)
            original_fetch = server.fetch_update_manifest
            had_key = "OPENAI_API_KEY" in os.environ
            previous_key = os.environ.get("OPENAI_API_KEY")
            os.environ["OPENAI_API_KEY"] = "sk-test-synthetic-updatecheck"

            def boom():
                raise RuntimeError(
                    "sk-test-synthetic-updatecheck rejected reading "
                    "/home/alice/private/input.txt"
                )

            server.APP_UPDATE_CACHE_FILE = cache_path
            server.fetch_update_manifest = boom
            try:
                payload = server._fetch_app_update_status()
            finally:
                server.fetch_update_manifest = original_fetch
                server.APP_UPDATE_CACHE_FILE = previous_cache_file
                server.APP_UPDATE_STATE.clear()
                server.APP_UPDATE_STATE.update(previous_state)
                if had_key:
                    os.environ["OPENAI_API_KEY"] = previous_key
                else:
                    os.environ.pop("OPENAI_API_KEY", None)

            self.assertNotIn("sk-test-synthetic-updatecheck", payload["error"])
            self.assertNotIn("/home/alice", payload["error"])
            self.assertIn("<redacted>", payload["error"])
            self.assertIn("~/private/input.txt", payload["error"])

            with open(cache_path, encoding="utf-8") as handle:
                cached = json.load(handle)
            self.assertNotIn("sk-test-synthetic-updatecheck", cached["error"])
            self.assertNotIn("/home/alice", cached["error"])
            self.assertIn("<redacted>", cached["error"])
            self.assertIn("~/private/input.txt", cached["error"])

    def test_refuses_while_a_turn_is_running(self):
        with tempfile.TemporaryDirectory() as tempdir:
            fake = os.path.join(tempdir, "Crews.AppImage")
            with open(fake, "w", encoding="utf-8") as handle:
                handle.write("old")
            os.chmod(fake, 0o755)
            previous = os.environ.get("APPIMAGE")
            previous_enabled = server.APP_IN_PLACE_UPDATES_ENABLED
            os.environ["APPIMAGE"] = fake
            server.APP_IN_PLACE_UPDATES_ENABLED = True
            server.ACTIVE_TURNS["busy-session"] = object()
            try:
                result = server.install_app_update()
                self.assertFalse(result["ok"])
                self.assertIn("working", result["error"])
                with open(fake, encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), "old", "file was touched anyway")
            finally:
                server.ACTIVE_TURNS.pop("busy-session", None)
                if previous is None:
                    os.environ.pop("APPIMAGE", None)
                else:
                    os.environ["APPIMAGE"] = previous
                server.APP_IN_PLACE_UPDATES_ENABLED = previous_enabled


class CliDiscoveryTests(unittest.TestCase):
    """Installs differ between machines, so binaries are looked up, not
    assumed to sit where the author happens to keep them."""

    def test_finds_a_cli_wherever_it_is_installed(self):
        with tempfile.TemporaryDirectory() as tempdir:
            # Windows decides what is runnable from the file EXTENSION, not from
            # a permission bit, so an extension-less script there is not a
            # program at all and could never be found. A .cmd file is the
            # Windows equivalent of the shell script used on Linux.
            binary = os.path.join(tempdir, "codex.cmd" if os.name == "nt" else "codex")
            with open(binary, "w", encoding="utf-8") as handle:
                handle.write("@echo 1.0.0\n" if os.name == "nt" else "#!/bin/sh\necho 1.0.0\n")
            os.chmod(binary, 0o755)
            previous_path = os.environ.get("PATH", "")
            previous_gui = server.GUI_CLI_PATHS
            os.environ["PATH"] = tempdir
            server.GUI_CLI_PATHS = ()
            try:
                # Windows reports the extension in the case its own list uses
                # (.CMD), so compare without regard to case there.
                found = server.resolve_cli_binary("codex")
                if os.name == "nt":
                    self.assertEqual(found.lower(), binary.lower())
                else:
                    self.assertEqual(found, binary)
            finally:
                os.environ["PATH"] = previous_path
                server.GUI_CLI_PATHS = previous_gui

    def setUp(self):
        self._unsafe = os.environ.pop("CREWS_UNSAFE_PERMISSIONS", None)
        self._legacy = os.environ.pop("CREWS_SAFE_PERMISSIONS", None)

    def tearDown(self):
        if self._unsafe is not None:
            os.environ["CREWS_UNSAFE_PERMISSIONS"] = self._unsafe
        if self._legacy is not None:
            os.environ["CREWS_SAFE_PERMISSIONS"] = self._legacy

    def test_gemini_safe_mode_never_uses_yolo_or_skip_trust(self):
        arguments = server.gemini_permission_args(skip_trust_on_unsafe=True)
        self.assertEqual(arguments, ["--approval-mode", "default"])
        self.assertNotIn("--yolo", arguments)
        self.assertNotIn("--skip-trust", arguments)

    def test_gemini_bypass_requires_explicit_unsafe_override(self):
        os.environ["CREWS_UNSAFE_PERMISSIONS"] = "1"
        arguments = server.gemini_permission_args(skip_trust_on_unsafe=True)
        self.assertIn("--yolo", arguments)
        self.assertIn("--skip-trust", arguments)

    def test_gemini_title_discovery_never_bypasses_trust(self):
        with tempfile.TemporaryDirectory() as tempdir:
            cache = str(Path(tempdir) / "gemini-titles.json")
            completed = mock.Mock(stdout="No sessions\n", returncode=0)
            with mock.patch.object(server, "GEMINI_TITLE_CACHE_FILE", cache), mock.patch.object(
                server.subprocess,
                "run",
                return_value=completed,
            ) as run:
                server.gemini_native_titles()
            arguments = run.call_args.args[0]
            self.assertEqual(arguments, ["gemini", "--list-sessions"])
            self.assertNotIn("--yolo", arguments)
            self.assertNotIn("--skip-trust", arguments)

    def test_fresh_memory_preferences_do_not_write_into_projects(self):
        with tempfile.TemporaryDirectory() as tempdir:
            previous = server.CONFIG_FILE
            server.CONFIG_FILE = str(Path(tempdir) / "missing-config.json")
            try:
                self.assertEqual(server.memory_preferences()["auto_update"], "off")
            finally:
                server.CONFIG_FILE = previous

    def test_missing_cli_falls_back_instead_of_crashing(self):
        resolved = server.resolve_cli_binary("definitely-not-a-real-cli")
        self.assertTrue(resolved.endswith("definitely-not-a-real-cli"))

    def test_update_specs_resolve_every_client(self):
        for spec in server.client_update_specs():
            self.assertTrue(spec["version_cmd"][0], f"{spec['key']} has no binary")
            self.assertTrue(os.path.isabs(spec["version_cmd"][0]))

    def test_update_result_flags_a_clean_exit_that_did_not_reach_latest(self):
        # Reported 2026-09-10 ("it finally showed that but still codex is
        # not updating"), reproduced directly: `npm install -g
        # @openai/codex@latest` exited 0 while silently staying on the
        # prior version.
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }

        def fake_run_capture(cmd, timeout=25, env=None):
            if cmd == spec["version_cmd"]:
                return True, "codex-cli 0.153.4"
            if cmd == spec["latest_cmd"]:
                return True, "0.154.0"
            raise AssertionError(f"unexpected command: {cmd}")

        with mock.patch.object(server, "_run_capture", side_effect=fake_run_capture):
            status = server.client_update_result_status(
                spec, True, "changed 2 packages in 4m"
            )
        self.assertFalse(status["up_to_date"])
        self.assertEqual(status["installed"], "codex-cli 0.153.4")
        self.assertEqual(status["latest"], "0.154.0")
        self.assertIn("still behind", status["message"])

    def test_update_result_confirms_up_to_date_when_versions_actually_match(self):
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }

        def fake_run_capture(cmd, timeout=25, env=None):
            if cmd == spec["version_cmd"]:
                return True, "codex-cli 0.154.0"
            if cmd == spec["latest_cmd"]:
                return True, "0.154.0"
            raise AssertionError(f"unexpected command: {cmd}")

        with mock.patch.object(server, "_run_capture", side_effect=fake_run_capture):
            status = server.client_update_result_status(spec, True, "changed 2 packages")
        self.assertTrue(status["up_to_date"])
        self.assertNotIn("latest", status)

    def test_update_result_trusts_a_clean_exit_with_nothing_to_verify_against(self):
        # claude has no latest_cmd -- there is no independent way to check
        # "did it actually reach latest," so a clean exit is still taken
        # at face value, same as before this fix.
        spec = {
            "key": "claude",
            "label": "Claude Code",
            "version_cmd": ["claude", "--version"],
        }
        with mock.patch.object(
            server, "_run_capture", return_value=(True, "1.2.3")
        ):
            status = server.client_update_result_status(spec, True, "ok")
        self.assertTrue(status["up_to_date"])

    def test_update_result_is_not_ok_when_the_update_command_itself_failed(self):
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }
        status = server.client_update_result_status(spec, False, "network error")
        self.assertFalse(status["ok"])
        self.assertNotIn("up_to_date", status)

    def test_check_status_never_alerts_for_a_client_with_no_latest_cmd(self):
        # Reported 2026-09-10 ("crews continues to alert that there is an
        # update when I don't believe there is an update to clients"),
        # reproduced live: Claude and Hermes have no latest_cmd at all, so
        # there is no way to know whether they're behind -- that must
        # never read as "an update is available."
        spec = {
            "key": "claude",
            "label": "Claude Code",
            "version_cmd": ["claude", "--version"],
            "latest_cmd": None,
        }
        with mock.patch.object(
            server, "_run_capture", return_value=(True, "2.1.268")
        ):
            status = server.client_update_check_status(spec)
        self.assertTrue(status["up_to_date"])
        self.assertFalse(status["checkable"])

    def test_check_status_never_alerts_when_the_latest_check_itself_fails(self):
        # Reproduced live: `npm view @openai/codex version` timed out on
        # this machine while codex was already on the true latest version.
        # A failed/timed-out check is not evidence of being behind.
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }

        def fake_run_capture(cmd, timeout=25, env=None):
            if cmd == spec["version_cmd"]:
                return True, "codex-cli 0.154.0"
            return False, "Command timed out after 40 seconds"

        with mock.patch.object(server, "_run_capture", side_effect=fake_run_capture):
            status = server.client_update_check_status(spec)
        self.assertTrue(status["up_to_date"])
        self.assertTrue(status["checkable"])

    def test_check_status_does_alert_when_a_real_comparison_finds_it_behind(self):
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }

        def fake_run_capture(cmd, timeout=25, env=None):
            if cmd == spec["version_cmd"]:
                return True, "codex-cli 0.153.4"
            return True, "0.154.0"

        with mock.patch.object(server, "_run_capture", side_effect=fake_run_capture):
            status = server.client_update_check_status(spec)
        self.assertFalse(status["up_to_date"])
        self.assertEqual(status["installed"], "0.153.4")
        self.assertEqual(status["latest"], "0.154.0")

    def test_check_status_confirms_up_to_date_on_a_real_matching_comparison(self):
        spec = {
            "key": "codex",
            "label": "Codex",
            "version_cmd": ["codex", "--version"],
            "latest_cmd": ["npm", "view", "@openai/codex", "version"],
        }

        def fake_run_capture(cmd, timeout=25, env=None):
            if cmd == spec["version_cmd"]:
                return True, "codex-cli 0.154.0"
            return True, "0.154.0"

        with mock.patch.object(server, "_run_capture", side_effect=fake_run_capture):
            status = server.client_update_check_status(spec)
        self.assertTrue(status["up_to_date"])
        self.assertTrue(status["updated"])

    def test_installed_status_is_truthful_and_custom_detection_never_executes(self):
        with tempfile.TemporaryDirectory() as tempdir:
            # See the note on extensions in test_finds_a_cli_wherever_it_is_installed.
            windows = os.name == "nt"
            binary = Path(tempdir) / ("codex.cmd" if windows else "codex")
            marker = Path(tempdir) / "executed"
            binary.write_text(
                f"@echo off\ntype nul > {marker}\n" if windows else f"#!/bin/sh\ntouch {marker}\n",
                encoding="utf-8",
            )
            binary.chmod(0o755)
            previous_path = os.environ.get("PATH", "")
            previous_gui = server.GUI_CLI_PATHS
            os.environ["PATH"] = tempdir
            server.GUI_CLI_PATHS = ()
            try:
                found = server.installed_cli_path("codex")
                if os.name == "nt":
                    self.assertEqual(found.lower(), str(binary).lower())
                else:
                    self.assertEqual(found, str(binary))
                self.assertTrue(server.custom_client_command_available("codex --json"))
                self.assertFalse(marker.exists(), "detection executed an arbitrary command")
                self.assertFalse(
                    server.custom_client_command_available("definitely-missing --flag")
                )
            finally:
                os.environ["PATH"] = previous_path
                server.GUI_CLI_PATHS = previous_gui


class OnboardingPersistenceTests(unittest.TestCase):
    def test_complete_onboarding_is_persisted(self):
        previous = server.CONFIG_FILE
        with tempfile.TemporaryDirectory() as tempdir:
            server.CONFIG_FILE = str(Path(tempdir) / "config.json")
            try:
                state = server.ui_complete_onboarding_payload()
                self.assertEqual(
                    state["onboarding_version"], server.CURRENT_ONBOARDING_VERSION
                )
                saved = json.loads(Path(server.CONFIG_FILE).read_text(encoding="utf-8"))
                self.assertEqual(
                    saved["onboarding_version"], server.CURRENT_ONBOARDING_VERSION
                )
            finally:
                server.CONFIG_FILE = previous


class UpdateAddressTests(unittest.TestCase):
    """Updates are fetched from an address the maintainer owns, so renaming a
    repo or account can never cut installed copies off."""

    def test_there_is_more_than_one_address_and_all_of_them_can_work(self):
        # This used to REQUIRE a raw.githubusercontent fallback. That address
        # returned 404 and always would have -- the repository is private, so
        # no name would have made it work -- and the test was holding the
        # broken thing in place. A fallback that cannot work is worse than one
        # fewer, because it looks like cover and is not.
        urls = server.APP_UPDATE_MANIFEST_URLS
        self.assertGreaterEqual(len(urls), 2, "no fallback address at all")
        for url in urls:
            self.assertNotIn("githubusercontent", url)
        # The first one is the domain the owner controls, so renaming a repo or
        # an account can never cut installed copies off.
        self.assertIn("kadaken.com", urls[0])

    def test_falls_back_when_the_first_address_is_down(self):
        primary, mirror = server.APP_UPDATE_MANIFEST_URLS[:2]
        data = ROOT / "tests" / "data"
        manifest_bytes = (data / "crews-update.json").read_bytes()
        signature = (data / "crews-update.json.sig").read_bytes()
        with mock.patch.object(
            server._APP_UPDATE_OPENER,
            "open",
            side_effect=[
                OSError("site down"), io.BytesIO(manifest_bytes), io.BytesIO(signature)
            ],
        ) as opener:
            manifest, source = server.fetch_update_manifest()
        self.assertEqual(manifest, json.loads(manifest_bytes))
        self.assertEqual(source, mirror)
        self.assertEqual(
            [call.args[0].full_url for call in opener.call_args_list],
            [primary, mirror, mirror + ".sig"],
        )

    def test_manifest_redirect_to_an_unapproved_host_is_refused(self):
        request = server.urllib.request.Request(server.APP_UPDATE_MANIFEST_URL)
        handler = server._AppUpdateRedirectHandler()
        with self.assertRaisesRegex(ValueError, "allowed HTTPS host"):
            handler.redirect_request(
                request, None, 302, "Found", {}, "https://example.org/"
            )


class _SignedUpdateVerificationTests:
    @classmethod
    def setUpClass(cls):
        data = ROOT / "tests" / "data"
        cls.manifest = (data / "crews-update.json").read_bytes()
        cls.signature = (data / "crews-update.json.sig").read_bytes()

    def test_real_signed_manifest_is_accepted(self):
        with mock.patch.object(
            server._APP_UPDATE_OPENER, "open",
            side_effect=[io.BytesIO(self.manifest), io.BytesIO(self.signature)],
        ) as opener:
            manifest, source = server.fetch_update_manifest()
        self.assertEqual(manifest, json.loads(self.manifest))
        self.assertEqual(
            [call.args[0].full_url for call in opener.call_args_list],
            [source, source + ".sig"],
        )

    def test_one_changed_byte_is_refused_before_parsing_json(self):
        changed = b"[" + self.manifest[1:]
        with (
            mock.patch.object(
                server._APP_UPDATE_OPENER, "open",
                side_effect=[io.BytesIO(changed), io.BytesIO(self.signature)],
            ),
            mock.patch.object(server.json, "loads") as parse,
        ):
            with self.assertRaisesRegex(ValueError, "invalid update manifest signature"):
                server.fetch_update_manifest()
        parse.assert_not_called()

    def test_wrong_app_is_refused(self):
        with mock.patch.object(server, "APP_DIR_NAME", "wayfinder"):
            with self.assertRaisesRegex(ValueError, "invalid update manifest signature"):
                server._verify_app_update_signature(self.manifest, self.signature)

    def test_unknown_key_is_refused(self):
        signature = self.signature.replace(b"3431bb8676c9a022", b"0000000000000000")
        with self.assertRaisesRegex(ValueError, "unknown update manifest signing key"):
            server._verify_app_update_signature(self.manifest, signature)


class CryptographySignedUpdateTests(_SignedUpdateVerificationTests, unittest.TestCase):
    def setUp(self):
        try:
            from cryptography.exceptions import UnsupportedAlgorithm
            from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
        except ImportError:
            self.skipTest("optional cryptography package is unavailable")

        try:
            Ed25519PublicKey.from_public_bytes(next(iter(server._APP_UPDATE_PUBLIC_KEYS.values())))
        except UnsupportedAlgorithm:
            self.skipTest("cryptography backend does not support Ed25519")

        fallback = mock.patch.dict(sys.modules, {"ed25519_verify": None})
        fallback.start()
        self.addCleanup(fallback.stop)


class SignedUpdateTests(_SignedUpdateVerificationTests, unittest.TestCase):
    def setUp(self):
        accelerator = mock.patch.dict(sys.modules, {"cryptography.exceptions": None})
        accelerator.start()
        self.addCleanup(accelerator.stop)

    def test_missing_signature_offers_no_update_and_logs_the_reason(self):
        url = server.APP_UPDATE_MANIFEST_URL
        missing = urllib.error.HTTPError(url + ".sig", 404, "Not Found", {}, None)
        with (
            tempfile.TemporaryDirectory() as folder,
            mock.patch.object(server, "APP_UPDATE_CACHE_FILE", os.path.join(folder, "cache.json")),
            mock.patch.object(server, "APP_UPDATE_STATE", {"asset": {"old": True}}),
            mock.patch.object(server, "installed_app_version", return_value="0.0.1"),
            mock.patch.object(
                server._APP_UPDATE_OPENER, "open",
                side_effect=[io.BytesIO(self.manifest), missing],
            ) as opener,
            mock.patch("sys.stderr", new_callable=io.StringIO) as log,
        ):
            payload = server._fetch_app_update_status()
            self.assertIsNone(server.APP_UPDATE_STATE["asset"])
        self.assertFalse(payload["update_available"])
        self.assertEqual(payload["download_url"], "")
        self.assertEqual(opener.call_count, 2)
        self.assertIn("could not fetch update manifest signature", log.getvalue())

    def test_malformed_signature_is_refused(self):
        for signature in (
            self.signature.replace(b"\n", b"\r\n"),
            self.signature.rstrip(b"\n"),
            self.signature + b"unexpected line\n",
            self.signature.replace(b"==\n", b"!?\n"),
        ):
            with self.subTest(signature=signature):
                with self.assertRaisesRegex(ValueError, "malformed update manifest signature"):
                    server._verify_app_update_signature(self.manifest, signature)

    def test_both_pinned_keys_match_their_ids(self):
        self.assertEqual(
            set(server._APP_UPDATE_PUBLIC_KEYS), {b"3431bb8676c9a022", b"fa394dba75c7471e"},
        )
        for key_id, public_key in server._APP_UPDATE_PUBLIC_KEYS.items():
            fingerprint = server.hashlib.sha256(public_key).hexdigest()
            self.assertEqual(fingerprint[:16].encode("ascii"), key_id)


class UsageShapeChangeTests(unittest.TestCase):
    """claude CLI 2.1.222 turned `cache_creation` into a dict of TTL buckets.

    The old `or`-chain handed that dict to int() and the whole turn died with
    "ERROR: int() argument must be a string, a bytes-like object or a real
    number, not 'dict'" (reported 2026-08-05, twice). A dict now means "sum
    the buckets", and no usage field of any shape may crash a turn.
    """

    def _emit_once(self, usage):
        seen = []
        server.emit_usage(seen.append, usage)
        return seen[0] if seen else {}

    def test_dict_valued_cache_creation_sums_buckets(self):
        payload = self._emit_once(
            {
                "input_tokens": 10,
                "output_tokens": 5,
                "cache_creation_input_tokens": 0,
                "cache_creation": {
                    "ephemeral_5m_input_tokens": 700,
                    "ephemeral_1h_input_tokens": 300,
                },
            }
        )
        self.assertEqual(payload["cache_creation_input_tokens"], 1000)

    def test_flat_cache_field_still_wins_when_present(self):
        payload = self._emit_once(
            {
                "input_tokens": 10,
                "output_tokens": 5,
                "cache_creation_input_tokens": 42,
                "cache_creation": {"ephemeral_5m_input_tokens": 999},
            }
        )
        self.assertEqual(payload["cache_creation_input_tokens"], 42)

    def test_garbage_shaped_usage_never_raises(self):
        payload = self._emit_once(
            {
                "input_tokens": {"nested": 1},
                "output_tokens": [5],
                "total_tokens": "not-a-number",
                "cache_creation": "junk",
                "cache_read_input_tokens": None,
                "reasoning_tokens": {},
            }
        )
        # Unreadable fields count as zero — and nothing above may throw.
        self.assertEqual(payload.get("input_tokens", 0), 0)


class BetaIntegrityGuardTests(unittest.TestCase):
    def test_active_session_delete_is_refused_without_stopping_turn(self):
        old_sess_dir = server.SESS_DIR
        control = mock.Mock()
        with tempfile.TemporaryDirectory() as tempdir:
            server.SESS_DIR = tempdir
            Path(tempdir, "active-delete.json").write_text(
                json.dumps({"id": "active-delete", "agent": "codex", "turns": []}),
                encoding="utf-8",
            )
            with server.ACTIVE_LOCK:
                server.ACTIVE_TURNS["active-delete"] = control
            try:
                with self.assertRaisesRegex(RuntimeError, "turn is active"):
                    server.ui_delete_session("active-delete")
                self.assertTrue(Path(tempdir, "active-delete.json").exists())
                control.stop.assert_not_called()
            finally:
                with server.ACTIVE_LOCK:
                    server.ACTIVE_TURNS.pop("active-delete", None)
                server.SESS_DIR = old_sess_dir

    def test_dirty_worker_worktree_is_never_removed(self):
        old_worktrees = server.WORKTREES_DIR
        with tempfile.TemporaryDirectory() as tempdir:
            worktrees = Path(tempdir, "worktrees")
            worktree = worktrees / "worker-1"
            worktree.mkdir(parents=True)
            server.subprocess.run(
                ["git", "init", "-q"], cwd=worktree, check=True
            )
            (worktree / "unsaved.txt").write_text("not committed", encoding="utf-8")
            server.WORKTREES_DIR = str(worktrees)
            try:
                error = server.remove_session_worktree(
                    {"id": "worker-1", "worktree_path": str(worktree)}
                )
                self.assertIn("uncommitted changes", error)
                self.assertTrue((worktree / "unsaved.txt").exists())
            finally:
                server.WORKTREES_DIR = old_worktrees

    def test_config_read_modify_write_lock_preserves_unrelated_changes(self):
        old_config_file = server.CONFIG_FILE
        original_save = server.save_json
        first_save_entered = threading.Event()
        release_first_save = threading.Event()
        second_started = threading.Event()
        second_done = threading.Event()
        errors = []
        with tempfile.TemporaryDirectory() as tempdir:
            server.CONFIG_FILE = str(Path(tempdir) / "config.json")
            Path(server.CONFIG_FILE).write_text("{}", encoding="utf-8")

            def delayed_save(path, value):
                if (
                    path == server.CONFIG_FILE
                    and value.get("onboarding_version")
                    and "display_preferences" not in value
                ):
                    first_save_entered.set()
                    release_first_save.wait(2)
                original_save(path, value)

            def complete_onboarding():
                try:
                    server.ui_complete_onboarding_payload()
                except Exception as error:  # noqa: BLE001
                    errors.append(error)

            def save_preferences():
                second_started.set()
                try:
                    server.ui_save_app_preferences_payload(
                        {"display_preferences": {"theme": "dark"}}
                    )
                except Exception as error:  # noqa: BLE001
                    errors.append(error)
                finally:
                    second_done.set()

            server.save_json = delayed_save
            first = threading.Thread(target=complete_onboarding)
            second = threading.Thread(target=save_preferences)
            try:
                first.start()
                self.assertTrue(first_save_entered.wait(1))
                second.start()
                self.assertTrue(second_started.wait(1))
                self.assertFalse(
                    second_done.wait(0.05),
                    "second config mutation bypassed the RMW lock",
                )
                release_first_save.set()
                first.join(2)
                second.join(2)
                saved = json.loads(Path(server.CONFIG_FILE).read_text(encoding="utf-8"))
                self.assertEqual(
                    saved["onboarding_version"], server.CURRENT_ONBOARDING_VERSION
                )
                self.assertEqual(saved["display_preferences"]["theme"], "dark")
                self.assertEqual(errors, [])
            finally:
                release_first_save.set()
                first.join(2)
                second.join(2)
                server.save_json = original_save
                server.CONFIG_FILE = old_config_file


class ManualEditConflictTests(unittest.TestCase):
    def test_stale_sha_is_rejected_before_manual_save_handler_runs(self):
        calls = []
        responses = []
        with tempfile.TemporaryDirectory() as tempdir:
            path = Path(tempdir, "file.txt")
            path.write_text("newer disk content", encoding="utf-8")

            class FakeHandler:
                def _json(self, status, payload):
                    responses.append((status, payload))

            def fake_save(handler, parsed, request):
                calls.append(request)

            with mock.patch.object(
                server, "manual_edit_request_path", return_value=str(path)
            ), mock.patch.dict(
                commands.POST_HANDLERS,
                {"/project/file/save": fake_save},
            ):
                server.dispatch_manual_file_save(
                    FakeHandler(),
                    None,
                    {
                        "path": str(path),
                        "content": "my edit",
                        "expected_sha256": server.hashlib.sha256(b"old").hexdigest(),
                    },
                )

            self.assertEqual(calls, [])
            self.assertEqual(responses[0][0], 409)
            self.assertEqual(responses[0][1]["code"], "edit_conflict")
            self.assertEqual(
                responses[0][1]["sha256"], server.manual_file_sha256(path)
            )

    def test_successful_save_returns_the_new_revision(self):
        responses = []
        with tempfile.TemporaryDirectory() as tempdir:
            path = Path(tempdir, "file.txt")
            path.write_text("base", encoding="utf-8")
            expected = server.manual_file_sha256(path)

            class FakeHandler:
                def _json(self, status, payload):
                    responses.append((status, payload))

            def fake_save(handler, parsed, request):
                path.write_text(request["content"], encoding="utf-8")
                handler._json(200, {"ok": True, "revertable": True})

            with mock.patch.object(
                server, "manual_edit_request_path", return_value=str(path)
            ), mock.patch.dict(
                commands.POST_HANDLERS,
                {"/project/file/save": fake_save},
            ):
                server.dispatch_manual_file_save(
                    FakeHandler(),
                    None,
                    {
                        "content": "saved",
                        "expected_sha256": expected,
                    },
                )

            self.assertEqual(responses[0][0], 200)
            self.assertTrue(responses[0][1]["conflict_checked"])
            self.assertEqual(
                responses[0][1]["sha256"], server.hashlib.sha256(b"saved").hexdigest()
            )


class SecurityBoundaryTests(unittest.TestCase):
    def test_public_health_discloses_only_identity_and_version(self):
        payload = server.public_health_payload()
        self.assertEqual(set(payload), {"ok", "app", "version"})
        self.assertEqual(payload["app"], "crews")
        self.assertTrue(payload["version"])

    def test_bridge_shutdown_refuses_active_turn_then_stops_cleanly(self):
        stopped = threading.Event()

        class FakeServer:
            def shutdown(self):
                stopped.set()

        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS["shutdown-test"] = object()
        try:
            refused = server.request_bridge_shutdown(FakeServer(), delay=0)
            self.assertFalse(refused["ok"])
            self.assertFalse(stopped.wait(0.02))
        finally:
            with server.ACTIVE_LOCK:
                server.ACTIVE_TURNS.pop("shutdown-test", None)

        accepted = server.request_bridge_shutdown(FakeServer(), delay=0)
        self.assertTrue(accepted["ok"])
        self.assertTrue(stopped.wait(1))

    def test_env_quote_cannot_break_out_of_shell_assignment(self):
        with tempfile.TemporaryDirectory() as tempdir:
            marker = Path(tempdir, "executed")
            value = f"x'; printf owned > {marker} #"
            quoted = server.ui_env_quote_value(value)
            assignment = f"CREWS_VALUE={quoted}"

            # The value must survive as ONE argument holding exactly the original
            # text. shlex applies the same quoting rules a POSIX shell does, so
            # this holds the guarantee on every platform, including the ones with
            # no shell to run it in. The .env files this writes are read by
            # dotenv libraries that follow the same rules.
            import shlex

            self.assertEqual(shlex.split(assignment), [f"CREWS_VALUE={value}"])

            if os.name != "nt" and shutil.which("bash"):
                result = server.subprocess.run(
                    ["bash", "-c", f"{assignment}; printf '%s' \"$CREWS_VALUE\""],
                    check=True,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.stdout, value)
            self.assertFalse(marker.exists())

    def test_web_fetch_rejects_loopback_and_private_dns_answers(self):
        for address in ("127.0.0.1", "10.0.0.8", "169.254.169.254", "::1"):
            with self.subTest(address=address), mock.patch.object(
                server.socket,
                "getaddrinfo",
                return_value=[(None, None, None, None, (address, 80))],
            ):
                self.assertIn(
                    "non-public address",
                    server.public_web_url_error("http://example.test/data"),
                )

    def test_web_fetch_accepts_only_globally_routable_dns_answers(self):
        with mock.patch.object(
            server.socket,
            "getaddrinfo",
            return_value=[(None, None, None, None, ("93.184.216.34", 443))],
        ):
            self.assertEqual(server.public_web_url_error("https://example.test"), "")

    def test_custom_client_command_log_masks_prompt_and_credentials(self):
        rendered = server.redact_custom_command_for_log(
            [
                "client",
                "--api-key",
                "test-api-key-value-123",
                "--prompt=user private request",
                "AUTH_TOKEN=also-secret",
            ],
            "user private request",
        )
        self.assertNotIn("test-api-key", rendered)
        self.assertNotIn("user private request", rendered)
        self.assertNotIn("also-secret", rendered)
        self.assertIn("<redacted>", rendered)
        self.assertIn("<prompt>", rendered)

    def test_connector_task_requires_separate_experimental_switch(self):
        with mock.patch.dict(
            os.environ,
            {"CREWS_UNSAFE_LOCAL_TOOLS": "1"},
            clear=False,
        ):
            os.environ.pop("CREWS_EXPERIMENTAL_LOCAL_CONNECTORS", None)
            names = {
                tool["function"]["name"] for tool in server.local_agent_tools()
            }
            self.assertNotIn("connector_task", names)
            result = server.local_tool_result(
                "connector_task",
                {"connector": "gmail", "prompt": "list messages"},
                str(ROOT),
                lambda _event: None,
                server.TurnControl(),
            )
            self.assertIn("disabled in the public beta", result)


class WorkerDeletionLifecycleTests(unittest.TestCase):
    def setUp(self):
        self.tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self.tempdir.name)
        self.sessions = self.root / "sessions"
        self.sessions.mkdir()
        self.project = self.root / "project"
        self.project.mkdir()
        self.old_values = {
            "CONFIG_DIR": server.CONFIG_DIR,
            "CONFIG_FILE": server.CONFIG_FILE,
            "SESS_DIR": server.SESS_DIR,
            "WORKER_JOBS_PATH": server.WORKER_JOBS_PATH,
            "WORKTREES_DIR": server.WORKTREES_DIR,
            "WORKER_JOBS_MAX": server.WORKER_JOBS_MAX,
        }
        server.CONFIG_DIR = str(self.root / "config")
        server.CONFIG_FILE = str(self.root / "config" / "config.json")
        server.SESS_DIR = str(self.sessions)
        server.WORKER_JOBS_PATH = str(self.root / "config" / "worker-jobs.json")
        server.WORKTREES_DIR = str(self.root / "config" / "worktrees")

    def tearDown(self):
        with server.ACTIVE_LOCK:
            for session_id in ("parent", "worker", "child-without-index"):
                server.ACTIVE_TURNS.pop(session_id, None)
        with server.DELETED_SESSION_IDS_LOCK:
            for session_id in ("parent", "worker", "child-without-index"):
                server.DELETED_SESSION_IDS.discard(session_id)
        for key, value in self.old_values.items():
            setattr(server, key, value)
        self.tempdir.cleanup()

    def write_session(self, session_id, **extra):
        payload = {
            "id": session_id,
            "title": session_id,
            "agent": "codex",
            "cwd": str(self.project),
            "project_root": str(self.project),
            "turns": [],
            **extra,
        }
        Path(self.sessions, f"{session_id}.json").write_text(
            json.dumps(payload), encoding="utf-8"
        )
        return payload

    @staticmethod
    def worker_job(job_id="worker", **extra):
        payload = {
            "id": job_id,
            "kind": "session",
            "source_session_id": "parent",
            "session_id": job_id,
            "title": job_id,
            "status": "completed",
            "created_at": "2026-08-05T12:00:00-04:00",
            "updated_at": "2026-08-05T12:01:00-04:00",
        }
        payload.update(extra)
        return payload

    def test_parent_delete_refuses_even_unindexed_child_session(self):
        self.write_session("parent")
        self.write_session(
            "child-without-index",
            worker_parent_session_id="parent",
            worker_job_id="child-without-index",
        )

        with self.assertRaisesRegex(RuntimeError, "still owns 1 worker"):
            server.ui_delete_session("parent")

        self.assertTrue(Path(self.sessions, "parent.json").exists())
        self.assertTrue(Path(self.sessions, "child-without-index.json").exists())

    def test_worker_that_owns_a_nested_worker_cannot_be_orphaned(self):
        self.write_session("parent")
        self.write_session(
            "worker",
            worker_parent_session_id="parent",
            worker_job_id="worker",
        )
        self.write_session(
            "child-without-index",
            worker_parent_session_id="worker",
            worker_job_id="child-without-index",
        )

        with self.assertRaisesRegex(RuntimeError, "still owns 1 worker"):
            server.ui_delete_session("worker")

        self.assertTrue(Path(self.sessions, "worker.json").exists())
        self.assertTrue(Path(self.sessions, "child-without-index.json").exists())

    def test_deleting_worker_removes_its_parent_index_metadata(self):
        self.write_session("parent")
        self.write_session(
            "worker",
            worker_parent_session_id="parent",
            worker_job_id="worker",
        )
        server.save_worker_jobs([self.worker_job()])

        server.ui_delete_session("worker")

        self.assertFalse(Path(self.sessions, "worker.json").exists())
        self.assertTrue(Path(self.sessions, "parent.json").exists())
        self.assertEqual(server.load_worker_jobs(), [])

    def test_clear_history_keeps_metadata_for_existing_hidden_worker(self):
        self.write_session("parent")
        self.write_session(
            "worker",
            worker_parent_session_id="parent",
            worker_job_id="worker",
        )
        server.save_worker_jobs([self.worker_job(status="completed")])

        removed = server.remove_worker_jobs_for_source("parent")

        self.assertEqual(removed, [])
        self.assertEqual(server.load_worker_jobs()[0]["session_id"], "worker")

    def test_active_background_metadata_blocks_parent_delete(self):
        self.write_session("parent")
        server.save_worker_jobs(
            [
                {
                    "id": "background-1",
                    "kind": "background",
                    "source_session_id": "parent",
                    "title": "Build",
                    "status": "running",
                    "created_at": "2026-08-05T12:00:00-04:00",
                    "updated_at": "2026-08-05T12:01:00-04:00",
                }
            ]
        )

        with self.assertRaisesRegex(RuntimeError, "background worker metadata"):
            server.ui_delete_session("parent")

        self.assertTrue(Path(self.sessions, "parent.json").exists())
        self.assertEqual(server.load_worker_jobs()[0]["status"], "running")

    def test_partial_artifact_cleanup_keeps_delete_marker_and_cleans_metadata(self):
        self.write_session("parent")
        server.save_worker_jobs(
            [
                {
                    "id": "background-done",
                    "kind": "background",
                    "source_session_id": "parent",
                    "title": "Done build",
                    "status": "completed",
                }
            ]
        )
        artifact_dir = Path(server.raw_artifact_session_dir("parent"))
        artifact_dir.mkdir(parents=True)
        (artifact_dir / "result.txt").write_text("result", encoding="utf-8")

        with mock.patch.object(
            server.shutil, "rmtree", side_effect=OSError("disk error")
        ):
            with self.assertRaisesRegex(OSError, "disk error"):
                server.ui_delete_session("parent")

        self.assertFalse(Path(self.sessions, "parent.json").exists())
        with server.DELETED_SESSION_IDS_LOCK:
            self.assertIn("parent", server.DELETED_SESSION_IDS)
        self.assertEqual(server.load_worker_jobs(), [])

    def test_stale_active_worker_record_is_reconciled_not_immortal(self):
        self.write_session("parent")
        server.save_worker_jobs([self.worker_job(status="queued")])

        self.assertEqual(server.worker_session_delete_blocker({"id": "parent"}), "")

        jobs = server.load_worker_jobs()
        self.assertEqual(jobs[0]["status"], "interrupted")
        self.assertIn("missing", jobs[0]["error"])

    def test_restart_reconciliation_updates_worker_job_status_too(self):
        self.write_session("parent")
        self.write_session(
            "worker",
            worker_parent_session_id="parent",
            worker_job_id="worker",
            turns=[
                {
                    "id": "turn-1",
                    "status": "running",
                    "items": [],
                }
            ],
        )
        server.save_worker_jobs([self.worker_job(status="running")])

        self.assertEqual(server.reconcile_orphaned_turns(), 1)

        self.assertEqual(server.load_worker_jobs()[0]["status"], "interrupted")
        saved_worker = json.loads(
            Path(self.sessions, "worker.json").read_text(encoding="utf-8")
        )
        self.assertEqual(saved_worker["turns"][0]["status"], "interrupted")

    def test_worker_history_cap_never_evicts_active_jobs(self):
        server.WORKER_JOBS_MAX = 3
        active = [
            self.worker_job(
                f"active-{index}",
                session_id=f"active-{index}",
                status="running",
                updated_at=f"2026-08-05T11:0{index}:00-04:00",
            )
            for index in range(4)
        ]
        history = [
            self.worker_job(
                f"done-{index}",
                session_id=f"done-{index}",
                status="completed",
                updated_at=f"2026-08-05T12:0{index}:00-04:00",
            )
            for index in range(3)
        ]

        server.save_worker_jobs([*active, *history])

        saved = server.load_worker_jobs()
        self.assertEqual(len(saved), 4)
        self.assertTrue(all(job["status"] == "running" for job in saved))

    def test_worker_job_load_returns_normalized_records(self):
        Path(server.WORKER_JOBS_PATH).parent.mkdir(parents=True, exist_ok=True)
        Path(server.WORKER_JOBS_PATH).write_text(
            json.dumps(
                [
                    {
                        "id": "odd",
                        "kind": "unexpected",
                        "source_session_id": "parent",
                        "session_id": "odd",
                        "status": "not-a-status",
                    }
                ]
            ),
            encoding="utf-8",
        )

        loaded = server.load_worker_jobs()

        self.assertEqual(loaded[0]["kind"], "session")
        self.assertEqual(loaded[0]["status"], "queued")

    def test_worktree_actions_reject_mismatched_source_repository_metadata(self):
        worktree = Path(server.WORKTREES_DIR, "worker")
        worktree.mkdir(parents=True)
        recorded_source = self.root / "recorded-source"
        actual_source = self.root / "actual-source"
        recorded_source.mkdir()
        actual_source.mkdir()
        self.write_session(
            "worker",
            worker_parent_session_id="parent",
            worktree_path=str(worktree),
            worktree_branch="crews/worker-12345678",
            worktree_source_root=str(recorded_source),
        )

        with mock.patch.object(
            server, "git_main_repo_root", return_value=str(actual_source)
        ):
            _session, _worktree, _branch, _source, error = (
                commands._resolve_worktree_session(
                    server, {"session_id": "worker"}
                )
            )

        self.assertEqual(error[0], 409)
        self.assertIn("does not match", error[1])


class ArtifactQuotaTests(unittest.TestCase):
    def test_artifact_copy_is_atomic_private_and_exact(self):
        with tempfile.TemporaryDirectory() as tempdir:
            source = Path(tempdir, "source.txt")
            destination = Path(tempdir, "stored.txt")
            source.write_bytes(b"beta-safe")

            server.ui_atomic_copy_artifact(
                str(source), str(destination), source.stat().st_size
            )

            self.assertEqual(destination.read_bytes(), b"beta-safe")
            if os.name == "nt":
                # Windows has no owner-only permission bit to check: asking for
                # one changes nothing but a read-only flag. Privacy there comes
                # from the folder's access list, applied by restrict_dir_to_owner.
                self.assertTrue(destination.exists())
            else:
                self.assertEqual(stat.S_IMODE(destination.stat().st_mode), 0o600)
            self.assertFalse(list(Path(tempdir).glob("*.tmp-*")))

    def test_artifact_capacity_rejects_oversize_and_low_space(self):
        with tempfile.TemporaryDirectory() as tempdir:
            with self.assertRaisesRegex(RuntimeError, "per-file limit"):
                server.ui_assert_artifact_capacity(
                    tempdir, server.ARTIFACT_MAX_FILE_BYTES + 1
                )
            fake_usage = mock.Mock(free=server.ARTIFACT_MIN_FREE_BYTES)
            with mock.patch.object(server.shutil, "disk_usage", return_value=fake_usage):
                with self.assertRaisesRegex(RuntimeError, "free disk space"):
                    server.ui_assert_artifact_capacity(tempdir, 1)

    def test_clipboard_capture_stops_at_size_limit(self):
        result = server.ui_run_clipboard_command(
            [sys.executable, "-c", "import sys; sys.stdout.write('x' * 10000)"],
            max_output=1024,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"exceeds", result.stderr)


class CodexImageBlobTests(unittest.TestCase):
    """A pasted screenshot must not be stored as message text.

    Codex hands a multimodal message over as a list of parts; running str() on
    it wrote the whole base64 image into the session file, which is rewritten in
    full on every save.
    """

    def _data_url(self, kind="png"):
        return f"data:image/{kind};base64," + ("A" * 4000)

    def test_image_part_becomes_a_marker_not_megabytes(self):
        message = [
            {"type": "input_text", "text": "look at this"},
            {"type": "input_image", "image_url": self._data_url()},
        ]
        result = server.codex_message_text(message)
        self.assertIn("look at this", result)
        self.assertIn("[image]", result)
        self.assertNotIn("base64", result)
        self.assertLess(len(result), 200)

    def test_plain_string_message_is_untouched(self):
        self.assertEqual(
            server.codex_message_text("just words"),
            "just words",
        )

    def test_data_url_buried_in_a_string_is_stripped_too(self):
        raw = f"before {self._data_url('jpeg')} after"
        result = server.codex_message_text(raw)
        self.assertIn("before", result)
        self.assertIn("after", result)
        self.assertNotIn("base64", result)

    def test_a_short_inline_data_url_is_left_alone(self):
        # Only blobs get dropped — a tiny inline icon is legitimate text.
        raw = "data:image/png;base64,iVBORw0KGgo="
        self.assertEqual(server.codex_message_text(raw), raw)

    def test_nested_content_is_flattened(self):
        message = {"content": [{"type": "text", "text": "nested"}]}
        self.assertEqual(server.codex_message_text(message), "nested")

    def test_none_and_empty_are_empty(self):
        self.assertEqual(server.codex_message_text(None), "")
        self.assertEqual(server.codex_message_text([]), "")


class StreamingDeltaReplaceTests(unittest.TestCase):
    """The saved transcript must honour `replace` the way the pane does.

    Live streaming emits many deltas per turn instead of one. The recorder
    appended every one, so a second assistant message ran straight into the end
    of the first with no break, and the authoritative final text was appended to
    the stream rather than replacing it.
    """

    def _record(self, events):
        # Mirrors durable_emit's delta branch.
        item = {"type": "agentMessage", "text": ""}
        for event in events:
            if event.get("replace"):
                item["text"] = str(event.get("text") or "")
            else:
                item["text"] += str(event.get("text") or "")
        return item["text"]

    def test_pieces_of_one_message_join(self):
        text = self._record([
            {"text": "Checking ", "replace": True},
            {"text": "the files "},
            {"text": "now."},
        ])
        self.assertEqual(text, "Checking the files now.")

    def test_a_new_message_replaces_the_last_one(self):
        text = self._record([
            {"text": "Looking into it.", "replace": True},
            {"text": "Done so far:", "replace": True},
            {"text": " everything passed."},
        ])
        self.assertEqual(text, "Done so far: everything passed.")
        self.assertNotIn("Looking into it.Done", text)

    def test_final_authoritative_text_wins(self):
        text = self._record([
            {"text": "partial answ", "replace": True},
            {"text": "er"},
            {"text": "The complete answer.", "replace": True},
        ])
        self.assertEqual(text, "The complete answer.")


class ProjectsHomeTests(unittest.TestCase):
    """Crews builds its own folders but never suggested a home for the user's.

    Nothing may be created without being asked, and an existing choice must
    always win over the default.
    """

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def test_the_default_is_projects_under_home(self):
        self.assertEqual(
            server.projects_home_path({}),
            os.path.expanduser("~/Projects"),
        )

    def test_a_saved_choice_wins(self):
        chosen = os.path.join(self.tmp, "somewhere else")
        self.assertEqual(
            server.projects_home_path({"projects_home": chosen}),
            os.path.abspath(chosen),
        )

    def test_a_tilde_in_a_saved_choice_is_expanded(self):
        self.assertEqual(
            server.projects_home_path({"projects_home": "~/Work"}),
            # Normalised, because expanding "~/Work" on Windows leaves the slash
            # in the middle: the code returns a native path and so must this.
            os.path.normpath(os.path.expanduser("~/Work")),
        )

    def test_asking_for_it_creates_it_once(self):
        target = os.path.join(self.tmp, "Projects")
        with mock.patch.object(server, "CONFIG_FILE", os.path.join(self.tmp, "c.json")):
            path, created = server.create_projects_home(target)
            self.assertTrue(created)
            self.assertTrue(os.path.isdir(path))
            path, created = server.create_projects_home(target)
            self.assertFalse(created, "an existing folder must not be reported as new")

    def test_a_file_in_the_way_is_refused_not_clobbered(self):
        target = os.path.join(self.tmp, "Projects")
        with open(target, "w") as handle:
            handle.write("not a folder")
        with mock.patch.object(server, "CONFIG_FILE", os.path.join(self.tmp, "c.json")):
            with self.assertRaises(RuntimeError):
                server.create_projects_home(target)
        self.assertTrue(os.path.isfile(target), "the existing file must survive")


class HandoffIntroTests(unittest.TestCase):
    """A continuation must never open as a blank chat.

    The handoff notes are only pushed into the first prompt, so until the owner
    typed something the new chat said "No messages loaded" and gave no sign a
    handoff had happened.
    """

    def test_it_names_the_chat_it_came_from(self):
        text = server.handoff_intro_text(
            {"title": "The Hay Barn 2", "turns": [{}, {}, {}]},
            "/tmp/HANDOFF.md",
        )
        self.assertIn("The Hay Barn 2", text)
        self.assertIn("/tmp/HANDOFF.md", text)
        self.assertIn("3 messages", text)

    def test_it_still_says_something_with_nothing_to_go_on(self):
        text = server.handoff_intro_text({}, "/tmp/HANDOFF.md")
        self.assertIn("the previous chat", text)
        self.assertTrue(text.strip())

    def test_project_state_is_named_when_there_is_one(self):
        text = server.handoff_intro_text(
            {"title": "X"}, "/tmp/HANDOFF.md", "/tmp/STATE.md"
        )
        self.assertIn("/tmp/STATE.md", text)

    def test_no_long_dash_sneaks_into_it(self):
        text = server.handoff_intro_text({"title": "X"}, "/tmp/HANDOFF.md")
        self.assertNotIn("—", text)
        self.assertNotIn("–", text)


class HandoffKeepsProjectIdentityTests(unittest.TestCase):
    """A handoff from a project chat has to land back in that project.

    The app picks which view to open from project_chat and project_id. Without
    them the continuation opened as a loose conversation, with no file tree and
    no viewer beside it.
    """

    def _carry(self, source):
        # Mirrors the block in _deploy_handoff_locked.
        session = {"id": "new", "cwd": "/inferred/root"}
        if source.get("project_chat"):
            session["project_chat"] = True
            pid = server.clean_text(source.get("project_id"))
            if pid:
                session["project_id"] = pid
            native = server.clean_text(source.get("native_cwd"))
            if native:
                session["native_cwd"] = native
        return session

    def test_a_project_chat_hands_off_as_a_project_chat(self):
        out = self._carry({
            "project_chat": True,
            "project_id": "the-hay-barn-95d45876a1",
            "native_cwd": "/projects/Open Projects/The Hay Barn",
        })
        self.assertIs(out["project_chat"], True)
        self.assertEqual(out["project_id"], "the-hay-barn-95d45876a1")
        self.assertEqual(
            out["native_cwd"], "/projects/Open Projects/The Hay Barn"
        )

    def test_a_loose_conversation_stays_loose(self):
        out = self._carry({"project_chat": False, "project_id": "x"})
        self.assertNotIn("project_chat", out)
        self.assertNotIn("project_id", out)


class FreeHandoffTitleTests(unittest.TestCase):
    """A suggested continuation name must step past names already in use.

    The button proposes "<name> 3" from "<name> 2" without knowing what exists,
    so a leftover session on that name used to make the handoff fail outright.
    """

    def _patch(self, existing):
        return mock.patch.object(
            server,
            "sessions_for_handoff_title",
            lambda agent, root: [{"title": t} for t in existing],
        ), mock.patch.object(
            server, "infer_project_root", lambda source, fallback: "/tmp/project"
        )

    def _resolve(self, wanted, existing, base="The Hay Barn", seq=3):
        sessions, root = self._patch(existing)
        with sessions, root:
            return server.free_handoff_title({}, "claude", wanted, base, seq)

    def test_a_free_name_is_used_as_is(self):
        self.assertEqual(
            self._resolve("The Hay Barn 3", ["The Hay Barn 2"]),
            "The Hay Barn 3",
        )

    def test_a_taken_name_steps_forward(self):
        self.assertEqual(
            self._resolve("The Hay Barn 3", ["The Hay Barn 2", "The Hay Barn 3"]),
            "The Hay Barn 4",
        )

    def test_it_steps_past_a_whole_run_of_taken_names(self):
        existing = [f"The Hay Barn {n}" for n in range(2, 12)]
        self.assertEqual(self._resolve("The Hay Barn 3", existing), "The Hay Barn 12")

    def test_case_does_not_let_a_duplicate_through(self):
        self.assertEqual(
            self._resolve("The Hay Barn 3", ["the hay barn 3"]),
            "The Hay Barn 4",
        )

    def test_a_blank_name_is_left_for_the_caller_to_handle(self):
        self.assertEqual(self._resolve("", ["The Hay Barn 3"]), "")


class TokenTotalIncludesCacheTests(unittest.TestCase):
    """The token count must count the tokens.

    It used to be input + output only, because Claude sends no total and the
    fallback added the two smallest numbers. Measured on a real 98-minute turn:
    it read 12,329 while the same record held 2,421,180 cache-read and 427,135
    cache-creation tokens.
    """

    def _emit(self, usage, live=False):
        seen = []
        server.emit_usage(seen.append, usage, live=live)
        return seen[0] if seen else {}

    def test_the_real_turn_that_exposed_this(self):
        out = self._emit({
            "input_tokens": 24,
            "output_tokens": 12305,
            "cache_creation_input_tokens": 427135,
            "cache_read_input_tokens": 2421180,
        })
        self.assertEqual(out["total_tokens"], 24 + 12305 + 427135 + 2421180)
        self.assertNotEqual(out["total_tokens"], 12329, "the old wrong answer")

    def test_a_client_total_that_omits_cache_does_not_win(self):
        # Claude's own `result` reports a total that excludes cache. Trusting it
        # verbatim reintroduced exactly the bug this fixes.
        out = self._emit({
            "input_tokens": 24,
            "output_tokens": 12305,
            "total_tokens": 12329,
            "cache_creation_input_tokens": 427135,
            "cache_read_input_tokens": 2421180,
        })
        self.assertGreater(out["total_tokens"], 2_800_000)

    def test_a_larger_client_total_is_still_trusted(self):
        out = self._emit({"input_tokens": 10, "output_tokens": 10, "total_tokens": 999})
        self.assertEqual(out["total_tokens"], 999)

    def test_a_turn_with_no_cache_is_unchanged(self):
        out = self._emit({"input_tokens": 100, "output_tokens": 50})
        self.assertEqual(out["total_tokens"], 150)

    def test_sub_agent_tokens_are_added_not_dropped(self):
        # A helper's tokens were reported in the work log and counted nowhere.
        out = self._emit({
            "input_tokens": 100,
            "output_tokens": 50,
            "worker_tokens": 40000,
        }, live=True)
        self.assertEqual(out["worker_tokens"], 40000)
        self.assertEqual(out["total_tokens"], 150 + 40000)


class RoutingIsOptInTests(unittest.TestCase):
    """Nobody gets delegation unless they ask for it.

    Smart mode injected a policy telling the agent to hand work to Haiku and
    Sonnet at low effort. Community measurements put subagent-heavy runs at
    around 7x the tokens of a single thread, and nothing on screen said which
    model had answered. It stays available; it is not the default.
    """

    def test_a_fresh_install_gets_direct(self):
        with mock.patch.object(server, "load_json", lambda *a, **k: {}):
            self.assertEqual(server.orchestration_mode(), "direct")

    def test_an_explicit_smart_choice_is_honoured(self):
        with mock.patch.object(
            server, "load_json", lambda *a, **k: {"claude_orchestration": {"mode": "smart"}}
        ):
            self.assertEqual(server.orchestration_mode(), "smart")

    def test_a_config_with_no_mode_still_gets_direct(self):
        with mock.patch.object(
            server, "load_json", lambda *a, **k: {"claude_orchestration": {"response_style": {}}}
        ):
            self.assertEqual(server.orchestration_mode(), "direct")


class CodexUsageDeltaFieldNamesTests(unittest.TestCase):
    """Codex reports thread running totals; every field must be reduced to the turn.

    The field list held only Crews's internal names, but the rename happens later
    in emit_usage. So cached_input_tokens, cache_write_input_tokens and
    reasoning_output_tokens were never subtracted and passed through as the
    thread's running total. Values below are real, read out of a Codex rollout.
    """

    AFTER = {
        "input_tokens": 21358803, "cached_input_tokens": 20815744,
        "cache_write_input_tokens": 0, "output_tokens": 63702,
        "reasoning_output_tokens": 28908, "total_tokens": 21422505,
    }
    TURN = {
        "input_tokens": 116403, "cached_input_tokens": 113408,
        "cache_write_input_tokens": 0, "output_tokens": 14,
        "reasoning_output_tokens": 0, "total_tokens": 116417,
    }

    def test_every_field_reduces_to_the_turn(self):
        before = {k: self.AFTER[k] - v for k, v in self.TURN.items()}
        turn, _ = server.codex_turn_usage_delta(before, self.AFTER)
        for field, expected in self.TURN.items():
            self.assertEqual(turn.get(field), expected, field)

    def test_cache_is_not_left_cumulative(self):
        # The specific failure: 20,815,744 shown for a turn that used 113,408.
        before = {k: self.AFTER[k] - v for k, v in self.TURN.items()}
        turn, _ = server.codex_turn_usage_delta(before, self.AFTER)
        self.assertLess(turn["cached_input_tokens"], 200_000)

    def test_codexs_own_field_names_are_all_covered(self):
        for field in ("cached_input_tokens", "cache_write_input_tokens",
                      "reasoning_output_tokens"):
            self.assertIn(field, server.CODEX_CUMULATIVE_USAGE_FIELDS)

    def test_a_thread_reset_takes_the_figures_as_they_are(self):
        turn, _ = server.codex_turn_usage_delta(
            {"input_tokens": 900, "output_tokens": 900}, {"input_tokens": 5, "output_tokens": 5}
        )
        self.assertEqual(turn["input_tokens"], 5)

    def test_no_field_can_go_negative(self):
        turn, _ = server.codex_turn_usage_delta(
            {"cached_input_tokens": 500}, {"cached_input_tokens": 100, "input_tokens": 10}
        )
        self.assertGreaterEqual(turn["cached_input_tokens"], 0)


class NoForcedRestatementTests(unittest.TestCase):
    """Replies must not be required to open by restating the request.

    The old rule demanded an "Understood: <task>" line on every reply. With
    nothing accurate to restate the model produced a plausible-sounding one
    instead: a reply opened "Understood: confirm the rule before I build it" when
    that had not been asked. It also compressed multi-part requests to one
    sentence before answering, and the answer followed the compression.
    """

    def test_no_forced_opener_anywhere_in_the_injected_prompt(self):
        blob = server.ACK_BEFORE_WORK + server.CHAT_RESULT_DISCIPLINE
        self.assertNotIn("Understood:", blob)
        self.assertNotIn("ALWAYS begin your reply", blob)

    def test_asking_when_unclear_is_kept(self):
        self.assertIn("unclear", server.ACK_BEFORE_WORK.lower())
        self.assertIn("stop", server.ACK_BEFORE_WORK.lower())

    def test_restating_the_request_is_explicitly_discouraged(self):
        self.assertIn("restatement", server.ACK_BEFORE_WORK.lower())


class AgentRulesWriterTests(unittest.TestCase):
    """Write the per-client rules files instead of injecting them every turn.

    Claude reads CLAUDE.md, Codex reads AGENTS.md, Gemini reads GEMINI.md, and
    each ignores the others'. A file costs nothing per turn and the owner can
    edit it; an injected copy costs a turn and he cannot.
    """

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def test_it_writes_one_file_per_client(self):
        out = server.write_agent_rules(self.tmp)
        self.assertEqual(sorted(out["written"]), ["AGENTS.md", "CLAUDE.md", "GEMINI.md"])
        for name in out["written"]:
            self.assertTrue(os.path.isfile(os.path.join(self.tmp, name)))

    def test_an_existing_file_is_never_clobbered(self):
        mine = os.path.join(self.tmp, "CLAUDE.md")
        with open(mine, "w") as handle:
            handle.write("my own rules, do not touch")
        out = server.write_agent_rules(self.tmp)
        self.assertIn("CLAUDE.md", out["skipped"])
        with open(mine) as handle:
            self.assertEqual(handle.read(), "my own rules, do not touch")

    def test_overwrite_only_when_asked(self):
        mine = os.path.join(self.tmp, "CLAUDE.md")
        with open(mine, "w") as handle:
            handle.write("old")
        server.write_agent_rules(self.tmp, overwrite=True)
        with open(mine) as handle:
            self.assertIn("Lead with the answer", handle.read())

    def test_one_client_at_a_time(self):
        out = server.write_agent_rules(self.tmp, ["codex"])
        self.assertEqual(out["written"], ["AGENTS.md"])
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "CLAUDE.md")))

    def test_a_missing_folder_is_refused(self):
        with self.assertRaises(ValueError):
            server.write_agent_rules(os.path.join(self.tmp, "nope"))

    def test_the_template_carries_no_long_dash(self):
        self.assertNotIn("\u2014", server.AGENT_RULES_TEMPLATE)


if __name__ == "__main__":
    unittest.main()


class CodexUsageWindowLabelTests(unittest.TestCase):
    """The label and purpose the Codex limits badge shows must come from the
    window's real length, never from which dict key ("primary"/"secondary")
    it arrived under.

    Reported 2026-09-10: the badge showed one window, 35% used, resetting in
    four days, captioned "Current 5-hour usage window". The real payload had
    `primary: {window_minutes: 10080, ...}, secondary: null` -- a single
    7-day window under the "primary" key, on a plan with no separate 5-hour
    allowance at all. The old code assumed primary always means 5 hours and
    secondary always means a week; this plan proved that assumption false.
    """

    def test_a_short_window_is_labelled_5h(self):
        label, purpose = server.codex_usage_window_label(300, "primary")
        self.assertEqual(label, "5h")
        self.assertIn("5-hour", purpose)

    def test_the_real_reported_case_a_week_long_window_under_primary(self):
        # This is the exact payload that produced the wrong caption.
        label, purpose = server.codex_usage_window_label(10080, "primary")
        self.assertEqual(label, "week")
        self.assertIn("weekly", purpose)
        self.assertNotIn("5-hour", purpose)

    def test_a_week_long_window_under_secondary_is_still_a_week(self):
        label, purpose = server.codex_usage_window_label(10080, "secondary")
        self.assertEqual(label, "week")
        self.assertIn("weekly", purpose)

    def test_neither_360_nor_10080_minutes_is_never_claimed(self):
        # An in-between or unusual plan window must describe itself
        # honestly rather than being forced into "5h" or "week".
        label, purpose = server.codex_usage_window_label(1440, "primary")
        self.assertNotEqual(label, "5h")
        self.assertNotEqual(label, "week")
        self.assertIn("1-day", purpose)

    def test_zero_or_missing_minutes_never_invents_a_duration(self):
        for minutes in (0, None):
            label, purpose = server.codex_usage_window_label(minutes, "primary")
            self.assertEqual(label, "primary")
            self.assertNotIn("5-hour", purpose)
            self.assertNotIn("weekly", purpose)


class WorkerSeedTurnPromotionTests(unittest.TestCase):
    """BUILD 37: a worker's seeded ``pending`` turn (SESSION_TURN_CONTRACT.md
    C-06) is the crash-safe handoff between spawn and start, not a second
    message. The real /send admission path must promote/replace it with
    the actual running turn -- never duplicate it, never touch it before
    the ACTIVE_TURNS claim, and never consume a mismatched or non-worker
    turn."""

    SESSION_ID = "worker-autostart-session"
    PROMPT = "build the proof"

    def setUp(self):
        import io  # noqa: F401 (used by _post_send)

        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        self._session_path = self.sessions / f"{self.SESSION_ID}.json"
        self._write_worker_session_with_pending_seed(self.PROMPT)
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        self._original_run_turn = server.run_turn
        server.run_turn = self._fake_run_turn

    def tearDown(self):
        server.run_turn = self._original_run_turn
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.SESSION_ID, None)
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        self._tempdir.cleanup()

    @staticmethod
    def _fake_run_turn(session, user_text, requested_model, emit, control):
        # Deterministic, instant, no subprocess/network -- only the
        # admission/persistence shape around it is under test here.
        return "ok", requested_model

    def _write_worker_session_with_pending_seed(self, prompt, worker=True):
        payload = {
            "id": self.SESSION_ID,
            "agent": "ollama",
            "backend": {"model": "Default"},
            "cwd": str(self.cwd),
            "turns": [
                {
                    "id": "seed-turn",
                    "created_at": "2026-01-01T00:00:00Z",
                    "status": "pending",
                    "prompt": prompt,
                    "items": [
                        {
                            "type": "userMessage",
                            "content": [{"type": "text", "text": prompt}],
                        }
                    ],
                }
            ],
        }
        if worker:
            payload["worker_job_id"] = "job-1"
        self._session_path.write_text(json.dumps(payload), encoding="utf-8")

    def _post_send(self, body):
        import io

        handler = object.__new__(server.Handler)
        raw = json.dumps(body).encode("utf-8")
        handler.path = "/send"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler._deny_unauthorized = lambda parsed: False
        handler._cors = lambda: None
        handler._json = lambda status, payload: None
        handler.do_POST()
        return handler.wfile.getvalue().decode("utf-8")

    def _disk_turns(self):
        return json.loads(self._session_path.read_text(encoding="utf-8")).get(
            "turns"
        ) or []

    def test_consume_matching_worker_seed_turn_only_removes_the_exact_match(self):
        # Direct unit coverage of the pure helper, independent of the
        # streaming /send path.
        matching = {
            "worker_job_id": "job-1",
            "turns": [{"status": "pending", "prompt": "build the proof"}],
        }
        server.consume_matching_worker_seed_turn(matching, "build the proof")
        self.assertEqual(matching["turns"], [])

        mismatched = {
            "worker_job_id": "job-1",
            "turns": [{"status": "pending", "prompt": "something else"}],
        }
        server.consume_matching_worker_seed_turn(mismatched, "build the proof")
        self.assertEqual(len(mismatched["turns"]), 1)

        non_worker = {"turns": [{"status": "pending", "prompt": "build the proof"}]}
        server.consume_matching_worker_seed_turn(non_worker, "build the proof")
        self.assertEqual(len(non_worker["turns"]), 1)

        already_running = {
            "worker_job_id": "job-1",
            "turns": [{"status": "completed", "prompt": "build the proof"}],
        }
        server.consume_matching_worker_seed_turn(already_running, "build the proof")
        self.assertEqual(len(already_running["turns"]), 1)

    def test_starting_the_seeded_prompt_through_send_produces_exactly_one_turn(self):
        # RED against 38dc4b3: today's /send admission always appends a
        # second turn beside the seed, leaving two turns bearing the same
        # prompt (one forever stuck "pending", since nothing ever starts it).
        output = self._post_send(
            {"session_id": self.SESSION_ID, "message": self.PROMPT}
        )
        self.assertNotIn("error", output.lower())

        turns = self._disk_turns()
        self.assertEqual(
            len(turns), 1, f"expected exactly one turn, got {len(turns)}: {turns}"
        )
        self.assertEqual(turns[0]["prompt"], self.PROMPT)
        self.assertNotEqual(turns[0]["status"], "pending")

    def test_a_mismatched_prompt_never_consumes_the_seed_leaving_two_turns(self):
        # An ordinary send with a DIFFERENT message than the seed must
        # never eat the seed -- it is not a match, so it stays exactly as
        # spawn left it, and the new message becomes its own turn.
        output = self._post_send(
            {"session_id": self.SESSION_ID, "message": "a different message"}
        )
        self.assertNotIn("error", output.lower())
        turns = self._disk_turns()
        self.assertEqual(len(turns), 2)
        self.assertEqual(turns[0]["status"], "pending")
        self.assertEqual(turns[0]["prompt"], self.PROMPT)
        self.assertEqual(turns[1]["prompt"], "a different message")

    def test_an_ordinary_non_worker_session_turn_is_never_consumed(self):
        # A plain chat's own history must never be touched by this
        # mechanism at all, even if it had a stale pending turn with a
        # matching prompt.
        self._write_worker_session_with_pending_seed(self.PROMPT, worker=False)

        output = self._post_send(
            {"session_id": self.SESSION_ID, "message": self.PROMPT}
        )
        self.assertNotIn("error", output.lower())
        turns = self._disk_turns()
        self.assertEqual(
            len(turns), 2, "a non-worker session's turn was wrongly consumed"
        )

    def test_a_losing_racer_never_consumes_the_seed(self):
        # The seed must only ever be touched AFTER the ACTIVE_TURNS claim
        # is won -- a second, losing client racing the same start must
        # leave the durable seed completely untouched.
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS[self.SESSION_ID] = server.TurnControl()
        try:
            output = self._post_send(
                {"session_id": self.SESSION_ID, "message": self.PROMPT}
            )
        finally:
            with server.ACTIVE_LOCK:
                server.ACTIVE_TURNS.pop(self.SESSION_ID, None)

        self.assertIn("already has an active turn", output)
        turns = self._disk_turns()
        self.assertEqual(len(turns), 1)
        self.assertEqual(turns[0]["status"], "pending")
        self.assertEqual(turns[0]["prompt"], self.PROMPT)


class WorkerSpawnStartNeededSignalTests(unittest.TestCase):
    """BUILD 37: /worker/spawn must report an explicit, non-inferred signal
    distinguishing a freshly created pending worker (start_needed=True)
    from an existing, already-active deduplicated one (start_needed=False)."""

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        self._old_worker_jobs_path = server.WORKER_JOBS_PATH
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        server.WORKER_JOBS_PATH = str(root / "worker-jobs.json")
        self.source_id = "spawn-source"
        server.save_session(
            {
                "id": self.source_id,
                "agent": "claude",
                "cwd": str(self.cwd),
                "turns": [],
            }
        )

    def tearDown(self):
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        server.WORKER_JOBS_PATH = self._old_worker_jobs_path
        self._tempdir.cleanup()

    def test_a_freshly_created_worker_reports_start_needed_true(self):
        session, start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertTrue(start_needed)
        self.assertEqual(session["turns"][-1]["status"], "pending")
        self.assertEqual(session["turns"][-1]["prompt"], "do the thing")

    def test_an_abandoned_queued_worker_stays_start_needed_true_on_retry(self):
        # Case A (START 49 correction): the first caller spawned the worker
        # but never actually started it (closed, crashed, or lost the
        # response before /send). The job is still "queued" and the exact
        # pending seed is untouched -- an identical retry MUST still report
        # start_needed=true, or the seed is permanently stranded.
        first_session, first_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertTrue(first_start_needed)
        self.assertEqual(first_session["turns"][-1]["status"], "pending")

        second_session, second_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertTrue(second_start_needed)
        self.assertEqual(second_session["id"], first_session["id"])
        self.assertEqual(second_session["turns"][-1]["status"], "pending")

    def test_a_genuinely_running_worker_reports_start_needed_false(self):
        # Case B: once a caller has actually claimed the job (status
        # "running", e.g. because /send is mid-flight for it), an identical
        # retry must not be told to start it again.
        first_session, first_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertTrue(first_start_needed)
        server.mark_worker_job_status(first_session["id"], "running")

        second_session, second_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertFalse(second_start_needed)
        self.assertEqual(second_session["id"], first_session["id"])

    def test_a_queued_worker_with_no_matching_pending_seed_reports_false(self):
        # A queued job whose worker session no longer ends in the exact
        # matching pending seed (e.g. some other turn was appended without
        # going through the ordinary consume-then-append path) must not be
        # reported as start-needed and must not invent/consume a prompt.
        first_session, first_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertTrue(first_start_needed)
        worker = server.load_session(first_session["id"])
        worker["turns"][-1]["status"] = "completed"
        server.save_session(worker)

        second_session, second_start_needed = server.spawn_worker_session_with_status(
            self.source_id, "do the thing", agent="claude", model="", effort=""
        )
        self.assertFalse(second_start_needed)
        self.assertEqual(second_session["id"], first_session["id"])

    def test_spawn_worker_session_backward_compatible_return_is_unchanged(self):
        # The plain spawn_worker_session() wrapper (used elsewhere, e.g.
        # tests/test_secret_persistence.py) must still return a bare
        # session dict, not a tuple.
        session = server.spawn_worker_session(
            self.source_id, "do another thing", agent="claude", model="", effort=""
        )
        self.assertIsInstance(session, dict)
        self.assertEqual(session["turns"][-1]["prompt"], "do another thing")


class WorkerStartPersistenceOrderingTests(unittest.TestCase):
    """BUILD 39: the durable promoted SESSION is the authority for whether
    a worker actually started, not the job record. `/send` may only
    advance a worker job from `queued` to `running` AFTER the promoted
    session (seed consumed, running turn appended) has been durably
    saved. A failed session save must leave the job `queued`, the on-disk
    session with its exact untouched pending seed, and no ACTIVE_TURNS
    claim -- so an identical spawn is retryable (start_needed: true)."""

    PROMPT = "build the proof"

    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        root = Path(self._tempdir.name)
        self.sessions = root / "sessions"
        self.sessions.mkdir()
        self.cwd = root / "proj"
        self.cwd.mkdir()
        self._old_sess_dir = server.SESS_DIR
        self._old_config = server.CONFIG_FILE
        self._old_worker_jobs_path = server.WORKER_JOBS_PATH
        server.SESS_DIR = str(self.sessions)
        server.CONFIG_FILE = str(root / "config.json")
        server.WORKER_JOBS_PATH = str(root / "worker-jobs.json")
        self.source_id = "worker-start-persistence-source"
        server.save_session(
            {
                "id": self.source_id,
                "agent": "claude",
                "cwd": str(self.cwd),
                "turns": [],
            }
        )
        worker_session, start_needed = server.spawn_worker_session_with_status(
            self.source_id, self.PROMPT, agent="claude", model="", effort=""
        )
        self.assertTrue(start_needed)
        self.worker_id = worker_session["id"]
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.worker_id, None)
        self._original_run_turn = server.run_turn
        server.run_turn = self._fake_run_turn
        self._original_save_session = server.save_session

    def tearDown(self):
        server.run_turn = self._original_run_turn
        server.save_session = self._original_save_session
        with server.ACTIVE_LOCK:
            server.ACTIVE_TURNS.pop(self.worker_id, None)
        server.SESS_DIR = self._old_sess_dir
        server.CONFIG_FILE = self._old_config
        server.WORKER_JOBS_PATH = self._old_worker_jobs_path
        self._tempdir.cleanup()

    @staticmethod
    def _fake_run_turn(session, user_text, requested_model, emit, control):
        return "ok", requested_model

    def _post_send(self, body):
        import io

        handler = object.__new__(server.Handler)
        raw = json.dumps(body).encode("utf-8")
        handler.path = "/send"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.send_response = lambda *a, **k: None
        handler.send_header = lambda *a, **k: None
        handler.end_headers = lambda *a, **k: None
        handler._deny_foreign_origin = lambda: False
        handler._deny_unauthorized = lambda parsed: False
        handler._cors = lambda: None
        handler._json = lambda status, payload: None
        handler.do_POST()
        return handler.wfile.getvalue().decode("utf-8")

    def _worker_job(self):
        jobs = server.load_worker_jobs()
        matches = [job for job in jobs if job.get("session_id") == self.worker_id]
        self.assertEqual(len(matches), 1, matches)
        return matches[0]

    def _disk_turns(self):
        path = self.sessions / f"{self.worker_id}.json"
        return json.loads(path.read_text(encoding="utf-8")).get("turns") or []

    def test_a_failed_promoted_session_save_leaves_a_retryable_queued_worker(self):
        # RED against 4070c7d: the job is marked "running" BEFORE
        # save_session() is even attempted, so a save failure here left
        # the durable job "running" over a session that still held its
        # exact pending seed -- permanently stranded (dedup would return
        # start_needed: false on the next identical spawn).
        real_save_session = server.save_session
        calls = {"count": 0}

        def _fail_first_save(*args, **kwargs):
            calls["count"] += 1
            if calls["count"] == 1:
                raise OSError("forced promoted-session save failure")
            return real_save_session(*args, **kwargs)

        server.save_session = _fail_first_save
        try:
            output = self._post_send(
                {"session_id": self.worker_id, "message": self.PROMPT}
            )
        finally:
            server.save_session = real_save_session

        self.assertIn("could not start turn", output)
        with server.ACTIVE_LOCK:
            self.assertNotIn(self.worker_id, server.ACTIVE_TURNS)

        job = self._worker_job()
        self.assertEqual(job.get("status"), "queued")

        turns = self._disk_turns()
        self.assertEqual(len(turns), 1)
        self.assertEqual(turns[0]["status"], "pending")
        self.assertEqual(turns[0]["prompt"], self.PROMPT)

        retry_session, retry_start_needed = server.spawn_worker_session_with_status(
            self.source_id, self.PROMPT, agent="claude", model="", effort=""
        )
        self.assertEqual(retry_session["id"], self.worker_id)
        self.assertTrue(retry_start_needed)

    def test_a_successful_start_saves_the_session_before_marking_the_job_running(
        self,
    ):
        # RED against 4070c7d: it records the opposite order
        # (mark_worker_job_status("running") before save_session()).
        order = []
        real_save_session = server.save_session
        real_mark_worker_job_status = server.mark_worker_job_status

        def _recording_save_session(*args, **kwargs):
            order.append("save_session")
            return real_save_session(*args, **kwargs)

        def _recording_mark_worker_job_status(*args, **kwargs):
            order.append("mark_worker_job_status")
            return real_mark_worker_job_status(*args, **kwargs)

        server.save_session = _recording_save_session
        server.mark_worker_job_status = _recording_mark_worker_job_status
        try:
            output = self._post_send(
                {"session_id": self.worker_id, "message": self.PROMPT}
            )
        finally:
            server.save_session = real_save_session
            server.mark_worker_job_status = real_mark_worker_job_status

        self.assertNotIn("error", output.lower())
        self.assertIn("save_session", order)
        self.assertIn("mark_worker_job_status", order)
        self.assertLess(
            order.index("save_session"),
            order.index("mark_worker_job_status"),
            f"save_session must complete before the job is marked running: {order}",
        )
        # The job legitimately advances past "running" to "completed" once
        # the (fake, instant) turn finishes -- that later transition is not
        # under test here, only that the FIRST save_session precedes the
        # FIRST mark_worker_job_status call, which is the running-admission
        # ordering this build fixes.
        job = self._worker_job()
        self.assertIn(job.get("status"), {"running", "completed"})

    def test_a_failed_job_status_advance_restores_the_retryable_pending_seed(self):
        # START 52 correction, RED against 9e2c7c7: the promoted session
        # save now succeeds and durably writes the running turn BEFORE
        # mark_worker_job_status("running") is even attempted. If that
        # call then fails, the outer exception released the claim and
        # reported failure while leaving the just-written running turn
        # orphaned on disk (SESSION_TURN_CONTRACT.md §4's no-orphan
        # contract) instead of restoring the retryable pending seed.
        real_mark_worker_job_status = server.mark_worker_job_status

        def _fail_only_running(session_id, status, error=""):
            if status == "running":
                raise RuntimeError("worker registry unavailable")
            return real_mark_worker_job_status(session_id, status, error)

        server.mark_worker_job_status = _fail_only_running
        try:
            output = self._post_send(
                {"session_id": self.worker_id, "message": self.PROMPT}
            )
        finally:
            server.mark_worker_job_status = real_mark_worker_job_status

        self.assertIn("could not start turn", output)
        with server.ACTIVE_LOCK:
            self.assertNotIn(self.worker_id, server.ACTIVE_TURNS)

        job = self._worker_job()
        self.assertEqual(job.get("status"), "queued")

        turns = self._disk_turns()
        self.assertEqual(len(turns), 1, turns)
        self.assertEqual(turns[0]["status"], "pending")
        self.assertEqual(turns[0]["prompt"], self.PROMPT)

        retry_session, retry_start_needed = server.spawn_worker_session_with_status(
            self.source_id, self.PROMPT, agent="claude", model="", effort=""
        )
        self.assertEqual(retry_session["id"], self.worker_id)
        self.assertTrue(retry_start_needed)

    def test_a_failed_compensation_keeps_the_claim_and_runs_the_turn_anyway(self):
        # Double failure: the job-status advance fails AND restoring the
        # original snapshot also fails. The running turn is already
        # durable and cannot be safely un-promoted, so this must NOT
        # report a false start failure or abandon the claim -- it must run
        # the ordinary (fake) turn through to completion.
        real_mark_worker_job_status = server.mark_worker_job_status
        real_save_session = server.save_session
        save_calls = {"count": 0}

        def _fail_only_running(session_id, status, error=""):
            if status == "running":
                raise RuntimeError("worker registry unavailable")
            return real_mark_worker_job_status(session_id, status, error)

        def _fail_second_save(*args, **kwargs):
            save_calls["count"] += 1
            if save_calls["count"] == 2:
                raise OSError("forced compensation save failure")
            return real_save_session(*args, **kwargs)

        server.mark_worker_job_status = _fail_only_running
        server.save_session = _fail_second_save
        try:
            output = self._post_send(
                {"session_id": self.worker_id, "message": self.PROMPT}
            )
        finally:
            server.mark_worker_job_status = real_mark_worker_job_status
            server.save_session = real_save_session

        self.assertNotIn("error", output.lower())
        self.assertGreaterEqual(
            save_calls["count"],
            2,
            "the compensation attempt itself must have been made",
        )

        with server.ACTIVE_LOCK:
            self.assertNotIn(
                self.worker_id,
                server.ACTIVE_TURNS,
                "the ordinary completion path must still release the claim",
            )

        turns = self._disk_turns()
        self.assertEqual(len(turns), 1, turns)
        self.assertEqual(
            turns[0]["status"],
            "completed",
            "the durable running turn must have been run to completion, not abandoned",
        )
        self.assertEqual(turns[0]["prompt"], self.PROMPT)

    def test_a_persistent_registry_failure_never_wedges_the_turn_and_is_later_reconciled(
        self,
    ):
        # START 53 correction, RED against b1549b1: the terminal
        # mark_worker_job_status(...) call sat directly in the outer
        # `finally`, before the final session save and before the nested
        # `finally` that releases ACTIVE_TURNS. If the worker registry
        # stayed unavailable through completion, that raw OSError escaped
        # the handler entirely -- no "done", no final save, and the claim
        # left wedged in ACTIVE_TURNS forever.
        real_mark_worker_job_status = server.mark_worker_job_status
        real_save_session = server.save_session
        save_calls = {"count": 0}

        def _always_fail_job_status(*args, **kwargs):
            raise OSError("worker registry unavailable")

        def _fail_only_the_compensation_save(*args, **kwargs):
            save_calls["count"] += 1
            if save_calls["count"] == 2:
                raise OSError("forced compensation save failure")
            return real_save_session(*args, **kwargs)

        server.mark_worker_job_status = _always_fail_job_status
        server.save_session = _fail_only_the_compensation_save
        try:
            output = self._post_send(
                {"session_id": self.worker_id, "message": self.PROMPT}
            )
        finally:
            server.mark_worker_job_status = real_mark_worker_job_status
            server.save_session = real_save_session

        # No exception escaped -- do_POST returned an ordinary NDJSON body,
        # not a raw traceback, and the stream reached a "done" event.
        self.assertNotIn("Traceback", output)
        self.assertIn('"type": "done"', output)
        self.assertIn(
            "worker status could not be recorded",
            output,
            "the persistent registry failure must be visibly, plainly disclosed",
        )

        with server.ACTIVE_LOCK:
            self.assertNotIn(
                self.worker_id,
                server.ACTIVE_TURNS,
                "a persistent registry failure must never wedge the claim",
            )

        turns = self._disk_turns()
        self.assertEqual(len(turns), 1, turns)
        self.assertEqual(
            turns[0]["status"],
            "completed",
            "the ordinary fake turn must reach a durably completed state",
        )
        self.assertEqual(turns[0]["prompt"], self.PROMPT)

        # Stale job: the durable session is terminal, but every job-status
        # write failed, so the job record itself is still whatever it was
        # before completion (never advanced to "completed").
        stale_job = self._worker_job()
        self.assertNotEqual(stale_job.get("status"), "completed")

        # The registry becomes writable again. An identical later spawn
        # must reconcile the stale job from the authoritative session,
        # never restart or duplicate the already-finished prompt.
        (
            reconciled_session,
            reconciled_start_needed,
        ) = server.spawn_worker_session_with_status(
            self.source_id, self.PROMPT, agent="claude", model="", effort=""
        )
        self.assertEqual(reconciled_session["id"], self.worker_id)
        self.assertFalse(reconciled_start_needed)

        repaired_job = self._worker_job()
        self.assertEqual(repaired_job.get("status"), "completed")

        final_turns = self._disk_turns()
        self.assertEqual(len(final_turns), 1, final_turns)
        self.assertEqual(final_turns[0]["prompt"], self.PROMPT)
        self.assertEqual(final_turns[0]["status"], "completed")

    def test_a_registry_failure_during_startup_reconciliation_is_repaired_by_the_next_spawn(
        self,
    ):
        # START 54 correction, RED against ee547c0: reconcile_orphaned_turns()
        # durably writes a running turn to "interrupted" at startup, then
        # tries to tell the worker registry -- if that write fails, the
        # job stays falsely "running" forever, because
        # worker_session_terminal_turn_status() did not recognize
        # "interrupted" as terminal, so the spawn/dedup path never
        # repaired it even after the registry recovered.
        session = server.load_session(self.worker_id)
        session["turns"][-1]["status"] = "running"
        server.save_session(session)
        server.mark_worker_job_status(self.worker_id, "running")
        self.assertEqual(self._worker_job().get("status"), "running")

        real_mark_worker_job_status = server.mark_worker_job_status

        def _always_fail(*args, **kwargs):
            raise OSError("worker registry unavailable")

        server.mark_worker_job_status = _always_fail
        try:
            fixed = server.reconcile_orphaned_turns()
        finally:
            server.mark_worker_job_status = real_mark_worker_job_status

        self.assertEqual(fixed, 1)
        reconciled_session = server.load_session(self.worker_id)
        self.assertEqual(reconciled_session["turns"][-1]["status"], "interrupted")

        stale_job = self._worker_job()
        self.assertEqual(
            stale_job.get("status"),
            "running",
            "the job-status write failed, so it must still read the old value",
        )

        # The registry recovers. An identical spawn must recognize the
        # durable "interrupted" turn as terminal, repair the stale job,
        # and never restart or duplicate the prompt.
        reconciled, start_needed = server.spawn_worker_session_with_status(
            self.source_id, self.PROMPT, agent="claude", model="", effort=""
        )
        self.assertEqual(reconciled["id"], self.worker_id)
        self.assertFalse(start_needed)

        repaired_job = self._worker_job()
        self.assertEqual(repaired_job.get("status"), "interrupted")

        final_turns = self._disk_turns()
        self.assertEqual(len(final_turns), 1, final_turns)
        self.assertEqual(final_turns[0]["prompt"], self.PROMPT)
        self.assertEqual(final_turns[0]["status"], "interrupted")


class SessionTurnContractDocumentIsNotStaleTests(unittest.TestCase):
    """BUILD 48 (Section P): docs/SESSION_TURN_CONTRACT.md is cited directly
    by production code and tests (this file cites it three times already)
    and is read before touching sessions/turns/streams. Several already-
    fixed defects were still presented as open contract violations, which
    misleads future changes. This is not a full-paragraph snapshot -- it
    anchors on the specific stale claims and the real test names that now
    substantiate each corrected one, so the document can keep evolving
    without this test becoming brittle."""

    @staticmethod
    def _contract_text():
        path = os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
            "docs",
            "SESSION_TURN_CONTRACT.md",
        )
        with open(path, encoding="utf-8") as handle:
            return handle.read()

    def test_stale_open_claims_are_gone(self):
        text = self._contract_text()
        stale_claims = [
            # D-02 used to say non-final orphans are never reconciled at
            # all -- reconcile_orphaned_turns now walks every turn.
            "Non-final or `pending` orphans are NOT reconciled today.",
            "only fixes each session's LAST turn and excludes `pending`; "
            "non-final orphans (8 found live) are never repaired.",
            # The failed-send text-restoration half of H-03 used to be
            # described as untouched -- mergeFailedComposerText fixed it.
            "the text-loss half of H-03 is untouched.",
            # The queued-send dequeue-before-confirmed half of H-03 used to
            # be described as unfixed -- requeueQueuedPromptAtFront fixed it.
            "dequeue happens before send success is confirmed (assessment H-03).",
        ]
        for claim in stale_claims:
            with self.subTest(claim=claim):
                self.assertNotIn(
                    claim,
                    text,
                    f"stale, already-fixed claim still present: {claim!r}",
                )

    def test_fixed_claims_cite_the_real_tests_that_substantiate_them(self):
        text = self._contract_text()

        # Backend: the two real tests behind the non-final orphan-turn fix
        # must actually exist in this module, not just be named in prose.
        backend_checks = {
            "test_reconcile_every_nonterminal_turn": OrphanTurnReconcileTests,
            "test_a_persistent_registry_failure_never_wedges_the_turn_and_is_later_reconciled": (
                WorkerStartPersistenceOrderingTests
            ),
        }
        for method_name, test_class in backend_checks.items():
            with self.subTest(backend_test=method_name):
                self.assertIn(method_name, text)
                self.assertTrue(
                    hasattr(test_class, method_name),
                    f"{method_name} is cited in the contract but does not "
                    f"exist on {test_class.__name__}",
                )

        # Frontend: the Relay/draft/queue fixes must cite real Dart test
        # descriptions that actually exist in their source files.
        app_root = os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app"
        )
        dart_checks = {
            # No apostrophe in the anchor: the Dart source escapes it
            # (`Relay\'s...`) inside its single-quoted string literal, so a
            # plain apostrophe substring would never match the raw source
            # even though it renders identically at runtime.
            "two composers are fully independent (source-shape)": (
                "test/relay_mode_setup_test.dart"
            ),
            "failed send restores original text without losing newer typing": (
                "test/widget_test.dart"
            ),
            "failed queued send returns the original item to the front": (
                "test/widget_test.dart"
            ),
        }
        for description, relative_path in dart_checks.items():
            with self.subTest(dart_test=description):
                self.assertIn(description, text)
                dart_path = os.path.join(app_root, relative_path)
                with open(dart_path, encoding="utf-8") as handle:
                    dart_source = handle.read()
                self.assertIn(
                    description,
                    dart_source,
                    f"{relative_path} no longer contains a test named {description!r}",
                )


if __name__ == "__main__":
    unittest.main()
