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
			if VoxelBreak.punch(part, at, normal, strength, velocity) then
				Ragdoll.holdCourse(character, velocity * V.PunchKeep, V.HoldSeconds)
				FxRemote:FireAllClients("Break", character, at, kind, strength, true, normal, velocity, color)
			end
		elseif speed >= V.MinSpeed then
			if VoxelBreak.hit(part, at, normal, strength, velocity) then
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
	if VoxelBreak.punch(part, at, normal, strength, velocity) then
		FxRemote:FireAllClients("Break", character, at, kind, strength, true, normal, velocity, color)
		Ragdoll.holdCourse(character, velocity * (if glass then V.GlassKeep else V.PunchKeep), V.HoldSeconds)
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
