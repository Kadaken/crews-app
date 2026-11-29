"""BUILD 36 (Section O) — the shipped third-party legal payload is complete.

Nine font families ship in app/pubspec.yaml, but docs/THIRD_PARTY_NOTICES.md
used to attribute only three; six SVGs under app/assets/agent-icons/ trace
to LobeHub's MIT-licensed Lobe Icons collection, but neither its copyright
nor its MIT text shipped anywhere; and Windows packaging carried only
Crews's own proprietary licence, omitting both the font and icon notices.

This test parses the production sources it checks against (pubspec.yaml's
declared fonts and direct dependencies, the actual SVG files on disk) --
it never duplicates one hand-maintained expected paragraph -- and proves
both release packaging paths (package-release.sh for Linux staging,
scripts/pack-windows.ps1 for the Windows zip) require/copy the same
third-party legal documents, backed by tools/verify_release.sh's own
requirement list.
"""
import hashlib
import importlib.util
import os
import re
import sys
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

PUBSPEC_PATH = os.path.join(ROOT, "app", "pubspec.yaml")
NOTICES_PATH = os.path.join(ROOT, "docs", "THIRD_PARTY_NOTICES.md")
OFL_PATH = os.path.join(ROOT, "docs", "OFL-1.1.txt")
LOBE_MIT_PATH = os.path.join(ROOT, "docs", "LOBE_ICONS_MIT.txt")
AGENT_ICONS_DIR = os.path.join(ROOT, "app", "assets", "agent-icons")
PACKAGE_RELEASE_SH = os.path.join(ROOT, "package-release.sh")
PACK_WINDOWS_PS1 = os.path.join(ROOT, "scripts", "pack-windows.ps1")
VERIFY_RELEASE_SH = os.path.join(ROOT, "tools", "verify_release.sh")
VERIFY_ICON_PROVENANCE_PY = os.path.join(ROOT, "tools", "verify_icon_provenance.py")


