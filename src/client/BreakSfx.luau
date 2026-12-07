-- Destruction sounds. The server sends "Break" on the Fx remote whenever something breaks: a wall
-- dented or smashed through (VoxelBreak, via GroundFx) or a chair blown apart (Station). Each one is
-- layered from Sfx sounds to suit the material, as a 3D sound at the spot, louder the harder it was.
--   dent    = the material's crack/snap
--   through = a crash, the crack, a little rubble after it and a soft whoosh as the body flies past
-- Fits the setting: inside a room (a ceiling overhead) every layer gets a short room echo, and the
-- other materials smashed along with it (a window's glass and its wooden frame) add their own snap.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sfx = require(script.Parent.Sfx)
local Surroundings = require(script.Parent.Surroundings)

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

-- The short snap each material adds when it breaks alongside the main one.
local SNAP =
	{ Glass = "GlassBreak", Wood = "WoodBreak", Foliage = "Foliage", Stone = "StoneBreak", Default = "StoneBreak" }

local function play(
	at: Vector3,
	kind: string,
	strength: number,
	through: boolean,
	indoor: boolean,
	mix: { [string]: any }
)
	local function hear(name: string, loud: number)
		Sfx.at(name, at, loud * VOLUME, indoor)
	end
	local function later(seconds: number, name: string, loud: number)
		task.delay(seconds, hear, name, loud)
	end
	local loud = 0.65 + 0.35 * strength
	if kind == "Glass" then
		hear("GlassBreak", if through then 1 else 0.7 * loud)
	elseif kind == "Wood" then
		hear("WoodBreak", loud)
		if through then
			hear("WoodCrash", loud)
		end
	elseif kind == "Foliage" then
		hear("Foliage", loud)
		if through then
			hear("WoodBreak", 0.45) -- twigs snapping inside the hedge
		end
	elseif kind == "Chair" then
		hear("WoodCrash", loud)
		hear("WoodBreak", 0.7 * loud)
	else -- Stone, Default (plaster, brick, concrete...)
		if through then
			hear("WallCrash", loud)
			later(0.08, "Rubble", loud)
		else
			hear("StoneBreak", loud)
			later(0.06, "Rubble", 0.6 * loud)
		end
	end
	local snapped = { [SNAP[kind] or ""] = true }
	for other in mix do
		local snap = if type(other) == "string" then SNAP[other] else nil
		if snap and not snapped[snap] then
			snapped[snap] = true
			later(0.03 + math.random() * 0.05, snap, 0.5 * loud)
		end
	end
	if through then
		hear("Whoosh", loud)
	end
end

function BreakSfx.start()
	Fx.OnClientEvent:Connect(
		function(kind: string, _character, at, material, strength, through, normal, _velocity, _color, mix)
			if kind ~= "Break" or typeof(at) ~= "Vector3" or type(material) ~= "string" then
				return
			end
			if fresh(at) then
				local n = if typeof(normal) == "Vector3" then normal else Vector3.zero
				-- Echoes if either side of the wall is a room (smashing into a house from the lawn counts).
				local indoor = Surroundings.at(at + n).Indoor
					or (through == true and Surroundings.at(at - n * 2).Indoor)
				play(
					at,
					material,
					if type(strength) == "number" then math.clamp(strength, 0, 1) else 0.5,
					through == true,
					indoor,
					if type(mix) == "table" then mix else {}
				)
			end
		end
	)
end

return BreakSfx
