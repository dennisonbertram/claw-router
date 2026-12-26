# The six shots. Run inside film.py. X is right, Z is up, the camera looks along +Y.
def rims(k=1, warm=1):
    light((-14, -6, 16), (0, 0, 0), 14, 900 * k, (.45, .8, 1)); light((16, 10, -8), (0, 0, 0), 12, 700 * k * warm, (1, .5, .3)); light((0, 18, 14), (0, 0, 0), 16, 500 * k, (.6, .85, 1))
def lightning(a, b, col, t0, dur=.42, amp=.16, r=.02):
    """A spark that jumps between two cables: a new jagged path every second frame."""
    a, b = np.array(a), np.array(b); m = plain((1, .95, .9), emit=34, ecol=tuple(.5 + .5 * c for c in col))[0]; g = plain(col, emit=22)[0]
    for v in range(int(dur * FPS / 2) + 1):
        for w in range(3):
            k = 13; P = a + (b - a) * np.linspace(0, 1, k)[:, None] + nr.normal(0, amp * (1 if w == 0 else 1.8), (k, 3)) * np.sin(np.linspace(0, np.pi, k))[:, None]
            o = tube(np.vstack([np.linspace(P[i], P[i + 1], 6, endpoint=False) for i in range(k - 1)] + [P[-1:]]), r if w == 0 else r * .45, m if w == 0 else g, 72, 6)
            f0 = int(t0 * FPS) + v * 2
            for f, h in ((F0 - 1, True), (f0, False), (f0 + 2, True)):
                o.hide_render = h; o.keyframe_insert('hide_render', frame=f)
            for fc in curves(o): 
                for kp in fc.keyframe_points: kp.interpolation = 'CONSTANT'
def curves(o):
    ac = o.animation_data.action
    try: return list(ac.fcurves)
    except AttributeError: return [c for l in ac.layers for s in l.strips for b in s.channelbags for c in b.fcurves]
def spark(loc, col, t0, power=900, size=.5, tail=7):
    l = bpy.data.lights.new('s', 'POINT'); l.color = col; l.shadow_soft_size = size; o = link(bpy.data.objects.new('s', l)); o.location = loc
    key_(l, 'energy', lambda t: 0 if t < t0 else power * math.exp(-(t - t0) * tail) * (1 + .5 * math.sin(t * 90))); return l
def key_(o, attr, fn):
    for f in range(F0 - 1, F1 + 2): setattr(o, attr, fn(f / FPS)); o.keyframe_insert(attr, frame=f)

