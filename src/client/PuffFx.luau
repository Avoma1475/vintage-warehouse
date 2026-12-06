-- Stylized dust, after FX model sheets and the "Smoke Effects" tutorials: dust is drawn as stacked
-- puffs, not a soft blur. A blast happens in three beats:
--   1. streaks: puffs shoot out stretched along their direction like tapered dust streaks
--   2. billow: as they slow down they round out and swell into puffs
--   3. break up: thinning out, each puff splits into smaller ones that drift apart and fade
-- Two tones (some puffs a shade darker) give it a flat, cel-shaded look. Near the ground a low skirt
-- of dust (in the floor's colour) rolls outward along it.
-- It fits its surroundings (Surroundings context): outdoors the dust rises and drifts off with the
-- wind; indoors it can't rise past the ceiling, spreads along it and the floor, hangs thicker and
-- lingers longer. Puffs never sink through the floor, poke through the ceiling, or pass back through
-- the wall they burst from (except through the hole). A new blast shoves older dust out of the way.
-- One RenderStepped loop moves every puff; parts are local only.
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")

local Surroundings = require(script.Parent.Surroundings)

local PuffFx = {}

local BLACK = Color3.new(0, 0, 0)
local MAX_PUFFS = 200 -- each puff is two parts (core + soft halo)
local HALO = 1.45 -- the halo is this much bigger than the core
local HAZE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

type Wall = { Point: Vector3, Normal: Vector3, Hole: number }
type Puff = {
	Part: BasePart,
	Mesh: SpecialMesh,
	Halo: BasePart, -- a bigger, faint shell round the core: gives every puff a soft edge
	HaloMesh: SpecialMesh,
	Roll: number, -- slow turn about its path, so the grain drifts instead of sitting still
	Spin: number,
	Pos: Vector3,
	Vel: Vector3,
	Speed0: number,
	Size: number,
	Grow: number,
	Age: number,
	Life: number,
	Drag: number,
	Lift: number,
	Flat: number, -- 1 = round, <1 squashed (ground skirt, or spread along a ceiling)
	Alpha: number, -- most opaque it gets
	Split: boolean, -- breaks into smaller puffs as it thins
	Look: Vector3,
	Floor: number?,
	Ceiling: number?,
	Wind: Vector3,
	Wall: Wall?,
	Side: number, -- which side of Wall it's on (+1 / -1)
}
local puffs: { Puff } = {}

local folder = Instance.new("Folder")
folder.Name = "PuffFx"
folder.Parent = workspace

type Opts = {
	Grow: number?,
	Drag: number?,
	Lift: number?,
	Flat: number?,
	Alpha: number?,
	Split: boolean?,
	Floor: number?,
	Ceiling: number?,
	Wind: Vector3?,
	Wall: Wall?,
}

local function spawn(pos: Vector3, vel: Vector3, size: number, color: Color3, life: number, opts: Opts?)
	if #puffs >= MAX_PUFFS then
		return
	end
	local o: Opts = opts or {}
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	-- Sand: matte and grainy, so it reads as dust rather than a plastic ball. A little tint jitter
	-- per puff breaks up the flat look.
	part.Material = Enum.Material.Sand
	part.Color = color:Lerp(if math.random() < 0.5 then BLACK else Color3.new(1, 1, 1), math.random() * 0.07)
	part.Size = Vector3.one
	part.Transparency = 1
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Scale = Vector3.one * size
	mesh.Parent = part
	part.CFrame = CFrame.new(pos)
	part.Parent = folder
	local halo = part:Clone()
	halo.Material = Enum.Material.SmoothPlastic
	halo.Color = part.Color:Lerp(Color3.new(1, 1, 1), 0.08)
	local haloMesh = halo:FindFirstChildOfClass("SpecialMesh") :: SpecialMesh
	haloMesh.Scale = Vector3.one * size * HALO
	halo.Parent = part
	local wall = o.Wall
	table.insert(puffs, {
		Part = part,
		Mesh = mesh,
		Halo = halo,
		HaloMesh = haloMesh,
		Roll = math.random() * math.pi * 2,
		Spin = (math.random() - 0.5) * 1.6,
		Pos = pos,
		Vel = vel,
		Speed0 = math.max(vel.Magnitude, 0.1),
		Size = size,
		Grow = o.Grow or 1.8,
		Age = 0,
		Life = life,
		Drag = o.Drag or 3.2,
		Lift = o.Lift or 1.6,
		Flat = o.Flat or 1,
		Alpha = o.Alpha or 0.38,
		Split = if o.Split == nil then true else o.Split,
		Look = if vel.Magnitude > 0.1 then vel.Unit else Vector3.zAxis,
		Floor = o.Floor,
		Ceiling = o.Ceiling,
		Wind = o.Wind or Vector3.zero,
		Wall = wall,
		Side = if wall and (pos - wall.Point):Dot(wall.Normal) < 0 then -1 else 1,
	})
end

RunService.RenderStepped:Connect(function(dt)
	for i = #puffs, 1, -1 do
		local p = puffs[i]
		p.Age += dt
		local t = p.Age / p.Life
		if t >= 1 then
			p.Part:Destroy()
			table.remove(puffs, i)
			continue
		end
		p.Vel *= math.exp(-p.Drag * dt)
		p.Vel += Vector3.new(0, p.Lift * dt, 0)
		-- Wind takes over as the blast dies down.
		p.Pos += (p.Vel + p.Wind * math.clamp(p.Age / 0.8, 0, 1)) * dt
		local size = p.Size * (1 + p.Grow * (1 - math.exp(-2.4 * p.Age)))
		local half = size * p.Flat * 0.5
		-- Floor: rolls along it instead of sinking in.
		if p.Floor and p.Pos.Y - half < p.Floor then
			p.Pos = Vector3.new(p.Pos.X, p.Floor + half, p.Pos.Z)
			p.Vel = Vector3.new(p.Vel.X * 1.02, math.max(p.Vel.Y, 0), p.Vel.Z * 1.02)
		end
		-- Ceiling: stops rising and spreads out flat along it.
		if p.Ceiling and p.Pos.Y + half > p.Ceiling then
			p.Pos = Vector3.new(p.Pos.X, p.Ceiling - half, p.Pos.Z)
			p.Vel = Vector3.new(p.Vel.X, math.min(p.Vel.Y, 0), p.Vel.Z)
			p.Lift = 0
			p.Flat = math.min(p.Flat, 0.6)
			p.Grow += 0.4 * dt
		end
		-- The wall it burst from: only the hole lets it through.
		local wall = p.Wall
		if wall then
			local d = (p.Pos - wall.Point):Dot(wall.Normal)
			local side = if d < 0 then -1 else 1
			if side ~= p.Side then
				local lateral = (p.Pos - wall.Normal * d - wall.Point).Magnitude
				if lateral > wall.Hole then
					p.Pos -= wall.Normal * (d - p.Side * 0.3)
					local into = p.Vel:Dot(wall.Normal)
					p.Vel -= wall.Normal * into * 1.4 -- bounce off and fan out along the wall
				else
					p.Side = side -- went through the hole
				end
			end
		end
		local speed = p.Vel.Magnitude
		if speed > 0.5 then
			p.Look = p.Vel.Unit
		end
		-- Stretched along its path while fast (a streak), rounder and bigger as it slows (a puff).
		local stretch = 1 + 2.6 * math.clamp(speed / p.Speed0, 0, 1)
		p.Mesh.Scale = Vector3.new(size, size * p.Flat, size * stretch)
		-- The halo stretches less, so a streak still has a soft round head.
		local soft = size * HALO
		p.HaloMesh.Scale = Vector3.new(soft, soft * p.Flat, soft * (1 + (stretch - 1) * 0.55))
		p.Roll += p.Spin * dt
		local cf = CFrame.lookAt(p.Pos, p.Pos + p.Look) * CFrame.Angles(0, 0, p.Roll)
		p.Part.CFrame = cf
		p.Halo.CFrame = cf
		-- Pops in, holds, then thins out over the last part of its life.
		local fadeIn = math.clamp(p.Age / 0.06, 0, 1)
		local fadeOut = math.clamp((t - 0.5) / 0.5, 0, 1)
		local opacity = (1 - p.Alpha) * fadeIn * (1 - fadeOut ^ 1.5)
		p.Part.Transparency = 1 - opacity
		p.Halo.Transparency = 1 - opacity * 0.35
		-- Thinning out: holes appear and it divides into smaller puffs drifting apart.
		if p.Split and t > 0.55 then
			p.Split = false
			for _ = 1, 2 do
				local drift = Vector3.new(math.random() - 0.5, math.random() * 0.4, math.random() - 0.5) * 3
				spawn(p.Pos + drift * 0.3 * size, p.Vel * 0.5 + drift, size * 0.45, p.Part.Color, p.Life * 0.5, {
					Grow = 0.8,
					Drag = 2,
					Lift = p.Lift,
					Flat = p.Flat,
					Alpha = p.Alpha + 0.15,
					Split = false,
					Floor = p.Floor,
					Ceiling = p.Ceiling,
					Wind = p.Wind,
					Wall = p.Wall,
				})
			end
		end
	end
end)

-- Shoves existing dust away from a new impact (the air gets pushed around).
function PuffFx.disturb(at: Vector3, radius: number, strength: number)
	for _, p in puffs do
		local away = p.Pos - at
		local d = away.Magnitude
		if d < radius and d > 0.1 then
			p.Vel += away.Unit * strength * (1 - d / radius)
		end
	end
end

-- A dust blast at `at`. `dir` = the main way it blows (the flight on a smash-through, else out of
-- the wall); `k` 0-1 = how hard; `hole` = the hole's radius (dust may pass the wall only there).
-- `through` also blows a smaller burst out the near side. Each side of the wall is probed on its own
-- (a smash into a house has the room's floor and ceiling on the far side, the lawn on the near one).
function PuffFx.blast(
	at: Vector3,
	dir: Vector3,
	normal: Vector3,
	color: Color3,
	k: number,
	through: boolean,
	hole: number,
	amount: number?
)
	-- How much dusty material broke (DestructionFx: plaster > stone > wood > hedge; 1 = a plain wall)
	-- sets how many puffs; the hole's size sets how big they are.
	local much = amount or 1
	local scale = math.clamp(hole / 3, 0.6, 1.5) * (0.55 + 0.45 * math.min(much, 1))
	local near = Surroundings.at(at + normal * 1)
	local far = if through then Surroundings.at(at + dir * 2) else near
	PuffFx.disturb(at, 14, 10 + 14 * k)
	-- Dust is the material's own colour, ground fine: a paler, greyer shade of it (red brick throws
	-- up pinkish dust, white plaster near-white, wood sawdust tan).
	local lum = color.R * 0.3 + color.G * 0.59 + color.B * 0.11
	local dust = color:Lerp(Color3.new(lum, lum, lum), 0.3):Lerp(Color3.fromRGB(236, 230, 218), 0.25)
	local shade = dust:Lerp(BLACK, 0.18)
	local wall: Wall = { Point = at, Normal = normal, Hole = if through then hole else 0 }
	local up = if math.abs(dir.Y) < 0.95 then dir:Cross(Vector3.yAxis).Unit else Vector3.xAxis
	local side = dir:Cross(up).Unit
	-- Indoors: no rising, thicker, hangs around longer. Outdoors: rises, blows away with the wind.
	local function settings(c: Surroundings.Context): Opts
		return {
			Lift = if c.Indoor then 0.4 else 1.8,
			Alpha = if c.Indoor then 0.32 else 0.4,
			Drag = if c.Indoor then 3.8 else 3.2,
			Floor = c.Floor,
			Ceiling = c.Ceiling,
			Wind = c.Wind,
			Wall = wall,
		}
	end
	local function burst(
		c: Surroundings.Context,
		center: Vector3,
		d: Vector3,
		count: number,
		speed: number,
		size: number
	)
		local opts = settings(c)
		for _ = 1, count do
			local spread = (up * (math.random() - 0.5) + side * (math.random() - 0.5)) * 1.1
			local v = (d + spread).Unit * speed * (0.55 + math.random() * 0.7)
			spawn(
				center + spread * 0.6,
				v,
				size * (0.7 + math.random() * 0.6),
				if math.random() < 0.3 then shade else dust,
				(1.3 + math.random() * 0.9) * (if c.Indoor then 1.5 else 1),
				opts
			)
		end
	end
	local speed = (if through then 26 else 16) * (0.7 + 0.5 * k)
	local size = (if through then 1.1 else 0.8) * (0.8 + 0.5 * k) * scale
	-- A faint haze behind the puffs: the fine dust that hangs in the air, so the blast has depth and
	-- doesn't look like a few balls floating in clean air.
	local hazeAt = Instance.new("Attachment")
	hazeAt.WorldPosition = at + dir * 1.5
	hazeAt.Parent = workspace.Terrain
	local haze = Instance.new("ParticleEmitter")
	haze.Texture = HAZE_TEXTURE
	haze.Color = ColorSequence.new(dust:Lerp(Color3.new(1, 1, 1), 0.1))
	haze.LightEmission = 0
	haze.LightInfluence = 1
	haze.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, (3 + 3 * k) * scale),
		NumberSequenceKeypoint.new(1, (9 + 7 * k) * scale),
	})
	haze.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.15, if far.Indoor then 0.78 else 0.84),
		NumberSequenceKeypoint.new(1, 1),
	})
	local linger = if far.Indoor then 1.5 else 1
	haze.Lifetime = NumberRange.new(1.6 * linger, 2.6 * linger)
	haze.Speed = NumberRange.new(3, 6 + 6 * k)
	haze.SpreadAngle = Vector2.new(60, 60)
	haze.Drag = 2.5
	haze.Acceleration = far.Wind * 0.6 + Vector3.yAxis * (if far.Indoor then 0 else 1)
	haze.Rotation = NumberRange.new(0, 360)
	haze.RotSpeed = NumberRange.new(-20, 20)
	haze.EmissionDirection = Enum.NormalId.Front
	hazeAt.CFrame = CFrame.lookAt(hazeAt.Position, hazeAt.Position + dir)
	haze.Enabled = false
	haze.Parent = hazeAt
	haze:Emit(math.floor((4 + 5 * k) * much))
	Debris:AddItem(hazeAt, 4.5)
	burst(far, at + dir * 0.8, dir, math.max(math.floor(((if through then 9 else 5) + 5 * k) * much), 2), speed, size)
	if through then
		burst(near, at + normal * 0.8, normal, math.floor((3 + 3 * k) * much), speed * 0.5, size * 0.8)
	end
	-- Ground skirt: a low roll of dust spreading out along the floor, tinted by the floor itself.
	local c = far
	if c.Floor and at.Y - c.Floor < 7 then
		local skirt = if c.FloorColor then dust:Lerp(c.FloorColor, 0.4) else dust
		local base = Vector3.new(at.X + dir.X, c.Floor + 0.4, at.Z + dir.Z)
		local opts = settings(c)
		opts.Grow = 1.4
		opts.Drag = 2.2
		opts.Lift = if c.Indoor then 0.1 else 0.3
		opts.Flat = 0.45
		opts.Alpha = (opts.Alpha :: number) + 0.12
		local n = math.floor(((if c.Indoor then 6 else 4) + 3 * k) * much)
		for i = 1, n do
			local angle = (i / n) * math.pi * 2 + math.random() * 0.6
			local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
			out = (out + Vector3.new(dir.X, 0, dir.Z) * 0.8).Unit
			spawn(
				base + out * 0.6,
				out * (8 + 8 * k) * (0.6 + math.random() * 0.6),
				size * 1.1,
				skirt,
				(1.6 + math.random()) * (if c.Indoor then 1.5 else 1),
				opts
			)
		end
	end
end

return PuffFx
