-- Final-victory cutscene, on every client (see Station:FinalHit for the server side and timing).
-- The edit, shot by shot:
--   1. LAUGH   front close-up: the winner cackles in the chair, head back, slapping the table
--   2. SLAM    the camera pulls straight back (still from the front): both hands slam the table
--   3. GRAB    they snatch the pan up off the table
--   4. LOSER   hard cut to a close-up of the terrified loser (the winner gets up off camera)
--   5. STRUT   hard cut back: low "hero" tracking shot of the winner strutting up, pan on shoulder
--   6. SWING   side shot; the MAX launch (MatchFx "Impact") lands as the sting ends, then the
--              camera follows the body through the air
--   * the two people in it hear the sting in 2D and get the camera; spectators hear it from the
--     winner's spot and see the same acting
--   * the strut is animated by hand here (hips, knees, arms, sway), not an animation asset
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local CameraShake = require(script.Parent.CameraShake)
local CineCam = require(script.Parent.CineCam)
local MatchFx = require(script.Parent.MatchFx)
local Sfx = require(script.Parent.Sfx)

local FxRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")
local MatchRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Match")

local FinalCutscene = {}

local localPlayer = Players.LocalPlayer
local pose = MatchFx.pose
local V = Vector3.new

type Timeline = {
	Slam: number,
	Grab: number,
	Cut: number,
	Walk: number,
	Arrive: number,
	Windup: number,
	Impact: number,
}
type Stage = { Center: Vector3, Side: Vector3 }

local LEGS = { "RightHip", "LeftHip", "RightKnee", "LeftKnee", "Root" }

local session = 0

-- The two people in the cutscene (also a dev previewing it from the dev panel) get the camera.
local function isStarring(winner: Model, loser: Model): boolean
	local me = localPlayer.Character
	return me == winner or me == loser
end

local function flat(v: Vector3): Vector3
	local f = V(v.X, 0, v.Z)
	return if f.Magnitude > 0.01 then f.Unit else Vector3.zAxis
end

------------------------------------------------------------------------------------------------
-- Acting
------------------------------------------------------------------------------------------------

-- In the chair: head thrown back cackling, one hand slapping the table, the other on the belly.
local function laugh(character: Model, t: number)
	local bounce = math.abs(math.sin(t * 13))
	local slap = math.abs(math.sin(t * 6.5))
	pose(character, "Waist", V(12 + 10 * bounce, math.sin(t * 2.5) * 8, 0), 0.6, 10)
	pose(character, "Neck", V(28 + 8 * bounce, 0, 0), 0.6, 10)
	pose(character, "RightArm", V(55 + 35 * slap, 0, -10), 0.55, 12)
	pose(character, "RightElbow", V(25, 0, 0), 0.7, 8)
	pose(character, "LeftArm", V(30, 0, 40), 0.7, 7)
	pose(character, "LeftElbow", V(80, 0, 0), 0.7, 7)
end

-- Both hands come up high, then SLAM down flat on the table; `p` = 0..1 through the beat.
local function slam(character: Model, p: number)
	if p < 0.45 then
		-- Wind up: arms high, leaning back, sucking in a breath.
		pose(character, "RightArm", V(150, 0, -15), 0.75, 10)
		pose(character, "LeftArm", V(150, 0, 15), 0.75, 10)
		pose(character, "RightElbow", V(40, 0, 0), 0.75, 10)
		pose(character, "LeftElbow", V(40, 0, 0), 0.75, 10)
		pose(character, "Waist", V(14, 0, 0), 0.75, 9)
		pose(character, "Neck", V(10, 0, 0), 0.75, 9)
	else
		-- Down hard (fast, slightly bouncy so the hands "hit").
		pose(character, "RightArm", V(62, 0, -6), 0.45, 22)
		pose(character, "LeftArm", V(62, 0, 6), 0.45, 22)
		pose(character, "RightElbow", V(8, 0, 0), 0.5, 20)
		pose(character, "LeftElbow", V(8, 0, 0), 0.5, 20)
		pose(character, "Waist", V(-14, 0, 0), 0.5, 16)
		pose(character, "Neck", V(-6, 0, 0), 0.5, 14)
	end
end

-- Snatch the pan off the table and lift it with a grin; `p` = 0..1 through the beat.
local function grab(character: Model, p: number)
	pose(character, "RightArm", V(if p < 0.4 then 70 else 125, 0, -10), 0.7, 12)
	pose(character, "RightElbow", V(if p < 0.4 then 15 else 60, 0, 0), 0.7, 12)
	pose(character, "LeftArm", V(20, 0, 15), 0.8, 7)
	pose(character, "LeftElbow", V(30, 0, 0), 0.8, 7)
	pose(character, "Waist", V(if p < 0.4 then -10 else 10, 0, 0), 0.7, 9)
	pose(character, "Neck", V(if p < 0.4 then -10 else 14, 0, 0), 0.7, 9)
