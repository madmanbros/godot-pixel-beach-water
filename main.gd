extends Node
# WATER TEST: the reel's beach water (simulated waves running up the sand, foam, see-through shallows),
# with fish swimming in it and Glowdune's mirror-camera reflections, and sand that the water moves: the backwash
# cuts channels down the beach that join and grow back inland, the sand settles out as bars and fans where the
# flow slows, steep banks slump, the boulders stand while the sand around them is scoured. No two runs end up the
# same: every reset sorts the sand grains a little differently (how fast a flow must run to move them), and the
# flow does the rest. The water itself is the same as ever: same waves, same foam, same clear water.
# Keys: WASD walk, V iso/top, wheel or Z zoom, LMB pour water, 0-3 wave height, T reflections on/off,
#       E sand moving on/off, [ ] sand speed, R reset water and sand, H help, F11 fullscreen, Esc quit.
const SIM := preload("res://sim.gd")
const BEACH := preload("res://beach.gd")
const SH := preload("res://shaders.gd")
const VW := 640
const VH := 360
const PPU0 := 11.3137085          # screen pixels per world unit at zoom 1 (8 * sqrt 2: one cell is 2.26 pixels)
const N := 192
const L := 0.2
const WMAP := 38.4

var beach
var sim
var view: SubViewport
var cam: Camera3D
var refl_vp: SubViewport
var refl_cam: Camera3D
var screen: TextureRect
var help: Label
var info: Label
var mats := {}
var hero: Sprite3D
var hero_pos := Vector3.ZERO
var hero_face := 1
var hero_t := 0.0
var hero_moving := false
var hero_depth := 0.0
var fish: Array = []
var state_img: Image
var read_t := 0.0
var view_mode := "iso"
var zoom := 1
var pic := 1                      # picture: 0 pixel art (640x360), 1 crisp (x2), 2 ultra crisp (the screen's own pixels)
var rs := 2                       # picture pixels per art pixel
const PIC_NAMES := ["Pixel art", "Crisp", "Ultra crisp"]
var cam_target := Vector3.ZERO
var refl_enabled := true
var rng := RandomNumberGenerator.new()
var mode := ""                    # "", "demo" (scripted tour, loops), "shots" (scripted tour, saves pictures, quits)
var clock := 0.0
var shot_dir := ""
var shots_done := {}
var demo_dir := Vector2.ZERO
var demo_target := Vector3.ZERO
var rock_list: Array = []         # [{"mesh", "xf", "mi", "cells", "base_y"}]: the boulders, and the cells they stand on
var sand_img: Image               # the sand, read back from the simulation now and then (hero, plants, shells, boulders)
var rock_img: Image
var h0 := PackedFloat32Array()    # the sand at the last reset, and its bedrock
var rock0 := PackedFloat32Array()
var plant_nodes: Array = []
var shell_nodes: Array = []
var beach_seed := 0

func _ready() -> void:
	rng.seed = 5
	var args := OS.get_cmdline_user_args()
	if "demo" in args: mode = "demo"
	if "pixel" in args: pic = 0
	if "ultra" in args: pic = 2
	if "lapse" in args: mode = "lapse"; shot_dir = OS.get_environment("SHOT_DIR") if OS.get_environment("SHOT_DIR") != "" else ProjectSettings.globalize_path("user://lapse"); DirAccess.make_dir_recursive_absolute(shot_dir)
	if "shots" in args: mode = "shots"; shot_dir = OS.get_environment("SHOT_DIR") if OS.get_environment("SHOT_DIR") != "" else ProjectSettings.globalize_path("user://shots")
	if mode == "shots": DirAccess.make_dir_recursive_absolute(shot_dir)
	beach = BEACH.new(); beach.build()
	_build_rocks()
	beach_seed = 1 if mode != "" else int(Time.get_unix_time_from_system()) % 100000
	h0 = beach.h.duplicate(); rock0 = beach.rockh.duplicate()
	sim = SIM.new(); sim.grain_seed = beach_seed; add_child(sim); sim.setup(beach.h, beach.depth0, rock0); sim.river = beach.river
	if "still" in args: sim.erosion = false              # (checks) the sand held still: the water exactly as the original
	if "morfac" in OS.get_environment("WT_ARGS"): sim.morfac = float(OS.get_environment("WT_ARGS").split("=")[1])
	_make_view()
	_make_terrain(); _make_water(); _make_props(); _make_hero(); _make_fish()
	_make_reflection()
	_make_screen()
	hero_pos = beach.hero_start; cam_target = Vector3(WMAP * 0.5, 0.4, WMAP * 0.5)
	get_viewport().size_changed.connect(_layout); _layout()

# ---------------------------------------------------------------- the picture: a 640x360 3D view, scaled up in whole pixels
func _make_view() -> void:
	view = SubViewport.new(); view.size = Vector2i(VW, VH); view.own_world_3d = true; view.msaa_3d = Viewport.MSAA_DISABLED
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS; view.transparent_bg = false
	add_child(view)                                   # after the simulation, so it draws this tick's water
	cam = Camera3D.new(); cam.projection = Camera3D.PROJECTION_ORTHOGONAL; cam.near = 0.1; cam.far = 200.0
	var env := Environment.new(); env.background_mode = Environment.BG_COLOR; env.background_color = Color("5c7168"); env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam.environment = env; view.add_child(cam); cam.current = true

