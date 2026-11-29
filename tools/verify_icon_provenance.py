#!/usr/bin/env python3
"""Maintainer audit: reproduce the Lobe Icons provenance claim for real.

The pinned SHA-256 hashes in tests/test_release_legal_payload.py protect
against LOCAL drift (a file changing after the comparison was made), but
they do not themselves fetch or compare the pinned upstream tree -- they
just record what one earlier comparison found. This script does the
comparison itself: it downloads each of the six exact raw SVG paths from
the Lobe Icons collection at the pinned commit, and requires the
downloaded bytes (and their SHA-256) to equal the corresponding local
file exactly.

`hermes.svg` is explicitly OUT OF SCOPE. This script proves nothing about
it, makes no claim about it, and never requests it. Its source and
license remain a separate, open question (see docs/THIRD_PARTY_NOTICES.md).

Standard-library only. Requires network access and is a maintainer audit
command -- it is NOT part of the ordinary offline test suite, which must
keep working with no network at all.

Usage:
    python3 tools/verify_icon_provenance.py
"""
import hashlib
import os
import sys
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AGENT_ICONS_DIR = os.path.join(ROOT, "app", "assets", "agent-icons")

LOBE_ICONS_COMMIT = "a94750e3f5f8fc33757b839d85030e742284e43a"
RAW_BASE = (
    f"https://raw.githubusercontent.com/lobehub/lobe-icons/"
    f"{LOBE_ICONS_COMMIT}/packages/static-svg/icons/"
)

# hermes.svg is deliberately absent from this mapping -- see module
# docstring. Do not add it without first establishing its actual source.
PINNED_FILES = {
    "claudecode-color.svg": "670b3d8d749d0815ad8f7e62a59d51cb5e2053cb19403f3541a8aed7036a877f",
    "codex-color.svg": "4a2f43ce46b5b6e3722c95088f88d26ef91e6a8c2e598e70642a1c54367386e4",
    "gemini-color.svg": "8ab0a9bafec11f7e69bcb9fc4ffd8f1bc927d1ddcbbb6ff36dee5ae8b5a9d602",
    "ollama.svg": "3a268218fb2e6e81fa31df70f70b51331625047794db81db21d35359428fae7a",
    "openai.svg": "a595df6b423920c67a7f8f73c063e4bfb72d415948097b6cac063a2366bb5186",
    "qwen-color.svg": "77f5768c66d08ce1d3d14e73373975c1bc0454be88c81523ddd0ffd7e2974029",
}

NETWORK_TIMEOUT_SECONDS = 10


def fetch(url, timeout=NETWORK_TIMEOUT_SECONDS):
    """The one real network call this script makes. Kept as its own
    function so a test can inject a fake in its place without any real
    network access."""
    with urllib.request.urlopen(url, timeout=timeout) as response:
        return response.read()


def verify(fetcher=fetch, icons_dir=AGENT_ICONS_DIR):
    """Returns a list of human-readable failure strings, one per problem
    found; an empty list means every pinned file matched upstream
    byte-for-byte and its pinned hash exactly. Never raises for a missing
    file, a network error, or a mismatch -- those are all just entries in
    the returned list, so a caller can report every problem at once."""
    failures = []
    for name, expected_hash in PINNED_FILES.items():
        url = RAW_BASE + name
        local_path = os.path.join(icons_dir, name)
        try:
            with open(local_path, "rb") as handle:
                local_bytes = handle.read()
        except OSError as error:
            failures.append(f"{name}: local file unreadable: {error}")
            continue
        try:
            upstream_bytes = fetcher(url)
        except (urllib.error.URLError, OSError, TimeoutError) as error:
            failures.append(f"{name}: fetch of {url} failed: {error}")
            continue
        if upstream_bytes != local_bytes:
            failures.append(
                f"{name}: local bytes do not match upstream {url} byte-for-byte"
            )
            continue
        local_hash = hashlib.sha256(local_bytes).hexdigest()
        if local_hash != expected_hash:
            failures.append(
                f"{name}: local SHA-256 {local_hash} does not match the "
                f"pinned {expected_hash}"
            )
    return failures


def main():
    print(
        f"Verifying {len(PINNED_FILES)} icon(s) against Lobe Icons "
        f"commit {LOBE_ICONS_COMMIT}."
    )
    print("hermes.svg is explicitly OUT OF SCOPE of this check.")
    failures = verify()
    if failures:
        print("FAILED:")
        for failure in failures:
            print(f"  - {failure}")
        return 1
    print(f"All {len(PINNED_FILES)} pinned icons match upstream byte-for-byte.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
