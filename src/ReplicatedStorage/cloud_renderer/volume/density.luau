--!strict
--!native
--[[
	density
	cellular cloud density field.

	the sky is divided into a jittered grid of cells. a slow "weather" field
	(per seed) marks moist and dry regions, and optional cloud streets line
	cells up along the wind; together they set each cell's chance of holding a
	cloud and which kind it becomes:

	  humilis        fair-weather puffs, wider than tall, often in small clusters
	  congestus      towering cauliflower columns (favoured in moist regions)
	  cumulonimbus   full-height storm towers with a spreading anvil top
	  stratocumulus  broad, flat, lumpy patches
	  altocumulus    mid-level patches of small puffs
	  cirrus         thin, high streaks stretched along the wind
	  fractus        small ragged low scraps (favoured in dry regions)

	each cloud is built from one or more lobes (rounded columns with a flat
	base, bulging body and rounded crown) and leans downwind with height.
	overlapping lobes and neighbouring clouds combine with a soft union, so
	clouds merge and bridge into each other instead of clipping. domain-warped
	billow noise then carves the cauliflower surface, fading out with distance.

	live settings arrive through apply(); the integrated wind drift through
	set_wind(). both are per-actor module state.
]]

local types = require(script.Parent.Parent.core.types)
local config = require(script.Parent.Parent.core.config)
local noise = require(script.Parent.noise)

const perlin = math.noise
const clamp, floor, sqrt, sin, cos, max, min, abs, rad =
	math.clamp, math.floor, math.sqrt, math.sin, math.cos, math.max, math.min, math.abs, math.rad
const band, bor, lshift = bit32.band, bit32.bor, bit32.lshift
const billow3 = noise.billow3

-- grid ------------------------------------------------------------------------
const cell_size = 1 / config.thermal_scale -- studs per cell
const inv_cell_size = config.thermal_scale
const key_bias = 32768 -- shifts signed cell coordinates into 16 unsigned bits
const max_cached_cells = 4096
const max_reach = 0.95 -- cells; keeps every cloud inside the 3x3 neighbourhood searched

-- organisation ------------------------------------------------------------------
const weather_scale = 0.16 -- cell-space frequency of moist / dry regions
const street_spacing = 2.6 -- cells between cloud streets
const two_pi = math.pi * 2

-- shape -----------------------------------------------------------------------
const detail_scale = config.detail_scale
const base_fade = 1 / 60 -- density ramps in over the bottom 60 studs of a cloud
const base_tuck = 0.78 -- base width relative to the widest point of the body
const lump_scale = 1 / 520 -- large puffs that break up silhouettes
const warp_scale, warp_amount = 0.35, 0.6
const detail_fade_distance = 9000
const detail_wind_factor = 1.4 -- small-scale detail churns faster than the cells drift
const lean_per_stud = 0.05 -- horizontal lean per stud of height at shear = 1
const anvil_center, anvil_half_width = 0.86, 0.1 -- normalized height band of an anvil
const half_pi = math.pi / 2
const max_lobes = 4
const max_erode = 0.95 -- keeps the erosion remap well-defined for rough kinds
const breakup_scale = 1 / 320 -- mid-scale puffs that split rough kinds even when far away

-- one cell's cloud, derived deterministically from its grid position (immutable)
type thermal_cell = {
	read active: boolean,
	read x: number, -- footprint centre (wind space)
	read z: number,
	read radius: number, -- studs, before per-lobe scaling
	read aspect: number, -- footprint stretch along (ax, az)
	read ax: number,
	read az: number,
	read top: number, -- column height above its base, before per-lobe scaling
	read cap: number, -- upper fraction that rounds into the crown
	read taper: number, -- narrowing toward the top
	read anvil: number, -- anvil spread multiplier (0 = none)
	read base_offset: number, -- studs above the layer base
	read opacity: number, -- density multiplier (thin kinds < 1)
	read edge: number, -- inverse edge falloff width; low = soft, wispy edges
	read roughness: number, -- erosion multiplier; high = broken into puffs / fibres
	read lean_x: number, -- horizontal shift per stud of height
	read lean_z: number,
	read reach: number, -- conservative footprint radius for skipping
	read lobe_count: number,
	read lobe_x: { number }, -- lobe offsets from the centre (studs, wind space)
	read lobe_z: { number },
	read lobe_r: { number }, -- radius multipliers
	read lobe_top: { number }, -- height multipliers
}

