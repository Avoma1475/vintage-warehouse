-- Studio-only helpers for local-server multiplayer tests (Test tab > Clients and Servers).
-- Does nothing in a live game. Settings live in Config.Dev.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local DevTest = {}

local seated: { [Player]: boolean } = {}

local function seatsFor(stationName: string): { Seat }?
	local station = workspace:WaitForChild("Map"):WaitForChild("Stations"):FindFirstChild(stationName)
	if not station then
		warn(`[DevTest] no station named {stationName}`)
		return nil
	end
	return {
		station:WaitForChild("ChairA"):WaitForChild("Seat") :: Seat,
		station:WaitForChild("ChairB"):WaitForChild("Seat") :: Seat,
	}
end

-- Seat the first two players (join order) once each, as soon as both have a character.
local function trySeat()
	local list = Players:GetPlayers()
	if #list < 2 then
		return
	end
	local seats = seatsFor(Config.Dev.AutoSeatStation)
	if not seats then
		return
	end
	for i = 1, 2 do
		local player = list[i]
		local seat = seats[i]
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not seated[player] and humanoid and humanoid.Health > 0 and not seat.Occupant and not humanoid.SeatPart then
			seated[player] = true
			character:PivotTo(seat.CFrame + Vector3.new(0, 3, 0))
			seat:Sit(humanoid)
		end
	end
end

function DevTest.start()
	if not RunService:IsStudio() then
		return
	end
	print(
		`[DevTest] Studio test mode: bots off with 2+ players = {Config.Dev.NoBotsWithPlayers}, auto-seat = {Config.Dev.AutoSeatStation}`
	)
	if not Config.Dev.AutoSeatStation then
		return
	end
	local function hook(player: Player)
		player.CharacterAdded:Connect(function(character)
			character:WaitForChild("Humanoid")
			task.wait(1) -- let the spawn settle before sitting
			trySeat()
		end)
	end
	Players.PlayerAdded:Connect(hook)
	for _, player in Players:GetPlayers() do
		hook(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		seated[player] = nil
	end)
	task.spawn(trySeat)
end

return DevTest
