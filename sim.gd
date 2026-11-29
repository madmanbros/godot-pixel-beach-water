extends Node
# Shallow water on the graphics card: the "virtual pipes" model (Mei, Decaudin & Hu 2007, "Fast Hydraulic
# Erosion Simulation and Visualization on GPU"), now with moving sand (MORPH_SHADER below): the water picks sand
# up where it runs fast, carries it, drops it where it slows, and slopes steeper than sand can stand slump.
# Every grid cell holds a column of water; four pipes per cell carry water to the neighbours, driven by the
# difference in water surface height. Waves are pushed in from the sea edge, a river runs in from inland.
#
# Textures (half floats; every value is kept as a high part + a low part, which gives about 20 bits):
#   B   sand height (static): the beach as drawn, exactly as it always was
#   BD  r,g how far the sand has moved from B (hi, lo), b,a sand carried in the water (hi, lo, in mm). All zero until
#       the sand moves, and zero wherever it has not: there the water reads exactly the heights it always did
#   R   r,g bedrock height (hi, lo): the boulders and the rock under the sand, which wear far slower than sand
#   F   outflow through the four pipes (to -x, +x, -z, +z), split over two textures FH + FL
#   D   r = depth (high), g = depth (low), b = foam, a = wet (1 = under water now, fades as the sand dries)
# One step = three passes (FH, FL, D). SUB steps run per tick, TICK ticks per second, whatever the frame rate.
# The grid wraps along z (the shore), so waves never meet a side wall.

const N := 192                 # cells per side
const L := 0.2                 # cell size (world units)
const DT := 1.0 / 240.0        # one step
const SUB := 4                 # steps per tick
const TICK := 1.0 / 60.0       # SUB * DT: the simulation runs in real time

const COMMON := """
const float N = 192.0; const float L = 0.2; const float G = 9.81; const float DT = 1.0 / 240.0; const float S = 16.0;
uniform sampler2D B : filter_nearest, repeat_enable;
uniform sampler2D BD : filter_nearest, repeat_enable;
uniform sampler2D D : filter_nearest, repeat_enable;
uniform sampler2D FH : filter_nearest, repeat_enable;
uniform sampler2D FL : filter_nearest, repeat_enable;
float hi(float x) { return unpackHalf2x16(packHalf2x16(vec2(x, 0.0))).x; }
vec4 hi4(vec4 v) { return vec4(hi(v.x), hi(v.y), hi(v.z), hi(v.w)); }
float dep(vec2 uv) { vec4 d = texture(D, uv); return d.r + d.g; }
float bedh(vec2 uv) { vec4 m = texture(BD, uv); return texture(B, uv).r + (m.r + m.g); }
vec4 flx(vec2 uv) { return texture(FH, uv) + texture(FL, uv); }
"""

const FLUX_SHADER := """shader_type canvas_item;
render_mode blend_disabled;
""" + COMMON + """
uniform float lo = 0.0;            // 0: write the high part, 1: the low part
uniform float sponge = 1.0;        // the sea edge soaks up waves that come back from the beach
void fragment() {
	vec2 px = floor(UV * N); vec2 uv = (px + 0.5) / N;
	vec2 ex = vec2(1.0 / N, 0.0); vec2 ez = vec2(0.0, 1.0 / N);
	float b0 = bedh(uv); float d0 = dep(uv); float h0 = b0 + d0;
	vec4 bn = vec4(bedh(uv - ex), bedh(uv + ex), bedh(uv - ez), bedh(uv + ez));
	vec4 hn = bn + vec4(dep(uv - ex), dep(uv + ex), dep(uv - ez), dep(uv + ez));
	// the pipe between two cells is as deep as the water over the higher of the two beds: so waves run at
	// sqrt(g * depth) like real shallow water: fast out at sea, slowing in the shallows, where they steepen
	vec4 hf = max(vec4(0.0), max(vec4(h0), hn) - max(vec4(b0), bn));
	vec4 f = flx(uv);
	f *= max(0.0, 1.0 - DT * (0.15 + 2.0 / (1.0 + d0 * 25.0)));       // bottom friction, strongest in thin water
	f += DT * G * hf * (vec4(h0) - hn);                                // momentum: surface slope -> flow
	f = max(f, vec4(0.0));
	if (px.x < 0.5) f.x = 0.0;                                         // inland edge and sea edge are closed
	if (px.x > N - 1.5) f.y = 0.0;
	float sp = clamp((px.x - (N - S)) / S, 0.0, 1.0) * sponge;
	f.xy *= 1.0 - 0.10 * sp * sp;
	float tot = f.x + f.y + f.z + f.w;
	if (tot > 0.0) f *= min(1.0, d0 * L * L / (tot * DT));             // never send out more water than the cell holds
	vec4 h = hi4(f);
	COLOR = lo > 0.5 ? f - h : h;
}
"""

