-- c:\Users\Earl\OneDrive\Documents\agjb\game_inspector.lua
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
local probeConns = {}
local reportSections = {
    Remotes = {},
    Entities = {},
    Configs = {},
    Prober = {},
    DeepProbe = {},
}

local function disconnectProbeConns()
    for _, conn in ipairs(probeConns) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(probeConns)
end

local function ser(v, depth, maxKeys)
    depth = depth or 0
    maxKeys = maxKeys or 25
    local t = typeof(v)
    if t == "nil" then
        return "nil"
    elseif t == "boolean" or t == "number" then
        return tostring(v)
    elseif t == "string" then
        return string.format("%q", v)
    elseif t == "Vector3" then
        return string.format("Vector3(%.2f, %.2f, %.2f)", v.X, v.Y, v.Z)
    elseif t == "CFrame" then
        local p = v.Position
        return string.format("CFrame(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
    elseif t == "Instance" then
        return "<Instance:" .. v:GetFullName() .. ">"
    elseif t == "function" then
        return "<fn>"
    elseif t == "table" then
        if depth >= 3 then
            return "{...}"
        end
        local parts = {}
        local count = 0
        for k, val in pairs(v) do
            count += 1
            if count > maxKeys then
                table.insert(parts, "...")
                break
            end
            local ks = type(k) == "string" and k or ("[" .. ser(k, depth + 1, maxKeys) .. "]")
            table.insert(parts, ks .. " = " .. ser(val, depth + 1, maxKeys))
        end
        return "{ " .. table.concat(parts, ", ") .. " }"
    else
        return "<" .. t .. ":" .. tostring(v) .. ">"
    end
end

local function serList(...)
    local n = select("#", ...)
    if n == 0 then
        return "(no args)"
    end
    local parts = {}
    for i = 1, n do
        table.insert(parts, ser(select(i, ...), 0))
    end
    return table.concat(parts, ", ")
end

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

local function runDeepProbe(remoteList)
    disconnectProbeConns()
    local lines = {}
    local startTime = os.clock()
    local lp = Players.LocalPlayer

    table.insert(lines, "-- LocalPlayer --")
    table.insert(lines, string.format("Name: %s | UserId: %s", lp.Name, tostring(lp.UserId)))
    table.insert(lines, "Attributes: " .. ser(lp:GetAttributes(), 0, 35))

    table.insert(lines, "\n-- LocalPlayer Children --")
    for _, child in ipairs(lp:GetChildren()) do
        table.insert(lines, string.format("  %s [%s]", child.Name, child.ClassName))
        if child:IsA("Folder") or child:IsA("Configuration") then
            local subs = child:GetChildren()
            local limit = math.min(#subs, 10)
            for i = 1, limit do
                local sub = subs[i]
                local extra = sub:IsA("ValueBase") and (" = " .. ser(sub.Value, 0)) or (" Attrs=" .. ser(sub:GetAttributes(), 0))
                table.insert(lines, string.format("    %s [%s]%s", sub.Name, sub.ClassName, extra))
            end
            if #subs > 10 then
                table.insert(lines, string.format("    ... (%d total)", #subs))
            end
        end
    end

    table.insert(lines, "\n-- Owned Plot/Base Auto-Detection --")
    local matchedPlots = 0
    for _, inst in ipairs(workspace:GetChildren()) do
        local attrs = inst:GetAttributes()
        local isOwned = false
        for _, val in pairs(attrs) do
            if val == lp.UserId or val == lp.Name then
                isOwned = true
                break
            end
        end
        if isOwned then
            matchedPlots += 1
            table.insert(lines, string.format("  Matched: %s [%s] Attrs=%s", inst.Name, inst.ClassName, ser(attrs, 0)))
            for _, sub in ipairs(inst:GetChildren()) do
                table.insert(lines, string.format("    %s [%s] Attrs=%s", sub.Name, sub.ClassName, ser(sub:GetAttributes(), 0)))
            end
        end
    end
    if matchedPlots == 0 then
        table.insert(lines, "  (No Workspace child matched LocalPlayer.UserId or LocalPlayer.Name)")
    end

    table.insert(lines, "\n-- PlayerGui ScreenGuis --")
    local pgui = lp:FindFirstChild("PlayerGui")
    if pgui then
        local guiNames = {}
        for _, g in ipairs(pgui:GetChildren()) do
            if g:IsA("ScreenGui") then
                table.insert(guiNames, g.Name .. "(Enabled=" .. tostring(g.Enabled) .. ")")
            end
        end
        table.insert(lines, "  " .. (#guiNames > 0 and table.concat(guiNames, ", ") or "(none)"))
    else
        table.insert(lines, "  (PlayerGui missing)")
    end

    table.insert(lines, "\n-- Live OnClientEvent Capture (cap: 10/remote, 60 total) --")
    local totalEvents = 0
    local perRemoteCount = {}
    local hookedCount = 0
    for _, rEntry in ipairs(remoteList) do
        local inst = rEntry.Instance
        if inst and inst:IsA("RemoteEvent") then
            hookedCount += 1
            local rName = inst.Name
            local conn = inst.OnClientEvent:Connect(function(...)
                if unloaded or totalEvents >= 60 then return end
                local c = (perRemoteCount[rName] or 0) + 1
                if c > 10 then return end
                perRemoteCount[rName] = c
                totalEvents += 1
                local dt = os.clock() - startTime
                table.insert(lines, string.format("[EVENT +%.2fs] %s: %s", dt, rName, serList(...)))
                if c == 10 then
                    table.insert(lines, string.format("[CAP] %s reached 10-event cap", rName))
                elseif totalEvents == 60 then
                    table.insert(lines, "[CAP] Total 60-event cap reached")
                end
                local text = table.concat(lines, "\n")
                tabTexts.DeepProbe = text
                if activeTab == "DeepProbe" then
                    OutBox.Text = text
                end
            end)
            table.insert(probeConns, conn)
        end
    end
    table.insert(lines, string.format("Hooked %d RemoteEvent(s). Perform actions in-game to capture events.", hookedCount))

    reportSections.DeepProbe = lines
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

local tabNames = { "Remotes", "Entities", "Configs", "Prober", "DeepProbe" }
local tabTexts = {
    Remotes = "-- Click 'Run Full Scan' to start",
    Entities = "-- Click 'Run Full Scan' to start",
    Configs = "-- Click 'Run Full Scan' to start",
    Prober = "-- Click 'Run Full Scan' to probe",
    DeepProbe = "-- Click 'Run Full Scan' to run Deep Probe & hook OnClientEvent",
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

        ScanBtn.Text = "Deep Probe..."
        tabTexts.DeepProbe = runDeepProbe(remoteList)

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
        "=== DEEP PROBE & LIVE EVENTS ===\n" .. tabTexts.DeepProbe,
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
    disconnectProbeConns()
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
