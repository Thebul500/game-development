# Game001 playtest checklist

Run these in a **new Baseplate place** in Roblox Studio with Rojo connected. Keep no other places open while Studio MCP is on.

## 0. Setup

- [ ] `rojo serve` running in the Game001 folder, Rojo plugin shows Connected.
- [ ] Explorer shows `ReplicatedStorage.Shared` (Config, Protocol, RoundStateMachine), `ServerScriptService.Server` (Main plus 10 modules), `ServerStorage.Tests` (RunAll, TestKit, 5 `*.spec` modules), `StarterPlayer.StarterPlayerScripts.Client` (Main plus 3 modules).
- [ ] Unit tests in Edit mode, from the command bar or MCP `execute_luau` (Edit context): `require(game.ServerStorage.Tests.RunAll)()` prints `[Game001][tests] 59 passed, 0 failed`.

## 1. Solo playtest (Play, or MCP `start_stop_play`)

- [ ] Output (MCP `get_console_output`) shows the test summary again and no errors or warnings from `[Game001]`.
- [ ] Workspace gains `Game001_Arena`, `Game001_SpectatorDeck`, and during rounds `Game001_Hazards`.
- [ ] HUD: top-centre panel shows "Next round" with a 0:20 countdown, then "Round 1" with 1:00.
- [ ] At round start you are moved onto the arena and NOT eliminated in the first second (fall-check grace period).
- [ ] Red ground markers appear about 1.25 s before each meteor. Standing on a marker when it lands eliminates you; status pill turns red.
- [ ] After dying you respawn on the spectator deck facing the arena, and can't jump back across.
- [ ] Walking off the arena edge eliminates you within about a second.
- [ ] If you survive the 60 s: banner says you survived, player list shows Survivals 1 and Streak 1, you're back in the lobby.
- [ ] Being eliminated resets Streak to 0 at the end of that round.
- [ ] Meteor waves get visibly faster and bigger later in the round.
- [ ] Rounds keep cycling: Results (6 s), Intermission, Round 2...

## 2. Sit out toggle

- [ ] Press "Sit out next round" during Intermission. It shows "saving..." then On, pill shows "Sitting out".
- [ ] The next round starts without you (solo: the game falls back to "Waiting for players").
- [ ] Turning it Off puts you back into the next round.
- [ ] Toggling during a round does not remove you from that round.

## 3. Security checks (MCP `execute_luau`, Client context, during a playtest)

Run each and confirm nothing changes and no server errors appear:

```lua
local r = game.ReplicatedStorage.Game001Remotes
r.SetAfk:FireServer("true")          -- wrong type: ignored
r.SetAfk:FireServer(true, "extra")   -- extra args: ignored
r.SetAfk:FireServer(0/0)             -- NaN: ignored
r.RequestSnapshot:FireServer({})     -- args where none allowed: ignored
for i = 1, 200 do r.RequestSnapshot:FireServer() end -- spam: only a few answered
for i = 1, 200 do r.SetAfk:FireServer(i % 2 == 0) end -- spam: rate limited
```

## 4. Multiplayer (Test > Clients and Servers, 2 to 3 players)

- [ ] Everyone is moved to the arena together; alive count reads "Alive: 3 / 3".
- [ ] Alive count drops as players are hit; the round ends early when everyone is out.
- [ ] A player who leaves mid-round is counted out and nothing errors.
- [ ] A player who joins mid-round spawns on the spectator deck and joins the next round.
- [ ] Spectators can't push survivors off the arena.

## 5. Mobile (Studio Device Emulator: a phone in portrait and landscape)

- [ ] HUD sits below the Roblox top bar and clear of chat and the player list.
- [ ] Text stays readable; the sit-out button is easy to tap and doesn't cover the jump button.
- [ ] Gamepad (Controller Emulator): the sit-out button can be selected and pressed.

## 6. Things to watch and report

- New Baseplate places have **StreamingEnabled** on. If the arena hasn't loaded when you're moved there (you fall or see nothing), report it; the fix is `player:RequestStreamAroundAsync` before the teleport, or turning streaming off for this prototype.
- Whether server-side meteor movement looks smooth enough.
- Whether a 6-stud hit radius feels fair, and whether a high jump dodges a meteor.
- Analytics calls: any warning from `[Game001] Analytics` (they're wrapped, so they never stop play).
