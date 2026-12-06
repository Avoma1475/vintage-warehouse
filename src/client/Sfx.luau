-- Named game sound effects. Every minigame SFX goes through here, so a sound can be swapped in one
-- place: change its Id (any public Creator Store audio id). The ids come from the Obsidian note
-- Rockpaper/Audio Id; YourTurn is the one not listed there yet.
--   Sfx.play(name) -> Sound?       2D, on your screen only (clicks, chimes, win/lose)
--   Sfx.at(name, position, loud?, indoor?) -> Sound?   3D, heard by anyone nearby (a chip crunch at
--                                  someone's mouth); `indoor` adds a little room reverb;
--                                  `loud` scales the volume (default 1)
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
-- Ids    = variants; one is picked at random each time (instead of Id).
-- Range  = how far away (studs) a 3D sound can still be heard (default 90).
-- Near   = within this many studs a 3D sound plays at full volume, quieter beyond (default 8).
type Spec = {
	Id: string?,
	Ids: { string }?,
	Volume: number,
	Speed: { number }?,
	Start: number?,
	Length: number?,
	Range: number?,
	Near: number?,
}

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
	-- Destruction (BreakSfx): Roblox's licensed ProSoundEffects library, so they never go private.
	-- All short (clips of 1-2s, cut off under a second with a quick fade) and kept soft: up to three
	-- of these stack on one smash-through.
	GlassBreak = {
		Ids = { -- Glass Smashes 7 / 1 / 2
			"rbxassetid://9114615010",
			"rbxassetid://9114614607",
			"rbxassetid://9114614800",
		},
		Volume = 0.55,
		Speed = { 1, 1.12 },
		Length = 0.8,
		Near = 4,
		Range = 120,
	},
	WoodBreak = {
		Ids = { -- Wood Snap Splinter 1 / 2, Wood Break 1
			"rbxassetid://9120962912",
			"rbxassetid://9120962910",
			"rbxassetid://9120801590",
		},
		Volume = 0.6,
		Speed = { 0.95, 1.1 },
		Length = 0.6,
		Near = 4,
		Range = 100,
	},
	WoodCrash = {
		Ids = { -- Splintering Wood Break Drop, Wood Roof Crash 3
			"rbxassetid://9125993215",
			"rbxassetid://9120957493",
		},
		Volume = 0.55,
		Speed = { 0.95, 1.08 },
		Length = 0.8,
		Near = 4,
		Range = 120,
	},
	StoneBreak = {
		Ids = { -- Rock Drop On Concrete Breaks 1 / 2 / 10, Shale Break 12
			"rbxassetid://9118587493",
			"rbxassetid://9118587494",
			"rbxassetid://9118588165",
			"rbxassetid://9119040650",
		},
		Volume = 0.6,
		Speed = { 0.95, 1.1 },
		Length = 0.6,
		Near = 4,
		Range = 100,
	},
	WallCrash = {
		Ids = { -- Shale Break Low End Crackling Rock 1 / 2 / 3 / 6 / 9
			"rbxassetid://9119050283",
			"rbxassetid://9119050441",
			"rbxassetid://9119050444",
			"rbxassetid://9119050772",
			"rbxassetid://9119050286",
		},
		Volume = 0.6,
		Speed = { 0.95, 1.05 },
		Length = 0.9,
		Near = 4,
		Range = 140,
	},
	Rubble = {
		Ids = { -- Rock Cracks Rock Hitting Rock Impact Debris
			"rbxassetid://9125869504",
			"rbxassetid://9125869495",
			"rbxassetid://9125869138",
		},
		Volume = 0.4,
		Speed = { 0.95, 1.1 },
		Length = 0.7,
		Near = 4,
		Range = 90,
	},
	Foliage = {
		Ids = { -- Foliage Movement 4 / 1 / 13
			"rbxassetid://9114518386",
			"rbxassetid://9114518233",
			"rbxassetid://9114518080",
		},
		Volume = 0.6,
		Speed = { 0.95, 1.15 },
		Length = 0.7,
		Near = 4,
		Range = 80,
	},
	Whoosh = { Id = "rbxassetid://9126229255", Volume = 0.35, Speed = { 1, 1.1 }, Length = 0.5, Near = 4, Range = 60 },
} :: { [string]: Spec }

local function make(spec: Spec, parent: Instance): Sound
	local sound = Instance.new("Sound")
	sound.SoundId = if spec.Ids then spec.Ids[math.random(1, #spec.Ids)] else spec.Id or ""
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

function Sfx.at(name: string, position: Vector3, loud: number?, indoor: boolean?): Sound?
	local spec = Sfx.Sounds[name]
	if not spec then
		return nil
	end
	local holder = Instance.new("Attachment")
	holder.Name = `Sfx_{name}`
	holder.WorldPosition = position
	holder.Parent = workspace.Terrain
	local sound = make(spec, holder)
	sound.Volume *= loud or 1
	sound.RollOffMinDistance = spec.Near or 8
	sound.RollOffMaxDistance = spec.Range or 90
	if indoor then
		-- In a room: a short echo off the walls, and a touch of low end.
		local reverb = Instance.new("ReverbSoundEffect")
		reverb.DecayTime = 0.9
		reverb.Density = 0.8
		reverb.Diffusion = 0.9
		reverb.DryLevel = 0
		reverb.WetLevel = -8
		reverb.Parent = sound
		local eq = Instance.new("EqualizerSoundEffect")
		eq.LowGain = 3
		eq.MidGain = 0
		eq.HighGain = -2
		eq.Parent = sound
	end
	start(spec, sound, holder)
	return sound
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
		for _, id in spec.Ids or { spec.Id } do
			local sound = Instance.new("Sound")
			sound.SoundId = id
			table.insert(list, sound)
		end
	end
	pcall(ContentProvider.PreloadAsync, ContentProvider, list)
end)

return Sfx
