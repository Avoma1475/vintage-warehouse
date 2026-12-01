-- Server entry point: one Station per chair pair in Workspace.Map.Stations.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RPS = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RPS"))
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

Remotes.Choose.OnServerEvent:Connect(function(player, choice)
	if not RPS.isChoice(choice) then
		return
	end
	for _, station in stations do
		if station:SetChoice(player, choice) then
			return
		end
	end
end)

print(`[RockPaperScissors] server started with {#stations} stations`)