func _make_screen() -> void:
	var cl := CanvasLayer.new(); add_child(cl)
	var bg := ColorRect.new(); bg.color = Color("2b3631"); bg.set_anchors_preset(Control.PRESET_FULL_RECT); cl.add_child(bg)
	screen = TextureRect.new(); screen.texture = view.get_texture(); screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; screen.stretch_mode = TextureRect.STRETCH_SCALE; cl.add_child(screen)
	help = Label.new(); help.position = Vector2(12, 8); help.add_theme_font_size_override("font_size", 15); help.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8)); help.add_theme_constant_override("outline_size", 4)
	help.text = "WATER TEST\nWASD walk   V iso/top   Wheel/Z zoom\nLMB pour water   0-3 waves   T reflections\nE sand moves on/off   [ ] sand speed\nP picture: pixel / crisp / ultra crisp\nR reset water + sand   H hide this   F11 fullscreen"
	cl.add_child(help)
	info = Label.new(); info.add_theme_font_size_override("font_size", 13); info.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8)); info.add_theme_constant_override("outline_size", 4); cl.add_child(info)
	if mode != "": help.visible = false; info.visible = false

func _layout() -> void:
	var ws := Vector2(get_viewport().get_visible_rect().size)
	var fit := maxi(1, int(floor(min(ws.x / VW, ws.y / VH))))
	rs = [1, mini(2, fit), fit][pic]
	view.size = Vector2i(VW * rs, VH * rs); refl_vp.size = view.size
	var k := maxi(1, int(floor(min(ws.x / (VW * rs), ws.y / (VH * rs)))))
	screen.size = Vector2(VW * rs, VH * rs) * k; screen.position = ((ws - screen.size) * 0.5).floor()
	for key in ["terrain", "water", "water_side"]: mats[key].set_shader_parameter("px_scale", float(rs))
	info.position = Vector2(12, ws.y - 26)

# ---------------------------------------------------------------- the sand: one height-field mesh plus the board's sides
func _grid_mesh(heights: bool) -> ArrayMesh:
	var v := PackedVector3Array(); var nrm := PackedVector3Array(); var idx := PackedInt32Array()
	v.resize(N * N); nrm.resize(N * N)
	for j in N:
		for i in N:
			var b: float = beach.h[j * N + i] if heights else 0.0
			v[j * N + i] = Vector3((i + 0.5) * L, b, (j + 0.5) * L)
			if heights:
				var bl: float = beach.h[j * N + maxi(i - 1, 0)]; var br: float = beach.h[j * N + mini(i + 1, N - 1)]
				var bt: float = beach.h[posmod(j - 1, N) * N + i]; var bb: float = beach.h[posmod(j + 1, N) * N + i]
				nrm[j * N + i] = Vector3(bl - br, 2.0 * L, bt - bb).normalized()
			else: nrm[j * N + i] = Vector3.UP
	for j in N - 1:
		for i in N - 1:
			var a := j * N + i
			idx.append_array([a, a + 1, a + N, a + 1, a + N + 1, a + N])
	var arr := []; arr.resize(Mesh.ARRAY_MAX); arr[Mesh.ARRAY_VERTEX] = v; arr[Mesh.ARRAY_NORMAL] = nrm; arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new(); m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr); return m

func _shader(code: String) -> ShaderMaterial:
	var sm := ShaderMaterial.new(); var s := Shader.new(); s.code = code; sm.shader = s; return sm

func _edges() -> Array:      # the four edges of the board, as lists of (i, j) cells walked in order
	var e := [[], [], [], []]
	for i in N: e[0].append(Vector2i(i, 0)); e[1].append(Vector2i(i, N - 1))
	for j in N: e[2].append(Vector2i(0, j)); e[3].append(Vector2i(N - 1, j))
	return e

func _make_terrain() -> void:
	var mi := MeshInstance3D.new(); mi.mesh = _grid_mesh(true); mi.layers = 2
	mi.custom_aabb = AABB(Vector3(0, -6, 0), Vector3(WMAP, 12, WMAP))     # the shader moves the ground: never cull it
	mats["terrain"] = _shader(SH.TERRAIN); mats["terrain"].set_shader_parameter("dep", sim.depth_texture()); mi.material_override = mats["terrain"]; view.add_child(mi)
	var v := PackedVector3Array(); var idx := PackedInt32Array(); var col := PackedColorArray()
	for ed in _edges():
		for k in ed.size() - 1:
			var c0: Vector2i = ed[k]; var c1: Vector2i = ed[k + 1]; var base := v.size()
			for c in [c0, c1]:
				var p := Vector3((c.x + 0.5) * L, beach.h[c.y * N + c.x], (c.y + 0.5) * L)
				v.append(p); v.append(Vector3(p.x, -3.0, p.z)); col.append(Color(1, 0, 0)); col.append(Color(0, 0, 0))
			idx.append_array([base, base + 2, base + 1, base + 2, base + 3, base + 1])
	var arr := []; arr.resize(Mesh.ARRAY_MAX); arr[Mesh.ARRAY_VERTEX] = v; arr[Mesh.ARRAY_COLOR] = col; arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new(); m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var sk := MeshInstance3D.new(); sk.mesh = m; sk.layers = 2; sk.custom_aabb = AABB(Vector3(-1, -6, -1), Vector3(WMAP + 2, 12, WMAP + 2))
	mats["skirt"] = _shader(SH.SKIRT); sk.material_override = mats["skirt"]; view.add_child(sk)
	_bind_sand()