def shot_run():
    world((.0012, .010, .015), (.008, .0025, .002)); rims(.32)
    P = lambda x: np.array([x, .7 * math.sin(x * .19), .5 * math.sin(x * .27 + 1)])
    v = 11; T0, T1 = 2.9, 4.35                                      # the camera runs with the light, then stops with it
    def X(t): return v * t if t < T0 else v * T0 + v * (T1 - T0) * .5 * (1 - (1 - min(1, (t - T0) / (T1 - T0))) ** 2) + .12 * (t - T0)
    m, tm, on, fr = cable_mat(CORAL, far=26, gap=4.2, speed=17, tail=5.5, power=13, idle=.10)
    xs = np.linspace(-14, 75, 500); tube([P(x) for x in xs], .17, m, 2200, 24); key(tm, lambda t: t if t < 3 else 3 + 1.0 * out((t - 3) / 1.4, 2))
    def life(t):
        if t < 2.95: return 1
        if t < 4: return (.25 + .75 * (math.sin(t * 61) * math.sin(t * 37) > -.15)) * (1 - .55 * ramp(t, 2.95, 4))
        return .45 * math.exp(-(t - 4) * 7) + .006 * (1 + math.sin(t * 7))
    key(on, life); jx = X(6) + 2.9; J = P(jx); K = P(jx + .55) + np.array([0, -.15, 1.05])
    for i in range(26):                                              # the others, dark, waiting
        c = [TEAL, BLUE, AMBER, SLATE, SKY][i % 5] if i else CORAL  # the light moves from one Claude account to another, never to another tool
        a = rnd.uniform(0, 6.28); R = rnd.uniform(1.7, 7) if i else 0; ph = rnd.uniform(0, 6); w1, w2 = rnd.uniform(.08, .2), rnd.uniform(.08, .2)
        if i and (a > 3.1 or a < .5) and R < 5: R += 4               # keep the view of the cable clear
        if i and R < 3: R += 1.2
        mm, tt, oo, ff = cable_mat(c, far=26, gap=5, speed=20, off=rnd.random(), tail=5, power=13, idle=.10)
        if i == 0: C = [P(x) + np.array([0, -.15, 1.05]) * (1 + .5 * ((x - jx) / 14) ** 2 / (1 + ((x - jx) / 14) ** 2)) + np.array([0, .4 * math.sin((x - jx) * .16), .25 * math.sin((x - jx) * .2)]) for x in xs]
        else: C = [P(x) + np.array([0, R * math.cos(a) + 1.1 * math.sin(x * w1 + ph), R * math.sin(a) + 1.1 * math.sin(x * w2 + ph * 2)]) for x in xs]
        tube(C, .17 if i == 0 else rnd.uniform(.09, .17), mm, 1100, 16); key(tt, lambda t: t)
        if i == 0: sj = (jx + .75 + 14) * 1.018; key(oo, lambda t: 0 if t < 6 else 1); key(ff, lambda t: 0 if t < 6 else sj + (t - 6) * 34)
        else: oo.default_value = 0
    lightning(J + np.array([0, -.10, .13]), K + np.array([0, -.10, -.13]), (1, .75, .5), 6.0, .46, .085, .017); spark((J + K) / 2 + np.array([0, -.5, 0]), (1, .72, .5), 6.0, 700, .12, 6)
    dust(260, (45, 5, 4), (30, 1.5, 0), .007, power=1.3); f = lambda t: P(X(t) + 2.9)
    camera(lambda t: P(X(t)) + np.array([-1.2 - .5 * ramp(t, 3, 5.8), -3.0 + .9 * ease(ramp(t, 3.4, 5.9)) + .25 * math.sin(t), .95 + .3 * math.sin(t * .8) - .25 * ramp(t, 4, 6)]) * (1.45 if TALL else 1),
           lambda t: f(t) + np.array([.4, 0, .35 * ease(ramp(t, 4, 5.8))]), lambda t: (30 if TALL else 30) + 8 * ease(ramp(t, 3, 5.9)), lambda t: 3.9 * (1.45 if TALL else 1) - .6 * ease(ramp(t, 3.4, 5.9)), 1.6, lambda t: .10 * math.sin(t * .9) - .05)

