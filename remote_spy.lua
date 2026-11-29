-- c:\Users\Earl\OneDrive\Documents\agjb\remote_spy.lua
-- Roblox Client Luau RemoteSpy (Executor / Windows x64)
-- Usage:
--   1. Execute this script in your executor after joining a game.
--   2. A draggable "RemoteSpy" window appears (press RightShift to hide/show).
--   3. Perform actions in-game to capture FireServer / InvokeServer calls.
--   4. Click any entry on the left to inspect arguments and replay code on the right.
--   5. Use "Copy Code", "Run Again", "Block Remote", "Ignore Remote", "Pause", or "Unload".

local cloneref = cloneref or function(inst) return inst end
local newcclosure = newcclosure or function(fn) return fn end
local checkcaller = checkcaller or function() return false end
local setclipboard = setclipboard or toclipboard or function() end

local Players = cloneref(game:GetService("Players"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local CoreGui = cloneref(game:GetService("CoreGui"))

local function getUiParent()
    if type(gethui) == "function" then
        local ok, res = pcall(gethui)
        if ok and res then
            return res
        end
    end
    local okCore = pcall(function() return CoreGui.Name end)
    if okCore then
        return CoreGui
    end
    return Players.LocalPlayer:WaitForChild("PlayerGui")
end

-- Prevent duplicate instances on re-execution
if getgenv and getgenv()._RemoteSpyUnload then
    pcall(getgenv()._RemoteSpyUnload)
end

-- State
local paused = false
local unloaded = false
local maxLogs = 200
local logs = {}
local pendingQueue = {}
local blockedRemotes = {}
local ignoredRemotes = {}
local selectedLog = nil

-- Serialization helpers
local function getInstancePath(inst)
    if typeof(inst) ~= "Instance" then
        return tostring(inst)
    end
    if inst == game then
        return "game"
    end
    local parts = {}
    local cur = inst
    while cur and cur ~= game do
        local name = cur.Name
        if cur.Parent == game then
            table.insert(parts, 1, string.format('game:GetService("%s")', cur.ClassName))
        elseif name:match("^[%a_][%w_]*$") then
            table.insert(parts, 1, "." .. name)
        else
            table.insert(parts, 1, string.format("[%q]", name))
        end
        cur = cur.Parent
    end
    if #parts == 0 then
        return "nil --[[" .. inst.Name .. "]]"
    end
    return table.concat(parts, "")
end

local function serializeValue(val, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if depth > 4 then
        return '"<max depth>"'
    end

    local t = typeof(val)
    if t == "nil" then
        return "nil"
    elseif t == "boolean" or t == "number" then
        return tostring(val)
    elseif t == "string" then
        return string.format("%q", val)
    elseif t == "Instance" then
        return getInstancePath(val)
    elseif t == "Vector3" then
        return string.format("Vector3.new(%s, %s, %s)", val.X, val.Y, val.Z)
    elseif t == "Vector2" then
        return string.format("Vector2.new(%s, %s)", val.X, val.Y)
    elseif t == "CFrame" then
        return string.format("CFrame.new(%s)", table.concat({val:GetComponents()}, ", "))
    elseif t == "Color3" then
        return string.format("Color3.fromRGB(%d, %d, %d)", math.floor(val.R * 255 + 0.5), math.floor(val.G * 255 + 0.5), math.floor(val.B * 255 + 0.5))
    elseif t == "UDim2" then
        return string.format("UDim2.new(%s, %s, %s, %s)", val.X.Scale, val.X.Offset, val.Y.Scale, val.Y.Offset)
    elseif t == "EnumItem" then
        return tostring(val)
    elseif t == "table" then
        if seen[val] then
            return '"<cyclic table>"'
        end
        seen[val] = true
        local indent = string.rep("    ", depth + 1)
        local closeIndent = string.rep("    ", depth)
        local lines = {}
        local isArray = (#val > 0)
        if isArray then
            for _, v in ipairs(val) do
                table.insert(lines, indent .. serializeValue(v, depth + 1, seen))
            end
        else
            for k, v in pairs(val) do
                local keyStr
                if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                    keyStr = k
                else
                    keyStr = "[" .. serializeValue(k, depth + 1, seen) .. "]"
                end
                table.insert(lines, indent .. keyStr .. " = " .. serializeValue(v, depth + 1, seen))
            end
        end
        seen[val] = nil
        if #lines == 0 then
            return "{}"
        end
        return "{\n" .. table.concat(lines, ",\n") .. "\n" .. closeIndent .. "}"
    else
        return string.format("%s --[[%s]]", tostring(val), t)
    end
end

local function buildReplayCode(remote, method, args)
    local serializedArgs = {}
    for i = 1, args.n do
        table.insert(serializedArgs, serializeValue(args[i], 1, {}))
    end
    local remotePath = getInstancePath(remote)
    if #serializedArgs == 0 then
        return string.format("%s:%s()", remotePath, method)
    end
    return string.format("local args = {\n    %s\n}\n\n%s:%s(unpack(args))", table.concat(serializedArgs, ",\n    "), remotePath, method)
end

-- UI Construction
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "RSpy_" .. tostring(math.random(10000, 99999))
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local Main = Instance.new("Frame")
Main.Name = "Main"
Main.Size = UDim2.new(0, 680, 0, 400)
Main.Position = UDim2.new(0.5, -340, 0.5, -200)
Main.BackgroundColor3 = Color3.fromRGB(22, 24, 29)
Main.BorderSizePixel = 0
Main.Active = true
Main.Parent = ScreenGui

local MainCorner = Instance.new("UICorner")
MainCorner.CornerRadius = UDim.new(0, 8)
MainCorner.Parent = Main

local TopBar = Instance.new("Frame")
TopBar.Name = "TopBar"
TopBar.Size = UDim2.new(1, 0, 0, 34)
TopBar.BackgroundColor3 = Color3.fromRGB(30, 33, 40)
TopBar.BorderSizePixel = 0
TopBar.Parent = Main

local TopCorner = Instance.new("UICorner")
TopCorner.CornerRadius = UDim.new(0, 8)
TopCorner.Parent = TopBar

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(0, 220, 1, 0)
Title.Position = UDim2.new(0, 12, 0, 0)
Title.BackgroundTransparency = 1
Title.Font = Enum.Font.GothamBold
Title.Text = "RemoteSpy (RightShift)"
Title.TextColor3 = Color3.fromRGB(230, 235, 245)
Title.TextSize = 14
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local function makeTopButton(text, xOffset, color)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 68, 0, 24)
    btn.Position = UDim2.new(1, xOffset, 0.5, -12)
    btn.BackgroundColor3 = color
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.GothamSemibold
    btn.Text = text
    btn.TextColor3 = Color3.fromRGB(240, 240, 245)
    btn.TextSize = 12
    btn.Parent = TopBar
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = btn
    return btn
end

local UnloadBtn = makeTopButton("Unload", -76, Color3.fromRGB(170, 55, 55))
local ClearBtn = makeTopButton("Clear", -150, Color3.fromRGB(55, 60, 72))
local PauseBtn = makeTopButton("Pause", -224, Color3.fromRGB(55, 60, 72))
local CopyAllBtn = makeTopButton("Copy All", -298, Color3.fromRGB(48, 110, 185))

-- Left list (captured remotes)
local ListFrame = Instance.new("ScrollingFrame")
ListFrame.Size = UDim2.new(0, 240, 1, -44)
ListFrame.Position = UDim2.new(0, 8, 0, 40)
ListFrame.BackgroundColor3 = Color3.fromRGB(17, 19, 24)
ListFrame.BorderSizePixel = 0
ListFrame.ScrollBarThickness = 4
ListFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
ListFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
ListFrame.Parent = Main

local ListLayout = Instance.new("UIListLayout")
ListLayout.Padding = UDim.new(0, 4)
ListLayout.SortOrder = Enum.SortOrder.LayoutOrder
ListLayout.Parent = ListFrame

local ListPad = Instance.new("UIPadding")
ListPad.PaddingTop = UDim.new(0, 4)
ListPad.PaddingLeft = UDim.new(0, 4)
ListPad.PaddingRight = UDim.new(0, 4)
ListPad.Parent = ListFrame

-- Right panel (code viewer + action bar)
local RightPanel = Instance.new("Frame")
RightPanel.Size = UDim2.new(1, -264, 1, -44)
RightPanel.Position = UDim2.new(0, 256, 0, 40)
RightPanel.BackgroundColor3 = Color3.fromRGB(17, 19, 24)
RightPanel.BorderSizePixel = 0
RightPanel.Parent = Main

local CodeScroll = Instance.new("ScrollingFrame")
CodeScroll.Size = UDim2.new(1, -12, 1, -44)
CodeScroll.Position = UDim2.new(0, 6, 0, 6)
CodeScroll.BackgroundTransparency = 1
CodeScroll.BorderSizePixel = 0
CodeScroll.ScrollBarThickness = 4
CodeScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
CodeScroll.AutomaticCanvasSize = Enum.AutomaticSize.XY
CodeScroll.Parent = RightPanel

local CodeBox = Instance.new("TextBox")
CodeBox.Size = UDim2.new(1, 0, 1, 0)
CodeBox.AutomaticSize = Enum.AutomaticSize.XY
CodeBox.BackgroundTransparency = 1
CodeBox.ClearTextOnFocus = false
CodeBox.TextEditable = false
CodeBox.MultiLine = true
CodeBox.Font = Enum.Font.Code
CodeBox.Text = "-- Select a captured remote call on the left"
CodeBox.TextColor3 = Color3.fromRGB(205, 220, 235)
CodeBox.TextSize = 13
CodeBox.TextXAlignment = Enum.TextXAlignment.Left
CodeBox.TextYAlignment = Enum.TextYAlignment.Top
CodeBox.Parent = CodeScroll

local ActionBar = Instance.new("Frame")
ActionBar.Size = UDim2.new(1, -12, 0, 28)
ActionBar.Position = UDim2.new(0, 6, 1, -34)
ActionBar.BackgroundTransparency = 1
ActionBar.Parent = RightPanel

local function makeActionBtn(text, xPos, width, color)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, width, 1, 0)
    btn.Position = UDim2.new(0, xPos, 0, 0)
    btn.BackgroundColor3 = color
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.GothamSemibold
    btn.Text = text
    btn.TextColor3 = Color3.fromRGB(240, 240, 245)
    btn.TextSize = 12
    btn.Parent = ActionBar
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 5)
    c.Parent = btn
    return btn
end

local CopyBtn = makeActionBtn("Copy Code", 0, 96, Color3.fromRGB(48, 110, 185))
local RunBtn = makeActionBtn("Run Again", 104, 88, Color3.fromRGB(48, 145, 95))
local BlockBtn = makeActionBtn("Block Remote", 200, 102, Color3.fromRGB(165, 95, 45))
local IgnoreBtn = makeActionBtn("Ignore Remote", 310, 106, Color3.fromRGB(70, 75, 88))

-- Dragging & Toggle logic
local dragging, dragStart, startPos
local dragConn1 = TopBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = Main.Position
    end
end)
local dragConn2 = UserInputService.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)
local dragConn3 = UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)
local toggleConn = UserInputService.InputBegan:Connect(function(input, gp)
    if not gp and input.KeyCode == Enum.KeyCode.RightShift then
        Main.Visible = not Main.Visible
    end
end)

