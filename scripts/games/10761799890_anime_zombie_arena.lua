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
        AutoSkip = false, AutoUpgrade = false,
        AutoPlay = false, AutoClaimQuests = false,
    }
    local lobbyCfg = {
        MapName = "Sakura Village",
        Difficulty = "Normal",
        PartySize = 1,
        UnitId = "u10",
        Code = "",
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
        for k in pairs(state) do state[k] = false end
        if hbConn then hbConn:Disconnect() end
        if renderConn then renderConn:Disconnect() end
        clearDrawings()
        local _, hum = S.getCharacterRoot(LocalPlayer)
        if hum then hum.AutoRotate = true; hum.PlatformStand = false end
    end)
    end
end