end

-- The strut: long confident strides, chest out, shoulders rolling against the hips, free arm
-- swinging, pan resting on the shoulder. `t` = seconds since the strut started.
local function strut(character: Model, t: number)
	local phase = t * math.pi * Config.FinalVictory.StrutStepsPerSecond -- one full cycle = two steps
	local s, c = math.sin(phase), math.cos(phase)
	local stiff, quick = 0.8, 16
	-- Legs: thighs swing opposite; each knee bends as its leg comes through.
	pose(character, "RightHip", V(34 * s, 0, 0), stiff, quick)
	pose(character, "LeftHip", V(-34 * s, 0, 0), stiff, quick)
	pose(character, "RightKnee", V(-10 - 45 * math.max(c, 0), 0, 0), stiff, quick)
	pose(character, "LeftKnee", V(-10 - 45 * math.max(-c, 0), 0, 0), stiff, quick)
	-- Hips roll and twist into each step; the chest counter-rotates (that's the swagger).
	pose(character, "Root", V(0, 7 * s, 5 * s), stiff, quick)
	pose(character, "Waist", V(7, -12 * s, -3 * s), stiff, quick)
	pose(character, "Neck", V(10 + 4 * math.abs(c), 6 * s, 0), stiff, quick)
	-- Free arm swings against its leg; the pan arm rides on the shoulder, bouncing a little.
	pose(character, "LeftArm", V(38 * s, 0, 12), stiff, quick)
	pose(character, "LeftElbow", V(25 + 20 * math.max(s, 0), 0, 0), stiff, quick)
	pose(character, "RightArm", V(150 + 5 * math.abs(c), 0, -12), stiff, 10)
	pose(character, "RightElbow", V(75, 0, 0), stiff, 10)
end

local function settleLegs(character: Model)
	for _, name in LEGS do
		pose(character, name, Vector3.zero, 0.85, 10)
	end
end

-- Terrified in the chair: leaning back, hands up over the face, trembling.
local function scared(character: Model, t: number)
	local tremble = math.sin(t * 40) * 5
	pose(character, "Waist", V(-10, 0, 0), 0.7, 6)
	pose(character, "RightArm", V(110 + tremble, 0, -30), 0.6, 12)
	pose(character, "LeftArm", V(110 - tremble, 0, 30), 0.6, 12)
	pose(character, "RightElbow", V(85, 0, 0), 0.7, 10)
	pose(character, "LeftElbow", V(85, 0, 0), 0.7, 10)
	pose(character, "Neck", V(-15 + tremble * 0.4, math.sin(t * 5) * 10, 0), 0.6, 10)
end

------------------------------------------------------------------------------------------------
-- Camera shots
------------------------------------------------------------------------------------------------
local function headOf(character: Model): BasePart?
	return character:FindFirstChild("Head") :: BasePart?
end

-- In front of `subject`'s face, on the side facing `other` (so `other` is behind the camera, never
-- in the way). `back` = studs out from the face, `up` = height above it.
local function frontShot(subject: Model, other: Model, back: number, up: number, fov: number): (CFrame?, number)
	local s, o = headOf(subject), headOf(other)
	if not s or not o then
		return nil, fov
	end
	local facing = flat(o.Position - s.Position)
	local right = facing:Cross(Vector3.yAxis)
	local from = s.Position + facing * back + right * (back * 0.18) + V(0, up, 0)
	return CFrame.lookAt(from, s.Position - V(0, up * 0.35 + 0.1, 0)), fov
end

-- Low "hero" angle just ahead of the walker, looking back up at them as they come.
local function heroShot(walker: Model): CFrame?
	local root = walker:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	local ahead = flat(root.CFrame.LookVector)
	local right = ahead:Cross(Vector3.yAxis)
	local from = root.Position + ahead * 6.5 + right * 2 + V(0, -0.6, 0)
	return CFrame.lookAt(from, root.Position + V(0, 1.1, 0))
end

