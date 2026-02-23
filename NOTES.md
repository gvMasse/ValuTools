# ElvUI_ValuTools — Dev Notes

## Useful Links

- [Patch 12.0.0 API Changes](https://warcraft.wiki.gg/wiki/Patch_12.0.0/API_changes)

---

## Features

- **Global Style** — Shared border and background colors applied to all ValuTools frames
- **Class Resources** — Custom class resource bar with per-resource colors, icon size, and label positioning
- **Detachable Debuffs** — Move the player debuff list to a freely positioned frame
- **Detachable Portraits** — Detach player and target portraits into resizable, repositionable frames
- **Custom Backgrounds** — Freely placed background panels with configurable size, color, border, and strata
- **Vendor List View** — Replace the merchant grid with a scrollable list showing item type, price, and known status; configurable row height, icon size, and font sizes
- **Hide WQ Popups** — Suppress the world quest auto-tracking popup and banner when entering a WQ area
- **Vehicle Bar** — Custom action bar that appears when entering a vehicle or override bar state
- **Cooldown Manager Skin** — Square icons, centered rows, and custom text positioning for Blizzard's Cooldown Manager
- **Cast Bar Colors** — Color enemy cast bars based on interruptibility and interrupt cooldown availability
- **Ability Timeline** — Custom ElvUI-styled encounter ability timeline with configurable icon size, text, and track geometry
- **Sound Alerts** — Play custom sounds on ready checks and group queue pops; preset or custom sound kit IDs
- **Friendly Nameplates** — Show name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context

---

## Bug Fixes

- [ ] **Vendor Module** — Still nothing showing and blocking a little at the bottom overlaping with gold
- [ ] **Vehicle Bar Module** — Same issues, no spell showing, no texts showing, still a biger bap between the two elements in the middle, maybe consider revert back to old method when it was showing ? (ui-12.png)
- [ ] **Hide WQ Popup Module** — Still not fixed, showing again
- [x] **Overall — Icon/text options** — All modules with icons now have icon size and text position/size options (ClassResources, VendorListView, CooldownManagerCenter, AbilityTimeline, VehicleBar)
- [ ] **Overall — Centered spacing (even count)** — not working properly still (ui-12.png)
- [ ] **Friendly Nameplates Instanced** — not working at all (ui-11.png)
- [ ] **Ability Timeline** — Skinning is great, some symbols ( symbole for tank, heal mecanics for exemple ) does not attach to the corresponding icons, bar should only show when event is registered, should be able to move the possition of the Ability Timeline in x/y (from anchor to screen), the bar should only have the duration of the abilities that have 10 sec left, more should be on one side of the bar, then go through the bar when 10 to 0 and disapear when itting 0 (ui-10.png)

### Round 2 fixes (pending in-game test)
- [x] **Vendor Module** — Rewrote `GetMerchantItemData` with 3-tier fallback (C_MerchantFrame → legacy global → link+C_Item.GetItemInfo); increased bottom clearance 62→80px
- [x] **Vehicle Bar Module** — Switched keybind font to `NumberFontNormal`; added explicit `SetTextColor(1,1,1)` for both keybind and count; fixed `ADDON_FONT` nil-safety fallback
- [x] **Hide WQ Popup Module** — Extended ticker to 30s; added speculative 12.x frame names; added `ScanParentForBanners` to catch renamed children
- [x] **Friendly Nameplates** — Added `nameplateStyle` cycling trick (`ReloadNP`) for immediate CVar effect; added `C_Timer.After(2, RefreshState)` on init; corrected CVar names
- [x] **Ability Timeline** — Replaced position logic with clamped 10s sliding window (icons park at entry edge until final 10s); track now hides when no active events (only shows during encounters); fixed `or 30` → `or 10` fallback and updated option description
---

## TODO

- [ ] **Overall** — When spacing is involved with an even number of elements in a centered horizontal layout, the center gap can show as 2px instead of 1px due to sub-pixel rounding
- [ ] **Ability Timeline** — Icons not fully ElvUI-styled; timeline bar orientation and sizing need polish; check `snippets/wow_addons/AbilityTimeline` for reference implementation
