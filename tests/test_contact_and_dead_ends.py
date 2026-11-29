"""What a stranger who downloads this can actually do about a problem.

Found by unpacking the published AppImage after the first download from
somebody unknown. Nothing personal shipped -- no home path, no name, no email,
no token. The fault was the reverse: there was no way to reach anyone.
"""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)


def read(name):
    with open(os.path.join(ROOT, name), encoding="utf-8") as handle:
        return handle.read()


class NoDeadEnds(unittest.TestCase):
    def test_security_reporting_names_an_address(self):
        # It used to say "the contact listed on the release page". That page
        # returns 404 to everyone -- the repository is private -- so a real
        # security finding had nowhere to go.
        text = read("docs/SECURITY_MODEL.md")
        self.assertIn("support@kadaken.com", text)
        self.assertNotIn("contact listed on the release page", text)

    def test_the_package_contact_is_a_real_address(self):
        # The .deb's Maintainer was a GitHub noreply address, which bounces by
        # design, and carried the old username and a numeric account id.
        text = read("package-release.sh")
        self.assertIn("Maintainer: Kadaken <support@kadaken.com>", text)
        self.assertIn("Homepage: https://kadaken.com", text)
        self.assertNotIn("noreply.github.com", text)

    def test_no_update_address_is_one_that_cannot_work(self):
        import crews_server as srv

        for url in srv.APP_UPDATE_MANIFEST_URLS:
            self.assertNotIn("raw.githubusercontent.com", url)
        self.assertEqual(len(srv.APP_UPDATE_MANIFEST_URLS), 2)

    def test_the_old_account_name_is_gone_from_everything_shipped(self):
        for name in (
            "README.md",
            "SECURITY.md",
            "BETA-ANNOUNCEMENT.md",
            "docs/GUIDE.md",
            "docs/SECURITY_MODEL.md",
            "package-release.sh",
            "publish-release.sh",
            "crews_server.py",
        ):
            self.assertNotIn("github.com/Legendof", read(name), name)

    def test_the_readme_warns_before_sending_anyone_to_a_private_repo(self):
        text = read("README.md")
        self.assertIn("not public yet", text)
        self.assertIn("support@kadaken.com", text)

    def test_developer_notes_state_window_ownership(self):
        # A6 settled this: Crews restores project, conversation, and pane
        # state; exact Wayland window position belongs to the desktop. The
        # shipped note used to promise a capability Crews does not have.
        notes = read("docs/README-developer-notes.md")
        self.assertNotIn("Window position is saved by the app", notes)
        self.assertIn("opens maximized by default", notes)
        self.assertIn("Wayland", notes)
        self.assertIn("compositor", notes)

        runner = read("app/linux/runner/my_application.cc")
        self.assertIn("gtk_window_maximize(window);", runner)


class ReachableFromInsideTheApp(unittest.TestCase):
    def test_the_app_carries_one_address_and_one_site(self):
        text = read("app/lib/main.dart")
        self.assertIn("const _supportEmail = 'support@kadaken.com';", text)
        self.assertIn("const _homeSite = 'https://kadaken.com';", text)

    def test_there_is_a_button_that_writes_to_it(self):
        text = read("app/lib/main.dart")
        self.assertIn("crews-report-a-problem", text)
        self.assertIn("mailto:$_supportEmail", text)

    def test_one_address_not_two(self):
        # A second address splits the attention of the one person reading them.
        self.assertNotIn("feedback@kadaken.com", read("app/lib/main.dart"))


if __name__ == "__main__":
    unittest.main()
