-- c:\Users\Earl\OneDrive\Documents\agjb\zombie_defense_suite.lua
-- Target: PlaceId 139613881315988 (GameId 10774948213)
-- Runtime: Luau (Roblox Client)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

-- Remotes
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

-- Config State
local Config = {
	AutoKill = false,
	MultiTarget = true,      -- cycles through all alive zombies rapidly
	TargetMode = "Nearest",  -- "Nearest" | "LowestHP"
	FireDelay = 0.085,       -- ~11.7 shots/sec (matches AK47 cadence)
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
	RequeueMode = "Normal",  -- "Normal" | "Endless"
	Unloaded = false,
}

-- Helpers
local function getCharacter()
	local char = LocalPlayer.Character
	if not char then return nil, nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	return char, hrp
end

local function getEquippedTool()
	local char = LocalPlayer.Character
	if not char then return nil end
	local tool = char:FindFirstChildOfClass("Tool")
	if tool then return tool end
	-- Auto-equip first tool in Backpack if none equipped
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	if bp then
		local first = bp:FindFirstChildOfClass("Tool")
		if first then
			local hum = char:FindFirstChildOfClass("Humanoid")
			if hum then
				pcall(function() hum:EquipTool(first) end)
			end
			return first
		end
	end
	return nil
end

local function getAliveZombies()
	local folder = Workspace:FindFirstChild("Zombies")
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
	local best = zombies[1]
	local bestScore = math.huge
	for _, z in ipairs(zombies) do
		local dist = (z.part.Position - originPos).Magnitude
		local score = (Config.TargetMode == "LowestHP") and z.hum.Health or dist
		if score < bestScore then
			bestScore = score
			best = z
		end
	end
	return best
end

local function triggerWarGong()
	for _, child in ipairs(Workspace:GetChildren()) do
		if child:IsA("Folder") and string.sub(child.Name, 1, 4) == "Welt" then
			local gong = child:FindFirstChild("WellenGong")
			if gong then
				local prompt = gong:FindFirstChild("Schlagen", true)
				if prompt and prompt:IsA("ProximityPrompt") and prompt.Enabled then
					if typeof(fireproximityprompt) == "function" then
						pcall(fireproximityprompt, prompt)
					end
				end
			end
		end
	end
end

local function runLobbyClaims()
	-- Starter Chest
	if StarterKisteRemotes then
		local abholen = StarterKisteRemotes:FindFirstChild("Abholen")
		if abholen and abholen:IsA("RemoteFunction") then
			pcall(function() abholen:InvokeServer() end)
		end
	end
	-- Lucky Wheel Free Spin
	if GluecksradRemotes then
		local status = GluecksradRemotes:FindFirstChild("Status")
		local drehen = GluecksradRemotes:FindFirstChild("Drehen")
		if status and drehen and status:IsA("RemoteFunction") and drehen:IsA("RemoteFunction") then
			local ok, info = pcall(function() return status:InvokeServer() end)
			if ok and type(info) == "table" and info.Frei then
				pcall(function() drehen:InvokeServer() end)
			end
		end
	end
	-- Bounties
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

-- Core Loops
local lastShot = 0
local lastReload = 0
local lastDodge = 0
local lastGong = 0
local lastLobby = 0
local cycleIdx = 1

