-- Shared tuning values for Trend Roulette.
local Config = {}

-- Roulette: how long the reel spins and holds on the picked trend before play starts.
Config.SpinSeconds = 3.6
-- Extra time the server waits for late submissions after a trend's timer runs out.
Config.SubmitGraceSeconds = 1.5

Config.HitsToWin = 3

-- Seconds a lone player waits before a bot sits down across from them.
Config.NpcWaitSeconds = 6

-- Studio-only multiplayer testing helpers (never active in a live server).
Config.Dev = {
	-- With 2+ players in a Studio local server, don't let bots take the empty chair.
	NoBotsWithPlayers = true,
	-- Seat the first two players across from each other at this station when they spawn.
	AutoSeatStation = "Station1", -- set to nil to walk up and sit yourself
	-- Always land the roulette on this trend id (e.g. "PoisonChip") for testing; nil = random.
	-- The in-game dev panel (bottom left) can do this too, without a rebuild.
	ForceTrend = nil :: string?,
	-- Who gets the dev panel in a live server (Studio playtests always do): these user ids, plus the
	-- game's owner, or for a group-owned game, members at this rank or higher.
	Admins = {} :: { number },
	GroupRank = 254,
}

-- Round timing (seconds). One beat each for "Rock", "Paper", "Scissors" and "SHOOT!".
Config.BeatSeconds = 0.6
Config.RoundGapSeconds = 0.8
Config.RevealSeconds = 1.4
Config.TurnSeconds = 0.55
Config.WindupSeconds = 0.5
Config.SwingSeconds = 0.1
Config.HitStopSeconds = 0.09 -- freeze on contact (about 5 frames)
Config.AfterHitSeconds = 1.6
Config.MatchEndSeconds = 3.5

-- Tap-to-stop power meter the round winner gets before swinging (see Shared/HitPower).
Config.Meter = {
	Seconds = 4.5, -- auto-stops after this long
	Period = 1.2, -- seconds for the needle to go bottom -> top -> bottom
	Curve = 1.35, -- > 1 = the needle spends less time near the top
	ArmSeconds = 0.25, -- ignore taps right after it opens
	BotThinkSeconds = 1.1,
}

