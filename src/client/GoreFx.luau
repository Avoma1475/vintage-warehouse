-- Blood and ground damage from ragdoll slams, built on each client (purely cosmetic):
--   * blood droplets fly as real projectiles and splat wherever they land: grass, walls, hedges,
--     tables. Splats on walls grow drips that run down the surface.
--   * a slam into a wall throws a dust cloud (the server knocks voxels out of the wall itself)
--   * a hard slam into the ground digs a crater with a torn-up rim and throws turf and dirt chunks
--   * after the hardest landings, a body still skidding fast carves a short trench
-- Every part is budgeted (Config.Gore.MaxParts, oldest removed first) and fades out on its own.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local GoreFx = {}

local GORE = Config.Gore
local BLOOD = { Color3.fromRGB(156, 10, 16), Color3.fromRGB(122, 4, 10), Color3.fromRGB(92, 0, 6) }
local DIRT = Color3.fromRGB(92, 64, 42)
local MUD = Color3.fromRGB(64, 44, 30)
local GRASS = Color3.fromRGB(96, 145, 58)
local CHUNK_GROUP = "ChairDebris" -- registered by the server: doesn't hit ragdolls or each other

local folder = Instance.new("Folder")
folder.Name = "GoreFx"
folder.Parent = workspace

------------------------------------------------------------------------------------------------
-- Parts and budget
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

local function fadeAway(part: BasePart, after: number)
	task.delay(after, function()
		if not part.Parent then
			return
		end
		local tween = TweenService:Create(part, TweenInfo.new(1.5), { Transparency = 1 })
		tween.Completed:Connect(function()
			part:Destroy()
		end)
		tween:Play()
	end)
end

local function make(props: { [string]: any }, lifetime: number): BasePart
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
	part.Parent = folder
	table.insert(budget, part)
	while #budget > GORE.MaxParts do
		local oldest = table.remove(budget, 1)
		if oldest then
			oldest:Destroy()
		end
	end
	fadeAway(part, lifetime)
	return part
end

-- Frames on a surface. `flat` has X = the surface normal (for discs: Roblox cylinders run along X).
-- `onSurface` has Y = the normal and Z running along `along` (for strips and drips).
local function tangent(normal: Vector3): Vector3
	local helper = if math.abs(normal.Y) > 0.9 then Vector3.zAxis else Vector3.yAxis
	return helper:Cross(normal).Unit
end

local function flat(at: Vector3, normal: Vector3, spin: number): CFrame
	return CFrame.fromMatrix(at, normal, tangent(normal)) * CFrame.Angles(spin, 0, 0)
end

local function onSurface(at: Vector3, normal: Vector3, along: Vector3): CFrame
	local inPlane = along - normal * along:Dot(normal)
	inPlane = if inPlane.Magnitude > 0.01 then inPlane.Unit else tangent(normal)
	return CFrame.fromMatrix(at, inPlane:Cross(normal), normal)
end

local function isWall(normal: Vector3): boolean
	return math.abs(normal.Y) < 0.6
end

local function burst(at: Vector3, color: Color3, count: number, speed: number, size: number)
	local holder = make({ Transparency = 1, Size = Vector3.one, Position = at }, 2)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/smoke_main.dds"
	emitter.Color = ColorSequence.new(color)
	emitter.Size =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, size * 2.4) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.5, 1.1)
	emitter.Speed = NumberRange.new(speed * 0.4, speed)
	emitter.Drag = 3
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = holder
	emitter:Emit(count)
end

------------------------------------------------------------------------------------------------
-- Blood
------------------------------------------------------------------------------------------------
local function disc(at: Vector3, normal: Vector3, diameter: number, color: Color3, lift: number)
	return make({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.08,
		Color = color,
		Size = Vector3.new(0.03, diameter, diameter),
		CFrame = flat(at + normal * lift, normal, math.random() * math.pi * 2),
	}, GORE.SplatSeconds + math.random() * 4)
end

