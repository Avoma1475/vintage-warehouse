-- Chunky "Invite" button (top-right) that opens Roblox's friend-invite prompt.
-- Only shows when this server can send invites (published game, player allowed to invite).
local Players = game:GetService("Players")
local SocialService = game:GetService("SocialService")

local Motion = require(script.Parent.Motion)
local Style = require(script.Parent.Style)

local InviteButton = {}

local player = Players.LocalPlayer

local function canInvite(): boolean
	local ok, result = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	return ok and result == true
end

function InviteButton.start()
	task.spawn(function()
		if not canInvite() then
			return -- e.g. an unpublished Studio test: hide the button instead of showing one that fails
		end

		local gui = Style.new("ScreenGui", {
			Name = "Invite",
			ResetOnSpawn = false,
			IgnoreGuiInset = false,
			DisplayOrder = 5,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			Parent = player:WaitForChild("PlayerGui"),
		})
		local holder = Style.new("Frame", {
			Size = UDim2.fromOffset(150, 56),
			Position = UDim2.new(1, -14, 0, 10),
			AnchorPoint = Vector2.new(1, 0),
			BackgroundTransparency = 1,
			Parent = gui,
		})
		local scale = Style.new("UIScale", { Parent = holder })
		local chunky = Style.chunky({ Color = Style.Colors.Win, Size = UDim2.fromScale(1, 1), Depth = 6, Radius = 18, Parent = holder })
		Style.text({
			Size = UDim2.new(1, -16, 1, -14),
			Position = UDim2.fromOffset(8, 5),
			Text = "➕ INVITE",
			Parent = chunky.Face,
		}, 3)
		local button = Style.new("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			ZIndex = 10,
			Parent = holder,
		})

		button.MouseEnter:Connect(function()
			Motion.target(scale, 0.55, 5, { Scale = 1.06 })
		end)
		button.MouseLeave:Connect(function()
			Motion.target(scale, 0.55, 5, { Scale = 1 })
			Motion.target(chunky.Face, 0.6, 6, { Position = UDim2.fromOffset(0, 0) })
		end)
		button.MouseButton1Down:Connect(function()
			Motion.target(chunky.Face, 0.6, 7, { Position = UDim2.fromOffset(0, chunky.Depth * 0.8) })
		end)
		button.MouseButton1Up:Connect(function()
			Motion.target(chunky.Face, 0.45, 5, { Position = UDim2.fromOffset(0, 0) })
		end)
		button.Activated:Connect(function()
			local options = Instance.new("ExperienceInviteOptions")
			options.PromptMessage = "Come smack me with a pan!"
			pcall(SocialService.PromptGameInvite, SocialService, player, options)
		end)
	end)
end

return InviteButton
