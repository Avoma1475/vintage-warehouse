-- Bot opponents that sit down when a player has been waiting alone.
local Players = game:GetService("Players")

local Npc = {}

local NAMES = { "Pan Bot", "Skillet Steve", "Tray Ray", "Clang Carl", "Pot Pete", "Sheet Pan Sam" }
local SKIN = {
	Color3.fromRGB(255, 220, 177),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(198, 134, 66),
	Color3.fromRGB(141, 85, 36),
	Color3.fromRGB(92, 58, 33),
}
local SHIRTS = {
	Color3.fromRGB(240, 240, 240),
	Color3.fromRGB(35, 35, 40),
	Color3.fromRGB(190, 50, 50),
	Color3.fromRGB(50, 100, 180),
	Color3.fromRGB(70, 140, 80),
}
local PANTS = {
	Color3.fromRGB(40, 60, 100),
	Color3.fromRGB(30, 30, 34),
	Color3.fromRGB(110, 90, 70),
}
local SIT_ANIMATION = "rbxassetid://2506281703"

local function pick(list)
	return list[math.random(1, #list)]
end

local folder: Folder? = nil
local function npcFolder(): Folder
	if not folder or not folder.Parent then
		local f = Instance.new("Folder")
		f.Name = "NPCs"
		f.Parent = workspace
		folder = f
	end
	return folder :: Folder
end

-- Builds a bot rig (not seated yet). Returns nil if the rig couldn't be made.
function Npc.create(): (Model?, Humanoid?)
	local description = Instance.new("HumanoidDescription")
	local skin = pick(SKIN)
	description.HeadColor = skin
	description.LeftArmColor = skin
	description.RightArmColor = skin
	description.TorsoColor = pick(SHIRTS)
	local pants = pick(PANTS)
	description.LeftLegColor = pants
	description.RightLegColor = pants

	local ok, rig = pcall(function()
		return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	end)
	if not ok or not rig then
		warn("[RockPaperScissors] couldn't build bot rig:", rig)
		return nil, nil
	end

	rig.Name = pick(NAMES)
	rig:SetAttribute("IsNpc", true)
	local humanoid = rig:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = rig.Name
	local animate = rig:FindFirstChild("Animate")
	if animate then
		animate:Destroy()
	end
	return rig, humanoid
end

function Npc.sit(rig: Model, humanoid: Humanoid, seat: Seat)
	rig:PivotTo(seat.CFrame * CFrame.new(0, 3, 0))
	rig.Parent = npcFolder()
	seat:Sit(humanoid)
	Npc.setSitting(humanoid, true)
end

-- Bots have no Animate script, so the sitting pose is a looped track: stop it when a bot stands up
-- (the final-victory cutscene) and play it again when it sits back down.
function Npc.setSitting(humanoid: Humanoid, sitting: boolean)
	local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator")
	animator.Parent = humanoid
	for _, track in animator:GetPlayingAnimationTracks() do
		if track.Animation and track.Animation.AnimationId == SIT_ANIMATION then
			if sitting then
				return
			end
			track:Stop(0.15)
		end
	end
	if sitting then
		local animation = Instance.new("Animation")
		animation.AnimationId = SIT_ANIMATION
		local track = animator:LoadAnimation(animation)
		track.Looped = true
		track.Priority = Enum.AnimationPriority.Core
		track:Play(0)
	end
end

return Npc
