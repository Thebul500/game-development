# Game001: Meteor Survival (prototype)

A round-based Roblox survival game built to prove the pipeline: code on disk, synced by Rojo, run and checked in Studio through the Studio MCP connection.

Players wait in the lobby, get moved onto a floating arena, and dodge telegraphed meteors for 60 seconds. Each round after the first rolls a modifier (Meteor Storm, Giant Meteors, Low Gravity, Shrinking Arena). Survivors earn Survivals, Streak and Best in the player list, saved between sessions. Eliminated players watch from a spectator deck.

## Quick start (Windows)

1. Install Roblox Studio, Git, and Rojo 7.2 or newer (`rokit add rojo-rbx/rojo`, then `rojo plugin install`).
2. Open a new **Baseplate** place in Studio.
3. In this folder run `rojo serve`, then press Connect in Studio's Rojo plugin.
4. Command bar: `require(game.ServerStorage.Tests.RunAll)()` should print `112 passed, 0 failed`.
5. Press Play.

For an AI-driven test, follow `docs/WINDOWS_CLAUDE_PROMPT.md`.

## Layout

| Folder | In Studio | What |
| --- | --- | --- |
| `src/shared` | ReplicatedStorage.Shared | Config, round state machine, client/server protocol |
| `src/server` | ServerScriptService.Server | Round loop, players, arena, meteors, modifiers, saved stats, remotes, analytics |
| `src/client` | StarterPlayerScripts.Client | Mobile-first HUD and sit-out toggle |
| `tests` | ServerStorage.Tests | 112 unit tests for the pure modules |
| `docs` | not synced | Research, spec, plan, playtest checklist, Windows prompt |

Tune timings and difficulty in `src/shared/Config.luau`.

## Status

Written and reviewed without Studio access, so nothing has been run yet. `docs/PLAYTEST.md` lists what Studio needs to confirm. Not published; publishing is a manual step for the owner (it needs a content rating and account verification, see `docs/RESEARCH.md`).
