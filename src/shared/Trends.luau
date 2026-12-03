-- The trends on the roulette and the rules for each one. Every trend is a short 1v1 minigame whose
-- result is a single score per player; the server compares scores, the winner swings the pan.
--   RPS        choice string        (classic rules)
--   BottleFlip miss distance 0..1   lower wins  (0 = dead centre of the meter)
--   Dance      rhythm score         higher wins (arrows scroll up; points per hit by timing)
--   BeatDrop   reaction seconds     lower wins  (FALSE_START / NO_TAP are sentinels)
--   Clap       clap count           higher wins
--   PoisonChip hearts left          higher wins (turn-based; run by Server/PoisonChip, not a single submit)
local Config = require(script.Parent.Config)
local RPS = require(script.Parent.RPS)

local Trends = {}

export type Trend = {
	Id: string,
	Name: string,
	Emoji: string,
	Hint: string,
	Color: Color3,
}

Trends.List = {
	{
		Id = "RPS",
		Name = "Rock Paper Scissors",
		Emoji = "✊",
		Hint = "Pick your throw!",
		Color = Color3.fromRGB(64, 156, 255),
	},
	{
		Id = "BottleFlip",
		Name = "Bottle Flip",
		Emoji = "🍾",
		Hint = "Stop the bottle in the green!",
		Color = Color3.fromRGB(88, 214, 100),
	},
	{
		Id = "Dance",
		Name = "Dance Challenge",
		Emoji = "💃",
		Hint = "Hit each arrow as it reaches the top!",
		Color = Color3.fromRGB(254, 44, 85),
	},
	{
		Id = "BeatDrop",
		Name = "Beat Drop",
		Emoji = "🎧",
		Hint = "Tap the moment the beat drops!",
		Color = Color3.fromRGB(150, 96, 255),
	},
	{
		Id = "Clap",
		Name = "Speed Clap",
		Emoji = "👏",
		Hint = "Mash to clap as fast as you can!",
		Color = Color3.fromRGB(255, 196, 54),
	},
	{
		Id = "PoisonChip",
		Name = "Poison Chip",
		Emoji = "☠️",
		Hint = "Don't eat the poison!",
		Color = Color3.fromRGB(124, 214, 72),
	},
} :: { Trend }

local byId: { [string]: Trend } = {}
for _, trend in Trends.List do
	byId[trend.Id] = trend
end

-- Tuning
Trends.LAND = 0.12 -- BottleFlip: miss distance that still lands the bottle (the green zone)
Trends.GOOD = 0.4 -- BottleFlip: yellow zone
Trends.FLIP_SECONDS = 5
-- Dance: a short rhythm chart. Lanes are Left, Down, Up, Right.
Trends.DANCE_LANES = { "Left", "Down", "Up", "Right" }
Trends.DANCE_LEAD_IN = 1.2 -- seconds before the first arrow reaches the targets
Trends.DANCE_SONG = 6.5 -- seconds of arrows
Trends.DANCE_STEP = 0.25 -- eighth notes at 120 BPM
Trends.DANCE_TAIL = 0.8 -- seconds after the last arrow before the round ends
-- Timing windows (seconds off the beat, either side) and their points, best first.
Trends.DANCE_JUDGE = {
	{ Window = 0.045, Name = "PERFECT!", Points = 350 },
	{ Window = 0.09, Name = "GREAT", Points = 200 },
	{ Window = 0.135, Name = "GOOD", Points = 100 },
	{ Window = 0.18, Name = "OK", Points = 50 },
}
Trends.DANCE_MISS_WINDOW = 0.18
Trends.DROP_WINDOW = 2 -- seconds after the drop you still have to tap
Trends.FALSE_START = 9
Trends.NO_TAP = 5
Trends.CLAP_SECONDS = 5
Trends.CLAP_MAX_RATE = 16 -- claps per second a human can't beat; anything above is clamped
-- Poison Chip (from the TikTok "Poison Chip Challenge"): each player has a 3x3 grid of chips. Both
-- secretly poison chips on the OTHER player's grid, then take turns eating from their OWN grid.
-- Eating a poisoned chip costs a heart; the first to run out of hearts loses.
Trends.CHIP_GRID = 3
Trends.CHIP_POISONS = 2
Trends.CHIP_HEARTS = 2
Trends.CHIP_HIDE_SECONDS = 10
Trends.CHIP_TURN_SECONDS = 6
Trends.CHIP_BOT_THINK = { Min = 0.8, Max = 1.8 }

function Trends.get(id: string): Trend
	return byId[id]
end

