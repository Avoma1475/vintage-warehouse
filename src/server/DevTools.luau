-- Dev panel backend (client: client/DevPanel). Only devs get the panel and only devs' requests count:
--   * anyone in a Studio playtest
--   * the game's owner (or, for a group game, group members ranked Config.Dev.GroupRank or higher)
--   * user ids listed in Config.Dev.Admins
-- Actions (over Remotes.Dev):
--   "Hello"                      -> replies "Access" with the trends and cutscenes to choose from
--   "ForceTrend", id | nil       every roulette spin on the server lands on that trend (nil = random)
--   "ViewCutscene", id, role     seats the dev across from a bot at the nearest empty table and plays
--                                the cutscene with the dev winning (role "win") or losing ("lose")
--   "InfiniteHits", on           matches never end (no match point): keep hitting to test destruction
-- Flight and noclip are client-only (client/DevPanel), so they need nothing here.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Trends = require(Shared.Trends)

local DevRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Dev")

local DevTools = {}

-- Read by Station when it spins the roulette.
DevTools.ForceTrend = nil :: string?
-- Read by Station: while on, nobody ever wins a match, so you can keep hitting.
DevTools.InfiniteHits = false

-- Every cutscene the panel can preview. Station:PreviewCutscene knows how to stage each id.
DevTools.Cutscenes = {
	{ Id = "FinalVictory", Name = "🏆 Final Victory" },
}

local devCache: { [Player]: boolean } = {}

-- Gets a dev out of whatever chair they're in so the preview can seat them at its table.
local function standUp(humanoid: Humanoid)
	local seat = humanoid.SeatPart
	if seat then
		for _, weld in seat:GetChildren() do
			if weld.Name == "SeatWeld" and weld:IsA("JointInstance") then
				weld:Destroy()
			end
		end
	end
	humanoid.Sit = false
end

function DevTools.isDev(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	local cached = devCache[player]
	if cached ~= nil then
		return cached
	end
	local dev = table.find(Config.Dev.Admins, player.UserId) ~= nil
	if not dev and game.CreatorType == Enum.CreatorType.User then
		dev = player.UserId == game.CreatorId
	elseif not dev and game.CreatorType == Enum.CreatorType.Group then
		local ok, rank = pcall(player.GetRankInGroup, player, game.CreatorId)
		dev = ok and rank >= Config.Dev.GroupRank
	end
	devCache[player] = dev
	return dev
end

local function cutscene(id: any): boolean
	for _, c in DevTools.Cutscenes do
		if c.Id == id then
			return true
		end
	end
	return false
end

local function tell(player: Player, message: string)
	DevRemote:FireClient(player, "Toast", message)
end

local function access(player: Player)
	local trends = {}
	for _, t in Trends.List do
		table.insert(trends, { Id = t.Id, Name = t.Name, Emoji = t.Emoji })
	end
	DevRemote:FireClient(player, "Access", {
		trends = trends,
		cutscenes = DevTools.Cutscenes,
		forced = DevTools.ForceTrend,
		infinite = DevTools.InfiniteHits,
	})
end

function DevTools.start(stations: { any })
	DevRemote.OnServerEvent:Connect(function(player, action, arg, role)
		if not DevTools.isDev(player) then
			return
		end
		if action == "Hello" then
			access(player)
		elseif action == "ForceTrend" then
			if arg ~= nil and (type(arg) ~= "string" or not Trends.get(arg)) then
				return
			end
			DevTools.ForceTrend = arg
			-- Every dev's panel shows the same server-wide setting.
			for _, p in Players:GetPlayers() do
				if DevTools.isDev(p) then
					DevRemote:FireClient(p, "Forced", arg)
				end
			end
			tell(player, if arg then `Every spin now lands on {Trends.get(arg).Name}` else "Roulette back to random")
		elseif action == "Knock" and RunService:IsStudio() then
			-- Studio-only test hook: knock the caller out of their chair as if another table's flying
			-- body hit them (Station:KnockSeat), to check the match pauses and they get reseated.
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local seat = humanoid and humanoid.SeatPart
			for _, station in stations do
				if seat and station:SeatForPart(seat) then
					local push = seat.CFrame.LookVector * 30 + Vector3.yAxis * 14
					station:KnockSeat(station:SeatForPart(seat), push)
				end
			end
		elseif action == "InfiniteHits" then
			DevTools.InfiniteHits = arg == true
			for _, p in Players:GetPlayers() do
				if DevTools.isDev(p) then
					DevRemote:FireClient(p, "Infinite", DevTools.InfiniteHits)
				end
			end
			tell(
				player,
				if DevTools.InfiniteHits then "Infinite hits: matches never end" else "Matches end normally again"
			)
		elseif action == "ViewCutscene" then
			if not cutscene(arg) or (role ~= "win" and role ~= "lose") then
				return
			end
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if not humanoid or humanoid.Health <= 0 then
				return
			end
			-- Not in the middle of a real match: the preview needs you in its chair.
			for _, station in stations do
				if station.Running and station.Contestants then
					for _, c in station.Contestants do
						if c.Player == player then
							tell(player, "Finish or leave your match first")
							return
						end
					end
				end
			end
			if humanoid.SeatPart then
				standUp(humanoid)
				task.wait(0.3) -- let the seat empty before looking for a free table
			end
			-- Nearest table with nobody sitting at it.
			local from = if character then character:GetPivot().Position else Vector3.zero
			local best, bestDistance = nil, math.huge
			for _, station in stations do
				if station:CanPreview() then
					local d = (station.Model:GetPivot().Position - from).Magnitude
					if d < bestDistance then
						best, bestDistance = station, d
					end
				end
			end
			if not best then
				tell(player, "No empty table free for the preview")
				return
			end
			tell(player, "Playing cutscene at the nearest empty table...")
			task.spawn(best.PreviewCutscene, best, arg, player, role)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		devCache[player] = nil
	end)
end

return DevTools
