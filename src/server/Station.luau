-- One table with a chair pair: seating, bot fallback and the match state machine.
-- Each round: the trend roulette spins, both players play the trend it lands on, the winner pans the loser.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Trends = require(Shared.Trends)
local HitPower = require(Shared.HitPower)
local Npc = require(script.Parent.Npc)
local Ragdoll = require(script.Parent.Ragdoll)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote: RemoteEvent = Remotes.Match
local FxRemote: RemoteEvent = Remotes.Fx

type Contestant = {
	Humanoid: Humanoid,
	Character: Model,
	Player: Player?,
	Seat: Seat,
	Name: string,
	Hits: number,
	Opponent: Contestant?,
	BaseC0: CFrame?,
	Angle: number,
}

local Station = {}
Station.__index = Station

local function makeContestant(seat: Seat): Contestant?
	local humanoid = seat.Occupant
	if not humanoid then
		return nil
	end
	local character = humanoid.Parent :: Model
	local player = Players:GetPlayerFromCharacter(character)
	return {
		Humanoid = humanoid,
		Character = character,
		Player = player,
		Seat = seat,
		Name = if player then player.DisplayName else character.Name,
		Hits = 0,
		Opponent = nil,
		BaseC0 = nil,
		Angle = 0,
	}
end

local NAVY = Color3.fromRGB(28, 30, 58)
local TITLE = Font.fromEnum(Enum.Font.LuckiestGuy)
local BODY = Font.fromEnum(Enum.Font.FredokaOne)

local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function stroke(thickness: number, color: Color3?, border: boolean?): UIStroke
	return make("UIStroke", {
		Thickness = thickness,
		Color = color or NAVY,
		LineJoinMode = Enum.LineJoinMode.Round,
		ApplyStrokeMode = if border then Enum.ApplyStrokeMode.Border else Enum.ApplyStrokeMode.Contextual,
	})
end

local function pips(hits: number): string
	return string.rep("●", hits) .. string.rep("○", math.max(Config.HitsToWin - hits, 0))
end

function Station.new(model: Model)
	local self = setmetatable({}, Station)
	self.Model = model
	self.Seats = {
		(model:WaitForChild("ChairA") :: Model):WaitForChild("Seat") :: Seat,
		(model:WaitForChild("ChairB") :: Model):WaitForChild("Seat") :: Seat,
	}
	self.Pan = model:WaitForChild("Pan") :: Model
	self.PanHome = self.Pan:GetPivot()
	self.Running = false
	self.Aborted = false
	self.NpcToken = 0
	self.Npc = nil :: Model?
	self.Contestants = nil :: { Contestant }?
	self.Choices = {} :: { [Contestant]: any }
	self.ChoosingOpen = false
	self.TrendId = nil :: string?
	self.TrendData = {} :: { [string]: any }
	self.LastTrend = nil :: string?
	self.PlayStarted = 0
	-- Power meter: only the round winner's tap counts while it's open.
	self.MeterOpen = false
	self.MeterAttacker = nil :: Contestant?
	self.MeterPower = nil :: number?
	-- Contestants allowed out of their chair mid-match (ragdolled), so it doesn't count as leaving.
	self.Unseated = {} :: { [Contestant]: boolean }

	self:BuildBoard()
	for _, seat in self.Seats do
		self:AddSitPrompt(seat)
		seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			self:OnSeatsChanged()
		end)
	end
	self:OnSeatsChanged()
	return self
end

-- Scoreboard floating above the chairs ------------------------------------------------

function Station:BuildBoard()
	local anchor = self.Model:WaitForChild("BoardAnchor") :: BasePart
	local gui = make("BillboardGui", {
		Name = "Scoreboard",
		Size = UDim2.fromScale(8.5, 3),
		MaxDistance = 75,
		LightInfluence = 0,
		StudsOffset = Vector3.new(0, 3.5, 0), -- clear of the bubbles over players' heads
		Adornee = anchor,
	})
	-- Chunky white sign with a darker base, like the HUD cards.
	make("Frame", {
		Size = UDim2.new(1, 0, 0.62, 0),
		Position = UDim2.fromScale(0, 0.06),
		BackgroundColor3 = Color3.fromRGB(150, 156, 190),
		Parent = gui,
	}, { make("UICorner", { CornerRadius = UDim.new(0.3, 0) }), stroke(3, nil, true) })
	local face = make("Frame", {
		Size = UDim2.new(1, 0, 0.62, 0),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Parent = gui,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0.3, 0) }),
		stroke(3, nil, true),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(222, 226, 245)) }),
	})
	self.BoardTitle = make("TextLabel", {
		Size = UDim2.fromScale(0.92, 0.8),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		TextScaled = true,
		FontFace = TITLE,
		TextColor3 = NAVY,
		Text = "",
		Parent = face,
	})
	local pill = make("Frame", {
		Size = UDim2.fromScale(0.78, 0.3),
		Position = UDim2.fromScale(0.5, 0.68),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = Color3.fromRGB(255, 196, 54),
		Parent = gui,
	}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }), stroke(3, nil, true) })
	self.BoardStatus = make("TextLabel", {
		Size = UDim2.fromScale(0.9, 0.78),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		TextScaled = true,
		FontFace = BODY,
		TextColor3 = NAVY,
		Text = "",
		Parent = pill,
	})
	gui.Parent = anchor
