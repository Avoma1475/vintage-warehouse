-- Rock paper scissors rules.
local Config = require(script.Parent.Config)

local RPS = {}

local BEATS = {
	Rock = "Scissors",
	Paper = "Rock",
	Scissors = "Paper",
}

function RPS.isChoice(value: any): boolean
	return type(value) == "string" and BEATS[value] ~= nil
end

-- 0 = tie, 1 = a wins, 2 = b wins.
function RPS.compare(a: string, b: string): number
	if a == b then
		return 0
	elseif BEATS[a] == b then
		return 1
	end
	return 2
end

function RPS.random(): string
	return Config.Choices[math.random(1, #Config.Choices)]
end

return RPS
