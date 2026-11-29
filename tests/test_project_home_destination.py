"""New projects go in the owner's projects folder, not a hidden app folder.

Reported: leaving the folder box empty used to put the work in
~/.local/share/crews/projects, where nobody would find it.
Also pins the folder-name rule the Flutter dialog promises, so the path shown
on screen is the path actually made.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402
import commands  # noqa: E402


class ManagedProjectRoot(unittest.TestCase):
    def test_new_projects_go_in_the_chosen_projects_folder(self):
        home = srv.projects_home_path()
        root = commands._managed_project_root_for_name(srv, "Agent Check List")
        self.assertTrue(
            root.startswith(os.path.abspath(os.path.expanduser(home))),
            f"{root} is not inside {home}",
        )

    def test_not_the_hidden_application_folder(self):
        root = commands._managed_project_root_for_name(srv, "Agent Check List")
        self.assertNotIn("crews/projects", root)

    def test_folder_name_rule_matches_the_app(self):
        # The same pairs are asserted in app/test/project_destination_test.dart.
        for name, expected in [
            ("Agent Check List", "agent-check-list"),
            ("  My App!!  ", "my-app"),
            ("Kill or Be Killed", "kill-or-be-killed"),
            ("2026 Plans", "2026-plans"),
            ("!!!", "project"),
            ("", "project"),
        ]:
            self.assertEqual(commands._project_slug(name), expected, name)


if __name__ == "__main__":
    unittest.main()
