--!nocheck
-- The repo's no-Z-fighting check: every check in tools/zfight, in one command. Run from the repo root:
--
--   lune run tools/zfight/check            code lint + SurfaceLayers tests + map scan
--   lune run tools/zfight/check --quick    skip the map scan (about 90s); the pre-commit hook does
--                                          this when no map/ file is staged
--
-- Exits 1 if any check fails. Runs in the pre-commit hook (.githooks/pre-commit) and on GitHub
-- (.github/workflows/zfight.yml).
local process = require("@lune/process")

local quick = table.find(process.args, "--quick") ~= nil
local checks = { "tools/zfight/check-src", "tools/zfight/test-layers" }
if not quick then
	table.insert(checks, "tools/zfight/scan-map")
end

local failed = {}
for _, script in checks do
	print(`== {script}`)
	local result = process.exec("lune", { "run", script }, { stdio = "inherit" })
	if not result.ok then
		table.insert(failed, script)
	end
end

if #failed > 0 then
	print(`\nZ-fighting check FAILED: {table.concat(failed, ", ")}`)
	print("Rule: no two visible faces may overlap in the same plane (see CLAUDE.md).")
	print("Flat marks in code: SurfaceLayers. Map: lune run tools/zfight/scan-map --fix, then re-check.")
	process.exit(1)
end
print("\nZ-fighting check passed")
