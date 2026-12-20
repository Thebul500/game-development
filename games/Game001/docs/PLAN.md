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

---

# Round 2 plan

## Shared contract (done by coordinator)
- `src/shared/Modifiers.luau` (pure): `List`, `CLASSIC_ID`, `get(id)`, `pick(previousId, nextRoundNumber, random)`, `hazardTuning(baseHazards, definition)`, `arenaScaleAt(definition, progress)`, `toPublic(definition)`.
- `Config.Stats` block added.
- `Protocol`: snapshot gains `modifier` (PublicModifier or nil); player entries gain `bestStreak`, `survivals`, `lastSeconds`, `bestSeconds`. `isSnapshot` checks the modifier shape.

## Server (`src/server/`)
| File | Change |
| --- | --- |
| `StatsSchema.luau` (new, pure) | `CURRENT_VERSION`, `default()`, `sanitize(raw)` (any input to a valid record), `newSession()`, `applySession(stored, session)` (adds deltas, keeps maxima; returns a new record), `isSessionEmpty(session)`. |
| `StatsStore.luau` (new) | DataStore load/save with retries, Studio store suffix, autosave, PlayerRemoving and BindToClose saves, memory-only fallback. Feeds loaded values to PlayerStatusService. |
| `ModifierService.luau` (new) | Holds current modifier; `rollNext(roundNumber)`, `getCurrent()`, `applyForRound(roundSeconds)`, `reset()` (restores gravity and floor size). Shrink driven by `Modifiers.arenaScaleAt`. |
| `HazardService.luau` | `startRound(roundSeconds, tuning)` uses the tuning table; column hit test. |
| `ArenaService.luau` | `setFloorScale(scale)` (keeps centre, anchored), `resetFloor()`. Bounds checks and random points already read the live floor size; confirm. |
| `PlayerStatusService.luau` | Lifetime fields, `lastSeconds`, `bestSeconds`, `Best` leaderstat; snapshot entries per Protocol. |
| `RoundService.luau` | Roll at Intermission, apply at Round, reset at Results and in recover; record seconds survived; include `modifier` in snapshot. |
| `Analytics.luau` | Add the modifier id as a custom field on round events (inside pcall). |
| `Main.server.luau` | Init StatsStore and ModifierService in order. |

## Client (`src/client/`)
Modifier announcement card and round tag, first-round tip, final-10-seconds pulse, personal results line. All values from the snapshot; nil-safe for missing fields.

## Tests (`tests/`)
New `Modifiers.spec`, `StatsSchema.spec`; update `Protocol.spec` and `Config.spec`.

---

# Round 3 plan

Rounds 1 and 2 are built. Round 3 takes the remaining ideas from RESEARCH.md ("next milestone ideas") and closes the
gap in the playtest log: its headless checks were not in the repo, so nobody else could rerun them.

Real Roblox badges have to be created on Roblox, which an agent must not do. Streak milestones are shown in game instead.

## Shared contract (done by coordinator)
- `rokit.toml`, `selene.toml`, `stylua.toml`, `tools/check.sh` (every check that needs no Studio), `tools/headless/unit.luau`.
- `Config.Leaderboard` block added. `Protocol` is unchanged: milestones come from `streak` and `bestStreak`, already sent.

## A. Streak milestones (client and shared)
| File | Change |
| --- | --- |
| `src/shared/Milestones.luau` (new, pure) | `List` (ascending, each `{ streak, name }`), `current(streak)` (highest reached or nil), `reachedAt(streak)` (only when the streak is exactly a milestone), `next(streak)` (next one or nil). |
| `src/client/RoundHud.luau`, `Theme.luau` | Status pill shows the current milestone name; Results celebrates a milestone just reached, otherwise says how many more survivals the next one needs. |
| `tests/Milestones.spec.luau` (new) | |

## B. Survivals leaderboard (server)
| File | Change |
| --- | --- |
| `src/server/DataStoreErrors.luau` (new, pure) | `isAccessError(err)`, moved out of StatsStore. |
| `src/server/LeaderboardSchema.luau` (new, pure) | Key and value parsing, ranking, the display rows. |
| `src/server/LeaderboardService.luau` (new) | Writes survivals (never lowers a stored value), reads the top list on a timer, falls back to this server's players. Adds no second "saving unavailable" warning. |
| `src/server/LeaderboardBoard.luau` (new) | Builds the lobby board and renders rows. |
| `StatsStore.luau`, `RoundService.luau`, `Main.server.luau` | Use `DataStoreErrors`; report each survival; start the service. |
| `tests/DataStoreErrors.spec.luau`, `tests/LeaderboardSchema.spec.luau` (new) | |

## C. Headless simulation (tools)
`tools/headless/sim.luau` boots the real server scripts from the built place against fake Roblox services on a virtual
clock and checks whole rounds, the three priority checks, remote abuse and saving. `tools/check.sh` runs it.
