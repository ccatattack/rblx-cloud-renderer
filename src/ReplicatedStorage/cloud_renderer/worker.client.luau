--!strict
--!native
--[[
	worker
	runs inside an Actor; cloned per worker by the scheduler.

	owns a round-robin share of the sky cache's tiles. each frame, in the
	parallel phase and under a time budget, it ray-marches tiles that are not
	yet current for this generation, in this order:

	  1. on-screen tiles, coarse pass (one sample per 2x2 block, 4x cheaper,
	     smoothly interpolated across the tile so it reads as soft, not blocky)
	  2. on-screen tiles, full detail
	  3. off-screen tiles, coarse
	  4. off-screen tiles, full detail

	within a tier, tiles nearest the centre of the view go first. the coarse
	pass gets a new view on screen quickly; full detail then sharpens it in
	place. only finished tiles are handed back; a tile in progress resumes next
	frame. once every owned tile is current the worker idles.

	every tile of a generation uses the same origin, wind and settings, so
	tiles always line up. the packet is built in parallel; only the hand-off
	synchronizes.
]]

const replicated_storage = game:GetService("ReplicatedStorage")
const root = replicated_storage.cloud_renderer
local types = require(root.core.types)
local config = require(root.core.config)
local noise = require(root.volume.noise)
local marcher = require(root.volume.marcher)
local cubemap = require(root.sky.cubemap)
local tile_codec = require(root.sky.tile_codec)
local tile_grid = require(root.sky.tile_grid)

const actor = script:GetActor() :: Actor
const result = actor:WaitForChild("result") :: BindableEvent

const march_pixel = marcher.march_pixel
const ign = noise.ign
const direction = cubemap.direction
const pack_rgba = tile_codec.pack_rgba
const lerp_rgba = tile_codec.lerp_rgba
const readu32 = buffer.readu32
const writeu32 = buffer.writeu32
const clock = os.clock
const floor, min, max = math.floor, math.min, math.max

const face_size = tile_grid.face_size
const tile_size = tile_grid.tile_size
const tile_texels = tile_size * tile_size
const budget = config.worker_budget_ms / 1000
const view_margin = config.view_margin
const record_bytes = tile_codec.record_bytes(tile_size)
const texel_bytes = tile_codec.texel_bytes
const max_tiles_per_frame = 32
const coarse_block = 2 -- coarse pass: one sample per coarse_block x coarse_block texels
const coarse_side = tile_size // coarse_block
const coarse_samples = coarse_side * coarse_side

-- tier bonuses (each outranks any centre-distance difference, which spans [-1, 1])
const bonus_visible_coarse, bonus_visible_fine, bonus_hidden_coarse = 6, 4, 2

assert(tile_size % coarse_block == 0, "tile_size must be a multiple of the coarse block")

assert(tile_grid.tiles_per_side <= tile_codec.max_tiles_per_side, "too many tiles per face for the record header")

-- owned tile ids, and the tile_codec.key each was last rendered at
const owned: { number } = {}
const rendered_key: { number } = {}

-- state -------------------------------------------------------------------------
local applied_version = 0 -- live settings version applied in this actor
local generation = 0 -- generation currently being rendered
local current = 0 -- in-progress tile (index into `owned`), 0 = none
local current_level = 0 -- detail level the in-progress tile is being rendered at
local cursor = 0 -- next sample of the in-progress tile

const tile_texel_buffer = buffer.create(tile_texels * texel_bytes)
const coarse_buffer = buffer.create(coarse_samples * texel_bytes)
const packet_buffer = buffer.create(record_bytes * max_tiles_per_frame)

-- tile selection ----------------------------------------------------------------

-- next tile to work on and the level to render it at (see the tier list above).
-- returns 0 when everything owned is at full detail for this generation.
const function pick_tile(look: Vector3, cos_limit: number): (number, number)
	const centers = tile_grid.centers
	const coarse_key = tile_codec.key(generation, tile_codec.coarse)
	const fine_key = tile_codec.key(generation, tile_codec.fine)

	local best, best_level, best_score = 0, 0, -math.huge
	for i, id in owned do
		const key = rendered_key[i]
		if key < fine_key then
			const needs_coarse = key < coarse_key
			const facing = centers[id]:Dot(look)
			const visible = facing > cos_limit
			const bonus = if visible
				then (if needs_coarse then bonus_visible_coarse else bonus_visible_fine)
				else (if needs_coarse then bonus_hidden_coarse else 0)
			if facing + bonus > best_score then
				best, best_score = i, facing + bonus
				best_level = if needs_coarse then tile_codec.coarse else tile_codec.fine
			end
		end
	end
	return best, best_level
end

