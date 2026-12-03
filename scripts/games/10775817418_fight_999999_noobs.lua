return function(ctx)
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

