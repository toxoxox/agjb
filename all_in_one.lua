-- c:\Users\Earl\OneDrive\Documents\agjb\all_in_one.lua
-- Tox Hub — Modular Multi-Game Hub (Auto-Detect Game + Smart Skills + Performance + Black Screen AFK)
-- Supported Games:
--   [10761799890] [UPD] Anime Zombie Arena
--   [10774906753] Anime Zombie Survival (Lobby & Round)
--   [10774948213] Zombie Defense (Blaster)
--   [10775817418] Fight 999999 Noobs
--   [10774224502] Throw Anime Dice
-- GitHub one-liner:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/all_in_one.lua"))()

local modules = {
    games = {},
}

modules.db_bridge = function()
-- Reusable HTTP Bridge for sending recon dumps & remote captures to local recon_db_server.py (127.0.0.1:8765)
-- Usage:
--   1. Start `python recon_db_server.py` on Windows.
--   2. Execute this script in-game (or paste into autoexec) to expose `getgenv().ReconDB`.
--   3. Call `ReconDB.Send("my_script", "dump", text)` or `ReconDB.PushBatch(remotesTable)`.

local HttpService = game:GetService("HttpService")
local requestFn = request or http_request or (syn and syn.request) or (http and http.request)

local ENDPOINT = "http://127.0.0.1:8765/ingest"

local ReconDB = {}

