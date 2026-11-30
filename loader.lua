-- c:\Users\Earl\OneDrive\Documents\agjb\loader.lua
-- Universal Auto-Updating GitHub Loader (toxoxox/agjb @ main)
-- Usage in Medium:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/loader.lua?t=" .. os.time()))()
-- Optional override before executing:
--   getgenv().AGJB_FORCE_SCRIPT = "auto_recon.lua"

local BASE_URL = "https://raw.githubusercontent.com/toxoxox/agjb/main/"

-- Map PlaceId -> script filename in repo
local PLACE_MAP = {
    -- Add PlaceIds here as you build scripts for new games:
    -- [1234567890] = "game_suite.lua",
}

-- Map GameId (UniverseId) -> script filename (fallback if PlaceId isn't listed)
local GAME_MAP = {
    -- [987654321] = "game_suite.lua",
}

local DEFAULT_SCRIPT = "auto_recon.lua"

local forceScript = getgenv and getgenv().AGJB_FORCE_SCRIPT
local targetScript = forceScript
    or PLACE_MAP[game.PlaceId]
    or GAME_MAP[game.GameId]
    or DEFAULT_SCRIPT

local url = string.format("%s%s?t=%d", BASE_URL, targetScript, os.time())
print(string.format("[AGJB Loader] PlaceId=%d | GameId=%d -> loading %s", game.PlaceId, game.GameId, targetScript))

local okGet, src = pcall(function()
    return game:HttpGet(url)
end)
if not okGet or type(src) ~= "string" or #src == 0 then
    warn("[AGJB Loader] Failed to fetch:", url, tostring(src))
    return
end

local fn, err = loadstring(src)
if not fn then
    warn("[AGJB Loader] Compile error in " .. targetScript .. ":", tostring(err))
    return
end

fn()
