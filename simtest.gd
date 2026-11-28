extends Node
# Numerical checks of the water simulation (run under a real GL context: xvfb + opengl3).
#   1 a still pool stays still            2 a dam break conserves its water and levels out
#   3 waves on the real beach stay finite and move the shoreline   4 the river reaches the sea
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

func make(b: PackedFloat32Array, d: PackedFloat32Array):
	var s = SIM.new(); s.paused = true; add_child(s); s.setup(b, d); return s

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
	print("SIMTEST fails=%d" % fails)
	get_tree().quit(1 if fails > 0 else 0)
