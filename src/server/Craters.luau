-- Bodies react to the craters they dig. The craters themselves are drawn on each client (GoreFx), so
-- the server keeps its own list of where they are (same size and shape formula, same soil rule) and
-- gives the physics the matching reaction:
--   * Small crater: the body stops in it and lies there. Its slide is killed on impact, a low invisible
--     lip round the rim (solid to limp bodies only) stops it skidding out, and a slow body is drawn
--     gently to the middle.
--   * Big crater: the body bursts back up out of it, tumbling forward, keeping its forward speed.
--   * Rim ramp: a body skidding fast through someone else's crater is kicked up off the far rim.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ragdoll = require(script.Parent.Ragdoll)

local Craters = {}

-- Ground that craters (matches GoreFx's "Soil").
local SOIL = {
	[Enum.Material.Grass] = true,
	[Enum.Material.Ground] = true,
	[Enum.Material.Mud] = true,
	[Enum.Material.Sand] = true,
	[Enum.Material.Snow] = true,
}

-- An ellipse on the ground: Axis (unit, flat) is the long direction, Major/Minor its half-lengths.
type Crater = {
	Center: Vector3,
	Axis: Vector3,
	Major: number,
	Minor: number,
	Expires: number,
	Done: { [Model]: boolean },
	Rim: { BasePart },
}
local craters: { Crater } = {}

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Include
local furnitureParams = OverlapParams.new()
furnitureParams.FilterType = Enum.RaycastFilterType.Include

local function torsoOf(character: Model): BasePart?
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	return if torso and torso:IsA("BasePart") then torso else nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Spin that rolls a body forward over `dir` (its top moving the way it travels).
local function roll(dir: Vector3, rate: number): Vector3
	return if dir.Magnitude > 0.01 then -dir.Unit:Cross(Vector3.yAxis) * rate else Vector3.zero
end

-- Where `p` sits in the crater: 0 at the middle, 1 on the rim (more outside it).
local function reach(crater: Crater, p: Vector3): number
	local offset = flat(p - crater.Center)
	local along = offset:Dot(crater.Axis)
	local across = (offset - crater.Axis * along).Magnitude
	return math.sqrt((along / crater.Major) ^ 2 + (across / crater.Minor) ^ 2)
end

-- Soil under `at`, and not right by a table or chair (GoreFx digs no crater there).
local function diggable(at: Vector3, radius: number): boolean
	local map = workspace:FindFirstChild("Map")
	if not map then
		return false
	end
	groundParams.FilterDescendantsInstances = { map, workspace.Terrain }
	local hit = workspace:Raycast(at + Vector3.yAxis * 1.5, Vector3.yAxis * -4, groundParams)
	if not hit or not SOIL[hit.Material] then
		return false
	end
	local stations = map:FindFirstChild("Stations")
	if stations then
		furnitureParams.FilterDescendantsInstances = { stations }
		if #workspace:GetPartBoundsInRadius(at, radius * 1.4, furnitureParams) > 0 then
			return false
		end
	end
	return true
end

-- Low invisible lip round the crater's rim, solid only to limp bodies (walking players never touch
-- it). It switches on a moment after the crater appears, once the body that dug it has settled or
-- burst out, so it never spawns inside a body.
local RIM_SEGMENTS = 16
local function buildRim(crater: Crater, height: number): { BasePart }
	local side = crater.Axis:Cross(Vector3.yAxis)
	local function point(i: number): Vector3
		local angle = (i / RIM_SEGMENTS) * math.pi * 2
		return crater.Center + crater.Axis * math.cos(angle) * crater.Major + side * math.sin(angle) * crater.Minor
	end
	local parts = {}
	for i = 0, RIM_SEGMENTS - 1 do
		local a, b = point(i), point(i + 1)
		local tangent = b - a
		local mid = (a + b) / 2
		local out = tangent.Unit:Cross(Vector3.yAxis)
		if out:Dot(flat(mid - crater.Center)) < 0 then
			out = -out
		end
		local at = mid + out * 0.25 + Vector3.yAxis * (height / 2 - 0.1)
		local part = Instance.new("Part")
		part.Name = "CraterRim"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = Vector3.new(tangent.Magnitude * 1.1, height, 0.5)
		part.CFrame = CFrame.lookAt(at, at + out)
		part.CollisionGroup = Ragdoll.RIM_GROUP
		part.Parent = workspace
		table.insert(parts, part)
	end
	task.delay(Config.Craters.RimDelay, function()
		for _, part in parts do
			if part.Parent then
				part.CanCollide = true
			end
		end
	end)
	return parts
