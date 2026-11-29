"""The shipped instructions cover how to ANSWER, not only how to work.

Reported with two screenshots side by side: "it's just so lengthy and
convoluted, I want to get straight to the point without sacrificing details."

The standard governed the work -- say what you actually know, fix the cause,
nothing fails in silence -- and said nothing about the writing, so a reply that
followed it perfectly could still bury the answer in four paragraphs.

Neither block could be seen or switched off from the app either, so a reply
that ignored the shape looked like the agent's own habit rather than a setting.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class TheShape(unittest.TestCase):
    def test_it_names_all_five_blocks(self):
        for block in ("Complete:", "Found:", "Next:", "Suggest:", "You:"):
            self.assertIn(block, srv.REPLY_SHAPE_PROMPT, block)

    def test_it_caps_the_explanation_rather_than_asking_for_less(self):
        # The ask was "without sacrificing details" -- the fix is an order and
        # a cap, not less information.
        self.assertIn("three short lines", srv.REPLY_SHAPE_PROMPT)
        self.assertIn("write it to a file", srv.REPLY_SHAPE_PROMPT)

    def test_the_last_line_is_a_decision_not_a_statement(self):
        self.assertIn("Never a statement", srv.REPLY_SHAPE_PROMPT)

    def test_it_forbids_narrating_the_same_work_twice(self):
        self.assertIn("never narrate it again", srv.REPLY_SHAPE_PROMPT)

    def test_it_forbids_announcing_what_is_about_to_be_shown(self):
        # "Here is exactly what you asked for, and whether it is done." A
        # sentence whose only content is that another sentence follows.
        self.assertIn("Never announce what you are about to show",
                      srv.REPLY_SHAPE_PROMPT)

    def test_it_tells_the_agent_it_can_ask_without_stopping(self):
        # The single biggest reason Crews's answers are worse than the same
        # model in a terminal: in headless mode a question ENDS the turn, so
        # the agent guesses and carries on instead of checking. The route to
        # answer a live turn already existed and nothing told the agent it
        # could use it.
        text = srv.REPLY_SHAPE_PROMPT
        self.assertIn("WITHOUT ending your turn", text)
        self.assertIn("do not guess and carry on", text)

    def test_the_hard_rule_is_the_first_thing_said(self):
        # Measured on 24 real replies: 17 used the shape, but with a median of
        # 16 words of preamble before "Complete:" and a worst case of 108. The
        # rule was in the block and was being skimmed, so it now leads.
        head = srv.REPLY_SHAPE_PROMPT.split("\n")[2]
        self.assertIn("first word", head)
        self.assertIn("Complete:", head)

    def test_a_progress_note_is_capped_at_one_line(self):
        # Every message an agent writes mid-turn is now shown, so a paragraph
        # of narration four times over is a wall of text with the answer at
        # the bottom. And a progress note that uses the BLOCKS is four more
        # walls: reported with a turn whose notes each carried their own
        # Complete/Found/Next/You.
        self.assertIn("progress note is ONE LINE", srv.REPLY_SHAPE_PROMPT)
        self.assertIn("never uses the blocks", srv.REPLY_SHAPE_PROMPT)

    def test_it_is_short_enough_to_be_obeyed(self):
        # A rule block longer than the answer it governs gets ignored.
        # The cap rose once, deliberately, to make room for the one thing that
        # changes how an agent behaves rather than how it writes: that it can
        # ask a question mid-turn without ending its turn.
        self.assertLess(len(srv.REPLY_SHAPE_PROMPT.split()), 360)


class BothAreSwitchable(unittest.TestCase):
    def test_both_default_to_on(self):
        self.assertTrue(srv.pqpw_standard_enabled())
        self.assertTrue(srv.reply_shape_enabled())

    def test_they_are_separate_switches(self):
        # Someone who wants ordinary prose should not have to give up the work
        # rules to get it.
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn('config.get("pqpw_standard")', source)
        self.assertIn('config.get("reply_shape")', source)

    def test_the_app_can_see_and_change_them(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        # Sent to the app...
        self.assertIn('"reply_shape": reply_shape_enabled()', source)
        # ...and accepted back from it.
        self.assertIn('for flag in ("pqpw_standard", "reply_shape")', source)

    def test_the_shape_is_injected_wherever_the_standard_is(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertEqual(source.count("if reply_shape_enabled():"), 2)
        # 2026-09-11: PQPW also skips a paired session now (its own reply-
        # format guidance competes with the relay shape) -- still injected
        # at the same two sites reply_shape is, just relay-aware too.
        self.assertEqual(
            source.count("if pqpw_standard_enabled() and not is_relay_paired:"), 2
        )


if __name__ == "__main__":
    unittest.main()


class TheCountsAreCountable(unittest.TestCase):
    """Style words shortened nothing.

    "Plain words", "bold what matters" and "a wall of text is a failure" were
    all in the shipped block, and the replies were still four paragraphs with
    bulleted sub-points under a one-line Complete. Reported twice: "there's too
    much of it telling me how it got to its question instead of just asking
    me", then "in crews I am still getting a wall of text I can't read
    through". A number can be obeyed and checked; an adjective cannot.
    """

    def test_the_whole_reply_has_a_number_on_it(self):
        for text in (srv.REPLY_SHAPE_PROMPT, srv.REPLY_SHAPE_LIMITS_PROMPT):
            self.assertIn("SIX lines and 120 words", text)
            self.assertIn("One line means one line", text)

    def test_a_block_cannot_grow_a_bulleted_list_underneath_it(self):
        for text in (srv.REPLY_SHAPE_PROMPT, srv.REPLY_SHAPE_LIMITS_PROMPT):
            self.assertIn("never a bulleted list", text)

    def test_found_is_for_a_failure_and_never_for_reasoning(self):
        for text in (srv.REPLY_SHAPE_PROMPT, srv.REPLY_SHAPE_LIMITS_PROMPT):
            self.assertIn("Found is for a FAILURE only", text)
            self.assertIn("Do not explain your way to a question", text)

    def test_nothing_is_allowed_outside_the_blocks(self):
        for text in (srv.REPLY_SHAPE_PROMPT, srv.REPLY_SHAPE_LIMITS_PROMPT):
            self.assertIn("Nothing outside the blocks", text)


class TheShapeIsStatedOnce(unittest.TestCase):
    """His own standard: never state the same rule twice.

    `~/agent-docs/Crews.md` opens with its own "How to answer" and the same five
    blocks. Sending the app's copy as well gave the agent one rule in two
    wordings, and it obeyed neither.
    """

    def test_a_manual_that_gives_the_blocks_gets_only_the_counts(self):
        manual = "## How to answer\n\nComplete: one line\nYou: ONE question"
        self.assertIs(
            srv.reply_shape_prompt_for(manual), srv.REPLY_SHAPE_LIMITS_PROMPT
        )

    def test_no_manual_still_gets_the_whole_shape(self):
        self.assertIs(srv.reply_shape_prompt_for(""), srv.REPLY_SHAPE_PROMPT)

    def test_a_manual_about_something_else_gets_the_whole_shape(self):
        self.assertIs(
            srv.reply_shape_prompt_for("Stay inside the project root."),
            srv.REPLY_SHAPE_PROMPT,
        )

    def test_the_counts_are_sent_either_way(self):
        for manual in ("", "Complete: ... You: ..."):
            self.assertIn(
                "SIX lines and 120 words", srv.reply_shape_prompt_for(manual)
            )

    def test_the_shortened_block_really_is_shorter(self):
        self.assertLess(
            len(srv.REPLY_SHAPE_LIMITS_PROMPT.split()),
            len(srv.REPLY_SHAPE_PROMPT.split()),
        )


class NoJargonInAReply(unittest.TestCase):
    """He is deciding what happens next, not reading the code.

    Reported after the same sentence arrived four times over: "it calls
    org.kde.KWin.ScreenShot2, a Plasm... these are the kinds of things I don't
    need crews to tell me, it's jargon."

    "Plain words" was already in the block and had been for a day. An adjective
    could not be obeyed or checked; a prohibition can.
    """

    def test_it_forbids_naming_internals(self):
        for text in (srv.REPLY_SHAPE_PROMPT, srv.REPLY_SHAPE_LIMITS_PROMPT):
            self.assertIn("Never name a thing he did not name", text)
            self.assertIn("Say what it DOES", text)

    def test_it_uses_the_real_example_he_was_shown(self):
        self.assertIn("org.kde.KWin.ScreenShot2", srv.REPLY_SHAPE_PROMPT)

    def test_there_is_a_way_back_when_the_name_matters(self):
        # He asked for it, so it is what he wants to read.
        self.assertIn("Name one only if he named it first", srv.REPLY_SHAPE_PROMPT)


class RelayPairedSessionsGetADifferentShapeEntirely(unittest.TestCase):
    """A Relay-paired session (Architect or Builder) does not talk to him
    directly most turns -- it talks to its partner. The ordinary
    Complete/Found/Next/You shape doesn't fit that; Start N/Complete N does,
    and REPLACES the ordinary shape rather than adding to it, per the user's
    own correction: the protocol is a role instruction, not work content, and
    should cost no extra tokens per turn.
    """

    def test_architect_and_builder_each_name_their_partner(self):
        architect = srv.relay_reply_shape_prompt_for("architect")
        builder = srv.relay_reply_shape_prompt_for("builder")
        self.assertIn("Builder", architect)
        self.assertIn("Architect", builder)
        self.assertNotEqual(architect, builder)

    def test_it_leads_with_start_or_complete_and_a_number(self):
        for role in ("architect", "builder"):
            text = srv.relay_reply_shape_prompt_for(role)
            self.assertIn("Start N", text)
            self.assertIn("Complete N", text)

    def test_it_carries_a_to_other_and_a_to_you_block(self):
        text = srv.relay_reply_shape_prompt_for("architect")
        self.assertIn("To Builder:", text)
        self.assertIn("To you:", text)

    def test_a_session_with_relay_role_gets_the_relay_shape(self):
        for role in ("architect", "builder"):
            session = {"relay_role": role}
            got = srv.reply_shape_prompt_for("", session=session)
            self.assertEqual(got, srv.relay_reply_shape_prompt_for(role))

    def test_the_relay_shape_wins_even_when_the_manual_gives_the_blocks(self):
        # An unpaired session with a manual that already states the ordinary
        # blocks gets REPLY_SHAPE_LIMITS_PROMPT (see TheShapeIsStatedOnce).
        # Pairing is a different protocol, not a variant of that one, so it
        # must win regardless of what the manual says.
        manual = "## How to answer\n\nComplete: one line\nYou: ONE question"
        session = {"relay_role": "architect"}
        got = srv.reply_shape_prompt_for(manual, session=session)
        self.assertEqual(got, srv.relay_reply_shape_prompt_for("architect"))

    def test_no_session_or_an_unpaired_session_is_unaffected(self):
        self.assertIs(srv.reply_shape_prompt_for(""), srv.REPLY_SHAPE_PROMPT)
        self.assertIs(
            srv.reply_shape_prompt_for("", session={}), srv.REPLY_SHAPE_PROMPT
        )
        self.assertIs(
            srv.reply_shape_prompt_for("", session={"relay_role": ""}),
            srv.REPLY_SHAPE_PROMPT,
        )

    def test_the_builder_is_told_to_wait_for_the_architects_first_message(self):
        # Reported: "clearly the architect needs to be talked to first...
        # if I have a hand off for both, [they] can both be informed at the
        # same time, with a protocol that tells the builder to wait for the
        # architects message." Nothing stops the user from typing straight
        # into the Builder's box first, so the wait has to be a rule the
        # Builder itself follows, not something the UI enforces.
        text = srv.relay_reply_shape_prompt_for("builder")
        self.assertIn("You go second.", text)
        self.assertIn("Don't guess at a task", text)

    def test_the_architect_is_not_told_to_wait_for_anything(self):
        # The Architect can act straight off the user's first message; only
        # the Builder needs to hold for a handed-down Start N.
        text = srv.relay_reply_shape_prompt_for("architect")
        self.assertNotIn("You go second.", text)

    def test_both_roles_are_told_to_log_a_completed_item_to_the_shared_state(
        self,
    ):
        # Asked 2026-09-10: "is there anything else paramount to... actual
        # accuracy when it comes to getting the work done?" Without this,
        # a Complete only ever lands in this pair's own two chat
        # histories -- invisible to a later handoff or a third agent.
        for role in ("architect", "builder"):
            text = srv.relay_reply_shape_prompt_for(role)
            self.assertIn("AGENT_STATE.md", text)
            self.assertIn(
                "When you `Complete` an item, also append one short line",
                text,
            )

    def test_both_roles_are_told_a_forwarded_pointer_names_a_file_to_read(
        self,
    ):
        # 2026-09-11 handoff: forwarded replies now carry a short pointer
        # line instead of the full paragraph -- the RECEIVING role needs to
        # know that means "go read the file", not "that's the whole
        # message."
        for role in ("architect", "builder"):
            text = srv.relay_reply_shape_prompt_for(role)
            self.assertIn("RELAY_LOG/", text)
            self.assertIn("Read it before you start the round.", text)

    def test_both_roles_are_told_to_break_the_block_into_paragraphs(self):
        # 2026-09-11, comparing a dense unbroken paragraph against a
        # terminal example with blue section headers and real paragraph
        # breaks: "this is a wall of text, not easy to read. not
        # categorized by subjects." A paragraph break is also what the
        # RELAY_LOG headline split looks for -- no break, no split.
        for role in ("architect", "builder"):
            text = srv.relay_reply_shape_prompt_for(role)
            self.assertIn("short paragraphs, one topic each", text)
            self.assertIn("never one unbroken paragraph", text)
            self.assertIn("short bold label", text)

    def test_both_roles_are_told_to_open_with_a_header_even_when_work_is_still_running(
        self,
    ):
        # 2026-09-12: a turn ended with real work still running in the
        # background and no Start/Complete header at all -- honest, but it
        # left the partner with nothing to respond to and the pair stalled.
        # "The whole point is that they need to be continuously talking
        # to each other."
        for role in ("architect", "builder"):
            text = srv.relay_reply_shape_prompt_for(role)
            self.assertIn("still running in the background", text)
            self.assertIn("SAME number as a status update", text)

    def test_only_architect_and_builder_are_recognized_roles(self):
        # A stray or corrupted relay_role must not silently swallow the
        # ordinary shape for a session that isn't really paired.
        self.assertIs(
            srv.reply_shape_prompt_for("", session={"relay_role": "referee"}),
            srv.REPLY_SHAPE_PROMPT,
        )
