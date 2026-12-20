--!nocheck
-- hub-version: 9
-- BGS Hub: chest auto-collect, island flight and remote spy in one panel.

local HUB_VERSION = 9
local HUB_RAW_URL = "https://raw.githubusercontent.com/miyonlama/luau-remote-spy/main/hub.luau"

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local genv = (typeof(getgenv) == "function" and getgenv()) or _G
local cc = (typeof(newcclosure) == "function") and newcclosure or function(f)
	return f
end
local unpack_ = table.unpack or unpack
local typeof_ = typeof or type

local player = Players.LocalPlayer
local remoteEvent = ReplicatedStorage:WaitForChild("NetworkRemoteEvent")
local remoteFunction = ReplicatedStorage:WaitForChild("NetworkRemoteFunction")

local oldHub = genv.BGSHub
if oldHub and oldHub.Destroy then
	pcall(oldHub.Destroy)
end

-- Persistent settings: executor file API, all defaults off on a fresh device.

local CONFIG_PATH = "bgs_hub_config.json"
local HttpService = game:GetService("HttpService")
local readFile = type(readfile) == "function" and readfile or nil
local writeFile = type(writefile) == "function" and writefile or nil
local fileExists = type(isfile) == "function" and isfile or nil
local savedConfig = {
	spy = false,
	autoCollect = false,
	passSweep = false,
	teleportFallback = false,
	eventSpeed = nil,
}

do
	local canRead = readFile ~= nil
	if canRead and fileExists then
		local okExists, exists = pcall(fileExists, CONFIG_PATH)
		canRead = okExists and exists == true
	end
	if canRead then
		local ok, raw = pcall(readFile, CONFIG_PATH)
		if ok and type(raw) == "string" and #raw > 0 then
			local okDecode, decoded = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if okDecode and type(decoded) == "table" then
				if type(decoded.spy) == "boolean" then
					savedConfig.spy = decoded.spy
				end
				if type(decoded.autoCollect) == "boolean" then
					savedConfig.autoCollect = decoded.autoCollect
				end
				if type(decoded.passSweep) == "boolean" then
					savedConfig.passSweep = decoded.passSweep
				end
				if type(decoded.teleportFallback) == "boolean" then
					savedConfig.teleportFallback = decoded.teleportFallback
				end
				if type(decoded.eventSpeed) == "number" then
					savedConfig.eventSpeed = math.clamp(decoded.eventSpeed, 10, 3000)
				end
			end
		end
	end
end

-- Remote spy engine

local function pack(...)
	return { n = select("#", ...), ... }
end

