--!nocheck
-- Tests for src/shared/SurfaceLayers.luau (stacking rules). Run from the repo root:
--   lune run tools/zfight/test-layers
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local env = setmetatable({ Vector3 = roblox.Vector3, Enum = roblox.Enum, Color3 = roblox.Color3 }, { __index = _G })
local SL = luau.load(fs.readFile("src/shared/SurfaceLayers.luau"), { environment = env })()
local V3 = roblox.Vector3
local up = V3.yAxis
local ok, fails = 0, 0
local function check(name, cond) if cond then ok += 1 else fails += 1; print("FAIL " .. name) end end
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- 1. newest on top
local a = SL.reserve(V3.new(0, 0, 0), up, 1, {})
local b = SL.reserve(V3.new(0.5, 0, 0), up, 1, {})
check("first at base", near(a.Top, SL.BASE))
check("second above", near(b.Top, SL.BASE + SL.STEP))
-- not overlapping -> base
local c = SL.reserve(V3.new(10, 0, 0), up, 1, {})
check("apart stays low", near(c.Top, SL.BASE))
-- 2. same group same untextured look shares
local g = SL.group()
local look = SL.look(roblox.Color3.new(1, 0, 0), roblox.Enum.Material.SmoothPlastic)
local s1 = SL.reserve(V3.new(20, 0, 0), up, SL.strip(V3.xAxis, 2, 0.1), { Group = g, Look = look })
local s2 = SL.reserve(V3.new(21, 0, 0), up, SL.strip(V3.xAxis, 2, 0.1), { Group = g, Look = look })
check("same look shares", near(s1.Top, s2.Top))
-- 3. textured look never shares
check("textured look nil", SL.look(roblox.Color3.new(1, 0, 0), roblox.Enum.Material.Ground) == nil)
-- 4. chain of different looks stays bounded (drag line)
local g2 = SL.group()
local maxTop = 0
for i = 0, 40 do
  local s = SL.reserve(V3.new(40 + i * 0.8, 0, 0), up, SL.strip(V3.xAxis, 1.15, 2.5), { Group = g2, Top = 0.1 })
  local f = SL.reserve(V3.new(40 + i * 0.8, 0, 0), up, SL.strip(V3.xAxis, 1.15, 1), { Group = g2, Top = 0.105 })
  maxTop = math.max(maxTop, s.Top, f.Top)
end
check("chain bounded (" .. maxTop .. ")", maxTop <= 0.1 + 4 * SL.STEP + 1e-6)
-- 5. strips side by side that don't touch don't stack
local p1 = SL.reserve(V3.new(0, 0, 50), up, SL.strip(V3.xAxis, 4, 0.2), {})
local p2 = SL.reserve(V3.new(0, 0, 50.5), up, SL.strip(V3.xAxis, 4, 0.2), {})
check("parallel strips independent", near(p1.Top, p2.Top))
-- 6. cap clears old marks
local tops = {}
for i = 1, 20 do tops[i] = SL.reserve(V3.new(0, 0, 80), up, 1, {}).Top end
check("pile capped (" .. tops[20] .. ")", tops[20] <= SL.BASE + SL.MAX_RISE + 1e-6)
-- 7. wall vs floor independent; different surface height compared in one frame
local w = SL.reserve(V3.new(0, 0, 120), V3.xAxis, 1, {})
check("wall independent of floor", near(w.Top, SL.BASE))
local lo = SL.reserve(V3.new(0, 0, 150), up, 1, { Top = 0.05 })
local hi = SL.reserve(V3.new(0, 0.3, 150), up, 1, {})
check("raised surface already clear", near(hi.Top, SL.BASE))
local lo2 = SL.reserve(V3.new(0, 0.02, 150), up, 1, {})
check("slightly raised surface stacks in one frame", near(lo2.Top, 0.05 + SL.STEP - 0.02))
print(ok .. " passed, " .. fails .. " failed")
if fails > 0 then
	require("@lune/process").exit(1)
end
