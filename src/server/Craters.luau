-- Bodies react to the craters they dig. The craters themselves are drawn on each client (GoreFx), so
-- the server keeps its own list of where they are (same size formula, same soil rule) and gives the
-- physics the matching reaction:
--   * Blow-out: a hard landing on soil digs a crater and the body bursts back up out of it, tumbling
--     forward. Its forward speed before impact is kept in full, so it carries on, not stops dead.
--   * Rim ramp: a body skidding or rolling through a crater is kicked up off the far rim, like hitting
--     a ramp. Again only the lift and tumble change; the forward speed is left alone.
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

type Crater = { Center: Vector3, Radius: number, Expires: number, Done: { [Model]: boolean }, Rim: { BasePart } }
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

-- Invisible collidable lip around a crater, so a body that lands back in it is held by the rim and lies
-- in the hole instead of skidding over the flat lawn. Ragdolls ignore it for a moment (the body that
-- dug the crater is still inside it), then it turns solid.
local RIM_SEGMENTS = 12
local function buildRim(center: Vector3, radius: number, k: number): { BasePart }
	local height = 0.7 + 0.9 * k
	local ringR = radius * 0.82
	local chord = 2 * ringR * math.tan(math.pi / RIM_SEGMENTS) * 1.15
	local parts = {}
	for i = 1, RIM_SEGMENTS do
		local angle = (i / RIM_SEGMENTS) * math.pi * 2
		local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
		local at = center + out * ringR + Vector3.yAxis * (height / 2 - 0.15)
		local part = Instance.new("Part")
		part.Name = "CraterRim"
		part.Anchored = true
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 1
		part.Size = Vector3.new(chord, height, 1)
		part.CFrame = CFrame.lookAt(at, at + out)
		part.CanCollide = false -- switched on below, once the body that dug the crater has left
		part.CollisionGroup = Ragdoll.RIM_GROUP
		part.Parent = workspace
		table.insert(parts, part)
	end
	task.delay(0.6, function()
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
	local k = math.clamp((speed - Config.Gore.BloodMinSpeed) / 130, 0, 1)
	local radius = (1.2 + 2.3 * k) * 1.3 -- out to the torn rim
	if not diggable(at, radius) then
		return
	end
	table.insert(craters, {
		Center = at,
		Radius = radius,
		Expires = os.clock() + Config.Gore.GougeSeconds,
		Done = { [character] = true }, -- it's already bursting out of this one
		Rim = buildRim(at, radius, k),
	})
	-- Blow-out: keep the forward speed, bounce up out of the hole, tumble over.
	local forward = flat(velocity)
	local up = math.clamp(speed * C.Bounce, C.MinUp, C.MaxUp)
	local out = forward + Vector3.yAxis * up
	Ragdoll.kick(character, out, roll(forward, C.Tumble * (0.6 + 0.4 * k)))
	-- Hold it on that line for a beat so limbs still dragging in the dirt can't bleed the speed off.
	Ragdoll.holdCourse(character, out, C.HoldSeconds)
end

-- Rim ramps: any limp body sliding outward across a crater's rim gets kicked up off it.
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
		if forward.Magnitude < C.RimMinSpeed then
			-- Slow and low inside a crater: it rolls down to the middle and lies there.
			for _, crater in craters do
				local toCenter = flat(crater.Center - torso.Position)
				local d = toCenter.Magnitude
				if
					d < crater.Radius * 0.8
					and d > 0.4
					and math.abs(torso.Position.Y - crater.Center.Y) < C.RimHeight
				then
					local motion = Ragdoll.velocityOf(character)
					if motion and motion.Y < 6 then
						Ragdoll.nudge(character, toCenter.Unit * C.SettlePull * math.min(d / crater.Radius, 1) * dt)
					end
					break
				end
			end
			continue
		end
		for _, crater in craters do
			if crater.Done[character] or math.abs(torso.Position.Y - crater.Center.Y) > C.RimHeight then
				continue
			end
			local fromCenter = flat(torso.Position - crater.Center)
			local d = fromCenter.Magnitude
			-- Climbing the far side: in the outer part of the crater and heading outward.
			if d < crater.Radius and d > crater.Radius * 0.55 and fromCenter:Dot(forward) > 0 then
				crater.Done[character] = true
				local lift = math.clamp(forward.Magnitude * C.RimLift, C.MinUp * 0.5, C.MaxUp * 0.8)
				local out = forward + Vector3.yAxis * math.max(velocity.Y, 0) + Vector3.yAxis * lift
				Ragdoll.kick(character, out, roll(forward, C.Tumble * 0.6))
				break
			end
		end
	end
end

function Craters.start()
	RunService.Heartbeat:Connect(step)
end

return Craters
