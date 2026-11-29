"""A file's text-ness is measured, never guessed from a list of extensions.

Reported with four viewer panes stuck: "crews is hanging... I do know these
viewers are not loading."

Crews was not hanging. `ui_is_text_path` was a hand-kept allowlist of 25
extensions, and `.dart` was not on it -- so every CodeOp source file the agent
touched came back from /project/file-preview as ok with empty content, and the
pane had nothing to draw and nothing else coming. A list can never name every
language. Bytes can be measured.
"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class TextIsMeasured(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="crews-text-")

    def write(self, name, data):
        path = os.path.join(self.dir, name)
        mode = "wb" if isinstance(data, bytes) else "w"
        with open(path, mode) as handle:
            handle.write(data)
        return path

    def test_the_reported_case_a_dart_file_reads_as_text(self):
        path = self.write("call_banner.dart", "class CallBanner {}\n")
        self.assertTrue(srv.ui_is_text_path(path))

    def test_every_language_not_on_the_old_list_reads_as_text(self):
        for name in (
            "main.dart",
            "main.go",
            "main.c",
            "main.cpp",
            "Main.java",
            "main.kt",
            "main.swift",
            "app.rb",
            "app.php",
            "query.sql",
            "Dockerfile",
            "Makefile",
            "notes",
        ):
            path = self.write(name, "hello\n")
            self.assertTrue(srv.ui_is_text_path(path), name)

    def test_bytes_are_not_text(self):
        path = self.write("blob.unknown", b"\x89PNG\x00\x01\x02binary")
        self.assertFalse(srv.ui_is_text_path(path))

    def test_a_picture_is_never_text_even_when_it_would_decode(self):
        path = self.write("logo.svg", "<svg></svg>")
        self.assertFalse(srv.ui_is_text_path(path))

    def test_a_known_binary_extension_is_never_opened_to_check(self):
        # Reading a 2GB video to find out it is not text would be the fix
        # costing more than the bug.
        self.assertFalse(srv.ui_is_text_path(os.path.join(self.dir, "clip.mp4")))
        self.assertFalse(srv.ui_is_text_path(os.path.join(self.dir, "lib.so")))

    def test_the_old_list_still_answers_without_touching_the_disk(self):
        # A name on the fast path never needs the file to exist.
        self.assertTrue(srv.ui_is_text_path(os.path.join(self.dir, "gone.py")))

    def test_a_file_that_cannot_be_read_is_not_text(self):
        self.assertFalse(srv.ui_is_text_path(os.path.join(self.dir, "gone.dart")))

    def test_a_character_cut_by_the_sample_boundary_is_still_text(self):
        # 4096 bytes lands mid-character in any file with accents in it.
        body = "e" * (srv.UI_TEXT_SNIFF_BYTES - 2) + "éé\n"
        path = self.write("accented.dart", body)
        self.assertTrue(srv.ui_is_text_path(path))

    def test_an_empty_file_is_text(self):
        path = self.write("empty.dart", "")
        self.assertTrue(srv.ui_is_text_path(path))


if __name__ == "__main__":
    unittest.main()
