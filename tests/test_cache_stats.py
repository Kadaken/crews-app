"""BUILD 68: read-only prompt-cache hit rate measured from saved sessions.

Disposable fixture folders only. Claude's stored input_tokens is the uncached
remainder (denominator = input + creation + read); Codex's is total input with
cache read a subset (denominator = input).
"""
import json
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402

SECRET = "SECRET-PROMPT-BODY-9271"


def usage(i, cr, cc=0):
    return {
        "input_tokens": i,
        "output_tokens": 5,
        "total_tokens": i + cr + cc + 5,
        "cache_creation_input_tokens": cc,
        "cache_read_input_tokens": cr,
    }


def turn(u, at="2026-09-01T10:00:00-04:00"):
    t = {
        "id": "t",
        "created_at": at,
        "completed_at": at,
        "status": "completed",
        "prompt": SECRET,
        "items": [{"type": "agentMessage", "text": SECRET}],
    }
    if u is not None:
        t["usage"] = u
    return t


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        srv.CACHE_STATS_FILE_CACHE.clear()

    def write(self, name, agent, turns):
        with open(os.path.join(self.tmp.name, name + ".json"), "w") as handle:
            json.dump({"id": name, "agent": agent, "turns": turns}, handle)

    def stats(self):
        return srv.prompt_cache_stats(self.tmp.name)["agents"]


class Aggregation(Base):
    def test_claude_denominator_is_additive_across_sessions(self):
        self.write("a", "claude", [turn(usage(10, 900, 90)), turn(usage(0, 100, 0), "2026-09-02T10:00:00-04:00")])
        self.write("b", "claude", [turn(usage(20, 500, 480), "2026-08-30T10:00:00-04:00")])
        c = self.stats()["claude"]
        self.assertEqual(c["input_tokens"], 30)
        self.assertEqual(c["cache_creation_tokens"], 570)
        self.assertEqual(c["cache_read_tokens"], 1500)
        self.assertEqual(c["eligible_input_tokens"], 30 + 570 + 1500)
        self.assertAlmostEqual(c["hit_rate"], 1500 / 2100)
        self.assertEqual(c["measured_turns"], 3)
        self.assertEqual(c["earliest"], "2026-08-30T10:00:00-04:00")
        self.assertEqual(c["latest"], "2026-09-02T10:00:00-04:00")
        self.assertIn("cache_creation", c["formula"])

    def test_codex_cache_read_is_a_subset_not_added_again(self):
        self.write("a", "codex", [turn(usage(1000, 600)), turn(usage(1000, 200))])
        self.write("b", "codex", [turn(usage(2000, 1000))])
        c = self.stats()["codex"]
        self.assertEqual(c["eligible_input_tokens"], 4000)
        self.assertEqual(c["cache_read_tokens"], 1800)
        self.assertAlmostEqual(c["hit_rate"], 1800 / 4000)
        self.assertNotEqual(c["eligible_input_tokens"], 4000 + 1800)
        self.assertEqual(c["measured_turns"], 3)

    def test_mixed_agents_never_bleed(self):
        self.write("a", "claude", [turn(usage(10, 990))])
        self.write("b", "codex", [turn(usage(1000, 100))])
        self.write("c", "ollama", [turn(usage(500, 0))])
        s = self.stats()
        self.assertAlmostEqual(s["claude"]["hit_rate"], 0.99)
        self.assertAlmostEqual(s["codex"]["hit_rate"], 0.1)
        self.assertEqual(s["claude"]["measured_turns"], 1)
        self.assertEqual(s["codex"]["measured_turns"], 1)
        self.assertEqual(s["ollama"]["status"], "No measured data")


