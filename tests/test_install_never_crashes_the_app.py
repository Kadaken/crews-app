"""Installing must never kill the app that is running.

Crews died with SIGSEGV at 19:41:31 on 2026-09-02 -- the same second an install
ran, mid-conversation. The installer used `cp -a`, which writes INTO the
existing file, and the running app has lib/libapp.so memory-mapped. Overwriting
it changes the code under a live process.

Proven both ways before the fix: a `cp -a` over a mapped file changed the
mapped bytes in the live process; a copy-then-rename left them alone and put
the new version on disk for the next launch.
"""
import os
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def installer():
    with open(os.path.join(ROOT, "install-native.sh"), encoding="utf-8") as fh:
        return fh.read()


class ReplaceByRename(unittest.TestCase):
    def test_the_bundle_is_never_copied_straight_over_itself(self):
        text = installer()
        self.assertNotIn('cp -a "$entry" "$app_data_dir/"', text)

    def test_it_copies_to_a_temporary_name_then_renames(self):
        text = installer()
        self.assertIn('cp -a "$src" "$tmp"', text)
        self.assertIn('mv -f "$tmp" "$dest"', text)

    def test_a_failed_copy_leaves_no_half_file_behind(self):
        # A .new file left in lib/ would ship in the next package.
        text = installer()
        block = text[text.index("install_tree()") : text.index("install_tree()") + 900]
        self.assertGreaterEqual(block.count('rm -f "$tmp"'), 2)

    def test_a_failure_still_reports_that_a_restart_is_needed(self):
        text = installer()
        self.assertIn("app_restart_needed=1", text)

    def test_the_reason_is_written_down_where_the_code_is(self):
        # This cost a live crash; the next person must not "simplify" it back.
        text = installer()
        self.assertIn("REPLACE BY RENAME", text)
        self.assertIn("SIGSEGV", text)


if __name__ == "__main__":
    unittest.main()