const DEPTH_SHADER := """shader_type canvas_item;
render_mode blend_disabled;
""" + COMMON + """
uniform float t = 0.0;             // simulation time of this step
uniform float waves = 1.0;         // wave height multiplier
uniform float sponge = 1.0;
uniform vec4 river = vec4(0.0);    // x: centre row (cells), y: half width, z: inflow (depth per second), w: unused
uniform vec4 pour = vec4(0.0);     // x, y: uv, z: radius (uv), w: depth per second
float foam_at(vec2 uvp) {          // bilinear read of the foam layer (the textures are nearest)
	vec2 p = uvp * N - 0.5; vec2 i = floor(p); vec2 f = p - i;
	float a = texture(D, (i + vec2(0.5, 0.5)) / N).b; float b = texture(D, (i + vec2(1.5, 0.5)) / N).b;
	float c = texture(D, (i + vec2(0.5, 1.5)) / N).b; float d = texture(D, (i + vec2(1.5, 1.5)) / N).b;
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float swell(float tt, float z) {   // the sea: two wave trains crossing at a slant, arriving in sets
	float Z = N * L;
	float env = 0.78 + 0.32 * sin(tt * 0.19) + 0.10 * sin(tt * 0.71 + 1.0);
	return waves * env * (0.30 * sin(6.2832 * (tt / 4.2 + z / Z)) + 0.12 * sin(6.2832 * (tt / 2.9 - 2.0 * z / Z) + 1.3));
}
void fragment() {
	vec2 px = floor(UV * N); vec2 uv = (px + 0.5) / N;
	vec2 ex = vec2(1.0 / N, 0.0); vec2 ez = vec2(0.0, 1.0 / N);
	vec4 s0 = texture(D, uv); float d0 = s0.r + s0.g; float b0 = bedh(uv);
	vec4 fc = flx(uv); vec4 fl = flx(uv - ex); vec4 fr = flx(uv + ex); vec4 ft = flx(uv - ez); vec4 fb = flx(uv + ez);
	float fin = fl.y + fr.x + ft.w + fb.z;
	float fout = fc.x + fc.y + fc.z + fc.w;
	float d1 = d0 + DT * (fin - fout) / (L * L);
	float rise = (d1 - d0) / DT;                                   // how fast the flow is lifting the water here
	// velocity, from the water that passed through the cell
	float dm = max(0.5 * (d0 + d1), 0.002);
	vec2 v = vec2(fl.y - fc.x + fc.y - fr.x, ft.w - fc.z + fc.w - fb.z) * 0.5 / (L * dm);
	float sv = length(v); if (sv > 6.0) v *= 6.0 / sv;
	// the sea edge follows the swell
	float sp = clamp((px.x - (N - S)) / S, 0.0, 1.0) * sponge;
	if (sp > 0.0) d1 = mix(d1, max(0.0, swell(t, px.y * L) - b0), 0.06 * sp * sp);
	// the river comes in at the inland edge
	if (px.x < 2.5 && abs(px.y - river.x) < river.y) d1 += DT * river.z;
	if (pour.w > 0.0) { float r = distance(uv, pour.xy); if (r < pour.z) d1 += DT * pour.w * (1.0 - r / pour.z); }
	d1 = max(d1, 0.0);
	// foam: made where the water runs fast for its depth (a breaking wave) and where a thin edge races up the
	// sand; carried by the flow; left behind on the sand as a froth line when the water drains away
	float foam;
	if (d1 > 0.003) {
		foam = foam_at(uv - v * DT / (L * N)) * exp(-DT / 2.6);        // trails stay a while, streaked out by the flow
		// a breaking wave: the front of the water rising fast in the shallows (a steady river or a pool never does)
		// (breaking needs the rise to be large for the depth: out at sea a swell lifts the water slowly)
		foam += DT * 18.0 * clamp((rise - 0.25 - 0.9 * d1) * 1.8, 0.0, 1.0) * step(d1, 0.7) * step(0.05, d0) * step(b0, 0.1) * step(v.x, 0.0) * (1.0 - sp);     // breakers: below sea level, running shoreward     // only in water already there (a flood onto dry sand is not a breaker)
		// the run-up: a thin sheet racing INLAND up the beach (toward -x) after a wave breaks. A river or poured
		// water runs down toward the sea, so it never foams, however fast it runs
		if (d1 < 0.08 && v.x < -0.45 && rise > 0.04) foam += DT * 6.0 * clamp(-v.x - 0.45, 0.0, 1.0);
	} else {
		foam = s0.b * exp(-DT / 4.5);
	}
	foam = clamp(foam, 0.0, 1.0);
	float wet = d1 > 0.004 ? 1.0 : max(0.0, s0.a - DT / 12.0);
	float h = hi(d1);
	COLOR = vec4(h, d1 - h, foam, wet);
}
"""

