# Research notes (2026-12-19)

Gathered before the build from primary sources (Rojo repo and docs, Roblox Creator Hub, luau.org, Roblox DevForum staff posts). Items marked *unconfirmed* came from fan sources or could not be checked against a primary source.

## Tooling

- **Rojo:** latest is 7.7.1. `.luau` files have been supported since 7.2.0. `*.server.luau` becomes a Script, `*.client.luau` a LocalScript, any other `.luau` a ModuleScript. `.md` files are ignored, but `.txt` files become StringValues, so never put a `.txt` file under `src/` or `tests/`. Default serve port is 34872. Install the CLI with `rokit add rojo-rbx/rojo` and the Studio plugin with `rojo plugin install`. (github.com/rojo-rbx/rojo CHANGELOG, rojo.space/docs/v7)
- **Rojo and existing Studio content:** a node with `$path` deletes instances Rojo doesn't know about; services with no `$path` keep what you build in Studio. So Workspace (the Baseplate) is untouched by this project.
- **Roblox Studio MCP (built in):** enable in Assistant > ... > Manage MCP Servers > "Enable Studio as MCP server", then turn on Claude Code under Quick connect. Manual config on Windows: command `cmd.exe /c %LOCALAPPDATA%\Roblox\mcp.bat` (stdio). Useful tools for us: `list_roblox_studios`, `search_game_tree`, `inspect_instance`, `script_read`, `execute_luau` (Edit, Server or Client context), `start_stop_play`, `get_console_output`, `screen_capture`, `character_navigation`, `user_keyboard_input`, `save_place` (saves, never publishes). It can read and change any place you can open, so only open test places while it is connected. The old `studio-rust-mcp-server` repo is archived. (create.roblox.com/docs/studio/mcp)
- **Multiplayer tests:** Studio's Test > Clients and Servers runs up to 8 clients. Whether the MCP `start_stop_play` tool can start a multi-client test is *unconfirmed*; test that by hand.

## Engine and Luau

- **Remotes:** only the `player` argument can be trusted. Check types first, reject NaN/inf, cap sizes, check against server state, rate limit per UserId with a token bucket and clear it on PlayerRemoving. Fix quietly (drop the request) rather than kicking. Use RemoteEvent, not UnreliableRemoteEvent, for round state and the AFK toggle. (create.roblox.com/docs/scripting/security)
- **APIs confirmed current:** `workspace:GetServerTimeNow()` (fine for HUD countdowns, not secure for rewards), `Model:PivotTo`, `workspace:GetPartBoundsInRadius` (bounding boxes, respects CanQuery), `Debris:AddItem`, `task.*` (old `wait/spawn/delay` deprecated), `FindFirstChildWhichIsA(class, recursive)`. `Player:LoadCharacter()` is deprecated in favour of `LoadCharacterAsync()`. Setting `Humanoid.Health = 0` bypasses ForceFields; `TakeDamage` does not.
- **Timing:** `os.clock()` is for measuring durations only. `time()` is seconds since the server started.
- **Damage authority:** client-owned physics parts can fake `Touched`, so hits are decided by the server with an anchored meteor and a radius query at impact.
- **Types:** the new Luau type solver is generally released. Nonstrict (the default) is fine; this project leaves scripts nonstrict.
- **leaderstats** is still the documented way to show stats in the player list.

## Game design

- Show the fun within seconds; no up-front tutorial (Creator Hub "Design for Roblox").
- Eliminated players should keep watching (Natural Disaster Survival uses a tower overlooking the map). We add a spectator deck beside the arena.
- Telegraph hazards: a ground marker about 1 to 1.5 s before impact, then ramp the spawn rate during the round.
- About 80% of Roblox daily users are on mobile (2024 annual report). Scale-based UI, text size limits, large touch targets, keep clear of the top bar and chat. Test in Studio's Device Emulator.
- Instrument analytics from day one, server side: `AnalyticsService` onboarding funnel (joined, first round started, first round ended, second round, first survive) and custom events (cause of elimination, seconds survived).
- Next milestone ideas: streak badges and a survivals leaderboard, random modifiers per round, friend-friendly design. Benchmarks (GameAnalytics, third party): median D1 10.3%, D7 1.6% for large games.

## Publishing (for later, yours to do)

- Since Dec 17, 2025 publishing a public experience needs ID verification, a recent real-money purchase, or enough playtime/DevEx history.
- Every experience needs a content rating from the Content Ratings questionnaire in Creator Dashboard. A meteor game with no realistic violence is likely Minimal or Mild (*unconfirmed*, depends on answers).

## What the research changed in the plan

1. Added a spectator deck so eliminated players watch the round instead of standing in the lobby.
2. Added server-side analytics (onboarding funnel and elimination events) behind a safe wrapper.
3. Made the HUD scale-based with touch-sized buttons and kept it clear of the top bar.
4. Added a survival streak stat alongside total survivals.
5. Raised intermission to 20 s, kept hazards telegraphed and server-decided.
6. Rewrote the Windows playtest prompt around the real Studio MCP tool names (`execute_luau`, `start_stop_play`, `get_console_output`).
7. Followed Rojo's own template layout and kept `.txt` files out of synced folders.

## Round 2 research (stats and modifiers)

- **DataStores:** `GetDataStore` is still the API. Prefer `UpdateAsync` when a write depends on the stored value or several servers may write the key; wrap every call in `pcall`, retry transient failures with backoff and jitter. Load once on join, autosave on a timer (official sample ~180 s), save on PlayerRemoving and in `game:BindToClose` (30 s limit). Key names max 50 chars; use stable ids like `User_<UserId>`. (create.roblox.com/docs/cloud-services/data-stores/best-practices, .../error-codes-and-limits)
- **Studio:** with "Enable Studio Access to API Services" off, calls fail with 403 StudioAccessToApisNotAllowed. Studio uses the same stores as live servers, so use a separate store name in Studio. Unpublished-place error wording is *unconfirmed*; we just treat any failure as "memory only".
- **Session locking:** the official purchase guide locks sessions; for stats-only data with UpdateAsync deltas we skip locking (judgement call, documented).
- **Right to Erasure:** developers must delete personal data on request; Roblox's RTBF templates can auto-delete keys like `User_<UserId>`. (create.roblox.com/docs/production/publishing/RTBF-and-creators)
- **Modifiers:** Natural Disaster Survival announces each disaster before it hits (secondary source). Cheap server-only options: low gravity (Workspace.Gravity, default 196.2), shrinking anchored floor, giant meteors, meteor storm. Avoid server-applied knockback (characters are client-simulated). Gravity replication to client characters is *unconfirmed* in docs; verify in Studio.
- **Jump defaults:** StarterPlayer CharacterJumpHeight 7.2, CharacterJumpPower 50; check which one the Baseplate uses.