end

-- A ragdoll slammed into the ground. Called by GroundFx for every slam on a floor-like surface.
function Craters.slam(character: Model, at: Vector3, speed: number, velocity: Vector3)
	local C = Config.Craters
	if speed < Config.Gore.TearMinSpeed then
		return -- too light to dig a crater (same threshold as GoreFx)
	end
	-- Same size and shape as GoreFx draws: radius from the speed, stretched and pushed along a skim.
	local k = math.clamp((speed - Config.Gore.BloodMinSpeed) / 130, 0, 1)
	local base = 1.8 + 3.2 * k -- matches GoreFx's crater
	local forward = flat(velocity)
	local into = math.max(-velocity.Y, 1)
	local shallow = math.clamp((forward.Magnitude / into - 0.5) / 2, 0, 1)
	local axis = if forward.Magnitude > 0.5 then forward.Unit else Vector3.xAxis
	local center = at + axis * base * 0.35 * shallow
	local radius = base * 1.3 -- out to the torn rim
	if not diggable(center, radius) then
		return
	end
	local crater: Crater = {
		Center = center,
		Axis = axis,
		Major = radius * (1 + shallow * 1.4),
		Minor = radius,
		Expires = os.clock() + Config.Gore.GougeSeconds,
		Done = { [character] = true }, -- its own crater never kicks it off the rim
		Rim = {},
	}
	crater.Rim = buildRim(crater, C.RimLip + C.RimLipGrow * k)
	table.insert(craters, crater)
	if k < C.BlowOutK then
		-- Small crater: the body stops dead in it and lies there.
		Ragdoll.releaseCourse(character)
		Ragdoll.kick(character, forward * C.SmallKeep, Vector3.zero)
		return
	end
	-- Big crater, blow-out: keep the forward speed, bounce up out of the hole, tumble over.
	local up = math.clamp(speed * C.Bounce, C.MinUp, C.MaxUp)
	local out = forward + Vector3.yAxis * up
	Ragdoll.kick(character, out, roll(forward, C.Tumble * (0.6 + 0.4 * k)))
	-- Hold it on that line for a beat so limbs still dragging in the dirt can't bleed the speed off.
	Ragdoll.holdCourse(character, out, C.HoldSeconds)
end

local function step(dt: number)
	local now = os.clock()
	for i = #craters, 1, -1 do
		if now > craters[i].Expires then
			for _, part in craters[i].Rim do
				part:Destroy()
			end
			table.remove(craters, i)
		end
	end
	if #craters == 0 then
		return
	end
	local C = Config.Craters
	for _, character in Ragdoll.active() do
		local torso = torsoOf(character)
		if not torso then
			continue
		end
		local velocity = Ragdoll.velocityOf(character) or torso.AssemblyLinearVelocity -- whole body, not the flailing torso
		local forward = flat(velocity)
		for _, crater in craters do
			if math.abs(torso.Position.Y - crater.Center.Y) > C.RimHeight then
				continue
			end
			local r = reach(crater, torso.Position)
			if r >= 1 then
				continue
			end
			if forward.Magnitude < C.RimMinSpeed then
				-- Slow inside a crater: it slides down to the middle and lies there.
				local toCenter = flat(crater.Center - torso.Position)
				if r > 0.15 and velocity.Y < 6 then
					Ragdoll.nudge(character, toCenter.Unit * C.SettlePull * r * dt)
				end
			elseif
				not crater.Done[character]
				and r > 0.55
				and flat(torso.Position - crater.Center):Dot(forward) > 0
			then
				-- Skidding fast across someone else's crater and climbing the far side: kicked off the rim.
				crater.Done[character] = true
				local lift = math.clamp(forward.Magnitude * C.RimLift, C.MinUp * 0.5, C.MaxUp * 0.8)
				local out = forward + Vector3.yAxis * math.max(velocity.Y, 0) + Vector3.yAxis * lift
				Ragdoll.kick(character, out, roll(forward, C.Tumble * 0.6))
			end
			break
		end
	end
end

function Craters.start()
	RunService.Heartbeat:Connect(step)
end

return Craters
