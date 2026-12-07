-- Poison Chip: the turn-based roulette trend (reference: Obsidian Rockpaper/Video Referencee).
-- A 3x3 grid of chips sits on the table in front of each player (blue for chair A, red for B).
--   1. Hide: both players secretly poison chips on the OPPONENT's grid (simultaneous, timed).
--   2. Eat: players take turns eating a chip from their OWN grid. A poisoned chip costs a heart.
--   The first player out of hearts loses; the other wins the round and swings the pan.
-- Secrecy: a grid's owner is never sent where its poison is. Everyone else (the poisoner and
-- spectators) sees skulls on the poisoned chips, like the TikTok's viewers did.
-- Player input arrives through Station:SetChoice as a cell number (1-9) while ChipInput is set.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SurfaceLayers = require(Shared.SurfaceLayers)
local Trends = require(Shared.Trends)

local FxRemote: RemoteEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Fx")

local PoisonChip = {}

local GRID = Trends.CHIP_GRID
local CELLS = GRID * GRID
local MAT_COLORS = { Color3.fromRGB(46, 140, 255), Color3.fromRGB(236, 52, 64) }
local LINE_COLORS = { Color3.fromRGB(168, 226, 96), Color3.fromRGB(255, 176, 72) }
local CHIP_COLOR = Color3.fromRGB(240, 204, 122)
local NAVY = Color3.fromRGB(28, 30, 58)

type Board = {
	Folder: Folder,
	Center: Vector3,
	Radius: number,
	Spacing: number,
	Chips: { { [number]: BasePart } }, -- [grid][cell]
	Cells: { { [number]: CFrame } },
	Hearts: { TextLabel },
}

local function part(props: { [string]: any }): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "Parent" then
			(p :: any)[k] = v
		end
	end
	p.Parent = props.Parent
	return p
end

-- Finds the tabletop under the middle of the two chairs: its surface point and a usable radius.
local function findTable(station): (Vector3, number)
	local a, b = station.Seats[1].Position, station.Seats[2].Position
	local mid = (a + b) / 2
	local params = RaycastParams.new()
	local tableModel = station.Model:FindFirstChild("Table")
	if tableModel then
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { tableModel }
	else
		params.FilterType = Enum.RaycastFilterType.Exclude
		local skip = { station.Pan, station.Model:FindFirstChild("ChairA"), station.Model:FindFirstChild("ChairB") }
		for _, c in station.Contestants or {} do
			table.insert(skip, c.Character)
		end
		params.FilterDescendantsInstances = skip
	end
	local down = Vector3.new(0, -30, 0)
	local hit = workspace:Raycast(mid + Vector3.new(0, 12, 0), down, params)
	local top = if hit then hit.Position else mid
	-- Walk outward along the chair axis and across it until the ray stops hitting the same height.
	local axis = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	axis = if axis.Magnitude > 0.01 then axis.Unit else Vector3.xAxis
	local side = axis:Cross(Vector3.yAxis)
	local function reach(dir: Vector3): number
		local last = 0.5
		for d = 0.5, 8, 0.25 do
			local h = workspace:Raycast(top + dir * d + Vector3.new(0, 2, 0), Vector3.new(0, -2.6, 0), params)
			if not h or math.abs(h.Position.Y - top.Y) > 0.25 then
				break
			end
			last = d
		end
		return last
	end
	local radius = math.min(reach(axis), reach(-axis), reach(side), reach(-side))
	return top, math.max(radius, 1.5)
end

local function heartText(hearts: number): string
	if hearts <= 0 then
		return "☠️"
	end
	return string.rep("❤️", hearts) .. string.rep("🖤", math.max(Trends.CHIP_HEARTS - hearts, 0))
end

