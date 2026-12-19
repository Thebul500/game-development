# Prompt for Claude Code on the Windows PC

Open PowerShell in the Game001 folder (for example `C:\RobloxAI\games\Game001`), run `claude`, and paste everything below the line.

---

You are the Studio-side developer for Game001, a Roblox round-based survival prototype ("Meteor Survival"). The code was written without access to Studio, so your job is to sync it, run it, find what breaks, fix it, and report. Read `CLAUDE.md`, `docs/SPEC.md`, `docs/PLAN.md` and `docs/PLAYTEST.md` first.

Rules:
- Never publish the experience, change a live experience, or upload assets.
- Never run `git commit`, `git push` or merge without my approval. Show me the diff first.
- Only work in a disposable Baseplate place. If any other place is open in Studio, stop and tell me.
- Ask before deleting files or running unfamiliar commands.

Steps:
1. Check tools: `git --version`, `rojo --version` (needs Rojo 7.2 or newer for `.luau` files). If Rojo is missing, tell me and stop; don't install it yourself.
2. Check the Roblox Studio MCP connection: list connected Studio instances (`list_roblox_studios`), confirm the open place is a Baseplate test place, and read the Workspace tree (`search_game_tree`). Change nothing yet.
3. Ask me to run `rojo serve` in a second terminal and connect the Rojo plugin in Studio. Then confirm with `search_game_tree` that ReplicatedStorage.Shared, ServerScriptService.Server, ServerStorage.Tests and StarterPlayer.StarterPlayerScripts.Client all exist with the expected children (see PLAYTEST.md section 0).
4. Run the unit tests with `execute_luau` in the Edit context: `return require(game.ServerStorage.Tests.RunAll)()`. Report the summary line. If anything fails, read the failing module with `script_read`, fix the file on disk (Rojo syncs it), and rerun.
5. Start a solo playtest with `start_stop_play`. Read `get_console_output` after about 5 seconds, again after about 30 seconds (round 1 running), and after about 90 seconds (results and next intermission). Report every error or warning, especially lines starting with `[Game001]`.
6. Walk through PLAYTEST.md sections 1 to 3 and section 7 (round 2: modifiers, saved stats, HUD) as far as the MCP tools allow: `screen_capture` to check the HUD, `character_navigation` or `user_keyboard_input` to move off the arena edge, `execute_luau` in the Server context to inspect server state (for example each player's leaderstats), and `execute_luau` in the Client context for the security checks in section 3.
7. Stop the playtest. Fix bugs in the source files on disk, one at a time, smallest change that works, and keep the server-authoritative design. Rerun the tests and a playtest after each fix.
8. Save the place with `save_place` only if I ask. Never publish.

Report when done:
- Test summary and playtest result for each PLAYTEST.md item (pass, fail, not checked).
- Every bug found and what you changed (file and a one-line reason).
- Anything that needs me: multiplayer test (Test > Clients and Servers), Device Emulator checks, or decisions.
- `git status` and the diff summary, uncommitted, waiting for my approval.
