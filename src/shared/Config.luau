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
	Hard = { Windup = 0.62, Swing = 0.09, HitStop = 0.1, Ragdoll = 2.3, After = 0.5 },
	Launch = { Windup = 0.78, Swing = 0.08, HitStop = 0.13, Ragdoll = 3.0, After = 0.5 },
}
-- Launch speed (studs/s): Min at 75 % power, Max at 100 %.
Config.LaunchSpeed = { MinOut = 48, MaxOut = 78, MinUp = 62, MaxUp = 88 }

-- How far the loser swivels away in their chair (degrees).
Config.TurnDegrees = 165

Config.Choices = { "Rock", "Paper", "Scissors" }
Config.Icons = {
	Rock = "✊",
	Paper = "✋",
	Scissors = "✌️",
}

-- Pan held at one short end, sticking out past the hand along the arm.
Config.PanGrip = CFrame.new(0, -1.45, 0) * CFrame.Angles(math.rad(90), 0, 0)

return Config
