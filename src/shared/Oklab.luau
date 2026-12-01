-- Oklab colour space (perceptual). Blending colours here stays vivid instead of going muddy grey
-- in the middle like plain RGB lerps do. Idea from littensy/ripple (see vault: Github Knowledge/UI & Motion).
local Oklab = {}

local function toLinear(c: number): number
	return if c <= 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
end

local function toSrgb(c: number): number
	c = math.clamp(c, 0, 1)
	return if c <= 0.0031308 then 12.92 * c else 1.055 * c ^ (1 / 2.4) - 0.055
end

function Oklab.from(color: Color3): Vector3
	local r, g, b = toLinear(color.R), toLinear(color.G), toLinear(color.B)
	local l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
	local m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
	local s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
	return Vector3.new(
		0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
		1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
		0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
	)
end

function Oklab.to(lab: Vector3): Color3
	local L, a, b = lab.X, lab.Y, lab.Z
	local l = (L + 0.3963377774 * a + 0.2158037573 * b) ^ 3
	local m = (L - 0.1055613458 * a - 0.0638541728 * b) ^ 3
	local s = (L - 0.0894841775 * a - 1.2914855480 * b) ^ 3
	return Color3.new(
		toSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
		toSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
		toSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
	)
end

function Oklab.lerp(a: Color3, b: Color3, t: number): Color3
	return Oklab.to(Oklab.from(a):Lerp(Oklab.from(b), t))
end

return Oklab