const empty_cell: thermal_cell = table.freeze({
	active = false,
	x = 0,
	z = 0,
	radius = 0,
	aspect = 1,
	ax = 1,
	az = 0,
	top = 0,
	cap = 1,
	taper = 0,
	anvil = 0,
	base_offset = 0,
	opacity = 0,
	edge = 1,
	roughness = 1,
	lean_x = 0,
	lean_z = 0,
	reach = 0,
	lobe_count = 0,
	lobe_x = {},
	lobe_z = {},
	lobe_r = {},
	lobe_top = {},
})

-- live parameters (see apply) -------------------------------------------------
local base, height, layer_height = 900, 4300, 4730
local coverage, density_scale, detail_strength, lump_amount = 0.45, 0.2, 1, 0.45
local weight_towering, weight_anvils, weight_flat = 0.6, 0.15, 0.4
local weight_alto, weight_cirrus, weight_fractus = 0.3, 0.3, 0.3
local clustering, streets = 0.6, 0.25
local heading = 0
local lean_x, lean_z = 0, 0
local seed = 0

-- integrated wind drift
local wind_x, wind_z = 0, 0
local detail_offset = Vector3.zero

-- cell cache, keyed by bit-packed grid coordinates
local cells: { [number]: thermal_cell } = {}
local cached = 0

local density = {}

-- configuration -----------------------------------------------------------------

function density.apply(s: types.cloud_settings)
	base, height = s.cloud_base, s.cloud_height
	layer_height = height * 1.1
	coverage, density_scale = s.coverage, s.density
	detail_strength, lump_amount = s.detail, s.puffiness
	weight_towering, weight_anvils, weight_flat = s.towering, s.anvils, s.flat
	weight_alto, weight_cirrus, weight_fractus = s.altocumulus, s.cirrus, s.fractus
	clustering, streets = s.clustering, s.streets
	seed = s.seed

	heading = rad(s.wind_heading)
	const lean = s.shear * lean_per_stud
	lean_x, lean_z = cos(heading) * lean, sin(heading) * lean

	table.clear(cells)
	cached = 0
end

function density.set_wind(offset: Vector3)
	wind_x, wind_z = offset.X, offset.Z
	detail_offset = offset * detail_wind_factor
end

-- vertical extent of the cloud layer in world studs
function density.layer(): (number, number)
	return base, base + layer_height
end

-- cells -----------------------------------------------------------------------

-- deterministic [0, 1) hash of an integer cell and channel
const function hash(ix: number, iz: number, k: number): number
	return (sin(ix * 127.1 + iz * 311.7 + k * 74.7 + seed * 19.19) * 43758.5453) % 1
end

const function cell_key(ix: number, iz: number): number
	return bor(lshift(band(ix + key_bias, 0xffff), 16), band(iz + key_bias, 0xffff))
end

-- moisture in [0, 1]: slow regional variation, so skies cluster into busy and clear areas
const function weather(ix: number, iz: number): number
	return clamp(0.5 + perlin(ix * weather_scale + seed * 1.731, iz * weather_scale - seed * 0.917, 0.5) * 0.9, 0, 1)
end

-- cloud-street banding in [0, 1]: rows of cells running along the wind
const function street(ix: number, iz: number): number
	const across = -ix * sin(heading) + iz * cos(heading)
	return 0.5 + 0.5 * cos(across * two_pi / street_spacing)
end

type kind = "humilis" | "congestus" | "cumulonimbus" | "stratocumulus" | "altocumulus" | "cirrus" | "fractus"

