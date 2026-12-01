# Tổng hợp 5 tiếng chuông nhắc thở (tự tạo bằng code, không vướng bản quyền).
# Chạy: python3 sound/make-bells.py sound/    → sound/bell-<tên>.wav
# Mọi tiếng đều vào êm (không có tiếng "cốc" gõ), để không làm giật mình.
import math, wave, struct, sys, os, random

SR = 44100

def soft_in(t, secs):
    return 0.5 - 0.5 * math.cos(math.pi * min(1.0, t / secs))

def write(path, samples, dur):
    peak = max(abs(x) for x in samples) or 1
    n = len(samples)
    fade = int(SR * 0.4)
    w = wave.open(path, 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes(b''.join(
        struct.pack('<h', int(32767 * 0.9 * x / peak * min(1.0, (n - i) / fade)))
        for i, x in enumerate(samples)))
    w.close()

def bell(f0, partials, dur, attack):
    """Chuông: các bội âm không điều hoà tắt dần, mỗi bội âm có một bản sao lệch nhẹ tạo tiếng rung."""
    out = []
    for i in range(int(SR * dur)):
        t = i / SR
        v = 0.0
        for r, a, d, beat in partials:
            f = f0 * r
            v += a * math.exp(-t / d) * (math.sin(2 * math.pi * f * t) + 0.6 * math.sin(2 * math.pi * (f + beat) * t)) / 1.6
        out.append(v * soft_in(t, attack))
    return out

def mix(dur, notes):
    """Ghép nhiều nốt: mỗi nốt (thời điểm bắt đầu, hàm tạo mẫu theo t)."""
    out = [0.0] * int(SR * dur)
    for start, fn, length in notes:
        s0 = int(SR * start)
        for i in range(min(int(SR * length), len(out) - s0)):
            out[s0 + i] += fn(i / SR)
    return out

def temple():
    # Chuông chùa: trầm (Đô 130,8 Hz), ngân dài, tròn.
    return bell(130.8, [(1.0, 1.0, 5.5, 0.7), (2.76, 0.40, 3.2, 1.3), (5.40, 0.14, 2.0, 1.7),
                        (8.93, 0.05, 1.1, 2.1), (0.5, 0.18, 5.5, 0.4)], 7.0, 0.25)

def bowl():
    # Bát hát: tiếng "hát" nở ra chậm, rung rõ, ngân rất dài.
    return bell(220.0, [(1.0, 1.0, 7.0, 1.8), (2.71, 0.45, 4.5, 2.6), (5.15, 0.12, 2.5, 3.1),
                        (8.1, 0.03, 1.4, 0.0)], 8.0, 0.7)

def chimes():
    # Chuông gió: vài tiếng leng keng cao, nhẹ, theo âm giai ngũ cung.
    random.seed(7)
    scale = [523.3, 587.3, 659.3, 784.0, 880.0, 1046.5]
    notes = []
    t = 0.0
    for k in range(7):
        f = random.choice(scale)
        amp = 0.55 + 0.45 * random.random()
        def tone(x, f=f, amp=amp):
            return amp * soft_in(x, 0.02) * (math.exp(-x / 1.4) * math.sin(2 * math.pi * f * x)
                                             + 0.3 * math.exp(-x / 0.6) * math.sin(2 * math.pi * f * 2.76 * x))
        notes.append((t, tone, 3.0))
        t += 0.18 + 0.32 * random.random()
    return mix(5.0, notes)

def kalimba():
    # Đàn kalimba: ba nốt gảy ấm đi lên (Đô, Mi, Sol).
    notes = []
    for k, f in enumerate([261.6, 329.6, 392.0]):
        def tone(x, f=f):
            return soft_in(x, 0.012) * (math.exp(-x / 1.1) * math.sin(2 * math.pi * f * x)
                                        + 0.25 * math.exp(-x / 0.25) * math.sin(2 * math.pi * f * 5.4 * x))
        notes.append((k * 0.42, tone, 3.5))
    return mix(4.5, notes)

def tingsha():
    # Chuông Tây Tạng (tingsha): hai chuông nhỏ chạm nhau, tiếng cao trong, rung nhẹ, gõ hai lần.
    def tone(x):
        return soft_in(x, 0.03) * (math.exp(-x / 2.2) * (math.sin(2 * math.pi * 1318.5 * x) + 0.7 * math.sin(2 * math.pi * 1322.0 * x))
                                   + 0.25 * math.exp(-x / 0.9) * math.sin(2 * math.pi * 3560.0 * x))
    return mix(5.5, [(0.0, tone, 5.0), (1.2, lambda x: 0.7 * tone(x), 4.3)])

SOUNDS = {"temple": (temple, 7.0), "bowl": (bowl, 8.0), "chimes": (chimes, 5.0),
          "kalimba": (kalimba, 4.5), "tingsha": (tingsha, 5.5)}

if __name__ == "__main__":
    outdir = sys.argv[1] if len(sys.argv) > 1 else "sound"
    for name, (fn, dur) in SOUNDS.items():
        p = os.path.join(outdir, f"bell-{name}.wav")
        write(p, fn(), dur)
        print("đã tạo", p)
