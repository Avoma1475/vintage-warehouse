-- Cinematic camera for the pan-hit moment (only on the two contestants' screens).
-- Ideas from the vault "Cinematics & Cutscenes" research:
--   * start from wherever the player's camera already is (no jump cut), glide between shots
--   * letterbox bars while the camera is scripted
--   * a "broadcast" tracking shot that stays put and swings + zooms to follow a launched body
--   * blend back to the saved gameplay camera, then hand control back, restoring what we changed
--   * "breach cam": the tracking shot records the body's flight path. When the body smashes through
--     a wall (or a building hides it for a moment) the camera cuts in behind it and rides that path,
--     so it goes through the same hole the body made, never through solid wall. Anything still
--     between the lens and the body is faded out on this screen only.
-- Shake still comes from CameraShake (it runs right after this at Camera+1).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)

local CineCam = {}

local localPlayer = Players.LocalPlayer

type Mode = "Shot" | "Track" | "Return"
local active = false
local mode: Mode = "Shot"
local targetCF = CFrame.identity
local targetFov = 70
local speed = 6
local trackPart: BasePart? = nil
local trackFrom = Vector3.zero
local savedCF = CFrame.identity
local savedFov = 70
local savedType = Enum.CameraType.Custom
local fovKick = 0
local session = 0

-- Follow camera tuning.
local TRACK_FRAME = 14 -- half the visible height (studs) at the body; bigger = wider shot
local TRACK_MAX_DISTANCE = 50 -- dolly after the body past this distance
local TRACK_MIN_HEIGHT = 8 -- stay at least this far above the body
local TRACK_MIN_DISTANCE = 22 -- never closer than this, so the destruction around the body stays in shot

-- Breach cam tuning.
local CHASE_BACK = 24 -- studs of flight path the camera rides behind the body
local CHASE_LIFT = 5 -- raised a little above the path (pulled down if a ceiling is in the way)
local CHASE_STIFF = 6 -- how tightly the camera holds its spot on the path
local CHASE_AFTER = 0.9 -- seconds the body must stay hidden (walls already faded) before the camera goes in
local WITNESS_SECONDS = 0.6 -- after a smash-through, hold outside framing the hole and the body this long
local TRAIL_STEP = 0.5 -- record a path point every this many studs
local TRAIL_MAX = 240
local FADE_TO = 0.75 -- see-through amount for parts in the way

local trail: { Vector3 } = {}
local chasing = false
local hiddenFor = 0
local witnessAt: Vector3? = nil -- the hole just smashed, kept in frame while witnessing
local witnessUntil = 0
local faded: { [BasePart]: number } = {} -- part -> its LocalTransparencyModifier before we faded it

-- Raycasts only against the map (walls, hedges, the house), never bodies, rubble or chair pieces.
local mapParams = RaycastParams.new()
mapParams.FilterType = Enum.RaycastFilterType.Include
local function refreshMapParams(): boolean
	local map = workspace:FindFirstChild("Map")
	if not map then
		return false
	end
	mapParams.FilterDescendantsInstances = { map }
	return true
end