# ---------------------------------------------------------------- the sand
# Runs after every water step, on that step's own pipe flows, so sand and water are moved by the same numbers.
#   1 carry: each cell's sand-in-the-water leaves with exactly the share of its water that left through each pipe,
#     and arrives with the water in the neighbour (nothing is created or lost: what one cell sends, one receives)
#   2 pick up / drop: water running faster than UC can hold sand (more when it runs downhill, less uphill); below
#     what it can hold it picks sand up off the bed, above it the sand settles out. Water that drains away drops
#     all it carries. Where the sand is gone the bedrock (and the boulders) wear away, KROCK times slower
#   3 slump: two neighbours further apart in height than sand can stand (steeper dry, gentler under water) share
#     sand until they are not; equal and opposite, from the higher cell's own sand only
# MORFAC: the sand moves MORFAC times faster than the water that moves it (the "morphological factor" coastal
# models use, Roelvink 2006), so a beach reshapes in minutes rather than months. The quantity kept exactly is
# sand on the bed + MORFAC x sand in the water.
const MORPH_SHADER := """shader_type canvas_item;
render_mode blend_disabled;
""" + COMMON + """
uniform sampler2D R : filter_nearest, repeat_enable;      // bedrock (hi, lo)
uniform sampler2D D1 : filter_nearest, repeat_enable;     // the depth after this step (D: before it)
uniform sampler2D GR : filter_nearest, repeat_enable;     // the grains: how hard each cell's sand is to move (0.85 - 1.15, new at every reset)
uniform float out_rock = 0.0;                              // 0: write sand + carried sand, 1: write the bedrock
uniform float morfac = 12.0;
uniform float sponge = 1.0;
uniform vec4 river = vec4(0.0);
const float SS = 1000.0;      // carried sand is kept in millimetres (half floats lose very small numbers)
const float UC = 0.30;        // flow speed (m/s) that starts to move the sand
const float KC = 0.020;       // how much sand a flow can hold: KC * (speed - UC)^2, as a share of its depth
const float KE = 1.6;         // pick-up rate (1/s)
const float KD = 1.1;         // settling rate (1/s)
const float KROCK = 0.0005;   // rock wears this much slower than sand
const float KT = 0.8;         // slumping rate (1/s)
const float CIN = 0.0025;     // the river brings sand with it (share of its water)
const float BMAX = 0.0015;    // the most the bed may rise or fall in one step (m): 0.36 m/s
float rk(vec2 uv) { vec4 r = texture(R, uv); return r.r + r.g; }
float sedm(vec2 uv) { vec4 e = texture(BD, uv); return (e.b + e.a) / SS; }
vec4 share(vec2 uv) {          // the share of a cell's water that left through each pipe in this step
	vec4 f = flx(uv) * DT / (max(dep(uv), 1e-6) * L * L);
	float t = f.x + f.y + f.z + f.w; return t > 1.0 ? f / t : f;
}
float slump(float b0, float r0, float w0, vec2 un) {
	vec4 dn = texture(D, un); float bn = bedh(un); float diff = bn - b0;
	float T = L * mix(0.72, 0.52, max(w0, step(0.003, dn.r + dn.g)));
	float over = abs(diff) - T;
	if (over <= 0.0) return 0.0;
	float sand_hi = diff > 0.0 ? max(bn - rk(un), 0.0) : max(b0 - r0, 0.0);
	float m = min(min(KT * DT * morfac * over, over * 0.24), sand_hi * 0.2);
	return diff > 0.0 ? m : -m;
}
void fragment() {
	vec2 px = floor(UV * N); vec2 uv = (px + 0.5) / N;
	vec2 ex = vec2(1.0 / N, 0.0); vec2 ez = vec2(0.0, 1.0 / N);
	bool xl = px.x < 0.5; bool xr = px.x > N - 1.5;               // inland and sea edges are closed (z wraps)
	vec4 e0 = texture(BD, uv); float base = texture(B, uv).r; float b0 = base + (e0.r + e0.g); float s0 = (e0.b + e0.a) / SS; float r0 = rk(uv);
	float d0 = dep(uv); vec4 dd1 = texture(D1, uv); float d1 = dd1.r + dd1.g;
	// 1 carry
	vec4 q0 = share(uv);
	float s = s0 * (1.0 - (q0.x + q0.y + q0.z + q0.w));
	if (!xl) s += sedm(uv - ex) * share(uv - ex).y;
	if (!xr) s += sedm(uv + ex) * share(uv + ex).x;
	s += sedm(uv - ez) * share(uv - ez).w + sedm(uv + ez) * share(uv + ez).z;
	if (px.x < 2.5 && abs(px.y - river.x) < river.y) s += DT * river.z * CIN;
	// 2 pick up / drop, by the flow through this cell in this step (the same velocity the water step works out)
	vec4 fc = flx(uv); vec4 fl = flx(uv - ex); vec4 fr = flx(uv + ex); vec4 ft = flx(uv - ez); vec4 fb = flx(uv + ez);
	float dm = max(0.5 * (d0 + d1), 0.002);
	vec2 v = vec2(fl.y - fc.x + fc.y - fr.x, ft.w - fc.z + fc.w - fb.z) * 0.5 / (L * dm);
	float u = length(v);
	vec2 gb = vec2((xr ? b0 : bedh(uv + ex)) - (xl ? b0 : bedh(uv - ex)), bedh(uv + ez) - bedh(uv - ez)) / (2.0 * L);
	float down = u > 1e-4 ? -dot(v / u, gb) : 0.0;                // > 0: running downhill
	float uc = UC * texture(GR, uv).r;                             // coarser, better packed sand here, finer there
	float ce = min(KC * pow(max(u - uc, 0.0), 2.0) * clamp(1.0 + 3.0 * down, 0.25, 3.0), 0.08);
	float cap = d1 < 0.002 ? 0.0 : ce * min(dm, 0.5);             // deep water stirs only the layer near the bed
	float sp = clamp((px.x - (N - S)) / S, 0.0, 1.0) * sponge;
	float mf = morfac * (1.0 - sp);                                // the sea edge is a made-up boundary: no sand moves there
	float avail = max(b0 - r0, 0.0);
	float er_s = 0.0; float er_r = 0.0; float dp = 0.0;
	if (cap > s) {
		float want = KE * DT * (cap - s);
		er_s = min(want, 0.2 * avail / max(mf, 1e-3));
		if (avail < 0.002) er_r = (want - er_s) * KROCK;
		if (mf <= 0.0) { er_s = 0.0; er_r = 0.0; }
	} else {
		dp = d1 < 0.002 ? s : KD * DT * (s - cap);
	}
	// the bed may move at most BMAX per step: at high sand speeds a sudden jump in the ground under the water would
	// throw the surface about and the waves would feed it back. Capping what is picked up or dropped (not the result)
	// keeps every grain accounted for: what isn't dropped this step stays in the water.
	float lim = BMAX / max(mf, 1e-3);
	er_s = min(er_s, lim); er_r = min(er_r, lim); dp = min(dp, lim);
	float bn = b0 + mf * (dp - er_s - er_r);
	float rn = r0 - mf * er_r;
	float sn = max(s - dp + er_s + er_r, 0.0);
	// 3 slump
	if (mf > 0.0) {
		float w0 = step(0.003, d0);
		if (!xl) bn += slump(b0, r0, w0, uv - ex);
		if (!xr) bn += slump(b0, r0, w0, uv + ex);
		bn += slump(b0, r0, w0, uv - ez) + slump(b0, r0, w0, uv + ez);
	}
	bn = max(bn, rn);
	if (out_rock > 0.5) { float h = hi(rn); COLOR = vec4(h, rn - h, 0.0, 1.0); }
	else { float dl = bn - base; float h = hi(dl); float hs = hi(sn * SS); COLOR = vec4(h, dl - h, hs, sn * SS - hs); }
}
"""

