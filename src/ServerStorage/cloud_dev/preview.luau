--!strict
--[[
	preview
	edit-mode still renderer for judging clouds against the real sky without
	pressing play. renders one frame from a given eye/target with the live
	marcher, averaging a few jittered passes (what the in-game cache converges
	to), and shows it as a full-screen overlay in StarterGui.

	usage (command bar):
	  require(game.ServerStorage.cloud_dev.preview).render({
	      eye = Vector3.new(0, 40, 0),
	      target = Vector3.new(1000, 420, 250),
	      overrides = { anvils = 1 },
	  })
	  require(game.ServerStorage.cloud_dev.preview).clear()

	studio caches required modules, so the renderer is cloned before each
	render; edits to the cloud modules show up without restarting studio.
]]

const replicated_storage = game:GetService("ReplicatedStorage")
const lighting_service = game:GetService("Lighting")
const asset_service = game:GetService("AssetService")
const starter_gui = game:GetService("StarterGui")

const root = replicated_storage.cloud_renderer
local types = require(root.core.types)
local marcher_types = require(root.volume.marcher)
local settings_types = require(root.core.settings)
local noise = require(root.volume.noise)
local tile_codec = require(root.sky.tile_codec)

type marcher_module = typeof(marcher_types)
type settings_module = typeof(settings_types)

const overlay_name = "cloud_preview"
const default_width, default_height = 640, 360
const default_passes = 4
const rows_per_yield = 2

export type preview_options = {
	eye: Vector3,
	target: Vector3,
	width: number?,
	height: number?,
	passes: number?,
	overrides: types.cloud_settings?,
}

local preview = {}

-- fresh, uncached copies of the modules the render needs
const function load_fresh(): (marcher_module, settings_module, Instance)
	const copy = root:Clone()
	copy.Name = "cloud_renderer_preview"
	copy.Parent = replicated_storage

	const volume = copy:FindFirstChild("volume")
	const core = copy:FindFirstChild("core")
	const marcher_script = volume and volume:FindFirstChild("marcher")
	const settings_script = core and core:FindFirstChild("settings")
	assert(marcher_script and marcher_script:IsA("ModuleScript"), "missing volume.marcher")
	assert(settings_script and settings_script:IsA("ModuleScript"), "missing core.settings")

	return (require)(marcher_script) :: marcher_module, (require)(settings_script) :: settings_module, copy
end

function preview.clear()
	const existing = starter_gui:FindFirstChild(overlay_name)
	if existing then
		existing:Destroy()
	end
end

-- renders a still and returns the time it took in seconds
function preview.render(options: preview_options): number
	const width = options.width or default_width
	const height = options.height or default_height
	const passes = options.passes or default_passes

	const marcher, settings, copy = load_fresh()
	const live = settings.snapshot()
	for key, value in options.overrides or {} do
		live[key] = value
	end
	marcher.apply(live)

	const camera = assert(workspace.CurrentCamera, "no edit camera")
	camera.CFrame = CFrame.lookAt(options.eye, options.target)
	task.wait()

	const cf, viewport = camera.CFrame, camera.ViewportSize
	const origin, right, up, look = cf.Position, cf.RightVector, cf.UpVector, cf.LookVector
	const ty = math.tan(math.rad(camera.FieldOfView) / 2)
	const tx = ty * viewport.X / viewport.Y
	const sun = lighting_service:GetSunDirection()

	const pixels = buffer.create(width * height * tile_codec.texel_bytes)
	const started = os.clock()

	for y = 0, height - 1 do
		const v = (1 - (y + 0.5) / height * 2) * ty
		for x = 0, width - 1 do
			const dir = (look + right * (((x + 0.5) / width * 2 - 1) * tx) + up * v).Unit

			-- average passes in premultiplied space, like temporal accumulation does
			local r, g, b, a = 0, 0, 0, 0
			for pass = 0, passes - 1 do
				const sr, sg, sb, sa = marcher.march_pixel(origin, dir, sun, noise.ign(x, y, pass))
				r += sr * sa
				g += sg * sa
				b += sb * sa
				a += sa
			end

			const texel = if a > 0 then tile_codec.pack_rgba(r / a, g / a, b / a, a / passes) else 0
			buffer.writeu32(pixels, (y * width + x) * tile_codec.texel_bytes, texel)
		end
		if y % rows_per_yield == 0 then
			task.wait()
		end
	end

	copy:Destroy()

	const image = asset_service:CreateEditableImage({ Size = Vector2.new(width, height) })
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(width, height), pixels)

	preview.clear()
	const overlay = Instance.new("ScreenGui")
	overlay.Name = overlay_name
	overlay.IgnoreGuiInset = true
	overlay.Archivable = false -- never saved with the place

	const label = Instance.new("ImageLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.ImageContent = Content.fromObject(image)
	label.Parent = overlay

	overlay.Parent = starter_gui
	return os.clock() - started
end

return table.freeze(preview)