-- A drip that runs down a wall from a splat, growing over a second or two.
local function drip(at: Vector3, normal: Vector3, width: number)
	local down = -Vector3.yAxis
	down = (down - normal * down:Dot(normal))
	if down.Magnitude < 0.1 then
		return
	end
	down = down.Unit
	local length = 0.6 + math.random() * 2.2
	local streak = make({
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.08,
		Color = BLOOD[2],
		Size = Vector3.new(width, 0.03, 0.05),
		CFrame = onSurface(at + normal * 0.035, normal, down),
	}, GORE.SplatSeconds + 3)
	local seconds = 0.8 + math.random() * 1.6
	local t0 = os.clock()
	local conn
	conn = RunService.Heartbeat:Connect(function()
		local alpha = math.clamp((os.clock() - t0) / seconds, 0, 1)
		if not streak.Parent or alpha >= 1 then
			conn:Disconnect()
		end
		if streak.Parent then
			local eased = 1 - (1 - alpha) ^ 2
			local l = 0.05 + length * eased
			streak.Size = Vector3.new(width * (1 - 0.4 * eased), 0.03, l)
			streak.CFrame = onSurface(at + normal * 0.035 + down * (l / 2), normal, down)
		end
	end)
end

local function splat(at: Vector3, normal: Vector3, size: number)
	if nearFurniture(at, size * 0.7) then
		return
	end
	local plane1 = tangent(normal)
	local plane2 = normal:Cross(plane1)
	disc(at, normal, size, BLOOD[1], 0.02)
	-- A few overlapping blobs so the shape is irregular, not a perfect circle.
	for i = 1, if size > 1 then 3 else 1 do
		local offset = (plane1 * (math.random() - 0.5) + plane2 * (math.random() - 0.5)) * size * 0.6
		disc(at + offset, normal, size * (0.4 + math.random() * 0.4), BLOOD[math.random(1, 3)], 0.022 + i * 0.002)
	end
	if isWall(normal) and math.random() < 0.85 then
		for _ = 1, if size > 1.2 then math.random(2, 4) else 1 do
			local offset = plane1 * (math.random() - 0.5) * size * 0.7
			drip(at + offset, normal, math.clamp(size * 0.18, 0.08, 0.3))
		end
	end
end

-- Spatter streaks radiating out from an impact on a wall: thin, tapering lines with a drop at the tip.
local function spatter(at: Vector3, normal: Vector3, k: number)
	if nearFurniture(at, 1.5 + 2 * k) then
		return
	end
	local plane1 = tangent(normal)
	local plane2 = normal:Cross(plane1)
	local count = math.floor(7 + 7 * k)
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + (math.random() - 0.5) * 0.6
		local dir = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local from = 0.25 + math.random() * 0.35
		local length = 0.5 + math.random() * (1.2 + 1.8 * k)
		local width = 0.06 + math.random() * 0.1
		for j, part in { { 0, 1 }, { 0.5, 0.55 } } do
			-- Two overlapping slivers, the outer one thinner, so the streak tapers.
			local startAt = from + length * part[1]
			local len = length * (1 - part[1])
			make({
				Material = Enum.Material.SmoothPlastic,
				Reflectance = 0.08,
				Color = BLOOD[1],
				Size = Vector3.new(width * part[2], 0.03, len),
				CFrame = onSurface(at + dir * (startAt + len / 2) + normal * (0.03 + j * 0.002), normal, dir),
			}, GORE.SplatSeconds)
		end
		disc(at + dir * (from + length), normal, width * 2.2, BLOOD[2], 0.034)
	end
end

-- Flying droplets, simulated by raycast so each one splats exactly where it lands.
type Drop = { Part: BasePart, Pos: Vector3, Vel: Vector3, Size: number, Life: number }
local drops: { Drop } = {}
local dropParams = RaycastParams.new()
dropParams.FilterType = Enum.RaycastFilterType.Exclude
dropParams.CollisionGroup = "Ragdolled" -- passes through chair pieces and turf chunks

local function refreshDropFilter()
	local ignore: { Instance } = { folder }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	local npcs = workspace:FindFirstChild("NPCs")
	if npcs then
		table.insert(ignore, npcs)
	end
	local arc = workspace:FindFirstChild("AimArc")
	if arc then
		table.insert(ignore, arc)
	end
	dropParams.FilterDescendantsInstances = ignore
