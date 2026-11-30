-- c:\Users\Earl\OneDrive\Documents\agjb\auto_recon.lua
-- Auto-Recon Collector + Upgraded RemoteSpy (Outbound + Inbound + Buffer Preview + Caller Trace + Local DB Sync)
-- Target: Roblox Client (Luau / Medium Executor / Windows x64)
-- Usage:
--   1. Start recon_server.py on your PC (http://127.0.0.1:8765).
--   2. Execute this script in any Roblox game.
--   3. Play normally for ~30 seconds (attack, open upgrade/shop, interact).
--   4. Data auto-flushes every 5s to recon_server.py -> games/<PlaceId>_<GameName>.md
--   5. Press RightShift to toggle the compact status HUD.

local ENDPOINT = "http://127.0.0.1:8765/ingest"
local FLUSH_INTERVAL = 5

local cloneref = cloneref or function(inst) return inst end
local newcclosure = newcclosure or function(fn) return fn end
local checkcaller = checkcaller or function() return false end
local getcallingscript = getcallingscript or function() return nil end
local identifyexecutor = identifyexecutor or getexecutorname or function() return "Unknown" end
local httpRequest = request or http_request or (syn and syn.request) or (http and http.request)
local writefileFn = writefile

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local HttpService = cloneref(game:GetService("HttpService"))
local MarketplaceService = cloneref(game:GetService("MarketplaceService"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local CoreGui = cloneref(game:GetService("CoreGui"))

local LocalPlayer = Players.LocalPlayer

if getgenv and getgenv()._AutoReconUnload then
    pcall(getgenv()._AutoReconUnload)
end

local unloaded = false
local paused = false
local captureInbound = true
local pendingCalls = {}
local seenCallers = {}
local callerSnapshots = {}
local totalSent = 0
local inboundConns = {}
local uiConns = {}

local function getUiParent()
    if type(gethui) == "function" then
        local ok, res = pcall(gethui)
        if ok and res then return res end
    end
    local okCore = pcall(function() return CoreGui.Name end)
    if okCore then return CoreGui end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local function getGameName()
    local ok, info = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
    end)
    if ok and info and info.Name then
        return tostring(info.Name)
    end
    return "Place_" .. tostring(game.PlaceId)
end

local GAME_NAME = getGameName()

local function getInstancePath(inst)
    if typeof(inst) ~= "Instance" then return tostring(inst) end
    if inst == game then return "game" end
    local parts = {}
    local cur = inst
    while cur and cur ~= game do
        local name = cur.Name
        if cur.Parent == game then
            table.insert(parts, 1, string.format('game:GetService("%s")', cur.ClassName))
        elseif name:match("^[%a_][%w_]*$") then
            table.insert(parts, 1, "." .. name)
        else
            table.insert(parts, 1, string.format("[%q]", name))
        end
        cur = cur.Parent
    end
    return #parts > 0 and table.concat(parts, "") or ("nil --[[" .. inst.Name .. "]]")
end

local function formatBuffer(buf)
    local okLen, len = pcall(buffer.len, buf)
    if not okLen then return '"<buffer>"' end
    local maxBytes = math.min(len, 48)
    local hex = {}
    local ascii = {}
    for i = 0, maxBytes - 1 do
        local b = buffer.readu8(buf, i)
        table.insert(hex, string.format("%02X", b))
        table.insert(ascii, (b >= 32 and b <= 126) and string.char(b) or ".")
    end
    local suffix = len > maxBytes and (" ... +" .. tostring(len - maxBytes) .. "B") or ""
    return string.format('"<buffer %dB hex=%s ascii=%s%s>"', len, table.concat(hex, " "), table.concat(ascii, ""), suffix)
end

local function serializeValue(val, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if depth > 4 then return '"<max depth>"' end

    local t = typeof(val)
    if t == "nil" then return "nil"
    elseif t == "boolean" or t == "number" then return tostring(val)
    elseif t == "string" then
        local s = #val > 120 and (val:sub(1, 120) .. "...") or val
        return string.format("%q", s)
    elseif t == "Instance" then return getInstancePath(val)
    elseif t == "buffer" then return formatBuffer(val)
    elseif t == "Vector3" then return string.format("Vector3.new(%.2f, %.2f, %.2f)", val.X, val.Y, val.Z)
    elseif t == "Vector2" then return string.format("Vector2.new(%.2f, %.2f)", val.X, val.Y)
    elseif t == "CFrame" then
        local p = val.Position
        return string.format("CFrame.new(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
    elseif t == "Color3" then
        return string.format("Color3.fromRGB(%d, %d, %d)", math.floor(val.R * 255 + 0.5), math.floor(val.G * 255 + 0.5), math.floor(val.B * 255 + 0.5))
    elseif t == "EnumItem" then return tostring(val)
    elseif t == "table" then
        if seen[val] then return '"<cyclic>"' end
        seen[val] = true
        local parts = {}
        local count = 0
        for k, v in pairs(val) do
            count += 1
            if count > 20 then
                table.insert(parts, "--[[...more]]")
                break
            end
            local keyStr = (type(k) == "string" and k:match("^[%a_][%w_]*$"))
                and k
                or ("[" .. serializeValue(k, depth + 1, seen) .. "]")
            table.insert(parts, keyStr .. " = " .. serializeValue(v, depth + 1, seen))
        end
        seen[val] = nil
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return string.format('"%s(%s)"', t, tostring(val))
end

local function serializeArgs(args)
    local out = {}
    for i = 1, #args do
        table.insert(out, serializeValue(args[i], 0, {}))
    end
    return table.concat(out, ", ")
end

local function snapshotCallerScript(scriptInst)
    if typeof(scriptInst) ~= "Instance" then return end
    local path = getInstancePath(scriptInst)
    if seenCallers[path] then return end
    seenCallers[path] = true

    local consts = {}
    if type(getgc) == "function" and type(getconstants) == "function" then
        local ok, gc = pcall(getgc, false)
        if ok and type(gc) == "table" then
            local found = 0
            for _, obj in ipairs(gc) do
                if type(obj) == "function" then
                    local okEnv, env = pcall(getfenv, obj)
                    if okEnv and type(env) == "table" and rawget(env, "script") == scriptInst then
                        local okC, cList = pcall(getconstants, obj)
                        if okC and type(cList) == "table" then
                            for _, c in pairs(cList) do
                                if type(c) == "string" and #c >= 2 and #c <= 64 then
                                    consts[c] = true
                                    found += 1
                                    if found >= 60 then break end
                                end
                            end
                        end
                    end
                end
                if found >= 60 then break end
            end
        end
    end

    local constArr = {}
    for k in pairs(consts) do table.insert(constArr, k) end
    table.sort(constArr)
    table.insert(callerSnapshots, { path = path, constants = constArr })
end

local function recordCall(direction, method, remote, callerPath, args)
    if paused or unloaded then return end
    local remotePath = getInstancePath(remote)
    local argsLua = serializeArgs(args)
    local sig = direction .. "|" .. method .. "|" .. remotePath .. "|" .. argsLua

    local existing = pendingCalls[sig]
    if existing then
        existing.count += 1
    else
        local replay = direction == "OUT"
            and string.format("%s:%s(%s)", remotePath, method, argsLua)
            or string.format("-- [INBOUND] %s.OnClientEvent(%s)", remotePath, argsLua)
        pendingCalls[sig] = {
            direction = direction,
            method = method,
            remote = remotePath,
            caller = callerPath,
            args = argsLua,
            replay = replay,
            count = 1,
        }
    end
end

-- World & Remote Scanner
local function scanWorld()
    local remotes = {}
    local roots = { ReplicatedStorage, workspace, LocalPlayer }
    for _, root in ipairs(roots) do
        for _, inst in ipairs(root:GetDescendants()) do
            local c = inst.ClassName
            if c == "RemoteEvent" or c == "UnreliableRemoteEvent" or c == "RemoteFunction" then
                table.insert(remotes, { class = c, path = getInstancePath(inst), inst = inst })
            end
        end
    end

    local folderMap = {}
    local prompts, clicks, touches = {}, {}, {}
    for _, inst in ipairs(workspace:GetDescendants()) do
        if inst:IsA("Humanoid") and inst.Parent and inst.Parent:IsA("Model") then
            local model = inst.Parent
            if not Players:GetPlayerFromCharacter(model) then
                local folderPath = model.Parent and getInstancePath(model.Parent) or "workspace"
                folderMap[folderPath] = folderMap[folderPath] or { folder = folderPath, count = 0, sample = model.Name }
                folderMap[folderPath].count += 1
            end
        elseif inst:IsA("ProximityPrompt") then
            table.insert(prompts, getInstancePath(inst))
        elseif inst:IsA("ClickDetector") then
            table.insert(clicks, getInstancePath(inst))
        elseif inst:IsA("TouchTransmitter") and inst.Parent then
            table.insert(touches, getInstancePath(inst.Parent))
        end
    end

    local entities = {}
    for _, v in pairs(folderMap) do table.insert(entities, v) end

    local attrs = {
        LocalPlayer = LocalPlayer:GetAttributes(),
        Character = LocalPlayer.Character and LocalPlayer.Character:GetAttributes() or {},
    }

    return remotes, entities, { prompts = prompts, clicks = clicks, touches = touches }, attrs
end

-- Hook Outbound (__namecall)
local oldNamecall = nil
if type(hookmetamethod) == "function" then
    oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod and getnamecallmethod() or ""
        if not unloaded and not paused and not checkcaller() then
            if method == "FireServer" or method == "InvokeServer" then
                local okClass, isRemote = pcall(function()
                    return typeof(self) == "Instance"
                        and (self:IsA("RemoteEvent") or self:IsA("UnreliableRemoteEvent") or self:IsA("RemoteFunction"))
                end)
                if okClass and isRemote then
                    local callerInst = nil
                    pcall(function() callerInst = getcallingscript() end)
                    local callerPath = callerInst and getInstancePath(callerInst) or "unknown"
                    local args = { ... }
                    task.defer(function()
                        if callerInst then snapshotCallerScript(callerInst) end
                        recordCall("OUT", method, self, callerPath, args)
                    end)
                end
            end
        end
        return oldNamecall(self, ...)
    end))
end

-- Hook Inbound (OnClientEvent)
local function attachInboundHooks(remotes)
    for _, r in ipairs(remotes) do
        local inst = r.inst
        if inst and (inst:IsA("RemoteEvent") or inst:IsA("UnreliableRemoteEvent")) then
            local ok, conn = pcall(function()
                return inst.OnClientEvent:Connect(function(...)
                    if not captureInbound or paused or unloaded then return end
                    recordCall("IN", "OnClientEvent", inst, "Server", { ... })
                end)
            end)
            if ok and conn then
                table.insert(inboundConns, conn)
            end
        end
    end
end

-- Compact Status HUD
local gui = Instance.new("ScreenGui")
gui.Name = "AutoReconHUD"
gui.ResetOnSpawn = false
gui.Parent = getUiParent()

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(290, 96)
frame.Position = UDim2.new(1, -306, 0, 16)
frame.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -16, 0, 22)
title.Position = UDim2.fromOffset(8, 6)
title.BackgroundTransparency = 1
title.Text = "AutoRecon DB Sync  [RightShift]"
title.TextColor3 = Color3.fromRGB(110, 220, 160)
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local statusLbl = Instance.new("TextLabel")
statusLbl.Size = UDim2.new(1, -16, 0, 20)
statusLbl.Position = UDim2.fromOffset(8, 28)
statusLbl.BackgroundTransparency = 1
statusLbl.Text = "Initializing..."
statusLbl.TextColor3 = Color3.fromRGB(215, 220, 230)
statusLbl.Font = Enum.Font.Code
statusLbl.TextSize = 12
statusLbl.TextXAlignment = Enum.TextXAlignment.Left
statusLbl.Parent = frame

local function makeBtn(text, x, w, color, onClick)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(w, 26)
    b.Position = UDim2.fromOffset(x, 58)
    b.BackgroundColor3 = color
    b.Text = text
    b.TextColor3 = Color3.fromRGB(255, 255, 255)
    b.Font = Enum.Font.GothamSemibold
    b.TextSize = 12
    b.Parent = frame
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    table.insert(uiConns, b.MouseButton1Click:Connect(onClick))
    return b
end

local initialRemotes, initialEntities, initialInteractables, initialAttrs = scanWorld()
attachInboundHooks(initialRemotes)

local function flushNow(includeWorld)
    if unloaded then return end
    local callsArr = {}
    for sig, entry in pairs(pendingCalls) do
        table.insert(callsArr, entry)
        pendingCalls[sig] = nil
    end

    local remotesOut, entitiesOut, interOut, attrsOut
    if includeWorld then
        local rList, eList, iMap, aMap = scanWorld()
        remotesOut = {}
        for _, r in ipairs(rList) do
            table.insert(remotesOut, { class = r.class, path = r.path })
        end
        entitiesOut = eList
        interOut = iMap
        attrsOut = aMap
    end

    if not includeWorld and #callsArr == 0 and #callerSnapshots == 0 then
        return
    end

    local scriptsOut = callerSnapshots
    callerSnapshots = {}

    local payload = {
        placeId = game.PlaceId,
        gameId = game.GameId,
        gameName = GAME_NAME,
        executor = tostring(identifyexecutor()),
        remotes = remotesOut,
        entities = entitiesOut,
        interactables = interOut,
        attributes = attrsOut,
        calls = callsArr,
        scripts = scriptsOut,
    }

    local okEnc, jsonBody = pcall(function()
        return HttpService:JSONEncode(payload)
    end)
    if not okEnc then
        statusLbl.Text = "JSON encode error"
        return
    end

    if type(httpRequest) == "function" then
        local okReq, res = pcall(httpRequest, {
            Url = ENDPOINT,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = jsonBody,
        })
        if okReq and res and (res.StatusCode == 200 or res.Success) then
            totalSent += #callsArr
            statusLbl.Text = string.format("Synced OK | Calls sent: %d", totalSent)
        else
            statusLbl.Text = "Server offline (start recon_server.py)"
        end
    elseif type(writefileFn) == "function" then
        local fname = string.format("recon_%d.json", game.PlaceId)
        pcall(writefileFn, fname, jsonBody)
        totalSent += #callsArr
        statusLbl.Text = "Saved local file: " .. fname
    else
        statusLbl.Text = "No request() or writefile() available"
    end
end

makeBtn("Flush", 8, 82, Color3.fromRGB(45, 130, 90), function()
    task.spawn(flushNow, true)
end)

local pauseBtn
pauseBtn = makeBtn("Pause", 98, 86, Color3.fromRGB(70, 80, 105), function()
    paused = not paused
    pauseBtn.Text = paused and "Resume" or "Pause"
    statusLbl.Text = paused and "Paused" or "Capturing..."
end)

local function unload()
    if unloaded then return end
    unloaded = true
    for _, c in ipairs(inboundConns) do pcall(function() c:Disconnect() end) end
    for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
    if oldNamecall and type(hookmetamethod) == "function" then
        pcall(hookmetamethod, game, "__namecall", oldNamecall)
    end
    pcall(function() gui:Destroy() end)
    if getgenv then getgenv()._AutoReconUnload = nil end
end

makeBtn("Unload", 192, 90, Color3.fromRGB(150, 55, 55), unload)

table.insert(uiConns, UserInputService.InputBegan:Connect(function(input, gp)
    if not gp and input.KeyCode == Enum.KeyCode.RightShift then
        frame.Visible = not frame.Visible
    end
end))

if getgenv then getgenv()._AutoReconUnload = unload end

-- Initial full world push + periodic flush loop
task.spawn(function()
    flushNow(true)
    while not unloaded do
        task.wait(FLUSH_INTERVAL)
        if not paused and not unloaded then
            flushNow(false)
        end
    end
end)
