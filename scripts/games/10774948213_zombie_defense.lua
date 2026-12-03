return function(ctx)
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

