-- Anime-style impact frames when a wall gets destroyed: for a split second the screen snaps to a
-- harsh, high-contrast black-and-white frame, then a punchier colour frame, then eases back. Kept
-- slight (under a fifth of a second) and purely on screen: nothing touches physics, so the body
-- loses no speed, it just reads like the hit landed with weight.
-- Driven by the server's "Break" event (Fx remote): full strength for a smash-through, a softer
-- version for a hard dent. Only for walls near enough to see, and at most one every 0.2s.
-- Smash-throughs also get a blink of faint manga speed lines around the edges of the screen.
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CineCam = require(script.Parent.CineCam)

local Fx: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local ImpactFrame = {}

local REACH = 140 -- studs from the camera
local HOLD_MONO = 0.05 -- seconds of the black-and-white frame
local HOLD_COLOR = 0.04 -- seconds of the colour frame after it
local EASE_BACK = 0.16

-- Our own effect (the map's ColorCorrection is driven by MatchFx; this stacks on top of it).
local cc = Instance.new("ColorCorrectionEffect")
cc.Name = "ImpactFrame"
cc.Enabled = false
cc.Parent = Lighting

local last = 0
local token = 0
local fading: Tween? = nil

local function flash(power: number)
	token += 1
	local my = token
	if fading then
		fading:Cancel() -- a new hit overrides the old one easing out
	end
	cc.Enabled = true
	-- Frame 1: stark monochrome, bright and contrasty.
	cc.Saturation = -1
	cc.Contrast = 0.6 * power
	cc.Brightness = 0.07 * power
	cc.TintColor = Color3.new(1, 1, 1)
	task.delay(HOLD_MONO, function()
		if token ~= my then
			return
		end
		-- Frame 2: colour comes slamming back oversaturated, warm.
		cc.Saturation = 0.3 * power
		cc.Contrast = 0.25 * power
		cc.Brightness = 0.04 * power
		cc.TintColor = Color3.new(1, 0.93, 0.85)
		task.delay(HOLD_COLOR, function()
			if token ~= my then
				return
			end
			local t = TweenService:Create(
				cc,
				TweenInfo.new(EASE_BACK, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Saturation = 0, Contrast = 0, Brightness = 0, TintColor = Color3.new(1, 1, 1) }
			)
			t.Completed:Once(function()
				if token == my then
					cc.Enabled = false
				end
			end)
			fading = t
			t:Play()
		end)
	end)
end

-- Manga speed lines: thin white lines radiating in from the screen edges toward the centre, there
-- for a blink and gone. Only on smash-throughs, and kept faint.
local lineGui: ScreenGui? = nil
local LINES = 28

local function speedLines(power: number)
	if not lineGui then
		local gui = Instance.new("ScreenGui")
		gui.Name = "SpeedLines"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.DisplayOrder = -2 -- under the letterbox and every menu
		gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
		lineGui = gui
	end
	local gui = lineGui :: ScreenGui
	local view = workspace.CurrentCamera.ViewportSize
	local reach = view.Magnitude / 2
	for i = 1, LINES do
		local angle = (i / LINES) * math.pi * 2 + (math.random() - 0.5) * 0.18
		local inner = reach * (0.45 + math.random() * 0.2) -- leave the middle (the action) clear
		local length = reach - inner + 20
		local mid = (inner + length / 2)
		local line = Instance.new("Frame")
		line.BorderSizePixel = 0
		line.BackgroundColor3 = Color3.new(1, 1, 1)
		line.BackgroundTransparency = 1 - 0.35 * power
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Size = UDim2.fromOffset(length, 1 + math.random() * 2)
		line.Position = UDim2.fromOffset(view.X / 2 + math.cos(angle) * mid, view.Y / 2 + math.sin(angle) * mid)
		line.Rotation = math.deg(angle)
		line.Parent = gui
		local tween = TweenService:Create(
			line,
			TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ BackgroundTransparency = 1 }
		)
		tween.Completed:Once(function()
			line:Destroy()
		end)
		tween:Play()
	end
end

function ImpactFrame.start()
	Fx.OnClientEvent:Connect(function(kind: string, _character, at, material, strength, through)
		if kind ~= "Break" or typeof(at) ~= "Vector3" or material == "Chair" then
			return
		end
		local hard = type(strength) == "number" and strength >= 0.5
		if through ~= true and not hard then
			return -- light dents don't get one
		end
		local now = os.clock()
		local distance = (workspace.CurrentCamera.CFrame.Position - at).Magnitude
		if now - last < 0.2 or distance > REACH then
			return
		end
		last = now
		-- Softer for dents and for walls further away.
		local power = (if through == true then 1 else 0.55) * (1 - 0.5 * distance / REACH)
		flash(power)
		if through == true then
			speedLines(power)
		end
		if CineCam.isActive() then
			CineCam.punch(5 * power)
		end
	end)
end

return ImpactFrame
