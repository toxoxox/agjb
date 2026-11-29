# Captured Remotes Analysis & Next Steps

> Context: Roblox Luau / `ReplicatedStorage.Remotes` / Client Automation

## 1. Decoded Remote API

From your RemoteSpy capture, the game routes combat, upgrades, and round flow through three remotes in `game:GetService("ReplicatedStorage").Remotes`:

| Remote | Type | Arguments | Meaning |
|---|---|---|---|
| `Combat` | `RemoteEvent` | `"M1", dir: Vector3` | Basic attack aimed along unit vector `dir` |
| `Combat` | `RemoteEvent` | `"Dash", dir: Vector3` | Dash along unit vector `dir` |
| `Combat` | `RemoteEvent` | `"Ability", slot: number, dir: Vector3, targetPos: Vector3` | Casts ability (`1`, `2`, `3`) toward `dir` / `targetPos` |
| `Combat` | `RemoteEvent` | `"Release", slot: number` | Releases a held/charged ability (seen with slot `2`) |
| `UpgradeAction` | `RemoteFunction` | `"Buy"` | Triggers an upgrade purchase / roll |
| `UpgradeAction` | `RemoteFunction` | `"Pick", choice: string` | Selects an upgrade option (e.g., `"Potency"`) |
| `RoundAction` | `RemoteEvent` | `"Skip"` | Skips the current intermission/countdown |
| `RoundAction` | `RemoteEvent` | `"AutoSkip", enabled: boolean` | Toggles auto-skip |

---

## 2. What You Can Build From This

### A. Target-Directed Auto-Combat
Instead of manually aiming your cursor, you can locate the nearest enemy in `Workspace`, compute the unit direction vector from your character to the target, and fire `Combat`:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Combat = ReplicatedStorage.Remotes.Combat

local function getDirectionTo(targetPos)
    local char = Players.LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root then return nil end
    local delta = targetPos - root.Position
    return Vector3.new(delta.X, 0, delta.Z).Unit, targetPos
end

-- Example: fire M1 and Ability 1 at a target position
local dir, pos = getDirectionTo(targetPart.Position)
if dir then
    Combat:FireServer("M1", dir)
    Combat:FireServer("Ability", 1, dir, pos)
end
```

### B. Auto-Upgrade & Auto-Skip
You can automate round pacing and upgrade selection in a lightweight loop:

```lua
local Remotes = game:GetService("ReplicatedStorage").Remotes

-- Enable AutoSkip once
Remotes.RoundAction:FireServer("AutoSkip", true)

-- Example upgrade roll + pick
local result = Remotes.UpgradeAction:InvokeServer("Buy")
Remotes.UpgradeAction:InvokeServer("Pick", "Potency")
```

### C. Probing Server-Side Validation
Before building a full script, test what the server enforces:
1. **Cooldowns**: Try firing `Combat:FireServer("Ability", 1, dir, pos)` in a loop — does the server reject calls inside the cooldown window, or accept them?
2. **Range**: Pass a `targetPos` far away from your character — does the server clamp it to max range or accept any world position?
3. **Held Abilities**: Check whether `"Ability", 2` requires `"Release", 2` after a delay, or if `"Release"` can be sent immediately.
4. **Upgrade Choices**: Check what `UpgradeAction:InvokeServer("Buy")` returns (e.g., a table of offered upgrade names) so your script can pick by priority instead of hardcoding `"Potency"`.

---

## 3. Recommended Next Step

Pick one target to inspect in `Workspace` (where enemies/mobs are parented — e.g. `workspace.Enemies` or `workspace.Mobs`) so we can wire a full toggleable auto-combat + auto-upgrade script around the exact folder path.
