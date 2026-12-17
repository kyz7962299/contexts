"""Modular ASR conversion port and lightweight local sherpa-onnx transcription."""
from __future__ import annotations

import array
import json
import math
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import wave


class ASRError(RuntimeError):
    """User-safe ASR failure."""


ASR_MODEL_SPECS = [
    {
        "id": "sense-voice-int8",
        "name": "SenseVoice INT8 (zh / en / yue)",
        "size_bytes": 165_783_878,
        "archive_name": "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2",
        "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2",
        "kind": "sense_voice",
        "recommended": True,
    },
    {
        "id": "whisper-tiny",
        "name": "Whisper Tiny (Multilingual)",
        "size_bytes": 116_204_861,
        "archive_name": "sherpa-onnx-whisper-tiny.tar.bz2",
        "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2",
        "kind": "whisper",
        "recommended": False,
    },
    {
        "id": "whisper-base",
        "name": "Whisper Base (Multilingual)",
        "size_bytes": 207_557_382,
        "archive_name": "sherpa-onnx-whisper-base.tar.bz2",
        "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-base.tar.bz2",
        "kind": "whisper",
        "recommended": False,
    },
]

ASR_RUNTIME_ARCHIVE = {
    "filename": "sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts.tar.bz2",
    "bytes": 20_241_643,
    "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.3/sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts.tar.bz2",
}


