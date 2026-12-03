return function(ctx)
    local MainTab = ctx.MainTab
    local PlayerTab = ctx.PlayerTab
    local Rayfield = ctx.Rayfield
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local setclipboard = ctx.setclipboard
    local S = ctx.shared

    local Remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local CombatRemote = Remotes and Remotes:FindFirstChild("Combat")
    local UpgradeRemote = Remotes and Remotes:FindFirstChild("UpgradeAction")
    local RoundRemote = Remotes and Remotes:FindFirstChild("RoundAction")
    local LobbyRemote = Remotes and Remotes:FindFirstChild("LobbyAction")
    local UnitRemote = Remotes and Remotes:FindFirstChild("UnitAction")
    local SummonRemote = Remotes and Remotes:FindFirstChild("Summon")
    local ClaimQuestRemote = Remotes and Remotes:FindFirstChild("ClaimQuest")
    local RedeemCodeRemote = Remotes and Remotes:FindFirstChild("RedeemCode")
    local EnemiesFolder = workspace:FindFirstChild("Enemies")

    local isLobby = LobbyRemote ~= nil
    local isMatch = CombatRemote ~= nil or not isLobby

    local state = {
        KillAura = false, AutoM1 = false,
        AutoSkills = false,
        RemoteSnipe = false, NoClientLock = false,
        BossPriority = true,
        AutoPlaceUnits = false, UnitStrategy = false,
        AutoSkip = false, AutoUpgrade = false, AutoReplay = false, AutoRevive = false,
        AutoPlay = false, AutoClaimQuests = false,
    }
    local lobbyCfg = {
        MapName = "Sakura Village",
        Difficulty = "Normal",
        PartySize = 1,
        UnitId = "u10",
        Code = "",
    }
    local UPGRADE_PRESETS = {
        ["DPS / Farm"] = {
            "Executioner", "Limitless", "Vampiric", "SpiritOrbs", "Frostbite",
            "Sharpness", "Potency", "QuickHands", "Focus", "PerfectFlash",
            "Overdrive", "Adrenaline", "Ignite", "Bounty", "Swiftness",
            "LightStep", "DashStrike", "Infliction", "Drifter",
            "IronSkin", "BattleScars", "Vitality", "Recovery", "UnitPower", "UnitToughness", "Healer",
        },
        ["Survivability"] = {
            "Vampiric", "IronSkin", "BattleScars", "Vitality", "Recovery", "Healer",
            "PerfectFlash", "LightStep", "Swiftness", "Drifter",
            "Executioner", "Limitless", "SpiritOrbs", "Frostbite",
            "Sharpness", "Potency", "QuickHands", "Focus", "Overdrive", "Adrenaline",
            "Ignite", "Bounty", "DashStrike", "Infliction", "UnitPower", "UnitToughness",
        },
        ["Unit Buffs"] = {
            "UnitPower", "UnitToughness", "Healer", "Bounty",
            "Vampiric", "Executioner", "Limitless", "SpiritOrbs", "Frostbite",
            "IronSkin", "BattleScars", "Vitality", "Recovery",
            "Sharpness", "Potency", "QuickHands", "Focus", "Overdrive", "Adrenaline",
            "Ignite", "Swiftness", "LightStep", "DashStrike", "Infliction", "PerfectFlash", "Drifter",
        },
    }
    local config = {
        AttackRange = 60, FarmRange = 2000, M1Delay = 0.025,
        KillAuraDelay = 0.025, AbilityDelay = 0.45, UpgradeDelay = 1.2,
        ArenaFarmMode = "Off", SkyHeight = 26, SkyOrbitRadius = 22,
        UnitRetreatHp = 40, UnitReturnHp = 85,
        UpgradePreset = "DPS / Farm",
        UpgradePriority = UPGRADE_PRESETS["DPS / Farm"],
    }
    local avoidOpts = {
        TargetPriority = "Nearest", TargetFilter = "",
        FarmMode = "Off", FarmRange = 2000, Standoff = 24, HoverHeight = 16, OrbitSpeed = 3.2,
        AutoDodge = false, SafeMode = false, SafeHpThreshold = 35, SafeRecoverHp = 75,
        onDash = function(dir)
            if CombatRemote then
                CombatRemote:FireServer("Dash", dir)
            end
        end,
    }
    local runtime = { orbitAngle = 0, lastDodge = 0, lastJump = 0, lastTp = 0, inSafeMode = false }

    if isLobby then
        MainTab:CreateSection("Lobby — Party & Queue")
        MainTab:CreateInput({
            Name = "Map Name",
            PlaceholderText = "Sakura Village",
            RemoveTextAfterFocusLost = false,
            Flag = "ArenaLobbyMap",
            Callback = function(v)
                if type(v) == "string" and #v > 0 then lobbyCfg.MapName = v end
            end,
        })
        MainTab:CreateDropdown({
            Name = "Difficulty",
            Options = { "Normal", "Hard", "Nightmare" },
            CurrentOption = { "Normal" },
            MultipleOptions = false,
            Flag = "ArenaLobbyDiff",
            Callback = function(opt)
                local val = type(opt) == "table" and opt[1] or opt
                if type(val) == "string" and #val > 0 then lobbyCfg.Difficulty = val end
            end,
        })
        MainTab:CreateSlider({
            Name = "Party Size",
            Range = { 1, 4 },
            Increment = 1,
            CurrentValue = lobbyCfg.PartySize,
            Flag = "ArenaLobbySize",
            Callback = function(v) lobbyCfg.PartySize = v end,
        })
        MainTab:CreateButton({
            Name = "Create & Start Party",
            Callback = function()
                if not LobbyRemote then return end
                pcall(function()
                    LobbyRemote:FireServer("Create", lobbyCfg.PartySize, lobbyCfg.Difficulty, lobbyCfg.MapName)
                end)
                task.wait(0.5)
                pcall(function()
                    LobbyRemote:FireServer("Play")
                end)
            end,
        })
        MainTab:CreateToggle({
            Name = "Auto Create & Play",
            CurrentValue = false,
            Flag = "ArenaLobbyAutoPlay",
            Callback = function(v) state.AutoPlay = v end,
        })
        MainTab:CreateButton({
            Name = "Leave Party",
            Callback = function()
                if LobbyRemote then
                    pcall(function() LobbyRemote:FireServer("Leave") end)
                end
            end,
        })

        MainTab:CreateSection("Lobby — Quests & Summons")
        MainTab:CreateToggle({
            Name = "Auto Claim Quests",
            CurrentValue = false,
            Flag = "ArenaAutoQuests",
            Callback = function(v) state.AutoClaimQuests = v end,
        })
        MainTab:CreateButton({
            Name = "Summon x1",
            Callback = function()
                if SummonRemote then
                    local ok, res = pcall(function() return SummonRemote:InvokeServer(1) end)
                    if not ok then
                        pcall(function() SummonRemote:InvokeServer("Standard", 1) end)
                    elseif res ~= nil then
                        Rayfield:Notify({ Title = "Summon x1", Content = tostring(res), Duration = 2 })
                    end
                end
            end,
        })
        MainTab:CreateButton({
            Name = "Summon x10",
            Callback = function()
                if SummonRemote then
                    local ok, res = pcall(function() return SummonRemote:InvokeServer(10) end)
                    if not ok then
                        pcall(function() SummonRemote:InvokeServer("Standard", 10) end)
                    elseif res ~= nil then
                        Rayfield:Notify({ Title = "Summon x10", Content = tostring(res), Duration = 2 })
                    end
                end
            end,
        })

        MainTab:CreateSection("Lobby — Units & Codes")
        MainTab:CreateInput({
            Name = "Unit ID",
            PlaceholderText = "u10",
            RemoveTextAfterFocusLost = false,
            Flag = "ArenaLobbyUnitId",
            Callback = function(v)
                if type(v) == "string" and #v > 0 then lobbyCfg.UnitId = v end
            end,
        })
        MainTab:CreateButton({
            Name = "Equip Unit",
            Callback = function()
                if UnitRemote and #lobbyCfg.UnitId > 0 then
                    pcall(function() UnitRemote:InvokeServer("Equip", lobbyCfg.UnitId) end)
                end
            end,
        })
        MainTab:CreateButton({
            Name = "Unequip Unit",
            Callback = function()
                if UnitRemote and #lobbyCfg.UnitId > 0 then
                    pcall(function() UnitRemote:InvokeServer("Unequip", lobbyCfg.UnitId) end)
                end
            end,
        })
        MainTab:CreateInput({
            Name = "Promo Code",
            PlaceholderText = "Enter code...",
            RemoveTextAfterFocusLost = false,
            Flag = "ArenaLobbyCode",
            Callback = function(v)
                if type(v) == "string" then lobbyCfg.Code = v end
            end,
        })
        MainTab:CreateButton({
            Name = "Redeem Code",
            Callback = function()
                if RedeemCodeRemote and #lobbyCfg.Code > 0 then
                    local ok, res = pcall(function() return RedeemCodeRemote:InvokeServer(lobbyCfg.Code) end)
                    Rayfield:Notify({
                        Title = "Redeem Code",
                        Content = ok and tostring(res or "Submitted") or tostring(res),
                        Duration = 3,
                    })
                end
            end,
        })

        task.spawn(function()
            while not ctx.isUnloaded() do
                if state.AutoPlay and LobbyRemote then
                    pcall(function()
                        LobbyRemote:FireServer("Create", lobbyCfg.PartySize, lobbyCfg.Difficulty, lobbyCfg.MapName)
                    end)
                    task.wait(0.5)
                    if not ctx.isUnloaded() and state.AutoPlay then
                        pcall(function()
                            LobbyRemote:FireServer("Play")
                        end)
                    end
                end
                task.wait(3)
            end
        end)

        task.spawn(function()
            while not ctx.isUnloaded() do
                if state.AutoClaimQuests and ClaimQuestRemote then
                    pcall(function()
                        local qMod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("QuestInfo")
                        local claimedAny = false
                        if qMod then
                            local ok, qInfo = pcall(require, qMod)
                            if ok and type(qInfo) == "table" then
                                for _, bucketName in ipairs({ "Daily", "OneTime", "Pool" }) do
                                    local bucket = qInfo[bucketName]
                                    if type(bucket) == "table" then
                                        for id in pairs(bucket) do
                                            pcall(function() ClaimQuestRemote:InvokeServer(id) end)
                                            claimedAny = true
                                        end
                                    end
                                end
                            end
                        end
                        if not claimedAny then
                            pcall(function() ClaimQuestRemote:InvokeServer("All") end)
                        end
                    end)
                end
                task.wait(5)
            end
        end)
    end

    ctx.registerCleanup(function()
        for k in pairs(state) do state[k] = false end
    end)

    if isMatch then
    local function isArenaEnemyAlive(enemy)
        if not enemy or not enemy.Parent then return false end
        if enemy:GetAttribute("Dead") == true or enemy:GetAttribute("Submerged") == true then
            return false
        end
        local hp = enemy:GetAttribute("Health") or enemy:GetAttribute("HP")
        if type(hp) == "number" and hp <= 0 then
            return false
        end
        return S.isEntityAlive(enemy)
    end

    local function getArenaTarget(maxRange, preferBoss)
        local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
        local root = S.getCharacterRoot(LocalPlayer)
        if not folder or not root then return nil end

        local bestEnemy, bestPart, bestDist = nil, nil, math.huge
        local bestIsBoss = false
        for _, enemy in ipairs(folder:GetChildren()) do
            if isArenaEnemyAlive(enemy) then
                local part = S.getEntityPart(enemy)
                if part then
                    local dist = (part.Position - root.Position).Magnitude
                    if dist <= maxRange then
                        local isBoss = preferBoss and (enemy:GetAttribute("Boss") == true) or false
                        if (isBoss and not bestIsBoss) or (isBoss == bestIsBoss and dist < bestDist) then
                            bestEnemy, bestPart, bestDist, bestIsBoss = enemy, part, dist, isBoss
                        end
                    end
                end
            end
        end
        if not bestPart then return nil end
        local delta = bestPart.Position - root.Position
        local flat = Vector3.new(delta.X, 0, delta.Z)
        local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
        return bestEnemy, bestPart, dir, bestPart.Position, bestDist
    end

    local function getUnitHpPct(unit)
        local hp = unit:GetAttribute("Health") or unit:GetAttribute("HP")
        local maxHp = unit:GetAttribute("MaxHealth") or unit:GetAttribute("MaxHP")
        if type(hp) == "number" and type(maxHp) == "number" and maxHp > 0 then
            return (hp / maxHp) * 100
        end
        local hum = unit:FindFirstChildOfClass("Humanoid")
        if hum and hum.MaxHealth > 0 then
            return (hum.Health / hum.MaxHealth) * 100
        end
        return 100
    end

    local function snapToGround(pos)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ignore = {}
        if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
        local ef = workspace:FindFirstChild("Enemies")
        if ef then table.insert(ignore, ef) end
        local uf = workspace:FindFirstChild("Units")
        if uf then table.insert(ignore, uf) end
        params.FilterDescendantsInstances = ignore
        local hit = workspace:Raycast(pos + Vector3.new(0, 25, 0), Vector3.new(0, -80, 0), params)
        return hit and hit.Position or pos
    end

    MainTab:CreateSection("Combat")
    MainTab:CreateToggle({ Name = "Kill Aura (Fast M1 Spam)", CurrentValue = false, Flag = "ArenaKillAura", Callback = function(v) state.KillAura = v end })
    MainTab:CreateToggle({ Name = "Auto M1 (Target Priority)", CurrentValue = false, Flag = "ArenaAutoM1", Callback = function(v) state.AutoM1 = v end })
    MainTab:CreateSlider({
        Name = "M1 Spam Delay (ms)",
        Range = { 10, 100 },
        Increment = 5,
        CurrentValue = 25,
        Flag = "ArenaM1DelayMs",
        Callback = function(v)
            config.KillAuraDelay = v / 1000
            config.M1Delay = v / 1000
        end,
    })
    MainTab:CreateToggle({ Name = "Boss Priority", CurrentValue = true, Flag = "ArenaBossPriority", Callback = function(v) state.BossPriority = v end })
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

    MainTab:CreateSection("Unit Strategy")
    MainTab:CreateToggle({ Name = "Auto-Place Units", CurrentValue = false, Flag = "ArenaAutoPlace", Callback = function(v) state.AutoPlaceUnits = v end })
    MainTab:CreateToggle({ Name = "Smart Unit Retreat & Heal", CurrentValue = false, Flag = "ArenaUnitStrategy", Callback = function(v) state.UnitStrategy = v end })
    MainTab:CreateSlider({ Name = "Unit Retreat HP (%)", Range = { 15, 70 }, Increment = 5, CurrentValue = config.UnitRetreatHp, Flag = "ArenaUnitRetreatHp", Callback = function(v) config.UnitRetreatHp = v end })
    MainTab:CreateSlider({ Name = "Unit Return HP (%)", Range = { 60, 95 }, Increment = 5, CurrentValue = config.UnitReturnHp, Flag = "ArenaUnitReturnHp", Callback = function(v) config.UnitReturnHp = v end })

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
    MainTab:CreateToggle({ Name = "Auto Replay / Lobby", CurrentValue = false, Flag = "ArenaAutoReplay", Callback = function(v) state.AutoReplay = v end })
    MainTab:CreateToggle({ Name = "Auto-Revive Teammates", CurrentValue = false, Flag = "ArenaAutoRevive", Callback = function(v) state.AutoRevive = v end })
    MainTab:CreateDropdown({
        Name = "Upgrade Preset",
        Options = { "DPS / Farm", "Survivability", "Unit Buffs" },
        CurrentOption = { "DPS / Farm" },
        MultipleOptions = false,
        Flag = "ArenaUpgradePreset",
        Callback = function(opt)
            local val = type(opt) == "table" and opt[1] or opt
            if type(val) == "string" and UPGRADE_PRESETS[val] then
                config.UpgradePreset = val
                config.UpgradePriority = UPGRADE_PRESETS[val]
            end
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
    MainTab:CreateButton({
        Name = "Probe Showcase & ReviveAction (Clipboard)",
        Callback = function()
            local lines = { "=== Showcase & ReviveAction Probe ===" }
            local showcaseRemote = Remotes and Remotes:FindFirstChild("Showcase")
            local reviveRemote = Remotes and Remotes:FindFirstChild("ReviveAction")
            local function probe(label, fn)
                local ok, r1, r2 = pcall(fn)
                local msg = string.format("%s -> ok=%s | r1=%s | r2=%s", label, tostring(ok), S.dumpValue(r1, 0, {}), S.dumpValue(r2, 0, {}))
                table.insert(lines, msg)
                if ctx.log then ctx.log("PROBE", msg) end
            end
            if showcaseRemote then
                probe('Showcase("Begin")', function() return showcaseRemote:InvokeServer("Begin") end)
                probe('Showcase("Class", "ShadowMonarch")', function() return showcaseRemote:InvokeServer("Class", "ShadowMonarch") end)
                probe('Showcase("End")', function() return showcaseRemote:InvokeServer("End") end)
            else
                table.insert(lines, "Showcase remote not found")
            end
            if reviveRemote then
                probe('ReviveAction("Revive")', function() return reviveRemote:InvokeServer("Revive") end)
            else
                table.insert(lines, "ReviveAction remote not found")
            end
            local report = table.concat(lines, "\n")
            setclipboard(report)
            Rayfield:Notify({ Title = "Probe Complete", Content = "Results copied to clipboard.", Duration = 3 })
        end,
    })

    PlayerTab:CreateSection("Visuals")
    local overlayEnabled = false
    PlayerTab:CreateToggle({ Name = "2D Enemy Overlay", CurrentValue = false, Flag = "ArenaOverlay", Callback = function(v) overlayEnabled = v end })

    task.spawn(function()
        while not ctx.isUnloaded() do
            local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
            local canAttack = not runtime.inSafeMode and runtime.kiteState ~= "Evade"
            if canAttack and state.KillAura and CombatRemote and folder then
                pcall(function()
                    local root = S.getCharacterRoot(LocalPlayer)
                    if not root then return end
                    local prioEnemy, _, prioDir = getArenaTarget(config.FarmRange, state.BossPriority)
                    if prioDir then
                        CombatRemote:FireServer("M1", prioDir)
                    end
                    local extra = 0
                    for _, enemy in ipairs(folder:GetChildren()) do
                        if enemy ~= prioEnemy and isArenaEnemyAlive(enemy) then
                            local part = S.getEntityPart(enemy)
                            if part then
                                local delta = part.Position - root.Position
                                local flat = Vector3.new(delta.X, 0, delta.Z)
                                if flat.Magnitude <= config.AttackRange then
                                    local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
                                    CombatRemote:FireServer("M1", dir)
                                    extra = extra + 1
                                    if extra >= 3 then break end
                                end
                            end
                        end
                    end
                end)
                task.wait(config.KillAuraDelay)
            elseif canAttack and state.AutoM1 and CombatRemote and folder then
                pcall(function()
                    local _, _, dir = getArenaTarget(config.AttackRange, state.BossPriority)
                    if not dir then
                        local _, _, fallbackDir = S.getTarget(LocalPlayer, folder, config.AttackRange, avoidOpts.TargetPriority, avoidOpts.TargetFilter)
                        dir = fallbackDir
                    end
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
            if not runtime.inSafeMode and runtime.kiteState ~= "Evade" and state.AutoSkills and CombatRemote and folder then
                pcall(function()
                    local isSkyMode = avoidOpts.FarmMode == "Hover Fly" or avoidOpts.FarmMode == "Unit-Bait Hover"
                    local range = (state.RemoteSnipe or isSkyMode) and config.FarmRange or config.AttackRange
                    local _, _, dir, pos = getArenaTarget(range, state.BossPriority)
                    if not dir or not pos then
                        local _, _, cDir, cPos = S.getBestClusterTarget(LocalPlayer, folder, range)
                        dir, pos = cDir, cPos
                    end
                    if dir and pos then
                        local slots = S.detectAvailableSkills(LocalPlayer, 4)
                        for _, slot in ipairs(slots) do
                            CombatRemote:FireServer("Ability", slot, dir, pos)
                            CombatRemote:FireServer("Steer", slot, dir)
                            task.delay(0.25, function()
                                if not ctx.isUnloaded() then
                                    pcall(function() CombatRemote:FireServer("Recast", slot) end)
                                end
                            end)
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

    local pickedUpgradeCounts, upgradeCaps, upgradePrice = {}, {}, 0
    task.spawn(function()
        local mod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UpgradeConfig")
        if mod then
            local ok, data = pcall(require, mod)
            if ok and type(data) == "table" then
                if type(data.Price) == "number" then upgradePrice = data.Price end
                if type(data.Upgrades) == "table" then
                    for id, info in pairs(data.Upgrades) do
                        if type(info) == "table" and type(info.Cap) == "number" then upgradeCaps[id] = info.Cap end
                    end
                end
            end
        end
    end)

    task.spawn(function()
        while not ctx.isUnloaded() do
            if state.AutoSkip and RoundRemote then
                pcall(function() RoundRemote:FireServer("Skip") end)
            end
            if state.AutoReplay and RoundRemote then
                local roundOver = LocalPlayer:GetAttribute("RoundOver") or workspace:GetAttribute("RoundOver")
                if roundOver then
                    pcall(function() RoundRemote:FireServer("Replay") end)
                end
            end
            if state.AutoUpgrade and UpgradeRemote then
                local cash = LocalPlayer:GetAttribute("Cash")
                if type(cash) ~= "number" or cash >= upgradePrice then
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
            end
            task.wait(config.UpgradeDelay)
        end
    end)

    -- Unit Strategy: Auto-Place + Smart Retreat/Heal + Reposition
    local retreatingUnits = {}
    task.spawn(function()
        while not ctx.isUnloaded() do
            if (state.AutoPlaceUnits or state.UnitStrategy) and UnitRemote then
                pcall(function()
                    local unitsFolder = workspace:FindFirstChild("Units")
                    if not unitsFolder then return end

                    local _, targetPart, _, targetPos = getArenaTarget(config.FarmRange, state.BossPriority)
                    if not targetPos then
                        local root = S.getCharacterRoot(LocalPlayer)
                        targetPos = root and root.Position
                    end

                    local uInfoMod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UnitInfo")
                    local uCfgMod = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UnitConfig")
                    local cDataMod = ReplicatedStorage:FindFirstChild("Modules") and ReplicatedStorage.Modules:FindFirstChild("ClientData")
                    local okUI, uInfo = false, nil
                    if uInfoMod then okUI, uInfo = pcall(require, uInfoMod) end
                    local okUC, uCfg = false, nil
                    if uCfgMod then okUC, uCfg = pcall(require, uCfgMod) end
                    local okCD, cData = false, nil
                    if cDataMod then okCD, cData = pcall(require, cDataMod) end

                    if state.AutoPlaceUnits and targetPos and okUI and okUC and okCD and type(uInfo) == "table" and type(uCfg) == "table" and type(cData) == "table" then
                        local equipped = uInfo.equippedIds(cData.Get("Units"), cData.Get("EquippedUnits"))
                        if type(equipped) == "table" then
                            local counts = {}
                            for _, child in ipairs(unitsFolder:GetChildren()) do
                                if child:GetAttribute("Owner") == LocalPlayer.UserId then
                                    local uid = child:GetAttribute("Unit")
                                    if uid then counts[uid] = (counts[uid] or 0) + 1 end
                                end
                            end
                            local cash = LocalPlayer:GetAttribute("Cash") or 0
                            for slot, uid in pairs(equipped) do
                                local cfg = uCfg.Units and uCfg.Units[uid]
                                if cfg and (counts[uid] or 0) < (cfg.Limit or 1) and cash >= (cfg.Cost or 0) then
                                    local offset = Vector3.new(math.random(-14, 14), 0, math.random(-14, 14))
                                    local groundPos = snapToGround(Vector3.new(targetPos.X, targetPos.Y, targetPos.Z) + offset)
                                    local groundOk = true
                                    pcall(function()
                                        if UnitRemote:InvokeServer("Ground", groundPos) ~= true then
                                            groundOk = false
                                        end
                                    end)
                                    if groundOk and UnitRemote:InvokeServer("Place", slot, groundPos) then
                                        counts[uid] = (counts[uid] or 0) + 1
                                        cash = cash - (cfg.Cost or 0)
                                    end
                                end
                            end
                        end
                    end

                    if state.UnitStrategy and targetPos then
                        local enemiesFolder = workspace:FindFirstChild("Enemies") or EnemiesFolder
                        for _, unit in ipairs(unitsFolder:GetChildren()) do
                            if unit:GetAttribute("Owner") == LocalPlayer.UserId then
                                local uPart = S.getEntityPart(unit)
                                if uPart then
                                    local hpPct = getUnitHpPct(unit)
                                    local nearestEnemyPart, nearestDist = nil, math.huge
                                    if enemiesFolder then
                                        for _, enemy in ipairs(enemiesFolder:GetChildren()) do
                                            if isArenaEnemyAlive(enemy) then
                                                local ep = S.getEntityPart(enemy)
                                                if ep then
                                                    local d = (ep.Position - uPart.Position).Magnitude
                                                    if d < nearestDist then
                                                        nearestDist = d
                                                        nearestEnemyPart = ep
                                                    end
                                                end
                                            end
                                        end
                                    end

                                    if hpPct <= config.UnitRetreatHp then
                                        retreatingUnits[unit] = true
                                        local away = nearestEnemyPart and (uPart.Position - nearestEnemyPart.Position) or Vector3.new(1, 0, 0)
                                        local flat = Vector3.new(away.X, 0, away.Z)
                                        local awayDir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(1, 0, 0)
                                        UnitRemote:InvokeServer("Move", unit, snapToGround(uPart.Position + awayDir * 35))
                                    elseif retreatingUnits[unit] and hpPct >= config.UnitReturnHp then
                                        retreatingUnits[unit] = nil
                                        local combatPos = snapToGround(targetPos + Vector3.new(math.random(-10, 10), 0, math.random(-10, 10)))
                                        UnitRemote:InvokeServer("Move", unit, combatPos)
                                    elseif not retreatingUnits[unit] and targetPart then
                                        local uid = unit:GetAttribute("Unit")
                                        local unitRange = (okUC and uCfg and uCfg.Units and uid and uCfg.Units[uid] and uCfg.Units[uid].Range) or 20
                                        if (targetPos - uPart.Position).Magnitude > (unitRange + 12) then
                                            local combatPos = snapToGround(targetPos + Vector3.new(math.random(-10, 10), 0, math.random(-10, 10)))
                                            UnitRemote:InvokeServer("Move", unit, combatPos)
                                        end
                                    end
                                end
                            end
                        end
                    end
                end)
            end
            task.wait(1.2)
        end
    end)

    local hbConn = RunService.Heartbeat:Connect(function(dt)
        if ctx.isUnloaded() then return end
        local root, hum = S.getCharacterRoot(LocalPlayer)
        if not root or not hum then return end
        local folder = workspace:FindFirstChild("Enemies") or EnemiesFolder
        S.stepAvoidance(LocalPlayer, folder, root, hum, dt, avoidOpts, runtime)

        if avoidOpts.AutoDodge and CombatRemote and folder and not runtime.inSafeMode then
            local _, _, dir, _, dist = S.getNearestEntity(LocalPlayer, folder, 12)
            if dir and dist and (os.clock() - runtime.lastDodge) > 0.65 then
                runtime.lastDodge = os.clock()
                CombatRemote:FireServer("Dash", -dir)
            end
        end
    end)

    task.spawn(function()
        local firePrompt = fireproximityprompt or (syn and syn.fireproximityprompt)
        while not ctx.isUnloaded() do
            if state.AutoRevive and firePrompt and not runtime.inSafeMode and not LocalPlayer:GetAttribute("Downed") then
                pcall(function()
                    local root = S.getCharacterRoot(LocalPlayer)
                    if not root then return end
                    for _, desc in ipairs(workspace:GetDescendants()) do
                        if desc:IsA("ProximityPrompt") and desc.Enabled then
                            local action = string.lower(desc.ActionText or "")
                            local parent = desc.Parent
                            local charModel = parent and parent:FindFirstAncestorOfClass("Model")
                            local isRevive = action:find("revive") ~= nil or (charModel and charModel:GetAttribute("Downed") == true)
                            if isRevive and charModel ~= LocalPlayer.Character then
                                local pos = parent:IsA("BasePart") and parent.Position or (charModel and charModel:GetPivot().Position)
                                if pos and (pos - root.Position).Magnitude <= 20 then
                                    firePrompt(desc)
                                end
                            end
                        end
                    end
                end)
            end
            task.wait(1)
        end
    end)

    local renderConn, clearDrawings = S.createOverlay(
        RunService, LocalPlayer,
        function() return workspace:FindFirstChild("Enemies") or EnemiesFolder end,
        ctx.isUnloaded,
        function() return overlayEnabled end
    )

    ctx.registerCleanup(function()
        for k in pairs(state) do state[k] = false end
        if hbConn then hbConn:Disconnect() end
        if renderConn then renderConn:Disconnect() end
        clearDrawings()
        local pad = workspace:FindFirstChild("_ToxSkyPad")
        if pad then pad:Destroy() end
        local _, hum = S.getCharacterRoot(LocalPlayer)
        if hum then hum.AutoRotate = true; hum.PlatformStand = false end
    end)
    end
end
