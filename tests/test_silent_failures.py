"""Failures that used to be invisible now say something.

Rule 6: no failure is swallowed. These three were picked out of 110 silent
handlers because silence costs something permanent rather than nothing:

- two caches that, if they never write, make the app slower for good with no
  symptom but "it feels slow" -- the shape that produced a 52-second projects
  panel earlier the same night;
- a project root that cannot be resolved, which leaves the owner with a chat
  belonging to no project and no reason given.

The other 107 were left alone deliberately: best-effort cleanup and optional
reads where silence is the correct behaviour and is documented in place.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)


def source():
    with open(os.path.join(ROOT, "crews_server.py"), encoding="utf-8") as handle:
        return handle.read()


class CacheWritesAreNotSilent(unittest.TestCase):
    def test_the_session_list_cache_reports_a_failed_write(self):
        text = source()
        self.assertIn("session_list_cache_write_failed", text)
        self.assertNotIn(
            "save_json(SESSION_LIST_CACHE_FILE, raw)\n    except OSError:\n        pass",
            text,
        )

    def test_the_trim_cache_reports_a_failed_write(self):
        text = source()
        self.assertIn("session_trim_cache_write_failed", text)
        self.assertNotIn(
            "save_json(SESSION_TRIM_CACHE_FILE, snapshot)\n    except OSError:\n        pass",
            text,
        )

    def test_an_unresolvable_project_root_names_the_session(self):
        text = source()
        self.assertIn("project_root_unresolved", text)

    def test_each_report_carries_the_error_itself(self):
        # A report that says "something failed" and not what is only marginally
        # better than silence.
        text = source()
        for event in (
            "session_list_cache_write_failed",
            "session_trim_cache_write_failed",
            "project_root_unresolved",
        ):
            start = text.index(event)
            self.assertIn("error=clean_text(error)", text[start:start + 220], event)


if __name__ == "__main__":
    unittest.main()