# the sand textures change once the sand starts to move (and on a reset): every material that draws it follows
func _bind_sand() -> void:
	var mv: Texture2D = sim.moved_texture()
	if mats.get("_mv") == mv and mats.get("_ht") == sim.height_texture(): return
	mats["_mv"] = mv; mats["_ht"] = sim.height_texture()
	for key in ["terrain", "skirt", "water", "water_side"]:
		if mats.has(key): mats[key].set_shader_parameter("hgt", sim.height_texture()); mats[key].set_shader_parameter("hgd", mv)
	mats["terrain"].set_shader_parameter("rockt", sim.rock_texture())

# ---------------------------------------------------------------- the water: a grid lifted by the simulation, plus its sides
func _make_water() -> void:
	var mi := MeshInstance3D.new(); mi.mesh = _grid_mesh(false); mi.layers = 2
	mi.custom_aabb = AABB(Vector3(0, -4, 0), Vector3(WMAP, 8, WMAP))     # the shader moves the vertices: never cull it
	mats["water"] = _shader(SH.WATER); mi.material_override = mats["water"]; view.add_child(mi)
	var v := PackedVector3Array(); var col := PackedColorArray(); var idx := PackedInt32Array()
	var eds := _edges()
	for e in [0, 1, 3]:                                 # the two shore ends and the sea edge (inland is dune)
		var ed: Array = eds[e]
		for k in ed.size() - 1:
			var c0: Vector2i = ed[k]; var c1: Vector2i = ed[k + 1]; var base := v.size()
			for c in [c0, c1]:
				var p := Vector3((c.x + 0.5) * L, 0.0, (c.y + 0.5) * L)
				v.append(p); col.append(Color(1, 0, 0)); v.append(p); col.append(Color(0, 0, 0))
			idx.append_array([base, base + 2, base + 1, base + 2, base + 3, base + 1])
	var arr := []; arr.resize(Mesh.ARRAY_MAX); arr[Mesh.ARRAY_VERTEX] = v; arr[Mesh.ARRAY_COLOR] = col; arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new(); m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var sd := MeshInstance3D.new(); sd.mesh = m; sd.layers = 2; sd.custom_aabb = AABB(Vector3(-1, -4, -1), Vector3(WMAP + 2, 8, WMAP + 2))
	mats["water_side"] = _shader(SH.WATER.replace("cull_back", "cull_disabled")); mats["water_side"].set_shader_parameter("side", 1.0); sd.material_override = mats["water_side"]; view.add_child(sd)
	for key in ["water", "water_side"]:
		mats[key].set_shader_parameter("dep", sim.depth_texture()); mats[key].set_shader_parameter("hgt", sim.height_texture())
	mats.erase("_mv"); _bind_sand()

# ---------------------------------------------------------------- dune plants, the rock, shells
func _flat(mesh: Mesh) -> ArrayMesh:
	var st := SurfaceTool.new(); st.create_from(mesh, 0); st.deindex(); st.generate_normals(); return st.commit()
func _merge(parts: Array) -> ArrayMesh:          # [[mesh, Transform3D], ...] -> one flat-shaded mesh
	var st := SurfaceTool.new(); st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in parts: st.append_from(p[0], 0, p[1])
	st.deindex(); st.generate_normals(); return st.commit()
func _prop_mat(lit: String, mid: String, dark: String, sway := 0.0) -> ShaderMaterial:
	var m := _shader(SH.PROP); m.set_shader_parameter("c_lit", Color(lit)); m.set_shader_parameter("c_mid", Color(mid)); m.set_shader_parameter("c_dark", Color(dark)); m.set_shader_parameter("sway", sway); return m

