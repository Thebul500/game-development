# Game001 build plan

Approach (agent-skills style): spec first (`SPEC.md`), then a shared contract, then parallel builds by role with strict file ownership, then an independent QA and security review.

## Layout (Rojo, follows `rojo init`'s template)

| On disk | In Studio | Owner |
| --- | --- | --- |
| `src/shared/` | ReplicatedStorage.Shared | Architect (done first, read-only for others) |
| `src/server/` | ServerScriptService.Server | Server developer |
| `src/client/` | StarterPlayer.StarterPlayerScripts.Client | UI developer |
| `tests/` | ServerStorage.Tests | QA developer |
| `docs/`, `CLAUDE.md`, `README.md` | not synced | Coordinator |

No `.txt` files under `src/` or `tests/` (Rojo turns them into StringValues). Workspace is not in the project file, so Rojo never touches the Baseplate.

## Shared contract (done)

- `Config.luau`: all tunables, deep-frozen.
- `RoundStateMachine.luau`: pure `Phase` enum, `durationFor(phase, config)`, `nextPhase(phase, ctx)`.
- `Protocol.luau`: `Status` enum, snapshot shape, `isSnapshot(value)`, `playerKey(player)`.

## Server modules (`src/server/`)

| File | Kind | Public API |
| --- | --- | --- |
| `Main.server.luau` | Script | Starts services in order; runs tests in Studio. |
| `RateLimiter.luau` | Module, pure | `RateLimiter.new(capacity: number, refillPerSecond: number, clock: (() -> number)?)` returns limiter; `limiter:allow(key: any): boolean`; `limiter:forget(key: any)`. Errors if capacity or refill is not a positive number. Default clock `os.clock`. Starts full. |
| `Validate.luau` | Module, pure | `isBoolean(v)`, `isFiniteNumber(v)` (rejects NaN and ±inf), `isEmptyPayload(...)` (true only for zero args), `isSetAfkPayload(...)` (true only for exactly one boolean). |
| `Net.luau` | Module | `init()`, `onClientEvent(name, validator, handler)`, `fireAll(name, ...)`, `fireClient(name, player, ...)`. Creates the remotes folder; rate limit, then validate, then `pcall` the handler. |
| `PlayerStatusService.luau` | Module | Tracks status, AFK, streak and leaderstats (`Survivals`, `Streak`). Marks itself dirty on change; `consumeDirty(): boolean`. |
| `ArenaService.luau` | Module | Builds arena, spectator deck; finds lobby; random floor points; teleports; `isBelowArena(player)`. |
| `HazardService.luau` | Module | `init(onHit: (player, cause) -> ())`, `startRound(roundSeconds)`, `stopRound()`. Telegraph marker, anchored meteor tween, radius query at impact. |
| `Analytics.luau` | Module | Safe wrappers over AnalyticsService (onboarding funnel, custom events). |
| `RoundService.luau` | Module | The loop: ticks the state machine, starts and finishes rounds, eliminations, broadcasts snapshots. |

## Client modules (`src/client/`)

`Main.client.luau` (LocalScript), plus modules for remote access and the HUD. Builds UI in code, validates every snapshot with `Protocol.isSnapshot`, counts down locally from `endsAt` using `workspace:GetServerTimeNow()`, sends `SetAfk(not currentAfk)` from a touch-sized toggle.

## Tests (`tests/`)

`RunAll.luau` returns a function: `require(ServerStorage.Tests.RunAll)()` runs every `*.spec` ModuleScript in the folder, prints `[Game001][tests] N passed, M failed`, and returns `ok, passed, failed`. Each spec module returns `function(it, expect)` and registers cases with `it(name, fn)`. Specs cover the pure modules: RoundStateMachine, RateLimiter, Validate, Protocol, Config sanity.

## Build order

1. Architect: contract and docs (done).
2. In parallel: server developer, UI developer, QA developer.
3. Independent reviewer reads everything against `SPEC.md` and the security model; fixes are applied by the owner of each file.
4. Coordinator: playtest checklist, Windows prompt, zip.

## What can't be verified here

No Luau runtime or Studio in the cloud build, so code is checked by careful review only. Studio must confirm: Rojo sync, the tests, the round loop, meteor hits, HUD layout on phone sizes, and analytics calls.
