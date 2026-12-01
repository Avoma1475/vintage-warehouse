-- Directs the "your turn to hit" moment on the two contestants' screens:
-- cinematic shots + the power meter (attacker) or the incoming warning (victim), then a camera
-- reaction that matches the hit tier (FOV punch, tracking a launched body, back to gameplay).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local CineCam = require(script.Parent.CineCam)
local MatchFx = require(script.Parent.MatchFx)
local PowerMeter = require(script.Parent.PowerMeter)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local MatchRemote: RemoteEvent = Remotes:WaitForChild("Match")
local ChooseRemote: RemoteEvent = Remotes:WaitForChild("Choose")

local localPlayer = Players.LocalPlayer

local HitMoment = {}

local current: { Attacker: Model, Victim: Model, Role: string }? = nil
local token = 0

local function shoot(builder, rate: number)
	local moment = current
	if not moment then
		return
	end
	local cf, fov = builder(moment.Attacker, moment.Victim)
	if cf then
		CineCam.shot(cf, fov, rate)
	end
end

local function finishLater(seconds: number)
	local my = token
	task.delay(seconds, function()
		if token == my then
			current = nil
			CineCam.finish(0.6)
		end
	end)
end

local function onHit(data)
	token += 1
	current = { Attacker = data.attacker, Victim = data.victim, Role = data.role }
	CineCam.begin()
	local my = token
	if data.role == "attacker" then
		shoot(CineCam.overShoulder, 2.6)
	else
		-- Over the cowering victim's shoulder, looking up at the attacker winding up.
		task.delay(Config.TurnSeconds * 0.8, function()
			if token == my then
				shoot(CineCam.dreadShot, 2.4)
			end
		end)
	end
end

local function onPower(data)
	if not current then
		return
	end
	if data.attacker then
		PowerMeter.settle(data.power)
	else
		PowerMeter.announce(data.tier)
	end
	-- Swing: cut to the side so both are in frame, easing in slowly through the wind-up.
	local my = token
	task.delay(0.35, function()
		if token == my then
			shoot(CineCam.sideShot, 3.2)
		end
	end)
end

local function onImpact(victim: Model, _attacker: Model, tier: string, isMax: boolean)
	local moment = current
	if not moment or moment.Victim ~= victim then
		return
	end
	local camera = workspace.CurrentCamera
	-- Follow from a raised spot out of the flight path (falls back to where the camera is).
	local followFrom = CineCam.followSpot(moment.Attacker, victim) or camera.CFrame.Position
	if tier == "Launch" then
		CineCam.punch(if isMax then 26 else 16)
		local torso = victim:FindFirstChild("UpperTorso") or victim:FindFirstChild("HumanoidRootPart")
		if torso and torso:IsA("BasePart") then
			-- Glide up to the follow spot and swing + zoom to follow them through the air.
			local my = token
			task.delay(Config.HitTiers.Launch.HitStop, function()
				if token == my then
					CineCam.track(torso, followFrom, 5)
				end
			end)
		end
		finishLater((if isMax then Config.MaxLaunch.Ragdoll else Config.HitTiers.Launch.Ragdoll) - 0.3)
	elseif tier == "Hard" then
		CineCam.punch(9)
		local torso = victim:FindFirstChild("UpperTorso")
		if torso and torso:IsA("BasePart") then
			local my = token
			task.delay(Config.HitTiers.Hard.HitStop, function()
				if token == my then
					CineCam.track(torso, followFrom, 4)
				end
			end)
		end
		finishLater(Config.HitTiers.Hard.Ragdoll - 0.4)
	else
		CineCam.punch(5)
		finishLater(1.1)
	end
end

local function cancel()
	token += 1
	current = nil
	PowerMeter.close()
	CineCam.finish(0.4)
end

function HitMoment.start()
	MatchRemote.OnClientEvent:Connect(function(kind: string, data)
		if kind == "Hit" then
			onHit(data)
		elseif kind == "Meter" then
			PowerMeter.open(data.seconds, function(power)
				ChooseRemote:FireServer(power)
			end)
		elseif kind == "Power" then
			onPower(data)
		elseif kind == "End" or kind == "Abort" then
			cancel()
		end
	end)
	MatchFx.Impact.Event:Connect(onImpact)
	MatchFx.Whiff.Event:Connect(function(victim)
		if current and current.Victim == victim then
			finishLater(1.2)
		end
	end)
	-- Respawning mid-moment (e.g. reset) must give the camera back.
	localPlayer.CharacterAdded:Connect(cancel)
end

return HitMoment
