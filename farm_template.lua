-- c:\Users\Earl\OneDrive\Documents\agjb\farm_template.lua
-- Reusable Roblox Auto-Farm Boilerplate (Rayfield UI + Multi-Mode Movement + Anti-AFK + Clean Unload)
-- Target: Roblox Client (Luau / Medium Executor / Windows x64)
-- Usage:
--   1. Edit GAME_CONFIG below using the exported games/<PlaceId>_<GameName>.md recon file.
--   2. Execute in-game. Press K (Rayfield default) to toggle UI.

local cloneref = cloneref or function(inst) return inst end

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local RunService = cloneref(game:GetService("RunService"))
local TweenService = cloneref(game:GetService("TweenService"))
local VirtualUser = cloneref(game:GetService("VirtualUser"))

local LocalPlayer = Players.LocalPlayer

if getgenv and getgenv()._FarmTemplateUnload then
    pcall(getgenv()._FarmTemplateUnload)
end

-- ============================================================================
-- GAME-SPECIFIC CONFIG (Swap this block for each new game)
-- ============================================================================
local GAME_CONFIG = {
    Title = "Auto-Farm Suite",
    GetEnemiesFolder = function()
        return workspace:FindFirstChild("Enemies")
    end,
    IsEnemyAlive = function(enemy)
        if not enemy or not enemy.Parent then return false end
        local hum = enemy:FindFirstChildOfClass("Humanoid")
        if hum then return hum.Health > 0 end
        local hp = enemy:GetAttribute("Health") or enemy:GetAttribute("HP")
        if type(hp) == "number" then return hp > 0 end
        return true
    end,
    -- Replace with the game's captured attack remote:
    AttackTarget = function(enemy, enemyPart)
        -- Example:
        -- ReplicatedStorage.Remotes.Combat:FireServer("Attack", enemy)
    end,
    -- Optional: replace with captured collect / upgrade / round-restart remotes:
    OnAutoAction = function()
        -- Example: ReplicatedStorage.Remotes.RoundAction:FireServer("Skip")
    end,
}

-- ============================================================================
-- RUNTIME STATE
-- ============================================================================
local unloaded = false
local orbitAngle = 0
local activeTween = nil
local connections = {}

local state = {
    AutoFarm = false,
    AutoAttack = false,
    AutoAction = false,
    AntiAFK = true,
    MoveMode = "SafeHover", -- "Teleport" | "SafeHover" | "Tween" | "Orbit"
}

local tuning = {
    FarmRange = 1500,
    AttackRange = 45,
    HoverHeight = 16,
    OrbitRadius = 18,
    OrbitSpeed = 3.0,
    TweenSpeed = 120, -- studs/sec
    AttackDelay = 0.08,
    ActionDelay = 1.0,
}

-- ============================================================================
-- HELPERS
-- ============================================================================
local function getCharacterRoot()
    local char = LocalPlayer.Character
    if not char then return nil, nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not root then return nil, nil end
    return root, hum
end

local function getEnemyPart(enemy)
    if enemy:IsA("BasePart") then return enemy end
    if enemy:IsA("Model") then
        return enemy:FindFirstChild("HumanoidRootPart")
            or enemy.PrimaryPart
            or enemy:FindFirstChildWhichIsA("BasePart")
    end
    return nil
end

local function findNearestEnemy(origin)
    local folder = GAME_CONFIG.GetEnemiesFolder()
    if not folder then return nil, nil, math.huge end

    local bestEnemy, bestPart, bestDist = nil, nil, tuning.FarmRange
    for _, enemy in ipairs(folder:GetChildren()) do
        if GAME_CONFIG.IsEnemyAlive(enemy) then
            local part = getEnemyPart(enemy)
            if part then
                local dist = (part.Position - origin).Magnitude
                if dist < bestDist then
                    bestEnemy, bestPart, bestDist = enemy, part, dist
                end
            end
        end
    end
    return bestEnemy, bestPart, bestDist
end

