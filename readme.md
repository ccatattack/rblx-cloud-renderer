# cloud-renderer

> [!WARNING]
> **experimental.** this is a work in progress, not a finished library. settings, apis and layout can
> change without notice, performance has only been checked on a few machines, and there are rough
> edges. good for learning from or tinkering with; think twice before shipping it in a live game.
> issues and prs welcome.

volumetric clouds for roblox, written entirely in luau. clouds are ray-marched on the cpu across
parallel luau actors, cached into a sky cube map, and shown on a small camera-following cube made of
`SurfaceGui`s and `EditableImage`s.

- real volumetric lighting: sun optical depth, dual-lobe henyey-greenstein phase (silver lining +
  back scatter), 3-octave multiple scattering, powder darkening, tonemapping, aerial haze
- seven cloud types from a jittered cell grid: fair-weather cumulus, towering congestus,
  cumulonimbus with anvils, stratocumulus, altocumulus, cirrus streaks, ragged fractus
- a slow weather field clusters clouds into moist and clear regions, with optional cloud streets
  along the wind
- 8 `Actor` workers render tiles under a per-frame time budget, on-screen first, coarse pass then
  full detail
- no tile seams or pops: finished views upload to a back layer and crossfade in
- wind drift and parallax; the sky re-renders in generations as the camera moves or time passes
- live settings panel (toggle with `K`)
- edit-mode preview from the command bar, no play needed

## install

copy `src/` into studio keeping the same tree. each `.luau` file is a `ModuleScript`, each
`.client.luau` file is a `LocalScript`, each folder is a `Folder`, except:

- `ReplicatedStorage/cloud_renderer/worker` must be **disabled** (the scheduler clones and enables it)
- `StarterGui/cloud_settings` is a `ScreenGui` with `ResetOnSpawn = false`

press play. the renderer turns off terrain `Clouds` if there are any.

## use

everything starts on its own from `cloud_client`. change settings at runtime from any client script:

```lua
local settings = require(game.ReplicatedStorage.cloud_renderer.core.settings)

settings.set("coverage", 0.7)
settings.set("anvils", 1)
settings.set("wind_speed", 12)
settings.reset()
```

static tunables (resolution, worker count, step counts, colours) live in `core/config`.

### preview in edit mode

```lua
require(game.ServerStorage.cloud_dev.preview).render({
	eye = Vector3.new(0, 40, 0),
	target = Vector3.new(1000, 420, 250),
	overrides = { anvils = 1 },
})
require(game.ServerStorage.cloud_dev.preview).clear()
```

## settings

| group | keys |
| --- | --- |
| sky | `coverage`, `density`, `cloud_base`, `cloud_height`, `seed` |
| cloud types | `towering`, `anvils`, `flat`, `altocumulus`, `cirrus`, `fractus` |
| pattern | `clustering`, `streets` |
| shape | `puffiness`, `detail`, `shear` |
| wind | `wind_speed`, `wind_heading` |
| light | `sun`, `ambient` |

ranges and defaults are in `core/settings`.

## layout

```
src/
  ReplicatedStorage/cloud_renderer/
    core/      types, static config, live settings
    volume/    noise, density field, lighting, ray marcher
    sky/       cube map, tile grid and codec, scheduler, compositor
    worker     LocalScript cloned into each Actor (ships disabled)
  StarterPlayer/StarterPlayerScripts/
    cloud_client   entry point: drives the workers and the sky cube
  StarterGui/cloud_settings/
    panel          settings panel, built in code
  ServerStorage/cloud_dev/
    preview        edit-mode still renderer
```

## caveats

- needs a recent studio: uses `const`, read-only table types, `--!native`, parallel luau and
  `EditableImage`
- `EditableImage` has its own requirements and memory limits in published games; check roblox's docs
  before shipping
- all client cpu. cost depends mostly on `face_size`, `worker_count`, `worker_budget_ms` and
  `primary_steps`. low-end and mobile aren't tuned
- the sky is a far-field cache, not geometry: you can't fly into clouds and they don't shadow the world
- settings are per client, nothing replicates

## license

mit, see [license](license).
