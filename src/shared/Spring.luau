-- Damped spring maths (frequency in Hz + damping ratio), solved exactly per frame so it stays
-- stable at any frame rate. Values are packed into number arrays so one spring can drive numbers,
-- Vector2/3, UDim/UDim2 and Color3 (blended in Oklab). Ideas from Fusion, Vide, ripple and spr
-- (see vault: Github Knowledge/UI & Motion).
local Oklab = require(script.Parent.Oklab)

local Spring = {}

-- damping < 1 overshoots and wobbles, 1 is the fastest with no overshoot, > 1 is sluggish.
function Spring.step(x: number, v: number, goal: number, damping: number, freq: number, dt: number): (number, number)
	local w = freq * 2 * math.pi
	local offset = x - goal
	if damping == 1 then
		local decay = math.exp(-w * dt)
		local c = v + w * offset
		return goal + (offset + c * dt) * decay, (v - c * w * dt) * decay
	elseif damping < 1 then
		local wd = w * math.sqrt(1 - damping * damping)
		local decay = math.exp(-damping * w * dt)
		local cos, sin = math.cos(wd * dt), math.sin(wd * dt)
		local b = (v + damping * w * offset) / wd
		return goal + decay * (offset * cos + b * sin), decay * (v * cos - (damping * w * b + offset * wd) * sin)
	else
		local root = math.sqrt(damping * damping - 1)
		local r1 = -w * (damping - root)
		local r2 = -w * (damping + root)
		local c2 = (v - r1 * offset) / (r2 - r1)
		local c1 = offset - c2
		local e1, e2 = math.exp(r1 * dt), math.exp(r2 * dt)
		return goal + c1 * e1 + c2 * e2, r1 * c1 * e1 + r2 * c2 * e2
	end
end

export type Kind = "number" | "Vector2" | "Vector3" | "UDim" | "UDim2" | "Color3"

function Spring.pack(value: any): ({ number }, Kind)
	local t = typeof(value)
	if t == "number" then
		return { value }, "number"
	elseif t == "Vector2" then
		return { value.X, value.Y }, "Vector2"
	elseif t == "Vector3" then
		return { value.X, value.Y, value.Z }, "Vector3"
	elseif t == "UDim" then
		return { value.Scale, value.Offset }, "UDim"
	elseif t == "UDim2" then
		return { value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset }, "UDim2"
	elseif t == "Color3" then
		local lab = Oklab.from(value)
		return { lab.X, lab.Y, lab.Z }, "Color3"
	end
	error(`Spring can't animate a {t}`)
end

function Spring.unpack(a: { number }, kind: Kind): any
	if kind == "number" then
		return a[1]
	elseif kind == "Vector2" then
		return Vector2.new(a[1], a[2])
	elseif kind == "Vector3" then
		return Vector3.new(a[1], a[2], a[3])
	elseif kind == "UDim" then
		return UDim.new(a[1], a[2])
	elseif kind == "UDim2" then
		return UDim2.new(a[1], a[2], a[3], a[4])
	else
		return Oklab.to(Vector3.new(a[1], a[2], a[3]))
	end
end

return Spring
