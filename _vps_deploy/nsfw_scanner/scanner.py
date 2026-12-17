"""Goreto NSFW scanner.

Local HTTP service used by the PHP upload code. It listens on 127.0.0.1:8000
only and checks files that are already on the server's disk.

  GET  /health                         -> {"status":"ok","model":...,"version":...}
  POST /scan/local {"path","kind"}     -> {"status":"ok"|"rejected","reason","detections"}

kind is "image" or "video". Videos (and GIFs) are checked by sampling frames
with ffmpeg. Only files under ALLOWED_ROOT are read.
"""
import json
import os
import shutil
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from nudenet import NudeDetector

VERSION = "1.0"
HOST = "127.0.0.1"
PORT = int(os.environ.get("NSFW_PORT", "8000"))
ALLOWED_ROOT = os.path.realpath(os.environ.get("NSFW_ROOT", "/var/www/html/ekloadmin"))
VIDEO_FRAMES = int(os.environ.get("NSFW_VIDEO_FRAMES", "8"))
MAX_BYTES = 600 * 1024 * 1024

# Class -> minimum score that rejects the upload. Clear nudity only:
# swimwear, covered body parts and faces never reject.
REJECT = {
    "FEMALE_GENITALIA_EXPOSED": 0.45,
    "MALE_GENITALIA_EXPOSED": 0.45,
    "ANUS_EXPOSED": 0.45,
    "FEMALE_BREAST_EXPOSED": 0.55,
    "BUTTOCKS_EXPOSED": 0.70,
}

detector = NudeDetector()
# Limit parallel model runs so a burst of uploads can't eat every CPU.
gate = threading.BoundedSemaphore(2)


def _hits(image_path):
    with gate:
        found = detector.detect(image_path)
    out = []
    for d in found:
        cls = d.get("class", "")
        score = float(d.get("score", 0))
        if cls in REJECT and score >= REJECT[cls]:
            out.append({"class": cls, "score": round(score, 3)})
    return out


def _duration(path):
    try:
        r = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries", "format=duration",
             "-of", "default=nw=1:nk=1", path],
            capture_output=True, text=True, timeout=15)
        return max(0.0, float(r.stdout.strip() or 0))
    except Exception:
        return 0.0


def _frames(path, workdir):
    """Grab up to VIDEO_FRAMES evenly spaced frames as JPEGs."""
    dur = _duration(path)
    frames = []
    if dur <= 0:
        out = os.path.join(workdir, "f0.jpg")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-frames:v", "1",
                        "-vf", "scale='min(960,iw)':-2", out],
                       capture_output=True, timeout=20)
        return [out] if os.path.exists(out) else []
    # About one still every 5 seconds: 3 for a short clip, never more than
    # VIDEO_FRAMES. The video itself is never decoded end to end.
    n = max(3, min(VIDEO_FRAMES, int(dur // 5) + 1))
    # First the 0.5 s frame: the server makes the post thumbnail from it, and
    # it is what every grid and feed preview shows.
    times = [min(0.5, dur / 2)] + [dur * (i + 0.5) / n for i in range(n)]
    for i, t in enumerate(times):
        out = os.path.join(workdir, f"f{i}.jpg")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", f"{t:.2f}", "-i", path,
                        "-frames:v", "1", "-vf", "scale='min(960,iw)':-2", out],
                       capture_output=True, timeout=10)
        if os.path.exists(out):
            frames.append(out)
    return frames


def scan(path, kind):
    real = os.path.realpath(path)
    if not real.startswith(ALLOWED_ROOT + os.sep) or not os.path.isfile(real):
        return 400, {"status": "error", "reason": "path not allowed"}
    if os.path.getsize(real) > MAX_BYTES:
        return 200, {"status": "skipped", "reason": "too large"}

    is_gif = real.lower().endswith(".gif")
    if kind == "image" and not is_gif:
        hits = _hits(real)
        return 200, _verdict(hits, frames=1)

    workdir = tempfile.mkdtemp(prefix="nsfw_")
    try:
        frames = _frames(real, workdir)
        if not frames:
            return 200, {"status": "skipped", "reason": "no frames"}
        hits = []
        for i, f in enumerate(frames):
            for h in _hits(f):
                h["frame"] = i
                hits.append(h)
            if hits:
                break  # one clear frame is enough
        return 200, _verdict(hits, frames=len(frames))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def _verdict(hits, frames):
    if not hits:
        return {"status": "ok", "frames": frames, "detections": []}
    top = max(hits, key=lambda h: h["score"])
    return {"status": "rejected", "reason": top["class"].lower(),
            "frames": frames, "detections": hits[:10]}


class Handler(BaseHTTPRequestHandler):
    server_version = "GoretoNSFW/" + VERSION

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"status": "ok", "model": "NudeNet", "version": VERSION})
        else:
            self._send(404, {"status": "error"})

    def do_POST(self):
        if self.path != "/scan/local":
            return self._send(404, {"status": "error"})
        try:
            n = min(int(self.headers.get("Content-Length", "0")), 8192)
            req = json.loads(self.rfile.read(n) or b"{}")
            kind = req.get("kind", "image")
            if kind not in ("image", "video"):
                return self._send(400, {"status": "error", "reason": "bad kind"})
            code, body = scan(str(req.get("path", "")), kind)
            self._send(code, body)
        except Exception as e:  # never take the service down on one bad file
            self._send(500, {"status": "error", "reason": type(e).__name__})

    def log_message(self, fmt, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer.daemon_threads = True
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