def shot_weave():
    world((.002, .020, .029), (.030, .008, .005)); rims(1.6)
    tx = text('Keep\ngoing.' if TALL else 'Keep going.', 2.9 if TALL else 3.15, plain((.30, .36, .40), .3, emit=.0, coat=.5)[0], depth=.22)
    tm = tx.data.materials[0].node_tree.nodes; pr = [n for n in tm if n.type == 'BSDF_PRINCIPLED'][0]; pr.inputs['Emission Color'].default_value = (.93, .97, 1, 1); nt = tx.data.materials[0].node_tree; v = N(nt, 'Value'); key(v.outputs[0], lambda t: .84 * (.35 + .65 * ease(ramp(t, 6.5, 6.85))))
    q = N(nt, 'SeparateXYZ'); nt.links.new(N(nt, 'NewGeometry').outputs['Normal'], q.inputs[0]); face = M(nt, 'LESS_THAN', q.outputs[1], -.8); nt.links.new(M(nt, 'MULTIPLY', v.outputs[0], M(nt, 'ADD', M(nt, 'MULTIPLY', face, .97), .03)), pr.inputs['Emission Strength'])
    pal = [CORAL, TEAL, BLUE, AMBER, SKY, TEAL, CORAL, BLUE]; hx, hz = (4.9, 7.4) if TALL else (9.4, 4.5)
    for i in range(64):                                              # a spiral around the words that closes in the distance
        c = pal[i % 8]; lay = i % 3; k = 1 + .30 * lay + rnd.uniform(-.05, .05); a = 6.283 * i / 64 + rnd.uniform(-.05, .05); ph = rnd.uniform(0, 6); Y = np.linspace(-24, 95, 260)
        mm, tt, oo, ff = cable_mat(c, far=62, gap=rnd.uniform(9, 16), speed=rnd.uniform(20, 32), off=rnd.random(), tail=7, power=13, idle=.045)
        w = lambda y: .17 + .83 / (1 + (max(0, y + 2) / 17) ** 1.7); C = [(hx * k * w(y) * math.cos(a + .034 * y + .05 * math.sin(y * .2 + ph)), y, hz * k * w(y) * math.sin(a + .034 * y + .05 * math.sin(y * .2 + ph))) for y in Y]
        tube(C, rnd.uniform(.05, .17), mm, 900, 16); key(tt, lambda t: t); sp = rnd.uniform(75, 120); key(ff, lambda t, sp=sp: (t - 6.5) * sp + 22)
    for i in range(3):                                               # three that run just behind the letters
        c = (CORAL, TEAL, AMBER)[i]; mm, tt, oo, ff = cable_mat(c, far=62, gap=9, speed=17, off=i * .3, tail=6, power=12, idle=.10); q = (1.55, -.2, -1.6)[i] if TALL else (.62, -.05, -.55)[i]
        tube([(x, 1.7 + .75 * math.sin(x * (.95 + i * .13) + i * 2.1) + .04 * x * x, q + .22 * math.sin(x * .5 + i * 2) + .010 * x * abs(x) * (1, -1, .6)[i]) for x in np.linspace(-24, 24, 220)], .062, mm, 900, 16); key(tt, lambda t: t); key(ff, lambda t: (t - 6.6) * 70)
    co = light((0, 30, 0), (0, 0, 0), 5, 1, (.55, .85, 1)); key_(co.data, 'energy', lambda t: 1200 * ease(ramp(t, 6.6, 7.4)))
    dust(170, (11, 14, 6), (0, 6, 0), .013, power=1.5); l = light((0, -9, 7), (0, 0, 0), 9, 1, (1, .95, .9)); key_(l.data, 'energy', lambda t: 500 * ease(ramp(t, 6.7, 7.3)))
    D = 8.6 if TALL else 13.8; e = lambda t: out(ramp(t, 6.45, 8.3), 4); dive = lambda t: ramp(t, 9.05, 10.02) ** 3; gx, gz = (0, 0) if TALL else (-.62, .1)   # out through the gap between the words
    d = lambda t: (5.2 + (D - 5.2) * e(t) + .9 * max(0, t - 8.0)) * (1 - 1.12 * dive(t))
    mv = lambda t: ease(ramp(t, 8.9, 9.7)); camera(lambda t: ((-2.6 * (1 - e(t)) + .9 * math.sin((t - 7) * .7)) * (1 - mv(t)) + gx * mv(t), -d(t), (-.9 * (1 - e(t)) + .3) * (1 - mv(t)) + gz * mv(t)), lambda t: (gx * mv(t), 14 * mv(t), gz * mv(t)), lambda t: 24 + 8 * e(t), lambda t: max(3.2, d(t)), 1.1, lambda t: -.42 * (1 - e(t)) + .05 * max(0, t - 7.4) + .55 * dive(t))

