--!strict
--!native
--[[
	cubemap
	cube-map addressing for the sky cache.

	the cache stores six square faces (rgba8, row-major, face after face).
	clouds are far from the camera, so a direction-indexed cache stays valid as
	the camera turns; only the direction matters, not the screen.
]]

const abs = math.abs

-- forward, right, up per face: +x, -x, +y, -y, +z, -z
const forwards: { Vector3 } = { Vector3.xAxis, -Vector3.xAxis, Vector3.yAxis, -Vector3.yAxis, Vector3.zAxis, -Vector3.zAxis }
const rights: { Vector3 } = { -Vector3.zAxis, Vector3.zAxis, Vector3.xAxis, Vector3.xAxis, Vector3.xAxis, -Vector3.xAxis }
const ups: { Vector3 } = { Vector3.yAxis, Vector3.yAxis, -Vector3.zAxis, Vector3.zAxis, Vector3.yAxis, Vector3.yAxis }

local cubemap = {}

cubemap.face_count = 6

-- forward, right, up vectors of a face
function cubemap.basis(face: number): (Vector3, Vector3, Vector3)
	return forwards[face], rights[face], ups[face]
end

-- direction through face-local coordinates u, v in [-1, 1] (not normalized)
function cubemap.direction(face: number, u: number, v: number): Vector3
	return forwards[face] + rights[face] * u + ups[face] * v
end

-- face index and face-local u, v in [-1, 1] for any direction
function cubemap.locate(dir: Vector3): (number, number, number)
	const x, y, z = dir.X, dir.Y, dir.Z
	const ax, ay, az = abs(x), abs(y), abs(z)
	local face: number
	if ax >= ay and ax >= az then
		face = if x > 0 then 1 else 2
	elseif ay >= az then
		face = if y > 0 then 3 else 4
	else
		face = if z > 0 then 5 else 6
	end
	const inv = 1 / dir:Dot(forwards[face])
	return face, dir:Dot(rights[face]) * inv, dir:Dot(ups[face]) * inv
end

-- byte offset of texel (px, py) on `face` in a cache with `size`-texel faces
function cubemap.offset(face: number, px: number, py: number, size: number): number
	return (((face - 1) * size + py) * size + px) * 4
end

return table.freeze(cubemap)
