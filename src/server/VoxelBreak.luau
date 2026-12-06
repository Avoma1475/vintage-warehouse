-- Voxel destruction for walls (server, so everyone sees the same holes and collides with them).
-- A hit splits the block into up to six slabs around a small box at the impact, refills that box
-- with a grid of voxel cubes, and knocks out the cubes nearest the hit: some fly off as debris,
-- the rest leave a jagged dent. Hitting the same spot again keeps chewing into the pieces.
-- Each wall repairs itself RestoreSeconds after its last hit.
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ragdoll = require(script.Parent.Ragdoll)

local FxRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local VoxelBreak = {}

type Record = {
	Original: BasePart,
	Parent: Instance,
	Pieces: { [BasePart]: boolean },
	Token: number,
}
local records: { [BasePart]: Record } = {} -- original part -> record
local pieceOf: { [BasePart]: Record } = {} -- split piece -> its wall's record

-- Only plain anchored blocks that belong to the map, never the lawn, the tables/chairs or signs.
local function breakable(part: Instance): boolean
	if not part:IsA("Part") or part.Shape ~= Enum.PartType.Block or not part.Anchored then
		return false
	end
	if pieceOf[part] then
		return true
	end
	local map = workspace:FindFirstChild("Map")
	if not map or not part:IsDescendantOf(map) or part.Name == "Lawn" then
		return false
	end
	local stations = map:FindFirstChild("Stations")
	if stations and part:IsDescendantOf(stations) then
		return false
	end
	return part:FindFirstChildWhichIsA("SurfaceGui") == nil and part:FindFirstChildWhichIsA("Decal") == nil
end

local function restoreLater(record: Record)
	record.Token += 1
	local my = record.Token
	task.delay(Config.Voxel.RestoreSeconds, function()
		if record.Token ~= my then
			return -- hit again since; a newer timer will restore it
		end
		for piece in record.Pieces do
			pieceOf[piece] = nil
			piece:Destroy()
		end
		records[record.Original] = nil
		-- Fades back in rather than popping into existence.
		local original = record.Original
		local solid = original.Transparency
		original.Transparency = 1
		original.Parent = record.Parent
		TweenService:Create(original, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { Transparency = solid }):Play()
	end)
end

-- A copy of `source` covering the local-space box [lo, hi] (or nil if the box is empty).
local function slab(source: BasePart, frame: CFrame, lo: Vector3, hi: Vector3, record: Record): BasePart?
	local size = hi - lo
	if size.X < 0.05 or size.Y < 0.05 or size.Z < 0.05 then
		return nil
	end
	local piece = source:Clone()
	piece:ClearAllChildren()
	piece.CollisionGroup = record.Original.CollisionGroup -- never inherit a temporary pass-through
	piece.Size = size
	piece.CFrame = frame * CFrame.new((lo + hi) / 2)
	piece.Parent = record.Parent
	record.Pieces[piece] = true
	pieceOf[piece] = record
	return piece
end

-- How each material breaks: voxel size, dent radius/depth multipliers, how much flies off, and the
-- shape of the flying bits. Glass shatters right through into shards, wood splinters, hedges give
-- deep leafy clumps, stone chips shallowly.
type Profile = { Size: number, Radius: number, Depth: number, Debris: number, Bit: Vector3, Shapes: { string } }
-- Flying bits are angular (wedges, corner wedges, slabs), never neat cubes. A WedgePart's triangle
-- lies across Y-Z, so a thin X makes a flat triangular sliver (glass) and a long Z a splinter (wood).
local ANGULAR = { "WedgePart", "WedgePart", "CornerWedgePart", "Part" }
local PROFILES: { [string]: Profile } = {
	Glass = {
		Size = 0.5,
		Radius = 1.25,
		Depth = 99,
		Debris = 0.8,
		Bit = Vector3.new(0.15, 1, 1.2),
		Shapes = { "WedgePart" },
	},
	Wood = {
		Size = 0.8,
		Radius = 1,
		Depth = 1,
		Debris = 1,
		Bit = Vector3.new(0.35, 0.3, 1.6),
		Shapes = { "WedgePart", "Part" },
	},
	Foliage = { Size = 1.5, Radius = 1.3, Depth = 1.8, Debris = 0.5, Bit = Vector3.new(1, 1, 1), Shapes = { "Part" } },
	Stone = { Size = 1, Radius = 0.9, Depth = 1, Debris = 1, Bit = Vector3.new(1, 0.8, 0.9), Shapes = ANGULAR },
	Default = { Size = 1, Radius = 1, Depth = 1, Debris = 1, Bit = Vector3.new(1, 1, 1), Shapes = ANGULAR },
}
local PROFILE_OF: { [Enum.Material]: string } = {
	[Enum.Material.Glass] = "Glass",
	[Enum.Material.Ice] = "Glass",
	[Enum.Material.Wood] = "Wood",
	[Enum.Material.WoodPlanks] = "Wood",
	[Enum.Material.LeafyGrass] = "Foliage",
	[Enum.Material.Concrete] = "Stone",
	[Enum.Material.Slate] = "Stone",
	[Enum.Material.Brick] = "Stone",
	[Enum.Material.Cobblestone] = "Stone",
	[Enum.Material.Granite] = "Stone",
	[Enum.Material.Marble] = "Stone",
	[Enum.Material.Rock] = "Stone",
}

