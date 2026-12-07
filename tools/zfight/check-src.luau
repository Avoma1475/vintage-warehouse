--!nocheck
-- Flags code that places something a hand-picked hair's breadth off a surface: the pattern that
-- causes Z-fighting (two marks picking the same tiny lift, or a lift too small to beat the surface).
-- Flat marks must take their height from src/shared/SurfaceLayers.luau instead.
--
--   lune run tools/zfight/check-src     exits 1 if anything is flagged
--
-- A line that really isn't a mark (a direction nudge, a 3D prop's anchor) can carry a
-- `zfight-ok: <why>` comment.
local fs = require("@lune/fs")
local process = require("@lune/process")

local PATTERNS = {
	-- n * 0.03, normal * (0.02 + ...), hit.Normal * 0.05
	{ "%f[%w_]n%s*%*%s*%(?%s*0%.0%d", "offset along a surface normal under 0.1 studs" },
	{ "[Nn]ormal%s*%*%s*%(?%s*0%.0%d", "offset along a surface normal under 0.1 studs" },
	{ "UpVector%s*%*%s*%(?%s*0%.0%d", "offset along UpVector under 0.1 studs" },
	{ "yAxis%s*%*%s*%(?%s*0%.0%d", "offset along yAxis under 0.1 studs" },
	-- CFrame.new(x, 0.02, z): a tiny lift in a part's frame
	{ "CFrame%.new%(%s*[^,()]+,%s*0%.0%d+%s*,", "CFrame.new with a Y lift under 0.1 studs" },
}

local SKIP = { ["src/shared/SurfaceLayers.luau"] = true }

local found = 0
local function scan(path: string)
	if SKIP[path] then
		return
	end
	local n = 0
	for line in (fs.readFile(path) .. "\n"):gmatch("([^\n]*)\n") do
		n += 1
		if line:find("zfight-ok", 1, true) then
			continue
		end
		local code = line:gsub("%-%-.*$", "")
		for _, pattern in PATTERNS do
			if code:find(pattern[1]) then
				found += 1
				print(`{path}:{n}: {pattern[2]}: {line:gsub("^%s+", "")}`)
				break
			end
		end
	end
end

local function walk(dir: string)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif name:match("%.luau?$") then
			scan(path)
		end
	end
end
walk("src")

if found > 0 then
	print(`\n{found} line(s): take flat marks' heights from SurfaceLayers (reserve/offset, or layer() for`)
	print("static builds), or mark a line that isn't a mark with `zfight-ok: <why>`.")
	process.exit(1)
end
print("check-src: no hand-picked surface lifts")
