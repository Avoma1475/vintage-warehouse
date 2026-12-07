-- Blood and surface damage from ragdoll slams, built on each client (purely cosmetic).
-- Everything reacts to what was hit and how:
--   * the surface type decides the damage: grass/dirt digs craters and trenches, stone cracks and
--     chips, wood splinters, glass cracks into a web, hedges burst into leaves, plastic/metal scuffs
--   * the landing decides the shape: steep landings dig round craters, shallow fast ones stretch
--     them along the travel direction and pile dirt up ahead; a body lying flat leaves a longer print
--   * drag lines follow the sliding body: wider when it slides sideways, tapering as it slows, a
--     trench on soil and scuffs/smears on hard ground, with a mound where it stops
--   * blood soaks into soil and leaves, beads and runs on glass and plastic; glancing drops leave
--     teardrop splats; drips run down walls only as far as the wall goes; blood on a ceiling drips
-- Nothing floats: every mark checks the real surface under it (shrinking or skipping where there's
-- an edge or a gap) and is attached to the part it's on, so it vanishes if that part is destroyed
-- and moves with it if it's knocked loose. Parts are budgeted (Config.Gore.MaxParts) and fade out.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local SurfaceLayers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("SurfaceLayers"))
local CameraShake = require(script.Parent.CameraShake)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local GoreFx = {}

local GORE = Config.Gore
local BLOOD = { Color3.fromRGB(156, 10, 16), Color3.fromRGB(122, 4, 10), Color3.fromRGB(92, 0, 6) }
local BLACK = Color3.new(0, 0, 0)
local DIRT = Color3.fromRGB(92, 64, 42)
local MUD = Color3.fromRGB(64, 44, 30)
-- Freshly turned earth: lighter and warmer than DIRT (the Ground material renders dark from above).
local EARTH = Color3.fromRGB(134, 96, 62)
local TURF = Color3.fromRGB(78, 128, 48) -- torn grass, a shade darker than the lawn
local GRASS = Color3.fromRGB(96, 145, 58)
local LEAF = Color3.fromRGB(58, 104, 40)
local CHUNK_GROUP = "ChairDebris" -- registered by the server: doesn't hit ragdolls or each other

local folder = Instance.new("Folder")
folder.Name = "GoreFx"
folder.Parent = workspace

------------------------------------------------------------------------------------------------
-- Surfaces
------------------------------------------------------------------------------------------------
type Kind = "Soil" | "Foliage" | "Stone" | "Wood" | "Glass" | "Fabric" | "Hard"

local KIND: { [Enum.Material]: Kind } = {
	[Enum.Material.Grass] = "Soil",
	[Enum.Material.Ground] = "Soil",
	[Enum.Material.Mud] = "Soil",
	[Enum.Material.Sand] = "Soil",
	[Enum.Material.Snow] = "Soil",
	[Enum.Material.LeafyGrass] = "Foliage",
	[Enum.Material.Concrete] = "Stone",
	[Enum.Material.Slate] = "Stone",
	[Enum.Material.Brick] = "Stone",
	[Enum.Material.Cobblestone] = "Stone",
	[Enum.Material.Granite] = "Stone",
	[Enum.Material.Marble] = "Stone",
	[Enum.Material.Pavement] = "Stone",
	[Enum.Material.Rock] = "Stone",
	[Enum.Material.Basalt] = "Stone",
	[Enum.Material.Limestone] = "Stone",
	[Enum.Material.Sandstone] = "Stone",
	[Enum.Material.Asphalt] = "Stone",
	[Enum.Material.Wood] = "Wood",
	[Enum.Material.WoodPlanks] = "Wood",
	[Enum.Material.Glass] = "Glass",
	[Enum.Material.Ice] = "Glass",
	[Enum.Material.Fabric] = "Fabric",
}

-- How blood behaves on each surface: size, how much darker it soaks in, shine, how much it drips and
-- how far drips run, and how many extra blobs make the splat irregular.
local BLOOD_ON: { [Kind]: { Size: number, Darken: number, Shine: number, Drip: number, Run: number, Blobs: number } } =
	{
		Soil = { Size = 0.85, Darken = 0.35, Shine = 0, Drip = 0, Run = 0, Blobs = 2 },
		Foliage = { Size = 0.45, Darken = 0.45, Shine = 0, Drip = 0, Run = 0, Blobs = 0 },
		Fabric = { Size = 0.7, Darken = 0.3, Shine = 0, Drip = 0.3, Run = 0.4, Blobs = 1 },
		Wood = { Size = 0.95, Darken = 0.15, Shine = 0.04, Drip = 0.8, Run = 0.8, Blobs = 3 },
		Stone = { Size = 1, Darken = 0.1, Shine = 0.05, Drip = 0.9, Run = 1, Blobs = 3 },
		Glass = { Size = 1.05, Darken = 0, Shine = 0.25, Drip = 1.4, Run = 1.8, Blobs = 3 },
		Hard = { Size = 1, Darken = 0, Shine = 0.15, Drip = 1.1, Run = 1.3, Blobs = 3 },
	}

type Surface =
	{ Part: BasePart?, Position: Vector3, Normal: Vector3, Kind: Kind, Color: Color3, Material: Enum.Material }

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.CollisionGroup = "Ragdolled" -- passes through chair pieces, turf chunks and voxel debris

local function refreshFilter()
	local ignore: { Instance } = { folder }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	for _, name in { "NPCs", "AimArc" } do
		local inst = workspace:FindFirstChild(name)
		if inst then
			table.insert(ignore, inst)
		end
	end
	rayParams.FilterDescendantsInstances = ignore
end

local function fromHit(hit: RaycastResult): Surface
	local part = if hit.Instance:IsA("BasePart") then hit.Instance else nil
	return {
		Part = part,
		Position = hit.Position,
		Normal = hit.Normal,
		Kind = KIND[hit.Material] or "Hard",
		Color = if part then part.Color else Color3.fromRGB(150, 150, 150),
		Material = hit.Material,
	}
end

-- What's actually under `at` (looking back along the normal, deep enough to find the back of a
-- fresh dent if the wall was just broken there).
local function probe(at: Vector3, normal: Vector3, depth: number?): Surface?
	local hit = workspace:Raycast(at + normal * 0.6, -normal * (depth or 1.4), rayParams)
	return if hit then fromHit(hit) else nil
end

-- True if the surface under `point` is flush with the plane through `origin` (no edge, gap or step).
local function supported(point: Vector3, origin: Vector3, normal: Vector3): boolean
	local hit = workspace:Raycast(point + normal * 0.5, -normal * 1.0, rayParams)
	if not hit or hit.Normal:Dot(normal) < 0.92 then
		return false
	end
	return math.abs((hit.Position - origin):Dot(normal)) < 0.15
end

local function tangent(normal: Vector3): Vector3
	local helper = if math.abs(normal.Y) > 0.9 then Vector3.zAxis else Vector3.yAxis
	return helper:Cross(normal).Unit
end

local function inPlane(v: Vector3, normal: Vector3): Vector3?
	local p = v - normal * v:Dot(normal)
	return if p.Magnitude > 0.05 then p.Unit else nil
end

-- Biggest scale (1, 0.7, 0.49, ...) at which an ellipse of radii (major along `axis`, minor across)
-- sits fully on the surface; nil if even `minScale` hangs off an edge.
local function fitEllipse(
	center: Vector3,
	normal: Vector3,
	axis: Vector3,
	major: number,
	minor: number,
	minScale: number
): number?
	local cross = normal:Cross(axis)
	local scale = 1
	while scale >= minScale do
		local ok = supported(center, center, normal)
		local samples = 8
		for i = 1, samples do
			if not ok then
				break
			end
			local a = (i / samples) * math.pi * 2
			local p = center + axis * math.cos(a) * major * scale + cross * math.sin(a) * minor * scale
			ok = supported(p, center, normal)
		end
		if ok then
			return scale
		end
		scale *= 0.7
	end
	return nil
end

local function isWall(normal: Vector3): boolean
	return math.abs(normal.Y) < 0.6
end

------------------------------------------------------------------------------------------------
-- Parts, attachment and budget
------------------------------------------------------------------------------------------------
local budget: { BasePart } = {}