# The rock: a lumpy, flat-shaded boulder sitting on the flats, and a smaller one beside it. Each is rasterised into
# the ground (the top of the rock over every cell it covers), so the water runs round it instead of through it,
# and the ground under it is rock, which the water wears away KROCK times slower than sand.
func _build_rocks() -> void:
	var top := PackedFloat32Array(); top.resize(N * N); top.fill(-INF)
	for r in 2:
		var sp := SphereMesh.new(); sp.radius = 1.0; sp.height = 2.0; sp.radial_segments = 8; sp.rings = 5
		var st := SurfaceTool.new(); st.create_from(sp, 0); var arrs := st.commit_to_arrays(); var vs: PackedVector3Array = arrs[Mesh.ARRAY_VERTEX]
		var nz := FastNoiseLite.new(); nz.seed = 3 + r; nz.frequency = 1.3
		for k in vs.size():
			var q: Vector3 = vs[k]; vs[k] = q * (1.0 + 0.28 * nz.get_noise_3dv(q * 1.7)); if vs[k].y < -0.2: vs[k].y = -0.2
		arrs[Mesh.ARRAY_VERTEX] = vs; var am := ArrayMesh.new(); am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrs)
		var s := 1.0 if r == 0 else 0.45
		var pos: Vector3 = beach.rock + (Vector3.ZERO if r == 0 else Vector3(1.5, 0, 1.2)) + Vector3(0, 0.15 * s, 0)
		pos.y = beach.height_at(pos.x, pos.z) + 0.1 * s
		var tn := Node3D.new(); tn.scale = Vector3(1.55, 1.05, 1.3) * s; tn.position = pos; tn.rotation.y = 0.6 + r     # placed exactly as a node places it
		var xf := tn.transform; tn.free()
		var mesh := _flat(am)
		var cells := PackedInt32Array()
		var faces := mesh.get_faces()
		for f in range(0, faces.size(), 3):
			var a: Vector3 = xf * faces[f]; var b: Vector3 = xf * faces[f + 1]; var c: Vector3 = xf * faces[f + 2]
			var i0 := maxi(0, int(floor(minf(a.x, minf(b.x, c.x)) / L))); var i1 := mini(N - 1, int(ceil(maxf(a.x, maxf(b.x, c.x)) / L)))
			var j0 := int(floor(minf(a.z, minf(b.z, c.z)) / L)); var j1 := int(ceil(maxf(a.z, maxf(b.z, c.z)) / L))
			var den := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
			if absf(den) < 1e-9: continue
			for j in range(j0, j1 + 1):
				for i in range(i0, i1 + 1):
					var x := (i + 0.5) * L; var z := (j + 0.5) * L
					var w1 := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / den
					var w2 := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / den
					var w3 := 1.0 - w1 - w2
					if w1 < -1e-6 or w2 < -1e-6 or w3 < -1e-6: continue
					var k := posmod(j, N) * N + i
					top[k] = maxf(top[k], w1 * a.y + w2 * b.y + w3 * c.y)
					if not cells.has(k): cells.append(k)
		rock_list.append({"mesh": mesh, "xf": xf, "scl": Vector3(1.55, 1.05, 1.3) * s, "rot": 0.6 + r, "cells": cells, "base_y": pos.y})
	beach.stamp_rocks(top)

func reset_all() -> void:
	beach_seed += 1
	sim.reset(beach.depth0, h0, rock0, beach_seed)
	sand_img = null; rock_img = null

func _make_props() -> void:
	var bush := SphereMesh.new(); bush.radius = 0.30; bush.height = 0.40; bush.radial_segments = 6; bush.rings = 3
	var bush_m := _flat(bush)
	var leaf := CylinderMesh.new(); leaf.top_radius = 0.0; leaf.bottom_radius = 0.05; leaf.height = 0.55; leaf.radial_segments = 4; leaf.rings = 1
	var parts := []
	for k in 7:
		var a := TAU * k / 7.0
		parts.append([leaf, Transform3D(Basis(Vector3.UP, a), Vector3.ZERO) * Transform3D(Basis(Vector3.RIGHT, 0.65 - 0.2 * (k % 2)), Vector3(0, 0.25, 0))])
	var agave_m := _merge(parts)
	var col := CylinderMesh.new(); col.top_radius = 0.085; col.bottom_radius = 0.095; col.height = 0.85; col.radial_segments = 6; col.rings = 1
	var arm := CylinderMesh.new(); arm.top_radius = 0.06; arm.bottom_radius = 0.065; arm.height = 0.35; arm.radial_segments = 6; arm.rings = 1
	var cactus_m := _merge([[col, Transform3D(Basis(), Vector3(0, 0.42, 0))], [arm, Transform3D(Basis(), Vector3(0.16, 0.55, 0))], [arm, Transform3D(Basis(Vector3.FORWARD, 1.57), Vector3(0.09, 0.38, 0)).scaled_local(Vector3(1, 0.45, 1))],
		[arm, Transform3D(Basis(), Vector3(-0.15, 0.45, 0)).scaled_local(Vector3(1, 0.8, 1))], [arm, Transform3D(Basis(Vector3.FORWARD, -1.57), Vector3(-0.08, 0.31, 0)).scaled_local(Vector3(1, 0.4, 1))]])
	var blade := CylinderMesh.new(); blade.top_radius = 0.0; blade.bottom_radius = 0.025; blade.height = 0.42; blade.radial_segments = 3; blade.rings = 1
	parts = []
	for k in 6: parts.append([blade, Transform3D(Basis(Vector3.UP, k * 1.1), Vector3.ZERO) * Transform3D(Basis(Vector3.RIGHT, 0.25 + 0.12 * (k % 3)), Vector3(0, 0.2, 0))])
	var grass_m := _merge(parts)
	var m_bush := [_prop_mat("c9a35a", "9a7a40", "5e4626", 0.08), _prop_mat("a8a64e", "7c7c34", "4a4a20", 0.08)]
	var m_agave := _prop_mat("8fae4e", "5f7f34", "3a5222", 0.05)
	var m_cactus := _prop_mat("78a048", "527a32", "33501f", 0.0)
	var m_grass := _prop_mat("d8c27a", "a88f52", "6e5c34", 0.25)
	for p in beach.plants:
		var mi := MeshInstance3D.new(); mi.layers = 1
		match String(p["k"]):
			"bush": mi.mesh = bush_m; mi.material_override = m_bush[rng.randi() % 2]
			"agave": mi.mesh = agave_m; mi.material_override = m_agave
			"cactus": mi.mesh = cactus_m; mi.material_override = m_cactus
			_: mi.mesh = grass_m; mi.material_override = m_grass
		mi.position = p["p"] + Vector3(0, 0.02, 0); mi.rotation.y = p["r"]; mi.scale = Vector3.ONE * float(p["s"]); view.add_child(mi)
		plant_nodes.append([mi, p])
	# the boulders (built and set into the ground by _build_rocks before the water starts)
	for rk in rock_list:
		var mi := MeshInstance3D.new(); mi.mesh = rk["mesh"]; mi.layers = 1; mi.material_override = _prop_mat("7a5e52", "52403a", "33282a")
		mi.scale = rk["scl"]; mi.position = rk["xf"].origin; mi.rotation.y = rk["rot"]; view.add_child(mi); rk["mi"] = mi
	var arm2 := BoxMesh.new(); arm2.size = Vector3(0.30, 0.03, 0.07)
	parts = []
	for k in 5: parts.append([arm2, Transform3D(Basis(Vector3.UP, k * TAU / 5.0), Vector3.ZERO) * Transform3D(Basis(), Vector3(0.13, 0, 0))])
	var star_m := _merge(parts)
	var shell := SphereMesh.new(); shell.radius = 0.09; shell.height = 0.08; shell.radial_segments = 6; shell.rings = 2
	var shell_m := _flat(shell)
	for s in beach.shells:
		var mi := MeshInstance3D.new(); mi.layers = 1
		if s["star"]: mi.mesh = star_m; mi.material_override = _prop_mat("e8583a", "c03a24", "8a2618")
		else: mi.mesh = shell_m; mi.material_override = _prop_mat("f4d2c4", "d8a898", "a87868")
		mi.position = s["p"] + Vector3(0, 0.03, 0); mi.rotation.y = rng.randf() * TAU; view.add_child(mi)
		shell_nodes.append([mi, s])