def asr_root() -> Path:
    override = os.environ.get("CONTEXTS_ASR_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    return Path.home() / "Library" / "Application Support" / "Contexts" / "ASR"


def _find_runtime_binary(root: Path) -> tuple[Path | None, Path | None]:
    rt = root / "Runtime"
    if rt.is_dir():
        for cand in [rt / "bin" / "sherpa-onnx-offline", *rt.rglob("sherpa-onnx-offline")]:
            if cand.is_file() and os.access(cand, os.X_OK):
                lib_dir = cand.parent.parent / "lib"
                return cand, (lib_dir if lib_dir.is_dir() else cand.parent)
    sys_bin = shutil.which("sherpa-onnx-offline")
    if sys_bin:
        p = Path(sys_bin)
        return p, p.parent.parent / "lib"
    return None, None


def _find_model_files(root: Path, model_id: str) -> dict | None:
    model_dir = root / "Models" / model_id
    if not model_dir.is_dir():
        return None
    onnx_files = sorted(model_dir.rglob("*.onnx"))
    tokens_files = sorted(model_dir.rglob("*tokens.txt"))
    if not onnx_files or not tokens_files:
        return None
    tokens = tokens_files[0]
    if model_id.startswith("sense-voice"):
        model_onnx = next((p for p in onnx_files if "int8" in p.name or p.name == "model.onnx"), onnx_files[0])
        return {"kind": "sense_voice", "model": model_onnx, "tokens": tokens}
    encoder = next((p for p in onnx_files if "encoder" in p.name and "int8" in p.name), None) or next(
        (p for p in onnx_files if "encoder" in p.name), None
    )
    decoder = next((p for p in onnx_files if "decoder" in p.name and "int8" in p.name), None) or next(
        (p for p in onnx_files if "decoder" in p.name), None
    )
    if not encoder or not decoder:
        return None
    return {"kind": "whisper", "encoder": encoder, "decoder": decoder, "tokens": tokens}


def asr_status(settings: dict) -> dict:
    root = asr_root()
    binary, lib_dir = _find_runtime_binary(root)
    installed_models = [spec["id"] for spec in ASR_MODEL_SPECS if _find_model_files(root, spec["id"]) is not None]
    asr_cfg = settings.get("asr") if isinstance(settings.get("asr"), dict) else {}
    mode = str(asr_cfg.get("mode") or "builtin_local")
    selected_model = str(asr_cfg.get("local_model") or "sense-voice-int8")
    custom_cmd = str(asr_cfg.get("custom_command") or "")
    ready = False
    if mode == "builtin_local":
        ready = binary is not None and selected_model in installed_models
    elif mode == "custom_command":
        ready = bool(custom_cmd.strip())
    return {
        "mode": mode,
        "local_model": selected_model,
        "custom_command": custom_cmd,
        "runtime_ready": binary is not None,
        "runtime_path": str(binary) if binary else "",
        "installed_models": installed_models,
        "ready": ready,
        "asr_dir": str(root),
    }


def _format_ts(seconds: float) -> str:
    total = max(0, int(round(seconds)))
    m, s = divmod(total, 60)
    h, m = divmod(m, 60)
    if h > 0:
        return f"{h:02d}:{m:02d}:{s:02d}"
    return f"{m:02d}:{s:02d}"


def convert_to_wav_16k(src_audio: Path, dst_wav: Path) -> None:
    if Path("/usr/bin/afconvert").is_file():
        proc = subprocess.run(
            ["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(src_audio), str(dst_wav)],
            capture_output=True,
            text=True,
            timeout=120,
            check=False,
        )
        if proc.returncode == 0 and dst_wav.is_file() and dst_wav.stat().st_size > 44:
            return
    ffmpeg = shutil.which("ffmpeg") or ("/opt/homebrew/bin/ffmpeg" if Path("/opt/homebrew/bin/ffmpeg").is_file() else "")
    if ffmpeg:
        proc = subprocess.run(
            [ffmpeg, "-y", "-i", str(src_audio), "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", str(dst_wav)],
            capture_output=True,
            text=True,
            timeout=120,
            check=False,
        )
        if proc.returncode == 0 and dst_wav.is_file() and dst_wav.stat().st_size > 44:
            return
    raise ASRError("Could not convert audio to 16kHz WAV using afconvert or ffmpeg")


def _chunk_wav_energy(wav_path: Path, out_dir: Path, max_chunk_sec: float = 24.0) -> list[tuple[float, Path]]:
    """Split a 16kHz mono PCM WAV into <=24s chunks at quiet energy boundaries."""
    with wave.open(str(wav_path), "rb") as wf:
        rate = wf.getframerate()
        channels = wf.getnchannels()
        width = wf.getsampwidth()
        nframes = wf.getnframes()
        raw = wf.readframes(nframes)

    if rate <= 0 or width != 2 or channels != 1 or nframes == 0:
        return [(0.0, wav_path)]

    duration = nframes / float(rate)
    if duration <= max_chunk_sec:
        return [(0.0, wav_path)]

    samples = array.array("h")
    samples.frombytes(raw)
    step = int(rate * 0.25)  # 250ms energy window
    energies: list[float] = []
    for pos in range(0, len(samples), step):
        window = samples[pos: pos + step]
        if not window:
            break
        rms = math.sqrt(sum(x * x for x in window) / len(window))
        energies.append(rms)

    chunks: list[tuple[float, Path]] = []
    start_sample = 0
    total_samples = len(samples)
    max_samples = int(max_chunk_sec * rate)
    min_samples = int(12.0 * rate)

    idx = 0
    while start_sample < total_samples:
        remaining = total_samples - start_sample
        if remaining <= max_samples:
            end_sample = total_samples
        else:
            search_lo = (start_sample + min_samples) // step
            search_hi = min(len(energies) - 1, (start_sample + max_samples) // step)
            if search_hi > search_lo:
                best_win = min(range(search_lo, search_hi + 1), key=lambda w: energies[w])
                end_sample = min(total_samples, (best_win + 1) * step)
            else:
                end_sample = min(total_samples, start_sample + max_samples)
        chunk_file = out_dir / f"chunk_{idx:04d}.wav"
        with wave.open(str(chunk_file), "wb") as out_wf:
            out_wf.setnchannels(1)
            out_wf.setsampwidth(2)
            out_wf.setframerate(rate)
            out_wf.writeframes(samples[start_sample:end_sample].tobytes())
        chunks.append((start_sample / float(rate), chunk_file))
        start_sample = end_sample
        idx += 1

    return chunks


def _parse_sherpa_output(stdout: str, stderr: str) -> str:
    combined = (stdout or "") + "\n" + (stderr or "")
    lines = [ln.strip() for ln in combined.splitlines() if ln.strip()]
    # sherpa-onnx-offline prints JSON object {"text": "..."} or plain text lines after model logs
    for ln in reversed(lines):
        if ln.startswith("{") and ln.endswith("}"):
            try:
                obj = json.loads(ln)
                if isinstance(obj, dict) and isinstance(obj.get("text"), str):
                    return obj["text"].strip()
            except ValueError:
                pass
    clean_lines = [
        ln for ln in lines
        if not ln.startswith(("/", "num_threads", "Creating ", "Elapsed ", "Real time", "Done!", "Started"))
        and "sherpa-onnx" not in ln.lower()
        and not re.match(r"^[IWEF]\d{4}\s", ln)
    ]
    return " ".join(clean_lines).strip()


def _run_sherpa_chunk(binary: Path, lib_dir: Path | None, model_files: dict, wav_file: Path) -> str:
    cmd = [str(binary), f"--tokens={model_files['tokens']}", "--num-threads=4"]
    if model_files["kind"] == "sense_voice":
        cmd.extend([
            f"--sense-voice-model={model_files['model']}",
            "--sense-voice-use-itn=1",
            "--sense-voice-language=auto",
        ])
    else:
        cmd.extend([
            f"--whisper-encoder={model_files['encoder']}",
            f"--whisper-decoder={model_files['decoder']}",
        ])
    cmd.append(str(wav_file))

    env = os.environ.copy()
    if lib_dir and lib_dir.is_dir():
        existing = env.get("DYLD_LIBRARY_PATH", "")
        env["DYLD_LIBRARY_PATH"] = f"{lib_dir}:{existing}" if existing else str(lib_dir)

    proc = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=180, check=False)
    if proc.returncode != 0:
        raise ASRError(f"Local ASR engine failed (exit {proc.returncode}): {proc.stderr.strip()[:200]}")
    return _parse_sherpa_output(proc.stdout, proc.stderr)


def _run_custom_command(template: str, audio_path: Path, output_txt_path: Path) -> str:
    parts = shlex.split(template)
    if not parts:
        raise ASRError("Custom ASR command is empty")
    replaced = []
    has_in = False
    has_out = False
    for token in parts:
        if "{input}" in token:
            has_in = True
            token = token.replace("{input}", str(audio_path))
        if "{output_txt}" in token:
            has_out = True
            token = token.replace("{output_txt}", str(output_txt_path))
        replaced.append(token)
    if not has_in:
        replaced.append(str(audio_path))
    if not has_out:
        replaced.append(str(output_txt_path))

    proc = subprocess.run(replaced, capture_output=True, text=True, timeout=600, check=False)
    if proc.returncode != 0:
        raise ASRError(f"Custom ASR command failed (exit {proc.returncode}): {(proc.stderr or proc.stdout).strip()[:200]}")
    if output_txt_path.is_file():
        return output_txt_path.read_text(encoding="utf-8", errors="replace").strip()
    if proc.stdout.strip():
        output_txt_path.write_text(proc.stdout.strip() + "\n", encoding="utf-8")
        return proc.stdout.strip()
    raise ASRError("Custom ASR command did not produce output text")


def transcribe_audio_to_txt(audio_path: Path, output_txt_path: Path, settings: dict) -> dict:
    """Transcribe mp3/m4a/wav/aac to a timestamped UTF-8 .txt transcript."""
    if not audio_path.is_file():
        raise ASRError(f"Audio file not found: {audio_path}")

    asr_cfg = settings.get("asr") if isinstance(settings.get("asr"), dict) else {}
    mode = str(asr_cfg.get("mode") or "builtin_local")
    output_txt_path.parent.mkdir(parents=True, exist_ok=True)

    if mode == "disabled":
        raise ASRError("ASR transcription is currently disabled in Settings -> ASR")

    if mode == "custom_command":
        cmd = str(asr_cfg.get("custom_command") or "").strip()
        text = _run_custom_command(cmd, audio_path, output_txt_path)
        return {"ok": True, "transcript_path": str(output_txt_path), "text": text, "engine": "custom_command"}

    root = asr_root()
    binary, lib_dir = _find_runtime_binary(root)
    if not binary:
        raise ASRError("Local ASR runtime is not installed yet. Download a lightweight ASR model in Settings or Reader.")
    model_id = str(asr_cfg.get("local_model") or "sense-voice-int8")
    model_files = _find_model_files(root, model_id)
    if not model_files:
        raise ASRError(f"Local ASR model '{model_id}' is not installed yet.")

    with tempfile.TemporaryDirectory(prefix="contexts-asr-") as tmp:
        tmp_dir = Path(tmp)
        wav_16k = tmp_dir / "audio_16k.wav"
        convert_to_wav_16k(audio_path, wav_16k)
        chunks = _chunk_wav_energy(wav_16k, tmp_dir)
        lines: list[str] = []
        for start_sec, chunk_wav in chunks:
            utterance = _run_sherpa_chunk(binary, lib_dir, model_files, chunk_wav).strip()
            if utterance:
                lines.append(f"[{_format_ts(start_sec)}] {utterance}")

    full_text = "\n".join(lines).strip()
    if not full_text:
        full_text = "[00:00] (No speech detected)"
    output_txt_path.write_text(full_text + "\n", encoding="utf-8")
    return {
        "ok": True,
        "transcript_path": str(output_txt_path),
        "text": full_text,
        "engine": model_id,
    }