local function moveToTarget(root, targetPart, dt)
    local targetPos = targetPart.Position
    if state.MoveMode == "Teleport" then
        root.AssemblyLinearVelocity = Vector3.zero
        root.CFrame = CFrame.new(targetPos + Vector3.new(0, 3, 4), targetPos)
    elseif state.MoveMode == "SafeHover" then
        root.AssemblyLinearVelocity = Vector3.zero
        local hoverPos = targetPos + Vector3.new(0, tuning.HoverHeight, 0)
        root.CFrame = CFrame.new(hoverPos, targetPos)
    elseif state.MoveMode == "Orbit" then
        orbitAngle += dt * tuning.OrbitSpeed
        local offset = Vector3.new(
            math.cos(orbitAngle) * tuning.OrbitRadius,
            tuning.HoverHeight * 0.5,
            math.sin(orbitAngle) * tuning.OrbitRadius
        )
        root.AssemblyLinearVelocity = Vector3.zero
        root.CFrame = CFrame.new(targetPos + offset, targetPos)
    elseif state.MoveMode == "Tween" then
        local goalPos = targetPos + Vector3.new(0, tuning.HoverHeight, 0)
        local dist = (goalPos - root.Position).Magnitude
        if dist > 4 then
            if activeTween then pcall(function() activeTween:Cancel() end) end
            local dur = math.clamp(dist / math.max(tuning.TweenSpeed, 10), 0.05, 3)
            activeTween = TweenService:Create(root, TweenInfo.new(dur, Enum.EasingStyle.Linear), {
                CFrame = CFrame.new(goalPos, targetPos)
            })
            activeTween:Play()
        end
    end
end

-- ============================================================================
-- RAYFIELD UI
-- ============================================================================
local okRay, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)
if not okRay or not Rayfield then
    warn("[FarmTemplate] Failed to load Rayfield:", tostring(Rayfield))
    return
end

local Window = Rayfield:CreateWindow({
    Name = GAME_CONFIG.Title,
    LoadingTitle = GAME_CONFIG.Title,
    LoadingSubtitle = "Reusable Auto-Farm Boilerplate",
    ConfigurationSaving = { Enabled = false },
})

local MainTab = Window:CreateTab("Farm")
MainTab:CreateToggle({
    Name = "Auto Farm (Movement)",
    CurrentValue = false,
    Callback = function(v) state.AutoFarm = v end,
})
MainTab:CreateToggle({
    Name = "Auto Attack",
    CurrentValue = false,
    Callback = function(v) state.AutoAttack = v end,
})
MainTab:CreateToggle({
    Name = "Auto Action (Skip / Upgrade)",
    CurrentValue = false,
    Callback = function(v) state.AutoAction = v end,
})
MainTab:CreateDropdown({
    Name = "Movement Mode",
    Options = { "SafeHover", "Teleport", "Orbit", "Tween" },
    CurrentOption = { "SafeHover" },
    Callback = function(opt)
        state.MoveMode = type(opt) == "table" and opt[1] or opt
    end,
})

local TuneTab = Window:CreateTab("Tuning")
TuneTab:CreateSlider({
    Name = "Hover Height",
    Range = { 4, 40 },
    Increment = 1,
    CurrentValue = tuning.HoverHeight,
    Callback = function(v) tuning.HoverHeight = v end,
})
TuneTab:CreateSlider({
    Name = "Attack Range",
    Range = { 10, 150 },
    Increment = 5,
    CurrentValue = tuning.AttackRange,
    Callback = function(v) tuning.AttackRange = v end,
})
TuneTab:CreateSlider({
    Name = "Tween Speed",
    Range = { 30, 300 },
    Increment = 10,
    CurrentValue = tuning.TweenSpeed,
    Callback = function(v) tuning.TweenSpeed = v end,
})

local function unload()
    if unloaded then return end
    unloaded = true
    if activeTween then pcall(function() activeTween:Cancel() end) end
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    pcall(function() Rayfield:Destroy() end)
    if getgenv then getgenv()._FarmTemplateUnload = nil end
end

TuneTab:CreateButton({ Name = "Unload Script", Callback = unload })
if getgenv then getgenv()._FarmTemplateUnload = unload end

-- ============================================================================
-- LOOPS
-- ============================================================================
table.insert(connections, LocalPlayer.Idled:Connect(function()
    if not state.AntiAFK or unloaded then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

table.insert(connections, RunService.Heartbeat:Connect(function(dt)
    if unloaded or not state.AutoFarm then return end
    local root = getCharacterRoot()
    if not root then return end
    local _, part = findNearestEnemy(root.Position)
    if part then
        moveToTarget(root, part, dt)
    end
end))

task.spawn(function()
    while not unloaded do
        if state.AutoAttack then
            local root = getCharacterRoot()
            if root then
                local enemy, part, dist = findNearestEnemy(root.Position)
                if enemy and part and dist <= tuning.AttackRange then
                    pcall(GAME_CONFIG.AttackTarget, enemy, part)
                end
            end
        end
        task.wait(tuning.AttackDelay)
    end
end)

task.spawn(function()
    while not unloaded do
        if state.AutoAction then
            pcall(GAME_CONFIG.OnAutoAction)
        end
        task.wait(tuning.ActionDelay)
    end
end)
