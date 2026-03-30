#!/usr/bin/env python3
import json
import os
import sys
import subprocess
import tempfile
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock
from typing import Any

from faster_whisper import WhisperModel


def env_int(name: str, fallback: int) -> int:
    raw = os.getenv(name)
    if not raw:
        return fallback
    try:
        return int(raw)
    except ValueError:
        return fallback


def compact_text(value: str) -> str:
    return " ".join(value.split()).strip()


@dataclass
class TranscribeRequest:
    video_id: str | None
    video_path: str
    language: str


class FasterWhisperRuntime:
    def __init__(self) -> None:
        self.model_name = os.getenv("QREATA_BOX_STT_MODEL", "base").strip() or "base"
        self.device = os.getenv("QREATA_BOX_STT_DEVICE", "cpu").strip() or "cpu"
        self.compute_type = os.getenv("QREATA_BOX_STT_COMPUTE_TYPE", "int8").strip() or "int8"
        self.cpu_threads = env_int("QREATA_BOX_STT_CPU_THREADS", os.cpu_count() or 4)
        self.model_download_root = os.getenv("QREATA_BOX_STT_MODEL_CACHE_DIR", "").strip() or None
        self.ffmpeg_binary = os.getenv("QREATA_BOX_FFMPEG_BIN", "ffmpeg").strip() or "ffmpeg"
        self._model: WhisperModel | None = None
        self._model_lock = Lock()

    def health_payload(self) -> dict[str, Any]:
        return {
            "ok": True,
            "service": "qreata-box-stt",
            "provider": "faster-whisper",
            "device": self.device,
            "computeType": self.compute_type,
            "model": self.model_name,
            "modelLoaded": self._model is not None,
        }

    def ensure_model(self) -> WhisperModel:
        with self._model_lock:
            if self._model is None:
                self._model = WhisperModel(
                    self.model_name,
                    device=self.device,
                    compute_type=self.compute_type,
                    cpu_threads=self.cpu_threads,
                    download_root=self.model_download_root,
                )
        return self._model

    def extract_audio(self, video_path: str) -> str:
        fd, audio_path = tempfile.mkstemp(prefix="qreata-box-stt-", suffix=".wav")
        os.close(fd)
        result = subprocess.run(
            [
                self.ffmpeg_binary,
                "-y",
                "-i",
                video_path,
                "-vn",
                "-ac",
                "1",
                "-ar",
                "16000",
                "-c:a",
                "pcm_s16le",
                audio_path,
            ],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            raise RuntimeError(result.stderr.strip() or "ffmpeg audio extraction failed")
        return audio_path

    def transcribe(self, request: TranscribeRequest) -> dict[str, Any]:
        video_path = Path(request.video_path).expanduser().resolve()
        if not video_path.exists():
            raise FileNotFoundError(f"Video file not found: {video_path}")

        audio_path = self.extract_audio(str(video_path))
        try:
            model = self.ensure_model()
            language = request.language.strip().lower()
            transcription_kwargs: dict[str, Any] = {
                "beam_size": 5,
                "vad_filter": True,
                "condition_on_previous_text": True,
                "word_timestamps": False,
            }
            if language and language != "auto":
                transcription_kwargs["language"] = language

            try:
                segments_iter, info = model.transcribe(audio_path, **transcription_kwargs)
            except ValueError as error:
                # Some faster-whisper versions can throw on silent/very short inputs when VAD yields no chunks.
                if "max() arg is an empty sequence" not in str(error):
                    raise
                retry_kwargs = {**transcription_kwargs, "vad_filter": False}
                segments_iter, info = model.transcribe(audio_path, **retry_kwargs)
            segments: list[dict[str, Any]] = []
            for segment in segments_iter:
                text = compact_text(segment.text)
                if not text:
                    continue
                segments.append(
                    {
                        "startTime": round(float(segment.start), 2),
                        "endTime": round(float(segment.end), 2),
                        "text": text,
                    }
                )

            return {
                "videoId": request.video_id,
                "language": getattr(info, "language", None) or (language if language != "auto" else "ru"),
                "durationSeconds": round(max((item["endTime"] for item in segments), default=0.0), 2),
                "provider": "faster-whisper",
                "model": self.model_name,
                "segments": segments,
            }
        finally:
            try:
                os.remove(audio_path)
            except FileNotFoundError:
                pass


runtime = FasterWhisperRuntime()


class SttRequestHandler(BaseHTTPRequestHandler):
    server_version = "QreataBoxStt/0.1"

    def _write_json(self, status_code: int, payload: dict[str, Any]) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict[str, Any]:
        content_length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(content_length) if content_length > 0 else b"{}"
        return json.loads(raw.decode("utf-8") or "{}")

    def do_GET(self) -> None:
        if self.path == "/healthz":
            self._write_json(200, runtime.health_payload())
            return

        self._write_json(404, {"error": f"Route {self.path} is not implemented."})

    def do_POST(self) -> None:
        if self.path != "/transcribe":
            self._write_json(404, {"error": f"Route {self.path} is not implemented."})
            return

        try:
            payload = self._read_json()
            video_path = str(payload.get("videoPath") or "").strip()
            if not video_path:
                self._write_json(400, {"error": "videoPath is required."})
                return

            result = runtime.transcribe(
                TranscribeRequest(
                    video_id=str(payload.get("videoId")).strip() or None,
                    video_path=video_path,
                    language=str(payload.get("language") or "auto"),
                )
            )
            self._write_json(200, result)
        except FileNotFoundError as error:
            self._write_json(404, {"error": str(error)})
        except subprocess.SubprocessError as error:
            self._write_json(500, {"error": str(error)})
        except Exception as error:  # noqa: BLE001
            self._write_json(500, {"error": str(error)})

    def log_message(self, format: str, *args: Any) -> None:
        message = format % args
        print(f"[stt] {self.address_string()} {message}")


def main() -> None:
    if "--warmup" in sys.argv:
        runtime.ensure_model()
        print(
            json.dumps(
                {
                    "service": "qreata-box-stt",
                    "status": "ready",
                    "provider": "faster-whisper",
                    "model": runtime.model_name,
                    "device": runtime.device,
                    "computeType": runtime.compute_type,
                },
                ensure_ascii=False,
                indent=2,
            )
        )
        return

    host = os.getenv("QREATA_BOX_STT_HOST", "127.0.0.1").strip() or "127.0.0.1"
    port = env_int("QREATA_BOX_STT_PORT", 8080)
    server = ThreadingHTTPServer((host, port), SttRequestHandler)
    print(
        json.dumps(
            {
                "service": "qreata-box-stt",
                "host": host,
                "port": port,
                "provider": "faster-whisper",
                "model": runtime.model_name,
                "device": runtime.device,
                "computeType": runtime.compute_type,
            },
            ensure_ascii=False,
            indent=2,
        )
    )
    server.serve_forever()


if __name__ == "__main__":
    main()
