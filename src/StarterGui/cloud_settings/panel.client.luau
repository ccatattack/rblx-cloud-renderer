--!strict
--[[
	panel
	live sliders for every setting in core/settings. toggle with K or the
	"clouds" button. edits apply immediately; settings that change the sky
	redraw it, on-screen first.
]]

const user_input = game:GetService("UserInputService")
const replicated_storage = game:GetService("ReplicatedStorage")

local types = require(replicated_storage.cloud_renderer.core.types)
local settings = require(replicated_storage.cloud_renderer.core.settings)

const toggle_key = Enum.KeyCode.K

-- style -------------------------------------------------------------------------
const panel_width = 300
const row_height = 44
const padding = 14
const font = Enum.Font.GothamMedium
const font_bold = Enum.Font.GothamBold
const color_background = Color3.fromRGB(17, 19, 25)
const color_surface = Color3.fromRGB(32, 36, 46)
const color_text = Color3.fromRGB(232, 236, 245)
const color_muted = Color3.fromRGB(140, 148, 166)
const color_accent = Color3.fromRGB(122, 162, 255)

type slider = {
	spec: types.setting_spec,
	track: Frame,
	fill: Frame,
	knob: Frame,
	value_label: TextLabel,
}

const gui = script.Parent :: ScreenGui
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

-- helpers -----------------------------------------------------------------------
const function round_corners(target: GuiObject, radius: number)
	const corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
end

const function make_text(parent: Instance, value: string, size: number, color: Color3, face: Enum.Font): TextLabel
	const label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = face
	label.TextSize = size
	label.TextColor3 = color
	label.Text = value
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = parent
	return label
end

const function make_button(parent: Instance, label: string, width: number): TextButton
	const button = Instance.new("TextButton")
	button.AutoButtonColor = true
	button.BackgroundColor3 = color_surface
	button.Font = font
	button.TextSize = 13
	button.TextColor3 = color_text
	button.Text = label
	button.Size = UDim2.new(0, width, 0, 28)
	round_corners(button, 8)
	button.Parent = parent
	return button
end

const function format_value(spec: types.setting_spec, value: number): string
	return if spec.step >= 1 then string.format("%d", value) else string.format("%.2f", value)
end

-- layout ------------------------------------------------------------------------
const window = Instance.new("Frame")
window.Name = "window"
window.BackgroundColor3 = color_background
window.BackgroundTransparency = 0.08
window.Position = UDim2.new(0, 16, 0, 64)
window.Size = UDim2.new(0, panel_width, 1, -80)
round_corners(window, 14)
window.Parent = gui

const stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(255, 255, 255)
stroke.Transparency = 0.9
stroke.Parent = window

const title = make_text(window, "clouds", 18, color_text, font_bold)
title.Position = UDim2.new(0, padding, 0, 12)
title.Size = UDim2.new(1, -padding * 2, 0, 22)

const hint = make_text(window, "K to hide", 12, color_muted, font)
hint.Position = UDim2.new(0, padding, 0, 12)
hint.Size = UDim2.new(1, -padding * 2, 0, 22)
hint.TextXAlignment = Enum.TextXAlignment.Right

const actions = Instance.new("Frame")
actions.BackgroundTransparency = 1
actions.Position = UDim2.new(0, padding, 0, 42)
actions.Size = UDim2.new(1, -padding * 2, 0, 28)
actions.Parent = window

const actions_layout = Instance.new("UIListLayout")
actions_layout.FillDirection = Enum.FillDirection.Horizontal
actions_layout.Padding = UDim.new(0, 8)
actions_layout.Parent = actions

const reset_button = make_button(actions, "reset", 80)
const seed_button = make_button(actions, "new sky", 90)

const list = Instance.new("ScrollingFrame")
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.Position = UDim2.new(0, 0, 0, 80)
list.Size = UDim2.new(1, 0, 1, -88)
list.CanvasSize = UDim2.new()
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.ScrollBarThickness = 4
list.ScrollBarImageColor3 = color_muted
list.Parent = window

const list_padding = Instance.new("UIPadding")
list_padding.PaddingLeft = UDim.new(0, padding)
list_padding.PaddingRight = UDim.new(0, padding + 6)
list_padding.PaddingBottom = UDim.new(0, padding)
list_padding.Parent = list

