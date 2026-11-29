"""BUILD 28 — shipped public copy must match supported clients and data flow.

Section B (read-only audit at 56d9b21) found the current public documents
still described the pre-Antigravity, pre-Gemini-retirement beta: generic
personal-account Gemini, no mention of Antigravity's unobserved status,
an "open source" claim the license contradicts, unqualified live-counter
wording, and a stale version number. This module scans only the five
CURRENT public documents this build corrects -- never CHANGELOG.md,
developer notes, planning documents, archived reports, or the live
website, which have different ownership and would make this oracle a
false self-match.
"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DOCS = {
    "README.md": os.path.join(ROOT, "README.md"),
    "BETA-ANNOUNCEMENT.md": os.path.join(ROOT, "BETA-ANNOUNCEMENT.md"),
    "docs/FEATURES.md": os.path.join(ROOT, "docs", "FEATURES.md"),
    "docs/GUIDE.md": os.path.join(ROOT, "docs", "GUIDE.md"),
    "docs/SMOKE_TEST.md": os.path.join(ROOT, "docs", "SMOKE_TEST.md"),
}

GEMINI_QUALIFIER = "Gemini CLI — API key / Enterprise"
ANTIGRAVITY_HONESTY = "authenticated antigravity use has not yet been observed in this beta"
FORBIDDEN_UNBOUNDED_PHRASES = (
    "any terminal ai tool",
    "anything else works the same way",
)

# The four sentences the corrected live kadaken.com page now carries
# verbatim. Shipped copy must use these exact words wherever it makes the
# corresponding claim -- not a paraphrase, not the earlier BUILD 28
# wording, which is now retired.
COMPATIBILITY_SENTENCE = (
    "Compatible with command-line AI assistants. Pick yours at setup and "
    "sign in with your own account."
)
DATA_BOUNDARY_SENTENCE = (
    "Your projects and settings stay on your computer. What you type in a "
    "chat is sent to the assistant you picked."
)
LIGHT_IDLE_SENTENCE = "Light. Under 3% of one core sitting idle."
CONDITIONAL_COUNTS_SENTENCE = (
    "Shows tokens, cost and tool calls for each turn, when the assistant "
    "reports them."
)

# Retired Crews-specific wording the corrected live site no longer carries.
# These are exact retired PHRASES, not a ban on a generic word -- the site
# itself still uses "Gemini" once in an unrelated biography sentence, and
# this module must never turn into a site-wide ban on that word.
RETIRED_PHRASES = (
    "nothing leaves your computer",
    "14 mb",
    "when the selected client reports them",
    "chats and anything you paste are stored on your computer and sent to "
    "whichever cli you choose",
)

# Documents that currently make each kind of claim, and therefore must
# carry the corresponding canonical sentence. A document not listed here
# does not make that claim and must not have one inserted merely to
# satisfy this oracle.
COMPATIBILITY_DOCS = ("README.md", "docs/GUIDE.md", "docs/FEATURES.md")
DATA_BOUNDARY_DOCS = ("README.md", "BETA-ANNOUNCEMENT.md", "docs/FEATURES.md", "docs/GUIDE.md")
CONDITIONAL_COUNTS_DOCS = ("README.md", "BETA-ANNOUNCEMENT.md", "docs/FEATURES.md", "docs/GUIDE.md")


def _read(name):
    with open(DOCS[name], encoding="utf-8") as handle:
        return handle.read()


class TestPublicClientCopyBase(unittest.TestCase):
    def setUp(self):
        for name, path in DOCS.items():
            self.assertTrue(
                os.path.isfile(path), f"expected current public document missing: {name}"
            )


class BetaAnnouncementIsNotClaimedOpenSourceOrStale(TestPublicClientCopyBase):
    def test_no_open_source_claim(self):
        text = _read("BETA-ANNOUNCEMENT.md")
        self.assertNotIn("open source", text.lower())

    def test_states_the_current_beta_version(self):
        text = _read("BETA-ANNOUNCEMENT.md")
        self.assertIn("v4.20.1-beta", text)
        self.assertNotIn("v4.7.0", text)


class GeminiIsNeverPresentedAsGenericPersonalAccount(TestPublicClientCopyBase):
    def test_every_gemini_mention_carries_the_exact_qualifier(self):
        for name in DOCS:
            text = _read(name)
            if "Gemini" not in text:
                continue
            unqualified = text.replace(GEMINI_QUALIFIER, "")
            self.assertNotIn(
                "Gemini",
                unqualified,
                f"{name} mentions Gemini without the exact "
                f"'{GEMINI_QUALIFIER}' qualifier",
            )


class AntigravityIsPresentAndHonestlyUnproven(TestPublicClientCopyBase):
    # SMOKE_TEST.md is an older checklist this build only touches for its
    # client-list/switching lines -- it makes no capability claim, so it
    # is not required to carry the honesty sentence.
    CAPABILITY_DOCS = ("README.md", "BETA-ANNOUNCEMENT.md", "docs/FEATURES.md", "docs/GUIDE.md")

    def test_antigravity_is_mentioned_in_every_current_capability_document(self):
        for name in self.CAPABILITY_DOCS:
            text = _read(name)
            self.assertIn("Antigravity", text, f"{name} omits Antigravity entirely")

    def test_antigravity_is_never_presented_as_provider_proven(self):
        for name in self.CAPABILITY_DOCS:
            text = _read(name).lower()
            self.assertIn(
                ANTIGRAVITY_HONESTY,
                text,
                f"{name} mentions Antigravity without the honest "
                "not-yet-observed qualifier",
            )

    def test_smoke_test_lists_antigravity_in_the_client_tabs_and_switch_checks(self):
        text = _read("docs/SMOKE_TEST.md")
        self.assertIn("Antigravity", text)


class ShippedCopyUsesTheFourCanonicalLiveSiteSentences(TestPublicClientCopyBase):
    def test_compatibility_sentence_is_exact_wherever_claimed(self):
        for name in COMPATIBILITY_DOCS:
            text = _read(name)
            self.assertIn(
                COMPATIBILITY_SENTENCE,
                text,
                f"{name} makes a compatibility/setup claim without the exact "
                "canonical sentence",
            )

    def test_data_boundary_sentence_is_exact_wherever_claimed(self):
        for name in DATA_BOUNDARY_DOCS:
            text = _read(name)
            self.assertIn(
                DATA_BOUNDARY_SENTENCE,
                text,
                f"{name} makes a privacy/data-flow claim without the exact "
                "canonical sentence",
            )

    def test_conditional_counts_sentence_is_exact_wherever_claimed(self):
        for name in CONDITIONAL_COUNTS_DOCS:
            text = _read(name)
            self.assertIn(
                CONDITIONAL_COUNTS_SENTENCE,
                text,
                f"{name} makes the tokens/cost/tool-calls claim without the "
                "exact canonical sentence",
            )

    def test_no_retired_phrase_remains_in_any_current_document(self):
        for name in DOCS:
            text = _read(name).lower()
            for phrase in RETIRED_PHRASES:
                self.assertNotIn(
                    phrase, text, f"{name} still carries the retired phrase '{phrase}'"
                )

    def test_no_14mb_claim_in_any_current_document(self):
        for name in DOCS:
            self.assertNotIn("14 MB", _read(name))

    def test_light_idle_sentence_is_exact_if_present_at_all(self):
        # No current document makes an idle/resource claim -- this only
        # guards against a future paraphrase creeping in without the exact
        # canonical wording; it does not require inserting the sentence
        # anywhere it doesn't already belong.
        for name in DOCS:
            text = _read(name)
            if "idle" in text.lower() or "one core" in text.lower():
                self.assertIn(LIGHT_IDLE_SENTENCE, text)

    def test_no_telemetry_claim_is_not_weakened(self):
        text = _read("BETA-ANNOUNCEMENT.md")
        self.assertIn("no Crews account or built-in telemetry", text)


class CustomClientsAreNeverAnUnboundedPromise(TestPublicClientCopyBase):
    def test_no_forbidden_unbounded_phrase_in_any_current_document(self):
        for name in DOCS:
            text = _read(name).lower()
            for phrase in FORBIDDEN_UNBOUNDED_PHRASES:
                self.assertNotIn(phrase, text, f"{name} contains an unbounded client claim")


if __name__ == "__main__":
    unittest.main()
