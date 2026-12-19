--!nocheck
-- Auto Chest Collect for Bubble Gum Simulator (client-side).
-- Path A: direct CollectChestReward per ready island (no gamepass required).
-- Path B: AutoCollect per world (gamepass handler attempt).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local remoteEvent = ReplicatedStorage:WaitForChild("NetworkRemoteEvent")
local remoteFunction = ReplicatedStorage:WaitForChild("NetworkRemoteFunction")

-- World keys match ChestLayerService.WorldChests (sent verbatim to AutoCollect).
local WORLD_CHESTS = {
	Overworld = { "The Floating Island", "The Skylands", "The Void" },
	CandyLand = { "Gumdrop Island", "Candy Island", "Sweet Island" },
	ToyLand = { "Block Island", "Teddy Island", "Treasure Isle" },
	BeachWorld = { "Oceanic Island", "Sea Island", "Sea Shell Isle" },
	Atlantis = { "Treasure Island", "Water Island", "Sandy Island" },
	RainbowLand = { "Blue Island", "Red Island", "Purple Island" },
	Underworld = { "Fire Island", "Inferno Island", "Molten Island" },
	MysticForest = { "Crystal Island", "Spirit Island", "Magic Island" },
	Heaven = { "Light Island", "Cloud Island", "Demon Island" },
}

local state = {
	autoCollect = true,
	passSweep = false,
	teleportFallback = true,
	pass = "?",
	sent = 0,
	last = "-",
	stop = false,
}

local track = {}
local SEND_GAP = 0.25
local VERIFY_DELAY = 2
local RETRY_DELAY = 5
local SLOW_DELAY = 10
local PASS_SWEEP_DELAY = 8

local function chestReady(info)
	return info.regen.Enabled == false and info.part.Transparency < 0.5
end

local function scanContainer(container, found)
	if not container then
		return
	end
	for _, island in ipairs(container:GetChildren()) do
		local chest = island:FindFirstChild("Chest")
		if chest and chest:IsA("Model") then
			local part = chest:FindFirstChild("Chest")
			local regen = chest:FindFirstChild("Regen")
			if part and part:IsA("BasePart") and regen and regen:IsA("BillboardGui") then
				found[#found + 1] = {
					model = island,
					name = island.Name,
					part = part,
					regen = regen,
				}
			end
		end
	end
end

local function scanIslands()
	local found = {}
	local floating = workspace:FindFirstChild("FloatingIslands")
	if floating then
		for _, world in ipairs(floating:GetChildren()) do
			scanContainer(world, found)
		end
	end
	if #found == 0 then
		local worlds = workspace:FindFirstChild("Worlds")
		if worlds then
			for _, world in ipairs(worlds:GetChildren()) do
				scanContainer(world, found)
			end
		end
	end
	return found
end

local function teleportTo(info)
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local part = info.part
	if not (hrp and part and part:IsA("BasePart")) then
		return false
	end
	local ok = pcall(function()
		hrp.CFrame = part.CFrame * CFrame.new(0, 4, -6)
	end)
	if not ok then
		pcall(function()
			hrp.CFrame = CFrame.new(part.Position + Vector3.new(0, 5, 0))
		end)
	end
	return true
end

task.spawn(function()
	local ok, passes = pcall(function()
		return remoteFunction:InvokeServer("GetPlayerPasses")
	end)
	if ok and type(passes) == "table" then
		state.pass = passes["Auto Collect"] == true and "owned" or "missing"
	end
end)

task.spawn(function()
	while not state.stop do
		if state.autoCollect then
			for _, info in ipairs(scanIslands()) do
				if state.stop then
					break
				end
				if not chestReady(info) then
					track[info.model] = nil
					continue
				end
				local rec = track[info.model]
				if not rec then
					rec = { tries = 0, nextAt = 0 }
					track[info.model] = rec
				end
				if os.clock() >= rec.nextAt then
					if rec.tries > 0 and state.teleportFallback then
						teleportTo(info)
						task.wait(0.2)
					end
					remoteEvent:FireServer("CollectChestReward", info.name)
					rec.tries += 1
					if rec.tries == 1 then
						rec.nextAt = os.clock() + VERIFY_DELAY
					elseif rec.tries == 2 then
						rec.nextAt = os.clock() + RETRY_DELAY
					else
						rec.nextAt = os.clock() + SLOW_DELAY
					end
					state.sent += 1
					state.last = info.name
					task.wait(SEND_GAP)
				end
			end
			if state.passSweep then
				local now = os.clock()
				if now >= (state.nextPass or 0) then
					state.nextPass = now + PASS_SWEEP_DELAY
					for world in pairs(WORLD_CHESTS) do
						remoteEvent:FireServer("AutoCollect", world)
						task.wait(0.05)
					end
				end
			end
		end
		task.wait(0.4)
	end
end)