var steps: Array = []          # [{"fh": SubViewport, "fl": ..., "d": ..., "mfh": ShaderMaterial, "mfl": ..., "md": ...}]
var b_tex: ImageTexture
var init_tex: ImageTexture
var zero_tex: ImageTexture
var t := 0.0
var acc := 0.0
var batches := 0
var waves := 1.0
var sponge := 1.0
var river := Vector4.ZERO
var pour := Vector4.ZERO
var paused := false
var erosion := true            # the sand moves
var morfac := 12.0
var r_start: ImageTexture      # (unused name kept free)
var r_init: ImageTexture
var morph_live := false        # the sand has moved at least once since the last reset (the water then reads it)
var grain_tex: ImageTexture    # every reset sorts the grains differently: no two beaches end up the same
var grain_seed := 1

func depth_texture() -> Texture2D: return steps[SUB - 1]["d"].get_texture()
func height_texture() -> Texture2D: return b_tex          # the beach as drawn (r)
func moved_texture() -> Texture2D: return steps[SUB - 1]["e"].get_texture() if morph_live else zero_tex     # r + g: how far the sand has moved, b + a: carried (mm)
func rock_texture() -> Texture2D: return steps[SUB - 1]["r"].get_texture() if morph_live else r_init

func setup(heights: PackedFloat32Array, depth0: PackedFloat32Array, rock := PackedFloat32Array()) -> void:
	var bi := Image.create_from_data(N, N, false, Image.FORMAT_RF, heights.to_byte_array()); b_tex = ImageTexture.create_from_image(bi)
	_set_sand(heights, rock)
	var zero := PackedFloat32Array(); zero.resize(N * N * 4); zero_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RGBAF, zero.to_byte_array()))
	set_initial(depth0)
	var fsh := Shader.new(); fsh.code = FLUX_SHADER; var dsh := Shader.new(); dsh.code = DEPTH_SHADER; var msh := Shader.new(); msh.code = MORPH_SHADER
	for k in SUB:
		var st := {}
		for key in ["fh", "fl", "d", "e", "r"]:
			var vp := SubViewport.new(); vp.size = Vector2i(N, N); vp.use_hdr_2d = true; vp.transparent_bg = true; vp.disable_3d = true
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED; vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
			var cr := ColorRect.new(); cr.size = Vector2(N, N); var m := ShaderMaterial.new(); m.shader = dsh if key == "d" else (msh if key in ["e", "r"] else fsh); cr.material = m
			if key == "fl": m.set_shader_parameter("lo", 1.0)
			if key == "r": m.set_shader_parameter("out_rock", 1.0)
			m.set_shader_parameter("B", b_tex); m.set_shader_parameter("BD", zero_tex); vp.add_child(cr); add_child(vp); st[key] = vp; st["m" + key] = m
		steps.append(st)
	_wire(true)