end

function Station:SetBoard(title: string, status: string)
	self.BoardTitle.Text = title
	self.BoardStatus.Text = status
end

function Station:ScoreLine(): string
	local c = self.Contestants
	if not c then
		return ""
	end
	return `{pips(c[1].Hits)}   {c[1].Hits} - {c[2].Hits}   {pips(c[2].Hits)}`
end

function Station:UpdateScoreBoard()
	local c = self.Contestants
	if not c then
		return
	end
	self:SetBoard(`{c[1].Name}  VS  {c[2].Name}`, self:ScoreLine())
end

function Station:AddSitPrompt(seat: Seat)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Sit"
	prompt.ObjectText = "Trend Roulette"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt.Parent = seat
	prompt.Triggered:Connect(function(player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 and not seat.Occupant and not humanoid.SeatPart then
			seat:Sit(humanoid)
		end
	end)
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		prompt.Enabled = seat.Occupant == nil
	end)
end

-- Seating and bots ---------------------------------------------------------------------

function Station:OnSeatsChanged()
	if self.Running then
		for _, c in self.Contestants or {} do
			if c.Seat.Occupant ~= c.Humanoid and not self.Unseated[c] then
				self.Aborted = true
			end
		end
		return
	end

	local a, b = self.Seats[1].Occupant, self.Seats[2].Occupant
	if a and b then
		self.NpcToken += 1
		task.spawn(function()
			self:RunMatch()
		end)
	elseif a or b then
		local humanoid = a or b
		if self.Npc and humanoid.Parent == self.Npc then
			self:RemoveNpc()
			return
		end
		self:ScheduleNpc()
	else
		self.NpcToken += 1
		self:RemoveNpc()
		self:SetBoard("TREND ROULETTE", "Sit down to play!")
	end
end

function Station:ScheduleNpc()
	self.NpcToken += 1
	local token = self.NpcToken
	local function botsBlocked(): boolean
		return RunService:IsStudio() and Config.Dev.NoBotsWithPlayers and #Players:GetPlayers() > 1
	end
	if botsBlocked() then
		self:SetBoard("WAITING FOR A RIVAL", "Sit across to play!")
		return
	end
	task.spawn(function()
		for remaining = Config.NpcWaitSeconds, 1, -1 do
			if self.NpcToken ~= token then
				return
			end
			if botsBlocked() then
				self:SetBoard("WAITING FOR A RIVAL", "Sit across to play!")
				return
			end
			self:SetBoard("WAITING FOR A RIVAL", `A bot sits down in {remaining}`)
			for _, seat in self.Seats do
				local occupant = seat.Occupant
				local player = occupant and Players:GetPlayerFromCharacter(occupant.Parent)
				if player then
					MatchRemote:FireClient(player, "Waiting", { seconds = remaining })
				end
			end
			task.wait(1)
		end
		if self.NpcToken ~= token or self.Running then
			return
		end
		local empty: Seat? = nil
		for _, seat in self.Seats do
			if not seat.Occupant then
				empty = seat
			end
		end
		if not empty then
			return
		end
		local rig, humanoid = Npc.create()
		if not rig or not humanoid or self.NpcToken ~= token or empty.Occupant then
			if rig then
				rig:Destroy()
			end
			return
		end
		self.Npc = rig
		Npc.sit(rig, humanoid, empty)
	end)
end

function Station:RemoveNpc()
	local npc = self.Npc
	self.Npc = nil
	if npc then
		npc:Destroy()
	end
end

-- Match --------------------------------------------------------------------------------

function Station:Send(c: Contestant, kind: string, data: { [string]: any })
	if c.Player then
		MatchRemote:FireClient(c.Player, kind, data)
	end
end

