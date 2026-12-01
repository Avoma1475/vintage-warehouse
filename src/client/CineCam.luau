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
		goal = CFrame.lookAt(trackFrom, at)
		-- Zoom so the body stays a similar size on screen as it flies away.
		local distance = (at - trackFrom).Magnitude
		fovGoal = math.clamp(math.deg(2 * math.atan(5.5 / math.max(distance, 1))), 16, 60)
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

-- In front of the victim's (turned-away) face, attacker looming behind them.
function CineCam.dreadShot(attacker: Model, victim: Model): (CFrame?, number)
	local a, v = head(attacker), head(victim)
	if not a or not v then
		return nil, 50
	end
	local away = flat(v.Position - a.Position) -- the way the victim now faces
	local right = away:Cross(Vector3.yAxis)
	-- Off to the side so the attacker winding up shows over the victim's shoulder.
	local from = v.Position + away * 7.5 + right * 3.4 + Vector3.yAxis * 0.9
	local look = v.Position:Lerp(a.Position, 0.4) + Vector3.yAxis * 0.5
	return CFrame.lookAt(from, look), 46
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
