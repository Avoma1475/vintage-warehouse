--!nocheck
-- Finds Z-fighting in the built map: two visible faces lying in the same plane (or within MIN_GAP of
-- it), facing the same way, and overlapping. Reads every map/**/*.rbxm directly, so Studio isn't needed.
--
--   lune run tools/zfight/scan-map          list the clashes; exits 1 if there are any
--   lune run tools/zfight/scan-map --fix    also fix them in map/ (see `fix` below), then re-check
--
-- Only plain blocks, wedges' flat faces and cylinder caps are checked: a MeshPart, union or part with
-- a SpecialMesh isn't the shape of its box. Fully transparent parts are skipped.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local Vector2 = roblox.Vector2
local Vector3 = roblox.Vector3

local MIN_GAP = 0.01 -- faces closer than this (studs) along their normal flicker against each other
local FIX_STEP = 0.02 -- how far the fix pulls a face out past the one it fights with
local MIN_AREA = 0.0004 -- ignore slivers of overlap smaller than this (square studs)

local fix = table.find(process.args, "--fix") ~= nil

-- Load -------------------------------------------------------------------------------------------
type File = { Path: string, Roots: { any }, Dirty: boolean }
local files: { File } = {}
local function walk(dir: string)
	local names = fs.readDir(dir)
	table.sort(names) -- same order on every OS
	for _, name in names do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif name:match("%.rbxm$") then
			table.insert(files, { Path = path, Roots = roblox.deserializeModel(fs.readFile(path)), Dirty = false })
		end
	end
end
walk("map")

-- Faces ------------------------------------------------------------------------------------------
type Face = {
	Part: any,
	File: File,
	Axis: string, -- "X" | "Y" | "Z" (part-local axis of the normal)
	Sign: number,
	Normal: Vector3,
	Center: Vector3,
	U: Vector3,
	V: Vector3,
	HalfU: number,
	HalfV: number,
	Round: boolean, -- a cylinder cap: a disc of radius HalfU
	Area: number,
}

local function axisVector(cf, axis: string): Vector3
	if axis == "X" then
		return cf.RightVector
	elseif axis == "Y" then
		return cf.UpVector
	end
	return -cf.LookVector -- part-local +Z
end

local function sizeOn(size: Vector3, axis: string): number
	return if axis == "X" then size.X elseif axis == "Y" then size.Y else size.Z
end

local faces: { Face } = {}
local function addFace(part, file: File, axis: string, sign: number, round: boolean)
	local cf, size = part.CFrame, part.Size
	local others = if axis == "X" then { "Y", "Z" } elseif axis == "Y" then { "X", "Z" } else { "X", "Y" }
	local n = axisVector(cf, axis) * sign
	local hu, hv = sizeOn(size, others[1]) / 2, sizeOn(size, others[2]) / 2
	if round then
		hu = math.min(hu, hv)
		hv = hu
	end
	table.insert(faces, {
		Part = part,
		File = file,
		Axis = axis,
		Sign = sign,
		Normal = n,
		Center = cf.Position + n * (sizeOn(size, axis) / 2),
		U = axisVector(cf, others[1]),
		V = axisVector(cf, others[2]),
		HalfU = hu,
		HalfV = hv,
		Round = round,
		Area = if round then math.pi * hu * hu else 4 * hu * hv,
	})
end

local function visible(part): boolean
	return part.Transparency < 0.999
end

