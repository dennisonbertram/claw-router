"""Grade and titles.  post.py IN_DIRS... -o out.mp4 [-a audio.wav] | post.py DIR --sheet out.jpg [cols]"""
import os, sys, glob, subprocess, math
import cv2, OpenEXR, numpy as np
from PIL import Image, ImageDraw, ImageFont
from concurrent.futures import ProcessPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__)); FPS = 30
# words, start, end, size (share of the height), place (x, y as shares; anchor), weight
def titles(tall):
    L = (.5, .74, 'mm') if tall else (.5, .845, 'mm')
    return [('Deep in the work.', .5, 2.7, .088, L, 'ExtraBold', 'EEF4F5'), ('Then the limit.', 4.0, 5.85, .088, L, 'ExtraBold', 'EEF4F5'),
        ('Seven tools.\nOne menu.' if tall else 'Seven tools. One menu.', 10.75, 12.95, .080, (.5, .13, 'mm') if tall else (.06, .90, 'lm'), 'ExtraBold', 'EEF4F5'),
        ('See what’s left.', 13.75, 15.35, .082, (.5, .255, 'mm') if tall else (.5, .085, 'mm'), 'ExtraBold', 'EEF4F5'),
        ('Claude switches accounts.', 17.0, 18.75, .082, (.5, .225, 'mm') if tall else (.5, .125, 'mm'), 'ExtraBold', 'EEF4F5'),
        ('Your accounts,\nfound.', 19.4, 20.95, .074, (.5, .165, 'mm') if tall else (.045, .5, 'lm'), 'ExtraBold', 'EEF4F5'),
        ('Claw Router', 23.0, 99, .125, (.5, .585 if tall else .655, 'mm'), 'ExtraBold', 'F5F9FA'),
        ('All your AI subscriptions, working together.', 23.5, 99, .043, (.5, .655 if tall else .765, 'mm'), 'Medium', 'C9D8DD'),
        ('Free for Mac', 24.0, 99, .034, (.5, .735 if tall else .858, 'mm'), 'SemiBold', 'FFFFFF', 'pill'),
        ('github.com/dennisonbertram/claw-router', 24.25, 99, .030, (.5, .785 if tall else .932, 'mm'), 'Medium', '9FB6BE')]
def load(p):
    c = OpenEXR.File(p).channels(); return next(iter(c.values())).pixels[..., :3].astype(np.float32)
