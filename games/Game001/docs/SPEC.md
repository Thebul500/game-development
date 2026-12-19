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

---

# Round 2 features (2026-12-19)

## 1. Round modifiers
- When Intermission starts, the server rolls the next round's modifier (`src/shared/Modifiers.luau`). Round 1 of a server is always Classic; a non-Classic modifier never repeats back to back.
- The HUD announces it during Intermission ("Next round: Low Gravity", plus its one-line description) and shows a small tag during the Round and Results.
- Modifiers: **Classic**, **Meteor Storm** (more, faster waves), **Giant Meteors** (bigger blast, more warning), **Low Gravity** (Workspace.Gravity 80 for the round), **Shrinking Arena** (floor shrinks to 55% across the round).
- The server applies the modifier at Round start and always restores gravity, jump height and arena size at Results and on recovery after an error. (At shutdown the world is discarded, so nothing needs restoring.)
- **Fairness fix:** a meteor hits everyone standing in or jumping above its circle (a vertical column up to 30 studs above the floor), so a high jump no longer dodges it.

## 2. Saved stats
- Lifetime Survivals, best streak, rounds played and best seconds survived are saved with DataStoreService under `User_<UserId>` (Roblox Right to Erasure templates use this format).
- Saves use UpdateAsync with session deltas (never blind overwrites), on a 3-minute autosave, when a player leaves, and at shutdown (BindToClose, 25 s cap).
- Studio uses a separate store (`..._Studio`). If DataStores are unavailable (unpublished place, Studio API access off), the server warns once and keeps stats in memory for that session. The game never breaks because saving failed.
- Player list (leaderstats): Survivals (lifetime), Streak (this session), Best (best streak).

## 3. Feedback and onboarding (HUD)
- First round a player is in: a short tip "Red circles show where meteors land. Keep moving!" for about 5 s, once per session.
- Last 10 s of a round: the countdown turns the warning colour and pulses.
- Results: a personal line, "You survived! Streak 3" or "You lasted 42s (best 51s)".

## Round 2 acceptance criteria
1. Round 1 is Classic; later rounds show varied modifiers announced during Intermission.
2. Low Gravity visibly raises jumps and gravity is back to normal in the next Intermission.
3. Shrinking Arena shrinks the floor during the round and it is full size again next round.
4. Jumping straight up over a red circle still gets you hit.
5. In an unpublished place with no API access, Output shows one stats warning and play continues normally.
6. With Studio API access on in a published test place, Survivals and Best persist across playtests.
7. The tip, the final-10-seconds pulse and the personal results line appear on the HUD.