const list_layout = Instance.new("UIListLayout")
list_layout.SortOrder = Enum.SortOrder.LayoutOrder
list_layout.Padding = UDim.new(0, 4)
list_layout.Parent = list

const open_button = make_button(gui, "clouds", 80)
open_button.Position = UDim2.new(0, 16, 0, 64)
open_button.Visible = false

-- sliders -----------------------------------------------------------------------
const sliders: { [string]: slider } = {}
local dragging: slider? = nil

const function show(s: slider, value: number)
	const alpha = (value - s.spec.min) / (s.spec.max - s.spec.min)
	s.fill.Size = UDim2.fromScale(alpha, 1)
	s.knob.Position = UDim2.fromScale(alpha, 0.5)
	s.value_label.Text = format_value(s.spec, value)
end

const function set_from_x(s: slider, x: number)
	const track, spec = s.track, s.spec
	const alpha = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
	show(s, settings.set(spec.key, spec.min + alpha * (spec.max - spec.min)))
end

const function is_press(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

const function is_drag(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

const function make_slider(spec: types.setting_spec, order: number): slider
	const row = Instance.new("Frame")
	row.Name = spec.key
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, row_height)
	row.LayoutOrder = order
	row.Parent = list

	const name = make_text(row, spec.label, 13, color_text, font)
	name.Size = UDim2.new(0.7, 0, 0, 18)

	const value_label = make_text(row, "", 13, color_muted, font)
	value_label.Position = UDim2.fromScale(0.7, 0)
	value_label.Size = UDim2.new(0.3, 0, 0, 18)
	value_label.TextXAlignment = Enum.TextXAlignment.Right

	const track = Instance.new("Frame")
	track.BackgroundColor3 = color_surface
	track.Position = UDim2.new(0, 0, 0, 26)
	track.Size = UDim2.new(1, 0, 0, 6)
	round_corners(track, 3)
	track.Parent = row

	const fill = Instance.new("Frame")
	fill.BackgroundColor3 = color_accent
	fill.Size = UDim2.fromScale(0, 1)
	round_corners(fill, 3)
	fill.Parent = track

	const knob = Instance.new("Frame")
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.BackgroundColor3 = color_text
	knob.Size = UDim2.fromOffset(14, 14)
	round_corners(knob, 7)
	knob.Parent = track

	const s: slider = { spec = spec, track = track, fill = fill, knob = knob, value_label = value_label }

	-- a taller invisible hit area makes the thin track easy to grab
	const hit = Instance.new("TextButton")
	hit.BackgroundTransparency = 1
	hit.Text = ""
	hit.Position = UDim2.new(0, 0, 0, 18)
	hit.Size = UDim2.new(1, 0, 0, 22)
	hit.Parent = row

	hit.InputBegan:Connect(function(input: InputObject)
		if is_press(input) then
			dragging = s
			set_from_x(s, input.Position.X)
		end
	end)

	return s
end

local order = 0
local current_group = ""

for _, spec in settings.specs do
	if spec.group ~= current_group then
		current_group = spec.group
		order += 1
		const header = make_text(list, string.upper(spec.group), 11, color_accent, font_bold)
		header.LayoutOrder = order
		header.Size = UDim2.new(1, 0, 0, 28)
		header.TextYAlignment = Enum.TextYAlignment.Bottom
	end

	order += 1
	const s = make_slider(spec, order)
	sliders[spec.key] = s
	show(s, settings.get(spec.key))
end

-- input -------------------------------------------------------------------------
user_input.InputChanged:Connect(function(input: InputObject)
	const s = dragging
	if s and is_drag(input) then
		set_from_x(s, input.Position.X)
	end
end)

user_input.InputEnded:Connect(function(input: InputObject)
	if is_press(input) then
		dragging = nil
	end
end)

-- keep sliders in sync with changes made elsewhere (reset, other scripts)
settings.changed:Connect(function(key: string, value: number)
	const s = sliders[key]
	if s then
		show(s, value)
	end
end)

-- actions -----------------------------------------------------------------------
const function set_open(open: boolean)
	window.Visible = open
	open_button.Visible = not open
end

reset_button.Activated:Connect(function()
	settings.reset()
end)

seed_button.Activated:Connect(function()
	settings.set("seed", math.random(0, 999))
end)

open_button.Activated:Connect(function()
	set_open(true)
end)

user_input.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if not processed and input.KeyCode == toggle_key then
		set_open(not window.Visible)
	end
end)
