-- Mute switch for testing. While on, every sound the game plays (UI stings, impacts, footsteps, the
-- server's victory sting) goes into a silent SoundGroup on this client; turning it off puts each
-- sound back in the group it had. Nothing about the sounds themselves changes, so it can't fight
-- the scripts that fade or tween them.
--
-- Driven by a "MuteAudio" attribute:
--   on the LocalPlayer  the dev panel's "Sound" switch
--   on workspace        set in Edit before a playtest, so the test is silent from the first frame

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")

local Mute = {}

local localPlayer = Players.LocalPlayer
local muteGroup: SoundGroup? = nil
-- Each silenced sound's own group (false = it had none), to restore on unmute.
local original: { [Sound]: SoundGroup | false } = setmetatable({}, { __mode = "k" }) :: any

function Mute.isMuted(): boolean
	return localPlayer:GetAttribute("MuteAudio") == true or workspace:GetAttribute("MuteAudio") == true
end

local function silence(sound: Sound)
	if sound.SoundGroup == muteGroup then
		return
	end
	original[sound] = sound.SoundGroup or false
	sound.SoundGroup = muteGroup
end

local function restore(sound: Sound)
	local group = original[sound]
	if group == nil then
		return
	end
	original[sound] = nil
	if sound.SoundGroup == muteGroup then
		sound.SoundGroup = if group then group else nil
	end
end

local function roots(): { Instance }
	local list: { Instance } = { workspace, SoundService }
	local gui = localPlayer:FindFirstChildOfClass("PlayerGui")
	if gui then
		table.insert(list, gui)
	end
	return list
end

local function apply()
	local muted = Mute.isMuted()
	for _, root in roots() do
		for _, inst in root:GetDescendants() do
			if inst:IsA("Sound") then
				if muted then
					silence(inst)
				else
					restore(inst)
				end
			end
		end
	end
end

-- The dev panel switch. Turning sound back on also clears a workspace test mute.
function Mute.setSoundOn(on: boolean)
	localPlayer:SetAttribute("MuteAudio", not on)
	if on then
		workspace:SetAttribute("MuteAudio", nil)
	end
end

-- Fires with the new on/off state whenever either attribute changes.
function Mute.changed(callback: (soundOn: boolean) -> ())
	localPlayer:GetAttributeChangedSignal("MuteAudio"):Connect(function()
		callback(not Mute.isMuted())
	end)
	workspace:GetAttributeChangedSignal("MuteAudio"):Connect(function()
		callback(not Mute.isMuted())
	end)
end

function Mute.start()
	local group = Instance.new("SoundGroup")
	group.Name = "Muted"
	group.Volume = 0
	group.Parent = SoundService
	muteGroup = group

	-- New sounds: checked a moment after they appear, once whoever made them has set them up.
	local function onAdded(inst: Instance)
		if inst:IsA("Sound") then
			task.defer(function()
				if inst.Parent and Mute.isMuted() then
					silence(inst)
				end
			end)
		end
	end
	for _, root in roots() do
		root.DescendantAdded:Connect(onAdded)
	end
	localPlayer.ChildAdded:Connect(function(child)
		if child:IsA("PlayerGui") then
			child.DescendantAdded:Connect(onAdded)
		end
	end)

	Mute.changed(apply)
	apply()
end

return Mute
