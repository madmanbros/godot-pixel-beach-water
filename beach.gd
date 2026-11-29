extends RefCounted
# The beach: sand heights on the simulation grid (sea level = 0). Inland at x = 0, the sea at x = N.
# From inland to the sea: dunes with plants, a slope down to wide sand flats with bars and pools, the beach
# face, then the sea floor. A river runs from the inland edge across the flats, splitting into braids.
# Everything wraps along z (the shore), like the water grid.
const N := 192
const L := 0.2
var h := PackedFloat32Array()
var rockh := PackedFloat32Array()        # the bedrock under the sand (and the boulders, which are all rock)
var rock_cells := PackedByteArray()      # 1 where a boulder stands
var depth0 := PackedFloat32Array()
var chan := PackedFloat32Array()          # 0..1: how much of a river channel a cell is (no plants there)
var river := Vector4.ZERO                 # for the simulation: centre row, half width, inflow
var channel_samples: Array = []           # cells in the middle of the channels, on the flats (for the tests)
var plants: Array = []                    # [{"k": kind, "p": Vector3}]
var rock := Vector3.ZERO
var shells: Array = []
var hero_start := Vector3.ZERO
var n1 := FastNoiseLite.new()
var n2 := FastNoiseLite.new()
var n3 := FastNoiseLite.new()

func _nz(n: FastNoiseLite, i: float, j: float) -> float:
	var a := TAU * j / N; var r := N / TAU          # sampled on a cylinder, so the beach wraps seamlessly along z
	return n.get_noise_3d(cos(a) * r, sin(a) * r, i)

func _ss(a: float, b: float, x: float) -> float:
	var t := clampf((x - a) / (b - a), 0.0, 1.0); return t * t * (3.0 - 2.0 * t)

func _zdist(a: float, b: float) -> float:
	var d := fposmod(a - b, float(N)); return minf(d, N - d)

func _chan_center(i: float, k: int) -> float:
	var base := N * 0.40 + 16.0 * sin(i * 0.043) + 6.0 * _nz(n3, i * 0.6, 7.0)
	match k:
		0: return base
		1: return base + maxf(0.0, i - N * 0.42) * 0.85 + 4.0 * sin(i * 0.11)                 # a braid peeling off seaward
		_: return base - maxf(0.0, i - N * 0.47) * 0.70 - 3.0 * sin(i * 0.09 + 1.0)
	return base

func height_at(x: float, z: float) -> float:       # bilinear, world units
	var fx := x / L - 0.5; var fz := z / L - 0.5
	var i0 := clampi(int(floor(fx)), 0, N - 2); var tx := clampf(fx - i0, 0.0, 1.0)
	var j0 := int(floor(fz)); var tz := fz - j0
	var j0w := posmod(j0, N); var j1w := posmod(j0 + 1, N)
	var a := h[j0w * N + i0]; var b := h[j0w * N + i0 + 1]; var c := h[j1w * N + i0]; var d := h[j1w * N + i0 + 1]
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)

func build(seed_ := 7) -> void:
	n1.seed = seed_; n1.frequency = 0.035; n1.fractal_octaves = 3
	n2.seed = seed_ + 1; n2.frequency = 0.06; n2.fractal_octaves = 2
	n3.seed = seed_ + 2; n3.frequency = 0.02
	h.resize(N * N); depth0.resize(N * N); chan.resize(N * N); rockh.resize(N * N); rock_cells.resize(N * N); rock_cells.fill(0)
	for j in N:
		for i in N:
			var s := float(i) / N + _nz(n3, i * 0.3, j) * 0.045
			var dune := 1.75 + 0.80 * _nz(n1, i, j) + 0.07 * _nz(n2, i, j)
			var bars := _nz(n2, i * 1.3, j * 1.0)
			var flats: float = 0.16 + 0.30 * bars - 0.10 * maxf(0.0, -bars * 2.0)        # sand bars, with pools between them
			var face := 0.12 - (s - 0.64) * 6.5
			var sea := -0.62 - 1.35 * _ss(0.80, 1.0, s) + 0.14 * _nz(n1, i * 1.5, j * 1.5)
			var b := dune
			b = lerpf(b, flats, _ss(0.28, 0.45, s))
			b = lerpf(b, face, _ss(0.62, 0.69, s))
			b = lerpf(b, sea, _ss(0.73, 0.80, s))
			# river channels, cut into everything above the beach; the bed falls steadily toward the sea
			var cm := 0.0
			if i < int(N * 0.74):
				var bed := 1.30 - 1.50 * float(i) / (N * 0.72)
				for k in 3:
					if k > 0 and i < int(N * (0.42 if k == 1 else 0.47)): continue
					var w: float = (3.2 + 3.0 * float(i) / N) * (1.0 if k == 0 else 0.75)
					var dz := _zdist(j, _chan_center(i, k))
					if dz < w * 2.4:
						b = minf(b, bed + (dz / w) * (dz / w) * 0.32 + (0.05 if k > 0 else 0.0))
						cm = maxf(cm, 1.0 - dz / (w * 2.4))
			h[j * N + i] = b; chan[j * N + i] = cm
	# the bedrock: deep under the dunes and the sea floor, nearer the top under the flats (the sand there is
	# 0.6 - 1.0 m thick), so only a channel that keeps cutting for a long time reaches it
	for j in N:
		for i in N:
			var s := float(i) / N
			var thick := lerpf(2.6, 0.80 + 0.22 * _nz(n1, i * 0.7 + 40.0, j * 0.7), _ss(0.28, 0.45, s))
			thick = lerpf(thick, 1.4, _ss(0.73, 0.82, s))
			rockh[j * N + i] = h[j * N + i] - thick
	_fill_depth()
	river = Vector4(_chan_center(0, 0), 3.5, 1.6, 0.0)
	for i in range(int(N * 0.50), int(N * 0.66), 6): channel_samples.append(Vector2i(i, posmod(int(round(_chan_center(i, 0))), N)))
	_place()

