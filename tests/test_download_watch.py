"""Being told when someone downloads, and how many times.

Asked for: "some kind of system in place that alerts me when someone has
downloaded from the website, and a counter to how many downloads, not just for
Crews but for anything."
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


def counts(total, people=0, **files):
    return {"ok": True, "total": total, "people": people, "files": files}


class DescribeNewDownloads(unittest.TestCase):
    def test_the_first_look_says_nothing(self):
        # Otherwise switching this on announces every download ever made as if
        # it had just happened.
        self.assertEqual(
            srv.describe_new_downloads({}, counts(375, deb=137)), ""
        )
        self.assertEqual(
            srv.describe_new_downloads(None, counts(375, deb=137)), ""
        )

    def test_nothing_new_says_nothing(self):
        now = counts(375, deb=137, appimage=102)
        self.assertEqual(srv.describe_new_downloads(now, now), "")

    def test_one_download_is_singular(self):
        before = counts(10, deb=5)
        after = counts(11, deb=6)
        message = srv.describe_new_downloads(before, after)
        self.assertIn("1 new download:", message)
        self.assertNotIn("downloads:", message)

    def test_it_names_which_app_not_just_a_number(self):
        # "not just for Crews but for anything" — the count is useless if it
        # cannot say which one was taken.
        before = counts(10, deb=5, **{"codeop-windows": 5})
        after = counts(13, deb=6, **{"codeop-windows": 7})
        message = srv.describe_new_downloads(before, after)
        self.assertIn("1 x deb", message)
        self.assertIn("2 x codeop-windows", message)
        self.assertIn("13 all time", message)

    def test_a_new_file_appearing_is_counted(self):
        before = counts(10, deb=10)
        after = counts(12, deb=10, tarball=2)
        self.assertIn("2 x tarball", srv.describe_new_downloads(before, after))

    def test_a_count_going_backwards_is_not_reported_as_new(self):
        # The counter can be reset. Never report a negative as an event.
        before = counts(400, deb=400)
        after = counts(3, deb=3)
        self.assertEqual(srv.describe_new_downloads(before, after), "")

    def test_an_unreachable_site_says_nothing(self):
        self.assertEqual(srv.describe_new_downloads(counts(5, deb=5), {}), "")
        self.assertEqual(srv.describe_new_downloads(counts(5, deb=5), None), "")


class Plumbing(unittest.TestCase):
    def test_the_watch_is_started_at_boot(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn("_watch_downloads_forever", source)
        self.assertIn(
            "_STARTUP_QUIET_SECONDS, _watch_downloads_forever", source
        )

    def test_notifying_never_raises(self):
        # A missing notifier must not take the watch down with it. Tested with
        # the notifier hidden, so running the suite never puts a real popup on
        # the owner's screen.
        import shutil

        saved = shutil.which
        shutil.which = lambda _name: None
        try:
            self.assertFalse(srv.desktop_notify("title", "body"))
        finally:
            shutil.which = saved


class NewPeople(unittest.TestCase):
    """Asked for: "so I can see if someone other than myself or you or Robin
    has downloaded something." A total cannot answer that."""

    def test_a_stranger_is_called_out(self):
        before = counts(375, people=1, deb=137)
        after = counts(376, people=2, deb=138)
        message = srv.describe_new_downloads(before, after)
        self.assertIn("Someone new, never seen before", message)

    def test_your_own_second_download_is_not_a_stranger(self):
        # Proven live on 2026-08-27: two downloads from this machine took the
        # total from 377 to 378 and left the people count at 1.
        before = counts(377, people=1, deb=137)
        after = counts(378, people=1, deb=138)
        message = srv.describe_new_downloads(before, after)
        self.assertIn("served before", message)
        self.assertNotIn("never seen before", message)

    def test_several_strangers_are_counted(self):
        before = counts(10, people=1, deb=10)
        after = counts(13, people=4, deb=13)
        self.assertIn("3 people new", srv.describe_new_downloads(before, after))

    def test_a_site_without_the_people_figure_still_reports_downloads(self):
        # An older deployment has no "people" key. Say what is known rather
        # than nothing at all.
        before = {"ok": True, "total": 5, "files": {"deb": 5}}
        after = {"ok": True, "total": 6, "files": {"deb": 6}}
        message = srv.describe_new_downloads(before, after)
        self.assertIn("1 new download", message)


class OffForEveryoneElse(unittest.TestCase):
    """It ships inert.

    4.9.3 started this in every installed copy. A stranger's machine asked
    kadaken.com how many downloads there had been every fifteen minutes, and
    would have shown them a notification about somebody else's business, in an
    app whose privacy document opens by saying it has no telemetry or
    analytics.
    """

    def test_it_is_off_by_default(self):
        self.assertFalse(
            srv.DOWNLOADS_WATCH_ENABLED,
            "the watch is on without anyone asking for it",
        )

    def test_the_loop_returns_at_once_when_it_is_off(self):
        # If this ever hangs, the guard is gone: the loop sleeps for fifteen
        # minutes between checks.
        saved = srv.DOWNLOADS_WATCH_ENABLED
        srv.DOWNLOADS_WATCH_ENABLED = False
        try:
            srv._watch_downloads_forever()
        finally:
            srv.DOWNLOADS_WATCH_ENABLED = saved

    def test_the_switch_is_named_in_the_source(self):
        source = open(
            os.path.join(
                os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                "crews_server.py",
            ),
            encoding="utf-8",
        ).read()
        self.assertIn("CREWS_WATCH_DOWNLOADS", source)


if __name__ == "__main__":
    unittest.main()
