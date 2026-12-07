-- One table with a chair pair: seating, bot fallback and the match state machine.
-- Each round: the trend roulette spins, both players play the trend it lands on, the winner pans the loser.
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Trends = require(Shared.Trends)
local HitPower = require(Shared.HitPower)
local Npc = require(script.Parent.Npc)
local Ragdoll = require(script.Parent.Ragdoll)
local PoisonChip = require(script.Parent.PoisonChip)
local DevTools = require(script.Parent.DevTools)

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

type BrokenChair = {
	Parts: { [BasePart]: { Transparency: number, CanCollide: boolean } }, -- the hidden real parts
	Pieces: { BasePart }, -- the flying copies
}
-- Yaw: degrees left/right of straight back. Pitch: launch height angle (nil = the tier's own).
type Aim = { Yaw: number, Pitch: number? }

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
	-- The pan waits on the tabletop where the map puts it: at the table's edge, off to the side of the
	-- chairs, so the middle stays clear for the minigames. The winner grabs it from there.
	self.PanHome = self.Pan:GetPivot()
	self.Running = false
	self.Previewing = false -- a dev cutscene preview has the table
	self.Aborted = false
	self.NpcToken = 0
	self.Npc = nil :: Model?
	self.Contestants = nil :: { Contestant }?
	self.Choices = {} :: { [Contestant]: any }
	self.ChoosingOpen = false
	self.TrendId = nil :: string?
	self.RoundId = 0
	self.TrendData = {} :: { [string]: any }
	self.LastTrend = nil :: string?
	self.PlayStarted = 0
	-- Set by PoisonChip while its board is live: takes every submission (a chip cell number).
	self.ChipInput = nil :: ((any, any) -> ())?
	-- Power meter: only the round winner's tap counts while it's open.
	self.MeterOpen = false
	self.MeterAttacker = nil :: Contestant?
	self.MeterPower = nil :: number?
	-- Aim: only the round winner's aim counts while it's open.
	self.AimOpen = false
	self.AimAttacker = nil :: Contestant?
	self.AimChoice = nil :: Aim?
	-- Contestants allowed out of their chair mid-match (ragdolled), so it doesn't count as leaving.
	self.Unseated = {} :: { [Contestant]: boolean }
	self.BrokenChairs = {} :: { [Instance]: BrokenChair }
	-- True from the start of this table's pan hit to its end (outside crashes leave it alone then).
	self.Hitting = false
	-- Infinite-hits dev mode: counts rounds so two players take turns with the pan.
	self.InfiniteTurn = 0
	-- Outside crashes (KnockSeat) still waiting to put a chair and its sitter back.
	self.Knocked = 0
	-- Match pause while a contestant is knocked out of their chair by another table: how many
	-- knocks are holding it, and the match clock (Now) that stands still meanwhile.
	self.Paused = 0
	self.PausedTotal = 0
	self.PausedAt = nil :: number?

	-- Where every chair part belongs. Chairs never move (a smash only hides them), so any part found
	-- away from home was dragged by a character moved while still welded to it: put it back.
	self.ChairHome = {} :: { [BasePart]: CFrame }
	for _, seat in self.Seats do
		for _, part in (seat.Parent :: Instance):GetDescendants() do
			if part:IsA("BasePart") then
				self.ChairHome[part] = part.CFrame
			end
		end
	end
	task.spawn(function()
		while self.Model.Parent do
			task.wait(1)
			self:SnapChairs()
		end
	end)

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
		make(
			"UIGradient",
			{ Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(222, 226, 245)) }
		),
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
	if self.Previewing then
		return
	end
	if self.Running then
		for _, c in self.Contestants or {} do
			if c.Seat.Occupant ~= c.Humanoid and not self.Unseated[c] then
				self.Aborted = true
			end
		end
		return
	end
	if self.Knocked > 0 then
		return -- someone was knocked out of a chair here; KnockSeat checks again once they're back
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

-- Waits, returning false as soon as the match is aborted. Paused time doesn't count.
function Station:Wait(seconds: number): boolean
	local elapsed = 0
	while elapsed < seconds do
		local dt = task.wait()
		if self.Aborted then
			return false
		end
		if self.Paused == 0 then
			elapsed += dt
		end
	end
	return true
end

-- The match clock: os.clock() minus all paused time. Every match deadline uses this.
function Station:Now(): number
	local now = os.clock()
	return now - self.PausedTotal - (if self.PausedAt then now - self.PausedAt else 0)
end

-- A contestant got knocked out of their chair by another table: the whole game waits for them.
-- Both players see who it's waiting on and roughly how long.
function Station:Pause(knocked: Contestant, seconds: number)
	self.Paused += 1
	if self.Paused == 1 then
		self.PausedAt = os.clock()
	end
	for _, c in self.Contestants or {} do
		self:Send(c, "Pause", { name = knocked.Name, seconds = seconds, mine = c == knocked })
	end
end

function Station:Resume()
	if self.Paused == 0 then
		return
	end
	self.Paused -= 1
	if self.Paused == 0 then
		if self.PausedAt then
			self.PausedTotal += os.clock() - self.PausedAt
		end
		self.PausedAt = nil
		for _, c in self.Contestants or {} do
			self:Send(c, "Resume", {})
		end
	end
end

