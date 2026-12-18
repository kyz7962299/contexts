import os
from pathlib import Path
import tempfile
import unittest

from contexts_core import collector, store, workspace_index


class WorkspaceBadCaseTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = store.resolve_home(str(Path(tmp.name) / "home"))
        self.ws = Path(tmp.name).resolve() / "workspace"
        self.ws.mkdir()

    def test_hand_edit_updates_index_and_map_score_at_line_limit(self) -> None:
        path = self.ws / "PROJECT_MAP.md"
        index = self.ws / ".contexts/INDEX.md"
        path.write_text("# Project Map\n## 背景\nBuild 21\n", encoding="utf-8")
        task = store.create_task(self.home, title="Map", workspace_path=str(self.ws), auto_index=True)
        collector.set_map(self.home, task["id"], "Old summary", [])
        self.assertIn("Old summary", index.read_text())

        lines = ["# Map", "## 背景", "Build 21", "## 当前目标", "Current deliverable", "## 历程"]
        lines.extend(f"- Build {i}" for i in range(144))
        scores = []
        for oversized in (False, True):
            path.write_text("\n".join(lines) + "\n", encoding="utf-8")
            # Ensure the hand edit follows both the collect and the last managed index write.
            modified = index.stat().st_mtime_ns + 1_000_000
            os.utime(path, ns=(modified, modified))
            snapshot = store.build_snapshot(self.home, refresh_map_indexes=True)["tasks"][0]
            health = snapshot["workspace_health"]
            self.assertIs(health["project_map_oversized"], oversized)
            self.assertEqual(snapshot["workspace_map"]["current_summary"], "Current deliverable")
            self.assertIn("Current deliverable", index.read_text())
            self.assertNotIn("Old summary", index.read_text())
            scores.append(health["score"])
            lines.append("- Extra build")
        self.assertLess(scores[1], scores[0])

    def test_discovery_skips_bundled_assets_but_keeps_business_documents(self) -> None:
        for rel in ("app/Resources/ProviderIcons/brand.pdf", "app/Resources/Sounds/beep.wav",
                    "design/Tokens.xcassets/check.pdf", "Resources/business_plan.pdf"):
            p = self.ws / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.touch()
        self.assertEqual(workspace_index.discover_workspace_documents(self.ws), [self.ws / "Resources/business_plan.pdf"])

    def test_workspace_named_app_keeps_top_level_resources(self) -> None:
        root = self.ws / "app"
        doc = root / "Resources/business_plan.pdf"
        doc.parent.mkdir(parents=True)
        doc.touch()
        self.assertEqual(workspace_index.discover_workspace_documents(root), [doc])

    def test_refresh_removes_only_known_automatic_links(self) -> None:
        task = store.create_task(self.home, title="Assets", workspace_path=str(self.ws), auto_index=True)
        scope = task["id"]
        icons = self.ws / "app/Resources/ProviderIcons"
        icons.mkdir(parents=True)
        auto, star, manual, legacy = [icons / f"{name}.pdf" for name in ("legacyauto", "keepstar", "keepmanual", "keepold")]
        for path in (auto, star, manual, legacy):
            path.write_bytes(b"%PDF-1.4\n")
        store.add_path_items(self.home, scope, [str(auto), str(star)], added_via="workspace_scan")
        store.add_path_items(self.home, scope, [str(legacy)])  # v0.1.0 ctxs add
        store.add_path_items(self.home, scope, [str(manual)], added_via="manual_drop")
        store.toggle_material_star(self.home, canonical_key=str(star), starred=True)
        vault = self.ws / ".contexts/materials"
        self.assertIn(auto, {p.resolve() for p in vault.rglob("*") if p.is_symlink()})
        self.assertTrue(store.search_contexts(self.home, "legacyauto", scope=scope))

        store.sync_workspace_index(self.home, scope, refresh_existing=True)
        items = store.load_state(self.home)["tasks"][0]["items"]
        self.assertEqual({Path(i["path"]) for i in items}, {star, manual, legacy})
        self.assertEqual({p.resolve() for p in vault.rglob("*") if p.is_symlink()}, {star, manual, legacy})
        self.assertTrue(store.search_contexts(self.home, "keepold", scope=scope))
        self.assertTrue((vault / "starred" / star.name).is_symlink())
        self.assertFalse(store.search_contexts(self.home, "legacyauto", scope=scope))
        self.assertTrue(store.search_contexts(self.home, "keepmanual", scope=scope))
        self.assertTrue(store.search_contexts(self.home, "keepstar", scope=scope))
        self.assertEqual(auto.read_bytes(), b"%PDF-1.4\n")
