extends Node
# Shallow water on the graphics card: the "virtual pipes" model (Mei, Decaudin & Hu 2007, "Fast Hydraulic
# Erosion Simulation and Visualization on GPU"), without the erosion part: the sand never moves.
# Every grid cell holds a column of water; four pipes per cell carry water to the neighbours, driven by the
# difference in water surface height. Waves are pushed in from the sea edge, a river runs in from inland.
#
# Textures (half floats; every value is kept as a high part + a low part, which gives about 20 bits):
#   B   sand height (static)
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
uniform sampler2D D : filter_nearest, repeat_enable;
uniform sampler2D FH : filter_nearest, repeat_enable;
uniform sampler2D FL : filter_nearest, repeat_enable;
float hi(float x) { return unpackHalf2x16(packHalf2x16(vec2(x, 0.0))).x; }
vec4 hi4(vec4 v) { return vec4(hi(v.x), hi(v.y), hi(v.z), hi(v.w)); }
float dep(vec2 uv) { vec4 d = texture(D, uv); return d.r + d.g; }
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
	float b0 = texture(B, uv).r; float d0 = dep(uv); float h0 = b0 + d0;
	vec4 bn = vec4(texture(B, uv - ex).r, texture(B, uv + ex).r, texture(B, uv - ez).r, texture(B, uv + ez).r);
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
	vec4 s0 = texture(D, uv); float d0 = s0.r + s0.g; float b0 = texture(B, uv).r;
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

func depth_texture() -> Texture2D: return steps[SUB - 1]["d"].get_texture()
func height_texture() -> Texture2D: return b_tex

func setup(heights: PackedFloat32Array, depth0: PackedFloat32Array) -> void:
	var bi := Image.create_from_data(N, N, false, Image.FORMAT_RF, heights.to_byte_array()); b_tex = ImageTexture.create_from_image(bi)
	var zero := PackedFloat32Array(); zero.resize(N * N * 4); zero_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RGBAF, zero.to_byte_array()))
	set_initial(depth0)
	var fsh := Shader.new(); fsh.code = FLUX_SHADER; var dsh := Shader.new(); dsh.code = DEPTH_SHADER
	for k in SUB:
		var st := {}
		for key in ["fh", "fl", "d"]:
			var vp := SubViewport.new(); vp.size = Vector2i(N, N); vp.use_hdr_2d = true; vp.transparent_bg = true; vp.disable_3d = true
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED; vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
			var cr := ColorRect.new(); cr.size = Vector2(N, N); var m := ShaderMaterial.new(); m.shader = dsh if key == "d" else fsh; cr.material = m
			if key == "fl": m.set_shader_parameter("lo", 1.0)
			m.set_shader_parameter("B", b_tex); vp.add_child(cr); add_child(vp); st[key] = vp; st["m" + key] = m
		steps.append(st)
	_wire(true)

func set_initial(depth0: PackedFloat32Array) -> void:
	var a := PackedFloat32Array(); a.resize(N * N * 4)
	for i in N * N: a[i * 4] = depth0[i]; a[i * 4 + 3] = 1.0 if depth0[i] > 0.004 else 0.0
	init_tex = ImageTexture.create_from_image(Image.create_from_data(N, N, false, Image.FORMAT_RGBAF, a.to_byte_array()))

func reset(depth0: PackedFloat32Array) -> void:
	set_initial(depth0); batches = 0; t = 0.0; _wire(true)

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

func _process(delta: float) -> void:
	if steps.is_empty() or paused: return
	acc += delta
	if acc < TICK and batches > 0: return
	acc = fmod(acc, TICK) if acc >= TICK else 0.0       # at most one tick per frame: a slow machine runs the sea slower, never unstable
	tick()

func tick() -> void:
	if batches == 1: _wire(false)
	for k in SUB:
		var st: Dictionary = steps[k]
		for key in ["mfh", "mfl"]: st[key].set_shader_parameter("sponge", sponge)
		var md: ShaderMaterial = st["md"]
		md.set_shader_parameter("t", t + k * DT); md.set_shader_parameter("waves", waves); md.set_shader_parameter("sponge", sponge)
		md.set_shader_parameter("river", river); md.set_shader_parameter("pour", pour)
		for key in ["fh", "fl", "d"]: st[key].render_target_update_mode = SubViewport.UPDATE_ONCE
	t += SUB * DT; batches += 1

# Read the water back to the CPU (for the hero's wading and the tests). A GPU read: use sparingly.
func read_state() -> Image:
	return depth_texture().get_image()