end

local function spray(at: Vector3, normal: Vector3, incoming: Vector3, count: number, k: number)
	refreshDropFilter()
	local plane1 = tangent(normal)
	local plane2 = normal:Cross(plane1)
	-- Some of the body's slide carries into the spray.
	local carry = (incoming - normal * incoming:Dot(normal)) * 0.25
	for _ = 1, count do
		local angle = math.random() * math.pi * 2
		local radial = plane1 * math.cos(angle) + plane2 * math.sin(angle)
		local dir, speed, start
		if isWall(normal) then
			-- Against a wall: drops skim out across the surface and land in a ring around the impact.
			dir = (radial - normal * (0.03 + math.random() * 0.22)).Unit
			speed = (7 + math.random() * 12) * (0.7 + k * 0.6)
			start = at + normal * 0.15
		else
			dir = (normal * (0.35 + math.random() * 0.8) + radial * (0.3 + math.random() * 0.9)).Unit
			speed = (10 + math.random() * 26) * (0.6 + k)
			start = at + normal * 0.5
		end
		local size = 0.12 + math.random() * 0.2
		table.insert(drops, {
			Part = make({
				Material = Enum.Material.SmoothPlastic,
				Color = BLOOD[math.random(1, 2)],
				Size = Vector3.new(size, size, size),
				Position = start,
			}, 3),
			Pos = start,
			Vel = dir * speed + carry,
			Size = size,
			Life = 2.5,
		})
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
		local hit = workspace:Raycast(d.Pos, step, dropParams)
		if hit or d.Life <= 0 or not d.Part.Parent then
			if hit and not isFurniture(hit.Instance) then
				local scale = if isWall(hit.Normal) then 1.3 + math.random() * 1.4 else 2.5 + math.random() * 3
				splat(hit.Position, hit.Normal, d.Size * scale)
			end
			d.Part:Destroy()
			table.remove(drops, i)
		else
			d.Pos += step
			d.Vel = vel
			-- Stretch along the flight so fast drops read as streaks.
			local stretch = math.clamp(vel.Magnitude * 0.012, 1, 3)
			d.Part.Size = Vector3.new(d.Size, d.Size, d.Size * stretch)
			d.Part.CFrame = CFrame.lookAt(d.Pos, d.Pos + vel)
		end
	end
end)

------------------------------------------------------------------------------------------------
-- Ground damage
------------------------------------------------------------------------------------------------
local function chunks(at: Vector3, normal: Vector3, along: Vector3, count: number, k: number)
	for _ = 1, count do
		local size = 0.4 + math.random() * (0.7 + k * 1.2)
		local grassy = math.random() < 0.55
		local chunk = make({
			Anchored = false,
			CanCollide = true,
			CollisionGroup = CHUNK_GROUP,
			Material = if grassy then Enum.Material.Grass else Enum.Material.Ground,
			Color = if grassy then GRASS else DIRT,
			Size = Vector3.new(size, size * (0.4 + math.random() * 0.4), size * (0.7 + math.random() * 0.6)),
			CFrame = CFrame.new(at + normal * 0.6 + Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 2)
				* CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6),
		}, 7 + math.random() * 4)
		chunk.AssemblyLinearVelocity = along * (6 + math.random() * 16 * (1 + k))
			+ Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 26
			+ normal * (16 + math.random() * 26 * (1 + k))
		chunk.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 30
	end
end

-- Dug ground the trench and craters know about, so new damage cuts through old damage instead of
-- overlapping it: craters (circles) and trench strips (segments), plus the raised grass pieces
-- (crater rim flaps, trench edges) that a new trench or crater ploughs away.
type Circle = { Center: Vector3, Radius: number, Expires: number }
type Strip = { A: Vector3, B: Vector3, Half: number, Expires: number }
local circles: { Circle } = {}
local strips: { Strip } = {}
local flapParts: { BasePart } = {} -- crater rim flaps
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

