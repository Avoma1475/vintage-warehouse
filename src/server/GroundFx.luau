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

local function onSlam(character: Model, at: Vector3, normal: Vector3, speed: number, velocity: Vector3, part: Instance?)
	local V = Config.Voxel
	local wall = math.abs(normal.Y) < 0.6
	if wall and part and speed >= math.min(V.MinSpeed, V.GlassPunchSpeed) then
		local strength = math.clamp((speed - V.MinSpeed) / 110, 0, 1)
		local glass = part:IsA("BasePart")
			and (part.Material == Enum.Material.Glass or part.Material == Enum.Material.Ice)
		-- Hard enough (or it's only glass): straight through, and the body keeps flying into the room.
		local kind = VoxelBreak.kindOf(part)
		local color = if part:IsA("BasePart") then part.Color else nil
		if speed >= V.PunchSpeed or (glass and speed >= V.GlassPunchSpeed) then
			local broke, mix = VoxelBreak.punch(part, at, normal, strength, velocity, bodyAxis(character))
			if broke then
				scatter(character, at, strength)
				Ragdoll.holdCourse(character, velocity * V.PunchKeep, V.HoldSeconds)
				FxRemote:FireAllClients("Break", character, at, kind, strength, true, normal, velocity, color, mix)
			end
		elseif speed >= V.MinSpeed then
			if VoxelBreak.dent(part, at, normal, strength, velocity) then
				FxRemote:FireAllClients("Break", character, at, kind, strength, false, normal, velocity, color)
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
	local glass = part:IsA("BasePart") and (part.Material == Enum.Material.Glass or part.Material == Enum.Material.Ice)
	if speed < V.PunchSpeed and not (glass and speed >= V.GlassPunchSpeed) then
		Ragdoll.releaseCourse(character) -- this wall will stop it: don't force it into the wall
		return -- not hard enough: it'll hit the wall and dent it (handled by the slam)
	end
	local strength = math.clamp((speed - V.MinSpeed) / 110, 0, 1)
	local kind = VoxelBreak.kindOf(part)
	local color = if part:IsA("BasePart") then part.Color else nil
	local broke, mix = VoxelBreak.punch(part, at, normal, strength, velocity, bodyAxis(character))
	if broke then
		scatter(character, at, strength)
		FxRemote:FireAllClients("Break", character, at, kind, strength, true, normal, velocity, color, mix)
		Ragdoll.carryThrough(character, if glass then V.GlassKeep else V.PunchKeep, V.HoldSeconds)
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