# ---------------------------------------------------------------- the hero (the game's mage sprite) and the fish
func _sprite(tex: String, hf: int, vf: int) -> Sprite3D:
	var s := Sprite3D.new(); s.texture = load(tex); s.hframes = hf; s.vframes = vf; s.pixel_size = 1.0 / PPU0
	s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST; s.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD; s.shaded = false; s.double_sided = true
	return s

func _make_hero() -> void:
	hero = _sprite("res://art/c_hero_m.png", 8, 4); hero.billboard = BaseMaterial3D.BILLBOARD_ENABLED; hero.offset = Vector2(0, 16); hero.layers = 1
	view.add_child(hero)

func _make_fish() -> void:
	var tries := 0
	while fish.size() < 16 and tries < 4000:
		tries += 1
		var p := Vector3(rng.randf_range(WMAP * 0.80, WMAP - 1.0), 0, rng.randf_range(0.5, WMAP - 0.5))
		var b: float = beach.height_at(p.x, p.z)
		if b > -0.7: continue
		var f := {"p": p, "a": rng.randf() * TAU, "spd": rng.randf_range(0.7, 1.4), "ph": rng.randf() * 10.0, "turn": 0.0}
		# drawn after the water (it does not write depth) and tinted by the water above it: a fish just under
		# the surface is bright, one lower down fades into the turquoise
		f["s"] = _sprite("res://art/fx_fish.png", 8, 1); f["s"].layers = 2; f["s"].alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED; f["s"].render_priority = 2; view.add_child(f["s"])
		f["sh"] = _sprite("res://art/fx_fishshadow.png", 2, 1); f["sh"].layers = 2; f["sh"].modulate = Color("1f5c52"); view.add_child(f["sh"])
		fish.append(f)