def _load_verify_icon_provenance():
    """tools/ has no __init__.py, so load the maintainer script by path
    rather than treating it as an importable package."""
    spec = importlib.util.spec_from_file_location(
        "verify_icon_provenance", VERIFY_ICON_PROVENANCE_PY
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

# Direct runtime Dart package -> its correct SPDX-ish license identifier.
# Parsed against pubspec.yaml's own dependency list below, not treated as
# ground truth on its own.
_EXPECTED_DIRECT_PACKAGE_LICENSES = {
    "flutter_svg": "MIT",
    "file_selector": "BSD-3-Clause",
    "desktop_drop": "Apache-2.0",
    "highlight": "MIT",
    "super_drag_and_drop": "MIT",
    "super_clipboard": "MIT",
    "pdfrx": "MIT",
}

# The Architect independently compared these six local files byte-for-byte
# against the primary Lobe Icons repository at this exact tree, under
# packages/static-svg/icons/<filename>, and confirmed an exact match --
# never inferred from formatting or a style attribute, which is a
# convention, not proof. A future change to any of these bytes (a
# recolor, a redraw, a re-export) must force a fresh provenance review
# rather than silently passing because the file still "looks like" a
# Lobe Icons export.
LOBE_ICONS_UPSTREAM_TREE = "a94750e3f5f8fc33757b839d85030e742284e43a"
PINNED_LOBE_ICONS_SHA256 = {
    "claudecode-color.svg": "670b3d8d749d0815ad8f7e62a59d51cb5e2053cb19403f3541a8aed7036a877f",
    "codex-color.svg": "4a2f43ce46b5b6e3722c95088f88d26ef91e6a8c2e598e70642a1c54367386e4",
    "gemini-color.svg": "8ab0a9bafec11f7e69bcb9fc4ffd8f1bc927d1ddcbbb6ff36dee5ae8b5a9d602",
    "ollama.svg": "3a268218fb2e6e81fa31df70f70b51331625047794db81db21d35359428fae7a",
    "openai.svg": "a595df6b423920c67a7f8f73c063e4bfb72d415948097b6cac063a2366bb5186",
    "qwen-color.svg": "77f5768c66d08ce1d3d14e73373975c1bc0454be88c81523ddd0ffd7e2974029",
}


def _read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def _read_bytes(path):
    with open(path, "rb") as handle:
        return handle.read()


def _sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        digest.update(handle.read())
    return digest.hexdigest()


def _agent_icon_files():
    return sorted(
        name for name in os.listdir(AGENT_ICONS_DIR) if name.endswith(".svg")
    )


def _non_blank_non_comment_lines(text):
    """pubspec.yaml's own commented-out example fonts block must never be
    mistaken for a real declaration -- strip every '#'-led line first."""
    return [line for line in text.splitlines() if not line.strip().startswith("#")]


def _indent_of(line):
    return len(line) - len(line.lstrip(" "))


def _top_level_block(lines, key):
    """The lines nested under a top-level (column 0) `key:` in pubspec.yaml,
    stopping at the next top-level key. Blank lines inside the block are
    kept (harmless) so a blank line never prematurely ends the block."""
    start = None
    for index, line in enumerate(lines):
        if line.strip() == "":
            continue
        if line == f"{key}:":
            start = index + 1
            break
    if start is None:
        return []
    block = []
    for line in lines[start:]:
        if line.strip() == "":
            block.append(line)
            continue
        if _indent_of(line) == 0:
            break
        block.append(line)
    return block


def _sub_block(block_lines, indent, key):
    """Given lines already scoped to a parent block, the lines nested
    under a `key:` line at exactly `indent` spaces within it."""
    start = None
    for index, line in enumerate(block_lines):
        if line.strip() == "":
            continue
        if _indent_of(line) == indent and line.strip() == f"{key}:":
            start = index + 1
            break
    if start is None:
        return []
    block = []
    for line in block_lines[start:]:
        if line.strip() == "":
            block.append(line)
            continue
        if _indent_of(line) <= indent:
            break
        block.append(line)
    return block


def _declared_font_families():
    """Parses only app/pubspec.yaml's flutter: -> fonts: -> - family: lines,
    using nothing beyond Python's standard library (re, string methods) --
    no YAML parser, no undeclared dependency."""
    lines = _non_blank_non_comment_lines(_read(PUBSPEC_PATH))
    flutter_block = _top_level_block(lines, "flutter")
    fonts_block = _sub_block(flutter_block, 2, "fonts")
    text = "\n".join(fonts_block)
    return re.findall(r"^\s*-\s*family:\s*(.+?)\s*$", text, re.MULTILINE)


def _direct_dependency_names():
    """Parses only app/pubspec.yaml's dependencies: block's own top-level
    (2-space-indented) keys -- standard library only, same reasoning as
    _declared_font_families()."""
    lines = _non_blank_non_comment_lines(_read(PUBSPEC_PATH))
    dependencies_block = _top_level_block(lines, "dependencies")
    names = []
    for line in dependencies_block:
        match = re.match(r"^  ([A-Za-z0-9_]+):", line)
        if match and match.group(1) != "flutter":
            names.append(match.group(1))
    return names


class DeclaredFontsAreAllAttributedTests(unittest.TestCase):
    def test_pubspec_declares_the_nine_known_families(self):
        # Sanity on the parse itself, not the notice -- if this fails,
        # every other assertion in this class is checking the wrong list.
        families = _declared_font_families()
        self.assertEqual(
            sorted(families),
            sorted(
                [
                    "JetBrains Mono",
                    "Source Code Pro",
                    "Lexend",
                    "Atkinson Hyperlegible",
                    "Comic Neue",
                    "VT323",
                    "Cascadia Mono",
                    "Noto Sans",
                    "Noto Sans Mono",
                ]
            ),
        )

    def test_every_declared_font_family_is_named_in_the_notice(self):
        notice = _read(NOTICES_PATH)
        families = _declared_font_families()
        self.assertTrue(families, "pubspec.yaml declared no fonts at all")
        missing = [family for family in families if family not in notice]
        self.assertEqual(
            missing, [], f"font families missing from THIRD_PARTY_NOTICES.md: {missing}"
        )

    def test_notice_states_ofl_status_and_ofl_text_exists(self):
        notice = _read(NOTICES_PATH)
        self.assertIn("SIL Open Font License 1.1", notice)
        self.assertTrue(os.path.isfile(OFL_PATH), "docs/OFL-1.1.txt is missing")
        ofl_text = _read(OFL_PATH)
        # The OFL text must exist once and be referenced, not duplicated
        # nine times inside the notice itself.
        self.assertGreaterEqual(notice.count("SIL Open Font License 1.1"), 1)
        self.assertIn("SIL OPEN FONT LICENSE", ofl_text.upper())
        self.assertLess(
            notice.upper().count("PERMISSION IS HEREBY GRANTED"),
            2,
            "the OFL's own license body must not be duplicated inside the notice",
        )


class DirectDependenciesAreInventoriedTests(unittest.TestCase):
    def test_pubspec_declares_the_seven_known_direct_packages(self):
        names = _direct_dependency_names()
        self.assertEqual(
            sorted(names),
            sorted(_EXPECTED_DIRECT_PACKAGE_LICENSES),
        )

    def test_notice_names_flutter_and_every_direct_package_with_its_license(self):
        notice = _read(NOTICES_PATH)
        self.assertIn("Flutter", notice)
        for package, license_id in _EXPECTED_DIRECT_PACKAGE_LICENSES.items():
            self.assertIn(package, notice, f"{package} missing from the notice")
            # The package's own name and its license identifier must both
            # appear -- not just the package listed with no license at all.
            self.assertIn(license_id, notice)

    def test_notice_states_notices_z_is_the_complete_transitive_set(self):
        notice = _read(NOTICES_PATH)
        self.assertIn("NOTICES.Z", notice)
        self.assertTrue(
            re.search(r"complete", notice, re.IGNORECASE),
            "the notice must say NOTICES.Z is the complete transitive set",
        )

    def test_notice_names_pywinpty_and_excludes_pillow_from_the_shipped_runtime(self):
        notice = _read(NOTICES_PATH)
        self.assertIn("pywinpty", notice)
        self.assertIn("MIT", notice)
        self.assertIn("Pillow", notice)
        self.assertTrue(
            re.search(r"Pillow.{0,80}not part of the shipped runtime", notice, re.DOTALL)
            or re.search(r"not.{0,40}shipped runtime.{0,80}Pillow", notice, re.DOTALL),
            "the notice must say Pillow is build tooling, not shipped",
        )


class AgentIconProvenanceTests(unittest.TestCase):
    def test_agent_icons_directory_contains_exactly_the_seven_known_files(self):
        all_files = _agent_icon_files()
        self.assertEqual(
            all_files,
            sorted(list(PINNED_LOBE_ICONS_SHA256) + ["hermes.svg"]),
        )

    def test_the_six_lobe_icons_files_match_their_pinned_upstream_bytes(self):
        # The provenance oracle: pinned SHA-256 of the exact bytes the
        # Architect independently confirmed against the upstream tree --
        # not a style attribute, not a formatting convention. If any of
        # these six files is ever re-exported, recolored, or redrawn,
        # this must fail and force a fresh provenance review before that
        # new version can be attributed to Lobe Icons again.
        for name, expected_hash in PINNED_LOBE_ICONS_SHA256.items():
            actual_hash = _sha256_of(os.path.join(AGENT_ICONS_DIR, name))
            self.assertEqual(
                actual_hash,
                expected_hash,
                f"{name} no longer matches its pinned upstream bytes -- "
                "provenance review required before attributing it to Lobe Icons",
            )

    def test_hermes_svg_is_not_among_the_pinned_lobe_icons_files(self):
        self.assertNotIn("hermes.svg", PINNED_LOBE_ICONS_SHA256)

    def test_notice_attributes_exactly_the_pinned_lobe_icons_files(self):
        notice = _read(NOTICES_PATH)
        for name in PINNED_LOBE_ICONS_SHA256:
            self.assertIn(name, notice, f"{name} missing from the icon attribution")
        self.assertIn("LobeHub", notice)
        self.assertIn("Lobe Icons", notice)
        self.assertIn(LOBE_ICONS_UPSTREAM_TREE, notice)

    def test_notice_makes_no_unproven_hermes_authorship_or_license_claim(self):
        # Decisive regression: 25b1b00 called hermes.svg "Crews-authored"
        # while the Builder's own report admitted that was an unverified
        # guess. Formatting differences and absence from one current
        # upstream filename are not evidence of authorship.
        notice = _read(NOTICES_PATH)
        hermes_index = notice.find("hermes.svg")
        self.assertGreater(hermes_index, -1, "hermes.svg is never mentioned")
        hermes_paragraph = notice[hermes_index:].split("\n\n")[0]
        lowered = hermes_paragraph.lower().replace("\n", " ")
        self.assertNotIn("crews-authored", lowered)
        self.assertNotIn("crews authored", lowered)
        self.assertTrue(
            "not yet established" in lowered
            or "not established" in lowered
            or "unresolved" in lowered
            or "unknown" in lowered,
            "hermes.svg's source/license must be stated as unresolved, "
            "not guessed",
        )

    def test_lobe_icons_mit_text_ships_with_the_required_copyright_line(self):
        self.assertTrue(os.path.isfile(LOBE_MIT_PATH), "docs/LOBE_ICONS_MIT.txt is missing")
        text = _read(LOBE_MIT_PATH)
        self.assertIn("Copyright (c) 2023 LobeHub", text)
        self.assertIn("MIT License", text)
        self.assertIn("Permission is hereby granted", text)


class NoUndeclaredPythonDependencyTests(unittest.TestCase):
    def test_parsing_functions_work_with_the_yaml_import_blocked(self):
        # This test module must never depend on PyYAML or any other
        # undeclared package -- Crews's Python bridge/tests are
        # standard-library-only everywhere else. Blocking the import
        # here proves the parsing helpers above genuinely do not reach
        # for it, rather than merely happening to not import it today.
        real_import = __builtins__["__import__"] if isinstance(__builtins__, dict) else __builtins__.__import__

        def _blocked_import(name, *args, **kwargs):
            if name == "yaml" or name.startswith("yaml."):
                raise ImportError(
                    "yaml is not an Crews dependency and must not be imported here"
                )
            return real_import(name, *args, **kwargs)

        with mock.patch("builtins.__import__", side_effect=_blocked_import):
            families = _declared_font_families()
            dependencies = _direct_dependency_names()

        self.assertTrue(families, "font parsing returned nothing with yaml blocked")
        self.assertTrue(
            dependencies, "dependency parsing returned nothing with yaml blocked"
        )

    def test_this_test_module_does_not_import_yaml(self):
        module_source = _read(os.path.join(ROOT, "tests", "test_release_legal_payload.py"))
        for line in module_source.splitlines():
            stripped = line.strip()
            self.assertFalse(
                stripped == "import yaml" or stripped.startswith("import yaml "),
                "this guard must not import PyYAML",
            )


class WindowsMsvcRuntimeProvenanceTests(unittest.TestCase):
    def test_windows_packaging_never_sources_the_msvc_runtime_from_system32(self):
        # Decisive regression: f97e867 still copied msvcp140.dll,
        # vcruntime140.dll, and vcruntime140_1.dll directly from a
        # machine's own C:\Windows\System32 -- a centrally installed copy
        # carries no redistribution licence of its own. The approved
        # source is the Visual Studio Redistributable directory. A
        # cautionary comment mentioning System32 by name is fine (and
        # present, deliberately); an actual copy FROM it is not.
        script = _read(PACK_WINDOWS_PS1)
        # The actual copy source is what matters: no Copy-Item line may
        # read from System32. Mentioning it by name in a comment or an
        # error message (as a warning against doing exactly that) is fine
        # and expected.
        for line in script.splitlines():
            if "Copy-Item" in line:
                self.assertNotIn(
                    "System32",
                    line,
                    f"a Copy-Item line still sources from System32: {line!r}",
                )
        self.assertIn("VCToolsRedistDir", script)
        for dll in ("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"):
            self.assertIn(dll, script)

    def test_windows_packaging_fails_closed_without_an_approved_source(self):
        script = _read(PACK_WINDOWS_PS1)
        # Must actually refuse to package (throw), not silently continue,
        # when VCToolsRedistDir is unset or the expected folder/files are
        # missing -- never fall back to guessing or downloading.
        vc_section_start = script.find("$vcRedistRoot = ")
        self.assertGreater(vc_section_start, -1)
        vc_section = script[vc_section_start : vc_section_start + 900]
        self.assertIn("throw", vc_section)
        self.assertGreaterEqual(vc_section.count("throw"), 2)

    def test_notice_names_the_msvc_runtime_files_and_governing_terms(self):
        notice = _read(NOTICES_PATH)
        for dll in ("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"):
            self.assertIn(dll, notice)
        self.assertIn("VCToolsRedistDir", notice)
        self.assertIn(
            "https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution",
            notice,
        )
        self.assertIn(
            "https://learn.microsoft.com/en-us/cpp/windows/"
            "determining-which-dlls-to-redistribute?view=msvc-170",
            notice,
        )
        # No invented permissive open-source SPDX licence for Microsoft's
        # own proprietary redistributable files.
        msvc_index = notice.find("msvcp140.dll")
        msvc_section = notice[max(0, msvc_index - 200) : msvc_index + 700]
        for bad_license in ("MIT License", "BSD-3-Clause", "Apache-2.0", "SIL Open Font"):
            self.assertNotIn(bad_license, msvc_section)


class IconProvenanceVerifierTests(unittest.TestCase):
    """Unit tests for tools/verify_icon_provenance.py -- no real network
    access; the fetcher is always injected/mocked here."""

    def setUp(self):
        self.verifier = _load_verify_icon_provenance()
        self._local_bytes = {
            name: _read_bytes(os.path.join(AGENT_ICONS_DIR, name))
            for name in PINNED_LOBE_ICONS_SHA256
        }

    def test_all_six_pinned_urls_are_requested_and_hermes_is_never_included(self):
        requested = []

        def fake_fetch(url, timeout=10):
            requested.append(url)
            name = url.rsplit("/", 1)[-1]
            return self._local_bytes[name]

        failures = self.verifier.verify(fetcher=fake_fetch)
        self.assertEqual(failures, [])
        self.assertEqual(len(requested), 6)
        for name in PINNED_LOBE_ICONS_SHA256:
            self.assertIn(self.verifier.RAW_BASE + name, requested)
        self.assertTrue(all("hermes" not in url for url in requested))
        self.assertNotIn("hermes.svg", self.verifier.PINNED_FILES)

    def test_exact_matching_bytes_pass(self):
        def fake_fetch(url, timeout=10):
            name = url.rsplit("/", 1)[-1]
            return self._local_bytes[name]

        self.assertEqual(self.verifier.verify(fetcher=fake_fetch), [])

    def test_changed_bytes_fail(self):
        def fake_fetch(url, timeout=10):
            return b"<svg>this is not the pinned upstream content</svg>"

        failures = self.verifier.verify(fetcher=fake_fetch)
        self.assertEqual(len(failures), len(PINNED_LOBE_ICONS_SHA256))
        self.assertTrue(all("do not match upstream" in failure for failure in failures))

    def test_a_missing_or_error_response_fails(self):
        def fake_fetch(url, timeout=10):
            raise self.verifier.urllib.error.URLError("simulated network failure")

        failures = self.verifier.verify(fetcher=fake_fetch)
        self.assertEqual(len(failures), len(PINNED_LOBE_ICONS_SHA256))
        self.assertTrue(all("fetch of" in failure for failure in failures))

    def test_a_missing_local_file_fails_without_a_network_call(self):
        def fake_fetch(url, timeout=10):
            self.fail("must not fetch when the local file is already missing")

        failures = self.verifier.verify(
            fetcher=fake_fetch, icons_dir=os.path.join(ROOT, "does-not-exist")
        )
        self.assertEqual(len(failures), len(PINNED_LOBE_ICONS_SHA256))
        self.assertTrue(all("local file unreadable" in failure for failure in failures))

    def test_verifier_module_pins_the_same_hashes_and_tree_as_this_test(self):
        self.assertEqual(self.verifier.PINNED_FILES, PINNED_LOBE_ICONS_SHA256)
        self.assertEqual(self.verifier.LOBE_ICONS_COMMIT, LOBE_ICONS_UPSTREAM_TREE)


class ReleasePackagingRequiresTheFullLegalPayloadTests(unittest.TestCase):
    def test_linux_staging_copies_lobe_icons_mit_alongside_the_existing_notices(self):
        script = _read(PACKAGE_RELEASE_SH)
        # The existing staging loop that already required THIRD_PARTY_
        # NOTICES.md and OFL-1.1.txt must now also require LOBE_ICONS_MIT.txt
        # in the same place, not a second, separate copy step.
        match = re.search(
            r"for document in ([^;]*THIRD_PARTY_NOTICES\.md[^;]*);",
            script,
        )
        self.assertIsNotNone(match, "could not find the docs staging loop in package-release.sh")
        document_list = match.group(1)
        self.assertIn("LOBE_ICONS_MIT.txt", document_list)
        self.assertIn("OFL-1.1.txt", document_list)

    def test_windows_packaging_copies_the_same_three_documents_beside_license(self):
        script = _read(PACK_WINDOWS_PS1)
        for doc in ("THIRD_PARTY_NOTICES.md", "OFL-1.1.txt", "LOBE_ICONS_MIT.txt"):
            self.assertIn(doc, script, f"{doc} not copied by pack-windows.ps1")
        # Must be copied INTO the package (not merely referenced in a
        # comment) -- look for it beside an actual Copy-Item invocation.
        copy_block = script[script.find("LICENSE.txt") :]
        self.assertIn("THIRD_PARTY_NOTICES.md", copy_block)
        self.assertIn("OFL-1.1.txt", copy_block)
        self.assertIn("LOBE_ICONS_MIT.txt", copy_block)

    def test_verify_release_requires_lobe_icons_mit_alongside_the_existing_notices(self):
        script = _read(VERIFY_RELEASE_SH)
        match = re.search(
            r"for document in \\\s*\n(.*?)\bdone\b",
            script,
            re.DOTALL,
        )
        self.assertIsNotNone(match, "could not find the release document guard loop")
        block = match.group(1)
        self.assertIn("THIRD_PARTY_NOTICES.md", block)
        self.assertIn("OFL-1.1.txt", block)
        self.assertIn("LOBE_ICONS_MIT.txt", block)

    def test_linux_and_windows_paths_require_the_same_document_set(self):
        linux_script = _read(PACKAGE_RELEASE_SH)
        windows_script = _read(PACK_WINDOWS_PS1)
        required = {"THIRD_PARTY_NOTICES.md", "OFL-1.1.txt", "LOBE_ICONS_MIT.txt"}
        for doc in required:
            self.assertIn(doc, linux_script)
            self.assertIn(doc, windows_script)


if __name__ == "__main__":
    unittest.main()