-- picks a kind from the live weights, nudged by how moist the region is
const function roll_kind(roll: number, moisture: number): kind
	const w_humilis = 1.2 - moisture * 0.6
	const w_congestus = weight_towering * (0.4 + moisture)
	const w_cumulonimbus = weight_anvils * moisture * moisture * 1.5
	const w_stratocumulus = weight_flat
	const w_altocumulus = weight_alto
	const w_cirrus = weight_cirrus
	const w_fractus = weight_fractus * (1.2 - moisture)

	local pick = roll
		* (w_humilis + w_congestus + w_cumulonimbus + w_stratocumulus + w_altocumulus + w_cirrus + w_fractus)
	pick -= w_humilis
	if pick < 0 then
		return "humilis"
	end
	pick -= w_congestus
	if pick < 0 then
		return "congestus"
	end
	pick -= w_cumulonimbus
	if pick < 0 then
		return "cumulonimbus"
	end
	pick -= w_stratocumulus
	if pick < 0 then
		return "stratocumulus"
	end
	pick -= w_altocumulus
	if pick < 0 then
		return "altocumulus"
	end
	pick -= w_cirrus
	if pick < 0 then
		return "cirrus"
	end
	return "fractus"
end

const function build_cell(ix: number, iz: number): thermal_cell
	const moisture = weather(ix, iz)
	const local_coverage = clamp(
		coverage + (moisture - 0.5) * clustering * 1.2 + (street(ix, iz) - 0.5) * streets * 0.9,
		0,
		1
	)
	if hash(ix, iz, 0) >= local_coverage then
		return empty_cell
	end

	const k = roll_kind(hash(ix, iz, 5), moisture)
	const a, b, c, d = hash(ix, iz, 3), hash(ix, iz, 4), hash(ix, iz, 6), hash(ix, iz, 7)

	-- kind shape: radius (cells), stretch, height, crown, taper, anvil, base, opacity, lobes
	local radius, aspect, top, cap, taper, anvil = 0.3, 1, 0.2 * height, 0.6, 0.1, 0
	local base_offset, opacity, lobes, spread = 0, 1, 1, 0.0
	local edge, roughness = 1.6, 1
	local angle = hash(ix, iz, 8) * math.pi

	if k == "humilis" then
		radius, aspect = 0.2 + 0.12 * a, 1 + 0.4 * b
		top, cap, taper = (0.09 + 0.1 * c) * height, 0.7, 0.1
		base_offset = (hash(ix, iz, 9) - 0.5) * 120
		lobes, spread = 1 + floor(d * 3), 0.55
	elseif k == "congestus" then
		radius, aspect = 0.3 + 0.12 * a, 1 + 0.25 * b
		top, cap, taper = (0.32 + 0.38 * c) * height, 0.55, 0.2
		base_offset = (hash(ix, iz, 9) - 0.5) * 80
		lobes, spread = 1 + floor(d * 2), 0.35
	elseif k == "cumulonimbus" then
		radius, aspect = 0.32 + 0.08 * a, 1 + 0.15 * b
		top, cap, taper, anvil = (0.9 + 0.1 * c) * height, 0.15, 0.1, 1.5 + 0.3 * d
		lobes, spread = 2, 0.3
	elseif k == "stratocumulus" then
		radius, aspect = 0.32 + 0.1 * a, 1.3 + 0.4 * b
		top, cap, taper = (0.05 + 0.05 * c) * height + 120, 0.8, 0
		base_offset = (hash(ix, iz, 9) - 0.5) * 60
		lobes, spread = 3, 0.5
		edge, roughness = 1.2, 1.2
	elseif k == "altocumulus" then
		radius, aspect = 0.36 + 0.1 * a, 1.2 + 0.4 * b
		top, cap, taper = 140 + 160 * c, 0.85, 0
		base_offset = (0.48 + 0.14 * d) * height
		opacity, lobes, spread = 0.85, 4, 0.55
		edge, roughness = 0.9, 1.8
	elseif k == "cirrus" then
		radius, aspect = 0.16 + 0.06 * a, 3.6 + 1.2 * b
		top, cap, taper = 90 + 90 * c, 0.9, 0
		base_offset = (0.82 + 0.12 * d) * height
		opacity, lobes, spread = 0.12, 2, 0.6
		edge, roughness = 0.5, 2.2
		angle = heading + (b - 0.5) * 0.5 -- streaks follow the wind
	else -- fractus
		radius, aspect = 0.1 + 0.06 * a, 1.3 + 0.6 * b
		top, cap, taper = (0.03 + 0.03 * c) * height + 60, 0.75, 0.1
		base_offset = (hash(ix, iz, 9) - 0.6) * 90
		opacity, lobes, spread = 0.7, 2, 0.8
		edge, roughness = 0.8, 2
	end

	-- keep the whole cloud inside the neighbourhood the sampler searches
	const extent = radius * aspect * max(1, anvil) * (1 + spread)
	if extent > max_reach then
		radius *= max_reach / extent
	end

	const r = radius * cell_size
	const ax, az = cos(angle), sin(angle)

	-- lobes: a main lobe plus smaller satellites spread along the footprint
	const lobe_x: { number } = {}
	const lobe_z: { number } = {}
	const lobe_r: { number } = {}
	const lobe_top: { number } = {}
	local reach = 0
	for i = 1, min(lobes, max_lobes) do
		local offset_along, offset_across, scale, rise = 0, 0, 1, 1
		if i > 1 then
			const t = hash(ix, iz, 10 + i)
			const u = hash(ix, iz, 20 + i)
			offset_along = (t - 0.5) * 2 * spread * r * aspect
			offset_across = (u - 0.5) * 2 * spread * r * 0.6
			scale = 0.55 + 0.35 * hash(ix, iz, 30 + i)
			rise = 0.6 + 0.4 * hash(ix, iz, 40 + i)
		end
		const lx = ax * offset_along - az * offset_across
		const lz = az * offset_along + ax * offset_across
		table.insert(lobe_x, lx)
		table.insert(lobe_z, lz)
		table.insert(lobe_r, scale)
		table.insert(lobe_top, rise)
		reach = max(reach, sqrt(lx * lx + lz * lz) + r * scale * aspect * max(1, anvil) * (1 + lump_amount))
	end

	return {
		active = true,
		x = (ix + 0.2 + 0.6 * hash(ix, iz, 1)) * cell_size,
		z = (iz + 0.2 + 0.6 * hash(ix, iz, 2)) * cell_size,
		radius = r,
		aspect = aspect,
		ax = ax,
		az = az,
		top = top,
		cap = cap,
		taper = taper,
		anvil = anvil,
		base_offset = base_offset,
		opacity = opacity,
		edge = edge,
		roughness = roughness,
		lean_x = lean_x,
		lean_z = lean_z,
		reach = reach + sqrt(lean_x * lean_x + lean_z * lean_z) * (base_offset + top),
		lobe_count = #lobe_x,
		lobe_x = lobe_x,
		lobe_z = lobe_z,
		lobe_r = lobe_r,
		lobe_top = lobe_top,
	}
