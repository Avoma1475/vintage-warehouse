-- What's around a spot, so destruction can fit its setting: is it indoors (a ceiling overhead), where
-- the floor and ceiling are, which way the wind blows there, how dark it is, and what the floor looks
-- like. A handful of raycasts against the map; cheap enough to run once per break.
local Lighting = game:GetService("Lighting")

local Surroundings = {}

export type Context = {
	Indoor: boolean,
	Floor: number?, -- world Y of the floor below, if any within reach
	FloorColor: Color3?,
	Ceiling: number?, -- world Y of the ceiling above (indoors)
	Wind: Vector3, -- studs/s drift for dust (none indoors)
	Dark: number, -- 0 = bright daylight outside, 1 = dark room / night
}

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include

local CEILING_REACH = 28 -- a roof further up than this doesn't make it feel indoors
local FLOOR_REACH = 14

function Surroundings.at(at: Vector3): Context
	local map = workspace:FindFirstChild("Map")
	local floorY, floorColor, ceilingY = nil, nil, nil
	if map then
		params.FilterDescendantsInstances = { map, workspace.Terrain }
		local down = workspace:Raycast(at + Vector3.yAxis * 0.5, Vector3.yAxis * -FLOOR_REACH, params)
		if down then
			floorY = down.Position.Y
			if down.Instance:IsA("BasePart") and down.Instance ~= workspace.Terrain then
				floorColor = down.Instance.Color
			else
				local ok, color = pcall(workspace.Terrain.GetMaterialColor, workspace.Terrain, down.Material)
				floorColor = if ok then color else nil
			end
		end
		local up = workspace:Raycast(at + Vector3.yAxis * 0.5, Vector3.yAxis * CEILING_REACH, params)
		if up then
			ceilingY = up.Position.Y
		end
	end
	local indoor = ceilingY ~= nil
	-- Daylight: 1 at noon, 0 at night (with a soft dawn/dusk).
	local clock = Lighting.ClockTime
	local daylight = math.clamp(1 - math.abs(clock - 12) / 6.5, 0, 1)
	local dark = math.clamp((if indoor then 0.6 else 0) + (1 - daylight) * 0.7, 0, 1)
	local wind = workspace.GlobalWind
	if wind.Magnitude < 0.5 then
		wind = Vector3.new(2.5, 0, 1.5) -- a light breeze outside even if the map sets none
	end
	return {
		Indoor = indoor,
		Floor = floorY,
		FloorColor = floorColor,
		Ceiling = ceilingY,
		Wind = if indoor then Vector3.zero else wind * 0.35,
		Dark = dark,
	}
end

return Surroundings
