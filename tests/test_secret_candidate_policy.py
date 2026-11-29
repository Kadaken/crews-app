"""Provenance-aware secret redaction.

BUILD 18 added a length/shape credibility heuristic and gated EVERY literal
(explicit saved keys, credential-labelled env vars, the bridge token) behind
it before using it as a substring-replacement target. That over-corrected:
an explicitly saved short or alphabetic credential (e.g. a saved key whose
value is literally "cat") no longer redacted at all -- a real leak, since an
explicit credential source must always be protected regardless of its own
shape. The length/shape heuristic instead belongs only to classifying an
unlabelled value (the Keys-screen "does not look like a real key" warning)
and to deciding whether an UNKNOWN value found in text should be promoted to
a secret -- never to gating an explicit source.

BUILD 18 also blanket-copied a whole subtree under a structural field name
(e.g. `attachments`) with no further scrubbing, so a structured record
nested under a structural field (`files: [{path, content}]`) leaked its own
content/preview fields.

This module proves the corrected policy:
- an explicit credential of any length/shape (saved key, credential-labelled
  env var, active bridge token, bridge-token file) is always redacted, at
  whole-token boundaries only, so a short value like "cat" redacts on its
  own but never corrupts "concatenate" or a structural path containing it;
- an unlabelled/unknown implausible value is never promoted to a secret;
- camelCase credential names (accessToken, apiKey, ...) are recognized
  exactly like their snake_case equivalents, without reviving the
  TOKENIZERS_PARALLELISM false positive;
- structural leaves stay exact even nested inside a structured record under
  a structural field, while that record's own display/content fields still
  redact;
- the real project registry keeps its structural identity while scrubbing
  display copies;
- `ui_keys_payload()`'s derived `looks_like_key` flag reflects the same
  credibility heuristic without touching the on-disk schema.
"""
import json
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import crews_server as srv  # noqa: E402


class SecretCandidatePolicyBase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)

        self._orig_config_dir = srv.CONFIG_DIR
        self._orig_config_file = srv.CONFIG_FILE
        self._orig_debug_log = srv.DEBUG_LOG_FILE
        self._orig_sess_dir = srv.SESS_DIR
        self._orig_keys_store = srv.KEYS_STORE_FILE
        self._orig_keys_export = srv.KEYS_EXPORT_FILE
        self._orig_bridge_token_file = srv.BRIDGE_TOKEN_FILE
        self._orig_bridge_auth_token = srv._BRIDGE_AUTH_TOKEN

        srv.CONFIG_DIR = self._tmp.name
        srv.CONFIG_FILE = os.path.join(self._tmp.name, "config.json")
        srv.DEBUG_LOG_FILE = os.path.join(self._tmp.name, "debug.jsonl")
        srv.SESS_DIR = os.path.join(self._tmp.name, "sessions")
        os.makedirs(srv.SESS_DIR, exist_ok=True)
        srv.KEYS_STORE_FILE = os.path.join(self._tmp.name, "keys.json")
        srv.KEYS_EXPORT_FILE = os.path.join(self._tmp.name, "keys_list.md")
        srv.BRIDGE_TOKEN_FILE = os.path.join(self._tmp.name, "bridge-token")
        srv._BRIDGE_AUTH_TOKEN = None

        self.addCleanup(self._restore)
        self._env_saved = {}

    def _restore(self):
        srv.CONFIG_DIR = self._orig_config_dir
        srv.CONFIG_FILE = self._orig_config_file
        srv.DEBUG_LOG_FILE = self._orig_debug_log
        srv.SESS_DIR = self._orig_sess_dir
        srv.KEYS_STORE_FILE = self._orig_keys_store
        srv.KEYS_EXPORT_FILE = self._orig_keys_export
        srv.BRIDGE_TOKEN_FILE = self._orig_bridge_token_file
        srv._BRIDGE_AUTH_TOKEN = self._orig_bridge_auth_token
        for name, (existed, value) in self._env_saved.items():
            if existed:
                os.environ[name] = value
            else:
                os.environ.pop(name, None)

    def _set_env(self, name, value):
        if name not in self._env_saved:
            self._env_saved[name] = (name in os.environ, os.environ.get(name))
        os.environ[name] = value

    def _write_keys_store(self, entries):
        with open(srv.KEYS_STORE_FILE, "w", encoding="utf-8") as handle:
            json.dump({"schema": 1, "keys": entries}, handle)

    def _write_bridge_token_file(self, token):
        with open(srv.BRIDGE_TOKEN_FILE, "w", encoding="utf-8") as handle:
            handle.write(token)