-- Log entry management
local function addLogEntry(remote, method, args)
    if unloaded or paused or ignoredRemotes[remote] then
        return
    end

    if #logs >= maxLogs then
        local oldest = table.remove(logs, 1)
        if oldest and oldest.Button then
            oldest.Button:Destroy()
        end
    end

    local entry = {
        Remote = remote,
        Method = method,
        Args = args,
        Code = buildReplayCode(remote, method, args),
    }

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, -4, 0, 28)
    btn.BackgroundColor3 = Color3.fromRGB(28, 31, 38)
    btn.BorderSizePixel = 0
    btn.Font = Enum.Font.Gotham
    btn.Text = string.format(" [%s] %s", method == "FireServer" and "RE" or "RF", remote.Name)
    btn.TextColor3 = method == "FireServer" and Color3.fromRGB(240, 200, 110) or Color3.fromRGB(130, 195, 255)
    btn.TextSize = 12
    btn.TextTruncate = Enum.TextTruncate.AtEnd
    btn.TextXAlignment = Enum.TextXAlignment.Left
    btn.LayoutOrder = -#logs - 1
    btn.Parent = ListFrame

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 4)
    c.Parent = btn

    btn.MouseButton1Click:Connect(function()
        selectedLog = entry
        CodeBox.Text = entry.Code
        BlockBtn.Text = blockedRemotes[entry.Remote] and "Unblock Remote" or "Block Remote"
    end)

    entry.Button = btn
    table.insert(logs, entry)