def shot_tools():
    world((.002, .019, .028), (.028, .008, .005)); rims(1.5)
    T = [('claude', CORAL), ('codex', TEAL), ('devin', BLUE), ('cursor', SLATE), ('gemini', SKY), ('grok', ASH), ('opencode', AMBER)]
    for i, (n_, c) in enumerate(T):
        k = i - 3; x0, z0 = ((k % 2 * 2 - 1) * 1.15 * (1 if k else 1), -k * 1.42) if TALL else (k * 2.02, -k * .80)
        for j, dz in enumerate((0,)):
            mm, tt, oo, ff = cable_mat(c, far=44, gap=6, speed=13, off=i * .31, tail=4.4, power=9, idle=.15); w = lambda x: 1 - math.exp(-((x - x0) / 5) ** 2)
            tube([(x, w(x) * (2.2 * math.sin(x * .2 + i) + 1), z0 + w(x) * (1.4 * math.sin(x * .17 + i * 1.3))) for x in np.linspace(-34, 34, 160)], .13, mm, 900, 18); key(tt, lambda t: t)
        m, n = nodes('tile'); im = img(n, f'{HERE}/ui/logo-{n_}.png', True); p = N(n, 'BsdfPrincipled'); g = N(n, 'NewGeometry'); uv = N(n, 'UVMap'); n.links.new(uv.outputs[0], im.inputs[0]); sx = N(n, 'SeparateXYZ'); tc = N(n, 'TexCoord'); n.links.new(tc.outputs['Normal'], sx.inputs[0])
        a = M(n, 'MULTIPLY', im.outputs[1], M(n, 'LESS_THAN', sx.outputs[1], -.9)); mx = N(n, 'Mix', data_type='RGBA'); n.links.new(a, mx.inputs[0]); mx.inputs[6].default_value = (*[q * .8 for q in c], 1); mx.inputs[7].default_value = (1, 1, 1, 1)
        n.links.new(mx.outputs[2], p.inputs['Base Color']); n.links.new(mx.outputs[2], p.inputs['Emission Color']); n.links.new(M(n, 'ADD', M(n, 'MULTIPLY', a, .75), .10), p.inputs['Emission Strength']); p.inputs['Roughness'].default_value = .22; p.inputs['Coat Weight'].default_value = 1; p.inputs['Coat Roughness'].default_value = .05; finish(n, p.outputs[0], 0)
        o = slab(1.5, 1.5, .5, .42, m, .07, 2.4); t0 = 10 + i * .125 + .04; o.location = (x0, 0, z0); keyo(o, 'scale', lambda t, t0=t0: [max(.001, back(ramp(t, t0, t0 + .42), 2.2))] * 3); keyo(o, 'rotation_euler', lambda t, t0=t0: (0, 0, -1.5 * (1 - out(ramp(t, t0, t0 + .6), 3)) + .10 * math.sin(t * 1.4 + x0)))
        spark((x0, -1.2, z0), c, t0 + .1, 160, .3, 6)
    dust(130, (12, 7, 6), (0, 6, 0), .013, power=1.5); light((-4, -12, 6), (0, 0, 0), 9, 750, (1, .97, .94)); e = lambda t: out(ramp(t, 9.9, 12.2), 3); D = 10.5 if TALL else 17
    go = lambda t: ramp(t, 12.45, 13.0) ** 3; camera(lambda t: (-9.5 + 9.0 * e(t) + .75 * (t - 11.5) + 9 * go(t), -8.5 - (D - 8.5) * e(t), 3.6 - 3.0 * e(t)), lambda t: (-3.6 * (1 - e(t)) + 17 * go(t), 0, 1.7 * (1 - e(t))), lambda t: 36, lambda t: math.hypot(9.5 - 9 * e(t) - 3.6 * (1 - e(t)), 8.5 + (D - 8.5) * e(t)), 1.5, lambda t: -.12 * (1 - e(t)))

def panel(pics, w, crop, y=0):
    """The real app on a sheet of dark glass. pics: [(file, starts at)]; crop: left, top, right, bottom in pixels of the first."""
    I = [bpy.data.images.load(f'{HERE}/ui/{p}.png') for p, _ in pics]; l, tp, rt, bt = crop; h = w * (bt - tp) / (rt - l); m, n = nodes('ui'); uv = N(n, 'UVMap'); prev = None
    for (p, t0), i in zip(pics, I):
        i.colorspace_settings.name = 'sRGB'; x = N(n, 'TexImage', image=i, interpolation='Cubic', extension='EXTEND'); mp = N(n, 'Mapping'); W_, H_ = i.size
        mp.inputs['Location'].default_value = (l / W_, 1 - bt / H_, 0); mp.inputs['Scale'].default_value = ((rt - l) / W_, (bt - tp) / H_, 1); n.links.new(uv.outputs[0], mp.inputs[0]); n.links.new(mp.outputs[0], x.inputs[0]); c = x.outputs[0]
        if prev: mx = N(n, 'Mix', data_type='RGBA'); key(mx.inputs[0], lambda t, t0=t0: 0. if t < t0 - 1e-6 else 1.); n.links.new(prev, mx.inputs[6]); n.links.new(c, mx.inputs[7]); c = mx.outputs[2]
        prev = c
    e = N(n, 'Emission'); n.links.new(prev, e.inputs[0]); e.inputs[1].default_value = 1.12; gl = N(n, 'BsdfGlossy'); gl.inputs['Roughness'].default_value = .08; ly = N(n, 'LayerWeight'); ly.inputs[0].default_value = .12; mx = N(n, 'MixShader')
    n.links.new(M(n, 'MULTIPLY', ly.outputs['Fresnel'], .55), mx.inputs[0]); n.links.new(e.outputs[0], mx.inputs[1]); n.links.new(gl.outputs[0], mx.inputs[2]); o = N(n, 'OutputMaterial'); n.links.new(mx.outputs[0], o.inputs[0])
    s = slab(w, h, .02, w * .018, m, .001); s.location = (0, y - .2, 0); b = slab(w + .22, h + .22, .36, w * .026, plain((.05, .10, .12), .12, coat=1, emit=0)[0], .06); b.location = (0, y, 0); return h

