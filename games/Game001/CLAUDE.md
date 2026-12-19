# Roblox Game Development Rules

## Project
Game001 is an independently developed Roblox experience: "Meteor Survival", a round-based survival prototype. See `docs/SPEC.md` for what it does and `docs/PLAN.md` for how the code is laid out.

## Technology
- Roblox Studio
- Luau
- Rojo 7 (`default.project.json`)
- Git
- Roblox Studio MCP (built into Studio)

## Layout
- `src/shared/` -> ReplicatedStorage.Shared (Config, RoundStateMachine, Protocol). Visible to clients: nothing secret here.
- `src/server/` -> ServerScriptService.Server (Main.server.luau starts everything).
- `src/client/` -> StarterPlayer.StarterPlayerScripts.Client (Main.client.luau builds the HUD).
- `tests/` -> ServerStorage.Tests. Run in Studio with `require(game.ServerStorage.Tests.RunAll)()`; they also run automatically at the start of a Studio playtest.
- Never add `.txt` files under `src/` or `tests/` (Rojo turns them into StringValues).

## Development rules
- Use modular Luau scripts.
- Separate server, client, and shared code.
- Keep server-authoritative game logic on the server.
- Validate client requests on the server (type check, rate limit, check against server state).
- Change `src/shared/Protocol.luau` first when the snapshot shape changes, then the server and client together.
- Use clear names and comments.
- Avoid unnecessary dependencies.
- Follow Roblox platform security practices.
- Use the `task` library, never deprecated `wait`, `spawn` or `delay`.

## Agent workflow
1. Read the existing project before changing it.
2. Explain the proposed implementation.
3. Work on one feature at a time.
4. Do not overwrite unrelated files.
5. Run available checks after changes (the unit tests, then a playtest via Studio MCP: `start_stop_play`, `get_console_output`).
6. Report changed files and outstanding issues.
7. Never publish a game or change a live experience.
8. Never commit or merge changes without my approval.

## Permissions
Ask before destructive commands, external uploads,
publishing, changing account settings, or accessing credentials.

## Studio MCP safety
The Studio MCP connection can read and change any place open in Studio. Keep only test places open while it is connected. `save_place` is fine; never publish.
