# Game001 spec: Meteor Survival (prototype)

## Goal

A small, playable round-based survival game that proves the development pipeline: files on disk, synced by Rojo, run and checked in Studio through the Studio MCP connection. Not yet a commercial game.

## Gameplay

- Players wait in the lobby (the Baseplate's SpawnLocation).
- **Intermission (20 s):** HUD counts down. Players can choose to sit out the next round.
- **Round (60 s):** everyone eligible is moved onto a floating arena. Red ground markers appear, then meteors fall on them. A meteor hit, falling off the arena, resetting or leaving eliminates you. Waves get faster and bigger through the round.
- **Results (6 s):** survivors are announced, earn +1 Survivals and +1 Streak, and return to the lobby. Anyone eliminated has their Streak reset to 0.
- Eliminated players respawn on a **spectator deck** beside the arena and watch the rest of the round.
- With fewer than `MIN_PLAYERS` eligible players the game shows "Waiting for players". `MIN_PLAYERS = 1`, so you can test alone.

## Player statuses

`Waiting`, `Alive`, `Eliminated`, `Survived` (see `src/shared/Protocol.luau`). AFK ("sitting out") is a separate flag that only affects who joins the next round.

## Security model

- The server owns all game state: phase, timers, statuses, hits, stats.
- Clients can send only two requests: `RequestSnapshot` (no arguments) and `SetAfk(isAfk: boolean)`. Both are rate limited per player and type-checked; anything else is dropped quietly.
- Toggling AFK mid-round never removes you from the current round.
- Meteors are anchored, server-owned parts. Hits are decided by a server radius query at impact, never by client `Touched` events.
- Nothing secret lives in ReplicatedStorage.

## UI (mobile first)

- Top centre panel, placed below the Roblox top bar: phase title, countdown, alive count.
- Your own status pill with colour (grey Waiting, green Alive, red Eliminated, gold Survived, blue Sitting out).
- A message banner for round events and results.
- A large "Sit out next round" toggle at bottom right, big enough for touch.
- Scale-based sizes with text size limits.

## Analytics (server side)

Onboarding funnel: Joined, FirstRoundStarted, FirstRoundEnded, SecondRoundStarted, FirstSurvive. Custom events: `Eliminated` (cause: meteor, fell, reset, left) and `RoundSurvived`. All calls are wrapped so an analytics failure never affects play.

## Out of scope for the prototype

Publishing, monetization, DataStores (stats reset each server), badges, multiple maps, sounds and art assets, uploads of any kind.

## Acceptance criteria

1. Rojo syncs the project into a Baseplate place with no errors.
2. On Play, Output shows the unit tests passing and no errors from `[Game001]` scripts.
3. A solo playtest goes through Waiting (briefly), Intermission, Round and Results, then repeats.
4. The HUD shows the phase, a countdown that matches the server, alive count and your status.
5. Being hit by a meteor or walking off the arena eliminates you and you respawn on the spectator deck.
6. Surviving a round gives +1 Survivals and +1 Streak in the player list.
7. Sitting out keeps you out of the next round and the HUD shows it.
8. Firing remotes with bad arguments or spam (via `execute_luau` in the Client context) changes nothing and causes no errors.
