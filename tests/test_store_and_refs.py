import tempfile
import unittest
from pathlib import Path

from contexts_core import store


class StoreAndRefsTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = store.resolve_home(str(self.root / "contexts_home"))
        self.docs = self.root / "user_docs"
        self.docs.mkdir()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_pure_read_only_reference_and_deletion_detection(self) -> None:
        task = store.create_task(self.home, title="Research")
        note = self.docs / "draft.md"
        note.write_text("# Thesis\n\nOriginal verbatim line.\n", encoding="utf-8")

        added = store.add_path_items(self.home, task["id"], [str(note)])
        self.assertEqual(len(added), 1)
        # Must NOT copy referenced file into contexts_home
        self.assertEqual(list((self.home / "pastes").iterdir()), [])

        snap = store.build_snapshot(self.home)
        t_snap = snap["tasks"][0]
        self.assertEqual(t_snap["missing_count"], 0)
        self.assertTrue(t_snap["items"][0]["exists"])

        # User intentionally deletes the file on disk
        note.unlink()
        snap_after = store.build_snapshot(self.home)
        t_after = snap_after["tasks"][0]
        self.assertEqual(t_after["missing_count"], 1)
        self.assertFalse(t_after["items"][0]["exists"])

        reader = store.read_item_payload(self.home, task["id"], added[0]["id"])
        self.assertFalse(reader["exists"])

        removed = store.prune_missing_items(self.home, task["id"])
        self.assertEqual(removed, 1)
        self.assertEqual(len(store.build_snapshot(self.home)["tasks"][0]["items"]), 0)

    def test_paste_lifecycle_and_collect_policy_inheritance(self) -> None:
        store.update_settings(self.home, {"default_collect_mode": "auto"})
        t1 = store.create_task(self.home, title="Auto Inherit")
        t2 = store.create_task(self.home, title="Manual Override", collect_mode="manual")

        pasted = store.add_paste_item(self.home, t1["id"], text="First decision: ship pure local storage.")
        paste_path = Path(pasted["path"])
        self.assertTrue(paste_path.is_file())

        snap = store.build_snapshot(self.home)
        by_id = {t["id"]: t for t in snap["tasks"]}
        self.assertEqual(by_id[t1["id"]]["effective_collect_mode"], "auto")
        self.assertEqual(by_id[t2["id"]]["effective_collect_mode"], "manual")
        self.assertTrue(by_id[t1["id"]]["dirty_since_collect"])

        hits = store.search_contexts(self.home, "local storage")
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0]["item_id"], pasted["id"])

        # Removing a paste cleans its internal file
        store.remove_item(self.home, t1["id"], pasted["id"])
        self.assertFalse(paste_path.exists())

    def test_global_and_task_memories(self) -> None:
        task = store.create_task(self.home, title="Project Alpha")
        gm = store.add_memory(self.home, "global", content="Always preserve raw dialogue verbatim.", pinned=True)
        tm = store.add_memory(self.home, task["id"], content="Use SQLite FTS5 for local indexing.")

        snap = store.build_snapshot(self.home)
        self.assertEqual(len(snap["global_memories"]), 1)
        self.assertTrue(snap["global_memories"][0]["pinned"])
        self.assertEqual(snap["tasks"][0]["active_memory_count"], 1)

        hits = store.search_contexts(self.home, "SQLite FTS5")
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0]["kind"], "memory")
        self.assertEqual(hits[0]["memory_id"], tm["id"])
        store.delete_memory(self.home, "global", gm["id"])
        self.assertEqual(len(store.build_snapshot(self.home)["global_memories"]), 0)


if __name__ == "__main__":
    unittest.main()
