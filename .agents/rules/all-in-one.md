# All-in-One Hub Integration Rule

Whenever building or updating a script for any Roblox game in this repository:
1. Place each game's module in its own file under `scripts/games/<GameId>_<slug>.lua`:
   - Return `function(ctx) ... end` using `ctx.MainTab`, `ctx.PlayerTab`, `ctx.Window`, `ctx.LocalPlayer`, `ctx.ReplicatedStorage`, `ctx.RunService`, `ctx.Rayfield`, `ctx.shared`, `ctx.isUnloaded()`, and `ctx.registerCleanup(...)`.
   - Do not reference `modules.shared` directly inside `scripts/games/*`; always use `ctx.shared`.
2. Register the game in `all_in_one.lua`:
   - Add `[<GameId>] = { name = "...", key = <GameId>, file = "scripts/games/<GameId>_<slug>.lua" }` to `GAME_REGISTRY`.
   - Add a fallback detection branch in the `if not detected then` chain and update the header comment list.
3. Always bump `HUB_VERSION` in `all_in_one.lua` whenever pushing updates.
4. Push changes so the single entrypoint and per-game raw files remain up to date:
   `loadstring(game:HttpGet("https://raw.githubusercontent.com/toxoxox/agjb/main/all_in_one.lua"))()`
