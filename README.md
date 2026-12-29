# HSBots

A lightweight peer monitor and click-to-foreground switcher for [Hailstone](https://github.com/projecthailstone/hailstone-client), ported from EZBots.

Run HSBots on every character you box to see everyone's HP, mana, endurance, pet HP, distance, target, combat state, casting, group slot, AA totals, and tribute status in one compact window.

## Features

- **Left-click any character** to bring their Hailstone window to the foreground (or attach the display if it's a headless box) using Hailstone's built-in `/foreground` command over actors — no MQ2DanNet or `/dex` required.
- **Right-click a character** for actions: Switch To (Foreground), Target, Invite to Group/Raid, Group Roles, Follow Me/Off, Come to Me/Stop Nav, Camp Here/Off.
- **Right-click the window** for switcher options: toggle columns, borderless mode, class names instead of character names, sorting (Alphabetical, HP, Distance, Class, Group, Custom), Sort Order editor with custom filler rows, AA totals window, profile import, and Save Config Now.
- **Actor command aliases**: `/aca`, `/acaa`, `/actell`, `/actexec`, `/aclist`, `/acalias`, `/acreloadaliases`, `/acdebug`.
- **Zone indicators**: same-zone peers show in green, out-of-zone peers in red, yourself in yellow.

## Install in Hailstone

1. Open **Add-ons** on the Hailstone login screen.
2. Under **Install from link**, paste this repository's URL (or `owner/repo` / `owner/repo#branch`).
3. Click **Look**, review the permissions, and click **Install**.

HSBots declares `autoload 1`, so it starts automatically on each character once enabled in **My add-ons**. You can also run it manually with:

```text
/lua run hsbots
```

## Commands

| Command | Description |
|---|---|
| `/aca <cmd>` | Run `<cmd>` on all other connected peers |
| `/acaa <cmd>` | Run `<cmd>` on all connected peers including yourself |
| `/acg <cmd>` | Run `<cmd>` on other connected peers in your group |
| `/acga <cmd>` | Run `<cmd>` on connected peers in your group including yourself |
| `/acz <cmd>` | Run `<cmd>` on other connected peers in your current zone |
| `/acza <cmd>` | Run `<cmd>` on connected peers in your current zone including yourself |
| `/acgz <cmd>` | Run `<cmd>` on other connected peers in your group and current zone |
| `/acgza <cmd>` | Run `<cmd>` on connected peers in your group and current zone including yourself |
| `/act <peer> <cmd>` / `/actell <peer> <cmd>` | Run `<cmd>` on one peer |
| `/actexec <cmd>` | Run `<cmd>` locally |
| `/aclist` | List connected peers |
| `/acalias <alias> <cmd>` | Run `<cmd>` on peers in an alias group (`peer_aliases.ini`) |
| `/acreloadaliases` | Reload `peer_aliases.lua` |
| `/achelp` | Toggle the `/ac` command help window |
| `/savepeerui` | Save current layout and options |
| `/peerui importprofile <char>` | Import saved options/sort order from another character |

Settings are saved per character inside Hailstone's script config directory (`scripts/config/hsbots/peer_ui_config.lua` and `peer_aliases.lua`) using `mq.pickle` and `loadfile`.

## Changes from EZBots

- Uses Hailstone's `actors` mesh with a `Foreground` message calling `/foreground` instead of `/dex <name> /foreground`.
- Removed the Win32 `EverQuest.HWND` gate so it works on all Hailstone platforms and headless boxes.
- Replaced `mq.set` with a local helper in `commons/utils.lua`.
- Adapted ImGui calls for Hailstone's `ui`/`ImGui` bindings (`SetWindowFontScale`, `BeginTable` in the sort editor, `GetContentRegionAvail`).
- Fixed `Begin` return-value handling, `TableSetupColumn` argument order, and `Me.Combat` fallback booleans.
- Runs peer maintenance from the main loop instead of a `#*#` chat event hook.
- Uses `mq.gettime()` for the 200 ms publish interval instead of 1-second `os.time()`.
- Removed unused `commons/zep.lua` and `mq.Icons` dependencies.

## Permissions

HSBots declares `read,commands,target,actions,move,chat,ui`:

- `read` — read peer stats (HP, mana, endurance, pet HP, AA, tribute, target, combat, casting, zone, distance, group)
- `commands` — register `/ac*` and `/peerui` commands, invite/raid/group roles, `/foreground`
- `target` — right-click Target and forwarded `/target` commands
- `move` — right-click Follow/Nav/Camp and forwarded movement commands
- `actions` & `chat` — **only** so commands you explicitly send through `/aca`, `/acaa`, `/acg`, `/acz`, `/act`, or `/acalias` (like `/aca /say ...` or `/acg /cast ...`) are allowed to run; HSBots never speaks or casts on its own
- `ui` — draw the HSBots switcher, AA totals, sort editor, and `/achelp` windows

## Credits

Ported from EZBots. `commons/dkjson.lua` is David Kolf's JSON module (MIT).
