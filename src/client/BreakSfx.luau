-- Destruction sounds. The server sends "Break" on the Fx remote whenever something breaks: a wall
-- dented or smashed through (VoxelBreak, via GroundFx) or a chair blown apart (Station). Each one is
-- layered from Sfx sounds to suit the material, as a 3D sound at the spot, louder the harder it was.
--   dent    = the material's crack/snap
--   through = a heavy crash, the crack, rubble tumbling after it and a whoosh as the body flies past
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sfx = require(script.Parent.Sfx)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local BreakSfx = {}

-- A punch-through breaks several blocks at once, and a slam can land right after its approach broke
-- the same wall: one set of sounds per spot.
local recent: { { At: Vector3, Time: number } } = {}
local function fresh(at: Vector3): boolean
	local now = os.clock()
	for i = #recent, 1, -1 do
		local r = recent[i]
		if now - r.Time > 0.12 then
			table.remove(recent, i)
		elseif (r.At - at).Magnitude < 6 then
			return false
		end
	end
	table.insert(recent, { At = at, Time = now })
	return true
end

-- Master level for every destruction sound (they stack up to four at once on a smash-through).
local VOLUME = 0.45

local function hear(name: string, at: Vector3, loud: number)
	Sfx.at(name, at, loud * VOLUME)
end

local function later(seconds: number, name: string, at: Vector3, loud: number)
	task.delay(seconds, hear, name, at, loud)
end

local function play(at: Vector3, kind: string, strength: number, through: boolean)
	local loud = 0.65 + 0.35 * strength
	if kind == "Glass" then
		hear("GlassBreak", at, if through then 1 else 0.7 * loud)
	elseif kind == "Wood" then
		hear("WoodBreak", at, loud)
		if through then
			hear("WoodCrash", at, loud)
			later(0.1, "DebrisRain", at, 0.8 * loud)
		end
	elseif kind == "Foliage" then
		hear("Foliage", at, loud)
		if through then
			hear("WoodBreak", at, 0.45) -- twigs snapping inside the hedge
		end
	elseif kind == "Chair" then
		hear("WoodCrash", at, loud)
		hear("WoodBreak", at, 0.7 * loud)
	else -- Stone, Default (plaster, brick, concrete...)
		if through then
			hear("WallCrash", at, loud)
			later(0.08, "Rubble", at, loud)
			later(0.18, "DebrisRain", at, loud)
		else
			hear("StoneBreak", at, loud)
			later(0.06, "Rubble", at, 0.6 * loud)
		end
	end
	if through then
		hear("Whoosh", at, loud)
	end
end

function BreakSfx.start()
	Fx.OnClientEvent:Connect(function(kind: string, _character, at, material, strength, through)
		if kind ~= "Break" or typeof(at) ~= "Vector3" or type(material) ~= "string" then
			return
		end
		if fresh(at) then
			play(at, material, if type(strength) == "number" then math.clamp(strength, 0, 1) else 0.5, through == true)
		end
	end)
end

return BreakSfx
