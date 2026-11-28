--!strict
--!native
--[[
	tile_codec
	bit-packed texels and tile records, and moving tiles in and out of face buffers.

	texel:  u32 rgba8, little-endian (r in the low byte), so one writeu32 lays the
	        bytes out exactly as EditableImage expects.
	record: u32 location | u32 generation | tile * tile texels, row-major
	location: bits 0-2 face, bits 3-10 tile_x, bits 11-18 tile_y, bit 19 detail level

	detail level 0 is a quick coarse pass (one sample per 2x2 block), level 1
	is full detail. tile_codec.key orders them: newer generation first, then
	finer detail.

	face buffers are stored in image layout: mirrored horizontally to match how
	a SurfaceGui faces the camera, so a whole face uploads in one call.
]]

const readu32, writeu32 = buffer.readu32, buffer.writeu32
const band, bor, lshift, rshift = bit32.band, bit32.bor, bit32.lshift, bit32.rshift
const floor, clamp = math.floor, math.clamp

const header_bytes = 8
const texel_bytes = 4
const byte_mask = 0xff
const face_mask = 0x7
const tile_x_shift, tile_y_shift, level_shift = 3, 11, 19

local tile_codec = {}

tile_codec.texel_bytes = texel_bytes
tile_codec.max_tiles_per_side = byte_mask + 1
tile_codec.coarse, tile_codec.fine = 0, 1

-- monotonic ordering of (generation, level): a higher key is always newer or sharper
function tile_codec.key(generation: number, level: number): number
	return generation * 2 + level
end

function tile_codec.record_bytes(tile: number): number
	return header_bytes + tile * tile * texel_bytes
end

-- texels ----------------------------------------------------------------------

const function to_byte(v: number): number
	return floor(clamp(v, 0, 1) * 255)
end

-- packs straight-alpha colour in [0, 1] into one rgba8 texel
function tile_codec.pack_rgba(r: number, g: number, b: number, a: number): number
	return bor(to_byte(r), lshift(to_byte(g), 8), lshift(to_byte(b), 16), lshift(to_byte(a), 24))
end

-- per-channel lerp between two packed texels
function tile_codec.lerp_rgba(from: number, to: number, t: number): number
	local out = 0
	for shift = 0, 24, 8 do
		const a = band(rshift(from, shift), byte_mask)
		const b = band(rshift(to, shift), byte_mask)
		out = bor(out, lshift(floor(a + (b - a) * t + 0.5), shift))
	end
	return out
end

-- records ---------------------------------------------------------------------

function tile_codec.write_header(
	record: buffer,
	at: number,
	face: number,
	tile_x: number,
	tile_y: number,
	generation: number,
	level: number
)
	writeu32(record, at, bor(face, lshift(tile_x, tile_x_shift), lshift(tile_y, tile_y_shift), lshift(level, level_shift)))
	writeu32(record, at + 4, generation)
end

-- returns (face, tile_x, tile_y, generation, level)
function tile_codec.read_header(record: buffer, at: number): (number, number, number, number, number)
	const location = readu32(record, at)
	return band(location, face_mask),
		band(rshift(location, tile_x_shift), byte_mask),
		band(rshift(location, tile_y_shift), byte_mask),
		readu32(record, at + 4),
		band(rshift(location, level_shift), 1)
end

-- byte offset of the first texel of the record starting at `at`
function tile_codec.texels_at(at: number): number
	return at + header_bytes
end

-- face buffers ------------------------------------------------------------------

-- image-space x of the left edge of a tile (faces are mirrored horizontally)
function tile_codec.image_x(tile_x: number, size: number, tile: number): number
	return size - (tile_x + 1) * tile
end

-- writes the texels of the record at `at` into its face buffer, mirrored
function tile_codec.store_tile(face_buffer: buffer, packet: buffer, at: number, tile_x: number, tile_y: number, size: number, tile: number)
	const texels = at + header_bytes
	const base_x, base_y = tile_x * tile, tile_y * tile
	for row = 0, tile - 1 do
		const row_offset = (base_y + row) * size
		for col = 0, tile - 1 do
			const sample = readu32(packet, texels + (row * tile + col) * texel_bytes)
			writeu32(face_buffer, (row_offset + (size - 1 - (base_x + col))) * texel_bytes, sample)
		end
	end
end

-- copies one tile's image region out of a face buffer into `upload`
function tile_codec.copy_tile(face_buffer: buffer, tile_x: number, tile_y: number, size: number, tile: number, upload: buffer)
	const x0, y0 = tile_codec.image_x(tile_x, size, tile), tile_y * tile
	const row_bytes = tile * texel_bytes
	for row = 0, tile - 1 do
		buffer.copy(upload, row * row_bytes, face_buffer, ((y0 + row) * size + x0) * texel_bytes, row_bytes)
	end
end

return table.freeze(tile_codec)
