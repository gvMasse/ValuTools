# Changelog

All notable changes to ElvUI_ValuTools are documented here.
Generated from [Conventional Commits](https://www.conventionalcommits.org/).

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
