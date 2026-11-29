"""2026-09-11, comparing a paired relay reply against a plain-terminal one
working from a single locked-in instruction: "we need to make sure that in
relay mode no other instructions are coupled with it. The user's preferred
response style... should not be implemented here on top of the relay
response style."

relay_reply_shape_prompt_for already REPLACES the ordinary Complete/Found/
Next/You shape for a paired session (its own docstring says so) -- but
PQPW_STANDARD_PROMPT ("say what you actually know -- BUILT/TESTED/VERIFIED/
PROVEN, name what you didn't establish") and response_style_prompt() (the
user's configured preset, e.g. "Plain & Direct", plus any custom rules) were
both still being appended unconditionally, regardless of relay pairing --
three separate injection sites, all missing the gate. A paired Codex/Claude
reply was visibly blending PQPW's "TESTED:/Not established:" vocabulary
into its Start N/Complete N block as a result.

Tested at the source level, the same way test_relay_handoff_token_efficiency
tests _deploy_handoff_to_existing_locked -- these code paths run inside
do_POST / a live CLI spawn, not a small pure function.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)


class StreamClaudeSkipsCompetingStyleInstructionsWhenPaired(unittest.TestCase):
    """The --append-system-prompt path (stream_claude)."""

    def setUp(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            self.source = fh.read()
        start = self.source.index("def stream_claude(session")
        end = self.source.index("\ndef ", start + 1)
        self.body = self.source[start:end]

    def test_is_relay_paired_is_computed_before_the_pqpw_check(self):
        pair_index = self.body.index("is_relay_paired = clean_text")
        pqpw_index = self.body.index("append_blocks.append(PQPW_STANDARD_PROMPT)")
        self.assertLess(
            pair_index,
            pqpw_index,
            "is_relay_paired must exist before it can gate the PQPW append",
        )

    def test_pqpw_is_skipped_for_a_paired_session(self):
        self.assertIn(
            "if pqpw_standard_enabled() and not is_relay_paired:",
            self.body,
        )

    def test_the_fallback_response_style_call_is_also_skipped_when_paired(self):
        # Reached when claude_reads_its_own_rules() is False -- a separate
        # leak of the user's response-style preset into a paired session.
        self.assertIn(
            "if not claude_reads_its_own_rules() and not is_relay_paired:",
            self.body,
        )


class NonClaudeContextPartsSkipsCompetingStyleInstructionsWhenPaired(
    unittest.TestCase
):
    """The prompt-in-message path used for Codex/Gemini, inside do_POST."""

    def setUp(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            self.source = fh.read()
        start = self.source.index("relay_role_early = clean_text")
        # A generous window past the PQPW/manual/reply-shape block that
        # follows immediately after in the same do_POST branch.
        self.body = self.source[start : start + 1700]

    def test_relay_role_early_is_computed_before_the_style_prompt_call(self):
        pair_index = self.body.index("relay_role_early = clean_text")
        call_index = self.body.index(
            'if agent_key in {"codex", "gemini"} and not relay_role_early:'
        )
        self.assertLess(pair_index, call_index)

    def test_response_style_prompt_is_skipped_for_a_paired_session(self):
        self.assertIn(
            'if agent_key in {"codex", "gemini"} and not relay_role_early:',
            self.body,
        )
        call_start = self.body.index(
            'if agent_key in {"codex", "gemini"} and not relay_role_early:'
        )
        call_body = self.body[call_start : call_start + 150]
        self.assertIn("response_style_prompt()", call_body)

    def test_pqpw_is_skipped_for_a_paired_session_reusing_the_same_flag(self):
        self.assertIn("is_relay_paired = relay_role_early", self.body)
        self.assertIn(
            "if pqpw_standard_enabled() and not is_relay_paired:",
            self.body,
        )


if __name__ == "__main__":
    unittest.main()
