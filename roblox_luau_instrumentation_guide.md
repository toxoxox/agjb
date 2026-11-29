# Client-Side Luau Scripting & Instrumentation Guide

> Context: Roblox Luau / Client VM (Executor Environment) / Windows x64

## 1. Execution Model & Boundaries

Roblox enforces a strict client-server split (**FilteringEnabled**):

- **Client VM**: Runs `LocalScript`s, `ModuleScript`s required on the client, rendering, input, local physics (for network-owned parts like your character), and UI.
- **Server VM**: Runs `Script`s, authoritative game state, data stores, currency/inventory, and validation of client requests.
- **Replication Boundary**: Changes made on the client (e.g., modifying a value in `ReplicatedStorage` or `leaderstats`) stay local unless replicated through a `RemoteEvent` / `RemoteFunction` or via network-owned physics (such as your own `HumanoidRootPart` CFrame/velocity).

### What an Executor Adds
A standard `LocalScript` runs at **Identity 2**. An executor injects into the client Luau VM and elevates script threads (typically **Identity 7 or 8**), unlocking:

- **Elevated Engine Access**: `CoreGui`, `gethui()` (hidden UI container), `HttpGet`, and restricted properties/methods.
- **Environment & GC APIs**:
  - `getgenv()` — persistent global table shared across executed scripts.
  - `getrenv()` — the game's standard Roblox global environment.
  - `getgc(includeTables)` — enumerates live Luau garbage-collected objects (functions, tables, userdata).
  - `getreg()` — accesses the Luau registry.
- **Hooking & Metatable APIs**:
  - `hookfunction(target, replacement)` — replaces a Luau/C function and returns the original.
  - `hookmetamethod(object, metamethod, hook)` — hooks `__index`, `__newindex`, or `__namecall` on `game` or other userdata.
  - `getrawmetatable(obj)` / `setreadonly(mt, false)` — reads/modifies locked metatables.
  - `checkcaller()` — returns `true` if the current call originated from your executor thread rather than a game script.
- **Debug & Upvalue APIs**:
  - `debug.getupvalues`, `debug.setupvalue`, `debug.getconstants`, `debug.setconstant`, `debug.getinfo`.
- **Interaction & Drawing APIs**:
  - `firesignal`, `fireclickdetector`, `firetouchinterest`, `fireproximityprompt`.
  - `Drawing.new(...)` — 2D overlay primitives (`Line`, `Text`, `Square`, `Circle`, `Quad`, `Triangle`) rendered outside the `DataModel`.
  - `cloneref(instance)` — returns a fresh userdata reference to an `Instance` so game scripts comparing references or listening to specific table keys miss it.

---

## 2. Reconnaissance Workflow (Before Writing Code)

Every target game is structured differently. Start by mapping how the client talks to the server and where client logic lives.

### Step 1: Service & Hierarchy Inspection
Use an explorer (e.g., Dex) or inspect via script:
- `ReplicatedStorage` — shared `RemoteEvent`s, `RemoteFunction`s, and shared `ModuleScript`s (weapon configs, item tables, utility math).
- `StarterPlayer.StarterPlayerScripts` / `LocalPlayer.PlayerScripts` — main client controllers.
- `Workspace` — map layout, interactive prompts, NPCs, hitboxes.

### Step 2: Tracing Remote Traffic (RemoteSpy Pattern)
Hook `__namecall` on `game` to log every `FireServer` and `InvokeServer` call made by the game's own scripts:

```lua
local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
    local method = getnamecallmethod()
    local args = {...}

    if not checkcaller() and (method == "FireServer" or method == "InvokeServer") then
        -- Log self:GetFullName(), method, and serialized args
        warn("[REMOTE]", method, self:GetFullName(), unpack(args))
    end

    return oldNamecall(self, ...)
end))
```

Key details:
- Wrap hooks in `newcclosure(...)` so `iscclosure` checks from game scripts still see a C-closure.
- Use `checkcaller()` so your own script's remote calls don't trigger or infinitely recurse your spy.

