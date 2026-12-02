---
trigger: always_on
---

# All-in-One Hub Integration Rule

Whenever building or updating a script for any Roblox game in this repository:
1. Always integrate the game module into `all_in_one.lua`:
   - Add `modules.games[<GameId>] = function(ctx) ... end` using `ctx.MainTab`, `ctx.Window`, `ctx.LocalPlayer`, `ctx.ReplicatedStorage`, `ctx.isUnloaded()`, and `ctx.registerCleanup(...)`.
   - Register the game in `GAME_REGISTRY` (`[<GameId>] = { name = "...", key = <GameId> }`).
   - Add a fallback detection branch in the `if not detected then` chain and update the header comment list.
2. Always bump `HUB_VERSION` in `all_in_one.lua` whenever pushing updates.
3. Push changes so the single entrypoint remains up to date:
   `loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/all_in_one.lua"))()`
