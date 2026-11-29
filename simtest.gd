extends Node
# Numerical checks of the water simulation (run under a real GL context: xvfb + opengl3).
#   1 a still pool stays still            2 a dam break conserves its water and levels out
#   3 waves on the real beach stay finite and move the shoreline   4 the river reaches the sea
#   (1-5 with the sand held still: the water exactly as before the sand could move)
#   6-12 the moving sand: still water moves none, nothing is lost, flowing water cuts and fills, steep sand slumps,
#   rock wears far slower than sand, the beach reshapes and stays sane, and no two runs are the same
const SIM := preload("res://sim.gd")
const BEACH := preload("res://beach.gd")
var N := SIM.N
var fails := 0

func ok(c: bool, msg: String) -> void:
	print(("PASS " if c else "FAIL ") + msg)
	if not c: fails += 1

func stats(img: Image, b: PackedFloat32Array) -> Dictionary:
	var vol := 0.0; var mx := 0.0; var mn := 1e9; var wet := 0; var foam := 0.0; var nan := false
	for j in N:
		for i in N:
			var c := img.get_pixel(i, j); var d := c.r + c.g
			if is_nan(d) or is_inf(d): nan = true; continue
			vol += d; mx = max(mx, d); mn = min(mn, d); foam = max(foam, c.b)
			if d > 0.004: wet += 1
	return {"vol": vol, "max": mx, "min": mn, "wet": wet, "foam": foam, "nan": nan}

func run(sim, ticks: int) -> void:
	for k in ticks:
		sim.tick(); await RenderingServer.frame_post_draw

func make(b: PackedFloat32Array, d: PackedFloat32Array, erode := false, rock := PackedFloat32Array()):
	var s = SIM.new(); s.paused = true; s.erosion = erode; add_child(s); s.setup(b, d, rock); return s

func sand_stats(s, b0: PackedFloat32Array) -> Dictionary:    # the sand against where it started
	var img: Image = s.read_sand(); var tot := 0.0; var tot0 := 0.0; var moved := 0.0; var cut := 0.0; var fill := 0.0; var carried := 0.0; var nan := false
	for j in N:
		for i in N:
			var c := img.get_pixel(i, j); var b: float = c.r + c.g
			if is_nan(b): nan = true; continue
			var sm: float = (c.b + c.a) * 0.001
			tot += b + s.morfac * sm; tot0 += b0[j * N + i]; carried = max(carried, sm)
			var dz: float = b - b0[j * N + i]; moved += abs(dz); cut = min(cut, dz); fill = max(fill, dz)
	return {"tot": tot, "tot0": tot0, "moved": moved, "cut": cut, "fill": fill, "carried": carried, "nan": nan, "img": img}