function Station:Characters(): { Model }
	local list = {}
	for _, c in self.Contestants or {} do
		table.insert(list, c.Character)
	end
	return list
end

-- Waits, returning false as soon as the match is aborted.
function Station:Wait(seconds: number): boolean
	local elapsed = 0
	while elapsed < seconds do
		elapsed += task.wait()
		if self.Aborted then
			return false
		end
	end
	return true
end

-- A player's submission for the current trend. RPS throws can change until time's up; every other
-- trend takes the first valid score. Returns true if the player belongs to this station.
function Station:SetChoice(player: Player, value: any): boolean
	if not self.Running or not self.Contestants then
		return false
	end
	for _, c in self.Contestants do
		if c.Player == player then
			if self.MeterOpen and self.MeterAttacker == c then
				if type(value) == "number" and value == value and self.MeterPower == nil then
					self.MeterPower = math.clamp(value, 0, 1)
				end
				return true
			end
			if self.ChoosingOpen and self.TrendId then
				local clean = Trends.sanitize(self.TrendId, value, self.TrendData, os.clock() - self.PlayStarted)
				if clean ~= nil and (self.TrendId == "RPS" or self.Choices[c] == nil) then
					self.Choices[c] = clean
				end
			end
			return true
		end
	end
	return false
end

function Station:GivePan(c: Contestant)
	local hand = c.Character:FindFirstChild("RightHand") or c.Character:FindFirstChild("Right Arm")
	local base = self.Pan.PrimaryPart
	if not hand or not base then
		return
	end
	for _, part in self.Pan:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = false
			part.CanCollide = false
			part.Massless = true
		end
	end
	local weld = base:FindFirstChild("HandWeld") :: Weld? or Instance.new("Weld")
	weld.Name = "HandWeld"
	weld.Part0 = hand :: BasePart
	weld.Part1 = base
	weld.C0 = Config.PanGrip
	weld.C1 = CFrame.identity
	weld.Parent = base
end

function Station:ReturnPan()
	local base = self.Pan.PrimaryPart
	local weld = base and base:FindFirstChild("HandWeld")
	if weld then
		weld:Destroy()
	end
	for _, part in self.Pan:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end
	self.Pan:PivotTo(self.PanHome)
end

-- Swivels a seated contestant to `degrees` away from facing their opponent.
function Station:Turn(c: Contestant, degrees: number, seconds: number): boolean
	local weld = c.Seat:FindFirstChild("SeatWeld") :: Weld?
	if not weld then
		return false
	end
	c.BaseC0 = c.BaseC0 or weld.C0
	local from, to = c.Angle, degrees
	local elapsed = 0
	while elapsed < seconds do
		elapsed += task.wait()
		if self.Aborted or not weld.Parent then
			return false
		end
		local alpha = math.min(elapsed / seconds, 1)
		alpha = 1 - (1 - alpha) ^ 2
		c.Angle = from + (to - from) * alpha
		-- Rotate about the seat's own up axis (SeatWeld.C0 carries a tilted rotation).
		weld.C0 = CFrame.Angles(0, math.rad(c.Angle), 0) * (c.BaseC0 :: CFrame)
	end
	return true
end

function Station:ResetTurns()
	for _, c in self.Contestants or {} do
		local weld = c.Seat:FindFirstChild("SeatWeld") :: Weld?
		if weld and c.BaseC0 and weld.Part1 and weld.Part1.Parent == c.Character then
			weld.C0 = c.BaseC0
		end
		c.Angle = 0
	end
end

-- Puts a contestant back in their chair after a ragdoll. Returns false if they're gone.
function Station:Reseat(c: Contestant): boolean
	local humanoid = c.Humanoid
	if not humanoid.Parent or humanoid.Health <= 0 or not c.Character.Parent then
		return false
	end
	if c.Seat.Occupant and c.Seat.Occupant ~= humanoid then
		return false
	end
	c.Character:PivotTo(c.Seat.CFrame + Vector3.new(0, 3, 0))
	local started = os.clock()
	while c.Seat.Occupant ~= humanoid and os.clock() - started < 1.5 do
		if c.Seat.Occupant == nil then
			c.Seat:Sit(humanoid)
		end
		task.wait(0.05)
	end
	-- New SeatWeld, so forget the old swivel base.
	c.BaseC0 = nil
	c.Angle = 0
	return c.Seat.Occupant == humanoid
end

