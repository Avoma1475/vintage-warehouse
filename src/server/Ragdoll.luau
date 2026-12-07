-- Server-side ragdoll for R15 characters (players and bots).
-- Each joint is swapped for a BallSocketConstraint on the joint's OWN attachments, so the body goes
-- limp from exactly the pose it was in (no snap). Sockets get cone/twist limits and friction
-- torque so limbs flop with weight instead of spaghetti (RagdollService / Nevermore notes in the
-- vault). The server takes network ownership while ragdolled so launches look the same for
-- everyone, then hands the body back.
-- Ragdolled bodies sit in their own collision group so they pass through smashed chair pieces
-- (otherwise a body starting inside its chair fights the chair's geometry and jitters).
local PhysicsService = game:GetService("PhysicsService")
local RunService = game:GetService("RunService")

local Ragdoll = {}

Ragdoll.GROUP = "Ragdolled"
Ragdoll.DEBRIS_GROUP = "ChairDebris"
-- Edges of a freshly smashed hole, briefly: a body flying through can't snag on them.
Ragdoll.PASS_GROUP = "WallPass"
-- Smashed wall chunks: light, and they DO collide with ragdolls, so a body ploughs them out of the way.
Ragdoll.RUBBLE_GROUP = "Rubble"
-- A breaching body (LAUNCH/MAX hit) is a ragdoll that also ignores rubble: the chunks it smashes loose
-- fly along with it and would otherwise keep slowing it down.
Ragdoll.BREACH_GROUP = "Breaching"
-- Invisible crater rims: solid to limp bodies only, so walking players never snag on them.
Ragdoll.RIM_GROUP = "CraterRim"
for _, group in
	{
		Ragdoll.GROUP,
		Ragdoll.DEBRIS_GROUP,
		Ragdoll.PASS_GROUP,
		Ragdoll.RUBBLE_GROUP,
		Ragdoll.BREACH_GROUP,
		Ragdoll.RIM_GROUP,
	}
do
	if not PhysicsService:IsCollisionGroupRegistered(group) then
		PhysicsService:RegisterCollisionGroup(group)
	end
end
PhysicsService:CollisionGroupSetCollidable(Ragdoll.GROUP, Ragdoll.DEBRIS_GROUP, false)
-- Chair pieces start overlapping each other; letting them collide would make them explode apart.
PhysicsService:CollisionGroupSetCollidable(Ragdoll.DEBRIS_GROUP, Ragdoll.DEBRIS_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(Ragdoll.GROUP, Ragdoll.PASS_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(Ragdoll.BREACH_GROUP, Ragdoll.DEBRIS_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(Ragdoll.BREACH_GROUP, Ragdoll.PASS_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(Ragdoll.BREACH_GROUP, Ragdoll.RUBBLE_GROUP, false)
-- Rubble spawns overlapping itself and the chair pieces; keep those apart so nothing explodes.
PhysicsService:CollisionGroupSetCollidable(Ragdoll.RUBBLE_GROUP, Ragdoll.RUBBLE_GROUP, false)
PhysicsService:CollisionGroupSetCollidable(Ragdoll.RUBBLE_GROUP, Ragdoll.DEBRIS_GROUP, false)
for _, other in { "Default", Ragdoll.DEBRIS_GROUP, Ragdoll.PASS_GROUP, Ragdoll.RUBBLE_GROUP, Ragdoll.RIM_GROUP } do
	PhysicsService:CollisionGroupSetCollidable(Ragdoll.RIM_GROUP, other, false)
end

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
local FRICTION = 4 -- joint friction on the ground: limbs flop with weight, not like spaghetti
local AIR_FRICTION = 0.5 -- while flying back from a launch: loose, so the limbs swing and trail freely

-- The pan hits the head, so the head leads and the extremities trail behind (a whip, not a plank).
-- WHIP_AMOUNT scales how much of that spread is applied at launch (1 = all of it).
local WHIP_AMOUNT = 0.6
-- Limb flail while flying: rad/s per second of random-phase swing added to arms, legs and head.
local FLAIL = 60
-- Wind. Roblox has no air drag, and in free fall gravity pulls every part the same, so a flying ragdoll
-- keeps whatever pose it left the chair in, like a statue. So each limb is pushed back against the
-- body's flight (studs/s per second, per stud/s of the body's speed; light extremities the most) and
-- the torso forward by the same momentum: the limbs trail and flap, and the body's path is unchanged.
local WIND: { [string]: number } = {
	LeftHand = 0.9,
	RightHand = 0.9,
	LeftFoot = 0.8,
	RightFoot = 0.8,
	LeftLowerArm = 0.7,
	RightLowerArm = 0.7,
	LeftLowerLeg = 0.6,
	RightLowerLeg = 0.6,
	LeftUpperArm = 0.45,
	RightUpperArm = 0.45,
	LeftUpperLeg = 0.35,
	RightUpperLeg = 0.35,
	Head = 0.25,
}
local WIND_MIN = 20 -- studs/s: slower than this, no wind
local WIND_MAX = 220 -- studs/s per second: cap, so a MAX launch doesn't tear the limbs taut
local WHIP: { [string]: number } = {
	Head = 1.25,
	UpperTorso = 1.12,
	LeftUpperArm = 0.95,
	RightUpperArm = 0.95,
	LeftLowerArm = 0.9,
	RightLowerArm = 0.9,
	LeftHand = 0.85,
	RightHand = 0.85,
	LeftUpperLeg = 0.92,
	RightUpperLeg = 0.92,
	LeftLowerLeg = 0.86,
	RightLowerLeg = 0.86,
	LeftFoot = 0.8,
	RightFoot = 0.8,
}
-- Fired when a ragdolled body slams into anything (ground, a wall, a table):
-- (character, position, surfaceNormal, impactSpeed into the surface, velocity before impact, the part hit).
-- GroundFx relays it to clients.
Ragdoll.Slam = Instance.new("BindableEvent")
local SLAM_MIN = 15 -- studs/s: speed lost in one step, and speed into the surface, to count
-- Fired just BEFORE a fast body reaches a wall (character, position, normal, speed into it, velocity,
-- part), so the wall can be smashed open first and the body flies straight through instead of
-- bouncing off. GroundFx decides whether it's hard enough.
Ragdoll.Approach = Instance.new("BindableEvent")
local APPROACH_MIN = 25 -- studs/s into a wall before we look ahead at all

-- Grippy, dead-weight limbs: skid to a stop on the grass instead of bouncing and rolling forever.
local LIMB_FRICTION = 0.9
local LIMB_ELASTICITY = 0.02

type Saved = {
	Joints: { Instance },
	Collide: { [BasePart]: boolean },
	Groups: { [BasePart]: string },
	Physics: { [BasePart]: PhysicalProperties | false },
	RootMassless: boolean,
	Sockets: { Instance },
	Made: { Instance },
	SeatWatch: RBXScriptConnection?,
	GroundWatch: RBXScriptConnection?,
	Hold: { Velocity: Vector3, Start: number, Until: number }?,
	Breach: number?, -- 0..1 on LAUNCH/MAX hits: goes through every wall it reaches (Config.Breach)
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

-- Cuts every SeatWeld holding this character, on any seat. Call it before moving a character
-- (PivotTo, CFrame): a body that landed in some other chair is still welded to that chair's
-- anchored seat, and moving the character drags the seat along with it, which leaves seats floating
-- on top of other chairs.
function Ragdoll.unseat(character: Model)
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") then
			for _, joint in part:GetJoints() do
				if joint.Name == "SeatWeld" and joint:IsA("JointInstance") then
					joint:Destroy()
				end
			end
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Sit then
		humanoid.Sit = false
	end
end

function Ragdoll.isRagdolled(character: Model): boolean
	return saved[character] ~= nil
end

-- The body's assemblies (the root and lower torso share one), with the whole body's centre of mass
-- and its velocity. Momentum is steered by this, never by one limb: a tumbling torso's own velocity
-- swings around as it spins, so matching it makes the whole body jitter.
type Motion = { Roots: { BasePart }, Center: Vector3, Velocity: Vector3 }
local function motionOf(character: Model): Motion?
	local roots, done = {}, {}
	local mass, weighted, momentum = 0, Vector3.zero, Vector3.zero
	for _, part in character:GetChildren() do
		if part:IsA("BasePart") then
			local root = part.AssemblyRootPart or part
			if not done[root] then
				done[root] = true
				table.insert(roots, root)
				local m = root.AssemblyMass
				mass += m
				weighted += root.AssemblyCenterOfMass * m
				momentum += root.AssemblyLinearVelocity * m
			end
		end
	end
	if mass <= 0 then
		return nil
	end
	return { Roots = roots, Center = weighted / mass, Velocity = momentum / mass }
end

-- Adds `delta` to the whole body's velocity (every limb's own swing is kept).
local function nudge(motion: Motion, delta: Vector3)
	for _, root in motion.Roots do
		root.AssemblyLinearVelocity += delta
	end
end

-- Adds `delta` to the whole limp body's velocity.
function Ragdoll.nudge(character: Model, delta: Vector3)
	local motion = saved[character] and motionOf(character)
	if motion then
		nudge(motion, delta)
	end
end

-- The body's overall velocity (centre of mass), or nil if it isn't limp.
function Ragdoll.velocityOf(character: Model): Vector3?
	local motion = saved[character] and motionOf(character)
	return motion and motion.Velocity
end

-- Keeps a ragdolled body on course at `velocity` for `seconds` (falling under gravity as normal) after
-- it smashes through a wall: rubble it hits gets shoved aside instead of slowing or deflecting it.
-- Only the body's overall drift is corrected, so the limbs still flail and it keeps tumbling, and the
-- correction eases off over the second half so there's no visible "let go". Ends early on any real impact.
function Ragdoll.holdCourse(character: Model, velocity: Vector3, seconds: number)
	local state = saved[character]
	local motion = state and motionOf(character)
	if not state or not motion then
		return
	end
	nudge(motion, velocity - motion.Velocity)
	local now = os.clock()
	state.Hold = { Velocity = velocity, Start = now, Until = now + seconds }
end

-- Smashed through a wall: carry on at `keep` of the speed it had. Chained walls build on the course
-- it's already held on, so each wall takes the same clean share off instead of a jittery reading.
function Ragdoll.carryThrough(character: Model, keep: number, seconds: number)
	local state = saved[character]
	if not state then
		return
	end
	local base = if state.Hold then state.Hold.Velocity else Ragdoll.velocityOf(character)
	if base then
		Ragdoll.holdCourse(character, base * keep, seconds)
	end
end

function Ragdoll.releaseCourse(character: Model)
	local state = saved[character]
	if state then
		state.Hold = nil
	end
end

-- Relaunch a limp body mid-flight: its overall velocity becomes `velocity`, and the tumble `spin`
-- (rad/s, around the centre of mass) is added on top of whatever it's already doing, so the limbs
-- keep their swing instead of snapping stiff. Used when it bursts out of a crater or kicks off a rim.
function Ragdoll.kick(character: Model, velocity: Vector3, spin: Vector3)
	local motion = saved[character] and motionOf(character)
	if not motion then
		return
	end
	local delta = velocity - motion.Velocity
	for _, root in motion.Roots do
		root.AssemblyLinearVelocity += delta + spin:Cross(root.AssemblyCenterOfMass - motion.Center)
		root.AssemblyAngularVelocity += spin
	end
end

-- Every body that's limp right now.
function Ragdoll.active(): { Model }
	local list = {}
	for character in saved do
		table.insert(list, character)
	end
	return list
end

-- Breach power (0..1) of a flying body, or nil if it isn't a breaching hit.
function Ragdoll.breach(character: Model): number?
	local state = saved[character]
	return state and state.Breach
end

-- Go limp. `velocity` launches the whole body; `spin` adds tumble (rad/s). `breach` (0..1) makes it go
-- through every wall it reaches (LAUNCH/MAX hits).
function Ragdoll.start(character: Model, velocity: Vector3?, spin: Vector3?, breach: number?)
	if saved[character] then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or not root then
		return
	end
	local state: Saved = {
		Joints = {},
		Collide = {},
		Groups = {},
		Physics = {},
		RootMassless = root.Massless,
		Sockets = {},
		Made = {},
		Breach = breach,
	}
	saved[character] = state

	-- Out of the chair, and stay out: any seat the limp body brushes (its own or another table's)
	-- would otherwise weld it straight back in.
	local function unweld(seat: BasePart)
		for _, weld in seat:GetChildren() do
			if
				weld.Name == "SeatWeld"
				and weld:IsA("JointInstance")
				and weld.Part1
				and weld.Part1:IsDescendantOf(character)
			then
				weld:Destroy()
			end
		end
	end
	local seat = humanoid.SeatPart
	if seat then
		unweld(seat)
	end
	humanoid.Sit = false
	-- A seat grabbing the body mid-flight is still parenting its weld when this fires; Roblox refuses
	-- to delete it then, so remove it a moment later.
	state.SeatWatch = humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		local grabbed = humanoid.SeatPart
		if grabbed then
			task.defer(function()
				if saved[character] == state then
					unweld(grabbed)
					humanoid.Sit = false
				end
			end)
		end
	end)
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
				-- Joined parts overlap at the joint; letting them collide makes the body jitter.
				local p0, p1 = a0.Parent, a1.Parent
				if p0 and p1 and p0:IsA("BasePart") and p1:IsA("BasePart") then
					local noCollide = Instance.new("NoCollisionConstraint")
					noCollide.Name = "RagdollNoCollide"
					noCollide.Part0 = p0
					noCollide.Part1 = p1
					noCollide.Parent = p0
					table.insert(state.Made, noCollide)
				end
				if made then
					table.insert(state.Made, made)
					table.insert(state.Made, a1)
				end
				(j :: any).Enabled = false
				table.insert(state.Joints, j)
			end
		end
	end

	-- Limbs collide so the body lands on the grass instead of sinking through it.
	local group = if breach then Ragdoll.BREACH_GROUP else Ragdoll.GROUP
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") then
			state.Groups[part] = part.CollisionGroup
			part.CollisionGroup = group
			if part ~= root and part.Parent == character then
				state.Collide[part] = part.CanCollide
				part.CanCollide = true
				state.Physics[part] = part.CustomPhysicalProperties or false
				part.CustomPhysicalProperties = PhysicalProperties.new(
					part.CurrentPhysicalProperties.Density,
					LIMB_FRICTION,
					LIMB_ELASTICITY,
					1,
					100
				)
			end
		end
	end
	root.CanCollide = false
	-- The invisible root box shouldn't drag the centre of mass around.
	root.Massless = true

	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") and part:CanSetNetworkOwnership() then
			part:SetNetworkOwner(nil)
		end
	end
	pcall(function()
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end)

	-- Watch for slams: moving fast, then a sudden stop. Look along the old velocity for what we hit
	-- (walls), then straight down (ground), and use that surface's normal.
	local torso = (character:FindFirstChild("UpperTorso") or root) :: BasePart
	local slamParams = RaycastParams.new()
	slamParams.FilterType = Enum.RaycastFilterType.Exclude
	slamParams.FilterDescendantsInstances = { character }
	slamParams.CollisionGroup = group
	local windParts = {}
	for _, part in character:GetChildren() do
		if part:IsA("BasePart") and WIND[part.Name] then
			table.insert(windParts, part)
		end
	end
	local previous = torso.AssemblyLinearVelocity
	local lastSlam = 0
	local lastApproach = 0
	state.GroundWatch = RunService.Heartbeat:Connect(function(dt)
		local now = torso.AssemblyLinearVelocity
		-- Look ahead along the flight: if a wall is about to be hit, say so before contact.
		local speed = now.Magnitude
		if speed > APPROACH_MIN and os.clock() - lastApproach > 0.06 then
			local ahead = workspace:Raycast(torso.Position, now.Unit * (speed * dt * 3 + 3.5), slamParams)
			-- Walls and ceilings (a body launched up inside the cafe smashes out through the roof).
			if ahead and ahead.Normal.Y < 0.6 then
				local into = -now:Dot(ahead.Normal)
				if into > APPROACH_MIN then
					lastApproach = os.clock()
					Ragdoll.Approach:Fire(character, ahead.Position, ahead.Normal, into, now, ahead.Instance)
				end
			end
		end
		local change = (now - previous).Magnitude
		if previous.Magnitude > SLAM_MIN and change > SLAM_MIN * 0.6 and os.clock() - lastSlam > 0.3 then
			local hit = workspace:Raycast(torso.Position, previous.Unit * 6, slamParams)
				or workspace:Raycast(torso.Position, Vector3.new(0, -5, 0), slamParams)
			local into = if hit then -previous:Dot(hit.Normal) else 0
			if hit and into > SLAM_MIN then
				lastSlam = os.clock()
				state.Hold = nil -- a real impact: stop holding the course
				Ragdoll.Slam:Fire(character, hit.Position, hit.Normal, into, previous, hit.Instance)
			end
		end
		-- Course hold after a breakthrough: steer back onto the intended path (which still falls).
		local hold = state.Hold
		if hold then
			local clock = os.clock()
			local motion = motionOf(character)
			if clock > hold.Until or not motion then
				state.Hold = nil
			else
				hold.Velocity += Vector3.new(0, -workspace.Gravity * dt, 0)
				-- Full correction for the first half, easing to none by the end: a soft hand-off to physics.
				local t = (clock - hold.Start) / math.max(hold.Until - hold.Start, 1e-3)
				local grip = math.clamp(2 - 2 * t, 0, 1)
				nudge(motion, (hold.Velocity - motion.Velocity) * grip)
				now = torso.AssemblyLinearVelocity
			end
		end
		-- Wind (see WIND): limbs trail behind the flight, the torso takes the opposite push.
		local motion = motionOf(character)
		local flight = motion and motion.Velocity.Magnitude or 0
		if motion and flight > WIND_MIN and torso.AssemblyMass > 0 then
			local back = -motion.Velocity / flight
			local momentum = Vector3.zero
			for _, part in windParts do
				local dv = back * math.min(WIND[part.Name] * flight, WIND_MAX) * dt
				part.AssemblyLinearVelocity += dv
				momentum += dv * part.AssemblyMass
			end
			torso.AssemblyLinearVelocity -= momentum / torso.AssemblyMass
			now = torso.AssemblyLinearVelocity
		end
		previous = now
	end)

	if velocity then
		-- Tumble as one body around its centre of mass: each part moves at v + spin x r, so the
		-- whole figure rotates together instead of every limb spinning on its own axis.
		local parts = {}
		local mass, weighted = 0, Vector3.zero
		for _, part in character:GetChildren() do
			if part:IsA("BasePart") and part ~= root then
				table.insert(parts, part)
				local m = part:GetMass()
				mass += m
				weighted += part.Position * m
			end
		end
		local center = if mass > 0 then weighted / mass else root.Position
		local omega = spin or Vector3.zero
		for _, part in parts do
			-- Only a hint of the whip: the full spread at launch speed snaps every joint taut in the first
			-- frame and the whole body shudders. Softened, the head still leads and the limbs still trail.
			local whip = 1 + ((WHIP[part.Name] or 1) - 1) * WHIP_AMOUNT
			part.AssemblyLinearVelocity = velocity * whip + omega:Cross(part.Position - center)
			part.AssemblyAngularVelocity = omega
		end
	end
end

-- Flung facing the hit: steers the torso so the chest faces back the way the blow came from (hit in
-- the face = thrown facing the hitter), head snapped back, flying back-first. It leans further onto
-- its back as it falls. The limbs trail on their sockets. Lets go on landing (ground just below while
-- falling), after `maxSeconds`, or when the ragdoll stops.
function Ragdoll.flyFacing(character: Model, maxSeconds: number)
	local state = saved[character]
	local torso = character:FindFirstChild("UpperTorso") :: BasePart?
	if not state or not torso then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "FacingAttachment"
	attachment.Parent = torso
	local align = Instance.new("AlignOrientation")
	align.Name = "Facing"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.MaxTorque = math.huge
	align.MaxAngularVelocity = 18 -- capped, so it can never snap round in one frame, and the body can still tumble a little
	align.Responsiveness = 5
	align.CFrame = torso.CFrame
	align.Parent = torso
	table.insert(state.Made, align)
	table.insert(state.Made, attachment)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.CollisionGroup = Ragdoll.GROUP -- ignores flying chair pieces

	-- Eases in over EASE seconds from however the body left the chair, instead of snapping round in
	-- the first frame. Lets go gently too.
	local EASE = 0.35
	local start = torso.CFrame.Rotation
	local launch = torso.AssemblyLinearVelocity
	local away = Vector3.new(launch.X, 0, launch.Z)
	away = if away.Magnitude > 1 then away.Unit else -torso.CFrame.LookVector
	local flail = {}
	for _, part in character:GetChildren() do
		if part:IsA("BasePart") and (part.Name:find("Arm") or part.Name:find("Leg") or part.Name == "Head") then
			table.insert(flail, { Part = part, Phase = math.random() * 6.28 })
		end
	end
	-- Loose joints for the flight; back to normal once it lands (or the ragdoll ends).
	local function joints(friction: number)
		for _, socket in state.Sockets do
			(socket :: BallSocketConstraint).MaxFrictionTorque = friction
		end
	end
	joints(AIR_FRICTION)
	local started = os.clock()
	local conn
	local function release()
		conn:Disconnect()
		joints(FRICTION)
		align.Responsiveness = 4 -- loosen its grip, then let go: the tumble carries on smoothly
		task.delay(0.15, function()
			align:Destroy()
		end)
	end
	conn = RunService.Heartbeat:Connect(function(dt)
		local elapsed = os.clock() - started
		if saved[character] ~= state or not align.Parent then
			conn:Disconnect()
			align:Destroy()
			return
		end
		local velocity = torso.AssemblyLinearVelocity
		local landing = elapsed > 0.25
			and velocity.Y <= 0
			and workspace:Raycast(torso.Position, Vector3.new(0, -4, 0), params)
		if elapsed > maxSeconds or landing then
			release() -- landed: tumble and skid naturally from here
			return
		end
		if velocity.Magnitude < 3 then
			return
		end
		local blend = math.clamp(elapsed / EASE, 0, 1)
		blend = blend * blend * (3 - 2 * blend) -- smoothstep
		align.Responsiveness = 5 + 10 * blend -- a soft pull toward the pose, not a rigid hold
		local flat = Vector3.new(velocity.X, 0, velocity.Z)
		if flat.Magnitude > 2 then
			away = flat.Unit -- the way it's being thrown (a wall can turn it)
		end
		-- Leaning back 35 degrees on the way up, onto its back (70) as it comes down.
		local fall = math.clamp(-velocity.Y / math.max(velocity.Magnitude, 1), 0, 1)
		local lean = math.rad(35 + 35 * fall)
		local up = Vector3.yAxis * math.cos(lean) + away * math.sin(lean)
		local chest = -away * math.cos(lean) + Vector3.yAxis * math.sin(lean)
		-- A slight sway so it doesn't fly like a board.
		local target = CFrame.lookAt(Vector3.zero, chest, up) * CFrame.Angles(0, 0, math.sin(elapsed * 5) * 0.2)
		align.CFrame = start:Lerp(target, blend)
		-- Limbs flail in the wind: each swings on its own beat, so the body flops instead of flying as a plank.
		for _, limb in flail do
			local p = limb.Phase
			limb.Part.AssemblyAngularVelocity += Vector3.new(
				math.sin(elapsed * 9 + p),
				math.cos(elapsed * 7 + p * 1.7),
				math.sin(elapsed * 8 + p * 2.3)
			) * (FLAIL * dt)
		end
	end)
end

-- Stiffen back up. Pass the owning player (nil for bots) to give physics ownership back.
function Ragdoll.stop(character: Model, player: Player?)
	local state = saved[character]
	if not state then
		return
	end
	saved[character] = nil
	if state.SeatWatch then
		state.SeatWatch:Disconnect()
	end
	if state.GroundWatch then
		state.GroundWatch:Disconnect()
	end
	for part, group in state.Groups do
		if part.Parent then
			part.CollisionGroup = group
		end
	end
	for part, physics in state.Physics do
		if part.Parent then
			part.CustomPhysicalProperties = if physics then physics else nil
		end
	end
	local rootPart = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if rootPart then
		rootPart.Massless = state.RootMassless
	end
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