func _update_fish(delta: float) -> void:
	for f in fish:
		var p: Vector3 = f["p"]
		f["turn"] = lerpf(f["turn"], sin(clock * 0.7 + f["ph"]) * 0.9, delta * 0.8)
		var a: float = f["a"] + f["turn"] * delta
		var spd: float = f["spd"]
		var away := Vector2(p.x - hero_pos.x, p.z - hero_pos.z)
		if away.length() < 2.6 and hero_depth > 0.05:                     # scatter from a wading hero
			a = lerp_angle(a, atan2(away.y, away.x), delta * 4.0); spd *= 2.4
		var ahead := Vector2(p.x, p.z) + Vector2(cos(a), sin(a)) * 1.2
		if beach.height_at(ahead.x, ahead.y) > -0.65 or ahead.x > WMAP - 0.6 or ahead.y < 0.6 or ahead.y > WMAP - 0.6:
			a += delta * 3.0                                              # shallow or the edge ahead: turn away
		f["a"] = a
		p.x += cos(a) * spd * delta; p.z += sin(a) * spd * delta
		var b: float = beach.height_at(p.x, p.z)
		var surf: float = b + _water_depth_at(p.x, p.z)
		var below: float = 0.22 + 0.25 * (0.5 + 0.5 * sin(clock * 0.4 + f["ph"]))                  # swims up and down a little
		p.y = maxf(b + 0.1, surf - below)
		f["p"] = p
		var s: Sprite3D = f["s"]; s.position = p
		s.modulate = Color(1, 1, 1).lerp(Color(0.16, 0.58, 0.55), clampf((surf - p.y) * 1.1, 0.0, 0.62))
		s.basis = Basis(Vector3.UP, -a) * Basis(Vector3.RIGHT, -PI * 0.5)  # lying flat, nose along the heading
		s.frame = int(clock * (6.0 + spd * 4.0) + f["ph"] * 3.0) % 8
		var sh: Sprite3D = f["sh"]; sh.position = Vector3(p.x + 0.12, b + 0.03, p.z + 0.08); sh.basis = s.basis; sh.frame = s.frame % 2

# The sand as the simulation has it now, back on the CPU: the hero walks on it, plants and shells ride it (sand
# heaped over a shell buries it, scoured away it drops), and a boulder sinks by however much rock was worn off its top.
func _follow_sand() -> void:
	if sand_img == null: return
	for j in N:
		for i in N:
			var c := sand_img.get_pixel(i, j); beach.h[j * N + i] = c.r + c.g
	for pn in plant_nodes:
		var p: Vector3 = pn[1]["p"]; pn[0].position.y = beach.height_at(p.x, p.z) + 0.02
	for sn in shell_nodes:
		var p: Vector3 = sn[1]["p"]; var b: float = beach.height_at(p.x, p.z)
		sn[0].position.y = b + 0.03
		var i := clampi(int(p.x / L), 0, N - 1); var j := posmod(int(p.z / L), N)
		sn[0].visible = b - h0[j * N + i] < 0.06                  # buried under new sand
	if rock_img != null:
		for rk in rock_list:
			var wear := 0.0; var top := -INF; var ktop := -1
			for k in rk["cells"]:
				if h0[k] > top: top = h0[k]; ktop = k
			if ktop >= 0:
				var c := rock_img.get_pixel(ktop % N, ktop / N); wear = maxf(0.0, rock0[ktop] - (c.r + c.g))
			var mi: MeshInstance3D = rk["mi"]; mi.position.y = rk["base_y"] - wear

func _water_depth_at(x: float, z: float) -> float:
	if state_img == null: return max(0.0, -beach.height_at(x, z))
	var i := clampi(int(x / L), 0, N - 1); var j := posmod(int(z / L), N)
	var c := state_img.get_pixel(i, j); return c.r + c.g

func _update_hero(delta: float) -> void:
	var dir := Vector2.ZERO
	if mode == "":
		dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		if Input.is_physical_key_pressed(KEY_A): dir.x -= 1
		if Input.is_physical_key_pressed(KEY_D): dir.x += 1
		if Input.is_physical_key_pressed(KEY_W): dir.y -= 1
		if Input.is_physical_key_pressed(KEY_S): dir.y += 1
		dir = dir.limit_length(1.0)
	else: dir = demo_dir
	hero_moving = dir.length() > 0.1
	if hero_moving:
		# screen directions -> ground directions
		var right := Vector3(0.70710678, 0, -0.70710678) if view_mode == "iso" else Vector3(1, 0, 0)
		var down := Vector3(0.70710678, 0, 0.70710678) if view_mode == "iso" else Vector3(0, 0, 1)
		var mv := (right * dir.x + down * dir.y).normalized()
		var spd := 3.6 * (0.55 if hero_depth > 0.15 else 1.0)
		var np := hero_pos + mv * spd * delta
		np.x = clampf(np.x, 0.4, WMAP - 0.4); np.z = clampf(np.z, 0.4, WMAP - 0.4)
		if beach.height_at(np.x, np.z) > -0.75 and _water_depth_at(np.x, np.z) < 0.95: hero_pos = np   # no further than chest deep
		if abs(dir.x) >= abs(dir.y): hero_face = 0 if dir.x > 0 else 2
		else: hero_face = 1 if dir.y > 0 else 3
	hero_t += delta
	hero_pos.y = beach.height_at(hero_pos.x, hero_pos.z)
	hero.position = hero_pos
	var f := (2 + int(hero_t * 8.0) % 4) if hero_moving else (int(hero_t * 2.0) % 2)
	hero.frame = hero_face * 8 + f
	hero_depth = _water_depth_at(hero_pos.x, hero_pos.z)
	mats["water"].set_shader_parameter("hero_p", Vector4(hero_pos.x, hero_pos.y, hero_pos.z, 1.0 if hero_depth > 0.04 else 0.0))

