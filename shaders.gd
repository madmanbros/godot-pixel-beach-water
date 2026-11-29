extends RefCounted
# All materials of the water test. Everything is unshaded and lit by hand in bands, drawn into a 640x360
# picture and scaled up in whole pixels (the Glowdune way): every edge is a clean pixel step.

const HELPERS := """
float h21(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float vn(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}
const vec3 LDIR = vec3(-0.62, 0.74, -0.26);
const float W = 38.4;                      // the map: N * L world units
"""

# ---------------------------------------------------------------- sand
const TERRAIN := """shader_type spatial;
render_mode unshaded, cull_back;
""" + HELPERS + """
uniform sampler2D dep : filter_linear, repeat_enable;
uniform sampler2D hgt : filter_nearest, repeat_enable;      // the beach as drawn (r)
uniform sampler2D hgd : filter_nearest, repeat_enable;      // how far the sand has moved from it (r + g; zero until it moves)
uniform sampler2D rockt : filter_linear, repeat_enable;     // the bedrock (r + g)
uniform float flipv = 0.0;
uniform float px_scale = 1.0;
varying vec3 wp; varying vec3 nw; varying float h0v;
float cellh0(vec2 c) { c.x = clamp(c.x, 0.0, 191.0); c.y = mod(c.y, 192.0); return textureLod(hgt, (c + 0.5) / 192.0, 0.0).r; }
float cellm(vec2 c) { c.x = clamp(c.x, 0.0, 191.0); c.y = mod(c.y, 192.0); vec4 m = textureLod(hgd, (c + 0.5) / 192.0, 0.0); return m.r + m.g; }
float cellh(vec2 c) { return cellh0(c) + cellm(c); }
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 c = floor(w.xz / W * 192.0);                                   // this vertex's cell
	VERTEX.y = cellh(c);                                                // the ground moves with the sand
	h0v = cellh0(c);                                                    // where it was at the reset
	// the normal exactly as the mesh was built: from the cells left/right (clamped at the board's ends) and
	// above/below (wrapping along the shore)
	// Where neither this cell nor its four neighbours have moved, the mesh's own normal is kept (bit for bit the
	// picture the beach always had); moved sand gets its normal worked out the same way here.
	float moved = abs(cellm(c)) + abs(cellm(c - vec2(1.0, 0.0))) + abs(cellm(c + vec2(1.0, 0.0))) + abs(cellm(c - vec2(0.0, 1.0))) + abs(cellm(c + vec2(0.0, 1.0)));
	if (moved > 0.0) NORMAL = normalize(vec3(cellh(c - vec2(1.0, 0.0)) - cellh(c + vec2(1.0, 0.0)), 2.0 * W / 192.0, cellh(c - vec2(0.0, 1.0)) - cellh(c + vec2(0.0, 1.0))));
	nw = NORMAL;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 u = wp.xz / W; vec4 D = texture(dep, vec2(u.x, flipv > 0.5 ? 1.0 - u.y : u.y));
	float d = D.r + D.g; float foam = D.b; float wet = D.a; float b = wp.y;
	float l = dot(normalize(nw), normalize(LDIR));
	vec2 cell = floor(wp.xz * 12.0 * px_scale);
	// dry sand: soft light, pale peach on top, warm in the hollows (palette off the clip)
	vec3 c = mix(vec3(0.780, 0.540, 0.340), vec3(0.930, 0.700, 0.450), smoothstep(0.05, 0.62, l));
	c = mix(c, vec3(0.990, 0.830, 0.560), smoothstep(0.60, 0.97, l));
	if (b > 1.1) c = mix(c, c * vec3(1.02, 1.03, 1.05), 0.5);
	// ripple marks on the low flats, and scattered dark pebbles everywhere above water
	if (b > -0.1 && b < 0.45) c *= 1.0 - 0.05 * smoothstep(0.75, 1.0, sin((wp.x * 0.8 + wp.z * 0.35) * 20.0 + vn(wp.xz * 0.9) * 10.0));
	if (b > -0.2 && h21(cell) > 0.990) c = vec3(0.400, 0.280, 0.180);
	if (b > 0.9 && h21(cell + 7.3) > 0.993) c = vec3(0.300, 0.330, 0.160);
	// wet sand: darker and a touch greener, drying back over a few seconds
	c = mix(c, vec3(0.760, 0.590, 0.400) * (0.85 + 0.2 * l), clamp(wet, 0.0, 1.0) * 0.72);
	// the sea floor: muted sand with dark weed beds (seen through the water)
	if (b < -0.4) {
		c = mix(c, vec3(0.760, 0.620, 0.420), 0.6);
		float wd = vn(wp.xz * 0.55 + 3.0) * 0.7 + vn(wp.xz * 1.9) * 0.3;
		if (wd > 0.62) c = wd > 0.68 ? vec3(0.150, 0.330, 0.250) : vec3(0.210, 0.410, 0.300);
	}
	// bedrock where the water has stripped the sand off it: dark, cracked stone, a thin sand dusting at the edges
	vec4 rkv = texture(rockt, wp.xz / W); float thick = b - (rkv.r + rkv.g);
	if (thick < 0.06 && b < h0v - 0.01) {
		float cr = vn(wp.xz * 3.1) * 0.6 + vn(wp.xz * 9.0) * 0.4;
		vec3 rc = mix(vec3(0.360, 0.300, 0.255), vec3(0.560, 0.480, 0.400), smoothstep(0.0, 0.8, l));
		if (cr > 0.66) rc *= 0.78;
		rc = mix(rc, rc * vec3(0.80, 0.86, 0.88), clamp(wet, 0.0, 1.0) * 0.6);
		c = mix(rc, c, smoothstep(0.015, 0.06, thick));
	}
	// froth left on the sand by the last wave: a lacy white line that fades
	float lace = vn(wp.xz * 6.0) * 0.6 + h21(cell) * 0.4;
	if (d < 0.004 && foam > 0.12 + 0.55 * lace) c = foam > 0.3 + 0.5 * lace ? vec3(0.965, 0.975, 0.945) : vec3(0.860, 0.890, 0.830);
	ALBEDO = c;
}
"""