func _ready() -> void:
	await get_tree().process_frame
	# ---- 1 still pool: flat bed at -1, water to 0, no waves, no sponge
	var b := PackedFloat32Array(); b.resize(N * N); b.fill(-1.0); var d := PackedFloat32Array(); d.resize(N * N); d.fill(1.0)
	var s = make(b, d); s.waves = 0.0; s.sponge = 0.0
	await run(s, 300); var st := stats(s.read_state(), b)
	ok(not st["nan"] and abs(st["max"] - 1.0) < 0.0005 and abs(st["min"] - 1.0) < 0.0005, "still pool stays flat after 20 s (depth %.5f .. %.5f)" % [st["min"], st["max"]])
	ok(st["foam"] < 0.01, "still pool makes no foam (%.3f)" % st["foam"])
	s.queue_free()
	# ---- 2 dam break: deep half and shallow half, closed basin
	for j in N:
		for i in N: d[j * N + i] = 1.5 if i < N / 2 else 0.5
	s = make(b, d); s.waves = 0.0; s.sponge = 0.0
	var v0 := 0.0
	for x in d: v0 += x
	await run(s, 30); var st1 := stats(s.read_state(), b)
	var img1: Image = s.read_state(); var c_front := img1.get_pixel(N / 2 + 6, 10); var c_far := img1.get_pixel(N / 2 + 20, 10)
	ok(c_front.r + c_front.g > 0.7 and c_far.r + c_far.g < 0.52, "after 0.5 s the bore has run about 1.5 m into the shallow half, not 4 m (%.3f at 1.2 m, %.3f at 4 m)" % [c_front.r + c_front.g, c_far.r + c_far.g])
	await run(s, 1200); var st2 := stats(s.read_state(), b)
	ok(not st2["nan"] and abs(st2["vol"] - v0) / v0 < 0.001, "dam break conserves water after 20 s (%.1f -> %.1f, %.4f%%)" % [v0, st2["vol"], 100.0 * abs(st2["vol"] - v0) / v0])
	await run(s, 2400); var st3 := stats(s.read_state(), b)
	ok(st3["max"] - st3["min"] < st2["max"] - st2["min"] and abs(st3["vol"] - v0) / v0 < 0.002, "the sloshing dies down (range %.3f at 20 s, %.3f at 60 s) and water is still conserved" % [st2["max"] - st2["min"], st3["max"] - st3["min"]])
	s.queue_free()
	# ---- 3 the real beach: waves for 90 s
	var bc = BEACH.new(); bc.build()
	s = make(bc.h, bc.depth0); s.river = bc.river
	var wet_seen := {}
	var vmax := 0.0
	for k in 18:
		await run(s, 300); var sb := stats(s.read_state(), bc.h); wet_seen[sb["wet"]] = true; vmax = max(vmax, sb["max"])
		if sb["nan"]: ok(false, "beach went NaN at %d s" % (k * 5)); break
	var ws: Array = wet_seen.keys(); ws.sort()
	ok(vmax < 4.0, "beach: deepest water stays sane over 90 s (%.2f)" % vmax)
	ok(ws[-1] - ws[0] > 200, "beach: the waves move the waterline (wet cells %d .. %d)" % [ws[0], ws[-1]])
	var img3: Image = s.read_state(); var fmax := 0.0; var froth := 0
	for j in N:
		for i in N:
			var c := img3.get_pixel(i, j); fmax = max(fmax, c.b)
			if c.r + c.g < 0.004 and c.b > 0.15: froth += 1
	ok(fmax > 0.4, "beach: breaking waves make foam (%.2f)" % fmax)
	ok(froth > 10, "beach: froth is left on the sand (%d cells)" % froth)
	# ---- 4 the river reaches the sea: the channel cells near the beach are wet
	var rw := 0; var rn := 0
	for p in bc.channel_samples:
		rn += 1; var c := img3.get_pixel(p.x, p.y)
		if c.r + c.g > 0.01: rw += 1
	ok(rn > 0 and rw > rn * 0.8, "river: %d of %d channel cells have water" % [rw, rn])
	# ---- 5 water poured on the dunes runs down without foaming (only breaking waves foam)
	s.pour = Vector4(0.22, 0.5, 0.03, 2.5)
	await run(s, 600); s.pour = Vector4.ZERO
	var img5: Image = s.read_state(); var pf := 0.0; var pw := 0
	for j in range(int(N * 0.35), int(N * 0.65)):
		for i in range(0, int(N * 0.40)):
			var c := img5.get_pixel(i, j)
			if c.r + c.g > 0.01: pw += 1; pf = max(pf, c.b)
	ok(pw > 200 and pf < 0.15, "poured water runs over the dunes (%d wet cells) without foam (max %.2f)" % [pw, pf])
	s.queue_free()
	await erosion_checks()
	print("SIMTEST fails=%d" % fails)
	get_tree().quit(1 if fails > 0 else 0)