def shot_menu():
    world((.002, .019, .028), (.028, .008, .005)); rims(1.25); w = 13.; px = w / 1296
    h = panel([('m38', 0), ('m24', 14.5), ('m12', 15.5), ('m5', 16.5), ('sw', 17)], w, (2, 62, 1298, 650)); Z = lambda y: h / 2 - (y - 62) * px
    rows = [(145, CORAL), (185, CORAL), (279, TEAL), (373, BLUE), (467, lin('7380F2'))]; X0 = -w / 2 - .06
    for i, (yy, c) in enumerate(rows):
        z = Z(yy); mm, tt, oo, ff = cable_mat(c, far=60, gap=3.6 if i < 2 else 6, speed=11 if i < 2 else 7, off=i * .37, tail=4.6, power=11, idle=.13); r = .125 if i < 2 else .13
        tube(spline([(-34, 16 - i * 3, z * 3 + 7 - i * 5), (-22, 7 - i, z * 2.2 + 3 - i * 1.8), (-13, 1.0, z * 1.25 + .5 - i * .25), (-9.4, 0, z), (-8, 0, z), (X0 + .3, 0, z)]), r, mm, 700, 20); key(tt, lambda t: t)
        if i == 0: key(oo, lambda t: 1 - .45 * ramp(t, 14.5, 16.5) if t < 16.5 else (.55 * (math.sin(t * 61) * math.sin(t * 37) > -.1) if t < 17 else .3 * math.exp(-(t - 17) * 9)))
        if i == 1: key(oo, lambda t: .10 if t < 17 else 1.); L1 = 33.; key(ff, lambda t: 1e4 if t < 17 else 26 + (t - 17) * 40)
        if i > 1: oo.default_value = .55
        p = slab(.34, .34 if i < 2 else .44, .44, .1, plain((.02, .05, .06), .2, metal=.6, coat=1)[0], .04); p.location = (X0 - .1, 0, z)
    a, b = np.array([-8.3, -.13, Z(145)]), np.array([-8.05, -.13, Z(185)]); lightning(a, b, (1, .7, .5), 17.0, .4, .07, .016); spark((-8.2, -1.1, Z(165)), (1, .7, .5), 17.0, 420, .12, 6)
    for i in range(16):
        c = [TEAL, BLUE, AMBER, SKY, CORAL][i % 5]; mm, tt, oo, ff = cable_mat(c, far=30, gap=8, speed=9, off=rnd.random(), power=7, idle=.12); y = rnd.uniform(5, 15); z0 = rnd.uniform(-8, 8) * (1.7 if TALL else 1); ph = rnd.uniform(0, 6)
        tube([(x, y + math.sin(x * .1 + ph), z0 + 2.2 * math.sin(x * .13 + ph)) for x in np.linspace(-45, 45, 120)], rnd.uniform(.08, .16), mm, 700, 12); key(tt, lambda t: t); oo.default_value = .5
    dust(110, (13, 5, 6), (0, 6, 0), .012, power=1.5); q = w / 2
    if TALL:
        K = [(13, (-13, -7, 3), (-7.5, 0, 1.4), 30), (13.9, (-.6, -15.4, 1.0), (-.25, 0, .5), 36), (15.4, (.3, -14.8, .8), (-.25, 0, .5), 36), (16.3, (-3.5, -9.7, 2.2), (-3.05, 0, 1.6), 36), (18.2, (-3.1, -9.3, 2.2), (-3.0, 0, 1.6), 36), (19, (-1.2, -14.5, 1), (-.25, 0, .5), 36)]
    else:
        K = [(13, (-14, -8, 3.4), (-7.5, 0, 1.4), 30), (13.9, (-1.4, -16.6, 1.0), (-.35, 0, .55), 36), (15.3, (.1, -16.0, .8), (-.35, 0, .55), 36), (16.3, (-3.5, -10.6, 2.6), (-2.75, 0, 2.35), 36), (18.2, (-3.0, -10.1, 2.6), (-2.65, 0, 2.35), 36), (19, (-1.6, -15.5, 1.4), (-.35, 0, .55), 36)]
    def at(t, j):
        for (a, *A_), (b, *B_) in zip(K, K[1:]):
            if t <= b or b == K[-1][0]:
                u = out(ramp(t, a, b), 4) if a == 13 else ease(ramp(t, a, b)); p, q_ = A_[j], B_[j]; return p + (q_ - p) * u if j == 2 else tuple(np.array(p) + (np.array(q_) - np.array(p)) * u)
    camera(lambda t: at(t, 0), lambda t: at(t, 1), lambda t: at(t, 2), lambda t: float(np.linalg.norm(np.array(at(t, 0)) - np.array(at(t, 1)))) - .2, 3.2, lambda t: .16 * (1 - out(ramp(t, 13, 13.9), 4)))

