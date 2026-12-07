-- Client entry point for RockPaperScissors.
require(script.Mute).start() -- first, so a test mute silences everything from the start
local MatchFx = require(script.MatchFx)
local MatchUI = require(script.MatchUI)

MatchFx.start()
MatchUI.start()
require(script.HitMoment).start()
require(script.AimPicker).start()
require(script.GoreFx).start()
require(script.BreakSfx).start()
require(script.ImpactFrame).start()
require(script.DestructionFx).start()
require(script.WallImpactFx).start()
require(script.TrendActs).start()
require(script.PoisonChip).start()
require(script.FinalCutscene).start()
require(script.InviteButton).start()
require(script.DevPanel).start()
