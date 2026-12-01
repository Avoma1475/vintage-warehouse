-- A small copy of the local player's avatar in a ViewportFrame, posed every frame from Moves:
--   "Dance"   cycles through the dance moves on the beat
--   "Awkward" stops and looks around (missed or messed up)
--   "Cheer"   arms up
-- Poses blend smoothly so switching never snaps.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Moves = require(script.Parent.Moves)
local Style = require(script.Parent.Style)

local AvatarDancer = {}
AvatarDancer.__index = AvatarDancer

export type Mode = "Dance" | "Awkward" | "Cheer"

local JOINTS = {
	Root = { "LowerTorso", "Root" },
	Waist = { "UpperTorso", "Waist" },
	Neck = { "Head", "Neck" },
	RightArm = { "RightUpperArm", "RightShoulder" },
	LeftArm = { "LeftUpperArm", "LeftShoulder" },
	RightElbow = { "RightLowerArm", "RightElbow" },
	LeftElbow = { "LeftLowerArm", "LeftElbow" },
	RightHip = { "RightUpperLeg", "RightHip" },
	LeftHip = { "LeftUpperLeg", "LeftHip" },
	RightKnee = { "RightLowerLeg", "RightKnee" },
	LeftKnee = { "LeftLowerLeg", "LeftKnee" },
}

local function cloneAvatar(): Model?
	local character = Players.LocalPlayer.Character
	if not character then
		return nil
	end
	local archivable = character.Archivable
	character.Archivable = true
	local ok, rig = pcall(function()
		return character:Clone()
	end)
	character.Archivable = archivable
	if not ok or not rig then
		return nil
	end
	for _, inst in rig:GetDescendants() do
		if inst:IsA("BaseScript") or inst:IsA("Sound") or inst:IsA("ForceField") or inst:IsA("BillboardGui") then
			inst:Destroy()
		elseif inst:IsA("BasePart") then
			inst.Anchored = false
			inst.CanCollide = false
		end
	end
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		pcall(function()
			humanoid.EvaluateStateMachine = false
		end)
	end
	local root = rig:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		rig:Destroy()
		return nil
	end
	root.Anchored = true
	rig:PivotTo(CFrame.new())
	return rig
end

-- opts: beatStart (os.clock() of beat 0) and beatSeconds.
function AvatarDancer.new(
	parent: Instance,
	size: UDim2,
	position: UDim2,
	opts: { beatStart: number, beatSeconds: number }
)
	local self = setmetatable({}, AvatarDancer)
	self.Mode = "Dance" :: Mode
	self.ModeStart = os.clock()
	self.Current = {} :: { [string]: Vector3 }

	self.Frame = Style.new("ViewportFrame", {
		Size = size,
		Position = position,
		BackgroundColor3 = Color3.fromRGB(22, 22, 32),
		Ambient = Color3.fromRGB(170, 170, 190),
		LightColor = Color3.new(1, 1, 1),
		LightDirection = Vector3.new(-1, -1, -1),
		Parent = parent,
	}, { Style.corner(16), Style.stroke(3, Color3.fromRGB(37, 244, 238), true) })
	local world = Style.new("WorldModel", { Parent = self.Frame })
	local camera = Style.new("Camera", { FieldOfView = 32, Parent = self.Frame })
	camera.CFrame = CFrame.lookAt(Vector3.new(0, 0.2, -13), Vector3.new(0, -0.3, 0))
	self.Frame.CurrentCamera = camera

	local rig = cloneAvatar()
	self.Joints = {} :: { [string]: Motor6D | AnimationConstraint }
	if rig then
		rig.Parent = world
		for name, spec in JOINTS do
			local part = rig:FindFirstChild(spec[1])
			local joint = part and part:FindFirstChild(spec[2])
			if joint and (joint:IsA("Motor6D") or joint:IsA("AnimationConstraint")) then
				self.Joints[name] = joint
			end
		end
	else
		Style.text(
			{
				Size = UDim2.fromScale(0.6, 0.4),
				Position = UDim2.fromScale(0.5, 0.5),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Text = "🕺",
				Parent = self.Frame,
			},
			0
		)
	end

	self.Connection = RunService.RenderStepped:Connect(function(dt)
		local now = os.clock()
		local pose: Moves.Pose
		if self.Mode == "Dance" then
			pose = Moves.dance((now - opts.beatStart) / opts.beatSeconds, 8)
		elseif self.Mode == "Cheer" then
			pose = Moves.cheer(now - self.ModeStart)
		else
			pose = Moves.awkward(now - self.ModeStart)
		end
		local alpha = 1 - math.exp(-16 * dt)
		for name, joint in self.Joints do
			local target = if name == "Root" then pose.Root or Vector3.zero else pose[name] or Vector3.zero
			local current = (self.Current[name] or Vector3.zero):Lerp(target, alpha)
			self.Current[name] = current
			local angles = CFrame.Angles(math.rad(current.X), math.rad(current.Y), math.rad(current.Z))
			if name == "Root" then
				local offset = (self.Current.RootOffset or Vector3.zero):Lerp(pose.RootOffset or Vector3.zero, alpha)
				self.Current.RootOffset = offset
				joint.Transform = CFrame.new(offset) * angles
			else
				joint.Transform = angles
			end
		end
	end)
	return self
end

function AvatarDancer:Set(mode: Mode)
	if self.Mode ~= mode then
		self.Mode = mode
		self.ModeStart = os.clock()
	end
end

function AvatarDancer:Destroy()
	self.Connection:Disconnect()
	self.Frame:Destroy()
end

return AvatarDancer