local solids = {} -- opaque blocks: what can hide a face
for _, file in files do
	for _, root in file.Roots do
		local list = root:GetDescendants()
		table.insert(list, root)
		for _, part in list do
			if not part:IsA("BasePart") or not visible(part) then
				continue
			end
			-- A SpecialMesh (a leaf's ellipsoid) replaces the part's box: its faces aren't the box's.
			if part:FindFirstChildWhichIsA("DataModelMesh") then
				continue
			end
			if part.ClassName == "Part" then
				local shape = part.Shape.Name
				if shape == "Block" and part.Transparency == 0 then
					local size = part.Size
					table.insert(solids, { Part = part, Inverse = part.CFrame:Inverse(), Half = size / 2, Position = part.CFrame.Position, Radius = size.Magnitude / 2 })
				end
				if shape == "Block" then
					for _, axis in { "X", "Y", "Z" } do
						addFace(part, file, axis, 1, false)
						addFace(part, file, axis, -1, false)
					end
				elseif shape == "Cylinder" then
					addFace(part, file, "X", 1, true)
					addFace(part, file, "X", -1, true)
				end
			elseif part.ClassName == "WedgePart" then
				-- Flat faces: bottom (-Y), back (+Z), and the two triangular sides (counted as their box face).
				addFace(part, file, "Y", -1, false)
				addFace(part, file, "Z", 1, false)
			end
		end
	end
end

-- Overlap ----------------------------------------------------------------------------------------
-- Polygon of a face projected into face `a`'s plane coordinates.
local function polygon(f: Face, origin: Vector3, u: Vector3, v: Vector3): { Vector2 }
	local pts = {}
	if f.Round then
		for i = 0, 15 do
			local t = i / 16 * math.pi * 2
			local p = f.Center + f.U * math.cos(t) * f.HalfU + f.V * math.sin(t) * f.HalfV
			table.insert(pts, Vector2.new((p - origin):Dot(u), (p - origin):Dot(v)))
		end
	else
		for _, c in { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } } do
			local p = f.Center + f.U * f.HalfU * c[1] + f.V * f.HalfV * c[2]
			table.insert(pts, Vector2.new((p - origin):Dot(u), (p - origin):Dot(v)))
		end
	end
	-- Counter-clockwise, for clipping.
	local area = 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		area += p.X * q.Y - q.X * p.Y
	end
	if area < 0 then
		local r = {}
		for i = #pts, 1, -1 do
			table.insert(r, pts[i])
		end
		pts = r
	end
	return pts
end

