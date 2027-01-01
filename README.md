# ElvUI_ValuTools

Quality-of-life tools for [ElvUI](https://github.com/tukui-org/ElvUI) by Valu.
Requires **ElvUI** and **World of Warcraft 12.x** (Retail).

---

## Features

| Module | Description |
|---|---|
| **Global Style** | Shared border/background color, font, outline, shadow, and texture applied to all ValuTools frames |
| **Class Resources** | Custom class resource bar with per-resource colors, icon size, and label positioning |
| **Detachable Debuffs** | Move the player debuff list to a freely positioned frame |
| **Detachable Portraits** | Detach player and target portraits into resizable, repositionable frames; overlays cast icon, stance icon, or class icon |
| **Custom Backgrounds** | Freely placed background panels with configurable size, color, border, and strata |
| **Vehicle Bar** | Custom action bar that appears when entering a vehicle or override bar state |
| **Cooldown Manager** | Square icons, centered rows, custom text positioning, and Tracked Bar skinning for Blizzard's Cooldown Manager; edit its spell lists, order and layouts from the options |
| **Edit Mode** | ElvUI movers for the quest tracker, armor durability, vehicle seats and other Edit Mode-only elements; switch, create, import and export Edit Mode layouts |
| **Ability Timeline** | ElvUI-styled encounter ability timeline; includes a pull-countdown overlay for manual pull timers, M+ key starts, and arena/scenario built-in countdowns |
| **Cast Colors** | Colors enemy cast bars based on your interrupt cooldown state; shows a tick mark on the bar where your kick comes off cooldown |
| **Sound Alerts** | Custom sounds for ready checks, queue pops, and Bloodlust/Heroism; suppress raid warning audio; configurable timer bar overlay |
| **Floating Combat Text** | Override `WorldTextScale_v2` and `WorldTextScreenY_v2` to control floating combat text size and vertical position |
| **Buff Reminders** | Icon reminders for missing raid buffs and personal consumables with per-spec filtering and combat gating, laid out in a line or a grid; optional healer mana bar, attached to it or on its own mover |
| **Friendly Nameplates** | Name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context |
| **Blizzard UI Tweaks** | Hide boss banners and M+ end banners; suppress world quest tracking popups; hide event toast notifications; hide the extra spec change bar; reanchor unit frame info panel; dim non-targeted enemy nameplates; block the loot roll window from auto-opening (open it manually from a chat `[View Loot Rolls]` link; `/vt rolls` prints Blizzard's own command for it) |
| **Vendor Quick Buy** | Hold a modifier to buy a vendor item without the confirmation popup, or hold another to choose a quantity (more than one stack) and buy it all with a single click |
| **Group Kicks** | A list of your group's interrupts in Mythic dungeons: each member's kick as an icon (greyed with a timer while down) next to their class-colored name, read from Blizzard's damage meter data so nobody else needs any addon; optional own-interrupt row, mover, and full font/size/color options |
| **Boss Mod Tweaks** | Hide the BigWigs "Who Has a Key?" frame; suppress BigWigs message overlays; hide BigWigs dungeon-name labels in the Mythic+ weekly panel |
| **Healer Layout** | While in a healer spec, show yourself in the party frames (solo too) and reduce the player frame to its power bar |
| **Damage Meter** | Up to four meter windows over Blizzard's own damage meter data: 11 views, segments, fight time, death recap, ElvUI datatext header/footer, right-click type picker |
| **Mythic+ Timer** | Compact key timer: chest pace colors and ticks, deaths, boss kill times, enemy forces with a current-pull overlay and their text in, over or under the bar; the final times stay on screen until you leave the dungeon; every block can be reordered or hidden |
| **Lockouts** | One column per character: keystone, Great Vault progress, raid and dungeon lockouts with killed bosses (`/vt saved` or a datatext) |
| **Loot Council** | Answer and vote in RCLootCouncil or SimpleLootCouncil sessions, or lead one yourself, without either addon installed |
| **Release Guard** | Near a boss, Release Spirit needs a modifier held for a moment, so a misclick can't waste a battle res |
| **Bonus Roll Confirm** | Confirmation popup before a bonus roll is spent |
| **Alert Frame Direction** | Force ElvUI's loot/alert frames to always grow up or down |
| **Group Finder Counts** | Keeps the tank/healer/damage counts of your own group finder listing up to date |
| **Macro Binds** | Bind keys straight to macro text, usable in combat |
| **Ready Check Icons** | Our own check, cross and question mark for the ready check on ElvUI's party and raid frames |
| **Split Cast Bar** | Unit frame cast bars as a thin bar with the icon, spell name and time in their own strip under it, chosen per frame |
| **Chat Tabs** | A backdrop behind each chat tab, in a row that follows the chat's edges, scrolls with the mouse wheel and lists every tab under a button |
| **Tags** | Extra ElvUI tags: instance-safe names, names with raid markers, health/power texts that hide at zero |
| **Addon Tweaks** | Workarounds for bugs in other addons (Details, Immersion, TrueStatValues, WindTools) and in ElvUI's aura layout |
| **Auto Logger** | Automatically start combat logging at the beginning of a raid pull timer or M+ countdown and stop when the encounter or run ends |

---

## Requirements

- [ElvUI](https://github.com/tukui-org/ElvUI) (latest)
- World of Warcraft 12.x Retail

---

## Installation

1. Download `ElvUI_ValuTools-<version>.zip` from the [latest release](https://github.com/gvMasse/ValuTools/releases/latest)
   (not the "Source code" zip).
2. Extract it into `World of Warcraft/_retail_/Interface/AddOns/`. It contains the `ElvUI_ValuTools`
   folder, ready to use.
3. Restart the game or `/reload`, then configure it in **ElvUI → Plugins → ValuTools** (or `/vt`).

To update, delete the old `ElvUI_ValuTools` folder and extract the new zip.

---

## Configuration

All settings are accessible via the ElvUI options panel:

```
/ec  →  Plugins  →  ValuTools
```

Each module can be toggled independently. Frames that use the ElvUI mover system
can be repositioned by unlocking ElvUI movers (`/moveui`).

### Commands

| Command | What it does |
|---|---|
| `/vt` | Open the ValuTools options |
| `/vt help` | List every command |
| `/vt lc` | Show the Loot Council window |
| `/vt saved` | Toggle the Lockouts panel |
| `/vt log` | Start combat logging now |
| `/vt rolls` | Show how to open Blizzard's loot roll window |

---

## Development

Setup, linting, commit format, testing and releasing are in [CONTRIBUTING.md](CONTRIBUTING.md).

---

## License

All rights reserved — personal project, not open for redistribution.
