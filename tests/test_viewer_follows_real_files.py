"""The viewer only follows paths that could actually be files.

Reported: "if Crews is working, why isn't the file open in the viewer and
showing me the work being done?"

Found in the live session: the Bash redirection scan had read `cat > run({\"\"\"`
as a file named `run({\"\"\"`, and the app was dutifully told to open it. The
pane sat empty while real work carried on somewhere else.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


def access(command, cwd="/tmp"):
    return srv.claude_file_access("Bash", {"command": command}, cwd)


class RealFilesOnly(unittest.TestCase):
    def test_the_reported_junk_is_rejected(self):
        # Taken verbatim from the live session that prompted this.
        self.assertEqual(access('cat > run({"""'), (None, None))

    def test_shell_syntax_in_a_name_is_never_a_file(self):
        for command in [
            'x > $(mktemp)',
            'x > (paren',
            'x > `back`',
        ]:
            self.assertEqual(access(command), (None, None), command)

    def test_a_name_that_simply_ENDS_at_shell_syntax_is_still_a_file(self):
        # `echo hi > out;rm foo` really does write to `out`. The scan stops at
        # the separator, which is correct -- rejecting these would lose real
        # files, which is the fault this whole scan exists to avoid.
        self.assertEqual(access("x > out;rm foo"), ("write", "/tmp/out"))
        self.assertEqual(access("x > a|b"), ("write", "/tmp/a"))

    def test_an_ordinary_redirect_still_works(self):
        # The whole point of the scan: a file written by the shell should
        # light up the viewer exactly like Write does.
        self.assertEqual(access("echo hi > /tmp/real.txt"), ("write", "/tmp/real.txt"))
        self.assertEqual(access("x > out.log"), ("write", "/tmp/out.log"))
        self.assertEqual(access("x >> notes.md"), ("write", "/tmp/notes.md"))

    def test_a_quoted_name_with_a_space_still_works(self):
        self.assertEqual(
            access('y > "my file.txt"'), ("write", "/tmp/my file.txt")
        )

    def test_device_files_are_still_ignored(self):
        self.assertEqual(access("x > /dev/null"), (None, None))

    def test_a_command_with_no_redirect_reports_nothing(self):
        self.assertEqual(
            access("flutter build linux 2>&1 | tail -30"), (None, None)
        )


if __name__ == "__main__":
    unittest.main()
