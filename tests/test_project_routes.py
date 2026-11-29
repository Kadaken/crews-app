import sys
import tempfile
import unittest
import urllib.parse
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import crews_server as server  # noqa: E402
import commands  # noqa: E402


class _RecordingHandler:
    def __init__(self):
        self.status = None
        self.payload = None

    def _json(self, status, payload):
        self.status = status
        self.payload = payload


class ProjectRouteTests(unittest.TestCase):
    def setUp(self):
        self._tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self._tempdir.name)
        self.project = self.root / "Example Project"
        self.project.mkdir()
        self.sessions = self.root / "sessions"
        self.sessions.mkdir()

        self._old_config_file = server.CONFIG_FILE
        self._old_sess_dir = server.SESS_DIR
        self._old_discovery_bases = commands._PROJECT_DISCOVERY_BASES
        server.CONFIG_FILE = str(self.root / "config.json")
        server.SESS_DIR = str(self.sessions)
        commands._PROJECT_DISCOVERY_BASES = (str(self.root),)
        self._installed_cli_patch = mock.patch.object(
            server,
            "installed_cli_path",
            return_value="/test/bin/agent-client",
        )
        self._installed_cli_patch.start()

    def tearDown(self):
        self._installed_cli_patch.stop()
        server.CONFIG_FILE = self._old_config_file
        server.SESS_DIR = self._old_sess_dir
        commands._PROJECT_DISCOVERY_BASES = self._old_discovery_bases
        self._tempdir.cleanup()

    def _get(self, path, query=None):
        target = path
        if query:
            target += "?" + urllib.parse.urlencode(query)
        handler = _RecordingHandler()
        commands.GET_HANDLERS[path](
            handler,
            urllib.parse.urlparse(target),
            {},
        )
        return handler

    def _post(self, path, request):
        handler = _RecordingHandler()
        commands.POST_HANDLERS[path](
            handler,
            urllib.parse.urlparse(path),
            request,
        )
        return handler

    def _register_project(self):
        response = self._post(
            "/projects/create",
            {
                "root": str(self.project),
                "name": "Example Project",
            },
        )
        self.assertEqual(response.status, 200, response.payload)
        self.assertTrue(response.payload["ok"])
        return response.payload

    def _open_project_chat(self):
        response = self._post(
            "/projects/open",
            {
                "root": str(self.project),
                "name": "Example Project",
                "title": "Crews Project Route Fixture",
                "new_chat": True,
            },
        )
        self.assertEqual(response.status, 200, response.payload)
        self.assertTrue(response.payload["ok"])
        return response.payload

    def test_godot_project_file_marks_root_from_nested_directory(self):
        (self.project / "project.godot").write_text(
            '[application]\nconfig/name="Example Project"\n',
            encoding="utf-8",
        )
        nested = self.project / "scripts" / "enemies"
        nested.mkdir(parents=True)

        self.assertEqual(server.find_project_root(str(nested)), str(self.project))

    def test_project_create_and_list_routes_do_not_create_a_chat(self):
        (self.project / "project.godot").write_text("[application]\n", encoding="utf-8")

        created = self._register_project()
        project = created["project"]
        self.assertEqual(project["root"], str(self.project))
        self.assertIsNone(created["session"])
        self.assertEqual(list(self.sessions.glob("*.json")), [])

        listed = self._get("/projects")
        self.assertEqual(listed.status, 200, listed.payload)
        self.assertEqual(len(listed.payload["projects"]), 1)
        listed_project = listed.payload["projects"][0]
        self.assertEqual(listed_project["id"], project["id"])
        self.assertEqual(listed_project["name"], "Example Project")
        self.assertEqual(listed_project["root"], str(self.project))
        self.assertEqual(listed_project["chat_count"], 0)
        self.assertEqual(listed_project["latest_session"], {})

    def test_discover_offers_unregistered_project_folders_only(self):
        # Looks like a project, not registered — must be offered.
        (self.project / "project.godot").write_text("[application]\n", encoding="utf-8")
        # A plain folder with nothing project-like in it — must NOT be offered.
        (self.root / "Random Stuff").mkdir()
        # Registered project — must NOT be offered again.
        registered = self.root / "Already In"
        registered.mkdir()
        (registered / "package.json").write_text("{}\n", encoding="utf-8")
        handler = _RecordingHandler()
        commands.POST_HANDLERS["/projects/create"](
            handler,
            urllib.parse.urlparse("/projects/create"),
            {"name": "Already In", "root": str(registered)},
        )
        self.assertEqual(handler.status, 200, handler.payload)

        discovered = self._get("/projects/discover")
        self.assertEqual(discovered.status, 200, discovered.payload)
        offered = {
            item["root"]: item for item in discovered.payload["candidates"]
        }
        self.assertIn(str(self.project), offered)
        self.assertEqual(offered[str(self.project)]["evidence"], "Godot game")
        self.assertEqual(offered[str(self.project)]["name"], "Example Project")
        self.assertNotIn(str(registered), offered)
        self.assertNotIn(str(self.root / "Random Stuff"), offered)

    def test_discovered_names_are_written_for_people_not_folders(self):
        self.assertEqual(
            commands._pretty_project_name("chess-board-centering"),
            "Chess Board Centering",
        )
        self.assertEqual(
            commands._pretty_project_name("adcap_sound_mod"), "Adcap Sound Mod"
        )
        # Known acronyms stay shouted.
        self.assertEqual(
            commands._pretty_project_name("x11-monitor-capture"),
            "X11 Monitor Capture",
        )
        # A name already written for people is never rewritten.
        for already_fine in ("The Bean Farm", "codeop", "PaperKite"):
            self.assertEqual(
                commands._pretty_project_name(already_fine), already_fine
            )

    def test_only_auto_derived_names_get_repaired(self):
        self.assertTrue(
            commands._looks_auto_named("chess-board-centering", "/x/chess-board-centering")
        )
        # The owner typed this one — never touch it.
        self.assertFalse(
            commands._looks_auto_named("Chess Night", "/x/chess-board-centering")
        )
        # No separator, nothing to humanise.
        self.assertFalse(commands._looks_auto_named("codeop", "/x/codeop"))

    def test_session_only_root_is_not_a_project_until_registered(self):
        session_id = "session-only-project-root"
        server.save_session(
            {
                "id": session_id,
                "title": "Unregistered workspace chat",
                "agent": "claude",
                "backend": {"model": "opus"},
                # v4.0.x contract: only EXPLICIT project chats count toward a
                # project (the owner's "project chats live only in Projects"
                # rule). A loose chat that merely sits in the folder does not.
                "project_chat": True,
                "cwd": str(self.project),
                "project_root": str(self.project),
                "created_at": "2026-07-15T09:00:00-04:00",
                "updated_at": "2026-07-15T10:00:00-04:00",
                "turns": [],
            }
        )

        before_registration = self._get("/projects")

        self.assertEqual(before_registration.status, 200, before_registration.payload)
        self.assertEqual(before_registration.payload["projects"], [])

        self._register_project()
        after_registration = self._get("/projects")

        self.assertEqual(after_registration.status, 200, after_registration.payload)
        self.assertEqual(len(after_registration.payload["projects"]), 1)
        listed = after_registration.payload["projects"][0]
        self.assertEqual(listed["root"], str(self.project.resolve()))
        self.assertEqual(listed["chat_count"], 1)
        self.assertEqual(listed["latest_session"]["session_id"], session_id)

    def test_manual_edits_build_restore_points_and_original_is_permanent(self):
        """Worksheet #4 + restore points: each save snapshots the previous
        state; the untouched original is never pruned and reverting to it is
        idempotent (the owner can always get back)."""
        target = self.project / "notes.md"
        target.write_text("original content\n", encoding="utf-8")
        self._register_project()

        for text in ("edit one", "edit two"):
            saved = self._post(
                "/project/file/save",
                {"root": str(self.project), "path": "notes.md", "content": text},
            )
            self.assertEqual(saved.status, 200, saved.payload)
            self.assertTrue(saved.payload["revertable"])
        self.assertEqual(target.read_text(encoding="utf-8"), "edit two")

        listed = self._get(
            "/project/file/snapshots",
            {"root": str(self.project), "path": "notes.md"},
        )
        self.assertEqual(listed.status, 200, listed.payload)
        snapshots = listed.payload["snapshots"]
        self.assertGreaterEqual(len(snapshots), 1)
        # The original is present, flagged, and listed last (oldest).
        self.assertTrue(snapshots[-1]["is_original"])

        reverted = self._post(
            "/project/file/revert",
            {"root": str(self.project), "path": "notes.md", "id": "original"},
        )
        self.assertEqual(reverted.status, 200, reverted.payload)
        self.assertEqual(target.read_text(encoding="utf-8"), "original content\n")

        # Reverting again still works — the original is permanent.
        again = self._post(
            "/project/file/revert",
            {"root": str(self.project), "path": "notes.md", "id": "original"},
        )
        self.assertEqual(again.status, 200, again.payload)
        self.assertEqual(target.read_text(encoding="utf-8"), "original content\n")

    def test_diff_preview_reports_what_restoring_would_change(self):
        """'Show what changed before commit': the diff is snapshot vs the
        file as it stands now."""
        target = self.project / "notes.md"
        target.write_text("keep\nold line\n", encoding="utf-8")
        self._register_project()
        self._post(
            "/project/file/save",
            {
                "root": str(self.project),
                "path": "notes.md",
                "content": "keep\nnew line\nextra\n",
            },
        )
        diff = self._get(
            "/project/file/diff",
            {"root": str(self.project), "path": "notes.md", "id": "original"},
        )
        self.assertEqual(diff.status, 200, diff.payload)
        kinds = {row["type"] for row in diff.payload["rows"]}
        self.assertIn("del", kinds)
        self.assertIn("add", kinds)
        texts = " ".join(row["text"] for row in diff.payload["rows"])
        self.assertIn("old line", texts)
        self.assertIn("new line", texts)
        self.assertGreater(diff.payload["added"] + diff.payload["removed"], 0)

    def test_manual_edit_refuses_paths_outside_the_project(self):
        self._register_project()
        outside = self.root / "outside.md"
        outside.write_text("do not touch", encoding="utf-8")
        response = self._post(
            "/project/file/save",
            {
                "root": str(self.project),
                "path": "../outside.md",
                "content": "hacked",
            },
        )
        self.assertEqual(response.status, 400)
        self.assertEqual(outside.read_text(encoding="utf-8"), "do not touch")

    def test_registration_refuses_symlinked_metadata_before_global_mutation(self):
        external_metadata = self.root / "external-metadata"
        external_metadata.mkdir()
        external_marker = external_metadata / server.PROJECT_REGISTRY_FILENAME
        external_marker.write_text('{"external": true}\n', encoding="utf-8")
        (self.project / server.PROJECT_REGISTRY_DIRNAME).symlink_to(
            external_metadata,
            target_is_directory=True,
        )

        response = self._post(
            "/projects/create",
            {"root": str(self.project), "name": "Unsafe Project"},
        )

        self.assertEqual(response.status, 400, response.payload)
        self.assertIn("unsafe project metadata directory", response.payload["error"])
        self.assertEqual(server.load_json(server.CONFIG_FILE, {}), {})
        self.assertEqual(
            external_marker.read_text(encoding="utf-8"),
            '{"external": true}\n',
        )

    def test_registration_refuses_non_directory_metadata_before_global_mutation(self):
        metadata_path = self.project / server.PROJECT_REGISTRY_DIRNAME
        metadata_path.write_text("not a directory\n", encoding="utf-8")

        response = self._post(
            "/projects/create",
            {"root": str(self.project), "name": "Unsafe Project"},
        )

        self.assertEqual(response.status, 400, response.payload)
        self.assertIn("unsafe project metadata directory", response.payload["error"])
        self.assertEqual(server.load_json(server.CONFIG_FILE, {}), {})
        self.assertEqual(metadata_path.read_text(encoding="utf-8"), "not a directory\n")

    def test_registration_refuses_symlinked_marker_before_global_mutation(self):
        metadata_path = self.project / server.PROJECT_REGISTRY_DIRNAME
        metadata_path.mkdir()
        external_marker = self.root / "external-project.json"
        external_marker.write_text('{"external": true}\n', encoding="utf-8")
        (metadata_path / server.PROJECT_REGISTRY_FILENAME).symlink_to(external_marker)

        response = self._post(
            "/projects/create",
            {"root": str(self.project), "name": "Unsafe Project"},
        )

        self.assertEqual(response.status, 400, response.payload)
        self.assertIn("unsafe project marker", response.payload["error"])
        self.assertEqual(server.load_json(server.CONFIG_FILE, {}), {})
        self.assertEqual(
            external_marker.read_text(encoding="utf-8"),
            '{"external": true}\n',
        )

    def test_project_open_route_requires_an_explicit_new_chat(self):
        (self.project / "project.godot").write_text("[application]\n", encoding="utf-8")
        self._register_project()

        first = self._open_project_chat()
        first_session = first["session"]
        self.assertEqual(first_session["project_root"], str(self.project))
        self.assertTrue((self.sessions / f'{first_session["id"]}.json').is_file())

        selected = self._post(
            "/projects/open",
            {
                "project_id": first["project"]["id"],
                "new_chat": False,
            },
        )
        self.assertEqual(selected.status, 200, selected.payload)
        self.assertIsNone(selected.payload["session"])
        self.assertEqual(len(list(self.sessions.glob("*.json"))), 1)

        second = self._post(
            "/projects/open",
            {
                "project_id": first["project"]["id"],
                "title": "Second Crews Project Route Fixture",
                "new_chat": True,
            },
        )
        self.assertEqual(second.status, 200, second.payload)
        self.assertNotEqual(second.payload["session"]["id"], first_session["id"])
        self.assertEqual(len(list(self.sessions.glob("*.json"))), 2)

    def test_new_project_chat_preserves_a_custom_project_name(self):
        registered = self._post(
            "/projects/create",
            {
                "root": str(self.project),
                "name": "Example Project Deluxe",
            },
        )
        self.assertEqual(registered.status, 200, registered.payload)

        opened = self._post(
            "/projects/open",
            {
                "project_id": registered.payload["project"]["id"],
                "new_chat": True,
            },
        )

        self.assertEqual(opened.status, 200, opened.payload)
        self.assertEqual(opened.payload["project"]["name"], "Example Project Deluxe")
        listed = self._get("/projects")
        self.assertEqual(listed.payload["projects"][0]["name"], "Example Project Deluxe")

    def test_project_marker_merge_preserves_the_schema_and_stable_id(self):
        marker_dir = self.project / server.PROJECT_REGISTRY_DIRNAME
        marker_dir.mkdir()
        marker_path = marker_dir / server.PROJECT_REGISTRY_FILENAME
        marker = {
            "schema": 1,
            "project_id": "example-stable",
            "display_name": "Example Project",
            "root": str(self.project),
            "state_file": str(self.project / "AGENT_STATE.md"),
            "aliases": ["Neon", "NS"],
            "related_roots": [str(self.root / "related")],
            "clients": {"codex": {"last_session_id": "codex-fixture"}},
            "custom_extension": {"keep": True},
            "created_at": "2026-01-01T00:00:00-05:00",
            "updated_at": "2026-01-02T00:00:00-05:00",
        }
        server.save_json(str(marker_path), marker)

        registered = self._register_project()
        merged = server.load_json(str(marker_path), {})

        self.assertEqual(registered["project"]["id"], "example-stable")
        self.assertEqual(merged["project_id"], "example-stable")
        self.assertNotIn("id", merged)
        for key in (
            "schema",
            "state_file",
            "related_roots",
            "clients",
            "custom_extension",
            "created_at",
        ):
            with self.subTest(preserved_field=key):
                self.assertEqual(merged[key], marker[key])
        self.assertEqual(merged["aliases"][:2], marker["aliases"])

    def test_project_list_recovers_a_zero_chat_project_from_its_marker(self):
        marker_dir = self.project / server.PROJECT_REGISTRY_DIRNAME
        marker_dir.mkdir()
        server.save_json(
            str(marker_dir / server.PROJECT_REGISTRY_FILENAME),
            {
                "schema": 1,
                "project_id": "example-recovered",
                "display_name": "Recovered Example Project",
                "root": "/stale/location",
                "created_at": "2026-01-01T00:00:00-05:00",
                "updated_at": "2026-07-01T00:00:00-04:00",
            },
        )
        server.save_json(server.CONFIG_FILE, {})

        listed = self._get("/projects")

        self.assertEqual(listed.status, 200, listed.payload)
        self.assertEqual(len(listed.payload["projects"]), 1)
        recovered = listed.payload["projects"][0]
        self.assertEqual(recovered["id"], "example-recovered")
        self.assertEqual(recovered["name"], "Recovered Example Project")
        self.assertEqual(recovered["root"], str(self.project.resolve()))
        self.assertEqual(recovered["chat_count"], 0)

    def test_project_roots_and_ids_are_canonical_across_a_symlink_alias(self):
        alias = self.root / "neon-alias"
        alias.symlink_to(self.project, target_is_directory=True)

        alias_registration = self._post(
            "/projects/create",
            {"root": str(alias), "name": "Example Project"},
        )
        direct_registration = self._register_project()

        self.assertEqual(alias_registration.status, 200, alias_registration.payload)
        self.assertEqual(
            alias_registration.payload["project"]["id"],
            direct_registration["project"]["id"],
        )
        listed = self._get("/projects")
        self.assertEqual(len(listed.payload["projects"]), 1)
        self.assertEqual(
            listed.payload["projects"][0]["root"],
            str(self.project.resolve()),
        )

    def test_project_preview_rejects_an_intermediate_symlink_escape(self):
        outside = self.root / "outside"
        outside.mkdir()
        (outside / "secret.gd").write_text("extends Node\n", encoding="utf-8")
        (self.project / "outside-link").symlink_to(outside, target_is_directory=True)
        self._register_project()

        preview = self._get(
            "/project/file-preview",
            {
                "root": str(self.project),
                "path": "outside-link/secret.gd",
            },
        )

        self.assertEqual(preview.status, 400, preview.payload)
        self.assertFalse(preview.payload["ok"])
        self.assertIn("outside this project", preview.payload["error"])

    def test_zero_chat_projects_sort_by_updated_time_then_recent_order(self):
        other = self.root / "Alpha Project"
        other.mkdir()
        tied = self.root / "Beta Project"
        tied.mkdir()
        server.save_json(
            server.CONFIG_FILE,
            {
                "projects": {
                    str(self.project): {
                        "id": "neon-id",
                        "name": "Example Project",
                        "root": str(self.project),
                        "updated_at": "2026-07-01T00:00:00-04:00",
                    },
                    str(other): {
                        "id": "alpha-id",
                        "name": "Alpha Project",
                        "root": str(other),
                        "updated_at": "2026-07-02T00:00:00-04:00",
                    },
                    str(tied): {
                        "id": "beta-id",
                        "name": "Beta Project",
                        "root": str(tied),
                        "updated_at": "2026-07-02T00:00:00-04:00",
                    },
                },
                "recent_projects": [str(tied), str(other), str(self.project)],
            },
        )

        listed = self._get("/projects")

        self.assertEqual(listed.status, 200, listed.payload)
        self.assertEqual(
            [project["id"] for project in listed.payload["projects"]],
            ["beta-id", "alpha-id", "neon-id"],
        )

    def test_project_files_and_preview_routes_support_godot_sources(self):
        godot_files = {
            "Main.gd": "extends Node\n",
            "Main.tscn": "[gd_scene format=3]\n",
            "weapon.tres": "[gd_resource type=\"Resource\" format=3]\n",
            "project.godot": "[application]\nconfig/name=\"Example Project\"\n",
            "export_presets.cfg": "[preset.0]\nname=\"Linux\"\n",
            "Main.gd.uid": "uid://test-main-script\n",
            "glow.gdshader": "shader_type canvas_item;\n",
            "common.gdshaderinc": "uniform float glow_strength;\n",
            "plugin.gdextension": "[configuration]\nentry_symbol=\"init\"\n",
            "legacy.gdnlib": "[general]\nsingleton=false\n",
            "legacy.gdns": "[resource]\nresource_name=\"Legacy\"\n",
            "icon.svg.import": "[remap]\nimporter=\"texture\"\n",
        }
        for name, content in godot_files.items():
            (self.project / name).write_text(content, encoding="utf-8")

        scripts = self.project / "scripts"
        scripts.mkdir()
        (scripts / "Enemy.gd").write_text("extends Area2D\n", encoding="utf-8")
        for generated in (".godot", ".crews", "build", "dist", "node_modules"):
            directory = self.project / generated
            directory.mkdir(exist_ok=True)
            (directory / "generated.txt").write_text("ignore me\n", encoding="utf-8")

        registered = self._register_project()
        project_id = registered["project"]["id"]
        files = self._get(
            "/project/files",
            {"project_id": project_id, "max_depth": 6},
        )
        self.assertEqual(files.status, 200, files.payload)
        entries = {entry["rel_path"]: entry for entry in files.payload["entries"]}
        self.assertEqual(files.payload["root"], str(self.project))
        self.assertIn("scripts/Enemy.gd", entries)
        self.assertTrue(entries["scripts/Enemy.gd"]["is_text"])
        for name in godot_files:
            with self.subTest(tree_entry=name):
                self.assertIn(name, entries)
                self.assertTrue(entries[name]["is_text"])
        self.assertIn(".crews", entries)
        self.assertIn(".crews/project.json", entries)
        for generated in (".godot", "build", "dist", "node_modules"):
            with self.subTest(skipped_directory=generated):
                self.assertNotIn(generated, entries)
                self.assertFalse(
                    any(path.startswith(f"{generated}/") for path in entries)
                )

        for name, expected_content in godot_files.items():
            with self.subTest(preview=name):
                preview = self._get(
                    "/project/file-preview",
                    {"root": str(self.project), "path": name},
                )
                self.assertEqual(preview.status, 200, preview.payload)
                self.assertTrue(preview.payload["file"]["is_text"])
                self.assertEqual(preview.payload["content"], expected_content)
                self.assertFalse(preview.payload["truncated"])

        self.assertEqual(list(self.sessions.glob("*.json")), [])

    def test_project_files_still_accept_a_session_id(self):
        (self.project / "project.godot").write_text("[application]\n", encoding="utf-8")
        (self.project / "Player.gd").write_text("extends CharacterBody2D\n", encoding="utf-8")
        session_id = "legacy-project-session"
        server.save_session(
            {
                "id": session_id,
                "title": "Crews Session Reference Fixture",
                "agent": "claude",
                "backend": {"model": "opus"},
                "cwd": str(self.project),
                "project_root": str(self.project),
                "created_at": "2026-07-15T00:00:00-04:00",
                "updated_at": "2026-07-15T00:00:00-04:00",
                "user_created": True,
                "turns": [],
            }
        )

        files = self._get("/project/files", {"session_id": session_id})

        self.assertEqual(files.status, 200, files.payload)
        self.assertEqual(files.payload["root"], str(self.project))
        self.assertIn(
            "Player.gd",
            {entry["rel_path"] for entry in files.payload["entries"]},
        )


    def test_project_files_docs_mode_finds_a_pdf_report(self):
        (self.project / "report.pdf").write_text(
            "%PDF-1.4\nnot a real pdf body, just a discovery fixture\n",
            encoding="utf-8",
        )
        (self.project / "NOTES.md").write_text(
            "# Notes\n\nwritten words\n", encoding="utf-8"
        )
        (self.project / "main.py").write_text(
            "def main():\n    pass\n", encoding="utf-8"
        )
        (self.project / "ship.png").write_bytes(b"\x89PNG\r\n\x1a\n")

        registered = self._register_project()
        project_id = registered["project"]["id"]

        docs = self._get(
            "/project/files",
            {"project_id": project_id, "mode": "docs"},
        )
        self.assertEqual(docs.status, 200, docs.payload)
        self.assertEqual(docs.payload["mode"], "docs")
        docs_names = {entry["rel_path"] for entry in docs.payload["entries"]}
        self.assertIn(
            "report.pdf",
            docs_names,
            "a project PDF must be discoverable under Docs",
        )
        self.assertIn("NOTES.md", docs_names)
        self.assertNotIn("main.py", docs_names)
        self.assertNotIn("ship.png", docs_names)

        code = self._get(
            "/project/files",
            {"project_id": project_id, "mode": "code"},
        )
        self.assertEqual(code.status, 200, code.payload)
        code_names = {entry["rel_path"] for entry in code.payload["entries"]}
        self.assertNotIn("report.pdf", code_names)
        self.assertIn("main.py", code_names)

        images = self._get(
            "/project/files",
            {"project_id": project_id, "mode": "images"},
        )
        self.assertEqual(images.status, 200, images.payload)
        image_names = {entry["rel_path"] for entry in images.payload["entries"]}
        self.assertNotIn("report.pdf", image_names)
        self.assertIn("ship.png", image_names)

        everything = self._get(
            "/project/files",
            {"project_id": project_id, "mode": "all"},
        )
        self.assertEqual(everything.status, 200, everything.payload)
        all_names = {entry["rel_path"] for entry in everything.payload["entries"]}
        self.assertIn("report.pdf", all_names)


if __name__ == "__main__":
    unittest.main()
