return function(ctx)
    local MainTab = ctx.MainTab
    local PlayerTab = ctx.PlayerTab
    local Window = ctx.Window
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local RunService = ctx.RunService
    local S = ctx.shared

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

