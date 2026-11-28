--!strict
--[[
	scheduler
	spawns worker actors, deals cache tiles to them round-robin, and fans
	frames out. a new frame is only dispatched once every worker has reported.
]]

local types = require(script.Parent.Parent.core.types)

const setup_delay = 0.5 -- let worker scripts bind their messages first

export type tile_callback = (packet: buffer, tiles: number) -> ()

export type scheduler = {
	actors: { Actor },
	pending: number,
}

local scheduler = {}

function scheduler.new(template: LocalScript, holder: Instance, worker_count: number, on_tiles: tile_callback): scheduler
	const self: scheduler = { actors = {}, pending = 0 }

	for index = 1, worker_count do
		const actor = Instance.new("Actor")
		actor.Name = `cloud_worker_{index}`

		const result = Instance.new("BindableEvent")
		result.Name = "result"
		result.Parent = actor

		const worker = template:Clone()
		worker.Parent = actor
		actor.Parent = holder
		worker.Enabled = true

		result.Event:Connect(function(packet: buffer, tiles: number)
			on_tiles(packet, tiles)
			self.pending -= 1
		end)

		const assignment: types.assignment = { index = index, count = worker_count }
		task.delay(setup_delay, function()
			actor:SendMessage("setup", assignment)
		end)

		table.insert(self.actors, actor)
	end

	return self
end

function scheduler.busy(self: scheduler): boolean
	return self.pending > 0
end

function scheduler.dispatch(self: scheduler, frame: types.frame_data)
	self.pending = #self.actors
	for _, actor in self.actors do
		actor:SendMessage("render", frame)
	end
end

return table.freeze(scheduler)