-- Tables, chairs, pans and signs: no blood, craters or trenches on or around them. They move (a
-- chair smashes and rebuilds), so a mark left there would float in mid-air or poke through them.
local furnitureParams = OverlapParams.new()
furnitureParams.FilterType = Enum.RaycastFilterType.Include
local function stations(): Instance?
	local map = workspace:FindFirstChild("Map")
	return map and map:FindFirstChild("Stations")
end
local function nearFurniture(at: Vector3, radius: number): boolean
	local found = stations()
	if not found then
		return false
	end
	furnitureParams.FilterDescendantsInstances = { found }
	return #workspace:GetPartBoundsInRadius(at, radius, furnitureParams) > 0
end
local function isFurniture(part: Instance): boolean
	local found = stations()
	return found ~= nil and part:IsDescendantOf(found)
end

local function fadeAway(part: BasePart, after: number, shrink: boolean?)
	task.delay(after, function()
		if not part.Parent then
			return
		end
		-- Debris and rocks shrink away; flat marks fade out. Parts riding on them (a turf slab's grass
		-- cap, a crater lip's wedges) fade with them: at once on a shrinking slab, so nothing hangs in
		-- the air as it shrinks under them.
		for _, child in part:GetChildren() do
			if child:IsA("BasePart") then
				TweenService:Create(child, TweenInfo.new(if shrink then 0.12 else 1.5), { Transparency = 1 }):Play()
			end
		end
		local tween = if shrink
			then TweenService:Create(
				part,
				TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Size = part.Size * 0.05, Transparency = 0.6 }
			)
			else TweenService:Create(part, TweenInfo.new(1.5), { Transparency = 1 })
		tween.Completed:Connect(function()
			part:Destroy()
		end)
		tween:Play()
	end)
end

-- Marks live under the part they're on: destroyed with it, and welded so they ride along if it moves
-- (chairs get knocked loose). Loose debris and particles live in our own folder.
local function attach(part: BasePart, surface: BasePart?)
	if not surface or not surface.Parent then
		part.Parent = folder
		return
	end
	local group = stations()
	if not surface.Anchored or (group and surface:IsDescendantOf(group)) then
		part.Anchored = false
		part.Massless = true
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = surface
		weld.Part1 = part
		weld.Parent = part
	end
	part.Parent = surface
end

-- Flat marks pass the SurfaceLayers slot their height came from, so it frees up when they go.
local function make(
	props: { [string]: any },
	lifetime: number,
	surface: BasePart?,
	shrink: boolean?,
	slot: SurfaceLayers.Slot?
): BasePart
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(part :: any)[k] = v
	end
	attach(part, surface)
	table.insert(budget, part)
	while #budget > GORE.MaxParts do
		local oldest = table.remove(budget, 1)
		if oldest then
			oldest:Destroy()
		end
	end
	fadeAway(part, lifetime, shrink)
	if slot then
		SurfaceLayers.bind(slot, part)
	end
	return part
end

-- A height for a flat mark on a surface (see SurfaceLayers): never level with a mark it overlaps.
local function layer(
	at: Vector3,
	normal: Vector3,
	footprint: SurfaceLayers.Footprint,
	life: number,
	group: any?,
	look: string?,
	top: number?
): SurfaceLayers.Slot
	return SurfaceLayers.reserve(at, normal, footprint, { Group = group, Look = look, Life = life, Top = top })
end

-- Frames on a surface. `flat` has X = the normal (discs: Roblox cylinders run along X).
-- `onSurface` has Y = the normal and Z along `along` (strips, drips, cracks).
local function flat(at: Vector3, normal: Vector3, spin: number): CFrame
	return CFrame.fromMatrix(at, normal, tangent(normal)) * CFrame.Angles(spin, 0, 0)
end

local function onSurface(at: Vector3, normal: Vector3, along: Vector3): CFrame
	local dir = inPlane(along, normal) or tangent(normal)
	return CFrame.fromMatrix(at, dir:Cross(normal), normal)
end

local function burst(at: Vector3, color: Color3, count: number, speed: number, size: number, texture: string?)
	local holder = make({ Transparency = 1, Size = Vector3.one, Position = at }, 2)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = texture or "rbxasset://textures/particles/smoke_main.dds"
	emitter.Color = ColorSequence.new(color)
	emitter.Size =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, size * 2.4) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.35, 0.75)
	emitter.Speed = NumberRange.new(speed * 0.4, speed)
	emitter.Drag = 3
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = holder
	emitter:Emit(count)
end

-- Dust from an impact, sized and counted by how hard it was (`k` 0-1): a light knock throws none.
local function dusty(k: number, at: Vector3, color: Color3, count: number, speed: number, size: number)
	local force = math.clamp((k - 0.12) / 0.45, 0, 1.3)
	local n = math.floor(count * force)
	if n >= 2 then
		burst(at, color, n, speed * (0.6 + 0.4 * force), size * (0.6 + 0.5 * force))
	end
end

-- Loose bits thrown from an impact (turf, chips, splinters, shards, leaves), biased along `along`.
local function debris(surface: Surface, along: Vector3, count: number, k: number)
	local n = surface.Normal
	for _ = 1, count do
		local size = 0.5 + math.random() * (0.8 + k)
		local material, color, shape, transparency
		if surface.Kind == "Soil" and math.random() < 0.3 then
			-- A torn tuft of grass blades.
			material, color = Enum.Material.Grass, GRASS:Lerp(Color3.new(1, 1, 1), math.random() * 0.15)
			shape = Vector3.new(0.08, 0.5 + math.random() * 0.5, 0.25 + math.random() * 0.2)
		elseif surface.Kind == "Soil" then
			local grassy = math.random() < 0.55
			material = if grassy then Enum.Material.Grass else Enum.Material.Ground
			color = if grassy then GRASS else DIRT
			shape = Vector3.new(size, size * (0.4 + math.random() * 0.4), size * (0.7 + math.random() * 0.6))
		elseif surface.Kind == "Wood" then
			material, color = surface.Material, surface.Color
			shape = Vector3.new(size * 0.25, size * 0.2, size * (1.4 + math.random()))
		elseif surface.Kind == "Glass" then
			material, color, transparency = Enum.Material.Glass, surface.Color, 0.35
			shape = Vector3.new(size * 0.7, 0.06, size * (0.5 + math.random()))
		elseif surface.Kind == "Foliage" then
			material, color = Enum.Material.LeafyGrass, LEAF
			shape = Vector3.one * size * 0.6
		else
			material, color = surface.Material, surface.Color:Lerp(BLACK, 0.1)
			size *= 0.6
			shape = Vector3.new(size, size * (0.5 + math.random() * 0.5), size * (0.6 + math.random() * 0.6))
		end
		local chunk = make({
			Anchored = false,
			CanCollide = true,
			CollisionGroup = CHUNK_GROUP,
			Material = material,
			Color = color,
			Transparency = transparency or 0,
			Size = shape,
			CFrame = CFrame.new(surface.Position + n * 0.6 + Vector3.new(math.random() - 0.5, 0, math.random() - 0.5))
				* CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6),
		}, 3 + math.random() * 2, nil, true)
		chunk.AssemblyLinearVelocity = along * (5 + math.random() * 14 * (1 + k))
			+ Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 22
			+ n * (14 + math.random() * 22 * (1 + k))
		chunk.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 30
	end
end

------------------------------------------------------------------------------------------------
-- Blood
------------------------------------------------------------------------------------------------
local function bloodColor(index: number, kind: Kind): Color3
	return BLOOD[index]:Lerp(BLACK, BLOOD_ON[kind].Darken)
end

local function disc(
	at: Vector3,
	normal: Vector3,
	diameter: number,
	color: Color3,
	shine: number,
	surface: BasePart?,
	group: any
)
	-- Fresh blood is bright and wet; it darkens and loses its shine as it dries. Each disc dries at its
	-- own pace, so no two share a look: every one gets its own height.
	local wet = color:Lerp(Color3.fromRGB(205, 18, 22), 0.35)
	local life = GORE.SplatSeconds + math.random() * 4
	local thick = SurfaceLayers.THIN
	local slot = layer(at, normal, diameter / 2, life, group)
	local part = make({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = math.max(shine, 0.12),
		Color = wet,
		Size = Vector3.new(thick, diameter, diameter),
		CFrame = flat(at + normal * SurfaceLayers.offset(slot, thick), normal, math.random() * math.pi * 2),
	}, life, surface, false, slot)
	TweenService:Create(
		part,
		TweenInfo.new(4 + math.random() * 4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Color = color:Lerp(Color3.fromRGB(40, 4, 6), 0.35), Reflectance = shine * 0.5 }
	):Play()
	return part
