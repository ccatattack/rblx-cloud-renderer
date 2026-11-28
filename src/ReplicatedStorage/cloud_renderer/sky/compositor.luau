--!strict
--[[
	compositor
	owns the sky cache and the sky cube that displays it.

	the cache is a cube map covering the whole sky. each face is shown on the
	inside of a small cube that follows the camera; the gpu handles projection
	and filtering.

	finished tiles land in hidden per-face buffers and are never written into
	the image on screen. instead each face has two image layers: when the view
	is ready (every on-screen tile has reached the target detail), the changed
	faces upload into the back layer, which then fades in over the front one
	and the two swap roles. so there is never a visible tile edge, a half-loaded
	view, or a hard pop; only a short crossfade.

	  follow()  keep the cube centred on the camera
	  receive() store finished tiles
	  update()  present when ready and advance the crossfade
]]

local config = require(script.Parent.Parent.core.config)
local cubemap = require(script.Parent.cubemap)
local tile_codec = require(script.Parent.tile_codec)
local tile_grid = require(script.Parent.tile_grid)

const asset_service = game:GetService("AssetService")

const face_overlap = 0.02 -- studs; hides hairline gaps where faces meet
const face_thickness = 0.05
const layer_count = 2

-- one face of the sky cube with its two crossfade layers
type face_view = {
	part: BasePart,
	local_cframe: CFrame, -- relative to the camera position
	images: { EditableImage }, -- per layer
	labels: { ImageLabel }, -- per layer
	uploaded: { number }, -- per layer: hidden-buffer version it holds
}

export type compositor = {
	size: number,
	record_bytes: number,
	views: { face_view },
	buffers: { buffer }, -- hidden, image-layout face buffers holding the newest tiles
	versions: { number }, -- per face: bumped whenever its hidden buffer changes
	tile_keys: { number }, -- per tile id: tile_codec.key of what the hidden buffers hold
	front: number, -- layer currently on screen
	presented_key: number, -- tile_codec.key the front layer was presented at
	shown_keys: { number }, -- per tile id: what the front layer actually shows
	incoming_keys: { number }, -- per tile id: what the fading-in layer shows
	fade: number, -- crossfade progress in [0, 1]; 1 = idle
}

local compositor = {}

-- construction ------------------------------------------------------------------

const function make_face(face: number, size: number, distance: number, parent: Instance): face_view
	const forward, right, up = cubemap.basis(face)

	-- front face points back at the camera; x = right, y = up, back = forward
	const local_cframe = CFrame.fromMatrix(forward * distance, right, up, forward)
	const span = distance * 2 + face_overlap

	const part = Instance.new("Part")
	part.Name = `cloud_face_{face}`
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.new(span, span, face_thickness)
	part.CFrame = local_cframe

	const gui = Instance.new("SurfaceGui")
	gui.Name = "sky"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(size, size)
	gui.LightInfluence = 0
	gui.Brightness = 1
	gui.AlwaysOnTop = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = part

	const view: face_view = { part = part, local_cframe = local_cframe, images = {}, labels = {}, uploaded = {} }
	for layer = 1, layer_count do
		const image = asset_service:CreateEditableImage({ Size = Vector2.new(size, size) })
		const label = Instance.new("ImageLabel")
		label.Name = `layer_{layer}`
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.ResampleMode = Enum.ResamplerMode.Default
		label.ImageContent = Content.fromObject(image)
		label.ImageTransparency = if layer == 1 then 0 else 1
		label.ZIndex = layer
		label.Parent = gui

		view.images[layer] = image
		view.labels[layer] = label
		view.uploaded[layer] = 0
	end

	part.Parent = parent
	return view
end

function compositor.new(parent: Instance): compositor
	const size = config.face_size
	const self: compositor = {
		size = size,
		record_bytes = tile_codec.record_bytes(config.tile_size),
		views = {},
		buffers = {},
		versions = {},
		tile_keys = table.create(tile_grid.tile_count, 0),
		front = 1,
		presented_key = 0,
		shown_keys = table.create(tile_grid.tile_count, 0),
		incoming_keys = table.create(tile_grid.tile_count, 0),
		fade = 1,
	}

	for face = 1, cubemap.face_count do
		self.views[face] = make_face(face, size, config.cube_distance, parent)
		self.buffers[face] = buffer.create(size * size * tile_codec.texel_bytes)
		self.versions[face] = 0
	end

	return self