def out(x, p=4): x = min(1, max(0, x)); return 1 - (1 - x) ** p
def words(img, t):
    h, w = img.shape[:2]; tall = h > w; u = min(h, w * (1.0 if tall else 1))
    for T in titles(tall):
        s, a, b, size, (x, y, an), wt, col = T[:7]
        if not a <= t < b: continue
        i = out((t - a) / .45); o = 1 - min(1, max(0, (t - (b - .22)) / .22)); k = i * o; pill = len(T) > 7; sz = size * u * (1 if not tall else 1.12 if size > .05 else 1.18)
        F = ImageFont.truetype(f'{HERE}/fonts/InterDisplay-{wt}.ttf', max(8, round(sz)))
        while ImageDraw.Draw(Image.new('L', (4, 4))).multiline_textbbox((0, 0), s, F)[2] > w * .90: F = F.font_variant(size=F.size - 1)
        m = Image.new('L', (w, h)); d = ImageDraw.Draw(m); kw = dict(font=F, anchor=an, spacing=sz * .04, align='left' if an[0] == 'l' else 'center'); X, Y = x * w, y * h + (1 - i) * sz * .42
        c = np.array([int(col[q:q + 2], 16) / 255 for q in (0, 2, 4)], np.float32)
        if pill:
            l, tp, r, bt = d.multiline_textbbox((X, Y), s, **kw); px, py = sz * .95, sz * .55; P = Image.new('L', (w * 2, h * 2)); ImageDraw.Draw(P).rounded_rectangle([2 * (l - px), 2 * (tp - py), 2 * (r + px), 2 * (bt + py)], (bt - tp + 2 * py), 255)
            pm = np.asarray(P.resize((w, h), Image.LANCZOS), np.float32)[..., None] / 255 * k; img = img * (1 - pm) + np.array([.84, .335, .17], np.float32) * pm
        d.multiline_text((X, Y), s, 255, **kw); A = np.asarray(m, np.float32) / 255
        if not pill:                                       # a soft dark behind the words keeps them easy to read
            sh = cv2.GaussianBlur(cv2.resize(A, (w // 4, h // 4), interpolation=cv2.INTER_AREA), (0, 0), max(1, sz * .10)); sh = np.clip(cv2.resize(sh, (w, h)) * 1.5, 0, 1)[..., None] * k * .55; img = img * (1 - sh)
        if i < 1: A = cv2.GaussianBlur(A, (0, 0), .01 + (1 - i) * sz * .10)
        A = (A * k)[..., None]; img = img * (1 - A) + c * A
    return img
def grade(path):
    f = int(os.path.basename(path)[:4]); t = f / FPS; x = load(path); x = np.clip(np.nan_to_num(x), 0, 60); h, w = x.shape[:2]; U = min(h, w)
    # glow: light that is brighter than the picture can hold spreads out, wide and soft
    ui = 13.6 <= t < 21; b = np.clip(x - (1.05 if ui else .75), 0, 14); sm = cv2.resize(b, (w // 2, h // 2), interpolation=cv2.INTER_AREA); g = 0
    for s, k in ((.004, .30), (.012, .20), (.035, .13), (.09, .09)): g = g + k * cv2.GaussianBlur(sm, (0, 0), s * U / 2)
    st = cv2.GaussianBlur(np.clip(sm - 2.2, 0, 10), (0, 0), sigmaX=.11 * U, sigmaY=.0012 * U + .5); g = g + st * np.array([.10, .15, .22], np.float32) * (.5 if ui else 1)
    x = x + cv2.resize(g, (w, h), interpolation=cv2.INTER_LINEAR) * (.7 if ui else 1)
    for c, a, k in ((6.0, 7, .45), (22.0, 6, .18)):      # the jump of light, and the landing
        if t >= c - 1e-4: x = x * (1 + k * math.exp(-(t - c) * a)) + .05 * k * math.exp(-(t - c) * a)
    # film-like shoulder; the app's own colors stay as they are below it
    L = x.max(2, keepdims=True); s0 = .72; y = np.where(L > s0, s0 + (1 - s0) * (1 - np.exp(-(L - s0) / (1 - s0) * .62)), L); r = x / np.maximum(L, 1e-6); wh = np.clip((L - 1.6) / 9, 0, .75); x = y * (r * (1 - wh) + wh)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32); rr = np.hypot((xx / w - .5) * (w / U), (yy / h - .5) * (h / U)); v = 1 - (.10 if ui else .34) * np.clip(rr / .95, 0, 1) ** 2.2; x = x * v[..., None]
    x = np.where(x > .0031308, 1.055 * np.maximum(x, 1e-8) ** (1 / 2.4) - .055, x * 12.92)
    if not ui:
        q = .0011
        for c, z in ((0, 1 + q), (2, 1 - q)): x[..., c] = cv2.warpAffine(x[..., c], np.float32([[z, 0, w * (1 - z) / 2], [0, z, h * (1 - z) / 2]]), (w, h), borderMode=cv2.BORDER_REPLICATE)
    x = words(x.astype(np.float32), t); n = np.random.default_rng(f).normal(0, .011, (h, w, 1)).astype(np.float32); x = x + n * (1 - .6 * x.mean(2, keepdims=True))
    k = min(1, t / .35) * min(1, max(0, (28 - t) / .45)); return (np.clip(x * k, 0, 1) * 255 + .5).astype(np.uint8)
if __name__ == '__main__':
    a = sys.argv[1:]; dirs = []
    while a and not a[0].startswith('-'): dirs.append(a.pop(0))
    fs = sorted((p for d in dirs for p in glob.glob(f'{d}/[0-9]*.exr')), key=os.path.basename)
    with ProcessPoolExecutor(8) as ex:
        if a[0] == '--sheet':
            I = [cv2.resize(i, (int(a[2]), round(int(a[2]) * i.shape[0] / i.shape[1])), interpolation=cv2.INTER_AREA) for i in ex.map(grade, fs)]; c = int(a[3]); I += [np.zeros_like(I[0])] * (-len(I) % c)
            Image.fromarray(np.vstack([np.hstack(I[i:i + c]) for i in range(0, len(I), c)])).save(a[1], quality=92)
        else:
            h, w = load(fs[0]).shape[:2]; au = ['-i', a[3]] if len(a) > 3 else []; assert [int(os.path.basename(f)[:4]) for f in fs] == list(range(len(fs))) or '--part' in a, 'frames missing'
            p = subprocess.Popen(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{w}x{h}', '-r', str(FPS), '-i', '-', *au, '-c:v', 'libx264', '-preset', 'slow', '-crf', '15', '-pix_fmt', 'yuv420p', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-vf', 'scale=out_color_matrix=bt709', '-c:a', 'aac', '-b:a', '320k', '-movflags', '+faststart', a[1]], stdin=subprocess.PIPE)
            for i in ex.map(grade, fs, chunksize=4): p.stdin.write(i.tobytes())
            p.stdin.close(); sys.exit(p.wait())