end

-- How far a drip can run straight down a wall from `at` before the wall ends or turns.
local function runRoom(at: Vector3, normal: Vector3, down: Vector3, wanted: number): number
	local room = 0
	while room < wanted do
		local nextRoom = room + 0.2
		if not supported(at + down * nextRoom, at, normal) then
			break
		end
		room = nextRoom
	end
	return room
end

local function drip(at: Vector3, normal: Vector3, width: number, surface: Surface)
	local down = inPlane(-Vector3.yAxis, normal)
	if not down then
		return
	end
	local profile = BLOOD_ON[surface.Kind]
	local length = runRoom(at, normal, down, (0.5 + math.random() * 2) * profile.Run)
	if length < 0.25 then
		return
	end
	-- Its slot covers the whole run it will grow to.
	local life = GORE.SplatSeconds + 3
	local slot = layer(at + down * (length / 2), normal, SurfaceLayers.strip(down, length + 0.1, width), life)
	local lift = SurfaceLayers.offset(slot, 0.03)
	local streak = make({
		Material = Enum.Material.SmoothPlastic,
		Reflectance = profile.Shine,
		Color = bloodColor(2, surface.Kind),
		Size = Vector3.new(width, 0.03, 0.05),
		CFrame = onSurface(at + normal * lift, normal, down),
	}, life, surface.Part, false, slot)
	-- Runny surfaces (glass) drip fast, absorbent ones slowly.
	local seconds = (0.8 + math.random() * 1.6) / math.max(profile.Run, 0.3)
	local t0 = os.clock()
	local conn
	conn = RunService.Heartbeat:Connect(function()
		local alpha = math.clamp((os.clock() - t0) / seconds, 0, 1)
		if not streak.Parent or alpha >= 1 then
			conn:Disconnect()
		end
		if streak.Parent and streak.Anchored then
			local eased = 1 - (1 - alpha) ^ 2
			local l = 0.05 + length * eased
			streak.Size = Vector3.new(width * (1 - 0.4 * eased), 0.03, l)
			streak.CFrame = onSurface(at + normal * lift + down * (l / 2), normal, down)
		end
	end)
end

local addDrop -- defined with the droplet simulation below

