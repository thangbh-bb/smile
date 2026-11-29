# Tổng hợp tiếng chuông chùa (kiểu chuông gõ / bát chuông): các bội âm không điều hoà, ngân dài, có "rung" nhẹ.
import math, wave, struct, sys
SR = 44100
DUR = 7.0
f0 = 130.8  # nốt Đô trầm (C3): trầm, ấm như chuông chùa
# (tỉ lệ tần số, biên độ, thời gian tắt dần giây, độ lệch tạo rung Hz)
partials = [(1.0, 1.0, 5.5, 0.7), (2.76, 0.55, 3.2, 1.3), (5.40, 0.28, 2.0, 1.7),
            (8.93, 0.14, 1.1, 2.1), (13.34, 0.07, 0.6, 0.0), (0.5, 0.18, 5.5, 0.4)]
out = []
peak = 0
for i in range(int(SR * DUR)):
    t = i / SR
    attack = min(1.0, t / 0.004)
    v = 0.0
    for r, a, d, beat in partials:
        f = f0 * r
        env = a * math.exp(-t / d)
        v += env * (math.sin(2 * math.pi * f * t) + 0.6 * math.sin(2 * math.pi * (f + beat) * t)) / 1.6
    # tiếng "cốc" gõ lúc đầu
    v += 0.25 * math.exp(-t / 0.012) * math.sin(2 * math.pi * 1450 * t)
    v *= attack
    fade = min(1.0, (DUR - t) / 0.4)
    v *= fade
    out.append(v); peak = max(peak, abs(v))
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
w.writeframes(b''.join(struct.pack('<h', int(32767 * 0.9 * x / peak)) for x in out))
w.close()