-- Which way `part` breaks ("Glass", "Wood", "Foliage", "Stone" or "Default"); clients pick the sound by it.
function VoxelBreak.kindOf(part: Instance): string
	return if part:IsA("BasePart") then PROFILE_OF[part.Material] or "Default" else "Default"
end

-- Breaks `part` where it was hit. strength 0..1 scales the dent; `velocity` (the body's, before
-- impact) stretches the dent along a skimming hit and shifts it a little in that direction.
-- `punch` breaks right through the block with a body-sized hole. Returns true if it broke anything.
-- `body` (optional, punch only) = the body's head-to-feet axis, so the hole takes its shape.
function VoxelBreak.hit(
	part: Instance,
	at: Vector3,
	normal: Vector3,
	strength: number,
	velocity: Vector3?,
	punch: boolean?,
	body: Vector3?
): boolean
	if not breakable(part) then
		return false
	end
	local source = part :: BasePart
	local record = pieceOf[source]
	if not record then
		record = { Original = source, Parent = source.Parent :: Instance, Pieces = {}, Token = 0 }
		records[source] = record
	end
	local rec = record :: Record

	local V = Config.Voxel
	local profile = PROFILES[PROFILE_OF[source.Material] or "Default"]
	if profile == PROFILES.Glass then
		-- Glass doesn't take a neat hole: once it goes, the whole pane shatters out of its frame (so a
		-- smash that clips a window takes out the window, not a square bite of it). Clients draw the
		-- pane bursting into falling shards; the server just removes it for everyone.
		FxRemote:FireAllClients(
			"Shatter",
			source.CFrame,
			source.Size,
			source.Color,
			source.Transparency,
			at,
			velocity or -normal * 20,
			strength
		)
		for piece in rec.Pieces do
			pieceOf[piece] = nil
			piece:Destroy()
		end
		table.clear(rec.Pieces)
		if rec.Original.Parent then
			rec.Original.Parent = nil
		end
		if source ~= rec.Original then
			source:Destroy()
		end
		restoreLater(rec)
		return true
	end
	local voxel = V.Size * profile.Size
	if punch and profile.Size >= 0.8 then
		voxel = V.PunchVoxel * profile.Size -- chunky blocks, not confetti (glass stays as shards)
	end
	local frame = source.CFrame
	local half = source.Size / 2
	local hitLocal = frame:PointToObjectSpace(at)
	local normalLocal = frame:VectorToObjectSpace(normal)
	local radius = (V.MinRadius + (V.MaxRadius - V.MinRadius) * strength) * profile.Radius
	local maxDepth = (V.MinDepth + (V.MaxDepth - V.MinDepth) * strength) * profile.Depth
	-- How thick the block is along the hit.
	local ax, ay, az = math.abs(normalLocal.X), math.abs(normalLocal.Y), math.abs(normalLocal.Z)
	local thickness = if ax >= ay and ax >= az then source.Size.X elseif ay >= az then source.Size.Y else source.Size.Z
	if punch then
		-- Wide enough for a body to fly through. A wall goes right through; a solid block (a building's
		-- core behind its facade) gets a deep tunnel instead.
		radius = math.max(radius, V.PunchRadius + V.PunchGrow * strength)
		maxDepth = if thickness <= 3 then math.huge else V.TunnelDepth + V.TunnelGrow * strength
	end

	-- A skimming hit gouges a longer dent along the way the body was moving.
	local slideLocal = Vector3.zero
	local stretch = 1
	if velocity and velocity.Magnitude > 1 then
		local into = math.max(-velocity:Dot(normal), 1)
		local skim = velocity - normal * velocity:Dot(normal)
		if skim.Magnitude > 1 then
			slideLocal = frame:VectorToObjectSpace(skim.Unit)
			stretch = 1 + math.clamp((skim.Magnitude / into - 0.4) / 2.5, 0, 0.8)
			hitLocal += slideLocal * radius * 0.25 * (stretch - 1)
		end
	end
	-- Smashed through by a body: the hole takes the body's shape, longer along its head-to-feet axis
	-- as it lay flat against the wall (side-on = a tall gash, head-first = a round punch-out).
	local bodyLocal = Vector3.zero
	local bodyStretch = 1
	if punch and body then
		local b = frame:VectorToObjectSpace(body - normal * body:Dot(normal))
		b -= slideLocal * b:Dot(slideLocal)
		if b.Magnitude > 0.2 then
			bodyStretch = 1 + 0.6 * b.Magnitude
			bodyLocal = b.Unit
		end
	end
	local boxRadius = radius * math.max(stretch, bodyStretch)

	-- Hole box on the voxel grid (measured from the block's corner), clamped to the block.
	local function snapLow(v: number, minimum: number): number
		return minimum + math.floor((v - minimum) / voxel) * voxel
	end
	local function snapHigh(v: number, minimum: number): number
		return minimum + math.ceil((v - minimum) / voxel) * voxel
	end
	local lo = Vector3.new(
		math.max(-half.X, snapLow(hitLocal.X - boxRadius, -half.X)),
		math.max(-half.Y, snapLow(hitLocal.Y - boxRadius, -half.Y)),
		math.max(-half.Z, snapLow(hitLocal.Z - boxRadius, -half.Z))
	)
	local hi = Vector3.new(
		math.min(half.X, snapHigh(hitLocal.X + boxRadius, -half.X)),
		math.min(half.Y, snapHigh(hitLocal.Y + boxRadius, -half.Y)),
		math.min(half.Z, snapHigh(hitLocal.Z + boxRadius, -half.Z))
	)
	-- Reach as deep into the block as the hole goes, not just a cube round the hit point.
	local deep = hitLocal - normalLocal * math.min(maxDepth, thickness)
	lo = Vector3.new(
		math.max(-half.X, math.min(lo.X, snapLow(deep.X, -half.X))),
		math.max(-half.Y, math.min(lo.Y, snapLow(deep.Y, -half.Y))),
		math.max(-half.Z, math.min(lo.Z, snapLow(deep.Z, -half.Z)))
	)
	hi = Vector3.new(
		math.min(half.X, math.max(hi.X, snapHigh(deep.X, -half.X))),
		math.min(half.Y, math.max(hi.Y, snapHigh(deep.Y, -half.Y))),
		math.min(half.Z, math.max(hi.Z, snapHigh(deep.Z, -half.Z)))
	)
	if hi.X - lo.X < 0.05 or hi.Y - lo.Y < 0.05 or hi.Z - lo.Z < 0.05 then
		return false
	end

	-- Six slabs around the hole box.
	slab(source, frame, -half, Vector3.new(lo.X, half.Y, half.Z), rec)
	slab(source, frame, Vector3.new(hi.X, -half.Y, -half.Z), half, rec)
	slab(source, frame, Vector3.new(lo.X, -half.Y, -half.Z), Vector3.new(hi.X, lo.Y, half.Z), rec)
	slab(source, frame, Vector3.new(lo.X, hi.Y, -half.Z), Vector3.new(hi.X, half.Y, half.Z), rec)
	slab(source, frame, Vector3.new(lo.X, lo.Y, -half.Z), Vector3.new(hi.X, hi.Y, lo.Z), rec)
	slab(source, frame, Vector3.new(lo.X, lo.Y, hi.Z), Vector3.new(hi.X, hi.Y, half.Z), rec)

	-- Refill the box with voxels; knock out the ones near the hit (ragged edge from the jitter).
	local flung = 0
	local x = lo.X
	while x < hi.X - 0.01 do
		local x2 = math.min(x + voxel, hi.X)
		local y = lo.Y
		while y < hi.Y - 0.01 do
			local y2 = math.min(y + voxel, hi.Y)
			local z = lo.Z
			while z < hi.Z - 0.01 do
				local z2 = math.min(z + voxel, hi.Z)
				local cLo, cHi = Vector3.new(x, y, z), Vector3.new(x2, y2, z2)
				local center = (cLo + cHi) / 2
				-- How far into the wall this cube sits, measured from the hit surface.
				local depth = -(center - hitLocal):Dot(normalLocal)
				-- A dent narrows as it goes in (a bowl, not a box); a punch stays wide all the way through.
				local taper = if maxDepth == math.huge then 1 else 1 - 0.45 * math.clamp(depth / maxDepth, 0, 1)
				local reach = radius * (0.55 + math.random() * 0.5) * taper
				-- Distance across the wall face (depth is judged on its own), with the slide and body
				-- directions squashed, so the hole is an oval along them.
				local offset = center - hitLocal
				offset -= normalLocal * offset:Dot(normalLocal)
				local along = offset:Dot(slideLocal)
				local lengthwise = offset:Dot(bodyLocal)
				local distance = math.sqrt(
					math.max(
						offset:Dot(offset)
							- along * along
							- lengthwise * lengthwise
							+ (along / stretch) ^ 2
							+ (lengthwise / bodyStretch) ^ 2,
						0
					)
				)
				if distance > reach or depth > maxDepth then
					slab(source, frame, cLo, cHi, rec)
				elseif flung < V.MaxDebris * profile.Debris then
					flung += 1
					local chunk = Instance.new(profile.Shapes[math.random(1, #profile.Shapes)]) :: BasePart
					chunk.Material = source.Material
					chunk.MaterialVariant = source.MaterialVariant
					chunk.Color = source.Color
					chunk.Transparency = source.Transparency
					chunk.Reflectance = source.Reflectance
					chunk.TopSurface = Enum.SurfaceType.Smooth
					chunk.BottomSurface = Enum.SurfaceType.Smooth
					chunk.Size = (cHi - cLo) * profile.Bit * (0.7 + math.random() * 0.4) -- varied, not identical cubes
					chunk.CFrame = frame
						* CFrame.new(center)
						* CFrame.Angles(math.random() * 6.28, math.random() * 6.28, math.random() * 6.28)
					chunk.Anchored = false
					chunk.CanCollide = true
					-- Light rubble that bodies plough through (they're held on course, so it can't slow them).
					chunk.CollisionGroup = Ragdoll.RUBBLE_GROUP
					chunk.CustomPhysicalProperties = PhysicalProperties.new(V.RubbleDensity, 0.4, 0.1)
					chunk.Parent = workspace
					chunk:SetNetworkOwner(nil)
					local skimDir = frame:VectorToWorldSpace(slideLocal)
					if punch and velocity and velocity.Magnitude > 1 then
						-- Blasted through: the rubble flies on with the body, into the room.
						chunk.AssemblyLinearVelocity = velocity * (0.35 + math.random() * 0.4)
							+ Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5) * 30
					else
						chunk.AssemblyLinearVelocity = normal * (8 + math.random() * 22 * (0.5 + strength))
							+ skimDir * (stretch - 1) * 25
							+ Vector3.new(math.random() - 0.5, math.random() * 0.6, math.random() - 0.5) * 18
					end
					chunk.AssemblyAngularVelocity = Vector3.new(
						math.random() - 0.5,
						math.random() - 0.5,
						math.random() - 0.5
					) * 20
					-- Lies in a pile under the hole for a while, then settles down into the ground and goes
					-- (sinking reads as rubble settling; shrinking in mid-air didn't make sense).
					task.delay(V.RubbleSeconds + math.random() * 3, function()
						if chunk.Parent then
							chunk.Anchored = true
							chunk.CanCollide = false
							local tween = TweenService:Create(
								chunk,
								TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
								{ CFrame = chunk.CFrame - Vector3.new(0, chunk.Size.Magnitude, 0), Transparency = 1 }
							)
							tween.Completed:Connect(function()
								chunk:Destroy()
							end)
							tween:Play()
						end
					end)
					Debris:AddItem(chunk, V.RubbleSeconds + 6) -- safety net
				end
				z = z2
			end
			y = y2
		end
		x = x2
	end

	-- Retire the block that was hit: the original waits off-world for the repair; pieces just go.
	if records[source] == rec and rec.Original == source then
		source.Parent = nil
	else
		rec.Pieces[source] = nil
		pieceOf[source] = nil
		source:Destroy()
	end
	restoreLater(rec)
	return true
end

-- Should a hit at `normal` also break this other block (a pier, a beam, a ledge standing proud of the
-- wall)? It must be thin along the hit direction and face it, but unlike the wall itself it may be a
-- long bar: only floors and ceilings (wide flat slabs) are spared, so bodies don't drop through storeys.
local function alsoBreaks(part: BasePart, normal: Vector3): boolean
	local n = part.CFrame:VectorToObjectSpace(normal)
	local size = part.Size
	local ax, ay, az = math.abs(n.X), math.abs(n.Y), math.abs(n.Z)
	if math.max(ax, ay, az) < 0.8 then
		return false
	end
	local thickness = if ax >= ay and ax >= az then size.X elseif ay >= az then size.Y else size.Z
	if thickness > 3 then
		return false
	end
	-- A floor/ceiling: its thinnest side is vertical and it is wide in both directions.
	local smallest = math.min(size.X, size.Y, size.Z)
	local middle = size.X + size.Y + size.Z - smallest - math.max(size.X, size.Y, size.Z)
	local up = part.CFrame:VectorToObjectSpace(Vector3.yAxis)
	local thinAxisUp = if smallest == size.X
		then math.abs(up.X)
		elseif smallest == size.Y then math.abs(up.Y)
		else math.abs(up.Z)
	return not (thinAxisUp > 0.8 and middle > 4)
end

-- A smaller hit that isn't strong enough to punch through still chews the thin things around it
-- (beams, piers) that stand in the dent, not just the block that was struck.
function VoxelBreak.dent(first: Instance, at: Vector3, normal: Vector3, strength: number, velocity: Vector3?): boolean
	local V = Config.Voxel
	-- The neighbours are picked before the hit: afterwards the wall's own fresh slabs would qualify too.
	local others = {}
	local map = workspace:FindFirstChild("Map")
	if map then
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { map }
		local reach = (V.MinRadius + (V.MaxRadius - V.MinRadius) * strength) * 1.2
		for _, part in workspace:GetPartBoundsInRadius(at, reach, params) do
			if
				part ~= first
				and part:IsA("Part")
				and not pieceOf[part]
				and breakable(part)
				and alsoBreaks(part, normal)
			then
				table.insert(others, part)
			end
		end
	end
	local broke = VoxelBreak.hit(first, at, normal, strength, velocity)
	for _, part in others do
		broke = VoxelBreak.hit(part, at, normal, strength, velocity) or broke
	end
	return broke
end

-- A body hitting a wall hard enough goes straight through: every wall-like block around the impact
-- (thin along the hit direction - wall bands, glass, piers, partitions) gets a hole through its full
-- thickness. Floors and ceilings are left alone so bodies don't drop through storeys.
-- Also returns every material it broke ({ [kind] = colour }), so a window smashed together with its
-- frame and the wall around it gets glass, wood and plaster effects, not just the first part's.
function VoxelBreak.punch(
	first: Instance,
	at: Vector3,
	normal: Vector3,
	strength: number,
	velocity: Vector3?,
	body: Vector3?
): (boolean, { [string]: Color3 })
	local V = Config.Voxel
	local reach = (V.PunchRadius + V.PunchGrow * strength) * 1.8
	local mix: { [string]: Color3 } = {}
	local map = workspace:FindFirstChild("Map")
	if not map then
		return false, mix
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { map }
	local function smash(part: Instance): boolean
		local kind = VoxelBreak.kindOf(part)
		local color = if part:IsA("BasePart") then part.Color else nil
		if VoxelBreak.hit(part, at, normal, strength, velocity, true, body) then
			if color and not mix[kind] then
				mix[kind] = color
			end
			return true
		end
		return false
	end
	local broke = smash(first)
	for _, part in workspace:GetPartBoundsInRadius(at, reach, params) do
		if part ~= first and part:IsA("Part") and breakable(part) and alsoBreaks(part, normal) then
			broke = smash(part) or broke
		end
	end
	-- For a moment the broken edges don't collide with ragdolls, so the body sails through cleanly
	-- instead of clipping a limb on the rim and bouncing off.
	if broke then
		local passed = {}
		for _, piece in workspace:GetPartBoundsInRadius(at, reach, params) do
			if pieceOf[piece] and piece.CollisionGroup ~= Ragdoll.PASS_GROUP then
				passed[piece] = piece.CollisionGroup
				piece.CollisionGroup = Ragdoll.PASS_GROUP
			end
		end
		task.delay(V.PassSeconds, function()
			for piece, group in passed do
				if piece.Parent then
					piece.CollisionGroup = group
				end
			end
		end)
	end
	return broke, mix
end

return VoxelBreak