end

-- per frame ---------------------------------------------------------------------

-- six anchored, non-colliding parts: setting CFrame directly is as cheap as a bulk move
function compositor.follow(self: compositor, position: Vector3)
	for _, view in self.views do
		view.part.CFrame = view.local_cframe + position
	end
end

function compositor.receive(self: compositor, packet: buffer, tiles: number)
	const size, tile = self.size, config.tile_size
	for i = 0, tiles - 1 do
		const at = i * self.record_bytes
		const face, tile_x, tile_y, generation, level = tile_codec.read_header(packet, at)
		const id = tile_grid.id(face, tile_x, tile_y)
		const key = tile_codec.key(generation, level)

		-- a slower worker can deliver a tile that is already superseded
		if key > self.tile_keys[id] then
			tile_codec.store_tile(self.buffers[face], packet, at, tile_x, tile_y, size, tile)
			self.tile_keys[id] = key
			self.versions[face] += 1
		end
	end
end

--[[
	scans the tiles within `cos_limit` of `look`. returns the lowest key the
	hidden buffers hold there, and whether the front layer shows any of them
	behind `presented_key` (the camera turned toward older tiles).
]]
const function scan_view(self: compositor, look: Vector3, cos_limit: number): (number, boolean)
	local lowest = math.huge
	local stale = false
	const tile_keys, shown_keys, presented_key = self.tile_keys, self.shown_keys, self.presented_key
	for id, center in tile_grid.centers do
		if center:Dot(look) > cos_limit then
			const key = tile_keys[id]
			if key < lowest then
				lowest = key
			end
			if shown_keys[id] < presented_key and key > shown_keys[id] then
				stale = true
			end
		end
	end
	return lowest, stale
end

-- uploads every face whose hidden buffer changed since `layer` last saw it
const function fill_layer(self: compositor, layer: number): boolean
	const full = Vector2.new(self.size, self.size)
	local changed = false
	for face, view in self.views do
		const version = self.versions[face]
		if view.uploaded[layer] ~= version then
			view.images[layer]:WritePixelsBuffer(Vector2.zero, full, self.buffers[face])
			view.uploaded[layer] = version
			changed = true
		end
	end
	return changed
end

const function set_fade(self: compositor, t: number)
	const back = layer_count + 1 - self.front
	for _, view in self.views do
		view.labels[back].ImageTransparency = 1 - t
		view.labels[back].ZIndex = 2
		view.labels[self.front].ZIndex = 1
	end
end

--[[
	presents once the view is complete at a detail at least as good as what is
	on screen (a new generation's coarse pass, or the current one's full
	detail, or newly arrived off-screen tiles after the camera turned), then
	crossfades it in over `config.crossfade_time`.
]]
function compositor.update(self: compositor, dt: number, look: Vector3, cos_limit: number)
	if self.fade < 1 then
		self.fade = math.min(self.fade + dt / config.crossfade_time, 1)
		set_fade(self, self.fade)
		if self.fade >= 1 then
			-- the back layer is fully opaque now: it becomes the front
			const old_front = self.front
			self.front = layer_count + 1 - old_front
			self.shown_keys, self.incoming_keys = self.incoming_keys, self.shown_keys
			for _, view in self.views do
				view.labels[old_front].ImageTransparency = 1
			end
		end
		return
	end

	const ready_key, stale = scan_view(self, look, cos_limit)
	if ready_key == 0 then
		return -- part of the view has nothing rendered yet
	end
	if ready_key <= self.presented_key and not (stale and ready_key == self.presented_key) then
		return -- nothing better to show for this view
	end

	const back = layer_count + 1 - self.front
	if fill_layer(self, back) then
		table.move(self.tile_keys, 1, tile_grid.tile_count, 1, self.incoming_keys)
		self.presented_key = math.max(ready_key, self.presented_key)
		self.fade = 0
		set_fade(self, 0)
	end
end

function compositor.presented_generation(self: compositor): number
	return self.presented_key // 2
end

return table.freeze(compositor)
