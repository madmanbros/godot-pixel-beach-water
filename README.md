# Water Test: pixel-art beach water for Godot

Simulated waves that run up the sand and break into foam, a river flowing into the sea, see-through water with
fish in it, mirrored reflections, and water you can pour with the mouse. It's all drawn as crisp pixel art in
Godot 4.

Made by **[MadManBroz](https://madmanbroz.com)**. Free to use under the MIT license.

![Waves breaking on the beach](docs/media/watertest.gif)

**[See every option in motion on the showcase page](https://madmanbros.github.io/godot-pixel-beach-water/)** ·
[Full demo video](docs/media/watertest-demo.mp4) ·
[Windows build](https://github.com/madmanbros/godot-pixel-beach-water/releases/latest)

## Using the water in your game

You can use it anywhere, including commercial games. Copy it, change it, ship it.

**One small request:** if the water ends up in your game, please give MadManBroz a line in your credits, for
example:

> Water by MadManBroz — https://madmanbroz.com

It isn't required, but it's appreciated. The license itself only asks you to keep the copyright notice in
`LICENSE` with the code.

## Run it

1. Install [Godot 4.4 or newer](https://godotengine.org/download) (tested with 4.5).
2. Clone or download this repository and open `project.godot`.
3. Press F5.

The project uses the Compatibility renderer, so it runs on modest graphics cards too.

## Controls

| Key | What it does |
| --- | --- |
| WASD | Walk, and wade into the shallows |
| Hold left mouse | Pour water |
| 0 – 3 | Wave height |
| T | Reflections on / off |
| P | Picture: Pixel art / Crisp / Ultra crisp |
| V | Isometric / top-down |
| Mouse wheel or Z | Zoom |
| R | Reset the water |
| H | Hide the help |
| F11 | Fullscreen |

Reflections show in the isometric view. Looking straight down in top-down, there's nothing standing at an angle
for the water to mirror, so the surface shows only the sky.

## How it works

- **`sim.gd`**: shallow water on the GPU using the "virtual pipes" model (Mei, Decaudin & Hu 2007), without
  the erosion. 192×192 cells of 0.2 m, 240 steps a second, frame-rate independent. Each pipe is as deep as the
  water, so waves travel at √(g·depth): fast at sea, slowing and steepening in the shallows until they break.
  Values are stored in half-float textures as a high and a low part (about 20 bits). Foam forms on breaking
  fronts and thin edges racing up the sand, gets carried by the flow, and is left behind as froth.
- **`shaders.gd`**: the water's colour and see-through by depth, wave faces lit from the simulated heights,
  sky sheen, sun glitter, lacy foam, wading rings, and reflections from a second camera mirrored in the water
  plane, drawn as darker water.
- **`beach.gd`**: the sand: dunes, flats with bars and pools, the beach face, the sea floor and braided river
  channels.
- **`main.gd`**: renders 3D at 640×360 per art pixel and scales up in whole pixels. Also handles the hero,
  fish, plants, camera and input.
- **`simtest.gd`**: checks that a still pool stays flat, a dam break keeps its water and levels out at the
  right speed, the beach stays stable, and the river reaches the sea. Run it with
  `godot --rendering-driver opengl3 res://simtest.tscn`.

## Pairs well with

[2D pixel art snow and ice](https://www.spritecook.ai/blog/2d-pixel-art-snow-and-ice) by SpriteCook. It makes
a scene go from summer to winter, with snowfall that lands and ponds that freeze from the shore. Their winter
scene and this water look good side by side.

## License

[MIT](LICENSE) © 2026 [MadManBroz](https://madmanbroz.com)
