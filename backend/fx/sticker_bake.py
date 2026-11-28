#!/opt/goreto-fx/bin/python
"""Draw a face sticker into a reel, following the face in every frame.

Called by api/v1/api_posts.php. The app sends the sticker as a PNG "sprite"
drawn in a fixed face frame (lib/camera_fx/stickers.dart) plus where the two
eyes sit in that sprite. MediaPipe finds the eyes in the video and the sprite
is placed with the matching move/scale/rotate, so it tracks the head.

Pipeline (all parallel processes): ffmpeg decodes at a constant 30 fps (all
cores, rotation applied) -> landmarks on every 3rd frame, eye positions
interpolated in between (smooth, a third of the cost) -> sticker blended only
inside its own box -> ffmpeg encodes, applying the look / text layer (--vf,
--overlay) and keeping the original audio, in one pass.

Usage:
  sticker_bake.py --in IN.mp4 --out OUT.mp4 --sprite S.png --meta JSON
                  [--vf FILTERS] [--overlay TEXT.png]
meta: {"ax":..,"ay":..,"bx":..,"by":..}  eye A (left in the image) / eye B in sprite px
"""
import argparse
import json
import math
import os
import subprocess
import sys

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as mp_tasks
from mediapipe.tasks.python import vision

MODEL = '/opt/goreto-fx/face_landmarker.task'
FPS = 30
DETECT_W = 256          # detection runs on a small copy of the frame
DETECT_EVERY = 3        # landmarks 10x per second, interpolated between
HOLD = 2                # keep the sticker through this many missed detections


def probe_size(path):
    """Display size after the phone's rotation flag."""
    out = subprocess.run(
        ['ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
         'stream=width,height:stream_side_data=rotation', '-of', 'json', path],
        capture_output=True, text=True).stdout
    st = json.loads(out)['streams'][0]
    w, h = int(st['width']), int(st['height'])
    rot = 0
    for sd in st.get('side_data_list', []) or []:
        if 'rotation' in sd:
            rot = int(sd['rotation'])
    if abs(rot) % 180 == 90:
        w, h = h, w
    return w, h


def eye_points(lm, w, h):
    """Eye centres in pixels (left-in-image first). Iris centres when present."""
    def p(i):
        return np.array([lm[i].x * w, lm[i].y * h])
    if len(lm) > 473:
        a, b = p(468), p(473)
    else:
        a, b = (p(33) + p(133)) / 2, (p(362) + p(263)) / 2
    return (a, b) if a[0] <= b[0] else (b, a)


