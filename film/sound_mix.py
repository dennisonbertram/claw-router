"""The soundtrack: the score, cut so its two-second silence falls where the light goes out, and sounds made with numpy on top.
sound_mix.py m2.mp3 out.wav"""
import subprocess, sys, wave, numpy as np
from scipy.signal import butter, sosfilt, sosfiltfilt, fftconvolve
SR = 48000; D = 28.0; N = int(SR * D); rng = np.random.default_rng(3)
def filt(x, f, k='low', o=2): return sosfilt(butter(o, f, k, fs=SR, output='sos'), x, axis=0)
tt = lambda d: np.arange(int(SR * d)) / SR
raw = np.frombuffer(subprocess.run(['ffmpeg', '-v', 'error', '-i', sys.argv[1], '-ac', '2', '-ar', str(SR), '-f', 'f32le', '-'], capture_output=True).stdout, np.float32).reshape(-1, 2).astype(float)
i0 = int(19.985 * SR); m = raw[i0:i0 + N].copy(); m = np.vstack([m, np.zeros((N - len(m), 2))]); t = np.arange(N) / SR
low, mid = filt(m, 420, o=2), filt(m, 1500, o=2)                    # the start is heard from inside the cable
a = np.clip(t / 3, 0, 1)[:, None]; op = low * (1 - a) + mid * a; w = np.clip((t - 3.9) / .1, 0, 1)[:, None]
m = op * 1.15 * (1 - w) + m * w; g = np.ones(N); g[t < 4] = np.interp(t[t < 4], [0, .5, 3, 4], [0, .85, .85, .55]); m *= g[:, None]
dry, wet = np.zeros((N + SR * 4, 2)), np.zeros((N + SR * 4, 2))
def put(at, x, gain=1., pan=0., rev=.3):
    x = x if x.ndim == 2 else np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.3; i = max(0, int(at * SR)); n = min(len(x), len(dry) - i); dry[i:i + n] += x[:n] * gain; wet[i:i + n] += x[:n] * gain * rev
def noise(d): return rng.standard_normal(int(SR * d))
def boom(d=2.4, f0=95, f1=34): q = tt(d); return np.tanh(np.sin(2 * np.pi * np.cumsum(f1 + (f0 - f1) * np.exp(-q * 9)) / SR) * np.exp(-q * 1.9) * 1.6) + filt(noise(d), 420) * np.exp(-q * 8) * .8
def whoosh(d, up=.7, lo=250, hi=4200):
    q = tt(d); x = noise(d); e = np.where(q < d * up, (q / (d * up)) ** 2.6, np.exp(-(q - d * up) * 9)); o = np.zeros((len(q), 2)); B = [lo * (hi / lo) ** (k / 7) for k in range(8)]
    for k, f in enumerate(B): c = np.exp(-((e * 7 - k) / 1.5) ** 2); y = filt(x, [f * .75, f * 1.3], 'band', 1) * c; o[:, 0] += y * (1 - q / d); o[:, 1] += y * (q / d)
    return o * e[:, None] * 2
