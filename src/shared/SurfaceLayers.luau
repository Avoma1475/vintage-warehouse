-- Heights for flat marks laid on a surface (blood, scuffs, cracks, crater shading, drag lines,
-- wall cracks...), so no two marks that overlap ever sit in the same plane: that is Z-fighting,
-- the flicker where the renderer can't tell which face is in front.
--
-- Every flat mark goes through here; nothing picks its own height above a surface. Ask for a slot
-- before placing the part, build its CFrame with `SurfaceLayers.offset`, then `bind` the part:
--
--   local slot = SurfaceLayers.reserve(at, normal, footprint, { Group = group, Look = look, Life = 15 })
--   part.CFrame = frame(at + normal * SurfaceLayers.offset(slot, thickness), ...)
--   SurfaceLayers.bind(slot, part)
--
-- A footprint is what the mark covers on the plane facing `normal`: a radius round `at` (discs), or
-- SurfaceLayers.strip(along, length, width) for strips and lines, so neighbours that don't touch
-- don't count as overlapping. Rules:
--   * a new mark goes STEP above every older mark it overlaps (newest on top);
--   * marks in the same Group with the same Look (one crack, one blood streak) may share a height:
--     they draw identically, so there's nothing to fight;
--   * the same Group with different Looks (a drag line's pieces in varied earth tones) take
--     different heights, as low as they fit;
--   * a spot can stack MAX_RISE above where a mark wants to sit; past that the oldest marks it
--     overlaps are cleared so the pile stays flat to the eye.
-- (Tops are measured from the surface along its normal. Server and client each keep their own.)
local SurfaceLayers = {}

SurfaceLayers.STEP = 0.015 -- gap between the top faces of stacked marks
SurfaceLayers.BASE = 0.015 -- lowest top face above the surface itself
SurfaceLayers.MAX_RISE = 0.12 -- how far a pile can climb above its wanted height before clearing
SurfaceLayers.THIN = 0.02 -- thickness for paper-thin marks (they sink into the surface below)

export type Footprint = number | { Along: Vector3, Length: number, Width: number }

export type Slot = {
	Center: Vector3,
	Normal: Vector3,
	U: Vector3, -- in-plane axes of the footprint box (a disc is its bounding square)
	V: Vector3,
	HalfU: number,
	HalfV: number,
	Top: number,
	Group: any,
	Look: string?,
	Born: number,
	Expires: number,
	Part: BasePart?,
}

export type Options = {
	Top: number?, -- wanted height of the top face (default BASE); stacking only ever raises it
	Group: any?, -- marks drawn together as one (see above)
	Look: string?, -- what it looks like (SurfaceLayers.look); nil = differs from everything
	Life: number?, -- seconds until it's gone (a bound part going away ends it sooner)
}

local slots: { Slot } = {}
local lastPrune = 0

local function alive(s: Slot, now: number): boolean
	if now > s.Expires then
		return false
	end
	local part = s.Part
	return part == nil or part.Parent ~= nil
end

local function prune(now: number)
	if now - lastPrune < 0.5 then
		return
	end
	lastPrune = now
	local keep = {}
	for _, s in slots do
		if alive(s, now) then
			table.insert(keep, s)
		end
	end
	slots = keep
end

local function anyTangent(n: Vector3): Vector3
	return if math.abs(n.Y) < 0.95 then n:Cross(Vector3.yAxis).Unit else n:Cross(Vector3.xAxis).Unit
end

-- Footprint as a box on the plane: centre axes and half sizes.
local function boxOf(normal: Vector3, footprint: Footprint): (Vector3, Vector3, number, number)
	if type(footprint) == "number" then
		local u = anyTangent(normal)
		return u, normal:Cross(u), footprint, footprint
	end
	local along = footprint.Along - normal * footprint.Along:Dot(normal)
	local u = if along.Magnitude > 1e-4 then along.Unit else anyTangent(normal)
	return u, normal:Cross(u), footprint.Length / 2, footprint.Width / 2
end

-- If a new footprint (box round `center`) overlaps slot `s` on the same surface: how far the new
-- mark's surface sits above s's (so heights compare in one frame). nil if they don't overlap.
local function overlaps(
	s: Slot,
	center: Vector3,
	normal: Vector3,
	u: Vector3,
	v: Vector3,
	hu: number,
	hv: number
): number?
	if s.Normal:Dot(normal) < 0.9 then
		return nil -- another face (the other side of a wall, a wall meeting the floor)
	end
	local d = center - s.Center
	local off = d:Dot(s.Normal)
	if math.abs(off) > 0.1 then
		return nil -- a different surface (a step, a sill), not this one
	end
	-- Separating axes of the two boxes.
	for _, axis in { s.U, s.V, u, v } do
		local reach = math.abs(s.U:Dot(axis)) * s.HalfU
			+ math.abs(s.V:Dot(axis)) * s.HalfV
			+ math.abs(u:Dot(axis)) * hu
			+ math.abs(v:Dot(axis)) * hv
		if math.abs(d:Dot(axis)) >= reach then
			return nil
		end
	end
	return off
end

-- A strip's footprint: `length` along `along`, `width` across it.
function SurfaceLayers.strip(along: Vector3, length: number, width: number): Footprint
	return { Along = along, Length = length, Width = width }
end

-- Materials with no texture: two parts in one of these with the same colour draw identically.
-- Any other material is tiled per part, so even same-coloured overlaps of it shimmer.
local UNTEXTURED: { [Enum.Material]: boolean } = {
	[Enum.Material.SmoothPlastic] = true,
	[Enum.Material.Plastic] = true,
	[Enum.Material.Neon] = true,
	[Enum.Material.Glass] = true,
	[Enum.Material.ForceField] = true,
}

-- Identity for `Look`: marks with the same colour, untextured material and transparency draw
-- identically and may share a height. A textured material gets nil (never shares).
function SurfaceLayers.look(color: Color3, material: Enum.Material?, transparency: number?): string?
	if material and not UNTEXTURED[material] then
		return nil
	end
	return string.format(
		"%d,%d,%d|%s|%.2f",
		math.round(color.R * 255),
		math.round(color.G * 255),
		math.round(color.B * 255),
		if material then material.Name else "",
		transparency or 0
	)
end

-- A fresh group id for marks drawn together.
local groups = 0
function SurfaceLayers.group(): number
	groups += 1
	return groups
end

function SurfaceLayers.reserve(center: Vector3, normal: Vector3, footprint: Footprint, options: Options?): Slot
	local opts: Options = options or {}
	normal = normal.Unit
	local u, v, hu, hv = boxOf(normal, footprint)
	local now = os.clock()
	prune(now)
	local wanted = opts.Top or SurfaceLayers.BASE
	local group, look = opts.Group, opts.Look

	-- Heights below are measured from this mark's own surface.
	local under: { { Slot: Slot, Top: number } } = {} -- older marks it must go above
	local siblings: { number } = {} -- same-group tops it must not share
	for _, s in slots do
		local off = if alive(s, now) then overlaps(s, center, normal, u, v, hu, hv) else nil
		if off then
			if group ~= nil and s.Group == group then
				if look == nil or s.Look ~= look then
					table.insert(siblings, s.Top - off)
				end
			else
				table.insert(under, { Slot = s, Top = s.Top - off })
			end
		end
	end

	local function floorOf(): number
		local f = wanted
		for _, entry in under do
			f = math.max(f, entry.Top + SurfaceLayers.STEP)
		end
		return f
	end
	local floor = floorOf()
	if floor > wanted + SurfaceLayers.MAX_RISE then
		-- Piled too high: clear the oldest marks under it until it fits.
		table.sort(under, function(a, b)
			return a.Slot.Born < b.Slot.Born
		end)
		while #under > 0 and floor > wanted + SurfaceLayers.MAX_RISE do
			local old = (table.remove(under, 1) :: any).Slot :: Slot
			old.Expires = 0
			if old.Part then
				old.Part:Destroy()
			end
			floor = floorOf()
		end
	end

	-- Lowest height at or above the floor that no sibling with a different look is using.
	local top = floor
	local moved = true
	while moved do
		moved = false
		for _, t in siblings do
			if math.abs(t - top) < SurfaceLayers.STEP * 0.99 then
				top = t + SurfaceLayers.STEP
				moved = true
			end
		end
	end

	local slot: Slot = {
		Center = center,
		Normal = normal,
		U = u,
		V = v,
		HalfU = hu,
		HalfV = hv,
		Top = top,
		Group = group,
		Look = look,
		Born = now,
		Expires = now + (opts.Life or 30) + 2,
		Part = nil,
	}
	table.insert(slots, slot)
	return slot
end

-- How far along the normal to put the centre of a mark `thickness` thick so its top face is on the slot.
function SurfaceLayers.offset(slot: Slot, thickness: number): number
	return slot.Top - thickness / 2
end

-- Ties the slot to its part: it frees up when the part is destroyed or faded away.
function SurfaceLayers.bind(slot: Slot, part: BasePart)
	slot.Part = part
end

-- Fixed layers for static builds (a board on a table): top-face height of layer `i` (1 = lowest).
-- Anything drawn on another flat thing sits on its own layer, never level with it.
function SurfaceLayers.layer(i: number): number
	return SurfaceLayers.BASE + (i - 1) * SurfaceLayers.STEP
end

return SurfaceLayers
