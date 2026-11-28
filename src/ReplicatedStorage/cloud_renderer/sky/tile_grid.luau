--!strict
--!native
--[[
	tile_grid
	the sky cache's tile layout, shared by the workers and the compositor.

	tile ids are 1-based and run face by face, row by row:
	  id = ((face - 1) * tiles_per_side + tile_y) * tiles_per_side + tile_x + 1
]]

local config = require(script.Parent.Parent.core.config)
local cubemap = require(script.Parent.cubemap)

const cos, atan, sqrt = math.cos, math.atan, math.sqrt

const face_size = config.face_size
const tile_size = config.tile_size
const tiles_per_side = face_size // tile_size
const tile_count = cubemap.face_count * tiles_per_side * tiles_per_side
const tile_half_angle = (math.pi / 2) / tiles_per_side * 0.75

assert(face_size % tile_size == 0, "face_size must be a multiple of tile_size")

-- per-tile lookups (parallel arrays indexed by id)
const faces: { number } = {}
const xs: { number } = {}
const ys: { number } = {}
const centers: { Vector3 } = {}

for face = 1, cubemap.face_count do
	for tile_y = 0, tiles_per_side - 1 do
		for tile_x = 0, tiles_per_side - 1 do
			const u = ((tile_x + 0.5) * tile_size) / face_size * 2 - 1
			const v = 1 - ((tile_y + 0.5) * tile_size) / face_size * 2
			table.insert(faces, face)
			table.insert(xs, tile_x)
			table.insert(ys, tile_y)
			table.insert(centers, cubemap.direction(face, u, v).Unit)
		end
	end
end

local tile_grid = {}

tile_grid.face_size = face_size
tile_grid.tile_size = tile_size
tile_grid.tiles_per_side = tiles_per_side
tile_grid.tile_count = tile_count
tile_grid.faces = table.freeze(faces)
tile_grid.xs = table.freeze(xs)
tile_grid.ys = table.freeze(ys)
tile_grid.centers = table.freeze(centers)

function tile_grid.id(face: number, tile_x: number, tile_y: number): number
	return ((face - 1) * tiles_per_side + tile_y) * tiles_per_side + tile_x + 1
end

-- a tile is on screen when its centre's dot with the look vector exceeds this
function tile_grid.cos_limit(tan_half_fov: number, aspect: number, margin: number): number
	const tx, ty = tan_half_fov * aspect, tan_half_fov
	return cos(atan(sqrt(tx * tx + ty * ty)) + tile_half_angle + margin)
end

return table.freeze(tile_grid)
