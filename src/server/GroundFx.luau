-- Ragdoll slams: breaks walls on the server (VoxelBreak, so collisions match for everyone) and
-- relays the slam to every client, which builds the blood and ground damage itself (client
-- GoreFx). The cosmetic part is client-side so it can be detailed without loading the server.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ragdoll = require(script.Parent.Ragdoll)
local VoxelBreak = require(script.Parent.VoxelBreak)

local FxRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local GroundFx = {}

local function onSlam(character: Model, at: Vector3, normal: Vector3, speed: number, velocity: Vector3, part: Instance?)
	local wall = math.abs(normal.Y) < 0.6
	if wall and part and speed >= Config.Voxel.MinSpeed then
		VoxelBreak.hit(part, at, normal, math.clamp((speed - Config.Voxel.MinSpeed) / 110, 0, 1))
	end
	if speed >= Config.Gore.BloodMinSpeed then
		FxRemote:FireAllClients("Slam", character, at, normal, speed, velocity)
	end
end

function GroundFx.start()
	Ragdoll.Slam.Event:Connect(onSlam)
end

return GroundFx
