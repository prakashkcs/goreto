"""Generate Goreto's UI sounds: short, soft, sweet sine tones (no samples).

Usage:  python tool/gen_sfx.py assets/sfx
Writes tap, tick, open, close, toggle, like, send, pop, swipe, settle, success and
error
.wav files (mono, 44.1 kHz). Change the notes or lengths below and run again.
"""
import math, struct, sys, wave

SR = 44100
OUT = sys.argv[1]

def tone(f0, f1, dur, tau, amp=0.5, harm=0.12, attack=0.004):
    n = int(SR * dur)
    out, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = f0 * (f1 / f0) ** (t / dur)          # smooth exponential glide
        ph += 2 * math.pi * f / SR
        env = min(1.0, t / attack) * math.exp(-t / tau)
        tail = min(1.0, (n - i) / (SR * 0.006))  # 6 ms fade: no click at the end
        s = math.sin(ph) + harm * math.sin(2 * ph) + 0.04 * math.sin(3 * ph)
        out.append(amp * env * tail * s)
    return out

def mix(parts):
    total = max(int(SR * off) + len(p) for off, p in parts)
    buf = [0.0] * total
    for off, p in parts:
        o = int(SR * off)
        for i, v in enumerate(p):
            buf[o + i] += v
    return buf

def save(name, buf, peak=0.6):
    m = max(abs(v) for v in buf) or 1.0
    with wave.open(f"{OUT}/{name}.wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(32767 * peak * v / m)) for v in buf))
    print(name, round(len(buf) / SR, 3), "s")

C6, E6, G6, A6, C7 = 1046.5, 1318.5, 1568.0, 1760.0, 2093.0
save("tap",     tone(1320, 1250, 0.030, 0.008), peak=0.45)
save("tick",    tone(1760, 1700, 0.022, 0.006), peak=0.40)
save("open",    tone(880, 1175, 0.060, 0.025), peak=0.45)
save("close",   tone(1175, 880, 0.060, 0.025), peak=0.40)
save("toggle",  mix([(0, tone(C6, C6, 0.045, 0.018)), (0.035, tone(E6, E6, 0.060, 0.022))]), peak=0.45)
save("like",    mix([(0, tone(E6, E6, 0.050, 0.020)), (0.040, tone(A6, A6, 0.090, 0.035))]), peak=0.55)
save("send",    tone(700, 1600, 0.080, 0.040, harm=0.08), peak=0.50)
save("pop",     tone(520, 1100, 0.040, 0.015, harm=0.2), peak=0.55)
save("success", mix([(0, tone(C6, C6, 0.080, 0.035)), (0.060, tone(E6, E6, 0.080, 0.035)),
                     (0.120, tone(G6, G6, 0.140, 0.060)), (0.120, tone(C7, C7, 0.120, 0.045, amp=0.18))]), peak=0.55)
# Page swipe (reels, stories, tabs): a soft upward bloop with a faint sparkle.
save("swipe",   mix([(0, tone(620, 940, 0.075, 0.030, harm=0.05, attack=0.008)),
                     (0.012, tone(1240, 1880, 0.050, 0.015, amp=0.12, harm=0.0))]), peak=0.40)
# Page settled after a swipe: a short, round wooden "tot".
save("settle",  mix([(0, tone(470, 330, 0.050, 0.012, harm=0.30, attack=0.002)),
                     (0, tone(1900, 1800, 0.010, 0.002, amp=0.10, harm=0.0, attack=0.001))]), peak=0.50)
save("error",   mix([(0, tone(440, 430, 0.080, 0.040, harm=0.2)), (0.070, tone(349, 340, 0.110, 0.050, harm=0.2))]), peak=0.50)