class ExplicitCredentialsRedactAsWholeTokens(SecretCandidatePolicyBase):
    def test_a_short_alphabetic_saved_key_redacts_standalone_only(self):
        # FOCUSED PYTHON PROOF item 1: a short alphabetic saved credential
        # ("cat") must be protected on its own, without touching a larger
        # word that merely contains it or a structural path carrying it.
        self._write_keys_store([{"service": "X", "name": "Y", "value": "cat"}])
        record = {
            "cwd": "/home/user/cat/project",  # structural: must stay exact
            "content": (
                "cat appears standalone here. "
                "concatenate must never be touched. "
                "a bobcat must never be touched either."
            ),
        }
        snapshot = json.loads(json.dumps(record))

        redacted = srv.redact_known_credentials(record)

        self.assertEqual(redacted["cwd"], record["cwd"])
        self.assertIn("<redacted> appears standalone here.", redacted["content"])
        self.assertIn("concatenate must never be touched.", redacted["content"])
        self.assertIn("a bobcat must never be touched either.", redacted["content"])
        self.assertEqual(record, snapshot)

    def test_every_explicit_source_shape_redacts_regardless_of_credibility(self):
        # FOCUSED PYTHON PROOF item 2: saved (short + slash-containing), an
        # EXACT allowlisted supported-provider env var (alphabetic-only),
        # the active bridge token (whitespace-containing), and the
        # bridge-token file (numeric-only) must all redact their standalone
        # occurrence even though every one of them fails the length/shape
        # heuristic. GEMINI_API_KEY is used here (not the merely
        # convention-labelled CREWS_TEST_API_KEY) because only an exact
        # allowlisted name is shape-independent -- see BUILD 20.
        self._write_keys_store(
            [
                {"service": "A", "name": "short", "value": "cat"},
                {"service": "B", "name": "slashy", "value": "path/like-value"},
            ]
        )
        self._set_env("GEMINI_API_KEY", "abcdefghijklmnop")  # alphabetic-only
        srv._BRIDGE_AUTH_TOKEN = "space token value"  # whitespace-containing
        self._write_bridge_token_file("20260912000111")  # numeric-only

        record = {
            "cwd": "/home/user/path/like-value/project",  # structural control
            "content": (
                "cat stands alone here. "
                "abcdefghijklmnop stands alone here. "
                "space token value stands alone here. "
                "20260912000111 stands alone here. "
                "path/like-value stands alone here too."
            ),
        }
        redacted = srv.redact_known_credentials(record)

        self.assertEqual(redacted["cwd"], record["cwd"])
        for literal in (
            "cat stands",
            "abcdefghijklmnop stands",
            "space token value stands",
            "20260912000111 stands",
            "path/like-value stands",
        ):
            self.assertNotIn(literal, redacted["content"])
        self.assertEqual(redacted["content"].count("<redacted>"), 5)


