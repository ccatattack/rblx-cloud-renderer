--!strict
--!native
--[[
	noise
	noise primitives used by the density field and the marcher.
]]

const perlin = math.noise
const abs = math.abs

local noise = {}

-- billow noise in [-1, 1]: rounded puffs instead of perlin's soft blobs
function noise.billow3(x: number, y: number, z: number): number
	return 1 - abs(perlin(x, y, z)) * 2
end

-- interleaved gradient noise (jimenez 2014); `pass` decorrelates successive refreshes
function noise.ign(x: number, y: number, pass: number): number
	const offset = 5.588238 * (pass % 64)
	return (52.9829189 * ((0.06711056 * (x + offset) + 0.00583715 * (y + offset)) % 1)) % 1
end

return table.freeze(noise)
