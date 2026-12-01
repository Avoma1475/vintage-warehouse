-- Noise-based camera shake with a fade-in / sustain / fade-out envelope. Smooth Perlin noise feels
-- physical instead of glitchy random jitter; rotation is weighted over position so hits feel like an
-- impact, not an earthquake. The camera CFrame is restored after rendering so the default camera
-- scripts never read the shaken value and drift. Idea from Sleitnick's RbxUtil Shake
-- (see vault: Github Knowledge/UI & Motion).
local RunService = game:GetService("RunService")

local CameraShake = {}

type Shake = {
	Start: number,
	FadeIn: number,
	Sustain: number,
	FadeOut: number,
	Rotation: number, -- degrees
	Position: number, -- studs
	Frequency: number,
	Seed: number,
}

local shakes: { Shake } = {}
local restoreTo: CFrame? = nil

function CameraShake.shake(options: {
	Rotation: number?,
	Position: number?,
	Frequency: number?,
	FadeIn: number?,
	Sustain: number?,
	FadeOut: number?,
}?)
	local o = options or {}
	table.insert(shakes, {
		Start = os.clock(),
		FadeIn = o.FadeIn or 0.02,
		Sustain = o.Sustain or 0.06,
		FadeOut = o.FadeOut or 0.4,
		Rotation = o.Rotation or 1.5,
		Position = o.Position or 0.12,
		Frequency = o.Frequency or 16,
		Seed = math.random() * 1000,
	})
end

local function envelope(s: Shake, t: number): number
	if t < s.FadeIn then
		return t / s.FadeIn
	elseif t < s.FadeIn + s.Sustain then
		return 1
	end
	local out = (t - s.FadeIn - s.Sustain) / s.FadeOut
	return math.max(0, 1 - out) ^ 2
end

RunService:BindToRenderStep("RPSCameraShake", Enum.RenderPriority.Camera.Value + 1, function()
	if #shakes == 0 then
		return
	end
	local camera = workspace.CurrentCamera
	local now = os.clock()
	local rx, ry, rz, px, py = 0, 0, 0, 0, 0
	for i = #shakes, 1, -1 do
		local s = shakes[i]
		local t = now - s.Start
		if t > s.FadeIn + s.Sustain + s.FadeOut then
			table.remove(shakes, i)
			continue
		end
		local amp = envelope(s, t)
		local n = t * s.Frequency
		rx += math.noise(n, s.Seed, 0) * s.Rotation * amp
		ry += math.noise(s.Seed, n, 0) * s.Rotation * amp
		rz += math.noise(0, s.Seed, n) * s.Rotation * 0.6 * amp
		px += math.noise(n, 0, s.Seed) * s.Position * amp
		py += math.noise(s.Seed, 0, n) * s.Position * amp
	end
	restoreTo = camera.CFrame
	camera.CFrame = camera.CFrame
		* CFrame.new(px, py, 0)
		* CFrame.Angles(math.rad(rx) * 2, math.rad(ry) * 2, math.rad(rz) * 2)
end)

-- Put the camera back after the frame is drawn so camera scripts start from the real CFrame.
RunService.Heartbeat:Connect(function()
	if restoreTo then
		workspace.CurrentCamera.CFrame = restoreTo
		restoreTo = nil
	end
end)

return CameraShake