class EnvironmentCredentialTiers(SecretCandidatePolicyBase):
    def test_an_inferred_boolean_flag_env_name_leaves_ordinary_digits_alone(self):
        # BUILD 20 item 1: HF_HUB_DISABLE_IMPLICIT_TOKEN is credential-
        # labelled by convention (contains TOKEN) but is not an exact
        # supported provider variable, so its value "1" must still pass
        # the credibility heuristic -- and fails it (a bare digit). Must
        # fail against ef9aacc, which collected "1" unconditionally and
        # corrupted both standalone digits in ordinary prose.
        self._set_env("HF_HUB_DISABLE_IMPLICIT_TOKEN", "1")
        session = {
            "id": "tier-session-1",
            "content": "Step 1 passed. Keep option 1 enabled.",
        }
        srv.save_session(session)
        with open(srv.session_path("tier-session-1"), encoding="utf-8") as handle:
            saved = json.load(handle)
        self.assertEqual(saved["content"], "Step 1 passed. Keep option 1 enabled.")

    def test_an_exact_allowlisted_provider_variable_redacts_regardless_of_shape(self):
        # BUILD 20 item 2: OPENAI_API_KEY is an exact supported provider
        # variable, so even a "cat"-shaped value is explicit and redacts
        # standalone without corrupting a larger word or a structural path.
        self._set_env("OPENAI_API_KEY", "cat")
        record = {
            "cwd": "/home/user/cat/project",
            "content": (
                "cat appears standalone here. "
                "concatenate must never be touched."
            ),
        }
        redacted = srv.redact_known_credentials(record)
        self.assertEqual(redacted["cwd"], record["cwd"])
        self.assertIn("<redacted> appears standalone here.", redacted["content"])
        self.assertIn("concatenate must never be touched.", redacted["content"])

    def test_an_inferred_name_only_redacts_once_its_value_is_credible(self):
        # BUILD 20 item 3: the name predicate itself does not change --
        # CUSTOM_PROVIDER_TOKEN is credential-labelled either way -- but an
        # inferred name's value must pass the credibility heuristic before
        # it is used as a literal.
        self.assertTrue(
            srv._debug_log_key_is_credential_labelled("CUSTOM_PROVIDER_TOKEN")
        )

        self._set_env("CUSTOM_PROVIDER_TOKEN", "cat")
        record = {"content": "cat appears standalone here."}
        redacted = srv.redact_known_credentials(record)
        self.assertEqual(redacted["content"], record["content"])

        self._set_env("CUSTOM_PROVIDER_TOKEN", "credible-synthetic-token-value-42")
        record2 = {
            "content": "credible-synthetic-token-value-42 appears standalone here."
        }
        redacted2 = srv.redact_known_credentials(record2)
        self.assertNotIn("credible-synthetic-token-value-42", redacted2["content"])
        self.assertIn("<redacted>", redacted2["content"])

    def test_saved_key_and_bridge_token_short_values_remain_shape_independent(self):
        # BUILD 20 item 4: the environment split must not affect tier-1
        # explicit sources.
        self._write_keys_store([{"service": "A", "name": "short", "value": "cat"}])
        srv._BRIDGE_AUTH_TOKEN = "dog"
        self._write_bridge_token_file("owl")
        record = {
            "content": (
                "cat appears standalone here. "
                "dog appears standalone here. "
                "owl appears standalone here. "
                "concatenate and doghouse and owlish must never be touched."
            )
        }
        redacted = srv.redact_known_credentials(record)
        self.assertEqual(redacted["content"].count("<redacted>"), 3)
        self.assertIn(
            "concatenate and doghouse and owlish must never be touched.",
            redacted["content"],
        )

    def test_field_level_debug_redaction_does_not_promote_ordinary_digits_globally(
        self,
    ):
        # BUILD 20 item 5: a credential-labelled debug field is still
        # wholesale-replaced regardless of its own value's shape (field
        # context, not global find-and-replace), and that must not cause a
        # standalone "1" in a separate ordinary field to also redact.
        srv.append_debug_event(
            "config_dump",
            customProviderToken=1,
            message="Step 1 passed. Keep option 1 enabled.",
        )
        with open(srv.DEBUG_LOG_FILE, encoding="utf-8") as handle:
            lines = [line for line in handle.read().splitlines() if line.strip()]
        record = json.loads(lines[-1])
        self.assertEqual(record["customProviderToken"], "<redacted>")
        self.assertEqual(record["message"], "Step 1 passed. Keep option 1 enabled.")


class UnlabelledValuesAreNeverPromoted(SecretCandidatePolicyBase):
    def test_unlabelled_implausible_value_is_not_promoted_while_vendor_shape_redacts(
        self,
    ):
        # FOCUSED PYTHON PROOF item 3: a value that is not an explicit
        # source and does not match a known vendor shape must never be
        # treated as a secret, no matter how it looks; an unloaded known
        # vendor shape must still redact.
        prose = (
            "randomplainword appears here unexplained. "
            "token ghp_unloadedvendorshape1234567890 appeared in content."
        )
        path = os.path.join(self._tmp.name, "unlabelled.md")
        srv.save_private_record_text(path, prose)
        with open(path, encoding="utf-8") as handle:
            written = handle.read()
        self.assertIn("randomplainword appears here unexplained.", written)
        self.assertNotIn("ghp_unloadedvendorshape1234567890", written)
        self.assertIn("<redacted>", written)