# ---------------------------------------------------------------- Glowdune's reflections, copied from its main.gd
# A second camera draws the world again from below: at the main camera's mirror image in the plane refl_h.
# It sees only what stands up (the plants, the rock, the hero); the sand, the water and the fish are on
# layer 2, which it leaves out. The water shader looks the mirrored point up in that picture.
func _make_reflection() -> void:
	refl_vp = SubViewport.new(); refl_vp.size = Vector2i(VW, VH); refl_vp.transparent_bg = true; refl_vp.msaa_3d = Viewport.MSAA_DISABLED
	refl_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.add_child(refl_vp)                           # no world of its own: it shares the view's world
	refl_cam = Camera3D.new(); refl_cam.projection = Camera3D.PROJECTION_ORTHOGONAL; refl_cam.near = cam.near; refl_cam.far = cam.far
	refl_cam.cull_mask = 1
	var renv := Environment.new(); renv.background_mode = Environment.BG_CLEAR_COLOR; renv.tonemap_mode = Environment.TONE_MAPPER_LINEAR; refl_cam.environment = renv
	refl_vp.add_child(refl_cam); refl_cam.current = true
	for key in ["water"]:
		mats[key].set_shader_parameter("refl_tex", refl_vp.get_texture()); mats[key].set_shader_parameter("refl_on", 1.0)

func _update_reflection() -> void:
	var h := 0.0                                      # sea level: water above or below it only shifts the lookup
	refl_cam.position = Vector3(cam.position.x, 2.0 * h - cam.position.y, cam.position.z)
	refl_cam.rotation_degrees = Vector3(-cam.rotation_degrees.x, cam.rotation_degrees.y, 0.0)
	refl_cam.size = cam.size
	var wm: ShaderMaterial = mats["water"]
	wm.set_shader_parameter("refl_on", 1.0 if refl_enabled else 0.0)
	wm.set_shader_parameter("refl_h", h); wm.set_shader_parameter("cam_size", cam.size)
	var rview := Projection(refl_cam.global_transform.affine_inverse())
	wm.set_shader_parameter("refl_mat", refl_cam.get_camera_projection() * rview)

# ---------------------------------------------------------------- camera: orthographic, snapped to whole picture pixels
func ppu() -> float: return PPU0 * zoom * rs

func _update_camera(delta: float) -> void:
	var want := cam_target
	if zoom > 1 or view_mode == "top": want = hero_pos if mode == "" else cam_target
	if mode == "" and zoom == 1 and view_mode == "iso": want = Vector3(WMAP * 0.5, 0.4, WMAP * 0.5)
	var follow := cam.get_meta("follow", want) as Vector3
	follow = follow.lerp(want, min(1.0, delta * 5.0)); cam.set_meta("follow", follow)
	if view_mode == "top":
		var half := VH * rs * 0.5 / ppu(); follow.z = clampf(follow.z, half - 1.0, WMAP - half + 1.0)
		cam.rotation_degrees = Vector3(-90, 0, 0)
	else: cam.rotation_degrees = Vector3(-30, 45, 0)
	cam.size = VH * rs / ppu()
	var fwd := -cam.global_transform.basis.z
	var p := follow - fwd * 60.0
	var r := cam.global_transform.basis.x; var u := cam.global_transform.basis.y
	var pr := p.dot(r); var pu := p.dot(u); var k := ppu()
	p += r * (round(pr * k) / k - pr) + u * (round(pu * k) / k - pu)
	cam.position = p
	for key in ["water", "water_side"]: mats[key].set_shader_parameter("ppu", k); mats[key].set_shader_parameter("view_dir", cam.global_transform.basis.z)

# ---------------------------------------------------------------- input
func _cursor_world() -> Variant:
	var mp := get_viewport().get_mouse_position() - screen.position
	var k := screen.size.x / view.size.x
	var vp := mp / k
	if vp.x < 0 or vp.y < 0 or vp.x > view.size.x or vp.y > view.size.y: return null
	var o := cam.project_ray_origin(vp); var dn := cam.project_ray_normal(vp)
	var t := 0.0
	while t < 200.0:
		var q := o + dn * t
		if q.x >= 0 and q.z >= 0 and q.x <= WMAP and q.z <= WMAP and q.y <= max(beach.height_at(q.x, q.z), 0.0): return q
		t += 0.05
	return null

func _unhandled_input(e: InputEvent) -> void:
	if mode != "": return
	if e is InputEventKey and e.pressed and not e.echo:
		match e.physical_keycode:
			KEY_V: view_mode = "top" if view_mode == "iso" else "iso"
			KEY_Z: zoom = 2 if zoom == 1 else 1
			KEY_T: refl_enabled = not refl_enabled
			KEY_P: pic = (pic + 1) % 3; _layout()
			KEY_R: reset_all()
			KEY_E: sim.erosion = not sim.erosion
			KEY_BRACKETLEFT: sim.morfac = maxf(1.0, sim.morfac * 0.5)
			KEY_BRACKETRIGHT: sim.morfac = minf(256.0, sim.morfac * 2.0)
			KEY_H: help.visible = not help.visible
			KEY_0: sim.waves = 0.0
			KEY_1: sim.waves = 0.5
			KEY_2: sim.waves = 1.0
			KEY_3: sim.waves = 1.8
			KEY_F11: DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)
			KEY_ESCAPE: get_tree().quit()
	if e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP: zoom = 2
		if e.button_index == MOUSE_BUTTON_WHEEL_DOWN: zoom = 1