-- Solid enough to hide a body (glass and see-through parts don't count).
local function opaque(part: BasePart): boolean
	return part.Transparency < 0.4 and part.Material ~= Enum.Material.Glass
end

-- Whether the map hides `to` from `from`.
local function hidden(from: Vector3, to: Vector3): boolean
	local dir = to - from
	if dir.Magnitude < 1 or not refreshMapParams() then
		return false
	end
	local hit = workspace:Raycast(from, dir.Unit * (dir.Magnitude - 1), mapParams)
	return hit ~= nil and hit.Instance:IsA("BasePart") and opaque(hit.Instance)
end

-- Pulls `spot` in toward `at` if the map is in the way, so the lens never ends up inside a wall.
local function clearOf(at: Vector3, spot: Vector3): Vector3
	local dir = spot - at
	if dir.Magnitude < 0.5 or not refreshMapParams() then
		return spot
	end
	local hit = workspace:Raycast(at, dir, mapParams)
	if hit then
		return at + dir.Unit * math.max(hit.Distance - 0.8, 0.5)
	end
	return spot
end

local function record(at: Vector3)
	local last = trail[#trail]
	if not last or (at - last).Magnitude >= TRAIL_STEP then
		table.insert(trail, at)
		if #trail > TRAIL_MAX then
			table.remove(trail, 1)
		end
	end
end

-- The point CHASE_BACK studs back along the recorded path from the body.
local function pathBehind(at: Vector3): Vector3
	local remaining = CHASE_BACK
	local ahead = at
	for i = #trail, 1, -1 do
		local p = trail[i]
		local step = (ahead - p).Magnitude
		if step >= remaining then
			return ahead + (p - ahead).Unit * remaining
		end
		remaining -= step
		ahead = p
	end
	return ahead -- the path is shorter than that: start of the flight
end

local function chaseSpot(at: Vector3): Vector3
	local back = pathBehind(at)
	-- Lift above the path, but not into a ceiling or the top of the hole.
	local lifted = clearOf(back, back + Vector3.yAxis * CHASE_LIFT)
	return clearOf(at, lifted)
end

local function startChase()
	if chasing or not trackPart then
		return
	end
	chasing = true
	local at = trackPart.Position
	trackFrom = chaseSpot(at)
	-- Hard cut to right behind the body, like an edit in an action scene. (Gliding there instead would
	-- drag the lens through the very walls we're trying to get past.)
	local camera = workspace.CurrentCamera
	camera.CFrame = CFrame.lookAt(trackFrom, at)
	fovKick += 10
end

-- Fades whatever map parts stand between the lens and the body; restores the rest.
local function fadeBetween(from: Vector3, to: Vector3)
	local now: { [BasePart]: boolean } = {}
	if refreshMapParams() then
		local start = from
		for _ = 1, 4 do
			local dir = to - start
			if dir.Magnitude < 1 then
				break
			end
			local hit = workspace:Raycast(start, dir.Unit * (dir.Magnitude - 1), mapParams)
			if not hit then
				break
			end
			local part = hit.Instance
			if part:IsA("BasePart") and opaque(part) then
				now[part] = true
				if faded[part] == nil then
					faded[part] = part.LocalTransparencyModifier
				end
				part.LocalTransparencyModifier = FADE_TO
			end
			start = hit.Position + dir.Unit * 0.05
		end
	end
	for part, original in faded do
		if not now[part] then
			part.LocalTransparencyModifier = original
			faded[part] = nil
		end
	end
end

local function unfadeAll()
	for part, original in faded do
		part.LocalTransparencyModifier = original
	end
	table.clear(faded)
end

local function resetTrack()
	table.clear(trail)
	chasing = false
	hiddenFor = 0
	witnessAt = nil
	unfadeAll()
end

-- Letterbox ------------------------------------------------------------------------------------
local bars: { Frame } = {}
local barGui: ScreenGui? = nil

local function letterbox(on: boolean)
	if not barGui then
		barGui = Style.new("ScreenGui", {
			Name = "Letterbox",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = -1,
			Parent = localPlayer:WaitForChild("PlayerGui"),
		})
		for i, y in { 0, 1 } do
			bars[i] = Style.new("Frame", {
				Size = UDim2.fromScale(1, 0),
				Position = UDim2.fromScale(0, y),
				AnchorPoint = Vector2.new(0, y),
				BackgroundColor3 = Color3.fromRGB(8, 8, 14),
				BorderSizePixel = 0,
				Parent = barGui,
			})
		end
	end
	for _, bar in bars do
		Motion.target(bar, 0.9, if on then 2.6 else 3.5, { Size = UDim2.fromScale(1, if on then 0.1 else 0) })
	end
end

-- Camera loop -----------------------------------------------------------------------------------
RunService:BindToRenderStep("RPSCineCam", Enum.RenderPriority.Camera.Value, function(dt)
	if not active then
		return
	end
	local camera = workspace.CurrentCamera
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	local alpha = 1 - math.exp(-speed * dt)
	local goal = targetCF
	local fovGoal = targetFov
	if mode == "Track" and trackPart and trackPart.Parent and chasing then
		-- Breach cam: ride the flight path behind the body, looking a little ahead of where it's going.
		local at = trackPart.Position
		record(at)
		trackFrom = trackFrom:Lerp(chaseSpot(at), 1 - math.exp(-CHASE_STIFF * dt))
		trackFrom = clearOf(at, trackFrom)
		local velocity = trackPart.AssemblyLinearVelocity
		local lead = if velocity.Magnitude > 1
			then velocity.Unit * math.min(velocity.Magnitude * 0.03, 4)
			else Vector3.zero
		goal = CFrame.lookAt(trackFrom, at + lead)
		-- Wider the faster it flies, for a sense of speed.
		fovGoal = math.clamp(64 + velocity.Magnitude * 0.08, 64, 82)
		alpha = 1 - math.exp(-16 * dt)
		fadeBetween(trackFrom, at)
	elseif mode == "Track" and trackPart and trackPart.Parent then
		local at = trackPart.Position
		record(at)
		-- Dolly after the body if it gets far, and stay above it so we look down on the flight.
		local offset = trackFrom - at
		local desired = trackFrom
		-- Keep inside a distance band: far enough back to see the wall it hits, close enough to follow.
		if offset.Magnitude > TRACK_MAX_DISTANCE then
			desired = at + offset.Unit * TRACK_MAX_DISTANCE
		elseif offset.Magnitude < TRACK_MIN_DISTANCE then
			desired =
				clearOf(at, at + (if offset.Magnitude > 0.1 then offset.Unit else Vector3.yAxis) * TRACK_MIN_DISTANCE)
		end
		desired = Vector3.new(desired.X, math.max(desired.Y, at.Y + TRACK_MIN_HEIGHT), desired.Z)
		-- Catch up harder the further behind we are (a MAX launch moves ~250 studs/s).
		local behind = math.max(offset.Magnitude - TRACK_MAX_DISTANCE, 0)
		trackFrom = trackFrom:Lerp(desired, 1 - math.exp(-(2.5 + behind * 0.12) * dt))
		-- Just smashed through a wall: frame the hole and the body together for a beat, so you see the
		-- destruction instead of only the body flying away from it.
		local focus, frame = at, TRACK_FRAME
		local witnessing = witnessAt ~= nil and os.clock() < witnessUntil
		if witnessing then
			local hole = witnessAt :: Vector3
			focus = hole:Lerp(at, 0.45)
			frame = math.max(TRACK_FRAME, (at - hole).Magnitude * 0.65 + 6)
		end
		goal = CFrame.lookAt(trackFrom, focus)
		-- Zoom gently so the body stays roughly a quarter of the screen tall, never a close-up.
		local distance = (focus - trackFrom).Magnitude
		fovGoal = math.clamp(math.deg(2 * math.atan(frame / math.max(distance, 1))), 40, 75)
		-- A building between us and the body: fade it right away, and if it stays hidden, go in after it
		-- (never while still showing the hole).
		if hidden(camera.CFrame.Position, at) then
			hiddenFor += dt
			fadeBetween(camera.CFrame.Position, at)
			if hiddenFor >= CHASE_AFTER and not witnessing then
				startChase()
				goal = camera.CFrame -- hold the cut this frame; the chase takes over next frame
			end
		else
			hiddenFor = 0
			fadeBetween(camera.CFrame.Position, camera.CFrame.Position) -- nothing in the way: restore
		end
	end
	camera.CFrame = camera.CFrame:Lerp(goal, alpha)
	fovKick *= math.exp(-7 * dt)
	camera.FieldOfView = camera.FieldOfView + (fovGoal - camera.FieldOfView) * alpha + fovKick * alpha
end)

-- Public ----------------------------------------------------------------------------------------
function CineCam.isActive(): boolean
	return active
end

-- Take over the camera from where it is now.
function CineCam.begin()
	session += 1
	local camera = workspace.CurrentCamera
	if not active then
		savedCF = camera.CFrame
		savedFov = camera.FieldOfView
		savedType = camera.CameraType
		targetCF = camera.CFrame
		targetFov = camera.FieldOfView
	end
	active = true
	mode = "Shot"
	letterbox(true)
end

-- Glide to a framed shot. `rate` is how fast (per second) the camera closes the gap.
function CineCam.shot(cf: CFrame, fov: number, rate: number?)
	if not active then
		return
	end
	resetTrack()
	mode = "Shot"
	targetCF = cf
	targetFov = fov
	speed = rate or 5
end

-- Hard cut: jump straight to a shot (no glide), like an edit between two camera angles.
function CineCam.cut(cf: CFrame, fov: number)
	if not active then
		return
	end
	resetTrack()
	mode = "Shot"
	targetCF = cf
	targetFov = fov
	local camera = workspace.CurrentCamera
	camera.CFrame = cf
	camera.FieldOfView = fov
end

-- Stay at `from` and follow `part` like a sports broadcast camera.
function CineCam.track(part: BasePart, from: Vector3, rate: number?)
	if not active then
		return
	end
	resetTrack()
	mode = "Track"
	trackPart = part
	trackFrom = from
	speed = rate or 9
end

-- The body is smashing through a wall right now (at `at`): hold outside a moment framing the hole and
-- the body; the follow cam only goes in after it if it then stays hidden behind the walls.
function CineCam.breach(character: Model, at: Vector3?)
	if active and mode == "Track" and trackPart and trackPart:IsDescendantOf(character) and not chasing then
		if not at or hidden(workspace.CurrentCamera.CFrame.Position, at) then
			startChase() -- can't see the hole from here anyway: go in after it
			return
		end
		witnessAt = at
		witnessUntil = os.clock() + WITNESS_SECONDS
		hiddenFor = 0
	end
end

-- Quick FOV punch on impact (positive = widen).
function CineCam.punch(degrees: number)
	fovKick += degrees
end

-- Blend back to the gameplay camera, then give control back.
function CineCam.finish(blendSeconds: number?)
	if not active then
		return
	end
	session += 1
	local token = session
	if chasing then
		-- Inside a building: gliding home would pass through its walls, so cut straight back instead.
		workspace.CurrentCamera.CFrame = savedCF
	end
	resetTrack()
	mode = "Return"
	targetCF = savedCF
	targetFov = savedFov
	speed = 7
	letterbox(false)
	task.delay(blendSeconds or 0.55, function()
		if session ~= token then
			return
		end
		active = false
		local camera = workspace.CurrentCamera
		camera.FieldOfView = savedFov
		camera.CameraType = if savedType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else savedType
	end)
end

-- Shot helpers -----------------------------------------------------------------------------------
local function head(character: Model?): BasePart?
	return character and character:FindFirstChild("Head") :: BasePart?
end

local function flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.001 then f.Unit else Vector3.zAxis
end

-- Over the attacker's shoulder, looking at the back of the victim's head.
function CineCam.overShoulder(attacker: Model, victim: Model): (CFrame?, number)
	local a, v = head(attacker), head(victim)
	if not a or not v then
		return nil, 50
	end
	local dir = flat(v.Position - a.Position)
	local right = dir:Cross(Vector3.yAxis)
	local from = a.Position - dir * 4.6 + right * 2.6 + Vector3.yAxis * 1.6
	return CFrame.lookAt(from, v.Position + Vector3.yAxis * 0.2), 46
end

-- Over the cowering victim's shoulder, looking at the attacker raising the pan.
function CineCam.dreadShot(attacker: Model, victim: Model): (CFrame?, number)
	local a, v = head(attacker), head(victim)
	if not a or not v then
		return nil, 50
	end
	local facing = flat(a.Position - v.Position) -- the victim faces the attacker
	local right = facing:Cross(Vector3.yAxis)
	local from = v.Position - facing * 3.2 + right * 2.2 + Vector3.yAxis * 1.3
	local look = a.Position:Lerp(v.Position, 0.25) + Vector3.yAxis * 0.4
	return CFrame.lookAt(from, look), 50
end

-- Where the follow camera sits after a big hit: raised, behind the attacker's side of the table
-- and off to whichever side the camera is already on, so the body flies away from it, never at it.
function CineCam.followSpot(attacker: Model, victim: Model): Vector3?
	local a, v = head(attacker), head(victim)
	if not a or not v then
		return nil
	end
	local away = flat(v.Position - a.Position)
	local side = away:Cross(Vector3.yAxis)
	local mid = (a.Position + v.Position) / 2
	local sign = if (workspace.CurrentCamera.CFrame.Position - mid):Dot(side) < 0 then -1 else 1
	return v.Position - away * 10 + side * sign * 16 + Vector3.yAxis * 11
end

-- Go in after the body the moment the server says it smashed through a wall.
local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")
Fx.OnClientEvent:Connect(function(kind: string, character: any, ...)
	if typeof(character) ~= "Instance" or not character:IsA("Model") then
		return
	end
	local at, _, _, through = ... -- Break: at, material, strength, through
	if kind == "Breakthrough" or (kind == "Break" and through == true) then
		CineCam.breach(character, if typeof(at) == "Vector3" then at else nil)
	end
end)

-- Wide side view of both, used for the swing itself.
function CineCam.sideShot(attacker: Model, victim: Model): (CFrame?, number)
	local a, v = head(attacker), head(victim)
	if not a or not v then
		return nil, 50
	end
	local dir = flat(v.Position - a.Position)
	local right = dir:Cross(Vector3.yAxis)
	local mid = (a.Position + v.Position) / 2
	local from = mid + right * 9 + Vector3.yAxis * 1.2
	return CFrame.lookAt(from, mid - Vector3.yAxis * 0.4), 52
end

return CineCam
