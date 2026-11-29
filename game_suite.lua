-- c:\Users\Earl\OneDrive\Documents\agjb\game_suite.lua
-- All-in-One Suite (Rayfield UI + Kill Aura + Safe Hover / Orbit Avoidance + Auto-Upgrade + Auto-Skip)
-- Usage:
--   1. Execute in-game. Press K (Rayfield default) to toggle UI.
--   2. Enable "Safe Hover Farm (No Hit)" + "Kill Aura" + "Auto Skip" + "Auto Upgrade" for AFK farming without taking ground hits.

local cloneref = cloneref or function(inst) return inst end
local setclipboard = setclipboard or toclipboard or function() end

local Players = cloneref(game:GetService("Players"))
local ReplicatedStorage = cloneref(game:GetService("ReplicatedStorage"))
local RunService = cloneref(game:GetService("RunService"))

local LocalPlayer = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local CombatRemote = Remotes:WaitForChild("Combat")
local UpgradeRemote = Remotes:WaitForChild("UpgradeAction")
local RoundRemote = Remotes:WaitForChild("RoundAction")
local EnemiesFolder = workspace:WaitForChild("Enemies")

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

-- State & Config
local unloaded = false
local orbitAngle = 0
local lastDodge = 0

local state = {
    KillAura = false,
    AutoM1 = false,
    AutoAbility1 = false,
    AutoAbility2 = false,
    AutoAbility3 = false,
    RemoteSnipe = false,
    NoClientLock = false,
    SafeHover = false,
    KiteOrbit = false,
    AutoDodge = false,
    AutoSkip = false,
    AutoUpgrade = false,
    SpeedBoost = false,
    EnemyOverlay = false,
}

local config = {
    AttackRange = 60,
    FarmRange = 2000,
    HoverHeight = 18,
    HoverStandoff = 26,
    OrbitRadius = 22,
    OrbitSpeed = 3.5,
    DodgeRadius = 10,
    M1Delay = 0.08,
    KillAuraDelay = 0.06,
    AbilityDelay = 0.45,
    UpgradeDelay = 1.2,
    WalkSpeed = 36,
    UpgradePriority = {
        "Executioner", "Limitless", "Vampiric", "SpiritOrbs", "Frostbite",
        "Sharpness", "Potency", "QuickHands", "Focus", "PerfectFlash",
        "IronSkin", "BattleScars", "Overdrive", "Adrenaline", "Ignite",
        "Vitality", "Recovery", "Bounty", "Swiftness", "LightStep",
        "DashStrike", "Infliction", "Drifter", "UnitPower", "UnitToughness", "Healer",
    },
}

-- Helpers
local function getCharacterRoot()
    local char = LocalPlayer.Character
    if not char then return nil, nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not root then
        return nil, nil
    end
    return root, hum
end

local function getEnemyPart(enemy)
    if enemy:IsA("BasePart") then
        return enemy
    elseif enemy:IsA("Model") then
        return enemy:FindFirstChild("HumanoidRootPart")
            or enemy.PrimaryPart
            or enemy:FindFirstChildWhichIsA("BasePart")
    end
    return nil
end

local function isEnemyAlive(enemy)
    local hpAttr = enemy:GetAttribute("Health") or enemy:GetAttribute("HP")
    if type(hpAttr) == "number" and hpAttr <= 0 then
        return false
    end
    local hum = enemy:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health <= 0 then
        return false
    end
    return true
end

local function getNearestEnemy(maxRange)
    local root = getCharacterRoot()
    if not root then return nil end

    local bestDist = maxRange or math.huge
    local bestEnemy, bestPart = nil, nil

    for _, enemy in ipairs(EnemiesFolder:GetChildren()) do
        if isEnemyAlive(enemy) then
            local part = getEnemyPart(enemy)
            if part then
                local dist = (part.Position - root.Position).Magnitude
                if dist < bestDist then
                    bestDist = dist
                    bestEnemy = enemy
                    bestPart = part
                end
            end
        end
    end

    if bestPart then
        local delta = bestPart.Position - root.Position
        local flat = Vector3.new(delta.X, 0, delta.Z)
        local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
        return bestEnemy, bestPart, dir, bestPart.Position, bestDist
    end
    return nil
