# Script Development & Auto-Detect Workflow Guide

This guide is the standard operating playbook for finding, scouting, building, registering, and shipping Roblox automation scripts in this repository (`agjb`).

---

## 1. Target Selection Criteria (Before Writing Any Code)
- **Player Count Sweet Spot:** `2,000 – 25,000 CCU` (active demand without extreme hub saturation).
- **Genre Fit:** Grind-heavy loops (wave defense, simulators, anime RNG/grinders, tycoons, pet/egg hatchers, tower defense, incremental collectors).
- **Competition Check:** Search ScriptBlox + YouTube ("This week" / "This month"). Green light = no working scripts, or only outdated/broken/key-walled ones.
- **10-Minute Technical Probe:** Run `universal_recon.lua` + `remote_spy.lua`. Green light = clean `RemoteEvent`/`RemoteFunction` names, flat entity folders in `Workspace`, and stable structure.

---

## 2. Local Recon Stack (Zero-Cache Workflow)
1. **Start Local Recon Server:**
   ```powershell
   python recon_server.py
   ```
   - Listens on `http://127.0.0.1:8765/ingest` (saves to `recon.db`, `latest_dump.txt`, and `games/<PlaceId>_raw_recon.txt`).
   - Serves local `.lua` files live with zero GitHub CDN cache delay at `http://127.0.0.1:8765/script/<filename>.lua`.
2. **Start Project Second Brain (Optional Memory & Decisions UI):**
   ```powershell
   cd second-brain && npm run start
   ```
   - Live at `http://localhost:3141` for storing game notes, decisions, and architecture history.
3. **Run Universal Recon in-game:**
   ```lua
   loadstring(game:HttpGet("http://127.0.0.1:8765/script/universal_recon.lua"))()
   ```
   - Click **Run Full Recon** in **both** the Lobby and an active Round/Map.
   - Captures: Remotes, Deep Workspace Scan (NPCs/Enemies + Attributes, ProximityPrompts, ClickDetectors, TouchInterest parts, Tools, Seats, Values, LocalPlayer Attributes, CollectionService Tags), Client Scripts (`LocalScript` + `getsenv`), ModuleScript Configs, and GC Remote Signatures.
4. **Capture Exact Remote Signatures:**
   - Enable **Live Spy** (or run `remote_spy.lua`) for 1–2 minutes while performing the core action (shoot/attack, collect, start round, claim reward).
   - Record exact argument order, types, and CFrame/table structures.

---

## 3. Building & Registering a Game Module in `all_in_one.lua`

### Auto-Detect Rule (Required for Every New Game)
Every game added to `all_in_one.lua` MUST have:
1. **Primary Match (`GAME_REGISTRY`):** Register by `game.GameId`:
   ```lua
   [GAME_ID] = { name = "Game Display Name", key = GAME_ID },
   ```
2. **Fallback Structural Match:** In case the game uses a sub-place or cloned `GameId`, add a unique structural check (e.g., specific `ReplicatedStorage` remote folder + `Workspace` entity folder):
   ```lua
   elseif ReplicatedStorage:FindFirstChild("Blaster") and ReplicatedStorage:FindFirstChild("GameRemotes") then
       detected = GAME_REGISTRY[10774948213]
   ```
3. **Module Entry (`modules.games[GAME_ID]`):**
   - Signature: `modules.games[GAME_ID] = function(ctx)` where `ctx` provides `MainTab`, `PlayerTab`, `Rayfield`, `LocalPlayer`, `ReplicatedStorage`, `RunService`, `isUnloaded`, `registerCleanup`.
   - Always guard loops with `if ctx.isUnloaded() then return end`.
   - Always register every `RunService` / signal connection via `ctx.registerCleanup(function() conn:Disconnect() end)`.
   - Filter out lobby dummies/non-hostiles (e.g., `model:GetAttribute("TestDummy") ~= true`).

---

## 4. Shipping & Verification Checklist
1. Test locally via `http://127.0.0.1:8765/script/all_in_one.lua` (instant, zero cache).
2. Verify auto-detect triggers the right game tab, toggles work, and **Unload Hub** cleanly disconnects all loops.
3. Commit and push to GitHub:
   ```powershell
   git add all_in_one.lua SCRIPT_WORKFLOW_GUIDE.md
   git commit -m "Register <GameName> (<GameId>) in all_in_one.lua"
   git push origin HEAD
   ```
4. Production one-liner:
   ```lua
   loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/all_in_one.lua"))()
   ```
