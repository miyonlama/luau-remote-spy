--!nocheck
-- Remote Spy: client-side remote traffic logger with an on-screen UI.

local genv = (typeof(getgenv) == "function" and getgenv()) or _G
local typeof_ = typeof or type
local cc = (typeof(newcclosure) == "function") and newcclosure or function(f) return f end
local unpack_ = table.unpack or unpack

local function pack(...)
    return { n = select("#", ...), ... }
end

local Spy = {}
Spy.Logs = {}
Spy.Enabled = true
Spy.Verbose = false
Spy.MaxLogs = 500
Spy.UiMaxLines = 80
genv.RemoteSpy = Spy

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

local sequence = 0

local function addLog(direction, method, remote, argsPack)
    if not Spy.Enabled then
        return nil
    end
    sequence += 1
    local entry = {
        id = sequence,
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

local function resultSuffix(entry)
    local result = entry.result
    if result and (result.n or 0) > 0 then
        return " -> " .. formatPack(result)
    end
    return ""
end

local function renderEntry(entry)
    if entry._render == nil or entry._renderResult ~= entry.result then
        entry._render = string.format(
            "[RemoteSpy #%d] %s %s:%s%s%s",
            entry.id,
            entry.direction,
            entry.name,
            entry.method,
            formatPack(entry.args),
            resultSuffix(entry)
        )
        entry._renderResult = entry.result
    end
    return entry._render
end

local function printEntry(entry)
    if not Spy.Verbose or not entry then
        return
    end
    pcall(function()
        print(renderEntry(entry))
    end)
end

Spy.Clear = function()
    table.clear(Spy.Logs)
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

Spy.Export = function()
    local lines = {}
    for _, entry in ipairs(Spy.Logs) do
        lines[#lines + 1] = renderEntry(entry)
    end
    return table.concat(lines, "\n")
end

local function incomingHandler(remote, method, callback)
    return function(...)
        local args = pack(...)
        local entry = addLog("Incoming", method, remote, args)
        printEntry(entry)
        local results = pack(callback(...))
        if entry then
            entry.result = results
        end
        return unpack_(results, 1, results.n)
    end
end

local function wrapOnClientEvent(remote, signal)
    return setmetatable({}, {
        __index = function(_, key)
            if key == "Connect" or key == "Once" or key == "ConnectParallel" then
                local connect = signal[key]
                return function(_, callback)
                    if type(callback) ~= "function" then
                        return connect(signal, callback)
                    end
                    return connect(signal, incomingHandler(remote, "OnClientEvent", callback))
                end
            elseif key == "Wait" then
                return function(_)
                    local args = pack(signal:Wait())
                    local entry = addLog("Incoming", "OnClientEvent", remote, args)
                    printEntry(entry)
                    return unpack_(args, 1, args.n)
                end
            end
            local value = signal[key]
            if type(value) == "function" then
                return function(_, ...)
                    local results = pack(value(signal, ...))
                    return unpack_(results, 1, results.n)
                end
            end
            return value
        end,
    })
end

local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", cc(function(self, ...)
    if not Spy.Enabled then
        return oldNamecall(self, ...)
    end
    local method = getnamecallmethod()
    if (method == "FireServer" or method == "InvokeServer") and typeof_(self) == "Instance" then
        local args = pack(...)
        local entry = addLog("Outgoing", method, self, args)
        local results = pack(oldNamecall(self, ...))
        if entry then
            entry.result = results
            printEntry(entry)
        end
        return unpack_(results, 1, results.n)
    end
    return oldNamecall(self, ...)
end))

local oldIndex
oldIndex = hookmetamethod(game, "__index", cc(function(self, key)
    if not Spy.Enabled or key ~= "OnClientEvent" then
        return oldIndex(self, key)
    end
    local value = oldIndex(self, key)
    if typeof_(self) == "Instance" then
        local ok, isRemote = pcall(function()
            return self:IsA("RemoteEvent") or self:IsA("UnreliableRemoteEvent")
        end)
        if ok and isRemote then
            return wrapOnClientEvent(self, value)
        end
    end
    return value
end))