# The sand is not the same everywhere: grains a little coarser or better packed here, finer there (how fast a flow
# must run to move them, +-15 %). It does nothing to the water; but once the sand moves, these tiny differences
# decide which channel wins, so every reset grows a different beach.
func make_grains(seed_: int) -> void:
	grain_seed = seed_
	var r := RandomNumberGenerator.new(); r.seed = seed_
	var g := PackedFloat32Array(); g.resize(N * N)
	for k in N * N: g[k] = r.randf_range(0.85, 1.15)
	grain_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RF, g.to_byte_array()))

func _set_sand(heights: PackedFloat32Array, rock: PackedFloat32Array) -> void:
	if grain_tex == null: make_grains(grain_seed)
	if rock.is_empty():                                  # no rock given: deep sand
		rock = heights.duplicate()
		for k in rock.size(): rock[k] -= 50.0
	var r := PackedFloat32Array(); r.resize(N * N * 4)
	for k in N * N: r[k * 4] = rock[k]; r[k * 4 + 3] = 1.0
	r_init = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RGBAF, r.to_byte_array()))

func set_initial(depth0: PackedFloat32Array) -> void:
	var a := PackedFloat32Array(); a.resize(N * N * 4)
	for i in N * N: a[i * 4] = depth0[i]; a[i * 4 + 3] = 1.0 if depth0[i] > 0.004 else 0.0
	init_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RGBAF, a.to_byte_array()))

