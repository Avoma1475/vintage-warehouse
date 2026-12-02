-- Named game sound effects. Every minigame SFX goes through here, so a sound can be swapped in one
-- place: change its Id (any public Creator Store audio id). The ids come from the Obsidian note
-- Rockpaper/Audio Id; YourTurn is the one not listed there yet.
--   Sfx.play(name) -> Sound?       2D, on your screen only (clicks, chimes, win/lose)
--   Sfx.at(name, position)         3D, heard by anyone nearby (a chip crunch at someone's mouth)
--   Sfx.stop(sound)                fade out and remove a sound started with Sfx.play
local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Sfx = {}

-- Speed  = random playback-speed range so repeats don't sound copy-pasted.
-- Start  = seconds into the clip to start from; Length = seconds to play before fading out.
type Spec = { Id: string, Volume: number, Speed: { number }?, Start: number?, Length: number? }

Sfx.Sounds = {
	-- Poison Chip
	Crunch = { Id = "rbxassetid://114779024282191", Volume = 1, Speed = { 0.95, 1.08 } },
	Poison = { Id = "rbxassetid://131361357818468", Volume = 0.9 },
	Pick = { Id = "rbxassetid://140323850218372", Volume = 0.6, Speed = { 0.95, 1.1 } },
	YourTurn = { Id = "rbxassetid://9126073001", Volume = 0.45 }, -- not in the note yet
	Tick = { Id = "rbxassetid://131020392087071", Volume = 0.5 }, -- countdown ticking (a 6s clip)
	-- Bottle Flip
	BottleLand = { Id = "rbxassetid://124017443742071", Volume = 0.9 },
	-- Every trend
	Spin = { Id = "rbxassetid://9120657688", Volume = 0.55 },
	Win = { Id = "rbxassetid://76586276648178", Volume = 0.7 }, -- won a round
	Lose = { Id = "rbxassetid://100291570059220", Volume = 0.7 }, -- lost a round
	-- Match point: plays in full during the final-victory cutscene, then the pan hits.
	FinalVictory = { Id = Config.FinalVictory.SoundId, Volume = 0.9 }, -- id lives in Config (server times the cutscene to it)
} :: { [string]: Spec }

local function make(spec: Spec, parent: Instance): Sound
	local sound = Instance.new("Sound")
	sound.SoundId = spec.Id
	sound.Volume = spec.Volume
	if spec.Speed then
		sound.PlaybackSpeed = spec.Speed[1] + math.random() * (spec.Speed[2] - spec.Speed[1])
	end
	sound.TimePosition = spec.Start or 0
	sound.Parent = parent
	return sound
end

local function start(spec: Spec, sound: Sound, holder: Instance)
	sound:Play()
	if spec.Length then
		task.delay(spec.Length, function()
			TweenService:Create(sound, TweenInfo.new(0.15), { Volume = 0 }):Play()
		end)
		Debris:AddItem(holder, spec.Length + 0.3)
	else
		sound.Ended:Once(function()
			holder:Destroy()
		end)
		Debris:AddItem(holder, 30) -- in case it never loads
	end
end

function Sfx.play(name: string): Sound?
	local spec = Sfx.Sounds[name]
	if not spec then
		return nil
	end
	local holder = Instance.new("Folder")
	holder.Name = `Sfx_{name}`
	holder.Parent = SoundService
	local sound = make(spec, holder)
	start(spec, sound, holder)
	return sound
end

function Sfx.at(name: string, position: Vector3)
	local spec = Sfx.Sounds[name]
	if not spec then
		return
	end
	local holder = Instance.new("Attachment")
	holder.Name = `Sfx_{name}`
	holder.WorldPosition = position
	holder.Parent = workspace.Terrain
	local sound = make(spec, holder)
	sound.RollOffMinDistance = 8
	sound.RollOffMaxDistance = 90
	start(spec, sound, holder)
end

function Sfx.stop(sound: Sound?)
	if not sound or not sound.Parent then
		return
	end
	local fade = TweenService:Create(sound, TweenInfo.new(0.12), { Volume = 0 })
	fade:Play()
	fade.Completed:Once(function()
		if sound.Parent then
			sound.Parent:Destroy()
		end
	end)
end

-- Load every sound up front so the first crunch (and the victory sting) aren't late.
task.spawn(function()
	local list = {}
	for _, spec in Sfx.Sounds do
		local sound = Instance.new("Sound")
		sound.SoundId = spec.Id
		table.insert(list, sound)
	end
	pcall(ContentProvider.PreloadAsync, ContentProvider, list)
end)

return Sfx
