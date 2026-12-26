"""The Claw Router launch film, built and rendered in Blender.
blender -b --factory-startup -P film.py -- SHOT OUTDIR WIDTH HEIGHT SAMPLES [frames: a,b,c | a-b[/step]]
Shots: run (0-6.5 s), weave (6.5-10), tools (10-13), menu (13-19), setup (19-21), sign (21-28). 30 frames a second."""
import bpy, sys, os, math, random
import numpy as np
from mathutils import Vector, Matrix
A = sys.argv[sys.argv.index('--') + 1:]
SHOT, OUT, W, H, SPP = A[0], A[1], int(A[2]), int(A[3]), int(A[4])
HERE = os.path.dirname(os.path.abspath(__file__)); FPS = 30; TALL = H > W
SPAN = dict(run=(0, 6.5), weave=(6.5, 10), tools=(10, 13), menu=(13, 19), setup=(19, 21), sign=(21, 28))[SHOT]
F0, F1 = int(SPAN[0] * FPS), int(SPAN[1] * FPS) - 1
def frames():
    if len(A) < 6: return list(range(F0, F1 + 1))
    if '-' in A[5]: r, _, st = A[5].partition('/'); a, b = r.split('-'); return list(range(int(a), int(b) + 1, int(st or 1)))
    return [int(x) for x in A[5].split(',')]
rnd = random.Random(7); nr = np.random.default_rng(7)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene; sc.render.fps = FPS; sc.frame_start, sc.frame_end = F0, F1

def lin(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]; return tuple(((x + .055) / 1.055) ** 2.4 if x > .04045 else x / 12.92 for x in c)
CORAL, TEAL, BLUE, AMBER = map(lin, ('F2653A', '14BF9C', '3E93FA', 'FAB03C'))
SLATE, SKY, ASH = map(lin, ('8E98A8', '4C8DF5', '7C8296')); DEEP = lin('04161E')
ease = lambda x: (lambda x: x * x * (3 - 2 * x))(min(1, max(0, x)))
def out(x, p=3): x = min(1, max(0, x)); return 1 - (1 - x) ** p
def ramp(t, a, b): return min(1, max(0, (t - a) / (b - a)))
def back(x, s=1.4): x = min(1, max(0, x)) - 1; return 1 + (s + 1) * x ** 3 + s * x * x

# ---------------------------------------------------------------- materials
def nodes(name):
    m = bpy.data.materials.new(name); m.use_nodes = True; n = m.node_tree; n.nodes.clear(); return m, n
def N(n, kind, **kw):
    x = n.nodes.new('ShaderNode' + kind)
    for k, v in kw.items():
        if k[0] == '_': x.inputs[int(k[1:])].default_value = v
        else: setattr(x, k, v)
    return x
def M(n, op, a, b=None, clamp=False):
    x = N(n, 'Math', operation=op, use_clamp=clamp)
    for i, v in enumerate((a, b)):
        if v is None: continue
        if hasattr(v, 'links'): n.links.new(v, x.inputs[i])
        else: x.inputs[i].default_value = v
    return x.outputs[0]
def fog(n, shader, far, col=DEEP):
    """Distance melts into the dark, for camera rays only."""
    d = N(n, 'CameraData').outputs['View Distance']; p = N(n, 'LightPath').outputs['Is Camera Ray']
    f = M(n, 'MULTIPLY', M(n, 'SUBTRACT', 1, M(n, 'EXPONENT', M(n, 'MULTIPLY', M(n, 'POWER', M(n, 'DIVIDE', d, far), 2), -1))), p)
    e = N(n, 'Emission'); e.inputs[0].default_value = (*col, 1); mx = N(n, 'MixShader')
    n.links.new(f, mx.inputs[0]); n.links.new(shader, mx.inputs[1]); n.links.new(e.outputs[0], mx.inputs[2]); return mx.outputs[0]
def finish(n, sh, far):
    o = N(n, 'OutputMaterial'); n.links.new(fog(n, sh, far) if far else sh, o.inputs[0])