func _process(delta: float) -> void:
	clock += delta
	if mode != "": _script()
	elif Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		var q = _cursor_world()
		sim.pour = Vector4(q.x / WMAP, q.z / WMAP, 0.03, 2.5) if q != null else Vector4.ZERO
	else: sim.pour = Vector4.ZERO
	read_t -= delta
	if read_t <= 0.0:
		read_t = 0.2; state_img = sim.read_state()
		if sim.morph_live: sand_img = sim.read_sand(); rock_img = sim.read_rock(); _follow_sand()
	_bind_sand()
	_update_hero(delta); _update_fish(delta); _update_camera(delta); _update_reflection()
	if info.visible: info.text = "%d fps   waves %.1f   reflections %s   %s x%d   picture: %s (P)   sand: %s" % [Engine.get_frames_per_second(), sim.waves, "on" if refl_enabled else "off", view_mode, zoom, PIC_NAMES[pic], ("moving x%d (E, [ ])" % int(sim.morfac)) if sim.erosion else "still (E)"]

# ---------------------------------------------------------------- the scripted tour (for the video and the checks)
var lapse_n := 0
func _lapse() -> void:
	# (checks) the sand from above over many minutes of simulated time: TPF ticks per frame, a picture every EVERY ticks
	view_mode = "top" if not "iso" in OS.get_cmdline_user_args() else "iso"; zoom = 1; cam_target = Vector3(WMAP * 0.5, 0.0, WMAP * 0.5)
	if not sim.paused: sim.paused = true
	var tpf := 1               # one tick per frame: the simulation's viewports render once per frame
	var every := int(OS.get_environment("EVERY")) if OS.get_environment("EVERY") != "" else 600
	var total := int(OS.get_environment("TOTAL")) if OS.get_environment("TOTAL") != "" else 36000
	if OS.get_environment("NOERO") != "": sim.erosion = false
	for k in tpf: sim.tick()
	if sim.batches >= lapse_n * every + 8:
		view.get_texture().get_image().save_png(shot_dir + "/l_%03d.png" % lapse_n)
		var si: Image = sim.read_sand(); var tot := 0.0; var lo := 0.0; var hi_ := 0.0
		for j in N:
			for i in N:
				var c := si.get_pixel(i, j); var dz: float = c.r + c.g - h0[j * N + i]; tot += c.r + c.g + sim.morfac * (c.b + c.a) * 0.001
				lo = minf(lo, dz); hi_ = maxf(hi_, dz)
		print("LAPSE %d t=%.0fs sand+carried=%.4f  deepest cut %.3f  highest fill %.3f" % [lapse_n, sim.t, tot, lo, hi_])
		lapse_n += 1
	if sim.batches >= total: get_tree().quit()

func _script() -> void:
	if mode == "lapse": _lapse(); return
	var t := fmod(clock, 40.0) if mode == "demo" else clock
	demo_dir = Vector2.ZERO; sim.pour = Vector4.ZERO
	var sea_c := Vector3(WMAP * 0.74, 0.0, beach.rock.z - 3.0)
	if t < 6.0: view_mode = "iso"; zoom = 1; cam_target = Vector3(WMAP * 0.5, 0.4, WMAP * 0.5)
	elif t < 13.0: zoom = 2; cam_target = sea_c
	elif t < 21.0:
		zoom = 2; cam_target = hero_pos
		# walk from the sand bar down into the river and out into the shallows
		var goal := Vector3(WMAP * 0.74, 0, beach.hero_start.z - 2.0)
		var dv := goal - hero_pos
		if dv.length() > 0.3:
			var right := Vector3(0.70710678, 0, -0.70710678); var down := Vector3(0.70710678, 0, 0.70710678)
			demo_dir = Vector2(dv.dot(right), dv.dot(down)).normalized()
	elif t < 26.0: zoom = 2; cam_target = Vector3(WMAP * 0.88, -1.0, WMAP * 0.5)
	elif t < 32.0: view_mode = "top"; zoom = 1; cam_target = Vector3(WMAP * 0.5, 0, beach.hero_start.z)
	elif t < 38.0:
		view_mode = "iso"; zoom = 2; cam_target = Vector3(WMAP * 0.30, 1.0, beach.hero_start.z + 6.0)
		sim.pour = Vector4(0.22, (beach.hero_start.z + 7.0) / WMAP, 0.03, 2.5)
	else: zoom = 1; cam_target = Vector3(WMAP * 0.5, 0.4, WMAP * 0.5)
	if mode == "demo" and t >= 38.0 and t < 38.05: reset_all()
	if mode == "shots":
		var list := [[4.0, "a_overview"], [10.0, "b_shore_zoom"], [19.5, "c_hero_wading"], [24.5, "d_fish"], [30.0, "e_top"], [37.0, "f_pour"]]
		for q in 8: list.append([8.0 + q * 0.5, "w%d" % q])
		for s in list:
			if t >= s[0] and not shots_done.has(s[1]):
				shots_done[s[1]] = true
				view.get_texture().get_image().save_png(shot_dir + "/" + s[1] + ".png")
		if t > 37.5: get_tree().quit()
