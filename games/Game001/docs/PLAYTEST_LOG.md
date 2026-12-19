# Game001 playtest log

Newest entry first. "Simulated" means checked outside Studio and does **not** tick a PLAYTEST.md item.

## 2026-12-19: Round 2 (commit d5c5018), headless checks only

**No Studio playtest has been run yet.** This session ran on a Linux host with no Roblox Studio or Studio MCP,
so every item in PLAYTEST.md that needs Studio is still untested.

### Headless results

| Check | Result |
|---|---|
| `rojo build` (Rojo 7.8.1) | Pass |
| Unit tests from the built place, run with Lune | Pass: 112 passed, 0 failed |
| selene on `src` and `tests` | 0 errors, 2 style warnings (`manual_table_clone`, tests only) |
| luau-lsp type analysis on `src` | Pass, no diagnostics |

### Priority checks

Real server modules, run against stubbed players and DataStores.

| Check | Simulated | In Studio |
|---|---|---|
| Low Gravity makes jumps higher | Gravity 80 and JumpHeight 7.20 -> 17.66; reset gives 196.2 and 7.20 | Not tested |
| Arena shrinks and resets | Floor 90 -> about 50 studs, centre fixed; 90 after reset, also when reset mid-shrink | Not tested |
| One "saving unavailable" warning | Exactly one, with 2 players, both when `GetDataStore` throws and when `GetAsync` returns 403; stats still count | Not tested |

The simulation can't show real jump physics, replication, client movement, HUD rendering or the actual Output text.

### Open items

- No code bugs found, no code changed.
- Checklist problem, PLAYTEST.md section 1: "After dying you respawn on the spectator deck" can't happen solo.
  With one participant the alive count hits 0, the round goes to Results on the next tick (0.25 s), and the
  respawn then lands in the lobby. Check it in section 4 (2 or more players) instead.

### Next

Run WINDOWS_CLAUDE_PROMPT.md steps 1 to 7 on the Windows PC, starting with the three priority checks.
