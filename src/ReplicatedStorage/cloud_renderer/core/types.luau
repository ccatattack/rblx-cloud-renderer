--!strict
--[[
	types
	shared type definitions for the cloud renderer.
]]

-- static engine tunables, frozen at load (see core/config)
export type cloud_config = {
	-- sky cache
	read face_size: number,
	read tile_size: number,
	read cube_distance: number,
	read worker_count: number,
	read worker_budget_ms: number,
	read reorigin_distance: number,
	read generation_interval: number,
	read view_margin: number,
	read crossfade_time: number,

	-- marching
	read max_distance: number,
	read max_march: number,
	read primary_steps: number,
	read light_steps: number,
	read light_step_size: number,
	read absorption: number,
	read thermal_scale: number,
	read detail_scale: number,

	-- shading
	read sun_color: Vector3,
	read ambient_top: Vector3,
	read ambient_bottom: Vector3,
	read haze_color: Vector3,
	read haze_distance: number,
	read exposure: number,
}

-- live, player-tunable values keyed by setting name (see core/settings)
export type cloud_settings = { [string]: number }

-- one live setting: its range, default, panel group, and whether it redraws the sky
export type setting_spec = {
	read key: string,
	read label: string,
	read group: string,
	read min: number,
	read max: number,
	read step: number,
	read default: number,
	read refresh: boolean,
}

-- per-frame message sent to every worker. the generation fields are a frozen
-- snapshot: every tile of one generation is rendered from the same origin,
-- wind and settings, so tiles always line up with each other.
export type frame_data = {
	cam_cframe: CFrame, -- live camera, only used to prioritise on-screen tiles
	tan_half_fov: number,
	aspect: number,
	sun_dir: Vector3,
	generation: number,
	generation_origin: Vector3, -- where rays start for this generation
	wind_offset: Vector3, -- wind drift frozen for this generation (studs)
	settings: cloud_settings,
	settings_version: number,
}

-- which cache tiles a worker owns: every tile id where id % count == index - 1
export type assignment = {
	index: number,
	count: number,
}

return nil