def similarity(src_a, src_b, dst_a, dst_b):
    """2x3 matrix mapping sprite eyes (src) onto frame eyes (dst)."""
    sv, dv = src_b - src_a, dst_b - dst_a
    s = np.linalg.norm(dv) / max(1e-6, np.linalg.norm(sv))
    ang = math.atan2(dv[1], dv[0]) - math.atan2(sv[1], sv[0])
    c, sn = math.cos(ang) * s, math.sin(ang) * s
    m = np.array([[c, -sn, 0.0], [sn, c, 0.0]])
    m[:, 2] = dst_a - m[:, :2] @ src_a
    return m


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--in', dest='inp', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--sprite', required=True)
    ap.add_argument('--meta', required=True)
    ap.add_argument('--vf', default='')
    ap.add_argument('--overlay', default='')
    a = ap.parse_args()

    meta = json.loads(a.meta)
    src_a = np.array([float(meta['ax']), float(meta['ay'])])
    src_b = np.array([float(meta['bx']), float(meta['by'])])
    sprite = cv2.imread(a.sprite, cv2.IMREAD_UNCHANGED)
    if sprite is None or sprite.ndim != 3 or sprite.shape[2] != 4:
        print('bad sprite', file=sys.stderr)
        return 2
    # Crop to the drawn pixels so warping/blending only touch the sticker box.
    ys, xs = np.nonzero(sprite[:, :, 3])
    if len(xs) == 0:
        print('empty sprite', file=sys.stderr)
        return 2
    x0, y0 = max(0, xs.min() - 2), max(0, ys.min() - 2)
    sprite = sprite[y0:ys.max() + 3, x0:xs.max() + 3]
    src_a -= (x0, y0)
    src_b -= (x0, y0)
    sh, sw = sprite.shape[:2]
    corners = np.array([[0, 0, 1], [sw, 0, 1], [0, sh, 1], [sw, sh, 1]], dtype=np.float64).T
    spr_rgb = sprite[:, :, :3]

    w0, h0 = probe_size(a.inp)
    scale = min(1.0, 720.0 / min(w0, h0))
    w, h = int(round(w0 * scale / 2) * 2), int(round(h0 * scale / 2) * 2)
    fsize = w * h * 3

    dec = subprocess.Popen(
        ['ffmpeg', '-v', 'error', '-threads', '0', '-filter_threads', '3', '-i', a.inp,
         '-vf', f'fps={FPS},scale={w}:{h}',
         '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-'],
        stdout=subprocess.PIPE, bufsize=fsize * 4)

    graph = '[0:v]' + (a.vf + ',' if a.vf else '') + 'format=yuv420p'
    cmd = ['ffmpeg', '-y', '-v', 'error', '-filter_complex_threads', '3', '-f', 'rawvideo', '-pix_fmt', 'bgr24',
           '-s', f'{w}x{h}', '-r', str(FPS), '-i', '-', '-i', a.inp]
    if a.overlay:
        cmd += ['-i', a.overlay]
        graph += '[b];[2:v][b]scale2ref=w=iw:h=ih[o][b2];[b2][o]overlay=0:0:format=auto,format=yuv420p[v]'
    else:
        graph += '[v]'
    cmd += ['-filter_complex', graph, '-map', '[v]', '-map', '1:a?', '-threads', '0',
            '-c:v', 'libx264', '-preset', 'superfast', '-crf', '24', '-maxrate', '2500k', '-bufsize', '5000k',
            '-c:a', 'aac', '-b:a', '128k', '-shortest', '-movflags', '+faststart', a.out]
    enc = subprocess.Popen(cmd, stdin=subprocess.PIPE, bufsize=fsize * 4)

    detector = vision.FaceLandmarker.create_from_options(vision.FaceLandmarkerOptions(
        base_options=mp_tasks.BaseOptions(model_asset_path=MODEL),
        running_mode=vision.RunningMode.VIDEO,
        num_faces=1,
        min_face_detection_confidence=0.4,
        min_tracking_confidence=0.4,
    ))

    def blend(img, eyes):
        m = similarity(src_a, src_b, eyes[:2], eyes[2:])
        pts = m @ corners
        bx0, by0 = max(0, int(pts[0].min())), max(0, int(pts[1].min()))
        bx1, by1 = min(w, int(math.ceil(pts[0].max())) + 1), min(h, int(math.ceil(pts[1].max())) + 1)
        if bx1 <= bx0 or by1 <= by0:
            return
        mb = m.copy()
        mb[:, 2] -= (bx0, by0)
        warped = cv2.warpAffine(sprite, mb, (bx1 - bx0, by1 - by0), flags=cv2.INTER_LINEAR,
                                borderMode=cv2.BORDER_CONSTANT, borderValue=(0, 0, 0, 0))
        al = warped[:, :, 3:4].astype(np.uint16)
        if not al.any():
            return
        roi = img[by0:by1, bx0:bx1].astype(np.uint16)
        img[by0:by1, bx0:bx1] = ((roi * (255 - al) + warped[:, :, :3].astype(np.uint16) * al + 127) // 255).astype(np.uint8)

    def detect(img, idx):
        small = cv2.cvtColor(cv2.resize(img, (DETECT_W, int(DETECT_W * h / w))), cv2.COLOR_BGR2RGB)
        res = detector.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB, data=small), int(idx * 1000 / FPS))
        if not res.face_landmarks:
            return None
        ea, eb = eye_points(res.face_landmarks[0], w, h)
        return np.concatenate([ea, eb])

    # Frames wait in `pending` until the next detection, then get eye
    # positions interpolated between the two detections.
    pending = []          # (img, index)
    prev = None           # eyes at the last detection
    misses = 0
    idx = 0
    found = 0
    total = 0

    def flush(upto_eyes):
        nonlocal pending
        n = len(pending)
        for k, (img, _) in enumerate(pending):
            eyes = None
            if prev is not None and upto_eyes is not None:
                t = (k + 1) / (n + 1) if n else 1.0
                eyes = prev + (upto_eyes - prev) * t
            elif prev is not None and misses <= HOLD:
                eyes = prev
            if eyes is not None:
                blend(img, eyes)
            enc.stdin.write(img.tobytes())
        pending = []

    while True:
        buf = dec.stdout.read(fsize)
        if len(buf) < fsize:
            break
        img = np.frombuffer(buf, np.uint8).reshape(h, w, 3).copy()
        total += 1
        if idx % DETECT_EVERY == 0:
            eyes = detect(img, idx)
            if eyes is not None:
                found += 1
                flush(eyes)
                prev = eyes if prev is None else prev + (eyes - prev) * 0.7
                misses = 0
                blend(img, prev)
            else:
                misses += 1
                flush(None)
                if prev is not None and misses <= HOLD:
                    blend(img, prev)
                elif misses > HOLD:
                    prev = None
            enc.stdin.write(img.tobytes())
        else:
            pending.append((img, idx))
        idx += 1
    flush(None)

    dec.wait()
    enc.stdin.close()
    rc = enc.wait()
    detector.close()
    print(json.dumps({'frames': total, 'detections': found, 'rc': rc}))
    return rc


if __name__ == '__main__':
    os.environ.setdefault('HOME', '/tmp')
    sys.exit(main())