-- Removes raised grass pieces whose centre is within `reach` of p (they've been dug out).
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

-- Crater: dark mud centre on a dirt ring, with torn turf flaps tilted out around the rim.
local function crater(at: Vector3, normal: Vector3, along: Vector3, k: number)
	prune()
	local radius = 1.4 + 2.6 * k
	if nearFurniture(at, radius * 1.4) then
		-- Landed by a table or chair: the dirt still flies, but no hole is dug under the furniture.
		chunks(at, normal, along, math.floor(6 + 10 * k), k)
		burst(at + normal * 0.6, DIRT, math.floor(24 + 30 * k), 14 + 18 * k, 1.2 + k)
		return
	end
	local life = GORE.GougeSeconds + math.random() * 3
	-- The blast clears any trench edges and older rim flaps inside it.
	plough(edgeParts, at, radius * 1.3)
	plough(flapParts, at, radius * 1.2)
	table.insert(circles, { Center = at, Radius = radius * 1.3, Expires = os.clock() + life })
	make({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Ground,
		Color = DIRT,
		Size = Vector3.new(0.06, radius * 2.6, radius * 2.6),
		CFrame = flat(at + normal * 0.03, normal, 0),
	}, life)
	make({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Mud,
		Color = MUD,
		Size = Vector3.new(0.07, radius * 1.5, radius * 1.5),
		CFrame = flat(at + normal * 0.05, normal, 0),
	}, life)
	local flaps = math.floor(8 + 6 * k)
	for i = 1, flaps do
		local angle = (i / flaps) * math.pi * 2 + math.random() * 0.4
		local outward = (tangent(normal) * math.cos(angle) + normal:Cross(tangent(normal)) * math.sin(angle)).Unit
		local spot = at + outward * radius * (1.05 + math.random() * 0.2)
		if inTrench(spot) then
			continue -- don't fold turf back over an existing trench
		end
		local width = 0.8 + math.random() * (0.8 + k)
		local tilt = math.rad(25 + math.random() * 35)
		local base = onSurface(spot + normal * 0.2, normal, outward)
		local flap = make({
			Material = if math.random() < 0.6 then Enum.Material.Grass else Enum.Material.Ground,
			Color = if math.random() < 0.6 then GRASS else DIRT:Lerp(GRASS, 0.3),
			Size = Vector3.new(width, 0.35 + math.random() * 0.3, 0.7 + math.random() * 0.8),
			CFrame = base * CFrame.Angles(tilt, 0, 0),
		}, life)
		table.insert(flapParts, flap)
	end
	chunks(at, normal, along, math.floor(8 + 14 * k), k)
	burst(at + normal * 0.6, DIRT, math.floor(24 + 30 * k), 14 + 18 * k, 1.2 + k)
end

-- One stretch of trench between two ground points, built in short pieces so it can stop at crater
-- edges: no dirt drawn inside a crater (the crater is already dug), no grass edges inside a crater
-- or an older trench, and rim flaps / old edges in its path are ploughed away.
local function trenchSegment(a: Vector3, b: Vector3, normal: Vector3, width: number)
	local along = b - a
	local length = along.Magnitude
	if length < 0.05 then
		return
	end
	prune()
	local dir = along.Unit
	local frame0 = onSurface(a, normal, along)
	local right = frame0.RightVector
	local life = GORE.GougeSeconds + math.random() * 3
	local pieces = math.max(1, math.ceil(length / 0.9))
	local step = length / pieces
	for i = 1, pieces do
		local center = a + dir * (step * (i - 0.5))
		if nearFurniture(center, width / 2 + 0.5) then
			continue -- the trench stops short of tables and chairs
		end
		plough(flapParts, center, width / 2 + 0.4)
		plough(edgeParts, center, width / 2 - 0.1)
		local frame = onSurface(center + normal * 0.04, normal, along)
		if not inCrater(center) then
			make({
				Material = Enum.Material.Ground,
				Color = DIRT,
				Size = Vector3.new(width, 0.12, step + 0.12),
				CFrame = frame,
			}, life)
			make({
				Material = Enum.Material.Mud,
				Color = MUD,
				Size = Vector3.new(width * 0.5, 0.13, step + 0.12),
				CFrame = frame,
			}, life)
		end
		for _, side in { -1, 1 } do
			local edgeSpot = center + right * side * (width / 2 + 0.15)
			if not inCrater(edgeSpot) and not inTrench(edgeSpot) then
				local edge = make({
					Material = Enum.Material.Grass,
					Color = GRASS,
					Size = Vector3.new(0.45, 0.3 + math.random() * 0.25, step + 0.08),
					CFrame = frame
						* CFrame.new(side * (width / 2 + 0.15), 0.08, 0)
						* CFrame.Angles(0, 0, math.rad(side * (15 + math.random() * 25))),
				}, life)
				table.insert(edgeParts, edge)
			end
		end
	end
	table.insert(strips, { A = a, B = b, Half = width / 2 + 0.05, Expires = os.clock() + life })
end

-- Follow a body that's still sliding fast after a slam and carve the trench as it goes.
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
	carving[character] = my
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, folder }
	params.CollisionGroup = "Ragdolled"
	local width = 0.9 + 0.9 * k
	task.spawn(function()
		local last: Vector3? = nil
		local t0 = os.clock()
		while carving[character] == my and torso.Parent and os.clock() - t0 < GORE.SkidMaxSeconds do
			task.wait(0.05)
			local v = torso.AssemblyLinearVelocity
			local sliding = Vector3.new(v.X, 0, v.Z).Magnitude
			local hit = workspace:Raycast(torso.Position, Vector3.new(0, -3.5, 0), params)
			if not hit or isWall(hit.Normal) then
				last = nil -- airborne (bounced): leave a gap
			elseif sliding < GORE.SkidMinSpeed then
				break
			else
				if last and (hit.Position - last).Magnitude > 0.5 then
					trenchSegment(last, hit.Position, hit.Normal, width * math.clamp(sliding / 40, 0.6, 1.2))
					if math.random() < 0.12 then
						chunks(hit.Position, hit.Normal, Vector3.new(v.X, 0, v.Z).Unit, 1, k * 0.5)
					end
					if bloody and math.random() < 0.2 then
						splat(
							hit.Position + Vector3.new(math.random() - 0.5, 0, math.random() - 0.5),
							hit.Normal,
							0.6 + math.random() * 0.9
						)
					end
				end
				last = hit.Position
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
local function onSlam(character: Model, at: Vector3, normal: Vector3, speed: number, velocity: Vector3)
	local k = math.clamp((speed - GORE.BloodMinSpeed) / 130, 0, 1) -- 0 = light, 1 = MAX slam
	local wall = isWall(normal)
	local slide = Vector3.new(velocity.X, 0, velocity.Z)
	local along = if slide.Magnitude > 1 then slide.Unit else tangent(normal)

	-- Blood: a splat where the body hit, then a spray of droplets that land wherever they land.
	if wall then
		-- A compact splat where the body hit, with spatter radiating out across the wall.
		splat(at, normal, 0.7 + 1.1 * k)
		spatter(at, normal, k)
	else
		splat(at, normal, 1.4 + 3.2 * k)
	end
	local d = GORE.Droplets
	spray(at, normal, velocity, math.floor(d.Min + (d.Max - d.Min) * k), k)

	if wall then
		-- The server knocks voxels out of the wall; add the dust cloud here.
		burst(at + normal * 0.5, Color3.fromRGB(200, 196, 186), math.floor(16 + 20 * k), 10 + 10 * k, 0.9)
	elseif speed >= GORE.TearMinSpeed then
		crater(at, normal, along, k)
		-- Only the hardest landings keep carving a (short) trench as they skid.
		if slide.Magnitude > GORE.SkidMinSpeed then
			carve(character, k, true)
		end
	end
end

function GoreFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, character, at, normal, speed, velocity)
		if kind == "Slam" and typeof(at) == "Vector3" and typeof(normal) == "Vector3" then
			onSlam(character, at, normal, speed, velocity)
		end
	end)
end

return GoreFx
