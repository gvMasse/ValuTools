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
- **Private Auras** — Reposition private aura icons to a freely placed ElvUI mover frame; configurable icon size, max icons, growth direction, spacing, countdown swipe, countdown number, and border scale

---

## To Test

### Cooldown Manager — Tracked Bars (`BuffBarCooldownViewer`) `[new]`
- Open Cooldown Manager, switch to the Auras tab and enable some Tracked Cooldowns
- Trigger an external defensive / tracked cooldown on the player
- **Expected**: bar fill uses ElvUI normTex (flat, solid), Blizzard overlay atlases hidden, pixel border visible, ability name and timer use configured font sizes
- Confirm the "Tracked Bars" options section in ValuTools → Cooldown Manager updates text size in real time
- Confirm `Skin Bars` toggle strips / restores Blizzard textures

### Private Auras `[new]`
- Enable in ValuTools → Private Auras; confirm the ElvUI mover "Private Auras" appears when frames are unlocked
- Move the mover to a desired position; confirm position persists after `/reload`
- Trigger an encounter with private auras (e.g. enter a M+ with BigWigs loaded, or use BigWigs test mode `/bwtest`)
- **Expected**: private aura icons appear at the mover position, not at their default screen location
- Test Growth Direction (Right / Left / Up / Down) — icons chain correctly
- Test Icon Size, Max Icons, Spacing — layout updates immediately
- Test Show Cooldown Swipe / Show Countdown Number / Border Scale — apply on change
- Disable the module — confirm icons revert to Blizzard/BigWigs default position

---

## Issues

_No issues reported. Yet..._

---

## Improvements

- [x] **Cooldown Manager** - Add ElvUI Style skinning and customization to `BuffBarCooldownViewer` (Tracked bars / External Defensives): strip Blizzard overlays, normTex fill, pixel border, configurable Name Text Size and Timer Text Size. Also hooks `OnAcquireItemFrame` for newly spawned bar frames.
- [ ] **Cooldown Manager** - Add the possibilities to place Cooldown Manager elements using custom ElvUI Movers
- [x] **Private Auras** - New `Modules/PrivateAuras.lua`: repositions private aura icons to an ElvUI mover frame; configurable icon size, max icons, growth direction, spacing, cooldown display, and border scale.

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
