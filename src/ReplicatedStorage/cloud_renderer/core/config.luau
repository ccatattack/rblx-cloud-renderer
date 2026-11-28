--!strict
--[[
	config
	static engine tunables. frozen at load; hot modules copy what they need into
	consts. anything a player can change at runtime lives in core/settings.
]]

local types = require(script.Parent.types)

const config: types.cloud_config = table.freeze({
	-- sky cache -------------------------------------------------------------
	face_size = 448, -- cube-map face resolution (texels per 90 degrees)
	tile_size = 16, -- workers render and hand over whole tiles
	cube_distance = 20, -- studs from the camera to the sky cube's faces
	worker_count = 8, -- actors; tiles are dealt round-robin
	worker_budget_ms = 6, -- per-worker time slice per frame
	reorigin_distance = 60, -- camera travel (studs) that starts a new generation (parallax)
	generation_interval = 5, -- seconds before a new generation picks up wind drift
	view_margin = 0.35, -- radians of slack around the view when deciding what's on screen
	crossfade_time = 0.35, -- seconds to fade a newly presented sky in over the old one

	-- marching --------------------------------------------------------------
	max_distance = 16000, -- skip layers that start further than this
	max_march = 10000, -- longest distance marched through the layer
	primary_steps = 256, -- max steps; step length adapts to distance
	light_steps = 5,
	light_step_size = 60,
	absorption = 1.0,
	thermal_scale = 1 / 1500, -- 1 / thermal cell size (studs)
	detail_scale = 1 / 200, -- billow erosion frequency

	-- shading ---------------------------------------------------------------
	sun_color = Vector3.new(1.9, 1.8, 1.65),
	ambient_top = Vector3.new(1.0, 1.04, 1.12),
	ambient_bottom = Vector3.new(0.55, 0.60, 0.70),
	haze_color = Vector3.new(0.70, 0.80, 0.92),
	haze_distance = 18000,
	exposure = 1.15,
})

return config