local heartbeatConn = RunService.Heartbeat:Connect(function()
	if Config.Unloaded then return end
	local now = os.clock()
	local _, hrp = getCharacter()
	if not hrp then return end

	local zombies = getAliveZombies()

	-- Safe Hover above map/target
	if Config.SafeHover and #zombies > 0 then
		local t = pickTarget(zombies, hrp.Position)
		if t then
			local hoverPos = t.part.Position + Vector3.new(0, Config.HoverHeight, 0)
			hrp.CFrame = CFrame.new(hoverPos, t.part.Position)
			hrp.AssemblyLinearVelocity = Vector3.zero
		end
	end

	-- Auto Dodge Roll
	if Config.AutoDodge and RolleRemote and (now - lastDodge) >= 1.2 then
		for _, z in ipairs(zombies) do
			if (z.part.Position - hrp.Position).Magnitude <= Config.DodgeRadius then
				lastDodge = now
				pcall(function() RolleRemote:FireServer() end)
				break
			end
		end
	end

	-- Auto Kill (Silent Shoot)
	if Config.AutoKill and #zombies > 0 and (now - lastShot) >= Config.FireDelay then
		local tool = getEquippedTool()
		if tool then
			lastShot = now
			local target
			if Config.MultiTarget then
				cycleIdx = (cycleIdx % #zombies) + 1
				target = zombies[cycleIdx]
			else
				target = pickTarget(zombies, hrp.Position)
			end
			if target and target.hum.Health > 0 then
				local origin = hrp.Position + Vector3.new(0, 1.5, 0)
				local aimCF = CFrame.lookAt(origin, target.part.Position)
				local hitTable = { ["1"] = target.hum }
				pcall(function()
					ShootRemote:FireServer(workspace:GetServerTimeNow(), tool, aimCF, hitTable, false)
				end)
			end
		end
	end

	-- Auto Reload
	if Config.AutoReload and Config.AutoKill and (now - lastReload) >= Config.ReloadInterval then
		local tool = getEquippedTool()
		if tool then
			lastReload = now
			pcall(function() ReloadRemote:FireServer(tool) end)
		end
	end

	-- Auto War Gong
	if Config.AutoGong and (now - lastGong) >= 1.5 then
		lastGong = now
		triggerWarGong()
	end

	-- Lobby Claims & Rune Merge
	if (now - lastLobby) >= 6.0 then
		lastLobby = now
		if Config.AutoLobbyClaim then
			task.spawn(runLobbyClaims)
		end
		if Config.AutoRuneMerge and WeaponsRemotes then
			local mergeAll = WeaponsRemotes:FindFirstChild("RuneMergeAll")
			if mergeAll and mergeAll:IsA("RemoteFunction") then
				task.spawn(function() pcall(function() mergeAll:InvokeServer() end) end)
			end
		end
		if Config.AutoRequeue and PlayMenue and Workspace:FindFirstChild("Lobby") then
			local aktion = PlayMenue:FindFirstChild("Aktion")
			if aktion and aktion:IsA("RemoteEvent") then
				task.spawn(function()
					pcall(function() aktion:FireServer(Config.RequeueMode) end)
					task.wait(0.4)
					pcall(function() aktion:FireServer("Start") end)
				end)
			end
		end
	end
end)

-- Minimal Draggable UI
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local oldGui = PlayerGui:FindFirstChild("ZombieDefenseSuiteUI")
if oldGui then oldGui:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "ZombieDefenseSuiteUI"
gui.ResetOnSpawn = false
gui.Parent = PlayerGui

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(250, 390)
frame.Position = UDim2.new(0, 20, 0.5, -195)
frame.BackgroundColor3 = Color3.fromRGB(14, 17, 23)
frame.BorderSizePixel = 0
frame.Active = true
frame.Draggable = true
frame.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = frame

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(38, 46, 64)
stroke.Thickness = 1
stroke.Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -16, 0, 32)
title.Position = UDim2.fromOffset(10, 4)
title.BackgroundTransparency = 1
title.Text = "Zombie Defense Suite  [RShift]"
title.TextColor3 = Color3.fromRGB(230, 234, 242)
title.TextXAlignment = Enum.TextXAlignment.Left
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.Parent = frame

local listContainer = Instance.new("Frame")
listContainer.Size = UDim2.new(1, -16, 1, -46)
listContainer.Position = UDim2.fromOffset(8, 38)
listContainer.BackgroundTransparency = 1
listContainer.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.Parent = listContainer

local function addToggle(labelText, key)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 28)
	btn.BackgroundColor3 = Config[key] and Color3.fromRGB(67, 56, 202) or Color3.fromRGB(24, 29, 40)
	btn.TextColor3 = Color3.fromRGB(235, 238, 245)
	btn.Font = Enum.Font.GothamMedium
	btn.TextSize = 12
	btn.Text = labelText .. ": " .. (Config[key] and "ON" or "OFF")
	btn.AutoButtonColor = false
	btn.Parent = listContainer

	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = btn

	btn.MouseButton1Click:Connect(function()
		Config[key] = not Config[key]
		btn.BackgroundColor3 = Config[key] and Color3.fromRGB(67, 56, 202) or Color3.fromRGB(24, 29, 40)
		btn.Text = labelText .. ": " .. (Config[key] and "ON" or "OFF")
	end)
end

local function addAction(labelText, callback)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 28)
	btn.BackgroundColor3 = Color3.fromRGB(30, 36, 50)
	btn.TextColor3 = Color3.fromRGB(190, 205, 235)
	btn.Font = Enum.Font.GothamMedium
	btn.TextSize = 12
	btn.Text = labelText
	btn.Parent = listContainer

	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = btn

	btn.MouseButton1Click:Connect(callback)
end

addToggle("Auto-Kill (Silent Shoot)", "AutoKill")
addToggle("Multi-Target Cycle", "MultiTarget")
addToggle("Auto-Reload", "AutoReload")
addToggle("Auto-War Gong", "AutoGong")
addToggle("Safe Hover Kite", "SafeHover")
addToggle("Auto-Dodge Roll", "AutoDodge")
addToggle("Lobby Auto-Claim", "AutoLobbyClaim")
addToggle("Auto Rune Merge", "AutoRuneMerge")
addToggle("Auto Requeue", "AutoRequeue")

addAction("Upgrade Castle (BurgLevelUp)", function()
	if WeaponsRemotes then
		local upg = WeaponsRemotes:FindFirstChild("BurgLevelUp")
		if upg and upg:IsA("RemoteFunction") then
			pcall(function() upg:InvokeServer() end)
		end
	end
end)

addAction("Unload Suite", function()
	Config.Unloaded = true
	if heartbeatConn then heartbeatConn:Disconnect() end
	gui:Destroy()
end)

UserInputService.InputBegan:Connect(function(input, gp)
	if not gp and input.KeyCode == Enum.KeyCode.RightShift and gui.Parent then
		frame.Visible = not frame.Visible
	end
end)