def shot_setup():
    world((.004, .02, .028), (.03, .01, .006)); rims(1.4); w = 12.
    h = panel([('setup', 0)], w, (2, 2, 1718, 1342)); pal = [CORAL, TEAL, BLUE, AMBER, SLATE, SKY]
    for i in range(20):
        c = pal[i % 6]; mm, tt, oo, ff = cable_mat(c, far=40, gap=6, speed=15, off=rnd.random(), power=10, idle=.16); fr_ = i < 3; ph = i * .5; z0 = (-4.9 - i * .42) if fr_ else (i - 11) * (1.35 if TALL else .75)
        tube([(x, (-2.2 - i * .3 if fr_ else 2.2 + (i % 5) * .9) + .8 * math.sin(x * .14 + ph), z0 + (1.1 if fr_ else 2.4) * math.sin(x * .16 + ph)) for x in np.linspace(-40, 40, 140)], .14, mm, 800, 16); key(tt, lambda t: t)
    dust(100, (12, 5, 6), (0, 6, 0), .012, power=1.5); e = lambda t: out(ramp(t, 19, 20.4), 3)
    if TALL: camera(lambda t: (5 * (1 - e(t)) - .3, -13.2 + 3 * (1 - e(t)) + .4 * (t - 19), -3 * (1 - e(t)) + .4), lambda t: (0, 0, .9), lambda t: 36, lambda t: 13 - 3 * (1 - e(t)), 3, lambda t: .1 * (1 - e(t)))
    else: camera(lambda t: (7.5 * (1 - e(t)) - 3.2, -13.0 - 6.2 * e(t) + .5 * (t - 19), -4.2 * (1 - e(t)) + 1.2), lambda t: (-4.5 * e(t), 0, .9), lambda t: 34, lambda t: 13.4 + 5.8 * e(t), 4, lambda t: .14 * (1 - e(t)))