local function createUI()
    local parent
    if typeof(gethui) == "function" then
        local ok, result = pcall(gethui)
        if ok and result then
            parent = result
        end
    end
    if not parent then
        local ok, result = pcall(function()
            return game:GetService("CoreGui")
        end)
        if ok and result then
            parent = result
        end
    end
    if not parent then
        parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
    end

    local existing = parent:FindFirstChild("RemoteSpyUI")
    if existing then
        existing:Destroy()
    end

    local function screenSize()
        local cam = workspace.CurrentCamera
        local size = cam and cam.ViewportSize or Vector2.new(1280, 720)
        if size.X <= 0 or size.Y <= 0 then
            size = Vector2.new(1280, 720)
        end
        return size
    end

    local screen = screenSize()
    local mainWidth = math.clamp(math.floor(screen.X * 0.45), 300, 460)
    local mainHeight = math.clamp(math.floor(screen.Y * 0.52), 210, 320)
    local iconSize = 46

    local gui = Instance.new("ScreenGui")
    gui.Name = "RemoteSpyUI"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = parent

    local main = Instance.new("Frame")
    main.Name = "Main"
    main.Size = UDim2.new(0, mainWidth, 0, mainHeight)
    main.Position = UDim2.new(
        0,
        math.floor((screen.X - mainWidth) / 2),
        0,
        math.floor((screen.Y - mainHeight) / 2)
    )
    main.BackgroundColor3 = Color3.fromRGB(18, 20, 26)
    main.BorderSizePixel = 0
    main.Parent = gui

    local mainCorner = Instance.new("UICorner")
    mainCorner.CornerRadius = UDim.new(0, 8)
    mainCorner.Parent = main

    local mainStroke = Instance.new("UIStroke")
    mainStroke.Color = Color3.fromRGB(55, 60, 75)
    mainStroke.Thickness = 1
    mainStroke.Parent = main

    local bar = Instance.new("Frame")
    bar.Name = "TitleBar"
    bar.Size = UDim2.new(1, 0, 0, 26)
    bar.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
    bar.BorderSizePixel = 0
    bar.Parent = main

    local barCorner = Instance.new("UICorner")
    barCorner.CornerRadius = UDim.new(0, 8)
    barCorner.Parent = bar

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Position = UDim2.new(0, 10, 0, 0)
    title.Size = UDim2.new(0, 160, 1, 0)
    title.Font = Enum.Font.GothamBold
    title.Text = "Remote Spy"
    title.TextSize = 12
    title.TextColor3 = Color3.fromRGB(235, 238, 245)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = bar

    local statusLabel = Instance.new("TextLabel")
    statusLabel.BackgroundTransparency = 1
    statusLabel.AnchorPoint = Vector2.new(1, 0.5)
    statusLabel.Position = UDim2.new(1, -10, 0.5, 0)
    statusLabel.Size = UDim2.new(0, 160, 1, 0)
    statusLabel.Font = Enum.Font.Gotham
    statusLabel.TextSize = 11
    statusLabel.TextColor3 = Color3.fromRGB(150, 160, 180)
    statusLabel.TextXAlignment = Enum.TextXAlignment.Right
    statusLabel.Text = "0 logs"
    statusLabel.Parent = bar

    local controls = Instance.new("Frame")
    controls.BackgroundTransparency = 1
    controls.Position = UDim2.new(0, 10, 0, 32)
    controls.Size = UDim2.new(1, -20, 0, 24)
    controls.Parent = main

    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Horizontal
    layout.Padding = UDim.new(0, 6)
    layout.VerticalAlignment = Enum.VerticalAlignment.Center
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = controls

    local function makeButton(text, width, order)
        local button = Instance.new("TextButton")
        button.Size = UDim2.new(0, width, 1, 0)
        button.BackgroundColor3 = Color3.fromRGB(42, 46, 60)
        button.BorderSizePixel = 0
        button.Font = Enum.Font.GothamMedium
        button.TextSize = 11
        button.TextColor3 = Color3.fromRGB(235, 238, 245)
        button.Text = text
        button.LayoutOrder = order
        button.Parent = controls
        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 5)
        corner.Parent = button
        return button
    end

    local toggleBtn = makeButton("Spy: ON", 74, 1)
    local copyBtn = makeButton("Copy Logs", 84, 2)
    local clearBtn = makeButton("Clear Logs", 84, 3)

    local scroll = Instance.new("ScrollingFrame")
    scroll.Name = "LogView"
    scroll.Position = UDim2.new(0, 10, 0, 62)
    scroll.Size = UDim2.new(1, -20, 1, -70)
    scroll.BackgroundColor3 = Color3.fromRGB(12, 14, 18)
    scroll.BorderSizePixel = 0
    scroll.ScrollBarThickness = 5
    scroll.ScrollBarImageColor3 = Color3.fromRGB(90, 95, 115)
    scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
    scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
    scroll.Parent = main

    local scrollCorner = Instance.new("UICorner")
    scrollCorner.CornerRadius = UDim.new(0, 5)
    scrollCorner.Parent = scroll

    local content = Instance.new("TextLabel")
    content.Name = "Content"
    content.BackgroundTransparency = 1
    content.Position = UDim2.new(0, 6, 0, 4)
    content.Size = UDim2.new(1, -12, 0, 0)
    content.AutomaticSize = Enum.AutomaticSize.Y
    content.Font = Enum.Font.Code
    content.TextSize = 11
    content.TextColor3 = Color3.fromRGB(205, 212, 225)
    content.TextXAlignment = Enum.TextXAlignment.Left
    content.TextYAlignment = Enum.TextYAlignment.Top
    content.TextWrapped = true
    content.Text = ""
    content.Parent = scroll

    local icon = Instance.new("TextButton")
    icon.Name = "PanelToggleIcon"
    icon.Size = UDim2.new(0, iconSize, 0, iconSize)
    icon.Position = UDim2.new(0, screen.X - iconSize - 14, 0, math.floor(screen.Y * 0.3))
    icon.BackgroundColor3 = Color3.fromRGB(42, 46, 60)
    icon.BorderSizePixel = 0
    icon.AutoButtonColor = false
    icon.Font = Enum.Font.GothamBold
    icon.TextSize = 11
    icon.TextColor3 = Color3.fromRGB(240, 244, 250)
    icon.Text = "Hide"
    icon.ZIndex = 5
    icon.Parent = gui

    local iconCorner = Instance.new("UICorner")
    iconCorner.CornerRadius = UDim.new(1, 0)
    iconCorner.Parent = icon

    local iconStroke = Instance.new("UIStroke")
    iconStroke.Thickness = 2
    iconStroke.Color = Color3.fromRGB(110, 120, 150)
    iconStroke.Parent = icon

    local function refreshIcon()
        icon.Text = main.Visible and "Hide" or "Show"
        icon.BackgroundColor3 = main.Visible
            and Color3.fromRGB(42, 46, 60)
            or Color3.fromRGB(34, 120, 72)
        iconStroke.Color = main.Visible
            and Color3.fromRGB(110, 120, 150)
            or Color3.fromRGB(120, 220, 160)
    end

    local function togglePanel()
        main.Visible = not main.Visible
        refreshIcon()
    end

    local function refreshState()
        local enabled = Spy.Enabled
        toggleBtn.Text = enabled and "Spy: ON" or "Spy: OFF"
        toggleBtn.BackgroundColor3 = enabled
            and Color3.fromRGB(34, 120, 72)
            or Color3.fromRGB(110, 45, 45)
    end

    local function toggleSpy()
        Spy.Enabled = not Spy.Enabled
        refreshState()
    end

    refreshState()
    refreshIcon()

    toggleBtn.MouseButton1Click:Connect(toggleSpy)

    clearBtn.MouseButton1Click:Connect(function()
        Spy.Clear()
        content.Text = ""
        statusLabel.Text = "0 logs"
    end)

    local clipboard = (typeof(setclipboard) == "function" and setclipboard)
        or (typeof(toClipboard) == "function" and toClipboard)

    copyBtn.MouseButton1Click:Connect(function()
        local text = Spy.Export()
        local copied = false
        if clipboard then
            copied = pcall(clipboard, text)
        end
        if copied then
            statusLabel.Text = "Copied " .. tostring(#Spy.Logs) .. " logs"
        else
            statusLabel.Text = "Clipboard unavailable"
        end
    end)

    local userInputService = game:GetService("UserInputService")

    local mainDragging = false
    local mainPressPos
    local mainStartPos
    bar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            mainDragging = true
            mainPressPos = input.Position
            mainStartPos = main.Position
            local endConn
            endConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    mainDragging = false
                    endConn:Disconnect()
                end
            end)
        end
    end)

    local iconDragging = false
    local iconMoved = false
    local iconPressPos
    local iconStartPos
    local iconTouchInput
    icon.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            iconDragging = true
            iconMoved = false
            iconPressPos = input.Position
            iconStartPos = icon.Position
            iconTouchInput = input.UserInputType == Enum.UserInputType.Touch and input or nil
            local endConn
            endConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    iconDragging = false
                    endConn:Disconnect()
                    local wasTap = not iconMoved
                    iconTouchInput = nil
                    if wasTap then
                        togglePanel()
                    end
                end
            end)
        end
    end)

    userInputService.InputChanged:Connect(function(input)
        if mainDragging then
            if input.UserInputType == Enum.UserInputType.MouseMovement
                or input.UserInputType == Enum.UserInputType.Touch then
                local size = screenSize()
                local delta = input.Position - mainPressPos
                local x = math.clamp(
                    mainStartPos.X.Offset + delta.X,
                    0,
                    math.max(0, size.X - mainWidth)
                )
                local y = math.clamp(
                    mainStartPos.Y.Offset + delta.Y,
                    0,
                    math.max(0, size.Y - mainHeight)
                )
                main.Position = UDim2.new(0, x, 0, y)
            end
        end
        if iconDragging then
            local isMouse = input.UserInputType == Enum.UserInputType.MouseMovement
            local isTouch = input.UserInputType == Enum.UserInputType.Touch and input == iconTouchInput
            if isMouse or isTouch then
                local delta = input.Position - iconPressPos
                if not iconMoved and delta.Magnitude >= 6 then
                    iconMoved = true
                end
                if iconMoved then
                    local size = screenSize()
                    local x = math.clamp(
                        iconStartPos.X.Offset + delta.X,
                        0,
                        math.max(0, size.X - iconSize)
                    )
                    local y = math.clamp(
                        iconStartPos.Y.Offset + delta.Y,
                        0,
                        math.max(0, size.Y - iconSize)
                    )
                    icon.Position = UDim2.new(0, x, 0, y)
                end
            end
        end
    end)

    Spy.UI = gui

    task.spawn(function()
        local lastSig = ""
        local lastEnabled = Spy.Enabled
        while gui.Parent do
            task.wait(0.35)
            if Spy.Enabled ~= lastEnabled then
                lastEnabled = Spy.Enabled
                refreshState()
            end
            local logs = Spy.Logs
            local lastId = logs[#logs] and logs[#logs].id or 0
            local sig = tostring(#logs) .. ":" .. tostring(lastId)
            if sig ~= lastSig then
                lastSig = sig
                local lines = {}
                local start = math.max(1, #logs - Spy.UiMaxLines + 1)
                for i = #logs, start, -1 do
                    lines[#lines + 1] = renderEntry(logs[i])
                end
                content.Text = table.concat(lines, "\n")
                statusLabel.Text = tostring(#logs) .. " logs"
            end
        end
    end)
end

createUI()
