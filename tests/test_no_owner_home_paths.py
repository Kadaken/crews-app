"""Section J1: the tracked repository must never carry the owner's literal
home path in non-documentation content.

Production source never had an owner-specific home path -- J1 is not a
runtime defect. But five tracked test fixtures had 22 literal occurrences
of the real developer's home directory, disclosing the owner's local
username in the public repository. This is a whole-tree content guard:
it enumerates every tracked, non-documentation file and fails, naming the
files, if any of them still carries the forbidden sequence.
"""
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

# The maintainer's home folder, read at run time so no name is written in the
# repository. CI runs as another user; its beta-gate step checks the same
# shape through the MAINTAINER_PATH_RE repository variable.
_FORBIDDEN = str(Path.home()).encode("utf-8")

_DOC_SUFFIXES = (".md", ".txt")

# .github/workflows/beta-gate.yml contains the forbidden literal only as
# the self-defining pattern for this repository's OWN existing
# maintainer-path CI check (a `git grep` for the same owner-home shape
# checked here), and that workflow already excludes itself from its own
# scan for the same reason. It is a checker definition, not leaked owner
# data -- exempted by exact path, not by extension, directory, or file
# type.
_EXCLUDED_EXACT_PATHS = {".github/workflows/beta-gate.yml"}


class NoOwnerHomePathsInTrackedContent(unittest.TestCase):
    def test_no_tracked_non_documentation_file_carries_the_owner_home_path(self):
        result = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-z"],
            capture_output=True,
            timeout=30,
        )
        self.assertEqual(
            result.returncode,
            0,
            f"git ls-files failed: {result.stderr.decode('utf-8', 'replace')}",
        )
        tracked_files = [
            name for name in result.stdout.split(b"\x00") if name
        ]
        self.assertTrue(tracked_files, "git ls-files returned no tracked files")

        offenders = []
        for raw_name in tracked_files:
            relative = raw_name.decode("utf-8", "surrogateescape")
            if relative.endswith(_DOC_SUFFIXES):
                continue
            if relative in _EXCLUDED_EXACT_PATHS:
                continue
            path = ROOT / relative
            try:
                content = path.read_bytes()
            except OSError:
                continue
            if _FORBIDDEN in content:
                offenders.append(relative)

        self.assertEqual(
            offenders,
            [],
            f"owner home path found in tracked non-documentation files: {offenders}",
        )


# BUILD 47 (Section P): app/bin_probe.dart was a tracked one-off scratch
# probe -- not part of Crews's product or test harness, imported the
# logic.dart part file directly, called an undefined function, and
# contributed analyzer failures. Nothing in the repository referenced it.
# Narrowest durable guard against it (or an exact re-add) coming back,
# reusing this file's existing tracked-files enumeration surface rather
# than a new general file-layout framework.
class NoTrackedScratchProbeFiles(unittest.TestCase):
    def test_bin_probe_scratch_file_is_never_tracked_again(self):
        result = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-z"],
            capture_output=True,
            timeout=30,
        )
        self.assertEqual(
            result.returncode,
            0,
            f"git ls-files failed: {result.stderr.decode('utf-8', 'replace')}",
        )
        tracked_files = {
            name.decode("utf-8", "surrogateescape")
            for name in result.stdout.split(b"\x00")
            if name
        }
        self.assertNotIn(
            "app/bin_probe.dart",
            tracked_files,
            "app/bin_probe.dart is a removed tracked scratch probe "
            "(BUILD 47) and must never be committed again",
        )


if __name__ == "__main__":
    unittest.main()