-- marches the texel (px, py) of `face`, offset by (dx, dy) texels inside it
const function sample(face: number, px: number, py: number, dx: number, dy: number, origin: Vector3, sun: Vector3): number
	const u = (px + dx) / face_size * 2 - 1
	const v = 1 - (py + dy) / face_size * 2
	const r, g, b, a = march_pixel(origin, direction(face, u, v).Unit, sun, ign(px, py + face * face_size, generation))
	return pack_rgba(r, g, b, a)
end

-- bilinearly expands the coarse samples (block centres) to every texel of the tile
const function expand_coarse()
	const last = coarse_side - 1
	for y = 0, tile_size - 1 do
		const gy = min(max((y + 0.5) / coarse_block - 0.5, 0), last)
		const y0 = floor(gy)
		const y1, ty = min(y0 + 1, last), gy - y0
		for x = 0, tile_size - 1 do
			const gx = min(max((x + 0.5) / coarse_block - 0.5, 0), last)
			const x0 = floor(gx)
			const x1, tx = min(x0 + 1, last), gx - x0
			const top = lerp_rgba(
				readu32(coarse_buffer, (y0 * coarse_side + x0) * texel_bytes),
				readu32(coarse_buffer, (y0 * coarse_side + x1) * texel_bytes),
				tx
			)
			const bottom = lerp_rgba(
				readu32(coarse_buffer, (y1 * coarse_side + x0) * texel_bytes),
				readu32(coarse_buffer, (y1 * coarse_side + x1) * texel_bytes),
				tx
			)
			writeu32(tile_texel_buffer, (y * tile_size + x) * texel_bytes, lerp_rgba(top, bottom, ty))
		end
	end
end

-- messages ----------------------------------------------------------------------

actor:BindToMessage("setup", function(assignment: types.assignment)
	for id = 1, tile_grid.tile_count do
		if (id - 1) % assignment.count == assignment.index - 1 then
			table.insert(owned, id)
			table.insert(rendered_key, 0)
		end
	end
end)

actor:BindToMessageParallel("render", function(frame: types.frame_data)
	if #owned == 0 then
		return
	end

	if frame.settings_version ~= applied_version then
		applied_version = frame.settings_version
		marcher.apply(frame.settings)
	end
	if frame.generation ~= generation then
		generation = frame.generation
		current = 0 -- the tile in progress belongs to an outdated snapshot
	end
	marcher.set_wind(frame.wind_offset)

	const origin = frame.generation_origin
	const look = frame.cam_cframe.LookVector
	const sun = frame.sun_dir
	const cos_limit = tile_grid.cos_limit(frame.tan_half_fov, frame.aspect, view_margin)
	const deadline = clock() + budget

	local finished = 0
	while finished < max_tiles_per_frame and clock() < deadline do
		if current == 0 then
			current, current_level = pick_tile(look, cos_limit)
			cursor = 0
			if current == 0 then
				break -- every owned tile is at full detail; idle until the next generation
			end
		end

		const id = owned[current]
		const face = tile_grid.faces[id]
		const tile_x, tile_y = tile_grid.xs[id], tile_grid.ys[id]
		const base_x, base_y = tile_x * tile_size, tile_y * tile_size
		const samples = if current_level == tile_codec.coarse then coarse_samples else tile_texels

		-- march samples of the current tile until done or out of time
		while cursor < samples and clock() < deadline do
			if current_level == tile_codec.coarse then
				-- one sample at the block centre; expanded once the tile is done
				const bx, by = (cursor % coarse_side) * coarse_block, (cursor // coarse_side) * coarse_block
				const texel = sample(face, base_x + bx, base_y + by, coarse_block * 0.5, coarse_block * 0.5, origin, sun)
				writeu32(coarse_buffer, cursor * texel_bytes, texel)
			else
				const px, py = base_x + cursor % tile_size, base_y + cursor // tile_size
				writeu32(tile_texel_buffer, cursor * texel_bytes, sample(face, px, py, 0.5, 0.5, origin, sun))
			end
			cursor += 1
		end

		if cursor < samples then
			break -- resume this tile next frame
		end
		if current_level == tile_codec.coarse then
			expand_coarse()
		end

		-- tile finished: append its record to this frame's packet
		const at = finished * record_bytes
		tile_codec.write_header(packet_buffer, at, face, tile_x, tile_y, generation, current_level)
		buffer.copy(packet_buffer, tile_codec.texels_at(at), tile_texel_buffer, 0, tile_texels * texel_bytes)
		rendered_key[current] = tile_codec.key(generation, current_level)
		current = 0
		finished += 1
	end

	const packet = buffer.create(finished * record_bytes)
	buffer.copy(packet, 0, packet_buffer, 0, finished * record_bytes)

	-- hand-off: firing the result event must happen in the serial phase
	task.synchronize()
	result:Fire(packet, finished)
end)