end

-- Button handlers
PauseBtn.MouseButton1Click:Connect(function()
    paused = not paused
    PauseBtn.Text = paused and "Resume" or "Pause"
    PauseBtn.BackgroundColor3 = paused and Color3.fromRGB(170, 125, 45) or Color3.fromRGB(55, 60, 72)
end)

ClearBtn.MouseButton1Click:Connect(function()
    for _, entry in ipairs(logs) do
        if entry.Button then
            entry.Button:Destroy()
        end
    end
    logs = {}
    selectedLog = nil
    CodeBox.Text = "-- Cleared"
end)

CopyBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        setclipboard(selectedLog.Code)
    end
end)

CopyAllBtn.MouseButton1Click:Connect(function()
    if #logs == 0 then
        return
    end
    local chunks = {}
    for i, entry in ipairs(logs) do
        local name = (entry.Remote and entry.Remote.Name) or "Unknown"
        table.insert(chunks, string.format("-- [%d] %s (%s)\n%s", i, name, entry.Method, entry.Code))
    end
    setclipboard(table.concat(chunks, "\n\n"))
    CopyAllBtn.Text = "Copied!"
    task.delay(1.2, function()
        if not unloaded then
            CopyAllBtn.Text = "Copy All"
        end
    end)
end)

RunBtn.MouseButton1Click:Connect(function()
    if selectedLog and selectedLog.Remote then
        local r = selectedLog.Remote
        local m = selectedLog.Method
        local a = selectedLog.Args
        if m == "FireServer" then
            r:FireServer(unpack(a, 1, a.n))
        elseif m == "InvokeServer" then
            task.spawn(function()
                r:InvokeServer(unpack(a, 1, a.n))
            end)
        end
    end
end)

BlockBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        local r = selectedLog.Remote
        blockedRemotes[r] = not blockedRemotes[r]
        BlockBtn.Text = blockedRemotes[r] and "Unblock Remote" or "Block Remote"
    end
end)

IgnoreBtn.MouseButton1Click:Connect(function()
    if selectedLog then
        ignoredRemotes[selectedLog.Remote] = true
    end
end)

-- __namecall hook: zero colon-calls inside this function so L->namecall is never overwritten
local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
    local method = getnamecallmethod()
    if not unloaded and not checkcaller() and (method == "FireServer" or method == "InvokeServer") and typeof(self) == "Instance" then
        local className = self.ClassName
        if (method == "FireServer" and (className == "RemoteEvent" or className == "UnreliableRemoteEvent"))
            or (method == "InvokeServer" and className == "RemoteFunction") then
            if blockedRemotes[self] then
                return nil
            end
            local args = table.pack(...)
            table.insert(pendingQueue, { self, method, args })
        end
    end
    return oldNamecall(self, ...)
end))

-- Drain queued logs on the elevated executor thread so gethui()/CoreGui access succeeds
task.spawn(function()
    while not unloaded do
        if #pendingQueue > 0 then
            local batch = pendingQueue
            pendingQueue = {}
            for _, item in ipairs(batch) do
                pcall(addLogEntry, item[1], item[2], item[3])
            end
        end
        task.wait()
    end
end)

-- Unload / cleanup
local function unload()
    if unloaded then return end
    unloaded = true
    if dragConn1 then dragConn1:Disconnect() end
    if dragConn2 then dragConn2:Disconnect() end
    if dragConn3 then dragConn3:Disconnect() end
    if toggleConn then toggleConn:Disconnect() end
    pcall(function() hookmetamethod(game, "__namecall", oldNamecall) end)
    ScreenGui:Destroy()
    if getgenv then
        getgenv()._RemoteSpyUnload = nil
    end
end

if getgenv then
    getgenv()._RemoteSpyUnload = unload
end
UnloadBtn.MouseButton1Click:Connect(unload)

-- Mount UI
ScreenGui.Parent = getUiParent()