### Step 3: Inspecting Client Modules & GC Objects
If a game stores weapon stats, cooldowns, or state in `ModuleScript` tables:
1. Require the module directly if it's in `ReplicatedStorage` (`require(module)`), or
2. Scan `getgc(true)` for tables containing known keys (e.g., `"Damage"`, `"FireRate"`, `"Cooldown"`):

```lua
for _, obj in ipairs(getgc(true)) do
    if type(obj) == "table" and rawget(obj, "FireRate") ~= nil then
        -- Inspect or modify table fields
        print(obj.FireRate, obj.Recoil)
    end
end
```

---

## 3. Core Client-Side Techniques

### A. Character & Physics Manipulation
Because the client has **network ownership** over its own character, changes to `Humanoid` and `HumanoidRootPart` replicate positionally to the server (unless the game runs server-side anti-teleport/speed checks):

- **Movement**: Adjusting `Humanoid.WalkSpeed`, `Humanoid.JumpPower`, or applying velocity via `HumanoidRootPart.AssemblyLinearVelocity` / `LinearVelocity`.
- **Positioning**: Setting `HumanoidRootPart.CFrame` for short-range steps or tweening (`TweenService`) to reduce server rubber-banding.
- **Frame-synced loops**: Bind to `RunService.RenderStepped` (visuals/camera) or `RunService.Heartbeat` (physics/character).

### B. Metatable & Function Hooking
Game client scripts often check properties locally (e.g., `if Humanoid.WalkSpeed > 16 then kick()`). You can spoof what the game script reads while keeping the actual value modified:

```lua
local oldIndex
oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
    if not checkcaller() and self:IsA("Humanoid") and key == "WalkSpeed" then
        return 16
    end
    return oldIndex(self, key)
end))
```

Similarly, hooking `hookfunction` on a specific client module function (e.g., a recoil or spread calculator) lets you override return values cleanly without touching `DataModel` instances.

### C. World-to-Screen Overlays (`Drawing` API)
To render 2D markers over 3D world positions without adding `BillboardGui`s to the `DataModel`:

```lua
local Camera = workspace.CurrentCamera
local box = Drawing.new("Square")
box.Visible = false
box.Color = Color3.fromRGB(0, 255, 140)
box.Thickness = 1.5

game:GetService("RunService").RenderStepped:Connect(function()
    local targetPart = -- target HumanoidRootPart
    if targetPart then
        local screenPos, onScreen = Camera:WorldToViewportPoint(targetPart.Position)
        if onScreen and screenPos.Z > 0 then
            box.Position = Vector2.new(screenPos.X - 15, screenPos.Y - 25)
            box.Size = Vector2.new(30, 50)
            box.Visible = true
            return
        end
    end
    box.Visible = false
end)
```

### D. Automating World Interactions
Instead of manually walking up and holding keys:
- `fireproximityprompt(prompt)` — triggers a `ProximityPrompt` (within server distance validation).
- `fireclickdetector(detector)` — triggers a `ClickDetector`.
- `firetouchinterest(partToTouch, myPart, 0)` followed by `1` — simulates a `.Touched` / `.TouchEnded` event.

---

## 4. Script Hygiene & Stability

- **Service References**: Wrap services with `cloneref(game:GetService("Players"))` so scripts hooking `game:GetService` or comparing instance identities don't flag your references.
- **Hidden UI**: Parent custom `ScreenGui`s to `gethui()` when available, rather than `PlayerGui` or `CoreGui` directly.
- **Connection Management**: Store every `RBXScriptConnection` and `Drawing` object in a table so you can provide an `Unload()` function that disconnects all loops, removes drawings, and restores hooked functions.
- **Error Isolation**: Wrap loop bodies and remote callbacks in `pcall` so a character respawn or nil `PrimaryPart` doesn't kill your `RenderStepped` connection.

---

## 5. Recommended Development Loop

1. **Attach** the executor in a test session.
2. **Explore** the `DataModel` and run a RemoteSpy to see what actions the client sends to the server and what arguments are trusted.
3. **Probe** one mechanic at a time in a small standalone script (e.g., a single `getgc` search or a single `__namecall` hook).
4. **Verify** server behavior — observe what the server accepts, clamps, or rejects.
5. **Package** working features into a clean script with state toggles, `cloneref`, `pcall` guards, and an unload routine.
