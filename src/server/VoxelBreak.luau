-- Voxel destruction for walls (server, so everyone sees the same holes and collides with them).
-- A hit splits the block into up to six slabs around a small box at the impact, refills that box
-- with a grid of voxel cubes, and knocks out the cubes nearest the hit: some fly off as debris,
-- the rest leave a jagged dent. Hitting the same spot again keeps chewing into the pieces.
-- Each wall repairs itself RestoreSeconds after its last hit.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ragdoll = require(script.Parent.Ragdoll)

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
		record.Original.Parent = record.Parent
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
	piece.Size = size
	piece.CFrame = frame * CFrame.new((lo + hi) / 2)
	piece.Parent = record.Parent
	record.Pieces[piece] = true
	pieceOf[piece] = record
	return piece
end

-- Breaks `part` where it was hit. strength 0..1 scales the size of the dent.
function VoxelBreak.hit(part: Instance, at: Vector3, normal: Vector3, strength: number)
	if not breakable(part) then
		return
	end
	local source = part :: BasePart
	local record = pieceOf[source]
	if not record then
		record = { Original = source, Parent = source.Parent :: Instance, Pieces = {}, Token = 0 }
		records[source] = record
	end
	local rec = record :: Record

	local V = Config.Voxel
	local frame = source.CFrame
	local half = source.Size / 2
	local hitLocal = frame:PointToObjectSpace(at)
	local normalLocal = frame:VectorToObjectSpace(normal)
	local radius = V.MinRadius + (V.MaxRadius - V.MinRadius) * strength
	local maxDepth = V.MinDepth + (V.MaxDepth - V.MinDepth) * strength

	-- Hole box on the voxel grid (measured from the block's corner), clamped to the block.
	local function snapLow(v: number, minimum: number): number
		return minimum + math.floor((v - minimum) / V.Size) * V.Size
	end
	local function snapHigh(v: number, minimum: number): number
		return minimum + math.ceil((v - minimum) / V.Size) * V.Size
	end
	local lo = Vector3.new(
		math.max(-half.X, snapLow(hitLocal.X - radius, -half.X)),
		math.max(-half.Y, snapLow(hitLocal.Y - radius, -half.Y)),
		math.max(-half.Z, snapLow(hitLocal.Z - radius, -half.Z))
	)
	local hi = Vector3.new(
		math.min(half.X, snapHigh(hitLocal.X + radius, -half.X)),
		math.min(half.Y, snapHigh(hitLocal.Y + radius, -half.Y)),
		math.min(half.Z, snapHigh(hitLocal.Z + radius, -half.Z))
	)
	if hi.X - lo.X < 0.05 or hi.Y - lo.Y < 0.05 or hi.Z - lo.Z < 0.05 then
		return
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
		local x2 = math.min(x + V.Size, hi.X)
		local y = lo.Y
		while y < hi.Y - 0.01 do
			local y2 = math.min(y + V.Size, hi.Y)
			local z = lo.Z
			while z < hi.Z - 0.01 do
				local z2 = math.min(z + V.Size, hi.Z)
				local cLo, cHi = Vector3.new(x, y, z), Vector3.new(x2, y2, z2)
				local center = (cLo + cHi) / 2
				local reach = radius * (0.55 + math.random() * 0.5)
				-- How far into the wall this cube sits, measured from the hit surface.
				local depth = -(center - hitLocal):Dot(normalLocal)
				if (center - hitLocal).Magnitude > reach or depth > maxDepth then
					slab(source, frame, cLo, cHi, rec)
				elseif flung < V.MaxDebris then
					flung += 1
					local chunk = source:Clone()
					chunk:ClearAllChildren()
					chunk.Size = cHi - cLo
					chunk.CFrame = frame * CFrame.new(center)
					chunk.Anchored = false
					chunk.CanCollide = true
					chunk.CollisionGroup = Ragdoll.DEBRIS_GROUP
					chunk.Parent = workspace
					chunk:SetNetworkOwner(nil)
					chunk.AssemblyLinearVelocity = normal * (8 + math.random() * 22 * (0.5 + strength))
						+ Vector3.new(math.random() - 0.5, math.random() * 0.6, math.random() - 0.5) * 18
					chunk.AssemblyAngularVelocity = Vector3.new(
						math.random() - 0.5,
						math.random() - 0.5,
						math.random() - 0.5
					) * 20
					Debris:AddItem(chunk, 5 + math.random() * 3)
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
end

return VoxelBreak
