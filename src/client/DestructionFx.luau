-- Extra destruction effects, layered on top of GoreFx's shockwave/dust/rubble. Driven by the server's
-- "Break" event (Fx remote): character, at, material kind, strength 0-1, through?, normal, velocity,
-- wall colour. Per material:
--   * a dust cloud that drifts out of the hole and hangs in the air for a few seconds
--   * grit and dust trickling down from the top edge of the hole after the hit (stone, wood)
--   * sparks off stone, glints off glass, leaves fluttering down from hedges, sawdust off wood
--   * a short light flash that lights up the wall
--   * dust streaming off the body for a moment after it bursts through
-- All particles, textures built into Roblox; everything cleans itself up.
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local DestructionFx = {}

local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local SQUARE = "rbxasset://textures/particles/SquareParticle.png"
local SPARK = "rbxasset://textures/particles/fire_sparks_main.dds"
local GLINT = "rbxasset://textures/particles/sparkles_main.dds"
local LEAF = Color3.fromRGB(70, 120, 50)
local SAWDUST = Color3.fromRGB(196, 160, 112)
local REACH = 250 -- studs from the camera; further away than this, skip the extras

local function seq(a: number, b: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(1, b) })
end

-- An attachment at `at` whose up axis is `up` (emitters spray along up), removed after `life`.
local function spot(at: Vector3, up: Vector3, life: number): Attachment
	local u = if up.Magnitude > 0.01 then up.Unit else Vector3.yAxis
	local side = if math.abs(u.Y) < 0.95 then u:Cross(Vector3.yAxis).Unit else Vector3.xAxis
	local a = Instance.new("Attachment")
	a.WorldCFrame = CFrame.fromMatrix(at, side, u)
	a.Parent = workspace.Terrain
	Debris:AddItem(a, life)
	return a
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

-- Runs an emitter at `rate` for `seconds`, tapering off, then stops it (particles finish on their own).
local function stream(e: ParticleEmitter, rate: number, seconds: number)
	e.Rate = rate
	local steps = 5
	for i = 1, steps do
		task.delay(seconds * i / steps, function()
			if e.Parent then
				e.Rate = if i == steps then 0 else rate * (1 - i / steps)
			end
		end)
	end
end

-- Thick soft dust that drifts out of the hole and hangs there.
local function dustCloud(at: Vector3, normal: Vector3, color: Color3, size: number, through: boolean)
	local dust = color:Lerp(Color3.new(1, 1, 1), 0.35)
	local function cloud(side: Vector3)
		local e = emitter(spot(at + side * 1.2, side, 7), {
			Texture = SMOKE,
			Color = ColorSequence.new(dust, dust:Lerp(Color3.new(0.8, 0.8, 0.8), 0.4)),
			Size = seq(size, size * 2.6),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.12, 0.45),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Lifetime = NumberRange.new(2.2, 3.6),
			Speed = NumberRange.new(2, 7),
			Drag = 1.2,
			Acceleration = Vector3.new(0, 1.2, 0), -- drifts up a little and spreads
			SpreadAngle = Vector2.new(55, 55),
			Rotation = NumberRange.new(0, 360),
			RotSpeed = NumberRange.new(-25, 25),
		})
		e:Emit(6)
		stream(e, 10, 1.2)
	end
	cloud(normal)
	if through then
		cloud(-normal) -- dust rolls out into the room on the far side too
	end
end

-- Grit and fine dust trickling from the top edge of the hole for a few seconds.
local function crumble(at: Vector3, normal: Vector3, color: Color3, radius: number)
	local lip = at + Vector3.yAxis * radius * 0.85 + normal * 0.3
	local a = spot(lip, -Vector3.yAxis, 5)
	local grit = emitter(a, {
		Texture = SQUARE,
		Color = ColorSequence.new(color:Lerp(Color3.new(0, 0, 0), 0.15)),
		Size = NumberSequence.new(0.18),
		Lifetime = NumberRange.new(0.8, 1.3),
		Speed = NumberRange.new(0, 1.5),
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.5, 0),
		SpreadAngle = Vector2.new(25, 25),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-200, 200),
	})
	local fine = emitter(a, {
		Texture = SMOKE,
		Color = ColorSequence.new(color:Lerp(Color3.new(1, 1, 1), 0.4)),
		Size = seq(0.4, 1.4),
		Transparency = seq(0.6, 1),
		Lifetime = NumberRange.new(0.9, 1.4),
		Speed = NumberRange.new(0.5, 2),
		Acceleration = Vector3.new(0, -4, 0),
		SpreadAngle = Vector2.new(20, 20),
	})
	stream(grit, 22, 2.8)
	stream(fine, 8, 2.8)
end

-- One-shot spray along `dir`.
local function spray(at: Vector3, dir: Vector3, life: number, count: number, props: { [string]: any })
	local e = emitter(spot(at, dir, life), props)
	e:Emit(count)
end

local function sparks(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 1.5, math.floor(14 + 18 * k), {
		Texture = SPARK,
		LightEmission = 1,
		Color = ColorSequence.new(Color3.fromRGB(255, 236, 190), Color3.fromRGB(255, 140, 60)),
		Size = seq(0.35, 0),
		Lifetime = NumberRange.new(0.15, 0.4),
		Speed = NumberRange.new(25, 55),
		Drag = 3,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.4, 0),
		SpreadAngle = Vector2.new(60, 60),
	})
end