function ReconDB.Send(source, kind, payload)
    if type(requestFn) ~= "function" then
        warn("[ReconDB] No HTTP request function available on this executor")
        return false, "no request function"
    end
    local body = HttpService:JSONEncode({
        source = tostring(source or "client"),
        kind = tostring(kind or "dump"),
        place_id = game.PlaceId,
        job_id = game.JobId,
        payload = payload,
    })
    local ok, res = pcall(requestFn, {
        Url = ENDPOINT,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
    return ok, res
end

function ReconDB.PushRemoteBatch(source, remoteEntries)
    if type(requestFn) ~= "function" then
        return false, "no request function"
    end
    local body = HttpService:JSONEncode({
        source = tostring(source or "remote_spy"),
        kind = "remote_batch",
        place_id = game.PlaceId,
        job_id = game.JobId,
        remotes = remoteEntries,
        payload = string.format("Batch of %d remote calls", #remoteEntries),
    })
    local ok, res = pcall(requestFn, {
        Url = ENDPOINT,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
    return ok, res
end

if getgenv then
    getgenv().ReconDB = ReconDB
end

-- Ping server on load to verify connection
local ok, res = ReconDB.Send("db_bridge", "heartbeat", "Connected from PlaceId=" .. tostring(game.PlaceId))
if ok then
    print("[ReconDB] Bridge active -> " .. ENDPOINT)
else
    warn("[ReconDB] Could not reach " .. ENDPOINT .. " (is recon_db_server.py running?)")
end

return ReconDB
end

modules.universal_recon = function()
-- Universal Roblox Game Recon & Script-Prep Toolkit (Game-Agnostic / Windows x64)
-- Usage:
--   1. Execute in ANY Roblox game. Press RightShift to hide/show.
--   2. Click "Run Full Recon" to map Remotes, Workspace entity folders, Prompts/ClickDetectors,
--      ModuleScript configs, and GC remote-action verbs. Copies report to clipboard + pushes to ReconDB (127.0.0.1:8765) if running.
--   3. Use "Live Spy" to capture FireServer/InvokeServer calls with copyable replay code.

local cloneref = cloneref or function(inst) return inst end
local newcclosure = newcclosure or function(fn) return fn end
local checkcaller = checkcaller or function() return false end
local setclipboard = setclipboard or toclipboard or function() end

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local ReplicatedFirst = cloneref(game:GetService("ReplicatedFirst"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local RunService = cloneref(game:GetService("RunService"))
local HttpService = cloneref(game:GetService("HttpService"))
local CoreGui = cloneref(game:GetService("CoreGui"))
local TeleportService = cloneref(game:GetService("TeleportService"))

local LocalPlayer = Players.LocalPlayer
while not LocalPlayer do
    Players.PlayerAdded:Wait()
    LocalPlayer = Players.LocalPlayer
end

if getgenv and getgenv()._UniversalReconUnload then
    pcall(getgenv()._UniversalReconUnload)
end

local unloaded = false
local spyEnabled = false
local antiAfkEnabled = false
local noclipEnabled = false
local infJumpEnabled = false
local spyLogs = {}
local MAX_SPY_LOGS = 150

-- Safe UI parent
local function getUiParent()
    if type(gethui) == "function" then
        local ok, res = pcall(gethui)
        if ok and res then return res end
    end
    local okCore = pcall(function() return CoreGui.Name end)
    if okCore then return CoreGui end
    return LocalPlayer:WaitForChild("PlayerGui")
end

-- Serialization helpers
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
    return table.concat(parts, "")
end

local function serializeVal(val, depth)
    depth = depth or 0
    local t = typeof(val)
    if t == "string" then
        return string.format("%q", val)
    elseif t == "number" or t == "boolean" or t == "nil" then
        return tostring(val)
    elseif t == "Instance" then
        return getInstancePath(val)
    elseif t == "Vector3" then
        return string.format("Vector3.new(%.2f, %.2f, %.2f)", val.X, val.Y, val.Z)
    elseif t == "CFrame" then
        local p = val.Position
        return string.format("CFrame.new(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
    elseif t == "Color3" then
        return string.format("Color3.fromRGB(%d, %d, %d)", math.floor(val.R * 255), math.floor(val.G * 255), math.floor(val.B * 255))
    elseif t == "EnumItem" then
        return tostring(val)
    elseif t == "table" then
        if depth >= 2 then return "{...}" end
        local items = {}
        local count = 0
        for k, v in pairs(val) do
            count += 1
            if count > 10 then
                table.insert(items, "...")
                break
            end
            local kStr = type(k) == "string" and k:match("^[%a_][%w_]*$") and k or ("[" .. serializeVal(k, depth + 1) .. "]")
            table.insert(items, kStr .. " = " .. serializeVal(v, depth + 1))
        end
        return "{ " .. table.concat(items, ", ") .. " }"
    end
    return tostring(val)
end

local function pushToReconDB(kind, payload)
    local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
    if type(reqFn) ~= "function" then return false end
    local ok = pcall(reqFn, {
        Url = "http://127.0.0.1:8765/ingest",
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            source = "universal_recon",
            kind = kind,
            place_id = game.PlaceId,
            job_id = game.JobId,
            payload = payload,
        }),
    })
    return ok
end

-- Scanners
local scanners = {}

function scanners.scanRemotes()
    local lines = { "=== REMOTES ===" }
    local remoteNames = {}
    local roots = {
        { "ReplicatedStorage", ReplicatedStorage },
        { "ReplicatedFirst", ReplicatedFirst },
        { "Workspace", workspace },
        { "PlayerGui", LocalPlayer:FindFirstChild("PlayerGui") },
        { "PlayerScripts", LocalPlayer:FindFirstChild("PlayerScripts") },
    }
    local total = 0
    for _, entry in ipairs(roots) do
        local root = entry[2]
        if root then
            for _, inst in ipairs(root:GetDescendants()) do
                if inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") or inst:IsA("UnreliableRemoteEvent") then
                    total += 1
                    remoteNames[inst.Name] = true
                    table.insert(lines, string.format("[%s] %s", inst.ClassName, getInstancePath(inst)))
                end
            end
        end
    end
    table.insert(lines, 2, string.format("Total Remotes: %d", total))
    return table.concat(lines, "\n"), remoteNames
end

function scanners.scanWorkspace()
    local lines = { "=== WORKSPACE ENTITIES & INTERACTABLES ===" }
    local folderStats = {}
    local prompts, clicks = {}, {}

    for _, child in ipairs(workspace:GetChildren()) do
        if child:IsA("Folder") or child:IsA("Model") then
            local humCount, partCount = 0, 0
            for _, d in ipairs(child:GetDescendants()) do
                if d:IsA("Humanoid") then humCount += 1
                elseif d:IsA("BasePart") then partCount += 1 end
            end
            if humCount > 0 or #child:GetChildren() > 0 then
                table.insert(folderStats, string.format("- %s (%s): children=%d, humanoids=%d, parts=%d",
                    child.Name, child.ClassName, #child:GetChildren(), humCount, partCount))
            end
        end
    end

    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            table.insert(prompts, string.format("- [Prompt] %s (Action=%q, Object=%q)", getInstancePath(d), d.ActionText, d.ObjectText))
        elseif d:IsA("ClickDetector") then
            table.insert(clicks, string.format("- [Click] %s (MaxDist=%d)", getInstancePath(d), d.MaxActivationDistance))
        end
    end

    table.insert(lines, "-- Top-Level Folders/Models --")
    for _, s in ipairs(folderStats) do table.insert(lines, s) end
    table.insert(lines, string.format("\n-- ProximityPrompts (%d) --", #prompts))
    for i = 1, math.min(#prompts, 40) do table.insert(lines, prompts[i]) end
    table.insert(lines, string.format("\n-- ClickDetectors (%d) --", #clicks))
    for i = 1, math.min(#clicks, 40) do table.insert(lines, clicks[i]) end
    return table.concat(lines, "\n")
end

local function safeRequire(mod, timeout)
    local done, ok, res = false, false, nil
    local co = task.spawn(function()
        ok, res = pcall(require, mod)
        done = true
    end)
    local deadline = os.clock() + (timeout or 0.12)
    while not done and os.clock() < deadline do
        task.wait()
    end
    if not done then
        pcall(task.cancel, co)
        return false, nil
    end
    return ok, res
end

function scanners.scanModules()
    local lines = { "=== MODULE CONFIGS (TABLE EXPORTS) ===" }
    local roots = { ReplicatedStorage, ReplicatedFirst, LocalPlayer:FindFirstChild("PlayerScripts") }
    local count = 0
    for _, root in ipairs(roots) do
        if root then
            for _, inst in ipairs(root:GetDescendants()) do
                if inst:IsA("ModuleScript") then
                    local ok, res = safeRequire(inst, 0.12)
                    if ok and type(res) == "table" then
                        count += 1
                        local keys = {}
                        local kCount = 0
                        for k in pairs(res) do
                            kCount += 1
                            if kCount <= 8 then table.insert(keys, tostring(k)) end
                        end
                        table.insert(lines, string.format("- %s | keys(%d): %s",
                            getInstancePath(inst), kCount, table.concat(keys, ", ")))
                        if count >= 60 then break end
                    end
                end
            end
        end
    end
    return table.concat(lines, "\n")
end

function scanners.scanGCVerbs(remoteNames)
    local lines = { "=== GC REMOTE ACTION SIGNATURES ===" }
    if type(getgc) ~= "function" or not debug or type(debug.getconstants) ~= "function" then
        table.insert(lines, "getgc / debug.getconstants unavailable on this executor.")
        return table.concat(lines, "\n")
    end
    local seen = {}
    local total = 0
    for _, fn in ipairs(getgc(false)) do
        if type(fn) == "function" and islclosure and islclosure(fn) then
            local ok, consts = pcall(debug.getconstants, fn)
            if ok and type(consts) == "table" then
                local matched = nil
                local strs = {}
                for _, c in ipairs(consts) do
                    if type(c) == "string" then
                        if remoteNames[c] then
                            matched = c
                        elseif #c > 1 and #c < 36 then
                            table.insert(strs, c)
                        end
                    end
                end
                if matched and #strs > 0 then
                    local info = debug.getinfo and debug.getinfo(fn)
                    local src = info and info.short_src or "?"
                    local sig = matched .. "|" .. src .. "|" .. table.concat(strs, ",")
                    if not seen[sig] then
                        seen[sig] = true
                        total += 1
                        table.insert(lines, string.format("- [%s] (%s): %s", matched, src, table.concat(strs, ", ")))
                        if total >= 80 then break end
                    end
                end
            end
        end
    end
    return table.concat(lines, "\n")
end

function scanners.runFullRecon()
    local header = string.format(
        "=== UNIVERSAL GAME RECON ===\nPlaceId: %d | GameId: %d | PlaceVersion: %d | JobId: %s\nPlayers: %d/%d | LocalPlayer: %s",
        game.PlaceId, game.GameId, game.PlaceVersion, game.JobId,
        #Players:GetPlayers(), Players.MaxPlayers, LocalPlayer.Name
    )
    local remText, remNames = scanners.scanRemotes()
    local wsText = scanners.scanWorkspace()
    local modText = scanners.scanModules()
    local gcText = scanners.scanGCVerbs(remNames)
    local full = table.concat({ header, remText, wsText, modText, gcText }, "\n\n")
    setclipboard(full)
    local pushed = pushToReconDB("universal_recon", full)
    return full, pushed
end

-- Live Remote Spy hook (installed once, gated by spyEnabled)
local oldNamecall
local function ensureSpyHook()
    if oldNamecall or type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
        return type(hookmetamethod) == "function"
    end
    oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()
        if not unloaded and spyEnabled and not checkcaller() and typeof(self) == "Instance" then
            if (method == "FireServer" and (self:IsA("RemoteEvent") or self:IsA("UnreliableRemoteEvent")))
                or (method == "InvokeServer" and self:IsA("RemoteFunction")) then
                local args = table.pack(...)
                local serialized = {}
                for i = 1, args.n do
                    table.insert(serialized, serializeVal(args[i], 0))
                end
                local code = string.format("%s:%s(%s)", getInstancePath(self), method, table.concat(serialized, ", "))
                table.insert(spyLogs, 1, {
                    name = self.Name,
                    method = method,
                    code = code,
                })
                if #spyLogs > MAX_SPY_LOGS then
                    table.remove(spyLogs)
                end
            end
        end
        return oldNamecall(self, ...)
    end))
    return true
end

-- Build UI
local gui = Instance.new("ScreenGui")
gui.Name = "UniversalReconKit"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = getUiParent()

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(660, 440)
main.Position = UDim2.new(0.5, -330, 0.5, -220)
main.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
main.BorderSizePixel = 0
main.Active = true
main.Draggable = true
main.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = main

local titleBar = Instance.new("Frame")
titleBar.Size = UDim2.new(1, 0, 0, 34)
titleBar.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
titleBar.BorderSizePixel = 0
titleBar.Parent = main

local titleLbl = Instance.new("TextLabel")
titleLbl.Size = UDim2.new(1, -90, 1, 0)
titleLbl.Position = UDim2.fromOffset(12, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Font = Enum.Font.GothamBold
titleLbl.TextSize = 14
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.TextColor3 = Color3.fromRGB(235, 240, 250)
titleLbl.Text = string.format("Universal Recon Kit  [PlaceId: %d]  (RightShift)", game.PlaceId)
titleLbl.Parent = titleBar

local unloadBtn = Instance.new("TextButton")
unloadBtn.Size = UDim2.fromOffset(70, 24)
unloadBtn.Position = UDim2.new(1, -78, 0, 5)
unloadBtn.BackgroundColor3 = Color3.fromRGB(165, 55, 55)
unloadBtn.Font = Enum.Font.GothamBold
unloadBtn.TextSize = 12
unloadBtn.TextColor3 = Color3.new(1, 1, 1)
unloadBtn.Text = "Unload"
unloadBtn.Parent = titleBar
Instance.new("UICorner", unloadBtn).CornerRadius = UDim.new(0, 4)

local tabBar = Instance.new("Frame")
tabBar.Size = UDim2.new(1, -16, 0, 30)
tabBar.Position = UDim2.fromOffset(8, 40)
tabBar.BackgroundTransparency = 1
tabBar.Parent = main

local tabLayout = Instance.new("UIListLayout")
tabLayout.FillDirection = Enum.FillDirection.Horizontal
tabLayout.Padding = UDim.new(0, 6)
tabLayout.Parent = tabBar

local outputBox = Instance.new("ScrollingFrame")
outputBox.Size = UDim2.new(1, -16, 1, -124)
outputBox.Position = UDim2.fromOffset(8, 116)
outputBox.BackgroundColor3 = Color3.fromRGB(14, 16, 20)
outputBox.BorderSizePixel = 0
outputBox.CanvasSize = UDim2.new(0, 0, 0, 0)
outputBox.AutomaticCanvasSize = Enum.AutomaticSize.Y
outputBox.ScrollBarThickness = 6
outputBox.Parent = main
Instance.new("UICorner", outputBox).CornerRadius = UDim.new(0, 6)

local outputText = Instance.new("TextBox")
outputText.Size = UDim2.new(1, -12, 0, 0)
outputText.Position = UDim2.fromOffset(6, 6)
outputText.AutomaticSize = Enum.AutomaticSize.Y
outputText.BackgroundTransparency = 1
outputText.ClearTextOnFocus = false
outputText.TextEditable = false
outputText.MultiLine = true
outputText.TextWrapped = true
outputText.Font = Enum.Font.Code
outputText.TextSize = 12
outputText.TextXAlignment = Enum.TextXAlignment.Left
outputText.TextYAlignment = Enum.TextYAlignment.Top
outputText.TextColor3 = Color3.fromRGB(215, 225, 235)
outputText.Text = "Click 'Run Full Recon' to scan this game and copy the full report."
outputText.Parent = outputBox

local actionBar = Instance.new("Frame")
actionBar.Size = UDim2.new(1, -16, 0, 32)
actionBar.Position = UDim2.fromOffset(8, 76)
actionBar.BackgroundTransparency = 1
actionBar.Parent = main

local actionLayout = Instance.new("UIListLayout")
actionLayout.FillDirection = Enum.FillDirection.Horizontal
actionLayout.Padding = UDim.new(0, 6)
actionLayout.Parent = actionBar

local function makeBtn(parent, text, width, color, onClick)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(width, 28)
    b.BackgroundColor3 = color or Color3.fromRGB(45, 52, 68)
    b.Font = Enum.Font.GothamSemibold
    b.TextSize = 12
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Text = text
    b.Parent = parent
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    b.MouseButton1Click:Connect(function() onClick(b) end)
    return b
end

-- Action buttons
makeBtn(actionBar, "Run Full Recon", 115, Color3.fromRGB(46, 125, 80), function()
    outputText.Text = "Scanning..."
    task.defer(function()
        local full, pushed = scanners.runFullRecon()
        outputText.Text = full .. string.format("\n\n[Copied to clipboard | ReconDB pushed: %s]", tostring(pushed))
    end)
end)

makeBtn(actionBar, "Copy Output", 95, nil, function()
    setclipboard(outputText.Text)
end)

makeBtn(actionBar, "Live Spy: OFF", 105, Color3.fromRGB(70, 55, 110), function(btn)
    if not ensureSpyHook() then
        outputText.Text = "hookmetamethod unavailable on this executor."
        return
    end
    spyEnabled = not spyEnabled
    btn.Text = spyEnabled and "Live Spy: ON" or "Live Spy: OFF"
    btn.BackgroundColor3 = spyEnabled and Color3.fromRGB(145, 85, 35) or Color3.fromRGB(70, 55, 110)
end)

makeBtn(actionBar, "Copy Pos", 75, nil, function()
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if root then
        local p = root.Position
        local s = string.format("Vector3.new(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
        setclipboard(s)
        outputText.Text = "Copied position: " .. s
    end
end)

makeBtn(actionBar, "Anti-AFK: OFF", 100, nil, function(btn)
    antiAfkEnabled = not antiAfkEnabled
    btn.Text = antiAfkEnabled and "Anti-AFK: ON" or "Anti-AFK: OFF"
end)

makeBtn(actionBar, "Noclip: OFF", 85, nil, function(btn)
    noclipEnabled = not noclipEnabled
    btn.Text = noclipEnabled and "Noclip: ON" or "Noclip: OFF"
end)

makeBtn(actionBar, "Rejoin", 60, nil, function()
    TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
end)

-- View Tabs
makeBtn(tabBar, "Remotes", 85, nil, function()
    local txt = scanners.scanRemotes()
    outputText.Text = txt
end)

makeBtn(tabBar, "Workspace", 90, nil, function()
    outputText.Text = scanners.scanWorkspace()
end)

makeBtn(tabBar, "Modules", 80, nil, function()
    outputText.Text = scanners.scanModules()
end)

makeBtn(tabBar, "GC Verbs", 80, nil, function()
    local _, names = scanners.scanRemotes()
    outputText.Text = scanners.scanGCVerbs(names)
end)

makeBtn(tabBar, "Spy Logs", 85, nil, function()
    local lines = { string.format("=== LIVE SPY LOGS (%d) ===", #spyLogs) }
    for _, entry in ipairs(spyLogs) do
        table.insert(lines, entry.code)
    end
    outputText.Text = table.concat(lines, "\n")
end)

-- Connections
local conns = {}

table.insert(conns, UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        main.Visible = not main.Visible
    elseif infJumpEnabled and input.KeyCode == Enum.KeyCode.Space then
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end))

table.insert(conns, LocalPlayer.Idled:Connect(function()
    if antiAfkEnabled then
        local vu = game:GetService("VirtualUser")
        vu:CaptureController()
        vu:ClickButton2(Vector2.new())
    end
end))

table.insert(conns, RunService.Stepped:Connect(function()
    if noclipEnabled and LocalPlayer.Character then
        for _, part in ipairs(LocalPlayer.Character:GetDescendants()) do
            if part:IsA("BasePart") then
                part.CanCollide = false
            end
        end
    end
end))

local function unload()
    if unloaded then return end
    unloaded = true
    spyEnabled = false
    noclipEnabled = false
    antiAfkEnabled = false
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    pcall(function() gui:Destroy() end)
    if getgenv then getgenv()._UniversalReconUnload = nil end
end

if getgenv then getgenv()._UniversalReconUnload = unload end
unloadBtn.MouseButton1Click:Connect(unload)
end

modules.remote_spy = function()
-- Roblox Client Luau RemoteSpy (Executor / Windows x64)
-- Usage:
--   1. Execute this script in your executor after joining a game.
--   2. A draggable "RemoteSpy" window appears (press RightShift to hide/show).
--   3. Perform actions in-game to capture FireServer / InvokeServer calls.
--   4. Click any entry on the left to inspect arguments and replay code on the right.
--   5. Use "Copy Code", "Run Again", "Block Remote", "Ignore Remote", "Pause", or "Unload".

local cloneref = cloneref or function(inst) return inst end
local newcclosure = newcclosure or function(fn) return fn end
local checkcaller = checkcaller or function() return false end
local setclipboard = setclipboard or toclipboard or function() end

local Players = cloneref(game:GetService("Players"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local CoreGui = cloneref(game:GetService("CoreGui"))

local function getUiParent()
    if type(gethui) == "function" then
        local ok, res = pcall(gethui)
        if ok and res then
            return res
        end
    end
    local okCore = pcall(function() return CoreGui.Name end)
    if okCore then
        return CoreGui
    end
    return Players.LocalPlayer:WaitForChild("PlayerGui")
end

-- Prevent duplicate instances on re-execution
if getgenv and getgenv()._RemoteSpyUnload then
    pcall(getgenv()._RemoteSpyUnload)
end

-- State
local paused = false
local unloaded = false
local maxLogs = 200
local logs = {}
local pendingQueue = {}
local blockedRemotes = {}
local ignoredRemotes = {}
local selectedLog = nil

-- Serialization helpers
local function getInstancePath(inst)
    if typeof(inst) ~= "Instance" then
        return tostring(inst)
    end
    if inst == game then
        return "game"
    end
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
    if #parts == 0 then
        return "nil --[[" .. inst.Name .. "]]"
    end
    return table.concat(parts, "")
end

local function serializeValue(val, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if depth > 4 then
        return '"<max depth>"'
    end

    local t = typeof(val)
    if t == "nil" then
        return "nil"
    elseif t == "boolean" or t == "number" then
        return tostring(val)
    elseif t == "string" then
        return string.format("%q", val)
    elseif t == "Instance" then
        return getInstancePath(val)
    elseif t == "Vector3" then
        return string.format("Vector3.new(%s, %s, %s)", val.X, val.Y, val.Z)
    elseif t == "Vector2" then
        return string.format("Vector2.new(%s, %s)", val.X, val.Y)
    elseif t == "CFrame" then
        return string.format("CFrame.new(%s)", table.concat({val:GetComponents()}, ", "))
    elseif t == "Color3" then
        return string.format("Color3.fromRGB(%d, %d, %d)", math.floor(val.R * 255 + 0.5), math.floor(val.G * 255 + 0.5), math.floor(val.B * 255 + 0.5))
    elseif t == "UDim2" then
        return string.format("UDim2.new(%s, %s, %s, %s)", val.X.Scale, val.X.Offset, val.Y.Scale, val.Y.Offset)
    elseif t == "EnumItem" then
        return tostring(val)
    elseif t == "table" then
        if seen[val] then
            return '"<cyclic table>"'
        end
        seen[val] = true
        local indent = string.rep("    ", depth + 1)
        local closeIndent = string.rep("    ", depth)
        local lines = {}
        local isArray = (#val > 0)
        if isArray then
            for _, v in ipairs(val) do
                table.insert(lines, indent .. serializeValue(v, depth + 1, seen))
            end
        else
            for k, v in pairs(val) do
                local keyStr
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                    keyStr = k
                else
                    keyStr = "[" .. serializeValue(k, depth + 1, seen) .. "]"
                end
                table.insert(lines, indent .. keyStr .. " = " .. serializeValue(v, depth + 1, seen))
            end
        end
        seen[val] = nil
        if #lines == 0 then
            return "{}"
        end
        return "{\n" .. table.concat(lines, ",\n") .. "\n" .. closeIndent .. "}"
    else
        return string.format("%s --[[%s]]", tostring(val), t)
    end
end

local function buildReplayCode(remote, method, args)
    local serializedArgs = {}
    for i = 1, args.n do
        table.insert(serializedArgs, serializeValue(args[i], 1, {}))
    end
    local remotePath = getInstancePath(remote)
    if #serializedArgs == 0 then
        return string.format("%s:%s()", remotePath, method)
    end
    return string.format("local args = {\n    %s\n}\n\n%s:%s(unpack(args))", table.concat(serializedArgs, ",\n    "), remotePath, method)
end

-- UI Construction
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "RSpy_" .. tostring(math.random(10000, 99999))
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local Main = Instance.new("Frame")
Main.Name = "Main"
Main.Size = UDim2.new(0, 680, 0, 400)
Main.Position = UDim2.new(0.5, -340, 0.5, -200)
Main.BackgroundColor3 = Color3.fromRGB(22, 24, 29)
Main.BorderSizePixel = 0
Main.Active = true
Main.Parent = ScreenGui

local MainCorner = Instance.new("UICorner")
MainCorner.CornerRadius = UDim.new(0, 8)
MainCorner.Parent = Main

local TopBar = Instance.new("Frame")
TopBar.Name = "TopBar"
TopBar.Size = UDim2.new(1, 0, 0, 34)
TopBar.BackgroundColor3 = Color3.fromRGB(30, 33, 40)
TopBar.BorderSizePixel = 0
TopBar.Parent = Main

local TopCorner = Instance.new("UICorner")
TopCorner.CornerRadius = UDim.new(0, 8)
TopCorner.Parent = TopBar

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 220, 1, 0)
Title.Position = UDim2.new(0, 12, 0, 0)
Title.BackgroundTransparency = 1
Title.Font = Enum.Font.GothamBold
Title.Text = "RemoteSpy (RightShift)"
Title.TextColor3 = Color3.fromRGB(230, 235, 245)
Title.TextSize = 14
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local function makeTopButton(text, xOffset, color)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 68, 0, 24)
    btn.Position = UDim2.new(1, xOffset, 0.5, -12)
    btn.BackgroundColor3 = color
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.GothamSemibold
    btn.Text = text
    btn.TextColor3 = Color3.fromRGB(240, 240, 245)
    btn.TextSize = 12
    btn.Parent = TopBar
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = btn
    return btn
end

local UnloadBtn = makeTopButton("Unload", -76, Color3.fromRGB(170, 55, 55))
local ClearBtn = makeTopButton("Clear", -150, Color3.fromRGB(55, 60, 72))
local PauseBtn = makeTopButton("Pause", -224, Color3.fromRGB(55, 60, 72))
local CopyAllBtn = makeTopButton("Copy All", -298, Color3.fromRGB(48, 110, 185))

-- Left list (captured remotes)
local ListFrame = Instance.new("ScrollingFrame")
ListFrame.Size = UDim2.new(0, 240, 1, -44)
ListFrame.Position = UDim2.new(0, 8, 0, 40)
ListFrame.BackgroundColor3 = Color3.fromRGB(17, 19, 24)
ListFrame.BorderSizePixel = 0
ListFrame.ScrollBarThickness = 4
ListFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
ListFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
ListFrame.Parent = Main

local ListLayout = Instance.new("UIListLayout")
ListLayout.Padding = UDim.new(0, 4)
ListLayout.SortOrder = Enum.SortOrder.LayoutOrder
ListLayout.Parent = ListFrame

local ListPad = Instance.new("UIPadding")
ListPad.PaddingTop = UDim.new(0, 4)
ListPad.PaddingLeft = UDim.new(0, 4)
ListPad.PaddingRight = UDim.new(0, 4)
ListPad.Parent = ListFrame

-- Right panel (code viewer + action bar)
local RightPanel = Instance.new("Frame")
RightPanel.Size = UDim2.new(1, -264, 1, -44)
RightPanel.Position = UDim2.new(0, 256, 0, 40)
RightPanel.BackgroundColor3 = Color3.fromRGB(17, 19, 24)
RightPanel.BorderSizePixel = 0
RightPanel.Parent = Main

local CodeScroll = Instance.new("ScrollingFrame")
CodeScroll.Size = UDim2.new(1, -12, 1, -44)
CodeScroll.Position = UDim2.new(0, 6, 0, 6)
CodeScroll.BackgroundTransparency = 1
CodeScroll.BorderSizePixel = 0
CodeScroll.ScrollBarThickness = 4
CodeScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
CodeScroll.AutomaticCanvasSize = Enum.AutomaticSize.XY
CodeScroll.Parent = RightPanel

local CodeBox = Instance.new("TextBox")
CodeBox.Size = UDim2.new(1, 0, 1, 0)
CodeBox.AutomaticSize = Enum.AutomaticSize.XY
CodeBox.BackgroundTransparency = 1
CodeBox.ClearTextOnFocus = false
CodeBox.TextEditable = false
CodeBox.MultiLine = true
CodeBox.Font = Enum.Font.Code
CodeBox.Text = "-- Select a captured remote call on the left"
CodeBox.TextColor3 = Color3.fromRGB(205, 220, 235)
CodeBox.TextSize = 13
CodeBox.TextXAlignment = Enum.TextXAlignment.Left
CodeBox.TextYAlignment = Enum.TextYAlignment.Top
CodeBox.Parent = CodeScroll

local ActionBar = Instance.new("Frame")
ActionBar.Size = UDim2.new(1, -12, 0, 28)
ActionBar.Position = UDim2.new(0, 6, 1, -34)
ActionBar.BackgroundTransparency = 1
ActionBar.Parent = RightPanel

local function makeActionBtn(text, xPos, width, color)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, width, 1, 0)
    btn.Position = UDim2.new(0, xPos, 0, 0)
    btn.BackgroundColor3 = color
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.GothamSemibold
    btn.Text = text
    btn.TextColor3 = Color3.fromRGB(240, 240, 245)
    btn.TextSize = 12
    btn.Parent = ActionBar
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = btn
    return btn
end

local CopyBtn = makeActionBtn("Copy Code", 0, 96, Color3.fromRGB(48, 110, 185))
local RunBtn = makeActionBtn("Run Again", 104, 88, Color3.fromRGB(48, 145, 95))
local BlockBtn = makeActionBtn("Block Remote", 200, 102, Color3.fromRGB(165, 95, 45))
local IgnoreBtn = makeActionBtn("Ignore Remote", 310, 106, Color3.fromRGB(70, 75, 88))

-- Dragging & Toggle logic
local dragging, dragStart, startPos
local dragConn1 = TopBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = Main.Position
    end
end)
local dragConn2 = UserInputService.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)
local dragConn3 = UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)
local toggleConn = UserInputService.InputBegan:Connect(function(input, gp)
    if not gp and input.KeyCode == Enum.KeyCode.RightShift then
        Main.Visible = not Main.Visible
    end
end)

-- Log entry management
local function addLogEntry(remote, method, args)
    if unloaded or paused or ignoredRemotes[remote] then
        return
    end

    if #logs >= maxLogs then
        local oldest = table.remove(logs, 1)
        if oldest and oldest.Button then
            oldest.Button:Destroy()
        end
    end

    local entry = {
        Remote = remote,
        Method = method,
        Args = args,
        Code = buildReplayCode(remote, method, args),
    }

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, -4, 0, 28)
    btn.BackgroundColor3 = Color3.fromRGB(28, 31, 38)
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.Gotham
    btn.Text = string.format(" [%s] %s", method == "FireServer" and "RE" or "RF", remote.Name)
    btn.TextColor3 = method == "FireServer" and Color3.fromRGB(240, 200, 110) or Color3.fromRGB(130, 195, 255)
    btn.TextSize = 12
    btn.TextTruncate = Enum.TextTruncate.AtEnd
    btn.TextXAlignment = Enum.TextXAlignment.Left
    btn.LayoutOrder = -#logs - 1
    btn.Parent = ListFrame

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 4)
    c.Parent = btn

    btn.MouseButton1Click:Connect(function()
        selectedLog = entry
        CodeBox.Text = entry.Code
        BlockBtn.Text = blockedRemotes[entry.Remote] and "Unblock Remote" or "Block Remote"
    end)

    entry.Button = btn
    table.insert(logs, entry)
end

-- Button handlers
PauseBtn.MouseButton1Click:Connect(function()
    paused = not paused
    PauseBtn.Text = paused and "Resume" or "Pause"
    PauseBtn.BackgroundColor3 = paused and Color3.fromRGB(170, 125, 45) or Color3.fromRGB(55, 60, 72)
end)

ClearBtn.MouseButton1Click:Connect(function()
    for _, entry in ipairs(logs) do
        if entry.Button then
            entry.Button:Destroy()
        end
    end
    logs = {}
    selectedLog = nil
    CodeBox.Text = "-- Cleared"
end)

CopyBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        setclipboard(selectedLog.Code)
    end
end)

CopyAllBtn.MouseButton1Click:Connect(function()
    if #logs == 0 then
        return
    end
    local chunks = {}
    for i, entry in ipairs(logs) do
        local name = (entry.Remote and entry.Remote.Name) or "Unknown"
        table.insert(chunks, string.format("-- [%d] %s (%s)\n%s", i, name, entry.Method, entry.Code))
    end
    setclipboard(table.concat(chunks, "\n\n"))
    CopyAllBtn.Text = "Copied!"
    task.delay(1.2, function()
        if not unloaded then
            CopyAllBtn.Text = "Copy All"
        end
    end)
end)

RunBtn.MouseButton1Click:Connect(function()
    if selectedLog and selectedLog.Remote then
        local r = selectedLog.Remote
        local m = selectedLog.Method
        local a = selectedLog.Args
        if m == "FireServer" then
            r:FireServer(unpack(a, 1, a.n))
        elseif m == "InvokeServer" then
            task.spawn(function()
                r:InvokeServer(unpack(a, 1, a.n))
            end)
        end
    end
end)

BlockBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        local r = selectedLog.Remote
        blockedRemotes[r] = not blockedRemotes[r]
        BlockBtn.Text = blockedRemotes[r] and "Unblock Remote" or "Block Remote"
    end
end)

IgnoreBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        ignoredRemotes[selectedLog.Remote] = true
    end
end)

-- __namecall hook: zero colon-calls inside this function so L->namecall is never overwritten
local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
    local method = getnamecallmethod()
    if not unloaded and not checkcaller() and (method == "FireServer" or method == "InvokeServer") and typeof(self) == "Instance" then
        local className = self.ClassName
        if (method == "FireServer" and (className == "RemoteEvent" or className == "UnreliableRemoteEvent"))
            or (method == "InvokeServer" and className == "RemoteFunction") then
            if blockedRemotes[self] then
                return nil
            end
            local args = table.pack(...)
            table.insert(pendingQueue, { self, method, args })
        end
    end
    return oldNamecall(self, ...)
end))

-- Drain queued logs on the elevated executor thread so gethui()/CoreGui access succeeds
task.spawn(function()
    while not unloaded do
        if #pendingQueue > 0 then
            local batch = pendingQueue
            pendingQueue = {}
            for _, item in ipairs(batch) do
                pcall(addLogEntry, item[1], item[2], item[3])
            end
        end
        task.wait()
    end
end)

-- Unload / cleanup
local function unload()
    if unloaded then return end
    unloaded = true
    if dragConn1 then dragConn1:Disconnect() end
    if dragConn2 then dragConn2:Disconnect() end
    if dragConn3 then dragConn3:Disconnect() end
    if toggleConn then toggleConn:Disconnect() end
    pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
    ScreenGui:Destroy()
    if getgenv then
        getgenv()._RemoteSpyUnload = nil
    end
end

if getgenv then
    getgenv()._RemoteSpyUnload = unload
end
UnloadBtn.MouseButton1Click:Connect(unload)

-- Mount UI
ScreenGui.Parent = getUiParent()
end

modules.game_inspector = function()
-- All-in-One Roblox Client Recon & Remote Validation Prober (Executor / Windows x64)
-- Usage:
--   1. Execute in-game. Press RightShift to hide/show.
--   2. Click "Run Full Scan" to map Remotes, Workspace entity folders, Prompts/ClickDetectors, and GC/Module config tables.
--   3. Switch tabs ("Remotes", "Entities", "Configs", "Prober") to inspect findings or probe RemoteFunction/RemoteEvent responses.
--   4. Click "Copy Report" to copy the entire structured recon dump to your clipboard.

local cloneref = cloneref or function(inst) return inst end
local setclipboard = setclipboard or toclipboard or function() end

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local CoreGui = cloneref(game:GetService("CoreGui"))

local function getUiParent()
    if type(gethui) == "function" then
        local ok, res = pcall(gethui)
        if ok and res then return res end
    end
    local okCore = pcall(function() return CoreGui.Name end)
    if okCore then return CoreGui end
    return Players.LocalPlayer:WaitForChild("PlayerGui")
end

if getgenv and getgenv()._GameInspectorUnload then
    pcall(getgenv()._GameInspectorUnload)
end

local unloaded = false
local reportSections = {
    Remotes = {},
    Entities = {},
    Configs = {},
    Prober = {},
}

local function getPath(inst)
    if typeof(inst) ~= "Instance" then return tostring(inst) end
    local parts = {}
    local cur = inst
    while cur and cur ~= game do
        local n = cur.Name
        if cur.Parent == game then
            table.insert(parts, 1, string.format('game:GetService("%s")', cur.ClassName))
        elseif n:match("^[%a_][%w_]*$") then
            table.insert(parts, 1, "." .. n)
        else
            table.insert(parts, 1, string.format("[%q]", n))
        end
        cur = cur.Parent
    end
    return table.concat(parts, "")
end

-- Scanners
local function scanRemotes()
    local lines = {}
    local found = {}
    local roots = { ReplicatedStorage, workspace, Players.LocalPlayer }
    for _, root in ipairs(roots) do
        for _, inst in ipairs(root:GetDescendants()) do
            local c = inst.ClassName
            if c == "RemoteEvent" or c == "UnreliableRemoteEvent" or c == "RemoteFunction" then
                local p = getPath(inst)
                table.insert(found, { Instance = inst, Class = c, Path = p })
                table.insert(lines, string.format("[%s] %s", c, p))
            end
        end
    end
    if #lines == 0 then
        table.insert(lines, "-- No remotes found in ReplicatedStorage/Workspace/LocalPlayer")
    end
    reportSections.Remotes = lines
    return found, table.concat(lines, "\n")
end

local function scanEntitiesAndInteractables()
    local lines = {}
    local folderCounts = {}
    local prompts = {}
    local clicks = {}
    local touches = {}

    for _, inst in ipairs(workspace:GetDescendants()) do
        if inst:IsA("Humanoid") and inst.Parent and inst.Parent:IsA("Model") then
            local model = inst.Parent
            if not Players:GetPlayerFromCharacter(model) then
                local parentFolder = model.Parent and getPath(model.Parent) or "workspace"
                folderCounts[parentFolder] = folderCounts[parentFolder] or { Count = 0, Sample = model }
                folderCounts[parentFolder].Count += 1
            end
        elseif inst:IsA("ProximityPrompt") then
            table.insert(prompts, getPath(inst))
        elseif inst:IsA("ClickDetector") then
            table.insert(clicks, getPath(inst))
        elseif inst:IsA("TouchTransmitter") and inst.Parent then
            table.insert(touches, getPath(inst.Parent))
        end
    end

    table.insert(lines, "=== NPC / Enemy Folders (Non-Player Humanoids) ===")
    local anyFolder = false
    for folderPath, info in pairs(folderCounts) do
        anyFolder = true
        local sample = info.Sample
        local root = sample:FindFirstChild("HumanoidRootPart") or sample.PrimaryPart
        local attrs = {}
        for k, v in pairs(sample:GetAttributes()) do
            table.insert(attrs, string.format("%s=%s", k, tostring(v)))
        end
        table.insert(lines, string.format("- %s (count: %d) | sample: %s | root: %s | attrs: [%s]",
            folderPath, info.Count, sample.Name, root and root.Name or "none", table.concat(attrs, ", ")))
    end
    if not anyFolder then
        table.insert(lines, "- None found (enemies may use custom health attributes without Humanoid)")
        -- Fallback: check models with Health attribute or NumberValue
        for _, inst in ipairs(workspace:GetDescendants()) do
            if inst:IsA("Model") and not Players:GetPlayerFromCharacter(inst) then
                if inst:GetAttribute("Health") ~= nil or inst:GetAttribute("HP") ~= nil or inst:FindFirstChild("Health") then
                    local parentPath = inst.Parent and getPath(inst.Parent) or "workspace"
                    table.insert(lines, string.format("- [CustomHP] %s -> %s", parentPath, inst.Name))
                end
            end
        end
    end

    table.insert(lines, "\n=== ProximityPrompts (" .. #prompts .. ") ===")
    for i = 1, math.min(#prompts, 30) do table.insert(lines, "- " .. prompts[i]) end

    table.insert(lines, "\n=== ClickDetectors (" .. #clicks .. ") ===")
    for i = 1, math.min(#clicks, 30) do table.insert(lines, "- " .. clicks[i]) end

    table.insert(lines, "\n=== TouchTransmitters (" .. #touches .. ") ===")
    for i = 1, math.min(#touches, 30) do table.insert(lines, "- " .. touches[i]) end

    reportSections.Entities = lines
    return table.concat(lines, "\n")
end

local interestingKeys = {
    "Damage", "Cooldown", "FireRate", "WalkSpeed", "JumpPower", "Range",
    "Cost", "Price", "Currency", "Health", "MaxHealth", "Speed", "Delay",
    "Stamina", "Mana", "Crit", "Potency", "Radius", "Duration"
}

local function safeRequireWithTimeout(modScript, timeoutSec)
    local done = false
    local ok, res = false, nil
    local co = task.spawn(function()
        ok, res = pcall(require, modScript)
        done = true
    end)
    local deadline = os.clock() + (timeoutSec or 0.1)
    while not done and os.clock() < deadline do
        task.wait()
    end
    if not done then
        pcall(task.cancel, co)
        return false, "timed out (yielding module)"
    end
    return ok, res
end

local function scanConfigs()
    local lines = {}
    local seen = {}

    -- 1. Loaded ModuleScripts (fast & non-blocking) + ReplicatedStorage with timeout
    table.insert(lines, "=== Loaded / ReplicatedStorage ModuleScripts ===")
    local checkedMods = {}
    local modList = {}
    if type(getloadedmodules) == "function" then
        for _, m in ipairs(getloadedmodules()) do
            if not checkedMods[m] then
                checkedMods[m] = true
                table.insert(modList, m)
            end
        end
    end
    for _, inst in ipairs(ReplicatedStorage:GetDescendants()) do
        if inst:IsA("ModuleScript") and not checkedMods[inst] then
            checkedMods[inst] = true
            table.insert(modList, inst)
        end
    end

    for _, inst in ipairs(modList) do
        local ok, mod = safeRequireWithTimeout(inst, 0.08)
        if ok and type(mod) == "table" then
            local keys = {}
            for k in pairs(mod) do
                table.insert(keys, tostring(k))
                if #keys >= 8 then break end
            end
            table.insert(lines, string.format("- %s | keys: {%s}", getPath(inst), table.concat(keys, ", ")))
        elseif not ok and mod == "timed out (yielding module)" then
            table.insert(lines, string.format("- %s | [skipped: yielding module]", getPath(inst)))
        end
    end

    -- 2. Live GC tables matching combat/stat keys
    table.insert(lines, "\n=== Live GC Stat/Config Tables ===")
    if type(getgc) == "function" then
        local count = 0
        for _, obj in ipairs(getgc(true)) do
            if type(obj) == "table" and not seen[obj] then
                for _, k in ipairs(interestingKeys) do
                    if rawget(obj, k) ~= nil then
                        seen[obj] = true
                        count += 1
                        local preview = {}
                        for tk, tv in pairs(obj) do
                            if type(tv) ~= "table" and type(tv) ~= "function" then
                                table.insert(preview, string.format("%s=%s", tostring(tk), tostring(tv)))
                                if #preview >= 6 then break end
                            end
                        end
                        table.insert(lines, string.format("- [GC #%d] {%s}", count, table.concat(preview, ", ")))
                        break
                    end
                end
                if count >= 40 then break end
            end
        end
    else
        table.insert(lines, "- getgc() unavailable on this executor")
    end

    reportSections.Configs = lines
    return table.concat(lines, "\n")
end

-- Remote Prober (tests return values / error behavior on InvokeServer or FireServer)
local function runRemoteProbe(remoteList)
    local lines = { "=== Remote Validation Probe ===" }
    local upgradeRemote = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("UpgradeAction")
    if upgradeRemote and upgradeRemote:IsA("RemoteFunction") then
        local done = false
        local ok, res = false, nil
        local co = task.spawn(function()
            ok, res = pcall(function()
                return upgradeRemote:InvokeServer("Buy")
            end)
            done = true
        end)
        local deadline = os.clock() + 1.0
        while not done and os.clock() < deadline do
            task.wait()
        end
        if not done then
            pcall(task.cancel, co)
            table.insert(lines, "UpgradeAction:InvokeServer('Buy') -> timed out (>1s)")
        else
            table.insert(lines, string.format("UpgradeAction:InvokeServer('Buy') -> ok=%s, res=%s", tostring(ok), tostring(res)))
            if type(res) == "table" then
                for k, v in pairs(res) do
                    table.insert(lines, string.format("  [%s] = %s", tostring(k), tostring(v)))
                end
            end
        end
    end

    local combatRemote = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("Combat")
    if combatRemote and combatRemote:IsA("RemoteEvent") then
        local ok1 = pcall(function()
            combatRemote:FireServer("M1", Vector3.new(0, 0, -1))
        end)
        table.insert(lines, string.format("Combat:FireServer('M1', unitVec) -> ok=%s (check in-game if animation/hit triggers)", tostring(ok1)))
    end

    table.insert(lines, "\nTotal Remotes Discovered: " .. tostring(#remoteList))
    reportSections.Prober = lines
    return table.concat(lines, "\n")
end

-- UI Construction
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "GInsp_" .. tostring(math.random(10000, 99999))
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local Main = Instance.new("Frame")
Main.Size = UDim2.new(0, 720, 0, 440)
Main.Position = UDim2.new(0.5, -360, 0.5, -220)
Main.BackgroundColor3 = Color3.fromRGB(20, 22, 27)
Main.BorderSizePixel = 0
Main.Active = true
Main.Parent = ScreenGui

local mc = Instance.new("UICorner")
mc.CornerRadius = UDim.new(0, 8)
mc.Parent = Main

local TopBar = Instance.new("Frame")
TopBar.Size = UDim2.new(1, 0, 0, 36)
TopBar.BackgroundColor3 = Color3.fromRGB(28, 31, 38)
TopBar.BorderSizePixel = 0
TopBar.Parent = Main

local tc = Instance.new("UICorner")
tc.CornerRadius = UDim.new(0, 8)
tc.Parent = TopBar

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 240, 1, 0)
Title.Position = UDim2.new(0, 12, 0, 0)
Title.BackgroundTransparency = 1
Title.Font = Enum.Font.GothamBold
Title.Text = "Game Inspector (RightShift)"
Title.TextColor3 = Color3.fromRGB(230, 235, 245)
Title.TextSize = 14
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local function makeBtn(parent, text, pos, size, color)
    local b = Instance.new("TextButton")
    b.Size = size
    b.Position = pos
    b.BackgroundColor3 = color
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamSemibold
    b.Text = text
    b.TextColor3 = Color3.fromRGB(240, 240, 245)
    b.TextSize = 12
    b.Parent = parent
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = b
    return b
end

local UnloadBtn = makeBtn(TopBar, "Unload", UDim2.new(1, -76, 0.5, -12), UDim2.new(0, 68, 0, 24), Color3.fromRGB(170, 55, 55))
local CopyReportBtn = makeBtn(TopBar, "Copy Report", UDim2.new(1, -174, 0.5, -12), UDim2.new(0, 92, 0, 24), Color3.fromRGB(48, 110, 185))
local ScanBtn = makeBtn(TopBar, "Run Full Scan", UDim2.new(1, -280, 0.5, -12), UDim2.new(0, 100, 0, 24), Color3.fromRGB(48, 145, 95))

-- Tab bar
local TabBar = Instance.new("Frame")
TabBar.Size = UDim2.new(1, -16, 0, 28)
TabBar.Position = UDim2.new(0, 8, 0, 42)
TabBar.BackgroundTransparency = 1
TabBar.Parent = Main

local tabNames = { "Remotes", "Entities", "Configs", "Prober" }
local tabTexts = {
    Remotes = "-- Click 'Run Full Scan' to start",
    Entities = "-- Click 'Run Full Scan' to start",
    Configs = "-- Click 'Run Full Scan' to start",
    Prober = "-- Click 'Run Full Scan' to probe",
}
local activeTab = "Remotes"
local tabButtons = {}

-- Output viewer
local OutScroll = Instance.new("ScrollingFrame")
OutScroll.Size = UDim2.new(1, -16, 1, -82)
OutScroll.Position = UDim2.new(0, 8, 0, 76)
OutScroll.BackgroundColor3 = Color3.fromRGB(15, 17, 21)
OutScroll.BorderSizePixel = 0
OutScroll.ScrollBarThickness = 5
OutScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
OutScroll.AutomaticCanvasSize = Enum.AutomaticSize.XY
OutScroll.Parent = Main

local OutBox = Instance.new("TextBox")
OutBox.Size = UDim2.new(1, -12, 1, -12)
OutBox.Position = UDim2.new(0, 6, 0, 6)
OutBox.AutomaticSize = Enum.AutomaticSize.XY
OutBox.BackgroundTransparency = 1
OutBox.ClearTextOnFocus = false
OutBox.TextEditable = false
OutBox.MultiLine = true
OutBox.Font = Enum.Font.Code
OutBox.Text = tabTexts.Remotes
OutBox.TextColor3 = Color3.fromRGB(205, 220, 235)
OutBox.TextSize = 13
OutBox.TextXAlignment = Enum.TextXAlignment.Left
OutBox.TextYAlignment = Enum.TextYAlignment.Top
OutBox.Parent = OutScroll

local function selectTab(name)
    activeTab = name
    OutBox.Text = tabTexts[name] or ""
    for tName, btn in pairs(tabButtons) do
        btn.BackgroundColor3 = (tName == name) and Color3.fromRGB(48, 110, 185) or Color3.fromRGB(42, 46, 56)
    end
end

for i, name in ipairs(tabNames) do
    local b = makeBtn(TabBar, name, UDim2.new(0, (i - 1) * 96, 0, 0), UDim2.new(0, 90, 1, 0), Color3.fromRGB(42, 46, 56))
    tabButtons[name] = b
    b.MouseButton1Click:Connect(function()
        selectTab(name)
    end)
end
selectTab("Remotes")

ScanBtn.MouseButton1Click:Connect(function()
    if ScanBtn.Text ~= "Run Full Scan" then return end
    task.spawn(function()
        ScanBtn.Text = "Remotes..."
        local remoteList, rText = scanRemotes()
        tabTexts.Remotes = rText

        ScanBtn.Text = "Entities..."
        tabTexts.Entities = scanEntitiesAndInteractables()

        ScanBtn.Text = "Configs..."
        tabTexts.Configs = scanConfigs()

        ScanBtn.Text = "Probing..."
        tabTexts.Prober = runRemoteProbe(remoteList)

        selectTab(activeTab)
        if not unloaded then
            ScanBtn.Text = "Run Full Scan"
        end
    end)
end)

CopyReportBtn.MouseButton1Click:Connect(function()
    local full = table.concat({
        "=== REMOTES ===\n" .. tabTexts.Remotes,
        "=== ENTITIES & INTERACTABLES ===\n" .. tabTexts.Entities,
        "=== CONFIGS & GC TABLES ===\n" .. tabTexts.Configs,
        "=== PROBER ===\n" .. tabTexts.Prober,
    }, "\n\n")
    setclipboard(full)
    CopyReportBtn.Text = "Copied!"
    task.delay(1.2, function()
        if not unloaded then
            CopyReportBtn.Text = "Copy Report"
        end
    end)
end)

-- Dragging & Toggle
local dragging, dragStart, startPos
local c1 = TopBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = Main.Position
    end
end)
local c2 = UserInputService.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local d = input.Position - dragStart
        Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
    end
end)
local c3 = UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)
local c4 = UserInputService.InputBegan:Connect(function(input, gp)
    if not gp and input.KeyCode == Enum.KeyCode.RightShift then
        Main.Visible = not Main.Visible
    end
end)

local function unload()
    if unloaded then return end
    unloaded = true
    if c1 then c1:Disconnect() end
    if c2 then c2:Disconnect() end
    if c3 then c3:Disconnect() end
    if c4 then c4:Disconnect() end
    ScreenGui:Destroy()
    if getgenv then getgenv()._GameInspectorUnload = nil end
end

if getgenv then getgenv()._GameInspectorUnload = unload end
UnloadBtn.MouseButton1Click:Connect(unload)

ScreenGui.Parent = getUiParent()
end

modules.vuln_auditor = function()
-- Automated Remote & Client-Server Validation Auditor
-- Usage: Run in-game. Scans GC function constants for hidden remote actions, inspects GetData/UnitConfig,
--        and probes UpgradeAction/TutorialAction/ReviveAction boundaries. Copies full report to clipboard.

local setclipboard = setclipboard or toclipboard or function() end
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local out = {}
local function add(line)
    table.insert(out, tostring(line))
end

local function dumpSimple(val, depth)
    depth = depth or 0
    if type(val) ~= "table" or depth > 3 then
        return tostring(val)
    end
    local parts = {}
    local count = 0
    for k, v in pairs(val) do
        count += 1
        if count > 12 then
            table.insert(parts, "...")
            break
        end
        table.insert(parts, tostring(k) .. "=" .. dumpSimple(v, depth + 1))
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- 1. Scan GC functions for all string constants near Remote calls
add("=== 1. GC REMOTE ACTION SIGNATURES ===")
local interestingRemoteNames = {
    Combat = true, UpgradeAction = true, UnitAction = true,
    RoundAction = true, ReviveAction = true, TutorialAction = true,
    SettingsAction = true, Showcase = true, GetData = true,
}
if type(getgc) == "function" and debug and type(debug.getconstants) == "function" then
    local seen = {}
    for _, fn in ipairs(getgc(false)) do
        if type(fn) == "function" and islclosure and islclosure(fn) then
            local ok, consts = pcall(debug.getconstants, fn)
            if ok and type(consts) == "table" then
                local matchedRemote = nil
                local strConsts = {}
                for _, c in ipairs(consts) do
                    if type(c) == "string" then
                        if interestingRemoteNames[c] then
                            matchedRemote = c
                        elseif #c > 1 and #c < 36 then
                            table.insert(strConsts, c)
                        end
                    end
                end
                if matchedRemote and #strConsts > 0 then
                    local info = debug.getinfo and debug.getinfo(fn)
                    local src = info and info.short_src or "?"
                    local sig = matchedRemote .. "|" .. src .. "|" .. table.concat(strConsts, ",")
                    if not seen[sig] then
                        seen[sig] = true
                        add(string.format("- [%s] (%s): %s", matchedRemote, src, table.concat(strConsts, ", ")))
                    end
                end
            end
        end
    end
else
    add("- getgc / debug.getconstants unavailable on this executor")
end

-- 2. GetData & UnitConfig / ClassInfo dump
add("\n=== 2. GETDATA SNAPSHOT ===")
local getData = Remotes:FindFirstChild("GetData")
if getData and getData:IsA("RemoteFunction") then
    local ok, data = pcall(function() return getData:InvokeServer() end)
    add("GetData:InvokeServer() ok=" .. tostring(ok) .. " -> " .. dumpSimple(data, 0))
end

add("\n=== 3. UNITCONFIG & TUTORIALINFO ===")
local unitCfg = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UnitConfig")
if unitCfg then
    local ok, mod = pcall(require, unitCfg)
    if ok and type(mod) == "table" then
        add("UnitConfig: " .. dumpSimple(mod, 0))
    end
end
local tutCfg = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("TutorialInfo")
if tutCfg then
    local ok, mod = pcall(require, tutCfg)
    if ok and type(mod) == "table" then
        add("TutorialInfo: " .. dumpSimple(mod, 0))
    end
end

-- 3. Boundary Probes (non-destructive)
add("\n=== 4. VALIDATION PROBES ===")
local function safeInvokeWithTimeout(rf, timeout, ...)
    local args = table.pack(...)
    local done, ok, res = false, false, nil
    local co = task.spawn(function()
        ok, res = pcall(function()
            return rf:InvokeServer(table.unpack(args, 1, args.n))
        end)
        done = true
    end)
    local deadline = os.clock() + (timeout or 1.0)
    while not done and os.clock() < deadline do
        task.wait()
    end
    if not done then
        pcall(task.cancel, co)
        return false, "<timed out>"
    end
    return ok, res
end

local upgradeRF = Remotes:FindFirstChild("UpgradeAction")
if upgradeRF then
    -- Probe Pick without Buy
    local okPick, resPick = safeInvokeWithTimeout(upgradeRF, 1.0, "Pick", "Executioner")
    add(string.format("UpgradeAction('Pick', 'Executioner') without Buy -> ok=%s, res=%s", tostring(okPick), dumpSimple(resPick, 0)))
end

local reviveRF = Remotes:FindFirstChild("ReviveAction")
if reviveRF then
    local okRev, resRev = safeInvokeWithTimeout(reviveRF, 1.0, "Revive")
    add(string.format("ReviveAction('Revive') while alive -> ok=%s, res=%s", tostring(okRev), dumpSimple(resRev, 0)))
end

local unitRF = Remotes:FindFirstChild("UnitAction")
if unitRF then
    local okUnit, resUnit = safeInvokeWithTimeout(unitRF, 1.0, "List")
    add(string.format("UnitAction('List') -> ok=%s, res=%s", tostring(okUnit), dumpSimple(resUnit, 0)))
end

local result = table.concat(out, "\n")
setclipboard(result)
print("[vuln_auditor] Copied " .. tostring(#result) .. " bytes to clipboard.")

-- Also push to local recon_db_server.py if running
local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
if type(reqFn) == "function" then
    local HttpService = game:GetService("HttpService")
    pcall(reqFn, {
        Url = "http://127.0.0.1:8765/ingest",
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            source = "vuln_auditor",
            kind = "audit_report",
            place_id = game.PlaceId,
            job_id = game.JobId,
            payload = result,
        }),
    })
end
end

modules.shared = {}

function modules.shared.getCharacterRoot(localPlayer)
    local char = localPlayer.Character
    if not char then return nil, nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not root then
        return nil, nil
    end
    return root, hum
end

function modules.shared.getEntityPart(entity)
    if entity:IsA("BasePart") then
        return entity
    elseif entity:IsA("Model") then
        return entity:FindFirstChild("HumanoidRootPart")
            or entity.PrimaryPart
            or entity:FindFirstChildWhichIsA("BasePart")
    end
    return nil
end

function modules.shared.isEntityAlive(entity)
    local hpAttr = entity:GetAttribute("Health") or entity:GetAttribute("HP")
    if type(hpAttr) == "number" and hpAttr <= 0 then
        return false
    end
    local hum = entity:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health <= 0 then
        return false
    end
    return true
end

-- Unified Target Selector: Nearest | Lowest HP | Highest HP | Boss First | Cluster
function modules.shared.getTarget(localPlayer, folder, maxRange, priority, nameFilter)
    local root = modules.shared.getCharacterRoot(localPlayer)
    if not root or not folder then return nil end

    priority = priority or "Nearest"
    local filterLower = (type(nameFilter) == "string" and nameFilter ~= "" and nameFilter:lower() ~= "all") and nameFilter:lower() or nil

    local candidates = {}
    for _, ent in ipairs(folder:GetChildren()) do
        if modules.shared.isEntityAlive(ent) then
            if not filterLower or ent.Name:lower():find(filterLower, 1, true) then
                local part = modules.shared.getEntityPart(ent)
                if part then
                    local dist = (part.Position - root.Position).Magnitude
                    if dist <= (maxRange or math.huge) then
                        local hum = ent:FindFirstChildOfClass("Humanoid")
                        local hp = (hum and hum.Health) or ent:GetAttribute("Health") or ent:GetAttribute("HP") or 100
                        local maxHp = (hum and hum.MaxHealth) or hp
                        local isBoss = ent:GetAttribute("Boss") == true or ent.Name:lower():find("boss", 1, true) ~= nil
                        table.insert(candidates, {
                            entity = ent, part = part, pos = part.Position,
                            dist = dist, hp = hp, maxHp = maxHp, isBoss = isBoss,
                        })
                    end
                end
            end
        end
    end
    if #candidates == 0 then return nil end

    local best = candidates[1]
    if priority == "Nearest" then
        for _, c in ipairs(candidates) do
            if c.dist < best.dist then best = c end
        end
    elseif priority == "Lowest HP" then
        for _, c in ipairs(candidates) do
            if c.hp < best.hp or (c.hp == best.hp and c.dist < best.dist) then best = c end
        end
    elseif priority == "Highest HP" then
        for _, c in ipairs(candidates) do
            if c.hp > best.hp or (c.hp == best.hp and c.dist < best.dist) then best = c end
        end
    elseif priority == "Boss First" then
        for _, c in ipairs(candidates) do
            if (c.isBoss and not best.isBoss)
                or (c.isBoss == best.isBoss and c.maxHp > best.maxHp)
                or (c.isBoss == best.isBoss and c.maxHp == best.maxHp and c.dist < best.dist) then
                best = c
            end
        end
    elseif priority == "Cluster" then
        local bestScore = -math.huge
        for _, c in ipairs(candidates) do
            local neighbors = 0
            for _, other in ipairs(candidates) do
                if other ~= c and (other.pos - c.pos).Magnitude <= 16 then
                    neighbors += 1
                end
            end
            local score = (neighbors * 25) - (c.dist * 0.4)
            if c.maxHp > 0 and (c.hp / c.maxHp) < 0.25 then score += 35 end
            if score > bestScore then bestScore = score; best = c end
        end
    end

    local delta = best.pos - root.Position
    local flat = Vector3.new(delta.X, 0, delta.Z)
    local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
    return best.entity, best.part, dir, best.pos, best.dist
end

function modules.shared.getNearestEntity(localPlayer, folder, maxRange)
    return modules.shared.getTarget(localPlayer, folder, maxRange, "Nearest")
end

function modules.shared.getBestClusterTarget(localPlayer, folder, maxRange)
    return modules.shared.getTarget(localPlayer, folder, maxRange, "Cluster")
end

function modules.shared.getSafestStandoffPos(localPlayer, folder, rootPos, enemyPos, standoff)
    local bestPos = enemyPos + Vector3.new(0, 0, standoff)
    local bestScore = math.huge

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { localPlayer.Character, folder }

    local enemyPositions = {}
    for _, e in ipairs(folder:GetChildren()) do
        if modules.shared.isEntityAlive(e) then
            local p = modules.shared.getEntityPart(e)
            if p then table.insert(enemyPositions, p.Position) end
        end
    end

    for i = 0, 7 do
        local ang = (math.pi * 2 / 8) * i
        local candidate = enemyPos + Vector3.new(math.cos(ang) * standoff, 0, math.sin(ang) * standoff)
        local danger = 0
        for _, ep in ipairs(enemyPositions) do
            local d = (ep - candidate).Magnitude
            if d < 16 then
                danger += (16 - d) * 4
            end
        end
        local blocked = workspace:Raycast(enemyPos + Vector3.new(0, 2, 0), (candidate - enemyPos).Unit * standoff, rayParams)
        if blocked then danger += 120 end
        danger += (candidate - rootPos).Magnitude * 0.25
        if danger < bestScore then
            bestScore = danger
            bestPos = candidate
        end
    end
    return bestPos
end

local steerAngles = { 0, 35, -35, 70, -70, 110, -110, 145, -145 }
function modules.shared.moveWithAvoidance(localPlayer, folder, root, hum, desiredPos)
    local delta = desiredPos - root.Position
    local flat = Vector3.new(delta.X, 0, delta.Z)
    if flat.Magnitude < 1.5 then return end

    local baseDir = flat.Unit
    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { localPlayer.Character, folder }

    local chosenDir = baseDir
    for _, deg in ipairs(steerAngles) do
        local rad = math.rad(deg)
        local testDir = (CFrame.Angles(0, rad, 0) * baseDir)
        local hit = workspace:Raycast(root.Position, testDir * 7, rayParams)
        if not hit then
            chosenDir = testDir
            break
        end
    end

    hum:MoveTo(root.Position + chosenDir * math.min(flat.Magnitude, 14))
    if root.AssemblyLinearVelocity.Magnitude < 1.5 then
        hum.Jump = true
    end
end

-- Unified Avoidance & Farm + Low-HP Safe Mode (with hysteresis)
function modules.shared.stepAvoidance(localPlayer, folder, root, hum, dt, opts, runtime)
    local hpPct = (hum.MaxHealth > 0) and ((hum.Health / hum.MaxHealth) * 100) or 100
    if opts.SafeMode then
        if not runtime.inSafeMode and hpPct <= (opts.SafeHpThreshold or 35) then
            runtime.inSafeMode = true
        elseif runtime.inSafeMode and hpPct >= (opts.SafeRecoverHp or 75) then
            runtime.inSafeMode = false
        end
    else
        runtime.inSafeMode = false
    end

    if runtime.inSafeMode and folder then
        -- Retreat high above nearest threat to safely regenerate HP
        local _, part, _, pos = modules.shared.getNearestEntity(localPlayer, folder, 2000)
        if part and pos then
            hum.PlatformStand = true
            hum.AutoRotate = false
            local safeHover = pos + Vector3.new(0, 34, 0)
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            root.CFrame = CFrame.lookAt(safeHover, pos)
            return
        end
    end

    local mode = opts.FarmMode or "Off"
    if mode == "Off" or not folder then
        hum.AutoRotate = true
        if hum.PlatformStand then hum.PlatformStand = false end
        return
    end

    local ent, part, dir, pos, dist = modules.shared.getTarget(localPlayer, folder, opts.FarmRange or 2000, opts.TargetPriority, opts.TargetFilter)
    if not part or not pos then
        hum.AutoRotate = true
        if hum.PlatformStand then hum.PlatformStand = false end
        return
    end

    local standoff = opts.Standoff or 20
    if mode == "Safe Kite" then
        if hum.PlatformStand then hum.PlatformStand = false end
        hum.AutoRotate = false
        local lookAt = Vector3.new(pos.X, root.Position.Y, pos.Z)
        if (lookAt - root.Position).Magnitude > 0.1 then
            root.CFrame = CFrame.lookAt(root.Position, lookAt)
        end
        if math.abs(dist - standoff) > 3 then
            local safePos = modules.shared.getSafestStandoffPos(localPlayer, folder, root.Position, pos, standoff)
            modules.shared.moveWithAvoidance(localPlayer, folder, root, hum, safePos)
        end
    elseif mode == "Safe Orbit" then
        if hum.PlatformStand then hum.PlatformStand = false end
        hum.AutoRotate = false
        local lookAt = Vector3.new(pos.X, root.Position.Y, pos.Z)
        if (lookAt - root.Position).Magnitude > 0.1 then
            root.CFrame = CFrame.lookAt(root.Position, lookAt)
        end
        runtime.orbitAngle = ((runtime.orbitAngle or 0) + dt * (opts.OrbitSpeed or 3.2)) % (math.pi * 2)
        local targetPos = pos + Vector3.new(math.cos(runtime.orbitAngle) * standoff, 0, math.sin(runtime.orbitAngle) * standoff)
        modules.shared.moveWithAvoidance(localPlayer, folder, root, hum, targetPos)
    elseif mode == "Hover Fly" then
        hum.PlatformStand = true
        hum.AutoRotate = false
        runtime.orbitAngle = ((runtime.orbitAngle or 0) + dt * (opts.OrbitSpeed or 2.0)) % (math.pi * 2)
        local r = math.min(standoff, 10)
        local hoverPos = pos + Vector3.new(math.cos(runtime.orbitAngle) * r, opts.HoverHeight or 16, math.sin(runtime.orbitAngle) * r)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        root.CFrame = CFrame.lookAt(hoverPos, pos)
    elseif mode == "Teleport Behind" then
        if hum.PlatformStand then hum.PlatformStand = false end
        hum.AutoRotate = false
        if runtime.tpTarget ~= ent or not runtime.tpOffsetDir then
            runtime.tpTarget = ent
            local back = -part.CFrame.LookVector
            local flatBack = Vector3.new(back.X, 0, back.Z)
            runtime.tpOffsetDir = (flatBack.Magnitude > 0.05) and flatBack.Unit or -dir
        end
        local tpDist = math.clamp(standoff, 5, 10)
        local tpPos = pos + runtime.tpOffsetDir * tpDist + Vector3.new(0, 0.5, 0)
        local err = (Vector3.new(tpPos.X, 0, tpPos.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude
        local now = os.clock()
        if err > 3.5 and (now - (runtime.lastTp or 0)) >= 0.22 then
            runtime.lastTp = now
            root.AssemblyLinearVelocity = Vector3.zero
            root.CFrame = CFrame.lookAt(tpPos, Vector3.new(pos.X, tpPos.Y, pos.Z))
        else
            local lookAt = Vector3.new(pos.X, root.Position.Y, pos.Z)
            if (lookAt - root.Position).Magnitude > 0.1 then
                root.CFrame = CFrame.lookAt(root.Position, lookAt)
            end
        end
    end
end

function modules.shared.attachTargetingAndAvoidanceUI(Tab, opts, LocalPlayer)
    Tab:CreateSection("Targeting & Priority")
    Tab:CreateDropdown({
        Name = "Target Priority",
        Options = { "Nearest", "Lowest HP", "Highest HP", "Boss First", "Cluster" },
        CurrentOption = { opts.TargetPriority or "Nearest" },
        MultipleOptions = false,
        Flag = "TargetPriority",
        Callback = function(selected)
            opts.TargetPriority = (type(selected) == "table" and selected[1] or selected) or "Nearest"
        end,
    })
    Tab:CreateInput({
        Name = "Target Name Filter (Optional)",
        PlaceholderText = "All (or part of enemy name)",
        RemoveTextAfterFocusLost = false,
        Flag = "TargetFilter",
        Callback = function(text) opts.TargetFilter = text end,
    })

    Tab:CreateSection("Avoidance & Safe Mode")
    Tab:CreateDropdown({
        Name = "Farm Mode",
        Options = { "Off", "Safe Kite", "Safe Orbit", "Hover Fly", "Teleport Behind" },
        CurrentOption = { opts.FarmMode or "Off" },
        MultipleOptions = false,
        Flag = "FarmMode",
        Callback = function(selected)
            opts.FarmMode = (type(selected) == "table" and selected[1] or selected) or "Off"
            if opts.FarmMode == "Off" then
                local _, hum = modules.shared.getCharacterRoot(LocalPlayer)
                if hum then hum.AutoRotate = true; hum.PlatformStand = false end
            end
        end,
    })
    Tab:CreateSlider({ Name = "Standoff / Orbit Distance", Range = { 6, 55 }, Increment = 1, CurrentValue = opts.Standoff, Flag = "StandoffDist", Callback = function(v) opts.Standoff = v end })
    Tab:CreateSlider({ Name = "Hover Fly Height", Range = { 6, 40 }, Increment = 1, CurrentValue = opts.HoverHeight, Flag = "HoverHeight", Callback = function(v) opts.HoverHeight = v end })
    Tab:CreateSlider({ Name = "Orbit Speed", Range = { 1, 8 }, Increment = 0.2, CurrentValue = opts.OrbitSpeed, Flag = "OrbitSpeed", Callback = function(v) opts.OrbitSpeed = v end })
    Tab:CreateToggle({ Name = "Auto Dash / Dodge (< 12 Studs)", CurrentValue = false, Flag = "AutoDodge", Callback = function(v) opts.AutoDodge = v end })
    Tab:CreateToggle({ Name = "Low-HP Safe Mode (Auto Retreat & Regen)", CurrentValue = false, Flag = "SafeMode", Callback = function(v) opts.SafeMode = v end })
    Tab:CreateSlider({ Name = "Safe Mode Trigger HP (%)", Range = { 10, 75 }, Increment = 5, CurrentValue = opts.SafeHpThreshold, Flag = "SafeHpThreshold", Callback = function(v) opts.SafeHpThreshold = v end })
    Tab:CreateSlider({ Name = "Safe Mode Recover HP (%)", Range = { 50, 95 }, Increment = 5, CurrentValue = opts.SafeRecoverHp, Flag = "SafeRecoverHp", Callback = function(v) opts.SafeRecoverHp = v end })
end

function modules.shared.dumpValue(val, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if type(val) ~= "table" then return tostring(val) end
    if seen[val] or depth > 5 then return "{...}" end
    seen[val] = true
    local indent = string.rep("  ", depth + 1)
    local closeIndent = string.rep("  ", depth)
    local lines = {}
    for k, v in pairs(val) do
        table.insert(lines, string.format("%s%s = %s", indent, tostring(k), modules.shared.dumpValue(v, depth + 1, seen)))
    end
    seen[val] = nil
    if #lines == 0 then return "{}" end
    return "{\n" .. table.concat(lines, "\n") .. "\n" .. closeIndent .. "}"
end

function modules.shared.createOverlay(runService, localPlayer, getFolderFn, isUnloadedFn, isEnabledFn)
    local hasDrawing = pcall(function()
        local t = Drawing.new("Text")
        t:Remove()
    end)
    if not hasDrawing then return nil, function() end end

    local drawings = {}
    local function clearDrawings()
        for _, d in pairs(drawings) do
            pcall(function() d:Remove() end)
        end
        drawings = {}
    end

    local conn = runService.RenderStepped:Connect(function()
        if isUnloadedFn() or not isEnabledFn() then
            if next(drawings) ~= nil then clearDrawings() end
            return
        end
        local folder = getFolderFn()
        local cam = workspace.CurrentCamera
        local root = modules.shared.getCharacterRoot(localPlayer)
        if not cam or not folder then return end

        local seen = {}
        for _, ent in ipairs(folder:GetChildren()) do
            if modules.shared.isEntityAlive(ent) then
                local part = modules.shared.getEntityPart(ent)
                if part then
                    seen[ent] = true
                    local label = drawings[ent]
                    if not label then
                        label = Drawing.new("Text")
                        label.Size = 14
                        label.Center = true
                        label.Outline = true
                        label.Color = Color3.fromRGB(255, 195, 80)
                        drawings[ent] = label
                    end
                    local screenPos, onScreen = cam:WorldToViewportPoint(part.Position + Vector3.new(0, 3, 0))
                    if onScreen and screenPos.Z > 0 then
                        local dist = root and math.floor((part.Position - root.Position).Magnitude) or 0
                        local hum = ent:FindFirstChildOfClass("Humanoid")
                        local hpStr = hum and string.format(" | %dHP", math.floor(hum.Health)) or ""
                        label.Position = Vector2.new(screenPos.X, screenPos.Y)
                        label.Text = string.format("%s [%dm%s]", ent.Name, dist, hpStr)
                        label.Visible = true
                    else
                        label.Visible = false
                    end
                end
            end
        end

        for ent, label in pairs(drawings) do
            if not seen[ent] then
                pcall(function() label:Remove() end)
                drawings[ent] = nil
            end
        end
    end)

    return conn, clearDrawings
end

-- Smart Skill Auto-Detector: scans PlayerGui / attributes / config for available skill slots (1..4+)
function modules.shared.detectAvailableSkills(localPlayer, maxSlots)
    maxSlots = maxSlots or 4
    local detected = {}
    local foundAnyHud = false

    local pgui = localPlayer and localPlayer:FindFirstChild("PlayerGui")
    if pgui then
        for _, inst in ipairs(pgui:GetDescendants()) do
            if inst:IsA("GuiObject") and inst.Visible then
                local n = inst.Name:lower()
                local slotNum = tonumber(n:match("^skill[%s_%-]*(%d+)$"))
                    or tonumber(n:match("^ability[%s_%-]*(%d+)$"))
                    or tonumber(n:match("^move[%s_%-]*(%d+)$"))
                    or tonumber(n:match("^slot[%s_%-]*(%d+)$"))
                if slotNum and slotNum >= 1 and slotNum <= 8 then
                    foundAnyHud = true
                    local locked = inst:GetAttribute("Locked") == true or inst:GetAttribute("Unlocked") == false
                    local onCd = false
                    for _, child in ipairs(inst:GetDescendants()) do
                        local cn = child.Name:lower()
                        if (cn:find("lock") or cn:find("locked")) and child:IsA("GuiObject") and child.Visible then
                            locked = true
                        end
                        if (cn:find("cooldown") or cn == "cd" or cn:find("timer")) and child:IsA("GuiObject") and child.Visible then
                            if child:IsA("TextLabel") or child:IsA("TextButton") then
                                local num = tonumber((child.Text or ""):match("[%d%.]+"))
                                if num and num > 0.05 then onCd = true end
                            elseif child.Size.Y.Scale > 0.03 or child.Size.Y.Offset > 2 then
                                onCd = true
                            end
                        end
                    end
                    if not locked and not onCd then
                        detected[slotNum] = true
                    end
                end
            end
        end
    end

    local list = {}
    if foundAnyHud then
        for i = 1, 8 do
            if detected[i] then table.insert(list, i) end
        end
        return list
    end

    -- Fallback: auto-use all slots 1..maxSlots
    for i = 1, maxSlots do
        table.insert(list, i)
    end
    return list
end

modules.performance = function(Window, Rayfield, cleanups, isUnloaded, hubCtx)
    local Lighting = game:GetService("Lighting")
    local RunService = game:GetService("RunService")
    local Stats = game:GetService("Stats")
    local SoundService = game:GetService("SoundService")
    local Players = game:GetService("Players")
    local CoreGui = game:GetService("CoreGui")
    local LocalPlayer = Players.LocalPlayer

    local PerfTab = Window:CreateTab("Performance", 4483362458)

    local function getUiParent()
        if type(gethui) == "function" then
            local ok, res = pcall(gethui)
            if ok and res then return res end
        end
        local okCore = pcall(function() return CoreGui.Name end)
        if okCore then return CoreGui end
        return LocalPlayer:WaitForChild("PlayerGui")
    end

    -- Original-value stores so every optimization is fully reversible
    local orig = {
        quality = nil, shadows = nil, fogEnd = nil,
        effects = setmetatable({}, { __mode = "k" }),   -- particles/trails/beams/lights/highlights
        parts = setmetatable({}, { __mode = "k" }),     -- material/reflectance/castshadow
        decals = setmetatable({}, { __mode = "k" }),    -- decal/texture transparency
        sounds = setmetatable({}, { __mode = "k" }),    -- sound volume
        post = setmetatable({}, { __mode = "k" }),      -- post-processing effects
        hiddenVfx = setmetatable({}, { __mode = "k" }), -- hidden vfx/debris parts
        mapItems = {},                                  -- { inst = parent } for Delete Map
    }
    local flags = {
        LowGfx = false, NoShadows = false, NoEffects = false, NoVfxDebris = false,
        NoKillEffects = false, PurgeDestroy = false, StripEnemies = false,
        DeleteMap = false, FlatMaterials = false,
        HideDecals = false, NoPost = false, Mute = false, AutoApply = true,
    }
    local renderOff = false
    local blackScreenEnabled = false
    local safetyFloor = nil
    local startTime = os.clock()

    local EFFECT_CLASSES = {
        ParticleEmitter = true, Trail = true, Beam = true, Fire = true, Smoke = true, Sparkles = true,
        PointLight = true, SpotLight = true, SurfaceLight = true, Highlight = true,
    }
    local POST_CLASSES = { BloomEffect = true, BlurEffect = true, ColorCorrectionEffect = true, DepthOfFieldEffect = true, SunRaysEffect = true, Atmosphere = true }

    local VFX_PATTERNS = {
        "vfx", "fx", "effect", "debris", "particle", "slash", "impact", "blood", "gore",
        "explosion", "hit", "kill", "death", "corpse", "ragdoll", "gib", "splatter",
        "shockwave", "aura", "beam", "ring", "smoke", "spark", "trail", "flash", "burst", "projectile",
    }
    local PROTECTED_ROOTS = {
        enemies = true, zombies = true, lobby = true, players = true, terrain = true, camera = true,
        toxhub_safetyfloor = true,
    }

    local function isPlayerDescendant(inst)
        for _, p in ipairs(Players:GetPlayers()) do
            if p.Character and (inst == p.Character or inst:IsDescendantOf(p.Character)) then
                return true
            end
        end
        return false
    end

    local function isEnemyDescendant(inst)
        local e = workspace:FindFirstChild("Enemies")
        local z = workspace:FindFirstChild("Zombies")
        if e and (inst == e or inst:IsDescendantOf(e)) then return true end
        if z and (inst == z or inst:IsDescendantOf(z)) then return true end
        return false
    end

    local function matchesVfxName(name)
        local lower = name:lower()
        for _, pat in ipairs(VFX_PATTERNS) do
            if lower:find(pat, 1, true) then return true end
        end
        return false
    end

    local function hideVfxObject(inst)
        if isPlayerDescendant(inst) then return end
        if inst:IsA("BasePart") then
            if orig.hiddenVfx[inst] == nil then orig.hiddenVfx[inst] = inst.Transparency end
            inst.Transparency = 1
            inst.CastShadow = false
        elseif inst:IsA("ParticleEmitter") then
            if orig.effects[inst] == nil then orig.effects[inst] = inst.Enabled end
            inst.Enabled = false
            pcall(function() inst:Clear() end)
        elseif EFFECT_CLASSES[inst.ClassName] then
            if orig.effects[inst] == nil then orig.effects[inst] = inst.Enabled end
            inst.Enabled = false
        elseif inst:IsA("BillboardGui") or inst:IsA("SurfaceGui") then
            inst.Enabled = false
        elseif inst:IsA("Explosion") then
            inst.Visible = false
        end
    end

    local function applyTo(inst)
        local cn = inst.ClassName
        if flags.NoEffects or flags.NoVfxDebris then
            if cn == "ParticleEmitter" then
                if orig.effects[inst] == nil then orig.effects[inst] = inst.Enabled end
                inst.Enabled = false
                pcall(function() inst:Clear() end)
            elseif EFFECT_CLASSES[cn] then
                if orig.effects[inst] == nil then orig.effects[inst] = inst.Enabled end
                inst.Enabled = false
            elseif cn == "Explosion" then
                inst.Visible = false
            end
        end
        if flags.NoVfxDebris then
            if not isPlayerDescendant(inst) and not isEnemyDescendant(inst) then
                if (inst:IsA("Folder") or inst:IsA("Model") or inst:IsA("BasePart")) and matchesVfxName(inst.Name) then
                    hideVfxObject(inst)
                    for _, d in ipairs(inst:GetDescendants()) do
                        pcall(hideVfxObject, d)
                    end
                elseif inst.Parent == workspace.CurrentCamera and not inst:IsA("Camera") then
                    hideVfxObject(inst)
                end
            end
        end
        if flags.NoKillEffects then
            if cn == "BillboardGui" and (isEnemyDescendant(inst) or matchesVfxName(inst.Name) or inst.Name:lower():find("dmg") or inst.Name:lower():find("damage")) then
                inst.Enabled = false
            elseif (inst:IsA("Model") or inst:IsA("BasePart")) and not isPlayerDescendant(inst) then
                local ln = inst.Name:lower()
                if ln:find("corpse") or ln:find("ragdoll") or ln:find("gib") or ln:find("blood") or ln:find("death") or ln:find("kill") then
                    hideVfxObject(inst)
                    for _, d in ipairs(inst:GetDescendants()) do pcall(hideVfxObject, d) end
                end
            end
        end
        if flags.FlatMaterials and inst:IsA("BasePart") then
            if not orig.parts[inst] then
                orig.parts[inst] = { inst.Material, inst.Reflectance, inst.CastShadow }
            end
            inst.Material = Enum.Material.SmoothPlastic
            inst.Reflectance = 0
            inst.CastShadow = false
        end
        if flags.HideDecals and (cn == "Decal" or cn == "Texture") then
            if orig.decals[inst] == nil then orig.decals[inst] = inst.Transparency end
            inst.Transparency = 1
        end
        if flags.Mute and cn == "Sound" then
            if orig.sounds[inst] == nil then orig.sounds[inst] = inst.Volume end
            inst.Volume = 0
        end
        if flags.NoPost and POST_CLASSES[cn] then
            if cn == "Atmosphere" then
                inst.Density = 0
            else
                if orig.post[inst] == nil then orig.post[inst] = inst.Enabled end
                inst.Enabled = false
            end
        end
    end

    local function sweep(rootsList)
        task.spawn(function()
            local n = 0
            for _, root in ipairs(rootsList) do
                if root then
                    for _, d in ipairs(root:GetDescendants()) do
                        if isUnloaded() then return end
                        pcall(applyTo, d)
                        n += 1
                        if n % 400 == 0 then task.wait() end
                    end
                end
            end
        end)
    end

    local function worldRoots()
        return { workspace, workspace.CurrentCamera, Lighting, SoundService }
    end

    local function restore(store, setter)
        for inst, v in pairs(store) do
            pcall(function() if inst.Parent then setter(inst, v) end end)
            store[inst] = nil
        end
    end

    -- Delete Map (reversible, spawns a clean safety floor under player)
    local function setDeleteMap(enable)
        flags.DeleteMap = enable
        if enable then
            if not safetyFloor or not safetyFloor.Parent then
                local root = modules.shared.getCharacterRoot(LocalPlayer)
                local y = root and (root.Position.Y - 3.5) or 0
                local p = Instance.new("Part")
                p.Name = "ToxHub_SafetyFloor"
                p.Anchored = true
                p.CanCollide = true
                p.Size = Vector3.new(2048, 2, 2048)
                p.Position = Vector3.new(root and root.Position.X or 0, y, root and root.Position.Z or 0)
                p.Material = Enum.Material.SmoothPlastic
                p.Color = Color3.fromRGB(24, 26, 32)
                p.Transparency = 0.2
                p.Parent = workspace
                safetyFloor = p
            end
            for _, child in ipairs(workspace:GetChildren()) do
                local ln = child.Name:lower()
                if not PROTECTED_ROOTS[ln] and not child:IsA("Camera") and not child:IsA("Terrain") and not isPlayerDescendant(child) then
                    orig.mapItems[child] = child.Parent
                    pcall(function() child.Parent = nil end)
                end
            end
            pcall(function()
                if workspace.Terrain then workspace.Terrain.WaterTransparency = 1 end
            end)
        else
            for inst, parent in pairs(orig.mapItems) do
                pcall(function()
                    if inst and parent then inst.Parent = parent end
                end)
                orig.mapItems[inst] = nil
            end
            if safetyFloor then
                pcall(function() safetyFloor:Destroy() end)
                safetyFloor = nil
            end
        end
    end

    -- Strip non-essential cosmetics from enemies/zombies (cuts per-enemy instance count dramatically)
    local STRIP_CLASSES = {
        Accessory = true, Hat = true, Shirt = true, Pants = true, ShirtGraphic = true,
        CharacterMesh = true, Decal = true, Texture = true, ParticleEmitter = true,
        Trail = true, Beam = true, Highlight = true, BillboardGui = true, SurfaceGui = true,
        PointLight = true, SpotLight = true, SurfaceLight = true, Fire = true, Smoke = true, Sparkles = true,
    }
    local function stripEnemyModel(model)
        if not model or isPlayerDescendant(model) then return end
        for _, d in ipairs(model:GetDescendants()) do
            if STRIP_CLASSES[d.ClassName] then
                pcall(function() d:Destroy() end)
            end
        end
    end

    -- Destroy scattered death parts, dead enemy models, and VFX/debris instead of just hiding
    local function purgeWorkspaceDebris()
        -- 1. Destroy dead enemies & strip live ones if enabled
        for _, folderName in ipairs({ "Enemies", "Zombies" }) do
            local folder = workspace:FindFirstChild(folderName)
            if folder then
                for _, ent in ipairs(folder:GetChildren()) do
                    if not modules.shared.isEntityAlive(ent) then
                        pcall(function() ent:Destroy() end)
                    elseif flags.StripEnemies then
                        stripEnemyModel(ent)
                    end
                end
            end
        end
        -- 2. Destroy loose scattered death parts / ragdolls / VFX folders directly in workspace
        for _, child in ipairs(workspace:GetChildren()) do
            local ln = child.Name:lower()
            if not PROTECTED_ROOTS[ln] and not child:IsA("Camera") and not child:IsA("Terrain") and not isPlayerDescendant(child) then
                if matchesVfxName(child.Name) then
                    if child:IsA("Folder") then
                        for _, sub in ipairs(child:GetChildren()) do pcall(function() sub:Destroy() end) end
                    else
                        pcall(function() child:Destroy() end)
                    end
                elseif child:IsA("BasePart") and not child.Anchored then
                    -- Loose unanchored scattered death part / gib
                    pcall(function() child:Destroy() end)
                elseif child:IsA("Model") and not child:FindFirstChildOfClass("Humanoid") then
                    -- Check if it's a ragdoll/gib/debris cluster (all unanchored parts or dead)
                    local hasUnanchored = false
                    for _, d in ipairs(child:GetDescendants()) do
                        if d:IsA("BasePart") and not d.Anchored then hasUnanchored = true; break end
                    end
                    if hasUnanchored then
                        pcall(function() child:Destroy() end)
                    end
                end
            end
        end
        -- 3. Clear camera VFX
        local cam = workspace.CurrentCamera
        if cam then
            for _, child in ipairs(cam:GetChildren()) do
                pcall(function() child:Destroy() end)
            end
        end
    end

    -- Watch newly spawned objects + enemy deaths + auto-reapply DeleteMap
    local descConns = {}
    local function watchEnemyDeaths(folder)
        if not folder then return nil end
        return folder.DescendantAdded:Connect(function(d)
            if isUnloaded() then return end
            if flags.StripEnemies and STRIP_CLASSES[d.ClassName] then
                pcall(function() d:Destroy() end)
                return
            end
            if d:IsA("Humanoid") then
                d.Died:Connect(function()
                    if isUnloaded() then return end
                    local m = d.Parent
                    if not m then return end
                    if flags.PurgeDestroy then
                        task.defer(function() pcall(function() m:Destroy() end) end)
                    elseif flags.NoKillEffects then
                        for _, part in ipairs(m:GetDescendants()) do
                            pcall(hideVfxObject, part)
                        end
                    end
                end)
            elseif flags.NoKillEffects then
                pcall(applyTo, d)
            end
        end)
    end

    local function ensureWatchers()
        if descConns.w then return end
        local function watch(root)
            if not root then return nil end
            return root.DescendantAdded:Connect(function(d)
                if not flags.AutoApply or isUnloaded() then return end
                if flags.PurgeDestroy and not isPlayerDescendant(d) and not isEnemyDescendant(d) then
                    if d.Parent == workspace and d:IsA("BasePart") and not d.Anchored then
                        pcall(function() d:Destroy() end)
                        return
                    elseif (d:IsA("ParticleEmitter") or d:IsA("Explosion") or d:IsA("Trail") or d:IsA("Beam")) then
                        pcall(function() d:Destroy() end)
                        return
                    end
                end
                pcall(applyTo, d)
            end)
        end
        descConns.w = watch(workspace)
        descConns.wc = workspace.ChildAdded:Connect(function(child)
            if isUnloaded() then return end
            local ln = child.Name:lower()
            if PROTECTED_ROOTS[ln] or child:IsA("Camera") or child:IsA("Terrain") or isPlayerDescendant(child) then return end
            if flags.PurgeDestroy and ((child:IsA("BasePart") and not child.Anchored) or matchesVfxName(child.Name)) then
                task.defer(function() pcall(function() child:Destroy() end) end)
            elseif flags.DeleteMap then
                task.defer(function()
                    orig.mapItems[child] = child.Parent
                    pcall(function() child.Parent = nil end)
                end)
            end
        end)
        descConns.c = watch(workspace.CurrentCamera)
        descConns.l = watch(Lighting)
        descConns.s = watch(SoundService)
        descConns.e = watchEnemyDeaths(workspace:FindFirstChild("Enemies"))
        descConns.z = watchEnemyDeaths(workspace:FindFirstChild("Zombies"))
    end
    ensureWatchers()

    -- Periodic 2.5s debris/dead-part purge loop
    task.spawn(function()
        while not isUnloaded() do
            task.wait(2.5)
            if flags.PurgeDestroy or flags.StripEnemies then
                pcall(purgeWorkspaceDebris)
            end
        end
    end)

    -- Black Screen AFK Overlay with live useful info
    local blackGui, blackInfoLabel, blackSubLabel
    local toggles = {}

    local function destroyBlackScreen()
        if blackGui then
            pcall(function() blackGui:Destroy() end)
            blackGui = nil
            blackInfoLabel = nil
            blackSubLabel = nil
        end
    end

    local function createBlackScreen()
        destroyBlackScreen()
        local gui = Instance.new("ScreenGui")
        gui.Name = "ToxHub_BlackScreen"
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 999999
        gui.Parent = getUiParent()

        local bg = Instance.new("Frame")
        bg.Size = UDim2.fromScale(1, 1)
        bg.BackgroundColor3 = Color3.fromRGB(6, 7, 10)
        bg.BorderSizePixel = 0
        bg.Parent = gui

        local title = Instance.new("TextLabel")
        title.Size = UDim2.new(1, -40, 0, 42)
        title.Position = UDim2.new(0, 20, 0.24, 0)
        title.BackgroundTransparency = 1
        title.Font = Enum.Font.GothamBold
        title.TextSize = 28
        title.TextColor3 = Color3.fromRGB(110, 235, 165)
        title.Text = "TOX HUB  —  AFK BLACK SCREEN"
        title.Parent = bg

        local sub = Instance.new("TextLabel")
        sub.Size = UDim2.new(1, -40, 0, 26)
        sub.Position = UDim2.new(0, 20, 0.24, 44)
        sub.BackgroundTransparency = 1
        sub.Font = Enum.Font.GothamSemibold
        sub.TextSize = 15
        sub.TextColor3 = Color3.fromRGB(165, 175, 195)
        sub.Text = (hubCtx and hubCtx.gameLabel or "Roblox") .. "  |  PlaceId: " .. tostring(game.PlaceId)
        sub.Parent = bg
        blackSubLabel = sub

        local info = Instance.new("TextLabel")
        info.Size = UDim2.new(0, 620, 0, 240)
        info.Position = UDim2.new(0.5, -310, 0.38, 0)
        info.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
        info.BorderSizePixel = 0
        info.Font = Enum.Font.Code
        info.TextSize = 16
        info.TextColor3 = Color3.fromRGB(225, 235, 245)
        info.TextYAlignment = Enum.TextYAlignment.Center
        info.Text = "Loading live status..."
        info.Parent = bg
        Instance.new("UICorner", info).CornerRadius = UDim.new(0, 10)
        blackInfoLabel = info

        local exitBtn = Instance.new("TextButton")
        exitBtn.Size = UDim2.fromOffset(210, 38)
        exitBtn.Position = UDim2.new(0.5, -105, 0.76, 0)
        exitBtn.BackgroundColor3 = Color3.fromRGB(40, 130, 85)
        exitBtn.Font = Enum.Font.GothamBold
        exitBtn.TextSize = 14
        exitBtn.TextColor3 = Color3.new(1, 1, 1)
        exitBtn.Text = "Disable Black Screen"
        exitBtn.Parent = bg
        Instance.new("UICorner", exitBtn).CornerRadius = UDim.new(0, 8)
        exitBtn.MouseButton1Click:Connect(function()
            blackScreenEnabled = false
            destroyBlackScreen()
            if toggles.BlackScreen then
                pcall(function() toggles.BlackScreen:Set(false) end)
            end
        end)

        blackGui = gui
    end

    -- Live stats + Black Screen updater
    PerfTab:CreateSection("Live Stats")
    local statsPara = PerfTab:CreateParagraph({ Title = "Performance", Content = "Measuring..." })
    local frames, lastT = 0, os.clock()
    local fpsConn = RunService.RenderStepped:Connect(function() frames += 1 end)
    task.spawn(function()
        while not isUnloaded() do
            task.wait(1)
            local now = os.clock()
            local fps = math.floor(frames / math.max(now - lastT, 0.001) + 0.5)
            frames, lastT = 0, now
            local ping = "n/a"
            pcall(function() ping = string.format("%d ms", math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue())) end)
            local mem = "n/a"
            pcall(function() mem = string.format("%d MB", math.floor(Stats:GetTotalMemoryUsageMb())) end)
            local insts = 0
            local topSummary = ""
            pcall(function()
                insts = #workspace:GetDescendants()
                local counts, loose = {}, 0
                for _, c in ipairs(workspace:GetChildren()) do
                    if c:IsA("BasePart") then
                        loose += 1
                    elseif not c:IsA("Camera") and not c:IsA("Terrain") then
                        table.insert(counts, { name = c.Name, n = #c:GetDescendants() + 1 })
                    end
                end
                if loose > 0 then table.insert(counts, { name = "LooseParts", n = loose }) end
                table.sort(counts, function(a, b) return a.n > b.n end)
                local top = {}
                for i = 1, math.min(3, #counts) do
                    table.insert(top, string.format("%s(%d)", counts[i].name, counts[i].n))
                end
                if #top > 0 then topSummary = " | Top: " .. table.concat(top, ", ") end
            end)
            pcall(function()
                statsPara:Set({ Title = "Performance", Content = string.format("FPS: %d | Ping: %s | Memory: %s | Workspace: %d%s", fps, ping, mem, insts, topSummary) })
            end)

            if blackScreenEnabled and blackInfoLabel and blackInfoLabel.Parent then
                pcall(function()
                    local elapsed = math.floor(now - startTime)
                    local hrs = math.floor(elapsed / 3600)
                    local mins = math.floor((elapsed % 3600) / 60)
                    local secs = elapsed % 60
                    local uptimeStr = string.format("%02d:%02d:%02d", hrs, mins, secs)

                    local root, hum = modules.shared.getCharacterRoot(LocalPlayer)
                    local hpStr = "Dead / Respawning"
                    if hum then
                        local pct = hum.MaxHealth > 0 and math.floor((hum.Health / hum.MaxHealth) * 100) or 0
                        hpStr = string.format("%d / %d (%d%%)", math.floor(hum.Health), math.floor(hum.MaxHealth), pct)
                    end

                    local enemyFolder = workspace:FindFirstChild("Enemies") or workspace:FindFirstChild("Zombies")
                    local aliveCount, nearestDist = 0, math.huge
                    if enemyFolder then
                        for _, e in ipairs(enemyFolder:GetChildren()) do
                            if modules.shared.isEntityAlive(e) then
                                aliveCount += 1
                                if root then
                                    local p = modules.shared.getEntityPart(e)
                                    if p then
                                        local d = (p.Position - root.Position).Magnitude
                                        if d < nearestDist then nearestDist = d end
                                    end
                                end
                            end
                        end
                    end
                    local enemyStr = aliveCount > 0
                        and string.format("%d alive (Nearest: %dm)", aliveCount, nearestDist < math.huge and math.floor(nearestDist) or 0)
                        or "0 alive (Waiting / Lobby)"

                    local lsParts = {}
                    local ls = LocalPlayer:FindFirstChild("leaderstats")
                    if ls then
                        for _, v in ipairs(ls:GetChildren()) do
                            if v:IsA("ValueBase") then
                                table.insert(lsParts, string.format("%s: %s", v.Name, tostring(v.Value)))
                            end
                        end
                    end
                    local statsLine = #lsParts > 0 and table.concat(lsParts, "  |  ") or "No leaderstats"

                    local renderStr = renderOff and "OFF (Low Power)" or "ON"
                    blackInfoLabel.Text = table.concat({
                        string.format("Uptime: %s   |   3D Render: %s", uptimeStr, renderStr),
                        string.format("FPS: %d   |   Ping: %s   |   Mem: %s", fps, ping, mem),
                        "------------------------------------------------",
                        string.format("Player HP:   %s", hpStr),
                        string.format("Enemies:     %s", enemyStr),
                        string.format("Stats:       %s", statsLine),
                        string.format("Workspace:   %d instances", insts),
                    }, "\n")
                end)
            end
        end
    end)

    -- Frame rate
    PerfTab:CreateSection("Frame Rate")
    PerfTab:CreateSlider({
        Name = "FPS Cap", Range = { 15, 240 }, Increment = 5, CurrentValue = 60, Flag = "PerfFpsCap",
        Callback = function(v) if type(setfpscap) == "function" then pcall(setfpscap, v) end end,
    })
    PerfTab:CreateToggle({
        Name = "Unlimited FPS (Cap Off)", CurrentValue = false, Flag = "PerfUnlimitedFps",
        Callback = function(v) if type(setfpscap) == "function" then pcall(setfpscap, v and 0 or 60) end end,
    })

    -- Graphics & VFX
    PerfTab:CreateSection("Graphics, VFX & Map")
    toggles.LowGfx = PerfTab:CreateToggle({
        Name = "Lowest Graphics Quality", CurrentValue = false, Flag = "PerfLowGfx",
        Callback = function(v)
            flags.LowGfx = v
            pcall(function()
                local r = settings().Rendering
                if v then
                    if orig.quality == nil then orig.quality = r.QualityLevel end
                    r.QualityLevel = Enum.QualityLevel.Level01
                elseif orig.quality ~= nil then
                    r.QualityLevel = orig.quality
                    orig.quality = nil
                end
            end)
        end,
    })
    toggles.NoShadows = PerfTab:CreateToggle({
        Name = "Disable Shadows", CurrentValue = false, Flag = "PerfNoShadows",
        Callback = function(v)
            flags.NoShadows = v
            pcall(function()
                if v then
                    if orig.shadows == nil then orig.shadows = Lighting.GlobalShadows end
                    Lighting.GlobalShadows = false
                elseif orig.shadows ~= nil then
                    Lighting.GlobalShadows = orig.shadows
                    orig.shadows = nil
                end
            end)
        end,
    })
    toggles.NoPost = PerfTab:CreateToggle({
        Name = "Disable Post-Processing (Bloom/Blur/DoF/SunRays)", CurrentValue = false, Flag = "PerfNoPost",
        Callback = function(v)
            flags.NoPost = v
            if v then sweep({ Lighting, workspace.CurrentCamera or workspace })
            else restore(orig.post, function(i, val) i.Enabled = val end) end
        end,
    })
    toggles.NoEffects = PerfTab:CreateToggle({
        Name = "Disable Particles / Trails / Beams / Lights", CurrentValue = false, Flag = "PerfNoEffects",
        Callback = function(v)
            flags.NoEffects = v
            if v then sweep(worldRoots())
            else restore(orig.effects, function(i, val) i.Enabled = val end) end
        end,
    })
    toggles.NoVfxDebris = PerfTab:CreateToggle({
        Name = "Disable All VFX & Debris FX (Aggressive)", CurrentValue = false, Flag = "PerfNoVfxDebris",
        Callback = function(v)
            flags.NoVfxDebris = v
            if v then sweep(worldRoots())
            else
                restore(orig.hiddenVfx, function(i, val) i.Transparency = val end)
                if not flags.NoEffects then restore(orig.effects, function(i, val) i.Enabled = val end) end
            end
        end,
    })
    toggles.NoKillEffects = PerfTab:CreateToggle({
        Name = "Disable Enemy Kill Effects / Ragdolls / Popups", CurrentValue = false, Flag = "PerfNoKillFx",
        Callback = function(v)
            flags.NoKillEffects = v
            if v then sweep({ workspace })
            else restore(orig.hiddenVfx, function(i, val) i.Transparency = val end) end
        end,
    })
    toggles.PurgeDestroy = PerfTab:CreateToggle({
        Name = "Purge Scattered Death Parts & Debris (Destroy)", CurrentValue = false, Flag = "PerfPurgeDestroy",
        Callback = function(v)
            flags.PurgeDestroy = v
            if v then pcall(purgeWorkspaceDebris) end
        end,
    })
    toggles.StripEnemies = PerfTab:CreateToggle({
        Name = "Strip Enemy Cosmetics (Cut Instance Count)", CurrentValue = false, Flag = "PerfStripEnemies",
        Callback = function(v)
            flags.StripEnemies = v
            if v then pcall(purgeWorkspaceDebris) end
        end,
    })
    toggles.DeleteMap = PerfTab:CreateToggle({
        Name = "Delete Map (Keep Walkable Floor)", CurrentValue = false, Flag = "PerfDeleteMap",
        Callback = function(v) setDeleteMap(v) end,
    })
    toggles.FlatMaterials = PerfTab:CreateToggle({
        Name = "Flat Materials (SmoothPlastic, No Reflections)", CurrentValue = false, Flag = "PerfFlat",
        Callback = function(v)
            flags.FlatMaterials = v
            if v then sweep({ workspace })
            else restore(orig.parts, function(i, val) i.Material, i.Reflectance, i.CastShadow = val[1], val[2], val[3] end) end
        end,
    })
    toggles.HideDecals = PerfTab:CreateToggle({
        Name = "Hide Decals & Textures", CurrentValue = false, Flag = "PerfDecals",
        Callback = function(v)
            flags.HideDecals = v
            if v then sweep({ workspace })
            else restore(orig.decals, function(i, val) i.Transparency = val end) end
        end,
    })
    PerfTab:CreateToggle({
        Name = "Apply To Newly Spawned Objects", CurrentValue = true, Flag = "PerfAutoApply",
        Callback = function(v) flags.AutoApply = v end,
    })

    -- Audio
    PerfTab:CreateSection("Audio")
    toggles.Mute = PerfTab:CreateToggle({
        Name = "Mute All Game Sounds", CurrentValue = false, Flag = "PerfMute",
        Callback = function(v)
            flags.Mute = v
            if v then sweep({ workspace, SoundService, game:GetService("ReplicatedStorage") })
            else restore(orig.sounds, function(i, val) i.Volume = val end) end
        end,
    })

    -- AFK / Low-power
    PerfTab:CreateSection("AFK / Low Power")
    toggles.BlackScreen = PerfTab:CreateToggle({
        Name = "Black Screen Overlay (Live AFK Info)", CurrentValue = false, Flag = "PerfBlackScreen",
        Callback = function(v)
            blackScreenEnabled = v
            if v then createBlackScreen() else destroyBlackScreen() end
        end,
    })
    PerfTab:CreateToggle({
        Name = "Disable 3D Rendering (AFK Farm Mode)", CurrentValue = false, Flag = "PerfNo3D",
        Callback = function(v)
            renderOff = v
            pcall(function() RunService:Set3dRenderingEnabled(not v) end)
        end,
    })

    -- Presets & maintenance
    PerfTab:CreateSection("Presets & Maintenance")
    PerfTab:CreateButton({
        Name = "Preset: Max Performance (All Optimizations)",
        Callback = function()
            for _, key in ipairs({ "LowGfx", "NoShadows", "NoPost", "NoEffects", "NoVfxDebris", "NoKillEffects", "PurgeDestroy", "StripEnemies", "FlatMaterials", "HideDecals" }) do
                pcall(function() toggles[key]:Set(true) end)
            end
            Rayfield:Notify({ Title = "Tox Hub Performance", Content = "Max Performance preset applied.", Duration = 3 })
        end,
    })
    PerfTab:CreateButton({
        Name = "Preset: Restore Everything",
        Callback = function()
            for _, key in ipairs({ "LowGfx", "NoShadows", "NoPost", "NoEffects", "NoVfxDebris", "NoKillEffects", "PurgeDestroy", "StripEnemies", "DeleteMap", "FlatMaterials", "HideDecals", "Mute", "BlackScreen" }) do
                pcall(function() toggles[key]:Set(false) end)
            end
            Rayfield:Notify({ Title = "Tox Hub Performance", Content = "All visual settings restored.", Duration = 3 })
        end,
    })
    PerfTab:CreateButton({
        Name = "Free Memory (Garbage Collect)",
        Callback = function()
            pcall(collectgarbage, "collect")
            Rayfield:Notify({ Title = "Tox Hub Performance", Content = "Garbage collection complete.", Duration = 2 })
        end,
    })

    table.insert(cleanups, function()
        destroyBlackScreen()
        setDeleteMap(false)
        pcall(function() RunService:Set3dRenderingEnabled(true) end)
        for _, c in pairs(descConns) do pcall(function() c:Disconnect() end) end
        pcall(function() fpsConn:Disconnect() end)
        pcall(function()
            if orig.quality ~= nil then settings().Rendering.QualityLevel = orig.quality end
            if orig.shadows ~= nil then Lighting.GlobalShadows = orig.shadows end
        end)
        restore(orig.post, function(i, val) i.Enabled = val end)
        restore(orig.effects, function(i, val) i.Enabled = val end)
        restore(orig.hiddenVfx, function(i, val) i.Transparency = val end)
        restore(orig.parts, function(i, val) i.Material, i.Reflectance, i.CastShadow = val[1], val[2], val[3] end)
        restore(orig.decals, function(i, val) i.Transparency = val end)
        restore(orig.sounds, function(i, val) i.Volume = val end)
    end)
end

modules.games[10761799890] = function(ctx)
    local MainTab = ctx.MainTab
    local PlayerTab = ctx.PlayerTab
    local Rayfield = ctx.Rayfield
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local setclipboard = ctx.setclipboard
    local S = modules.shared

    local Remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local CombatRemote = Remotes and Remotes:FindFirstChild("Combat")
    local UpgradeRemote = Remotes and Remotes:FindFirstChild("UpgradeAction")
    local RoundRemote = Remotes and Remotes:FindFirstChild("RoundAction")
    local EnemiesFolder = workspace:FindFirstChild("Enemies")

    local state = {
        KillAura = false, AutoM1 = false,
        AutoSkills = false,
        RemoteSnipe = false, NoClientLock = false,
        AutoSkip = false, AutoUpgrade = false,
    }
    local config = {
        AttackRange = 60, FarmRange = 2000, M1Delay = 0.08,
        KillAuraDelay = 0.06, AbilityDelay = 0.45, UpgradeDelay = 1.2,
        UpgradePriority = {
            "Executioner", "Limitless", "Vampiric", "SpiritOrbs", "Frostbite",
            "Sharpness", "Potency", "QuickHands", "Focus", "PerfectFlash",
            "IronSkin", "BattleScars", "Overdrive", "Adrenaline", "Ignite",
            "Vitality", "Recovery", "Bounty", "Swiftness", "LightStep",
            "DashStrike", "Infliction", "Drifter", "UnitPower", "UnitToughness", "Healer",
        },
    }
    local avoidOpts = {
        TargetPriority = "Nearest", TargetFilter = "",
        FarmMode = "Off", FarmRange = 2000, Standoff = 24, HoverHeight = 16, OrbitSpeed = 3.2,
        AutoDodge = false, SafeMode = false, SafeHpThreshold = 35, SafeRecoverHp = 75,
    }
    local runtime = { orbitAngle = 0, lastDodge = 0, lastTp = 0, inSafeMode = false }

    MainTab:CreateSection("Combat")
    MainTab:CreateToggle({ Name = "Kill Aura (Multi-Target M1)", CurrentValue = false, Flag = "ArenaKillAura", Callback = function(v) state.KillAura = v end })
    MainTab:CreateToggle({ Name = "Auto M1 (Target Priority)", CurrentValue = false, Flag = "ArenaAutoM1", Callback = function(v) state.AutoM1 = v end })
    MainTab:CreateToggle({ Name = "Smart Auto Skills (Auto-Detect All 4)", CurrentValue = false, Flag = "ArenaAutoSkills", Callback = function(v) state.AutoSkills = v end })
    MainTab:CreateToggle({ Name = "Remote Snipe (Any Range Abilities)", CurrentValue = false, Flag = "ArenaSnipe", Callback = function(v) state.RemoteSnipe = v end })
    MainTab:CreateToggle({
        Name = "No Busy / CastSlow Patch",
        CurrentValue = false,
        Flag = "ArenaNoLock",
        Callback = function(v)
            state.NoClientLock = v
            if v then
                local abCfg = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("AbilityConfig")
                if abCfg then
                    local ok, tbl = pcall(require, abCfg)
                    if ok and type(tbl) == "table" then
                        for _, entry in pairs(tbl) do
                            if type(entry) == "table" then
                                if entry.Busy ~= nil then entry.Busy = 0 end
                                if entry.Windup ~= nil then entry.Windup = 0 end
                                if entry.CastSlow ~= nil then entry.CastSlow = 0 end
                            end
                        end
                    end
                end
            end
        end,
    })
    MainTab:CreateSlider({ Name = "Attack Range", Range = { 20, 120 }, Increment = 5, CurrentValue = config.AttackRange, Flag = "ArenaRange", Callback = function(v) config.AttackRange = v end })

    S.attachTargetingAndAvoidanceUI(MainTab, avoidOpts, LocalPlayer)

    MainTab:CreateSection("Upgrades & Round")
    MainTab:CreateToggle({
        Name = "Auto Skip Rounds",
        CurrentValue = false,
        Flag = "ArenaAutoSkip",
        Callback = function(v)
            state.AutoSkip = v
            if v and RoundRemote then RoundRemote:FireServer("AutoSkip", true) end
        end,
    })
    MainTab:CreateToggle({ Name = "Auto Buy & Pick Upgrade", CurrentValue = false, Flag = "ArenaAutoUpgrade", Callback = function(v) state.AutoUpgrade = v end })
    MainTab:CreateButton({
        Name = "Copy All Upgrades Info (Clipboard)",
        Callback = function()
            local mod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UpgradeConfig")
            if mod then
                local ok, data = pcall(require, mod)
                if ok and type(data) == "table" then
                    setclipboard("=== UpgradeConfig ===\n" .. S.dumpValue(data, 0, {}))
                    Rayfield:Notify({ Title = "Upgrades Copied", Content = "Full UpgradeConfig dumped to clipboard.", Duration = 3 })
                end
            end
        end,
    })

    PlayerTab:CreateSection("Visuals")
    local overlayEnabled = false
    PlayerTab:CreateToggle({ Name = "2D Enemy Overlay", CurrentValue = false, Flag = "ArenaOverlay", Callback = function(v) overlayEnabled = v end })

    task.spawn(function()
        while not ctx.isUnloaded() do
            local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
            if state.KillAura and CombatRemote and folder then
                pcall(function()
                    local root = S.getCharacterRoot(LocalPlayer)
                    if not root then return end
                    for _, enemy in ipairs(folder:GetChildren()) do
                        if S.isEntityAlive(enemy) then
                            local part = S.getEntityPart(enemy)
                            if part and (part.Position - root.Position).Magnitude <= config.AttackRange then
                                local delta = part.Position - root.Position
                                local flat = Vector3.new(delta.X, 0, delta.Z)
                                local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
                                CombatRemote:FireServer("M1", dir)
                            end
                        end
                    end
                end)
                task.wait(config.KillAuraDelay)
            elseif state.AutoM1 and CombatRemote and folder then
                pcall(function()
                    local _, _, dir = S.getTarget(LocalPlayer, folder, config.AttackRange, avoidOpts.TargetPriority, avoidOpts.TargetFilter)
                    if dir then CombatRemote:FireServer("M1", dir) end
                end)
                task.wait(config.M1Delay)
            else
                task.wait(0.1)
            end
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
            if state.AutoSkills and CombatRemote and folder then
                pcall(function()
                    local range = state.RemoteSnipe and config.FarmRange or config.AttackRange
                    local _, _, dir, pos = S.getBestClusterTarget(LocalPlayer, folder, range)
                    if dir and pos then
                        local slots = S.detectAvailableSkills(LocalPlayer, 4)
                        for _, slot in ipairs(slots) do
                            CombatRemote:FireServer("Ability", slot, dir, pos)
                            if slot == 2 then
                                task.delay(0.15, function()
                                    if not ctx.isUnloaded() then CombatRemote:FireServer("Release", 2) end
                                end)
                            end
                        end
                    end
                end)
            end
            task.wait(config.AbilityDelay)
        end
    end)

    local pickedUpgradeCounts, upgradeCaps = {}, {}
    task.spawn(function()
        local mod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UpgradeConfig")
        if mod then
            local ok, data = pcall(require, mod)
            if ok and type(data) == "table" and type(data.Upgrades) == "table" then
                for id, info in pairs(data.Upgrades) do
                    if type(info) == "table" and type(info.Cap) == "number" then upgradeCaps[id] = info.Cap end
                end
            end
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            if state.AutoSkip and RoundRemote then
                pcall(function() RoundRemote:FireServer("Skip") end)
            end
            if state.AutoUpgrade and UpgradeRemote then
                pcall(function()
                    local res = UpgradeRemote:InvokeServer("Buy")
                    local chosen = nil
                    if type(res) == "table" then
                        local available = {}
                        for _, v in pairs(res) do
                            local id = type(v) == "table" and (v.Id or v.Name or v.id) or tostring(v)
                            if id then available[id] = true end
                        end
                        for _, pref in ipairs(config.UpgradePriority) do
                            local cap = upgradeCaps[pref] or math.huge
                            if available[pref] and (pickedUpgradeCounts[pref] or 0) < cap then chosen = pref break end
                        end
                    end
                    if not chosen then
                        for _, pref in ipairs(config.UpgradePriority) do
                            local cap = upgradeCaps[pref] or math.huge
                            if (pickedUpgradeCounts[pref] or 0) < cap then chosen = pref break end
                        end
                    end
                    if chosen and UpgradeRemote:InvokeServer("Pick", chosen) ~= false then
                        pickedUpgradeCounts[chosen] = (pickedUpgradeCounts[chosen] or 0) + 1
                    end
                end)
            end
            task.wait(config.UpgradeDelay)
        end
    end)

    local hbConn = RunService.Heartbeat:Connect(function(dt)
        if ctx.isUnloaded() then return end
        local root, hum = S.getCharacterRoot(LocalPlayer)
        if not root or not hum then return end
        local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
        S.stepAvoidance(LocalPlayer, folder, root, hum, dt, avoidOpts, runtime)

        if avoidOpts.AutoDodge and CombatRemote and folder then
            local _, _, dir, _, dist = S.getNearestEntity(LocalPlayer, folder, 12)
            if dir and dist and (os.clock() - runtime.lastDodge) > 0.65 then
                runtime.lastDodge = os.clock()
                CombatRemote:FireServer("Dash", -dir)
            end
        end
    end)

    local renderConn, clearDrawings = S.createOverlay(
        RunService, LocalPlayer,
        function() return workspace:FindFirstChild("Enemies") or EnemiesFolder end,
        ctx.isUnloaded,
        function() return overlayEnabled end
    )

    ctx.registerCleanup(function()
        if hbConn then hbConn:Disconnect() end
        if renderConn then renderConn:Disconnect() end
        clearDrawings()
        local _, hum = S.getCharacterRoot(LocalPlayer)
        if hum then hum.AutoRotate = true; hum.PlatformStand = false end
    end)
end

modules.games[10774906753] = function(ctx)
    local MainTab = ctx.MainTab
    local PlayerTab = ctx.PlayerTab
    local Window = ctx.Window
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local S = modules.shared

    local Remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local PunchRemote = Remotes and Remotes:FindFirstChild("Punch")
    local HitRemote = Remotes and Remotes:FindFirstChild("Hit")
    local SwingRemote = Remotes and Remotes:FindFirstChild("Swing")
    local AbilityRemote = Remotes and Remotes:FindFirstChild("Ability")
    local AbilityCastRemote = Remotes and Remotes:FindFirstChild("AbilityCast")
    local DashRemote = Remotes and Remotes:FindFirstChild("Dash")
    local AutoSkipRemote = Remotes and Remotes:FindFirstChild("AutoSkip")
    local SkipVoteRemote = Remotes and Remotes:FindFirstChild("SkipVote")
    local BuyHealthRemote = Remotes and Remotes:FindFirstChild("BuyHealth")
    local BuyTierRemote = Remotes and Remotes:FindFirstChild("BuyTier")
    local TierUpRemote = Remotes and Remotes:FindFirstChild("TierUp")
    local UpgradeRemote = Remotes and Remotes:FindFirstChild("Upgrade")
    local BarricadeRemote = Remotes and Remotes:FindFirstChild("Barricade")
    local GearRemote = Remotes and Remotes:FindFirstChild("Gear")
    local ResultChoiceRemote = Remotes and Remotes:FindFirstChild("ResultChoice")
    -- Lobby remotes
    local PlayRemote = Remotes and Remotes:FindFirstChild("Play")
    local PartyStartRemote = Remotes and Remotes:FindFirstChild("PartyStart")
    local PartyLeaveRemote = Remotes and Remotes:FindFirstChild("PartyLeave")
    local ClaimDailyRemote = Remotes and Remotes:FindFirstChild("ClaimDaily")
    local ClaimGiftRemote = Remotes and Remotes:FindFirstChild("ClaimGift")
    local ClaimPassRemote = Remotes and Remotes:FindFirstChild("ClaimPass")
    local GetBountiesRemote = Remotes and Remotes:FindFirstChild("GetBounties")

    local ZombiesFolder = workspace:FindFirstChild("Zombies")
    local isLobby = workspace:FindFirstChild("Lobby") ~= nil and ZombiesFolder == nil

    local state = {
        KillAura = false, AutoPunch = false, AutoHit = false, AutoAbility = false,
        SmartUtilities = false,
        AutoSkip = false, AutoBuyHealth = false, AutoBuyTier = false, AutoUpgrade = false,
        PostMatchAction = "None",
        AutoJoinLobby = false, JoinMethod = "Both", LobbyDifficulty = "Normal", AutoClaimLobby = false,
    }
    local config = { AttackRange = 40, AttackDelay = 0.1, AbilityDelay = 0.3, ShopDelay = 1.0, AbilityRange = 120, AbilityCooldown = 0.6 }
    local avoidOpts = {
        TargetPriority = "Nearest", TargetFilter = "",
        FarmMode = "Off", FarmRange = 2000, Standoff = 16, HoverHeight = 14, OrbitSpeed = 3.2,
        AutoDodge = false, SafeMode = false, SafeHpThreshold = 35, SafeRecoverHp = 75,
    }
    local runtime = { orbitAngle = 0, lastDash = 0, lastTp = 0, lastGrenade = 0, lastAirstrike = 0, lastBarricade = 0, lastLobbyAct = 0, inSafeMode = false, abilityLast = {}, healthLevel = 0, tierLevel = 0 }

    -- Resolve the player's current shop level from attributes (player, character, or HUD value), fall back to local counter
    local function readLevel(names, fallback)
        for _, n in ipairs(names) do
            local v = LocalPlayer:GetAttribute(n)
            if type(v) ~= "number" and LocalPlayer.Character then v = LocalPlayer.Character:GetAttribute(n) end
            if type(v) == "number" then return v, true end
        end
        return fallback, false
    end

    MainTab:CreateSection("Combat")
    MainTab:CreateToggle({ Name = "Kill Aura (Multi-Target Hit + Punch)", CurrentValue = false, Flag = "SurvKillAura", Callback = function(v) state.KillAura = v end })
    MainTab:CreateToggle({ Name = "Auto Punch (Target Priority)", CurrentValue = false, Flag = "SurvAutoPunch", Callback = function(v) state.AutoPunch = v end })
    MainTab:CreateToggle({ Name = "Auto Hit (Target Priority)", CurrentValue = false, Flag = "SurvAutoHit", Callback = function(v) state.AutoHit = v end })
    MainTab:CreateToggle({ Name = "Smart Auto Skills (Auto-Detect All 4)", CurrentValue = false, Flag = "SurvAutoAbility", Callback = function(v) state.AutoAbility = v end })
    MainTab:CreateSlider({ Name = "Ability Range", Range = { 20, 300 }, Increment = 10, CurrentValue = 120, Flag = "SurvAbRange", Callback = function(v) config.AbilityRange = v end })
    MainTab:CreateSlider({ Name = "Ability Retry Interval (s)", Range = { 0.2, 5 }, Increment = 0.1, CurrentValue = 0.6, Flag = "SurvAbCd", Callback = function(v) config.AbilityCooldown = v end })
    MainTab:CreateToggle({ Name = "Smart Auto Utilities (Adapts to Class/Gear)", CurrentValue = false, Flag = "SurvSmartUtils", Callback = function(v) state.SmartUtilities = v end })
    MainTab:CreateSlider({ Name = "Attack Range", Range = { 10, 120 }, Increment = 5, CurrentValue = config.AttackRange, Flag = "SurvRange", Callback = function(v) config.AttackRange = v end })

    S.attachTargetingAndAvoidanceUI(MainTab, avoidOpts, LocalPlayer)

    MainTab:CreateSection("Waves, Shop & Post-Match")
    MainTab:CreateToggle({
        Name = "Auto Skip / Skip Vote",
        CurrentValue = false,
        Flag = "SurvAutoSkip",
        Callback = function(v)
            state.AutoSkip = v
            if v and AutoSkipRemote then pcall(function() AutoSkipRemote:FireServer(true) end) end
        end,
    })
    MainTab:CreateToggle({ Name = "Auto Buy Health", CurrentValue = false, Flag = "SurvAutoHealth", Callback = function(v) state.AutoBuyHealth = v end })
    MainTab:CreateToggle({ Name = "Auto Buy Tier / TierUp", CurrentValue = false, Flag = "SurvAutoTier", Callback = function(v) state.AutoBuyTier = v end })
    MainTab:CreateDropdown({
        Name = "Post-Match Action",
        Options = { "None", "Auto Replay", "Auto Return to Lobby" },
        CurrentOption = { "None" },
        MultipleOptions = false,
        Flag = "SurvPostMatch",
        Callback = function(sel)
            state.PostMatchAction = (type(sel) == "table" and sel[1] or sel) or "None"
        end,
    })

    -- Dedicated Lobby Tab
    local LobbyTab = Window:CreateTab("Lobby", 4483362458)
    LobbyTab:CreateSection("Auto Join & Matchmaking")
    LobbyTab:CreateToggle({ Name = "Auto Join / Start Match", CurrentValue = false, Flag = "SurvAutoJoinLobby", Callback = function(v) state.AutoJoinLobby = v end })
    LobbyTab:CreateDropdown({
        Name = "Join Method",
        Options = { "Both", "Play", "PartyStart" },
        CurrentOption = { "Both" },
        MultipleOptions = false,
        Flag = "SurvJoinMethod",
        Callback = function(sel) state.JoinMethod = (type(sel) == "table" and sel[1] or sel) or "Both" end,
    })
    LobbyTab:CreateDropdown({
        Name = "Match Difficulty",
        Options = { "Easy", "Normal", "Hard", "Nightmare" },
        CurrentOption = { "Normal" },
        MultipleOptions = false,
        Flag = "SurvLobbyDiff",
        Callback = function(sel) state.LobbyDifficulty = (type(sel) == "table" and sel[1] or sel) or "Normal" end,
    })
    LobbyTab:CreateButton({
        Name = "Join / Start Match Now",
        Callback = function()
            if (state.JoinMethod == "Both" or state.JoinMethod == "Play") and PlayRemote then
                pcall(function() PlayRemote:FireServer(state.LobbyDifficulty) end)
            end
            if (state.JoinMethod == "Both" or state.JoinMethod == "PartyStart") and PartyStartRemote then
                pcall(function() PartyStartRemote:FireServer(state.LobbyDifficulty) end)
            end
        end,
    })
    LobbyTab:CreateButton({
        Name = "Leave Party",
        Callback = function()
            if PartyLeaveRemote then pcall(function() PartyLeaveRemote:FireServer() end) end
        end,
    })

    LobbyTab:CreateSection("Rewards & Claims")
    LobbyTab:CreateToggle({ Name = "Auto Claim Daily / Gifts / Pass / Bounties", CurrentValue = false, Flag = "SurvAutoClaim", Callback = function(v) state.AutoClaimLobby = v end })
    LobbyTab:CreateButton({
        Name = "Claim All Rewards Now",
        Callback = function()
            if ClaimDailyRemote then pcall(function() ClaimDailyRemote:FireServer() end) end
            if ClaimGiftRemote then pcall(function() ClaimGiftRemote:FireServer() end) end
            if ClaimPassRemote then pcall(function() ClaimPassRemote:FireServer() end) end
            if GetBountiesRemote then pcall(function() GetBountiesRemote:FireServer() end) end
            local lobbyModel = workspace:FindFirstChild("Lobby")
            if lobbyModel and type(fireproximityprompt) == "function" then
                for _, d in ipairs(lobbyModel:GetDescendants()) do
                    if d:IsA("ProximityPrompt") and d.Name == "FreeGift" then
                        pcall(fireproximityprompt, d)
                    end
                end
            end
        end,
    })

    PlayerTab:CreateSection("Visuals")
    local overlayEnabled = false
    PlayerTab:CreateToggle({ Name = "2D Zombie Overlay (HP + Dist)", CurrentValue = false, Flag = "SurvOverlay", Callback = function(v) overlayEnabled = v end })

    task.spawn(function()
        while not ctx.isUnloaded() do
            local folder = workspace:FindFirstChild("Zombies") or ZombiesFolder
            if state.KillAura and folder then
                pcall(function()
                    local root = S.getCharacterRoot(LocalPlayer)
                    if not root then return end
                    local firedPunch = false
                    for _, z in ipairs(folder:GetChildren()) do
                        if S.isEntityAlive(z) then
                            local part = S.getEntityPart(z)
                            if part and (part.Position - root.Position).Magnitude <= config.AttackRange then
                                local delta = part.Position - root.Position
                                local flat = Vector3.new(delta.X, 0, delta.Z)
                                local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
                                if not firedPunch then
                                    firedPunch = true
                                    if SwingRemote then SwingRemote:FireServer(dir) end
                                    if PunchRemote then PunchRemote:FireServer() end
                                end
                                if HitRemote then HitRemote:FireServer(z) end
                            end
                        end
                    end
                end)
                task.wait(config.AttackDelay)
            elseif (state.AutoPunch or state.AutoHit) and folder then
                pcall(function()
                    local ent = S.getTarget(LocalPlayer, folder, config.AttackRange, avoidOpts.TargetPriority, avoidOpts.TargetFilter)
                    if ent then
                        if state.AutoPunch and PunchRemote then PunchRemote:FireServer() end
                        if state.AutoHit and HitRemote then HitRemote:FireServer(ent) end
                    end
                end)
                task.wait(config.AttackDelay)
            else
                task.wait(0.1)
            end
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            local folder = workspace:FindFirstChild("Zombies") or ZombiesFolder
            local now = os.clock()
            if folder and (state.AutoAbility or state.SmartUtilities) then
                pcall(function()
                    if state.AutoAbility and AbilityRemote then
                        -- Captured signature: Ability:FireServer(slot:number, aimDirection:Vector3 (3D, includes Y))
                        local root = S.getCharacterRoot(LocalPlayer)
                        local _, tpart = S.getTarget(LocalPlayer, folder, config.AbilityRange, avoidOpts.TargetPriority, avoidOpts.TargetFilter)
                        if root and tpart then
                            local aim = (tpart.Position - root.Position)
                            if aim.Magnitude > 0.001 then
                                aim = aim.Unit
                                local slots = S.detectAvailableSkills(LocalPlayer, 4)
                                for _, slot in ipairs(slots) do
                                    if (now - (runtime.abilityLast[slot] or 0)) >= config.AbilityCooldown then
                                        runtime.abilityLast[slot] = now
                                        AbilityRemote:FireServer(slot, aim)
                                    end
                                end
                            end
                        end
                    end
                    if state.SmartUtilities then
                        -- Adaptive offensive gear (Grenade / Airstrike) aimed at best cluster
                        if GearRemote then
                            if (now - runtime.lastGrenade) >= 1.5 then
                                local _, _, _, pos = S.getTarget(LocalPlayer, folder, 120, "Cluster", avoidOpts.TargetFilter)
                                if pos then
                                    runtime.lastGrenade = now
                                    GearRemote:FireServer("Grenade", pos)
                                end
                            end
                            if (now - runtime.lastAirstrike) >= 2.5 then
                                local _, _, _, pos = S.getTarget(LocalPlayer, folder, 160, "Cluster", avoidOpts.TargetFilter)
                                if pos then
                                    runtime.lastAirstrike = now
                                    GearRemote:FireServer("Airstrike", pos)
                                end
                            end
                        end
                        -- Adaptive defensive utility (Barricade) when zombies approach within 26 studs
                        if BarricadeRemote and (now - runtime.lastBarricade) >= 4.0 then
                            local root = S.getCharacterRoot(LocalPlayer)
                            local _, _, dir, pos, dist = S.getNearestEntity(LocalPlayer, folder, 26)
                            if root and dir and pos and dist then
                                runtime.lastBarricade = now
                                local placePos = root.Position + dir * math.min(dist * 0.5, 7)
                                BarricadeRemote:FireServer(Vector3.new(placePos.X, root.Position.Y - 1.5, placePos.Z))
                            end
                        end
                    end
                end)
            end
            task.wait(config.AbilityDelay)
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            if state.AutoSkip and SkipVoteRemote then pcall(function() SkipVoteRemote:FireServer() end) end
            -- Captured signatures: BuyHealth:FireServer(nextHealthLevel:number), BuyTier:FireServer(nextTier:number)
            if state.AutoBuyHealth and BuyHealthRemote then
                pcall(function()
                    local cur, fromAttr = readLevel({ "HealthLevel", "Health_Level", "HealthTier" }, runtime.healthLevel)
                    local nextLevel = cur + 1
                    if not fromAttr then runtime.healthLevel = nextLevel end
                    BuyHealthRemote:FireServer(nextLevel)
                end)
            end
            if state.AutoBuyTier and BuyTierRemote then
                pcall(function()
                    local cur, fromAttr = readLevel({ "Tier", "TierLevel", "PlayerTier" }, runtime.tierLevel)
                    local nextTier = cur + 1
                    if not fromAttr then runtime.tierLevel = nextTier end
                    BuyTierRemote:FireServer(nextTier)
                end)
            end
            if ResultChoiceRemote then
                if state.PostMatchAction == "Auto Replay" then
                    pcall(function() ResultChoiceRemote:FireServer("Retry") end)
                elseif state.PostMatchAction == "Auto Return to Lobby" then
                    pcall(function() ResultChoiceRemote:FireServer("Lobby") end)
                end
            end
            if isLobby then
                local now = os.clock()
                if (now - runtime.lastLobbyAct) >= 4.0 then
                    runtime.lastLobbyAct = now
                    if state.AutoClaimLobby then
                        if ClaimDailyRemote then pcall(function() ClaimDailyRemote:FireServer() end) end
                        if ClaimGiftRemote then pcall(function() ClaimGiftRemote:FireServer() end) end
                        if ClaimPassRemote then pcall(function() ClaimPassRemote:FireServer() end) end
                        if GetBountiesRemote then pcall(function() GetBountiesRemote:FireServer() end) end
                    end
                    if state.AutoJoinLobby then
                        if (state.JoinMethod == "Both" or state.JoinMethod == "Play") and PlayRemote then
                            pcall(function() PlayRemote:FireServer(state.LobbyDifficulty) end)
                        end
                        if (state.JoinMethod == "Both" or state.JoinMethod == "PartyStart") and PartyStartRemote then
                            pcall(function() PartyStartRemote:FireServer(state.LobbyDifficulty) end)
                        end
                    end
                end
            end
            task.wait(config.ShopDelay)
        end
    end)

    local hbConn = RunService.Heartbeat:Connect(function(dt)
        if ctx.isUnloaded() then return end
        local root, hum = S.getCharacterRoot(LocalPlayer)
        if not root or not hum then return end
        local folder = workspace:FindFirstChild("Zombies") or ZombiesFolder
        S.stepAvoidance(LocalPlayer, folder, root, hum, dt, avoidOpts, runtime)

        if avoidOpts.AutoDodge and DashRemote and folder then
            local _, _, dir, _, dist = S.getNearestEntity(LocalPlayer, folder, 12)
            if dir and dist and (os.clock() - runtime.lastDash) > 0.7 then
                runtime.lastDash = os.clock()
                DashRemote:FireServer(-dir)
            end
        end
    end)

    local renderConn, clearDrawings = S.createOverlay(
        RunService, LocalPlayer,
        function() return workspace:FindFirstChild("Zombies") or ZombiesFolder end,
        ctx.isUnloaded,
        function() return overlayEnabled end
    )

    ctx.registerCleanup(function()
        if hbConn then hbConn:Disconnect() end
        if renderConn then renderConn:Disconnect() end
        clearDrawings()
        local _, hum = S.getCharacterRoot(LocalPlayer)
        if hum then hum.AutoRotate = true; hum.PlatformStand = false end
    end)
end

modules.games[10774948213] = function(ctx)
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local MainTab = ctx.MainTab
    local Rayfield = ctx.Rayfield

    local BlasterRemotes = ReplicatedStorage:WaitForChild("Blaster"):WaitForChild("Remotes")
    local ShootRemote = BlasterRemotes:WaitForChild("Shoot")
    local ReloadRemote = BlasterRemotes:WaitForChild("Reload")

    local GameRemotes = ReplicatedStorage:WaitForChild("GameRemotes")
    local RolleRemote = GameRemotes:FindFirstChild("Rolle")
    local PlayMenue = GameRemotes:FindFirstChild("PlayMenue")
    local BountyRemotes = GameRemotes:FindFirstChild("Bounty")
    local GluecksradRemotes = GameRemotes:FindFirstChild("Gluecksrad")
    local StarterKisteRemotes = GameRemotes:FindFirstChild("StarterKiste")
    local WeaponsRemotes = GameRemotes:FindFirstChild("Weapons")

    local cfg = {
        AutoKill = false,
        MultiTarget = true,
        BossFirst = true,
        FireDelay = 0.085,
        AutoReload = true,
        ReloadInterval = 2.6,
        AutoGong = false,
        AutoDodge = false,
        DodgeRadius = 14,
        SafeHover = false,
        HoverHeight = 16,
        AutoLobbyClaim = false,
        AutoRuneMerge = false,
        AutoRequeue = false,
        RequeueMode = "Normal",
    }

    local function getEquippedTool()
        local char = LocalPlayer.Character
        if not char then return nil end
        local tool = char:FindFirstChildOfClass("Tool")
        if tool then return tool end
        local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
        if bp then
            local first = bp:FindFirstChildOfClass("Tool")
            if first then
                local hum = char:FindFirstChildOfClass("Humanoid")
                if hum then pcall(function() hum:EquipTool(first) end) end
                return first
            end
        end
        return nil
    end

    local function getAliveZombies()
        local folder = workspace:FindFirstChild("Zombies")
        if not folder then return {} end
        local list = {}
        for _, model in ipairs(folder:GetChildren()) do
            if model:GetAttribute("TestDummy") ~= true then
                local hum = model:FindFirstChildOfClass("Humanoid")
                local part = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
                if hum and hum.Health > 0 and part then
                    table.insert(list, {
                        model = model,
                        hum = hum,
                        part = part,
                        isBoss = model:GetAttribute("ZombieType") == "Boss",
                    })
                end
            end
        end
        return list
    end

    local function pickTarget(zombies, originPos)
        if #zombies == 0 then return nil end
        if cfg.BossFirst then
            for _, z in ipairs(zombies) do
                if z.isBoss then return z end
            end
        end
        local best, bestDist = zombies[1], math.huge
        for _, z in ipairs(zombies) do
            local d = (z.part.Position - originPos).Magnitude
            if d < bestDist then
                bestDist = d
                best = z
            end
        end
        return best
    end

    local function triggerWarGong()
        for _, child in ipairs(workspace:GetChildren()) do
            if child:IsA("Folder") and string.sub(child.Name, 1, 4) == "Welt" then
                local gong = child:FindFirstChild("WellenGong")
                if gong then
                    local prompt = gong:FindFirstChild("Schlagen", true)
                    if prompt and prompt:IsA("ProximityPrompt") and prompt.Enabled and typeof(fireproximityprompt) == "function" then
                        pcall(fireproximityprompt, prompt)
                    end
                end
            end
        end
    end

    local function runLobbyClaims()
        if StarterKisteRemotes then
            local abholen = StarterKisteRemotes:FindFirstChild("Abholen")
            if abholen and abholen:IsA("RemoteFunction") then pcall(function() abholen:InvokeServer() end) end
        end
        if GluecksradRemotes then
            local status = GluecksradRemotes:FindFirstChild("Status")
            local drehen = GluecksradRemotes:FindFirstChild("Drehen")
            if status and drehen and status:IsA("RemoteFunction") and drehen:IsA("RemoteFunction") then
                local ok, info = pcall(function() return status:InvokeServer() end)
                if ok and type(info) == "table" and info.Frei then pcall(function() drehen:InvokeServer() end) end
            end
        end
        if BountyRemotes then
            local holen = BountyRemotes:FindFirstChild("Holen")
            local abholen = BountyRemotes:FindFirstChild("Abholen")
            if holen and abholen and holen:IsA("RemoteFunction") and abholen:IsA("RemoteFunction") then
                local ok, data = pcall(function() return holen:InvokeServer() end)
                if ok and type(data) == "table" then
                    for k, v in pairs(data) do
                        if type(v) == "table" and (v.Fertig or v.Completed or v.Claimable) then
                            pcall(function() abholen:InvokeServer(v.Id or k) end)
                        end
                    end
                end
            end
        end
    end

    MainTab:CreateSection("Combat & Waves")
    MainTab:CreateToggle({ Name = "Auto-Kill (Silent Shoot)", CurrentValue = false, Flag = "ZD_AutoKill", Callback = function(v) cfg.AutoKill = v end })
    MainTab:CreateToggle({ Name = "Multi-Target Cycle", CurrentValue = true, Flag = "ZD_MultiTarget", Callback = function(v) cfg.MultiTarget = v end })
    MainTab:CreateToggle({ Name = "Prioritize Bosses", CurrentValue = true, Flag = "ZD_BossFirst", Callback = function(v) cfg.BossFirst = v end })
    MainTab:CreateToggle({ Name = "Auto-Reload", CurrentValue = true, Flag = "ZD_AutoReload", Callback = function(v) cfg.AutoReload = v end })
    MainTab:CreateToggle({ Name = "Auto-Strike War Gong", CurrentValue = false, Flag = "ZD_AutoGong", Callback = function(v) cfg.AutoGong = v end })
    MainTab:CreateToggle({ Name = "Safe Hover Kite", CurrentValue = false, Flag = "ZD_SafeHover", Callback = function(v) cfg.SafeHover = v end })
    MainTab:CreateToggle({ Name = "Auto-Dodge Roll", CurrentValue = false, Flag = "ZD_AutoDodge", Callback = function(v) cfg.AutoDodge = v end })

    MainTab:CreateSection("Lobby & Progression")
    MainTab:CreateToggle({ Name = "Auto-Claim Bounties / Wheel / Chest", CurrentValue = false, Flag = "ZD_AutoLobby", Callback = function(v) cfg.AutoLobbyClaim = v end })
    MainTab:CreateToggle({ Name = "Auto Merge All Runes", CurrentValue = false, Flag = "ZD_AutoRuneMerge", Callback = function(v) cfg.AutoRuneMerge = v end })
    MainTab:CreateToggle({ Name = "Auto Requeue (Lobby)", CurrentValue = false, Flag = "ZD_AutoRequeue", Callback = function(v) cfg.AutoRequeue = v end })
    MainTab:CreateButton({
        Name = "Upgrade Castle (BurgLevelUp)",
        Callback = function()
            if WeaponsRemotes then
                local upg = WeaponsRemotes:FindFirstChild("BurgLevelUp")
                if upg and upg:IsA("RemoteFunction") then
                    pcall(function() upg:InvokeServer() end)
                    Rayfield:Notify({ Title = "Castle", Content = "Sent BurgLevelUp request.", Duration = 2 })
                end
            end
        end,
    })

    local lastShot, lastReload, lastDodge, lastGong, lastLobby, cycleIdx = 0, 0, 0, 0, 0, 1
    local hbConn = RunService.Heartbeat:Connect(function()
        if ctx.isUnloaded() then return end
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not hrp then return end

        local now = os.clock()
        local zombies = getAliveZombies()

        if cfg.SafeHover and #zombies > 0 then
            local t = pickTarget(zombies, hrp.Position)
            if t then
                hrp.CFrame = CFrame.new(t.part.Position + Vector3.new(0, cfg.HoverHeight, 0), t.part.Position)
                hrp.AssemblyLinearVelocity = Vector3.zero
            end
        end

        if cfg.AutoDodge and RolleRemote and (now - lastDodge) >= 1.2 then
            for _, z in ipairs(zombies) do
                if (z.part.Position - hrp.Position).Magnitude <= cfg.DodgeRadius then
                    lastDodge = now
                    pcall(function() RolleRemote:FireServer() end)
                    break
                end
            end
        end

        if cfg.AutoKill and #zombies > 0 and (now - lastShot) >= cfg.FireDelay then
            local tool = getEquippedTool()
            if tool then
                lastShot = now
                local target
                if cfg.MultiTarget then
                    cycleIdx = (cycleIdx % #zombies) + 1
                    target = zombies[cycleIdx]
                else
                    target = pickTarget(zombies, hrp.Position)
                end
                if target and target.hum.Health > 0 then
                    local origin = hrp.Position + Vector3.new(0, 1.5, 0)
                    pcall(function()
                        ShootRemote:FireServer(workspace:GetServerTimeNow(), tool, CFrame.lookAt(origin, target.part.Position), { ["1"] = target.hum }, false)
                    end)
                end
            end
        end

        if cfg.AutoReload and cfg.AutoKill and (now - lastReload) >= cfg.ReloadInterval then
            local tool = getEquippedTool()
            if tool then
                lastReload = now
                pcall(function() ReloadRemote:FireServer(tool) end)
            end
        end

        if cfg.AutoGong and (now - lastGong) >= 1.5 then
            lastGong = now
            triggerWarGong()
        end

        if (now - lastLobby) >= 6.0 then
            lastLobby = now
            if cfg.AutoLobbyClaim then task.spawn(runLobbyClaims) end
            if cfg.AutoRuneMerge and WeaponsRemotes then
                local mergeAll = WeaponsRemotes:FindFirstChild("RuneMergeAll")
                if mergeAll and mergeAll:IsA("RemoteFunction") then
                    task.spawn(function() pcall(function() mergeAll:InvokeServer() end) end)
                end
            end
            if cfg.AutoRequeue and PlayMenue and workspace:FindFirstChild("Lobby") then
                local aktion = PlayMenue:FindFirstChild("Aktion")
                if aktion and aktion:IsA("RemoteEvent") then
                    task.spawn(function()
                        pcall(function() aktion:FireServer(cfg.RequeueMode) end)
                        task.wait(0.4)
                        pcall(function() aktion:FireServer("Start") end)
                    end)
                end
            end
        end
    end)

    ctx.registerCleanup(function()
        if hbConn then hbConn:Disconnect() end
    end)
end

modules.games[10775817418] = function(ctx)
    -- Ability Arena (ReplicatedStorage.Shared.Remotes.UseAbility)
    -- Captured signatures:
    --   UseAbility:FireServer("Flamethrower")                      -- channel, no arg
    --   UseAbility:FireServer("Fireballs", Vector3)                -- ground position (y = 0)
    --   UseAbility:FireServer("MeteorFireball", { enemyModel, Vector3 })
    --   ChannelAim:FireServer(Vector3 flatDir) / StopChannel:FireServer() / ViewDir:FireServer(Vector3 flatDir)
    --   ProgressShop:InvokeServer("BuyStat", "Damage" | "Health"), ("OpenOrbs"), ("TeleportHome")
    --   RollChoice:FireServer(id)  (id comes from RollOffer payload)
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local MainTab = ctx.MainTab
    local Rayfield = ctx.Rayfield
    local genv = (getgenv and getgenv()) or _G
    local newcc = newcclosure or function(f) return f end

    local Shared = ReplicatedStorage:WaitForChild("Shared", 10)
    local Remotes = Shared and Shared:WaitForChild("Remotes", 10)
    local UseAbility = Remotes and Remotes:WaitForChild("UseAbility", 10)
    if not UseAbility then
        MainTab:CreateParagraph({
            Title = "Remotes missing",
            Content = "ReplicatedStorage.Shared.Remotes.UseAbility was not found. Re-run Universal Recon in this server.",
        })
        return
    end
    local ChannelAim = Remotes:FindFirstChild("ChannelAim")
    local StopChannel = Remotes:FindFirstChild("StopChannel")
    local ViewDir = Remotes:FindFirstChild("ViewDir")
    local ProgressShop = Remotes:FindFirstChild("ProgressShop")
    local ReviveRemote = Remotes:FindFirstChild("Revive")
    local RollOffer = Remotes:FindFirstChild("RollOffer")
    local RollChoice = Remotes:FindFirstChild("RollChoice")

    local cfg = {
        AutoCast = false,
        Learn = true,
        FaceTarget = true,
        AutoFollow = false,
        TargetMode = "Nearest",
        MaxRange = 150,
        CastInterval = 0.35,
        AbilityCd = 0.6,
        ChannelHold = 2.5,
        FollowDistance = 22,
        AutoBuyDamage = false,
        AutoBuyHealth = false,
        AutoBuyCustom = false,
        CustomStat = "",
        BuyInterval = 0.5,
        AutoOrbs = false,
        OrbInterval = 3,
        AutoRevive = false,
        AutoRoll = false,
        RollDelay = 0.6,
    }

    local selfFiring = false
    local function fire(remote, ...)
        if not remote then return false end
        selfFiring = true
        local ok = pcall(remote.FireServer, remote, ...)
        selfFiring = false
        return ok
    end

    local function ser(v, d)
        d = d or 0
        local t = typeof(v)
        if t == "table" then
            if d >= 3 then return "{...}" end
            local parts, n = {}, 0
            for k, x in pairs(v) do
                n = n + 1
                if n > 12 then
                    parts[#parts + 1] = "..."
                    break
                end
                parts[#parts + 1] = tostring(k) .. "=" .. ser(x, d + 1)
            end
            return "{" .. table.concat(parts, ", ") .. "}"
        elseif t == "Instance" then
            return v:GetFullName()
        elseif t == "string" then
            return string.format("%q", v)
        end
        return tostring(v)
    end

    local function flatDir(from, to)
        local d = to - from
        d = Vector3.new(d.X, 0, d.Z)
        if d.Magnitude < 0.01 then return nil end
        return d.Unit
    end

    ---------------------------------------------------------------- abilities
    local abilities, order = {}, {}
    local function registerAbility(name, mode, channel, enabled)
        local ab = { name = name, mode = mode, channel = channel, enabled = enabled, last = 0 }
        abilities[name] = ab
        order[#order + 1] = ab
        MainTab:CreateToggle({
            Name = "Cast: " .. name .. " [" .. mode .. (channel and ", channel" or "") .. "]",
            CurrentValue = enabled,
            Flag = "UA_Ab_" .. name,
            Callback = function(v) ab.enabled = v end,
        })
        return ab
    end

    ---------------------------------------------------------------- learn mode
    -- The hook only records into a queue (no Instance calls inside the hook).
    local pendingLearn = {}
    local lastUse = nil
    genv._UA_Handler = function(self, method, ...)
        if selfFiring or ctx.isUnloaded() or not cfg.Learn then return end
        if checkcaller and checkcaller() then return end
        if method ~= "FireServer" then return end
        if self == UseAbility then
            local name, a2 = ...
            if type(name) ~= "string" then return end
            local mode = "none"
            local ta = typeof(a2)
            if ta == "Vector3" then
                mode = "pos"
            elseif ta == "table" then
                mode = "target"
            end
            lastUse = { name = name, t = os.clock() }
            pendingLearn[#pendingLearn + 1] = { name = name, mode = mode }
        elseif ChannelAim and self == ChannelAim and lastUse and (os.clock() - lastUse.t) < 0.6 then
            pendingLearn[#pendingLearn + 1] = { name = lastUse.name, channel = true }
        end
    end

    local hookOk = false
    if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
        hookOk = true
        if not genv._UA_HookInstalled then
            genv._UA_HookInstalled = true
            local old
            old = hookmetamethod(game, "__namecall", newcc(function(self, ...)
                local h = genv._UA_Handler
                if h then
                    local m = getnamecallmethod()
                    if m == "FireServer" then
                        pcall(h, self, m, ...)
                    end
                end
                return old(self, ...)
            end))
        end
    end

    local function processLearn()
        while #pendingLearn > 0 do
            local e = table.remove(pendingLearn, 1)
            local ab = abilities[e.name]
            if not ab then
                registerAbility(e.name, e.mode or "none", e.channel or false, true)
                Rayfield:Notify({ Title = "Learned ability", Content = e.name .. " (" .. (e.mode or "none") .. ")", Duration = 3 })
            else
                if e.mode then ab.mode = e.mode end
                if e.channel then ab.channel = true end
            end
        end
    end

    ---------------------------------------------------------------- targets
    local function getEnemies(origin)
        local list = {}
        local folder = workspace:FindFirstChild("Enemies")
        if not folder then return list end
        for _, m in ipairs(folder:GetChildren()) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local root = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart")
            if hum and root and hum.Health > 0 then
                local pos = root.Position
                list[#list + 1] = { model = m, hum = hum, pos = pos, dist = (pos - origin).Magnitude }
            end
        end
        return list
    end

    local function pickTarget(list)
        local best
        for _, e in ipairs(list) do
            if not best then
                best = e
            elseif cfg.TargetMode == "LowestHP" then
                if e.hum.Health < best.hum.Health then best = e end
            elseif e.dist < best.dist then
                best = e
            end
        end
        return best
    end

    ---------------------------------------------------------------- casting
    local channel = nil
    local function endChannel(now)
        if channel then
            channel.ab.last = now or os.clock()
            channel = nil
            fire(StopChannel)
        end
    end

    local function castAbility(ab, target, hrp)
        local dir = flatDir(hrp.Position, target.pos)
        if cfg.FaceTarget and dir and ViewDir then fire(ViewDir, dir) end
        if ab.mode == "pos" then
            fire(UseAbility, ab.name, Vector3.new(target.pos.X, 0, target.pos.Z))
        elseif ab.mode == "target" then
            fire(UseAbility, ab.name, { target.model, target.pos })
        else
            fire(UseAbility, ab.name)
        end
        if ab.channel then
            channel = { ab = ab, t0 = os.clock(), lastAim = 0 }
        end
    end

    ---------------------------------------------------------------- progression
    local busy = {}
    local function invokeShop(key, ...)
        if busy[key] or not ProgressShop then return end
        busy[key] = true
        local args = table.pack(...)
        task.spawn(function()
            pcall(function()
                ProgressShop:InvokeServer(table.unpack(args, 1, args.n))
            end)
            busy[key] = false
        end)
    end

    local lastOffer = nil
    local function findId(v, d)
        d = d or 0
        if type(v) ~= "table" or d > 3 then return nil end
        if v.id ~= nil then return v.id end
        if v.Id ~= nil then return v.Id end
        for _, x in pairs(v) do
            local r = findId(x, d + 1)
            if r ~= nil then return r end
        end
        return nil
    end

    local offerConn
    if RollOffer then
        offerConn = RollOffer.OnClientEvent:Connect(function(...)
            lastOffer = table.pack(...)
            if not cfg.AutoRoll or not RollChoice then return end
            local id = findId(lastOffer)
            if id == nil and type(lastOffer[1]) == "table" then
                local first = lastOffer[1][1]
                if type(first) == "string" or type(first) == "number" then id = first end
            end
            if id ~= nil then
                task.delay(cfg.RollDelay, function()
                    if not ctx.isUnloaded() then fire(RollChoice, id) end
                end)
            end
        end)
    end

    ---------------------------------------------------------------- UI
    MainTab:CreateSection("Auto Combat")
    MainTab:CreateToggle({ Name = "Auto Cast Abilities", CurrentValue = false, Flag = "UA_AutoCast", Callback = function(v)
        cfg.AutoCast = v
        if not v then endChannel() end
    end })
    MainTab:CreateToggle({ Name = "Learn From My Manual Casts", CurrentValue = true, Flag = "UA_Learn", Callback = function(v) cfg.Learn = v end })
    MainTab:CreateToggle({ Name = "Face Target (ViewDir)", CurrentValue = true, Flag = "UA_Face", Callback = function(v) cfg.FaceTarget = v end })
    MainTab:CreateToggle({ Name = "Auto Follow Nearest Enemy", CurrentValue = false, Flag = "UA_Follow", Callback = function(v) cfg.AutoFollow = v end })
    MainTab:CreateDropdown({
        Name = "Target Mode",
        Options = { "Nearest", "LowestHP" },
        CurrentOption = { "Nearest" },
        MultipleOptions = false,
        Flag = "UA_TargetMode",
        Callback = function(opt)
            cfg.TargetMode = (type(opt) == "table" and opt[1]) or opt or "Nearest"
        end,
    })
    MainTab:CreateSlider({ Name = "Max Cast Range", Range = { 30, 500 }, Increment = 10, Suffix = " studs", CurrentValue = cfg.MaxRange, Flag = "UA_Range", Callback = function(v) cfg.MaxRange = v end })
    MainTab:CreateSlider({ Name = "Delay Between Casts", Range = { 0.1, 2 }, Increment = 0.05, Suffix = " s", CurrentValue = cfg.CastInterval, Flag = "UA_CastInterval", Callback = function(v) cfg.CastInterval = v end })
    MainTab:CreateSlider({ Name = "Per-Ability Retry Cooldown", Range = { 0.2, 5 }, Increment = 0.1, Suffix = " s", CurrentValue = cfg.AbilityCd, Flag = "UA_AbilityCd", Callback = function(v) cfg.AbilityCd = v end })
    MainTab:CreateSlider({ Name = "Channel Hold Time", Range = { 0.5, 10 }, Increment = 0.5, Suffix = " s", CurrentValue = cfg.ChannelHold, Flag = "UA_ChannelHold", Callback = function(v) cfg.ChannelHold = v end })
    MainTab:CreateSlider({ Name = "Follow Distance", Range = { 8, 60 }, Increment = 2, Suffix = " studs", CurrentValue = cfg.FollowDistance, Flag = "UA_FollowDist", Callback = function(v) cfg.FollowDistance = v end })

    MainTab:CreateSection("Abilities (toggle which ones auto-cast)")
    registerAbility("Flamethrower", "none", true, true)
    registerAbility("Fireballs", "pos", false, true)
    registerAbility("MeteorFireball", "target", false, true)
    MainTab:CreateInput({
        Name = "Add Ability (Name:mode[:channel])",
        PlaceholderText = "Railgun:pos   or   Katana:none   (mode = none | pos | target)",
        RemoveTextAfterFocusLost = true,
        Callback = function(text)
            local name, mode, ch = tostring(text):match("^%s*([%w_]+)%s*:?%s*(%a*)%s*:?%s*(%a*)%s*$")
            if not name or name == "" then return end
            if mode ~= "pos" and mode ~= "target" then mode = "none" end
            if abilities[name] then
                abilities[name].mode = mode
                abilities[name].channel = (ch == "channel")
            else
                registerAbility(name, mode, ch == "channel", true)
            end
        end,
    })

    MainTab:CreateSection("Progression")
    MainTab:CreateToggle({ Name = "Auto Buy Damage", CurrentValue = false, Flag = "UA_BuyDamage", Callback = function(v) cfg.AutoBuyDamage = v end })
    MainTab:CreateToggle({ Name = "Auto Buy Health", CurrentValue = false, Flag = "UA_BuyHealth", Callback = function(v) cfg.AutoBuyHealth = v end })
    MainTab:CreateInput({ Name = "Custom Stat Name", PlaceholderText = "stat key used by BuyStat", RemoveTextAfterFocusLost = false, Callback = function(t) cfg.CustomStat = tostring(t or "") end })
    MainTab:CreateToggle({ Name = "Auto Buy Custom Stat", CurrentValue = false, Flag = "UA_BuyCustom", Callback = function(v) cfg.AutoBuyCustom = v end })
    MainTab:CreateSlider({ Name = "Buy Interval", Range = { 0.2, 3 }, Increment = 0.1, Suffix = " s", CurrentValue = cfg.BuyInterval, Flag = "UA_BuyInterval", Callback = function(v) cfg.BuyInterval = v end })
    MainTab:CreateToggle({ Name = "Auto Open Orbs", CurrentValue = false, Flag = "UA_Orbs", Callback = function(v) cfg.AutoOrbs = v end })
    MainTab:CreateToggle({ Name = "Auto Revive (fires Revive on death)", CurrentValue = false, Flag = "UA_Revive", Callback = function(v) cfg.AutoRevive = v end })
    MainTab:CreateToggle({ Name = "Auto Pick Roll Choice (experimental)", CurrentValue = false, Flag = "UA_Roll", Callback = function(v) cfg.AutoRoll = v end })
    MainTab:CreateButton({ Name = "Teleport Home", Callback = function() invokeShop("home", "TeleportHome") end })
    MainTab:CreateButton({
        Name = "Copy Last RollOffer Payload",
        Callback = function()
            local text = lastOffer and ser(lastOffer) or "no RollOffer received yet"
            if ctx.setclipboard then ctx.setclipboard(text) end
            Rayfield:Notify({ Title = "RollOffer", Content = string.sub(text, 1, 120), Duration = 4 })
        end,
    })
    if not hookOk then
        Rayfield:Notify({ Title = "Learn mode unavailable", Content = "Executor lacks hookmetamethod; use Add Ability instead.", Duration = 5 })
    end

    ---------------------------------------------------------------- main loop
    local timers = {}
    local lastCast, lastFollow, lastRevive, rr = 0, 0, 0, 0
    local hbConn = RunService.Heartbeat:Connect(function()
        if ctx.isUnloaded() then return end
        processLearn()

        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hrp or not hum then return end
        local now = os.clock()

        if hum.Health <= 0 then
            endChannel(now)
            if cfg.AutoRevive and ReviveRemote and (now - lastRevive) > 2 then
                lastRevive = now
                fire(ReviveRemote)
            end
            return
        end

        if cfg.AutoBuyDamage and (now - (timers.dmg or 0)) >= cfg.BuyInterval then
            timers.dmg = now
            invokeShop("dmg", "BuyStat", "Damage")
        end
        if cfg.AutoBuyHealth and (now - (timers.hp or 0)) >= cfg.BuyInterval then
            timers.hp = now
            invokeShop("hp", "BuyStat", "Health")
        end
        if cfg.AutoBuyCustom and cfg.CustomStat ~= "" and (now - (timers.custom or 0)) >= cfg.BuyInterval then
            timers.custom = now
            invokeShop("custom", "BuyStat", cfg.CustomStat)
        end
        if cfg.AutoOrbs and (now - (timers.orbs or 0)) >= cfg.OrbInterval then
            timers.orbs = now
            invokeShop("orbs", "OpenOrbs")
        end

        if not cfg.AutoCast and not cfg.AutoFollow then return end

        local target = pickTarget(getEnemies(hrp.Position))

        if cfg.AutoFollow and target and target.dist > cfg.FollowDistance + 4 and (now - lastFollow) > 0.2 then
            lastFollow = now
            local away = flatDir(target.pos, hrp.Position) or Vector3.new(0, 0, 1)
            local dest = target.pos + away * cfg.FollowDistance
            local lookAt = Vector3.new(target.pos.X, target.pos.Y + 2, target.pos.Z)
            hrp.CFrame = CFrame.lookAt(Vector3.new(dest.X, target.pos.Y + 2, dest.Z), lookAt)
            hrp.AssemblyLinearVelocity = Vector3.zero
            target.dist = cfg.FollowDistance
        end

        if not cfg.AutoCast then return end

        if channel then
            if not target or target.dist > cfg.MaxRange or (now - channel.t0) >= cfg.ChannelHold then
                endChannel(now)
            elseif (now - channel.lastAim) >= 0.1 then
                channel.lastAim = now
                local dir = flatDir(hrp.Position, target.pos)
                if dir then
                    fire(ChannelAim, dir)
                    if ViewDir then fire(ViewDir, dir) end
                end
            end
        elseif target and target.dist <= cfg.MaxRange and (now - lastCast) >= cfg.CastInterval then
            local n = #order
            for _ = 1, n do
                rr = rr % n + 1
                local ab = order[rr]
                if ab.enabled and (now - ab.last) >= cfg.AbilityCd then
                    lastCast = now
                    ab.last = now
                    castAbility(ab, target, hrp)
                    break
                end
            end
        end
    end)

    ctx.registerCleanup(function()
        if hbConn then hbConn:Disconnect() end
        if offerConn then offerConn:Disconnect() end
        endChannel()
        genv._UA_Handler = nil
    end)
end

modules.games[10774224502] = function(ctx)
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local MainTab = ctx.MainTab
    local Window = ctx.Window
    local Workspace = game:GetService("Workspace")
    local HttpService = game:GetService("HttpService")
    local log = ctx.log or function() end

    local function getRemote(name)
        return ReplicatedStorage:FindFirstChild(name)
    end

    local ThrowEvent = getRemote("ThrowEvent")
    local TrainingEvent = getRemote("TrainingEvent")
    local TrainingUpgradeEvent = getRemote("TrainingUpgradeEvent")
    local DiceShopEvent = getRemote("DiceShopEvent")
    local PenUpgradeEvent = getRemote("PenUpgradeEvent")
    local IndexClaimEvent = getRemote("IndexClaimEvent")
    local UnitBackpackEvent = getRemote("UnitBackpackEvent")
    local UnitSellEvent = getRemote("UnitSellEvent")
    local FreeRewardEvent = getRemote("FreeRewardEvent")
    local LuckyThrowEvent = getRemote("LuckyThrowEvent")
    local BeginnerQuestEvent = getRemote("BeginnerQuestEvent")

    local Shared = ReplicatedStorage:FindFirstChild("Shared")
    local function safeRequire(name)
        local mod = Shared and Shared:FindFirstChild(name)
        if mod and mod:IsA("ModuleScript") then
            local ok, res = pcall(require, mod)
            if ok then return res end
        end
        return nil
    end

    local DiceCatalog = safeRequire("DiceCatalog")
    local PlotBounds = safeRequire("PlotBounds")
    local ThrowMath = safeRequire("ThrowMath")
    local Config = safeRequire("Config")

    local state = {
        AutoThrow = false,
        AutoTrain = false,
        AutoTrainUpgrade = false,
        AutoClaimIndex = false,
        AutoBuyDice = false,
        AutoUpgradePen = false,
        AutoPlaceBest = false,
        AutoSellWeak = false,
        ShowDropModal = true,
        SilentThrow = false,
    }

    local cfg = {
        ThrowDelay = 0.15,
        TrainDelay = 0.15,
        ProgressionInterval = 2.0,
        UnitManageInterval = 1.5,
        MinIncomeToKeep = 50,
    }

    local latestThrowId = nil
    local throwIdUpdatedAt = 0
    local latestTrainId = nil
    local trainIdUpdatedAt = 0

    local function extractNumericId(...)
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            if type(v) == "number" and v > 0 and v < 1e9 then
                return v
            elseif type(v) == "table" then
                for _, tv in pairs(v) do
                    if type(tv) == "number" and tv > 0 and tv < 1e9 then
                        return tv
                    end
                end
            end
        end
        return nil
    end

    local latestMeterStart = nil
    local meterStartUpdatedAt = 0
    local latestThrowEventName = nil
    local lastEventAtByName = {}

    local function extractEpochTimestamp(...)
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            if type(v) == "number" and v > 1e9 then
                return v
            elseif type(v) == "table" then
                for _, tv in pairs(v) do
                    if type(tv) == "number" and tv > 1e9 then
                        return tv
                    end
                end
            end
        end
        return nil
    end

    local activeThrowSid = nil
    local returningSid = nil
    local throwStartedAt = 0
    local activeThrowCycle = false
    local getPeakThrowTime
    local disabledThrowConns = {}
    local myThrowCallback = nil

    local function setSilentThrow(enabled)
        if enabled then
            table.clear(disabledThrowConns)
            if type(getconnections) == "function" and ThrowEvent and ThrowEvent:IsA("RemoteEvent") then
                local ok, list = pcall(getconnections, ThrowEvent.OnClientEvent)
                if ok and type(list) == "table" then
                    for _, conn in ipairs(list) do
                        local isOurs = (conn == throwConn) or (myThrowCallback and conn.Function == myThrowCallback)
                        if not isOurs then
                            local dOk = pcall(function() conn:Disable() end)
                            if dOk then
                                table.insert(disabledThrowConns, conn)
                            end
                        end
                    end
                end
            end
            pcall(function()
                local cam = Workspace.CurrentCamera
                if cam then
                    cam.CameraType = Enum.CameraType.Custom
                end
            end)
            local pgui = LocalPlayer:FindFirstChild("PlayerGui")
            if pgui then
                for _, gName in ipairs({ "ThrowHUD", "ThrowLetterbox", "ThrowTransition", "RevealHUD", "ThrowControlsHUD", "ThrowFlightAir" }) do
                    local g = pgui:FindFirstChild(gName)
                    if g and g:IsA("ScreenGui") then
                        g.Enabled = false
                    end
                end
            end
            log("THROW", string.format("Silent Throw enabled (disabled %d game listeners)", #disabledThrowConns))
        else
            for _, conn in ipairs(disabledThrowConns) do
                pcall(function() conn:Enable() end)
            end
            table.clear(disabledThrowConns)
            log("THROW", "Silent Throw disabled (restored game listeners)")
        end
    end

    local throwConn, trainConn
    if ThrowEvent and ThrowEvent:IsA("RemoteEvent") then
        myThrowCallback = function(...)
            local evName = tostring(select(1, ...))
            local id = extractNumericId(...)
            local mStart = extractEpochTimestamp(...)
            latestThrowEventName = evName
            lastEventAtByName[evName] = os.clock()
            if mStart then
                latestMeterStart = mStart
                meterStartUpdatedAt = os.clock()
            end
            if id then
                latestThrowId = id
                throwIdUpdatedAt = os.clock()
                if evName ~= "SkipUnavailable" then
                    log("THROW_EV", string.format("ev=%s sid=%s%s", evName, tostring(id), mStart and (" meterStart=" .. tostring(mStart)) or ""))
                end
            end

            if not state.AutoThrow or not id or ctx.isUnloaded() then
                return
            end

            if evName == "Enter" then
                activeThrowSid = id
                activeThrowCycle = true
                throwStartedAt = os.clock()
                pcall(function() ThrowEvent:FireServer("EnterCovered", id) end)
            elseif evName == "Begin" then
                activeThrowSid = id
                activeThrowCycle = true
                throwStartedAt = os.clock()
                task.spawn(function()
                    if not getPeakThrowTime then return end
                    local period = (Config and Config.Throw and Config.Throw.MeterPeriod) or 0.9615384615384615
                    local peakT, peakScore = getPeakThrowTime()
                    local baseStart = mStart or latestMeterStart
                    if baseStart then
                        while peakT < baseStart + 0.35 do
                            peakT = peakT + period
                        end
                    end
                    local waitForPeak = peakT - Workspace:GetServerTimeNow()
                    if waitForPeak > 0.01 and waitForPeak < 1.2 then
                        task.wait(waitForPeak)
                    end
                    if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id then return end
                    pcall(function() ThrowEvent:FireServer("Throw", id, peakT) end)
                    log("THROW", string.format("Fired Throw sid=%s score=%.2f", tostring(id), tonumber(peakScore) or 0))
                end)
            elseif evName == "Rated" then
                task.delay(0.1, function()
                    if state.AutoThrow and not ctx.isUnloaded() and activeThrowSid == id then
                        pcall(function() ThrowEvent:FireServer("Released", id) end)
                    end
                end)
            elseif evName == "Launch" then
                task.spawn(function()
                    task.wait(0.8)
                    while state.AutoThrow and not ctx.isUnloaded() and activeThrowSid == id and returningSid ~= id do
                        pcall(function() ThrowEvent:FireServer("SkipRoll", id) end)
                        task.wait(0.1)
                        if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id or returningSid == id then break end
                        pcall(function() ThrowEvent:FireServer("ResultShown", id) end)
                        task.wait(0.1)
                        if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id or returningSid == id then break end
                        pcall(function() ThrowEvent:FireServer("ThrowAgain", id) end)
                        task.wait(0.35)
                    end
                end)
            elseif evName == "PrepareReturn" then
                returningSid = id
                pcall(function() ThrowEvent:FireServer("ReturnCovered", id) end)
            elseif evName == "Return" then
                returningSid = id
                pcall(function() ThrowEvent:FireServer("ReturnArrived", id) end)
            elseif evName == "End" then
                if activeThrowSid == id then
                    activeThrowSid = nil
                    activeThrowCycle = false
                end
                log("THROW", "Session ended sid=" .. tostring(id))
            end
        end
        throwConn = ThrowEvent.OnClientEvent:Connect(myThrowCallback)
    end
    local activeTrainSid = nil
    local trainSessionStart = 0

    if TrainingEvent and TrainingEvent:IsA("RemoteEvent") then
        trainConn = TrainingEvent.OnClientEvent:Connect(function(...)
            local evName = tostring(select(1, ...))
            local id = extractNumericId(...)
            local arg3 = select(3, ...)
            if id then
                latestTrainId = id
                trainIdUpdatedAt = os.clock()
                if id ~= activeTrainSid then
                    activeTrainSid = id
                    trainSessionStart = os.clock()
                    if state.AutoTrain and not ctx.isUnloaded() then
                        pcall(function() TrainingEvent:FireServer("Covered", id) end)
                    end
                end
                log("TRAIN_EV", string.format("ev=%s sid=%s%s", evName, tostring(id), arg3 ~= nil and (" arg3=" .. tostring(arg3)) or ""))
                if state.AutoTrain and not ctx.isUnloaded() then
                    if string.find(string.lower(evName), "bonus") then
                        local bIdx = type(arg3) == "number" and arg3 or math.max(1, math.floor((os.clock() - trainSessionStart) / ((Config and Config.Training and Config.Training.BonusInterval) or 5)) + 1)
                        pcall(function() TrainingEvent:FireServer("Bonus", id, bIdx) end)
                        log("TRAIN", string.format("Instant Bonus x2 sid=%s idx=%d", tostring(id), bIdx))
                    elseif string.find(string.lower(evName), "stop") or string.find(string.lower(evName), "end") then
                        if activeTrainSid == id then
                            activeTrainSid = nil
                        end
                    end
                end
            end
        end)
    end

    local customThrowCFrame = nil
    local tpBusy = false
    local priorityAction = nil

    local SUFFIX_MULT = {
        k = 1e3, m = 1e6, b = 1e9, t = 1e12,
        qa = 1e15, qi = 1e18, sx = 1e21, sp = 1e24, oc = 1e27, no = 1e30, dc = 1e33,
    }

    local function parseMoney(val)
        if type(val) == "number" then return val end
        if type(val) ~= "string" then return 0 end
        local cleaned = string.gsub(val, "[%$,%s]", "")
        local numStr, suffix = string.match(cleaned, "^([%d%.]+)([%a]*)$")
        local n = tonumber(numStr)
        if not n then return 0 end
        if suffix and #suffix > 0 then
            local mult = SUFFIX_MULT[string.lower(suffix)]
            if mult then return n * mult end
        end
        return n
    end

    local function getPlayerCash()
        local attrCash = LocalPlayer:GetAttribute("Cash") or LocalPlayer:GetAttribute("Money")
        if type(attrCash) == "number" then return attrCash end
        local ls = LocalPlayer:FindFirstChild("leaderstats")
        local moneyVal = ls and ls:FindFirstChild("Money")
        if moneyVal and moneyVal:IsA("ValueBase") then
            return parseMoney(moneyVal.Value)
        end
        return 0
    end

    local function getRoot()
        local char = LocalPlayer.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end

    local function pivotTo(cf)
        local char = LocalPlayer.Character
        local root = getRoot()
        if not char or not root or not cf then return false end
        pcall(function()
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            char:PivotTo(cf)
        end)
        return true
    end

    local function withTempTeleport(targetCf, waitSec, fn)
        if not targetCf or tpBusy then return false end
        local root = getRoot()
        if not root then return false end
        tpBusy = true
        local savedCf = root.CFrame
        pivotTo(targetCf)
        task.wait(waitSec or 0.25)
        local ok, err = pcall(fn)
        if not ok then
            log("ERR", "withTempTeleport fn failed: " .. tostring(err))
        end
        task.wait(0.1)
        if not ctx.isUnloaded() then
            pivotTo(savedCf)
        end
        tpBusy = false
        return ok
    end

    local function runPriorityAction(tag, targetCf, waitSec, fn)
        if priorityAction or tpBusy then return false end
        priorityAction = tag
        local waitEnd = os.clock() + 2.0
        while activeThrowCycle and os.clock() < waitEnd and not ctx.isUnloaded() do
            task.wait(0.05)
        end
        local ok = withTempTeleport(targetCf, waitSec, fn)
        priorityAction = nil
        return ok
    end

    local function getThrowZoneCFrame()
        if customThrowCFrame then
            return customThrowCFrame
        end
        local lobby = Workspace:FindFirstChild("Lobby")
        if lobby then
            for _, desc in ipairs(lobby:GetDescendants()) do
                if desc:IsA("BasePart") or desc:IsA("Model") then
                    local lower = string.lower(desc.Name)
                    if string.find(lower, "throw") or string.find(lower, "entry") or string.find(lower, "pad") or string.find(lower, "zone") then
                        local ok, p = pcall(function() return desc:GetPivot() end)
                        if ok and p then
                            return p * CFrame.new(0, 3, 0)
                        end
                    end
                end
            end
        end
        local barrier = Workspace:FindFirstChild("ThrowLaneBarrier")
        if barrier then
            local ok, p = pcall(function() return barrier:GetPivot() end)
            if ok and p then
                return p * CFrame.new(0, 3, -6)
            end
        end
        return nil
    end

    getPeakThrowTime = function()
        local now = Workspace:GetServerTimeNow()
        local period = (Config and Config.Throw and Config.Throw.MeterPeriod) or 0.9615384615384615
        if ThrowMath and type(ThrowMath.meterPosition) == "function" then
            local bestT = now
            local bestScore = -math.huge
            for i = 0, 47 do
                local candidate = now + (i / 48) * period
                local elapsed = latestMeterStart and (candidate - latestMeterStart) or candidate
                local okPos, pos = pcall(ThrowMath.meterPosition, elapsed, period)
                if not okPos or type(pos) ~= "number" then
                    okPos, pos = pcall(ThrowMath.meterPosition, elapsed)
                end
                if (not okPos or type(pos) ~= "number") and latestMeterStart then
                    okPos, pos = pcall(ThrowMath.meterPosition, latestMeterStart, candidate)
                end
                if okPos and type(pos) == "number" then
                    local score = pos
                    if type(ThrowMath.boost) == "function" then
                        local okBoost, b = pcall(ThrowMath.boost, pos)
                        if okBoost and type(b) == "number" then
                            score = b
                        end
                    end
                    if score > bestScore then
                        bestScore = score
                        bestT = candidate
                    end
                end
            end
            if bestScore > -math.huge then
                return bestT, bestScore
            end
        end
        if latestMeterStart then
            local k = math.ceil((now - latestMeterStart) / period)
            local peakT = latestMeterStart + (k - 0.5) * period
            if peakT < now then
                peakT = peakT + period
            end
            return peakT, 1.0
        end
        return now, 0
    end

    local function getMyPlot()
        local idx = LocalPlayer:GetAttribute("PlotIndex")
        if type(idx) == "number" then
            local p = Workspace:FindFirstChild("Plot" .. tostring(idx))
            if p then return p end
        end
        for i = 1, 5 do
            local p = Workspace:FindFirstChild("Plot" .. i)
            if p and p:GetAttribute("OwnerUserId") == LocalPlayer.UserId then
                return p
            end
        end
        return nil
    end

    local function getGroundY()
        local plot = getMyPlot()
        local ground = plot and plot:FindFirstChild("PlotGround")
        if ground and ground:IsA("BasePart") then
            return ground.Position.Y + (ground.Size.Y * 0.5) + 3.0
        end
        local root = getRoot()
        return root and root.Position.Y or 3.0
    end

    local function toGroundCFrame(cf, offsetVec)
        if not cf then return nil end
        local p = cf.Position + (offsetVec or Vector3.zero)
        return CFrame.new(p.X, getGroundY(), p.Z)
    end

    local function computePlacementPos(plot, slotIndex)
        if PlotBounds and type(PlotBounds.read) == "function" then
            local ok, bounds = pcall(PlotBounds.read, plot)
            if ok and type(bounds) == "table" and bounds.frame and bounds.size then
                local cols = 4
                local row = math.floor((slotIndex - 1) / cols)
                local col = (slotIndex - 1) % cols
                local halfX = math.max(1, (bounds.size.X * 0.5) - 4)
                local halfZ = math.max(1, (bounds.size.Z * 0.5) - 4)
                local offsetX = -halfX + (col / math.max(1, cols - 1)) * (halfX * 2)
                local offsetZ = -halfZ + ((row % 5) / 4) * (halfZ * 2)
                local worldPos = bounds.frame:PointToWorldSpace(Vector3.new(offsetX, 0, offsetZ))
                return Vector3.new(worldPos.X, bounds.frame.Position.Y + 0.6, worldPos.Z)
            end
        end
        local ground = plot and plot:FindFirstChild("PlotGround")
        if ground and ground:IsA("BasePart") then
            local angle = slotIndex * 0.8
            local r = 4 + (slotIndex % 4) * 3
            return ground.Position + Vector3.new(math.cos(angle) * r, ground.Size.Y * 0.5 + 0.5, math.sin(angle) * r)
        end
        return Vector3.new(-66, 0.5, -26)
    end

    -- MainTab: Automation
    MainTab:CreateSection("Throw & Train Automation")
    MainTab:CreateToggle({
        Name = "Auto Throw (Fast Skip)",
        CurrentValue = false,
        Flag = "TAD_AutoThrow",
        Callback = function(v) state.AutoThrow = v end,
    })
    MainTab:CreateToggle({
        Name = "Show Drop Modal",
        CurrentValue = true,
        Flag = "TAD_ShowDropModal",
        Callback = function(v) state.ShowDropModal = v end,
    })
    MainTab:CreateToggle({
        Name = "Silent Throw (No Cutscene / Free Cam)",
        CurrentValue = false,
        Flag = "TAD_SilentThrow",
        Callback = function(v)
            state.SilentThrow = v
            setSilentThrow(v)
        end,
    })
    MainTab:CreateButton({
        Name = "Set Throw Spot (Current Pos)",
        Callback = function()
            local root = getRoot()
            if root then
                customThrowCFrame = root.CFrame
                log("THROW", string.format("Custom Throw Spot set: (%.1f, %.1f, %.1f)", root.Position.X, root.Position.Y, root.Position.Z))
                ctx.Rayfield:Notify({ Title = "Throw Spot Saved", Content = "Auto Throw will stand here before throwing.", Duration = 3 })
            end
        end,
    })
    MainTab:CreateSlider({
        Name = "Throw Step Delay (s)",
        Range = { 0.03, 1.0 },
        Increment = 0.01,
        CurrentValue = cfg.ThrowDelay,
        Flag = "TAD_ThrowDelay",
        Callback = function(v) cfg.ThrowDelay = v end,
    })
    MainTab:CreateToggle({
        Name = "Auto Train + Bonus",
        CurrentValue = false,
        Flag = "TAD_AutoTrain",
        Callback = function(v) state.AutoTrain = v end,
    })
    MainTab:CreateButton({
        Name = "Test Bonus Burst (1..10)",
        Callback = function()
            local sid = activeTrainSid or latestTrainId
            if not sid or not TrainingEvent then
                ctx.Rayfield:Notify({ Title = "Bonus Burst", Content = "Start training first so we have a session ID.", Duration = 3 })
                return
            end
            task.spawn(function()
                for i = 1, 10 do
                    if ctx.isUnloaded() then break end
                    pcall(function() TrainingEvent:FireServer("Bonus", sid, i) end)
                    task.wait(0.03)
                end
                log("TRAIN", "Fired Bonus Burst 1..10 sid=" .. tostring(sid))
                ctx.Rayfield:Notify({ Title = "Bonus Burst Sent", Content = "Fired Bonus 1..10 on sid=" .. tostring(sid) .. ". Watch Throw Power!", Duration = 3 })
            end)
        end,
    })
    MainTab:CreateSlider({
        Name = "Train Step Delay (s)",
        Range = { 0.03, 1.0 },
        Increment = 0.01,
        CurrentValue = cfg.TrainDelay,
        Flag = "TAD_TrainDelay",
        Callback = function(v) cfg.TrainDelay = v end,
    })
    MainTab:CreateToggle({
        Name = "Auto Upgrade Training Bar",
        CurrentValue = false,
        Flag = "TAD_AutoTrainUpgrade",
        Callback = function(v) state.AutoTrainUpgrade = v end,
    })

    -- Progression & Units Tab
    local ProgUnitsTab = Window:CreateTab("Progression & Units", 4483362458)
    ProgUnitsTab:CreateSection("Progression")
    ProgUnitsTab:CreateToggle({
        Name = "Auto Claim Index (ClaimAll)",
        CurrentValue = false,
        Flag = "TAD_AutoClaimIndex",
        Callback = function(v) state.AutoClaimIndex = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Buy Next Dice",
        CurrentValue = false,
        Flag = "TAD_AutoBuyDice",
        Callback = function(v) state.AutoBuyDice = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Upgrade Pen",
        CurrentValue = false,
        Flag = "TAD_AutoUpgradePen",
        Callback = function(v) state.AutoUpgradePen = v end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Index All",
        Callback = function()
            if IndexClaimEvent then pcall(function() IndexClaimEvent:FireServer("ClaimAll") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Free Reward",
        Callback = function()
            if FreeRewardEvent then pcall(function() FreeRewardEvent:FireServer("Claim") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Lucky Throw",
        Callback = function()
            if LuckyThrowEvent then pcall(function() LuckyThrowEvent:FireServer("Claim") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Beginner Quest",
        Callback = function()
            if BeginnerQuestEvent then pcall(function() BeginnerQuestEvent:FireServer("Claim") end) end
        end,
    })

    ProgUnitsTab:CreateSection("Units")
    ProgUnitsTab:CreateToggle({
        Name = "Auto Place Best Units",
        CurrentValue = false,
        Flag = "TAD_AutoPlaceBest",
        Callback = function(v) state.AutoPlaceBest = v end,
    })
    ProgUnitsTab:CreateSlider({
        Name = "Min Income To Keep",
        Range = { 0, 10000 },
        Increment = 10,
        CurrentValue = cfg.MinIncomeToKeep,
        Flag = "TAD_MinIncomeToKeep",
        Callback = function(v) cfg.MinIncomeToKeep = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Sell Below Threshold",
        CurrentValue = false,
        Flag = "TAD_AutoSellWeak",
        Callback = function(v) state.AutoSellWeak = v end,
    })

    -- Worker Loops
    task.spawn(function()
        local lastWarnAt = 0
        while not ctx.isUnloaded() do
            if state.AutoThrow and ThrowEvent then
                if priorityAction ~= nil or tpBusy then
                    task.wait(0.2)
                    continue
                end

                if activeThrowSid ~= nil and (os.clock() - throwStartedAt) > 20 then
                    log("THROW", "Session timeout reset sid=" .. tostring(activeThrowSid))
                    activeThrowSid = nil
                    activeThrowCycle = false
                end

                if activeThrowSid == nil then
                    local zoneCf = customThrowCFrame or toGroundCFrame(getThrowZoneCFrame())
                    local root = getRoot()
                    if zoneCf and root and (root.Position - zoneCf.Position).Magnitude > 6 then
                        pivotTo(zoneCf)
                        task.wait(0.15)
                    end
                    pcall(function() ThrowEvent:FireServer("RequestEntry") end)
                    task.wait(1.5)
                    if activeThrowSid == nil and os.clock() - lastWarnAt > 5 then
                        lastWarnAt = os.clock()
                        local zStr = zoneCf and string.format("(%.1f, %.1f, %.1f)", zoneCf.Position.X, zoneCf.Position.Y, zoneCf.Position.Z) or "nil"
                        log("THROW", "Waiting for Enter event (zone=" .. zStr .. ")")
                    end
                else
                    task.wait(0.25)
                end
            else
                activeThrowSid = nil
                activeThrowCycle = false
                task.wait(0.2)
            end
        end
    end)

    task.spawn(function()
        local lastLoggedIdx = 0
        local lastTrainSessionId = nil
        while not ctx.isUnloaded() do
            if state.AutoTrain and TrainingEvent then
                if priorityAction ~= nil or tpBusy then
                    task.wait(0.2)
                    continue
                end
                local plot = getMyPlot()
                local bar = plot and plot:FindFirstChild("PowerUpgradeBar")
                local root = getRoot()
                local trainingActive = LocalPlayer:GetAttribute("TrainingActive") == true
                if not trainingActive and bar and root then
                    local barCf = toGroundCFrame(bar:GetPivot(), Vector3.new(0, 0, 4))
                    if barCf and (root.Position - barCf.Position).Magnitude > 8 then
                        pivotTo(barCf)
                        task.wait(0.25)
                    end
                end

                local sid = activeTrainSid or latestTrainId
                if sid then
                    if sid ~= lastTrainSessionId then
                        lastTrainSessionId = sid
                        lastLoggedIdx = 0
                        if trainSessionStart == 0 then
                            trainSessionStart = os.clock()
                        end
                        pcall(function() TrainingEvent:FireServer("Covered", sid) end)
                        log("TRAIN", "Started session sid=" .. tostring(sid))
                    end
                    local bonusInterval = (Config and Config.Training and Config.Training.BonusInterval) or 5
                    local elapsed = math.max(0, os.clock() - trainSessionStart)
                    local idx = math.max(1, math.floor(elapsed / bonusInterval) + 1)
                    pcall(function() TrainingEvent:FireServer("Bonus", sid, idx) end)
                    if idx > 1 then
                        pcall(function() TrainingEvent:FireServer("Bonus", sid, idx - 1) end)
                    end
                    if idx ~= lastLoggedIdx then
                        lastLoggedIdx = idx
                        log("TRAIN", string.format("Synced Bonus x2 sid=%s idx=%d", tostring(sid), idx))
                    end
                end
                task.wait(0.5)
            else
                if lastTrainSessionId and TrainingEvent then
                    local sid = lastTrainSessionId
                    lastTrainSessionId = nil
                    activeTrainSid = nil
                    lastLoggedIdx = 0
                    pcall(function() TrainingEvent:FireServer("Stop", sid) end)
                    pcall(function() TrainingEvent:FireServer("StopCovered", sid) end)
                    log("TRAIN", "Stopped session sid=" .. tostring(sid))
                end
                task.wait(0.2)
            end
        end
    end)

    task.spawn(function()
        local sortedDice = nil
        if DiceCatalog and type(DiceCatalog.entries) == "table" then
            sortedDice = {}
            for _, entry in ipairs(DiceCatalog.entries) do
                table.insert(sortedDice, entry)
            end
            table.sort(sortedDice, function(a, b)
                return (a.order or 0) < (b.order or 0)
            end)
        end

        while not ctx.isUnloaded() do
            local cash = getPlayerCash()

            if state.AutoTrainUpgrade and TrainingUpgradeEvent then
                local plot = getMyPlot()
                local bar = plot and plot:FindFirstChild("PowerUpgradeBar")
                if bar then
                    local tier = bar:GetAttribute("TrainingUpgradeTier") or 1
                    local nextPrice = Config and Config.Training and Config.Training.UpgradePrices and Config.Training.UpgradePrices[tier + 1]
                    if nextPrice == nil or cash >= nextPrice then
                        runPriorityAction("UPGRADE", toGroundCFrame(bar:GetPivot(), Vector3.new(0, 0, 4)), 0.25, function()
                            TrainingUpgradeEvent:FireServer(bar, 1)
                            log("UPGRADE", string.format("Fired TrainingUpgradeEvent tier=%d->%d cash=%.0f", tier, tier + 1, cash))
                        end)
                    end
                end
            end

            if state.AutoClaimIndex and IndexClaimEvent then
                pcall(function() IndexClaimEvent:FireServer("ClaimAll") end)
            end

            if state.AutoBuyDice and DiceShopEvent and sortedDice then
                local plot = getMyPlot()
                local diceShop = plot and plot:FindFirstChild("DiceShop")
                for _, entry in ipairs(sortedDice) do
                    if entry.id and not LocalPlayer:GetAttribute("OwnsDice_" .. tostring(entry.id)) then
                        local price = entry.price or 0
                        if cash >= price then
                            if diceShop then
                                runPriorityAction("DICE", toGroundCFrame(diceShop:GetPivot()), 0.35, function()
                                    DiceShopEvent:FireServer(entry.id)
                                    log("DICE", string.format("Bought %s (price=%.0f cash=%.0f)", tostring(entry.id), price, cash))
                                end)
                            else
                                pcall(function() DiceShopEvent:FireServer(entry.id) end)
                            end
                        end
                        break
                    end
                end
            end

            if state.AutoUpgradePen and PenUpgradeEvent then
                pcall(function() PenUpgradeEvent:FireServer() end)
            end

            task.wait(cfg.ProgressionInterval)
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            local unitsFolder = LocalPlayer:FindFirstChild("Units")
            if unitsFolder then
                local units = {}
                local equippedCount = 0
                for _, u in ipairs(unitsFolder:GetChildren()) do
                    local inc = u:GetAttribute("IncomePerSecond") or 0
                    local eq = u:GetAttribute("Equipped") == true
                    if eq then equippedCount += 1 end
                    table.insert(units, {
                        uuid = u.Name,
                        income = inc,
                        equipped = eq,
                    })
                end

                if state.AutoPlaceBest and UnitBackpackEvent then
                    local plot = getMyPlot()
                    local limit = LocalPlayer:GetAttribute("EquipLimit") or 8
                    if plot and equippedCount < limit then
                        table.sort(units, function(a, b) return a.income > b.income end)
                        local slot = equippedCount + 1
                        for _, u in ipairs(units) do
                            if slot > limit then break end
                            if not u.equipped then
                                local pos = computePlacementPos(plot, slot)
                                pcall(function() UnitBackpackEvent:FireServer("Place", u.uuid, pos) end)
                                slot += 1
                                task.wait(0.15)
                            end
                        end
                    end
                end

                if state.AutoSellWeak and UnitSellEvent then
                    for _, u in ipairs(units) do
                        if not u.equipped and u.income < cfg.MinIncomeToKeep then
                            local txId = HttpService:GenerateGUID(false)
                            pcall(function() UnitSellEvent:FireServer("SellFromUnits", u.uuid, txId, { u.uuid }) end)
                            task.wait(0.15)
                        end
                    end
                end
            end

            task.wait(cfg.UnitManageInterval)
        end
    end)

    -- Drop Notification Modal (listens to LocalPlayer.Units.ChildAdded)
    local RARITY_COLORS = {
        Common = Color3.fromRGB(180, 185, 195),
        Uncommon = Color3.fromRGB(80, 210, 115),
        Rare = Color3.fromRGB(70, 155, 255),
        Epic = Color3.fromRGB(175, 90, 255),
        Legendary = Color3.fromRGB(255, 185, 50),
        Mythic = Color3.fromRGB(255, 75, 110),
        Divine = Color3.fromRGB(255, 235, 115),
        Cosmic = Color3.fromRGB(85, 240, 255),
        Spectral = Color3.fromRGB(165, 255, 225),
        Primordial = Color3.fromRGB(255, 95, 215),
        Exclusive = Color3.fromRGB(255, 130, 65),
    }

    local function getModalParent()
        if type(gethui) == "function" then
            local ok, res = pcall(gethui)
            if ok and res then return res end
        end
        local core = game:GetService("CoreGui")
        local okCore = pcall(function() return core.Name end)
        if okCore then return core end
        return LocalPlayer:FindFirstChild("PlayerGui")
    end

    local dropGui = Instance.new("ScreenGui")
    dropGui.Name = "TAD_DropModal"
    dropGui.ResetOnSpawn = false
    dropGui.IgnoreGuiInset = true
    dropGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

    local dropCard = Instance.new("Frame")
    dropCard.Size = UDim2.new(0, 340, 0, 74)
    dropCard.Position = UDim2.new(0.5, -170, 0, 18)
    dropCard.BackgroundColor3 = Color3.fromRGB(17, 20, 28)
    dropCard.BackgroundTransparency = 0.06
    dropCard.BorderSizePixel = 0
    dropCard.Visible = false
    dropCard.Parent = dropGui

    local dropCorner = Instance.new("UICorner")
    dropCorner.CornerRadius = UDim.new(0, 10)
    dropCorner.Parent = dropCard

    local dropStroke = Instance.new("UIStroke")
    dropStroke.Thickness = 1.5
    dropStroke.Color = Color3.fromRGB(70, 155, 255)
    dropStroke.Parent = dropCard

    local dropAccent = Instance.new("Frame")
    dropAccent.Size = UDim2.new(0, 5, 1, -16)
    dropAccent.Position = UDim2.new(0, 8, 0, 8)
    dropAccent.BackgroundColor3 = Color3.fromRGB(70, 155, 255)
    dropAccent.BorderSizePixel = 0
    dropAccent.Parent = dropCard
    local accentCorner = Instance.new("UICorner")
    accentCorner.CornerRadius = UDim.new(0, 4)
    accentCorner.Parent = dropAccent

    local dropHeader = Instance.new("TextLabel")
    dropHeader.Size = UDim2.new(1, -28, 0, 16)
    dropHeader.Position = UDim2.new(0, 20, 0, 8)
    dropHeader.BackgroundTransparency = 1
    dropHeader.Font = Enum.Font.GothamBold
    dropHeader.Text = "NEW UNIT OBTAINED"
    dropHeader.TextColor3 = Color3.fromRGB(150, 160, 180)
    dropHeader.TextSize = 11
    dropHeader.TextXAlignment = Enum.TextXAlignment.Left
    dropHeader.Parent = dropCard

    local dropTitle = Instance.new("TextLabel")
    dropTitle.Size = UDim2.new(1, -28, 0, 22)
    dropTitle.Position = UDim2.new(0, 20, 0, 25)
    dropTitle.BackgroundTransparency = 1
    dropTitle.Font = Enum.Font.GothamBold
    dropTitle.Text = ""
    dropTitle.TextColor3 = Color3.fromRGB(240, 244, 255)
    dropTitle.TextSize = 15
    dropTitle.TextXAlignment = Enum.TextXAlignment.Left
    dropTitle.TextTruncate = Enum.TextTruncate.AtEnd
    dropTitle.Parent = dropCard

    local dropSub = Instance.new("TextLabel")
    dropSub.Size = UDim2.new(1, -28, 0, 18)
    dropSub.Position = UDim2.new(0, 20, 0, 48)
    dropSub.BackgroundTransparency = 1
    dropSub.Font = Enum.Font.GothamMedium
    dropSub.Text = ""
    dropSub.TextColor3 = Color3.fromRGB(185, 200, 220)
    dropSub.TextSize = 12
    dropSub.TextXAlignment = Enum.TextXAlignment.Left
    dropSub.TextTruncate = Enum.TextTruncate.AtEnd
    dropSub.Parent = dropCard

    dropGui.Parent = getModalParent()

    local modalGen = 0
    local function showDropModal(unitFolder)
        if not unitFolder or ctx.isUnloaded() then return end
        task.wait(0.08)
        if not unitFolder.Parent or ctx.isUnloaded() then return end

        local displayName = unitFolder:GetAttribute("DisplayName") or unitFolder:GetAttribute("ModelName") or unitFolder.Name
        local rarity = unitFolder:GetAttribute("Rarity") or "Common"
        local mutation = unitFolder:GetAttribute("Mutation") or ""
        local income = unitFolder:GetAttribute("IncomePerSecond") or 0
        local weight = unitFolder:GetAttribute("WeightKg") or 0
        local sellPrice = unitFolder:GetAttribute("SellPrice") or 0

        local mutPrefix = (#tostring(mutation) > 0 and mutation ~= "None") and ("[" .. tostring(mutation) .. "] ") or ""
        local titleStr = string.format("[%s] %s%s", tostring(rarity), mutPrefix, tostring(displayName))
        local subStr = string.format("+$%s/s  •  %.2f kg  •  Sell: $%s", tostring(income), tonumber(weight) or 0, tostring(sellPrice))

        log("DROP", titleStr .. " | " .. subStr)
        if not state.ShowDropModal then return end

        local col = RARITY_COLORS[tostring(rarity)] or Color3.fromRGB(70, 155, 255)
        dropStroke.Color = col
        dropAccent.BackgroundColor3 = col
        dropHeader.TextColor3 = col
        dropTitle.Text = titleStr
        dropSub.Text = subStr
        dropCard.Visible = true

        modalGen += 1
        local myGen = modalGen
        task.delay(3.5, function()
            if modalGen == myGen and not ctx.isUnloaded() then
                dropCard.Visible = false
            end
        end)
    end

    local unitAddedConn = nil
    local unitsFolderRef = LocalPlayer:FindFirstChild("Units")
    if unitsFolderRef then
        unitAddedConn = unitsFolderRef.ChildAdded:Connect(function(child)
            task.spawn(showDropModal, child)
        end)
    end

    ctx.registerCleanup(function()
        for k in pairs(state) do state[k] = false end
        pcall(setSilentThrow, false)
        if throwConn then throwConn:Disconnect() end
        if trainConn then trainConn:Disconnect() end
        if unitAddedConn then unitAddedConn:Disconnect() end
        pcall(function() dropGui:Destroy() end)
    end)
end

-- Initialize ReconDB bridge immediately
pcall(modules.db_bridge)

do
    -- Singleton execution guard: prevents duplicate instances on autoexec / teleport
    if getgenv and getgenv()._AGJB_Loading then
        return
    end
    if getgenv then
        getgenv()._AGJB_Loading = true
        getgenv()._AGJB_TeleportQueued = false
    end

    local cloneref = cloneref or function(inst) return inst end
    local setclipboard = setclipboard or toclipboard or function() end
    local Players = cloneref(game:GetService("Players"))
    local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
    local RunService = cloneref(game:GetService("RunService"))
    local UserInputService = cloneref(game:GetService("UserInputService"))

    local HUB_VERSION = "v2.13.0"
    local HUB_LOADER = 'loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/all_in_one.lua?v=" .. tostring(os.time())))()'
    local queueTp = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport) or queueonteleport

    local LocalPlayer = Players.LocalPlayer
    while not LocalPlayer do
        Players.PlayerAdded:Wait()
        LocalPlayer = Players.LocalPlayer
    end

    if getgenv and getgenv()._GameSuiteUnload then
        pcall(getgenv()._GameSuiteUnload)
    end

    local GAME_REGISTRY = {
        [10761799890] = { name = "[UPD] Anime Zombie Arena", key = 10761799890 },
        [10774906753] = { name = "Anime Zombie Survival", key = 10774906753 },
        [10774948213] = { name = "Zombie Defense (Blaster)", key = 10774948213 },
        [10775817418] = { name = "Fight 999999 Noobs", key = 10775817418 },
        [10774224502] = { name = "Throw Anime Dice", key = 10774224502 },
    }

    local detected = GAME_REGISTRY[game.GameId]
    if not detected then
        local rem = ReplicatedStorage:FindFirstChild("Remotes")
        if rem and rem:FindFirstChild("Combat") and workspace:FindFirstChild("Enemies") then
            detected = GAME_REGISTRY[10761799890]
        elseif rem and rem:FindFirstChild("Punch") and (workspace:FindFirstChild("Zombies") or workspace:FindFirstChild("Lobby")) then
            detected = GAME_REGISTRY[10774906753]
        elseif ReplicatedStorage:FindFirstChild("Blaster") and ReplicatedStorage:FindFirstChild("GameRemotes") then
            detected = GAME_REGISTRY[10774948213]
        elseif ReplicatedStorage:FindFirstChild("Shared") and ReplicatedStorage.Shared:FindFirstChild("Remotes") and ReplicatedStorage.Shared.Remotes:FindFirstChild("UseAbility") then
            detected = GAME_REGISTRY[10775817418]
        elseif ReplicatedStorage:FindFirstChild("ThrowEvent") and ReplicatedStorage:FindFirstChild("DiceShopEvent") then
            detected = GAME_REGISTRY[10774224502]
        end
    end

    local okRay, Rayfield = pcall(function()
        return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
    end)

    if getgenv then
        getgenv()._AGJB_Loading = false
    end

    if not okRay or not Rayfield then
        task.spawn(modules.universal_recon)
        return
    end

    local MarketplaceService = cloneref(game:GetService("MarketplaceService"))
    local liveGameName = nil
    local okInfo, info = pcall(function() return MarketplaceService:GetProductInfo(game.PlaceId) end)
    if okInfo and type(info) == "table" and type(info.Name) == "string" and #info.Name > 0 then
        liveGameName = info.Name
    end

    local unloaded = false
    local cleanups = {}
    local gameLabel = liveGameName or (detected and detected.name) or "Unsupported Game"

    local LogService = cloneref(game:GetService("LogService"))
    local runtimeLogs = {}
    local logStart = os.clock()
    local function addRuntimeLog(tag, msg)
        local line = string.format("[+%.2fs][%s] %s", os.clock() - logStart, tostring(tag), tostring(msg))
        table.insert(runtimeLogs, line)
        if #runtimeLogs > 250 then
            table.remove(runtimeLogs, 1)
        end
    end
    addRuntimeLog("INIT", string.format("Version=%s | GameId=%d | PlaceId=%d | Label=%s | Player=%s", HUB_VERSION, game.GameId, game.PlaceId, gameLabel, LocalPlayer.Name))
    local logConn = LogService.MessageOut:Connect(function(message, messageType)
        if unloaded then return end
        local tag = "OUT"
        if messageType == Enum.MessageType.MessageInfo then
            tag = "INFO"
        elseif messageType == Enum.MessageType.MessageWarning then
            tag = "WARN"
        elseif messageType == Enum.MessageType.MessageError then
            tag = "ERR"
        end
        addRuntimeLog(tag, message)
    end)
    table.insert(cleanups, function() logConn:Disconnect() end)

    local Window = Rayfield:CreateWindow({
        Name = "Tox Hub " .. HUB_VERSION .. " | " .. gameLabel,
        LoadingTitle = "Tox Hub " .. HUB_VERSION,
        LoadingSubtitle = gameLabel,
        ConfigurationSaving = {
            Enabled = true,
            FolderName = "ToxHub",
            FileName = tostring(game.GameId),
        },
        KeySystem = false,
    })

    local function unload()
        if unloaded then return end
        unloaded = true
        for _, fn in ipairs(cleanups) do pcall(fn) end
        if getgenv and getgenv()._RemoteSpyUnload then pcall(getgenv()._RemoteSpyUnload) end
        if getgenv and getgenv()._GameInspectorUnload then pcall(getgenv()._GameInspectorUnload) end
        if getgenv and getgenv()._UniversalReconUnload then pcall(getgenv()._UniversalReconUnload) end
        pcall(function() Rayfield:Destroy() end)
        if getgenv then getgenv()._GameSuiteUnload = nil end
    end
    if getgenv then getgenv()._GameSuiteUnload = unload end

    if detected and modules.games[detected.key] then
        local MainTab = Window:CreateTab("Play", 4483362458)
        local PlayerTab = Window:CreateTab("Player & Visuals", 4483362458)

        MainTab:CreateSection("Game Status")
        MainTab:CreateParagraph({
            Title = gameLabel,
            Content = string.format("Version: %s | GameId: %d | PlaceId: %d | Auto-Save: ON", HUB_VERSION, game.GameId, game.PlaceId),
        })

        modules.games[detected.key]({
            Window = Window,
            MainTab = MainTab,
            PlayerTab = PlayerTab,
            Rayfield = Rayfield,
            LocalPlayer = LocalPlayer,
            ReplicatedStorage = ReplicatedStorage,
            RunService = RunService,
            setclipboard = setclipboard,
            log = addRuntimeLog,
            isUnloaded = function() return unloaded end,
            registerCleanup = function(fn) table.insert(cleanups, fn) end,
        })

        local move = { SpeedBoost = false, WalkSpeed = 34, FreeFly = false, FlySpeed = 60, NoClip = false, InfJump = false }
        PlayerTab:CreateSection("Movement")
        PlayerTab:CreateToggle({
            Name = "Speed Boost",
            CurrentValue = false,
            Flag = "MoveSpeedBoost",
            Callback = function(v)
                move.SpeedBoost = v
                local _, hum = modules.shared.getCharacterRoot(LocalPlayer)
                if hum and not v then hum.WalkSpeed = 16 end
            end,
        })
        PlayerTab:CreateSlider({ Name = "WalkSpeed", Range = { 16, 100 }, Increment = 2, CurrentValue = move.WalkSpeed, Flag = "MoveWalkSpeed", Callback = function(v) move.WalkSpeed = v end })
        PlayerTab:CreateToggle({ Name = "Free Fly (WASD + Space/Ctrl)", CurrentValue = false, Flag = "MoveFreeFly", Callback = function(v) move.FreeFly = v end })
        PlayerTab:CreateSlider({ Name = "Fly Speed", Range = { 20, 150 }, Increment = 5, CurrentValue = move.FlySpeed, Flag = "MoveFlySpeed", Callback = function(v) move.FlySpeed = v end })
        PlayerTab:CreateToggle({ Name = "NoClip", CurrentValue = false, Flag = "MoveNoClip", Callback = function(v) move.NoClip = v end })
        PlayerTab:CreateToggle({ Name = "Infinite Jump", CurrentValue = false, Flag = "MoveInfJump", Callback = function(v) move.InfJump = v end })

        local moveConn = RunService.Heartbeat:Connect(function(dt)
            if unloaded then return end
            local root, hum = modules.shared.getCharacterRoot(LocalPlayer)
            if not root or not hum then return end
            if move.SpeedBoost and hum.WalkSpeed ~= move.WalkSpeed then hum.WalkSpeed = move.WalkSpeed end
            if move.FreeFly then
                local cam = workspace.CurrentCamera
                if cam then
                    local vec = Vector3.zero
                    if UserInputService:IsKeyDown(Enum.KeyCode.W) then vec += cam.CFrame.LookVector end
                    if UserInputService:IsKeyDown(Enum.KeyCode.S) then vec -= cam.CFrame.LookVector end
                    if UserInputService:IsKeyDown(Enum.KeyCode.D) then vec += cam.CFrame.RightVector end
                    if UserInputService:IsKeyDown(Enum.KeyCode.A) then vec -= cam.CFrame.RightVector end
                    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then vec += Vector3.yAxis end
                    if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then vec -= Vector3.yAxis end
                    root.AssemblyLinearVelocity = Vector3.zero
                    if vec.Magnitude > 0 then
                        root.CFrame = root.CFrame + vec.Unit * (move.FlySpeed * dt)
                    end
                end
            end
        end)
        local noclipConn = RunService.Stepped:Connect(function()
            if not unloaded and move.NoClip and LocalPlayer.Character then
                for _, p in ipairs(LocalPlayer.Character:GetDescendants()) do
                    if p:IsA("BasePart") then p.CanCollide = false end
                end
            end
        end)
        local jumpConn = UserInputService.InputBegan:Connect(function(inp, gp)
            if not unloaded and not gp and move.InfJump and inp.KeyCode == Enum.KeyCode.Space then
                local _, hum = modules.shared.getCharacterRoot(LocalPlayer)
                if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
            end
        end)
        table.insert(cleanups, function()
            moveConn:Disconnect()
            noclipConn:Disconnect()
            jumpConn:Disconnect()
            local _, hum = modules.shared.getCharacterRoot(LocalPlayer)
            if hum then hum.WalkSpeed = 16 end
        end)

        PlayerTab:CreateSection("Hub")
        PlayerTab:CreateButton({ Name = "Unload Hub", Callback = unload })
    else
        local HomeTab = Window:CreateTab("Home", 4483362458)
        HomeTab:CreateParagraph({
            Title = "Unsupported Game",
            Content = string.format("GameId: %d | PlaceId: %d\nUse Universal Recon Kit to map remotes, workspace folders, and modules.", game.GameId, game.PlaceId),
        })
        HomeTab:CreateButton({ Name = "Launch Universal Recon Kit", Callback = function() task.spawn(modules.universal_recon) end })
        HomeTab:CreateButton({ Name = "Unload Hub", Callback = unload })
    end

    pcall(modules.performance, Window, Rayfield, cleanups, function() return unloaded end, { gameLabel = gameLabel })

    local ToolsTab = Window:CreateTab("Tools & Recon", 4483362458)
    ToolsTab:CreateSection("Auto-Execute (No Duplicate Guard)")
    local autoReinject = false
    local tpConn = LocalPlayer.OnTeleport:Connect(function(tpState)
        if tpState == Enum.TeleportState.Started and autoReinject and type(queueTp) == "function" then
            if not (getgenv and getgenv()._AGJB_TeleportQueued) then
                if getgenv then getgenv()._AGJB_TeleportQueued = true end
                pcall(queueTp, HUB_LOADER)
            end
        end
    end)
    table.insert(cleanups, function() tpConn:Disconnect() end)

    ToolsTab:CreateToggle({
        Name = "Auto-Reinject on Teleport",
        CurrentValue = false,
        Flag = "AutoReinjectTeleport",
        Callback = function(v)
            autoReinject = v
        end,
    })
    ToolsTab:CreateButton({
        Name = "Copy Loadstring (for Executor Autoexec)",
        Callback = function()
            setclipboard(HUB_LOADER)
            Rayfield:Notify({ Title = "Copied", Content = "Paste into your executor's autoexec folder.", Duration = 3 })
        end,
    })

    ToolsTab:CreateSection("Recon & Debugging")
    ToolsTab:CreateButton({ Name = "Launch Universal Recon Kit (Any Game)", Callback = function() task.spawn(modules.universal_recon) end })
    ToolsTab:CreateButton({ Name = "Launch RemoteSpy (RightShift)", Callback = function() task.spawn(modules.remote_spy) end })
    ToolsTab:CreateButton({ Name = "Launch Game Inspector (RightShift)", Callback = function() task.spawn(modules.game_inspector) end })
    ToolsTab:CreateButton({
        Name = "Run Vuln Auditor (Copy Report)",
        Callback = function()
            task.spawn(function()
                modules.vuln_auditor()
                Rayfield:Notify({ Title = "Vuln Auditor", Content = "Audit complete. Report copied to clipboard.", Duration = 3 })
            end)
        end,
    })
    ToolsTab:CreateButton({
        Name = "Re-init ReconDB Bridge (127.0.0.1:8765)",
        Callback = function()
            modules.db_bridge()
            Rayfield:Notify({ Title = "ReconDB", Content = "getgenv().ReconDB initialized.", Duration = 3 })
        end,
    })

    ToolsTab:CreateSection("Runtime Debug Log")
    ToolsTab:CreateButton({
        Name = "Copy Runtime Log (Send to AI)",
        Callback = function()
            local text = table.concat(runtimeLogs, "\n")
            setclipboard(text)
            if getgenv and getgenv().ReconDB and type(getgenv().ReconDB.Send) == "function" then
                pcall(getgenv().ReconDB.Send, "runtime_log", "dump", text)
            end
            Rayfield:Notify({ Title = "Runtime Log Copied", Content = string.format("%d lines copied to clipboard.", #runtimeLogs), Duration = 3 })
        end,
    })
    ToolsTab:CreateButton({
        Name = "Clear Runtime Log",
        Callback = function()
            table.clear(runtimeLogs)
            addRuntimeLog("CLEAR", "Log cleared by user")
            Rayfield:Notify({ Title = "Runtime Log", Content = "Cleared.", Duration = 2 })
        end,
    })
    ToolsTab:CreateButton({
        Name = "Dump Client & Shared Scripts (to DB)",
        Callback = function()
            if type(decompile) ~= "function" then
                Rayfield:Notify({ Title = "Decompile Unavailable", Content = "Your executor does not expose decompile().", Duration = 4 })
                return
            end
            if not (getgenv and getgenv().ReconDB and type(getgenv().ReconDB.Send) == "function") then
                pcall(modules.db_bridge)
            end
            task.spawn(function()
                local targets = {}
                local ps = LocalPlayer:FindFirstChild("PlayerScripts")
                local clientDir = ps and (ps:FindFirstChild("Client") or ps)
                if clientDir then
                    for _, inst in ipairs(clientDir:GetDescendants()) do
                        if #targets >= 50 then break end
                        if (inst:IsA("LocalScript") or inst:IsA("ModuleScript")) and not string.find(inst:GetFullName(), "PlayerModule") and not string.find(inst:GetFullName(), "RbxCharacterSounds") then
                            table.insert(targets, inst)
                        end
                    end
                end
                local sharedDir = ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage
                if sharedDir then
                    local iter = (sharedDir == ReplicatedStorage) and sharedDir:GetChildren() or sharedDir:GetDescendants()
                    for _, inst in ipairs(iter) do
                        if #targets >= 50 then break end
                        if inst:IsA("ModuleScript") then
                            table.insert(targets, inst)
                        end
                    end
                end

                Rayfield:Notify({ Title = "Dumping Scripts", Content = string.format("Decompiling %d scripts to ReconDB...", #targets), Duration = 3 })
                local pushed, failed = 0, 0
                for _, inst in ipairs(targets) do
                    if unloaded then break end
                    local ok, src = pcall(decompile, inst)
                    if ok and type(src) == "string" and #src > 0 then
                        if getgenv and getgenv().ReconDB and type(getgenv().ReconDB.Send) == "function" then
                            pcall(getgenv().ReconDB.Send, "decompile", inst:GetFullName(), src)
                        end
                        pushed += 1
                    else
                        failed += 1
                    end
                    task.wait(0.05)
                end
                addRuntimeLog("DECOMPILE", string.format("Dumped %d scripts to ReconDB (%d failed)", pushed, failed))
                Rayfield:Notify({ Title = "Dump Complete", Content = string.format("Dumped %d scripts to ReconDB (%d failed).", pushed, failed), Duration = 4 })
            end)
        end,
    })

    pcall(function()
        Rayfield:LoadConfiguration()
    end)
end
