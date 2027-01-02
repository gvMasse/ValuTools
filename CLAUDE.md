# ElvUI_ValuTools — Developer Reference

> Targets WoW 12.1 (TOC `Interface: 120100, 120105, 120107`) and ElvUI v16.05 (2026-12).
> This file records how each module works TODAY, the rules that keep it safe, and the dead ends
> not to retry. It is not a changelog: the story of how a fix was found lives in `git log -p`.
> Anything about another addon's internals (ElvUI, BigWigs, WindTools...) was true when read;
> those addons update often, so re-read their installed source before trusting a detail here.
> Keep it that way when editing: state the current behavior and the reason, drop the narrative.

---

## Rules

- Commits follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<scope>): <description>`,
  types `feat` · `fix` · `refactor` · `perf` · `style` · `docs` · `chore` · `test` · `revert`.
- **NEVER** add a `Co-Authored-By` trailer.
- A pre-commit hook runs `luacheck` and `stylua --check` on staged Lua. Run `luacheck .` and
  `stylua --check .` yourself before committing. Names used only by reference (C_ namespaces etc.)
  go in `.luacheckrc` read_globals.
- Size limits for new code and functions being edited: lines of 100 characters (comments exempt), functions
  of 50 lines, cyclomatic complexity 7. Exceptions: options tables, and code where no reasonable split
  exists. Older code over the limits is split only when it is being changed anyway, never in a mass cleanup
  (there are no automated tests). stylua wraps code at 100 (hook and CI check it); long texts it cannot wrap
  may go up to 160 (luacheck). Function size and complexity are not enforced; check complexity with
  `luacheck <file> --max-cyclomatic-complexity 7`.
- Runtime performance beats code cleanliness once the addon is loaded: in code that runs often (OnUpdate,
  tickers, UNIT_AURA...), avoid creating tables, closures or strings on each run, even if it reads less well.
- `WTF/` (SavedVariables) is read-only for us: read it to diagnose, never write to it.
- Never copy code from another addon. ElvUI's license reserves all rights; MPlusTimer and
  SimpleLootCouncil are All Rights Reserved. Reading them to learn what is possible or to match a
  wire format is fine; the implementation must be our own. Don't cite other addons as the source
  of a design in code comments.
- No debug slash commands. Diagnostics go through `VT:DebugPrint(moduleKey, msg)` (see Debug Mode).
- "NOT YET LIVE-CONFIRMED" marks code that was only checked by reading. Say so to the user too.

---

## Project Architecture

```
Core.lua       — VT module, sub-module registry, VT.API, debug gate, /vt command registry, options shell
Modules/*.lua  — one sub-module per file, loaded in TOC order (Tags.lua last)
Libs/          — embedded AceSerializer-3.0 (with its LICENSE) and LibDeflate (ElvUI ships AceComm only)
tools/generate-icons.js — draws every options tab icon and the ready check icons (node tools/generate-icons.js Media/Icons)
docs/loot-council-plan.md — Loot Council wire formats, phases and option parity
docs/addon-usage.md — the WindTools and Plumber features in use, should we ever replace some
```

### Sub-module template

```lua
local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

P.ValuTools.myModule = { enable = false, someValue = 42 } -- defaults, at file load

VT:RegisterSubModule({
    debugKey = "myModule", debugLabel = "My Module", -- only if the module calls VT:DebugPrint
    init = function() end,     -- once, in VT:Initialize() (pcall-protected)
    update = function() end,   -- PLAYER_ENTERING_WORLD + 1s, every login/zone
    options = function(args) args.myModule = { order = N, type = "group", name = "My Module", args = {} } end,
})

VT:RegisterCommand({ name = "mycmd", aliases = { "alt" }, desc = "what it does", inCombat = false,
    func = function(rest) end }) -- optional, see Slash Commands
```

Init flow: module files fill `P.ValuTools.*` → `VT:Initialize()` registers the VALUTOOLS mover
layout and the EP plugin, then runs every `init` → `PLAYER_ENTERING_WORLD` + `C_Timer.After(1)` runs
every `update` → `EP:RegisterPlugin` calls `VT:InsertOptions()` → each `options(args)`.

### Core API

```lua
VT:GetFont(size) / VT:ApplyFontStyle(fs, size)   -- global VT font, outline, shadow
VT:RegisterStyleRefresh(fn)                       -- fn runs when GlobalStyle changes
VT:ApplySegmentStyle(frame)                       -- VT_BACKDROP border + background
VT_BACKDROP = nil                                 -- invalidate the cached backdrop before RefreshAllStyles()
VT:DebugPrint(moduleKey, msg)                     -- see Debug Mode
VT:RegisterCommand(spec)                          -- see Slash Commands
VT:OptHeader/OptDesc/OptToggle/OptSlider/OptSelect/OptColor/OptExecute(...)
    -- one-line AceConfig constructors (name, desc, order, ..., getFn, setFn, extra). Adopted
    -- incrementally; desc may be nil; OptColor get returns r,g,b and set gets (_, r, g, b).
```

### Debug Mode

Developer options tab: a master "Debug Mode" toggle (`E.db.ValuTools.debugMode`) and a "Modules to
Debug" checklist built from every module's `debugKey`/`debugLabel`. `VT:DebugPrint(key, msg)` prints
only when both are on (a module missing from `debugModules` counts as on).
Gotcha: the checklist writes `false` for every unticked module, so "Debug Mode on" alone may show
nothing — ask which modules are ticked before concluding a print never fired.
A real loss or a "this feature cannot work" condition prints unconditionally with `E:Print`
(rate-limited), never through the debug gate. Probes print themselves at the moment the
interesting condition happens; nothing waits for a command.

### VT.API — replacements for deprecated globals

```lua
VT.API.IsSpellKnown(id, isPet)   -- C_SpellBook.IsSpellInSpellBook(id, bank, false); keeps the old global's
                                 -- semantics (spellbook entry, overrides off) - don't "upgrade" it
VT.API.IsPlayerSpell(id)         -- C_SpellBook.IsSpellKnown(id, Player)
VT.API.GetSpecialization / GetSpecializationInfo   -- C_SpecializationInfo.*
VT.API.GetItemCount              -- C_Item.GetItemCount
VT.API.IsEncounterInProgress     -- C_InstanceEncounter.IsEncounterInProgress
VT.API.GetTemporaryEnchantmentInfo -- C_PaperDollInfo.* (replaces GetWeaponEnchantInfo)
```
Built at Core.lua file load, so a missing C_ function would break the whole addon: the two newest
fall back to the legacy global. Old globals exist only while Blizzard_Deprecated* loads; check a
function against Blizzard_Deprecated* in Gethe/wow-ui-source (`live`) before relying on it.
`GetSpellCooldown` (use `C_Spell.*`) and `C_PlayerInfo.GetPlayerSpecializationID` do not exist.

### ElvUI plumbing

```lua
local anchor = CreateFrame("Frame", "VT_FooAnchor", E.UIParent)
anchor:SetSize(w, h)                                   -- final size BEFORE CreateMover (see movers below)
E:CreateMover(anchor, "VTFooMover", "ValuTools: Foo", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
E.db.ValuTools.myModule.key / P.ValuTools.myModule.key -- current / default
values = lsm:HashTable("font")                          -- LSM selects: HashTable, never List
```
- Movers follow `SetSize` only out of combat (Movers.lua SizeChanged), and save whole UI units. Size
  the frame before `E:CreateMover`, re-sync the mover size after combat, and anchor with TOPLEFT (ElvUI
  reuses the frame's first point to pin it to the mover, so a CENTER point shifts on size mismatch).
- Pixel work: anything that must line up with an ElvUI edge goes through `E:Scale()`. Scale sizes
  once, sum offsets, then place; a raw unit is not a whole pixel at most UI scales.

---

## Modules

### GlobalStyle
Shared font, border, background for every VT frame, plus a unit-frame backdrop override.
- `IsOwnedByUnitFrame(frame)` walks up parents checking `.__elements`. Never use `.unit` to detect an
  oUF frame (Blizzard sets `GameTooltip.unit`; the false positive spreads taint into tooltips).
- UF backdrop override hooks the setters themselves (`frame:SetBackdropColor`, `bar.bg:SetVertexColor`)
  so every ElvUI path (including the Transparent style, where `callbackBackdropColor` is nil) is
  corrected. Some `bar.bg` are Frames, not Textures — check before hooking.
- Health/power `bg` covers the bar edge to edge and the backdrop sits under it, so both tinted with the
  same alpha composite to ~1-(1-a)². When a colorable bg exists the backdrop gets alpha 0
  (`BackdropAlpha()`), so the slider value is what shows.
- "Apply to Aura Bars": `button.statusbar` is the used-up time drawn in the backdrop color over
  `button.dispelBorder` (debuff color over the whole bar). We color the statusbar, re-anchor
  dispelBorder to the statusbar texture edge, hide `statusbar.backdrop.Center`. Aura buttons are
  DenyTaintedAccessWhenAurasAreSecret: only touch them inside `E:Auras_UpdateButton(s)` (which skips
  itself when `E:IsRestrictedAuras()`).

### AbilityTimeline
ElvUI-styled encounter timeline + pull-countdown overlay (`VT_CountdownFrame`, `VTCountdownMover`).
```lua
-- C_EncounterTimeline: IsFeatureEnabled/IsFeatureAvailable/GetEventList/GetEventInfo/GetEventTrack/
-- GetTrackType/GetEventTimeRemaining are plain. SetEventIconTextures(eventID, mask, textures):
-- Show() every support texture FIRST - the API sets texture+alpha but never Show(), and GetAlpha()
-- afterwards is secret. Masks: 1 danger, 126 dispel, 896 role.
for _, tex in ipairs(icon.supportTextures) do tex:Show() end
C_EncounterTimeline.SetEventIconTextures(eventID, 126, dispelTextures)
```
- Countdowns: `START_PLAYER_COUNTDOWN`/`CANCEL_PLAYER_COUNTDOWN` (manual pulls, skipped while an
  encounter runs); `START_TIMER`/`STOP_TIMER` (arena/scenario, capped at ≤30s because BG prep fires it
  at 60s+, never gated on encounter since arenas fire before combat; register STOP_TIMER via pcall);
  M+ key start = BigWigs `BigWigs_StartCountdown` with `countdownType == "mythicplus"`.
- Break timers: on `BigWigs_StartBreak` or DBM `DBM_TimerBegin` with modId `BreakTimerCountdownDummy`,
  add `C_EncounterTimeline.AddScriptEvent({ spellID = 0, iconFileID = 237538, duration, overrideName = "Break" })`,
  cancel on the matching stop; one event at a time. DBM mirrors script events as its own bar unless its
  "don't show user timers" is on.

### CooldownManagerSkin
Skins and re-lays-out Blizzard's Cooldown Manager. DB key `cooldownCenter` (the module's old name, kept so
saved settings survive). Options tabs: General, Skin (one tree entry per viewer), Spells (CooldownManagerSpells.lua).
- `SkinIcon(frame, texCoords)` resets the art to uncropped unless given a crop: tracked bar icons pass
  `E.TexCoords`, icon viewers show the whole texture.
- Blizzard's debuff-type ring is `DebuffBorder` on the item frame. On tracked bars that is the row, not the icon
  container, so `SkinBarFrame` hides it (alpha 0). Border lines get their thickness from `PixelUtil` on every skin
  pass: a 1-unit line can be under a pixel and vanish.
- Viewers: `EssentialCooldownViewer`, `UtilityCooldownViewer`, `BuffIconCooldownViewer`,
  `BuffBarCooldownViewer` (rows: `.Icon.Icon` texture, `.Bar`, `.Cooldown`), and
  `ExternalDefensivesFrame` (`.auraFrames`; mover `VTCdvExternalDefsMover`, DB key `externalBars`).
  `ExternalCooldownViewer` does not exist.
- Layout runs from a `hooksecurefunc(viewer, "RefreshLayout")` inline (capture `def` in a local before
  the closure). Directions CENTER_H/CENTER_V/DOWN/UP/LEFT/RIGHT. Swipe: SetPoint to the icon edges +
  WHITE8X8 swipe texture.
- External Defensives: our `vtCooldown` from `C_UnitAuras.GetAuraDuration("player", iid)` with
  `issecretvalue(iid)` guard, pcall'd call, whole hook body pcall'd (an uncaught throw here tainted the
  rest of Blizzard's CDM tick). `button.Duration` is a plain FontString: hide it with hooks on BOTH
  `Show` and `SetShown` (hooksecurefunc binds one method name; each spelling needs its own hook).
- Pandemic red glow (`hidePandemicGlow`, default on): post-hook each viewer's
  `AnchorPandemicStateFrame` and `SetParent(E.HiddenFrame)` the pooled frame. SetAlpha loses to its
  AnimationGroups.
- **Accepted limit:** the vtCooldown text can be missing in combat, most likely because the game hides the aura data then
  (never proven). A rate-limited DebugPrint ("Cooldown Manager") fires when an iid exists but no duration came back.

### CooldownManagerSpells
The Spells tab of the Cooldown Manager options: which list each spell is in, its order, and the layouts.
- Never write to the live `CooldownViewerSettings` provider/layout manager, and never open Blizzard's window from
  here: its refresh would run tainted and break the viewers in combat.
- Edits go to a private copy built from Blizzard's mixins (layout manager, data provider, serializer with its own
  storage). `NotifyListeners` and `SetHasPendingChanges` are no-ops on it (both fire global events) and
  `provider:Init` is skipped (it registers events).
- Apply writes the copy with `C_CooldownViewer.SetLayoutData` and reloads: Blizzard only reads that data at load,
  and a later save by its live manager would overwrite ours. Apply refuses if the data changed since the copy was made.
  The previous data is kept in `E.global.ValuTools.cdmLayoutBackup["Name-Realm"]` ("Undo Last Apply").
- A spell only moves within its own side (Essential/Utility/hidden, or Tracked Buffs/Bars/hidden); trinkets and
  potions hide in their own item lists. Blizzard allows 5 layouts per character, all specs included.
- Each list is one option drawn by our own AceGUI widget (`VT_CooldownSpellStrip`, an `input` whose value is the list key):
  icons with tooltips, drag to move, right-click to hide, + opens a menu of what Blizzard allows in that list.
  The menu's owner is a TOOLTIP-strata frame: a Blizzard menu owned by the button itself opens behind ElvUI's window.
- Blizzard's edits show in our strips when its window closes (`CooldownViewerSettings.OnHide`, fired after it saves).
  Ours reach Blizzard's window through Apply only. The reload can't go: nothing makes Blizzard re-read the data, and
  driving its live manager leaves tainted values in its tables and viewer icons until a reload. Apply refuses while
  that window is open.
- The strips and the + menu's layer are confirmed live. The edit logic was also run outside the game against Blizzard's
  own files.

### EditMode
ElvUI movers for elements only Edit Mode can move on Retail (quest tracker, durability, vehicle seats; optional:
talking head, breath/fatigue bars, archaeology, raid warnings), and Edit Mode layouts from our options.
- ElvUI only builds its tracker/durability movers on the Classic clients.
- Edit Mode frames replace `SetPoint`/`ClearAllPoints` with Lua that writes to the frame, and keep the engine methods
  as `SetPointBase`/`ClearAllPointsBase`. We hook `SetPointBase` and re-anchor with the originals only. Never call the
  overridden ones, `ApplySystemAnchor`, or anything on `EditModeManagerFrame`. The frames aren't protected (nor is the
  tracker's quest item button), so this works in combat.
- The default mover position is the element's custom anchor in the active layout, else `default` in ELEMENTS. Mover sizes
  are constants: the frames' geometry is never read. Giving a frame back to Edit Mode needs a reload.
- Tracker height comes from a post-hook on `UpdateHeight` (Blizzard computes it from the anchor offset otherwise).
- Layout changes copy Blizzard's sequence (`SaveLayouts` with presets first, then `OnLayoutAdded`/`OnLayoutDeleted`,
  or `SetActiveLayout`) and reload at once: the game applies a layout synchronously, tainted when we start it.
- Confirmed working live (2026-12-21).

### HealerLayout
Healer spec: show yourself in the party grid (solo too), reduce the player frame to its power bar.
Confirmed working.
- ElvUI has no `health.enable`. Hide health with alpha 0 on the bar (covers backdrop/bg/absorbs); the
  health TEXT sits on `RaisedElementParent` and needs its own alpha. Custom texts are re-shown by
  `Configure_CustomTexts` every update — re-hide from a hook.
- Party header already has `showSolo=true`; the visibility driver is what hides it solo. Swap to
  `"[group:raid] hide; show"`.
- Power covers health+power: anchor to health with `drop = POWERBAR_HEIGHT - (UF.BORDER - UF.SPACING)`
  below its bottom. Skip detached/inset/mini/offset power layouts.
- Re-apply after `Configure_HealthBar`/`Configure_Power`/`Configure_CustomTexts`. Header driver and
  player `SetSize` are protected → defer to `PLAYER_REGEN_ENABLED`. Saved originals live in the profile
  (`healerLayout.saved/.applied`) so a reload while applied doesn't capture our overrides.

### ClassResources
Custom class resource bar.
- Stagger tiers above Blizzard's Light/Moderate/Heavy: `colorOver100/150/200` (stagger has no cap in
  this patch). New tier = lazy migration in `GetResourceDB`, check in `GetStaggerColor` (highest
  first), color option in `MakeColorArgs`.
- Smooth Bar (Stagger only): `SetValue(v, Enum.StatusBarInterpolation.ExponentialEaseOut)`.
- Holy Power proc color (`procAuras` on the resource def: 223819/408458 buffs + 223817/408459 talents).
  Read from the Cooldown Manager first: walk `BuffIconCooldownViewer`/`BuffBarCooldownViewer`
  `itemFramePool:EnumerateActive()`, match `C_CooldownViewer.GetCooldownViewerCooldownInfo(cooldownID)`
  spellID/overrideSpellID/linkedSpellIDs, treat `frame.auraInstanceID ~= nil` as up. Fallback
  `GetPlayerAuraBySpellID` returns nil in combat for this proc, so in combat it only works when Divine
  Purpose is tracked in the CDM. Refresh one frame later (CDM may set auraInstanceID after our
  UNIT_AURA). Reported working.
- Power Auto-Hide (hide a power bar at 0) was removed: it shifted other elements with no error and the
  cause was never found. Don't re-add without proving Hide()/Show() on that bar leaves sibling layout
  alone. Lessons from it: the oUF instance is `E.oUF` (no `_G.ElvUF`), the unit is `frame.__unit`,
  skip `frame.isNameplate`/`frame.isForced`, and `hooksecurefunc` on a plain table field replaces the
  field with a wrapper (an "already hooked" key read before the hook never matches again).

### VehicleBar
Own action bar for vehicle/override states. Visibility driver:
`"[petbattle] hide; [vehicleui][overridebar][shapeshift][possessbar][bonusbar:5] show; hide"`.
Buttons `VT_VehicleButton<i>`, slots 1–6 and 12 (exit). LAB fields: `btn.HotKey`, `btn.Count`,
`btn.icon`, `btn.cooldown`. Page snippet resolves possess/11 through
`HasVehicleActionBar()/GetVehicleBarIndex()` etc. (the restricted environment maps them to C_ActionBar).
- Each button carries a state for every page up to `max(40, override/vehicle/temp index)`: in 12.x the
  override bar is page 33 (G-99 Breakneck), and a page with no state leaves the button empty.
- ElvUI bars are hidden with `SetAlpha(0)` (works in combat; Hide() would need a deferral) and restored
  to their saved alpha. Hidden bars taking clicks under ours was never seen in play.
- Buttons use ElvUI's `CreateBackdrop`, which puts them in `E.frames`; ElvUI's
  `E:UpdateFrameTemplate` later resets them. Set `btn.backdrop.ignoreFrameTemplates = true`.

### DetachedPortraits
Own `PlayerModel` per unit in a free anchor, ElvUI's portrait hidden. Driven like oUF:
ClearModel → cam/zoom → `SetUnit` last, gated on `IsUnitModelReadyForUI`.
- **Impossible:** 3D enemy model inside instances (secret identity; SetUnit loads nothing even when
  "ready"; ElvUI's own 3D portrait is blank too). `SetPortraitTexture` (2D) works there, so
  `target.instance2D` falls back to 2D in instances. `EffectiveStyle(unit)` decides — never read db.style.
- Overlay priority: cast icon > stance/form > class icon (players only) > portrait.
- `ICON_BORDER = E:Scale(2)` and an `E:Scale`d anchor size keep the cast icon border even.
- `SetCamDistanceScale` (1 face, 2 waist), `SetViewTranslation`. Re-apply after ElvUI PrivateAuras' Update.

### DetachedDebuffs
Detaches the player Debuffs container to a mover; duration font size; separate horizontal/vertical spacing.
- ElvUI 16 aura containers are Blizzard `AuraContainer`s. Hook `E:Auras_UpdateButton(container, button)`
  (hook receives `(E, container, button)`) and filter on container identity — it fires for every
  container in the UI. Pcall every hook body.
- Fields: `button.texture`, `button.cooldown`, `button.cooldown.Text` (the visible countdown;
  `textFrame.time` exists but is never filled), `textFrame.count`. No spell id/name/auraInstanceID is
  exposed on a button, ever (the generator closure only gets the button).
- Duration font: post-hook `E:CooldownText` for our buttons and re-apply via
  `text:FontTemplate(font, size, style)` so ElvUI's own record holds our size; `SetFont` hook as
  backstop; size 0 calls `E:CooldownSettings("unitframe")`.
- Geometry, textures and visibility on these buttons can be secret, and the buttons/their FontStrings
  can become FORBIDDEN: check `IsForbidden()` before every touch, never `not button:IsShown()`, never
  index a table with `GetTexture()`. Gaps can only be judged by eye (GetPoint throws, sizes are secret).
- Spacing: set `container.elementSpacing/lineSpacing/groupSpacing` (0 in our UI = nil = defer to ElvUI's
  Spacing), then rebuild with `UF:Configure_Auras(player, "Debuffs")` via the debounced path —
  the fields alone do nothing until a rebuild. `Update()` uses the debounced rebuild at login; if debuff
  visibility ever breaks, revert that call first.
- **Accepted limit:** the gap between priority filter groups is uneven (groupSpacing at a group boundary is opaque
  native code; possibly pixel rounding, never proven). AddonTweaks' playerDebuffGroupingFix avoids it by merging groups.
- Not ours: ID allow/block lists can't filter friendly debuffs at all (see ElvUI section).

### SoundAlerts
Ready check, queue pop, Bloodlust, Blessing of Protection, raid-warning mute, Monk stagger battle text.
- Raid warning mute: `MuteSoundFile(567397)` and `876098` (567394 is wrong). RaidWarningFrame uses
  EventRegistry, so there is no OnEvent to hook.
- Queue pop: `PVPQUEUE_ANYWHERE_SHOW` fires spuriously — `C_Timer.After(0)` then check
  `PVPReadyDialog:IsShown()`.
- BigWigs queue-pop timer bar: on `BigWigs_FrameCreated(frame, "QueueTimer")` hide its text and drive
  our own via `C_DurationUtil` + DurationTextBinding; hide the whole bar when our Alert Timer Bar covers
  queue pops.
- **Bloodlust:** the lust BUFF is secret in combat; read the Sated-class DEBUFF instead
  (57723, 57724, 80354, 95809, 160455, 264689, 390435 — 428628 was noise, removed). On UNIT_AURA query
  each id with `GetPlayerAuraBySpellID` and fire when `expirationTime - duration` is within 3s (`FRESHNESS_WINDOW`)
  of `GetTime()` (secret-guarded). No remembered baseline, so /reload and zoning can't misfire. Probe
  `C_Secrets.ShouldSpellAuraBeSecret` and report flagged ids.
  Never read spellId back off `updateInfo.addedAuras`; `updateInfo.isFullUpdate` is a secret boolean.
- Blessing of Protection: rising edge on buff 1022, spoken with `C_VoiceChat.SpeakText` (AllowedWhenTainted;
  voice/rate/volume from `C_TTSSettings`). Baseline deferred 1.5s after zoning.
- Stagger battle text: `CombatText_OnEvent` wrapper, 300ms window on 124273/124274/124275; re-register
  the clue frame so it fires first.
- **Impossible:** low-HP sound (player health % is secret in combat; nothing plays a sound from a secret).

### BuffReminders
Missing raid buff / consumable icons, Battle Res charges, Bloodlust availability, healer mana bar.
- `HasBuff` uses `C_UnitAuras.GetUnitAuraBySpellID` (not GetAuraDataBySpellID). Group members' auras are
  readable in combat only for Blizzard's whitelisted ids (`COMBAT_SAFE_SPELLS`); query those, treat
  other ids as present. `GetAuraDataByIndex` scan is out-of-combat only.
- Roster cache (`BuildValidUnitCache`): players only (`UnitIsPlayer` — Delve companions etc. would never
  get buffed), no visibility gate (checkAny defs like Earth Shield must see far members). The raid-buff
  count (`CountMissingBuff`) adds `UnitIsVisible` itself, so out-of-range people don't trigger a nag.
- Stat buffs (Battle Shout / Arcane Intellect) use `statGroup` + `SpecBenefitsFromStatGroup`:
  8 classes are uniform (`CLASS_UNIFORM_STAT`); Paladin/Druid/Shaman/Monk/DH use the player's own spec,
  or for others the group role (`ROLE_PRIMARY_STAT`). There is no API for another player's spec;
  unknown → doesn't benefit.
- Bloodlust icon: always shown in a group, desaturated with the Sated debuff's remaining time.
- Battle Res: shared charge pool via `C_Spell.GetSpellCharges(20484)`; cooldown shows charge regen.
  Tracked rez spells 20484/61999/20707/351338.
- Food/flask hidden in combat; the inCombat flag follows ENCOUNTER_START/END.
- `GetInstanceInfo()` is cached and re-read only on zone/difficulty events: polling it ~2/s crashed the
  client (null read in Wow.exe, The Venomous Abyss, build 69933).
- Throttles use boolean "queued" flags. `C_Timer.After` returns nothing; only NewTimer/NewTicker return a
  handle. UNIT_AURA is filtered to player/pet/party/raid tokens; UNIT_POWER_UPDATE is registered for the
  one tracked healer only.
- Placement: everything hangs off one TOPLEFT corner, sizes scaled once; `content` is snapped to the
  pixel grid from a post-hook on our mover's SetPoint (`AlignContent`); "Fine Position X/Y" adds whole
  pixels the 1.5px mover steps can't reach. Anchor is sized before CreateMover, mover re-synced after
  combat.
- Grid: icons fill a line in `growDirection`, `perLine` icons long (0 = one line), then wrap to `wrapDirection` (ignored when it isn't
  across the grow direction). The first icon never moves. The mana bar stays outside the whole grid: above a grid growing down it
  pushes the icons down while shown, otherwise it follows the last row. No row limit on purpose: it would hide reminders.
  `healerMana.attached = false` puts the bar on its own mover (`VTHealerManaBarMover`, disabled while attached).
  Confirmed live.
- Test Mode (option) shows every enabled icon, a sample BR and a fake mana bar.

### FriendlyNameplates
Name-only friendly plates. `TableUtil.TrySet(nameplate, "showOnlyName")`,
`TableUtil.TrySet(nameplate.optionTable, "colorNameBySelection")`. Never `self.name:SetTextColor()`.
CVar writes may log ADDON_ACTION_BLOCKED noise (pcall'd) but still apply.
- Players: the game's own CVars do it all (name only and class color are in its nameplate settings since 12.1).
- NPCs: the game has no name-only mode for them (checked up to 12.2), hence the `showOnlyName` flags. The cast bar is
  `self.CastBarsContainer.castBar` since 12.1; the flag is only read once the secret cast values are handled.
- The name is centered by Blizzard's `UpdateAnchors` only if `showOnlyName` is already set, and `UpdateShowOnlyName` clears it
  just before. So we set it again from `CompactUnitFrame_UpdatePlayerLevelDiff`, the last call before the anchoring. Never
  anchor the name ourselves: these plates can be forbidden. NPC plates then lose their click area, like name-only players.
- "Show NPC Plates In" sets `nameplateShowFriendlyNpcs` while "Show Friendly NPCs" is on, then hands it back to ElvUI's
  option.
- All of it confirmed live on 12.1.7.

### CastColors
Enemy cast bar turns the Kick Down color while your kick is on cooldown and the cast is interruptible;
otherwise ElvUI's own color is repainted fresh — nothing is cached.
- Nameplates: `castbar:CheckInterrupt(unit)` (ElvUI's `NP.Castbar_CheckInterrupt`, nameplate-only), with a
  `_vtApplyingNative` reentrancy guard because we also hook it. Unit frames: `UF.GetInterruptColor(castbar, db, unit)`
  (pure getter).
- The override decision uses only plain sources (`GetKickState`): the cooldown's times, or in combat, where they are secret,
  `C_Spell.GetSpellCooldown().isActive` (NeverSecret). The estimate from `KICK_BASE_CD` ignores talents and resets, so it is only
  a last resort. Secret
  cast state (`notInterruptible`, `EvaluateColorValueFromBoolean` results) only feeds C functions for the
  tick geometry; never compare it in Lua. `GetNotInterruptible` returns a real boolean (nil → false at
  the source; `EvaluateColorValueFromBoolean` throws on nil; don't use `ni or false`).
- Cast events are ignored unless the unit is target/focus/nameplateN.
- ElvUI's defaults look backwards: interruptible = grey `castColor`, not interruptible = red
  `castNoInterruptColor`. Check the user's colors before calling a grey bar a bug.
- `CleanupLegacyKeys()` wipes the old 3-color design's saved keys.
- Decisions in combat used to come from that estimate, which left the bar on the Kick Down color with the kick ready. Fixed by
  `isActive`: no longer reproduced live. If it comes back, read a report before changing anything.
- Reports (`CastColorsReport.lua`): the button `VT_CastColorsReport` (optional on screen, or `/click` in a macro) works in combat and
  saves the state plus the last 40 decisions in `E.global.ValuTools.castColorsReports` (10 kept, no names; written at reload or logout).
  `wantKickDown=false` with our color: the repaint is not landing. `true` with the kick ready: the kick state is misread.

### BossModTweaks
Hides BigWigs' "Who Has a Key?" frame (UIParent child, level 9400, unnamed), message frames
(FULLSCREEN_DIALOG, levels 20/30, unnamed — guard strata with issecretvalue) and the weekly dungeon
labels on `ChallengesFrame.DungeonIcons[i]` (FontStrings anchored TOPLEFT/TOPRIGHT; hook OnShow with
`C_Timer.After(0)` so we run after BigWigs).

### AutoLogger
Starts/stops `LoggingCombat`. Start: BigWigs `BigWigs_StartCountdown` (mythicplus), `Blizz_StartCountdown`
in raids, `ENCOUNTER_START` (raid), `CHALLENGE_MODE_START`. Stop: `ENCOUNTER_END` (raid),
`CHALLENGE_MODE_COMPLETED`/`RESET`. `/vt log` starts now. Per-event trace under Debug Mode.
A live trace proved logging covers a whole timed key; a log viewer calling it "Depleted" is that tool's
parsing, not us.

### BonusRollConfirm
Confirm popup before rolling. Only `BonusRollFrame.PromptFrame.RollButton` is wrapped (its OnClick is
called from the popup's OnAccept); the frame is reused for every roll, hook once. There is no Pass button.
Not fixable: a cinematic longer than the roll window expires it (`endTime` is wall-clock).

### AlertFrameDirection
Force ElvUI's Loot/Alert frames to grow up or down (Automatic = untouched, nothing installed).
`E.PostAlertMove` writes file-local upvalues and is captured by value, so we replace its consumers,
which are read at call time: `BL:GetAlertAnchors`, `BL.AdjustQueuedAnchors/AdjustAnchors/AdjustAnchorsNonAlert`,
then re-run `BL:AdjustSubSystemPosition` on each subsystem. Our Adjust* are our own code around
`PlaceAfter`/`PlaceIfShown` on Blizzard's subsystem API — don't copy ElvUI's back in. Positions are
derived from ElvUI's own returns (flip point, negate offset); Trading Post perks pass through. The mover
label hook (`SetFormattedText`) refreshes our cached direction. If an expected ElvUI name is missing,
one red line prints and the option stays inert.

### LootCouncil
Personal loot council client for RCLootCouncil 3.26.4 and SimpleLootCouncil 1.5.0 sessions: answer,
vote, or lead. Neither addon needs to be installed; details in `docs/loot-council-plan.md`.
- Files: LootCouncilCore (settings, session model, lead side, history), LootCouncilRules (rule sets),
  LootCouncilRCLC (adapter + sync),
  LootCouncilSLC (own framing over `C_EncodingUtil` CBOR + Deflate), LootCouncilExtras, LootCouncilWindow.
- Turns itself off when RCLootCouncil, SimpleLootCouncil or EllesmereUISimpleLootCouncil is loaded (the
  lead would get two answers).
- The lead's mldb carries only non-default values, so `DEFAULT_BUTTONS`/`DEFAULT_RESPONSES` must match the
  targeted RCLC `Defaults.lua`. Version replies claim `RC.targetVersion`; newer versions seen print once.
- A raider answers whichever protocol the lead runs. A lead runs ONE protocol per group: the usage
  prompt (Ask) offers both when both see us as lead (`LC:LeadableAdapters()`, default protocol first),
  the pick lives in `LC.leadProtocol` until the group ends. Every lead-side check in an adapter is
  `LC:IsLead(adapter)` so the protocol not chosen never acts as lead.
- Rule sets: `E.global.ValuTools.lootCouncil.ruleSets[protocol][id] = { name, from, date, rules }`, account-wide; the
  active id per protocol is `activeRules` in the profile. `LC:LeadDB(protocol)` is a view: the keys in `GENERAL` (how I
  play) come from the profile's `lead`, the rest from the active set. Adapters always pass their own protocol; options use
  `LC:EditDB()`. The rule keys left in `lead` are only defaults and the pre-rule-set values, read once (`PickSet`).
- A received sync is saved as a new set (or updates one from the same sender, on request), never over another set. The
  active set can't be switched or updated while its session runs: answers are indexes into its buttons.
- An RCLC export holds only what differs from RCLC's defaults (a single color channel, `timeout = false`), so import
  overlays `LC:NewRules`. Its receiver overwrites key by key, so we send every rule, defaults included, and leave out
  `onlyUseInRaids`/`printCompletedTrades` (personal). Its council takes GUIDs only: names and ranks are resolved.
- SLC's `config_offer` has only the council and the answers; the other rules of a new set are copied from the active one.
  Answer `id` and `autoroll` are kept so they survive a resend.
- Who has a set (Sync tab, group members): `set.synced = { rules, names, older }` holds the version last shared, who has it and
  who only has an earlier one. It is our own log of syncs: no protocol can ask a player which rules they hold. RCLC never
  confirms the data arrived, so "Sync done" means accepted and fully sent; SLC doesn't even report the accept.
- The RCLC side is confirmed live, rule sets and sync log included. NOT YET LIVE-CONFIRMED: everything SLC
  (answering, voting, leading, sync). It needs a real SLC user.
- Raiders auto-pass group loot when the lead's mldb has autoGroupLoot + handleLoot. Messages queue during
  encounter/challenge restrictions (ADDON_RESTRICTION_STATE_CHANGED bits 0x6).
- History in `E.global.ValuTools.lootCouncil.history` (RCLC lootDB shape). Window not in UISpecialFrames.
- `/vt lc` reopens the window.

### DamageMeter
Up to four meter windows over `C_DamageMeter`. Confirmed live, several windows included.
- Files: DamageMeter (defaults, shared settings, events, add/remove), DamageMeterWindow (the window object: data, frames, layout),
  DamageMeterBars (bars, title, redraw), DamageMeterMenus, DamageMeterTooltips, DamageMeterOptions, DamageMeterSegments.
- `VT.DamageMeter.windows[id]` holds four window objects from the start; frames are built on first use. Everything about one window is
  on that object, never in a file-level variable. `win:Config()` = its settings.
- Window 1's settings are `damageMeter` itself, next to the shared ones (enable, hideBlizzard, autoReset, updateInterval, maxSegments).
  Windows 2-4 are `damageMeter.windows[id]`, with `active` telling whether the window exists. Window 1 can't be deleted.
- Names: `VTDamageMeterMover`, `VT_DamageMeterHeader`, `VT_DamageMeterFooter`, with the id added from window 2 on. Datatext panels of
  windows 2-4 are added to `P.datatexts.panels` only once the window exists, to keep ElvUI's panel list short.
- Test Mode (Toggle Preview) is for all windows. The options show one window, `DM.editing`.
- 11 views (`Enum.DamageMeterType`); no overhealing view exists. In combat totalAmount/amountPerSecond/
  maxAmount (often name, always specIconID) are secret: only feed them to `SetValue`, `AbbreviateNumbers`,
  `Ambiguate`, `SetText`. Percent and the spell breakdown run only when plain. `classFilename`/
  `isLocalPlayer` are NeverSecret.
- Header/footer are real ElvUI datatext panels (`DT:RegisterPanel`, slots in
  `E.db.datatexts.panels`); dtColor re-applied after `DT.UpdatePanelInfo`.
- Header right-click, or Ctrl + right-click on the bars (header hidden): Reset Data + Segments menu. Ctrl because Shift skips the
  reset confirmation. Confirmed live. Title left-click or a right-click on the bars: the
  two-column type picker. Header shows `[time] Title #id` (`GetSessionDurationSeconds` or the session entry).
- Breakdown names follow `DamageMeterSpellEntryMixin:GetNameText` (spell, "(Pet)", unit). Death rows
  tooltip from `C_DeathRecap.GetRecapEvents`; click prints `GetRecapLink` (opening the recap from addon
  code would taint it). Confirmed live.
- "Hide Blizzard's Meter" turns `damageMeterEnabled`/`damageMeterResetOnNewInstance` off and restores only
  what it changed. Data still flows with the CVar at 0. Auto-reset NONE/ASK/AUTO on a new instance ID.
- The game starts a new segment when the player dies mid-boss, with no API to join or prevent it. `DamageMeterSegments.lua` notes the
  segment ids seen between ENCOUNTER_START and ENCOUNTER_END and adds them up (amounts, deaths, breakdown, menu entry). Secret amounts
  can't be added, so in combat the game's own segment shows until they are plain. Ids are kept in `E.private` for a /reload, dropped
  at login. Confirmed live.
- After a wipe the last piece keeps counting until the next pull, so a joined fight stops at the encounter's own length.
- The game also makes segments out of nothing, mostly right after a fight (0 to a few seconds, no name, no damage done). The menu
  leaves them out, and out of combat the current view shows the last real segment instead. Confirmed live.
- Footer addon compartment button is ours, built from `AddonCompartmentFrame.registeredAddons`.

### MythicPlusTimer
Compact key timer (mover `VTMythicPlusTimerMover`, debug key `mplusTimer`).
- Data: `GetWorldElapsedTimers`/`GetWorldElapsedTime` (ChallengeMode type), `C_ChallengeMode.*`,
  `C_ScenarioInfo.GetCriteriaInfo` — all plain. Boss kill time = timer now − `criteria.elapsed`
  (survives /reload). Forces: `quantityString` raw count + "%". Completion: `GetChallengeCompletionInfo().time` (ms).
- Boss names: criteria text is "<Boss> Defeated" even before the kill; `BossName()` strips it for
  en/fr/de/es/pt/it.
- Layout: vertical blocks (header, timer, deaths, bar, bosses, forces), each returning only its own height;
  `db.blockGap` between drawn blocks, `db.padding` around. Order in `db.order` (`BlockOrder()` repairs old
  saves). Texts tab places each text independently.
- Forces text: `forcesPosition` INSIDE (default) / ABOVE / BELOW the bar, like the chest timers. Once done it reads `100% [time]`, or
  `[time] 100%` when right-aligned (`WithTime`, shared with the boss names). Confirmed live.
- FontString gotchas: a changed `SetJustifyH` or width isn't drawn until the text changes — `Justify()`/
  `SetText()` re-set via `SetText("")`. A FontString draws at its parent's level, below child-frame bars,
  so texts over bars live on `frame.textLayer` (level +10). ElvUI's CreateBackdrop draws the border
  outside the bar; `PlaceBar()` insets by it. Heights use `GetStringHeight`.
- Current pull overlay: hostile nameplates with `UnitAffectingCombat`, values from
  `C_ScenarioInfo.GetUnitCriteriaProgressValues(unit)`. In keys the values are secret (confirmed), so
  each is a chained StatusBar (`SetValue(secret)`) inside `forces.clip`; widths read back are secret too.
  **No pull number can be shown** — overlay only. 12.2 may require tagged secrets for SetValue; recheck then.
- "Hide Blizzard's Tracker" = `ObjectiveTrackerFrame:SetAlpha(0)` while our timer is shown, never Hide().
- End of a key: the game stops describing it, so on `CHALLENGE_MODE_COMPLETED` the last live snapshot becomes `state.recap`
  (open bosses and forces get the final time) and stays until the instance ID changes, a new key starts or a /reload.
  Confirmed live.

### Lockouts
Per-character columns: keystone, Great Vault, saved instances (`/vt saved`, datatext "ValuTools Lockouts").
Data in `E.global.ValuTools.lockouts.chars["Name-Realm"]`, scanned by each character. Per-character
display SHOW/HIDE/ALWAYS; column order in `lockouts.order` (options arrows; characters not in it follow:
current first, then realm/name). Key cell "12 VA": initials of the localized name, one-word names whole.
Raids "8/8H 4/8M", dungeons only Mythic (23). Boss names via
`GetSavedInstanceEncounterInfo` (pcall). Past `weekEnd` key/vault data is last week's; unlocked vault
slots mark "rewards waiting". Not in UISpecialFrames.

### GroupKicks
Group interrupts list (mover `VTGroupKicksMover`, debug key `groupKicks`), with only ValuTools installed.
Files: GroupKicksData.lua (`VT.KickData`: base cooldowns, class/spec interrupt, demon interrupts, talent
changes, `KD.ForMember`/`KD.Cooldowns`/`KD.IsPetInterrupt`/`KD.FromOwnCast`) and GroupKicks.lua.
- Detection: damage meter Interrupts, Current session, one source per member (a demon's kick is on the
  pet's GUID). After each `DAMAGE_METER_COMBAT_SESSION_UPDATED`, `CompareMember` compares with the last
  read: list longer → kick; plain counts rose → kick; counts secret → an "unsure" mark. Re-baseline on
  reset, combat start, zoning.
- Unsure mark: a hidden reverse-fill StatusBar (min −1, max = new count, value = old count) is full when
  nothing changed; the mark's clip spans from its left edge to the fill edge, so it shows only if the
  count rose. Lua never reads the secret.
- Talents: one `NotifyInspect` at a time out of combat and outside keys, never while the user inspects;
  read via C_Traits.
- **Accepted limit:** a kick that interrupts nothing (e.g. a dry Solar Beam) is never seen for another
  member. Party members' cast events are secret by rule (SecretWhenUnitSpellCastRestricted). Don't
  re-investigate cast events; the only idea left is a manual click-to-start timer.
- Confirmed live.

### ReleaseGuard
Near a boss (encounter + 60s after), Release Spirit is disabled until the modifier (Ctrl/Shift/Alt) is
held `holdSeconds`.
- An overlay Button (cooldown swipe + countdown, own dim texture) covers the release button found on the
  shown StaticPopup. Never change the real button's FontString or color: StaticPopup buttons are shared
  by every popup.
- Finishing the hold only UNLOCKS while the key stays down (overlay goes click-through, real button
  enabled); the player clicks Release themselves. Letting go re-locks. Never call `RepopMe()` or hide
  the popup: while an encounter suppresses release, Blizzard's own OnUpdate keeps the button off and the
  popup is the only way to release later.
- Tooltip shows pending/incoming rez. A 0.25s ticker runs only while dead in a group.

### ReadyCheckIcons
Our check/cross/question mark on the party and raid frames (Appearance > Unit Frames). Sets the `readyTexture`,
`notReadyTexture` and `waitingTexture` fields oUF reads on `frame.ReadyCheckIndicator`; ElvUI keeps size, position,
visibility and fade. The icons come from `tools/generate-icons.js` (black `edge`). Look confirmed live.
- ElvUI draws the icon below the raid marker (level +1 against +45), so we move the texture to our own child frame at
  level 1000, same strata. Confirmed live.

### SplitCastbar
Unit frame cast bars in two parts, per frame (Appearance > Unit Frames): a thin bar, and under it a strip with the icon, name
and time. Post-hook on `UF:Configure_Castbar`; ElvUI keeps driving the bar, we only place its pieces.
- Only when ElvUI's Attach To is None. The strip takes ElvUI's cast bar height, the thin bar and the gap come on top, and the
  holder (so the mover) grows to match.
- ElvUI sets the name's RIGHT point and alignment only at creation, so turning a frame off has to put those two back.
- WindTools' cast bar shadow (skins > ElvUI > cast bars) is placed for a one-piece bar and will not fit this one.
- Confirmed live. The layout was also run outside the game against ElvUI's own cast bar code.

### ChatTabs
A backdrop behind each chat tab, in a row that goes from one chat edge to the other (Appearance > Chat). Off by default, needs
ElvUI's chat.
- The game scrolls the extra docked tabs and lists them under its overflow button, but sizes them for the whole dock while ElvUI
  keeps room for the buttons. After `FCFDock_UpdateTabs` we size and place them again for the room really left.
- The dock itself is stretched to the visible edges: `VT_ChatBodyBG`, else ElvUI's panel, else the chat's own background.
  The chat background's options (CustomBackgrounds.lua, saved in `customBG`) sit in the same Chat tab and call
  `VT.UpdateChatTabs` so the row follows them.
- Seen in game: tabs kept sizes made for another width. `Settle` measures again one frame after each update or dock resize.
- Placement only: nothing is written to the dock or scroll frame tables, and no `FCFDock_*` function is called. The game's
  slide to the selected tab is stopped (it uses its own sizes); we jump there. The mouse wheel on the row scrolls it.
- The list button is still the game's (its click and its blink on a hidden whisper tab), with our icon, box and place.
- ElvUI gives the game's list its template but leaves the tooltip's `NineSlice` on top; we hide it and restyle the rows after each
  `FCFDockOverflowList_Update`. Once opened, the list keeps that look until a reload, even with the option off.
- Neighbors overlap by one border line (`Gap()` is negative), so there is a single line between two tabs.
- The box is the tab's size, not the text's: whisper names can be secret. It hides with `tab.Text`, which is how ElvUI fades tabs.
- Confirmed live. The row was also run outside the game against Blizzard's own dock code.

### Pings (no module)
ElvUI makes its own unit frames pingable (`PingableUnitFrameTemplate`).
**Impossible:** showing an icon when someone pings a unit (the PingIndicator module was removed for this; re-checked on
12.1.7). `UNIT_PING_PIN_ADDED` registration is ADDON_ACTION_FORBIDDEN even at file load, `_G.PingManager` is nil for
addons (Blizzard_PingUI uses `UseSecureEnvironment`), `C_Ping` has no state query, and Blizzard's
`UnitPingIconFrameTemplate` is `forbidden="true"`. Only a patch changing that would reopen this.

### Tags
`[vt:perhp]`, `[vt:curhp]` (Offline before Dead/Ghost), `[vt:smart-power-nosign]`,
`[vt:name]` + `:veryshort/:short/:medium/:long/:fit`, `[vt:marker-name]` + the same lengths.
Tags.lua loads last; tag functions run tainted.
- Enemy names are secret in instances: no Lua string ops (`..` included). `vt:name*` falls back to the full
  name and gets a renderer width box (`SetWidth` + no word wrap, the FontString ellipsizes) when the tag
  string is only that tag; found through hooks on oUF's Tag/Untag.
  The box's alignment follows the text's anchor. In instances `GetPoint` can be secret, so the side comes from ElvUI's
  settings then (`ConfiguredPoint`). Confirmed live.
- `vt:marker-name*` mirror ElvUI's `[name:<len>]`. `GetRaidTargetIndex` is SecretReturns: build the icon
  with `C_StringUtil.WrapString(TruncateWhenZero(index), "|T...Icon_", ":0|t")` and wrap the name.
- No numeric absorb tag: can't both abbreviate and hide-at-zero a secret value; use ElvUI's overlay.

### FCT
Sets `WorldTextScale_v2` and `WorldTextScreenY_v2` each login.

### BlizzardTweaks
- Boss Banner: `BossBanner:UnregisterAllEvents()` (re-register BOSS_KILL/ENCOUNTER_LOOT_RECEIVED to undo).
- M+ end banner: unregister CHALLENGE_MODE_COMPLETED on `ChallengeModeCompleteBanner` (lazy
  Blizzard_ChallengesUI; retried on ADDON_LOADED/PEW) AND wrap the bootstrap global
  `ChallengeModeCompleteBanner_OnChallengeModeCompleted`, which drives the first completion of a session
  by a direct `:OnEvent` call. While on it still calls `ChallengeMode_LoadUI()`. Side effect: Blizzard's
  "timer beaten" chat lines are suppressed too. The wrap replaces a global secure code calls — first
  suspect if a "tainted by ValuTools" appears around key completion.
- WQ popup: event-driven (SUPER_TRACKING_CHANGED, zone and watch-list events; no AREA_POIS/QUEST_POI —
  they fire constantly with the map open). `ObjectiveTrackerTopBannerFrame` gets `SetAlpha(0)` only:
  Hide()/StopBanner() breaks the tracker's container bookkeeping, stopping SlideAnim stops the quest
  joining the tracker. A brief flash of its fly-to-tracker animation is accepted (native animation wins
  alpha). `ClearSuperTrack` ticker 0.5s × 4 (it can taint pooled map pins). Never touch
  UIWidgetBelowMinimapFrame.
- Non-target nameplate alpha: NAME_PLATE_UNIT_ADDED + PLAYER_TARGET_CHANGED → `SetAlpha` on
  `plate.unitFrame` (ElvUI 16 has no plate fade left to fight it).
- Target/Focus plate texture: hook `NP:Update_StatusBars` + our own ADDED/REMOVED/target/focus events
  coalesced into one `ApplyAllTextures` per frame (diff-based restore). ElvUI 16 removed
  `NP:PostUpdateAllElements`, and its driver captures `NP.NAME_PLATE_UNIT_*` by value, so hooking those
  never fires.
- Spec/talent change bar: `OverlayPlayerCastingBarFrame` goes under `E.HiddenFrame` from a post-hook on
  `StartReplacingPlayerBarAt`, only for the ApplyingTalents type (vehicles and professions share the bar). Not Hide():
  the talent window reads its `IsShown()`. Confirmed live.
- Achievement bars (`flatAchievementBars`, on by default): ElvUI's skin sets `E.media.normTex` but paints a vertical green
  gradient over it. A skin callback registered after ElvUI's sets the same color at both ends, and skins the search
  progress bar ElvUI skips. Bars confirmed live.
- Its options are spread by subject: popups in Misc > Hide Popups, the rest in Appearance > Achievements and Nameplates.
- Info panel on top (`InfoPanelAbove.lua`, saved here, option in Appearance > Unit Frames): ElvUI counts the panel in the frame height and reserves its strip at
  the bottom, so we only shift the health bar down by that strip (`AdjustPointsOffset` after `Configure_HealthBar`) and give the
  panel, portrait and glow the top. The power bar takes the pixel lost to rounding.
  Never resize or move the frame or its mover for this. Confirmed live.
  `infoPanelAboveUnits[unitframeType] = false` keeps one frame's panel at the bottom (nothing saved = on top).
  Per-frame choice confirmed live.
- Event toasts.

### LootRollHistory
Blocks the loot roll window auto-opening by `UnregisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER")` on
`GroupLootHistoryFrame` (base FrameXML, always loaded). Nothing else: no global wraps, no OnShow gate, no
forced Show(). Anything that opens this window from addon code stores tainted roll data and makes every
row tooltip throw. `/vt rolls` only prints Blizzard's own command.

### GroupFinderCounts
A child frame of `ApplicationViewer` re-fills the RoleCount texts from
`GetGroupMemberCountsForDisplay` on show/roster/roles (+1s). No hooks, no fields on Blizzard tables.
Blizzard's own UpdateInfo throws when it runs tainted by any addon and skips the counts on open; that
error isn't ours to fix. Raid listings only.
The addon named in that error changes (ElvUI, WindTools, Details, Masque, TalentTreeTweaks and us so far): being named there does
not mean we caused it. It fires on each roster change while listed; the role counts are updated before it throws.

### VendorQuickBuy
Modifier + click buys a vendor item without the popup; a second modifier opens our quantity window (more
than one stack). Invisible overlay Buttons as children of each item button while the modifier is held
(they take the hover too, and show the tooltip); they call `BuyMerchantItem` themselves. Never hook
Blizzard's click or StaticPopup path (modified clicks bypass OnClick). Multi-stack jobs tick at 0.15s,
re-check the item link each step, compute the affordable cap once. Limited-currency items keep Blizzard's
delay. No tint on the items, by request; only the buy cursor. Never set the cursor while Blizzard's button is
hovered: `MerchantFrame`'s OnUpdate sets its own on every frame (inspect with Ctrl) and the two flicker.
The overlay owns the tooltip, not the item button: GameTooltip refreshes through its owner's `UpdateTooltip`, which is
Blizzard's OnEnter there and brings its cursor back. Confirmed live.

### MacroBinds
One hidden `SecureActionButtonTemplate` per bind (type macro + macrotext), bound with
`SetOverrideBindingClick` so the keypress drives the secure click in combat.

### AddonTweaks
Workarounds for other addons and ElvUI, each with its own toggle. Re-checked against installed versions
on 2026-12-19 (Details 2026-12-10, Immersion 1.4.61, TrueStatValues 1.5.7, WindTools 4.25, ElvUI 16.04; 16.05 changed none of it).
Re-read the target code when the addon updates; a fix that silently stops matching looks exactly like
one that works.
- **Details:** filters `print("Details! (debug) auto swapping.")` (class_instance.lua) by wrapping
  `_G.print`. `print` carries secret values from other addons (BigWigs gossip): the comparison is
  `issecretvalue`-guarded and pcall'd; any wrapper on a shared global needs that.
- **Immersion:** re-fires GOSSIP_SHOW if the frame is still invisible 0.4s after it (animation
  collision). Setup retried on ADDON_LOADED/timers.
- **TrueStatValues:** strip color codes before matching the stat label (its `s <= 11` check fails on
  colored text); pcall its `OnTooltip` (unguarded `string.find` on a possibly secret item link).
- **WindTools:** (2) don't `StartMoving` a protected frame in combat (it checks the handle, not the moved
  frame); (4) Loss of Control font forced through a `SetFont` hook on the FontStrings (ElvUI and
  WindTools both skin it); (6) its keystone announcement fires on any loot (bag-scan compare) — only pass
  it through when `C_MythicPlus.GetOwnedKeystone*` changed; (8) top-center widget font via a `SetFont`
  hook per `widget.Text`, never touching WindTools' `__windSkin` flag (an earlier fix that did
  correlated with tooltip breakage); (9) its Utility announcement never reads its own Enable switch, so we
  check it before `A:Utility` runs.
  Separate option `windToolsHideWelcome` (off by default): replaces `W.ChangelogReadAlert` from our init, before WindTools
  reads it on entering the world. Confirmed live.
- **ElvUI aura row spacing:** `E:Auras_UpdateLayout` sets `lineSpacing` with no fallback; post-hook fills
  it from elementSpacing.
- **ElvUI aura bars:** detached bars lose 1 from spacing and Blizzard gets the raw height; post-hook sets
  `elementHeight = E:Scale(h)` and `lineSpacing = E:Scale(db.spacing)`.
- **ElvUI power prediction alpha:** `UF:SetStatusBarColor` never applies the custom color's alpha to the
  visible fill; hook each prediction bar texture's `SetVertexColor` (found via `E.oUF.objects`, keyed by
  texture). Guard every compare of `GetVertexColor` results with issecretvalue.
- **Player debuff groups:** merge every enabled `filterLists` group into group1, keeping only the filter
  tokens common to all (filters are AND-only; dropping tokens only widens) and an empty `candidates` table.
  Bails out if nothing is common.
- Never wrap `GameTooltip_AddWidgetSet`/`GameTooltip_ClearWidgetSet` or a widget container's methods:
  that was the source of long "tainted by 'ElvUI_ValuTools'" widget error storms (tainted tickers
  outlive the call). Errors attributed to WindTools' own UIWidget/Tooltips skins are theirs; the user's
  stopgap is turning those WindTools skins off.
- Re-running ElvUI's skipped aura updates during M+/encounters (to show party debuffs while
  `E:IsRestrictedAuras()`) was tried and removed: it correlated with UIWidget secret-number taint.

---

## ElvUI internals

```lua
local E, L, V, P, G = unpack(ElvUI)        -- core, locale, private, profile defaults, global
E:GetModule("Name", true)                   -- true = nil instead of error
E.mult, E.UIParent, E.media.normFont, E.media.blankTex, E.TexCoords, E.InversePoints
E.Libs.LAB, E.Libs.LSM
tinsert(E.ConfigModeLayouts, "VALUTOOLS")   -- /moveui filter (done in VT:Initialize)
frame.ignoreFrameTemplates = true           -- opt a CreateBackdrop/SetTemplate frame out of E:UpdateFrameTemplate
```
- Frames named `ElvUF_Player`, `ElvUF_Target`, `ElvUF_Party1`...; oUF instance is `E.oUF`
  (`E.oUF.objects` lists frames), unit in `frame.__unit`.
- ElvUI 16: modern aura code branches on `E.Modern` (Retail or Forever). Our few `E.Retail` checks are fine
  (mainline only). Aura containers are created hidden and built on first Show (`needsGroups`);
  `UF:Configure_Auras` sets `auras.allowEnable` instead of Show(). Party/raid aura containers hide for
  units ElvUI considers out of view — ElvUI's choice, not ours.
- Removed in 16: `NP:PostUpdateAllElements`, `NP:PlateFade`, `NP:ScalePlate`, `nameplates.fadeIn`.
  `E:CoroutineUpdate(fn, finish, limit)` now has a `finish` arg.
- Nameplate cast colors: interruptible = `castColor` (grey), not interruptible = `castNoInterruptColor` (red).
- Aura filters: ID allow lists only work for BUFFS on FRIENDLY units, ID block lists only for DEBUFFS on
  ENEMY units (Blizzard restriction on SetAuraGroupCandidateFilters). An ID list on friendly debuffs does
  nothing; use the category tokens. Right-click-to-filter doesn't exist on modern containers.
- Default player/party/raid debuff `filterLists`: 5 groups over HARMFUL with RAID/DISPELLABLE splits and
  candidate exclusions; `E.filterMax = 8`. Filter strings are AND-only tokens (`|`-separated, `!` negates).
- Comparing against an older ElvUI version: `gh api -H "Accept: application/vnd.github.raw"
  repos/tukui-org/ElvUI/contents/<path>?ref=v15.26`, then diff (the compare API shows 0 stats).

---

## WoW 12.x

### Secret values

```lua
-- THROW on a secret: boolean test (if s / not s on booleans), ==, <, >, arithmetic, string methods,
-- `..`, using it as a table key, string.format. GetText() is secret after SetText(secret).
-- SAFE: issecretvalue(x), x ~= nil, passing it to a Blizzard C function (SetText, SetValue, SetAlpha...),
-- C_CurveUtil.EvaluateColorValueFromBoolean(b, t, f) (b must be a real boolean, nil throws),
-- frame:SetAlphaFromBoolean(b, a1, a2), TruncateWhenZero(v), AbbreviateNumbers(v),
-- C_StringUtil.WrapString(s, prefix, suffix).
if not issecretvalue(v) and v == 0 then ... end   -- the standard guard
```
- "Returns plain" is per usage: a value safe to feed a C function was still unsafe to compare in Lua.
  Verify the exact operation.
- An uncaught error inside a hook, ticker or handler that runs within a Blizzard update chain taints the
  rest of that tick: Blizzard code after it throws "tainted by 'ElvUI_ValuTools'" with no VT frame in the
  stack. Pcall those bodies and report the error (`local ok, err = pcall(...)`; never discard it silently).
- FORBIDDEN objects (some aura-container buttons/FontStrings) refuse every method call. Check
  `obj.IsForbidden and obj:IsForbidden()` before reading, writing or hooking.
- Taint sticks to data: if addon code opens a Blizzard window or fills its tables, its later secure code
  reads tainted fields and throws. Replacing a global or a field that secure code calls taints everything
  below it. Prefer events, `hooksecurefunc`, `UnregisterEvent`, our own child frames.
- Pooled Blizzard objects (StaticPopup buttons, map pins, widget frames, nameplate castbars) are reused:
  never leave state on them; keep per-frame data in module-local tables keyed by frame.
- Ranged/visibility: `UnitInRange` is secret, `UnitIsVisible` is plain. `UnitPowerPercent` is 0–1.
- Simulate restrictions: `/console addonChallengeModeRestrictionsForced 1` (also encounter/combat
  variants; reset on reload).

### Auras
- `GetUnitAuraBySpellID`/`GetPlayerAuraBySpellID` return nil in combat for ids not on Blizzard's
  whitelist; readability is a property of the spell, probe with `C_Secrets.ShouldSpellAuraBeSecret(id)`
  and find a readable proxy (Sated debuff for lust). `C_Secrets.ShouldAurasBeSecret()` is the global probe.
- `GetAuraDataByIndex` is unsafe in combat. AuraData's duration/expirationTime can be secret even when
  the aura's presence isn't.

### Events
- Never `RegisterEvent` inside ENCOUNTER_START; pre-register and use a flag.
- `RegisterUnitEvent` with several units only fires for one; register once per unit or filter.
- `COMBAT_LOG_EVENT_UNFILTERED` and `UNIT_PING_PIN_ADDED` are HasRestrictions: registering from a function
  is forbidden. CLEU did register at pure file-load scope (pcall'd); UNIT_PING_PIN_ADDED did not. Test each
  event live. BugSack logs a forbidden call even when your pcall caught it.
- Event frames created at file load avoid ADDON_ACTION_FORBIDDEN inside VT:Initialize.
- `UNIT_SPELLCAST_*` for party members carry secret spellID/castGUID (SecretWhenUnitSpellCastRestricted).

### Other API facts
```lua
C_MerchantFrame.GetItemInfo(index)  -- not GetMerchantItemInfo; GetMerchantNumItems is still global
GetItemSpell(itemID)                -- (name, spellID)
UnitCastingInfo                     -- 9 returns (protected 7th, notInterruptible 8th, spellID 9th)
UnitChannelInfo                     -- 8 returns (no protected)
SetRaidTarget                       -- protected: no auto-marking
C_Spell.GetSpellInfo(id).castTime   -- secret
C_Spell.GetSpellCooldownDuration(id, ignoreGCD) + Cooldown:SetCooldownFromDurationObject -- survives cooldown secrecy
StatusBar:SetValue(v, Enum.StatusBarInterpolation.ExponentialEaseOut)                    -- native smoothing
```
- `C_DamageMeter`: `GetCombatSessionFromType(sessionType, meterType)` / `FromID`, `GetAvailableCombatSessions`,
  `GetSessionDurationSeconds`, `ResetAllCombatSessions`; events `DAMAGE_METER_COMBAT_SESSION_UPDATED`,
  `DAMAGE_METER_CURRENT_SESSION_UPDATED`, `DAMAGE_METER_RESET`. Types: DamageDone 0, Dps 1, HealingDone 2,
  Hps 3, Absorbs 4, Interrupts 5, Dispels 6, DamageTaken 7, AvoidableDamageTaken 8, Deaths 9,
  EnemyDamageTaken 10. Session types Overall 0, Current 1, Expired 2. Sources carry deathRecapID/deathTimeSeconds.
- MapCanvas runs in `secureexecuterange`: hooking `C_QuestLog.AddWorldQuestWatch`,
  `C_SuperTrack.SetSuperTracked*`, `QuestUtil.TrackWorldQuest`, `C_ContentTracking.SetTrackedContent` is
  forbidden; use SUPER_TRACKING_CHANGED/QUEST_WATCH_LIST_CHANGED/CONTENT_TRACKING_UPDATE.
- Countdowns: `START_PLAYER_COUNTDOWN(_, _, seconds)`, `CANCEL_PLAYER_COUNTDOWN`, `START_TIMER(type, s, total)`,
  `STOP_TIMER`.
- Stagger has no cap (Light <30%, Moderate 30–59%, Heavy ≥60% of max HP are just colors).
- ARIALN.TTF has ≡ ● ■ but not ◆. `SetCursor("Buy")` and `ShowInspectCursor()` work; "Gauntlet" is broken.
- Close-on-Escape: don't add frames to `UISpecialFrames` (secure `CloseSpecialWindows` reads it).

---

## BigWigs

```lua
-- Own message bus, dot syntax only (colon is blocked):
BigWigsLoader.RegisterMessage(receiver, "BigWigs_StartCountdown", function(event, sender, _, countdownType, duration) end)
BigWigsLoader.UnregisterMessage(receiver, "BigWigs_StartCountdown")
-- Register after PLAYER_ENTERING_WORLD + C_Timer.After(2) so plugins exist.
```
| Message | When | Args |
|---|---|---|
| `BigWigs_StartCountdown` | M+ start ("mythicplus"), arena ("pvp"), pulls | `(event, sender, nil, countdownType, duration)` |
| `Blizz_StartCountdown` | BigWigs wrapping `C_PartyInfo.DoCountdown` | `(event)` |
| `BigWigs_StopCountdown` | pull cancelled | `(event, sender)` |
| `BigWigs_StartBreak` / `BigWigs_StopBreak` | break timer | `(event, plugin, seconds)` |
| `BigWigs_FrameCreated` | skin hook, e.g. `"QueueTimer"` | `(event, frame, name)` |

Sound FileDataIDs are in BigWigs/Media/Media.lua (567397 = RaidWarning).

## LibActionButton
`E.Libs.LAB:CreateButton(slot, name, parent, config)`; fields `btn.icon`, `btn.cooldown`, `btn.Count`,
`btn.HotKey`. Skyriding counts: `C_ActionBar.GetActionDisplayCount(121–132)`.

---

## Common pitfalls

```lua
-- Field writes on Blizzard/oUF frames can taint: prefer myTable[frame] = x.
-- CreateTexture on a foreign frame taints it: create on our frame, then anchor.
-- Locals must be declared before the function that closes over them.
-- Capture loop variables in a local before a closure.
-- AceConfig: `hidden`/`disabled`/`get`/`set` on a group are inherited by its children, and are then called with the
-- CHILD's path. A path-based `hidden` on a group must also accept its children's paths, or it hides them all.
-- C_Timer.After(0) in a hook = one visible frame of delay; fine for "hide on show", wrong for layout.
-- One-shot "is addon X loaded" checks at init miss late loads: make setup idempotent and retry on
-- ADDON_LOADED/PLAYER_ENTERING_WORLD.
-- A table method can be captured BY VALUE elsewhere (driver callbacks, copied mixins): hooking or
-- replacing the table field then does nothing. Check how the caller reaches it.
-- `[healthpercent<X]` is not a valid state driver condition.
-- GetScript("OnEvent") is nil on EventRegistry frames (RaidWarningFrame).
-- Never override a secure method on GameTooltip or any Blizzard frame with a Lua function: its returns
-- become tainted and Blizzard's layout throws.
```

---

## Slash Commands

Everything is `/vt <command>`; modules add theirs with `VT:RegisterCommand` and `/vt help` lists them.
Commands are for real features only, never diagnostics.
```
/vt           open the ValuTools options (not in combat)
/vt help      list the commands
/vt lc        show the Loot Council window (also: loot, council)
/vt saved     toggle the Lockouts panel (also: lockouts)
/vt log       start combat logging now
/vt rolls     print Blizzard's loot roll window command
```

---

## Debugging resources

- BugGrabber errors persist in `WTF/Account/<ACCT>/SavedVariables/!BugGrabber.lua`
  (`BugGrabberDB.errors[]`: message, time, counter, stack, locals; flushed on reload/logout). List them with
  `awk '/^\["message"\] = /{m=$0} /^\["time"\] = /{t=$0} /^},$/{print t, m}'`, read one stack with
  `sed 's/\\n/\n/g'`. Read-only.
- Blizzard source: `gh api` on Gethe/wow-ui-source, branch `live` (Blizzard_APIDocumentationGenerated for
  API flags such as SecretReturns / SecretWhenInCombat / AllowedWhenTainted).
- Reference copies of other addons: `D:\blizzard\World of Warcraft\addons_dev` (BonusRollConfirm, EUI,
  LuckyoneUI, SimpleLootCouncil); contents change, check with `ls`.

### Installed addons that matter here

| Addon | Why |
|---|---|
| ElvUI, ElvUI_Libraries, ElvUI_Options | Core dependency |
| BigWigs + LittleWigs, DBM | BossModTweaks, AutoLogger, AbilityTimeline breaks, SoundAlerts queue bar |
| Details | AddonTweaks (debug print); CustomBackgrounds skin |
| ElvUI_WindTools | AddonTweaks target; kept on purpose, what we use from it is in `docs/addon-usage.md` |
| Immersion, TrueStatValues | AddonTweaks targets |
| RCLootCouncil | Protocol reference for LootCouncil (must not be enabled together: LootCouncil turns itself off) |
| SharedMedia (+ MyMedia, Causese) | LSM names |
| BugSack + !BugGrabber | Error capture |
| AdvancedInterfaceOptions | CVar inspection |
| Plumber | Kept on purpose (Expansion Summary etc.); what we use from it is in `docs/addon-usage.md` |

ElvUI_FCT is installed but broken since 12.x and not loaded. MPlusTimer and SavedInstances are replaced
by MythicPlusTimer and Lockouts. WaypointUI no longer needs a fix.
