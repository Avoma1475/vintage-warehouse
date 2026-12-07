-- Comic-style impact craters on walls, after the "How to Think When You Draw" references
-- (Impact Craters / Breaking Glass / Ways to Break Things). Driven by the server's "Break" event.
--   Stone, brick, plaster, wood: a chipped, shadowed rim around the hole, a lighter ring where the
--     surface layer spalled off (broken polygon outline), and jagged cracks radiating out that branch.
--   Glass: the classic stages in one: radial cracks, joined by rings into a spider web.
--   Smash-through ("shoot"): a narrow cone of thin angular shards streaking out the back, big pieces
--     near the hole and fine ones flung furthest; they land and settle into a little pile.
-- Marks are drawn only where the wall actually continues (raycast per piece) and last as long as the
-- hole: each new hit nearby renews them, and they fade when the wall repairs itself.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local SurfaceLayers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SurfaceLayers"))

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local WallImpactFx = {}

local REACH = 220 -- studs from the camera
local MAX_MARKS = 900
local GLASS_LINE = Color3.fromRGB(240, 246, 250)
local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)

local folder = Instance.new("Folder")
folder.Name = "WallImpactFx"
folder.Parent = workspace

type Mark = { Part: BasePart, At: Vector3, Expires: number }
local marks: { Mark } = {}

local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Include

local function tangent(n: Vector3): Vector3
	return if math.abs(n.Y) < 0.95 then n:Cross(Vector3.yAxis).Unit else n:Cross(Vector3.xAxis).Unit
end

-- The material the current impact is drawn on: cracks and chips stop where the wall changes material
-- (a crack in brick doesn't run on across the window or the wooden frame next to it).
local drawingOn: Enum.Material? = nil
-- Everything one impact draws is one SurfaceLayers group: its cracks share a height where they
-- cross (same colour), and each ring of chips sits on its own.
local drawingGroup: number? = nil

-- The wall surface at `p` (facing `n`), or nil where the wall doesn't continue (the hole, an edge, or
-- a different material).
local function onWall(p: Vector3, n: Vector3): RaycastResult?
	local hit = workspace:Raycast(p + n * 1.2, -n * 2.4, wallParams)
	if hit and hit.Normal:Dot(n) > 0.7 and (drawingOn == nil or hit.Material == drawingOn) then
		return hit
	end
	return nil
end

local function mark(
	props: { [string]: any },
	at: Vector3,
	life: number,
	class: string?,
	slot: SurfaceLayers.Slot?
): BasePart
	local part = Instance.new(class or "Part") :: BasePart
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(part :: any)[k] = v
	end
	part.Parent = folder
	if slot then
		SurfaceLayers.bind(slot, part)
	end
	table.insert(marks, { Part = part, At = at, Expires = os.clock() + life })
	if #marks > MAX_MARKS then
		local old = table.remove(marks, 1)
		if old then
			old.Part:Destroy()
		end
	end
	return part
end

-- A thin flat line from a to b lying on the wall.
local function line(
	a: Vector3,
	b: Vector3,
	n: Vector3,
	width: number,
	color: Color3,
	transparency: number,
	at: Vector3,
	life: number
)
	local length = (b - a).Magnitude
	if length < 0.05 then
		return
	end
	local slot = SurfaceLayers.reserve((a + b) / 2, n, SurfaceLayers.strip(b - a, length + width * 0.5, width), {
		Group = drawingGroup,
		Look = SurfaceLayers.look(color, Enum.Material.SmoothPlastic, transparency),
		Life = life,
		Top = 0.04,
	})
	local lift = n * SurfaceLayers.offset(slot, 0.02)
	local mid = (a + b) / 2 + lift
	mark({
		Size = Vector3.new(width, 0.02, length + width * 0.5),
		CFrame = CFrame.lookAt(mid, b + lift, n),
		Color = color,
		Transparency = transparency,
	}, at, life, nil, slot)
end