func reset(depth0: PackedFloat32Array, heights := PackedFloat32Array(), rock := PackedFloat32Array(), grains := -1) -> void:
	set_initial(depth0); batches = 0; t = 0.0; morph_live = false
	if grains >= 0: make_grains(grains)
	if not heights.is_empty():
		_set_sand(heights, rock); b_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RF, heights.to_byte_array()))
	_wire(true)

# Each step reads the step before it. The first step of a tick reads the last step of the previous tick
# (viewports render in tree order, so that texture still holds last tick's result), or the start state.
func _wire(first: bool) -> void:
	for k in SUB:
		var st: Dictionary = steps[k]
		var dsrc: Texture2D; var fhsrc: Texture2D; var flsrc: Texture2D
		if k == 0:
			if first: dsrc = init_tex; fhsrc = zero_tex; flsrc = zero_tex
			else: dsrc = steps[SUB - 1]["d"].get_texture(); fhsrc = steps[SUB - 1]["fh"].get_texture(); flsrc = steps[SUB - 1]["fl"].get_texture()
		else:
			dsrc = steps[k - 1]["d"].get_texture(); fhsrc = steps[k - 1]["fh"].get_texture(); flsrc = steps[k - 1]["fl"].get_texture()
		for key in ["mfh", "mfl"]: st[key].set_shader_parameter("D", dsrc); st[key].set_shader_parameter("FH", fhsrc); st[key].set_shader_parameter("FL", flsrc)
		# the depth pass reads this step's new fluxes and the previous depth
		st["md"].set_shader_parameter("D", dsrc); st["md"].set_shader_parameter("FH", st["fh"].get_texture()); st["md"].set_shader_parameter("FL", st["fl"].get_texture())
		# the sand the water runs over: the fixed heights until the sand first moves; then, with the sand moving,
		# the sand as the step before this one left it; with it stopped, the sand as it was left
		var bsrc: Texture2D = zero_tex
		if k > 0 and erosion: bsrc = steps[k - 1]["e"].get_texture()
		elif morph_live: bsrc = steps[SUB - 1]["e"].get_texture()
		for key in ["mfh", "mfl", "md"]: st[key].set_shader_parameter("B", b_tex); st[key].set_shader_parameter("BD", bsrc)
		# the sand pass: the sand and bedrock before this step, this step's flows, the depth before and after
		var esrc: Texture2D; var rsrc: Texture2D
		if k == 0:
			esrc = steps[SUB - 1]["e"].get_texture() if morph_live else zero_tex; rsrc = steps[SUB - 1]["r"].get_texture() if morph_live else r_init
		else:
			esrc = steps[k - 1]["e"].get_texture(); rsrc = steps[k - 1]["r"].get_texture()
		for key in ["me", "mr"]:
			var m: ShaderMaterial = st[key]
			m.set_shader_parameter("B", b_tex); m.set_shader_parameter("BD", esrc); m.set_shader_parameter("R", rsrc); m.set_shader_parameter("D", dsrc); m.set_shader_parameter("D1", st["d"].get_texture())
			m.set_shader_parameter("FH", st["fh"].get_texture()); m.set_shader_parameter("FL", st["fl"].get_texture()); m.set_shader_parameter("GR", grain_tex)

