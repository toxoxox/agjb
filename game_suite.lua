-- c:\Users\Earl\OneDrive\Documents\agjb\game_suite.lua
-- Throw Anime Dice (PlaceId: 94923685934437) Automation Suite (Rayfield UI)
-- Usage:
--   1. Execute in-game. Press K (Rayfield default) to toggle UI.
--   2. Enable desired loops in Automation, Progression, and Units tabs.

local cloneref = cloneref or function(inst) return inst end

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local Workspace = cloneref(game:GetService("Workspace"))
local HttpService = cloneref(game:GetService("HttpService"))

local LocalPlayer = Players.LocalPlayer

if getgenv and getgenv()._GameSuiteUnload then
    pcall(getgenv()._GameSuiteUnload)
end

-- Load Rayfield UI Library
local okRay, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)
if not okRay or not Rayfield then
    warn("[GameSuite] Failed to load Rayfield UI:", tostring(Rayfield))
    return
end

-- Remotes & Shared Modules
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
local OfflineDoubleEvent = getRemote("OfflineDoubleEvent")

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
local UnitPlacement = safeRequire("UnitPlacement")
local Config = safeRequire("Config")

-- State & Config
local unloaded = false
local conns = {}

local state = {
    AutoThrow = false,
    AutoTrain = false,
    AutoTrainUpgrade = false,
    AutoClaimIndex = false,
    AutoBuyDice = false,
    AutoUpgradePen = false,
    AutoPlaceBest = false,
    AutoSellWeak = false,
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

-- Session ID listeners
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

if ThrowEvent and ThrowEvent:IsA("RemoteEvent") then
    table.insert(conns, ThrowEvent.OnClientEvent:Connect(function(...)
        local id = extractNumericId(...)
        if id then
            latestThrowId = id
            throwIdUpdatedAt = os.clock()
        end
    end))
end

if TrainingEvent and TrainingEvent:IsA("RemoteEvent") then
    table.insert(conns, TrainingEvent.OnClientEvent:Connect(function(...)
        local id = extractNumericId(...)
        if id then
            latestTrainId = id
            trainIdUpdatedAt = os.clock()
        end
    end))
end

-- Helpers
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
        local angle = (slotIndex * 0.8)
        local r = 4 + (slotIndex % 4) * 3
        return ground.Position + Vector3.new(math.cos(angle) * r, ground.Size.Y * 0.5 + 0.5, math.sin(angle) * r)
    end
    return Vector3.new(-66, 0.5, -26)
end

-- Rayfield Window
local Window = Rayfield:CreateWindow({
    Name = "Throw Anime Dice Suite",
    LoadingTitle = "Throw Anime Dice",
    LoadingSubtitle = "Phase 2 Automation",
    ConfigurationSaving = { Enabled = false },
})

local AutoTab = Window:CreateTab("Automation", 4483362458)
local ProgTab = Window:CreateTab("Progression", 4483362458)
local UnitsTab = Window:CreateTab("Units", 4483362458)
local SettingsTab = Window:CreateTab("Settings", 4483362458)

-- Tab 1: Automation
AutoTab:CreateToggle({
    Name = "Auto Throw (Fast Skip)",
    CurrentValue = false,
    Callback = function(v) state.AutoThrow = v end,
})

AutoTab:CreateSlider({
    Name = "Throw Step Delay (s)",
    Range = {0.03, 1.0},
    Increment = 0.01,
    CurrentValue = cfg.ThrowDelay,
    Callback = function(v) cfg.ThrowDelay = v end,
})

AutoTab:CreateToggle({
    Name = "Auto Train + Bonus",
    CurrentValue = false,
    Callback = function(v) state.AutoTrain = v end,
})

AutoTab:CreateSlider({
    Name = "Train Step Delay (s)",
    Range = {0.03, 1.0},
    Increment = 0.01,
    CurrentValue = cfg.TrainDelay,
    Callback = function(v) cfg.TrainDelay = v end,
})

AutoTab:CreateToggle({
    Name = "Auto Upgrade Training Bar",
    CurrentValue = false,
    Callback = function(v) state.AutoTrainUpgrade = v end,
})

-- Tab 2: Progression & Claims
ProgTab:CreateToggle({
    Name = "Auto Claim Index (ClaimAll)",
    CurrentValue = false,
    Callback = function(v) state.AutoClaimIndex = v end,
})

ProgTab:CreateToggle({
    Name = "Auto Buy Next Dice",
    CurrentValue = false,
    Callback = function(v) state.AutoBuyDice = v end,
})

ProgTab:CreateToggle({
    Name = "Auto Upgrade Pen",
    CurrentValue = false,
    Callback = function(v) state.AutoUpgradePen = v end,
})

ProgTab:CreateButton({
    Name = "Claim Index All",
    Callback = function()
        if IndexClaimEvent then pcall(function() IndexClaimEvent:FireServer("ClaimAll") end) end
    end,
})

ProgTab:CreateButton({
    Name = "Claim Free Reward",
    Callback = function()
        if FreeRewardEvent then pcall(function() FreeRewardEvent:FireServer("Claim") end) end
    end,
})

ProgTab:CreateButton({
    Name = "Claim Lucky Throw",
    Callback = function()
        if LuckyThrowEvent then pcall(function() LuckyThrowEvent:FireServer("Claim") end) end
    end,
})

ProgTab:CreateButton({
    Name = "Claim Beginner Quest",
    Callback = function()
        if BeginnerQuestEvent then pcall(function() BeginnerQuestEvent:FireServer("Claim") end) end
    end,
})

-- Tab 3: Units
UnitsTab:CreateToggle({
    Name = "Auto Place Best Units",
    CurrentValue = false,
    Callback = function(v) state.AutoPlaceBest = v end,
})

UnitsTab:CreateSlider({
    Name = "Min Income To Keep",
    Range = {0, 10000},
    Increment = 10,
    CurrentValue = cfg.MinIncomeToKeep,
    Callback = function(v) cfg.MinIncomeToKeep = v end,
})

UnitsTab:CreateToggle({
    Name = "Auto Sell Below Threshold",
    CurrentValue = false,
    Callback = function(v) state.AutoSellWeak = v end,
})

-- Unload logic
local function unload()
    if unloaded then return end
    unloaded = true
    for k in pairs(state) do
        state[k] = false
    end
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    table.clear(conns)
    pcall(function() Rayfield:Destroy() end)
    if getgenv then getgenv()._GameSuiteUnload = nil end
end

if getgenv then getgenv()._GameSuiteUnload = unload end

SettingsTab:CreateButton({
    Name = "Unload Suite",
    Callback = unload,
})

-- Worker Loops
-- 1. Auto Throw Loop
task.spawn(function()
    local fallbackSeq = 1300
    while not unloaded do
        if state.AutoThrow and ThrowEvent then
            local reqAt = os.clock()
            pcall(function() ThrowEvent:FireServer("RequestEntry") end)

            local waitEnd = os.clock() + 0.45
            while not unloaded and state.AutoThrow and throwIdUpdatedAt < reqAt and os.clock() < waitEnd do
                task.wait(0.03)
            end

            if unloaded or not state.AutoThrow then continue end

            local sid = latestThrowId
            if not sid then
                fallbackSeq += 1
                sid = fallbackSeq
            end

            local d = cfg.ThrowDelay
            pcall(function() ThrowEvent:FireServer("EnterCovered", sid) end)
            task.wait(d)
            if unloaded or not state.AutoThrow then continue end

            pcall(function() ThrowEvent:FireServer("Throw", sid, Workspace:GetServerTimeNow()) end)
            task.wait(d)
            if unloaded or not state.AutoThrow then continue end

            pcall(function() ThrowEvent:FireServer("Released", sid) end)
            task.wait(d)
            pcall(function() ThrowEvent:FireServer("Skip", sid) end)
            task.wait(d)
            pcall(function() ThrowEvent:FireServer("ReturnCovered", sid) end)
            task.wait(d)
            pcall(function() ThrowEvent:FireServer("ReturnArrived", sid) end)
            task.wait(d)
        else
            task.wait(0.2)
        end
    end
end)

-- 2. Auto Train Loop
task.spawn(function()
    local fallbackTrainId = 500
    while not unloaded do
        if state.AutoTrain and TrainingEvent then
            local sid = latestTrainId
            if not sid then
                fallbackTrainId += 1
                sid = fallbackTrainId
            end
            local d = cfg.TrainDelay
            pcall(function() TrainingEvent:FireServer("Covered", sid) end)
            task.wait(d)
            if unloaded or not state.AutoTrain then continue end

            pcall(function() TrainingEvent:FireServer("Bonus", sid, 1) end)
            task.wait(d)
            pcall(function() TrainingEvent:FireServer("Stop", sid) end)
            task.wait(d)
            pcall(function() TrainingEvent:FireServer("StopCovered", sid) end)
            task.wait(d)
        else
            task.wait(0.2)
        end
    end
end)

-- 3. Progression & Upgrades Loop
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

    while not unloaded do
        if state.AutoTrainUpgrade and TrainingUpgradeEvent then
            local plot = getMyPlot()
            local bar = plot and plot:FindFirstChild("PowerUpgradeBar")
            if bar then
                pcall(function() TrainingUpgradeEvent:FireServer(bar, 1) end)
            end
        end

        if state.AutoClaimIndex and IndexClaimEvent then
            pcall(function() IndexClaimEvent:FireServer("ClaimAll") end)
        end

        if state.AutoBuyDice and DiceShopEvent and sortedDice then
            for _, entry in ipairs(sortedDice) do
                if entry.id and not LocalPlayer:GetAttribute("OwnsDice_" .. tostring(entry.id)) then
                    pcall(function() DiceShopEvent:FireServer(entry.id) end)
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

-- 4. Units Manager Loop
task.spawn(function()
    while not unloaded do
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