-- A player's submission for the current trend. RPS throws can change until time's up; every other
-- trend takes the first valid score. Returns true if the player belongs to this station.
function Station:SetChoice(player: Player, value: any): boolean
	if not self.Running or not self.Contestants then
		return false
	end
	for _, c in self.Contestants do
		if c.Player == player then
			if self.Paused > 0 then
				return true -- someone's knocked over: nothing counts until the game resumes
			end
			if self.MeterOpen and self.MeterAttacker == c then
				if type(value) == "number" and value == value and self.MeterPower == nil then
					self.MeterPower = math.clamp(value, 0, 1)
				end
				return true
			end
			if self.ChipInput then
				self.ChipInput(c, value)
				return true
			end
			if self.ChoosingOpen and self.TrendId then
				local clean = Trends.sanitize(self.TrendId, value, self.TrendData, self:Now() - self.PlayStarted)
				if clean ~= nil and (self.TrendId == "RPS" or self.Choices[c] == nil) then
					self.Choices[c] = clean
					-- Trends with a visible moment (the flip, the tap) play it on everyone's screen.
					if self.TrendId == "BottleFlip" or self.TrendId == "BeatDrop" then
						FxRemote:FireAllClients("Did", c.Character, self.TrendId, clean)
					end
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

function Station:ResetTurns()
	for _, c in self.Contestants or {} do
		local weld = c.Seat:FindFirstChild("SeatWeld") :: Weld?
		if weld and c.BaseC0 and weld.Part1 and weld.Part1.Parent == c.Character then
			weld.C0 = c.BaseC0
		end
		c.Angle = 0
	end
end

-- Chair smash -------------------------------------------------------------------------

-- Short particle puff: wood splinters when a chair breaks, white dust when it rebuilds.
local function puff(position: Vector3, color: Color3, count: number)
	local part = Instance.new("Part")
	part.Name = "ChairPuff"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.one
	part.Position = position
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds"
	emitter.Color = ColorSequence.new(color)
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 2.8) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.35, 0.7)
	emitter.Speed = NumberRange.new(6, 12)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = part
	part.Parent = workspace
	emitter:Emit(count)
	Debris:AddItem(part, 1.5)
end

-- Knocks the loser's chair back and breaks it into pieces. The real chair never moves: it turns
-- invisible and non-solid, and loose copies of its parts fly off instead. Moving the real parts and
-- snapping them back made some players' screens keep the wreck (they missed the snap-back over a
-- laggy connection), leaving half-built chairs after a match.
function Station:BreakChair(c: Contestant, away: Vector3, force: number)
	self:BreakSeat(c.Seat, away, force)
end

function Station:BreakSeat(seat: Seat, away: Vector3, force: number)
	local chair = seat.Parent :: Instance
	if self.BrokenChairs[chair] then
		return
	end
	local state: BrokenChair = { Parts = {}, Pieces = {} }
	self.BrokenChairs[chair] = state
	seat.Disabled = true -- nobody can sit in the wreck
	-- Splinters only for a hit hard enough to throw up dust: a light slap breaks the chair quietly.
	local dust = math.clamp((force - Config.ChairDust.MinForce) / (70 - Config.ChairDust.MinForce), 0, 1)
	if dust > 0 then
		puff(seat.Position, Color3.fromRGB(196, 150, 104), math.floor(4 + 20 * dust))
	end
	FxRemote:FireAllClients(
		"Break",
		nil,
		seat.Position,
		"Chair",
		math.clamp(force / 70, 0, 1),
		false,
		Vector3.yAxis,
		away * force
	)

	local side = away:Cross(Vector3.yAxis)
	for _, part in chair:GetDescendants() do
		if not part:IsA("BasePart") then
			continue
		end
		state.Parts[part] = { Transparency = part.Transparency, CanCollide = part.CanCollide }
		-- A plain Part copy (a copied Seat would grab bodies out of the air).
		local piece = Instance.new("Part")
		piece.Name = "ChairPiece"
		piece.Size = part.Size
		piece.CFrame = part.CFrame
		piece.Color = part.Color
		piece.Material = part.Material
		piece.MaterialVariant = part.MaterialVariant
		piece.Reflectance = part.Reflectance
		piece.Transparency = part.Transparency
		piece.TopSurface = Enum.SurfaceType.Smooth
		piece.BottomSurface = Enum.SurfaceType.Smooth
		if part:IsA("Part") then
			piece.Shape = part.Shape
		end
		piece.CanCollide = true
		piece.CanTouch = false
		piece.CanQuery = false
		piece.CollisionGroup = Ragdoll.DEBRIS_GROUP
		piece.Parent = workspace
		piece:SetNetworkOwner(nil)
		piece.AssemblyLinearVelocity = away * force * (0.75 + math.random() * 0.5)
			+ side * (math.random() - 0.5) * force * 0.6
			+ Vector3.yAxis * (14 + math.random() * 16)
		piece.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 30
		Debris:AddItem(piece, 15) -- in case the chair is never restored
		table.insert(state.Pieces, piece)

		part.Transparency = 1
		part.CanCollide = false
	end
end