class CamelCaseCredentialNamesAreRecognized(SecretCandidatePolicyBase):
    def test_snake_and_camel_case_credential_names_match_and_tokenizers_survives(self):
        # FOCUSED PYTHON PROOF item 4.
        pairs = [
            ("access_token", "accessToken"),
            ("refresh_token", "refreshToken"),
            ("client_secret", "clientSecret"),
            ("api_key", "apiKey"),
        ]
        for snake, camel in pairs:
            self.assertTrue(srv._debug_log_key_is_credential_labelled(snake))
            self.assertTrue(srv._debug_log_key_is_credential_labelled(camel))
        self.assertFalse(
            srv._debug_log_key_is_credential_labelled("TOKENIZERS_PARALLELISM")
        )

        self._set_env("TOKENIZERS_PARALLELISM", "false")
        session = {
            "id": "policy-session-1",
            "title": "Example session",
            "content": "This was a false start; retain false as ordinary prose.",
        }
        srv.save_session(session)
        with open(srv.session_path("policy-session-1"), encoding="utf-8") as handle:
            saved = json.load(handle)
        self.assertEqual(
            saved["content"],
            "This was a false start; retain false as ordinary prose.",
        )


class StructuralLeavesSurviveNestedRecords(SecretCandidatePolicyBase):
    def test_structural_fields_stay_exact_while_display_copies_redact(self):
        credential = "structural-test-credential-999"
        self._write_keys_store([{"service": "X", "name": "Y", "value": credential}])
        original = {
            "id": f"session-{credential}",
            "cwd": f"/home/user/{credential}/project",
            "project_root": f"/home/user/{credential}/project",
            "project_name": credential,
            "attachments": [f"/home/user/{credential}/file.txt"],
            "nested": {"file_path": f"/home/user/{credential}/inner.txt"},
            "title": f"Session about {credential}",
            "preview": f"Preview mentioning {credential}",
            "prompt": f"Prompt with {credential} inside",
            "content": f"Content containing {credential} here",
        }
        snapshot = json.loads(json.dumps(original))

        redacted = srv.redact_known_credentials(original)

        self.assertEqual(redacted["id"], original["id"])
        self.assertEqual(redacted["cwd"], original["cwd"])
        self.assertEqual(redacted["project_root"], original["project_root"])
        self.assertEqual(redacted["project_name"], original["project_name"])
        self.assertEqual(redacted["attachments"], original["attachments"])
        self.assertEqual(
            redacted["nested"]["file_path"], original["nested"]["file_path"]
        )

        for display_key in ("title", "preview", "prompt", "content"):
            self.assertNotIn(credential, redacted[display_key])
            self.assertIn("<redacted>", redacted[display_key])

        self.assertEqual(original, snapshot)

    def test_structured_records_nested_under_a_structural_field_still_scrub_content(
        self,
    ):
        # FOCUSED PYTHON PROOF item 5: files/attachments carry structured
        # records, not scalar leaves -- their own path/id/name children
        # must stay exact while their content/preview children still
        # redact. Scalar structural lists (a plain list of path strings)
        # remain exact as before.
        credential = "nested-record-credential-888"
        self._write_keys_store([{"service": "X", "name": "Y", "value": credential}])
        original = {
            "files": [
                {
                    "path": f"/tmp/{credential}/a.txt",
                    "name": f"{credential}.txt",
                    "content": f"body mentions {credential} here",
                }
            ],
            "attachments": [
                {
                    "id": f"attachment-{credential}",
                    "path": f"/tmp/{credential}/b.txt",
                    "preview": f"preview mentions {credential} here",
                },
                f"/tmp/{credential}/plain-path.txt",
            ],
        }
        snapshot = json.loads(json.dumps(original))

        redacted = srv.redact_known_credentials(original)

        file_record = redacted["files"][0]
        self.assertEqual(file_record["path"], original["files"][0]["path"])
        self.assertEqual(file_record["name"], original["files"][0]["name"])
        self.assertNotIn(credential, file_record["content"])
        self.assertIn("<redacted>", file_record["content"])

        attachment_record = redacted["attachments"][0]
        self.assertEqual(attachment_record["id"], original["attachments"][0]["id"])
        self.assertEqual(
            attachment_record["path"], original["attachments"][0]["path"]
        )
        self.assertNotIn(credential, attachment_record["preview"])
        self.assertIn("<redacted>", attachment_record["preview"])

        self.assertEqual(redacted["attachments"][1], original["attachments"][1])
        self.assertEqual(original, snapshot)