-- Waits for the attacker's meter tap (or picks one for a bot). Returns nil if the match aborted.
function Station:ReadPower(winner: Contestant): number?
	if not winner.Player then
		if not self:Wait(Config.Meter.BotThinkSeconds) then
			return nil
		end
		return HitPower.bot()
	end
	self.MeterPower = nil
	self.MeterAttacker = winner
	self.MeterOpen = true
	self:Send(winner, "Meter", { seconds = Config.Meter.Seconds })
	local deadline = os.clock() + Config.Meter.Seconds + 0.75
	while self.MeterPower == nil and os.clock() < deadline do
		if not self:Wait(0.03) then
			self.MeterOpen = false
			return nil
		end
	end
	self.MeterOpen = false
	self.MeterAttacker = nil
	return self.MeterPower or 0.05 -- never tapped = whiff
end

-- One pan swing. Returns (ok, scored): ok is false if the match aborted; a whiff doesn't score.
function Station:DoHit(winner: Contestant, loser: Contestant): (boolean, boolean)
	self:GivePan(winner)
	for _, c in { winner, loser } do
		self:Send(c, "Hit", {
			role = if c == winner then "attacker" else "victim",
			attacker = winner.Character,
			victim = loser.Character,
		})
	end
	if not self:Turn(loser, Config.TurnDegrees, Config.TurnSeconds) then
		return false, false
	end

	local power = self:ReadPower(winner)
	if not power then
		return false, false
	end
	local tier = HitPower.tier(power)
	local tuning = Config.HitTiers[tier.Id]
	for _, c in { winner, loser } do
		self:Send(c, "Power", { power = power, tier = tier.Id, attacker = c == winner })
	end

	FxRemote:FireAllClients("Swing", winner.Character, loser.Character, tuning.Windup, tuning.Swing, tier.Id)
	if not self:Wait(tuning.Windup + tuning.Swing) then
		return false, false
	end

	if tier.Id == "Bad" then
		FxRemote:FireAllClients("Whiff", loser.Character, winner.Character)
		if not self:Wait(tuning.After) or not self:Turn(loser, 0, Config.TurnSeconds) then
			return false, false
		end
		self:ReturnPan()
		return true, false
	end

	FxRemote:FireAllClients("Impact", loser.Character, winner.Character, tier.Id)
	if not self:Wait(tuning.HitStop) then
		return false, false
	end

	if tuning.Ragdoll then
		local from = winner.Character:GetPivot().Position
		local to = loser.Character:GetPivot().Position
		local away = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
		away = if away.Magnitude > 0.01 then away.Unit else Vector3.xAxis
		local velocity, spin
		if tier.Id == "Launch" then
			local k = math.clamp((power - 0.75) / 0.25, 0, 1)
			local s = Config.LaunchSpeed
			velocity = away * (s.MinOut + (s.MaxOut - s.MinOut) * k) + Vector3.yAxis * (s.MinUp + (s.MaxUp - s.MinUp) * k)
			spin = away:Cross(Vector3.yAxis) * -(8 + 6 * k)
		else
			-- Crumple forward out of the chair.
			velocity = away * 9 + Vector3.yAxis * 4
			spin = away:Cross(Vector3.yAxis) * -3
		end
		self.Unseated[loser] = true
		Ragdoll.start(loser.Character, velocity, spin)
		local waited = self:Wait(tuning.Ragdoll)
		Ragdoll.stop(loser.Character, loser.Player)
		task.wait(0.1)
		local reseated = self:Reseat(loser)
		self.Unseated[loser] = nil
		if not waited then
			return false, false
		end
		if not reseated then
			self.Aborted = true
			return false, false
		end
		FxRemote:FireAllClients("Rest", { loser.Character })
		if not self:Wait(tuning.After) then
			return false, false
		end
	else
		if not self:Wait(tuning.After) or not self:Turn(loser, 0, Config.TurnSeconds) then
			return false, false
		end
	end
	-- Pan goes back between the chairs; the next round's winner grabs it again.
	self:ReturnPan()
	return true, true
end