func erosion_checks() -> void:
	# ---- 6 still water moves no sand
	var b := PackedFloat32Array(); b.resize(N * N); b.fill(-1.0); var d := PackedFloat32Array(); d.resize(N * N); d.fill(1.0)
	var s = make(b, d, true); s.waves = 0.0; s.sponge = 0.0; s.morfac = 40.0
	await run(s, 300); var e := sand_stats(s, b)
	ok(not e["nan"] and e["moved"] < 0.001 and e["carried"] < 1e-6, "still water moves no sand in 20 s (total movement %.6f m, carried %.7f)" % [e["moved"], e["carried"]])
	s.queue_free()
	# ---- 7 a dam break over sand, in a closed basin: the currents move sand, and none is created or lost
	for j in N:
		for i in N: d[j * N + i] = 1.0 if i < N / 2 else 0.15; b[j * N + i] = -0.15 if i >= N / 2 else -1.0
	s = make(b, d, true); s.waves = 0.0; s.sponge = 0.0; s.morfac = 12.0
	await run(s, 900); e = sand_stats(s, b)
	var err: float = abs(e["tot"] - e["tot0"])
	ok(not e["nan"] and e["moved"] > 5.0, "a dam break over sand moves it (total movement %.1f m over the basin, deepest cut %.3f, highest fill %.3f)" % [e["moved"], e["cut"], e["fill"]])
	ok(err < 0.005 * e["moved"], "no sand is created or lost: sand + carried changes by %.4f, %.3f%% of the sand moved" % [err, 100.0 * err / max(e["moved"], 1e-6)])
	s.queue_free()
	# ---- 8 water running down a sand slope cuts a channel and drops the sand where it slows
	for j in N:
		for i in N:
			b[j * N + i] = 0.9 - 1.6 * float(i) / N + 0.002 * sin(j * 0.7) * cos(i * 0.31); d[j * N + i] = maxf(0.0, -0.25 - b[j * N + i])
	var rk := PackedFloat32Array(); rk.resize(N * N)
	for k in N * N: rk[k] = b[k] - 3.0
	s = make(b, d, true, rk); s.waves = 0.0; s.sponge = 0.0; s.morfac = 12.0; s.pour = Vector4(0.05, 0.5, 0.025, 6.0)
	await run(s, 1500); s.pour = Vector4.ZERO; await run(s, 300); e = sand_stats(s, b)
	var img: Image = e["img"]; var up := 0.0; var down := 0.0
	for j in range(N / 2 - 12, N / 2 + 13):
		for i in range(16, int(N * 0.45)): var c := img.get_pixel(i, j); up = min(up, c.r + c.g - b[j * N + i])
		for i in range(int(N * 0.55), N - 4): var c := img.get_pixel(i, j); down = max(down, c.r + c.g - b[j * N + i])
	ok(up < -0.04, "running water cuts a channel down the slope (deepest cut %.3f m)" % up)
	ok(down > 0.01, "the sand settles out where the flow reaches still water (highest fill %.3f m)" % down)
	var cut_sand: float = up
	s.queue_free()
	# ---- 9 the same flow over bare rock: rock wears far slower than sand
	s = make(b, d, true, b); s.waves = 0.0; s.sponge = 0.0; s.morfac = 12.0; s.pour = Vector4(0.05, 0.5, 0.025, 6.0)
	await run(s, 1500); s.pour = Vector4.ZERO; await run(s, 300); e = sand_stats(s, b)
	img = e["img"]; up = 0.0
	for j in range(N / 2 - 12, N / 2 + 13):
		for i in range(16, int(N * 0.45)): var c := img.get_pixel(i, j); up = min(up, c.r + c.g - b[j * N + i])
	ok(up > cut_sand * 0.05 and up <= 0.0, "the same flow over rock wears it far less (%.4f m against %.3f m in sand)" % [up, cut_sand])
	s.queue_free()
	# ---- 10 a dry sand heap steeper than sand can stand slumps to its angle of repose, and keeps its sand
	for j in N:
		for i in N:
			var r := Vector2(i - N / 2, j - N / 2).length() * 0.2
			b[j * N + i] = maxf(0.0, 2.0 - r * 1.6); d[j * N + i] = 0.0
	for k in N * N: rk[k] = -5.0
	s = make(b, d, true, rk); s.waves = 0.0; s.sponge = 0.0; s.morfac = 12.0
	await run(s, 600); e = sand_stats(s, b)
	img = e["img"]; var steep := 0.0
	for j in range(N / 2 - 30, N / 2 + 30):
		for i in range(N / 2 - 30, N / 2 + 30):
			var c0 := img.get_pixel(i, j); var c1 := img.get_pixel(i + 1, j); var c2 := img.get_pixel(i, j + 1)
			steep = max(steep, max(abs(c1.r + c1.g - c0.r - c0.g), abs(c2.r + c2.g - c0.r - c0.g)) / 0.2)
	ok(steep < 0.80, "a heap at slope 1.6 slumps to its angle of repose (steepest now %.2f; sand stands at about 0.72)" % steep)
	ok(abs(e["tot"] - e["tot0"]) < 0.002 * e["tot0"], "slumping keeps the sand (%.3f -> %.3f)" % [e["tot0"], e["tot"]])
	s.queue_free()
	# ---- 11 the real beach with the sand moving, 60 s: it reshapes, stays sane, still foams
	var bc = BEACH.new(); bc.build()
	s = make(bc.h, bc.depth0, true, bc.rockh); s.river = bc.river; s.morfac = 12.0
	await run(s, 3600); e = sand_stats(s, bc.h)
	var st := stats(s.read_state(), bc.h)
	ok(not e["nan"] and not st["nan"] and st["max"] < 4.0, "beach with moving sand: no blow-ups over 60 s (deepest water %.2f)" % st["max"])
	ok(e["cut"] < -0.2 and e["fill"] > 0.1, "beach: channels cut (%.2f m) and bars build (%.2f m)" % [e["cut"], e["fill"]])
	ok(st["foam"] > 0.4, "beach: waves still break into foam (%.2f)" % st["foam"])
	var ri: Image = s.read_rock(); var rock_worn := 0.0
	for k in N * N:
		if bc.rock_cells[k] == 1: var c := ri.get_pixel(k % N, k / N); rock_worn = max(rock_worn, bc.rockh[k] - (c.r + c.g))
	ok(rock_worn < 0.02, "beach: the boulders barely wear (%.4f m at most) while the sand moves metres" % rock_worn)
	var img_a: Image = e["img"]
	s.queue_free()
	# ---- 12 no two beaches the same: the same sand with its grains sorted differently (how fast a flow must run to move
	# them, +-15 %) grows different channels; the same grains give the same beach
	s = make(bc.h, bc.depth0, true, bc.rockh); s.river = bc.river; s.morfac = 12.0
	await run(s, 3600); var img_c: Image = s.read_sand(); await run(s, 3600); var img_a2: Image = s.read_sand(); s.queue_free()
	s = SIM.new(); s.paused = true; s.erosion = true; s.grain_seed = 2; add_child(s); s.setup(bc.h, bc.depth0, bc.rockh); s.river = bc.river; s.morfac = 12.0
	await run(s, 7200); var img_b: Image = s.read_sand(); s.queue_free()
	var diff_ab := 0.0; var diff_ac := 0.0; var n := 0; var big := 0
	for j in N:
		for i in range(int(N * 0.40), int(N * 0.78)):
			var ca := img_a.get_pixel(i, j); var ca2 := img_a2.get_pixel(i, j); var cb := img_b.get_pixel(i, j); var cc := img_c.get_pixel(i, j)
			var x: float = abs(ca2.r + ca2.g - cb.r - cb.g); diff_ab += x; diff_ac += abs(ca.r + ca.g - cc.r - cc.g); n += 1
			if x > 0.05: big += 1
	ok(big > 1000, "grains sorted differently grow a different beach in 2 minutes (%d cells more than 5 cm apart, mean %.3f m)" % [big, diff_ab / n])
	ok(diff_ac / n < 1e-6, "the same grains grow the same beach (mean %.7f m apart)" % (diff_ac / n))
	# ---- 13 the sand passes run but move nothing (MORFAC 0): the water is bit for bit the water over fixed sand,
	# tick after tick: where the sand has not moved, the water sees exactly the heights it always did
	var s1 = make(bc.h, bc.depth0, false, bc.rockh); s1.river = bc.river
	var s2 = make(bc.h, bc.depth0, true, bc.rockh); s2.river = bc.river; s2.morfac = 0.0
	for k in 600:
		s1.tick(); s2.tick(); await RenderingServer.frame_post_draw
	var i1: Image = s1.read_state(); var i2: Image = s2.read_state()
	ok(s2.morph_live and i1.get_data() == i2.get_data(), "sand passes running but moving nothing: after 10 s of waves the water is bit for bit the same")
	s1.queue_free(); s2.queue_free()
	# ---- 14 the fastest sand speed (x256) with big waves and water poured on the dunes, 30 s: the bed may only move
	# so far in one step, so a sudden jump in the ground never throws the water about
	s = make(bc.h, bc.depth0, true, bc.rockh); s.river = bc.river; s.morfac = 256.0; s.waves = 1.8
	s.pour = Vector4(0.22, 0.5, 0.03, 2.5)
	await run(s, 1800); e = sand_stats(s, bc.h); st = stats(s.read_state(), bc.h)
	ok(not e["nan"] and not st["nan"] and st["max"] < 3.2, "fastest sand (x256), big waves and pouring: no blow-ups over 30 s (deepest water %.2f)" % st["max"])
	ok(e["cut"] < -0.2, "fastest sand: the water still digs (deepest cut %.2f m)" % e["cut"])
	s.queue_free()
