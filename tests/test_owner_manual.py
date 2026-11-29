"""An owner who has written their own rules gets THEIR rules, not a summary.

Reported with a screenshot of the terminal's own output: "these are the
instructions YOU'RE FOLLOWING here in the terminal that AREN'T BEING FOLLOWED
in Crews."

Crews shipped a 552-word paraphrase of rules already written down in 2,168
words. Two copies of one standard, and the app enforced the lesser one -- rule
18 broken by the thing meant to enforce it.
"""
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import crews_server as srv  # noqa: E402


class TheManualIsUsed(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def _write(self, name, text):
        path = os.path.join(self.dir, name)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        return path

    def test_no_manual_means_no_extra_text(self):
        # Somebody who has not written one gets the built-in default alone.
        self.assertEqual(srv.owner_manual_text([os.path.join(self.dir, "nope.md")]), "")

    def test_a_manual_is_included_whole(self):
        path = self._write("RULES.md", "Answer in four lines. Never guess.")
        out = srv.owner_manual_text([path])
        self.assertIn("Answer in four lines.", out)
        self.assertIn("Never guess.", out)

    def test_several_files_are_all_included(self):
        a = self._write("CLAUDE.md", "How to talk: bluntly.")
        b = self._write("RULES.md", "How to work: measure it.")
        out = srv.owner_manual_text([a, b])
        self.assertIn("bluntly", out)
        self.assertIn("measure it", out)

    def test_it_says_the_owner_wins_any_disagreement(self):
        # Without this the model has two standards and no way to rank them.
        path = self._write("RULES.md", "Something.")
        self.assertIn("THEIRS WINS", srv.owner_manual_text([path]))

    def test_an_empty_file_is_not_treated_as_instructions(self):
        path = self._write("RULES.md", "   \n\n  ")
        self.assertEqual(srv.owner_manual_text([path]), "")

    def test_an_unreadably_long_manual_is_refused_not_truncated(self):
        # Cutting it would drop the end, which is where the specifics live.
        path = self._write("RULES.md", "word " * 5000)
        self.assertEqual(srv.owner_manual_text([path]), "")

    def test_it_is_read_fresh_so_an_edit_takes_effect_next_turn(self):
        path = self._write("RULES.md", "First version.")
        self.assertIn("First version.", srv.owner_manual_text([path]))
        self._write("RULES.md", "Second version.")
        self.assertIn("Second version.", srv.owner_manual_text([path]))


class ItReachesEveryAgent(unittest.TestCase):
    def _source(self):
        with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as fh:
            return fh.read()

    def test_both_injection_points_send_it(self):
        # One path is Claude, the other every other client. Missing either
        # means the rules apply to some agents and not others. Both now pass
        # relay_paired= so a Relay-paired session strips Crews.md's own "How
        # to answer" section (see RelayPairedSessionsGetTheRelayShape).
        self.assertEqual(
            self._source().count("owner_manual_text(relay_paired=is_relay_paired)"), 2
        )

    def test_it_is_sent_after_the_built_in_standard(self):
        # It is READ first now -- the shape block asks whether the manual
        # already gives the blocks, so it can send only the counts -- but it is
        # still APPENDED last, which is what makes it the final word.
        source = self._source()
        self.assertLess(
            source.index(
                "append_blocks.append(reply_shape_prompt_for(manual, session=session))"
            ),
            source.index("append_blocks.append(manual)"),
        )


class CrewsHasItsOwnRules(unittest.TestCase):
    """Crews.md replaces the shared files rather than adding to them.

    Asked, after being shown 2,168 words of shared manual: "is all 2168
    needed?" Then: "make sure Crews has its OWN set of rules, even if we copy
    the rules." Sending all three made it 3,053 words -- longer than the thing
    he had just questioned. One file, one standard, nothing to reconcile.
    """

    def test_the_crews_file_is_read_first(self):
        self.assertEqual(srv.OWNER_MANUAL_PATHS[0], srv.CREWS_MANUAL_PATH)

    def test_the_terminal_file_is_never_sent(self):
        # It exists so the shared files need not carry terminal-only material,
        # and sending it here would be exactly the noise it was split out to
        # remove.
        self.assertNotIn(srv.TERMINAL_MANUAL_PATH, srv.OWNER_MANUAL_PATHS)

    def test_it_replaces_the_shared_files_rather_than_adding_to_them(self):
        source = open(
            os.path.join(ROOT, "crews_server.py"), encoding="utf-8"
        ).read()
        self.assertIn("search = [CREWS_MANUAL_PATH]", source)

    def test_the_shipped_rules_stand_alone(self):
        # Every rule the app depends on must be IN that one file, or dropping
        # the others silently drops the rule.
        text = srv.owner_manual_text()
        if not text:
            self.skipTest("no Crews manual on this machine")
        for essential in (
            "Complete:",
            "PROVEN",
            "Fix the cause",
            "Nothing fails in silence",
            "One thing at a time",
        ):
            self.assertIn(essential, text, essential)

    def test_it_is_shorter_than_the_shared_manual_it_replaces(self):
        text = srv.owner_manual_text()
        if not text:
            self.skipTest("no Crews manual on this machine")
        self.assertLess(len(text.split()), 2000)


class RelayPairedSessionsGetTheRelayShape(unittest.TestCase):
    """Crews.md says "this file wins" on disagreement -- sent unmodified to a
    Relay-paired session, its own "How to answer" section would silently
    out-rank the Start N/Complete N shape appended after it. relay_paired=True
    strips only that one section; the rest of the manual, and every other
    file, is untouched.
    """

    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def _write(self, name, text):
        path = os.path.join(self.dir, name)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        return path

    def test_default_is_unchanged_by_the_new_parameter(self):
        text = srv.owner_manual_text()
        text_default_false = srv.owner_manual_text(relay_paired=False)
        self.assertEqual(text, text_default_false)

    def test_relay_paired_strips_how_to_answer_from_the_crews_file(self):
        text = srv.owner_manual_text()
        if not text:
            self.skipTest("no Crews manual on this machine")
        paired = srv.owner_manual_text(relay_paired=True)
        self.assertNotIn("How to answer", paired)
        # Everything else in the file survives.
        for essential in ("Fix the cause", "One thing at a time"):
            self.assertIn(essential, paired, essential)

    def test_relay_paired_leaves_non_crews_files_alone(self):
        # Only Crews.md carries a "How to answer" section that could conflict
        # with the relay shape; a plain file's own heading of that name is
        # not the thing being guarded against here, so passing custom
        # `paths` (the non-Crews-file code path) ignores relay_paired.
        path = self._write("RULES.md", "## How to answer\n\nAlways use bullets.")
        out = srv.owner_manual_text([path], relay_paired=True)
        self.assertIn("Always use bullets.", out)


if __name__ == "__main__":
    unittest.main()
