-- Bright, playful look shared by every screen and world UI: chunky "3D" cards with a darker base,
-- glossy faces, thick navy outlines and bouncy fonts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Oklab = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Oklab"))

local Style = {}

Style.Navy = Color3.fromRGB(28, 30, 58)
Style.White = Color3.fromRGB(255, 255, 255)
Style.Colors = {
	Rock = Color3.fromRGB(255, 94, 87),
	Paper = Color3.fromRGB(64, 156, 255),
	Scissors = Color3.fromRGB(255, 196, 54),
	Win = Color3.fromRGB(88, 214, 100),
	Lose = Color3.fromRGB(255, 84, 92),
	Tie = Color3.fromRGB(255, 196, 54),
	You = Color3.fromRGB(64, 156, 255),
	Them = Color3.fromRGB(255, 94, 87),
	VS = Color3.fromRGB(150, 96, 255),
	Gold = Color3.fromRGB(255, 206, 64),
	Card = Color3.fromRGB(255, 255, 255),
}
Style.Title = Font.fromEnum(Enum.Font.LuckiestGuy)
Style.Body = Font.fromEnum(Enum.Font.FredokaOne)

function Style.darker(color: Color3, amount: number): Color3
	return Oklab.lerp(color, Color3.new(0, 0, 0), amount)
end

function Style.lighter(color: Color3, amount: number): Color3
	return Oklab.lerp(color, Color3.new(1, 1, 1), amount)
end

function Style.new(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent = nil
	for k, v in props or {} do
		if k == "Parent" then
			parent = v
		else
			(inst :: any)[k] = v
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Style.corner(radius: number?): UICorner
	return Style.new("UICorner", { CornerRadius = if radius then UDim.new(0, radius) else UDim.new(1, 0) })
end

function Style.stroke(thickness: number?, color: Color3?, border: boolean?): UIStroke
	return Style.new("UIStroke", {
		Thickness = thickness or 3,
		Color = color or Style.Navy,
		LineJoinMode = Enum.LineJoinMode.Round,
		ApplyStrokeMode = if border then Enum.ApplyStrokeMode.Border else Enum.ApplyStrokeMode.Contextual,
	})
end

-- Outlined bouncy text.
function Style.text(props: { [string]: any }, strokeThickness: number?): TextLabel
	local label = Style.new("TextLabel", {
		BackgroundTransparency = 1,
		FontFace = Style.Title,
		TextScaled = true,
		TextColor3 = Style.White,
		Text = "",
	})
	for k, v in props do
		if k ~= "Parent" then
			(label :: any)[k] = v
		end
	end
	Style.stroke(strokeThickness or 3).Parent = label
	if props.Parent then
		label.Parent = props.Parent
	end
	return label
end

export type Chunky = {
	Holder: Frame,
	Face: Frame,
	Base: Frame,
	Depth: number,
	SetColor: (Color3) -> (),
}

-- A raised card: darker base underneath, glossy face on top. Press it by moving Face down by Depth.
function Style.chunky(props: {
	Color: Color3,
	Size: UDim2,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	Depth: number?,
	Radius: number?,
	Name: string?,
	Parent: Instance?,
	ZIndex: number?,
}): Chunky
	local depth = props.Depth or 6
	local radius = props.Radius or 18
	local holder = Style.new("Frame", {
		Name = props.Name or "Chunky",
		Size = props.Size,
		Position = props.Position or UDim2.new(),
		AnchorPoint = props.AnchorPoint or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = props.ZIndex or 1,
	})
	local base = Style.new("Frame", {
		Name = "Base",
		Size = UDim2.new(1, 0, 1, -depth),
		Position = UDim2.fromOffset(0, depth),
		BorderSizePixel = 0,
		Parent = holder,
	}, { Style.corner(radius), Style.stroke(3, nil, true) })
	local face = Style.new("Frame", {
		Name = "Face",
		Size = UDim2.new(1, 0, 1, -depth),
		BorderSizePixel = 0,
		Parent = holder,
	}, { Style.corner(radius), Style.stroke(3, nil, true) })
	local gradient = Style.new("UIGradient", { Rotation = 90, Parent = face })
	Style.new("Frame", {
		Name = "Gloss",
		Size = UDim2.new(1, -16, 0.36, 0),
		Position = UDim2.fromOffset(8, 5),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		Parent = face,
	}, { Style.corner(math.max(radius - 6, 4)) })

	local function setColor(color: Color3)
		face.BackgroundColor3 = Color3.new(1, 1, 1)
		gradient.Color = ColorSequence.new(Style.lighter(color, 0.22), color)
		base.BackgroundColor3 = Style.darker(color, 0.38)
	end
	setColor(props.Color)
	if props.Parent then
		holder.Parent = props.Parent
	end
	return { Holder = holder, Face = face, Base = base, Depth = depth, SetColor = setColor }
end

-- Comic "burst" star made of rotated rounded squares (no image upload needed).
function Style.burst(props: { Color: Color3, Size: UDim2, Position: UDim2?, Parent: Instance?, Points: number? }): Frame
	local holder = Style.new("Frame", {
		Name = "Burst",
		Size = props.Size,
		Position = props.Position or UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, { Style.new("UIAspectRatioConstraint") })
	local points = props.Points or 3
	for i = 1, points do
		Style.new("Frame", {
			Size = UDim2.fromScale(0.72, 0.72),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = (i - 1) * (90 / points),
			BackgroundColor3 = props.Color,
			BorderSizePixel = 0,
			Parent = holder,
		}, { Style.corner(6), Style.stroke(3, nil, true) })
	end
	-- Inner disc hides the strokes where the squares overlap.
	Style.new("Frame", {
		Size = UDim2.fromScale(0.74, 0.74),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = props.Color,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = holder,
	}, { Style.corner() })
	if props.Parent then
		holder.Parent = props.Parent
	end
	return holder
end

return Style