end

-- Smart Cluster Targeter: prefers enemies grouped together (for AoE abilities) & low-HP finishers
local function getBestClusterTarget(maxRange)
    local root = getCharacterRoot()
    if not root then return nil end

    local candidates = {}
    for _, enemy in ipairs(EnemiesFolder:GetChildren()) do
        if isEnemyAlive(enemy) then
            local part = getEnemyPart(enemy)
            if part then
                local dist = (part.Position - root.Position).Magnitude
                if dist <= (maxRange or math.huge) then
                    table.insert(candidates, { enemy = enemy, part = part, pos = part.Position, dist = dist })
                end
            end
        end
    end
    if #candidates == 0 then return nil end

    local best, bestScore = candidates[1], -math.huge
    for _, c in ipairs(candidates) do
        local neighbors = 0
        for _, other in ipairs(candidates) do
            if other ~= c and (other.pos - c.pos).Magnitude <= 16 then
                neighbors += 1
            end
        end
        local score = (neighbors * 25) - (c.dist * 0.4)
        local hum = c.enemy:FindFirstChildOfClass("Humanoid")
        if hum and hum.MaxHealth > 0 and (hum.Health / hum.MaxHealth) < 0.25 then
            score += 35
        end
        if score > bestScore then
            bestScore = score
            best = c
        end
    end

    local delta = best.pos - root.Position
    local flat = Vector3.new(delta.X, 0, delta.Z)
    local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
    return best.enemy, best.part, dir, best.pos, best.dist
end

-- Danger-Aware Standoff: picks the angle around target with fewest nearby enemies and no wall
local function getSafestStandoffPos(rootPos, enemyPos, standoff)
    local bestPos = enemyPos + Vector3.new(0, 0, standoff)
    local bestScore = math.huge

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { LocalPlayer.Character, EnemiesFolder }

    local enemyPositions = {}
    for _, e in ipairs(EnemiesFolder:GetChildren()) do
        if isEnemyAlive(e) then
            local p = getEnemyPart(e)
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
        -- Penalize if blocked by wall from enemy or far from current position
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

