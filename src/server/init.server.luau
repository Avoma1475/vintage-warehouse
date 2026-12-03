-- Server entry point: one Station per table in Workspace.Map.Stations.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Station = require(script.Station)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local clouds = workspace.Terrain:FindFirstChildOfClass("Clouds") or Instance.new("Clouds")
clouds.Cover = 0.45
clouds.Density = 0.6
clouds.Parent = workspace.Terrain

local stations = {}
for _, model in workspace:WaitForChild("Map"):WaitForChild("Stations"):GetChildren() do
	if model:IsA("Model") then
		table.insert(stations, Station.new(model))
	end
end

-- Every trend submission (RPS throw or minigame score) comes through Choose; the station validates it.
Remotes.Choose.OnServerEvent:Connect(function(player, value)
	if type(value) ~= "string" and type(value) ~= "number" then
		return
	end
	for _, station in stations do
		if station:SetChoice(player, value) then
			return
		end
	end
end)

-- The attacker's aim (yaw, pitch in degrees) before the power meter.
Remotes.Aim.OnServerEvent:Connect(function(player, yaw, pitch)
	if type(yaw) ~= "number" or type(pitch) ~= "number" or yaw ~= yaw or pitch ~= pitch then
		return
	end
	for _, station in stations do
		if station:SetAim(player, yaw, pitch) then
			return
		end
	end
end)

require(script.GroundFx).start()
require(script.Craters).start()
require(script.Collateral).start(stations)
require(script.DevTest).start()
require(script.DevTools).start(stations)

print(`[TrendRoulette] server started with {#stations} tables`)