end

const function get_cell(ix: number, iz: number): thermal_cell
	const key = cell_key(ix, iz)
	local c = cells[key]
	if c == nil then
		if cached >= max_cached_cells then
			table.clear(cells)
			cached = 0
		end
		c = build_cell(ix, iz)
		cells[key] = c
		cached += 1
	end
	return c
end

-- columns ---------------------------------------------------------------------

-- horizontal radius profile of a lobe at normalized height hn:
-- tucked-in base, bulging body, rounded crown, optional anvil
const function profile(c: thermal_cell, hn: number): number
	const body = 1 - c.cap
	const k = (hn - body) / c.cap
	const bulge = base_tuck + (1 - base_tuck) * sin(min(hn / body, 1) * half_pi)
	local p = (if k > 0 then sqrt(max(1 - k * k, 0)) else bulge) * (1 - c.taper * hn)
	if c.anvil > 0 then
		const a = (hn - anvil_center) / anvil_half_width
		if abs(a) < 1 then
			p = max(p, c.anvil * (1 - a * a))
		end
	end
	return p
end

--[[
	evaluates every lobe of the clouds around (x, z) at height h above the layer
	base and combines them with a soft union (1 - product of misses), so
	overlapping clouds merge instead of clipping.
	returns (occupancy in [0, 1], and for the strongest lobe: normalized height,
	opacity and roughness).
]]
const function columns(x: number, z: number, h: number): (number, number, number, number)
	const wx, wz = x - wind_x, z - wind_z
	const cx, cz = floor(wx * inv_cell_size), floor(wz * inv_cell_size)
	const lump = perlin(wx * lump_scale, h * lump_scale, wz * lump_scale) * lump_amount

	local miss = 1
	local best, best_hn, best_opacity, best_roughness = 0, 0, 1, 1
	for dz = -1, 1 do
		for dx = -1, 1 do
			const c = get_cell(cx + dx, cz + dz)
			if c.active then
				const hr = h - c.base_offset
				if hr > 0 then
					const fade_in = clamp(hr * base_fade, 0, 1)
					const ox0 = wx - c.x - c.lean_x * hr
					const oz0 = wz - c.z - c.lean_z * hr
					for i = 1, c.lobe_count do
						const top = c.top * c.lobe_top[i]
						if hr < top then
							const hn = hr / top
							const ox, oz = ox0 - c.lobe_x[i], oz0 - c.lobe_z[i]
							const along = (ox * c.ax + oz * c.az) / c.aspect
							const across = oz * c.ax - ox * c.az
							const dist = sqrt(along * along + across * across) / (c.radius * c.lobe_r[i])

							const occupancy = clamp((profile(c, hn) * (1 + lump) - dist) * c.edge, 0, 1) * fade_in
							if occupancy > 0 then
								miss *= 1 - occupancy
								if occupancy > best then
									best, best_hn, best_opacity, best_roughness = occupancy, hn, c.opacity, c.roughness
								end
							end
						end
					end
				end
			end
		end
	end
	return 1 - miss, best_hn, best_opacity, best_roughness