func _process(delta: float) -> void:
	if steps.is_empty() or paused: return
	acc += delta
	if acc < TICK and batches > 0: return
	acc = fmod(acc, TICK) if acc >= TICK else 0.0       # at most one tick per frame: a slow machine runs the sea slower, never unstable
	tick()

func tick() -> void:
	_wire(batches == 0)
	for k in SUB:
		var st: Dictionary = steps[k]
		for key in ["mfh", "mfl"]: st[key].set_shader_parameter("sponge", sponge)
		var md: ShaderMaterial = st["md"]
		md.set_shader_parameter("t", t + k * DT); md.set_shader_parameter("waves", waves); md.set_shader_parameter("sponge", sponge)
		md.set_shader_parameter("river", river); md.set_shader_parameter("pour", pour)
		for key in ["fh", "fl", "d"]: st[key].render_target_update_mode = SubViewport.UPDATE_ONCE
		for key in ["me", "mr"]: st[key].set_shader_parameter("morfac", morfac); st[key].set_shader_parameter("sponge", sponge); st[key].set_shader_parameter("river", river)
		for key in ["e", "r"]: st[key].render_target_update_mode = SubViewport.UPDATE_ONCE if erosion else SubViewport.UPDATE_DISABLED
	if erosion: morph_live = true          # (the water of this tick still ran over the sand as it was before it)
	t += SUB * DT; batches += 1

# Read the water back to the CPU (for the hero's wading and the tests). A GPU read: use sparingly.
func read_state() -> Image:
	return depth_texture().get_image()
func read_sand() -> Image:                 # r: height (the beach + how far the sand moved), g 0, b + a: carried sand (mm)
	var mi: Image = moved_texture().get_image(); mi.convert(Image.FORMAT_RGBAF)
	var base: Image = b_tex.get_image()
	for j in N:
		for i in N:
			var c := mi.get_pixel(i, j); c.r = base.get_pixel(i, j).r + (c.r + c.g); c.g = 0.0; mi.set_pixel(i, j, c)
	return mi
func read_rock() -> Image:
	return rock_texture().get_image()
