-- Procedural dance moves and reaction poses, shared by the mini dancer in the Dance Challenge
-- (AvatarDancer) and the seated avatars acting out trends (TrendActs). No animation assets needed.
-- A pose maps joint names to XYZ rotations in degrees, plus RootOffset (studs, hips) for bounce.
-- R15 joint conventions (joint local space):
--   shoulders / hips X+ swing the limb forward and up; right shoulder Z+ raises the arm out to the
--   side (left shoulder uses Z-); elbows X+ fold the forearm up; knees X- fold the shin back;
--   Neck X- nods down, Neck Y turns the head; Waist X+ leans back, Y twists, Z bends sideways.
local Moves = {}

export type Pose = { [string]: Vector3 }

local sin, cos, abs, pi, floor = math.sin, math.cos, math.abs, math.pi, math.floor
local V = Vector3.new

-- Smooth helpers: everything eases, nothing snaps.
local function smoothstep(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- 1 on each beat, 0 halfway between, as a smooth curve (a soft bounce, not a sharp V).
local function dip(beat: number): number
	return 0.5 + 0.5 * cos(2 * pi * beat)
end

-- Blends two poses joint by joint (missing joints count as rest).
local function mix(a: Pose, b: Pose, t: number): Pose
	local out: Pose = {}
	for name, value in a do
		out[name] = value:Lerp(b[name] or Vector3.zero, t)
	end
	for name, value in b do
		if out[name] == nil then
			out[name] = value * t -- from rest (zero) toward value
		end
	end
	return out
end

-- Holds a pose for most of each step and eases quickly into the next (for "hit" moves).
local function hitBlend(frames: { Pose }, position: number, ease: number): Pose
	local i = floor(position)
	local t = smoothstep((position - i) / ease)
	local from = frames[(i - 1) % #frames + 1]
	local to = frames[i % #frames + 1]
	return mix(from, to, t)
end

local DANCES: { [string]: (number) -> Pose } = {}

-- Arms swing together side to side while the hips sway the other way (floss-style).
DANCES.Swing = function(b)
	local s = sin(pi * b)
	local c = cos(2 * pi * b)
	local d = dip(b)
	return {
		RightArm = V(14 + 24 * c, 0, 30 * s),
		LeftArm = V(14 - 24 * c, 0, 30 * s),
		RightElbow = V(12, 0, 0),
		LeftElbow = V(12, 0, 0),
		Waist = V(0, 6 * s, -9 * s),
		Neck = V(-4 * d, -6 * s, 7 * s),
		RightHip = V(6 * d, 0, -5 * s),
		LeftHip = V(6 * d, 0, -5 * s),
		RightKnee = V(-10 * d, 0, 0),
		LeftKnee = V(-10 * d, 0, 0),
		RootOffset = V(-0.28 * s, -0.12 * d, 0),
	}
end

-- Both arms up waving, with a soft bounce on every beat.
DANCES.WaveBop = function(b)
	local d = dip(b)
	local w = sin(pi * b)
	return {
		RightArm = V(145 + 12 * w, 0, 24 + 6 * w),
		LeftArm = V(145 - 12 * w, 0, -24 + 6 * w),
		RightElbow = V(22 + 18 * w, 0, 0),
		LeftElbow = V(22 - 18 * w, 0, 0),
		Neck = V(-10 * d, 8 * w, 0),
		Waist = V(-3 * d, 8 * w, 0),
		RightHip = V(16 * d, 0, 0),
		LeftHip = V(16 * d, 0, 0),
		RightKnee = V(-30 * d, 0, 0),
		LeftKnee = V(-30 * d, 0, 0),
		RootOffset = V(0, -0.3 * d, 0),
	}
end

-- Point up to one side, then the other (two beats each), hand on hip, twisting into it.
local POINT_RIGHT: Pose = {
	RightArm = V(160, 0, 32),
	RightElbow = V(4, 0, 0),
	LeftArm = V(22, 0, -38),
	LeftElbow = V(85, 0, 0),
	Waist = V(0, 14, 0),
	Neck = V(-10, 18, 0),
}
local POINT_LEFT: Pose = {
	LeftArm = V(160, 0, -32),
	LeftElbow = V(4, 0, 0),
	RightArm = V(22, 0, 38),
	RightElbow = V(85, 0, 0),
	Waist = V(0, -14, 0),
	Neck = V(-10, -18, 0),
}
DANCES.PointGroove = function(b)
	local d = dip(b)
	local pose = hitBlend({ POINT_LEFT, POINT_RIGHT }, b / 2, 0.35)
	pose.RightHip = V(12 * d, 0, 0)
	pose.LeftHip = V(12 * d, 0, 0)
	pose.RightKnee = V(-24 * d, 0, 0)
	pose.LeftKnee = V(-24 * d, 0, 0)
	pose.RootOffset = V(0, -0.22 * d, 0)
	return pose
end

-- Robot: crisp moves between four poses every half beat, each eased in quickly then held.
local ROBOT: { Pose } = {
	{
		RightArm = V(85, 0, 0),
		RightElbow = V(85, 0, 0),
		LeftArm = V(5, 0, 0),
		LeftElbow = V(10, 0, 0),
		Waist = V(0, 22, 0),
		Neck = V(0, -26, 0),
	},
	{
		RightArm = V(5, 0, 0),
		RightElbow = V(10, 0, 0),
		LeftArm = V(85, 0, 0),
		LeftElbow = V(85, 0, 0),
		Waist = V(0, -22, 0),
		Neck = V(0, 26, 0),
	},
	{
		RightArm = V(85, 0, 25),
		RightElbow = V(85, 0, 0),
		LeftArm = V(85, 0, -25),
		LeftElbow = V(85, 0, 0),
		Waist = V(0, 0, 0),
		Neck = V(-12, 0, 0),
	},
	{
		RightArm = V(5, 0, 60),
		RightElbow = V(10, 0, 0),
		LeftArm = V(5, 0, -60),
		LeftElbow = V(10, 0, 0),
		Waist = V(0, 0, 0),
		Neck = V(8, 0, 0),
	},
}
DANCES.Robot = function(b)
	local pose = hitBlend(ROBOT, b * 2, 0.4)
	pose.RootOffset = V(0, -0.08 * dip(b * 2), 0)
	return pose
end

-- Running man: knees lift one at a time with the arms pumping against them.
DANCES.RunningMan = function(b)
	local s = sin(pi * b)
	local up = smoothstep(s) -- right knee up on the first half, left on the second
	local down = smoothstep(-s)
	return {
		RightHip = V(48 * up, 0, 0),
		RightKnee = V(-62 * up, 0, 0),
		LeftHip = V(48 * down, 0, 0),
		LeftKnee = V(-62 * down, 0, 0),
		RightArm = V(18 - 28 * s, 0, 10),
		LeftArm = V(18 + 28 * s, 0, -10),
		RightElbow = V(75, 0, 0),
		LeftElbow = V(75, 0, 0),
		Waist = V(-6, 6 * s, 0),
		Neck = V(-5, -4 * s, 0),
		RootOffset = V(0, 0.12 * abs(s) - 0.08, 0),
	}
end

Moves.DANCE_ORDER = { "Swing", "WaveBop", "PointGroove", "Robot", "RunningMan" }

-- The dance for a beat count, moving on to the next move every `beatsPerMove` beats. The last beat
-- of each move crossfades into the next so switching moves never snaps.
function Moves.dance(beat: number, beatsPerMove: number?): Pose
	local per = beatsPerMove or 8
	local n = #Moves.DANCE_ORDER
	local index = floor(beat / per)
	local within = beat - index * per
	local current = DANCES[Moves.DANCE_ORDER[index % n + 1]](beat)
	local blend = smoothstep(within - (per - 1))
	if blend <= 0 then
		return current
	end
	local nextMove = DANCES[Moves.DANCE_ORDER[(index + 1) % n + 1]](beat)
	return mix(current, nextMove, blend)
end

-- Stopped dancing: arms hanging, looking around, now and then scratching the back of the head.
function Moves.awkward(t: number): Pose
	local look = sin(t * 1.7)
	-- Every few seconds the right hand drifts up to scratch the back of the head, then back down.
	local cycle = t % 4.4
	local scratch = smoothstep((cycle - 2.2) / 0.4) * (1 - smoothstep((cycle - 4.0) / 0.4))
	return {
		RightArm = V(4, 0, 4):Lerp(V(150, 0, -35), scratch),
		RightElbow = V(8, 0, 0):Lerp(V(110, 0, 0), scratch),
		LeftArm = V(4, 0, -4),
		LeftElbow = V(8, 0, 0),
		Neck = V(-6 + 6 * sin(t * 0.9), 38 * look, 0),
		Waist = V(0, 10 * look, 4 * sin(t * 1.2)),
		RootOffset = V(0.12 * sin(t * 1.2), 0, 0),
	}
end

-- Both arms up pumping.
function Moves.cheer(t: number): Pose
	local pump = abs(sin(t * 7))
	return {
		RightArm = V(160 + 12 * pump, 0, 25),
		LeftArm = V(160 + 12 * pump, 0, -25),
		RightElbow = V(35 * pump, 0, 0),
		LeftElbow = V(35 * pump, 0, 0),
		Neck = V(15, 0, 0),
		Waist = V(10, 0, 0),
		RootOffset = V(0, 0.3 * pump, 0),
	}
end

-- Hand over the face, head down.
function Moves.facepalm(t: number): Pose
	return {
		RightArm = V(150, 0, -45),
		RightElbow = V(125, 0, 0),
		LeftArm = V(5, 0, 0),
		Neck = V(-25, 8 * sin(t * 3), 0),
		Waist = V(-8, 0, 0),
	}
end

-- Clapping in front of the chest; `rate` claps per second.
function Moves.clap(t: number, rate: number): Pose
	local open = abs(sin(pi * rate * t)) -- 0 = hands together
	return {
		RightArm = V(78, 0, -20 + 34 * open),
		LeftArm = V(78, 0, 20 - 34 * open),
		RightElbow = V(55, 0, 0),
		LeftElbow = V(55, 0, 0),
		Neck = V(-4 - 6 * (1 - open), 0, 0),
		Waist = V(4 * open, 0, 0),
	}
end

-- Hands cupping headphones, nodding to the beat (beats per second = `bps`).
function Moves.headphones(t: number, bps: number): Pose
	local nod = dip(t * bps)
	return {
		RightArm = V(125, 0, -42),
		LeftArm = V(125, 0, 42),
		RightElbow = V(118, 0, 0),
		LeftElbow = V(118, 0, 0),
		Neck = V(-14 * nod, 0, 0),
		Waist = V(-4 * nod, 0, 0),
	}
end

-- The drop hits: fists pumping overhead, head banging.
function Moves.hype(t: number): Pose
	local bang = abs(sin(t * 9))
	return {
		RightArm = V(165 + 12 * sin(t * 12), 0, 22),
		LeftArm = V(165 - 12 * sin(t * 12), 0, -22),
		RightElbow = V(25, 0, 0),
		LeftElbow = V(25, 0, 0),
		Neck = V(-24 * bang, 0, 0),
		Waist = V(-8 * bang, 0, 0),
	}
end

-- Slumped: arms down, head hanging.
function Moves.slump(t: number): Pose
	return {
		RightArm = V(5, 0, 2),
		LeftArm = V(5, 0, -2),
		Neck = V(-32 + 3 * sin(t * 2), 0, 0),
		Waist = V(-10, 0, 0),
	}
end

-- Holding a bottle up in front, eyeing the table.
function Moves.holdBottle(t: number): Pose
	return {
		RightArm = V(58 + 6 * sin(t * 3), 0, 6),
		RightElbow = V(62, 0, 0),
		LeftArm = V(5, 0, -3),
		Neck = V(-16, 0, 0),
		Waist = V(-5, 0, 0),
	}
end

-- The flick that tosses the bottle.
function Moves.flick(): Pose
	return { RightArm = V(150, 0, 6), RightElbow = V(15, 0, 0), Neck = V(10, 0, 0) }
end

return Moves