local function dumpValue(val, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if type(val) ~= "table" then
        return tostring(val)
    end
    if seen[val] or depth > 5 then
        return "{...}"
    end
    seen[val] = true
    local indent = string.rep("  ", depth + 1)
    local closeIndent = string.rep("  ", depth)
    local lines = {}
    for k, v in pairs(val) do
        table.insert(lines, string.format("%s%s = %s", indent, tostring(k), dumpValue(v, depth + 1, seen)))
    end
    seen[val] = nil
    if #lines == 0 then return "{}" end
    return "{\n" .. table.concat(lines, "\n") .. "\n" .. closeIndent .. "}"
end

-- Rayfield Window & Tabs
local Window = Rayfield:CreateWindow({
    Name = "Game Suite",
    LoadingTitle = "Game Suite",
    LoadingSubtitle = "Combat & Avoidance",
    ConfigurationSaving = { Enabled = false },
    KeySystem = false,
})

local CombatTab = Window:CreateTab("Combat", 4483362458)
local AvoidTab = Window:CreateTab("Avoidance & Farm", 4483362458)
local UpgradeTab = Window:CreateTab("Upgrades & Round", 4483362458)
local MiscTab = Window:CreateTab("Misc", 4483362458)

-- Combat Tab
CombatTab:CreateToggle({
    Name = "Kill Aura (Multi-Target M1)",
    CurrentValue = false,
    Callback = function(v) state.KillAura = v end,
})
CombatTab:CreateToggle({
    Name = "Auto M1 (Single Nearest)",
    CurrentValue = false,
    Callback = function(v) state.AutoM1 = v end,
})
CombatTab:CreateToggle({
    Name = "Auto Ability 1",
    CurrentValue = false,
    Callback = function(v) state.AutoAbility1 = v end,
})
CombatTab:CreateToggle({
    Name = "Auto Ability 2 (+Release)",
    CurrentValue = false,
    Callback = function(v) state.AutoAbility2 = v end,
})
CombatTab:CreateToggle({
    Name = "Auto Ability 3",
    CurrentValue = false,
    Callback = function(v) state.AutoAbility3 = v end,
})
CombatTab:CreateToggle({
    Name = "Remote Snipe (Any Range Abilities)",
    CurrentValue = false,
    Callback = function(v) state.RemoteSnipe = v end,
})
CombatTab:CreateToggle({
    Name = "No Busy / CastSlow Patch",
    CurrentValue = false,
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
CombatTab:CreateSlider({
    Name = "Attack Range",
    Range = { 20, 120 },
    Increment = 5,
    CurrentValue = config.AttackRange,
    Callback = function(v) config.AttackRange = v end,
})

-- Avoidance & Farm Tab
AvoidTab:CreateToggle({
    Name = "Safe Kite Farm (Server-Safe MoveTo)",
    CurrentValue = false,
    Callback = function(v)
        state.SafeHover = v
        local _, hum = getCharacterRoot()
        if hum and not v and not state.KiteOrbit then
            hum.AutoRotate = true
        end
    end,
})
AvoidTab:CreateSlider({
    Name = "Safe Standoff Distance (Studs)",
    Range = { 10, 55 },
    Increment = 1,
    CurrentValue = config.HoverStandoff,
    Callback = function(v) config.HoverStandoff = v end,
})
AvoidTab:CreateToggle({
    Name = "Kite Orbit (Circle Target via MoveTo)",
    CurrentValue = false,
    Callback = function(v) state.KiteOrbit = v end,
})
AvoidTab:CreateSlider({
    Name = "Orbit Radius",
    Range = { 10, 35 },
    Increment = 1,
    CurrentValue = config.OrbitRadius,
    Callback = function(v) config.OrbitRadius = v end,
})
AvoidTab:CreateToggle({
    Name = "Auto Dodge (Dash Away < 12 Studs)",
    CurrentValue = false,
    Callback = function(v) state.AutoDodge = v end,
})

-- Upgrades & Round Tab
UpgradeTab:CreateToggle({
    Name = "Auto Skip Rounds",
    CurrentValue = false,
    Callback = function(v)
        state.AutoSkip = v
        if v then
            RoundRemote:FireServer("AutoSkip", true)
        end
    end,
})
UpgradeTab:CreateToggle({
    Name = "Auto Buy & Pick Upgrade",
    CurrentValue = false,
    Callback = function(v) state.AutoUpgrade = v end,
})
UpgradeTab:CreateButton({
    Name = "Copy All Upgrades Info (Clipboard)",
    Callback = function()
        local mod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UpgradeConfig")
        if mod then
            local ok, data = pcall(require, mod)
            if ok and type(data) == "table" then
                setclipboard("=== UpgradeConfig ===\n" .. dumpValue(data, 0, {}))
                Rayfield:Notify({
                    Title = "Upgrades Copied",
                    Content = "Full UpgradeConfig dumped to clipboard.",
                    Duration = 3,
                })
            end
        end
    end,
})

-- Misc Tab
MiscTab:CreateToggle({
    Name = "Speed Boost",
    CurrentValue = false,
    Callback = function(v)
        state.SpeedBoost = v
        local _, hum = getCharacterRoot()
        if hum and not v then
            hum.WalkSpeed = 16
        end
    end,
})
MiscTab:CreateSlider({
    Name = "WalkSpeed",
    Range = { 16, 80 },
    Increment = 2,
    CurrentValue = config.WalkSpeed,
    Callback = function(v) config.WalkSpeed = v end,
})
MiscTab:CreateToggle({
    Name = "2D Enemy Overlay",
    CurrentValue = false,
    Callback = function(v) state.EnemyOverlay = v end,
})

-- Combat & Ability Loops
task.spawn(function()
    while not unloaded do
        if state.KillAura then
            pcall(function()
                local root = getCharacterRoot()
                if not root then return end
                for _, enemy in ipairs(EnemiesFolder:GetChildren()) do
                    if isEnemyAlive(enemy) then
                        local part = getEnemyPart(enemy)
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
        elseif state.AutoM1 then
            pcall(function()
                local _, _, dir = getNearestEnemy(config.AttackRange)
                if dir then
                    CombatRemote:FireServer("M1", dir)
                end
            end)
            task.wait(config.M1Delay)
        else
            task.wait(0.1)
        end
    end
end)

task.spawn(function()
    while not unloaded do
        if state.AutoAbility1 or state.AutoAbility2 or state.AutoAbility3 then
            pcall(function()
                local range = state.RemoteSnipe and config.FarmRange or config.AttackRange
                local _, _, dir, pos = getBestClusterTarget(range)
                if dir and pos then
                    if state.AutoAbility1 then
                        CombatRemote:FireServer("Ability", 1, dir, pos)
                    end
                    if state.AutoAbility2 then
                        CombatRemote:FireServer("Ability", 2, dir, pos)
                        task.delay(0.15, function()
                            if not unloaded then
                                CombatRemote:FireServer("Release", 2)
                            end
                        end)
                    end
                    if state.AutoAbility3 then
                        CombatRemote:FireServer("Ability", 3, dir, pos)
                    end
                end
            end)
        end
        task.wait(config.AbilityDelay)
    end
end)

-- Round & Cap-Aware Upgrade Loop
local pickedUpgradeCounts = {}
local upgradeCaps = {}
task.spawn(function()
    local mod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UpgradeConfig")
    if mod then
        local ok, data = pcall(require, mod)
        if ok and type(data) == "table" and type(data.Upgrades) == "table" then
            for id, info in pairs(data.Upgrades) do
                if type(info) == "table" and type(info.Cap) == "number" then
                    upgradeCaps[id] = info.Cap
                end
            end
        end
    end
end)

task.spawn(function()
    while not unloaded do
        if state.AutoSkip then
            pcall(function()
                RoundRemote:FireServer("Skip")
            end)
        end
        if state.AutoUpgrade then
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
                        if available[pref] and (pickedUpgradeCounts[pref] or 0) < cap then
                            chosen = pref
                            break
                        end
                    end
                end
                if not chosen then
                    for _, pref in ipairs(config.UpgradePriority) do
                        local cap = upgradeCaps[pref] or math.huge
                        if (pickedUpgradeCounts[pref] or 0) < cap then
                            chosen = pref
                            break
                        end
                    end
                end
                if chosen then
                    local okPick = UpgradeRemote:InvokeServer("Pick", chosen)
                    if okPick ~= false then
                        pickedUpgradeCounts[chosen] = (pickedUpgradeCounts[chosen] or 0) + 1
                    end
                end
            end)
        end
        task.wait(config.UpgradeDelay)
    end
end)

-- Obstacle-aware steering helper
local steerAngles = { 0, 35, -35, 70, -70, 110, -110, 145, -145 }
local function moveWithAvoidance(root, hum, desiredPos)
    local delta = desiredPos - root.Position
    local flat = Vector3.new(delta.X, 0, delta.Z)
    if flat.Magnitude < 1.5 then return end

    local baseDir = flat.Unit
    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { LocalPlayer.Character, EnemiesFolder }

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

-- Heartbeat: Avoidance (Safe Kite / Orbit / Auto Dodge) & Speed Lock
local hbConn = RunService.Heartbeat:Connect(function(dt)
    if unloaded then return end
    local root, hum = getCharacterRoot()
    if not root or not hum then return end

    if state.SpeedBoost and hum.WalkSpeed ~= config.WalkSpeed then
        hum.WalkSpeed = config.WalkSpeed
    end

    local hpRatio = (hum.MaxHealth > 0) and (hum.Health / hum.MaxHealth) or 1
    local effectiveStandoff = config.HoverStandoff + (hpRatio < 0.5 and 8 or 0)
    local effectiveDodgeRadius = (hpRatio < 0.5) and 16 or 12

    if state.SafeHover then
        local _, _, dir, pos, dist = getNearestEnemy(config.FarmRange)
        if dir and pos and dist then
            hum.AutoRotate = false
            local lookAt = Vector3.new(pos.X, root.Position.Y, pos.Z)
            if (lookAt - root.Position).Magnitude > 0.1 then
                root.CFrame = CFrame.lookAt(root.Position, lookAt)
            end

            if state.KiteOrbit then
                orbitAngle = (orbitAngle + dt * config.OrbitSpeed) % (math.pi * 2)
                local targetPos = pos + Vector3.new(math.cos(orbitAngle) * effectiveStandoff, 0, math.sin(orbitAngle) * effectiveStandoff)
                moveWithAvoidance(root, hum, targetPos)
            elseif math.abs(dist - effectiveStandoff) > 3 then
                local safePos = getSafestStandoffPos(root.Position, pos, effectiveStandoff)
                moveWithAvoidance(root, hum, safePos)
            end
        end
    elseif state.KiteOrbit then
        local _, _, _, pos = getNearestEnemy(config.FarmRange)
        if pos then
            hum.AutoRotate = false
            local lookAt = Vector3.new(pos.X, root.Position.Y, pos.Z)
            if (lookAt - root.Position).Magnitude > 0.1 then
                root.CFrame = CFrame.lookAt(root.Position, lookAt)
            end

            orbitAngle = (orbitAngle + dt * config.OrbitSpeed) % (math.pi * 2)
            local targetPos = pos + Vector3.new(math.cos(orbitAngle) * config.OrbitRadius, 0, math.sin(orbitAngle) * config.OrbitRadius)
            moveWithAvoidance(root, hum, targetPos)
        end
    else
        hum.AutoRotate = true
    end

    if state.AutoDodge then
        local _, _, dir, _, dist = getNearestEnemy(effectiveDodgeRadius)
        if dir and dist and (os.clock() - lastDodge) > 0.65 then
            lastDodge = os.clock()
            CombatRemote:FireServer("Dash", -dir)
        end
    end
end)

-- 2D Enemy Overlay (Drawing API)
local hasDrawing = pcall(function()
    local t = Drawing.new("Text")
    t:Remove()
end)

local drawings = {}
local function clearDrawings()
    for _, d in pairs(drawings) do
        pcall(function() d:Remove() end)
    end
    drawings = {}
end

local renderConn
if hasDrawing then
    renderConn = RunService.RenderStepped:Connect(function()
        if unloaded or not state.EnemyOverlay then
            if next(drawings) ~= nil then
                clearDrawings()
            end
            return
        end

        local cam = workspace.CurrentCamera
        local root = getCharacterRoot()
        if not cam then return end

        local seen = {}
        for _, enemy in ipairs(EnemiesFolder:GetChildren()) do
            if isEnemyAlive(enemy) then
                local part = getEnemyPart(enemy)
                if part then
                    seen[enemy] = true
                    local label = drawings[enemy]
                    if not label then
                        label = Drawing.new("Text")
                        label.Size = 14
                        label.Center = true
                        label.Outline = true
                        label.Color = Color3.fromRGB(255, 195, 80)
                        drawings[enemy] = label
                    end
                    local screenPos, onScreen = cam:WorldToViewportPoint(part.Position + Vector3.new(0, 3, 0))
                    if onScreen and screenPos.Z > 0 then
                        local dist = root and math.floor((part.Position - root.Position).Magnitude) or 0
                        label.Position = Vector2.new(screenPos.X, screenPos.Y)
                        label.Text = string.format("%s [%dm]", enemy.Name, dist)
                        label.Visible = true
                    else
                        label.Visible = false
                    end
                end
            end
        end

        for enemy, label in pairs(drawings) do
            if not seen[enemy] then
                pcall(function() label:Remove() end)
                drawings[enemy] = nil
            end
        end
    end)
end

-- Unload
local function unload()
    if unloaded then return end
    unloaded = true
    if hbConn then hbConn:Disconnect() end
    if renderConn then renderConn:Disconnect() end
    clearDrawings()
    local _, hum = getCharacterRoot()
    if hum then
        hum.WalkSpeed = 16
        hum.PlatformStand = false
    end
    pcall(function() Rayfield:Destroy() end)
    if getgenv then getgenv()._GameSuiteUnload = nil end
end

if getgenv then getgenv()._GameSuiteUnload = unload end

MiscTab:CreateButton({
    Name = "Unload Script",
    Callback = unload,
})
