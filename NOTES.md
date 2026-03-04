# ElvUI_ValuTools — Dev Notes

## Useful Links

- [ElvUI Wiki](https://github.com/tukui-org/ElvUI/wiki)
- [Patch 12.0.0 API Changes](https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes)

---

## Features

- **Global Style** — Shared border/background colors, font, outline, shadow, and texture applied to all ValuTools frames
- **Class Resources** — Custom class resource bar with per-resource colors, icon size, and label positioning
- **Detachable Debuffs** — Move the player debuff list to a freely positioned frame
- **Detachable Portraits** — Detach player and target portraits into resizable, repositionable frames
- **Custom Backgrounds** — Freely placed background panels with configurable size, color, border, and strata
- **Vendor List View** — Replace the merchant grid with a scrollable list showing item type, price, and known status; configurable row height, icon size, and font sizes
- **Hide WQ Popups** — Suppress the world quest auto-tracking popup and banner when entering a WQ area
- **Hide Event Toasts** — Suppress ElvUI's EventToastManagerFrame popups (level-up, XP milestones, quest banners, etc.)
- **Boss Banner Hider** — Hide the animated boss-defeated banner after kills
- **Vehicle Bar** — Custom action bar that appears when entering a vehicle or override bar state
- **Cooldown Manager Skin** — Square icons, centered rows, and custom text positioning for Blizzard's Cooldown Manager
- **Cast Bar Colors** — Color enemy cast bars based on interruptibility and interrupt cooldown availability
- **Ability Timeline** — Custom ElvUI-styled encounter ability timeline with configurable icon size, text, and track geometry
- **Sound Alerts** — Play custom sounds on ready checks and group queue pops; preset or custom sound kit IDs
- **Friendly Nameplates** — Show name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context
- **Loot Roll History Hider** — Auto-close the loot roll history frame that appears after boss fights

---

## Bug Fixes

***All debug info are in screenshots in `~/Downloads`.***
***All is needed to analyze and edit is either in `~/Downloads`, in `Projects/snippets/wow_addons` or on the web (either with usefull links or google search).***

- [ ] **Global style** [P3] — Fixed LSM pickers: changed `lsm:List()` → `lsm:HashTable()` so picker shows names not numbers. Border texture removed from description (not useful per user). Needs in-game verify. [updated]
- [ ] **Ability Timeline** [P3] — EJ mechanic flags implemented via `C_EncounterJournal`. Needs in-encounter test. [updated]
- [ ] **Friendly Nameplates** [P1] — Crash fixed (pcall on all hooks). NPC names still only show when targeted — NamePlateUnitFrameMixin hook may not be effective in 12.x; needs in-game test with error watch to see if pcall catches something. [updated]
- [ ] **logo** [P3] — Logo widened to full-width, title uses `fontSize="large"` description. Needs in-game verify. [updated]

---

## Improvements (TODO)

- [ ] **Auto Marker** - ***Don't know how fesable this is, treat this after all other features and bugs are resolved.*** **Only for Mythic+.** Would want a module that auto mark the tank and some enemy npcs once pulled. Should be able to define a marker priority (like default blue for tank, rest for npcs but should be able to define like which for tank and which marker should be used first to last). Tank sould be marked on start of Mythic+ dungeon. Npcs Marker should be on the ones that casts something once they are in combat with us and marker should not move from a target unless targeted npc dies or leave combat.[instance][combat]

---

## Tag Reference

### Priority
| Tag | Meaning |
|-----|---------|
| `[P1]` | Broken — module does not work at all |
| `[P2]` | Partial — works but noticeably wrong |
| `[P3]` | Polish — cosmetic or nice-to-have improvement |

### Status
| Tag | Meaning |
|-----|---------|
| `[new]` | First time reporting this issue |
| `[same as before]` | Unchanged since last test cycle |
| `[updated]` | Same issue but new info added (screenshot, debug output, etc.) |
| `[fixed]` | Confirmed working — ready to mark done |

### Context (optional, append when relevant)
| Tag | Meaning |
|-----|---------|
| `[open world]` | Occurred in open world |
| `[instance]` | Occurred inside a dungeon or raid |
| `[combat]` | Occurred during combat |
| `[skyriding]` | Occurred while skyriding |

### Screenshot types
| Tag | Meaning |
|-----|---------|
| `debug` | Screen of result for /vt scripts |
| `ui` | Screen of UI display |

---
