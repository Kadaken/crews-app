"""A turn's cost is the turn's own spend.

The Claude CLI reports `total_cost_usd` for the whole RESIDENT PROCESS, not
for the turn that asked for it. Measured 2026-09-03 across three prompts down
one process: 0.0308, 0.0341, 0.0372 — real spend of 3.1c, 0.3c, 0.3c reported
as three rising totals.

Crews read each as that turn's bill and added them up. One real chat showed
$2,886 against $599 actually spent, 4.8x high, and the same wrong number drove
the per-turn spend ceiling.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


def session(costs, agent="claude"):
    return {
        "id": "s",
        "agent": agent,
        "turns": [{"usage": {"cost_usd": c}} for c in costs],
    }


def costs_of(value):
    return [turn["usage"]["cost_usd"] for turn in value["turns"]]


class CostIsPerTurn(unittest.TestCase):
    def test_the_measured_series_becomes_real_per_turn_spend(self):
        value = session([0.0308, 0.0341, 0.0372])
        self.assertTrue(srv.repair_cumulative_turn_costs(value))
        got = [round(c, 4) for c in costs_of(value)]
        self.assertEqual(got, [0.0308, 0.0033, 0.0031])

    def test_a_relaunched_process_starts_the_count_again(self):
        # The fingerprint from the live session: rising, then a smaller value.
        value = session([10.24, 22.10, 33.83, 9.58, 13.89])
        srv.repair_cumulative_turn_costs(value)
        got = [round(c, 2) for c in costs_of(value)]
        self.assertEqual(got, [10.24, 11.86, 11.73, 9.58, 4.31])

    def test_the_session_total_falls_to_what_was_actually_spent(self):
        value = session([10.24, 22.10, 33.83, 9.58, 13.89])
        srv.repair_cumulative_turn_costs(value)
        # Each run's last value is what that process really cost.
        self.assertAlmostEqual(sum(costs_of(value)), 33.83 + 13.89, places=6)

    def test_what_the_client_reported_is_kept_not_thrown_away(self):
        value = session([1.0, 3.0])
        srv.repair_cumulative_turn_costs(value)
        self.assertEqual(value["turns"][1]["usage"]["cost_usd_reported"], 3.0)
        self.assertEqual(value["turns"][1]["usage"]["cost_usd"], 2.0)

    def test_it_runs_once_and_never_touches_the_numbers_again(self):
        value = session([1.0, 3.0, 6.0])
        srv.repair_cumulative_turn_costs(value)
        self.assertTrue(value["cost_usd_per_turn"])
        first = costs_of(value)
        self.assertFalse(srv.repair_cumulative_turn_costs(value))
        self.assertEqual(costs_of(value), first)

    def test_a_codex_session_is_stamped_and_left_alone(self):
        # Codex bills against a plan; its stored costs were already per turn.
        value = session([1.0, 3.0], agent="codex")
        srv.repair_cumulative_turn_costs(value)
        self.assertEqual(costs_of(value), [1.0, 3.0])
        self.assertTrue(value["cost_usd_per_turn"])

    def test_the_live_path_subtracts_what_the_process_already_spent(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn("cost_baseline = stream_session.cost_seen", source)
        self.assertIn(
            'claude_usage["cost_usd"] = max(0.0, running - cost_baseline)', source
        )
        # The raw running figure must never be stored as the turn's own.
        self.assertNotIn('claude_usage["cost_usd"] = reported_cost', source)


class ToolTokensSurviveTheTurn(unittest.TestCase):
    def test_the_final_usage_event_does_not_drop_them(self):
        # tool_tokens only ever arrives on the LIVE snapshots; the result usage
        # has none, and a plain overwrite lost them at the end of every turn.
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn('for sticky in ("tool_tokens", "worker_tokens"):', source)
        self.assertIn('value = previous_usage.get(sticky)', source)

    def test_a_reloaded_turn_carries_its_tool_tokens(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn(
            '"tool_tokens": safe_int(usage.get("tool_tokens") or 0),', source
        )


if __name__ == "__main__":
    unittest.main()