local function serialize(value, depth, seen)
	depth = depth or 0
	seen = seen or {}
	local tv = typeof_(value)

	if tv == "string" then
		return string.format("%q", value)
	elseif tv == "number" or tv == "boolean" or tv == "nil" then
		return tostring(value)
	elseif tv ~= "table" then
		if tv == "Instance" then
			local ok, result = pcall(function()
				return string.format('%s("%s")', value.ClassName, value:GetFullName())
			end)
			if ok then
				return result
			end
			return "<Instance>"
		end
		local ok, result = pcall(tostring, value)
		return ok and result or ("<" .. tv .. ">")
	end

	if seen[value] then
		return "<cycle>"
	end
	if depth >= 5 then
		return "{...}"
	end

	seen[value] = true
	local parts = {}
	for k, v in pairs(value) do
		local keyText
		if type(k) == "string" then
			keyText = k
		else
			keyText = "[" .. serialize(k, depth + 1, seen) .. "]"
		end
		parts[#parts + 1] = keyText .. " = " .. serialize(v, depth + 1, seen)
	end
	seen[value] = nil
	return "{" .. table.concat(parts, ", ") .. "}"
end

local function formatPack(pk)
	if not pk then
		return "()"
	end
	local n = pk.n or #pk
	local parts = {}
	for i = 1, n do
		parts[i] = serialize(pk[i])
	end
	return "(" .. table.concat(parts, ", ") .. ")"
end

local function remoteName(remote)
	local ok, name = pcall(function()
		return remote:GetFullName()
	end)
	if ok then
		return name
	end
	return "<remote>"
end

local function renderEntry(entry)
	if entry._render == nil or entry._renderResult ~= entry.result then
		local result = entry.result
		local suffix = ""
		if result and (result.n or 0) > 0 then
			suffix = " -> " .. formatPack(result)
		end
		entry._render = string.format(
			"[Spy #%d] %s %s:%s%s%s",
			entry.id,
			entry.direction,
			entry.name,
			entry.method,
			formatPack(entry.args),
			suffix
		)
		entry._renderResult = entry.result
	end
	return entry._render
end

local function buildSpy()
	local Spy = {
		Logs = {},
		Enabled = false,
		Verbose = false,
		MaxLogs = 500,
		UiMaxLines = 60,
		Hooked = false,
		Sequence = 0,
	}

	local function addLog(direction, method, remote, argsPack)
		if not Spy.Enabled then
			return nil
		end
		Spy.Sequence += 1
		local entry = {
			id = Spy.Sequence,
			time = os.clock(),
			direction = direction,
			method = method,
			remote = remote,
			name = remoteName(remote),
			args = argsPack,
		}
		local logs = Spy.Logs
		logs[#logs + 1] = entry
		if #logs > Spy.MaxLogs then
			table.remove(logs, 1)
		end
		return entry
	end

	local function printEntry(entry)
		if not Spy.Verbose or not entry then
			return
		end
		pcall(function()
			print(renderEntry(entry))
		end)
	end

	local wrappedSignals = setmetatable({}, { __mode = "k" })

	local function wrapOnClientEvent(remote, signal)
		local cached = wrappedSignals[remote]
		if cached then
			return cached
		end
		local wrapper = setmetatable({}, {
			__index = function(_, key)
				if key == "Connect" or key == "Once" or key == "ConnectParallel" then
					local connect = signal[key]
					return function(_, callback)
						if type(callback) ~= "function" then
							return connect(signal, callback)
						end
						return connect(signal, function(...)
							local args = pack(...)
							pcall(function()
								printEntry(addLog("Incoming", "OnClientEvent", remote, args))
							end)
							return callback(...)
						end)
					end
				elseif key == "Wait" then
					return function(_)
						local args = pack(signal:Wait())
						pcall(function()
							printEntry(addLog("Incoming", "OnClientEvent", remote, args))
						end)
						return unpack_(args, 1, args.n)
					end
				end
				local value = signal[key]
				if type(value) == "function" then
					return function(_, ...)
						return value(signal, ...)
					end
				end
				return value
			end,
		})
		wrappedSignals[remote] = wrapper
		return wrapper
	end

	Spy.Clear = function()
		table.clear(Spy.Logs)
	end

	Spy.Export = function()
		local lines = {}
		for _, entry in ipairs(Spy.Logs) do
			lines[#lines + 1] = renderEntry(entry)
		end
		return table.concat(lines, "\n")
	end

	Spy.Dump = function(id)
		local entry
		if id ~= nil then
			for _, e in ipairs(Spy.Logs) do
				if e.id == id then
					entry = e
					break
				end
			end
		else
			entry = Spy.Logs[#Spy.Logs]
		end
		if entry then
			print(renderEntry(entry))
		end
	end

	if typeof(hookmetamethod) == "function" and typeof(getnamecallmethod) == "function" then
		local originals = {}
		local ok = pcall(function()
			local oldNamecall
			oldNamecall = hookmetamethod(
				game,
				"__namecall",
				cc(function(self, ...)
					if not Spy.Enabled then
						return oldNamecall(self, ...)
					end
					if getnamecallmethod() ~= "FireServer" then
						return oldNamecall(self, ...)
					end
					if type(checkcaller) == "function" and checkcaller() then
						return oldNamecall(self, ...)
					end
					local args = pack(...)
					pcall(function()
						local entry = addLog("Outgoing", "FireServer", self, args)
						printEntry(entry)
					end)
					return oldNamecall(self, ...)
				end)
			)
			originals.namecall = oldNamecall

			local oldIndex
			oldIndex = hookmetamethod(
				game,
				"__index",
				cc(function(self, key)
					if not Spy.Enabled or key ~= "OnClientEvent" then
						return oldIndex(self, key)
					end
					local value = oldIndex(self, key)
					if typeof_(self) == "Instance" then
						local okRemote, isRemote = pcall(function()
							return self:IsA("RemoteEvent") or self:IsA("UnreliableRemoteEvent")
						end)
						if okRemote and isRemote then
							return wrapOnClientEvent(self, value)
						end
					end
					return value
				end)
			)
			originals.index = oldIndex
		end)
		Spy.Hooked = ok
		Spy.Unhook = function()
			Spy.Hooked = false
			if originals.namecall then
				pcall(function()
					hookmetamethod(game, "__namecall", originals.namecall)
				end)
				originals.namecall = nil
			end
			if originals.index then
				pcall(function()
					hookmetamethod(game, "__index", originals.index)
				end)
				originals.index = nil
			end
		end
	end

	return Spy
end

local Spy = buildSpy()
Spy.Enabled = savedConfig.spy

-- Chest auto-collect engine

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

local chestState = {
	autoCollect = savedConfig.autoCollect,
	passSweep = savedConfig.passSweep,
	teleportFallback = savedConfig.teleportFallback,
	pass = "?",
	sent = 0,
	last = "-",
	stopped = false,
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
	for _, island in ipairs(container:GetChildren()) do
		local chest = island:FindFirstChild("Chest")
		if chest and chest:IsA("Model") then
			local part = chest:FindFirstChild("Chest")
			local regen = chest:FindFirstChild("Regen")
			if part and part:IsA("BasePart") and regen and regen:IsA("BillboardGui") then
				found[#found + 1] = {
					model = island,
					name = island.Name,
					world = container.Name,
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
		chestState.pass = passes["Auto Collect"] == true and "owned" or "missing"
	end
end)

task.spawn(function()
	while not chestState.stopped do
		if chestState.autoCollect then
			for _, info in ipairs(scanIslands()) do
				if chestState.stopped then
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
					if rec.tries > 0 and chestState.teleportFallback then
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
					chestState.sent += 1
					chestState.last = info.name
					task.wait(SEND_GAP)
				end
			end
			if chestState.passSweep then
				local now = os.clock()
				if now >= (chestState.nextPass or 0) then
					chestState.nextPass = now + PASS_SWEEP_DELAY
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

-- Shared UI helpers

local COLORS = {
	window = Color3.fromRGB(18, 16, 28),
	sidebar = Color3.fromRGB(13, 12, 21),
	header = Color3.fromRGB(22, 19, 34),
	card = Color3.fromRGB(26, 23, 40),
	field = Color3.fromRGB(14, 12, 23),
	border = Color3.fromRGB(48, 42, 74),
	accent = Color3.fromRGB(162, 136, 255),
	accentDark = Color3.fromRGB(104, 86, 170),
	text = Color3.fromRGB(236, 233, 246),
	muted = Color3.fromRGB(148, 142, 174),
	good = Color3.fromRGB(112, 222, 160),
	warn = Color3.fromRGB(240, 170, 110),
	bad = Color3.fromRGB(232, 120, 130),
}

local FONT = Enum.Font.Gotham
local FONT_MED = Enum.Font.GothamMedium
local FONT_BOLD = Enum.Font.GothamBold
local FONT_CODE = Enum.Font.Code

local function mk(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props or {}) do
		if k ~= "Parent" then
			inst[k] = v
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function uiCorner(inst, radius)
	local r = type(radius) == "number" and UDim.new(0, radius) or radius
	return mk("UICorner", { CornerRadius = r }, inst)
end

local function uiStroke(inst, color, thickness)
	return mk("UIStroke", {
		Color = color or COLORS.border,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, inst)
end

local function label(parent, props)
	local base = {
		BackgroundTransparency = 1,
		Font = FONT,
		TextColor3 = COLORS.text,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		Text = "",
	}
	for k, v in pairs(props or {}) do
		base[k] = v
	end
	return mk("TextLabel", base, parent)
end

local function button(parent, props)
	local base = {
		BackgroundColor3 = Color3.fromRGB(40, 35, 62),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = FONT_MED,
		TextSize = 12,
		TextColor3 = COLORS.text,
		Text = "",
	}
	for k, v in pairs(props or {}) do
		base[k] = v
	end
	local btn = mk("TextButton", base, parent)
	uiCorner(btn, 6)
	return btn
end

local function viewport()
	local cam = workspace.CurrentCamera
	local size = cam and cam.ViewportSize or Vector2.new(1280, 720)
	if size.X <= 0 or size.Y <= 0 then
		size = Vector2.new(1280, 720)
	end
	return size
end

local function getGuiParent()
	if typeof(gethui) == "function" then
		local ok, result = pcall(gethui)
		if ok and result then
			return result
		end
	end
	local ok, result = pcall(function()
		return game:GetService("CoreGui")
	end)
	if ok and result then
		return result
	end
	return player:WaitForChild("PlayerGui")
end

local function copyText(value)
	local fn = (typeof(setclipboard) == "function" and setclipboard)
		or (typeof(toClipboard) == "function" and toClipboard)
	if not fn then
		return false
	end
	return pcall(fn, value)
end

-- Activity log

local activity = {}
local activitySeq = 0
local activityList
local activityCopy

local function timestamp()
	local ok, value = pcall(function()
		return os.date("%H:%M:%S")
	end)
	return ok and value or tostring(math.floor(os.clock() % 86400))
end

local function addActivity(message, kind)
	activity[#activity + 1] = {
		time = timestamp(),
		text = message,
		kind = kind or "info",
	}
	if #activity > 80 then
		table.remove(activity, 1)
	end
	activitySeq += 1
end

local function kindColor(kind)
	if kind == "ok" then
		return COLORS.good
	elseif kind == "warn" then
		return COLORS.warn
	elseif kind == "bad" then
		return COLORS.bad
	end
	return COLORS.accent
end

-- Window

local screen = viewport()
local W = math.min(math.clamp(math.floor(screen.X * 0.72), 600, 860), math.max(320, screen.X - 12))
local H = math.min(math.clamp(math.floor(screen.Y * 0.8), 420, 600), math.max(300, screen.Y - 12))
local SIDEBAR_W = 156
local HEADER_H = 58
local FOOTER_H = 30

local guiParent = getGuiParent()
local existingGui = guiParent:FindFirstChild("BGSHubUI")
if existingGui then
	existingGui:Destroy()
end

local gui = mk("ScreenGui", {
	Name = "BGSHubUI",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 100000,
}, guiParent)

local root = mk("Frame", {
	Name = "Root",
	Size = UDim2.fromOffset(W, H),
	Position = UDim2.fromOffset(math.floor((screen.X - W) / 2), math.floor((screen.Y - H) / 2)),
	BackgroundColor3 = COLORS.window,
	BorderSizePixel = 0,
	Active = true,
	ClipsDescendants = true,
}, gui)
uiCorner(root, 12)
uiStroke(root, COLORS.border, 1)

-- Sidebar

local sidebar = mk("Frame", {
	Name = "Sidebar",
	Size = UDim2.new(0, SIDEBAR_W, 1, -FOOTER_H),
	BackgroundColor3 = COLORS.sidebar,
	BorderSizePixel = 0,
}, root)
mk("Frame", {
	Size = UDim2.new(0, 1, 1, 0),
	Position = UDim2.new(1, -1, 0, 0),
	BackgroundColor3 = COLORS.border,
	BorderSizePixel = 0,
}, sidebar)

local brandMark = mk("Frame", {
	Size = UDim2.fromOffset(4, 20),
	Position = UDim2.fromOffset(14, 15),
	BackgroundColor3 = COLORS.accent,
	BorderSizePixel = 0,
}, sidebar)
uiCorner(brandMark, 2)

label(sidebar, {
	Text = "BGS Hub",
	Position = UDim2.fromOffset(24, 13),
	Size = UDim2.new(1, -30, 0, 22),
	Font = FONT_BOLD,
	TextSize = 15,
})
label(sidebar, {
	Text = "luau · client",
	Position = UDim2.fromOffset(24, 34),
	Size = UDim2.new(1, -30, 0, 14),
	TextSize = 10,
	TextColor3 = COLORS.muted,
})
label(sidebar, {
	Text = "TOOLS",
	Position = UDim2.fromOffset(14, 68),
	Size = UDim2.new(1, -20, 0, 14),
	Font = FONT_BOLD,
	TextSize = 9,
	TextColor3 = COLORS.muted,
})

local tabDefs = {
	Chests = {
		title = "Chests",
		subtitle = "CollectChestReward per ready island · AutoCollect world sweep",
	},
	Event = {
		title = "Event",
		subtitle = "Unlock all islands · fly 1 m to 1684 m (Y 10→16841) ~56 s · noclip · Jumping/Freefall",
	},
	Debug = {
		title = "Debug",
		subtitle = "Remote spy · self-test · activity log",
	},
}
local tabOrder = { "Chests", "Event", "Debug" }
local tabButtons = {}

for index, id in ipairs(tabOrder) do
	local def = tabDefs[id]
	local btn = button(sidebar, {
		Size = UDim2.new(1, -16, 0, 34),
		Position = UDim2.fromOffset(8, 92 + (index - 1) * 40),
		BackgroundColor3 = COLORS.sidebar,
		Text = "",
	})
	local indicator = mk("Frame", {
		Size = UDim2.new(0, 3, 0, 18),
		Position = UDim2.new(0, 2, 0.5, -9),
		BackgroundColor3 = COLORS.accent,
		BorderSizePixel = 0,
		Visible = false,
	}, btn)
	uiCorner(indicator, 2)
	local lbl = label(btn, {
		Text = def.title,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -18, 1, 0),
		Font = FONT_MED,
		TextSize = 13,
		TextColor3 = COLORS.muted,
	})
	tabButtons[id] = { button = btn, label = lbl, indicator = indicator }
end

label(sidebar, {
	Text = "local v" .. tostring(HUB_VERSION),
	Position = UDim2.new(0, 14, 1, -22),
	Size = UDim2.new(1, -20, 0, 16),
	TextSize = 10,
	TextColor3 = COLORS.muted,
})

-- Header

local header = mk("Frame", {
	Name = "Header",
	Size = UDim2.new(1, -SIDEBAR_W, 0, HEADER_H),
	Position = UDim2.fromOffset(SIDEBAR_W, 0),
	BackgroundColor3 = COLORS.header,
	BorderSizePixel = 0,
}, root)
mk("Frame", {
	Size = UDim2.new(1, 0, 0, 1),
	Position = UDim2.new(0, 0, 1, -1),
	BackgroundColor3 = COLORS.border,
	BorderSizePixel = 0,
}, header)

local pageTitle = label(header, {
	Text = "Chests",
	Position = UDim2.fromOffset(20, 7),
	Size = UDim2.new(1, -120, 0, 24),
	Font = FONT_BOLD,
	TextSize = 19,
})
local statusDot = mk("Frame", {
	Size = UDim2.fromOffset(7, 7),
	Position = UDim2.fromOffset(20, 37),
	BackgroundColor3 = COLORS.good,
	BorderSizePixel = 0,
}, header)
uiCorner(statusDot, 1)
local pageSub = label(header, {
	Text = "",
	Position = UDim2.fromOffset(32, 32),
	Size = UDim2.new(1, -110, 0, 16),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})

local minimizeBtn = button(header, {
	Size = UDim2.fromOffset(24, 22),
	Position = UDim2.new(1, -60, 0, 9),
	BackgroundColor3 = Color3.fromRGB(38, 33, 58),
	Text = "-",
	TextSize = 13,
})
local closeBtn = button(header, {
	Size = UDim2.fromOffset(24, 22),
	Position = UDim2.new(1, -32, 0, 9),
	BackgroundColor3 = Color3.fromRGB(38, 33, 58),
	Text = "x",
	TextSize = 12,
})

-- Content

local content = mk("Frame", {
	Name = "Content",
	Size = UDim2.new(1, -SIDEBAR_W, 1, -HEADER_H - FOOTER_H),
	Position = UDim2.fromOffset(SIDEBAR_W, HEADER_H),
	BackgroundColor3 = COLORS.window,
	BorderSizePixel = 0,
	ClipsDescendants = true,
}, root)

local function makePage(name)
	local page = mk("ScrollingFrame", {
		Name = name,
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = COLORS.border,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, content)
	mk("UIPadding", {
		PaddingTop = UDim.new(0, 14),
		PaddingBottom = UDim.new(0, 14),
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 18),
	}, page)
	mk("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, page)
	return page
end

local function makeCard(parent, order, height)
	local card = mk("Frame", {
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = COLORS.card,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	uiCorner(card, 10)
	uiStroke(card, COLORS.border, 1)
	return card
end

local function makeSeparator(parent, y)
	return mk("Frame", {
		Size = UDim2.new(1, -32, 0, 1),
		Position = UDim2.fromOffset(16, y),
		BackgroundColor3 = Color3.fromRGB(40, 35, 62),
		BorderSizePixel = 0,
	}, parent)
end

local pageChests = makePage("Chests")
local pageEvent = makePage("Event")
local pageDebug = makePage("Debug")

-- Chests page

local controlsCard = makeCard(pageChests, 1, 168)
label(controlsCard, {
	Text = "Auto chest collect",
	Position = UDim2.fromOffset(16, 6),
	Size = UDim2.new(1, -150, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
label(controlsCard, {
	Text = "Fire CollectChestReward for each ready chest island.",
	Position = UDim2.fromOffset(16, 24),
	Size = UDim2.new(1, -150, 0, 16),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local autoBtn = button(controlsCard, {
	Size = UDim2.fromOffset(108, 28),
	Position = UDim2.new(1, -124, 0, 11),
	Text = "OFF",
	TextSize = 11,
})
makeSeparator(controlsCard, 54)

label(controlsCard, {
	Text = "Pass sweep",
	Position = UDim2.fromOffset(16, 58),
	Size = UDim2.new(1, -150, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
label(controlsCard, {
	Text = "Fire AutoCollect per world key every 8 s.",
	Position = UDim2.fromOffset(16, 76),
	Size = UDim2.new(1, -150, 0, 16),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local passBtn = button(controlsCard, {
	Size = UDim2.fromOffset(108, 28),
	Position = UDim2.new(1, -124, 0, 63),
	Text = "OFF",
	TextSize = 11,
})
makeSeparator(controlsCard, 106)

label(controlsCard, {
	Text = "Teleport fallback",
	Position = UDim2.fromOffset(16, 110),
	Size = UDim2.new(1, -150, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
label(controlsCard, {
	Text = "Move to the chest before retrying if the first call leaves it ready.",
	Position = UDim2.fromOffset(16, 128),
	Size = UDim2.new(1, -150, 0, 16),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local tpBtn = button(controlsCard, {
	Size = UDim2.fromOffset(108, 28),
	Position = UDim2.new(1, -124, 0, 115),
	Text = "OFF",
	TextSize = 11,
})

local islandsCard = makeCard(pageChests, 2, 196)
label(islandsCard, {
	Text = "Chest islands",
	Position = UDim2.fromOffset(16, 10),
	Size = UDim2.new(0, 140, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
local islandsInfo = label(islandsCard, {
	Text = "0 found · 0 ready",
	Position = UDim2.new(1, -236, 0, 10),
	Size = UDim2.fromOffset(220, 18),
	TextSize = 11,
	TextColor3 = COLORS.muted,
	TextXAlignment = Enum.TextXAlignment.Right,
})
local islandList = mk("ScrollingFrame", {
	Position = UDim2.fromOffset(12, 38),
	Size = UDim2.new(1, -24, 0, 146),
	BackgroundColor3 = COLORS.field,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = COLORS.border,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
}, islandsCard)
uiCorner(islandList, 6)
mk("UIListLayout", {
	FillDirection = Enum.FillDirection.Vertical,
	Padding = UDim.new(0, 2),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, islandList)

-- Event page

local ON_BG = Color3.fromRGB(36, 98, 66)
local OFF_BG = Color3.fromRGB(48, 42, 72)

-- World Y is 10x the height counter: 1 m = Y 10, 1684.1 m = Y 16841.
local EVENT_START_Y = 10
local EVENT_END_Y = 16841
local EVENT_SPEED = 300

local eventState = {
	flying = false,
	height = EVENT_START_Y,
	state = "idle",
	speed = savedConfig.eventSpeed or EVENT_SPEED,
}

local function saveConfig()
	if not writeFile then
		return
	end
	local payload = {
		spy = Spy.Enabled,
		autoCollect = chestState.autoCollect,
		passSweep = chestState.passSweep,
		teleportFallback = chestState.teleportFallback,
		eventSpeed = eventState.speed,
	}
	pcall(function()
		writeFile(CONFIG_PATH, HttpService:JSONEncode(payload))
	end)
end

local flightConn
local eventBtn
local eventStatus
local eventBar
local noclipSaved = {}

local function applyNoclip(char)
	for _, desc in ipairs(char:GetDescendants()) do
		if desc:IsA("BasePart") then
			if noclipSaved[desc] == nil then
				noclipSaved[desc] = desc.CanCollide
			end
			desc.CanCollide = false
		end
	end
end

local function clearNoclip()
	for part, original in pairs(noclipSaved) do
		if part.Parent then
			pcall(function()
				part.CanCollide = original
			end)
		end
	end
	table.clear(noclipSaved)
end

local function christmasColumn()
	local floating = workspace:FindFirstChild("FloatingIslands")
	local folder = floating and floating:FindFirstChild("Christmas World")
	if not folder then
		return nil
	end
	local minX, maxX, minZ, maxZ
	for _, desc in ipairs(folder:GetDescendants()) do
		if desc:IsA("BasePart") then
			local p = desc.Position
			minX = minX and math.min(minX, p.X) or p.X
			maxX = maxX and math.max(maxX, p.X) or p.X
			minZ = minZ and math.min(minZ, p.Z) or p.Z
			maxZ = maxZ and math.max(maxZ, p.Z) or p.Z
		end
	end
	if not minX then
		return nil
	end
	return (minX + maxX) / 2, (minZ + maxZ) / 2
end

local function refreshEventUI()
	if not eventBtn then
		return
	end
	eventBtn.BackgroundColor3 = eventState.flying and ON_BG or OFF_BG
	eventStatus.Text =
		string.format("%s · %.0f m / %.0f m", eventState.state, eventState.height / 10, EVENT_END_Y / 10)
	if eventState.flying then
		eventStatus.TextColor3 = COLORS.accent
	elseif eventState.state == "done" then
		eventStatus.TextColor3 = COLORS.good
	else
		eventStatus.TextColor3 = COLORS.muted
	end
	eventBar.Size = UDim2.new(math.clamp(eventState.height / EVENT_END_Y, 0, 1), 0, 1, 0)
end

local function stopFlight(reason)
	if flightConn then
		flightConn:Disconnect()
		flightConn = nil
	end
	clearNoclip()
	eventState.flying = false
	eventState.state = reason or eventState.state
	refreshEventUI()
end

local function startFlight()
	saveConfig()
	if eventState.flying then
		stopFlight("stopped")
		addActivity("Unlock all islands stopped", "info")
		return
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local humanoid = char and char:FindFirstChildOfClass("Humanoid")
	if not (hrp and humanoid) then
		eventState.state = "no character"
		refreshEventUI()
		addActivity("Unlock all islands: no character", "warn")
		return
	end
	local colX, colZ = christmasColumn()
	local baseX = colX or hrp.Position.X
	local baseZ = colZ or hrp.Position.Z
	local y = EVENT_START_Y
	eventState.flying = true
	eventState.height = y
	eventState.state = "flying"
	pcall(applyNoclip, char)
	hrp.CFrame = CFrame.new(baseX, y, baseZ)
	pcall(function()
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
	end)
	addActivity("Unlock all islands: 1m -> 1684m (noclip)", "ok")
	flightConn = RunService.RenderStepped:Connect(function(dt)
		if not eventState.flying then
			return
		end
		local c = player.Character
		local rootPart = c and c:FindFirstChild("HumanoidRootPart")
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		if not (rootPart and hum) or hum.Health <= 0 then
			stopFlight("character reset")
			addActivity("Unlock all islands: character reset", "warn")
			return
		end
		y = math.min(EVENT_END_Y, y + eventState.speed * math.min(dt, 0.05))
		eventState.height = y
		pcall(applyNoclip, c)
		local humanoidState = hum:GetState()
		if humanoidState ~= Enum.HumanoidStateType.Jumping and humanoidState ~= Enum.HumanoidStateType.Freefall then
			pcall(function()
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
			end)
		end
		rootPart.CFrame = CFrame.new(baseX, y, baseZ)
		pcall(function()
			rootPart.AssemblyLinearVelocity = Vector3.zero
		end)
		if y >= EVENT_END_Y then
			stopFlight("done")
			addActivity("Unlock all islands: reached 1684m", "ok")
		end
	end)
	refreshEventUI()
end

local eventCard = makeCard(pageEvent, 1, 136)
label(eventCard, {
	Text = "Unlock all islands",
	Position = UDim2.fromOffset(16, 10),
	Size = UDim2.new(1, -160, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
label(eventCard, {
	Text = "Fly the character from 1 m to 1684 m (Y 10 to 16841 studs), bottom to top, in Jumping/Freefall state with noclip (Christmas World). 300 studs/s so the server detects each island (~56 s).",
	Position = UDim2.fromOffset(16, 28),
	Size = UDim2.new(1, -160, 0, 32),
	TextSize = 11,
	TextColor3 = COLORS.muted,
	TextWrapped = true,
})
eventBtn = button(eventCard, {
	Size = UDim2.fromOffset(128, 28),
	Position = UDim2.new(1, -144, 0, 18),
	Text = "Unlock All Islands",
	TextSize = 11,
})
eventStatus = label(eventCard, {
	Text = string.format("idle · %.0f m / %.0f m", EVENT_START_Y / 10, EVENT_END_Y / 10),
	Position = UDim2.fromOffset(16, 78),
	Size = UDim2.new(1, -32, 0, 18),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local eventBarBg = mk("Frame", {
	Position = UDim2.fromOffset(16, 104),
	Size = UDim2.new(1, -32, 0, 8),
	BackgroundColor3 = COLORS.field,
	BorderSizePixel = 0,
}, eventCard)
uiCorner(eventBarBg, 4)
eventBar = mk("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = COLORS.accent,
	BorderSizePixel = 0,
}, eventBarBg)
uiCorner(eventBar, 4)

eventBtn.Activated:Connect(startFlight)
refreshEventUI()

-- Debug page

local versionCard = makeCard(pageDebug, 1, 64)
label(versionCard, {
	Text = "Script version",
	Position = UDim2.fromOffset(16, 10),
	Size = UDim2.new(1, -160, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
local versionInfo = label(versionCard, {
	Text = string.format("Local v%d | Hosted: not checked", HUB_VERSION),
	Position = UDim2.fromOffset(16, 30),
	Size = UDim2.new(1, -170, 0, 18),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local versionBtn = button(versionCard, {
	Size = UDim2.fromOffset(118, 28),
	Position = UDim2.new(1, -134, 0, 18),
	Text = "Check update",
	TextSize = 11,
})

local selfTestCard = makeCard(pageDebug, 2, 64)
label(selfTestCard, {
	Text = "Self-test",
	Position = UDim2.fromOffset(16, 10),
	Size = UDim2.new(1, -160, 0, 18),
	Font = FONT_MED,
	TextSize = 13,
})
local selfTestInfo = label(selfTestCard, {
	Text = "Checks remotes, spy hooks, chest scan, pass lookup; copies a report.",
	Position = UDim2.fromOffset(16, 30),
	Size = UDim2.new(1, -170, 0, 18),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local selfTestBtn = button(selfTestCard, {
	Size = UDim2.fromOffset(118, 28),
	Position = UDim2.new(1, -134, 0, 18),
	Text = "Run self-test",
	TextSize = 11,
})

local spyCard = makeCard(pageDebug, 3, 190)
label(spyCard, {
	Text = "Remote Spy",
	Position = UDim2.fromOffset(16, 8),
	Size = UDim2.fromOffset(90, 24),
	Font = FONT_MED,
	TextSize = 13,
})
local spyCount = label(spyCard, {
	Text = "0 logs",
	Position = UDim2.fromOffset(108, 8),
	Size = UDim2.fromOffset(140, 24),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local spyToggle = button(spyCard, {
	Size = UDim2.fromOffset(76, 26),
	Position = UDim2.new(1, -232, 0, 8),
	Text = "Spy: OFF",
	TextSize = 11,
})
local spyCopy = button(spyCard, {
	Size = UDim2.fromOffset(64, 26),
	Position = UDim2.new(1, -150, 0, 8),
	Text = "Copy",
	TextSize = 11,
})
local spyClear = button(spyCard, {
	Size = UDim2.fromOffset(64, 26),
	Position = UDim2.new(1, -80, 0, 8),
	Text = "Clear",
	TextSize = 11,
})
local spyScroll = mk("ScrollingFrame", {
	Position = UDim2.fromOffset(12, 42),
	Size = UDim2.new(1, -24, 0, 136),
	BackgroundColor3 = COLORS.field,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = COLORS.border,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, spyCard)
uiCorner(spyScroll, 6)
local spyLog = label(spyScroll, {
	Name = "Content",
	Position = UDim2.fromOffset(6, 4),
	Size = UDim2.new(1, -12, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	Font = FONT_CODE,
	TextSize = 11,
	TextColor3 = Color3.fromRGB(205, 212, 225),
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
})

local activityCard = makeCard(pageDebug, 4, 96)
label(activityCard, {
	Text = "Activity log",
	Position = UDim2.fromOffset(16, 8),
	Size = UDim2.new(0, 140, 0, 20),
	Font = FONT_MED,
	TextSize = 13,
})
activityCopy = button(activityCard, {
	Size = UDim2.fromOffset(80, 24),
	Position = UDim2.new(1, -96, 0, 6),
	Text = "Copy logs",
	TextSize = 11,
})
activityList = mk("Frame", {
	Position = UDim2.fromOffset(12, 36),
	Size = UDim2.new(1, -24, 0, 54),
	BackgroundColor3 = COLORS.field,
	BorderSizePixel = 0,
	ClipsDescendants = true,
}, activityCard)
uiCorner(activityList, 6)

-- Footer

local footer = mk("Frame", {
	Name = "Footer",
	Size = UDim2.new(1, 0, 0, FOOTER_H),
	Position = UDim2.new(0, 0, 1, -FOOTER_H),
	BackgroundColor3 = COLORS.sidebar,
	BorderSizePixel = 0,
}, root)
mk("Frame", {
	Size = UDim2.new(1, 0, 0, 1),
	Position = UDim2.new(0, 0, 0, 0),
	BackgroundColor3 = COLORS.border,
	BorderSizePixel = 0,
}, footer)
local footerDot = mk("Frame", {
	Size = UDim2.fromOffset(7, 7),
	Position = UDim2.fromOffset(14, 11),
	BackgroundColor3 = COLORS.good,
	BorderSizePixel = 0,
}, footer)
uiCorner(footerDot, 1)
label(footer, {
	Text = "Running",
	Position = UDim2.fromOffset(26, 0),
	Size = UDim2.fromOffset(70, FOOTER_H),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
local footerStats = label(footer, {
	Text = "Islands 0   Ready 0   Sent 0   Pass ?",
	Position = UDim2.fromOffset(104, 0),
	Size = UDim2.new(1, -260, 0, FOOTER_H),
	TextSize = 11,
	TextColor3 = COLORS.muted,
})
label(footer, {
	Text = "RightShift toggle",
	Position = UDim2.new(1, -140, 0, 0),
	Size = UDim2.fromOffset(126, FOOTER_H),
	TextSize = 11,
	TextColor3 = COLORS.muted,
	TextXAlignment = Enum.TextXAlignment.Right,
})

-- Floating show button

local showBtn = mk("TextButton", {
	Name = "ShowButton",
	Size = UDim2.fromOffset(46, 46),
	Position = UDim2.fromOffset(screen.X - 60, math.floor(screen.Y * 0.3)),
	BackgroundColor3 = Color3.fromRGB(38, 33, 58),
	BorderSizePixel = 0,
	AutoButtonColor = false,
	Font = FONT_BOLD,
	TextSize = 10,
	TextColor3 = COLORS.text,
	Text = "HUB",
	Visible = false,
	ZIndex = 5,
}, gui)
uiCorner(showBtn, 1)
uiStroke(showBtn, COLORS.accentDark, 2)

-- Connections

local conns = {}
local function trackConn(conn)
	conns[#conns + 1] = conn
	return conn
end

-- State + tabs

local uiState = { stopped = false }
local activeTab = "Chests"
local pages = { Chests = pageChests, Event = pageEvent, Debug = pageDebug }

local function setTab(id)
	activeTab = id
	for tabId, page in pairs(pages) do
		page.Visible = tabId == id
	end
	for tabId, tb in pairs(tabButtons) do
		local active = tabId == id
		tb.label.TextColor3 = active and COLORS.text or COLORS.muted
		tb.button.BackgroundColor3 = active and Color3.fromRGB(34, 28, 56) or COLORS.sidebar
		tb.indicator.Visible = active
	end
	local def = tabDefs[id]
	pageTitle.Text = def.title
	pageSub.Text = "Running · " .. def.subtitle
end

for id, tb in pairs(tabButtons) do
	local tabId = id
	tb.button.Activated:Connect(function()
		setTab(tabId)
	end)
end

-- Window drag

local function makeDraggable(handle, target)
	local dragging = false
	local pressPos
	local startPos
	trackConn(handle.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = true
			pressPos = input.Position
			startPos = target.Position
			local endConn
			endConn = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					endConn:Disconnect()
				end
			end)
		end
	end))
	trackConn(UserInputService.InputChanged:Connect(function(input)
		if
			dragging
			and (
				input.UserInputType == Enum.UserInputType.MouseMovement
				or input.UserInputType == Enum.UserInputType.Touch
			)
		then
			local delta = input.Position - pressPos
			local size = viewport()
			local x = math.clamp(startPos.X.Offset + delta.X, 0, math.max(0, size.X - W))
			local y = math.clamp(startPos.Y.Offset + delta.Y, 0, math.max(0, size.Y - H))
			target.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
		end
	end))
end

makeDraggable(header, root)

local function togglePanel()
	root.Visible = not root.Visible
	showBtn.Visible = not root.Visible
end

local function destroy()
	if uiState.stopped then
		pcall(function()
			gui:Destroy()
		end)
		return
	end
	uiState.stopped = true
	chestState.stopped = true
	stopFlight("stopped")
	saveConfig()
	Spy.Enabled = false
	if Spy.Unhook then
		pcall(Spy.Unhook)
	end
	for _, conn in ipairs(conns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	pcall(function()
		gui:Destroy()
	end)
end

local hubRef = {
	Version = HUB_VERSION,
	Spy = Spy,
	State = chestState,
	Event = eventState,
	Activity = activity,
	Destroy = destroy,
}
genv.BGSHub = hubRef

-- Chest buttons + UI refresh

local function refreshChestButtons()
	autoBtn.Text = chestState.autoCollect and "ON" or "OFF"
	autoBtn.BackgroundColor3 = chestState.autoCollect and ON_BG or OFF_BG
	passBtn.Text = chestState.passSweep and "ON" or "OFF"
	passBtn.BackgroundColor3 = chestState.passSweep and ON_BG or OFF_BG
	tpBtn.Text = chestState.teleportFallback and "ON" or "OFF"
	tpBtn.BackgroundColor3 = chestState.teleportFallback and ON_BG or OFF_BG
end

autoBtn.Activated:Connect(function()
	chestState.autoCollect = not chestState.autoCollect
	saveConfig()
	refreshChestButtons()
	addActivity(
		"Auto chest collect " .. (chestState.autoCollect and "ON" or "OFF"),
		chestState.autoCollect and "ok" or "info"
	)
end)

passBtn.Activated:Connect(function()
	chestState.passSweep = not chestState.passSweep
	if chestState.passSweep then
		chestState.nextPass = 0
	end
	saveConfig()
	refreshChestButtons()
	addActivity("Pass sweep " .. (chestState.passSweep and "ON" or "OFF"), chestState.passSweep and "ok" or "info")
end)

tpBtn.Activated:Connect(function()
	chestState.teleportFallback = not chestState.teleportFallback
	saveConfig()
	refreshChestButtons()
	addActivity("Teleport fallback " .. (chestState.teleportFallback and "ON" or "OFF"), "info")
end)

local islandSig = ""

local function refreshIslands()
	local islands = scanIslands()
	local ready = 0
	local parts = {}
	for _, info in ipairs(islands) do
		local isReady = chestReady(info)
		if isReady then
			ready += 1
		end
		parts[#parts + 1] = info.name .. "|" .. info.world .. "|" .. (isReady and "1" or "0")
	end
	local sig = table.concat(parts, ";")
	if sig ~= islandSig then
		islandSig = sig
		for _, child in ipairs(islandList:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		if #islands == 0 then
			label(islandList, {
				Text = "No chest islands under Workspace.FloatingIslands.",
				Position = UDim2.fromOffset(8, 0),
				Size = UDim2.new(1, -16, 0, 22),
				TextSize = 11,
				TextColor3 = COLORS.muted,
				LayoutOrder = 1,
			})
		else
			for index, info in ipairs(islands) do
				local isReady = chestReady(info)
				local row = mk("Frame", {
					Size = UDim2.new(1, 0, 0, 22),
					BackgroundTransparency = 1,
					LayoutOrder = index,
				}, islandList)
				label(row, {
					Text = info.name,
					Position = UDim2.fromOffset(8, 0),
					Size = UDim2.new(0, 190, 1, 0),
					Font = FONT_MED,
					TextSize = 11,
				})
				label(row, {
					Text = info.world,
					Position = UDim2.fromOffset(204, 0),
					Size = UDim2.new(0, 140, 1, 0),
					TextSize = 11,
					TextColor3 = COLORS.muted,
				})
				label(row, {
					Text = isReady and "Ready" or "Cooldown",
					Position = UDim2.new(1, -76, 0, 0),
					Size = UDim2.fromOffset(68, 22),
					TextSize = 11,
					TextXAlignment = Enum.TextXAlignment.Right,
					TextColor3 = isReady and COLORS.good or COLORS.muted,
				})
			end
		end
	end
	islandsInfo.Text = string.format("%d found · %d ready", #islands, ready)
	return #islands, ready
end

-- Debug buttons

local function refreshSpyButtons()
	spyToggle.Text = Spy.Enabled and "Spy: ON" or "Spy: OFF"
	spyToggle.BackgroundColor3 = Spy.Enabled and ON_BG or Color3.fromRGB(70, 38, 46)
end

local function renderSpyLogs()
	local logs = Spy.Logs
	local lines = {}
	local start = math.max(1, #logs - Spy.UiMaxLines + 1)
	for i = #logs, start, -1 do
		lines[#lines + 1] = renderEntry(logs[i])
	end
	spyLog.Text = table.concat(lines, "\n")
	spyCount.Text = tostring(#logs) .. " logs"
end

local function renderActivity()
	for _, child in ipairs(activityList:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local count = #activity
	local first = math.max(1, count - 2)
	local rowIndex = 0
	for i = first, count do
		local entry = activity[i]
		rowIndex += 1
		local row = mk("Frame", {
			Size = UDim2.new(1, 0, 0, 18),
			Position = UDim2.fromOffset(0, (rowIndex - 1) * 18),
			BackgroundTransparency = 1,
		}, activityList)
		local dot = mk("Frame", {
			Size = UDim2.fromOffset(6, 6),
			Position = UDim2.fromOffset(8, 6),
			BackgroundColor3 = kindColor(entry.kind),
			BorderSizePixel = 0,
		}, row)
		uiCorner(dot, 1)
		label(row, {
			Text = entry.time,
			Position = UDim2.fromOffset(22, 0),
			Size = UDim2.fromOffset(62, 18),
			Font = FONT_CODE,
			TextSize = 10,
			TextColor3 = COLORS.muted,
		})
		label(row, {
			Text = entry.text,
			Position = UDim2.fromOffset(88, 0),
			Size = UDim2.new(1, -96, 0, 18),
			TextSize = 11,
			TextColor3 = COLORS.text,
		})
	end
end

spyToggle.Activated:Connect(function()
	Spy.Enabled = not Spy.Enabled
	saveConfig()
	refreshSpyButtons()
	addActivity("Remote spy " .. (Spy.Enabled and "ON" or "OFF"), Spy.Enabled and "ok" or "info")
end)

spyCopy.Activated:Connect(function()
	local copied = copyText(Spy.Export())
	addActivity(
		copied and ("Copied " .. tostring(#Spy.Logs) .. " spy logs") or "Clipboard unavailable",
		copied and "ok" or "warn"
	)
end)

spyClear.Activated:Connect(function()
	Spy.Clear()
	spyLog.Text = ""
	spyCount.Text = "0 logs"
	addActivity("Cleared spy logs", "info")
end)

activityCopy.Activated:Connect(function()
	local lines = {}
	for _, entry in ipairs(activity) do
		lines[#lines + 1] = entry.time .. "  " .. entry.text
	end
	local copied = copyText(table.concat(lines, "\n"))
	addActivity(copied and "Copied activity log" or "Clipboard unavailable", copied and "ok" or "warn")
end)

local function runSelfTest()
	local lines = {}
	local passed = 0
	local total = 0
	local function check(name, ok)
		total += 1
		if ok then
			passed += 1
		end
		lines[#lines + 1] = (ok and "[PASS] " or "[FAIL] ") .. name
		addActivity((ok and "Self-test PASS: " or "Self-test FAIL: ") .. name, ok and "ok" or "warn")
	end
	check("NetworkRemoteEvent present", ReplicatedStorage:FindFirstChild("NetworkRemoteEvent") ~= nil)
	check("NetworkRemoteFunction present", ReplicatedStorage:FindFirstChild("NetworkRemoteFunction") ~= nil)
	check("Spy hooks installed", Spy.Hooked == true)
	local islands = scanIslands()
	check("Chest islands found (" .. #islands .. ")", #islands > 0)
	check("GetPlayerPasses resolved (" .. chestState.pass .. ")", chestState.pass ~= "?")
	local copied = copyText(table.concat(lines, "\n"))
	selfTestInfo.Text =
		string.format("%d/%d checks passed · report %s", passed, total, copied and "copied" or "not copied")
end

selfTestBtn.Activated:Connect(runSelfTest)

versionBtn.Activated:Connect(function()
	versionBtn.Text = "Checking..."
	task.spawn(function()
		local ok, body = pcall(function()
			return game:HttpGet(HUB_RAW_URL)
		end)
		if not ok then
			ok, body = pcall(function()
				return game:HttpGetAsync(HUB_RAW_URL)
			end)
		end
		if ok and type(body) == "string" then
			local hosted = tonumber(body:match("hub%-version:%s*(%d+)"))
			if hosted then
				if hosted > HUB_VERSION then
					versionInfo.Text = string.format("Local v%d | Hosted v%d (update available)", HUB_VERSION, hosted)
					addActivity(string.format("Update available: local v%d, hosted v%d", HUB_VERSION, hosted), "warn")
				else
					versionInfo.Text = string.format("Local v%d | Hosted v%d (up to date)", HUB_VERSION, hosted)
					addActivity(string.format("Version %d is up to date", HUB_VERSION), "ok")
				end
			else
				versionInfo.Text = string.format("Local v%d | Hosted: version marker missing", HUB_VERSION)
				addActivity("Update check: version marker missing", "warn")
			end
		else
			versionInfo.Text = string.format("Local v%d | Hosted: check failed", HUB_VERSION)
			addActivity("Update check failed", "warn")
		end
		versionBtn.Text = "Check update"
	end)
end)

-- Window controls + keybind

minimizeBtn.Activated:Connect(togglePanel)
closeBtn.Activated:Connect(destroy)

trackConn(UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightShift then
		togglePanel()
	end
end))

local iconPressing = false
local iconMoved = false
local iconPressPos
local iconStartPos

trackConn(showBtn.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		iconPressing = true
		iconMoved = false
		iconPressPos = input.Position
		iconStartPos = showBtn.Position
		local endConn
		endConn = input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End then
				iconPressing = false
				endConn:Disconnect()
				if not iconMoved then
					togglePanel()
				end
			end
		end)
	end
end))

trackConn(UserInputService.InputChanged:Connect(function(input)
	if
		iconPressing
		and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch)
	then
		local delta = input.Position - iconPressPos
		if not iconMoved and delta.Magnitude >= 6 then
			iconMoved = true
		end
		if iconMoved then
			local size = viewport()
			local x = math.clamp(iconStartPos.X.Offset + delta.X, 0, math.max(0, size.X - 46))
			local y = math.clamp(iconStartPos.Y.Offset + delta.Y, 0, math.max(0, size.Y - 46))
			showBtn.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
		end
	end
end))

-- Start

setTab(activeTab)
refreshChestButtons()
refreshEventUI()
refreshSpyButtons()
addActivity("Panel loaded", "info")
addActivity("Ready for self-test", "info")
renderActivity()
renderSpyLogs()
refreshIslands()

task.spawn(function()
	local lastActivity = activitySeq
	local lastSpyEnabled = Spy.Enabled
	local lastSpySig = tostring(#Spy.Logs) .. ":" .. (Spy.Logs[#Spy.Logs] and Spy.Logs[#Spy.Logs].id or 0)
	while not uiState.stopped and gui.Parent do
		local total, ready = refreshIslands()
		refreshEventUI()
		if Spy.Enabled ~= lastSpyEnabled then
			lastSpyEnabled = Spy.Enabled
			refreshSpyButtons()
		end
		local logs = Spy.Logs
		local lastId = logs[#logs] and logs[#logs].id or 0
		local sig = tostring(#logs) .. ":" .. tostring(lastId)
		if sig ~= lastSpySig then
			lastSpySig = sig
			renderSpyLogs()
		end
		if activitySeq ~= lastActivity then
			lastActivity = activitySeq
			renderActivity()
		end
		footerStats.Text =
			string.format("Islands %d   Ready %d   Sent %d   Pass %s", total, ready, chestState.sent, chestState.pass)
		task.wait(0.35)
	end
end)