end

-- sampling --------------------------------------------------------------------

-- true when (x, z) lies under any cloud's footprint (worth sampling)
function density.footprint(x: number, z: number): boolean
	const wx, wz = x - wind_x, z - wind_z
	const cx, cz = floor(wx * inv_cell_size), floor(wz * inv_cell_size)
	for dz = -1, 1 do
		for dx = -1, 1 do
			const c = get_cell(cx + dx, cz + dz)
			if c.active then
				const ox, oz = wx - c.x, wz - c.z
				if ox * ox + oz * oz < c.reach * c.reach then
					return true
				end
			end
		end
	end
	return false
end

-- low-frequency shape only (cheap; used for light marching).
-- returns (shape density, and for the strongest lobe: normalized height, opacity, roughness)
function density.sample_shape(p: Vector3): (number, number, number, number)
	const h = p.Y - base
	if h < 0 or h > layer_height then
		return 0, 0, 1, 1
	end
	return columns(p.X, p.Z, h)
end
const sample_shape = density.sample_shape

-- full extinction coefficient with cauliflower erosion. `distance` drives detail lod.
function density.sample_density(p: Vector3, distance: number): number
	const sampled, hn, opacity, roughness = sample_shape(p)
	if sampled <= 0.001 then
		return 0
	end

	-- rough kinds (altocumulus, fractus, cirrus) split into separate puffs at a
	-- scale that stays visible at distance, where fine erosion has faded out
	local shape = sampled
	if roughness > 1 then
		const b = billow3(p.X * breakup_scale, p.Y * breakup_scale * 2, p.Z * breakup_scale)
		shape *= clamp((b * 0.5 + 0.5) * 2.4 - (roughness - 1) * 0.9, 0, 1)
		if shape <= 0.001 then
			return 0
		end
	end

	const detail = max(1 - distance / detail_fade_distance, 0.25)

	-- domain warp so puffs don't line up on the noise lattice
	const q = (p - detail_offset) * detail_scale
	const wx = perlin(q.X * warp_scale, q.Y * warp_scale, q.Z * warp_scale) * warp_amount
	const wy = perlin(q.Y * warp_scale + 7.1, q.Z * warp_scale, q.X * warp_scale) * warp_amount
	const x, y, z = q.X + wx, q.Y + wy, q.Z - wx

	-- octaves drop out with distance (cheap anti-aliasing)
	local billow = billow3(x, y, z) * 0.55
	billow += if detail > 0.45 then billow3(x * 2.3, y * 2.3, z * 2.3) * 0.3 else 0.15
	billow += if detail > 0.7 then billow3(x * 3.6, y * 3.6, z * 3.6) * 0.15 else 0.075

	-- carve only the soft outer shell into puffs; dense cores stay solid
	const shell = 1 - shape * 0.85
	const erode = min((1 - billow) * 0.8 * detail_strength * roughness * detail * shell * (1 - hn * 0.3), max_erode)
	const d = (shape - erode) / (1 - erode + 1e-3)
	if d <= 0 then
		return 0
	end
	return d * density_scale * opacity
end

return table.freeze(density)