class ProjectRegistryRoutesThroughThePrivateBoundary(SecretCandidatePolicyBase):
    def test_registry_display_copies_redact_while_structure_stays_exact(self):
        credential = "registry-credential-value-777"
        self._write_keys_store([{"service": "Z", "name": "W", "value": credential}])
        project_root = Path(self._tmp.name) / f"Project-{credential}"
        project_root.mkdir()

        session = {
            "id": "registry-session-1",
            "agent": "codex",
            "title": f"Handoff about {credential}",
        }
        registry_path = srv.ensure_project_registry(
            str(project_root),
            session=session,
            agent_key="codex",
            title=f"Handoff about {credential}",
        )
        self.addCleanup(lambda: shutil.rmtree(project_root, ignore_errors=True))

        self.assertTrue(registry_path and os.path.isfile(registry_path))
        with open(registry_path, encoding="utf-8") as handle:
            registry = json.load(handle)

        self.assertEqual(registry["root"], str(project_root))
        self.assertIn(credential, registry["root"])
        self.assertEqual(
            registry["clients"]["codex"]["last_session_id"], "registry-session-1"
        )

        self.assertNotIn(credential, registry["display_name"])
        for alias in registry["aliases"]:
            self.assertNotIn(credential, alias)
        self.assertNotIn(credential, registry["clients"]["codex"]["last_title"])
        self.assertIn("<redacted>", registry["clients"]["codex"]["last_title"])

    def test_remember_project_marker_write_redacts_display_copies_too(self):
        # BUILD 21: ensure_project_registry() is not the only writer for
        # .crews/project.json -- the project create/open path
        # goes through commands._remember_project() ->
        # commands._write_project_marker(), a second writer that must also
        # route through the private JSON boundary. Must fail against
        # 3befa1c because that writer still called raw save_json().
        credential = "marker-credential-value-555"
        self._write_keys_store([{"service": "M", "name": "N", "value": credential}])
        project_root = Path(self._tmp.name) / "marker-project"
        project_root.mkdir()

        project = srv.commands._remember_project(
            srv, str(project_root), name=f"Project about {credential}"
        )
        self.addCleanup(lambda: shutil.rmtree(project_root, ignore_errors=True))

        # The live in-memory object keeps the real name/root/id.
        self.assertEqual(project["root"], str(project_root))
        self.assertEqual(project["name"], f"Project about {credential}")

        marker_path = project_root / srv.PROJECT_REGISTRY_DIRNAME / srv.PROJECT_REGISTRY_FILENAME
        self.assertTrue(marker_path.is_file())
        with open(marker_path, encoding="utf-8") as handle:
            marker = json.load(handle)

        # Structural identity on disk stays exact and usable.
        self.assertEqual(marker["root"], str(project_root))
        self.assertEqual(marker["project_id"], project["project_id"])
        self.assertEqual(marker["state_file"], srv.project_state_path(str(project_root)))

        # The display copy never carries the credential.
        self.assertNotIn(credential, marker["display_name"])
        self.assertIn("<redacted>", marker["display_name"])
        for alias in marker["aliases"]:
            self.assertNotIn(credential, alias)


class KeysPayloadCarriesADerivedCredibilityFlag(SecretCandidatePolicyBase):
    def test_ui_keys_payload_marks_credibility_without_touching_the_stored_schema(
        self,
    ):
        # FOCUSED PYTHON PROOF item 6.
        self._write_keys_store(
            [
                {"service": "A", "name": "Implausible", "value": "cat"},
                {
                    "service": "B",
                    "name": "Credible",
                    "value": "a-genuinely-long-credential-value-123",
                },
            ]
        )
        srv.ui_write_keys_entries(srv.ui_read_keys_entries())
        payload = srv.ui_keys_payload()
        by_name = {entry["name"]: entry for entry in payload["keys"]}
        self.assertFalse(by_name["Implausible"]["looks_like_key"])
        self.assertTrue(by_name["Credible"]["looks_like_key"])

        with open(srv.KEYS_EXPORT_FILE, encoding="utf-8") as handle:
            markdown = handle.read()
        self.assertNotIn("looks_like_key", markdown)

        with open(srv.KEYS_STORE_FILE, encoding="utf-8") as handle:
            stored = json.load(handle)
        for entry in stored["keys"]:
            self.assertNotIn("looks_like_key", entry)

        # ui_keys_payload() itself never writes the export file; assert the
        # on-disk store still parses with exactly its original two fields.
        self.assertEqual(set(stored["keys"][0].keys()), {"service", "name", "value"})
        self.assertEqual(set(stored["keys"][1].keys()), {"service", "name", "value"})


if __name__ == "__main__":
    unittest.main()
