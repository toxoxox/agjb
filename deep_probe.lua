-- c:\Users\Earl\OneDrive\Documents\agjb\deep_probe.lua
-- Phase 1 deep probe: static dump (LocalPlayer, Plots, Shared modules, PlayerData) + live OnClientEvent capture.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local startTime = os.clock()

-- Safe re-execution: disconnect previous probe connections
if type(_G._probeConns) == "table" then
	for _, conn in ipairs(_G._probeConns) do
		pcall(function()
			conn:Disconnect()
		end)
	end
end
_G._probeConns = {}

-- Output buffer
local lines = {}
local function log(msg)
	local s = tostring(msg)
	table.insert(lines, s)
	print(s)
end

local function copyOut()
	local text = table.concat(lines, "\n")
	if type(setclipboard) == "function" then
		pcall(setclipboard, text)
	end
end
_G.copyProbe = copyOut

-- Compact serializer (max depth 3, max 25 entries per table)
local function ser(v, depth)
	depth = depth or 0
	local t = typeof(v)
	if t == "nil" then
		return "nil"
	elseif t == "boolean" or t == "number" then
		return tostring(v)
	elseif t == "string" then
		return string.format("%q", v)
	elseif t == "Vector3" then
		return string.format("Vector3(%.2f, %.2f, %.2f)", v.X, v.Y, v.Z)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CFrame(%.2f, %.2f, %.2f)", p.X, p.Y, p.Z)
	elseif t == "Instance" then
		return "<Instance:" .. v:GetFullName() .. ">"
	elseif t == "function" then
		return "<fn>"
	elseif t == "table" then
		if depth >= 3 then
			return "{...}"
		end
		local parts = {}
		local count = 0
		for k, val in pairs(v) do
			count += 1
			if count > 25 then
				table.insert(parts, "...")
				break
			end
			local ks = type(k) == "string" and k or ("[" .. ser(k, depth + 1) .. "]")
			table.insert(parts, ks .. " = " .. ser(val, depth + 1))
		end
		return "{ " .. table.concat(parts, ", ") .. " }"
	else
		return "<" .. t .. ":" .. tostring(v) .. ">"
	end
end

local function serList(...)
	local n = select("#", ...)
	if n == 0 then
		return "(no args)"
	end
	local parts = {}
	for i = 1, n do
		table.insert(parts, ser(select(i, ...), 0))
	end
	return table.concat(parts, ", ")
end

-- =========================================================
-- SECTION 1: LocalPlayer & Plot Ownership
-- =========================================================
log("=== SECTION 1: LOCALPLAYER & PLOT OWNERSHIP ===")
log("LocalPlayer: " .. LocalPlayer.Name .. " (UserId=" .. tostring(LocalPlayer.UserId) .. ")")
log("LocalPlayer Attributes: " .. ser(LocalPlayer:GetAttributes(), 0))

log("-- LocalPlayer Children --")
for _, child in ipairs(LocalPlayer:GetChildren()) do
	log("  " .. child.Name .. " [" .. child.ClassName .. "]")
	if child:IsA("Folder") or child:IsA("Configuration") then
		for _, sub in ipairs(child:GetChildren()) do
			local valStr = ""
			if sub:IsA("ValueBase") then
				valStr = " = " .. ser(sub.Value, 0)
			end
			log("    " .. sub.Name .. " [" .. sub.ClassName .. "]" .. valStr)
		end
	end
end

local myPlot = nil
log("-- Plots (Plot1..Plot5) --")
for i = 1, 5 do
	local plotName = "Plot" .. i
	local plot = Workspace:FindFirstChild(plotName)
	if plot then
		local attrs = plot:GetAttributes()
		log("  " .. plotName .. " Attrs: " .. ser(attrs, 0))
		for _, val in pairs(attrs) do
			if val == LocalPlayer.Name or val == LocalPlayer.UserId then
				myPlot = plot
			end
		end
	else
		log("  " .. plotName .. ": <missing>")
	end
end

local inspectPlot = myPlot or Workspace:FindFirstChild("Plot3")
log("Detected myPlot: " .. (myPlot and myPlot.Name or "NONE (fallback to Plot3)"))
if inspectPlot then
	log("-- Children of " .. inspectPlot.Name .. " --")
	for _, child in ipairs(inspectPlot:GetChildren()) do
		log("  " .. child.Name .. " [" .. child.ClassName .. "] Attrs=" .. ser(child:GetAttributes(), 0))
	end
end

-- =========================================================
-- SECTION 2: ReplicatedStorage.Shared Modules
-- =========================================================
log("")
log("=== SECTION 2: REPLICATEDSTORAGE.SHARED MODULES ===")
local Shared = ReplicatedStorage:FindFirstChild("Shared")
local moduleNames = {
	"Config",
	"DiceCatalog",
	"TrainingProgress",
	"TrainingUpgrade",
	"PenUpgrade",
	"FreeRewardConfig",
	"PlotBounds",
	"UnitPlacement",
}