-- A splat that fits the surface: shrinks to stay on it, skips if it can't. `glance` (0-1) and
-- `slide` stretch it into a teardrop for drops that hit at a shallow angle.
local function splat(surface: Surface, size: number, glance: number?, slide: Vector3?)
	local profile = BLOOD_ON[surface.Kind]
	local at, n = surface.Position, surface.Normal
	if nearFurniture(at, size * 0.7) then
		return
	end
	size *= profile.Size
	local scale = fitEllipse(at, n, tangent(n), size / 2, size / 2, 0.35)
	if not scale then
		return
	end
	size *= scale
	local group = SurfaceLayers.group()
	disc(at, n, size, bloodColor(1, surface.Kind), profile.Shine, surface.Part, group)
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	for _ = 1, if size > 0.8 then profile.Blobs else math.min(profile.Blobs, 1) do
		local offset = (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * size * 0.6
		local blob = size * (0.35 + math.random() * 0.4)
		if supported(at + offset, at, n) then
			disc(at + offset, n, blob, bloodColor(math.random(1, 3), surface.Kind), profile.Shine, surface.Part, group)
		end
	end
	-- Tiny satellite drops flicked out around a big splat, so it isn't a clean round puddle.
	if size > 0.9 then
		for _ = 1, math.random(3, 6) do
			local angle = math.random() * math.pi * 2
			local dir = plane1 * math.cos(angle) + plane2 * math.sin(angle)
			local p = at + dir * size * (0.6 + math.random() * 0.7)
			if supported(p, at, n) then
				disc(
					p,
					n,
					size * (0.05 + math.random() * 0.1),
					bloodColor(math.random(1, 3), surface.Kind),
					profile.Shine,
					surface.Part,
					group
				)
			end
		end
	end
	-- Teardrop tail for glancing hits.
	local dir = slide and inPlane(slide, n)
	if glance and glance > 0.45 and dir then
		local tail = math.floor(2 + glance * 3)
		for i = 1, tail do
			local t = i / tail
			local p = at + dir * size * (0.4 + t * (0.8 + glance))
			if not supported(p, at, n) then
				break
			end
			disc(p, n, size * (0.7 - 0.5 * t), bloodColor(1, surface.Kind), profile.Shine, surface.Part, group)
		end
	end
	if isWall(n) and math.random() < profile.Drip then
		for _ = 1, if size > 1 then math.random(1, 3) else 1 do
			drip(at + plane1 * (math.random() - 0.5) * size * 0.6, n, math.clamp(size * 0.18, 0.07, 0.25), surface)
		end
	elseif n.Y < -0.5 and profile.Drip > 0 then
		-- On a ceiling or overhang the blood drips off and falls.
		for _ = 1, math.random(1, 2) do
			task.delay(0.4 + math.random() * 1.2, function()
				addDrop(at + n * 0.2, Vector3.new(0, -2, 0), 0.12 + math.random() * 0.08)
			end)
		end
	end
end

-- Spatter streaks radiating out from an impact across a wall, each checked against the surface.
local function spatter(surface: Surface, k: number, slide: Vector3)
	local at, n = surface.Position, surface.Normal
	local profile = BLOOD_ON[surface.Kind]
	if profile.Size < 0.6 then
		return -- leaves and fabric soak it up instead
	end
	if nearFurniture(at, 1.5 + 2 * k) then
		return
	end
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	local bias = inPlane(slide, n)
	local count = math.floor(6 + 7 * k)
	-- Streaks are all one colour and never change it, so they may share a height; their end drops
	-- (discs) take their own.
	local group = SurfaceLayers.group()
	local streakLook = SurfaceLayers.look(bloodColor(1, surface.Kind), Enum.Material.SmoothPlastic)
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.6
		local dir = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		-- Streaks run longer in the direction the body was moving.
		local along = if bias then math.max(dir:Dot(bias), 0) else 0
		local from = 0.25 + math.random() * 0.3
		local length = (0.4 + math.random() * (1 + 1.6 * k)) * (1 + along * 1.2)
		local width = 0.05 + math.random() * 0.09
		local room = 0
		while room < length and supported(at + dir * (from + room + 0.15), at, n) do
			room += 0.15
		end
		if room > 0.2 then
			for _, piece in { { 0, 1 }, { 0.5, 0.55 } } do
				local startAt = from + room * piece[1]
				local len = room * (1 - piece[1])
				local mid = at + dir * (startAt + len / 2)
				local w = width * piece[2]
				local slot = layer(mid, n, SurfaceLayers.strip(dir, len, w), GORE.SplatSeconds, group, streakLook)
				make({
					Material = Enum.Material.SmoothPlastic,
					Reflectance = profile.Shine,
					Color = bloodColor(1, surface.Kind),
					Size = Vector3.new(w, 0.03, len),
					CFrame = onSurface(mid + n * SurfaceLayers.offset(slot, 0.03), n, dir),
				}, GORE.SplatSeconds, surface.Part, false, slot)
			end
			disc(
				at + dir * (from + room),
				n,
				width * 2.2,
				bloodColor(2, surface.Kind),
				profile.Shine,
				surface.Part,
				group
			)
		end
	end
end

-- Flying droplets, simulated by raycast so each one splats exactly where it lands.
type Drop = { Part: BasePart, Pos: Vector3, Vel: Vector3, Size: number, Life: number }
local drops: { Drop } = {}

function addDrop(start: Vector3, velocity: Vector3, size: number)
	table.insert(drops, {
		Part = make({
			Material = Enum.Material.SmoothPlastic,
			Color = BLOOD[math.random(1, 2)],
			Reflectance = 0.15,
			Size = Vector3.new(size, size, size),
			Position = start,
		}, 3),
		Pos = start,
		Vel = velocity,
		Size = size,
		Life = 2.5,
	})
end

local function spray(surface: Surface, incoming: Vector3, count: number, k: number)
	local at, n = surface.Position, surface.Normal
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	local carry = (incoming - n * incoming:Dot(n)) * 0.25 -- some of the body's slide carries into it
	-- A fine red mist hanging for a moment where the blood bursts out.
	burst(at + n * 0.4, BLOOD[1], math.floor(4 + 10 * k), 6 + 8 * k, 0.5 + 0.5 * k)
	for _ = 1, count do
		local angle = math.random() * math.pi * 2
		local radial = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local dir, speed, start
		if isWall(n) then
			-- Against a wall: drops skim out across the surface and land in a ring around the impact.
			dir = (radial - n * (0.03 + math.random() * 0.22)).Unit -- zfight-ok: a direction tilt, not a position
			speed = (7 + math.random() * 12) * (0.7 + k * 0.6)
			start = at + n * 0.15
		else
			dir = (n * (0.35 + math.random() * 0.8) + radial * (0.3 + math.random() * 0.9)).Unit
			speed = (10 + math.random() * 26) * (0.6 + k)
			start = at + n * 0.5
		end
		addDrop(start, dir * speed + carry, 0.06 + math.random() ^ 2 * 0.3) -- mostly fine drops, a few fat ones
	end
end

RunService.Heartbeat:Connect(function(dt)
	if #drops == 0 then
		return
	end
	local gravity = Vector3.new(0, -workspace.Gravity, 0)
	for i = #drops, 1, -1 do
		local d = drops[i]
		d.Life -= dt
		local vel = d.Vel + gravity * dt
		local step = (d.Vel + vel) * 0.5 * dt
		local hit = workspace:Raycast(d.Pos, step, rayParams)
		if hit or d.Life <= 0 or not d.Part.Parent then
			if hit and not isFurniture(hit.Instance) then
				local surface = fromHit(hit)
				local speed = vel.Magnitude
				local glance = if speed > 1 then 1 - math.abs(vel.Unit:Dot(hit.Normal)) else 0
				local scale = if isWall(hit.Normal) then 1.3 + math.random() * 1.4 else 2.2 + math.random() * 2.5
				splat(surface, d.Size * scale, glance, vel)
			end
			d.Part:Destroy()
			table.remove(drops, i)
		else
			d.Pos += step
			d.Vel = vel
			local stretch = math.clamp(vel.Magnitude * 0.012, 1, 3) -- fast drops read as streaks
			d.Part.Size = Vector3.new(d.Size, d.Size, d.Size * stretch)
			d.Part.CFrame = CFrame.lookAt(d.Pos, d.Pos + vel)
		end
	end
end)

------------------------------------------------------------------------------------------------
-- Dug ground registry (so new damage cuts through old damage instead of overlapping it)
------------------------------------------------------------------------------------------------
type Circle = { Center: Vector3, Radius: number, Expires: number }
type Strip = { A: Vector3, B: Vector3, Half: number, Expires: number }
local circles: { Circle } = {}
local strips: { Strip } = {}
local flapParts: { BasePart } = {} -- crater rim flaps and mounds
local edgeParts: { BasePart } = {} -- trench grass edges

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function distanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local ap = Vector3.new(p.X - a.X, 0, p.Z - a.Z)
	local t = if ab.Magnitude > 1e-3 then math.clamp(ap:Dot(ab) / ab:Dot(ab), 0, 1) else 0
	return (ap - ab * t).Magnitude
end

local function prune()
	local now = os.clock()
	for i = #circles, 1, -1 do
		if circles[i].Expires < now then
			table.remove(circles, i)
		end
	end
	for i = #strips, 1, -1 do
		if strips[i].Expires < now then
			table.remove(strips, i)
		end
	end
end

local function inCrater(p: Vector3): boolean
	for _, c in circles do
		if flatDistance(p, c.Center) < c.Radius then
			return true
		end
	end
	return false
end

local function inTrench(p: Vector3): boolean
	for _, s in strips do
		if distanceToSegment(p, s.A, s.B) < s.Half then
			return true
		end
	end
	return false
end

local function plough(list: { BasePart }, p: Vector3, reach: number)
	for i = #list, 1, -1 do
		local piece = list[i]
		if not piece.Parent then
			table.remove(list, i)
		elseif flatDistance(piece.Position, p) < reach then
			piece:Destroy()
			table.remove(list, i)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Impact marks per surface
------------------------------------------------------------------------------------------------
type Impact = {
	K: number, -- 0 = light, 1 = MAX slam
	Axis: Vector3, -- long axis of the body print, in the surface plane
	Elongation: number, -- >= 1
	Travel: Vector3?, -- slide direction in the surface plane
	Shallow: number, -- 0 = straight down, 1 = skimming in at a low angle
}

-- Thin jagged cracks radiating from a point, longer toward the travel direction; each piece is
-- placed only where the surface continues.
local function cracks(surface: Surface, impact: Impact, color: Color3, count: number, reach: number)
	local at, n = surface.Position, surface.Normal
	-- One colour throughout: the segments may share a height where they cross.
	local group = SurfaceLayers.group()
	local look = SurfaceLayers.look(color, Enum.Material.SmoothPlastic)
	local plane1 = tangent(n)
	local plane2 = n:Cross(plane1)
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + math.random() * 0.5
		local dir = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local forward = if impact.Travel then math.max(dir:Dot(impact.Travel), 0) else 0
		local length = (0.6 + math.random() * reach) * (1 + forward * impact.Shallow)
		local a = at + dir * 0.2
		local heading = dir
		local travelled = 0
		while travelled < length do
			local seg = math.min(0.35 + math.random() * 0.4, length - travelled)
			-- Wander a little each segment so the crack is jagged.
			heading = (heading + (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * 0.5).Unit
			heading = inPlane(heading, n) or dir
			local b = a + heading * seg
			if not supported(b, at, n) then
				break
			end
			local w = math.max(0.09 - travelled * 0.02, 0.03)
			local mid = (a + b) / 2
			local slot = layer(mid, n, SurfaceLayers.strip(heading, seg + 0.04, w), GORE.GougeSeconds, group, look)
			make({
				Material = Enum.Material.SmoothPlastic,
				Color = color,
				Size = Vector3.new(w, 0.03, seg + 0.04),
				CFrame = onSurface(mid + n * SurfaceLayers.offset(slot, 0.03), n, heading),
			}, GORE.GougeSeconds, surface.Part, false, slot)
			a = b
			travelled += seg
		end
	end
end

-- A flat mark shaped like the body print: a capsule along the axis (a strip with a disc on each end),
-- fitted to the surface. The end discs overlap the strip, so they sit a layer above it (SurfaceLayers):
-- two heights per print, however long it is.
local function bodyPrint(
	surface: Surface,
	impact: Impact,
	radius: number,
	color: Color3,
	material: Enum.Material,
	top: number, -- wanted height of its top face (each layer of crater shading a step above the last)
	transparency: number
)
	local at, n = surface.Position, surface.Normal
	local half = radius * impact.Elongation - radius -- centre to each end disc
	-- One life for the whole print, so its pieces fade together.
	local life = GORE.GougeSeconds + math.random() * 3
	local group = SurfaceLayers.group()
	local look = SurfaceLayers.look(color, material, transparency)
	local function piece(
		spot: Vector3,
		footprint: SurfaceLayers.Footprint,
		props: { [string]: any },
		frame: (number) -> CFrame
	)
		local slot = layer(spot, n, footprint, life, group, look, top)
		props.Material = material
		props.Color = color
		props.Transparency = transparency
		props.CFrame = frame(SurfaceLayers.offset(slot, 0.06))
		make(props, life, surface.Part, false, slot)
	end
	local function endDisc(spot: Vector3)
		piece(spot, radius, {
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.06, radius * 2, radius * 2),
		}, function(lift)
			return flat(spot + n * lift, n, 0)
		end)
	end
	if half < 0.05 then
		endDisc(at)
		return
	end
	piece(at, SurfaceLayers.strip(impact.Axis, half * 2, radius * 2), {
		Size = Vector3.new(radius * 2, 0.06, half * 2),
	}, function(lift)
		return onSurface(at + n * lift, n, impact.Axis)
	end)
	local axis = inPlane(impact.Axis, n) or tangent(n)
	endDisc(at + axis * half)
	endDisc(at - axis * half)
end

-- Rock slabs bursting up out of the surface (anime-battleground style). Each slab takes the look of
-- what was hit (grass chunks on the lawn, concrete on the patio, planks on wood), shoots up out of
-- the ground with a little overshoot, leans outward, and later shrinks away. Only placed where the
-- surface really continues.
local function erupt(part: BasePart, final: CFrame, depth: number, rise: number)
	if not part.Anchored then
		part.CFrame = final -- welded to something that moves: just place it
		return
	end
	local start = final * CFrame.new(0, -depth, 0)
	part.CFrame = start
	local t0 = os.clock()
	local conn
	conn = RunService.Heartbeat:Connect(function()
		if not part.Parent then
			conn:Disconnect()
			return
		end
		local a = math.clamp((os.clock() - t0) / rise, 0, 1)
		-- Back-out easing: overshoots slightly, then settles - a punchy pop out of the ground.
		local c1 = 1.70158
		local e = 1 + (c1 + 1) * (a - 1) ^ 3 + c1 * (a - 1) ^ 2
		part.CFrame = start:Lerp(final, e)
		if a >= 1 then
			conn:Disconnect()
		end
	end)
end

local function rockLook(surface: Surface): (Enum.Material, Color3)
	if surface.Kind == "Soil" then
		if math.random() < 0.7 then
			return Enum.Material.Grass, GRASS:Lerp(BLACK, math.random() * 0.2)
		end
		return Enum.Material.Ground, DIRT:Lerp(BLACK, math.random() * 0.2)
	end
	local shade = (math.random() - 0.5) * 0.25
	local color = if shade > 0
		then surface.Color:Lerp(Color3.new(1, 1, 1), shade)
		else surface.Color:Lerp(BLACK, -shade)
	return surface.Material, color
end

-- One slab at `spot`, leaning away from `center`.
local function slab(surface: Surface, spot: Vector3, outward: Vector3, scale: number, life: number): BasePart
	local n = surface.Normal
	local material, color = rockLook(surface)
	local dims = Vector3.new(
		scale * (1.1 + math.random() * 0.7),
		scale * (0.9 + math.random() * 0.9),
		scale * (0.7 + math.random() * 0.6)
	)
	local lean = math.rad(25 + math.random() * 35)
	local final = onSurface(spot + n * (dims.Y * 0.2), n, outward)
		* CFrame.Angles(0, (math.random() - 0.5) * 0.7, 0)
		* CFrame.Angles(-lean, 0, (math.random() - 0.5) * 0.4)
	local sod = surface.Kind == "Soil"
	if sod then
		-- Torn turf: a clod of brown earth with the grass still on top.
		material, color = Enum.Material.Ground, EARTH:Lerp(MUD, math.random() * 0.5)
	end
	local rock = make({
		Material = material,
		Color = color,
		Size = dims,
		CFrame = final,
		CastShadow = true,
	}, life, surface.Part, true)
	if sod then
		local capHeight = math.min(dims.Y * 0.3, 0.35)
		local cap = Instance.new("Part")
		cap.Anchored = false
		cap.Massless = true
		cap.CanCollide = false
		cap.CanQuery = false
		cap.CanTouch = false
		cap.CastShadow = false
		cap.Material = Enum.Material.Grass
		cap.Color = TURF:Lerp(BLACK, math.random() * 0.2)
		cap.TopSurface = Enum.SurfaceType.Smooth
		cap.BottomSurface = Enum.SurfaceType.Smooth
		cap.Size = Vector3.new(dims.X + 0.06, capHeight, dims.Z + 0.06)
		cap.CFrame = rock.CFrame * CFrame.new(0, dims.Y / 2 - capHeight / 2 + 0.03, 0)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = rock
		weld.Part1 = cap
		weld.Parent = cap
		cap.Parent = rock
	end
	erupt(rock, final, dims.Y, 0.1 + math.random() * 0.06)
	return rock
end

-- A ring of slabs around an impact, stretched along a skimming landing with the biggest ones shoved
-- up ahead of it.
local function rockRing(surface: Surface, impact: Impact, radius: number, count: number, size: number)
	local at, n = surface.Position, surface.Normal
	local cross = n:Cross(impact.Axis)
	local travel = impact.Travel
	local life = GORE.GougeSeconds + math.random() * 3
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.5
		local outward = (impact.Axis * math.cos(angle) + cross * math.sin(angle)).Unit
		local spot = at
			+ impact.Axis * math.cos(angle) * radius * impact.Elongation * (0.9 + math.random() * 0.2)
			+ cross * math.sin(angle) * radius * (0.9 + math.random() * 0.2)
		local ahead = if travel then outward:Dot(travel) else 0
		if ahead < -0.4 and math.random() < impact.Shallow * 0.7 then
			continue -- behind a skimming landing the ground is barely disturbed
		end
		if inTrench(spot) or not supported(spot, at, n) then
			continue
		end
		local scale = size * (0.7 + math.random() * 0.6) * (1 + math.max(ahead, 0) * impact.Shallow * 0.7)
		table.insert(flapParts, slab(surface, spot, outward, scale, life))
	end
end

-- The raised earth lip of a crater: a continuous ring of ridges (a steep bare-earth face inside, a
-- grassy slope outside) round the hole, so it reads as a bowl punched into the lawn rather than a
-- flat mark. Stretched with the crater; pushed higher ahead of a skimming landing. Rises out of the
-- ground on impact.
local function berm(surface: Surface, impact: Impact, radius: number, height: number, life: number)
	local at, n = surface.Position, surface.Normal
	local axis = impact.Axis
	local cross = n:Cross(axis)
	local major = radius * impact.Elongation
	local segments = math.clamp(math.floor(major * 4), 14, 32)
	local function rim(angle: number): Vector3
		return at + axis * math.cos(angle) * major + cross * math.sin(angle) * radius
	end
	for i = 0, segments - 1 do
		local a0 = (i / segments) * math.pi * 2
		local p0, p1 = rim(a0), rim(a0 + math.pi * 2 / segments)
		local mid = (p0 + p1) / 2
		local chord = p1 - p0
		local outward = (inPlane(chord:Cross(n), n) or cross)
		if outward:Dot(mid - at) < 0 then
			outward = -outward
		end
		local ahead = if impact.Travel then math.max(outward:Dot(impact.Travel), 0) * impact.Shallow else 0
		local h = height * (0.75 + math.random() * 0.5) * (1 + ahead * 0.8)
		local inner = h * 1.3 -- steep bare face
		local outer = h * 2.6 -- long grassy slope back down to the lawn
		if not (supported(mid - outward * inner, at, n) and supported(mid + outward * outer, at, n)) then
			continue
		end
		local length = chord.Magnitude * 1.15
		local base = mid + n * (h / 2 - 0.02)
		-- A WedgePart's slope runs down toward its front (LookVector): the crest is its back edge.
		local inside = onSurface(base - outward * inner / 2, n, -outward)
		local outside = onSurface(base + outward * outer / 2, n, outward)
		local face = make({
			Material = Enum.Material.Ground,
			Color = EARTH:Lerp(MUD, 0.2 + math.random() * 0.3),
			Size = Vector3.new(length, h, inner),
			CFrame = inside,
			CastShadow = true,
		}, life, surface.Part, false)
		local slope = make({
			Material = Enum.Material.Grass,
			Color = TURF:Lerp(BLACK, math.random() * 0.15),
			Size = Vector3.new(length, h, outer),
			CFrame = outside,
			CastShadow = true,
		}, life, surface.Part, false)
		-- make() builds Parts; swap in wedges of the same look.
		for _, part in { face, slope } do
			local wedge = Instance.new("WedgePart")
			wedge.Anchored = part.Anchored
			wedge.CanCollide = false
			wedge.CanQuery = false
			wedge.CanTouch = false
			wedge.Material = part.Material
			wedge.Color = part.Color
			wedge.Size = part.Size
			wedge.CFrame = part.CFrame
			wedge.TopSurface = Enum.SurfaceType.Smooth
			wedge.BottomSurface = Enum.SurfaceType.Smooth
			wedge.Parent = part
			part.Transparency = 1
			if part.Anchored then
				erupt(wedge, part.CFrame, h, 0.12 + math.random() * 0.05)
			else
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = part
				weld.Part1 = wedge
				wedge.Anchored = false
				wedge.Massless = true
				weld.Parent = wedge
			end
			table.insert(flapParts, part)
		end
	end
end

-- Soil: a crater stretched along the landing, deepest in the middle, turf torn up around the rim and
-- piled up ahead of a skimming landing.
local function crater(surface: Surface, impact: Impact)
	prune()
	local at, n = surface.Position, surface.Normal
	local k = impact.K
	local radius = 1.8 + 3.2 * k
	local travel = impact.Travel
	-- A skimming landing digs in a little ahead of where it first touched.
	if travel then
		at += travel * radius * 0.35 * impact.Shallow
	end
	local probeAt = probe(at, n)
	if not probeAt or probeAt.Kind ~= "Soil" then
		return false
	end
	at = probeAt.Position
	local scale = fitEllipse(at, n, impact.Axis, radius * impact.Elongation * 1.35, radius * 1.35, 0.45)
	if not scale then
		return false
	end
	radius *= scale
	local fitted: Surface = table.clone(surface)
	fitted.Position = at
	local major = radius * impact.Elongation
	local life = GORE.GougeSeconds + math.random() * 3
	plough(edgeParts, at, major * 1.3)
	plough(flapParts, at, major * 1.2)
	table.insert(circles, { Center = at, Radius = major * 1.3, Expires = os.clock() + life })
	-- Turned earth across the floor, darker toward a damp middle: shading that reads as a bowl.
	bodyPrint(fitted, impact, radius * 1.15, EARTH, Enum.Material.Ground, 0.06, 0)
	bodyPrint(fitted, impact, radius * 0.8, EARTH:Lerp(MUD, 0.45), Enum.Material.Ground, 0.075, 0)
	bodyPrint(fitted, impact, radius * 0.5, MUD, Enum.Material.Mud, 0.09, 0)
	bodyPrint(fitted, impact, radius * 0.25, MUD:Lerp(BLACK, 0.35), Enum.Material.Mud, 0.105, 0)
	-- The raised lip all the way round.
	berm(fitted, impact, radius * 1.15, 0.35 + 0.55 * k, life)
	-- Clods of earth and grass spilled across the crater and just past its rim.
	local plane = n:Cross(impact.Axis)
	for _ = 1, math.floor(6 + 8 * k) do
		local angle = math.random() * math.pi * 2
		local d = radius * (0.3 + math.random() * 1.3)
		local spot = at + impact.Axis * math.cos(angle) * d * impact.Elongation + plane * math.sin(angle) * d
		if supported(spot, at, n) then
			local s = 0.25 + math.random() * (0.35 + 0.4 * k)
			local grassy = d > radius and math.random() < 0.6
			make({
				Material = if grassy then Enum.Material.Grass else Enum.Material.Ground,
				Color = if grassy then TURF:Lerp(BLACK, math.random() * 0.2) else EARTH:Lerp(MUD, math.random() * 0.6),
				Size = Vector3.new(s, s * (0.5 + math.random() * 0.4), s * (0.7 + math.random() * 0.6)),
				CFrame = onSurface(spot + n * (s * 0.2), n, impact.Axis)
					* CFrame.Angles(math.random() * 0.6, math.random() * 6.28, math.random() * 0.6),
				CastShadow = true,
			}, life, surface.Part, true)
		end
	end

	-- Slabs of turf torn up and thrown onto the lip; a big hit breaks the ground up further out too.
	rockRing(fitted, impact, radius * 1.3, math.floor(5 + 6 * k), 0.7 + 1.1 * k)
	if k > 0.45 then
		rockRing(fitted, impact, radius * 1.75, math.floor(4 + 5 * k), 0.5 + 0.7 * k)
	end
	debris(fitted, travel or impact.Axis, math.floor(5 + 7 * k), k)
	dusty(k, at + n * 0.6, DIRT, math.floor(24 + 30 * k), 14 + 18 * k, 1.2 + k)
	return true
end

-- The damage for a slam on a given surface.
local function impactMark(surface: Surface, impact: Impact, speed: number)
	local k = impact.K
	local n = surface.Normal
	local along = impact.Travel or impact.Axis
	local hard = speed >= GORE.TearMinSpeed
	-- Walls that actually break get their crater drawn by WallImpactFx instead (no doubled cracks).
	local walled = isWall(n) and speed >= Config.Voxel.MinSpeed
	if nearFurniture(surface.Position, (1.8 + 3.2 * k) * 1.4) then
		-- Landed by a table or chair: the dirt still flies, but no mark is left under the furniture.
		debris(surface, along, math.floor(5 + 7 * k), k)
		dusty(k, surface.Position + n * 0.6, DIRT, math.floor(24 + 30 * k), 14 + 18 * k, 1.2 + k)
		return
	end
	if surface.Kind == "Soil" then
		if not (hard and not isWall(n) and crater(surface, impact)) then
			-- Lighter landings (or no room for a crater) just scuff the dirt.
			if fitEllipse(surface.Position, n, impact.Axis, 0.9 * impact.Elongation, 0.9, 0.5) then
				bodyPrint(surface, impact, 0.7 + 0.5 * k, DIRT, Enum.Material.Ground, 0.06, 0.15)
			end
			dusty(k, surface.Position + n * 0.4, DIRT, math.floor(8 + 14 * k), 8 + 10 * k, 0.8)
		end
	elseif surface.Kind == "Foliage" then
		burst(surface.Position + n * 0.6, LEAF, math.floor(20 + 30 * k), 12 + 12 * k, 0.9)
		debris(surface, along, math.floor(2 + 4 * k), k * 0.5)
	elseif surface.Kind == "Glass" then
		if speed < Config.Voxel.GlassPunchSpeed then -- harder hits punch through (WallImpactFx)
			cracks(surface, impact, Color3.fromRGB(235, 240, 245), math.floor(8 + 8 * k), 1.5 + 2.5 * k)
		end
		debris(surface, along, math.floor(4 + 6 * k), k)
	elseif surface.Kind == "Wood" then
		if hard then
			if not walled then
				cracks(surface, impact, surface.Color:Lerp(BLACK, 0.6), math.floor(5 + 5 * k), 1 + 2 * k)
			end
			if not isWall(n) then
				rockRing(surface, impact, 1.2 + 1.6 * k, math.floor(6 + 5 * k), 0.6 + 0.9 * k)
			end
		end
		debris(surface, along, math.floor(2 + 5 * k), k)
		dusty(
			k,
			surface.Position + n * 0.4,
			surface.Color:Lerp(Color3.new(1, 1, 1), 0.3),
			math.floor(8 + 12 * k),
			8 + 8 * k,
			0.6
		)
	elseif surface.Kind == "Stone" then
		if hard then
			if not walled then
				cracks(surface, impact, surface.Color:Lerp(BLACK, 0.55), math.floor(6 + 6 * k), 1.2 + 2.4 * k)
			end
			if not isWall(n) then
				rockRing(surface, impact, 1.4 + 2 * k, math.floor(7 + 6 * k), 0.8 + 1.2 * k)
			end
		end
		bodyPrint(
			surface,
			impact,
			0.6 + 0.6 * k,
			surface.Color:Lerp(BLACK, 0.4),
			Enum.Material.SmoothPlastic,
			0.055,
			0.55
		)
		debris(surface, along, math.floor(2 + 6 * k), k)
		dusty(
			k,
			surface.Position + n * 0.4,
			surface.Color:Lerp(Color3.new(1, 1, 1), 0.4),
			math.floor(14 + 20 * k),
			10 + 10 * k,
			0.9
		)
	else
		-- Plastic, metal, fabric: a dark scuff and a puff of dust.
		bodyPrint(
			surface,
			impact,
			0.5 + 0.5 * k,
			surface.Color:Lerp(BLACK, 0.45),
			Enum.Material.SmoothPlastic,
			0.055,
			0.5
		)
		dusty(k, surface.Position + n * 0.4, Color3.fromRGB(200, 196, 186), math.floor(10 + 16 * k), 8 + 10 * k, 0.8)
	end
end

------------------------------------------------------------------------------------------------
-- Drag lines
------------------------------------------------------------------------------------------------
-- One stretch of drag line between two ground points, in short pieces that each sit on the real
-- ground: a trench on soil, a scuff on hard surfaces, nothing on hedges. Pieces narrow or stop at
-- edges, skip inside craters, and plough old rim flaps / trench edges out of the way.
local function dragSegment(a: Vector3, b: Vector3, width: number, depth: number, group: number)
	local along = b - a
	local length = along.Magnitude
	if length < 0.05 then
		return
	end
	prune()
	local dir = along.Unit
	local pieces = math.max(1, math.ceil(length / 0.8))
	local step = length / pieces
	local registered = false
	for i = 1, pieces do
		local guess = a + dir * (step * (i - 0.5))
		local hit = workspace:Raycast(guess + Vector3.new(0, 1.5, 0), Vector3.new(0, -3, 0), rayParams)
		if not hit or isWall(hit.Normal) or isFurniture(hit.Instance) then
			continue
		end
		local surface = fromHit(hit)
		local center, n = surface.Position, surface.Normal
		if nearFurniture(center, width / 2 + 0.5) then
			continue -- the trench stops short of tables and chairs
		end
		local frame = onSurface(center + n * 0.04, n, dir) -- zfight-ok: anchors the raised turf edges, not a flat mark
		local right = frame.RightVector
		-- Narrow the line where the ground runs out at the sides.
		local w = width
		while
			w > 0.4
			and not (supported(center + right * w / 2, center, n) and supported(center - right * w / 2, center, n))
		do
			w *= 0.7
		end
		if w <= 0.4 then
			continue
		end
		if surface.Kind == "Soil" then
			plough(flapParts, center, w / 2 + 0.4)
			plough(edgeParts, center, w / 2 - 0.1)
			local life = GORE.GougeSeconds + math.random() * 3
			if not inCrater(center) then
				-- Ragged, not ruler-straight: each piece a touch wider or narrower and slightly turned.
				-- Each piece is its own earth tone, so overlapping pieces (and the furrow on top) each
				-- take their own height (SurfaceLayers).
				local turn = CFrame.Angles(0, (math.random() - 0.5) * 0.12, 0)
				local wi = w * (0.85 + math.random() * 0.3)
				local tone = EARTH:Lerp(MUD, math.random() * 0.25)
				local slot = layer(
					center,
					n,
					SurfaceLayers.strip(dir, step + 0.35, wi * 1.05),
					life,
					group,
					SurfaceLayers.look(tone, Enum.Material.Ground),
					0.1
				)
				make({
					Material = Enum.Material.Ground,
					Color = tone,
					Size = Vector3.new(wi, 0.12, step + 0.3),
					CFrame = onSurface(center + n * SurfaceLayers.offset(slot, 0.12), n, dir) * turn,
				}, life, surface.Part, false, slot)
				-- The darker gouged furrow shows how hard it dug: wide when fast, narrowing as it slows.
				if depth > 0.2 then
					local furrow = EARTH:Lerp(MUD, 0.6)
					local fw = wi * 0.5 * depth
					local deep = layer(
						center,
						n,
						SurfaceLayers.strip(dir, step + 0.35, fw * 1.05),
						life,
						group,
						SurfaceLayers.look(furrow, Enum.Material.Ground),
						0.105
					)
					make({
						Material = Enum.Material.Ground,
						Color = furrow,
						Size = Vector3.new(fw, 0.13, step + 0.3),
						CFrame = onSurface(center + n * SurfaceLayers.offset(deep, 0.13), n, dir) * turn,
					}, life, surface.Part, false, deep)
				end
			end
			for _, side in { -1, 1 } do
				local edgeSpot = center + right * side * (w / 2 + 0.15)
				if not inCrater(edgeSpot) and not inTrench(edgeSpot) and supported(edgeSpot, center, n) then
					-- Turf peeled up along each side: earth showing on the inside, grass on top.
					local h = (0.25 + math.random() * 0.25) * (0.6 + depth * 0.7)
					local edge = make({
						Material = Enum.Material.Ground,
						Color = EARTH:Lerp(MUD, 0.3),
						Size = Vector3.new(0.5, h, step + 0.1),
						CFrame = frame
							* CFrame.new(side * (w / 2 + 0.2), h / 2 - 0.05, 0)
							* CFrame.Angles(0, 0, math.rad(side * (20 + math.random() * 25))),
					}, life, surface.Part)
					local lip = Instance.new("Part")
					lip.Anchored = edge.Anchored
					lip.CanCollide = false
					lip.CanQuery = false
					lip.CanTouch = false
					lip.CastShadow = false
					lip.Material = Enum.Material.Grass
					lip.Color = TURF
					lip.TopSurface = Enum.SurfaceType.Smooth
					lip.BottomSurface = Enum.SurfaceType.Smooth
					lip.Size = Vector3.new(0.56, 0.12, step + 0.12)
					lip.CFrame = edge.CFrame * CFrame.new(0, h / 2, 0)
					if not edge.Anchored then
						lip.Anchored = false
						lip.Massless = true
						local weld = Instance.new("WeldConstraint")
						weld.Part0 = edge
						weld.Part1 = lip
						weld.Parent = lip
					end
					lip.Parent = edge
					table.insert(edgeParts, edge)
				end
			end
			-- Ground ripping up along the edges as the body ploughs through.
			if math.random() < 0.3 * depth then
				local side = if math.random() < 0.5 then -1 else 1
				local spot = center + right * side * (w / 2 + 0.3)
				if supported(spot, center, n) then
					table.insert(flapParts, slab(surface, spot, right * side, 0.5 + 0.6 * depth, GORE.GougeSeconds))
				end
			end
			registered = true
		elseif surface.Kind ~= "Foliage" then
			-- Hard ground: a translucent scuff, darker on light surfaces.
			local tone = surface.Color:Lerp(BLACK, 0.5)
			local slot = layer(
				center,
				n,
				SurfaceLayers.strip(dir, step + 0.1, w * 0.6),
				GORE.GougeSeconds,
				group,
				SurfaceLayers.look(tone, Enum.Material.SmoothPlastic, 0.45),
				0.055
			)
			make({
				Material = Enum.Material.SmoothPlastic,
				Color = tone,
				Transparency = 0.45,
				Size = Vector3.new(w * 0.6, 0.03, step + 0.1),
				CFrame = onSurface(center + n * SurfaceLayers.offset(slot, 0.03), n, dir),
			}, GORE.GougeSeconds, surface.Part, false, slot)
			-- Ground ripping up along the edges as the body ploughs through.
			if math.random() < 0.2 * depth then
				local side = if math.random() < 0.5 then -1 else 1
				local spot = center + right * side * (w / 2 + 0.3)
				if supported(spot, center, n) then
					table.insert(flapParts, slab(surface, spot, right * side, 0.5 + 0.6 * depth, GORE.GougeSeconds))
				end
			end
		end
	end
	if registered then
		table.insert(strips, { A = a, B = b, Half = width / 2 + 0.05, Expires = os.clock() + GORE.GougeSeconds })
	end
end

-- Follows a body sliding after a slam and draws the drag line under it. Width comes from how the
-- body lies relative to the slide (sideways = wide), depth and width taper as it slows, and on soil
-- a small mound of dirt is pushed up where it stops.
local carving: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
local carveCount = 0
local function carve(character: Model, k: number, bloody: boolean)
	local found = character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	if not found or not found:IsA("BasePart") then
		return
	end
	local torso: BasePart = found
	carveCount += 1
	local my = carveCount
	local group = SurfaceLayers.group() -- the whole drag line
	carving[character] = my
	task.spawn(function()
		local last: Vector3? = nil
		local lastSurface: Surface? = nil
		local lastDir = Vector3.zAxis
		local stoppedSlow = false
		local t0 = os.clock()
		while carving[character] == my and torso.Parent and os.clock() - t0 < GORE.SkidMaxSeconds do
			task.wait(0.05)
			local v = torso.AssemblyLinearVelocity
			local slide = Vector3.new(v.X, 0, v.Z)
			local sliding = slide.Magnitude
			local hit = workspace:Raycast(torso.Position, Vector3.new(0, -3.5, 0), rayParams)
			if not hit or isWall(hit.Normal) then
				last = nil -- airborne (bounced): leave a gap
			elseif sliding < GORE.SkidMinSpeed then
				stoppedSlow = true
				break
			else
				local dir = slide.Unit
				lastDir = dir
				local sideways = math.abs(torso.CFrame.RightVector:Dot(dir))
				local pace = math.clamp(sliding / 45, 0.35, 1.1)
				local width = (1.3 + 1.3 * sideways) * (0.8 + 0.5 * k) * pace -- about a body wide
				if last and (hit.Position - last).Magnitude > 0.5 then
					dragSegment(last, hit.Position, width, pace, group)
					local surface = fromHit(hit)
					lastSurface = surface
					if math.random() < 0.3 then
						debris(surface, dir, 1, k * 0.4)
					end
					local smear = if surface.Kind == "Soil" then 0.15 elseif surface.Kind == "Foliage" then 0 else 0.45
					if bloody and math.random() < smear then
						splat(surface, 0.5 + math.random() * 0.8, 0.8, dir)
					end
				end
				last = hit.Position
			end
		end
		-- Dirt shoved up in front of the body where it came to rest.
		if stoppedSlow and last and lastSurface and lastSurface.Kind == "Soil" then
			local front = last + lastDir * 0.6
			if supported(front, last, lastSurface.Normal) and not inTrench(front) then
				local mound = make({
					Material = Enum.Material.Ground,
					Color = DIRT:Lerp(GRASS, 0.15),
					Size = Vector3.new(1.2 + k, 0.35 + 0.3 * k, 0.8),
					CFrame = onSurface(front + lastSurface.Normal * 0.1, lastSurface.Normal, lastDir)
						* CFrame.Angles(math.rad(-15), 0, 0),
				}, GORE.GougeSeconds, lastSurface.Part)
				table.insert(flapParts, mound)
			end
		end
		if carving[character] == my then
			carving[character] = nil
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Slam
------------------------------------------------------------------------------------------------
-- `through` = the body smashed straight through (Breakthrough handles the wall): just a mist of blood.
local function onSlam(
	character: Model,
	at: Vector3,
	normal: Vector3,
	speed: number,
	velocity: Vector3,
	through: boolean?
)
	refreshFilter()
	-- Re-check the surface here: the server may have just knocked a dent into this wall.
	local found = probe(at, normal, 3)
	local solid = found ~= nil
	local surface: Surface = found
		or {
			Part = nil,
			Position = at,
			Normal = normal,
			Kind = "Hard",
			Color = Color3.fromRGB(200, 196, 186),
			Material = Enum.Material.SmoothPlastic,
		}
	local n = surface.Normal
	local k = math.clamp((speed - GORE.BloodMinSpeed) / 130, 0, 1)
	if through then
		local d = GORE.Droplets
		spray(surface, velocity, math.floor((d.Min + (d.Max - d.Min) * k) * 0.5), k)
		return
	end

	-- How the body came in: straight down vs skimming, and how it was lying.
	local into = math.max(-velocity:Dot(n), 1)
	local travel = inPlane(velocity, n)
	local skim = (velocity - n * velocity:Dot(n)).Magnitude
	local shallow = math.clamp((skim / into - 0.5) / 2, 0, 1)
	local axis = travel or tangent(n)
	local lying = 0
	local torso = character and character:FindFirstChild("UpperTorso")
	if torso and torso:IsA("BasePart") then
		local bodyAxis = inPlane(torso.CFrame.UpVector, n)
		if bodyAxis then
			lying = 1 - math.abs(torso.CFrame.UpVector:Dot(n)) -- 1 = lying flat along the surface
			-- A flat body prints along its own length unless it's skimming hard.
			axis = if shallow > 0.5 and travel then travel else bodyAxis
		end
	end
	local impact: Impact = {
		K = k,
		Axis = axis,
		Elongation = 1 + shallow * 1.4 + lying * 0.5,
		Travel = travel,
		Shallow = shallow,
	}

	-- Blood: a splat where the body hit, spatter across walls, droplets that land where they land.
	if solid and isWall(n) then
		splat(surface, 0.7 + 1.1 * k)
		spatter(surface, k, velocity)
	elseif solid then
		splat(surface, 1.4 + 3 * k, shallow, velocity)
	end
	local d = GORE.Droplets
	local count = math.floor(d.Min + (d.Max - d.Min) * k)
	if surface.Kind == "Foliage" then
		count = math.floor(count * 0.4) -- leaves catch most of it
	end
	spray(surface, velocity, count, k)

	if solid then
		impactMark(surface, impact, speed)
	else
		dusty(k, at + normal * 0.5, surface.Color, math.floor(16 + 20 * k), 10 + 10 * k, 0.9)
	end

	-- A hard landing that keeps sliding drags a line behind the body.
	if not isWall(n) and speed >= GORE.TearMinSpeed and skim > GORE.SkidMinSpeed then
		carve(character, k, true)
	end
end

------------------------------------------------------------------------------------------------
-- Breakthrough: a body smashed straight through a wall
------------------------------------------------------------------------------------------------
-- Anime-style: a shockwave ring bursts across the wall, dust explodes out of both sides, rubble
-- flies on with the body, and the camera shakes for anyone close.
local function breakthrough(character: Model?, at: Vector3, normal: Vector3, velocity: Vector3, strength: number)
	refreshFilter()
	local wall = probe(at, normal, 3)
	local color = if wall then wall.Color else Color3.fromRGB(170, 160, 150)
	local material = if wall then wall.Material else Enum.Material.Concrete
	local dir = if velocity.Magnitude > 1 then velocity.Unit else -normal

	-- Shockwave ring flat on the wall, racing outward.
	local ring = make({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = Color3.new(1, 1, 1),
		Transparency = 0.6,
		Size = Vector3.new(0.15, 2, 2),
		CFrame = flat(at + normal * 0.2, normal, 0),
	}, 1)
	local size = 9 + 7 * strength
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local alpha = math.clamp((os.clock() - t0) / 0.35, 0, 1)
		if not ring.Parent or alpha >= 1 then
			conn:Disconnect()
			if ring.Parent then
				ring:Destroy()
			end
			return
		end
		local d = 2 + (1 - (1 - alpha) ^ 3) * size
		ring.Size = Vector3.new(0.15, d, d)
		ring.Transparency = 0.6 + 0.4 * alpha
	end)

	-- (The dust itself is DestructionFx/PuffFx: stylized puffs, so no soft blur here to clash with it.)

	-- Rubble flying through with the body.
	for _ = 1, math.floor(3 + 3 * strength) do
		local s = 0.8 + math.random() * 1.2
		local chunk = make({
			Anchored = false,
			CanCollide = true,
			CollisionGroup = "Rubble", -- light, and shoved aside by the body flying through
			CustomPhysicalProperties = PhysicalProperties.new(Config.Voxel.RubbleDensity, 0.4, 0.1),
			Material = material,
			Color = color,
			Size = Vector3.new(s, s * (0.5 + math.random() * 0.5), s * (0.6 + math.random() * 0.8)),
			CFrame = CFrame.new(
				at - normal * 0.6 + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 3
			) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6),
		}, 3 + math.random() * 2, nil, true)
		chunk.AssemblyLinearVelocity = dir * velocity.Magnitude * (0.3 + math.random() * 0.45)
			+ Vector3.new(math.random() - 0.5, math.random() * 0.7, math.random() - 0.5) * 28
		chunk.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 30
	end

	-- Camera shake: hard for the one flying through, scaled by distance for everyone else.
	local me = Players.LocalPlayer.Character
	local root = me and me:FindFirstChild("HumanoidRootPart") :: BasePart?
	if me and me == character then
		CameraShake.shake({ Rotation = 4 + 3 * strength, Position = 0.5, FadeOut = 0.7 })
	elseif root then
		local distance = (root.Position - at).Magnitude
		if distance < 80 then
			local falloff = 1 - distance / 80
			CameraShake.shake({ Rotation = (2 + 3 * strength) * falloff, Position = 0.3 * falloff, FadeOut = 0.5 })
		end
	end
end

function GoreFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, character, a, b, c, d, e)
		if kind == "Slam" and typeof(a) == "Vector3" and typeof(b) == "Vector3" then
			onSlam(character, a, b, c, d, e == true)
		elseif
			kind == "Breakthrough"
			and typeof(a) == "Vector3"
			and typeof(b) == "Vector3"
			and typeof(c) == "Vector3"
		then
			breakthrough(character, a, b, c, d)
		end
	end)
end

return GoreFx
