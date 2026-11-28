--!strict
--!native
--[[
	marcher
	per-pixel volumetric ray march through the cloud layer.
]]

local types = require(script.Parent.Parent.core.types)
local config = require(script.Parent.Parent.core.config)
local density = require(script.Parent.density)
local lighting = require(script.Parent.lighting)

const exp, min, clamp = math.exp, math.min, math.clamp
const sample_density = density.sample_density
const footprint = density.footprint
const optical_depth = lighting.optical_depth
const scatter = lighting.scatter
const phase = lighting.phase

const max_distance, max_march = config.max_distance, config.max_march
const max_steps = config.primary_steps
const absorption = config.absorption
const haze_color, inv_haze_distance = config.haze_color, 1 / config.haze_distance
const exposure = config.exposure

const epsilon = 1e-4
const min_step, max_step = 16, 80 -- studs
const step_ratio = 0.012 -- step grows with distance from the camera
const empty_skip = 3 -- extra steps taken through empty air columns
const min_transmittance = 0.015
const min_alpha = 0.003
-- colour stored with zero alpha; matches cloud edges so bilinear filtering has no dark fringe
const miss_r, miss_g, miss_b = haze_color.X, haze_color.Y, haze_color.Z

-- live (see apply)
local layer_base, layer_top, inv_depth = 900, 5630, 1 / 4730
local sun_color = config.sun_color
local ambient_top, ambient_bottom = config.ambient_top, config.ambient_bottom

local marcher = {}

-- pulls live settings into every module on the march path
function marcher.apply(s: types.cloud_settings)
	density.apply(s)
	lighting.apply(s)
	layer_base, layer_top = density.layer()
	inv_depth = 1 / (layer_top - layer_base)
	sun_color = config.sun_color * s.sun
	ambient_top, ambient_bottom = config.ambient_top * s.ambient, config.ambient_bottom * s.ambient
end

marcher.set_wind = density.set_wind

-- ray vs cloud-layer slab; returns (-1, -1) on miss
const function intersect_layer(origin: Vector3, dir: Vector3): (number, number)
	const oy, dy = origin.Y, dir.Y
	local t0: number, t1: number

	if oy < layer_base then
		if dy <= epsilon then
			return -1, -1
		end
		t0, t1 = (layer_base - oy) / dy, (layer_top - oy) / dy
	elseif oy > layer_top then
		if dy >= -epsilon then
			return -1, -1
		end
		t0, t1 = (layer_top - oy) / dy, (layer_base - oy) / dy
	else
		t0 = 0
		t1 = if dy > epsilon then (layer_top - oy) / dy elseif dy < -epsilon then (layer_base - oy) / dy else max_march
	end

	if t0 > max_distance then
		return -1, -1
	end
	return t0, min(t1, t0 + max_march)
end

const function tonemap(c: Vector3): Vector3
	return Vector3.new(1 - exp(-c.X * exposure), 1 - exp(-c.Y * exposure), 1 - exp(-c.Z * exposure))
end

-- returns (r, g, b, alpha, first hit distance). colour is straight (not premultiplied).
function marcher.march_pixel(
	origin: Vector3,
	dir: Vector3,
	sun: Vector3,
	jitter: number
): (number, number, number, number, number)
	const t0, t1 = intersect_layer(origin, dir)
	if t0 < 0 then
		return miss_r, miss_g, miss_b, 0, -1
	end

	const cos_theta = dir:Dot(sun)
	const phase0, phase1, phase2 = phase(cos_theta, 1), phase(cos_theta, 0.5), phase(cos_theta, 0.25)

	local transmittance = 1
	local radiance = Vector3.zero
	local hit = -1
	local distance = t0 + clamp(t0 * step_ratio, min_step, max_step) * jitter

	for _ = 1, max_steps do
		if distance > t1 then
			break
		end
		const dt = clamp(distance * step_ratio, min_step, max_step)
		const p = origin + dir * distance
		const sigma = sample_density(p, distance)

		if sigma > 0 then
			if hit < 0 then
				hit = distance
			end
			const sun_light = sun_color * scatter(optical_depth(p, sun), phase0, phase1, phase2)
			const ambient = ambient_bottom:Lerp(ambient_top, (p.Y - layer_base) * inv_depth)
			const step_transmittance = exp(-sigma * dt * absorption)

			-- energy-conserving integration of the step
			radiance += (sun_light + ambient) * (transmittance * (1 - step_transmittance))
			transmittance *= step_transmittance
			if transmittance < min_transmittance then
				break
			end
		elseif not footprint(p.X, p.Z) then
			distance += dt * empty_skip
		end

		distance += dt
	end

	const alpha = 1 - transmittance
	if alpha <= min_alpha then
		return miss_r, miss_g, miss_b, 0, -1
	end

	-- unpremultiply, tonemap, aerial perspective (tints colour only; clouds stay opaque)
	const fog = 1 - exp(-hit * inv_haze_distance)
	const color = tonemap(radiance / alpha):Lerp(haze_color, fog)
	return color.X, color.Y, color.Z, alpha, hit
end

return table.freeze(marcher)