if Shared then
	for _, modName in ipairs(moduleNames) do
		local modInst = Shared:FindFirstChild(modName)
		if modInst and modInst:IsA("ModuleScript") then
			local ok, mod = pcall(require, modInst)
			if ok then
				if modName == "DiceCatalog" and type(mod) == "table" and type(mod.entries) == "function" then
					local eOk, entriesRes = pcall(mod.entries)
					log("[Shared." .. modName .. ".entries()] " .. (eOk and ser(entriesRes, 0) or ("ERR: " .. tostring(entriesRes))))
				elseif modName == "PlotBounds" and type(mod) == "table" and type(mod.read) == "function" and inspectPlot then
					local rOk, boundsRes = pcall(mod.read, inspectPlot)
					log("[Shared." .. modName .. ".read(" .. inspectPlot.Name .. ")] " .. (rOk and ser(boundsRes, 0) or ("ERR: " .. tostring(boundsRes))))
					log("[Shared." .. modName .. "] " .. ser(mod, 0))
				else
					log("[Shared." .. modName .. "] " .. ser(mod, 0))
				end
			else
				log("[Shared." .. modName .. "] REQUIRE ERR: " .. tostring(mod))
			end
		else
			log("[Shared." .. modName .. "] <not found>")
		end
	end
else
	log("ReplicatedStorage.Shared <not found>")
end

-- =========================================================
-- SECTION 3: PlayerData / Inventory Discovery
-- =========================================================
log("")
log("=== SECTION 3: PLAYERDATA / INVENTORY DISCOVERY ===")

local function scanContainer(root, label)
	for _, desc in ipairs(root:GetDescendants()) do
		local lower = string.lower(desc.Name)
		if string.find(lower, "playerdata") or string.find(lower, "units") or string.find(lower, "inventory") then
			log("  [" .. label .. "] " .. desc:GetFullName() .. " [" .. desc.ClassName .. "] Attrs=" .. ser(desc:GetAttributes(), 0))
			local children = desc:GetChildren()
			if #children > 0 then
				local limit = math.min(#children, 5)
				for i = 1, limit do
					local c = children[i]
					local extra = c:IsA("ValueBase") and (" = " .. ser(c.Value, 0)) or (" Attrs=" .. ser(c:GetAttributes(), 0))
					log("    sample[" .. i .. "]: " .. c.Name .. " [" .. c.ClassName .. "]" .. extra)
				end
				if #children > 5 then
					log("    ... (" .. tostring(#children) .. " total children)")
				end
			end
		end
	end
end

scanContainer(ReplicatedStorage, "RS")
scanContainer(LocalPlayer, "LP")

-- Check PlayerHudData
local ps = LocalPlayer:FindFirstChild("PlayerScripts")
local clientFolder = ps and ps:FindFirstChild("Client")
local hudDataMod = clientFolder and clientFolder:FindFirstChild("PlayerHudData")
if hudDataMod and hudDataMod:IsA("ModuleScript") then
	local ok, hudData = pcall(require, hudDataMod)
	log("[Client.PlayerHudData] " .. (ok and ser(hudData, 0) or ("ERR: " .. tostring(hudData))))
else
	log("[Client.PlayerHudData] <not found>")
end

-- Check PlayerGui ScreenGuis
local pgui = LocalPlayer:FindFirstChild("PlayerGui")
if pgui then
	local guiNames = {}
	for _, g in ipairs(pgui:GetChildren()) do
		if g:IsA("ScreenGui") then
			table.insert(guiNames, g.Name .. "(Enabled=" .. tostring(g.Enabled) .. ")")
		end
	end
	log("PlayerGui ScreenGuis: " .. table.concat(guiNames, ", "))
end

-- =========================================================
-- SECTION 4: Live OnClientEvent Capture
-- =========================================================
log("")
log("=== SECTION 4: LIVE ONCLIENTEVENT CAPTURE ===")
local remoteNames = {
	"ThrowEvent",
	"TrainingEvent",
	"PlayerDataEvent",
	"AutoThrowEvent",
	"UnitBackpackEvent",
	"UnitSellEvent",
	"PenUpgradeEvent",
	"TrainingUpgradeEvent",
}

for _, rName in ipairs(remoteNames) do
	local rem = ReplicatedStorage:FindFirstChild(rName)
	if rem and rem:IsA("RemoteEvent") then
		local conn = rem.OnClientEvent:Connect(function(...)
			local dt = os.clock() - startTime
			log(string.format("[EVENT +%.2fs] %s: %s", dt, rName, serList(...)))
			copyOut()
		end)
		table.insert(_G._probeConns, conn)
		log("Hooked OnClientEvent: " .. rName)
	else
		log("Missing RemoteEvent: " .. rName)
	end
end

copyOut()
log("")
log(">>> STATIC DUMP COMPLETE & COPIED TO CLIPBOARD <<<")
log(">>> Do 1 Throw + 1 Train in-game, then paste your clipboard output back! (You can also call _G.copyProbe() anytime) <<<")