def shot_sign():
    world((.004, .022, .03), (.034, .011, .007)); rims(1.5)
    def bez(y, o):
        p = [np.array(q, float) for q in ((40, y), (380, y), (400, 512 + o), (660, 512 + o))]; u = np.linspace(0, 1, 160)[:, None]; B = (1 - u) ** 3 * p[0] + 3 * u * (1 - u) ** 2 * p[1] + 3 * u * u * (1 - u) * p[2] + u ** 3 * p[3]; B = np.vstack([B, [[x, 512 + o] for x in np.linspace(664, 921, 60)]]); B = B[B[:, 0] >= 103]
        zz = abs(B[0, 1] - 512) / 100 + .2 - 2.26; x0 = -2.26 - math.sqrt(max(0, 1.86 ** 2 - max(0, zz) ** 2)); B = B[(B[:, 0] - 512) / 100 >= x0 + .02]
        return np.stack([(B[:, 0] - 512) / 100, np.full(len(B), -.47), (B[:, 1] - 512) / 100], 1)
    m, n = nodes('tile'); tc = N(n, 'UVMap'); s = N(n, 'SeparateXYZ'); n.links.new(tc.outputs[0], s.inputs[0]); rp = N(n, 'ValToRGB'); n.links.new(M(n, 'ADD', M(n, 'MULTIPLY', s.outputs[1], .85), M(n, 'MULTIPLY', s.outputs[0], -.15)), rp.inputs[0])
    rp.color_ramp.elements[0].color = (*lin('05141E'), 1); rp.color_ramp.elements[1].color = (*lin('124554'), 1); p = N(n, 'BsdfPrincipled'); n.links.new(rp.outputs[0], p.inputs['Base Color']); n.links.new(rp.outputs[0], p.inputs['Emission Color']); p.inputs['Emission Strength'].default_value = .55; p.inputs['Roughness'].default_value = .42; p.inputs['Coat Weight'].default_value = .5; p.inputs['Coat Roughness'].default_value = .25; finish(n, p.outputs[0], 0)
    t_ = slab(8.24, 8.24, .8, 1.86, m, .09); t_.location = (0, .22, 0); pop = lambda t: back(ramp(t, 21.55, 22.0), 1.6); keyo(t_, 'scale', lambda t: [max(.001, pop(t))] * 3)
    for i, (y, o, c) in enumerate(((800, 92, BLUE), (590, 31, TEAL), (400, -31, AMBER), (210, -92, CORAL))):
        mm, tt, oo, ff = cable_mat(c, far=90, gap=5.2, speed=9, off=i * .27, tail=3.2, power=2.6, idle=.30); E = bez(y, o); s_ = (-1) ** i; z = 3.2 - i * 2.1
        S1 = spline([(-46, -4 - i * 2, z * 3), (-26, -9 + i, z * 2.4 + 3 * s_), (-10, 2, z * 1.6 - 2 * s_), (4, 5, z + 2 * s_), (18, 9, z * .4), (44, 30, 0)])
        ob = tube(E, .25, mm, 420, 28, [S1]); k = ob.data.shape_keys.key_blocks['k0']; d = 21.0 + i * .06
        for f in range(F0 - 1, F1 + 2): k.value = 1 - ease(ramp(f / FPS, d, 21.92)) ** 1.6; k.keyframe_insert('value', frame=f)
        key(tt, lambda t: t); key(oo, lambda t: 1.5 - .5 * ease(ramp(t, 21.5, 22.3)) + 1.3 * (t >= 22) * math.exp(-(t - 22) * 4))
    for i in range(18):
        c = [TEAL, BLUE, AMBER, SKY, CORAL][i % 5]; mm, tt, oo, ff = cable_mat(c, far=44, gap=9, speed=8, off=rnd.random(), power=6, idle=.12); y = rnd.uniform(12, 26); z0 = rnd.uniform(-3, 26 if TALL else 15); ph = rnd.uniform(0, 6)
        tube([(x, y, z0 + 3 * math.sin(x * .09 + ph)) for x in np.linspace(-60, 60, 120)], rnd.uniform(.1, .2), mm, 600, 12); key(tt, lambda t: t); key(oo, lambda t: .9 - .5 * ease(ramp(t, 22, 23.2)))
    light((-7, -14, 11), (0, 0, 0), 8, 1500, (1, .98, .95), glossy=False); fl = light((0, -9, 3), (0, 0, 0), 7, 0, (1, .92, .85), glossy=False); key_(fl.data, 'energy', lambda t: 0 if t < 22 else 900 * math.exp(-(t - 22) * 5)); dust(170, (20, 8, 11), (0, 9, 0), .02, power=1.6)
    D = (12.5, 17.5) if TALL else (17, 30); e = lambda t: ease(ramp(t, 22.25, 23.35)); a = lambda t: out(ramp(t, 21, 22.1), 3)
    camera(lambda t: (-5 * (1 - a(t)) + .5 * math.sin((t - 22) * .5) , -(D[0] - 4 * (1 - a(t))) - (D[1] - D[0]) * e(t) + .25 * max(0, t - 23.4), 2.2 * (1 - a(t)) - (4.4 if TALL else 3.75) * e(t)), lambda t: (0, 0, -(4.4 if TALL else 3.75) * e(t)), lambda t: 36, lambda t: D[0] - 4 * (1 - a(t)) + (D[1] - D[0]) * e(t), 2.4, lambda t: -.22 * (1 - a(t)))