func _fill_depth() -> void:
	for j in N:
		for i in N:
			depth0[j * N + i] = maxf(0.0, -h[j * N + i])          # the sea, and every pool below sea level
			if chan[j * N + i] > 0.55 and i < int(N * 0.74) and rock_cells[j * N + i] == 0: depth0[j * N + i] = maxf(depth0[j * N + i], 0.10)

# Under the boulders the ground is rock: `top` holds the height of the rock's top surface per cell (-INF elsewhere),
# rasterised from the rock meshes. The sand heights stay exactly as drawn (the water runs as it always did); only
# the sand there cannot be picked up, and the rock wears away very slowly.
func stamp_rocks(top: PackedFloat32Array) -> void:
	for k in N * N:
		if top[k] > h[k]: rockh[k] = h[k]; rock_cells[k] = 1

func _place() -> void:
	var rng := RandomNumberGenerator.new(); rng.seed = 11
	var tries := 0
	while plants.size() < 320 and tries < 400:
		tries += 1
		var ci := rng.randi_range(4, int(N * 0.47)); var cj := rng.randi_range(0, N - 1)
		var cb := h[cj * N + ci]
		if cb < 0.45 or chan[cj * N + ci] > 0.0: continue
		var n := rng.randi_range(4, 11)
		for k in n:
			var i := clampi(ci + rng.randi_range(-7, 7), 1, N - 2); var j := posmod(cj + rng.randi_range(-7, 7), N)
			var b := h[j * N + i]
			if b < 0.4 or chan[j * N + i] > 0.0: continue
			var p := Vector3((i + rng.randf()) * L, b, (j + rng.randf()) * L)
			var near := false
			for q in plants:
				if q["p"].distance_to(p) < 0.5: near = true; break
			if near: continue
			var r := rng.randf()
			var kind := "bush" if r < 0.50 else ("agave" if r < 0.78 else ("cactus" if r < 0.90 else "grass"))
			plants.append({"k": kind, "p": Vector3(p.x, height_at(p.x, p.z), p.z), "s": rng.randf_range(1.1, 1.8), "r": rng.randf() * TAU})
	# the big rock out on the flats, near the beach
	var ri := int(N * 0.60); var rj := posmod(int(_chan_center(ri, 0)) + 30, N)
	rock = Vector3((ri + 0.5) * L, h[rj * N + ri], (rj + 0.5) * L)
	for k in 9:
		var i := rng.randi_range(int(N * 0.48), int(N * 0.70)); var j := rng.randi_range(0, N - 1)
		if h[j * N + i] > 0.05 and chan[j * N + i] == 0.0: shells.append({"p": Vector3((i + 0.5) * L, h[j * N + i], (j + 0.5) * L), "star": k % 3 == 0})
	# the hero starts on a sand bar beside the river
	var hi := int(N * 0.55); var best := Vector3.ZERO; var bv := -9.0
	for dj in range(-40, 41, 2):
		var j := posmod(int(_chan_center(hi, 0)) + dj, N); var b := h[j * N + hi]
		if b > 0.12 and b < 0.6 and abs(dj) > 10 and b > bv: bv = b; best = Vector3((hi + 0.5) * L, b, (j + 0.5) * L)
	hero_start = best
