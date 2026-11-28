--!strict
--!native
--[[
	lighting
	participating-media lighting: phase functions, sun optical depth, multiple scattering.
]]

local types = require(script.Parent.Parent.core.types)
local config = require(script.Parent.Parent.core.config)
local density = require(script.Parent.density)

const exp = math.exp
const sample_shape = density.sample_shape

const four_pi = 4 * math.pi
const inv_four_pi = 1 / four_pi
const light_steps = config.light_steps
const light_step_size = config.light_step_size
const light_step_growth = 1.7

-- live (see apply)
local shape_extinction = 0.2 * config.absorption

local lighting = {}

function lighting.apply(s: types.cloud_settings)
	shape_extinction = s.density * config.absorption
end

function lighting.henyey_greenstein(cos_theta: number, g: number): number
	const g2 = g * g
	return inv_four_pi * (1 - g2) / ((1 + g2 - 2 * g * cos_theta) ^ 1.5)
end
const henyey_greenstein = lighting.henyey_greenstein

-- dual-lobe phase (forward silver lining + soft back scatter), normalized so isotropic = 1.
-- `g_scale` shrinks anisotropy for higher scattering octaves.
function lighting.phase(cos_theta: number, g_scale: number): number
	const forward = henyey_greenstein(cos_theta, 0.75 * g_scale)
	const back = henyey_greenstein(cos_theta, -0.25 * g_scale)
	return (forward * 0.75 + back * 0.25) * four_pi
end

-- optical depth toward the sun with geometrically growing steps
function lighting.optical_depth(p: Vector3, sun: Vector3): number
	local depth, step, x = 0, light_step_size, p
	for _ = 1, light_steps do
		x += sun * step
		const shape, _, opacity = sample_shape(x)
		depth += shape * opacity * step -- thin clouds (cirrus) cast thin shadows
		step *= light_step_growth
	end
	return depth * shape_extinction
end

-- 3-octave multiple scattering (wrenninge 2013) with powder darkening
function lighting.scatter(depth: number, phase0: number, phase1: number, phase2: number): number
	const powder = 1 - exp(-depth * 2) * 0.6
	const single = exp(-depth) * phase0
	const double = 0.5 * exp(-depth * 0.5) * phase1
	const triple = 0.25 * exp(-depth * 0.25) * phase2
	return (single + double + triple) * powder
end

return table.freeze(lighting)
