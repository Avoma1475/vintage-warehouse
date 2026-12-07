--!nocheck
-- Replaces the Cafe's placeholder plants (single LeafyGrass balls / blocks, fabric flower balls) with
-- plants built from leaves: flattened ellipsoid leaves (Part + Sphere SpecialMesh) on thin stems, in
-- varied greens. Run once from the repo root; it rewrites the map/Cafe files in place:
--
--   lune run tools/map/regrow-plants
--
-- Each plant is a Model named like the part it replaced, built where that part was, from a seed
-- taken from its position (so re-running on the old map gives the same plants). Running it on a map
-- that has already been regrown does nothing (there are no placeholder parts left).
--
-- Leaves and stems don't collide and can't be hit by raycasts: flying bodies pass through, and blood
-- doesn't land on them. Pots get a soil top, a step above the pot's rim (never level: no Z-fighting).
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local CFrame = roblox.CFrame
local Vector3 = roblox.Vector3
local Color3 = roblox.Color3
local Instance = roblox.Instance
local Enum = roblox.Enum

local FILES = {
	"map/Cafe/Decor.rbxm",
	"map/Cafe/Exterior.rbxm",
	"map/Cafe/Terrace.rbxm",
	"map/Cafe/Kitchen.rbxm",
	"map/Cafe/Bathroom.rbxm",
}
local POT_NAMES = { Plant = true, FloorPot = true, Planter = true, Pot = true }

local UP = Vector3.new(0, 1, 0)
local STEM_GREEN = Color3.fromRGB(74, 98, 52)
local BARK = Color3.fromRGB(96, 74, 52)
local SOIL = Color3.fromRGB(58, 42, 30)
local POLLEN = Color3.fromRGB(246, 206, 72)

-- Helpers -----------------------------------------------------------------------------------------
local function rngFor(p: Vector3)
	local s = math.floor(math.abs(p.X * 7385.6093 + p.Y * 1934.9663 + p.Z * 8349.2791)) % 2147483000 + 1
	return function(a: number?, b: number?): number
		s = (s * 16807) % 2147483647
		local r = (s - 1) / 2147483646
		if a then
			return a + (b - a) * r
		end
		return r
	end
end

local function lerpColor(a: Color3, b: Color3, t: number): Color3
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

-- A green range from a base colour: shaded old leaves to bright young ones.
local function greens(base: Color3)
	local dark = lerpColor(base, Color3.fromRGB(18, 38, 16), 0.45)
	local light = lerpColor(base, Color3.fromRGB(150, 190, 70), 0.35)
	return function(t: number): Color3
		return lerpColor(dark, light, math.clamp(t, 0, 1))
	end
end

local function decorate(part)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
end

-- Direction from azimuth and elevation (radians).
local function heading(az: number, el: number): Vector3
	return Vector3.new(math.cos(az) * math.cos(el), math.sin(el), math.sin(az) * math.cos(el))
end

-- Rotate `v` about `axis` by `angle`.
local function rotate(v: Vector3, axis: Vector3, angle: number): Vector3
	return CFrame.fromAxisAngle(axis.Unit, angle):VectorToWorldSpace(v)
end

-- Any vector at right angles to `v`.
local function perpendicular(v: Vector3): Vector3
	local other = if math.abs(v.Y) < 0.9 then UP else Vector3.new(1, 0, 0)
	return v:Cross(other).Unit
end

