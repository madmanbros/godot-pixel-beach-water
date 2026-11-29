# 3D water physics in a pixel-art world (Godot 4)

This isn't a scrolling texture. The water is simulated in 3D: every wave, rush of foam and drop you pour is
physics, rendered as crisp pixel art. Waves run up the sand and break into foam, a river flows into the sea,
fish swim in see-through water, and the world reflects in it.

**And the sand moves too.** Running water picks sand up and drops it again: backwash cuts channels down the beach,
poured water digs its own gully, sand settles out as bars and fans where the flow slows, and steep banks slump.
Every reset sorts the grains a little differently, so no two beaches end up the same.

Made by **[MadManBroz](https://madmanbroz.com)**. Free to use under the MIT license.

![Waves breaking on the beach](media/watertest.gif)

https://github.com/user-attachments/assets/8117f2f9-795b-4134-bb8a-a526560aa5de

[Download the source](https://github.com/madmanbros/godot-pixel-beach-water/archive/refs/heads/main.zip) ·
[Windows build](https://github.com/madmanbros/godot-pixel-beach-water/releases/latest) ·
[madmanbroz.com](https://madmanbroz.com)

## Every option, in motion

Each clip shows the whole board while one setting changes.

### Moving sand: E, speed [ ]

https://github.com/user-attachments/assets/61c5349c-7d0e-4f33-8ed6-da0b30bbb171

Pour water onto the dunes and it digs into them (24 s at sand ×64, about 25 minutes of digging). The pond among
the cacti scours deeper until bare bedrock shows through as dark stone, the overflow cuts a channel down to the
river, and the sand it carried settles out as a fan where the flow slows. The dune is lower afterwards: the sand
has gone where the water took it.

https://github.com/user-attachments/assets/68b9ba25-66a3-4aa1-bcfe-47b715b64826

Big waves reshape the whole beach (28 s at sand ×256, about two hours). Backwash cuts channels that braid and
join, bars build up offshore so the waves break in a wider band of foam, and the sand around the boulders is
scoured while the rock itself barely wears.

https://github.com/user-attachments/assets/7b387967-020f-4730-8a11-9d7bc1f51c70

A time-lapse of the beach changing over a long run.

Sand moves 12× faster than the water moving it by default, so a beach reshapes in minutes rather than days.
Coastal models call this the "morphological factor". Use `[` and `]` to set it anywhere from ×1 to ×256 (the
clips above use ×64 and ×256), or press `E` to hold the sand still. With the sand still, the water runs exactly
as it did before sand was added.

### Pour water: hold left mouse

https://github.com/user-attachments/assets/13eea862-c442-4479-9759-51bc08a217db

Water falls wherever you point. It's the same simulation as the sea: it spreads, runs downhill along the sand,
fills the hollows into a pond and finds its way to the river.

### Reflections: T

https://github.com/user-attachments/assets/2afe49f9-eb49-42c3-8488-242d1c451221

Watch the pond among the cacti. A second camera draws the world mirrored in the water plane, and the water shader
looks each point up in that picture. Cacti, rocks and the hero show up as darker water, and the rows shift a
pixel now and then so the mirror image wobbles like a real one.

Reflections show in the isometric view. Looking straight down in top-down, there's nothing standing at an angle
for the water to mirror.

### Picture: P

https://github.com/user-attachments/assets/45596553-a010-4b57-81f1-c8c6ae5981e3

The 3D scene is rendered small and scaled up in whole pixels, so every edge is a clean pixel step.
**Pixel art** renders at 640×360, **Crisp** at twice that, and **Ultra crisp** at your screen's own resolution.

### Wave height: 0 – 3

https://github.com/user-attachments/assets/c6a6f72c-fa6f-4403-af13-97dad8cc0ee6

From a flat calm at 0 to heavy surf at 3. The waves aren't animated by hand. They're pushed in at the sea edge
and the physics does the rest: fast in deep water, slowing and steepening in the shallows, then breaking into
foam that's carried up the beach and left behind as froth.

### View: V

https://github.com/user-attachments/assets/df945ce1-6d00-477d-8e9a-a51bba635add

Isometric or straight down. The camera snaps to whole picture pixels, so nothing shimmers when it moves. Zoom in
with the mouse wheel or Z to follow the hero.

## Using it in your game?

Go ahead. It's MIT, so you can use it anywhere, commercial games included, and change it however you like.

**One small request:** if the water makes it into your game, please give us a line in your credits, for example:

> Water by MadManBroz — https://madmanbroz.com

It isn't required, but it means a lot to us. The license itself only asks you to keep the copyright notice in
[`LICENSE`](LICENSE) with the code.

## Run it

1. Install [Godot 4.4 or newer](https://godotengine.org/download) (tested with 4.5).
2. Download or clone this repository and open `project.godot`.
3. Press F5.

It uses the Compatibility renderer, so modest graphics cards are fine.

| Key | What it does |
| --- | --- |
| WASD | Walk, and wade into the shallows |
| Hold left mouse | Pour water |
| 0 – 3 | Wave height |
| T | Reflections on / off |
| P | Picture: Pixel art / Crisp / Ultra crisp |
| E | Sand moving on / off |
| [ ] | Sand speed, ×1 to ×256 (default ×12) |
| V | Isometric / top-down |
| Mouse wheel or Z | Zoom |
| R | Reset the water and sand (with newly sorted grains) |
| H | Hide the help |
| F11 | Fullscreen |

## How it works

| File | What it does |
| --- | --- |
| `sim.gd` | The water and the sand: shallow-water physics and sand transport on the GPU |
| `shaders.gd` | How it looks: colour by depth, wave lighting, foam, reflections |
| `beach.gd` | The sand: dunes, flats with bars and pools, the beach, the sea floor, river channels |
| `main.gd` | Pixel-art rendering, hero, fish, plants, camera and input |
| `simtest.gd` | Physics checks |

**Shallow water in shader passes.** The sea is a 192×192 grid of 0.2 m water columns using the "virtual pipes"
model (Mei, Decaudin & Hu, 2007). Every cell has four pipes to its neighbours and water flows
down the slope of the surface. Each pipe is only as deep as the water, so waves travel at √(g·depth). That's what
makes them slow down and steepen as they reach the beach. It runs at 240 steps a second, the same at any frame
rate.

<details>
<summary>The flow pass (sim.gd)</summary>

```glsl
// the pipe between two cells is as deep as the water over the higher of the two beds: so waves run at
// sqrt(g * depth) like real shallow water: fast out at sea, slowing in the shallows, where they steepen
vec4 hf = max(vec4(0.0), max(vec4(h0), hn) - max(vec4(b0), bn));
vec4 f = flx(uv);
f *= max(0.0, 1.0 - DT * (0.15 + 2.0 / (1.0 + d0 * 25.0)));   // bottom friction, strongest in thin water
f += DT * G * hf * (vec4(h0) - hn);                            // momentum: surface slope -> flow
f = max(f, vec4(0.0));
float tot = f.x + f.y + f.z + f.w;
if (tot > 0.0) f *= min(1.0, d0 * L * L / (tot * DT));         // never send out more water than the cell holds
```
</details>

**Precision on half floats.** On their own, half-float textures would round small waves away. Each value is
stored as a high part plus the leftover low part, giving about 20 bits. A still pool stays perfectly still, and
no water appears or disappears.

<details>
<summary>Splitting a value (sim.gd)</summary>

```glsl
float hi(float x) { return unpackHalf2x16(packHalf2x16(vec2(x, 0.0))).x; }
vec4 hi4(vec4 v) { return vec4(hi(v.x), hi(v.y), hi(v.z), hi(v.w)); }
// one pass writes the high part, a second pass the remainder
vec4 h = hi4(f);
COLOR = lo > 0.5 ? f - h : h;
```
</details>

**Reflections from a mirrored camera.** A second camera sits at the main camera's mirror image below the water
and draws only what stands up: plants, rock and hero. The water shader mirrors each surface point, finds it in
that picture and darkens the water there.

<details>
<summary>The lookup (shaders.gd)</summary>

```glsl
vec3 q = wp; q.y -= 2.0 * (wp.y - refl_h);
vec4 clip = refl_mat * vec4(q, 1.0);
vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
uv.y = 1.0 - uv.y;                                      // a viewport picture is stored bottom-up
float row = floor(px.y / (2.0 * px_scale));             // rows slide sideways by a pixel now and then
float sway = floor(sin(row * 1.9 + floor(TIME * 2.5) * 0.9) * 1.3 + 0.5) * px_scale;
uv.x += sway / (ppu * cam_size * VIEWPORT_SIZE.x / VIEWPORT_SIZE.y);
```
</details>

**Moving sand.** After every water step, a second pass moves the sand using that step's own flows. Sand carried
in the water leaves each cell with exactly the share of water that left it, so none is created or lost. Water
running faster than a threshold picks sand up (more running downhill, less uphill). Below the threshold the sand
settles out, and water that drains away drops everything it carries. Neighbours steeper than sand can stand
share sand until they aren't. Under the sand lies bedrock, 0.8 to 2.6 m down, and the boulders stand on it; bare
rock wears 2000 times slower than sand and shows as dark stone. Each cell gets its own threshold from the grain
seed, which is why every reset grows a different beach. The ground may rise or fall at most 1.5 mm per step (36 cm a second), so even
at ×256 a sudden jump in the bed never throws the water about.

<details>
<summary>Pick up or drop (sim.gd)</summary>

```glsl
float uc = UC * texture(GR, uv).r;                             // coarser, better packed sand here, finer there
float ce = min(KC * pow(max(u - uc, 0.0), 2.0) * clamp(1.0 + 3.0 * down, 0.25, 3.0), 0.08);
float cap = d1 < 0.002 ? 0.0 : ce * min(dm, 0.5);             // deep water stirs only the layer near the bed
float avail = max(b0 - r0, 0.0);                               // sand left above the bedrock
if (cap > s) {                                                 // the flow can hold more than it carries: pick up
    float want = KE * DT * (cap - s);
    er_s = min(want, 0.2 * avail / max(mf, 1e-3));
    if (avail < 0.002) er_r = (want - er_s) * KROCK;           // bare rock wears far slower
} else {                                                       // too much: let it settle (all of it if the water drains)
    dp = d1 < 0.002 ? s : KD * DT * (s - cap);
}
```
</details>

**Checks.** `simtest.gd` runs 28 checks. For the water: a still pool stays flat, a dam break keeps its water and
levels out at the right speed, waves on the beach stay finite, and the river reaches the sea. For the sand: still
water moves none, none is lost, running water cuts a channel and fills where it slows, rock wears far less,
steep sand slumps to its angle of repose, the beach reshapes without blowing up, and even at the fastest
sand speed (×256) with big waves and pouring, the water stays calm. Run it with
`godot --rendering-driver opengl3 res://simtest.tscn`.

## Pairs well with snow

SpriteCook's [2D pixel art snow and ice](https://www.spritecook.ai/blog/2d-pixel-art-snow-and-ice) turns a scene
from summer to winter, with snowfall that lands and ponds that freeze from the shore. Their winter scene and this
water look good side by side.

## License

[MIT](LICENSE) © 2026 [MadManBroz](https://madmanbroz.com). If you use the water, a credit line is warmly
appreciated.
