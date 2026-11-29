-- c:\Users\Earl\OneDrive\Documents\agjb\db_bridge.lua
-- Reusable HTTP Bridge for sending recon dumps & remote captures to local recon_db_server.py (127.0.0.1:8765)
-- Usage:
--   1. Start `python recon_db_server.py` on Windows.
--   2. Execute this script in-game (or paste into autoexec) to expose `getgenv().ReconDB`.
--   3. Call `ReconDB.Send("my_script", "dump", text)` or `ReconDB.PushBatch(remotesTable)`.

local HttpService = game:GetService("HttpService")
local requestFn = request or http_request or (syn and syn.request) or (http and http.request)

local ENDPOINT = "http://127.0.0.1:8765/ingest"

local ReconDB = {}

function ReconDB.Send(source, kind, payload)
    if type(requestFn) ~= "function" then
        warn("[ReconDB] No HTTP request function available on this executor")
        return false, "no request function"
    end
    local body = HttpService:JSONEncode({
        source = tostring(source or "client"),
        kind = tostring(kind or "dump"),
        place_id = game.PlaceId,
        job_id = game.JobId,
        payload = payload,
    })
    local ok, res = pcall(requestFn, {
        Url = ENDPOINT,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
    return ok, res
end

function ReconDB.PushRemoteBatch(source, remoteEntries)
    if type(requestFn) ~= "function" then
        return false, "no request function"
    end
    local body = HttpService:JSONEncode({
        source = tostring(source or "remote_spy"),
        kind = "remote_batch",
        place_id = game.PlaceId,
        job_id = game.JobId,
        remotes = remoteEntries,
        payload = string.format("Batch of %d remote calls", #remoteEntries),
    })
    local ok, res = pcall(requestFn, {
        Url = ENDPOINT,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = body,
    })
    return ok, res
end

if getgenv then
    getgenv().ReconDB = ReconDB
end

-- Ping server on load to verify connection
local ok, res = ReconDB.Send("db_bridge", "heartbeat", "Connected from PlaceId=" .. tostring(game.PlaceId))
if ok then
    print("[ReconDB] Bridge active -> " .. ENDPOINT)
else
    warn("[ReconDB] Could not reach " .. ENDPOINT .. " (is recon_db_server.py running?)")
end

return ReconDB
