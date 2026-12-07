-- The match's own clock: os.clock() that stands still while the match is paused (a player got
-- knocked out of their chair by another table's flying body). Every timer the player can see or race
-- against (trend panels, the RPS countdown, Poison Chip turns) reads this instead of os.clock(),
-- so pausing freezes them all and resuming picks up exactly where they were. The server sends
-- "Pause"/"Resume" over the Match remote; MatchUI calls pause()/resume().

local MatchClock = {}

local pausedTotal = 0
local pausedAt: number? = nil

function MatchClock.now(): number
	local now = os.clock()
	return now - pausedTotal - (if pausedAt then now - pausedAt else 0)
end

function MatchClock.paused(): boolean
	return pausedAt ~= nil
end

function MatchClock.pause()
	if not pausedAt then
		pausedAt = os.clock()
	end
end

function MatchClock.resume()
	if pausedAt then
		pausedTotal += os.clock() - pausedAt
		pausedAt = nil
	end
end

-- task.wait that doesn't count paused time.
function MatchClock.wait(seconds: number)
	local target = MatchClock.now() + seconds
	repeat
		task.wait()
	until MatchClock.now() >= target
end

return MatchClock
