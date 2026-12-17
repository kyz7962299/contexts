import math
import struct
import subprocess
import tempfile
import unittest
import wave
import zipfile
from pathlib import Path

from contexts_core import asr_engine
from contexts_core import denoiser
from contexts_core import store


def _write_minimal_docx(path: Path) -> None:
    doc_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:body>'
        '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Meeting Notes</w:t></w:r></w:p>'
        '<w:p><w:r><w:t>Exact client quote remains verbatim.</w:t></w:r></w:p>'
        '<w:tbl>'
        '<w:tr><w:tc><w:p><w:r><w:t>Channel</w:t></w:r></w:p></w:tc>'
        '<w:tc><w:p><w:r><w:t>CPA</w:t></w:r></w:p></w:tc></w:tr>'
        '<w:tr><w:tc><w:p><w:r><w:t>Search</w:t></w:r></w:p></w:tc>'
        '<w:tc><w:p><w:r><w:t>12.4</w:t></w:r></w:p></w:tc></w:tr>'
        '</w:tbl>'
        '</w:body></w:document>'
    )
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("word/document.xml", doc_xml)


def _write_minimal_pdf(path: Path) -> None:
    # Minimal valid 1-page PDF with embedded ASCII text
    stream_body = b"BT /F1 14 Tf 72 720 Td (Hello Verbatim PDF) Tj ET"
    objects = [
        b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n",
        b"2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n",
        b"3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >> endobj\n",
        f"4 0 obj << /Length {len(stream_body)} >> stream\n".encode() + stream_body + b"\nendstream endobj\n",
        b"5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n",
    ]
    buf = bytearray(b"%PDF-1.4\n")
    offsets = []
    for obj in objects:
        offsets.append(len(buf))
        buf.extend(obj)
    xref_pos = len(buf)
    buf.extend(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode())
    for off in offsets:
        buf.extend(f"{off:010d} 00000 n \n".encode())
    buf.extend(f"trailer << /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode())
    path.write_bytes(bytes(buf))


def _write_test_m4a(path: Path) -> None:
    wav_path = path.with_suffix(".wav")
    rate = 16000
    nframes = rate // 2
    samples = [int(1200 * math.sin(2 * math.pi * 440 * i / rate)) for i in range(nframes)]
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(rate)
        wf.writeframes(struct.pack("<" + "h" * len(samples), *samples))
    subprocess.run(
        ["/usr/bin/afconvert", "-f", "m4af", "-d", "aac", str(wav_path), str(path)],
        check=True,
        capture_output=True,
    )
    wav_path.unlink()


class SpecializedTypesAndASRTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = store.resolve_home(str(self.root / "home"))
        self.files = self.root / "files"
        self.files.mkdir()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_md_docx_pdf_txt_extractors(self) -> None:
        md = self.files / "notes.md"
        md.write_text("---\ntitle: Spec\n---\n# Architecture\nKeep raw words.\n## Details\nLine two.\n", encoding="utf-8")
        docx = self.files / "report.docx"
        _write_minimal_docx(docx)
        pdf = self.files / "paper.pdf"
        _write_minimal_pdf(pdf)
        txt = self.files / "gbk.txt"
        txt.write_bytes("[00:12] 中文测试原话\n".encode("gb18030"))

        task = store.create_task(self.home, title="Formats")
        added = store.add_path_items(self.home, task["id"], [str(md), str(docx), str(pdf), str(txt)])
        self.assertEqual(len(added), 4)
        by_name = {it["title"]: it for it in added}

        md_payload = store.read_item_payload(self.home, task["id"], by_name["notes.md"]["id"])
        self.assertEqual(md_payload["format"], "md")
        self.assertEqual(len(md_payload["headings"]), 2)
        self.assertEqual(md_payload["headings"][0]["title"], "Architecture")

        docx_payload = store.read_item_payload(self.home, task["id"], by_name["report.docx"]["id"])
        self.assertEqual(docx_payload["format"], "docx")
        self.assertEqual(docx_payload["docx_blocks"][2]["kind"], "table")
        self.assertEqual(docx_payload["docx_blocks"][2]["rows"][1], ["Search", "12.4"])

        pdf_payload = store.read_item_payload(self.home, task["id"], by_name["paper.pdf"]["id"])
        self.assertEqual(pdf_payload["format"], "pdf")
        self.assertEqual(pdf_payload["page_count"], 1)
        self.assertIn("Hello Verbatim PDF", pdf_payload["verbatim_text"])

        txt_payload = store.read_item_payload(self.home, task["id"], by_name["gbk.txt"]["id"])
        self.assertIn("中文测试原话", txt_payload["verbatim_text"])
        self.assertEqual(txt_payload["transcript_segments"][0]["start_seconds"], 12.0)

    def test_audio_reference_sidecar_and_custom_asr_port(self) -> None:
        audio = self.files / "interview.m4a"
        _write_test_m4a(audio)

        task = store.create_task(self.home, title="Interviews")
        added = store.add_path_items(self.home, task["id"], [str(audio)])
        item = added[0]
        self.assertEqual(item["kind"], "audio")
        self.assertEqual(item["format"], "m4a")
        self.assertGreater(item["audio_duration_seconds"], 0.2)

        # Configure reserved custom_command ASR extension port
        hook_script = self.root / "fake_asr.py"
        hook_script.write_text(
            "import sys\n"
            "from pathlib import Path\n"
            "Path(sys.argv[2]).write_text('[00:00] Speaker A confirmed pricing.\\n', encoding='utf-8')\n",
            encoding="utf-8",
        )
        store.update_settings(self.home, {
            "asr": {
                "mode": "custom_command",
                "custom_command": f"python3 {hook_script} {{input}} {{output_txt}}",
            }
        })

        res = store.transcribe_audio_item(self.home, task["id"], item["id"])
        self.assertTrue(res["ok"])
        transcript_path = Path(res["transcript_path"])
        self.assertTrue(transcript_path.is_file())

        # Searchable via FTS5 immediately after transcription
        hits = store.search_contexts(self.home, "confirmed pricing")
        self.assertEqual(len(hits), 1)

        reader = store.read_item_payload(self.home, task["id"], item["id"])
        self.assertEqual(len(reader["transcript_segments"]), 1)
        self.assertEqual(reader["transcript_segments"][0]["timestamp"], "00:00")

        # Export standalone .txt
        exported = self.root / "exported.txt"
        store.export_audio_transcript(self.home, task["id"], item["id"], str(exported))
        self.assertIn("Speaker A", exported.read_text(encoding="utf-8"))

        # Removing audio item cleans internal transcript but preserves original .m4a
        store.remove_item(self.home, task["id"], item["id"])
        self.assertFalse(transcript_path.exists())
        self.assertTrue(audio.exists())


if __name__ == "__main__":
    unittest.main()
