-- Ragdoll slams: breaks walls on the server (VoxelBreak, so collisions match for everyone) and
-- relays the slam to every client, which builds the blood and ground damage itself (client
-- GoreFx). The cosmetic part is client-side so it can be detailed without loading the server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Craters = require(script.Parent.Craters)
local Ragdoll = require(script.Parent.Ragdoll)
local VoxelBreak = require(script.Parent.VoxelBreak)

local FxRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local GroundFx = {}

-- The body's head-to-feet axis right now (the hole it smashes takes this shape).
local function bodyAxis(character: Model): Vector3?
	local torso = character:FindFirstChild("UpperTorso")
	return if torso and torso:IsA("BasePart") then torso.CFrame.UpVector else nil
end

-- The shockwave of a smash-through shoves loose debris already lying around (earlier rubble, chair
-- pieces) away from the hole, so the scene reacts instead of just adding more on top. Bodies and
-- anything anchored are left alone.
local SCATTER_RADIUS = 12
local function scatter(character: Model, at: Vector3, strength: number)
	for _, part in workspace:GetPartBoundsInRadius(at, SCATTER_RADIUS) do
		if part.Anchored or part:IsDescendantOf(character) then
			continue
		end
		local model = part:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then
			continue -- someone's body: Collateral decides who gets knocked over
		end
		local away = part.Position - at
		local d = away.Magnitude
		local push = (10 + 16 * strength) * (1 - d / SCATTER_RADIUS)
		if push > 0 then
			part.AssemblyLinearVelocity += (if d > 0.1 then away.Unit else Vector3.yAxis) * push + Vector3.yAxis * push * 0.4
		end
	end
end

local function isGlass(part: Instance): boolean
	return part:IsA("BasePart") and (part.Material == Enum.Material.Glass or part.Material == Enum.Material.Ice)
end

-- A breaching body (LAUNCH/MAX hit) smashes through anything at or above Breach.MinSpeed.
local function breaches(character: Model, speed: number): number?
	local power = Ragdoll.breach(character)
	if power and speed >= Config.Breach.MinSpeed then
		return power
	end
	return nil
end

-- Share of its speed a body keeps after smashing through `part`.
local function keepFor(part: Instance, power: number?): number
	local V = Config.Voxel
	local keep = if isGlass(part) then V.GlassKeep else V.PunchKeep
	if power then
		local B = Config.Breach
		keep = math.max(keep, B.MinKeep + (B.MaxKeep - B.MinKeep) * power)
	end
	return keep
end

-- Something a breaching body can't break (a sign, a round post, a decal wall): it passes straight
-- through for a moment instead. Never the tables (their chairs get knocked by flying bodies) or the ground.
-- (Rubble needs nothing here: breaching bodies are in Ragdoll.BREACH_GROUP, which ignores it.)
local passing: { [BasePart]: boolean } = {}
local function passThrough(part: Instance)
	if passing[part] then
		return true -- already letting bodies through
	end
	local map = workspace:FindFirstChild("Map")
	if not part:IsA("BasePart") or not map or not part:IsDescendantOf(map) then
		return false
	end
	local stations = map:FindFirstChild("Stations")
	if part.Name == "Lawn" or (stations and part:IsDescendantOf(stations)) then
		return false
	end
	local group = part.CollisionGroup
	passing[part] = true
	part.CollisionGroup = Ragdoll.PASS_GROUP
	task.delay(Config.Breach.PassSeconds, function()
		passing[part] = nil
		if part.Parent then
			part.CollisionGroup = group
		end
	end)
	return true
end

-- Smash through `part` (or pass through it when it can't break). True if the body goes on.
-- `chained` (the look-ahead path) carries on from the course it's already held on, so walls in a row
-- each take the same clean share off.
local function goThrough(
	character: Model,
	part: Instance,
	at: Vector3,
	normal: Vector3,
	strength: number,
	velocity: Vector3,
	power: number?,
	chained: boolean?
): boolean
	local kind = VoxelBreak.kindOf(part)
	local color = if part:IsA("BasePart") then part.Color else nil
	local broke, mix = VoxelBreak.punch(part, at, normal, strength, velocity, bodyAxis(character))
	if not broke and not (power and passThrough(part)) then
		return false
	end
	local hold = if power then Config.Breach.HoldSeconds else Config.Voxel.HoldSeconds
	if chained then
		Ragdoll.carryThrough(character, keepFor(part, power), hold)
	else
		Ragdoll.holdCourse(character, velocity * keepFor(part, power), hold)
	end
	if broke then
		scatter(character, at, strength)
		FxRemote:FireAllClients("Break", character, at, kind, strength, true, normal, velocity, color, mix)
	end
	return true
end

local function onSlam(character: Model, at: Vector3, normal: Vector3, speed: number, velocity: Vector3, part: Instance?)
	local V = Config.Voxel
	local wall = math.abs(normal.Y) < 0.6
	-- Walls and ceilings break; floors don't (they get craters and scuffs instead).
	if normal.Y < 0.6 and part and speed >= math.min(V.MinSpeed, V.GlassPunchSpeed, Config.Breach.MinSpeed) then
		local strength = math.clamp((speed - V.MinSpeed) / 110, 0, 1)
		local glass = isGlass(part)
		local power = breaches(character, speed)
		-- Hard enough (or it's only glass, or a breaching hit): straight through, and the body keeps
		-- flying into the room.
		if power or speed >= V.PunchSpeed or (glass and speed >= V.GlassPunchSpeed) then
			goThrough(character, part, at, normal, math.max(strength, power or 0), velocity, power)
		elseif speed >= V.MinSpeed then
			local color = if part:IsA("BasePart") then part.Color else nil
			if VoxelBreak.dent(part, at, normal, strength, velocity) then
				FxRemote:FireAllClients("Break", character, at, VoxelBreak.kindOf(part), strength, false, normal, velocity, color)
			end
		end
	end
	if speed >= Config.Gore.BloodMinSpeed then
		FxRemote:FireAllClients("Slam", character, at, normal, speed, velocity)
	end
	if not wall and normal.Y > 0 then
		-- After the clients hear about the slam (they draw the crater from the impact velocity).
		Craters.slam(character, at, speed, velocity)
	end
end

-- A fast body is about to reach a wall: if it's hard enough to go through, smash the hole open before
-- contact so it flies straight through like an anime fight scene, barely slowing down.
local function onApproach(
	character: Model,
	at: Vector3,
	normal: Vector3,
	speed: number,
	velocity: Vector3,
	part: Instance?
)
	local V = Config.Voxel
	if not part then
		return
	end
	local glass = isGlass(part)
	local power = breaches(character, speed)
	if not power and speed < V.PunchSpeed and not (glass and speed >= V.GlassPunchSpeed) then
		Ragdoll.releaseCourse(character) -- this wall will stop it: don't force it into the wall
		return -- not hard enough: it'll hit the wall and dent it (handled by the slam)
	end
	local strength = math.max(math.clamp((speed - V.MinSpeed) / 110, 0, 1), power or 0)
	if goThrough(character, part, at, normal, strength, velocity, power, true) then
		FxRemote:FireAllClients("Breakthrough", character, at, normal, velocity, strength)
		if speed >= Config.Gore.BloodMinSpeed then
			-- Just a mist of blood: the hole leaves nothing to splat on, and no extra debris.
			FxRemote:FireAllClients("Slam", character, at, normal, speed, velocity, true)
		end
	end
end

function GroundFx.start()
	Ragdoll.Slam.Event:Connect(onSlam)
	Ragdoll.Approach.Event:Connect(onApproach)
end

return GroundFx