local function buildBoard(station, contestants): Board
	local top, radius = findTable(station)
	local folder = Instance.new("Folder")
	folder.Name = "PoisonBoard"
	local a, b = station.Seats[1].Position, station.Seats[2].Position
	-- Spacing keeps both grids (each on its owner's half) inside a round tabletop.
	local spacing = math.clamp(radius * 0.26, 0.45, 1.3)
	local board: Board = {
		Folder = folder,
		Center = top,
		Radius = radius,
		Spacing = spacing,
		Chips = { {}, {} },
		Cells = { {}, {} },
		Hearts = {},
	}
	for i = 1, 2 do
		local seat = if i == 1 then a else b
		local toOwner = Vector3.new(seat.X - top.X, 0, seat.Z - top.Z)
		toOwner = if toOwner.Magnitude > 0.01 then toOwner.Unit else Vector3.zAxis
		local gridCenter = top + toOwner * (radius * 0.5)
		-- Looking from the owner's chair toward the table centre: X = across, Z = toward the owner.
		local frame = CFrame.lookAt(gridCenter, gridCenter - toOwner)
		local size = spacing * GRID + spacing * 0.2
		part({
			Name = `Mat{i}`,
			Size = Vector3.new(size, 0.04, size),
			-- Each mat and each set of lines on its own layer (SurfaceLayers), in case the grids overlap.
			CFrame = frame * CFrame.new(0, SurfaceLayers.layer(2 + i) - 0.02, 0),
			Color = MAT_COLORS[i],
			Material = Enum.Material.SmoothPlastic,
			Parent = folder,
		})
		for k = 1, GRID - 1 do
			local offset = (k - GRID / 2) * spacing
			for _, vertical in { true, false } do
				part({
					Name = "Line",
					Size = if vertical
						then Vector3.new(spacing * 0.07, 0.05, size)
						else Vector3.new(size, 0.05, spacing * 0.07),
					CFrame = frame * CFrame.new(
						if vertical then offset else 0,
						SurfaceLayers.layer(4 + i) - 0.025,
						if vertical then 0 else offset
					),
					Color = LINE_COLORS[i],
					Material = Enum.Material.SmoothPlastic,
					Parent = folder,
				})
			end
		end
		for cell = 1, CELLS do
			local row = math.floor((cell - 1) / GRID)
			local col = (cell - 1) % GRID
			local cf = frame * CFrame.new((col - (GRID - 1) / 2) * spacing, 0.04, (row - (GRID - 1) / 2) * spacing)
			board.Cells[i][cell] = cf
			-- A Pringle-ish chip: a flattened oval, slightly tilted so each one looks hand-placed.
			local chip = part({
				Name = "Chip",
				Size = Vector3.new(spacing * 0.62, spacing * 0.16, spacing * 0.78),
				CFrame = cf * CFrame.new(0, spacing * 0.09, 0) * CFrame.Angles(
					math.rad(math.random(-8, 8)),
					math.rad(math.random(-25, 25)),
					math.rad(math.random(-6, 6))
				),
				Color = CHIP_COLOR,
				Material = Enum.Material.Sand,
				CanQuery = true, -- the client raycasts to pick chips
				Parent = folder,
			})
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = chip
			chip:SetAttribute("Grid", i)
			chip:SetAttribute("Cell", cell)
			board.Chips[i][cell] = chip
		end
		-- Name + hearts sign hovering next to each grid.
		local anchor = part({
			Name = `HeartAnchor{i}`,
			Size = Vector3.new(0.2, 0.2, 0.2),
			-- Beside the grid on the owner's right, so the two signs end up on opposite sides of the table.
			CFrame = frame * CFrame.new(size * 0.5 + spacing * 0.7, spacing * 1.2, 0),
			Transparency = 1,
			Parent = folder,
		})
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(150, 58)
		gui.LightInfluence = 0
		gui.MaxDistance = 60
		gui.Adornee = anchor
		gui.Parent = anchor
		local name = Instance.new("TextLabel")
		name.Size = UDim2.fromScale(1, 0.4)
		name.BackgroundTransparency = 1
		name.TextScaled = true
		name.FontFace = Font.fromEnum(Enum.Font.FredokaOne)
		name.TextColor3 = Color3.new(1, 1, 1)
		name.Text = contestants[i].Name
		name.Parent = gui
		local s1 = Instance.new("UIStroke")
		s1.Thickness = 2
		s1.Color = NAVY
		s1.Parent = name
		local hearts = Instance.new("TextLabel")
		hearts.Size = UDim2.fromScale(1, 0.6)
		hearts.Position = UDim2.fromScale(0, 0.4)
		hearts.BackgroundTransparency = 1
		hearts.TextScaled = true
		hearts.FontFace = Font.fromEnum(Enum.Font.FredokaOne)
		hearts.Text = heartText(Trends.CHIP_HEARTS)
		hearts.Parent = gui
		board.Hearts[i] = hearts
	end
	folder.Parent = station.Model
	return board
end

local function remaining(board: Board, grid: number): { number }
	local list = {}
	for cell = 1, CELLS do
		if board.Chips[grid][cell] then
			table.insert(list, cell)
		end
	end
	return list
end

-- Skulls the given player is allowed to see: never their own grid's poison while they're playing it.
local function visiblePoison(player: Player, contestants, poison): { { number } }
	local list = {}
	for grid = 1, 2 do
		if contestants[grid].Player ~= player then
			for cell in poison[grid] do
				table.insert(list, { grid, cell })
			end
		end
	end
	return list
end

-- Runs the whole game. Returns 1 or 2 (the winner's index) and both players' hearts, or nil if the
-- match was aborted.
function PoisonChip.run(station, contestants): (number?, { number })
	local hearts = { Trends.CHIP_HEARTS, Trends.CHIP_HEARTS }
	local board = buildBoard(station, contestants)
	-- poison[grid][cell] = true. Contestant i poisons grid 3 - i.
	local poison: { { [number]: boolean } } = { {}, {} }
	local phase = "hide"
	local eater = 0
	local eaten: number? = nil

	local function sendState(extra: { [string]: any })
		for i, c in contestants do
			local msg = {
				board = board.Folder,
				center = board.Center,
				radius = board.Radius,
				me = i,
				hearts = { hearts[i], hearts[3 - i] },
			}
			for k, v in extra do
				msg[k] = v
			end
			station:Send(c, "Chip", msg)
		end
	end

	local function updateHearts()
		for i = 1, 2 do
			board.Hearts[i].Text = heartText(hearts[i])
		end
		station:SetBoard(
			"☠️ POISON CHIP",
			`{contestants[1].Name} {heartText(hearts[1])}   {heartText(hearts[2])} {contestants[2].Name}`
		)
	end

	local function hide(i: number, cell: number): boolean
		local grid = 3 - i
		local mine = poison[grid]
		local count = 0
		for _ in mine do
			count += 1
		end
		if count >= Trends.CHIP_POISONS or mine[cell] or not board.Chips[grid][cell] then
			return false
		end
		mine[cell] = true
		local c = contestants[i]
		local picked = {}
		for k in mine do
			table.insert(picked, k)
		end
		station:Send(c, "Chip", { phase = "picked", grid = grid, picked = picked })
		return true
	end

	station.ChipInput = function(c, value)
		if type(value) ~= "number" or value ~= value then
			return
		end
		local cell = math.floor(value)
		if cell < 1 or cell > CELLS then
			return
		end
		local i = table.find(contestants, c)
		if not i then
			return
		end
		if phase == "hide" then
			hide(i, cell)
		elseif phase == "eat" and i == eater and eaten == nil and board.Chips[i][cell] then
			eaten = cell
		end
	end

	local ok, result = pcall(function(): number?
		updateHearts()

		-- 1. Hide --------------------------------------------------------------------------
		-- No emoji bubbles in this trend: up close over the table they cover the board. "Rest" clears
		-- the roulette's 🎰 bubble left over from the spin.
		FxRemote:FireAllClients("Rest", station:Characters())
		sendState({ phase = "hide", seconds = Trends.CHIP_HIDE_SECONDS, need = Trends.CHIP_POISONS })
		for i, c in contestants do
			if not c.Player then
				local cells = remaining(board, 3 - i)
				for n = 1, Trends.CHIP_POISONS do
					local cell = table.remove(cells, math.random(1, #cells))
					task.delay(0.8 + n * (0.6 + math.random() * 1.2), function()
						if phase == "hide" then
							hide(i, cell)
						end
					end)
				end
			end
		end
		local deadline = station:Now() + Trends.CHIP_HIDE_SECONDS
		while station:Now() < deadline do
			local done = true
			for grid = 1, 2 do
				local count = 0
				for _ in poison[grid] do
					count += 1
				end
				if count < Trends.CHIP_POISONS then
					done = false
				end
			end
			if done then
				break
			end
			if not station:Wait(0.05) then
				return nil
			end
		end
		-- Anyone too slow gets random poison.
		for i = 1, 2 do
			local cells = remaining(board, 3 - i)
			while true do
				local count = 0
				for _ in poison[3 - i] do
					count += 1
				end
				if count >= Trends.CHIP_POISONS then
					break
				end
				hide(i, table.remove(cells, math.random(1, #cells)))
			end
		end
		phase = "wait"
		-- Spectators (and each poisoner, for the grid they poisoned) now see the skulls.
		for _, player in Players:GetPlayers() do
			FxRemote:FireClient(player, "ChipPoison", board.Folder, visiblePoison(player, contestants, poison))
		end
		if not station:Wait(0.6) then
			return nil
		end

		-- 2. Eat ---------------------------------------------------------------------------
		local turn = math.random(1, 2)
		while true do
			local c = contestants[turn]
			eater = turn
			eaten = nil
			phase = "eat"
			station:SetBoard(
				"☠️ POISON CHIP",
				`{c.Name}'s bite...  {heartText(hearts[1])} - {heartText(hearts[2])}`
			)
			sendState({ phase = "turn", eater = turn, seconds = Trends.CHIP_TURN_SECONDS })
			local botAt = if c.Player
				then nil
				else station:Now()
					+ Trends.CHIP_BOT_THINK.Min
					+ math.random() * (Trends.CHIP_BOT_THINK.Max - Trends.CHIP_BOT_THINK.Min)
			local turnEnd = station:Now() + Trends.CHIP_TURN_SECONDS
			while eaten == nil and station:Now() < turnEnd do
				if botAt and station:Now() >= botAt then
					local cells = remaining(board, turn)
					eaten = cells[math.random(1, #cells)]
				end
				if not station:Wait(0.05) then
					return nil
				end
			end
			phase = "wait"
			local cell = eaten
			if cell == nil then
				local cells = remaining(board, turn)
				cell = cells[math.random(1, #cells)]
			end
			local chip = board.Chips[turn][cell :: number]
			board.Chips[turn][cell :: number] = nil
			local poisoned = poison[turn][cell :: number] == true
			FxRemote:FireAllClients("ChipEat", c.Character, chip.CFrame, chip.Size, poisoned)
			chip:Destroy()
			if not station:Wait(0.5) then
				return nil
			end
			if poisoned then
				hearts[turn] -= 1
				-- The chip spot shows a skull for everyone now that it's been found.
				local mark = part({
					Name = "Found",
					Size = Vector3.new(0.2, 0.2, 0.2),
					CFrame = board.Cells[turn][cell :: number] * CFrame.new(0, 0.6, 0),
					Transparency = 1,
					Parent = board.Folder,
				})
				local gui = Instance.new("BillboardGui")
				gui.Size = UDim2.fromScale(board.Spacing * 0.9, board.Spacing * 0.9)
				gui.LightInfluence = 0
				gui.Adornee = mark
				gui.Parent = mark
				local skull = Instance.new("TextLabel")
				skull.Size = UDim2.fromScale(1, 1)
				skull.BackgroundTransparency = 1
				skull.TextScaled = true
				skull.Text = "☠️"
				skull.Parent = gui
			end
			updateHearts()
			sendState({ phase = "ate", eater = turn, poisoned = poisoned })
			if not station:Wait(if poisoned then 1.3 else 0.7) then
				return nil
			end
			if hearts[turn] <= 0 then
				return 3 - turn
			end
			turn = 3 - turn
		end
	end)

	station.ChipInput = nil
	phase = "done"
	sendState({ phase = "done" })
	board.Folder:Destroy()
	if not ok then
		error(result, 0)
	end
	return result, hearts
end

return PoisonChip
