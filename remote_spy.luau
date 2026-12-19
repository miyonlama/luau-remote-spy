--!nocheck
-- Remote spy for Luau (client executor): logs outgoing and incoming remote traffic.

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
Spy.Verbose = true
Spy.MaxLogs = 500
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
    return string.format(
        "[RemoteSpy #%d] %s %s:%s%s%s",
        entry.id,
        entry.direction,
        entry.name,
        entry.method,
        formatPack(entry.args),
        resultSuffix(entry)
    )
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
    local value = oldIndex(self, key)
    if key == "OnClientEvent" and typeof_(self) == "Instance" then
        local ok, isRemote = pcall(function()
            return self:IsA("RemoteEvent") or self:IsA("UnreliableRemoteEvent")
        end)
        if ok and isRemote then
            return wrapOnClientEvent(self, value)
        end
    end
    return value
end))

local oldNewindex
pcall(function()
    oldNewindex = hookmetamethod(game, "__newindex", cc(function(self, key, value)
        if key == "OnClientInvoke" and type(value) == "function" and typeof_(self) == "Instance" then
            value = incomingHandler(self, "OnClientInvoke", value)
        end
        if oldNewindex then
            return oldNewindex(self, key, value)
        end
    end))
end)
