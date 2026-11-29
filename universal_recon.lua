-- c:\Users\Earl\OneDrive\Documents\agjb\universal_recon.lua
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
