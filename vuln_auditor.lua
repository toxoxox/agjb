-- c:\Users\Earl\OneDrive\Documents\agjb\vuln_auditor.lua
-- Automated Remote & Client-Server Validation Auditor
-- Usage: Run in-game. Scans GC function constants for hidden remote actions, inspects GetData/UnitConfig,
--        and probes UpgradeAction/TutorialAction/ReviveAction boundaries. Copies full report to clipboard.

local setclipboard = setclipboard or toclipboard or function() end
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local out = {}
local function add(line)
    table.insert(out, tostring(line))
end

local function dumpSimple(val, depth)
    depth = depth or 0
    if type(val) ~= "table" or depth > 3 then
        return tostring(val)
    end
    local parts = {}
    local count = 0
    for k, v in pairs(val) do
        count += 1
        if count > 12 then
            table.insert(parts, "...")
            break
        end
        table.insert(parts, tostring(k) .. "=" .. dumpSimple(v, depth + 1))
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

-- 1. Scan GC functions for all string constants near Remote calls
add("=== 1. GC REMOTE ACTION SIGNATURES ===")
local interestingRemoteNames = {
    Combat = true, UpgradeAction = true, UnitAction = true,
    RoundAction = true, ReviveAction = true, TutorialAction = true,
    SettingsAction = true, Showcase = true, GetData = true,
}
if type(getgc) == "function" and debug and type(debug.getconstants) == "function" then
    local seen = {}
    for _, fn in ipairs(getgc(false)) do
        if type(fn) == "function" and islclosure and islclosure(fn) then
            local ok, consts = pcall(debug.getconstants, fn)
            if ok and type(consts) == "table" then
                local matchedRemote = nil
                local strConsts = {}
                for _, c in ipairs(consts) do
                    if type(c) == "string" then
                        if interestingRemoteNames[c] then
                            matchedRemote = c
                        elseif #c > 1 and #c < 36 then
                            table.insert(strConsts, c)
                        end
                    end
                end
                if matchedRemote and #strConsts > 0 then
                    local info = debug.getinfo and debug.getinfo(fn)
                    local src = info and info.short_src or "?"
                    local sig = matchedRemote .. "|" .. src .. "|" .. table.concat(strConsts, ",")
                    if not seen[sig] then
                        seen[sig] = true
                        add(string.format("- [%s] (%s): %s", matchedRemote, src, table.concat(strConsts, ", ")))
                    end
                end
            end
        end
    end
else
    add("- getgc / debug.getconstants unavailable on this executor")
end

-- 2. GetData & UnitConfig / ClassInfo dump
add("\n=== 2. GETDATA SNAPSHOT ===")
local getData = Remotes:FindFirstChild("GetData")
if getData and getData:IsA("RemoteFunction") then
    local ok, data = pcall(function() return getData:InvokeServer() end)
    add("GetData:InvokeServer() ok=" .. tostring(ok) .. " -> " .. dumpSimple(data, 0))
end

add("\n=== 3. UNITCONFIG & TUTORIALINFO ===")
local unitCfg = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("UnitConfig")
if unitCfg then
    local ok, mod = pcall(require, unitCfg)
    if ok and type(mod) == "table" then
        add("UnitConfig: " .. dumpSimple(mod, 0))
    end
end
local tutCfg = ReplicatedStorage:FindFirstChild("GameInfo") and ReplicatedStorage.GameInfo:FindFirstChild("TutorialInfo")
if tutCfg then
    local ok, mod = pcall(require, tutCfg)
    if ok and type(mod) == "table" then
        add("TutorialInfo: " .. dumpSimple(mod, 0))
    end
end

-- 3. Boundary Probes (non-destructive)
add("\n=== 4. VALIDATION PROBES ===")
local function safeInvokeWithTimeout(rf, timeout, ...)
    local args = table.pack(...)
    local done, ok, res = false, false, nil
    local co = task.spawn(function()
        ok, res = pcall(function()
            return rf:InvokeServer(table.unpack(args, 1, args.n))
        end)
        done = true
    end)
    local deadline = os.clock() + (timeout or 1.0)
    while not done and os.clock() < deadline do
        task.wait()
    end
    if not done then
        pcall(task.cancel, co)
        return false, "<timed out>"
    end
    return ok, res
end

local upgradeRF = Remotes:FindFirstChild("UpgradeAction")
if upgradeRF then
    -- Probe Pick without Buy
    local okPick, resPick = safeInvokeWithTimeout(upgradeRF, 1.0, "Pick", "Executioner")
    add(string.format("UpgradeAction('Pick', 'Executioner') without Buy -> ok=%s, res=%s", tostring(okPick), dumpSimple(resPick, 0)))
end

local reviveRF = Remotes:FindFirstChild("ReviveAction")
if reviveRF then
    local okRev, resRev = safeInvokeWithTimeout(reviveRF, 1.0, "Revive")
    add(string.format("ReviveAction('Revive') while alive -> ok=%s, res=%s", tostring(okRev), dumpSimple(resRev, 0)))
end

local unitRF = Remotes:FindFirstChild("UnitAction")
if unitRF then
    local okUnit, resUnit = safeInvokeWithTimeout(unitRF, 1.0, "List")
    add(string.format("UnitAction('List') -> ok=%s, res=%s", tostring(okUnit), dumpSimple(resUnit, 0)))
end

local result = table.concat(out, "\n")
setclipboard(result)
print("[vuln_auditor] Copied " .. tostring(#result) .. " bytes to clipboard.")

-- Also push to local recon_db_server.py if running
local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
if type(reqFn) == "function" then
    local HttpService = game:GetService("HttpService")
    pcall(reqFn, {
        Url = "http://127.0.0.1:8765/ingest",
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode({
            source = "vuln_auditor",
            kind = "audit_report",
            place_id = game.PlaceId,
            job_id = game.JobId,
            payload = result,
        }),
    })
end
