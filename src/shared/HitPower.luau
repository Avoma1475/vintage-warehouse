-- Power meter maths shared by server and client: the bouncing needle and the four hit tiers.
--   0-20 %  WHIFF   the swing misses (no point)
--   20-50 % HIT     normal pan to the head
--   50-75 % HARD    crumples them out of the chair (ragdoll in place)
--   75 %+   LAUNCH  sends them flying (ragdoll + launch)
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local HitPower = {}

export type Tier = { Id: string, Min: number, Label: string, Word: string, Color: Color3 }

-- Highest first so tier() can return the first match.
HitPower.Tiers = {
	{ Id = "Launch", Min = 0.75, Label = "LAUNCH", Word = "LAUNCH!!", Color = Color3.fromRGB(255, 206, 64) },
	{ Id = "Hard", Min = 0.5, Label = "HARD", Word = "HARD!", Color = Color3.fromRGB(255, 132, 44) },
	{ Id = "Normal", Min = 0.2, Label = "HIT", Word = "HIT", Color = Color3.fromRGB(72, 170, 255) },
	{ Id = "Bad", Min = 0, Label = "WHIFF", Word = "WHIFF...", Color = Color3.fromRGB(255, 84, 104) },
} :: { Tier }

HitPower.ById = {} :: { [string]: Tier }
for _, tier in HitPower.Tiers do
	HitPower.ById[tier.Id] = tier
end

function HitPower.tier(power: number): Tier
	for _, tier in HitPower.Tiers do
		if power >= tier.Min then
			return tier
		end
	end
	return HitPower.Tiers[#HitPower.Tiers]
end

-- Needle height (0-1) `t` seconds after the meter opens. It bounces bottom -> top -> bottom.
-- The curve makes it race through the top, so LAUNCH takes real timing.
function HitPower.needle(t: number): number
	local phase = (t / Config.Meter.Period) % 1
	local tri = if phase < 0.5 then phase * 2 else 2 - phase * 2
	return tri ^ Config.Meter.Curve
end

-- What a bot "taps": mostly decent, sometimes great, sometimes a whiff.
function HitPower.bot(): number
	local r = math.random()
	if r < 0.15 then
		return 0.04 + math.random() * 0.14
	elseif r < 0.5 then
		return 0.22 + math.random() * 0.26
	elseif r < 0.8 then
		return 0.52 + math.random() * 0.22
	end
	return 0.77 + math.random() * 0.23
end

return HitPower