class Honesty(Base):
    def assert_none(self, agent):
        entry = self.stats()[agent]
        self.assertEqual(entry["status"], "No measured data")
        self.assertIsNone(entry["hit_rate"])
        self.assertEqual(entry["measured_turns"], 0)

    def test_missing_fields_empty_and_malformed_are_no_data(self):
        self.write("a", "claude", [turn(None), turn({}), turn({"input_tokens": 5}), turn("bad"), turn(usage(0, 0, 0))])
        self.write("b", "codex", [turn({"input_tokens": "x", "cache_read_input_tokens": 3}), turn(usage(0, 0))])
        self.write("c", "claude", [])
        self.assert_none("claude")
        self.assert_none("codex")

    def test_negative_bool_and_impossible_codex_values_are_excluded(self):
        self.write("a", "codex", [turn(usage(100, 500)), turn(usage(-1, 0)), turn({"input_tokens": True, "cache_read_input_tokens": 0})])
        self.assert_none("codex")

    def test_empty_folder_reports_no_data_for_known_agents(self):
        self.assert_none("claude")
        self.assert_none("codex")

    def test_sample_count_and_range_use_only_measured_turns(self):
        self.write(
            "a",
            "claude",
            [
                turn(usage(0, 0, 0), "2020-01-01T00:00:00-04:00"),
                turn(None, "2019-01-01T00:00:00-04:00"),
                turn(usage(10, 90, 0), "2026-09-05T10:00:00-04:00"),
            ],
        )
        c = self.stats()["claude"]
        self.assertEqual(c["measured_turns"], 1)
        self.assertEqual(c["earliest"], "2026-09-05T10:00:00-04:00")
        self.assertEqual(c["latest"], "2026-09-05T10:00:00-04:00")


class Privacy(Base):
    def test_response_has_only_numbers_and_metadata(self):
        self.write("a", "claude", [turn(usage(10, 90))])
        self.write("b", "codex", [turn(usage(100, 50))])
        payload = json.dumps(srv.prompt_cache_stats(self.tmp.name))
        self.assertNotIn(SECRET, payload)
        self.assertNotIn("agentMessage", payload)
        self.assertNotIn(self.tmp.name, payload)


class Fingerprint(Base):
    def test_unchanged_records_are_not_reparsed_and_changes_are(self):
        self.write("a", "claude", [turn(usage(10, 90))])
        self.write("b", "codex", [turn(usage(100, 50))])
        srv.PARSE_COUNTER["files"] = 0
        first = srv.prompt_cache_stats(self.tmp.name)
        self.assertEqual(srv.PARSE_COUNTER["files"], 2)
        again = srv.prompt_cache_stats(self.tmp.name)
        self.assertEqual(srv.PARSE_COUNTER["files"], 2)
        self.assertEqual(first, again)
        self.write("a", "claude", [turn(usage(10, 90)), turn(usage(10, 90))])
        changed = srv.prompt_cache_stats(self.tmp.name)
        self.assertEqual(srv.PARSE_COUNTER["files"], 3)
        self.assertEqual(changed["agents"]["claude"]["measured_turns"], 2)

    def test_removed_records_leave_the_totals(self):
        self.write("a", "claude", [turn(usage(10, 90))])
        self.assertEqual(self.stats()["claude"]["measured_turns"], 1)
        os.remove(os.path.join(self.tmp.name, "a.json"))
        self.assertEqual(self.stats()["claude"]["status"], "No measured data")


class Endpoint(Base):
    class _Handler:
        def __init__(self, path):
            self.path = path
            self.headers = {}
            self.responses = []

        def _deny_foreign_origin(self):
            return False

        def _deny_unauthorized(self, parsed):
            return False

        def _json(self, status, payload):
            self.responses.append((status, payload))

    def _get(self, path="/cache-stats"):
        handler = self._Handler(path)
        srv.Handler.do_GET(handler)
        return handler

    def test_get_cache_stats_returns_the_aggregate_once_and_writes_nothing(self):
        self.write("a", "claude", [turn(usage(1, 2, 3))])
        before = {n: open(os.path.join(self.tmp.name, n), "rb").read() for n in os.listdir(self.tmp.name)}
        sentinel = {"agents": {"codex": {"status": "measured", "hit_rate": 0.5}}, "marker": "route-oracle"}
        calls = []
        real = srv.prompt_cache_stats
        srv.prompt_cache_stats = lambda *a, **k: calls.append(1) or sentinel
        self.addCleanup(setattr, srv, "prompt_cache_stats", real)
        handler = self._get()
        self.assertEqual(handler.responses, [(200, sentinel)])
        self.assertEqual(len(calls), 1)
        after = {n: open(os.path.join(self.tmp.name, n), "rb").read() for n in os.listdir(self.tmp.name)}
        self.assertEqual(before, after)


if __name__ == "__main__":
    unittest.main()
