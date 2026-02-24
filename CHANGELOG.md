# Changelog

All notable changes to ElvUI_ValuTools will be documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [Unreleased]

## [0.1.0] - 2026-02-24

### Added
- **SoundAlerts** — Play custom sounds on ready checks and group queue pops; preset or custom sound kit IDs
- **FriendlyNameplates** — Show name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context
- Icon size and text position/size options across all modules that render icons (ClassResources, VendorListView, CooldownManagerCenter, AbilityTimeline, VehicleBar)
- Options UI switched from tab layout to sidebar tree layout

### Fixed
- **VendorListView** — Rewrote item data fetching with 3-tier fallback for 12.x (`C_MerchantFrame` → legacy global → link + `C_Item.GetItemInfo`); increased bottom clearance to avoid overlapping the gold display
- **VehicleBar** — Switched keybind font to `NumberFontNormal` with explicit white `SetTextColor`; fixed nil-safety on `ADDON_FONT` fallback
- **HideWQPopup** — Extended suppression ticker to 30s; added speculative 12.x frame names; added `ScanParentForBanners` to catch renamed children
- **FriendlyNameplates** — Added `nameplateStyle` cycling trick for immediate CVar effect without zone change; corrected CVar names; added init delay for apply-on-load
- **AbilityTimeline** — Replaced position logic with clamped 10-second sliding window (abilities park at entry edge until their final 10s, then slide to 0); track now hides automatically outside encounters; fixed threshold fallback `or 30` → `or 10`