def crackle(d, dens=420, dec=5):
    q = tt(d); x = np.zeros(len(q)); k = rng.integers(0, len(q), int(dens * d)); x[k] = rng.normal(0, 1, len(k)) * np.exp(-q[k] * dec); x = np.tanh(filt(filt(x, 1600, 'high'), 7500) * 5) * .7; b = np.sign(np.sin(2 * np.pi * 118 * q + 3 * np.sin(2 * np.pi * 31 * q))) * np.exp(-q * dec * 1.3); return x + filt(filt(b, 700, 'high'), 6500) * .22 * (rng.random(len(q) // 960 + 1).repeat(960)[:len(q)] > .25)
def bell(f, d=2.4, b=1.): q = tt(d); return (np.sin(2 * np.pi * f * q + 1.3 * b * np.exp(-q * 6) * np.sin(2 * np.pi * f * 3.5 * q)) + .3 * np.sin(4 * np.pi * f * q)) * np.exp(-q * 3) * np.minimum(1, q / .002)
hz = lambda n: 440 * 2 ** ((n - 69) / 12)
q = tt(4.2); put(0, np.stack([filt(noise(4.2), [180, 900], 'band', 1) * np.interp(q, [0, 1, 3, 4.1], [0, .3, .4, 0]) * (1 + .5 * np.sin(2 * np.pi * v * q)) for v in (2., 2.02)], 1), .22, rev=.1)      # rushing air
for k in range(12): put(.2 + k * .25, whoosh(.28, .5, 400, 2600), .10 + .04 * (k % 2), rev=.3)                                              # light going past
q = tt(1.5); fl = np.interp(q, [0, 1.05, 1.5], [1, .5, 0]) * (np.sin(61 * (q + 2.95)) * np.sin(37 * (q + 2.95)) > -.15); f = 220 * (28 / 220) ** (q / 1.5); x = np.tanh(sum(np.sin(2 * np.pi * np.cumsum(f * h) / SR) / h for h in (1, 2, 3, 5)) * 1.4) * sosfiltfilt(butter(1, 60, fs=SR, output='sos'), fl); put(2.95, filt(x, 1800), .30, rev=.4); put(2.95, crackle(1.1, 160, 1.5), .22, .2)
put(4.0, boom(1.9, 70, 30), .55, rev=.7); q = tt(2.); put(4.0, filt(np.sin(2 * np.pi * 46.25 * q) + .5 * np.sin(2 * np.pi * 69.3 * q), 200) * np.interp(q, [0, .3, 1.7, 2], [0, 1, .8, 0]), .16, rev=.2)
for b in (4.5, 5.0, 5.5): put(b, bell(hz(85), 1.2, .4), .035, .4, 1.2)
put(5.2, whoosh(.86, .93, 200, 6000), .55, rev=.3); put(6.0, crackle(.75, 900, 4), .62, .1, .5); put(6.0, boom(2.6), .85, rev=.35)
for s_, d_, g_ in ((6.05, .62, .5), (9.6, .56, .45), (12.55, .62, .5), (18.55, .62, .45), (20.6, 1.9, .55)): put(s_, whoosh(d_, .74), g_, rev=.35)
for k, n in enumerate((66, 69, 71, 73, 76, 78, 81)): put(10.12 + k * .125, bell(hz(n), 1.1, 1.3), .17, -.6 + k * .2, .7); put(10.10 + k * .125, filt(noise(.03), 2500, 'high') * np.exp(-tt(.03) * 200), .4, -.6 + k * .2, .2)
for k, b in enumerate((14.5, 15.5, 16.5)): put(b, bell(hz((73, 71, 66)[k]), .5, .7), .13, -.2, .5)
put(17.0, crackle(.5, 800, 6), .5, -.3, .4); put(17.0, boom(1.2, 110, 44), .35, rev=.2); put(17.06, bell(hz(81), 1.8), .16, .1, .9); put(17.18, bell(hz(85), 1.8), .16, .25, .9)
for k, b in enumerate((19.5, 19.625, 19.75)): put(b, bell(hz((73, 76, 81)[k]), .9, 1.), .12, -.3 + .3 * k, .7)
put(22.0, boom(3.4, 120, 32), .95, rev=.5); put(22.0, whoosh(.5, .02, 3000, 12000), .3, rev=1.2)
for k, n in enumerate((76, 80, 83, 88, 92)): put(22.0 + k * .06, bell(hz(n), 4, .8), .10, -.5 + k * .25, 1.4)
q = tt(6.0); env = np.minimum(1, q / .5) * np.interp(q, [0, 2, 4.6, 6], [1, .9, .55, 0])                       # E major, held under the name
P = np.zeros((len(q), 2))
for n in (40, 52, 59, 64, 68, 71, 76):
    for c_, dt in ((0, -5), (1, 5), (0, 2), (1, -3)): f = hz(n) * 2 ** (dt / 1200); ph = rng.uniform(0, 6.28); P[:, c_] += sum(np.sin(2 * np.pi * f * h * q + ph * h) / h ** 1.35 for h in range(1, 9) if f * h < 6000) / (1 + .03 * abs(n - 56))
put(22.0, filt(P, 2200) * env[:, None], .062, rev=.6)
put(23.0, bell(hz(88), 2.5, .5), .06, 0, 1.4)
q = tt(3.2); ir = np.stack([filt(noise(3.2), 5500) * np.exp(-q * 2.1) * np.minimum(1, q / .012) for _ in range(2)], 1); ir /= np.sqrt((ir ** 2).sum(0)); rv = np.stack([filt(fftconvolve(wet[:, c], ir[:, c])[:N], 180, 'high') for c in range(2)], 1)
duck = np.ones(N)
for b, k in ((6., .30), (17., .35), (22., .35)): j = t >= b; duck[j] *= 1 - k * np.exp(-(t[j] - b) * 6)
x = m * .80 * duck[:, None] + dry[:N] * .75 + rv * .8; x = filt(x, 32, 'high'); x = x - .35 * filt(x, 58); x = np.tanh(x * 1.4); x = filt(x, 17000); x *= np.clip((D - t) / 1.1, 0, 1)[:, None]; x *= .84 / np.abs(x).max()
with wave.open('/tmp/x.wav' if len(sys.argv) < 3 else sys.argv[2], 'wb') as o: o.setnchannels(2); o.setsampwidth(2); o.setframerate(SR); o.writeframes((x * 32767).astype('<i2').tobytes())