# ---------------------------------------------------------------- the board's sides (a diorama, like the clip)
const SKIRT := """shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D hgt : filter_nearest, repeat_enable;
uniform sampler2D hgd : filter_nearest, repeat_enable;
varying vec3 wp;
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (COLOR.r > 0.5) { vec4 m = textureLod(hgd, w.xz / 38.4, 0.0); VERTEX.y = textureLod(hgt, w.xz / 38.4, 0.0).r + (m.r + m.g); }     // the top edge follows the sand
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float k = clamp((wp.y + 3.0) / 5.0, 0.0, 1.0);
	vec3 c = mix(vec3(0.290, 0.200, 0.130), vec3(0.620, 0.430, 0.270), k);
	if (fract(wp.y * 1.3) < 0.08) c *= 0.85;
	ALBEDO = c;
}
"""

# ---------------------------------------------------------------- water (top surface and the sides of the board)
const WATER := """shader_type spatial;
render_mode unshaded, blend_mix, cull_back, depth_draw_opaque, shadows_disabled;
""" + HELPERS + """
uniform sampler2D dep : filter_linear, repeat_enable;     // the simulation: depth (hi + lo), foam, wet
uniform sampler2D hgt : filter_linear, repeat_enable;     // the sand as drawn
uniform sampler2D hgd : filter_linear, repeat_enable;     // how far it has moved (r + g; zero until it moves)
uniform float flipv = 0.0;
uniform vec4 hero_p = vec4(0.0, -99.0, 0.0, 0.0);          // xyz, w: 1 = standing in water
uniform float ppu = 11.3137;
uniform float side = 0.0;                                  // 1 = the board's side (a vertical sheet of water)
// ---- Glowdune's reflections (main.gd: a second camera draws the world mirrored in the plane refl_h)
uniform sampler2D refl_tex : filter_nearest, repeat_disable;
uniform float refl_on = 0.0;
uniform float refl_h = 0.0;
uniform float cam_size = 16.0;
uniform mat4 refl_mat;
varying vec3 wp; varying float vtop;

uniform vec3 view_dir = vec3(-0.61, 0.5, 0.61);                // toward the camera
uniform float px_scale = 1.0;                                     // picture pixels per art pixel (crisp settings)
vec4 sim(vec2 xz) { vec2 u = xz / W; return texture(dep, vec2(u.x, flipv > 0.5 ? 1.0 - u.y : u.y)); }
float dd(vec2 xz) { xz.x = clamp(xz.x, 0.1, W - 0.1); vec4 D = textureLod(dep, vec2(xz.x / W, flipv > 0.5 ? 1.0 - xz.y / W : xz.y / W), 0.0); return D.r + D.g; }
float bb(vec2 xz) { xz.x = clamp(xz.x, 0.1, W - 0.1); vec4 m = textureLod(hgd, xz / W, 0.0); return textureLod(hgt, xz / W, 0.0).r + (m.r + m.g); }     // the sand (never read across the board's edge)
vec4 simv(vec2 xz) { vec2 u = xz / W; return textureLod(dep, vec2(u.x, flipv > 0.5 ? 1.0 - u.y : u.y), 0.0); }

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec4 mb = textureLod(hgd, w.xz / W, 0.0); float b = textureLod(hgt, w.xz / W, 0.0).r + (mb.r + mb.g);
	vec4 D = simv(w.xz); float d = D.r + D.g;
	if (side > 0.5) {
		VERTEX.y = COLOR.r > 0.5 ? b + (d > 0.003 ? d + 0.02 : 0.0) : b;     // a sheet from the sea floor to the surface
	} else {
		VERTEX.y = d > 0.003 ? b + d + 0.02 : b - 0.2;                       // dry cells sink out of sight
	}
	vtop = COLOR.r;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 D = sim(wp.xz); float d = D.r + D.g; float foam = D.b;
	if (side > 0.5) {
		float k = clamp((wp.y + 2.4) / 2.4, 0.0, 1.0);
		ALBEDO = mix(vec3(0.090, 0.380, 0.380), vec3(0.200, 0.640, 0.590), k); ALPHA = 0.80;
	} else {
		if (d < 0.005) discard;
		// ---- 1 one liquid: colour and see-through change smoothly with depth (light absorbed on the way down)
		float k = 1.0 - exp(-d * 1.7);
		vec3 c = mix(vec3(0.700, 0.850, 0.680), vec3(0.470, 0.790, 0.650), smoothstep(0.00, 0.25, k));
		c = mix(c, vec3(0.230, 0.760, 0.680), smoothstep(0.20, 0.55, k));
		c = mix(c, vec3(0.110, 0.600, 0.580), smoothstep(0.50, 0.85, k));
		c = mix(c, vec3(0.070, 0.450, 0.470), smoothstep(0.82, 1.00, k));
		float a = mix(0.20, 0.80, smoothstep(0.0, 1.0, k)) * smoothstep(0.005, 0.03, d);
		// ---- the surface itself: its slope, from the simulated heights around this point
		float e = 0.2;
		float hl = bb(wp.xz - vec2(e, 0.0)) + dd(wp.xz - vec2(e, 0.0));
		float hr = bb(wp.xz + vec2(e, 0.0)) + dd(wp.xz + vec2(e, 0.0));
		float ht = bb(wp.xz - vec2(0.0, e)) + dd(wp.xz - vec2(0.0, e));
		float hb = bb(wp.xz + vec2(0.0, e)) + dd(wp.xz + vec2(0.0, e));
		vec3 n = normalize(vec3((hl - hr) / (2.0 * e) * 4.0, 1.0, (ht - hb) / (2.0 * e) * 4.0));
		float eta = bb(wp.xz) + d;                                            // the surface against still water: crests up, troughs down
		c = mix(c, c * vec3(0.78, 0.86, 0.90), clamp(-eta * 2.2, 0.0, 0.45) * smoothstep(0.25, 0.6, d));
		c = mix(c, vec3(0.560, 0.880, 0.800), clamp(eta * 2.0, 0.0, 0.40) * smoothstep(0.25, 0.6, d));
		vec3 V = normalize(view_dir); vec3 Ld = normalize(LDIR);
		c *= 0.70 + 0.40 * clamp(dot(n, Ld), 0.0, 1.0);                       // wave faces turned to the sun are brighter
		float fres = pow(1.0 - clamp(dot(n, V), 0.0, 1.0), 4.0);
		c = mix(c, vec3(0.820, 0.950, 0.920), clamp(fres * 2.2, 0.0, 0.7)); a = mix(a, 0.95, clamp(fres * 1.5, 0.0, 0.6));   // the sky on faces that tip away
		vec3 R = reflect(-V, n); float sp = max(dot(R, Ld), 0.0);
		c += vec3(0.25, 0.30, 0.28) * pow(sp, 18.0);                           // a soft sheen
		vec2 px = floor(FRAGCOORD.xy);
		// ---- 2 Glowdune's reflections: the trees, rock and hero mirrored, drawn as deep water with darker flecks
		if (refl_on > 0.5) {
			vec3 q = wp; q.y -= 2.0 * (wp.y - refl_h);
			vec4 clip = refl_mat * vec4(q, 1.0);
			vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
			uv.y = 1.0 - uv.y;                                                 // a viewport picture is stored bottom-up
			float row = floor(px.y / (2.0 * px_scale));                                     // rows slide sideways by a pixel now and then
			float sway = floor(sin(row * 1.9 + floor(TIME * 2.5) * 0.9) * 1.3 + 0.5) * px_scale;
			uv.x += sway / (ppu * cam_size * VIEWPORT_SIZE.x / VIEWPORT_SIZE.y);
			if (uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
				vec4 r = texture(refl_tex, uv);
				if (r.a > 0.5) {
					float lum = dot(r.rgb, vec3(0.3, 0.59, 0.11));
					vec3 rc = c * vec3(0.45, 0.55, 0.58);                       // the reflection is the water, darker...
					if (lum < 0.22) rc = c * vec3(0.26, 0.34, 0.37);            // ...with the leaves' dark flecks
					else if (lum < 0.32) rc = c * vec3(0.34, 0.44, 0.44);
					float kr = smoothstep(0.01, 0.20, d);
					c = mix(c, rc, kr); a = mix(a, 0.92, kr);
				}
			}
		}
		// ---- 3 foam: lacy white where waves break, carried along by the flow
		float lace = vn(wp.xz * 4.0 + vec2(0.0, TIME * 0.10)) * 0.55 + vn(wp.xz * 11.0 - vec2(TIME * 0.2, 0.0)) * 0.30 + h21(floor(wp.xz * 22.0 * px_scale)) * 0.15;
		float fv = foam * 1.45 - 0.62 * lace;
		if (fv > 0.36) { c = vec3(0.975, 0.982, 0.955) * (0.93 + 0.07 * clamp(dot(n, Ld) * 1.3, 0.0, 1.0)); a = 0.98; }
		else if (fv > 0.20) { c = mix(c, vec3(0.880, 0.960, 0.930), 0.85); a = max(a, 0.88); }
		else if (fv > 0.12) { c = mix(c, vec3(0.800, 0.930, 0.890), 0.45); a = max(a, 0.6); }
		if (pow(sp, 260.0) > 0.5 && h21(px + floor(TIME * 6.0)) > 0.5) { c = vec3(1.0); a = 1.0; }     // sun glitter
		// ---- 4 rings round the hero's legs when wading
		if (hero_p.w > 0.5) {
			float r = distance(wp.xz, hero_p.xz);
			for (int k = 0; k < 2; k++) {
				float age = fract(TIME * 0.8 + float(k) * 0.5);
				float rr = 0.25 + age * 1.3;
				if (abs(r - rr) < 0.9 / ppu && h21(floor(px / px_scale) + floor(TIME * 8.0)) > age * 0.9) { c = vec3(0.850, 0.960, 0.930); a = 0.92; }
			}
		}
		// ---- 5 glints: single pixels that wink on open water (Glowdune)
		if (d > 0.4 && h21(floor(px / px_scale) + floor(TIME * 2.0 + h21(floor(px / px_scale)) * 4.0) * 17.1) > 0.9993) { c = vec3(0.941, 0.984, 0.984); a = 1.0; }
		ALBEDO = c; ALPHA = a;
	}
}
"""

# ---------------------------------------------------------------- plants, rocks, shells: three hand-lit bands, a little wind
const PROP := """shader_type spatial;
render_mode unshaded, cull_back;
""" + HELPERS + """
uniform vec3 c_lit; uniform vec3 c_mid; uniform vec3 c_dark;
uniform float sway = 0.0;
varying vec3 nw;
void vertex() {
	nw = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; float hgt = max(VERTEX.y, 0.0);
	VERTEX.x += sin(TIME * 1.7 + w.x * 0.7 + w.z * 0.4) * sway * hgt;
	VERTEX.z += cos(TIME * 1.3 + w.z * 0.6) * sway * hgt * 0.6;
}
void fragment() {
	float l = dot(normalize(nw), normalize(LDIR));
	ALBEDO = mix(mix(c_dark, c_mid, smoothstep(-0.35, 0.1, l)), c_lit, smoothstep(0.15, 0.75, l));
}
"""
