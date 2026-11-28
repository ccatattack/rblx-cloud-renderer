# cloud-renderer

> [!WARNING]
> **Experimental.** This is a work-in-progress research project, not a production-ready library.
> APIs, settings and file layout can change without notice, performance has only been tested on a
> small number of machines, and there are known rough edges. Use it to learn from or tinker with;
> think twice before shipping it in a live experience. Issues and PRs are welcome.

A volumetric cloud renderer for Roblox, written entirely in Luau. Clouds are ray-marched on the CPU
across parallel Luau actors, cached into a sky cube map, and displayed on a small camera-following
cube built from `SurfaceGui`s and `EditableImage`s.

## What it does

- **Real volumetric clouds**: per-pixel ray marching through a cloud layer, with sun optical depth,
  dual-lobe Henyey–Greenstein phase (silver lining + back scatter), 3-octave multiple-scattering
  approximation, powder darkening, tonemapping and aerial-perspective haze.
- **Seven cloud types** generated from a jittered cellular grid: fair-weather cumulus, towering
  congestus, cumulonimbus with anvils, stratocumulus, altocumulus, cirrus streaks and ragged fractus.
  A slow "weather" field clusters clouds into moist and clear regions, with optional cloud streets
  aligned to the wind.
- **Parallel rendering**: 8 `Actor` workers each own a round-robin share of the sky's tiles and render
  under a per-frame time budget, on-screen tiles first, with a fast coarse pass followed by full detail.
- **No visible tile seams or pops**: finished tiles go into hidden buffers; once the whole view is
  ready it is uploaded to a back layer and crossfaded in.
- **Wind and parallax**: clouds drift with wind; the sky re-renders in "generations" as the camera
  moves or time passes.
- **Live settings panel**: in-game sliders (toggle with **K**) for coverage, density, cloud base/height,
  seed, cloud-type weights, clustering, streets, puffiness, edge detail, wind lean, wind speed/heading,
  sun intensity and sky light.
- **Edit-mode preview**: render a still of the clouds from the command bar without pressing Play.

## Layout

```
src/
  ReplicatedStorage/cloud_renderer/
    core/      types, static config, live settings
    volume/    noise, density field, lighting, ray marcher
    sky/       cube map addressing, tile grid/codec, scheduler, compositor
    worker     LocalScript cloned into each Actor (ships disabled)
  StarterPlayer/StarterPlayerScripts/
    cloud_client   entry point: drives the workers and the sky cube
  StarterGui/cloud_settings/
    panel          the settings panel UI (built in code)
  ServerStorage/cloud_dev/
    preview        edit-mode still renderer (dev tool)
```

## Getting started

Copy the scripts into Studio in the same tree as `src/`: each `.luau` file is a `ModuleScript`,
each `.client.luau` file is a `LocalScript`, and each folder is a `Folder`, except two:

- `cloud_renderer/worker` must be **disabled** (the scheduler clones and enables it).
- `StarterGui/cloud_settings` is a `ScreenGui` with `ResetOnSpawn = false`.

Press Play. The renderer disables the built-in terrain `Clouds` if present. Tweak static tunables
(resolution, worker count, step counts, colours) in `core/config`.

### Edit-mode preview

```lua
require(game.ServerStorage.cloud_dev.preview).render({
	eye = Vector3.new(0, 40, 0),
	target = Vector3.new(1000, 420, 250),
	overrides = { anvils = 1 },
})
require(game.ServerStorage.cloud_dev.preview).clear()
```

## Requirements and caveats

- Needs a recent Roblox Studio: the code uses newer Luau features (`const` bindings, `read`-only table
  type properties, `--!native`) along with Parallel Luau and `EditableImage`.
- `EditableImage` has its own platform requirements and memory limits for published experiences;
  check Roblox's current documentation before shipping.
- Everything runs on the client CPU. Cost depends heavily on `face_size`, `worker_count`,
  `worker_budget_ms` and `primary_steps`; low-end and mobile devices have not been tuned for.
- The sky is a far-field cache: clouds are not real 3D geometry, so you can't fly into them and they
  don't occlude or shadow the world.
- No server-side replication of settings; each client has its own sky.

## License

[MIT](LICENSE)