------------------------------------------------------------------------------------------------
-- Playing it
------------------------------------------------------------------------------------------------
local function play(winner: Model, loser: Model, timeline: Timeline, _stage: Stage)
	session += 1
	local my = session
	local starring = isStarring(winner, loser)

	if starring then
		Sfx.play("FinalVictory")
	else
		local head = headOf(winner)
		if head then
			Sfx.at("FinalVictory", head.Position)
		end
	end

	local started = os.clock()
	local function beat(from: number, to: number, t: number): number
		return math.clamp((t - from) / math.max(to - from, 0.01), 0, 1)
	end

	-- Bodies (every client).
	task.spawn(function()
		local slammed = false
		while session == my and winner.Parent and loser.Parent do
			local t = os.clock() - started
			if t >= timeline.Windup then
				break -- MatchFx's swing takes over the winner from here
			end
			if t < timeline.Slam then
				laugh(winner, t)
			elseif t < timeline.Grab then
				local p = beat(timeline.Slam, timeline.Grab, t)
				slam(winner, p)
				if p >= 0.5 and not slammed then
					slammed = true
					if starring then
						CameraShake.shake({ Rotation = 1.2, Position = 0.1, FadeOut = 0.25 })
					end
				end
			elseif t < timeline.Cut then
				grab(winner, beat(timeline.Grab, timeline.Cut, t))
			elseif t < timeline.Walk then
				strut(winner, 0) -- off camera: standing, ready to go
			else
				strut(winner, t - timeline.Walk)
			end
			scared(loser, t)
			task.wait()
		end
		settleLegs(winner)
		-- The loser keeps cowering through the wind-up until the hit.
		while session == my and loser.Parent and os.clock() - started < timeline.Impact do
			scared(loser, os.clock() - started)
			task.wait()
		end
	end)

	if not starring then
		return
	end

	-- Camera (only the two in it).
	CineCam.begin()
	local cf, fov = frontShot(winner, loser, 3.4, 0.3, 38)
	if cf then
		CineCam.shot(cf, fov, 8)
	end
	task.spawn(function()
		local function at(t: number): boolean
			local left = t - (os.clock() - started)
			if left > 0 then
				task.wait(left)
			end
			return session == my
		end
		-- 2. Pull straight back from the front as the hands go up for the slam.
		if not at(timeline.Slam) then
			return
		end
		local back, backFov = frontShot(winner, loser, 8.5, 1.8, 50)
		if back then
			CineCam.shot(back, backFov, 3.2)
		end
		-- 4. Cut to the scared loser, creeping in slowly.
		if not at(timeline.Cut) then
			return
		end
		local wide, wideFov = frontShot(loser, winner, 3.6, 0.25, 40)
		local tight = frontShot(loser, winner, 2.6, 0.15, 34)
		if wide then
			CineCam.cut(wide, wideFov)
		end
		if tight then
			CineCam.shot(tight, 34, 1.2)
		end
		-- 5. Cut back to the winner strutting up, tracked low from just ahead of them.
		if not at(timeline.Walk) then
			return
		end
		local hero = heroShot(winner)
		if hero then
			CineCam.cut(hero, 46)
		end
		local follow
		follow = RunService.RenderStepped:Connect(function()
			if session ~= my or os.clock() - started >= timeline.Windup - 0.3 then
				follow:Disconnect()
				return
			end
			local shot = heroShot(winner)
			if shot then
				CineCam.shot(shot, 46, 9)
			end
		end)
		-- 6. Swing from the side.
		if not at(timeline.Windup - 0.3) then
			return
		end
		local side, sideFov = CineCam.sideShot(winner, loser)
		if side then
			CineCam.shot(side, sideFov, 5)
		end
	end)
end

local function onImpact(victim: Model, attacker: Model, _tier: string, isMax: boolean)
	if not isMax or not isStarring(attacker, victim) or not CineCam.isActive() then
		return
	end
	local my = session
	CineCam.punch(26)
	local followFrom = CineCam.followSpot(attacker, victim) or workspace.CurrentCamera.CFrame.Position
	local torso = victim:FindFirstChild("UpperTorso") or victim:FindFirstChild("HumanoidRootPart")
	task.delay(Config.HitTiers.Launch.HitStop, function()
		if session == my and torso and torso:IsA("BasePart") then
			CineCam.track(torso, followFrom, 5)
		end
	end)
	task.delay(Config.MaxLaunch.Ragdoll - 0.3, function()
		if session == my then
			CineCam.finish(0.6)
		end
	end)
end

local function cancel()
	session += 1
end

function FinalCutscene.start()
	local awaitingImpact = false
	FxRemote.OnClientEvent:Connect(function(kind: string, a: any, b: any, c: any, d: any, e: any)
		if kind == "Final" then
			-- a = winner, b = loser, c = sound length, d = timeline, e = stage
			awaitingImpact = true
			play(a, b, d, e)
		elseif kind == "Impact" and awaitingImpact then
			awaitingImpact = false
			onImpact(a, b, c, d)
		end
	end)
	MatchRemote.OnClientEvent:Connect(function(kind: string)
		if kind == "Abort" then
			awaitingImpact = false
			cancel()
			CineCam.finish(0.4)
		end
	end)
	localPlayer.CharacterAdded:Connect(cancel)
end

return FinalCutscene