-- A leaf: an ellipsoid `length` long and `width` wide, its base at `at`, running along `dir`, its
-- face turned toward `face` (roughly; it's made square to `dir`).
local function leafPart(model, center: Vector3, dir: Vector3, up: Vector3, length: number, width: number, color: Color3)
	local part = Instance.new("Part")
	part.Name = "Leaf"
	decorate(part)
	part.Material = Enum.Material.SmoothPlastic
	part.Reflectance = 0.03
	part.Color = color
	part.Size = Vector3.new(width, math.max(0.03, width * 0.08), length)
	part.CFrame = CFrame.lookAt(center, center + dir, up)
	part.CastShadow = length > 0.6
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = part
	part.Parent = model
	return part
end

-- A leaf: an ellipsoid `length` long and `width` wide, its base at `at`, running along `dir`, its
-- face turned toward `face` (roughly; it's made square to `dir`). `fold` (radians) builds it as two
-- halves angled up along the midrib, which gives a pointed outline and catches the light like a leaf.
local function leaf(model, at: Vector3, dir: Vector3, face: Vector3, length: number, width: number, color: Color3, fold: number?)
	dir = dir.Unit
	local up = face - dir * face:Dot(dir)
	up = if up.Magnitude > 1e-3 then up.Unit else perpendicular(dir)
	local center = at + dir * (length * 0.48)
	if not fold then
		return leafPart(model, center, dir, up, length, width, color)
	end
	local side = dir:Cross(up).Unit
	local first
	for _, k in { 1, -1 } do
		local halfUp = rotate(up, dir, -k * fold)
		local c = center + side * (k * width * 0.2) + up * (width * 0.04)
		-- The two halves differ a shade, like the light and shaded sides of a fold.
		local shade = if k > 0 then color else lerpColor(color, Color3.new(0, 0, 0), 0.12)
		local part = leafPart(model, c, dir, halfUp, length * 0.97, width * 0.6, shade)
		first = first or part
	end
	return first
end

-- A stem: a thin round rod from a to b.
local function stem(model, a: Vector3, b: Vector3, thick: number, color: Color3, name: string?)
	local d = b - a
	local len = d.Magnitude
	if len < 1e-3 then
		return
	end
	local center = (a + b) / 2
	local part = Instance.new("Part")
	part.Name = name or "Stem"
	decorate(part)
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	-- A cylinder runs along X: point X along the stem.
	part.Shape = Enum.PartType.Cylinder
	part.Size = Vector3.new(len + thick * 0.5, thick, thick)
	local x = d.Unit
	part.CFrame = CFrame.fromMatrix(center, x, perpendicular(x))
	part.CastShadow = thick > 0.12
	part.Parent = model
end

local function ball(model, at: Vector3, diameter: number, color: Color3, name: string)
	local part = Instance.new("Part")
	part.Name = name
	decorate(part)
	part.Shape = Enum.PartType.Ball
	part.Material = Enum.Material.SmoothPlastic
	part.Color = color
	part.Size = Vector3.new(diameter, diameter, diameter)
	part.CFrame = CFrame.new(at)
	part.CastShadow = false
	part.Parent = model
	return part
end

-- Pots ---------------------------------------------------------------------------------------------
-- Top of a pot (an upright cylinder: its X axis points up), and its radius.
local function potTop(pot)
	local axis = pot.CFrame.RightVector
	if math.abs(axis.Y) > 0.9 and pot.Shape == Enum.PartType.Cylinder then
		return pot.CFrame.Position.Y + pot.Size.X / 2, math.min(pot.Size.Y, pot.Size.Z) / 2
	end
	return pot.CFrame.Position.Y + pot.Size.Y / 2, math.min(pot.Size.X, pot.Size.Z) / 2
end

local function findPot(pots, at: Vector3)
	local best, bestD = nil, math.huge
	for _, pot in pots do
		local p = pot.CFrame.Position
		local flat = Vector3.new(p.X - at.X, 0, p.Z - at.Z).Magnitude
		local top = potTop(pot)
		-- The pot right under it: close sideways and the smallest drop (shelves stack pots).
		local score = flat + (at.Y - top) * 2
		if flat < 1.4 and top <= at.Y + 0.2 and at.Y - top < 4 and score < bestD then
			best, bestD = pot, score
		end
	end
	return best
end

local soiled = {}
local function soil(pot)
	if soiled[pot] or pot.Shape ~= Enum.PartType.Cylinder then
		return
	end
	soiled[pot] = true
	local top, radius = potTop(pot)
	local p = pot.CFrame.Position
	local part = Instance.new("Part")
	part.Name = "Soil"
	decorate(part)
	part.Shape = Enum.PartType.Cylinder
	part.Material = Enum.Material.Ground
	part.Color = SOIL
	-- 0.06 thick, its top 0.03 above the rim: a step clear of the pot's own top face.
	part.Size = Vector3.new(0.06, radius * 1.8, radius * 1.8)
	part.CFrame = CFrame.fromMatrix(Vector3.new(p.X, top, p.Z), UP, Vector3.new(1, 0, 0))
	part.CastShadow = false
	part.Parent = pot.Parent
end

-- Plants -------------------------------------------------------------------------------------------
-- Leafy pot plant (pothos-like): broad leaves on short stems arching out of the pot.
local function leafyPot(model, base: Vector3, radius: number, color: Color3, r)
	local tone = greens(color)
	local n = math.floor(r(12, 16))
	for i = 1, n do
		local t = r()
		local az = i / n * math.pi * 2 + r(-0.4, 0.4)
		local el = math.rad(75 - 70 * t)
		local tip = base + heading(az, el) * radius * (0.3 + 0.45 * t)
		stem(model, base + Vector3.new(0, 0.02, 0), tip, 0.035, STEM_GREEN)
		local dir = heading(az, el - math.rad(30 + 25 * t))
		local side = Vector3.new(-math.sin(az), 0, math.cos(az))
		local face = rotate(dir:Cross(side), dir, r(-0.5, 0.5))
		local length = radius * r(0.6, 0.85)
		leaf(model, tip, dir, face, length, length * r(0.6, 0.72), tone(r(0.15, 0.85)), 0.28)
	end
end

-- Herbs (basil-like): upright stems with pairs of leaves at each node.
local function herbs(model, base: Vector3, radius: number, color: Color3, r)
	local tone = greens(color)
	local stems = math.floor(r(4, 6))
	for i = 1, stems do
		local az = i / stems * math.pi * 2 + r(-0.5, 0.5)
		local lean = heading(az, math.rad(r(68, 82)))
		local foot = base + Vector3.new(math.cos(az), 0, math.sin(az)) * radius * 0.2
		local height = radius * r(0.9, 1.3)
		local top = foot + lean * height
		stem(model, foot, top, 0.03, STEM_GREEN)
		local nodes = 4
		for k = 1, nodes do
			local at = foot + lean * height * (k / nodes)
			local turn = (k % 2) * math.pi / 2 + az
			for _, s in { 1, -1 } do
				local out = Vector3.new(math.cos(turn) * s, 0, math.sin(turn) * s)
				local dir = (out + UP * 0.7).Unit
				local length = radius * (0.34 - 0.04 * k) * r(0.9, 1.1)
				leaf(model, at, dir, UP, length, length * 0.62, tone(0.35 + 0.15 * k + r(-0.1, 0.1)))
			end
		end
	end
end

-- Fiddle-leaf fig: a trunk with big leaves spiralling up the top two thirds.
local function fig(model, base: Vector3, height: number, spread: number, color: Color3, r)
	local tone = greens(color:Lerp(Color3.fromRGB(28, 70, 30), 0.55))
	local points = { base }
	local p = base
	for i = 1, 4 do
		p = p + Vector3.new(r(-0.12, 0.12), height / 4, r(-0.12, 0.12))
		points[i + 1] = p
	end
	for i = 1, 4 do
		stem(model, points[i], points[i + 1], 0.2 - i * 0.025, BARK, "Trunk")
	end
	local n = math.floor(r(34, 40))
	local az = r(0, math.pi * 2)
	for i = 1, n do
		local t = i / n
		local h = 0.35 + 0.65 * t
		local seg = math.min(4, math.floor(h * 4) + 1)
		local f = h * 4 - (seg - 1)
		local at = points[seg]:Lerp(points[seg + 1], math.clamp(f, 0, 1))
		az += math.rad(137.5)
		local el = math.rad(r(15, 50) + 25 * t)
		local length = r(1.2, 1.6) * (1.1 - 0.35 * t) * spread
		local petiole = at + heading(az, el) * 0.18
		stem(model, at, petiole, 0.05, STEM_GREEN)
		local dir = heading(az, el - math.rad(r(20, 40)))
		local side = Vector3.new(-math.sin(az), 0, math.cos(az))
		local face = rotate(dir:Cross(side), dir, r(-0.35, 0.35))
		leaf(model, petiole, dir, face, length, length * r(0.62, 0.72), tone(0.1 + 0.5 * t + r(-0.1, 0.1)), 0.22)
	end
end

-- Areca palm: canes with arching fronds of thin paired leaflets.
local function palm(model, base: Vector3, height: number, spread: number, color: Color3, r)
	local tone = greens(color:Lerp(Color3.fromRGB(120, 160, 60), 0.25))
	local canes = 5
	for c = 1, canes do
		local az = c / canes * math.pi * 2 + r(-0.4, 0.4)
		local caneTop = base + heading(az, math.rad(r(76, 86))) * height * r(0.55, 0.8)
		stem(model, base + Vector3.new(0, 0.02, 0), caneTop, 0.07, Color3.fromRGB(128, 140, 70), "Cane")
		for f = 1, 4 do
			local faz = az + (f - 2.5) * r(0.55, 0.8)
			local dir = heading(faz, math.rad(r(55, 75)))
			local at = caneTop
			local segments = 8
			local segLen = spread * 0.2
			for s = 1, segments do
				local nextAt = at + dir * segLen
				stem(model, at, nextAt, 0.035, Color3.fromRGB(110, 130, 58), "Rachis")
				local side = dir:Cross(UP)
				side = if side.Magnitude > 1e-3 then side.Unit else perpendicular(dir)
				local face = side:Cross(dir).Unit
				if face.Y < 0 then
					face = -face
				end
				for _, k in { 1, -1 } do
					-- Long narrow leaflets sweeping forward along the frond and drooping.
					local out = (side * k * 0.75 + dir * 0.65 - UP * 0.45).Unit
					local length = spread * (0.62 - 0.045 * s) * r(0.9, 1.1)
					leaf(model, nextAt, out, face, length, 0.075, tone(0.25 + 0.06 * s + r(-0.1, 0.1)))
				end
				at = nextAt
				-- Bend downward a little each segment.
				local bendAxis = dir:Cross(UP)
				if bendAxis.Magnitude > 1e-3 then
					dir = rotate(dir, bendAxis.Unit, -math.rad(9))
				end
			end
		end
	end
end

-- Trailing ivy from the top shelf: over the front edge and down, small leaves alternating.
local function ivy(model, x: Vector3, bottomY: number, color: Color3, r)
	local tone = greens(color)
	for strand = 1, 2 do
		local sx = x.X + (strand - 1.5) * r(0.5, 0.8)
		local points = {
			Vector3.new(sx + r(-0.1, 0.1), 11.74, -93.75),
			Vector3.new(sx + r(-0.1, 0.1), 11.78, -93.12),
		}
		local y = 11.55
		local phase = r(0, math.pi * 2)
		local bottom = bottomY + r(-0.2, 0.3)
		while y > bottom do
			table.insert(points, Vector3.new(sx + math.sin(y * 2.3 + phase) * 0.12, y, -93.08 + r(-0.03, 0.05)))
			y -= r(0.22, 0.3)
		end
		for i = 1, #points - 1 do
			stem(model, points[i], points[i + 1], 0.03, Color3.fromRGB(78, 70, 48))
		end
		for i = 2, #points do
			local at = points[i]
			-- One or two leaves a node, alternating sides, each turned its own way; smaller toward
			-- the growing tip.
			local tip = math.clamp((#points - i) / 4, 0.45, 1)
			for k = 1, if r() < 0.4 then 2 else 1 do
				local s = if (i + k) % 2 == 0 then 1 else -1
				local dir = Vector3.new(s * r(0.5, 1), r(-0.8, -0.2), r(0.2, 0.7))
				local face = Vector3.new(r(-0.6, 0.6), r(0, 0.6), 1)
				local length = r(0.2, 0.36) * tip
				leaf(model, at, dir, face, length, length * r(0.62, 0.8), tone(r(0.05, 0.85)))
			end
		end
	end
end

-- A leafy clump (climber / shrub / tree crown): a core in the leaves' own mid-green, covered in
-- overlapping leaves like scales, each tilted out. `coverage` ~ how much of the core the leaves hide
-- (the leaf count follows the core's area); `keep` drops leaves where they'd never be seen.
-- No LeafyGrass anywhere: its texture is full of orange autumn leaves.
local function clump(
	model,
	center: Vector3,
	radius: number,
	color: Color3,
	r,
	leafLength: number,
	coverage: number,
	keep: ((Vector3) -> boolean)?,
	old: any?,
	noCore: boolean?
)
	local tone = greens(color)
	if not noCore then
		-- It takes the old part's collision and query flags, so bodies and effects meet the plant
		-- as they did before.
		local core = ball(model, center, radius * 2, tone(0.28), "Core")
		core.Material = Enum.Material.Fabric -- matte: no shiny highlight giving the ball away
		if old then
			core.CanCollide, core.CanQuery, core.CanTouch = old.CanCollide, old.CanQuery, old.CanTouch
		end
	end
	local count = math.max(8, math.floor(coverage * 25.8 * radius * radius / (leafLength * leafLength)))
	local golden = math.pi * (3 - math.sqrt(5))
	for i = 0, count - 1 do
		local y = 1 - (i + 0.5) / count * 2
		local ring = math.sqrt(1 - y * y)
		local th = golden * i + r(-0.25, 0.25)
		local out = Vector3.new(math.cos(th) * ring, y, math.sin(th) * ring)
		local at = center + out * radius * r(0.88, 0.98)
		if keep and not keep(at) then
			continue
		end
		local along = rotate(perpendicular(out), out, r(0, math.pi * 2))
		local dir = (along + out * r(0.35, 0.7)).Unit
		local length = leafLength * r(0.8, 1.2)
		-- Lighter on top where the light falls, darker underneath.
		local shade = 0.2 + 0.45 * (y + 1) / 2 + r(-0.12, 0.12)
		leaf(model, at, dir, (out + UP * 0.3).Unit, length, length * r(0.55, 0.68), tone(shade))
	end
end

-- A flower facing `face`: petals round a pollen centre.
local function flower(model, at: Vector3, face: Vector3, diameter: number, color: Color3, r)
	face = face.Unit
	local petals = math.floor(r(5, 7))
	local spin = r(0, math.pi * 2)
	local start = perpendicular(face)
	for i = 1, petals do
		local out = rotate(start, face, spin + i / petals * math.pi * 2)
		local dir = (out + face * 0.25).Unit
		local length = diameter * 0.5 * r(0.9, 1.05)
		leaf(model, at, dir, face, length, length * 0.62, lerpColor(color, Color3.new(1, 1, 1), r(0, 0.15))).Name =
			"Petal"
	end
	ball(model, at + face * 0.02, diameter * 0.26, POLLEN, "Center")
end

-- Map pass -----------------------------------------------------------------------------------------
local total, replaced = 0, 0
for _, path in FILES do
	local roots = roblox.deserializeModel(fs.readFile(path))
	local all, pots = {}, {}
	for _, root in roots do
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(all, d)
				if POT_NAMES[d.Name] then
					table.insert(pots, d)
				end
			end
		end
	end
	local function named(name: string)
		local list = {}
		for _, d in all do
			if d.Name == name and d.Parent then
				table.insert(list, d)
			end
		end
		return list
	end
	local function newModel(old, name: string?)
		local model = Instance.new("Model")
		model.Name = name or old.Name
		model.Parent = old.Parent
		return model
	end
	local function remove(old)
		old.Parent = nil
		replaced += 1
	end
	local count0 = 0
	for _, d in all do
		count0 += 1
	end

	-- Shelf pot plants and kitchen herbs.
	for _, name in { "PlantLeaves", "HerbLeaves" } do
		for _, old in named(name) do
			local c = old.CFrame.Position
			local radius = old.Size.X / 2
			local pot = findPot(pots, c - Vector3.new(0, radius * 0.6, 0))
			local base = if pot then Vector3.new(c.X, (potTop(pot)) + 0.03, c.Z) else c - Vector3.new(0, radius * 0.55, 0)
			if pot then
				soil(pot)
			end
			local model = newModel(old)
			if name == "HerbLeaves" then
				herbs(model, base, radius * 1.1, old.Color, rngFor(c))
			else
				leafyPot(model, base, radius * 1.15, old.Color, rngFor(c))
			end
			remove(old)
		end
	end

	-- Floor plants: each pot's stack of balls becomes one fig.
	local groups = {}
	for _, old in named("FloorPlant") do
		local pot = findPot(pots, old.CFrame.Position)
		local key = pot or old
		groups[key] = groups[key] or {}
		table.insert(groups[key], old)
	end
	for pot, balls in groups do
		local topY, spread, color = -math.huge, 0, balls[1].Color
		for _, b in balls do
			topY = math.max(topY, b.CFrame.Position.Y + b.Size.Y / 2)
			spread = math.max(spread, b.Size.X / 2)
		end
		local p = pot.CFrame.Position
		local baseY = if pot.Name == "FloorPot" then potTop(pot) + 0.03 else balls[1].CFrame.Position.Y - balls[1].Size.Y / 2
		if pot.Name == "FloorPot" then
			soil(pot)
		end
		local model = newModel(balls[1], "FloorPlant")
		fig(model, Vector3.new(p.X, baseY, p.Z), topY - baseY - 0.6, spread / 1.3, color, rngFor(p))
		for _, b in balls do
			remove(b)
		end
	end

	-- Bathroom palm.
	for _, old in named("Palm") do
		local c = old.CFrame.Position
		local pot = findPot(pots, c - Vector3.new(0, old.Size.Y / 2, 0))
		local baseY = if pot then potTop(pot) + 0.03 else c.Y - old.Size.Y / 2
		if pot then
			soil(pot)
		end
		local model = newModel(old)
		palm(model, Vector3.new(c.X, baseY, c.Z), (c.Y + old.Size.Y / 2) - baseY, old.Size.X / 2, old.Color, rngFor(c))
		remove(old)
	end

	-- Ivy trailing off the top shelf.
	for _, old in named("Ivy") do
		local c = old.CFrame.Position
		local model = newModel(old)
		ivy(model, c, c.Y - old.Size.Y / 2, old.Color, rngFor(c))
		remove(old)
	end

	-- The vine arch round the front door: a stem through the clumps, leaves, flowers.
	local foliage = named("Foliage")
	if #foliage > 0 then
		local wallZ = 71.95 -- the facade's outer face
		local function clear(at: Vector3)
			return at.Z > wallZ + 0.06
		end
		local left, right, top = {}, {}, {}
		for _, f in foliage do
			local p = f.CFrame.Position
			if p.X < -3.1 and p.Y < 11.6 then
				table.insert(left, f)
			elseif p.X > 8.1 and p.Y < 11.6 then
				table.insert(right, f)
			else
				table.insert(top, f)
			end
		end
		table.sort(left, function(a, b)
			return a.CFrame.Position.Y < b.CFrame.Position.Y
		end)
		table.sort(top, function(a, b)
			return a.CFrame.Position.X < b.CFrame.Position.X
		end)
		table.sort(right, function(a, b)
			return a.CFrame.Position.Y > b.CFrame.Position.Y
		end)
		local path = {}
		for _, list in { left, top, right } do
			for _, f in list do
				table.insert(path, f)
			end
		end
		local vine = newModel(foliage[1], "Vine")
		local r = rngFor(Vector3.new(1, 2, 3))
		local floor = path[1].CFrame.Position
		local prev = Vector3.new(floor.X, 0.3, 72.25)
		for _, f in path do
			local p = f.CFrame.Position
			local nextAt = Vector3.new(p.X + r(-0.15, 0.15), p.Y + r(-0.15, 0.15), 72.3)
			stem(vine, prev, nextAt, 0.07, Color3.fromRGB(92, 78, 56), "Vine")
			prev = nextAt
		end
		stem(vine, prev, Vector3.new(prev.X, 0.3, 72.25), 0.07, Color3.fromRGB(92, 78, 56), "Vine")
		for _, f in foliage do
			local p = f.CFrame.Position
			local model = newModel(f)
			local radius = f.Size.X / 2
			-- Pulled off the wall so the core and leaves never sink into it.
			local center = Vector3.new(p.X, p.Y, math.max(p.Z, wallZ + radius * 0.75))
			clump(model, center, radius * 0.8, f.Color, rngFor(p), 0.36, 0.95, clear, f)
			remove(f)
		end
		for _, b in named("Bloom") do
			local p = b.CFrame.Position
			local model = newModel(b)
			local rr = rngFor(p)
			local face = (Vector3.new(rr(-0.35, 0.35), rr(-0.2, 0.35), 1)).Unit
			flower(model, Vector3.new(p.X, p.Y, math.max(p.Z, 73.0)), face, b.Size.X * 0.85, b.Color, rr)
			remove(b)
		end
	end

	-- Terrace: shrubs in pots, flowers poking out of them.
	local shrubs = named("PotShrub")
	for _, old in shrubs do
		local c = old.CFrame.Position
		local radius = old.Size.X / 2
		local pot = findPot(pots, c - Vector3.new(0, radius, 0))
		local rimY = if pot then potTop(pot) else c.Y - radius
		if pot then
			soil(pot)
		end
		local model = newModel(old)
		clump(model, c, radius * 0.85, old.Color, rngFor(c), 0.3 * radius / 0.765, 1.0, function(at)
			return at.Y > rimY - 0.05
		end, old)
	end
	for _, old in named("PotFlower") do
		local p = old.CFrame.Position
		local host, hostD = nil, math.huge
		for _, s in shrubs do
			local d = (s.CFrame.Position - p).Magnitude
			if d < hostD then
				host, hostD = s, d
			end
		end
		local model = newModel(old)
		local rr = rngFor(p)
		if host and hostD < 2 then
			local c = host.CFrame.Position
			local radius = host.Size.X / 2
			local out = (p - c + UP * 0.35).Unit
			local head = c + out * (radius * 0.95 + 0.1)
			stem(model, c + out * radius * 0.5, head, 0.03, STEM_GREEN)
			flower(model, head, (out + UP).Unit, old.Size.X * 0.9, old.Color, rr)
		else
			flower(model, p, UP, old.Size.X * 0.9, old.Color, rr)
		end
		remove(old)
	end
	for _, old in shrubs do
		remove(old)
	end

	-- Planter-box hedges.
	for _, old in named("Shrub") do
		local c = old.CFrame.Position
		local radius = old.Size.X / 2
		local model = newModel(old)
		clump(model, c, radius * 0.85, old.Color, rngFor(c), 0.52, 1.1, function(at)
			return at.Y > 2.7 -- above the planter soil
		end, old)
		remove(old)
	end

	-- Street trees: each crown ball becomes leaf masses on branches, leaves over the outside.
	local canopies = named("Canopy")
	if #canopies > 0 then
		local trunks = {}
		for _, d in all do
			if d.Name == "Trunk" and d.Parent and d.Parent.Name == "Terrace" then
				table.insert(trunks, d)
			end
		end
		for _, old in canopies do
			local c = old.CFrame.Position
			local radius = old.Size.X / 2
			local rr = rngFor(c)
			local trunk, best = nil, math.huge
			for _, t in trunks do
				local tp = t.CFrame.Position
				local d = Vector3.new(tp.X - c.X, 0, tp.Z - c.Z).Magnitude
				if d < best then
					trunk, best = t, d
				end
			end
			local model = newModel(old)
			if trunk then
				local tp = trunk.CFrame.Position
				local top = tp.Y + trunk.Size.X / 2
				local fork = Vector3.new(tp.X, top - 0.6, tp.Z)
				stem(model, fork, c:Lerp(fork, 0.25), 0.32, BARK, "Branch")
			end
			local tone = greens(old.Color)
			-- Two or three leaf masses in varied greens inside the ball, then leaves over its outside.
			for m = 1, math.floor(rr(2, 4)) do
				local off = Vector3.new(rr(-1, 1), rr(-0.6, 0.8), rr(-1, 1)) * radius * 0.3
				local mass = ball(model, c + off, radius * rr(1.3, 1.5), tone(rr(0.15, 0.45)), "Core")
				mass.Material = Enum.Material.Fabric
				mass.CanCollide, mass.CanQuery, mass.CanTouch = old.CanCollide, old.CanQuery, old.CanTouch
			end
			clump(model, c, radius * 0.9, old.Color, rr, 1.45, 0.6, function(at)
				return at.Y > c.Y - radius * 0.5 -- the underside is in shade and out of sight
			end, nil, true)
			remove(old)
		end
	end

	local made = 0
	for _, root in roots do
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") then
				made += 1
			end
		end
	end
	if made ~= count0 then
		fs.writeFile(path, roblox.serializeModel(roots))
		print(`{path}: {count0} -> {made} parts`)
	end
	total += made - count0
end
print(`replaced {replaced} placeholder parts; {total >= 0 and "+" or ""}{total} parts overall`)
