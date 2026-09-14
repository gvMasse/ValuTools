# Current Release

Mirrors the newest version section from [CHANGELOG.md](CHANGELOG.md) — what's actually
in the version you have installed, nothing older. For full release history, see
CHANGELOG.md instead; this file always describes exactly one version.

> **Stale as of 2026-09-14**: this is still the v0.4.0 entry (2026-03-15) because
> `npm run release` hasn't been run since — 30+ `feat`/`fix` commits have landed on
> `main` after it without a version bump. Run a release (see CONTRIBUTING.md
> "Releasing") to bring both this file and CHANGELOG.md current.

## [0.4.0](https://github.com/gvMasse/ValuTools/compare/v0.1.0...v0.4.0) (2026-03-15)

### ✨ Features

- ability timeline new layout, buff reminders overhaul, private aura borders, CDM external
- buff reminders, portrait overlays, my-media, damage meter; fix stagger text + LFG sound
- **class-resources:** Monk stagger tick damage and percent overlay
- **cooldown-manager:** per-viewer settings and ElvUI movers
- **cooldown-manager:** skin BuffBarCooldownViewer bars and texts
- **detached-debuffs:** add configurable anchor point option
- multi-module improvements from feedback
- **private-auras:** new Private Auras module
- ValuTools mover filter, PrivateAuras tanks + border, BuffReminders expansion

### 🐛 Bug Fixes

- **ability-timeline:** supOverlay frame for support textures, improve CD format
- add debug slash commands; cooldown icon resize; gitignore
- buff reminders combat lockdown, checkSelf scope, empty squares
- **ci:** apply stylua formatting and update DamageMeter module
- **ci:** install luacheck via luarocks instead of apt
- **class-resources,cooldown-manager:** stagger text + CDM polish
- **class-resources:** attach stagger overlay texts to stagger bar
- **dmg:** improve /vtdmg to test confirmed DamageMeter global and session windows
- friendly nameplates master CVar bug; WQ popup scan improvements
- guard NamePlateUnitFrameMixin.OnUnitSet nil check
- guard slot>0 in vehicle bar; extend name-only hook to players
- **hooks:** prevent pre-commit failure when no Lua files are staged
- **multiple:** buff reminders lockdown, timeline icons, damage meter skin
- MyMedia teal names, stagger text, portrait overlay, CDM cmd, damage meter, buff reminders
- portrait crash, BR combat lockdown, private aura borders, loot history
- restore correct vehicle slot math; add NPC name-only hook
- round-3 fixes — vendor, vehicle, nameplates, timeline queue
- scan non-empty bonus bar slots; add hideBar1 option
- stagger text (Method 3), buff reminders spec gates + paladin rites, loot history reopen
- syntax error in Core.lua line 150 crashing entire addon
- vendor async load, vehicle bonus bar slots, nameplate timing, new debug cmds
- vendor name from link; expanded vehicle skyriding debug