-- Random trend, never the same one twice in a row.
function Trends.pick(lastId: string?): Trend
	local pool = {}
	for _, trend in Trends.List do
		if trend.Id ~= lastId then
			table.insert(pool, trend)
		end
	end
	return pool[math.random(1, #pool)]
end

-- Per-round data the server generates and sends to both players so they play the same round.
function Trends.setup(id: string): { [string]: any }
	if id == "BottleFlip" then
		return { speed = 0.9 + math.random() * 0.5 } -- meter sweeps per second
	elseif id == "Dance" then
		-- Chart: { time, lane } on the eighth-note grid. Busier toward the end; never the same lane
		-- twice on back-to-back eighths so it stays playable on one hand.
		local notes = {}
		local lastLane, lastTime = 0, -1
		local t = Trends.DANCE_LEAD_IN
		while t < Trends.DANCE_LEAD_IN + Trends.DANCE_SONG do
			local onBeat = (t - Trends.DANCE_LEAD_IN) % 0.5 < 0.01
			local progress = (t - Trends.DANCE_LEAD_IN) / Trends.DANCE_SONG
			local chance = if onBeat then 0.85 else 0.25 + 0.35 * progress
			if math.random() < chance then
				local lane = math.random(1, 4)
				if lane == lastLane and t - lastTime < 0.3 then
					lane = lane % 4 + 1
				end
				table.insert(notes, { t, lane })
				lastLane, lastTime = lane, t
			end
			t += Trends.DANCE_STEP
		end
		return { notes = notes }
	elseif id == "BeatDrop" then
		return { drop = 1.6 + math.random() * 2.4 }
	end
	return {}
end

-- How long players get (seconds) before the round is scored.
function Trends.seconds(id: string, data: { [string]: any }): number
	if id == "RPS" then
		return Config.BeatSeconds * 4
	elseif id == "BottleFlip" then
		return Trends.FLIP_SECONDS
	elseif id == "Dance" then
		local last = data.notes[#data.notes]
		return (if last then last[1] else Trends.DANCE_LEAD_IN) + Trends.DANCE_TAIL
	elseif id == "BeatDrop" then
		return data.drop + Trends.DROP_WINDOW
	elseif id == "PoisonChip" then
		return Trends.CHIP_HIDE_SECONDS -- only the hide phase; the eating turns are timed one by one
	end
	return Trends.CLAP_SECONDS
end

-- Score for a player who never submitted.
function Trends.worst(id: string): any
	if id == "RPS" then
		return RPS.random()
	elseif id == "BottleFlip" then
		return 1
	elseif id == "BeatDrop" then
		return Trends.NO_TAP
	end
	return 0
end

-- Bots are decent but beatable.
function Trends.bot(id: string, data: { [string]: any }): any
	if id == "RPS" then
		return RPS.random()
	elseif id == "BottleFlip" then
		return 0.04 + math.random() ^ 0.8 * 0.5
	elseif id == "Dance" then
		-- Rolls a judgement per arrow; lands around 55-60 % of a perfect score.
		local score = 0
		for _ in data.notes do
			local roll = math.random()
			if roll < 0.32 then
				score += Trends.DANCE_JUDGE[1].Points
			elseif roll < 0.62 then
				score += Trends.DANCE_JUDGE[2].Points
			elseif roll < 0.78 then
				score += Trends.DANCE_JUDGE[3].Points
			elseif roll < 0.86 then
				score += Trends.DANCE_JUDGE[4].Points
			end
		end
		return score
	elseif id == "BeatDrop" then
		if math.random() < 0.1 then
			return Trends.FALSE_START
		end
		return 0.24 + math.random() * 0.3
	end
	return math.random(30, 60)
end

-- When (seconds into the round) a bot visibly performs its score, for trends with a visible moment;
-- nil means the bot just has its score (dancing and clapping are shown the whole time anyway).
function Trends.botActTime(id: string, score: any, data: { [string]: any }): number?
	if id == "BottleFlip" then
		return 1 + math.random() * 2.8
	elseif id == "BeatDrop" then
		if score >= Trends.FALSE_START then
			return 0.4 + math.random() * data.drop * 0.7
		end
		return data.drop + score
	end
	return nil
end

-- Validates a client submission. `elapsed` is server time since the round started.
function Trends.sanitize(id: string, value: any, data: { [string]: any }, elapsed: number): any
	if id == "RPS" then
		return if RPS.isChoice(value) then value else nil
	end
	if type(value) ~= "number" or value ~= value then
		return nil
	end
	if id == "BottleFlip" then
		return math.clamp(value, 0, 1)
	elseif id == "Dance" then
		return math.clamp(math.floor(value), 0, #data.notes * Trends.DANCE_JUDGE[1].Points)
	elseif id == "BeatDrop" then
		-- A real tap after the drop can't reach the server before the drop time has passed.
		if value >= Trends.FALSE_START or elapsed < data.drop - 0.25 then
			return Trends.FALSE_START
		end
		return math.clamp(value, 0.12, Trends.NO_TAP)
	elseif id == "Clap" then
		return math.clamp(math.floor(value), 0, Trends.CLAP_SECONDS * Trends.CLAP_MAX_RATE)
	end
	return nil
end

-- 0 = tie, 1 = a wins, 2 = b wins.
function Trends.resolve(id: string, a: any, b: any): number
	if id == "RPS" then
		return RPS.compare(a, b)
	end
	if a == b then
		return 0
	end
	local higherWins = id == "Clap" or id == "Dance" or id == "PoisonChip"
	if (a > b) == higherWins then
		return 1
	end
	return 2
end

-- Short label for a score ("0.31s", "42👏", "EARLY!").
function Trends.format(id: string, score: any): string
	if id == "RPS" then
		return Config.Icons[score] or "?"
	elseif id == "BottleFlip" then
		return `{100 - math.floor(score * 100 + 0.5)}%`
	elseif id == "Dance" then
		return `{score}`
	elseif id == "BeatDrop" then
		if score >= Trends.FALSE_START then
			return "EARLY!"
		elseif score >= Trends.NO_TAP then
			return "MISS"
		end
		return `{math.floor(score * 1000 + 0.5)}ms`
	elseif id == "PoisonChip" then
		return if score <= 0 then "☠️" else string.rep("❤️", score)
	end
	return `{score}👏`
end

-- What a player's reveal card / head bubble shows. Color is a key into the client Style.Colors.
function Trends.display(id: string, score: any, outcome: string): { Text: string, Color: string }
	if id == "RPS" then
		return { Text = Trends.format(id, score), Color = score }
	end
	return { Text = Trends.format(id, score), Color = outcome }
end

return Trends
