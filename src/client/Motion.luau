-- Springs any instance property toward a goal: Motion.target(frame, 0.6, 4, { Size = ... }).
-- Calling it again just moves the goal, so motion always stays smooth (no tween restarts).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Spring = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Spring"))

type State = {
	X: { number },
	V: { number },
	G: { number },
	Kind: Spring.Kind,
	Damping: number,
	Freq: number,
}

local Motion = {}

local states: { [Instance]: { [string]: State } } = setmetatable({}, { __mode = "k" }) :: any

function Motion.target(instance: Instance, damping: number, freq: number, props: { [string]: any })
	local byProp = states[instance]
	if not byProp then
		byProp = {}
		states[instance] = byProp
	end
	for prop, goal in props do
		local g, kind = Spring.pack(goal)
		local state = byProp[prop]
		if not state or state.Kind ~= kind then
			local x = Spring.pack((instance :: any)[prop])
			state = { X = x, V = table.create(#x, 0), G = g, Kind = kind, Damping = damping, Freq = freq }
			byProp[prop] = state
		end
		state.G = g
		state.Damping = damping
		state.Freq = freq
	end
end

-- Jumps straight to a value and cancels any spring on it.
function Motion.set(instance: Instance, props: { [string]: any })
	local byProp = states[instance]
	for prop, value in props do
		if byProp then
			byProp[prop] = nil
		end
		(instance :: any)[prop] = value
	end
end

function Motion.stop(instance: Instance)
	states[instance] = nil
end

RunService.RenderStepped:Connect(function(dt)
	for instance, byProp in states do
		local busy = false
		for prop, state in byProp do
			local settled = true
			for i = 1, #state.X do
				local x, v = Spring.step(state.X[i], state.V[i], state.G[i], state.Damping, state.Freq, dt)
				state.X[i], state.V[i] = x, v
				if math.abs(x - state.G[i]) > 1e-3 or math.abs(v) > 1e-3 then
					settled = false
				end
			end
			if settled then
				(instance :: any)[prop] = Spring.unpack(state.G, state.Kind)
				byProp[prop] = nil
			else
				busy = true;
				(instance :: any)[prop] = Spring.unpack(state.X, state.Kind)
			end
		end
		if not busy then
			states[instance] = nil
		end
	end
end)

return Motion
