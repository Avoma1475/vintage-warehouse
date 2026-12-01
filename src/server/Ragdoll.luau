-- Server-side ragdoll for R15 characters (players and bots).
-- Each joint is swapped for a BallSocketConstraint on the joint's OWN attachments, so the body goes
-- limp from exactly the pose it was in (no snap). Sockets get cone/twist limits and friction
-- torque so limbs flop with weight instead of spaghetti (RagdollService / Nevermore notes in the
-- vault). The server takes network ownership while ragdolled so launches look the same for
-- everyone, then hands the body back.
local Ragdoll = {}

-- [joint name] = { cone degrees, twist degrees }
local LIMITS: { [string]: { number } } = {
	Neck = { 35, 45 },
	Waist = { 25, 20 },
	LeftShoulder = { 100, 80 },
	RightShoulder = { 100, 80 },
	LeftElbow = { 75, 10 },
	RightElbow = { 75, 10 },
	LeftWrist = { 40, 20 },
	RightWrist = { 40, 20 },
	LeftHip = { 55, 30 },
	RightHip = { 55, 30 },
	LeftKnee = { 75, 10 },
	RightKnee = { 75, 10 },
	LeftAnkle = { 30, 10 },
	RightAnkle = { 30, 10 },
}
local FRICTION = 6

type Saved = {
	Joints: { Instance },
	Collide: { [BasePart]: boolean },
	Sockets: { Instance },
	Made: { Instance },
}
local saved: { [Model]: Saved } = {}

local function attachmentsFor(j: Instance): (Attachment?, Attachment?, Instance?)
	if j:IsA("AnimationConstraint") then
		return j.Attachment0, j.Attachment1, nil
	elseif j:IsA("Motor6D") and j.Part0 and j.Part1 then
		local a0 = Instance.new("Attachment")
		a0.Name = "RagdollA0"
		a0.CFrame = j.C0
		a0.Parent = j.Part0
		local a1 = Instance.new("Attachment")
		a1.Name = "RagdollA1"
		a1.CFrame = j.C1
		a1.Parent = j.Part1
		return a0, a1, a0
	end
	return nil, nil, nil
end

function Ragdoll.isRagdolled(character: Model): boolean
	return saved[character] ~= nil
end

-- Go limp. `velocity` launches the whole body; `spin` adds tumble (rad/s).
function Ragdoll.start(character: Model, velocity: Vector3?, spin: Vector3?)
	if saved[character] then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not root then
		return
	end
	local state: Saved = { Joints = {}, Collide = {}, Sockets = {}, Made = {} }
	saved[character] = state

	-- Out of the chair.
	local seat = humanoid.SeatPart
	if seat then
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
	end
	humanoid.Sit = false
	humanoid.PlatformStand = true
	humanoid.AutoRotate = false

	for _, j in character:GetDescendants() do
		if (j:IsA("AnimationConstraint") or j:IsA("Motor6D")) and LIMITS[j.Name] then
			local a0, a1, made = attachmentsFor(j)
			if a0 and a1 then
				local limits = LIMITS[j.Name]
				local socket = Instance.new("BallSocketConstraint")
				socket.Name = "RagdollSocket"
				socket.Attachment0 = a0
				socket.Attachment1 = a1
				socket.LimitsEnabled = true
				socket.UpperAngle = limits[1]
				socket.TwistLimitsEnabled = true
				socket.TwistLowerAngle = -limits[2]
				socket.TwistUpperAngle = limits[2]
				socket.MaxFrictionTorque = FRICTION
				socket.Parent = j.Parent
				table.insert(state.Sockets, socket)
				if made then
					table.insert(state.Made, made)
					table.insert(state.Made, a1)
				end
				;(j :: any).Enabled = false
				table.insert(state.Joints, j)
			end
		end
	end

	-- Limbs collide so the body lands on the grass instead of sinking through it.
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part ~= root and part.Parent == character then
			state.Collide[part] = part.CanCollide
			part.CanCollide = true
		end
	end
	root.CanCollide = false

	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part:CanSetNetworkOwnership() then
			part:SetNetworkOwner(nil)
		end
	end
	pcall(function()
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end)

	if velocity then
		for _, part in character:GetDescendants() do
			if part:IsA("BasePart") then
				part.AssemblyLinearVelocity = velocity
				if spin then
					part.AssemblyAngularVelocity = spin
				end
			end
		end
	end
end

-- Stiffen back up. Pass the owning player (nil for bots) to give physics ownership back.
function Ragdoll.stop(character: Model, player: Player?)
	local state = saved[character]
	if not state then
		return
	end
	saved[character] = nil
	for _, socket in state.Sockets do
		socket:Destroy()
	end
	for _, inst in state.Made do
		inst:Destroy()
	end
	for _, j in state.Joints do
		if j.Parent then
			(j :: any).Enabled = true
		end
	end
	for part, collide in state.Collide do
		if part.Parent then
			part.CanCollide = collide
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		if root:CanSetNetworkOwnership() then
			if player and player.Parent then
				root:SetNetworkOwner(player)
			else
				root:SetNetworkOwnershipAuto()
			end
		end
	end
	if humanoid and humanoid.Parent then
		humanoid.PlatformStand = false
		humanoid.AutoRotate = true
		pcall(function()
			humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
	end
end

return Ragdoll