-- Per-tier swing timing (seconds). Bigger hits get a longer wind-up (bigger tell) and a longer
-- hit-stop (4-8 frames max, per the Animation Deep Dive). Ragdoll = seconds out of the chair.
Config.HitTiers = {
	Bad = { Windup = 0.42, Swing = 0.16, HitStop = 0, After = 1.4 },
	Normal = { Windup = 0.5, Swing = 0.1, HitStop = 0.07, After = 1.6 },
	Hard = { Windup = 0.62, Swing = 0.09, HitStop = 0.1, Ragdoll = 2.8, After = 0.5 },
	Launch = { Windup = 0.78, Swing = 0.08, HitStop = 0.13, Ragdoll = 4.2, After = 0.5 },
}
-- Launch speed (studs/s): Min at 75 % power, Max at 100 %. Max carries about 170 studs: past the
-- hedges and often into the buildings around the yard.
Config.LaunchSpeed = { MinOut = 95, MaxOut = 140, MinUp = 92, MaxUp = 120 }
-- MAX: a LAUNCH with a full bar (Power or more) sends them REALLY far, about 650 studs (730 aimed at
-- 45 degrees), usually into or over the buildings. Ragdoll = seconds before they're put back in their chair.
Config.MaxLaunch = { Power = 0.96, Out = 325, Up = 195, Ragdoll = 6.5, ChairBreak = 70 }
-- LAUNCH bodies fly back-first, facing whoever hit them (chest toward the blow), until they land or
-- MaxSeconds pass.
Config.Flight = { MaxSeconds = 3 }
-- Before the power meter the attacker aims the hit: Yaw = degrees left/right of straight back,
-- Pitch = launch height angle. Unaimed hits use each tier's natural angle.
Config.Aim = {
	Seconds = 6, -- time to aim before it locks in by itself
	MaxYaw = 70,
	MinPitch = 10,
	MaxPitch = 75,
	DefaultPitch = 35, -- where the arc starts
	PreviewSpeed = 220, -- speed used to draw the aim line (higher = straighter; the meter sets the real speed)
	PreviewLength = 36, -- studs of aim line drawn
	BotThinkSeconds = 0.9,
}
-- Slams into any surface (studs/s into it): blood from BloodMinSpeed; on the ground, a crater
-- and torn-up lawn from TearMinSpeed, and a trench carved along fast skids. Built on each client.
-- Blood and damage clear after their Seconds; MaxParts caps how many effect parts exist at once.
Config.Gore = {
	BloodMinSpeed = 18,
	TearMinSpeed = 55,
	SkidMinSpeed = 30, -- horizontal speed a sliding body needs to keep carving the trench
	SkidMaxSeconds = 0.9, -- the trench stops carving after this long
	Droplets = { Min = 12, Max = 46 }, -- blood droplets per slam (light -> hardest)
	SplatSeconds = 15, -- blood fades after this long
	GougeSeconds = 20, -- craters and trenches fade after this long
	MaxParts = 900,
}
-- Bodies react to the craters they dig (server Craters). A small crater (K below BlowOutK; K is the
-- crater size, (landing speed - Gore.BloodMinSpeed) / 130, about 0.28 for the smallest) keeps the body: it stops dead and lies in it.
-- A big one blows it back out, keeping its forward speed; these set the lift and tumble.
Config.Craters = {
	BlowOutK = 0.5, -- about 83 studs/s into the ground: below this the body stays in its crater
	SmallKeep = 0.08, -- share of the slide a body keeps when it lands in a small crater
	RimLip = 0.45, -- studs high: the invisible lip round a crater that stops a limp body skidding out
	RimLipGrow = 0.5, -- extra lip height at the hardest landing
	RimDelay = 0.5, -- seconds before the lip turns solid (the digging body is still in it)
	SettlePull = 22, -- studs/s per second: how hard a slow body is drawn to the middle of the crater it lies in
	Bounce = 0.3, -- share of the landing speed that blows the body back up out of a big crater
	MinUp = 14, -- studs/s up, at least (rim kicks use half)
	MaxUp = 42,
	Tumble = 7, -- rad/s forward roll when it bursts out
	HoldSeconds = 0.15, -- held on the blow-out line this long so dragging limbs can't slow it
	RimLift = 0.35, -- share of a sliding body's forward speed turned into lift off a crater's rim
	RimMinSpeed = 25, -- studs/s: slower than this inside a crater, it settles; faster, it's kicked off the far rim
	RimHeight = 3.5, -- studs above/below the crater a torso can be and still count as in it
}
-- Voxel destruction where a body slams into a wall (house, hedges, any plain block in the map).
-- Size = voxel cube size; Radius/Depth (studs) scale from a light slam to the hardest one.
Config.Voxel = {
	MinSpeed = 35, -- studs/s into the wall to break it
	Size = 1,
	MinRadius = 2.0,
	MaxRadius = 3.4,
	MinDepth = 1.8,
	MaxDepth = 3.6,
	MaxDebris = 16, -- chunks that fly off per hit (the rest of the knocked-out ones just vanish)
	PunchVoxel = 2, -- chunk size when a body smashes through: bold, jagged holes you can see through
	RestoreSeconds = 20, -- a wall repairs itself this long after its last hit
	-- Thrown through: at PunchSpeed (or GlassPunchSpeed for windows) the body smashes a hole right
	-- through every wall piece around it (PunchRadius + PunchGrow at the hardest) and keeps PunchKeep
	-- of its speed, so it flies on into the room and can crash through interior walls too.
	PunchSpeed = 70,
	GlassPunchSpeed = 25,
	PunchRadius = 3.5,
	PunchGrow = 1.5,
	TunnelDepth = 5, -- studs: a punch into a solid block thicker than 3 (a building's core) tunnels this deep
	TunnelGrow = 4, -- extra tunnel depth at the hardest hit
	PunchKeep = 0.85, -- per wall smashed through (anime-style: it barely slows the body down)
	GlassKeep = 0.95,
	PassSeconds = 0.5, -- the hole's edges ignore ragdolls this long so limbs can't snag on them
	HoldSeconds = 0.5, -- after smashing through, the body is held on course this long (rubble can't deflect it)
	RubbleDensity = 0.1, -- smashed chunks are this light, so the body shoves them aside
	RubbleSeconds = 9, -- chunks lie in a pile this long (plus up to 3s) before settling into the ground
}
-- Breach: LAUNCH and MAX hits go through EVERY wall they reach (any building), however slow, until the
-- body is below MinSpeed into the wall. Power 0..1 comes from the hit: a LAUNCH is 0..LaunchPower (by
-- meter), MAX and the final victory hit are 1. Each wall keeps MinKeep..MaxKeep of the speed by power,
-- and anything that can't break (signs, round posts) lets the body pass for PassSeconds.
Config.Breach = {
	MinSpeed = 25, -- studs/s into the wall; slower than this and it just dents the wall
	LaunchPower = 0.3,
	MinKeep = 0.92,
	MaxKeep = 0.98,
	HoldSeconds = 0.6,
	PassSeconds = 0.5,
}
-- Final-victory cutscene on the match-winning round (no aim or skill check). The sting plays in full:
-- the winner laughs in the chair, slams the table, snatches the pan off it, (cut to the scared loser)
-- then struts up to the loser; the swing lands as the sound ends and is always a MAX launch.
-- Seconds is used only if the sound's length can't be read. Beats are fractions of that length.
Config.FinalVictory = {
	SoundId = "rbxassetid://139346455723015",
	Seconds = 5,
	Beats = { Laugh = 0.2, Slam = 0.07, Grab = 0.07, Loser = 0.14, Walk = 0.33 },
	StrutStuds = 9, -- how far the strut covers on camera
	StrutStepsPerSecond = 3.2, -- footsteps per second (higher = brisker)
}
-- HARD hits knock the loser backwards out of the chair (studs/s).
Config.KnockSpeed = { Out = 38, Up = 27 }
-- Ragdolling hits smash the loser's chair; pieces fly back at about this speed (studs/s).
-- The chair rebuilds itself before the loser is put back in it.
Config.ChairBreak = { Hard = 22, Launch = 38 }
-- A chair only throws up dust when its break force passes MinForce (a light slap breaks it with none).
Config.ChairDust = { MinForce = 30 }
-- A flying ragdoll that crashes into someone else (or their chair) knocks them down too: they go
-- limp, their chair breaks, and after Seconds they're put back where they were (in the chair, or on
-- the spot they were standing). Push = share of the flyer's speed passed on, plus a little lift.
Config.Collateral = {
	MinSpeed = 22, -- studs/s the flying body needs to knock someone over
	Reach = 2.2, -- studs around the flyer's torso and head that count as contact
	Push = 0.55,
	Lift = 14,
	ChairBreak = 20,
	Seconds = 3,
	ReturnSeconds = 10, -- a knocked contestant who still can't be reseated after this long cancels the match
}

Config.Choices = { "Rock", "Paper", "Scissors" }
Config.Icons = {
	Rock = "✊",
	Paper = "✋",
	Scissors = "✌️",
}


-- Pan held at one short end, sticking out past the hand along the arm.
Config.PanGrip = CFrame.new(0, -1.45, 0) * CFrame.Angles(math.rad(90), 0, 0)

return Config
