-- Stylized dust, after FX model sheets and the "Smoke Effects" tutorials: dust is drawn as stacked
-- puffs, not a soft blur. A blast happens in three beats:
--   1. streaks: puffs shoot out stretched along their direction like tapered dust streaks
--   2. billow: as they slow down they round out and swell into puffs
--   3. break up: thinning out, each puff splits into smaller ones that drift apart and fade
-- Two tones (some puffs a shade darker) give it a flat, cel-shaded look. Near the ground a low skirt
-- of dust rolls outward along it. One RenderStepped loop moves every puff; parts are local only.
local RunService = game:GetService("RunService")

local PuffFx = {}

local BLACK = Color3.new(0, 0, 0)
local MAX_PUFFS = 260

type Puff = {
	Part: BasePart,
	Mesh: SpecialMesh,
	Pos: Vector3,
	Vel: Vector3,
	Speed0: number,
	Size: number,
	Grow: number,
	Age: number,
	Life: number,
	Drag: number,
	Lift: number,
	Flat: number, -- 1 = round, <1 squashed (ground skirt)
	Alpha: number, -- most opaque it gets
	Split: boolean, -- breaks into smaller puffs as it thins
	Look: Vector3,
}
local puffs: { Puff } = {}

local folder = Instance.new("Folder")
folder.Name = "PuffFx"
folder.Parent = workspace

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Include

local function spawn(
	pos: Vector3,
	vel: Vector3,
	size: number,
	color: Color3,
	life: number,
	opts: { Grow: number?, Drag: number?, Lift: number?, Flat: number?, Alpha: number?, Split: boolean? }?
)
	if #puffs >= MAX_PUFFS then
		return
	end
	local o = opts or {}
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.Size = Vector3.one
	part.Transparency = 1
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Scale = Vector3.one * size
	mesh.Parent = part
	part.CFrame = CFrame.new(pos)
	part.Parent = folder
	table.insert(puffs, {
		Part = part,
		Mesh = mesh,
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
		p.Pos += p.Vel * dt
		local speed = p.Vel.Magnitude
		if speed > 0.5 then
			p.Look = p.Vel.Unit
		end
		-- Stretched along its path while fast (a streak), rounder and bigger as it slows (a puff).
		local stretch = 1 + 2.6 * math.clamp(speed / p.Speed0, 0, 1)
		local size = p.Size * (1 + p.Grow * (1 - math.exp(-2.4 * p.Age)))
		p.Mesh.Scale = Vector3.new(size, size * p.Flat, size * stretch)
		p.Part.CFrame = CFrame.lookAt(p.Pos, p.Pos + p.Look)
		-- Pops in, holds, then thins out over the last part of its life.
		local fadeIn = math.clamp(p.Age / 0.06, 0, 1)
		local fadeOut = math.clamp((t - 0.5) / 0.5, 0, 1)
		p.Part.Transparency = 1 - (1 - p.Alpha) * fadeIn * (1 - fadeOut ^ 1.5)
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
				})
			end
		end
	end
end)

-- A dust blast at `at`. `dir` = the main way it blows (the flight on a smash-through, else out of
-- the wall); `k` 0-1 = how hard. `through` also blows a smaller burst out the far side.
function PuffFx.blast(at: Vector3, dir: Vector3, normal: Vector3, color: Color3, k: number, through: boolean)
	local dust = color:Lerp(Color3.fromRGB(205, 192, 170), 0.45) -- towards a warm dusty tan
	local shade = dust:Lerp(BLACK, 0.18)
	local up = if math.abs(dir.Y) < 0.95 then dir:Cross(Vector3.yAxis).Unit else Vector3.xAxis
	local side = dir:Cross(up).Unit
	local function burst(center: Vector3, d: Vector3, count: number, speed: number, size: number)
		for _ = 1, count do
			local spread = (up * (math.random() - 0.5) + side * (math.random() - 0.5)) * 1.1
			local v = (d + spread).Unit * speed * (0.55 + math.random() * 0.7)
			spawn(
				center + spread * 0.6,
				v,
				size * (0.7 + math.random() * 0.6),
				if math.random() < 0.3 then shade else dust,
				1.3 + math.random() * 0.9
			)
		end
	end
	local speed = (if through then 26 else 16) * (0.7 + 0.5 * k)
	local size = (if through then 1.1 else 0.8) * (0.8 + 0.5 * k)
	burst(at + dir * 0.8, dir, math.floor((if through then 9 else 5) + 5 * k), speed, size)
	if through then
		burst(at + normal * 0.8, normal, math.floor(3 + 3 * k), speed * 0.5, size * 0.8)
	end
	-- Ground skirt: a low roll of dust spreading out along the floor if it's close below.
	local map = workspace:FindFirstChild("Map")
	if map then
		groundParams.FilterDescendantsInstances = { map, workspace.Terrain }
		local ground = workspace:Raycast(at, Vector3.new(0, -7, 0), groundParams)
		if ground then
			local base = ground.Position + Vector3.yAxis * 0.4
			local n = math.floor(4 + 3 * k)
			for i = 1, n do
				local angle = (i / n) * math.pi * 2 + math.random() * 0.6
				local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
				out = (out + Vector3.new(dir.X, 0, dir.Z) * 0.8).Unit
				spawn(
					base + out * 0.6,
					out * (8 + 8 * k) * (0.6 + math.random() * 0.6),
					size * 1.1,
					dust,
					1.6 + math.random(),
					{
						Grow = 1.4,
						Drag = 2.2,
						Lift = 0.3,
						Flat = 0.45,
						Alpha = 0.5,
					}
				)
			end
		end
	end
end

return PuffFx