-- UI

local gui = Instance.new("ScreenGui")
gui.Name = "AutoChestCollect"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 100000
gui.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(246, 124)
panel.Position = UDim2.new(1, -262, 0, 84)
panel.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
panel.BorderSizePixel = 0
panel.Active = true
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 8)
panelCorner.Parent = panel

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -34, 0, 24)
title.Position = UDim2.fromOffset(10, 4)
title.BackgroundTransparency = 1
title.Text = "Auto Chest Collect"
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(235, 235, 240)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Active = true
title.Parent = panel

local hideBtn = Instance.new("TextButton")
hideBtn.Size = UDim2.fromOffset(22, 22)
hideBtn.Position = UDim2.new(1, -26, 0, 5)
hideBtn.BackgroundColor3 = Color3.fromRGB(54, 54, 62)
hideBtn.Text = "-"
hideBtn.Font = Enum.Font.GothamBold
hideBtn.TextSize = 12
hideBtn.TextColor3 = Color3.fromRGB(220, 220, 225)
hideBtn.Parent = panel

local hideCorner = Instance.new("UICorner")
hideCorner.CornerRadius = UDim.new(0, 6)
hideCorner.Parent = hideBtn

local function makeToggle(y)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, -20, 0, 28)
	btn.Position = UDim2.fromOffset(10, y)
	btn.BackgroundColor3 = Color3.fromRGB(38, 38, 44)
	btn.TextColor3 = Color3.fromRGB(230, 230, 235)
	btn.Font = Enum.Font.Gotham
	btn.TextSize = 12
	btn.AutoButtonColor = false
	btn.Parent = panel
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = btn
	return btn
end

local autoBtn = makeToggle(32)
local passBtn = makeToggle(64)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -20, 0, 22)
status.Position = UDim2.fromOffset(10, 97)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Code
status.TextSize = 11
status.TextColor3 = Color3.fromRGB(170, 170, 180)
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = panel

local showBtn = Instance.new("TextButton")
showBtn.Size = UDim2.fromOffset(38, 38)
showBtn.Position = UDim2.new(1, -52, 0, 84)
showBtn.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
showBtn.Text = "AC"
showBtn.Font = Enum.Font.GothamBold
showBtn.TextSize = 13
showBtn.TextColor3 = Color3.fromRGB(235, 235, 240)
showBtn.Visible = false
showBtn.Parent = gui

local showCorner = Instance.new("UICorner")
showCorner.CornerRadius = UDim.new(1, 0)
showCorner.Parent = showBtn

local ON_COLOR = Color3.fromRGB(48, 120, 72)
local OFF_COLOR = Color3.fromRGB(38, 38, 44)

local function refresh()
	autoBtn.Text = "Auto Collect: " .. (state.autoCollect and "ON" or "OFF")
	autoBtn.BackgroundColor3 = state.autoCollect and ON_COLOR or OFF_COLOR
	passBtn.Text = "Pass Sweep: " .. (state.passSweep and "ON" or "OFF")
	passBtn.BackgroundColor3 = state.passSweep and ON_COLOR or OFF_COLOR
	status.Text = string.format("sent %d | last: %s | pass: %s", state.sent, state.last, state.pass)
end

autoBtn.Activated:Connect(function()
	state.autoCollect = not state.autoCollect
	refresh()
end)

passBtn.Activated:Connect(function()
	state.passSweep = not state.passSweep
	if state.passSweep then
		state.nextPass = 0
	end
	refresh()
end)

hideBtn.Activated:Connect(function()
	panel.Visible = false
	showBtn.Visible = true
end)

showBtn.Activated:Connect(function()
	showBtn.Visible = false
	panel.Visible = true
end)

local dragging = false
local dragStart = nil
local dragOrigin = nil

title.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		dragOrigin = panel.Position
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if
		dragging
		and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch)
	then
		local delta = input.Position - dragStart
		panel.Position = UDim2.new(
			dragOrigin.X.Scale,
			dragOrigin.X.Offset + delta.X,
			dragOrigin.Y.Scale,
			dragOrigin.Y.Offset + delta.Y
		)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

task.spawn(function()
	while not state.stop do
		refresh()
		task.wait(0.25)
	end
end)

refresh()

local genv = (typeof(getgenv) == "function" and getgenv()) or _G
genv.AutoChestCollect = state
