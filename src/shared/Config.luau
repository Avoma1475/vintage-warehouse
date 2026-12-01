-- Shared tuning values for RockPaperScissors.
local Config = {}

Config.HitsToWin = 3

-- Seconds a lone player waits before a bot sits down across from them.
Config.NpcWaitSeconds = 6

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