def cable_mat(col, far=40, gap=5., speed=9., off=0., tail=5., power=9., idle=.05):
    """A satin jacket with light running inside it. on/front are keyed: how alive it is, and how far the light has come."""
    m, n = nodes('cable'); uv = N(n, 'UVMap'); sep = N(n, 'SeparateXYZ'); n.links.new(uv.outputs[0], sep.inputs[0]); s = sep.outputs[0]
    t = N(n, 'Value'); t.label = 'time'; on = N(n, 'Value'); on.label = 'on'; fr = N(n, 'Value'); fr.label = 'front'
    on.outputs[0].default_value = 1; fr.outputs[0].default_value = 1e4
    ph = M(n, 'FRACT', M(n, 'ADD', M(n, 'DIVIDE', M(n, 'SUBTRACT', M(n, 'MULTIPLY', t.outputs[0], speed), s), gap), off + 100))
    pulse = M(n, 'EXPONENT', M(n, 'MULTIPLY', ph, -tail))
    head = M(n, 'MULTIPLY', ph, 60, True); pulse = M(n, 'MULTIPLY', pulse, head)
    lw = N(n, 'LayerWeight'); lw.inputs[0].default_value = .5
    core = M(n, 'POWER', M(n, 'SUBTRACT', 1, lw.outputs['Facing']), 1.6)
    d = M(n, 'SUBTRACT', fr.outputs[0], s); lit = M(n, 'MULTIPLY', d, 1.2, True)
    flash = M(n, 'MULTIPLY', M(n, 'EXPONENT', M(n, 'MULTIPLY', M(n, 'ABSOLUTE', d), -.9)), 1.6)
    amt = M(n, 'MULTIPLY', M(n, 'ADD', M(n, 'MULTIPLY', M(n, 'ADD', pulse, idle), lit), flash), on.outputs[0])
    st = M(n, 'MULTIPLY', M(n, 'MULTIPLY', amt, M(n, 'ADD', M(n, 'MULTIPLY', core, .85), .15)), power)
    hot = N(n, 'Mix', data_type='RGBA'); n.links.new(M(n, 'MULTIPLY', M(n, 'POWER', M(n, 'MULTIPLY', amt, core), 3), .55, True), hot.inputs[0])
    hot.inputs[6].default_value = (*col, 1); hot.inputs[7].default_value = (1, .93, .85, 1)
    p = N(n, 'BsdfPrincipled'); p.inputs['Base Color'].default_value = (*[c * .62 for c in col], 1); p.inputs['Roughness'].default_value = .34
    p.inputs['Coat Weight'].default_value = .7; p.inputs['Coat Roughness'].default_value = .12
    n.links.new(hot.outputs[2], p.inputs['Emission Color']); n.links.new(st, p.inputs['Emission Strength']); finish(n, p.outputs[0], far)
    m['v'] = 1; return m, t.outputs[0], on.outputs[0], fr.outputs[0]
def plain(col, rough=.4, emit=0, metal=0, coat=0, far=0, trans=0, ior=1.45, ecol=None):
    m, n = nodes('plain'); p = N(n, 'BsdfPrincipled'); p.inputs['Base Color'].default_value = (*col, 1); p.inputs['Roughness'].default_value = rough
    p.inputs['Metallic'].default_value = metal; p.inputs['Coat Weight'].default_value = coat; p.inputs['Transmission Weight'].default_value = trans; p.inputs['IOR'].default_value = ior
    p.inputs['Emission Color'].default_value = (*(ecol or col), 1); p.inputs['Emission Strength'].default_value = emit; finish(n, p.outputs[0], far); m['p'] = 1
    return m, p.inputs['Emission Strength']
def img(n, path, alpha=False):
    i = bpy.data.images.load(path); i.colorspace_settings.name = 'sRGB'; x = N(n, 'TexImage', image=i, extension='EXTEND' if not alpha else 'CLIP', interpolation='Cubic'); return x

# ---------------------------------------------------------------- geometry
def link(o): sc.collection.objects.link(o); return o
def spline(P, k=40):
    """Catmull-Rom through the points, evenly spaced."""
    P = np.asarray(P, float); P = np.vstack([2 * P[0] - P[1], P, 2 * P[-1] - P[-2]]); out_ = []
    for i in range(1, len(P) - 2):
        t = np.linspace(0, 1, k, endpoint=False)[:, None]; a, b, c, d = P[i - 1:i + 3]
        out_.append(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t ** 2 + (3 * b - a - 3 * c + d) * t ** 3))
    return np.vstack(out_ + [P[-2:-1]])
def even(C, n):
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(C, axis=0), axis=1))]; u = np.linspace(0, s[-1], n); return np.stack([np.interp(u, s, C[:, i]) for i in range(3)], 1), u
def ring(C, r, sides):
    T = np.gradient(C, axis=0); T /= np.linalg.norm(T, axis=1)[:, None]; up = np.array([0, 0, 1.]); n0 = np.cross(T[0], up)
    if np.linalg.norm(n0) < 1e-3: n0 = np.array([1., 0, 0])
    n = n0 / np.linalg.norm(n0); V = np.zeros((len(C), sides, 3)); a = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    for i in range(len(C)):
        n = n - T[i] * (n @ T[i]); n /= np.linalg.norm(n); b = np.cross(T[i], n); V[i] = C[i] + r * (np.cos(a)[:, None] * n + np.sin(a)[:, None] * b)
    return V.reshape(-1, 3)
