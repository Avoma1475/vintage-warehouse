-- Cinematic camera for the pan-hit moment (only on the two contestants' screens).
-- Ideas from the vault "Cinematics & Cutscenes" research:
--   * start from wherever the player's camera already is (no jump cut), glide between shots
--   * letterbox bars while the camera is scripted
--   * a "broadcast" tracking shot that stays put and swings + zooms to follow a launched body
--   * blend back to the saved gameplay camera, then hand control back, restoring what we changed
-- Shake still comes from CameraShake (it runs right after this at Camera+1).
local Players = game:GetService("Players")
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
local TRACK_FRAME = 11 -- half the visible height (studs) at the body; bigger = wider shot
local TRACK_MAX_DISTANCE = 42 -- dolly after the body past this distance
local TRACK_MIN_HEIGHT = 8 -- stay at least this far above the body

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
	if mode == "Track" and trackPart and trackPart.Parent then
		local at = trackPart.Position
		-- Dolly after the body if it gets far, and stay above it so we look down on the flight.
		local offset = trackFrom - at
		local desired = trackFrom
		if offset.Magnitude > TRACK_MAX_DISTANCE then
			desired = at + offset.Unit * TRACK_MAX_DISTANCE
		end
		desired = Vector3.new(desired.X, math.max(desired.Y, at.Y + TRACK_MIN_HEIGHT), desired.Z)
		-- Catch up harder the further behind we are (a MAX launch moves ~250 studs/s).
		local behind = math.max(offset.Magnitude - TRACK_MAX_DISTANCE, 0)
		trackFrom = trackFrom:Lerp(desired, 1 - math.exp(-(2.5 + behind * 0.12) * dt))
		goal = CFrame.lookAt(trackFrom, at)
		-- Zoom gently so the body stays roughly a quarter of the screen tall, never a close-up.
		local distance = (at - trackFrom).Magnitude
		fovGoal = math.clamp(math.deg(2 * math.atan(TRACK_FRAME / math.max(distance, 1))), 40, 70)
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
	mode = "Track"
	trackPart = part
	trackFrom = from
	speed = rate or 9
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