-- One jagged crack walking outward from `from` along `dir`; returns its points (for glass rings).
local function crack(
	center: Vector3,
	from: Vector3,
	dir: Vector3,
	n: Vector3,
	length: number,
	width: number,
	color: Color3,
	transparency: number,
	life: number,
	branches: boolean
): { Vector3 }
	local points = { from }
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	local a = from
	local heading = dir
	local travelled = 0
	while travelled < length do
		local seg = math.min(0.4 + math.random() * 0.45, length - travelled)
		heading = (heading + (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * 0.55).Unit
		heading = (heading - n * heading:Dot(n)).Unit
		local guess = a + heading * seg
		local hit = onWall(guess, n)
		if not hit then
			break
		end
		local b = hit.Position
		local w = width * (1 - 0.7 * travelled / length) -- tapers to a hairline
		line(a, b, n, w, color, transparency, center, life)
		table.insert(points, b)
		if branches and travelled > 0.6 and math.random() < 0.18 then
			local side = if math.random() < 0.5 then plane1 else plane2
			local fork = (heading + side * (math.random() < 0.5 and 0.7 or -0.7)).Unit
			crack(center, b, fork, n, (length - travelled) * 0.5, w * 0.8, color, transparency, life, false)
		end
		a = b
		travelled += seg
	end
	return points
end

-- The point along a crack where it first reaches `r` studs from the centre.
local function reach(points: { Vector3 }, center: Vector3, r: number): Vector3?
	for _, p in points do
		if (p - center).Magnitude >= r then
			return p
		end
	end
	return nil
end

-- Broken polygon chips on the wall: the shadowed rim and the lighter spalled ring around it.
local function chips(
	center: Vector3,
	n: Vector3,
	r0: number,
	r1: number,
	count: number,
	color: Color3,
	material: Enum.Material,
	top: number, -- wanted height of the chips' top faces
	chance: number,
	life: number,
	shape: ((Vector3) -> number)?
)
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	local look = SurfaceLayers.look(color, material)
	for i = 1, count do
		if math.random() > chance then
			continue
		end
		local angle = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.4
		local out = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local r = (r0 + math.random() * (r1 - r0)) * (if shape then shape(out) else 1)
		local hit = onWall(center + out * r, n)
		if not hit then
			continue
		end
		local along = (out + (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * 0.6).Unit
		local size = (r1 - r0) * (0.6 + math.random() * 0.7) + 0.25
		local across, length = size * (0.8 + math.random() * 0.8), size * (0.5 + math.random() * 0.5)
		local slot = SurfaceLayers.reserve(
			hit.Position,
			n,
			SurfaceLayers.strip(along, length, across),
			{ Group = drawingGroup, Look = look, Life = life, Top = top }
		)
		local lift = n * SurfaceLayers.offset(slot, 0.04)
		mark({
			Size = Vector3.new(across, 0.04, length),
			CFrame = CFrame.lookAt(hit.Position + lift, hit.Position + lift + along, n),
			Color = color,
			Material = material,
		}, center, life, if math.random() < 0.5 then "WedgePart" else "Part", slot)
	end
end

-- Thin angular shards streaking out the back of a smash-through, settling into a pile.
local function shards(
	at: Vector3,
	dir: Vector3,
	n: Vector3,
	radius: number,
	k: number,
	glass: boolean,
	color: Color3,
	material: Enum.Material
)
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	local count = math.floor((if glass then 22 else 12) + (if glass then 16 else 8) * k)
	for i = 1, count do
		local big = math.random() < 0.25
		local s = if big then 0.6 + math.random() * 0.6 else 0.15 + math.random() * 0.35
		local shard = Instance.new(if glass or math.random() < 0.7 then "WedgePart" else "CornerWedgePart") :: BasePart
		shard.Size = if glass
			then Vector3.new(0.04, s, s * (0.8 + math.random() * 1.2))
			else Vector3.new(s * 0.5, s, s * 1.2)
		local offset = (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * radius * 1.2
		shard.CFrame = CFrame.new(at + offset + dir * 0.5)
			* CFrame.Angles(math.random() * 6.28, math.random() * 6.28, math.random() * 6.28)
		shard.Material = if glass then Enum.Material.Glass else material
		shard.Color = if glass then color:Lerp(WHITE, 0.4) else color
		shard.Transparency = if glass then 0.35 else 0
		shard.Reflectance = if glass then 0.15 else 0
		shard.CanQuery = false
		shard.CanTouch = false
		shard.CollisionGroup = "Rubble"
		shard.CustomPhysicalProperties = PhysicalProperties.new(0.3, 0.7, 0.05)
		-- "Shoot": a tight cone along the flight; small bits go fastest and furthest, big ones drop close.
		local speed = (if big then 12 else 22) + math.random() * (if big then 10 else 26) * (0.6 + 0.4 * k)
		local spread = (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * (if big then 10 else 7)
		local back = i <= math.floor(count * 0.15) -- a few kick back out the front
		shard.AssemblyLinearVelocity = (if back then n * speed * 0.4 else dir * speed)
			+ spread
			+ Vector3.yAxis * math.random() * 5
		shard.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 30
		shard.Parent = folder
		task.delay(3.5 + math.random() * 2, function()
			if shard.Parent then
				local tween = TweenService:Create(
					shard,
					TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Size = shard.Size * 0.05, Transparency = 1 }
				)
				tween.Completed:Once(function()
					shard:Destroy()
				end)
				tween:Play()
			end
		end)
		Debris:AddItem(shard, 8)
	end
end

local function impact(
	at: Vector3,
	kind: string,
	k: number,
	through: boolean,
	n: Vector3,
	velocity: Vector3,
	color: Color3,
	character: Instance?
)
	local map = workspace:FindFirstChild("Map")
	if not map then
		return
	end
	wallParams.FilterDescendantsInstances = { map }
	local V = Config.Voxel
	local life = V.RestoreSeconds - 0.4
	-- Shards from earlier smashes lying nearby get blown about by this one.
	for _, shard in folder:GetChildren() do
		if shard:IsA("BasePart") and not shard.Anchored then
			local away = shard.Position - at
			local d = away.Magnitude
			if d < 12 and d > 0.1 then
				shard.AssemblyLinearVelocity += away.Unit * (8 + 12 * k) * (1 - d / 12) + Vector3.yAxis * 4
			end
		end
	end
	-- Renew the marks already around this spot: the wall's repair timer just restarted too.
	local now = os.clock()
	for _, m in marks do
		if (m.At - at).Magnitude < 10 then
			m.Expires = now + life
		end
	end
	local glass = kind == "Glass"
	local radius = if through then V.PunchRadius + V.PunchGrow * k else V.MinRadius + (V.MaxRadius - V.MinRadius) * k
	if glass then
		radius *= 1.25 -- glass profile breaks a wider hole
	end
	local edge = radius * (if through then 0.95 else 0.7)
	-- The same oval the server carved: stretched along a skimming hit, and on a smash-through along the
	-- body's length as it lay against the wall. So the marks trace how the body actually went through.
	local slide, stretch = Vector3.zero, 1
	if velocity.Magnitude > 1 then
		local into = math.max(-velocity:Dot(n), 1)
		local skim = velocity - n * velocity:Dot(n)
		if skim.Magnitude > 1 then
			slide = skim.Unit
			stretch = 1 + math.clamp((skim.Magnitude / into - 0.4) / 2.5, 0, 0.8)
		end
	end
	local lengthAxis, lengthStretch = Vector3.zero, 1
	local torso = if through and character then character:FindFirstChild("UpperTorso") else nil
	if torso and torso:IsA("BasePart") then
		local b = torso.CFrame.UpVector
		b -= n * b:Dot(n)
		b -= slide * b:Dot(slide)
		if b.Magnitude > 0.2 then
			lengthStretch = 1 + 0.6 * b.Magnitude
			lengthAxis = b.Unit
		end
	end
	at += slide * radius * 0.25 * (stretch - 1)
	-- How far the hole reaches in direction `out` (1 = round).
	local function shape(out: Vector3): number
		local a, c = out:Dot(slide), out:Dot(lengthAxis)
		return 1 / math.sqrt(math.max((a / stretch) ^ 2 + (c / lengthStretch) ^ 2 + 1 - a * a - c * c, 0.05))
	end
	-- 0-1: how much the body was skimming along the wall.
	local skimming = (stretch - 1) / 0.8
	-- What the wall looks like right next to the hole (for chip colours and material).
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	drawingOn = nil
	local sample = onWall(at + plane1 * (radius + 0.6), n) or onWall(at - plane1 * (radius + 0.6), n)
	local material = if sample then sample.Material else Enum.Material.Concrete
	if not sample then
		return -- nothing of this wall left around the hole to draw on
	end
	drawingOn = material
	drawingGroup = SurfaceLayers.group()

	-- Radial cracks.
	local count = if glass then math.floor(10 + 4 * k) else math.floor((if through then 8 else 5) + 4 * k)
	local lineColor = if glass then GLASS_LINE else color:Lerp(BLACK, 0.65)
	local lineAlpha = if glass then 0.15 else 0.05
	local width = if glass then 0.06 else 0.1 + 0.05 * k
	local radials = {}
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.5
		local out = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local reachOut = shape(out)
		local start = onWall(at + out * edge * reachOut, n)
		if start then
			-- Cracks run on further the way the body was going, and shorter back where it came from.
			local ahead = out:Dot(slide) * skimming
			local length = (radius * (0.6 + math.random() * 0.9) + 1.5 + 3 * k)
				* math.sqrt(reachOut)
				* (1 + 1.2 * math.max(ahead, 0) - 0.4 * math.max(-ahead, 0))
			radials[i] = crack(at, start.Position, out, n, length, width, lineColor, lineAlpha, life, not glass)
		end
	end
	-- A skimming body drags a fan of extra cracks out ahead of the hole, the way it was going.
	if skimming > 0.15 then
		local across = n:Cross(slide)
		for _ = 1, math.floor(2 + 4 * skimming) do
			local out = (slide + across * (math.random() - 0.5) * 0.9).Unit
			local start = onWall(at + out * edge * shape(out), n)
			if start then
				local length = (radius + 2 + 3 * k) * (1 + skimming) * (0.6 + math.random() * 0.6)
				crack(at, start.Position, out, n, length, width * 0.8, lineColor, lineAlpha, life, not glass)
			end
		end
	end

	if glass then
		-- Rings joining neighbouring cracks into the spider web.
		for ring = 1, 3 do
			local r = edge + (radius * 0.45 + 0.6) * ring
			for i = 1, count do
				local a, b = radials[i], radials[i % count + 1]
				if a and b and math.random() < 0.85 then
					local p, q =
						reach(a, at, r * (0.9 + math.random() * 0.2)), reach(b, at, r * (0.9 + math.random() * 0.2))
					if p and q and onWall((p + q) / 2, n) then
						line(p, q, n, width * 0.8, lineColor, lineAlpha, at, life)
					end
				end
			end
		end
	else
		-- Shadowed, chipped rim hugging the hole, then a lighter spalled ring with a broken outline.
		chips(
			at,
			n,
			edge * 0.95,
			edge + 0.35 + 0.3 * k,
			math.floor(12 + 6 * k),
			color:Lerp(BLACK, 0.45),
			material,
			0.07,
			0.9,
			life,
			shape
		)
		chips(
			at,
			n,
			edge + 0.4,
			edge + 1 + 0.8 * k,
			math.floor(10 + 6 * k),
			color:Lerp(WHITE, 0.12),
			material,
			0.06,
			0.55,
			life,
			shape
		)
	end

	if through then
		local dir = if velocity.Magnitude > 1 then velocity.Unit else -n
		shards(at, dir, n, radius * 0.6, k, glass, color, material)
	end
end

-- One set per spot (a smash-through breaks several blocks, and approach + slam can both report it).
local recent: { { At: Vector3, Time: number } } = {}
local function fresh(at: Vector3): boolean
	local now = os.clock()
	for i = #recent, 1, -1 do
		local r = recent[i]
		if now - r.Time > 0.15 then
			table.remove(recent, i)
		elseif (r.At - at).Magnitude < 6 then
			return false
		end
	end
	table.insert(recent, { At = at, Time = now })
	return true
end

-- Fade marks out as their wall repairs itself.
task.spawn(function()
	while true do
		task.wait(0.5)
		local now = os.clock()
		for i = #marks, 1, -1 do
			local m = marks[i]
			if now >= m.Expires then
				table.remove(marks, i)
				local part = m.Part
				local tween = TweenService:Create(part, TweenInfo.new(0.35), { Transparency = 1 })
				tween.Completed:Once(function()
					part:Destroy()
				end)
				tween:Play()
			end
		end
	end
end)

-- Marks near a fresh break whose wall is gone (knocked out, or dropped as loose rubble) are removed at
-- once, so no crack or chip is left hanging in the air over a hole.
local supportParams = OverlapParams.new()
supportParams.FilterType = Enum.RaycastFilterType.Include
local function dropFloating(at: Vector3, radius: number)
	local map = workspace:FindFirstChild("Map")
	if not map then
		return
	end
	supportParams.FilterDescendantsInstances = { map }
	for i = #marks, 1, -1 do
		local part = marks[i].Part
		if not part.Parent then
			table.remove(marks, i)
		elseif (part.Position - at).Magnitude < radius then
			local touching =
				workspace:GetPartBoundsInBox(part.CFrame, part.Size + Vector3.new(0.3, 0.3, 0.3), supportParams)
			local held = false
			for _, other in touching do
				if other.Anchored then
					held = true
					break
				end
			end
			if not held then
				table.remove(marks, i)
				part:Destroy()
			end
		end
	end
end
local function checkAround(at: Vector3)
	-- Once now-ish and once after the server's pieces have surely arrived.
	task.delay(0.2, dropFloating, at, 16)
	task.delay(0.9, dropFloating, at, 16)
end

-- Settles a fallen piece away once it has actually come to rest (never frozen in mid-air).
local function settleWhenResting(piece: BasePart, after: number)
	task.delay(after, function()
		local waited = 0
		while piece.Parent and piece.AssemblyLinearVelocity.Magnitude > 1.5 and waited < 6 do
			task.wait(0.25)
			waited += 0.25
		end
		if not piece.Parent then
			return
		end
		piece.Anchored = true
		piece.CanCollide = false
		local tween = TweenService:Create(
			piece,
			TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ CFrame = piece.CFrame - Vector3.new(0, 0.6, 0), Transparency = 1 }
		)
		tween.Completed:Once(function()
			piece:Destroy()
		end)
		tween:Play()
	end)
end

-- A whole window pane shattering out of its frame (server "Shatter"): it breaks into flat triangular
-- pieces across its whole face. Near the impact they're blasted along with the body; further out they
-- mostly just drop out of the frame and fall, so a smash through a window looks like a window going,
-- not a hole cut in it. Pieces land, lie a moment, then settle away.
local function shatter(
	pane: CFrame,
	size: Vector3,
	color: Color3,
	transparency: number,
	at: Vector3,
	velocity: Vector3,
	k: number
)
	-- Which local axis is the pane's thickness; shards lie flat in the other two.
	local thin = if size.X <= size.Y and size.X <= size.Z then "X" elseif size.Y <= size.Z then "Y" else "Z"
	local w, h = if thin == "X" then size.Z else size.X, if thin == "Y" then size.Z else size.Y
	local area = w * h
	local count = math.clamp(math.floor(area * 1.1), 10, 48)
	local piece = math.sqrt(area / count) * 1.35
	local flatten = if thin == "X"
		then CFrame.identity
		elseif thin == "Y" then CFrame.Angles(0, 0, math.pi / 2)
		else CFrame.Angles(0, math.pi / 2, 0)
	local dir = if velocity.Magnitude > 1 then velocity.Unit else pane.LookVector
	local blast = math.min(velocity.Magnitude * 0.45, 60)
	local blastRadius = 3 + 5 * k
	for _ = 1, count do
		local u, v = (math.random() - 0.5) * w, (math.random() - 0.5) * h
		local offset = if thin == "X"
			then Vector3.new(0, v, u)
			elseif thin == "Y" then Vector3.new(u, 0, v)
			else Vector3.new(u, v, 0)
		local shard = Instance.new("WedgePart")
		shard.Size = Vector3.new(0.05, piece * (0.6 + math.random() * 0.8), piece * (0.6 + math.random() * 0.8))
		shard.CFrame = pane * CFrame.new(offset) * flatten * CFrame.Angles(math.random() * 6.28, 0, 0)
		shard.Material = Enum.Material.Glass
		shard.Color = color:Lerp(WHITE, 0.25)
		shard.Transparency = math.clamp(transparency + 0.1, 0.25, 0.7)
		shard.Reflectance = 0.15
		shard.CanQuery = false
		shard.CanTouch = false
		shard.CollisionGroup = "Rubble"
		shard.CustomPhysicalProperties = PhysicalProperties.new(0.3, 0.6, 0.05)
		local near = math.clamp(1 - (shard.Position - at).Magnitude / blastRadius, 0, 1)
		shard.AssemblyLinearVelocity = dir * (2 + blast * near * (0.6 + math.random() * 0.6))
			+ Vector3.new(math.random() - 0.5, math.random() * 0.5, math.random() - 0.5) * (3 + 8 * near)
		shard.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5)
			* (4 + 20 * near)
		shard.Parent = folder
		settleWhenResting(shard, 4 + math.random() * 2.5)
		Debris:AddItem(shard, 14)
	end
end

function WallImpactFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, character, at, material, strength, through, normal, velocity, color)
		if kind == "Shatter" then
			-- ("Shatter", paneCFrame, paneSize, colour, transparency, impact point, velocity, strength)
			local pane, size, tint, alpha, point, push, k = character, at, material, strength, through, normal, velocity
			if typeof(point) == "Vector3" then
				checkAround(point)
			end
			if
				typeof(pane) == "CFrame"
				and typeof(size) == "Vector3"
				and typeof(tint) == "Color3"
				and typeof(point) == "Vector3"
				and typeof(push) == "Vector3"
				and (workspace.CurrentCamera.CFrame.Position - point).Magnitude < REACH
			then
				shatter(
					pane,
					size,
					tint,
					if type(alpha) == "number" then alpha else 0.4,
					point,
					push,
					if type(k) == "number" then math.clamp(k, 0, 1) else 0.5
				)
			end
			return
		end
		if kind ~= "Break" or typeof(at) ~= "Vector3" or typeof(normal) ~= "Vector3" then
			return
		end
		checkAround(at)
		if material == "Foliage" or material == "Chair" or material == "Glass" then
			return -- hedges and chairs don't crater; glass shatters whole instead (shatter above)
		end
		if (workspace.CurrentCamera.CFrame.Position - at).Magnitude > REACH or not fresh(at) then
			return
		end
		impact(
			at,
			material,
			if type(strength) == "number" then math.clamp(strength, 0, 1) else 0.5,
			through == true,
			normal.Unit,
			if typeof(velocity) == "Vector3" then velocity else Vector3.zero,
			if typeof(color) == "Color3" then color else Color3.fromRGB(180, 172, 162),
			character
		)
	end)
end

return WallImpactFx
