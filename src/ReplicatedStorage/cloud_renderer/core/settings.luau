--!strict
--[[
	settings
	live cloud settings, shared by the renderer and the settings panel.

	values are snapshotted into every frame sent to the workers. changing a
	setting marked `refresh` bumps the version, which makes the workers redraw
	the sky cache (on-screen tiles first). wind speed only moves the clouds.

	cloud type weights are relative; fair-weather cumulus always weighs 1.
	clustering groups clouds into moist and clear regions; cloud streets line
	them up in rows along the wind.
]]

local types = require(script.Parent.types)

-- the spec list is never mutated; each spec is read-only by type
const specs: { types.setting_spec } = {
	{ key = "coverage", label = "coverage", group = "sky", min = 0.05, max = 0.95, step = 0.01, default = 0.45, refresh = true },
	{ key = "density", label = "density", group = "sky", min = 0.03, max = 0.6, step = 0.01, default = 0.2, refresh = true },
	{ key = "cloud_base", label = "cloud base", group = "sky", min = 200, max = 3000, step = 10, default = 900, refresh = true },
	{ key = "cloud_height", label = "max height", group = "sky", min = 600, max = 7000, step = 50, default = 4300, refresh = true },
	{ key = "seed", label = "seed", group = "sky", min = 0, max = 999, step = 1, default = 7, refresh = true },

	{ key = "towering", label = "towering cumulus", group = "cloud types", min = 0, max = 2, step = 0.05, default = 0.6, refresh = true },
	{ key = "anvils", label = "storm anvils", group = "cloud types", min = 0, max = 1, step = 0.05, default = 0.15, refresh = true },
	{ key = "flat", label = "flat stratocumulus", group = "cloud types", min = 0, max = 2, step = 0.05, default = 0.4, refresh = true },
	{ key = "altocumulus", label = "altocumulus", group = "cloud types", min = 0, max = 2, step = 0.05, default = 0.3, refresh = true },
	{ key = "cirrus", label = "cirrus streaks", group = "cloud types", min = 0, max = 2, step = 0.05, default = 0.3, refresh = true },
	{ key = "fractus", label = "ragged scraps", group = "cloud types", min = 0, max = 2, step = 0.05, default = 0.3, refresh = true },

	{ key = "clustering", label = "clustering", group = "pattern", min = 0, max = 1, step = 0.01, default = 0.6, refresh = true },
	{ key = "streets", label = "cloud streets", group = "pattern", min = 0, max = 1, step = 0.01, default = 0.25, refresh = true },

	{ key = "puffiness", label = "puffiness", group = "shape", min = 0, max = 1, step = 0.01, default = 0.45, refresh = true },
	{ key = "detail", label = "edge detail", group = "shape", min = 0, max = 1.5, step = 0.01, default = 1.0, refresh = true },
	{ key = "shear", label = "wind lean", group = "shape", min = 0, max = 1, step = 0.01, default = 0.3, refresh = true },

	{ key = "wind_speed", label = "wind speed", group = "wind", min = 0, max = 40, step = 0.5, default = 3.5, refresh = false },
	{ key = "wind_heading", label = "wind heading", group = "wind", min = 0, max = 360, step = 1, default = 25, refresh = true },

	{ key = "sun", label = "sun intensity", group = "light", min = 0.2, max = 3, step = 0.05, default = 1, refresh = true },
	{ key = "ambient", label = "sky light", group = "light", min = 0.2, max = 2, step = 0.05, default = 1, refresh = true },
}

const by_key: { [string]: types.setting_spec } = {}
for _, spec in specs do
	by_key[spec.key] = spec
end

local values: types.cloud_settings = {}
local version = 1
const changed_event = Instance.new("BindableEvent")

local settings = {}

settings.specs = specs
-- fires (key: string, value: number) after a setting changes
settings.changed = changed_event.Event

function settings.get(key: string): number
	return values[key]
end

function settings.version(): number
	return version
end

-- copy safe to send across actors
function settings.snapshot(): types.cloud_settings
	return table.clone(values)
end

-- clamps and snaps to the spec's step; returns the value actually stored
function settings.set(key: string, value: number): number
	const spec = by_key[key]
	assert(spec, `unknown cloud setting '{key}'`)

	const snapped = math.clamp(math.round(value / spec.step) * spec.step, spec.min, spec.max)
	if values[key] == snapped then
		return snapped
	end

	values[key] = snapped
	if spec.refresh then
		version += 1
	end
	changed_event:Fire(key, snapped)
	return snapped
end

function settings.reset()
	for _, spec in specs do
		settings.set(spec.key, spec.default)
	end
end

for _, spec in specs do
	values[spec.key] = spec.default
end

return table.freeze(settings)