def tube(C, r, mat, n=500, sides=20, shapes=(), s0=0.):
    P, u = even(np.asarray(C, float), n); me = bpy.data.meshes.new('tube'); V = ring(P, r, sides)
    f = [(i * sides + j, i * sides + (j + 1) % sides, (i + 1) * sides + (j + 1) % sides, (i + 1) * sides + j) for i in range(n - 1) for j in range(sides)]
    f += [tuple(range(sides))[::-1], tuple((n - 1) * sides + j for j in range(sides))]
    me.from_pydata(V.tolist(), [], f); me.shade_smooth(); lay = me.uv_layers.new(); vi = np.zeros(len(me.loops), int); me.loops.foreach_get('vertex_index', vi)
    uv = np.stack([u[vi // sides] + s0, (vi % sides) / sides], 1).astype(np.float32); lay.data.foreach_set('uv', uv.ravel()); me.materials.append(mat)
    o = link(bpy.data.objects.new('tube', me))
    if shapes:
        o.shape_key_add(name='Basis')
        for k, S in enumerate(shapes): sk = o.shape_key_add(name=f'k{k}'); sk.data.foreach_set('co', ring(even(np.asarray(S, float), n)[0], r, sides).astype(np.float32).ravel())
    return o
def slab(w, h, d, rad, mat, bevel=.02, ex=2.0):
    """A plate with rounded corners, facing -Y."""
    pts = []; k = 14
    for cx, cz, a0 in ((w / 2 - rad, h / 2 - rad, 0), (-w / 2 + rad, h / 2 - rad, 90), (-w / 2 + rad, -h / 2 + rad, 180), (w / 2 - rad, -h / 2 + rad, 270)):
        for i in range(k + 1):
            a = math.radians(a0 + 90 * i / k); c, s = math.cos(a), math.sin(a); q = 2 / ex
            pts.append((cx + rad * math.copysign(abs(c) ** q, c), cz + rad * math.copysign(abs(s) ** q, s)))
    n = len(pts); me = bpy.data.meshes.new('slab'); V = [(x, -d / 2, z) for x, z in pts] + [(x, d / 2, z) for x, z in pts]
    me.from_pydata(V, [], [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))] + [(i, i + n, (i + 1) % n + n, (i + 1) % n) for i in range(n)])
    lay = me.uv_layers.new(); 
    for l in me.loops: v = V[l.vertex_index]; lay.data[l.index].uv = (v[0] / w + .5, v[2] / h + .5)
    me.materials.append(mat); o = link(bpy.data.objects.new('slab', me)); b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = 4; b.limit_method = 'ANGLE'; b.angle_limit = math.radians(50); me.shade_smooth()
    o.modifiers.new('w', 'WEIGHTED_NORMAL').keep_sharp = False; return o
def text(s, size, mat, weight='ExtraBold', depth=.08, align='CENTER', track=.93, lead=.92):
    c = bpy.data.curves.new('t', 'FONT'); c.body = s; c.font = bpy.data.fonts.load(f'{HERE}/fonts/InterDisplay-{weight}.ttf', check_existing=True); c.size = size; c.extrude = depth; c.bevel_depth = size * .008; c.bevel_resolution = 2
    c.align_x = align; c.align_y = 'CENTER'; c.space_character = track; c.space_line = lead; c.materials.append(mat); o = link(bpy.data.objects.new('text', c)); o.rotation_euler = (math.pi / 2, 0, 0); return o
def light(loc, to, size, power, col, sy=None, glossy=True):
    l = bpy.data.lights.new('l', 'AREA'); l.energy = power; l.color = col; l.size = size
    if sy: l.shape = 'RECTANGLE'; l.size_y = sy
    o = link(bpy.data.objects.new('l', l)); o.location = loc; o.rotation_euler = (Vector(to) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler(); o.visible_camera = False; o.visible_glossy = glossy; return o
def dust(n, box, centre=(0, 0, 0), r=.012, col=(.6, .85, 1), power=5):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1); b = bpy.context.object; b.data.materials.append(plain(col, emit=power)[0]); b.hide_render = True
    for i in range(n):
        o = link(bpy.data.objects.new('d', b.data)); o.location = [centre[k] + rnd.uniform(-box[k], box[k]) for k in range(3)]; s = r * rnd.uniform(.4, 1.7); o.scale = (s, s, s); o.visible_diffuse = o.visible_glossy = o.visible_shadow = False

# ---------------------------------------------------------------- animation
def key(sock, fn):
    """One key for each frame, so motion blur follows the real movement."""
    for f in range(F0 - 1, F1 + 2): sock.default_value = fn(f / FPS); sock.keyframe_insert('default_value', frame=f)
def keyo(o, path, fn):
    for f in range(F0 - 1, F1 + 2): setattr(o, path, fn(f / FPS)); o.keyframe_insert(path, frame=f)
def camera(pos, look, lens, focus=None, fstop=2.0, roll=lambda t: 0):
    c = bpy.data.cameras.new('c'); o = link(bpy.data.objects.new('c', c)); sc.camera = o; c.sensor_width = 36; c.sensor_fit = 'HORIZONTAL'; o.rotation_mode = 'QUATERNION'; c.clip_start = .02; c.clip_end = 500
    c.dof.use_dof = focus is not None; c.dof.aperture_fstop = fstop; c.dof.aperture_blades = 0; last = None
    for f in range(F0 - 1, F1 + 2):
        t = f / FPS; p, l = Vector(pos(t)), Vector(look(t)); q = (l - p).to_track_quat('-Z', 'Y') @ Matrix.Rotation(roll(t), 4, 'Z').to_quaternion()
        if last and last.dot(q) < 0: q.negate()
        last = q; o.location = p; o.rotation_quaternion = q; c.lens = lens(t); o.keyframe_insert('location', frame=f); o.keyframe_insert('rotation_quaternion', frame=f); c.keyframe_insert('lens', frame=f)
        if focus: c.dof.focus_distance = focus(t) if callable(focus) else focus; c.dof.keyframe_insert('focus_distance', frame=f)
    return o
def world(top, bottom, strength=1):
    w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True; n = w.node_tree; n.nodes.clear(); g = N(n, 'TexCoord'); s = N(n, 'SeparateXYZ'); n.links.new(g.outputs['Generated'], s.inputs[0])
    r = N(n, 'ValToRGB'); n.links.new(M(n, 'ADD', M(n, 'MULTIPLY', s.outputs[2], .5), .5), r.inputs[0]); r.color_ramp.elements[0].color = (*bottom, 1); r.color_ramp.elements[1].color = (*top, 1); q = r.color_ramp.elements.new(.36); q.color = (*[.5 * a for a in bottom], 1); q = r.color_ramp.elements.new(.52); q.color = (*[.42 * a for a in top], 1)
    b = N(n, 'Background'); b.inputs[1].default_value = strength; n.links.new(r.outputs[0], b.inputs[0]); o = N(n, 'OutputWorld'); n.links.new(b.outputs[0], o.inputs[0])

exec(open(f'{HERE}/shots.py').read())
globals()['shot_' + SHOT]()

# ---------------------------------------------------------------- render
r = sc.render; r.engine = 'CYCLES'; r.resolution_x, r.resolution_y, r.resolution_percentage = W, H, 100
pr = bpy.context.preferences.addons['cycles'].preferences; pr.compute_device_type = 'METAL'; pr.get_devices()
for d in pr.devices: d.use = d.type == 'METAL'
cy = sc.cycles; cy.device = 'GPU'; cy.samples = SPP; cy.use_adaptive_sampling = True; cy.adaptive_threshold = .03; cy.use_denoising = True; cy.denoiser = 'OPENIMAGEDENOISE'; cy.denoising_use_gpu = True
cy.max_bounces = 6; cy.diffuse_bounces = 2; cy.glossy_bounces = 3; cy.transmission_bounces = 6; cy.sample_clamp_indirect = 6; cy.caustics_reflective = cy.caustics_refractive = False
r.use_motion_blur = True; r.motion_blur_shutter = .5; r.use_persistent_data = True
sc.view_settings.view_transform = 'Raw'; r.image_settings.file_format = 'OPEN_EXR'; r.image_settings.color_depth = '16'; r.image_settings.exr_codec = 'DWAA'; r.image_settings.color_mode = 'RGB'
os.makedirs(OUT, exist_ok=True); import time
for f in frames():
    p = f'{OUT}/{f:04d}.exr'
    if os.path.exists(p): continue
    a = time.time(); sc.frame_set(f); r.filepath = p; bpy.ops.render.render(write_still=True); print(f'FRAME {f} {time.time() - a:.1f}s', flush=True)
