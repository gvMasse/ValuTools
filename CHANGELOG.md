# Changelog

All notable changes to ElvUI_ValuTools are documented here.
Generated from [Conventional Commits](https://www.conventionalcommits.org/).


## [0.4.0](https://github.com/gvMasse/ValuTools/compare/v0.1.0...v0.4.0) (2026-03-15)


### ✨ Features

* ability timeline new layout, buff reminders overhaul, private aura borders, CDM external ([f794c74](https://github.com/gvMasse/ValuTools/commit/f794c74e03d8ac661d1e922565fe190b87628011))
* buff reminders, portrait overlays, my-media, damage meter; fix stagger text + LFG sound ([6453ddb](https://github.com/gvMasse/ValuTools/commit/6453ddb880d52b0e16b73eb9dbbe57b003ec4ccb))
* **class-resources:** Monk stagger tick damage and percent overlay ([9f04638](https://github.com/gvMasse/ValuTools/commit/9f04638a30ca3c68eb1d324fa90d8556fcbddd8b))
* **cooldown-manager:** per-viewer settings and ElvUI movers ([ea0e996](https://github.com/gvMasse/ValuTools/commit/ea0e9968b0c0e4c83e8910bd8b3d83f22a28981c))
* **cooldown-manager:** skin BuffBarCooldownViewer bars and texts ([f8770db](https://github.com/gvMasse/ValuTools/commit/f8770db0d0187b1cebaefbb74560c51b7b4663c7))
* **detached-debuffs:** add configurable anchor point option ([b60f652](https://github.com/gvMasse/ValuTools/commit/b60f65281d9720c56af516ef2599629ee2c38f10))
* multi-module improvements from feedback ([835fd87](https://github.com/gvMasse/ValuTools/commit/835fd87cb2122f1270aae57cb0292f7515ddfa11))
* **private-auras:** new Private Auras module ([156e7f2](https://github.com/gvMasse/ValuTools/commit/156e7f2783cb66ea19b653d8fe7488d6a0581097))
* ValuTools mover filter, PrivateAuras tanks + border, BuffReminders expansion ([68759f4](https://github.com/gvMasse/ValuTools/commit/68759f43681b145e331d650db6c69780dd5e7d2f))


### 🐛 Bug Fixes

* **ability-timeline:** supOverlay frame for support textures, improve CD format ([44bf107](https://github.com/gvMasse/ValuTools/commit/44bf107093b065c6b83c893807bd3e5f72b1d3f2))
* add debug slash commands; cooldown icon resize; gitignore ([fb49781](https://github.com/gvMasse/ValuTools/commit/fb4978181feaa2d6fa178bb78345389b9cc64966))
* buff reminders combat lockdown, checkSelf scope, empty squares ([15d9c9d](https://github.com/gvMasse/ValuTools/commit/15d9c9d7e349d01b58222dcf21f087d9799507f1))
* **ci:** apply stylua formatting and update DamageMeter module ([c031c4d](https://github.com/gvMasse/ValuTools/commit/c031c4d92695e0bfcf75f86bc6079347f605bfd3))
* **ci:** install luacheck via luarocks instead of apt ([bf34c4a](https://github.com/gvMasse/ValuTools/commit/bf34c4ad0f3a80ec1f41e50d3a0a3a9d417eee35))
* **class-resources,cooldown-manager:** stagger text + CDM polish ([279551a](https://github.com/gvMasse/ValuTools/commit/279551a2848be2cbaf82e741f98ade382a3d0372))
* **class-resources:** attach stagger overlay texts to stagger bar ([6a39cb7](https://github.com/gvMasse/ValuTools/commit/6a39cb7f7b8164592e1eb396636b4aef9c15da96))
* **dmg:** improve /vtdmg to test confirmed DamageMeter global and session windows ([910051a](https://github.com/gvMasse/ValuTools/commit/910051a8fdead235d6f7b3b498152b3c64569e49))
* friendly nameplates master CVar bug; WQ popup scan improvements ([238600d](https://github.com/gvMasse/ValuTools/commit/238600dde8eb118c17d92c8ce0c3c4c59ba53028))
* guard NamePlateUnitFrameMixin.OnUnitSet nil check ([c4b1100](https://github.com/gvMasse/ValuTools/commit/c4b11007d550f7652b616ee76808155704834667))
* guard slot>0 in vehicle bar; extend name-only hook to players ([9565cdb](https://github.com/gvMasse/ValuTools/commit/9565cdbef06ef03f8d5cd32d10271aea23f77172))
* **hooks:** prevent pre-commit failure when no Lua files are staged ([57a9d4b](https://github.com/gvMasse/ValuTools/commit/57a9d4b6f9103851a4c8f1645bd1a96b03d29f42))
* **multiple:** buff reminders lockdown, timeline icons, damage meter skin ([03930b9](https://github.com/gvMasse/ValuTools/commit/03930b9908d02fc5f7a8d489fdfa7777552574e5))
* MyMedia teal names, stagger text, portrait overlay, CDM cmd, damage meter, buff reminders ([5f05c09](https://github.com/gvMasse/ValuTools/commit/5f05c09cdc3130469083551ad862e8aa1e21ddb0)), closes [#52](https://github.com/gvMasse/ValuTools/issues/52)
* portrait crash, BR combat lockdown, private aura borders, loot history ([b621a79](https://github.com/gvMasse/ValuTools/commit/b621a7916cec191bc2629beabe4ae04102fc3a42))
* restore correct vehicle slot math; add NPC name-only hook ([47b42e4](https://github.com/gvMasse/ValuTools/commit/47b42e45cc5520987a5f83b77e49825fbc173862))
* round-3 fixes — vendor, vehicle, nameplates, timeline queue ([c98a1fe](https://github.com/gvMasse/ValuTools/commit/c98a1fe1983cf5db37734afa5ba2aa9f7ef6ea72))
* scan non-empty bonus bar slots; add hideBar1 option ([fe4d92b](https://github.com/gvMasse/ValuTools/commit/fe4d92b9abb5d1433b62127fa16b72c432014642))
* stagger text (Method 3), buff reminders spec gates + paladin rites, loot history reopen ([5c7670b](https://github.com/gvMasse/ValuTools/commit/5c7670bba7098d77047add57831d1652328ec39e))
* syntax error in Core.lua line 150 crashing entire addon ([ffdb2cf](https://github.com/gvMasse/ValuTools/commit/ffdb2cf0b25f7d3206a47dcab0079e3d601aa87f))
* vendor async load, vehicle bonus bar slots, nameplate timing, new debug cmds ([5a53d0a](https://github.com/gvMasse/ValuTools/commit/5a53d0aa7689dbe3563cb70795dd0fcc84a593c2))
* vendor name from link; expanded vehicle skyriding debug ([e8c2972](https://github.com/gvMasse/ValuTools/commit/e8c2972a33d1c93a3d7a17bae1801fe667bc2fd4))

## [0.3.0](https://github.com/gvMasse/ValuTools/compare/v0.1.0...v0.3.0) (2026-03-15)


### ✨ Features

* ability timeline new layout, buff reminders overhaul, private aura borders, CDM external ([f794c74](https://github.com/gvMasse/ValuTools/commit/f794c74e03d8ac661d1e922565fe190b87628011))
* buff reminders, portrait overlays, my-media, damage meter; fix stagger text + LFG sound ([6453ddb](https://github.com/gvMasse/ValuTools/commit/6453ddb880d52b0e16b73eb9dbbe57b003ec4ccb))
* **class-resources:** Monk stagger tick damage and percent overlay ([9f04638](https://github.com/gvMasse/ValuTools/commit/9f04638a30ca3c68eb1d324fa90d8556fcbddd8b))
* **cooldown-manager:** per-viewer settings and ElvUI movers ([ea0e996](https://github.com/gvMasse/ValuTools/commit/ea0e9968b0c0e4c83e8910bd8b3d83f22a28981c))
* **cooldown-manager:** skin BuffBarCooldownViewer bars and texts ([f8770db](https://github.com/gvMasse/ValuTools/commit/f8770db0d0187b1cebaefbb74560c51b7b4663c7))
* **detached-debuffs:** add configurable anchor point option ([b60f652](https://github.com/gvMasse/ValuTools/commit/b60f65281d9720c56af516ef2599629ee2c38f10))
* multi-module improvements from feedback ([835fd87](https://github.com/gvMasse/ValuTools/commit/835fd87cb2122f1270aae57cb0292f7515ddfa11))
* **private-auras:** new Private Auras module ([156e7f2](https://github.com/gvMasse/ValuTools/commit/156e7f2783cb66ea19b653d8fe7488d6a0581097))
* ValuTools mover filter, PrivateAuras tanks + border, BuffReminders expansion ([68759f4](https://github.com/gvMasse/ValuTools/commit/68759f43681b145e331d650db6c69780dd5e7d2f))


### 🐛 Bug Fixes

* **ability-timeline:** supOverlay frame for support textures, improve CD format ([44bf107](https://github.com/gvMasse/ValuTools/commit/44bf107093b065c6b83c893807bd3e5f72b1d3f2))
* add debug slash commands; cooldown icon resize; gitignore ([fb49781](https://github.com/gvMasse/ValuTools/commit/fb4978181feaa2d6fa178bb78345389b9cc64966))
* buff reminders combat lockdown, checkSelf scope, empty squares ([15d9c9d](https://github.com/gvMasse/ValuTools/commit/15d9c9d7e349d01b58222dcf21f087d9799507f1))
* **ci:** apply stylua formatting and update DamageMeter module ([c031c4d](https://github.com/gvMasse/ValuTools/commit/c031c4d92695e0bfcf75f86bc6079347f605bfd3))
* **ci:** install luacheck via luarocks instead of apt ([bf34c4a](https://github.com/gvMasse/ValuTools/commit/bf34c4ad0f3a80ec1f41e50d3a0a3a9d417eee35))
* **class-resources,cooldown-manager:** stagger text + CDM polish ([279551a](https://github.com/gvMasse/ValuTools/commit/279551a2848be2cbaf82e741f98ade382a3d0372))
* **class-resources:** attach stagger overlay texts to stagger bar ([6a39cb7](https://github.com/gvMasse/ValuTools/commit/6a39cb7f7b8164592e1eb396636b4aef9c15da96))
* **dmg:** improve /vtdmg to test confirmed DamageMeter global and session windows ([910051a](https://github.com/gvMasse/ValuTools/commit/910051a8fdead235d6f7b3b498152b3c64569e49))
* friendly nameplates master CVar bug; WQ popup scan improvements ([238600d](https://github.com/gvMasse/ValuTools/commit/238600dde8eb118c17d92c8ce0c3c4c59ba53028))
* guard NamePlateUnitFrameMixin.OnUnitSet nil check ([c4b1100](https://github.com/gvMasse/ValuTools/commit/c4b11007d550f7652b616ee76808155704834667))
* guard slot>0 in vehicle bar; extend name-only hook to players ([9565cdb](https://github.com/gvMasse/ValuTools/commit/9565cdbef06ef03f8d5cd32d10271aea23f77172))
* **hooks:** prevent pre-commit failure when no Lua files are staged ([57a9d4b](https://github.com/gvMasse/ValuTools/commit/57a9d4b6f9103851a4c8f1645bd1a96b03d29f42))
* **multiple:** buff reminders lockdown, timeline icons, damage meter skin ([03930b9](https://github.com/gvMasse/ValuTools/commit/03930b9908d02fc5f7a8d489fdfa7777552574e5))
* MyMedia teal names, stagger text, portrait overlay, CDM cmd, damage meter, buff reminders ([5f05c09](https://github.com/gvMasse/ValuTools/commit/5f05c09cdc3130469083551ad862e8aa1e21ddb0)), closes [#52](https://github.com/gvMasse/ValuTools/issues/52)
* portrait crash, BR combat lockdown, private aura borders, loot history ([b621a79](https://github.com/gvMasse/ValuTools/commit/b621a7916cec191bc2629beabe4ae04102fc3a42))
* restore correct vehicle slot math; add NPC name-only hook ([47b42e4](https://github.com/gvMasse/ValuTools/commit/47b42e45cc5520987a5f83b77e49825fbc173862))
* round-3 fixes — vendor, vehicle, nameplates, timeline queue ([c98a1fe](https://github.com/gvMasse/ValuTools/commit/c98a1fe1983cf5db37734afa5ba2aa9f7ef6ea72))
* scan non-empty bonus bar slots; add hideBar1 option ([fe4d92b](https://github.com/gvMasse/ValuTools/commit/fe4d92b9abb5d1433b62127fa16b72c432014642))
* stagger text (Method 3), buff reminders spec gates + paladin rites, loot history reopen ([5c7670b](https://github.com/gvMasse/ValuTools/commit/5c7670bba7098d77047add57831d1652328ec39e))
* syntax error in Core.lua line 150 crashing entire addon ([ffdb2cf](https://github.com/gvMasse/ValuTools/commit/ffdb2cf0b25f7d3206a47dcab0079e3d601aa87f))
* vendor async load, vehicle bonus bar slots, nameplate timing, new debug cmds ([5a53d0a](https://github.com/gvMasse/ValuTools/commit/5a53d0aa7689dbe3563cb70795dd0fcc84a593c2))
* vendor name from link; expanded vehicle skyriding debug ([e8c2972](https://github.com/gvMasse/ValuTools/commit/e8c2972a33d1c93a3d7a17bae1801fe667bc2fd4))

---

_Releases from v0.3.0 onward are generated automatically via `npm run release`._

---

## [0.2.0] — 2026-03-12

### ✨ Features

- **Private Auras** — New module: reposition private aura icons to a freely placed ElvUI mover frame; configurable icon size, max icons, growth direction, spacing, cooldown swipe, countdown number, and border scale
- **Ability Timeline** — Support icons display danger, dispel, and role indicators alongside each ability icon via `SetEventIconTextures`
- **Friendly Nameplates** — Name-only nameplates for friendly players and NPCs with class colors and instance-gating

### 🐛 Bug Fixes

- **Cooldown Manager** — Swipe animation now correctly covers the icon area using explicit `SetPoint(TOPLEFT/BOTTOMRIGHT)` anchoring
- **Ability Timeline** — Fixed support icons not showing after incorrect post-`SetEventIconTextures` `GetAlpha()` call on tainted values

### ♻️ Refactoring

- **Cooldown Manager** — Extended skinning to `BuffBarCooldownViewer` (Tracked Bars / External Defensives): strip Blizzard overlay atlases, `normTex` fill, pixel border via GlobalStyle, `OnAcquireItemFrame` hook; configurable name and timer text sizes
- Removed **AutoMarker**, **CastBarColors**, and **VendorListView** modules (blocked by 12.x protections or taint)

---

## [0.1.0] — 2026-02-24

### ✨ Features
- **SoundAlerts** — Play custom sounds on ready checks and group queue pops; preset or custom sound kit IDs
- **FriendlyNameplates** — Show name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context
- Icon size and text position/size options across all modules that render icons (ClassResources, VendorListView, CooldownManagerCenter, AbilityTimeline, VehicleBar)
- Options UI switched from tab layout to sidebar tree layout

### 🐛 Bug Fixes
- **VendorListView** — Rewrote item data fetching with 3-tier fallback for 12.x (`C_MerchantFrame` → legacy global → link + `C_Item.GetItemInfo`); increased bottom clearance to avoid overlapping the gold display
- **VehicleBar** — Switched keybind font to `NumberFontNormal` with explicit white `SetTextColor`; fixed nil-safety on `ADDON_FONT` fallback
- **HideWQPopup** — Extended suppression ticker to 30s; added speculative 12.x frame names; added `ScanParentForBanners` to catch renamed children
- **FriendlyNameplates** — Added `nameplateStyle` cycling trick for immediate CVar effect without zone change; corrected CVar names; added init delay for apply-on-load
- **AbilityTimeline** — Replaced position logic with clamped 10-second sliding window (abilities park at entry edge until their final 10s, then slide to 0); track now hides automatically outside encounters; fixed threshold fallback `or 30` → `or 10`
