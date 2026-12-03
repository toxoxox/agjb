return function(ctx)
    local LocalPlayer = ctx.LocalPlayer
    local ReplicatedStorage = ctx.ReplicatedStorage
    local MainTab = ctx.MainTab
    local Window = ctx.Window
    local Workspace = game:GetService("Workspace")
    local HttpService = game:GetService("HttpService")
    local log = ctx.log or function() end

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
    local ThrowMath = safeRequire("ThrowMath")
    local Config = safeRequire("Config")

    local state = {
        AutoThrow = false,
        AutoTrain = false,
        AutoTrainUpgrade = false,
        AutoClaimIndex = false,
        AutoBuyDice = false,
        AutoUpgradePen = false,
        AutoPlaceBest = false,
        AutoSellWeak = false,
        ShowDropModal = true,
        SilentThrow = false,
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

    local latestMeterStart = nil
    local meterStartUpdatedAt = 0
    local latestThrowEventName = nil
    local lastEventAtByName = {}

    local function extractEpochTimestamp(...)
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            if type(v) == "number" and v > 1e9 then
                return v
            elseif type(v) == "table" then
                for _, tv in pairs(v) do
                    if type(tv) == "number" and tv > 1e9 then
                        return tv
                    end
                end
            end
        end
        return nil
    end

    local activeThrowSid = nil
    local returningSid = nil
    local throwStartedAt = 0
    local activeThrowCycle = false
    local getPeakThrowTime
    local disabledThrowConns = {}
    local myThrowCallback = nil

    local function setSilentThrow(enabled)
        if enabled then
            table.clear(disabledThrowConns)
            if type(getconnections) == "function" and ThrowEvent and ThrowEvent:IsA("RemoteEvent") then
                local ok, list = pcall(getconnections, ThrowEvent.OnClientEvent)
                if ok and type(list) == "table" then
                    for _, conn in ipairs(list) do
                        local isOurs = (conn == throwConn) or (myThrowCallback and conn.Function == myThrowCallback)
                        if not isOurs then
                            local dOk = pcall(function() conn:Disable() end)
                            if dOk then
                                table.insert(disabledThrowConns, conn)
                            end
                        end
                    end
                end
            end
            pcall(function()
                local cam = Workspace.CurrentCamera
                if cam then
                    cam.CameraType = Enum.CameraType.Custom
                end
            end)
            local pgui = LocalPlayer:FindFirstChild("PlayerGui")
            if pgui then
                for _, gName in ipairs({ "ThrowHUD", "ThrowLetterbox", "ThrowTransition", "RevealHUD", "ThrowControlsHUD", "ThrowFlightAir" }) do
                    local g = pgui:FindFirstChild(gName)
                    if g and g:IsA("ScreenGui") then
                        g.Enabled = false
                    end
                end
            end
            log("THROW", string.format("Silent Throw enabled (disabled %d game listeners)", #disabledThrowConns))
        else
            for _, conn in ipairs(disabledThrowConns) do
                pcall(function() conn:Enable() end)
            end
            table.clear(disabledThrowConns)
            log("THROW", "Silent Throw disabled (restored game listeners)")
        end
    end

    local throwConn, trainConn
    if ThrowEvent and ThrowEvent:IsA("RemoteEvent") then
        myThrowCallback = function(...)
            local evName = tostring(select(1, ...))
            local id = extractNumericId(...)
            local mStart = extractEpochTimestamp(...)
            latestThrowEventName = evName
            lastEventAtByName[evName] = os.clock()
            if mStart then
                latestMeterStart = mStart
                meterStartUpdatedAt = os.clock()
            end
            if id then
                latestThrowId = id
                throwIdUpdatedAt = os.clock()
                if evName ~= "SkipUnavailable" then
                    log("THROW_EV", string.format("ev=%s sid=%s%s", evName, tostring(id), mStart and (" meterStart=" .. tostring(mStart)) or ""))
                end
            end

            if not state.AutoThrow or not id or ctx.isUnloaded() then
                return
            end

            if evName == "Enter" then
                activeThrowSid = id
                activeThrowCycle = true
                throwStartedAt = os.clock()
                pcall(function() ThrowEvent:FireServer("EnterCovered", id) end)
            elseif evName == "Begin" then
                activeThrowSid = id
                activeThrowCycle = true
                throwStartedAt = os.clock()
                task.spawn(function()
                    if not getPeakThrowTime then return end
                    local period = (Config and Config.Throw and Config.Throw.MeterPeriod) or 0.9615384615384615
                    local peakT, peakScore = getPeakThrowTime()
                    local baseStart = mStart or latestMeterStart
                    if baseStart then
                        while peakT < baseStart + 0.35 do
                            peakT = peakT + period
                        end
                    end
                    local waitForPeak = peakT - Workspace:GetServerTimeNow()
                    if waitForPeak > 0.01 and waitForPeak < 1.2 then
                        task.wait(waitForPeak)
                    end
                    if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id then return end
                    pcall(function() ThrowEvent:FireServer("Throw", id, peakT) end)
                    log("THROW", string.format("Fired Throw sid=%s score=%.2f", tostring(id), tonumber(peakScore) or 0))
                end)
            elseif evName == "Rated" then
                task.delay(0.1, function()
                    if state.AutoThrow and not ctx.isUnloaded() and activeThrowSid == id then
                        pcall(function() ThrowEvent:FireServer("Released", id) end)
                    end
                end)
            elseif evName == "Launch" then
                task.spawn(function()
                    task.wait(0.8)
                    while state.AutoThrow and not ctx.isUnloaded() and activeThrowSid == id and returningSid ~= id do
                        pcall(function() ThrowEvent:FireServer("SkipRoll", id) end)
                        task.wait(0.1)
                        if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id or returningSid == id then break end
                        pcall(function() ThrowEvent:FireServer("ResultShown", id) end)
                        task.wait(0.1)
                        if not state.AutoThrow or ctx.isUnloaded() or activeThrowSid ~= id or returningSid == id then break end
                        pcall(function() ThrowEvent:FireServer("ThrowAgain", id) end)
                        task.wait(0.35)
                    end
                end)
            elseif evName == "PrepareReturn" then
                returningSid = id
                pcall(function() ThrowEvent:FireServer("ReturnCovered", id) end)
            elseif evName == "Return" then
                returningSid = id
                pcall(function() ThrowEvent:FireServer("ReturnArrived", id) end)
            elseif evName == "End" then
                if activeThrowSid == id then
                    activeThrowSid = nil
                    activeThrowCycle = false
                end
                log("THROW", "Session ended sid=" .. tostring(id))
            end
        end
        throwConn = ThrowEvent.OnClientEvent:Connect(myThrowCallback)
    end
    local activeTrainSid = nil
    local trainSessionStart = 0

    if TrainingEvent and TrainingEvent:IsA("RemoteEvent") then
        trainConn = TrainingEvent.OnClientEvent:Connect(function(...)
            local evName = tostring(select(1, ...))
            local id = extractNumericId(...)
            local arg3 = select(3, ...)
            if id then
                latestTrainId = id
                trainIdUpdatedAt = os.clock()
                if id ~= activeTrainSid then
                    activeTrainSid = id
                    trainSessionStart = os.clock()
                    if state.AutoTrain and not ctx.isUnloaded() then
                        pcall(function() TrainingEvent:FireServer("Covered", id) end)
                    end
                end
                log("TRAIN_EV", string.format("ev=%s sid=%s%s", evName, tostring(id), arg3 ~= nil and (" arg3=" .. tostring(arg3)) or ""))
                if state.AutoTrain and not ctx.isUnloaded() then
                    if string.find(string.lower(evName), "bonus") then
                        local bIdx = type(arg3) == "number" and arg3 or math.max(1, math.floor((os.clock() - trainSessionStart) / ((Config and Config.Training and Config.Training.BonusInterval) or 5)) + 1)
                        pcall(function() TrainingEvent:FireServer("Bonus", id, bIdx) end)
                        log("TRAIN", string.format("Instant Bonus x2 sid=%s idx=%d", tostring(id), bIdx))
                    elseif string.find(string.lower(evName), "stop") or string.find(string.lower(evName), "end") then
                        if activeTrainSid == id then
                            activeTrainSid = nil
                        end
                    end
                end
            end
        end)
    end

    local customThrowCFrame = nil
    local tpBusy = false
    local priorityAction = nil

    local SUFFIX_MULT = {
        k = 1e3, m = 1e6, b = 1e9, t = 1e12,
        qa = 1e15, qi = 1e18, sx = 1e21, sp = 1e24, oc = 1e27, no = 1e30, dc = 1e33,
    }

    local function parseMoney(val)
        if type(val) == "number" then return val end
        if type(val) ~= "string" then return 0 end
        local cleaned = string.gsub(val, "[%$,%s]", "")
        local numStr, suffix = string.match(cleaned, "^([%d%.]+)([%a]*)$")
        local n = tonumber(numStr)
        if not n then return 0 end
        if suffix and #suffix > 0 then
            local mult = SUFFIX_MULT[string.lower(suffix)]
            if mult then return n * mult end
        end
        return n
    end

    local function getPlayerCash()
        local attrCash = LocalPlayer:GetAttribute("Cash") or LocalPlayer:GetAttribute("Money")
        if type(attrCash) == "number" then return attrCash end
        local ls = LocalPlayer:FindFirstChild("leaderstats")
        local moneyVal = ls and ls:FindFirstChild("Money")
        if moneyVal and moneyVal:IsA("ValueBase") then
            return parseMoney(moneyVal.Value)
        end
        return 0
    end

    local function getRoot()
        local char = LocalPlayer.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end

    local function pivotTo(cf)
        local char = LocalPlayer.Character
        local root = getRoot()
        if not char or not root or not cf then return false end
        pcall(function()
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            char:PivotTo(cf)
        end)
        return true
    end

    local function withTempTeleport(targetCf, waitSec, fn)
        if not targetCf or tpBusy then return false end
        local root = getRoot()
        if not root then return false end
        tpBusy = true
        local savedCf = root.CFrame
        pivotTo(targetCf)
        task.wait(waitSec or 0.25)
        local ok, err = pcall(fn)
        if not ok then
            log("ERR", "withTempTeleport fn failed: " .. tostring(err))
        end
        task.wait(0.1)
        if not ctx.isUnloaded() then
            pivotTo(savedCf)
        end
        tpBusy = false
        return ok
    end

    local function runPriorityAction(tag, targetCf, waitSec, fn)
        if priorityAction or tpBusy then return false end
        priorityAction = tag
        local waitEnd = os.clock() + 2.0
        while activeThrowCycle and os.clock() < waitEnd and not ctx.isUnloaded() do
            task.wait(0.05)
        end
        local ok = withTempTeleport(targetCf, waitSec, fn)
        priorityAction = nil
        return ok
    end

    local function getThrowZoneCFrame()
        if customThrowCFrame then
            return customThrowCFrame
        end
        local lobby = Workspace:FindFirstChild("Lobby")
        if lobby then
            for _, desc in ipairs(lobby:GetDescendants()) do
                if desc:IsA("BasePart") or desc:IsA("Model") then
                    local lower = string.lower(desc.Name)
                    if string.find(lower, "throw") or string.find(lower, "entry") or string.find(lower, "pad") or string.find(lower, "zone") then
                        local ok, p = pcall(function() return desc:GetPivot() end)
                        if ok and p then
                            return p * CFrame.new(0, 3, 0)
                        end
                    end
                end
            end
        end
        local barrier = Workspace:FindFirstChild("ThrowLaneBarrier")
        if barrier then
            local ok, p = pcall(function() return barrier:GetPivot() end)
            if ok and p then
                return p * CFrame.new(0, 3, -6)
            end
        end
        return nil
    end

    getPeakThrowTime = function()
        local now = Workspace:GetServerTimeNow()
        local period = (Config and Config.Throw and Config.Throw.MeterPeriod) or 0.9615384615384615
        if ThrowMath and type(ThrowMath.meterPosition) == "function" then
            local bestT = now
            local bestScore = -math.huge
            for i = 0, 47 do
                local candidate = now + (i / 48) * period
                local elapsed = latestMeterStart and (candidate - latestMeterStart) or candidate
                local okPos, pos = pcall(ThrowMath.meterPosition, elapsed, period)
                if not okPos or type(pos) ~= "number" then
                    okPos, pos = pcall(ThrowMath.meterPosition, elapsed)
                end
                if (not okPos or type(pos) ~= "number") and latestMeterStart then
                    okPos, pos = pcall(ThrowMath.meterPosition, latestMeterStart, candidate)
                end
                if okPos and type(pos) == "number" then
                    local score = pos
                    if type(ThrowMath.boost) == "function" then
                        local okBoost, b = pcall(ThrowMath.boost, pos)
                        if okBoost and type(b) == "number" then
                            score = b
                        end
                    end
                    if score > bestScore then
                        bestScore = score
                        bestT = candidate
                    end
                end
            end
            if bestScore > -math.huge then
                return bestT, bestScore
            end
        end
        if latestMeterStart then
            local k = math.ceil((now - latestMeterStart) / period)
            local peakT = latestMeterStart + (k - 0.5) * period
            if peakT < now then
                peakT = peakT + period
            end
            return peakT, 1.0
        end
        return now, 0
    end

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

    local function getGroundY()
        local plot = getMyPlot()
        local ground = plot and plot:FindFirstChild("PlotGround")
        if ground and ground:IsA("BasePart") then
            return ground.Position.Y + (ground.Size.Y * 0.5) + 3.0
        end
        local root = getRoot()
        return root and root.Position.Y or 3.0
    end

    local function toGroundCFrame(cf, offsetVec)
        if not cf then return nil end
        local p = cf.Position + (offsetVec or Vector3.zero)
        return CFrame.new(p.X, getGroundY(), p.Z)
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
            local angle = slotIndex * 0.8
            local r = 4 + (slotIndex % 4) * 3
            return ground.Position + Vector3.new(math.cos(angle) * r, ground.Size.Y * 0.5 + 0.5, math.sin(angle) * r)
        end
        return Vector3.new(-66, 0.5, -26)
    end

    -- MainTab: Automation
    MainTab:CreateSection("Throw & Train Automation")
    MainTab:CreateToggle({
        Name = "Auto Throw (Fast Skip)",
        CurrentValue = false,
        Flag = "TAD_AutoThrow",
        Callback = function(v) state.AutoThrow = v end,
    })
    MainTab:CreateToggle({
        Name = "Show Drop Modal",
        CurrentValue = true,
        Flag = "TAD_ShowDropModal",
        Callback = function(v) state.ShowDropModal = v end,
    })
    MainTab:CreateToggle({
        Name = "Silent Throw (No Cutscene / Free Cam)",
        CurrentValue = false,
        Flag = "TAD_SilentThrow",
        Callback = function(v)
            state.SilentThrow = v
            setSilentThrow(v)
        end,
    })
    MainTab:CreateButton({
        Name = "Set Throw Spot (Current Pos)",
        Callback = function()
            local root = getRoot()
            if root then
                customThrowCFrame = root.CFrame
                log("THROW", string.format("Custom Throw Spot set: (%.1f, %.1f, %.1f)", root.Position.X, root.Position.Y, root.Position.Z))
                ctx.Rayfield:Notify({ Title = "Throw Spot Saved", Content = "Auto Throw will stand here before throwing.", Duration = 3 })
            end
        end,
    })
    MainTab:CreateSlider({
        Name = "Throw Step Delay (s)",
        Range = { 0.03, 1.0 },
        Increment = 0.01,
        CurrentValue = cfg.ThrowDelay,
        Flag = "TAD_ThrowDelay",
        Callback = function(v) cfg.ThrowDelay = v end,
    })
    MainTab:CreateToggle({
        Name = "Auto Train + Bonus",
        CurrentValue = false,
        Flag = "TAD_AutoTrain",
        Callback = function(v) state.AutoTrain = v end,
    })
    MainTab:CreateButton({
        Name = "Test Bonus Burst (1..10)",
        Callback = function()
            local sid = activeTrainSid or latestTrainId
            if not sid or not TrainingEvent then
                ctx.Rayfield:Notify({ Title = "Bonus Burst", Content = "Start training first so we have a session ID.", Duration = 3 })
                return
            end
            task.spawn(function()
                for i = 1, 10 do
                    if ctx.isUnloaded() then break end
                    pcall(function() TrainingEvent:FireServer("Bonus", sid, i) end)
                    task.wait(0.03)
                end
                log("TRAIN", "Fired Bonus Burst 1..10 sid=" .. tostring(sid))
                ctx.Rayfield:Notify({ Title = "Bonus Burst Sent", Content = "Fired Bonus 1..10 on sid=" .. tostring(sid) .. ". Watch Throw Power!", Duration = 3 })
            end)
        end,
    })
    MainTab:CreateSlider({
        Name = "Train Step Delay (s)",
        Range = { 0.03, 1.0 },
        Increment = 0.01,
        CurrentValue = cfg.TrainDelay,
        Flag = "TAD_TrainDelay",
        Callback = function(v) cfg.TrainDelay = v end,
    })
    MainTab:CreateToggle({
        Name = "Auto Upgrade Training Bar",
        CurrentValue = false,
        Flag = "TAD_AutoTrainUpgrade",
        Callback = function(v) state.AutoTrainUpgrade = v end,
    })

    -- Progression & Units Tab
    local ProgUnitsTab = Window:CreateTab("Progression & Units", 4483362458)
    ProgUnitsTab:CreateSection("Progression")
    ProgUnitsTab:CreateToggle({
        Name = "Auto Claim Index (ClaimAll)",
        CurrentValue = false,
        Flag = "TAD_AutoClaimIndex",
        Callback = function(v) state.AutoClaimIndex = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Buy Next Dice",
        CurrentValue = false,
        Flag = "TAD_AutoBuyDice",
        Callback = function(v) state.AutoBuyDice = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Upgrade Pen",
        CurrentValue = false,
        Flag = "TAD_AutoUpgradePen",
        Callback = function(v) state.AutoUpgradePen = v end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Index All",
        Callback = function()
            if IndexClaimEvent then pcall(function() IndexClaimEvent:FireServer("ClaimAll") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Free Reward",
        Callback = function()
            if FreeRewardEvent then pcall(function() FreeRewardEvent:FireServer("Claim") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Lucky Throw",
        Callback = function()
            if LuckyThrowEvent then pcall(function() LuckyThrowEvent:FireServer("Claim") end) end
        end,
    })
    ProgUnitsTab:CreateButton({
        Name = "Claim Beginner Quest",
        Callback = function()
            if BeginnerQuestEvent then pcall(function() BeginnerQuestEvent:FireServer("Claim") end) end
        end,
    })

    ProgUnitsTab:CreateSection("Units")
    ProgUnitsTab:CreateToggle({
        Name = "Auto Place Best Units",
        CurrentValue = false,
        Flag = "TAD_AutoPlaceBest",
        Callback = function(v) state.AutoPlaceBest = v end,
    })
    ProgUnitsTab:CreateSlider({
        Name = "Min Income To Keep",
        Range = { 0, 10000 },
        Increment = 10,
        CurrentValue = cfg.MinIncomeToKeep,
        Flag = "TAD_MinIncomeToKeep",
        Callback = function(v) cfg.MinIncomeToKeep = v end,
    })
    ProgUnitsTab:CreateToggle({
        Name = "Auto Sell Below Threshold",
        CurrentValue = false,
        Flag = "TAD_AutoSellWeak",
        Callback = function(v) state.AutoSellWeak = v end,
    })

    -- Worker Loops
    task.spawn(function()
        local lastWarnAt = 0
        while not ctx.isUnloaded() do
            if state.AutoThrow and ThrowEvent then
                if priorityAction ~= nil or tpBusy then
                    task.wait(0.2)
                    continue
                end

                if activeThrowSid ~= nil and (os.clock() - throwStartedAt) > 20 then
                    log("THROW", "Session timeout reset sid=" .. tostring(activeThrowSid))
                    activeThrowSid = nil
                    activeThrowCycle = false
                end

                if activeThrowSid == nil then
                    local zoneCf = customThrowCFrame or toGroundCFrame(getThrowZoneCFrame())
                    local root = getRoot()
                    if zoneCf and root and (root.Position - zoneCf.Position).Magnitude > 6 then
                        pivotTo(zoneCf)
                        task.wait(0.15)
                    end
                    pcall(function() ThrowEvent:FireServer("RequestEntry") end)
                    task.wait(1.5)
                    if activeThrowSid == nil and os.clock() - lastWarnAt > 5 then
                        lastWarnAt = os.clock()
                        local zStr = zoneCf and string.format("(%.1f, %.1f, %.1f)", zoneCf.Position.X, zoneCf.Position.Y, zoneCf.Position.Z) or "nil"
                        log("THROW", "Waiting for Enter event (zone=" .. zStr .. ")")
                    end
                else
                    task.wait(0.25)
                end
            else
                activeThrowSid = nil
                activeThrowCycle = false
                task.wait(0.2)
            end
        end
    end)

    task.spawn(function()
        local lastLoggedIdx = 0
        local lastTrainSessionId = nil
        while not ctx.isUnloaded() do
            if state.AutoTrain and TrainingEvent then
                if priorityAction ~= nil or tpBusy then
                    task.wait(0.2)
                    continue
                end
                local plot = getMyPlot()
                local bar = plot and plot:FindFirstChild("PowerUpgradeBar")
                local root = getRoot()
                local trainingActive = LocalPlayer:GetAttribute("TrainingActive") == true
                if not trainingActive and bar and root then
                    local barCf = toGroundCFrame(bar:GetPivot(), Vector3.new(0, 0, 4))
                    if barCf and (root.Position - barCf.Position).Magnitude > 8 then
                        pivotTo(barCf)
                        task.wait(0.25)
                    end
                end

                local sid = activeTrainSid or latestTrainId
                if sid then
                    if sid ~= lastTrainSessionId then
                        lastTrainSessionId = sid
                        lastLoggedIdx = 0
                        if trainSessionStart == 0 then
                            trainSessionStart = os.clock()
                        end
                        pcall(function() TrainingEvent:FireServer("Covered", sid) end)
                        log("TRAIN", "Started session sid=" .. tostring(sid))
                    end
                    local bonusInterval = (Config and Config.Training and Config.Training.BonusInterval) or 5
                    local elapsed = math.max(0, os.clock() - trainSessionStart)
                    local idx = math.max(1, math.floor(elapsed / bonusInterval) + 1)
                    pcall(function() TrainingEvent:FireServer("Bonus", sid, idx) end)
                    if idx > 1 then
                        pcall(function() TrainingEvent:FireServer("Bonus", sid, idx - 1) end)
                    end
                    if idx ~= lastLoggedIdx then
                        lastLoggedIdx = idx
                        log("TRAIN", string.format("Synced Bonus x2 sid=%s idx=%d", tostring(sid), idx))
                    end
                end
                task.wait(0.5)
            else
                if lastTrainSessionId and TrainingEvent then
                    local sid = lastTrainSessionId
                    lastTrainSessionId = nil
                    activeTrainSid = nil
                    lastLoggedIdx = 0
                    pcall(function() TrainingEvent:FireServer("Stop", sid) end)
                    pcall(function() TrainingEvent:FireServer("StopCovered", sid) end)
                    log("TRAIN", "Stopped session sid=" .. tostring(sid))
                end
                task.wait(0.2)
            end
        end
    end)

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

        while not ctx.isUnloaded() do
            local cash = getPlayerCash()

            if state.AutoTrainUpgrade and TrainingUpgradeEvent then
                local plot = getMyPlot()
                local bar = plot and plot:FindFirstChild("PowerUpgradeBar")
                if bar then
                    local tier = bar:GetAttribute("TrainingUpgradeTier") or 1
                    local nextPrice = Config and Config.Training and Config.Training.UpgradePrices and Config.Training.UpgradePrices[tier + 1]
                    if nextPrice == nil or cash >= nextPrice then
                        runPriorityAction("UPGRADE", toGroundCFrame(bar:GetPivot(), Vector3.new(0, 0, 4)), 0.25, function()
                            TrainingUpgradeEvent:FireServer(bar, 1)
                            log("UPGRADE", string.format("Fired TrainingUpgradeEvent tier=%d->%d cash=%.0f", tier, tier + 1, cash))
                        end)
                    end
                end
            end

            if state.AutoClaimIndex and IndexClaimEvent then
                pcall(function() IndexClaimEvent:FireServer("ClaimAll") end)
            end

            if state.AutoBuyDice and DiceShopEvent and sortedDice then
                local plot = getMyPlot()
                local diceShop = plot and plot:FindFirstChild("DiceShop")
                for _, entry in ipairs(sortedDice) do
                    if entry.id and not LocalPlayer:GetAttribute("OwnsDice_" .. tostring(entry.id)) then
                        local price = entry.price or 0
                        if cash >= price then
                            if diceShop then
                                runPriorityAction("DICE", toGroundCFrame(diceShop:GetPivot()), 0.35, function()
                                    DiceShopEvent:FireServer(entry.id)
                                    log("DICE", string.format("Bought %s (price=%.0f cash=%.0f)", tostring(entry.id), price, cash))
                                end)
                            else
                                pcall(function() DiceShopEvent:FireServer(entry.id) end)
                            end
                        end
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

    task.spawn(function()
        while not ctx.isUnloaded() do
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

    -- Drop Notification Modal (listens to LocalPlayer.Units.ChildAdded)
    local RARITY_COLORS = {
        Common = Color3.fromRGB(180, 185, 195),
        Uncommon = Color3.fromRGB(80, 210, 115),
        Rare = Color3.fromRGB(70, 155, 255),
        Epic = Color3.fromRGB(175, 90, 255),
        Legendary = Color3.fromRGB(255, 185, 50),
        Mythic = Color3.fromRGB(255, 75, 110),
        Divine = Color3.fromRGB(255, 235, 115),
        Cosmic = Color3.fromRGB(85, 240, 255),
        Spectral = Color3.fromRGB(165, 255, 225),
        Primordial = Color3.fromRGB(255, 95, 215),
        Exclusive = Color3.fromRGB(255, 130, 65),
    }

    local function getModalParent()
        if type(gethui) == "function" then
            local ok, res = pcall(gethui)
            if ok and res then return res end
        end
        local core = game:GetService("CoreGui")
        local okCore = pcall(function() return core.Name end)
        if okCore then return core end
        return LocalPlayer:FindFirstChild("PlayerGui")
    end

    local dropGui = Instance.new("ScreenGui")
    dropGui.Name = "TAD_DropModal"
    dropGui.ResetOnSpawn = false
    dropGui.IgnoreGuiInset = true
    dropGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

    local dropCard = Instance.new("Frame")
    dropCard.Size = UDim2.new(0, 340, 0, 74)
    dropCard.Position = UDim2.new(0.5, -170, 0, 18)
    dropCard.BackgroundColor3 = Color3.fromRGB(17, 20, 28)
    dropCard.BackgroundTransparency = 0.06
    dropCard.BorderSizePixel = 0
    dropCard.Visible = false
    dropCard.Parent = dropGui

    local dropCorner = Instance.new("UICorner")
    dropCorner.CornerRadius = UDim.new(0, 10)
    dropCorner.Parent = dropCard

    local dropStroke = Instance.new("UIStroke")
    dropStroke.Thickness = 1.5
    dropStroke.Color = Color3.fromRGB(70, 155, 255)
    dropStroke.Parent = dropCard

    local dropAccent = Instance.new("Frame")
    dropAccent.Size = UDim2.new(0, 5, 1, -16)
    dropAccent.Position = UDim2.new(0, 8, 0, 8)
    dropAccent.BackgroundColor3 = Color3.fromRGB(70, 155, 255)
    dropAccent.BorderSizePixel = 0
    dropAccent.Parent = dropCard
    local accentCorner = Instance.new("UICorner")
    accentCorner.CornerRadius = UDim.new(0, 4)
    accentCorner.Parent = dropAccent

    local dropHeader = Instance.new("TextLabel")
    dropHeader.Size = UDim2.new(1, -28, 0, 16)
    dropHeader.Position = UDim2.new(0, 20, 0, 8)
    dropHeader.BackgroundTransparency = 1
    dropHeader.Font = Enum.Font.GothamBold
    dropHeader.Text = "NEW UNIT OBTAINED"
    dropHeader.TextColor3 = Color3.fromRGB(150, 160, 180)
    dropHeader.TextSize = 11
    dropHeader.TextXAlignment = Enum.TextXAlignment.Left
    dropHeader.Parent = dropCard

    local dropTitle = Instance.new("TextLabel")
    dropTitle.Size = UDim2.new(1, -28, 0, 22)
    dropTitle.Position = UDim2.new(0, 20, 0, 25)
    dropTitle.BackgroundTransparency = 1
    dropTitle.Font = Enum.Font.GothamBold
    dropTitle.Text = ""
    dropTitle.TextColor3 = Color3.fromRGB(240, 244, 255)
    dropTitle.TextSize = 15
    dropTitle.TextXAlignment = Enum.TextXAlignment.Left
    dropTitle.TextTruncate = Enum.TextTruncate.AtEnd
    dropTitle.Parent = dropCard

    local dropSub = Instance.new("TextLabel")
    dropSub.Size = UDim2.new(1, -28, 0, 18)
    dropSub.Position = UDim2.new(0, 20, 0, 48)
    dropSub.BackgroundTransparency = 1
    dropSub.Font = Enum.Font.GothamMedium
    dropSub.Text = ""
    dropSub.TextColor3 = Color3.fromRGB(185, 200, 220)
    dropSub.TextSize = 12
    dropSub.TextXAlignment = Enum.TextXAlignment.Left
    dropSub.TextTruncate = Enum.TextTruncate.AtEnd
    dropSub.Parent = dropCard

    dropGui.Parent = getModalParent()

    local modalGen = 0
    local function showDropModal(unitFolder)
        if not unitFolder or ctx.isUnloaded() then return end
        task.wait(0.08)
        if not unitFolder.Parent or ctx.isUnloaded() then return end

        local displayName = unitFolder:GetAttribute("DisplayName") or unitFolder:GetAttribute("ModelName") or unitFolder.Name
        local rarity = unitFolder:GetAttribute("Rarity") or "Common"
        local mutation = unitFolder:GetAttribute("Mutation") or ""
        local income = unitFolder:GetAttribute("IncomePerSecond") or 0
        local weight = unitFolder:GetAttribute("WeightKg") or 0
        local sellPrice = unitFolder:GetAttribute("SellPrice") or 0

        local mutPrefix = (#tostring(mutation) > 0 and mutation ~= "None") and ("[" .. tostring(mutation) .. "] ") or ""
        local titleStr = string.format("[%s] %s%s", tostring(rarity), mutPrefix, tostring(displayName))
        local subStr = string.format("+$%s/s  •  %.2f kg  •  Sell: $%s", tostring(income), tonumber(weight) or 0, tostring(sellPrice))

        log("DROP", titleStr .. " | " .. subStr)
        if not state.ShowDropModal then return end

        local col = RARITY_COLORS[tostring(rarity)] or Color3.fromRGB(70, 155, 255)
        dropStroke.Color = col
        dropAccent.BackgroundColor3 = col
        dropHeader.TextColor3 = col
        dropTitle.Text = titleStr
        dropSub.Text = subStr
        dropCard.Visible = true

        modalGen += 1
        local myGen = modalGen
        task.delay(3.5, function()
            if modalGen == myGen and not ctx.isUnloaded() then
                dropCard.Visible = false
            end
        end)
    end

    local unitAddedConn = nil
    local unitsFolderRef = LocalPlayer:FindFirstChild("Units")
    if unitsFolderRef then
        unitAddedConn = unitsFolderRef.ChildAdded:Connect(function(child)
            task.spawn(showDropModal, child)
        end)
    end

    ctx.registerCleanup(function()
        for k in pairs(state) do state[k] = false end
        pcall(setSilentThrow, false)
        if throwConn then throwConn:Disconnect() end
        if trainConn then trainConn:Disconnect() end
        if unitAddedConn then unitAddedConn:Disconnect() end
        pcall(function() dropGui:Destroy() end)
    end)
end
