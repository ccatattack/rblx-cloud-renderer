--!strict
--[[
	cloud_client
	entry point. owns the generation snapshots, feeds the workers, and keeps
	the sky cube on the camera.

	a new generation (origin, wind, settings) starts when the settings change,
	or once the current one is on screen and the camera has moved far enough or
	enough time has passed for the wind to have visibly moved the clouds.
]]

const players = game:GetService("Players")
const run_service = game:GetService("RunService")
const lighting_service = game:GetService("Lighting")
const replicated_storage = game:GetService("ReplicatedStorage")

const root = replicated_storage.cloud_renderer
local types = require(root.core.types)
local config = require(root.core.config)
local settings = require(root.core.settings)
local compositor = require(root.sky.compositor)
local scheduler = require(root.sky.scheduler)
local tile_grid = require(root.sky.tile_grid)

const min_sun_elevation = 0.05
const player = assert(players.LocalPlayer, "cloud_client must run on the client")

const worker_template = root:FindFirstChild("worker")
assert(worker_template and worker_template:IsA("LocalScript"), "cloud_renderer.worker must be a LocalScript")

-- the ray-marcher replaces engine clouds
const terrain = workspace.Terrain
const terrain_clouds = terrain and terrain:FindFirstChildOfClass("Clouds")
if terrain_clouds and terrain_clouds:IsA("Clouds") then
	terrain_clouds.Enabled = false
end

-- pipeline ----------------------------------------------------------------------
const target = compositor.new(assert(workspace.CurrentCamera, "no camera to attach the sky cube to"))

const workers = scheduler.new(worker_template, player:WaitForChild("PlayerScripts"), config.worker_count, function(packet: buffer, tiles: number)
	compositor.receive(target, packet, tiles)
end)

-- environment -------------------------------------------------------------------
const function sun_direction(): Vector3
	const sun = lighting_service:GetSunDirection()
	if sun.Y < min_sun_elevation then
		return Vector3.new(sun.X, min_sun_elevation, sun.Z).Unit
	end
	return sun
end

-- wind drift is integrated here so speed/heading changes never make clouds jump
local wind_offset = Vector3.zero

const function advance_wind(dt: number)
	const heading = math.rad(settings.get("wind_heading"))
	const velocity = Vector3.new(math.cos(heading), 0, math.sin(heading)) * settings.get("wind_speed")
	wind_offset += velocity * dt
end

-- generations -------------------------------------------------------------------
const reorigin_distance_sq = config.reorigin_distance * config.reorigin_distance

local generation = 0
local generation_origin = Vector3.zero
local generation_wind = Vector3.zero
local generation_version = 0
local generation_started = 0

const function update_generation(position: Vector3)
	const version = settings.version()
	const moved = position - generation_origin
	const on_screen = compositor.presented_generation(target) >= generation

	const settings_changed = version ~= generation_version
	const travelled = moved:Dot(moved) > reorigin_distance_sq
	const drifted = os.clock() - generation_started > config.generation_interval

	if generation == 0 or settings_changed or (on_screen and (travelled or drifted)) then
		generation += 1
		generation_origin = position
		generation_wind = wind_offset
		generation_version = version
		generation_started = os.clock()
	end
end

-- frame loop --------------------------------------------------------------------
-- right after the camera updates, so the sky cube never lags a frame behind
run_service:BindToRenderStep("cloud_renderer", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
	advance_wind(dt)

	const camera = workspace.CurrentCamera
	if not camera then
		return
	end
	const viewport = camera.ViewportSize
	const cframe = camera.CFrame
	const tan_half_fov = math.tan(math.rad(camera.FieldOfView) * 0.5)
	const aspect = viewport.X / viewport.Y

	compositor.follow(target, cframe.Position)
	update_generation(cframe.Position)
	compositor.update(target, dt, cframe.LookVector, tile_grid.cos_limit(tan_half_fov, aspect, 0))

	if not scheduler.busy(workers) then
		const frame: types.frame_data = {
			cam_cframe = cframe,
			tan_half_fov = tan_half_fov,
			aspect = aspect,
			sun_dir = sun_direction(),
			generation = generation,
			generation_origin = generation_origin,
			wind_offset = generation_wind,
			settings = settings.snapshot(),
			settings_version = generation_version,
		}
		scheduler.dispatch(workers, frame)
	end
end)