function Station:PlayRounds(): Contestant?
	local contestants = self.Contestants :: { Contestant }
	while true do
		if not self:Wait(Config.RoundGapSeconds) then
			return nil
		end

		-- Spin the roulette.
		local trend = Trends.pick(self.LastTrend)
		self.LastTrend = trend.Id
		self.TrendId = trend.Id
		self.TrendData = Trends.setup(trend.Id)
		table.clear(self.Choices)
		self:SetBoard("🎰 TREND ROULETTE", "Spinning...")
		FxRemote:FireAllClients("Think", self:Characters(), "🎰", Color3.fromRGB(150, 96, 255))
		for _, c in contestants do
			self:Send(c, "Spin", { trend = trend.Id, seconds = Config.SpinSeconds })
		end
		if not self:Wait(Config.SpinSeconds) then
			return nil
		end
		self:SetBoard(`{trend.Emoji} {string.upper(trend.Name)}`, self:ScoreLine())

		-- Play it.
		local seconds = Trends.seconds(trend.Id, self.TrendData)
		self.PlayStarted = os.clock()
		self.ChoosingOpen = true
		if trend.Id == "RPS" then
			FxRemote:FireAllClients("Pump", self:Characters(), Config.BeatSeconds)
			for _, c in contestants do
				self:Send(c, "Choose", { beat = Config.BeatSeconds })
			end
			if not self:Wait(seconds) then
				return nil
			end
		else
			FxRemote:FireAllClients("Think", self:Characters(), trend.Emoji, trend.Color)
			for _, c in contestants do
				self:Send(c, "Play", { trend = trend.Id, data = self.TrendData, seconds = seconds })
			end
			-- Done as soon as every real player has submitted, or when time (plus grace) runs out.
			local deadline = os.clock() + seconds + Config.SubmitGraceSeconds
			while os.clock() < deadline do
				local waiting = false
				for _, c in contestants do
					if c.Player and self.Choices[c] == nil then
						waiting = true
					end
				end
				if not waiting then
					break
				end
				if not self:Wait(0.05) then
					return nil
				end
			end
		end
		self.ChoosingOpen = false

		for _, c in contestants do
			if self.Choices[c] == nil then
				self.Choices[c] = if c.Player then Trends.worst(trend.Id) else Trends.bot(trend.Id, self.TrendData)
			end
		end
		local result = Trends.resolve(trend.Id, self.Choices[contestants[1]], self.Choices[contestants[2]])
		local shown = {}
		for i, c in contestants do
			local outcome = if result == 0 then "Tie" elseif result == i then "Win" else "Lose"
			shown[i] = Trends.display(trend.Id, self.Choices[c], outcome)
		end
		FxRemote:FireAllClients("Reveal", self:Characters(), shown)
		for i, c in contestants do
			local outcome = if result == 0 then "tie" elseif result == i then "win" else "lose"
			self:Send(c, "Reveal", {
				trend = trend.Id,
				mine = shown[i],
				theirs = shown[3 - i],
				outcome = outcome,
			})
		end
		if not self:Wait(Config.RevealSeconds) then
			return nil
		end
		FxRemote:FireAllClients("Rest", self:Characters())

		if result ~= 0 then
			local winner = contestants[result]
			local loser = winner.Opponent :: Contestant
			local ok, scored = self:DoHit(winner, loser)
			if not ok then
				return nil
			end
			if scored then
				winner.Hits += 1
				self:UpdateScoreBoard()
				for _, c in contestants do
					self:Send(c, "Score", { me = c.Hits, them = (c.Opponent :: Contestant).Hits })
				end
				if winner.Hits >= Config.HitsToWin then
					return winner
				end
			end
		end
	end
end

function Station:RunMatch()
	local a, b = makeContestant(self.Seats[1]), makeContestant(self.Seats[2])
	if not a or not b then
		return
	end
	self.Running = true
	self.Aborted = false
	table.clear(self.Unseated)
	a.Opponent = b
	b.Opponent = a
	self.Contestants = { a, b }

	for _, c in self.Contestants do
		self:Send(c, "Start", {
			opponent = (c.Opponent :: Contestant).Name,
			opponentUserId = if (c.Opponent :: Contestant).Player then ((c.Opponent :: Contestant).Player :: Player).UserId else nil,
			hitsToWin = Config.HitsToWin,
		})
	end
	self:UpdateScoreBoard()

	local ok, winner = pcall(self.PlayRounds, self)
	if not ok then
		warn("[RockPaperScissors] match error:", winner)
		winner = nil
	end

	self.ChoosingOpen = false
	self.TrendId = nil
	FxRemote:FireAllClients("Rest", self:Characters())
	self:ResetTurns()

	if winner then
		for _, c in self.Contestants do
			self:Send(c, "End", { won = c == winner, winner = winner.Name })
		end
		self:SetBoard(`{winner.Name} WINS!`, "GG! Rematch soon...")
		task.wait(Config.MatchEndSeconds)
	else
		for _, c in self.Contestants do
			self:Send(c, "Abort", {})
		end
	end

	self:ReturnPan()
	self.Contestants = nil
	self:RemoveNpc()
	self.Running = false
	self:OnSeatsChanged()
end

return Station
