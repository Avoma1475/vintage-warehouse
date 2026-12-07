-- Collateral knockdowns: a ragdoll flying fast enough knocks over whoever it crashes into.
--   * someone sitting at another table (or their chair): the table breaks that chair, knocks the
--     sitter down and puts both back afterwards (Station:KnockSeat), without ending their match
--   * someone standing: they go limp, then get put back on the spot where they were standing
-- Knocked bodies can knock others in turn, but each hit passes on only part of the speed, so a
-- chain dies out quickly. The flyer's own table is left alone (its chair is already smashed).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ragdoll = require(script.Parent.Ragdoll)

local MatchRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Match")

local Collateral = {}

local cooldown: { [Instance]: number } = setmetatable({}, { __mode = "k" }) :: any

local function ready(key: Instance): boolean
	local now = os.clock()
	if (cooldown[key] or 0) > now then
		return false
	end
	cooldown[key] = now + Config.Collateral.Seconds + 1
	return true
end

local function characterOf(part: Instance): (Model?, Humanoid?)
	local node = part.Parent
	while node and node ~= workspace do
		if node:IsA("Model") then
			local humanoid = node:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return node, humanoid
			end
		end
		node = node.Parent
	end
	return nil, nil
end

-- Someone on their feet: go limp, then stand back up where they were.
local function knockStanding(character: Model, humanoid: Humanoid, push: Vector3)
	local home = character:GetPivot()
	local player = Players:GetPlayerFromCharacter(character)
	local flat = Vector3.new(push.X, 0, push.Z)
	local away = if flat.Magnitude > 0.01 then flat.Unit else Vector3.xAxis
	Ragdoll.start(character, push, away:Cross(Vector3.yAxis) * -3)
	if player then
		MatchRemote:FireClient(player, "Ragdoll", { active = true })
	end
	task.delay(Config.Collateral.Seconds, function()
		if not Ragdoll.isRagdolled(character) then
			return -- something else already stood them up
		end
		Ragdoll.stop(character, player)
		if player then
			MatchRemote:FireClient(player, "Ragdoll", { active = false })
		end
		task.wait(0.35)
		if character.Parent and humanoid.Health > 0 and not humanoid.SeatPart then
			Ragdoll.unseat(character)
			character:PivotTo(home)
		end
	end)
end

function Collateral.start(stations: { any })
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	-- Querying as a ragdoll skips smashed chair pieces and wall debris (they don't collide with it).
	params.CollisionGroup = Ragdoll.GROUP

	local function stationOfSeat(part: Instance): (any, Seat?)
		for _, station in stations do
			local seat = station:SeatForPart(part)
			if seat then
				return station, seat
			end
		end
		return nil, nil
	end

	-- A body that crashes into someone stops dead in that same frame, so judge the crash by the
	-- faster of this frame's and the previous frame's velocity.
	local lastVelocity: { [Model]: Vector3 } = {}

	RunService.Heartbeat:Connect(function()
		local C = Config.Collateral
		local seen = lastVelocity
		lastVelocity = {} -- only bodies still limp this frame carry over
		for _, flyer in Ragdoll.active() do
			local torso = flyer:FindFirstChild("UpperTorso") :: BasePart?
			if not torso then
				continue
			end
			local velocity = torso.AssemblyLinearVelocity
			local previous = seen[flyer]
			lastVelocity[flyer] = velocity
			if previous and previous.Magnitude > velocity.Magnitude then
				velocity = previous
			end
			if velocity.Magnitude < C.MinSpeed then
				continue
			end
			local home = nil -- the flyer's own table, if it's playing at one
			for _, station in stations do
				if station:IsContestant(flyer) then
					home = station
				end
			end
			params.FilterDescendantsInstances = { flyer }
			local push = velocity * C.Push + Vector3.yAxis * C.Lift
			local touched = {}
			for _, partName in { "UpperTorso", "Head" } do
				local part = flyer:FindFirstChild(partName) :: BasePart?
				if part then
					for _, hit in workspace:GetPartBoundsInRadius(part.Position, C.Reach, params) do
						touched[hit] = true
					end
				end
			end
			for hit in touched do
				local character, humanoid = characterOf(hit)
				if character and humanoid then
					if humanoid.Health <= 0 or Ragdoll.isRagdolled(character) then
						continue
					end
					local station, seat = nil, nil
					if humanoid.SeatPart then
						station, seat = stationOfSeat(humanoid.SeatPart)
					end
					if station and seat then
						if station ~= home and ready(seat) then
							station:KnockSeat(seat, push)
						end
					elseif not (home and home:IsContestant(character)) and ready(character) then
						knockStanding(character, humanoid, push)
					end
				else
					local station, seat = stationOfSeat(hit)
					if station and seat and station ~= home and ready(seat) then
						station:KnockSeat(seat, push)
					end
				end
			end
		end
	end)
end

return Collateral