local function glints(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 2, math.floor(20 + 20 * k), {
		Texture = GLINT,
		LightEmission = 1,
		Color = ColorSequence.new(Color3.fromRGB(220, 240, 255)),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.5),
			NumberSequenceKeypoint.new(0.5, 0.25),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Lifetime = NumberRange.new(0.5, 1.1),
		Speed = NumberRange.new(10, 28),
		Drag = 2,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.25, 0),
		SpreadAngle = Vector2.new(75, 75),
		RotSpeed = NumberRange.new(-180, 180),
	})
end

local function leaves(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 4, math.floor(25 + 25 * k), {
		Texture = SQUARE,
		Color = ColorSequence.new(LEAF, LEAF:Lerp(Color3.fromRGB(150, 160, 60), 0.5)),
		Size = NumberSequence.new(0.3),
		Lifetime = NumberRange.new(1.6, 2.8),
		Speed = NumberRange.new(6, 16),
		Drag = 2.5, -- light: they flutter down slowly
		Acceleration = Vector3.new(0, -5, 0),
		SpreadAngle = Vector2.new(80, 80),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-260, 260),
	})
end

local function sawdust(at: Vector3, dir: Vector3, k: number)
	spray(at, dir, 2.5, math.floor(18 + 18 * k), {
		Texture = SQUARE,
		Color = ColorSequence.new(SAWDUST),
		Size = seq(0.22, 0.1),
		Lifetime = NumberRange.new(0.7, 1.4),
		Speed = NumberRange.new(10, 24),
		Drag = 2,
		Acceleration = Vector3.new(0, -workspace.Gravity * 0.35, 0),
		SpreadAngle = Vector2.new(65, 65),
		RotSpeed = NumberRange.new(-300, 300),
	})
end

-- A quick light that lights up the wall and fades.
local function flash(at: Vector3, normal: Vector3, color: Color3, k: number)
	local a = spot(at + normal * 2, normal, 0.5)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 14 + 8 * k
	light.Brightness = 4 + 3 * k
	light.Shadows = false
	light.Parent = a
	TweenService:Create(light, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
	}):Play()
end

-- Dust streaming off the body for a moment after it bursts out of the wall.
local function bodyTrail(character: Model, color: Color3)
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	if not torso or not torso:IsA("BasePart") then
		return
	end
	local a = Instance.new("Attachment")
	a.Parent = torso
	Debris:AddItem(a, 2.5)
	local dust = color:Lerp(Color3.new(1, 1, 1), 0.4)
	local e = emitter(a, {
		Texture = SMOKE,
		Color = ColorSequence.new(dust),
		Size = seq(1, 3.2),
		Transparency = seq(0.45, 1),
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(0, 1),
		Drag = 2,
		SpreadAngle = Vector2.new(180, 180),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-40, 40),
	})
	stream(e, 45, 0.8)
end

-- One set of extras per spot: a punch-through breaks several blocks, and its approach and slam can
-- both report the same wall.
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

local DEFAULT_COLOR = {
	Stone = Color3.fromRGB(175, 168, 158),
	Wood = Color3.fromRGB(150, 112, 78),
	Glass = Color3.fromRGB(200, 225, 235),
	Foliage = LEAF,
	Chair = Color3.fromRGB(150, 112, 78),
	Default = Color3.fromRGB(190, 182, 170),
}

local function play(
	character: Model?,
	at: Vector3,
	kind: string,
	k: number,
	through: boolean,
	normal: Vector3,
	velocity: Vector3,
	color: Color3
)
	local V = Config.Voxel
	-- Bits fly out of the wall face, biased the way the body was going on a smash-through.
	local dir = if through and velocity.Magnitude > 1 then velocity.Unit else normal
	local radius = if through then V.PunchRadius + V.PunchGrow * k else V.MinRadius + (V.MaxRadius - V.MinRadius) * k
	if kind == "Glass" then
		glints(at, dir, k)
		if through then
			glints(at, normal, k * 0.5)
		end
		flash(at, normal, Color3.fromRGB(210, 235, 255), k)
	elseif kind == "Foliage" then
		leaves(at, normal, k)
		if through then
			leaves(at, dir, k)
		end
	elseif kind == "Wood" or kind == "Chair" then
		sawdust(at, dir, k)
		dustCloud(at, normal, SAWDUST, 1.6 + k, through)
		if kind == "Wood" and (through or k > 0.4) then
			crumble(at, normal, color, radius)
		end
		if through then
			flash(at, normal, Color3.fromRGB(255, 225, 180), k)
		end
	else -- Stone, Default
		dustCloud(at, normal, color, 2 + 1.5 * k, through)
		if through or k > 0.4 then
			crumble(at, normal, color, radius)
		end
		if through then
			sparks(at, dir, k)
			sparks(at, normal, k * 0.5)
			flash(at, normal, Color3.fromRGB(255, 225, 180), k)
		end
	end
	if through and character and kind ~= "Glass" and kind ~= "Foliage" then
		bodyTrail(character, color)
	end
end

function DestructionFx.start()
	Fx.OnClientEvent:Connect(function(kind: string, character, at, material, strength, through, normal, velocity, color)
		if kind ~= "Break" or typeof(at) ~= "Vector3" or type(material) ~= "string" then
			return
		end
		if (workspace.CurrentCamera.CFrame.Position - at).Magnitude > REACH or not fresh(at) then
			return
		end
		play(
			if typeof(character) == "Instance" and character:IsA("Model") then character else nil,
			at,
			material,
			if type(strength) == "number" then math.clamp(strength, 0, 1) else 0.5,
			through == true,
			if typeof(normal) == "Vector3" then normal else Vector3.yAxis,
			if typeof(velocity) == "Vector3" then velocity else Vector3.zero,
			if typeof(color) == "Color3" then color else DEFAULT_COLOR[material] or DEFAULT_COLOR.Default
		)
	end)
end

return DestructionFx