-- Puts one broken chair back (no-op if it isn't broken): the flying copies vanish and the real
-- chair, which never moved, shows again.
function Station:RestoreChair(chair: Instance)
	local state = self.BrokenChairs[chair]
	if not state then
		return
	end
	self.BrokenChairs[chair] = nil
	-- Nothing may still be attached to the seat (a stray seat weld would drag a body along).
	for _, inst in chair:GetDescendants() do
		if inst:IsA("JointInstance") and inst.Name == "SeatWeld" then
			inst:Destroy()
		end
	end
	for _, piece in state.Pieces do
		piece:Destroy()
	end
	for part, saved in state.Parts do
		if part.Parent then
			part.Transparency = saved.Transparency
			part.CanCollide = saved.CanCollide
		end
	end
	local seat = chair:FindFirstChildWhichIsA("Seat")
	if seat then
		seat.Disabled = false
		puff(seat.Position + Vector3.new(0, 0.5, 0), Color3.new(1, 1, 1), 14)
	end
end

-- Puts any chair part that got dragged out of place back where it belongs, and anchors it.
function Station:SnapChairs()
	for part, home in self.ChairHome do
		if part.Parent and (not part.Anchored or (part.Position - home.Position).Magnitude > 0.01) then
			-- A weld on a dragged seat belongs to whoever dragged it: cut it, or the snap would
			-- yank that body across the map with the seat.
			if part:IsA("Seat") and (part.Position - home.Position).Magnitude > 0.01 then
				for _, joint in part:GetJoints() do
					if joint.Name == "SeatWeld" and joint:IsA("JointInstance") then
						joint:Destroy()
					end
				end
			end
			part.Anchored = true
			part.CFrame = home
		end
	end
end

-- Snaps every broken chair at this station back together.
function Station:RestoreChairs()
	local chairs = {}
	for chair in self.BrokenChairs do
		table.insert(chairs, chair)
	end
	for _, chair in chairs do
		self:RestoreChair(chair)
	end
	self:SnapChairs()
end

-- True if this part belongs to one of this station's two chairs.
function Station:SeatForPart(part: Instance): Seat?
	for _, seat in self.Seats do
		if seat.Parent and part:IsDescendantOf(seat.Parent) then
			return seat
		end
	end
	return nil
end

function Station:IsContestant(character: Model): boolean
	for _, c in self.Contestants or {} do
		if c.Character == character then
			return true
		end
	end
	return false
end

-- A flying ragdoll crashed into one of this station's chairs (or whoever sits in it): break the
-- chair, knock the sitter down, then put the chair and the sitter back. Mid-match this doesn't
-- count as leaving. Skipped while this table is in the middle of its own pan hit.
function Station:KnockSeat(seat: Seat, push: Vector3)
	local chair = seat.Parent :: Instance
	if self.BrokenChairs[chair] or self.Hitting then
		return
	end
	local humanoid = seat.Occupant
	local character = humanoid and humanoid.Parent :: Model?
	local player = character and Players:GetPlayerFromCharacter(character)
	local contestant: Contestant? = nil
	for _, c in self.Contestants or {} do
		if c.Seat == seat then
			contestant = c
		end
	end
	self.Knocked += 1
	-- Mid-match, the whole game pauses for both players until the knocked one is back.
	local paused = false
	local match = self.Contestants -- the match this knock paused (Resume only that one)
	if contestant then
		self.Unseated[contestant] = true
		if self.Running then
			paused = true
			self:Pause(contestant, Config.Collateral.Seconds + 0.5)
		end
	end
	seat.Disabled = true -- so it can't grab the body straight back
	local flat = Vector3.new(push.X, 0, push.Z)
	local away = if flat.Magnitude > 0.01 then flat.Unit else Vector3.xAxis
	local limp = humanoid ~= nil and character ~= nil and humanoid.Health > 0 and not Ragdoll.isRagdolled(character)
	if limp then
		Ragdoll.start(character :: Model, push, away:Cross(Vector3.yAxis) * -3)
		if player then
			MatchRemote:FireClient(player, "Ragdoll", { active = true })
		end
	end
	self:BreakSeat(seat, away, Config.Collateral.ChairBreak)

	task.delay(Config.Collateral.Seconds, function()
		if limp then
			Ragdoll.stop(character :: Model, player)
			if player then
				MatchRemote:FireClient(player, "Ragdoll", { active = false })
			end
		end
		self:RestoreChair(chair)
		local reseated = true
		if limp then
			task.wait(0.35) -- let the client stand back up before seating it
			reseated = self:SeatBack(seat, humanoid :: Humanoid, character :: Model)
			-- A contestant gets retried for a while: someone else's body may be lying in the chair
			-- (cleared off each try), or their client may still be getting up.
			local giveUp = os.clock() + Config.Collateral.ReturnSeconds
			while contestant and not reseated and self.Running and not self.Aborted and os.clock() < giveUp do
				if not (humanoid :: Humanoid).Parent or (humanoid :: Humanoid).Health <= 0 then
					break -- left or died: they can't come back
				end
				self:ClearSeat(seat, humanoid :: Humanoid)
				task.wait(0.5)
				reseated = self:SeatBack(seat, humanoid :: Humanoid, character :: Model)
			end
		end
		if contestant then
			contestant.BaseC0 = nil
			contestant.Angle = 0
			self.Unseated[contestant] = nil
			if self.Running and not reseated then
				self.Aborted = true -- couldn't get them back: the match is cancelled
			elseif self.Running then
				FxRemote:FireAllClients("Rest", { contestant.Character })
			end
		end
		if paused and self.Contestants == match then
			self:Resume()
		end
		self.Knocked -= 1
		if not self.Running then
			self:OnSeatsChanged()
		end
	end)
end

-- Someone who isn't `owner` is in (or welded to) this seat, typically a flying body that landed in
-- it: take them off and set them down beside the chair, so the owner can sit back down.
function Station:ClearSeat(seat: Seat, owner: Humanoid)
	local occupant = seat.Occupant
	local intruder: Model? = nil
	if occupant and occupant ~= owner then
		intruder = occupant.Parent :: Model?
	end
	for _, joint in seat:GetJoints() do
		if joint.Name == "SeatWeld" and joint:IsA("JointInstance") then
			local other = if joint.Part0 == seat then joint.Part1 else joint.Part0
			local model = other and other:FindFirstAncestorOfClass("Model")
			if model and model ~= owner.Parent then
				intruder = intruder or model
				joint:Destroy()
			end
		end
	end
	if intruder and intruder.Parent and intruder:FindFirstChildOfClass("Humanoid") then
		Ragdoll.unseat(intruder)
		intruder:PivotTo(seat.CFrame * CFrame.new(0, 3, 4))
	end
end

-- Puts a contestant back in their chair after a ragdoll. Returns false if they're gone.
function Station:Reseat(c: Contestant): boolean
	local ok = self:SeatBack(c.Seat, c.Humanoid, c.Character)
	-- New SeatWeld, so forget the old swivel base.
	c.BaseC0 = nil
	c.Angle = 0
	return ok
end

function Station:SeatBack(seat: Seat, humanoid: Humanoid, character: Model): boolean
	if not humanoid.Parent or humanoid.Health <= 0 or not character.Parent then
		return false
	end
	-- Already back (a body that lands beside its chair can sit itself down while getting up).
	if seat.Occupant == humanoid then
		return true
	end
	-- Clear any leftover weld (from a body the seat grabbed mid-ragdoll) so the seat is free.
	for _, weld in seat:GetChildren() do
		if weld.Name == "SeatWeld" and weld:IsA("JointInstance") then
			local part1 = weld.Part1
			local owner = part1 and part1:FindFirstAncestorOfClass("Model")
			local ownerHumanoid = owner and owner:FindFirstChildOfClass("Humanoid")
			if not ownerHumanoid or ownerHumanoid == humanoid or ownerHumanoid.Health <= 0 then
				weld:Destroy()
			end
		end
	end
	if seat.Occupant and seat.Occupant ~= humanoid then
		return false
	end
	-- Off any other chair it landed in first, or the move below drags that chair's seat along.
	Ragdoll.unseat(character)
	character:PivotTo(seat.CFrame + Vector3.new(0, 3, 0))
	local started = os.clock()
	while seat.Occupant ~= humanoid and os.clock() - started < 2.5 do
		if seat.Occupant == nil then
			-- A humanoid that still thinks it's seated (its weld was removed under it) ignores
			-- Seat:Sit, so stand it up first.
			if humanoid.SeatPart then
				humanoid.Sit = false
				task.wait()
			end
			-- Re-place every try: a client that hadn't finished standing up may have drifted.
			Ragdoll.unseat(character)
			character:PivotTo(seat.CFrame + Vector3.new(0, 3, 0))
			seat:Sit(humanoid)
		end
		task.wait(0.1)
	end
	return seat.Occupant == humanoid
end

-- The attacker's aim submission. Returns true if the player is the one aiming at this station.
function Station:SetAim(player: Player, yaw: number, pitch: number): boolean
	local attacker = self.AimAttacker
	if not self.AimOpen or not attacker or attacker.Player ~= player then
		return false
	end
	if self.AimChoice == nil then
		local a = Config.Aim
		self.AimChoice = {
			Yaw = math.clamp(yaw, -a.MaxYaw, a.MaxYaw),
			Pitch = math.clamp(pitch, a.MinPitch, a.MaxPitch),
		}
	end
	return true
end

-- Lets the attacker swing the launch arc around (or picks one for a bot). Nil if the match aborted.
function Station:ReadAim(winner: Contestant, loser: Contestant, away: Vector3): Aim?
	if not winner.Player then
		if not self:Wait(Config.Aim.BotThinkSeconds) then
			return nil
		end
		return { Yaw = math.random(-35, 35), Pitch = math.random(20, 55) }
	end
	local head = loser.Character:FindFirstChild("Head") :: BasePart?
	self.AimChoice = nil
	self.AimAttacker = winner
	self.AimOpen = true
	self:Send(winner, "Aim", {
		seconds = Config.Aim.Seconds,
		origin = if head then head.Position else loser.Character:GetPivot().Position,
		away = away,
	})
	local deadline = os.clock() + Config.Aim.Seconds + 0.75
	while self.AimChoice == nil and os.clock() < deadline do
		if not self:Wait(0.03) then
			self.AimOpen = false
			self.AimAttacker = nil
			return nil
		end
	end
	self.AimOpen = false
	self.AimAttacker = nil
	return self.AimChoice or { Yaw = 0 }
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
	self.Hitting = true
	local ok, okHit, scored = pcall(self.Swing, self, winner, loser)
	self.Hitting = false
	if not ok then
		error(okHit, 0)
	end
	return okHit, scored
end

function Station:Swing(winner: Contestant, loser: Contestant): (boolean, boolean)
	-- Someone here was knocked over by a stray body: wait until they're back in their chair.
	while self.Knocked > 0 do
		if not self:Wait(0.1) then
			return false, false
		end
	end
	self:GivePan(winner)
	for _, c in { winner, loser } do
		self:Send(c, "Hit", {
			role = if c == winner then "attacker" else "victim",
			attacker = winner.Character,
			victim = loser.Character,
		})
	end
	-- The loser stays facing the attacker and cowers, hands up, begging (posed on every client).
	FxRemote:FireAllClients("Cower", loser.Character)
	if not self:Wait(Config.TurnSeconds) then
		return false, false
	end

	-- Straight back from the attacker is yaw 0; the attacker swings the launch arc from there.
	local from = winner.Character:GetPivot().Position
	local to = loser.Character:GetPivot().Position
	local away = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	away = if away.Magnitude > 0.01 then away.Unit else Vector3.xAxis
	local aim = self:ReadAim(winner, loser, away)
	if not aim then
		return false, false
	end
	local aimDir = CFrame.Angles(0, math.rad(aim.Yaw), 0):VectorToWorldSpace(away)
	-- Same launch speed, pointed along the aim; an unaimed pitch keeps the tier's own angle.
	local function aimed(out: number, up: number): Vector3
		local speed = math.sqrt(out * out + up * up)
		local pitch = if aim.Pitch then math.rad(aim.Pitch) else math.atan2(up, out)
		return aimDir * (speed * math.cos(pitch)) + Vector3.yAxis * (speed * math.sin(pitch))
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
		if not self:Wait(tuning.After) then
			return false, false
		end
		self:ReturnPan()
		return true, false
	end

	-- A full bar (MAX) is a launch on another level: much farther, longer in the air.
	local isMax = tier.Id == "Launch" and power >= Config.MaxLaunch.Power
	FxRemote:FireAllClients("Impact", loser.Character, winner.Character, tier.Id, isMax)
	if not self:Wait(tuning.HitStop) then
		return false, false
	end

	if tuning.Ragdoll then
		local velocity, spin, breach
		if isMax then
			velocity = aimed(Config.MaxLaunch.Out, Config.MaxLaunch.Up)
			breach = 1
		elseif tier.Id == "Launch" then
			local k = math.clamp((power - 0.75) / 0.25, 0, 1)
			local s = Config.LaunchSpeed
			velocity = aimed(s.MinOut + (s.MaxOut - s.MinOut) * k, s.MinUp + (s.MaxUp - s.MinUp) * k)
			breach = Config.Breach.LaunchPower * k
		else
			-- Knocked back out of the chair (along the aim), with a little backward roll.
			velocity = aimed(Config.KnockSpeed.Out, Config.KnockSpeed.Up)
			spin = aimDir:Cross(Vector3.yAxis) * -3
		end
		self.Unseated[loser] = true
		-- Switch the seat off first so it can't grab the limp body back in the instant before it breaks.
		loser.Seat.Disabled = true
		Ragdoll.start(loser.Character, velocity, spin, breach)
		if tier.Id == "Launch" then
			-- Flies back facing the hitter (chest toward where the blow came from).
			Ragdoll.flyFacing(loser.Character, Config.Flight.MaxSeconds)
		end
		-- A player's own client runs their humanoid state; tell it to go limp too, or it stays stuck
		-- in its old "seated" state and freezes in a sitting pose when it gets the body back.
		self:Send(loser, "Ragdoll", { active = true })
		local chairForce = if isMax then Config.MaxLaunch.ChairBreak else Config.ChairBreak[tier.Id]
		self:BreakChair(loser, aimDir, chairForce or Config.ChairBreak.Hard)
		local waited = self:Wait(if isMax then Config.MaxLaunch.Ragdoll else tuning.Ragdoll)
		Ragdoll.stop(loser.Character, loser.Player)
		self:Send(loser, "Ragdoll", { active = false })
		self:RestoreChairs()
		task.wait(0.35) -- let the client stand back up before seating it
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
		if not self:Wait(tuning.After) then
			return false, false
		end
	end
	-- Pan goes back between the chairs; the next round's winner grabs it again.
	self:ReturnPan()
	return true, true
end

-- Final-victory cutscene -----------------------------------------------------------------

-- Length of the victory sting, read from the sound itself once (fallback: Config).
local finalLength: number? = nil
local function finalSeconds(): number
	if finalLength then
		return finalLength
	end
	local sound = Instance.new("Sound")
	sound.SoundId = Config.FinalVictory.SoundId
	sound.Parent = game:GetService("SoundService")
	local started = os.clock()
	while not sound.IsLoaded and os.clock() - started < 3 do
		task.wait(0.05)
	end
	local length = sound.TimeLength
	sound:Destroy()
	finalLength = if length > 1 then math.clamp(length, 2.5, 10) else Config.FinalVictory.Seconds
	return finalLength :: number
end
task.spawn(finalSeconds) -- read it at startup so the first cutscene doesn't wait

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.01 then f.Unit else Vector3.zAxis
end

-- Roblox's own R15 idle animation keeps a standing bot looking alive (bots have no Animate script).
-- The walk itself is hand-animated on the clients (FinalCutscene's strut), not an animation asset.
local IDLE_ANIMATION = "rbxassetid://507766388"

local function playTrack(humanoid: Humanoid, id: string, priority: Enum.AnimationPriority): AnimationTrack?
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return nil
	end
	local animation = Instance.new("Animation")
	animation.AnimationId = id
	local ok, track = pcall(animator.LoadAnimation, animator, animation)
	if not ok or not track then
		return nil
	end
	track.Looped = true
	track.Priority = priority
	track:Play(0.2)
	return track
end

-- Match point: the sting plays in full.
--   Laugh   the winner cackles in the chair (client: front close-up)
--   Slam    both hands slam the table (client: camera pulls straight back)
--   Grab    they snatch the pan off the table
--   Loser   cut to the terrified loser; meanwhile the winner is put on their feet, off camera
--   Walk    cut back: the winner struts up to the loser and turns to face them
--   then the swing lands as the sound ends, always a MAX launch (no aim, no power meter).
-- Returns false if the match aborted.
-- Outside crashes leave the table alone during it (as during a normal swing): the cutscene runs on
-- a fixed timeline shared with the clients, so it can't pause.
function Station:FinalHit(winner: Contestant, loser: Contestant): boolean
	self.Hitting = true
	local ok, result = pcall(self.FinalSwing, self, winner, loser)
	self.Hitting = false
	if not ok then
		error(result, 0)
	end
	return result
end

function Station:FinalSwing(winner: Contestant, loser: Contestant): boolean
	local root = winner.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local loserRoot = loser.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or not loserRoot then
		local ok = self:DoHit(winner, loser)
		return ok
	end
	local T = finalSeconds()
	local beats = Config.FinalVictory.Beats
	local tuning = Config.HitTiers.Launch
	-- Seconds from the start for each beat; the swing is timed so contact lands exactly at T.
	local timeline = {}
	timeline.Slam = T * beats.Laugh
	timeline.Grab = timeline.Slam + T * beats.Slam
	timeline.Cut = timeline.Grab + T * beats.Grab
	timeline.Walk = timeline.Cut + T * beats.Loser
	timeline.Arrive = timeline.Walk + T * beats.Walk
	timeline.Windup = math.max(T - tuning.Windup - tuning.Swing, timeline.Arrive)
	timeline.Impact = timeline.Windup + tuning.Windup + tuning.Swing

	local wSeat, lSeat = winner.Seat.Position, loser.Seat.Position
	local center = (wSeat + lSeat) / 2
	local side = flat(self.PanHome.Position - center)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { winner.Character, loser.Character, self.Pan, self.Model }
	local humanoid = winner.Humanoid
	local rise = humanoid.HipHeight + root.Size.Y / 2
	local function groundAt(spot: Vector3): Vector3
		local hit = workspace:Raycast(Vector3.new(spot.X, center.Y + 8, spot.Z), Vector3.new(0, -30, 0), params)
		return Vector3.new(spot.X, (if hit then hit.Position.Y else spot.Y - 1) + rise, spot.Z)
	end
	-- The strut: beside the table on the pan's side, ending next to the loser's chair.
	local strikeAt = groundAt(lSeat + side * 3)
	local fromChair = groundAt(wSeat + side * 2.6)
	local route = strikeAt - fromChair
	local strutFrom = groundAt(strikeAt - flat(route) * math.min(Config.FinalVictory.StrutStuds, route.Magnitude))

	-- The pan waits on the tabletop in front of the winner, ready to be snatched up.
	self:ReturnPan()
	local toWinner = Vector3.new(wSeat.X - center.X, 0, wSeat.Z - center.Z)
	local panSpot = Vector3.new(center.X, self.PanHome.Position.Y, center.Z) + toWinner * 0.45
	self.Pan:PivotTo(CFrame.new(panSpot) * self.PanHome.Rotation)

	for _, c in { winner, loser } do
		self:Send(c, "Final", { won = c == winner })
	end
	FxRemote:FireAllClients("Final", winner.Character, loser.Character, T, timeline, {
		Center = center,
		Side = side,
	})
	self:SetBoard(`🏆 {winner.Name}`, "PERFECT VICTORY...")

	local started = os.clock()
	local isNpc = winner.Character:GetAttribute("IsNpc") == true
	local idle: AnimationTrack? = nil
	local stood = false
	local function waitUntil(t: number): boolean
		return self:Wait(math.max(t - (os.clock() - started), 0))
	end
	local function finishStanding()
		if idle then
			idle:Stop(0.2)
		end
		if stood and root.Parent then
			root.Anchored = false
		end
		self.Unseated[winner] = nil
	end

	-- Laugh, slam, then snatch the pan off the table, all still in the chair.
	if not waitUntil(timeline.Grab) then
		finishStanding()
		return false
	end
	self:GivePan(winner)

	-- While the camera is on the loser: out of the chair and onto the strut's start, facing them.
	if not waitUntil(timeline.Cut + 0.05) then
		finishStanding()
		return false
	end
	self.Unseated[winner] = true
	Ragdoll.unseat(winner.Character)
	if isNpc then
		Npc.setSitting(humanoid, false)
	end
	idle = playTrack(humanoid, IDLE_ANIMATION, Enum.AnimationPriority.Idle)
	root.Anchored = true
	stood = true
	local heading = flat(strikeAt - strutFrom)
	root.CFrame = CFrame.lookAt(strutFrom, strutFrom + heading)

	-- The strut: a steady, purposeful pace (the legs are animated on the clients), then square up.
	if not waitUntil(timeline.Walk) then
		finishStanding()
		return false
	end
	local walkTime = timeline.Arrive - timeline.Walk
	local turn = math.min(0.16, walkTime * 0.2)
	TweenService:Create(root, TweenInfo.new(walkTime - turn, Enum.EasingStyle.Linear), {
		CFrame = CFrame.lookAt(strikeAt, strikeAt + heading),
	}):Play()
	if not waitUntil(timeline.Arrive - turn) then
		finishStanding()
		return false
	end
	TweenService:Create(root, TweenInfo.new(turn, Enum.EasingStyle.Quad), {
		CFrame = CFrame.lookAt(strikeAt, strikeAt + flat(loserRoot.Position - strikeAt)),
	}):Play()
	if not waitUntil(timeline.Windup) then
		finishStanding()
		return false
	end
	FxRemote:FireAllClients("Swing", winner.Character, loser.Character, tuning.Windup, tuning.Swing, "Launch")
	if not waitUntil(timeline.Impact) then
		finishStanding()
		return false
	end

	FxRemote:FireAllClients("Impact", loser.Character, winner.Character, "Launch", true)
	if not self:Wait(tuning.HitStop) then
		finishStanding()
		return false
	end
	-- Farthest launch there is: MAX speed at its natural angle, straight away from the winner.
	local away = flat(loserRoot.Position - root.Position)
	local velocity = away * Config.MaxLaunch.Out + Vector3.yAxis * Config.MaxLaunch.Up
	self.Unseated[loser] = true
	loser.Seat.Disabled = true
	Ragdoll.start(loser.Character, velocity, nil, 1)
	Ragdoll.flyFacing(loser.Character, Config.Flight.MaxSeconds)
	self:Send(loser, "Ragdoll", { active = true })
	self:BreakChair(loser, away, Config.MaxLaunch.ChairBreak)
	local waited = self:Wait(Config.MaxLaunch.Ragdoll)
	Ragdoll.stop(loser.Character, loser.Player)
	self:Send(loser, "Ragdoll", { active = false })
	self:RestoreChairs()
	self:ReturnPan()
	finishStanding()
	-- The winner sits back down first, ready for a rematch: they're standing right beside the loser's
	-- chair, and left there they could drop into it before the loser is put back.
	self.Unseated[winner] = true
	local winnerBack = self:Reseat(winner)
	if winnerBack and isNpc then
		Npc.setSitting(humanoid, true)
	end
	self.Unseated[winner] = nil
	task.wait(0.35) -- let the loser's client stand back up before seating it
	local reseated = self:Reseat(loser)
	self.Unseated[loser] = nil
	if not waited then
		return false
	end
	if not reseated or not winnerBack then
		self.Aborted = true
		return false
	end
	FxRemote:FireAllClients("Rest", self:Characters())
	return true
end

-- Dev cutscene previews -----------------------------------------------------------------

-- Free for a preview: no match, no preview, nobody in either chair.
function Station:CanPreview(): boolean
	return not self.Running and not self.Previewing and not self.Seats[1].Occupant and not self.Seats[2].Occupant
end

-- Stands a seated character up and off the seat (also used to take a dev out of a chair).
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

-- Sits the dev in chair A across from a bot in chair B and plays a cutscene with the dev as the
-- winner (role "win") or the loser ("lose"). The dev ends standing beside the table afterwards.
function Station:PreviewCutscene(id: string, viewer: Player, role: string)
	local character = viewer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not self:CanPreview() or not character or not humanoid or humanoid.Health <= 0 then
		return
	end
	self.Previewing = true
	self.NpcToken += 1 -- cancel any pending bot sit-down
	self.Aborted = false
	local bot: Model? = nil
	local function cleanup()
		self.Contestants = nil
		table.clear(self.Unseated)
		self:ReturnPan()
		self:RestoreChairs()
		if humanoid.SeatPart == self.Seats[1] then
			standUp(humanoid)
			Ragdoll.unseat(character)
			character:PivotTo(self.Seats[1].CFrame * CFrame.new(3, 3, 0))
		end
		if bot then
			bot:Destroy()
		end
		self.Previewing = false
		self:OnSeatsChanged()
	end

	-- You in chair A, a bot in chair B.
	local seat = self.Seats[1]
	Ragdoll.unseat(character)
	character:PivotTo(seat.CFrame + Vector3.new(0, 3, 0))
	local started = os.clock()
	while seat.Occupant ~= humanoid and os.clock() - started < 2.5 do
		if seat.Occupant == nil then
			seat:Sit(humanoid)
		end
		task.wait(0.1)
	end
	local rig, botHumanoid = Npc.create()
	if seat.Occupant ~= humanoid or not rig or not botHumanoid then
		if rig then
			rig:Destroy()
		end
		cleanup()
		return
	end
	bot = rig
	Npc.sit(rig, botHumanoid, self.Seats[2])
	task.wait(0.8) -- let both settle into the chairs
	local me, them = makeContestant(self.Seats[1]), makeContestant(self.Seats[2])
	if not me or not them then
		cleanup()
		return
	end
	me.Opponent, them.Opponent = them, me
	self.Contestants = { me, them }
	local winner = if role == "lose" then them else me
	local loser = winner.Opponent :: Contestant
	self:SetBoard("🎬 CUTSCENE PREVIEW", if role == "lose" then "You lose..." else "You win!")
	local ok, err = pcall(function()
		if id == "FinalVictory" then
			self:FinalHit(winner, loser)
		end
	end)
	if not ok then
		warn("[RockPaperScissors] cutscene preview error:", err)
	end
	task.wait(1)
	cleanup()
end

function Station:PlayRounds(): Contestant?
	local contestants = self.Contestants :: { Contestant }
	while true do
		if not self:Wait(Config.RoundGapSeconds) then
			return nil
		end

		-- Dev "infinite hits": no roulette and no game, just the slap, round after round. A dev playing a
		-- bot always gets the pan; two players take turns.
		if DevTools.InfiniteHits then
			local players = {}
			for _, c in contestants do
				if c.Player then
					table.insert(players, c)
				end
			end
			self.InfiniteTurn += 1
			local winner = if #players == 1 then players[1] else contestants[(self.InfiniteTurn % 2) + 1]
			self:SetBoard("♾️ INFINITE HITS", self:ScoreLine())
			local ok, scored = self:DoHit(winner, winner.Opponent :: Contestant)
			if not ok then
				return nil
			end
			if scored then
				winner.Hits += 1
				self:UpdateScoreBoard()
				for _, c in contestants do
					self:Send(c, "Score", { me = c.Hits, them = (c.Opponent :: Contestant).Hits })
				end
			end
			continue
		end

		-- Spin the roulette.
		local trend = Trends.pick(self.LastTrend)
		-- Dev override: the in-game dev panel, else Config.Dev.ForceTrend in Studio.
		local forced = DevTools.ForceTrend or (if RunService:IsStudio() then Config.Dev.ForceTrend else nil)
		if forced and Trends.get(forced) then
			trend = Trends.get(forced)
		end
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
		self.PlayStarted = self:Now()
		self.ChoosingOpen = true
		if trend.Id == "PoisonChip" then
			-- Turn-based: the module runs the whole game and reports hearts left as the scores.
			local winner, hearts = PoisonChip.run(self, contestants)
			if not winner then
				return nil
			end
			for i, c in contestants do
				self.Choices[c] = hearts[i]
			end
		elseif trend.Id == "RPS" then
			FxRemote:FireAllClients("Pump", self:Characters(), Config.BeatSeconds)
			for _, c in contestants do
				self:Send(c, "Choose", { beat = Config.BeatSeconds })
			end
			if not self:Wait(seconds) then
				return nil
			end
		else
			FxRemote:FireAllClients("Think", self:Characters(), trend.Emoji, trend.Color)
			-- Everyone's copy of both avatars acts the trend out (dancing, clapping, holding a bottle...).
			FxRemote:FireAllClients("Act", self:Characters(), trend.Id, seconds, self.TrendData)
			for _, c in contestants do
				self:Send(c, "Play", { trend = trend.Id, data = self.TrendData, seconds = seconds })
			end
			-- Bots decide their score now and perform it at a believable moment (flip, tap).
			self.RoundId += 1
			local round = self.RoundId
			local botPending = 0
			for _, c in contestants do
				if not c.Player then
					local score = Trends.bot(trend.Id, self.TrendData)
					local at = Trends.botActTime(trend.Id, score, self.TrendData)
					if at then
						botPending += 1
						task.spawn(function()
							self:Wait(at) -- the match clock: a pause holds the bot's move too
							botPending -= 1
							if self.RoundId == round and self.ChoosingOpen and self.Choices[c] == nil then
								self.Choices[c] = score
								FxRemote:FireAllClients("Did", c.Character, trend.Id, score)
							end
						end)
					else
						self.Choices[c] = score
					end
				end
			end
			-- Done once every real player has submitted and the bots have acted, or when time runs out.
			local deadline = self:Now() + seconds + Config.SubmitGraceSeconds
			while self:Now() < deadline do
				local waiting = botPending > 0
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
			-- (Dev "infinite hits": no match point, the match just keeps going.)
			if not DevTools.InfiniteHits and winner.Hits + 1 >= Config.HitsToWin then
				-- Match point: the final-victory cutscene instead of a normal hit (always lands).
				if not self:FinalHit(winner, loser) then
					return nil
				end
				winner.Hits += 1
				self:UpdateScoreBoard()
				for _, c in contestants do
					self:Send(c, "Score", { me = c.Hits, them = (c.Opponent :: Contestant).Hits })
				end
				return winner
			end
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
				if not DevTools.InfiniteHits and winner.Hits >= Config.HitsToWin then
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
	-- A fresh match clock (a knock left over from the last match can't pause this one).
	self.Paused = 0
	self.PausedTotal = 0
	self.PausedAt = nil
	a.Opponent = b
	b.Opponent = a
	self.Contestants = { a, b }

	for _, c in self.Contestants do
		self:Send(c, "Start", {
			opponent = (c.Opponent :: Contestant).Name,
			opponentUserId = if (c.Opponent :: Contestant).Player
				then ((c.Opponent :: Contestant).Player :: Player).UserId
				else nil,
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
	self:RestoreChairs()
	self.Contestants = nil
	self:RemoveNpc()
	self.Running = false
	self:OnSeatsChanged()
end

return Station