local function clip(subject: { Vector2 }, clipper: { Vector2 }): { Vector2 }
	local out = subject
	for i = 1, #clipper do
		local a, b = clipper[i], clipper[i % #clipper + 1]
		local input = out
		out = {}
		if #input == 0 then
			break
		end
		local function inside(p)
			return (b.X - a.X) * (p.Y - a.Y) - (b.Y - a.Y) * (p.X - a.X) >= -1e-9
		end
		local function cross(p, q)
			local d1 = q - p
			local d2 = b - a
			local den = d1.X * d2.Y - d1.Y * d2.X
			if math.abs(den) < 1e-12 then
				return p
			end
			local t = ((a.X - p.X) * d2.Y - (a.Y - p.Y) * d2.X) / den
			return p + d1 * t
		end
		local s = input[#input]
		for _, e in input do
			if inside(e) then
				if not inside(s) then
					table.insert(out, cross(s, e))
				end
				table.insert(out, e)
			elseif inside(s) then
				table.insert(out, cross(s, e))
			end
			s = e
		end
	end
	return out
end

local function areaOf(pts: { Vector2 }): number
	local area = 0
	for i = 1, #pts do
		local p, q = pts[i], pts[i % #pts + 1]
		area += p.X * q.Y - q.X * p.Y
	end
	return math.abs(area) / 2
end

-- Opaque blocks by grid cell, to test whether a point is buried inside one.
local CELL = 16
local grid: { [string]: { any } } = {}
local function cellKey(x: number, y: number, z: number): string
	return `{x},{y},{z}`
end
local big = {} -- ground slabs and the like: too large to file by cell, always checked
for _, part in solids do
	local r = part.Radius
	local p = part.Position
	if r > CELL * 4 then
		table.insert(big, part)
		continue
	end
	for x = math.floor((p.X - r) / CELL), math.floor((p.X + r) / CELL) do
		for y = math.floor((p.Y - r) / CELL), math.floor((p.Y + r) / CELL) do
			for z = math.floor((p.Z - r) / CELL), math.floor((p.Z + r) / CELL) do
				local k = cellKey(x, y, z)
				grid[k] = grid[k] or {}
				table.insert(grid[k], part)
			end
		end
	end
end

local function within(part, p: Vector3): boolean
	local l = part.Inverse * p
	local h = part.Half
	return math.abs(l.X) < h.X and math.abs(l.Y) < h.Y and math.abs(l.Z) < h.Z
end

local function buried(p: Vector3, except1, except2): boolean
	for _, list in { grid[cellKey(math.floor(p.X / CELL), math.floor(p.Y / CELL), math.floor(p.Z / CELL))] or {}, big } do
		for _, part in list do
			if part.Part ~= except1 and part.Part ~= except2 and within(part, p) then
				return true
			end
		end
	end
	return false
end

local function insideConvex(pts: { Vector2 }, q: Vector2): boolean
	for i = 1, #pts do
		local a, b = pts[i], pts[i % #pts + 1]
		if (b.X - a.X) * (q.Y - a.Y) - (b.Y - a.Y) * (q.X - a.X) < -1e-9 then
			return false
		end
	end
	return true
end

-- Area where the two faces overlap and can actually be seen: sampled on a grid, skipping points
-- just in front of the faces that sit inside some other opaque block (a bottom resting on the
-- ground, a side buried in the next wall).
local SAMPLES = 8
local function overlap(a: Face, b: Face): number
	if (a.Center - b.Center).Magnitude > math.max(a.HalfU, a.HalfV) * 1.5 + math.max(b.HalfU, b.HalfV) * 1.5 then
		return 0
	end
	local pa = polygon(a, a.Center, a.U, a.V)
	local pb = polygon(b, a.Center, a.U, a.V)
	local shared = clip(pb, pa)
	local area = areaOf(shared)
	if area <= MIN_AREA then
		return 0
	end
	local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
	for _, q in shared do
		minX, minY = math.min(minX, q.X), math.min(minY, q.Y)
		maxX, maxY = math.max(maxX, q.X), math.max(maxY, q.Y)
	end
	local inside, open = 0, 0
	for i = 0, SAMPLES - 1 do
		for j = 0, SAMPLES - 1 do
			local q = Vector2.new(
				minX + (maxX - minX) * (i + 0.5) / SAMPLES,
				minY + (maxY - minY) * (j + 0.5) / SAMPLES
			)
			if insideConvex(shared, q) then
				inside += 1
				local p = a.Center + a.U * q.X + a.V * q.Y + a.Normal * 0.02
				if not buried(p, a.Part, b.Part) then
					open += 1
				end
			end
		end
	end
	if inside == 0 then
		return area -- a sliver too thin to sample: count it
	end
	return area * open / inside
end

-- Find -------------------------------------------------------------------------------------------
-- Bucket faces by direction and plane offset so only near-coplanar faces get compared.
local function key(n: Vector3, d: number): string
	return string.format("%d,%d,%d|%d", math.round(n.X * 50), math.round(n.Y * 50), math.round(n.Z * 50), math.floor(d / MIN_GAP))
end

local function same(a, b): boolean
	return a.Color == b.Color and a.Material == b.Material and a.Transparency == b.Transparency
end

local UNTEXTURED = { SmoothPlastic = true, Plastic = true, Neon = true, Glass = true, ForceField = true }

type Clash = { A: Face, B: Face, Area: number, Gap: number }
local function findClashes(): { Clash }
	local buckets: { [string]: { Face } } = {}
	for _, f in faces do
		local k = key(f.Normal, f.Center:Dot(f.Normal))
		buckets[k] = buckets[k] or {}
		table.insert(buckets[k], f)
	end
	local clashes: { Clash } = {}
	local seen = {}
	for _, a in faces do
		local d = a.Center:Dot(a.Normal)
		local dn = math.floor(d / MIN_GAP)
		for dd = -1, 1 do
			local list =
				buckets[string.format("%d,%d,%d|%d", math.round(a.Normal.X * 50), math.round(a.Normal.Y * 50), math.round(a.Normal.Z * 50), dn + dd)]
			for _, b in list or {} do
				if b == a or b.Part == a.Part or a.Normal:Dot(b.Normal) < 0.999 then
					continue
				end
				local gap = math.abs(b.Center:Dot(a.Normal) - d)
				if gap >= MIN_GAP then
					continue
				end
				local id = if tostring(a) < tostring(b) then tostring(a) .. tostring(b) else tostring(b) .. tostring(a)
				if seen[id] then
					continue
				end
				seen[id] = true
				-- Same colour, same untextured material: the two faces draw identically, so the
				-- fight can't be seen. Textured materials still shimmer (each part tiles its own way).
				if same(a.Part, b.Part) and UNTEXTURED[a.Part.Material.Name] then
					continue
				end
				-- Sampled from both faces: the result mustn't depend on which one was loaded first.
				local area = math.max(overlap(a, b), overlap(b, a))
				if area > MIN_AREA then
					table.insert(clashes, { A = a, B = b, Area = area, Gap = gap })
				end
			end
		end
	end
	table.sort(clashes, function(x, y)
		return x.Area > y.Area
	end)
	return clashes
end

local function path(inst): string
	local parts = {}
	while inst do
		table.insert(parts, 1, inst.Name)
		inst = inst.Parent
	end
	return table.concat(parts, ".")
end


local function report(clashes: { Clash })
	for _, c in clashes do
		print(
			string.format(
				"%-7s %6.2f sq studs  gap %.3f  %s (%s %s)  vs  %s (%s %s)",
				if same(c.A.Part, c.B.Part) then "same" else "CLASH",
				c.Area,
				c.Gap,
				path(c.A.Part),
				c.A.File.Path,
				(if c.A.Sign > 0 then "+" else "-") .. c.A.Axis,
				path(c.B.Part),
				c.B.File.Path,
				(if c.B.Sign > 0 then "+" else "-") .. c.B.Axis
			)
		)
	end
end

-- Fix --------------------------------------------------------------------------------------------
-- Pull the smaller face out past the other by FIX_STEP: its part grows on that side only, so its
-- other faces stay where they were (nothing else in the scene moves). Anything welded to it keeps
-- its place too, since only this part's size and centre change.
local function grow(f: Face, by: number)
	local part = f.Part
	local size = part.Size
	local add = if f.Axis == "X"
		then Vector3.new(by, 0, 0)
		elseif f.Axis == "Y" then Vector3.new(0, by, 0)
		else Vector3.new(0, 0, by)
	if f.Round then
		-- A cylinder's length runs along X: grow only that.
		add = Vector3.new(by, 0, 0)
	end
	part.Size = size + add
	part.CFrame = part.CFrame + f.Normal * (by / 2)
	f.File.Dirty = true
end

local clashes = findClashes()
print(`{#faces} faces checked in {#files} map files: {#clashes} overlapping coplanar face pairs`)
report(clashes)

if fix and #clashes > 0 then
	local grown = {}
	for _, c in clashes do
		-- One fix per face pair; a part whose face was already pulled out this pass is re-checked next pass.
		if grown[c.A.Part] or grown[c.B.Part] then
			continue
		end
		local small = if c.A.Area <= c.B.Area then c.A else c.B
		local other = if small == c.A then c.B else c.A
		-- Out past the other face (gap counted), so the result is FIX_STEP clear of it.
		local ahead = (small.Center - other.Center):Dot(small.Normal)
		grow(small, FIX_STEP - ahead)
		grown[small.Part] = true
	end
	for _, file in files do
		if file.Dirty then
			fs.writeFile(file.Path, roblox.serializeModel(file.Roots))
			print("wrote " .. file.Path)
		end
	end
	print("re-run to check what's left")
end

process.exit(if #clashes > 0 then 1 else 0)
