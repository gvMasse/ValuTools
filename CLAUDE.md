# ElvUI_ValuTools — Developer Reference

> **⚠️ Document last updated: 2026-10-14 (WoW 12.1 / Interface 120100 + 120105, ElvUI v16.00)**
> ElvUI 16.0 (2026-10) is a structural release (E.Retail → E.Modern, aura containers
> created hidden and driven by unit-frame Show/Hide, nameplate fade/PostUpdateAllElements
> removed, new coroutine/Eventless update code). Every ElvUI-specific section below that
> predates 2026-10-14 was written against v15.x - the "ElvUI 16.0 audit" entry under
> BlizzardTweaks and the matching note under DetachedDebuffs record what was re-verified
> against v16.00 and what was only checked statically.
> This file captures findings from reading installed addon source code and in-game testing.
> Other addons (BigWigs, ElvUI, etc.) may have changed since this snapshot. Treat anything
> addon-specific as a strong hint, not a guarantee — re-read the source if behaviour diverges.
> ElvUI has been shipping near-daily updates to its aura/filter system for weeks (v15.19
> through v15.26 and counting) — if you're reading this later, re-verify the filterLists
> schema and Containers.lua mechanics described below before trusting them; they have not
> been stable version-to-version. Concretely bit this session (2026-09-14): AddonTweaks'
> playerDebuffGroupingFix had been a silent no-op for months because ElvUI removed the
> exact DB flags/mechanism ("frame.noFilter") it depended on, with zero error or visible
> signal - a fix that reads ElvUI's own config needs periodic re-verification against real
> current source, not just a working confirmation at ship time. See that section's own
> 2026-09-14 entry for the full story.

---

## Commit Rules

- Follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<scope>): <description>`
- Allowed types: `feat` · `fix` · `refactor` · `perf` · `style` · `docs` · `chore` · `test` · `revert`
- **NEVER** add a `Co-Authored-By` trailer — not for Claude, not for anyone.

---

## Project Architecture

```
Core.lua              — creates VT module, sub-module registry, the debug-print gate,
                         and the handful of REAL-FEATURE slash commands (/vt, /vtloot,
                         /vtbufftest, /vtlogger). No pure-debug slash commands exist
                         anymore (removed 2026-09-17, see "Debug Mode" below).
Modules/*.lua         — each file is one sub-module loaded in TOC order
```

### Sub-Module Pattern (canonical template)

```lua
local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- 1. Declare defaults at top-level (runs before Initialize)
P.ValuTools.myModule = {
    enable = false,
    someValue = 42,
}

-- 2. Register the sub-module
VT:RegisterSubModule({

    -- Optional - opts this module into the Developer tab's per-module debug
    -- checklist (see "Debug Mode" under Key VT Methods below). Only add this
    -- if the module actually calls VT:DebugPrint somewhere - a module with no
    -- debug output would just add a dead checkbox that does nothing.
    debugKey = "myModule",
    debugLabel = "My Module",

    -- Runs once during VT:Initialize() (after ElvUI is loaded)
    init = function()
        -- Create frames, register events, hook ElvUI functions
    end,

    -- Optional: runs on PLAYER_ENTERING_WORLD + C_Timer.After(1) each login
    update = function()
        -- Late-binding setup (e.g. re-skin frames that may not exist at init time)
    end,

    -- Adds a tab to ElvUI → Plugins → ValuTools
    options = function(args)
        args.myModule = {
            order = N,        -- determines tab position
            type  = "group",
            name  = "My Module",
            args  = {
                header = { order = 0, type = "header", name = "My Module" },
                -- ... option entries ...
            },
        }
    end,
})
```

### Core Initialization Flow

1. All `P.ValuTools.*` tables are populated as each Modules/*.lua file is executed.
2. `VT:Initialize()` fires: registers VALUTOOLS mover layout, registers EP plugin,
   calls `mod.init()` for each sub-module (pcall-protected).
3. `PLAYER_ENTERING_WORLD` + `C_Timer.After(1)`: calls `mod.update()` for each sub-module.
4. `EP:RegisterPlugin` triggers `VT:InsertOptions()` which iterates `mod.options()`.

### Key VT Methods

```lua
VT:GetFont(size)                   -- returns ElvUI media font path at given size
VT:ApplyFontStyle(fontString, sz)  -- applies global font, outline, shadow to a FontString
VT:RegisterStyleRefresh(fn)        -- fn() called whenever GlobalStyle settings change
VT:ApplySegmentStyle(frame)        -- applies VT_BACKDROP (border+bg) to a frame
-- VT._styledFrames                -- set; all frames that get re-styled on refresh
-- VT_BACKDROP = nil               -- invalidate backdrop cache before RefreshAllStyles()
```

#### Debug Mode (REWORKED 2026-09-17 - no slash commands left at all, direct user request)

```lua
-- User feedback, verbatim: "I DON'T WANT ANY /VTWHATEVER AS COMMANDS ANYMORE
-- ... I want to activate debug mode, maybe once it is active, having the
-- possibility to check or uncheck what modules I want to debug ... every /vt
-- should be replaced by event triggered print ... that shows without me
-- doing /vtping or /vtcastcolor or whatever." This removed EVERY pure-debug
-- slash command in the addon at once, not just the two named:
--   /vtdebug          - gone. Debug Mode is now ONLY the Developer tab checkbox.
--   /vtcastcolors     - gone. Its dump is still reachable - as the options
--                        panel's own "Print State" execute button (a UI click,
--                        not a command to remember).
--   /vtping           - gone outright, no replacement command. A registration
--                        failure now prints unconditionally the moment it
--                        happens instead of waiting to be asked.
--   /vtcdmextdef, /vtdebuffs, /vtpartydebuffs, /vtauraraw - gone outright.
--                        These were one-shot INVESTIGATION probes for specific
--                        bugs (see CooldownManagerCenter/DetachedDebuffs' own
--                        bug history), not general tracing - CooldownManagerCenter's
--                        one still-relevant case (STILL OPEN "vtCooldown text
--                        missing IN COMBAT") was converted to an automatic,
--                        rate-limited VT:DebugPrint fired exactly when the
--                        failure condition occurs, not a per-tick dump. If a
--                        NEW investigation needs one of these again, write a
--                        fresh probe at that time - don't assume the deleted
--                        one's exact shape still applies (this file's own
--                        long-standing rule, now doubly true since there's no
--                        command left to accidentally half-revive).
--   /vtlogger debug    - gone. AutoLogger.lua had its OWN separate debug.enable
--                        field + sub-command predating the general mechanism
--                        (CLAUDE.md had flagged this exact gap once already) -
--                        migrated onto VT:DebugPrint("autoLogger", ...) like
--                        every other module instead of keeping a bespoke one.
--                        /vtlogger itself (the real feature - force-start
--                        logging right now) is UNCHANGED.
--
-- What's left, by design: /vt, /vtloot, /vtbufftest, /vtlogger - genuine
-- feature shortcuts (open a real window, toggle a real preview mode, force a
-- real action), never diagnostics. Debug Mode itself now lives ENTIRELY in
-- the Developer options tab:
--   1. "Debug Mode" toggle - the master switch (E.db.ValuTools.debugMode).
--   2. "Modules to Debug" - a multiselect checklist, one entry per module that
--      registered a debugKey/debugLabel (see the Sub-Module Pattern above).
--      Built automatically from VT.debugModules, populated by RegisterSubModule
--      itself - there is no separate hand-maintained list to fall out of sync.
--
-- VT:DebugPrint(moduleKey, msg) - every call site across the addon now takes
-- the module's own key as its FIRST argument (previously just VT:DebugPrint(msg)).
-- Gated on BOTH the master switch AND that module's own checkbox (missing from
-- E.db.ValuTools.debugModules defaults to ON, so turning on the master switch
-- alone still traces everything until narrowed down):
function VT:DebugPrint(moduleKey, msg)
    if not E.db.ValuTools.debugMode then return end
    local dbgModules = E.db.ValuTools.debugModules
    if dbgModules and dbgModules[moduleKey] == false then return end
    E:Print(msg)
end
--
-- The underlying PHILOSOPHY did not change, only the mechanism: a real,
-- always-visible error/loss still goes through unconditional E:Print, never
-- this gate (see [[feedback_use_general_debug_mode]] and this file's own
-- CastColors/AddonTweaks history on that distinction) - what changed is that
-- EVERY diagnostic that used to require typing a command to go LOOK for
-- something now prints itself automatically, the instant the interesting
-- event happens, exactly like this addon's other logs (e.g. AutoLogger's own
-- "Autologging start/end" prints). While auditing every existing call site for
-- this rework, one leftover gap in the SAME class this file had already fixed
-- once elsewhere (CastColors' OnEvent dispatcher's own pcall, still printing
-- through the debug-gated path instead of the already-established
-- ReportCastColorsError) was found and fixed too - see CastColors' own section.
```

#### VT.API (added 2026-10-14) - native replacements for removed/deprecated globals

```lua
-- Core.lua. Take WoW API functions from here instead of probing for a global
-- (`GetSpecialization and GetSpecialization()` style guards are gone):
VT.API.IsSpellKnown(spellID, isPet)   -- C_SpellBook.IsSpellInSpellBook(id, bank, false)
VT.API.IsPlayerSpell(spellID)         -- C_SpellBook.IsSpellKnown(id, Player)
VT.API.GetSpecialization / GetSpecializationInfo   -- C_SpecializationInfo.*
VT.API.GetItemCount                   -- C_Item.GetItemCount
VT.API.IsEncounterInProgress          -- C_InstanceEncounter.IsEncounterInProgress
VT.API.GetTemporaryEnchantmentInfo    -- C_PaperDollInfo.* (replaces GetWeaponEnchantInfo)
-- The table is built at FILE LOAD of Core.lua, so a missing C_ function there would
-- kill the whole addon: IsEncounterInProgress and GetTemporaryEnchantmentInfo (the two
-- newest) fall back to the legacy global / a GetWeaponEnchantInfo adapter.
-- Why: the old globals are compat shims that only exist while Blizzard_Deprecated*
-- loads (CVar loadDeprecationFallbacks), and some (GetSpellCooldown) are already gone.
-- Check a function against Blizzard_Deprecated* in Gethe/wow-ui-source (`live` branch)
-- before assuming a global still works. Reference-only names (C_SpellBook etc.) must
-- also be listed in .luacheckrc read_globals.
```

#### Options helpers (added 2026-09-07 - use these for new/touched options() entries)

```lua
-- Every module's options() function used to hand-write full AceConfig table
-- literals per entry (6-8 lines apiece, repeated hundreds of times across
-- 20+ modules). These collapse the common shapes into one-line constructors.
-- Modeled after LuckyoneUI's own internal options-helper library (a separate
-- ElvUI-plugin addon compared against this one) but reimplemented against
-- how this codebase actually writes get/set - plain functions reading
-- E.db.ValuTools.<module>.<key> directly, matching every existing module,
-- NOT LuckyoneUI's own info[#info]-path-walking approach (would require
-- every option's widget key to exactly match its DB key, not a safe
-- assumption across this addon's existing, inconsistently-named options).
--
-- Adopted INCREMENTALLY, not as a mass rewrite - existing hand-written
-- options are untouched and keep working exactly as before. Only
-- ReleaseGuard.lua has been retrofitted so far, as the proof-of-concept.
VT:OptHeader(name, order)
VT:OptDesc(text, order)
VT:OptToggle(name, desc, order, getFn, setFn, extra)   -- extra: merged AceConfig fields (width, disabled, etc.)
VT:OptSlider(name, desc, order, min, max, step, getFn, setFn, extra)
VT:OptSelect(name, desc, order, valuesFnOrTable, getFn, setFn, extra)
VT:OptColor(name, desc, order, getFn, setFn, extra)    -- getFn returns r,g,b; setFn receives (_, r, g, b)
VT:OptExecute(name, desc, order, func, extra)
-- `desc` may be nil (omit the tooltip line entirely) - not every entry needs one.
```

### ElvUI Movers

```lua
local anchor = CreateFrame("Frame", "VT_FooAnchor", E.UIParent)
anchor:SetSize(w, h)
E:CreateMover(anchor, "VTFooMover", "ValuTools: Foo Label",
              nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
-- "VALUTOOLS" makes it visible in /moveui → ValuTools filter
-- Unlock movers: /moveui
```

### ElvUI Options DB Access

```lua
E.db.ValuTools.myModule.someKey       -- current value
P.ValuTools.myModule.someKey          -- default value
```

### LibElvUIPlugin & Config Registration

```lua
local EP = LibStub("LibElvUIPlugin-1.0")
-- EP:RegisterPlugin(addonName, optionsFn, self)
-- optionsFn = VT.InsertOptions — called each time /ec opens
```

### LSM (LibSharedMedia) Pickers

```lua
local lsm = E.Libs and E.Libs.LSM
-- For type="select" dropdowns, values MUST use HashTable, not List:
values = lsm:HashTable("font")      -- CORRECT: string → string
values = lsm:List("font")           -- WRONG: numeric keys, breaks AceGUI select
-- Fetch a path:
local path = lsm:Fetch("font", name)
```

---

## Module-by-Module Reference

### GlobalStyle

**Purpose:** shared font, border, background for all VT frames.

- `VT_BACKDROP` is a cached backdrop table. Set `VT_BACKDROP = nil` before calling `RefreshAllStyles()` when the texture changes — otherwise the old texture stays cached.
- `IsOwnedByUnitFrame(frame)`: checks `frame.__elements` two levels up. **Never** use `.unit` to detect oUF frames — `GameTooltip.unit` is set by Blizzard tooltips and causes false positives that spread taint into the tooltip layout system.
- **UF backdrop override (rewritten 2026-09-09, current design):** stale doc note removed — the old design patched `frame.callbackBackdropColor` per-frame and hooked only `E.UpdateBackdropColors`/`UF.HandleStatusBarTemplate`. That failed for ElvUI's "Transparent" bar style (`callbackBackdropColor` deliberately left `nil` there — confirmed via `UF:HandleStatusBarTemplate`) and any other ElvUI code path calling `SetBackdropColor`/`SetVertexColor` directly. Current design hooks the actual setter methods (`frame:SetBackdropColor`, `bar.bg:SetVertexColor`) via `hooksecurefunc`, so any caller's color-setting attempt gets corrected right after — see `GlobalStyle.lua`'s own header comment for the full history (two confirmed live crashes fixed along the way: a stale-global nil-index throw, and `hooksecurefunc` on a `bar.bg` that's actually a Frame, not a Texture, for `PVPSpecIcon`-type elements).

#### BUG (fixed 2026-09-09): unit frame background rendered way darker than the configured opacity

```lua
-- Reported: background alpha slider set to 0.5, rendered background looked far
-- more opaque than that. Root-caused via ElvUI's own source (Elements/Health.lua,
-- Elements/Power.lua), not guessed: health.bg/power.bg is a texture created ON
-- THE BAR ITSELF and SetAllPoints() to it - it fully covers the bar's own
-- footprint, edge to edge. The backdrop frame sits ONE FRAME LEVEL BELOW the bar
-- (Power.lua: `power.backdrop:OffsetFrameLevel(-1, power)`) - i.e. directly
-- underneath bg, same area. The UF backdrop override was tinting BOTH layers
-- with the identical translucent color (frame:SetBackdropColor AND
-- bar.bg:SetVertexColor, same r/g/b/a) - two stacked alpha layers over the same
-- pixels composite to roughly 1-(1-a)^2, so two 0.5-alpha layers render at
-- ~0.75, visibly much darker than configured.
--
-- FIX: bg is the layer actually seen (it's on top, full coverage); the backdrop
-- underneath it is only ever visible in its own border inset (a ~1px sliver).
-- Whenever a colorable bg exists on the bar, the backdrop now gets alpha 0
-- instead of a second copy of the real color - bg alone carries the configured
-- opacity, so what's on screen matches the slider exactly. See BackdropAlpha()
-- in GlobalStyle.lua.
```

#### Aura Bars: our background color + even spacing (2026-12-13)

```lua
-- User request: target Aura Bars (spacing 1, detached) sometimes touch/overlap, and their
-- background should be our transparent one. Read from ElvUI 16 + Blizzard's AuraContainer
-- source (`live`). User, 2026-12-13: "seems to work fine".
--
-- SPACING (AddonTweaks.lua FixAuraBarLayout, same auraLineSpacingFix toggle), two causes:
--   1. UF:Configure_AuraBars: bars.spacing = db.spacing - (detached and 1 or 0) -> 1 becomes 0.
--   2. E:Auras_UpdateButton sizes the bar with E:Scale(height), but E:Auras_UpdateLayout gives
--      Blizzard the RAW height, and AnchorUtil.ApplyFlowLayout steps by elementHeight +
--      lineSpacing with no rounding. Height 17 at 4K / UI scale 0.533 (mult 0.667) = 25.5px
--      steps for 25px bars, so the gap alternates 0/1px; where mult > 1 E:Scale rounds UP and
--      the bars really overlap.
--   Fix: post-hook Auras_UpdateLayout, elementHeight = E:Scale(it), lineSpacing =
--   E:Scale(db.spacing). Normal aura ICONS have the same raw-vs-scaled mismatch (elementWidth/
--   elementHeight), untouched here - a likely cause of DetachedDebuffs' old "inconsistent gap
--   between icons" bug, check that first if it comes back.
--
-- BACKGROUND (GlobalStyle.lua StyleAuraBar, "Apply to Aura Bars", default on). The bar is drawn
-- inside out: button.statusbar is the USED-UP time in the backdrop color, over
-- button.dispelBorder, which is the debuff color across the whole bar. So the statusbar gets our
-- color, dispelBorder is re-anchored to stop at the statusbar texture's edge, and
-- statusbar.backdrop.Center (a second dark layer) is hidden. If the colored part now looks
-- brighter than before, that hidden Center was tinting it.
-- Buttons are DenyTaintedAccessWhenAurasAreSecret: never touch them outside
-- E:Auras_UpdateButton(s), which skips itself when E:IsRestrictedAuras().
```

### AbilityTimeline

**Purpose:** ElvUI-styled encounter ability timeline + pull-countdown overlay.

#### C_EncounterTimeline API (confirmed 12.x)

```lua
C_EncounterTimeline.IsFeatureEnabled()        -- bool, plain
C_EncounterTimeline.IsFeatureAvailable()      -- bool, plain
C_EncounterTimeline.GetEventList()            -- array of event IDs (plain)
C_EncounterTimeline.GetEventInfo(eventID)     -- table; fields confirmed PLAIN (not secret)
C_EncounterTimeline.GetEventTrack(eventID)    -- trackID (plain)
C_EncounterTimeline.GetTrackType(trackID)     -- type enum (plain)
C_EncounterTimeline.GetEventTimeRemaining(id) -- seconds remaining
C_EncounterTimeline.SetEventIconTextures(eventID, mask, textureTable)
```

#### SetEventIconTextures pattern (CRITICAL)

```lua
-- ALWAYS Show() all support textures FIRST, then call SetEventIconTextures.
-- The API writes texture+alpha internally but does NOT call Show().
-- Reading GetAlpha() after SetEventIconTextures returns a SECRET value — never do it.
for _, tex in ipairs(icon.supportTextures) do tex:Show() end

C_EncounterTimeline.SetEventIconTextures(eventID, 1,   { dangerTexture })   -- mask=1
C_EncounterTimeline.SetEventIconTextures(eventID, 126, dispelTextures)      -- mask=126
C_EncounterTimeline.SetEventIconTextures(eventID, 896, roleTextures)        -- mask=896
```

#### Support icon positioning

```lua
-- Dispel icons anchored above the icon, right-to-left:
tex:SetPoint("CENTER", iconFrame, "TOPRIGHT", (i-1) * -(supSz + supGap), 0)
-- Store event ID on icon frame:
iconFrame._eventID = eventID
```

#### Break timers on the track (2026-12-11)

```lua
-- Neither DBM nor BigWigs puts break timers on Blizzard's encounter timeline (their
-- break is a plain addon bar), so the track never saw them. On BigWigs_StartBreak
-- (plugin, seconds) / DBM_TimerBegin with modId == "BreakTimerCountdownDummy" (DBM's
-- UserTimers.lua break mod) we call C_EncounterTimeline.AddScriptEvent({ spellID = 0,
-- iconFileID = 237538, duration, overrideName = "Break" }) and cancel it on
-- BigWigs_StopBreak / the matching DBM_TimerStop id. One event at a time, so DBM +
-- BigWigs both firing for the same break doesn't double it. Toggle: breakTimer
-- (default on). Side effect: DBM mirrors script events as its own bar
-- (EncounterEvents.lua) unless its "don't show user timers" option is on - a second
-- "Break" bar in DBM; BigWigs ignores source == 1. NOT YET LIVE-CONFIRMED (in
-- particular that AddScriptEvent accepts spellID = 0 outside an encounter - DBM's
-- own test uses a fake 12345).
```

#### Pull Countdown

- Listens to `START_PLAYER_COUNTDOWN` / `CANCEL_PLAYER_COUNTDOWN` (manual pull timers via C_PartyInfo.DoCountdown).
- Listens to `START_TIMER` / `STOP_TIMER` (WoW built-in arena/scenario countdowns). Cap at ≤ 30s; long BG prep timers fire `START_TIMER` too at 60s+.
- M+ key-start countdown comes from BigWigs `BigWigs_StartCountdown` (countdownType=="mythicplus"), not a WoW event. See BigWigs section.
- `IsEncounterInProgress()` guard: skip manual pull countdown only; NOT for `START_TIMER` (arena fires before combat).
- `STOP_TIMER` may not exist on all builds — register with `pcall(frame.RegisterEvent, frame, "STOP_TIMER")`.
- Frame: `VT_CountdownFrame`, mover: `VTCountdownMover`.

### CooldownManagerCenter

**Purpose:** skin and reposition Blizzard's Cooldown Manager viewer frames.

#### Viewer frame names (as of 12.x)

```
EssentialCooldownViewer       -- icon viewer
UtilityCooldownViewer         -- icon viewer
BuffIconCooldownViewer        -- icon viewer
BuffBarCooldownViewer         -- bar-type viewer (Tracked Bars only)
ExternalDefensivesFrame       -- Blizzard's external defensive frame (NOT CooldownViewer pattern)
```

> `ExternalCooldownViewer` does NOT exist in 12.x — it was removed. Do not look for it.

#### BuffBarCooldownViewer frame structure

```
BuffBarCooldownViewer
  └─ [child frames = bar rows]
       ├─ .Icon           -- icon container Frame
       │    └─ .Icon      -- actual Texture (nested: frame.Icon.Icon is the texture)
       ├─ .Bar            -- StatusBar
       └─ .Cooldown       -- Cooldown frame
```

#### ExternalDefensivesFrame structure

```lua
ExternalDefensivesFrame.auraFrames   -- indexed array of icon button frames
-- VT skinning entry: SkinExternalDef() + ExtDefSetup()
-- Mover: VTCdvExternalDefsMover, DB key: externalBars
```

#### Icon viewer anchor sizes

```lua
GetAnchorSize(def):
  icon viewers → def.iconSize or 30  (square)
  bar viewer   → (def.barWidth or 200) × (def.barHeight or 20)
```

#### Layout directions

`CENTER_H`, `CENTER_V`, `DOWN`, `UP`, `LEFT`, `RIGHT` — icons positioned relative to `viewerAnchors[def.name]`.

#### RefreshLayout hook

```lua
-- Hook fires AFTER Blizzard's layout is done — run inline, no C_Timer.After(0)
local hookDef = def   -- capture def BEFORE the closure (upvalue, not loop variable)
hooksecurefunc(v, "RefreshLayout", function()
    if not IsEnabled() then return end
    LayoutIconViewer(hookDef)
end)
```

#### Cooldown swipe fix

```lua
-- Explicit SetPoint to force the swipe texture to cover the icon correctly:
swipe:SetPoint("TOPLEFT",     icon, "TOPLEFT",     0, 0)
swipe:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
swipe:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
```

#### BUG (fixed): External Defensives missing cooldown text — dropped pcall guard was ALSO the source of a separately-reported taint cascade

```lua
-- SkinExternalDef()'s button.Update hook calls C_UnitAuras.GetAuraDuration("player",
-- buttonInfo.auraInstanceID) to drive the custom vtCooldown swipe/text. Commit c380a63
-- (2026-04-13) originally pcall-wrapped this call, but commit 07d1dd68 (2026-04-24,
-- "fix: private auras, cast colors, sound alerts, buff reminders, FCT cleanup") dropped
-- the guard while rewriting the timer to use SetCooldownFromDurationObject - a plain
-- regression, unrelated to any 2026-08-15 session work, just newly noticed then.
--
-- A secret auraInstanceID (12.x, instanced content - the same secret-aura regime
-- documented throughout this file) makes the unguarded call throw "GetAuraDuration():
-- Auras cannot be accessed when secret while tainted by '<addon>'". Two compounding
-- effects from one uncaught throw:
--   1. It skips the SetCooldownFromDurationObject/Clear call entirely, leaving
--      vtCooldown's countdown text stuck or missing - the reported symptom ("CDM
--      Ext. Defensives don't have cooldown texts anymore").
--   2. Since it throws UNCAUGHT inside hooksecurefunc(button, "Update", ...), itself
--      running inside Blizzard's own CDM button-refresh chain, it taints the REST of
--      that execution tick with ElvUI_ValuTools taint (see the top-level "An uncaught
--      error touching a secret value can cascade into UNRELATED Blizzard code"
--      section) - very plausibly the TRUE source of a separately-reported, harder-to-
--      pin-down bug this same session: "128x GetAuraDuration()... tainted by
--      'ElvUI_ValuTools'". Two OTHER fixes (in AddonTweaks.lua and DetachedDebuffs.lua)
--      were reverted chasing that cascade without ever confirming they were the actual
--      cause - this was the real source the whole time, just in a completely
--      different module from where the symptom (missing debuff/aura data elsewhere)
--      was being chased.
--
-- Root-caused via a dedicated debugger-agent investigation (git-history mining with
-- `git log -p -S"GetAuraDuration"` to find exactly where the guard was dropped, plus
-- cross-referencing EllesmereUI's own CDM code - EllesmereUICdmBuffBars.lua guards
-- every aura-instance/duration read with issecretvalue() before the call AND pcall
-- around the call itself), not a guess.
--
-- FIX: issecretvalue()-guard auraInstanceID before use, pcall the GetAuraDuration
-- call, and pcall-wrap the WHOLE hook body (it runs inside a Blizzard update chain -
-- matches this file's own "Common Patterns" guidance) so any future unguarded call
-- added here can't repeat the cascade:
local iid = buttonInfo and buttonInfo.auraInstanceID
local dur
if iid and not issecretvalue(iid) and C_UnitAuras and C_UnitAuras.GetAuraDuration then
    local durOk, d = pcall(C_UnitAuras.GetAuraDuration, "player", iid)
    if durOk then dur = d end
end
if dur then self.vtCooldown:SetCooldownFromDurationObject(dur) else self.vtCooldown:Clear() end
```

#### BUG (fixed, CONFIRMED live via /vtcdmextdef): External Defensives shows Blizzard's OWN duration text alongside ours

```lua
-- After the fix above landed, the user retested and reported Blizzard's native
-- duration text visible again ("on the side of the icons") alongside VT's own
-- on-icon vtTimer - a DIFFERENT bug from the missing-text one, just masked by it
-- (when vtCooldown never rendered, "no text at all" read as one bug rather than
-- two: Blizzard's own text ALSO wasn't being suppressed correctly).
--
-- FIRST ATTEMPT (shipped, then CONFIRMED STILL BROKEN via /vtcdmextdef, 2026-08-16):
-- tried SetHideCountdownNumbers(true) on button.Duration on the theory it's a
-- Cooldown-type widget (both EllesmereUI's EllesmereUICdmHooks.lua and ElvUI's own
-- Cooldowns.lua E:CooldownText use exactly this API for exactly this purpose,
-- never a Show/SetShown hook), kept the existing SetShown hook as a fallback. Live
-- probe output proved the premise wrong:
--   [button N] Duration objType=FontString hasSetHideCountdownNumbers=false IsShown=true vtDurationHooked=true
-- button.Duration is a plain FontString, not a Cooldown-type widget -
-- SetHideCountdownNumbers had nothing to attach to and silently never engaged
-- (the `type(...)=="function"` guard correctly skipped it, no error). And
-- IsShown=true despite vtDurationHooked=true plus an unconditional
-- `self.Duration:Hide()` on every button:Update() call proved the SetShown hook
-- alone wasn't enough either - something re-shows it through a call path that
-- hook doesn't catch.
--
-- ROOT CAUSE (root-caused via a dedicated debugger agent citing the live probe,
-- not a guess): hooksecurefunc binds to a named METHOD, not to "visibility
-- changed" - Show() and SetShown() are two independently-callable spellings of
-- the same outcome and must each be hooked separately. Only SetShown was ever
-- covered (tuned against a live client in April, commit 4a41ebc, which replaced
-- an EARLIER Show()-hook because "Blizzard calls SetShown(true), not Show()" -
-- that reasoning was true for whatever called it in April, but evidently isn't
-- the only caller anymore). Same "hooked the call path you saw, bypassed by
-- another" bug class as the LossOfControl font race and this module's own
-- already-fixed missing-text issue - now hit a THIRD time on the same feature.
--
-- FIX: hook Show() in addition to SetShown(), a strict superset of coverage:
if type(button.Duration.SetHideCountdownNumbers) == "function" then
    pcall(button.Duration.SetHideCountdownNumbers, button.Duration, true)
end
hooksecurefunc(button.Duration, "Show", function(self)
    self:Hide()
end)
hooksecurefunc(button.Duration, "SetShown", function(self, show)
    if show then self:Hide() end
end)
```

```
-- Debug command /vtcdmextdef (dumped button.Duration's object type, whether
-- SetHideCountdownNumbers exists on it, its shown state, and each button's
-- cached last-Update auraInstanceID/duration outcome) was removed 2026-08-17
-- once both bugs below were confirmed fixed live - see "Debug Slash Commands".
```

#### Pandemic (red "expiring") glow on CDM icons/bars is Blizzard's, hidden by re-parenting (2026-10-09)

```lua
-- User report: "some buff in the CDM have a kind of highlight when expiring,
-- like some kind of red glow - how to remove?" Not ValuTools (zero pandemic/glow
-- references in this module or anywhere in the addon) and not any other installed
-- addon (grep of the whole AddOns folder: only Details' DF lib mentions it).
-- Blizzard_CooldownViewer/CooldownViewer.lua (Gethe/wow-ui-source via `gh api`):
-- CooldownViewerItemMixin:CheckPandemicTimeDisplay -> ShowPandemicStateFrame ->
-- viewer:SetupPandemicStateFrameForItem acquires a frame from
-- viewer.pandemicIconPool (template CooldownPandemicFXTemplate, or
-- CooldownPandemicBarFXTemplate on the bar viewer), SetParent(item), then
-- viewer:AnchorPandemicStateFrame(frame, item). It runs for ANY aura whose spell
-- supports a PandemicTime alert and is inside its refresh window - there is NO
-- Blizzard toggle for it (the Cooldown Manager's per-item "alerts" are separate
-- sound/visual events, not this indicator).
--
-- FIX (CooldownManagerCenter.lua, hidePandemicGlow, default true): post-hook each
-- viewer INSTANCE's AnchorPandemicStateFrame (the only step that receives the
-- pooled frame - SetupPandemicStateFrameForItem returns it, which a hooksecurefunc
-- post-hook cannot see) and SetParent it to E.HiddenFrame. The template is
-- self-contained (AnimateWhileShownTemplate + children, no parent lookups), so a
-- hidden parent just stops it rendering; Blizzard's next Acquire re-parents it to
-- the item and our hook re-hides it, so toggling the option off needs no cleanup.
-- Chosen over SetAlpha(0) on purpose: its AnimationGroups drive alpha natively and
-- win that write (same lesson as the M+ banner and WQ popup sagas in BlizzardTweaks),
-- and over overriding the shared CooldownViewerItemMixin (a Lua replacement would
-- run Blizzard's secret-aura CDM chain tainted). Independent of the module's
-- `enable` skinning toggle. NOT YET LIVE-CONFIRMED.
```

#### BUG (STILL OPEN - premature "fixed" claim retracted): vtCooldown text missing specifically IN COMBAT

```lua
-- Separate from the duration-text bug above: the user reported "our custom
-- cooldown is not [showing]" - i.e. the vtCooldown swipe overlay this module
-- builds to replace Blizzard's native display never rendered anything, not just
-- its text.
--
-- LEADING HYPOTHESIS at the time (auraInstanceID secret in essentially all real
-- usage, so `dur` stays nil and vtCooldown:Clear() always wins) was believed
-- unnecessary to fix after widening the /vtcdmextdef probe (which had been
-- capping at 3 buttons and missing the active one) - user-confirmed live (resto
-- druid, Ironbark cast on self): the custom timer rendered correctly. That
-- "confirmed" claim was PREMATURE and has been retracted: the test was Ironbark
-- cast on SELF, not necessarily during real combat, and a follow-up report says
-- the text specifically does not show WHILE IN COMBAT - i.e. exactly the
-- combat-vs-out-of-combat secret-value split this codebase has already hit
-- repeatedly elsewhere (BuffReminders' COMBAT_SAFE_SPELLS whitelist, C_UnitAuras
-- returning nil for non-whitelisted spell IDs during encounters per this file's
-- own "C_UnitAuras in Combat" section). The original hypothesis - auraInstanceID
-- becomes secret and `dur` stays nil, so vtCooldown:Clear() wins - is very
-- plausibly correct after all, just for a narrower condition (in combat
-- specifically) than first assumed, and the earlier out-of-combat-ish test
-- happened not to exercise it.
--
-- NOT YET RE-INVESTIGATED with the correct condition isolated. Do not re-declare
-- this fixed again without live data gathered specifically WHILE IN COMBAT
-- (dungeon/raid pull, real external defensive cast under fire) - a self-cast test
-- outside a real encounter is not sufficient evidence either way for this bug,
-- per the lesson just learned.
--
-- Static investigation (dedicated debugger agent, 2026-08-17) found two useful
-- leads by cross-referencing EllesmereUI, though neither is live-confirmed yet:
--
-- 1. C_Secrets.ShouldAurasBeSecret() - a global, NO-ARGUMENT restriction probe,
--    distinct from the per-spell C_Secrets.ShouldSpellAuraBeSecret(id) already
--    documented elsewhere in this file. Not previously used anywhere in this
--    addon (confirmed via grep - zero references outside this file's own prose).
--    Found via EllesmereUI's EllesmereUI_AuraKit.lua AK.AurasRestricted()
--    (~line 1268), which checks it FIRST before ever attempting a live aura read.
--    EllesmereUI's own comment on an IDENTICAL "player"-unit GetAuraDuration call
--    (EllesmereUIQoL_Bloodlust.lua ~line 377) warns the failure isn't purely a
--    function of issecretvalue(iid) - GetAuraDuration can fail more broadly
--    during combat/instance aura restrictions even with a clean-looking ID. Now
--    cached every Update as vtLastAurasRestricted, alongside the actual pcall
--    error string (vtLastDurErr, not just a pass/fail bit) - both printed by the
--    re-added /vtcdmextdef.
--
-- 2. Possible alternative fix direction, NOT yet validated: rather than keep
--    trying to derive duration data ourselves (which may be structurally
--    restricted in combat regardless of guard quality), RESTYLE Blizzard's own
--    display instead - the same "hook the setter, keep the native data source"
--    pattern already proven for DetachedDebuffs' duration-text font. This is only
--    worth pursuing IF live data confirms (a) button.Duration's text is actually
--    live-ticking through combat (not just correct at one glance - unconfirmed),
--    and (b) whether a native Cooldown-type widget exists on these buttons
--    besides VT's own from-scratch vtCooldown (no evidence either way from static
--    reading - neither EllesmereUI nor Plumber references this frame's button
--    structure at all, since EllesmereUI's own "External Defensive" code is for
--    its own unrelated replacement aura-bar widget, not Blizzard's native
--    ExternalDefensivesFrame). /vtcdmextdef now does a live children/regions scan
--    plus a two-sample GetText() check specifically to answer both questions.
--
-- Do not implement either direction without that live data first - this bug has
-- already been declared fixed prematurely once.
```

#### /vtcdmextdef removed (2026-09-17) — its ongoing job moved onto an automatic, rate-limited print

```lua
-- Per direct user request (see Core.lua's "Debug Mode" section), every pure
-- debug slash command in the addon was removed at once, including this one -
-- with no command left to read them, the vtLastInCombat/vtLastAurasRestricted/
-- vtLastIidPresent/vtLastIidSecret/vtLastDurPresent/vtLastDurErr/
-- vtLastButtonInfoDump fields this bug's own investigation cached onto each
-- button became dead weight (still computed, never read again).
--
-- Replaced with a direct VT:DebugPrint("cooldownManagerCenter", ...) fired at
-- the EXACT moment this investigation actually cares about - an aura instance
-- ID is present but GetAuraDuration still didn't produce a duration - instead
-- of either a per-tick spam (this hook fires on every External Defensive
-- button update, live during a real cast) or a manual on-demand dump. Rate-
-- limited to once every 10s via a file-scope local (lastExtDefDiagPrint,
-- declared OUTSIDE SkinExternalDef() itself since that function re-runs and
-- would otherwise reset the limit every time). The full per-field buttonInfo
-- dump was dropped entirely rather than folded into the automatic print - it
-- was only ever useful for a human eyeballing a live table on demand, not as
-- a repeating log line.
--
-- This does NOT change the bug's own open status - still not re-confirmed
-- with real in-combat data. If it's revisited, `/vtdebug` is gone; turn on
-- Debug Mode + check "Cooldown Manager" in the Developer tab's module list
-- instead, then get an External Defensive active while in combat and read
-- whatever prints.
```

### HealerLayout

**Purpose:** while in a HEALER spec, show the player in the party grid (solo too) and
reduce the player frame to its power bar. Reverts on spec change. Confirmed working in-game.

#### ElvUI unit frame facts this relies on

```lua
-- There is NO health.enable in ElvUI: the health bar is anchored to fill whatever the
-- power bar leaves over (Health.lua Configure_HealthBar), so it CANNOT be disabled via
-- the profile.  Hide it with alpha 0 on the bar — that also takes its backdrop, bg,
-- absorbs and heal-prediction (all children).  The health TEXT is NOT a child: it is
-- created on the FRAME's RaisedElementParent (Health.lua:47), so parent alpha never
-- reaches it and it must be alpha'd separately.

-- Custom texts: frame.customTexts[name] FontStrings, driven by
-- frame.db.customTexts[name].enable.  Configure_CustomTexts re-Shows them from the
-- profile on EVERY frame update — re-hide from a hook, not once.

-- Party header ALREADY carries showSolo=true (UnitFrames.lua:1168).  The only thing
-- hiding party frames when alone is the visibility state driver
-- ("[group:raid] hide; [group:party] show; hide").  Swap it for "[group:raid] hide; show".
```

#### Power-bar-fills-frame geometry (exact, do not eyeball)

```lua
-- With B = UF.BORDER, S = UF.SPACING, PH = frame.POWERBAR_HEIGHT:
--   health bottom = (B+S) + BOTTOM_OFFSET, BOTTOM_OFFSET = PH - (B-S)   [Health.lua]
--   power  bottom = (B+S)                                                [Power.lua]
-- So power's bottom is exactly BOTTOM_OFFSET below health's bottom.  To make power
-- cover health+power (frame keeps its footprint — needed for frame alignment):
local drop = frame.POWERBAR_HEIGHT - (UF.BORDER - UF.SPACING)
power:ClearAllPoints()
power:Point("TOPLEFT",     health, "TOPLEFT",     0, 0)
power:Point("TOPRIGHT",    health, "TOPRIGHT",    0, 0)
power:Point("BOTTOMLEFT",  health, "BOTTOMLEFT",  0, -drop)
power:Point("BOTTOMRIGHT", health, "BOTTOMRIGHT", 0, -drop)
-- Anchored to HEALTH (not the frame) so a later Configure_HealthBar carries power with it.
-- Skip when POWERBAR_DETACHED / USE_INSET_POWERBAR / USE_MINI_POWERBAR / USE_POWERBAR_OFFSET —
-- those layouts do not reserve the bottom strip.
```

#### Hooks + protected paths

```lua
-- Re-apply after ElvUI rebuilds: Configure_HealthBar (resets alpha), Configure_Power
-- (re-anchors), Configure_CustomTexts (re-Shows texts).
-- PROTECTED, defer to PLAYER_REGEN_ENABLED:
--   UF:CreateAndUpdateHeaderGroup("party")  -- secure header state driver
--   UF:CreateAndUpdateUF("player")          -- SetSize on a secure frame
-- Originals of overwritten ElvUI settings are saved in the PROFILE (healerLayout.saved
-- + .applied), NOT a Lua upvalue: a /reload while applied would otherwise re-capture our
-- own overrides as the "originals" and they could never be restored.
```

### ClassResources: Power Auto-Hide — REMOVED (2026-09-09, same day it shipped)

**Would have been:** hide a unit frame's power bar when its CURRENT power is 0
(per frame type: player/target/focus/pet/party/partypet/raid/raidpet/boss/arena),
as an option group on Class Resources' own General tab. Genuinely different from
ElvUI's own "Auto Hide" (Unitframes > <unit> > Power) - confirmed via ElvUI's
source (Elements/Power.lua, UF:PostUpdatePower) that toggle hides MANA/FOCUS/
ENERGY-type bars only when FULL and RAGE/RUNIC POWER-type bars only when EMPTY,
so a creature that never uses a mana/focus/energy-type resource (sits at 0 all
fight) is never hidden by it - the exact gap this would have closed.

**REMOVED per direct user report:** caused a real, visible UI bug - other
elements visually shifting position - with **no BugSack error at all**. Pulled
immediately rather than chased further; root cause of the visual shift was
never identified (the debugging session was still working through a SEPARATE,
already-diagnosed "player not hiding" issue when the shift was reported, and
the feature was removed before that could be investigated too). If revisited,
do not assume the closing bugs below were the only problems - the actual
shipping blocker was never found.

Do not re-add this feature via hooksecurefunc on a unit frame's Power bar
PostUpdate without first confirming, live, that Hide()/Show() on that specific
StatusBar has no effect on sibling layout (health bar reflow, custom text
anchors, etc.) - a plain Hide() looked safe by analogy to HealerLayout's own
player-power-bar handling, but evidently was not, for reasons never pinned
down here.

Three real, confirmed bugs were found and fixed along the way before the
final pull - kept as lessons in case this is ever attempted again, from a
DIFFERENT angle:

```lua
-- 1. Purely event-reactive, no immediate check. hooksecurefunc on a bar's
--    PostUpdate only fires on a power VALUE CHANGE - a Demon Hunter's
--    Fury/Pain (or a boss's spawn power) can already be static at 0 at the
--    moment a checkbox is enabled or the game reloads, with no future event
--    ever coming to trigger the hook. FIX: also actively re-read
--    UnitPower(unit) on every discovery pass and on a periodic ticker,
--    instead of purely waiting on a callback.

-- 2. TWO wrong assumptions about oUF/ElvUI internals, neither verified
--    against real source before shipping, both silent (no error - just a
--    permanent no-op):
--      a. `_G.ElvUF` does not exist. ElvUI's own UnitFrames.lua declares its
--         oUF instance as `local ElvUF = E.oUF` - a file-local alias, never
--         a global. "ElvUF_Player" etc. are just frame NAME strings, unrelated
--         to the variable holding the oUF instance itself. Use E.oUF directly.
--      b. `frame.unit` does not exist either - oUF stores it as
--         `frame.__unit` (double underscore; confirmed via oUF's own
--         events.lua, Private.UpdateUnits, and read back the same way in
--         oUF's castbar/grouproleindicator/tags elements). This is a
--         DIFFERENT field from the single-underscore `.unit` this file's own
--         top-level "never use .unit to detect an oUF frame" warning is
--         about (that one concerns Blizzard/GameTooltip's own convention) -
--         the two are unrelated despite the similar name.
--    LESSON: plausible-looking Lua that references a name from a DIFFERENT,
--    half-remembered convention (a naming string, an unrelated warning) is
--    not the same as verifying against the actual, currently-installed
--    source - both bugs would have been caught immediately by a single grep.

-- 3. matching purely on frame.__unit pulled in frames that are NOT the real
--    gameplay unit frame at all - a "player" match included ElvNP_Player
--    (the player's own NAMEPLATE - oUF spawns nameplates through the same
--    factory, landing in the same discovery registry, oUF.objects) and
--    ElvVUF_TestFrame (ElvUI's own config-preview frame). Both are real,
--    confirmed fields to gate on: frame.isNameplate (set by oUF itself) and
--    frame.isForced (ElvUI's own preview-mode marker, read by
--    UF:PostUpdatePower itself for the identical reason).

-- 4. hooksecurefunc on a PLAIN TABLE FIELD (PostUpdate is not a shared
--    metatable method) replaces that field with its OWN wrapper as a side
--    effect. An "already hooked" cache keyed by capturing bar.PostUpdate
--    BEFORE calling hooksecurefunc could never match again afterward (the
--    field is now the wrapper) - every periodic rescan re-ran hooksecurefunc
--    on the SAME bar, stacking an unbounded number of wrapper layers per bar
--    forever. Confirmed live via a purpose-built /vtpowerhide debug command
--    (hooked=0 forever despite the feature partly working). FIX: capture the
--    key AFTER hooksecurefunc has already replaced the field.
```

### ClassResources: Stagger color tiers go past ElvUI's own Light/Moderate/Heavy — deliberately, and past 150% too

```lua
-- Blizzard's own Stagger tiers are Light (<30% max HP), Moderate (30-59%), Heavy
-- (>=60%) - see GetStaggerColor()'s colorLow/colorMedium/colorHigh options. The
-- user's own stated reason for not just using those three: Heavy starts at 60%,
-- which is too early to be the signal for "purify now" at their skill/content
-- level - they need finer granularity further up the pool than Blizzard's own
-- three tiers give.
--
-- This module already had two extra tiers above Heavy - colorOver100 (stagger
-- pool >= 100% max HP) and colorOver150 (>= 150%) - checked in GetStaggerColor
-- BEFORE the 60%/30% checks so the highest matching tier always wins. Confirmed
-- via live web research (2026-09-12, not guessed - see the top-level Stagger
-- research below) that Stagger has NO hard cap in the current patch (an old
-- Legion-era 1000%-max-HP cap from 7.2.5 is long gone) - it can keep climbing
-- indefinitely past 150% on a sustained heavy-hit pull, so a third tier was
-- added the same day for the same reason as the first two: more resolution
-- further up the pool.
--
-- Added colorOver200 (>= 200% max HP, defaults to white - the only tier so far
-- that isn't a saturated red/orange/purple, deliberately so it reads as
-- distinct from every tier below it at a glance). Same structure as
-- colorOver100/colorOver150 in all three places those live:
--   1. GetResourceDB()'s lazy-migration block (STAGGER-only, adds the field to
--      old saved configs that predate this tier)
--   2. GetStaggerColor() itself - checked FIRST (highest threshold), same
--      "or <default>" fallback pattern as every other stagger color read
--   3. MakeColorArgs()'s "stagger" branch - a plain color-picker option,
--      identical shape to colorOver100/colorOver150's entries
-- No new toggle needed - it's just another rung on the same ladder, live-
-- reachable at maxHP*2.0 the same way the existing two are at *1.0/*1.5.
```

#### Smooth Bar (2026-09-13): native StatusBar interpolation, not a hand-rolled lerp

```lua
-- Reported: the Stagger bar's own 20Hz poll (RESOURCE_POLL_INTERVAL, see this
-- module's own perf-fix history) calls SetValue(stagger) every tick, which
-- SNAPS instantly to each new value - felt "clanky" even though the poll rate
-- itself was already fine.
--
-- Checked Blizzard's own live API docs before reaching for a manual lerp
-- (fetched via `gh api` against Blizzard_APIDocumentationGenerated/
-- SimpleStatusBarAPIDocumentation.lua, not guessed): StatusBar:SetValue takes
-- a SECOND, optional argument -
--   SetValue(value, interpolation)  -- interpolation: StatusBarInterpolation,
--                                    -- default Immediate (0, snap - the
--                                    -- existing behavior)
-- Enum.StatusBarInterpolation.ExponentialEaseOut (1) is a genuine Blizzard
-- C-side animation - the bar glides toward the new value on its own, no
-- per-frame Lua bookkeeping, nothing that can drift or fight a later
-- SetValue call the way a hand-rolled smoothing accumulator could. Also
-- confirmed via the same doc: SetMinMaxValues takes the identical optional
-- 3rd argument (left untouched here - the max only changes when max HP
-- itself changes, which isn't the "clanky" thing that was reported).
--
-- Added smoothBar (STAGGER-only lazy-migration default true, same pattern as
-- colorPausedR/colorOver100R/etc in GetResourceDB) and a "Smooth Bar" toggle
-- in MakeResourceGroup's general args (hidden for every non-Stagger resource -
-- this is meaningless for runes/combo points/etc, which already update in
-- discrete integer steps rather than a continuously-varying pool). Guarded on
-- `Enum and Enum.StatusBarInterpolation` existing before use, matching this
-- file's own established fallback-guard convention for newer enums
-- (Enum.StatusBarFillStyle elsewhere in this codebase) - falls back to the
-- old plain SetValue(stagger) if the enum isn't present on some build.
```

#### Paladin Holy Power: Divine Purpose proc color (2026-10-18)

```lua
-- User request: recolor the Holy Power bar while Divine Purpose (the class-tree talent whose
-- proc makes the next spender free) is up. Generic mechanism, data-driven from the resource
-- def: ResourceDefs HOLYPOWER carries procAuras = { 223819, 408458 } + procLabel. Both IDs are
-- the 12s "Divine Purpose" BUFF (Wowhead: 223819 = Holy/Prot version, 15%, WoG/SotR/Light of
-- Dawn/Eternal Flame; 408458 = Retribution version, 10%, Divine Storm/Templar's Verdict/
-- WoG). The talent IDs are 223817 (Holy/Prot) and 408459 (Ret) - NOT what we query. Either
-- buff present = proc up, so no spec branching is needed.
--
-- Mechanism: UNIT_AURA ("player", RegisterUnitEvent, only registered for defs with procAuras)
-- re-queries C_UnitAuras.GetPlayerAuraBySpellID per ID (pcall) and caches the boolean in the
-- file-local procActive; UpdateSepPower/UpdateBarPower read the cache through ApplyProcColor.
-- The power path (UNIT_POWER_FREQUENT) never touches auras. UpdatePower only re-runs when the
-- cached state actually changed. Update() re-reads it on spec change/login. Options: a toggle
-- (procEnable, default on) + colorProcR/G/B (default 0.35/0.65/1.0), added to the standard
-- color group for any def with procAuras; lazy-migrated in GetResourceDB for HOLYPOWER.
--
-- The proc color REPLACES Default/NearMax/Max for every filled segment while up. Empty
-- segments don't exist visually, so at 0 Holy Power (free spender usable) nothing is visible.
--
-- FIRST VERSION DID NOT WORK LIVE (2026-10-20, "doesn't work at all, no errors"). It read the
-- two ids through C_UnitAuras.GetPlayerAuraBySpellID only. The user had Debug Mode on, but
-- E.db.ValuTools.debugModules.classResources was false (the Developer-tab checklist writes
-- false for every module), so the "flagged secret" note was never shown - no error AND no
-- diagnostic, indistinguishable from a wrong id. Cross-referenced
-- D:\WoW_addons_dev_references\EllesmereUI-v9.1.6\EllesmereUIResourceBars (PlayerHasBuff,
-- "Buff coloring for the class-resource bar"), which ships this exact feature and says:
--   * combat procs are restriction-flagged: GetPlayerAuraBySpellID answers NOTHING for them
--     ("an API answering 'nothing' for what it cannot see"), and that cannot be told apart
--     from "not up". Its comment: "Secret rotational procs are invisible to both aura reads;
--     fall back to Blizzard's Cooldown Viewer active state."
--   * the applied aura's spellId often differs from the tooltip id, so it also matches by name.
--
-- SUPERSEDED DETECTION (2026-10-20, feat/group-kicks branch; NOT in the code since the 2026-12-13
-- merge kept the 2026-11-25 version described in the next section instead. Two things it had that
-- the current one lacks: matching by spell name, and a chat hint when the buff isn't tracked):
--   1. C_UnitAuras.GetPlayerAuraBySpellID per id (skipped for ids C_Secrets flags as secret)
--   2. C_UnitAuras.GetAuraDataBySpellName("player", C_Spell.GetSpellName(id), "HELPFUL")
--      (skipped when ids are flagged: a restricted query throws and building the error is costly)
--   3. Blizzard's Cooldown Manager tracked-buff items (BuffIcon/BuffBar viewer itemFramePool):
--      the item whose cooldownInfo spellID/overrideSpellID/linkedSpellIDs (or spell name) matches
--      and whose own isActive field - or, when that is a secret boolean, IsShown() with
--      hideWhenInactive - says the buff is up. Source: Blizzard_CooldownViewer/CooldownViewer.lua
--      (ShouldBeShown/SetIsActive, itemFramePool). THIS ONLY WORKS FOR A BUFF THE USER TRACKS in
--      Cooldown Manager > Tracked Buffs; there is no other in-combat signal for a flagged proc.
-- When the ids are flagged and the buff is not tracked, ONE unconditional chat line per session
-- tells the user to add it to Tracked Buffs (HintCooldownManager) - deliberately not behind Debug
-- Mode, because this is a "feature cannot work" condition, not a trace.
-- The viewer items update from their own UNIT_AURA handling, which may run after ours for the same
-- event, so QueueProcRecheck repeats the read once 0.2s later (coalesced) and re-runs UpdatePower
-- only if the state changed.
--
-- NOT YET LIVE-CONFIRMED after the rewrite. Needs Divine Purpose in Tracked Buffs to work in
-- combat. If it still does nothing with it tracked: tick Class Resources in Developer > Modules
-- to Debug and read the "proc up (via ...)" line on a real proc before changing anything;
-- isActive / hideWhenInactive / cooldownInfo are Blizzard-internal item fields (EllesmereUI reads
-- cooldownID, cooldownInfo and IsShown, not isActive), so check those first.
```

#### Divine Purpose read from the Cooldown Manager (2026-11-25)

```lua
-- User report: the proc showed in Blizzard's CDM buff icons but the bar never recolored -
-- GetPlayerAuraBySpellID returns nil in combat for this non-whitelisted proc (it was never
-- flagged by ShouldSpellAuraBeSecret either, so the debug note above never printed).
-- ReadProcActive now asks the CDM first (same signal EllesmereUI's bar glows use,
-- EUI_CDM_HookViewers.lua): walk BuffIconCooldownViewer/BuffBarCooldownViewer
-- itemFramePool:EnumerateActive(), match each item's cooldownID via
-- C_CooldownViewer.GetCooldownViewerCooldownInfo (spellID/overrideSpellID/linkedSpellIDs,
-- cached per cooldownID), and treat `frame.auraInstanceID ~= nil` (or a plain
-- wasSetFromAura == true) as "proc up". procAuras now also lists the talent IDs
-- (223817/408459) since the CDM entry may be keyed by the talent. If no CDM item tracks the
-- proc, ReadProcFromCDM returns nil and the old aura-API read runs (so the recolor only
-- works in combat when Divine Purpose is tracked in the CDM).
-- Refresh: post-hooks on each viewer's Register/UnregisterAuraInstanceIDItemFrame plus our
-- own UNIT_AURA both queue ONE re-read on the next frame (C_Timer.After(0)), because the
-- CDM may set auraInstanceID after our UNIT_AURA handler ran. Read-only on Blizzard frames.
-- Reported working by the user (2026-12-13, from earlier use on the MacBook; not re-tested since the merge).
```

### VehicleBar

**Purpose:** custom action bar for vehicle/override bar states.

#### State driver condition (confirmed working in 12.x)

```lua
"[petbattle] hide; [vehicleui][overridebar][shapeshift][possessbar][bonusbar:5] show; hide"
```

#### LAB button field names (CRITICAL — casing matters)

```lua
btn.HotKey   -- capital H + K  (FontString)
btn.Count    -- capital C      (FontString for stack count)
btn.icon     -- lowercase      (Texture — the action icon)
btn.cooldown -- lowercase      (Cooldown frame)
```

#### Action bar index helpers (12.x)

```lua
-- Many "Has*ActionBar" globals removed. Use fallback pattern:
local fn = _G["GetOverrideBarIndex"] or (C_ActionBar and C_ActionBar.GetOverrideBarIndex)
```

#### Slot indices

Buttons use slots 1–6 and 12 (slot 12 = vehicle exit/dismount button).

#### BUG (fixed): HideBars() silently no-op'd for the whole combat vehicle segment

```lua
-- Old guard: `if barsHidden or InCombatLockdown() then return end`. Entering a
-- vehicle almost always happens MID-COMBAT (scripted dungeon/raid mechanics) - so
-- this guard silently no-op'd with no retry, unlike RestoreBars which already
-- deferred to PLAYER_REGEN_ENABLED. Net effect: ElvUI's normal action bars never got
-- hidden for an entire combat vehicle segment. No error, since the guard is a plain
-- early-return, not a blocked protected-action call - confirmed via BugGrabber having
-- nothing at all for this, i.e. a silent behavioral bug, not a crash.
--
-- FIX: use SetAlpha(0)/restore-alpha instead of Hide()/Show(). SetAlpha is not a
-- restricted action, so it works immediately regardless of combat state - the
-- InCombatLockdown() guard and RestoreBars' deferred-retry frame are both gone, not
-- just relaxed. Store bar:GetAlpha() before hiding (not IsShown()) so restore returns
-- to whatever alpha the bar actually had (ElvUI fade settings etc.), not a bare 1.
-- Trade-off: an alpha-0 bar is still technically interactive (unlike Hide()), so its
-- buttons could theoretically intercept clicks if they overlap the vehicle bar's own
-- buttons - not confirmed as an actual problem, worth checking if it ever comes up.
```

#### BUG (fixed): ElvUI's own global frame-template registry kept resetting our backdrop

```lua
-- FIRST THEORY (WRONG, confirmed still broken in-game after "fixing" it): assumed
-- btn:StyleButton() resolved to ElvUI's AB:StyleButton (ActionBars module), which
-- calls button:SetTemplate(AB.db.transparent and 'Transparent', true), and that
-- reordering ApplySegmentStyle to run AFTER StyleButton() would fix it. Root-caused
-- with a live tracer instead of guessing a third time: installed
-- hooksecurefunc(backdrop, "SetBackdropColor"/"SetBackdrop", ...) WITH a debugstack()
-- trace, live from the moment each button's backdrop is created (a tracer installed
-- later, via a separate debug command, missed the reversion - by the time you can run
-- a slash command the damage has already happened once). The trace proved
-- StyleButton() never touches the backdrop at all, and ApplySegmentStyle correctly
-- lands on our colour every time - init was never the bug.
--
-- ROOT CAUSE (confirmed via the trace's stack): ElvUI's own E:UpdateFrameTemplate()
-- (Core.lua) - a generic per-frame refresh that walks E.frames, ElvUI's global
-- registry of every frame that has EVER had SetTemplate/CreateBackdrop called on it -
-- and resets each one back to its stored self.template. It fires shortly after login
-- via ElvUI's own coroutine-batched update system (Core.lua's Coroutine_Generate /
-- CoroutineUpdate), well after our own RefreshAllStyles() already ran correctly.
-- btn:CreateBackdrop() is ElvUI's OWN Toolkit function, so our buttons got swept into
-- E.frames automatically - a plain frame:SetBackdrop()/SetBackdropColor() call
-- (what every OTHER ApplySegmentStyle caller in this addon does - AbilityTimeline,
-- BuffReminders, ClassResources, CooldownManagerCenter, all on plain CreateFrame()
-- frames) never touches ElvUI's own SetTemplate, so none of them are ever in E.frames
-- to begin with. This was a VehicleBar-specific interaction with ElvUI's OWN button
-- creation helper, not a shared GlobalStyle bug.
--
-- FIX: ElvUI provides an official per-frame opt-out for exactly this -
-- self.ignoreFrameTemplates skips the frame entirely in E:UpdateFrameTemplate().
-- Once set, ordering relative to StyleButton()/ApplySegmentStyle stops mattering,
-- since the frame is permanently excluded rather than merely winning a temporary
-- race against ElvUI's refresh:
if btn.CreateBackdrop then
    btn:CreateBackdrop()
    if btn.backdrop then btn.backdrop.ignoreFrameTemplates = true end
end
btn:StyleButton()
if btn.backdrop then VT:ApplySegmentStyle(btn.backdrop) end
```

### DetachedPortraits

**Purpose:** render an independent 3D portrait (own `PlayerModel` per unit) in a
freely-placed anchor, hide ElvUI's built-in portrait, let bars reclaim the width.

> Rewritten 2026-07: no longer reparents ElvUI's oUF Portrait3D element (that forced
> the protected `UF:CreateAndUpdateUF` rebuild, blocked in combat). Now creates its
> own `PlayerModel` and drives it via the stock oUF sequence (ClearModel → cam/zoom →
> `SetUnit` last, gated on `IsUnitModelReadyForUI`). Debug: `/vtportrait`.

#### 3D enemy portraits in INSTANCES — IMPOSSIBLE in 12.x. Do NOT re-attempt.

```lua
-- CONFIRMED in-game (scenario, /vtportrait): for an enemy target inside instanced
-- content, UnitName(target) is a SECRET value AND PlayerModel:SetUnit("target")
-- loads NOTHING — GetModelFileID() stays nil after SetUnit even though SetUnit
-- returns ok=true and IsUnitModelReadyForUI(target)==true (misleading; not a
-- "retry later" — the model is WITHHELD, not pending).
--   * player model loads fine (own identity, not secret).
--   * ElvUI's OWN native 3D target portrait is ALSO blank for the same enemy —
--     it uses the identical SetUnit path, so this is a Blizzard restriction, not
--     a bug we can fix. The 12.x secret-value regime that makes enemy UnitName
--     secret also hides the creature's model from any addon-created PlayerModel.
-- A readiness/GetModelFileID retry loop does NOT help (model never resolves).
-- Open-world enemies (identity NOT secret) DO load — the block is instance-only.
```

#### 2D portrait DOES work in instances (confirmed 2026-07)

```lua
-- SetPortraitTexture(texture, unit) is a pure C texture fill — it never hands unit
-- identity back to Lua, so it still renders an enemy icon inside an instance where
-- the 3D model is withheld.  ElvUI's own 2D portrait works there for the same reason.
-- VT uses this: target.instance2D (default true) makes the target portrait fall back
-- from 3D to 2D while IsInInstance(), and return to 3D outside.  EffectiveStyle(unit)
-- is the single source of truth — never branch on db.style directly.
```

#### Overlay priority (highest → lowest)

1. Cast icon (spell texture while casting/channeling)
2. Stance/form icon (`GetShapeshiftFormInfo(form)`)
3. Class icon (`SetAtlas("classicon-" .. classFile)`)
4. Normal portrait (no overlay)

Target unit: class icon for players only; NPCs = no overlay icon.

#### UnitCastingInfo / UnitChannelInfo return counts

```lua
UnitCastingInfo(unit)  -- 9 values: name, text, texture, start, end, isTradeSkill, protected, notInterruptible, spellID
UnitChannelInfo(unit)  -- 8 values: name, text, texture, start, end, isTradeSkill, notInterruptible, spellID
--                                   (NO "protected" field for channels)
```

#### Cast icon border thicker on the right (fixed 2026-10-09): unscaled size/inset

```lua
-- User report: "target cast icon on detached frame seems to have bigger border on
-- right side". The cast/stance overlay is a dark fill (ovBg) with the spell icon
-- inset by ICON_BORDER on every side. Both ICON_BORDER (raw 2) and the anchor's
-- size (raw db.width/db.height) were unscaled UI units, which are not a whole
-- number of physical pixels at the user's UI scale (E.mult 0.8333: 1 px = 0.8333
-- units, so 2 units = 2.4 px and a 64-unit width = 76.8 px). Texture edges snap to
-- the pixel grid independently, so the left inset rounded down to 2 px while the
-- right edge (anchored to a non-pixel-aligned right side) rounded up to 3 px.
-- Same root cause as BuffReminders' "pixel-perfect misalignment" entry.
-- FIX: E:Scale() both - ICON_BORDER = E:Scale(2) (exactly 2 px) and
-- anchor:SetSize(E:Scale(w), E:Scale(h)) so the right edge lands on a pixel
-- boundary too. NOT YET LIVE-CONFIRMED.
```

#### Camera control (12.x)

```lua
-- Portrait3D camera APIs:
portrait:SetCamDistanceScale(scale)   -- 1.0 = tight face, 2.0 = ElvUI default (waist)
portrait:SetViewTranslation(x, y)     -- y controls vertical pan (ElvUI units × 100 internally)
```

#### ElvUI conflict handling

```lua
-- ElvUI's PrivateAuras module calls Update() which resets portrait positioning.
-- Hook it to re-apply our positioning after:
paModule = E:GetModule("PrivateAuras", true)  -- true = silent if not found
hooksecurefunc(paModule, "Update", function() ... end)
```

### DetachedDebuffs

**Purpose:** detach the player-frame Debuffs display so it can be repositioned via
`/moveui`; optional duration-font override and independent horizontal/vertical icon
spacing.

#### 12.1 BREAKING CHANGE: ElvUI Retail unit-frame auras moved to the AuraContainer widget

```lua
-- Confirmed via ElvUI/Game/Shared/Modules/Auras/Containers.lua and
-- .../UnitFrames/Elements/Auras.lua as of 12.1. UF:Construct_Debuffs (and
-- Construct_Buffs/Construct_Auras) now branch on E.Retail:
--   Retail:     E:Auras_Create(frame, 'Debuffs')  -- Blizzard 'AuraContainer' frame type
--               + 'CustomAuraContainerTemplate, DisableUntrustedLayoutScriptsTemplate'
--   non-Retail: plain Frame with PostCreateButton/PostUpdateButton/etc (the OLD
--               oUF-style element VT used to hook) - Classic/Wrath/Cata only now.
--
-- ElvUF_Player.Debuffs no longer has a .PostUpdateButton method at all on Retail -
-- hooksecurefunc(debuffs, "PostUpdateButton", ...) throws
-- "hooksecurefunc(): PostUpdateButton is not a function". Hook the shared engine
-- function instead and filter by container identity:
hooksecurefunc(E, "Auras_UpdateButton", function(self, container, button)
    if container ~= playerDebuffsFrame then return end
    -- ...
end)
-- NOTE the extra `self` (=E) first arg: E:Auras_UpdateButton(container, button) is a
-- colon call, so the raw hooked function receives (E, container, button).
-- This single hook covers every AuraContainer in the UI (unit frames, nameplates,
-- top auras) - always gate on container identity, do not assume it only fires for
-- the frame you care about.

-- New button field names (Retail AuraContainer buttons, from E:Auras_CreateButton /
-- E:Auras_UpdateButton):
button.texture            -- Texture (lowercase) - set via button:SetIcon(button.texture)
button.cooldown            -- Cooldown frame (lowercase)
button.statusbar           -- StatusBar (aura-bar mode only)
button.cooldown.Text       -- FontString for duration text in ElvUI 16 (styled by E:CooldownText)
button.textFrame.time      -- still created by E:Auras_CreateText but NEVER filled in ElvUI 16 - dead
button.textFrame.count     -- FontString for stack count
button.textFrame.nameText  -- FontString for spell name (aura-bar mode only)
-- button.buttons/.indicators live on the CONTAINER, keyed by button -> container:
for button in next, container.buttons do ... end       -- normal aura icons
for button in next, container.indicators do ... end    -- highlight/indicator overlays (different button shape)

-- button.name (readable spell name) is GONE on Retail. It was set by
-- UF:AuraPopulate, which is only wired up for the old non-Retail oUF element
-- (UF.PostUpdateAura is assigned in Construct_Debuffs' non-Retail branch only - the
-- E.Retail branches inside PostUpdateAura/GetAuraCurve are dead code for us since the
-- function itself is never assigned on Retail). No auraInstanceID/aura-data field was
-- found exposed on the Retail button either - Auras_Create's CustomAuraContainerTemplate
-- is a Blizzard-provided template (not in ElvUI's own XML, not on-disk to grep), so its
-- exact Lua surface can only be confirmed via in-game introspection. Use /vtdebuffs to
-- dump live button fields if you need to extend this beyond what's documented here.

-- Stagger icon filter — REMOVED (2026-08-15, user request; not a technical
-- limitation). Do NOT re-add without asking first. The lesson it surfaced is still
-- generally useful and worth keeping: button.texture:GetTexture() on this Retail
-- AuraContainer CAN be secret even for the player's OWN debuff icon (confirmed
-- in-game - an earlier "should be plain" assumption was wrong). issecretvalue(tex)
-- is safe to call on it; only USING a secret value as a table key throws
-- ("attempted to index a table that cannot be indexed with secret keys"):
local tex = button.texture:GetTexture()
if tex and not issecretvalue(tex) and someLookupTable[tex] then ... end -- guarded

-- CRITICAL: an uncaught error from that unguarded index (before the fix above) did
-- not just break this one hook. Confirmed in-game: it cascaded into UNRELATED
-- Blizzard code running later in the SAME update tick (Blizzard_MawBuffs,
-- ObjectiveTracker) throwing "GetAuraDataByIndex(): Auras cannot be accessed when
-- secret while tainted by 'ElvUI_ValuTools'" - i.e. the crash inside our
-- hooksecurefunc(E, "Auras_UpdateButton", ...) callback (itself running synchronously
-- inside Blizzard's Configure_Auras -> Auras_UpdateButtons chain) left the rest of
-- that execution tick tainted by our addon, poisoning Blizzard's own later aura reads
-- that tick. Lesson: pcall-wrap the BODY of every Auras_UpdateButton hook (all three
-- in this module do, as of this fix) - an error here is not contained to "this hook
-- breaks", it can break other addons'/Blizzard's UI for the rest of that tick.

-- Container geometry/visibility can be SECRET on the Retail AuraContainer too, not
-- just aura identity. Confirmed in-game: debuffs:GetSize() threw "attempt to compare
-- local 'w' (a secret number value...)" - guard every comparison:
local w, h = debuffs:GetSize()
if w and h and not issecretvalue(w) and not issecretvalue(h) and w > 0 and h > 0 then ... end
-- Never call `not button:IsShown()` on one of these buttons either (same class of bug,
-- `not secretBool` throws) - Hide() on an already-hidden button is a harmless no-op,
-- so just skip the pre-check and always attempt Hide() on a match instead.

-- Scope check (confirmed by grep, 2026-08-12): E:Auras_Create/AuraContainer is used
-- uniformly across ElvUI on Retail - UnitFrames/Elements/Auras.lua AND
-- Nameplates/Elements/Auras.lua both branch `if E.Retail then E:Auras_Create(...) else
-- <old oUF-style Frame with PostUpdateButton> end` the same way. Any future VT module
-- that touches ElvUI Buffs/Debuffs/Auras/nameplate-auras frames directly will hit the
-- identical breakage this module did. Of VT's other modules, only PrivateAuras.lua
-- references anything named `.Auras` (paModule.Auras - ElvUI's PRIVATE AURAS module's
-- own mover-anchor frame for C_UnitAuras.AddPrivateAuraAnchor), a completely separate,
-- Blizzard-native system untouched by this rewrite - not affected.

-- Regression found in ElvUI itself (not a VT bug, but VT works around it here since
-- this module already hooks every player-Debuffs button update): UF:Configure_Auras
-- maps `settings.clickThrough -> auras.disableMouse` ONLY on the non-Retail branch.
-- The Retail branch never sets `auras.noMouse`, so ElvUI's own "Click Through" toggle
-- (Unitframes > Player > Debuffs > Click Through, E.db.unitframe.units.player.debuffs.
-- clickThrough) silently does nothing on Retail. Enforced manually via
-- button:SetMouseMotionEnabled(not clickThrough) in the same Auras_UpdateButton hook.

-- Duration text font size "doesn't stick": Blizzard's own AuraButton widget
-- re-applies its own font to button.textFrame.time on every duration-text refresh
-- (i.e. every tick while the debuff counts down), stomping a one-time SetFont from us
-- moments after it lands. Fix: hooksecurefunc the FontString's own SetFont method (not
-- just Auras_UpdateButton) so any future caller's font gets corrected in place:
hooksecurefunc(timeText, "SetFont", function(self, font, size, flags)
    if size == ourFontSize then return end -- guards against our own corrective call recursing
    self:SetFont(font, ourFontSize, flags)
end)
```

#### BUG (fixed): duration text FontString can be a FORBIDDEN object, not just secret

```lua
-- CONFIRMED in-game: "calling 'GetFont' on bad self (Attempt to access forbidden
-- object from code tainted by an AddOn)". This is a DIFFERENT, stricter WoW 12.x
-- protection than everything else documented in this file: a secret VALUE still lets
-- you call read-only Blizzard C methods safely; a FORBIDDEN OBJECT blocks ALL method
-- calls outright, including plain read-only getters like GetFont(). This FontString
-- is part of Blizzard's secure CustomAuraContainerTemplate, and can apparently become
-- forbidden under some (not yet pinned down) circumstance.
--
-- FIX: check frame:IsForbidden() before EVERY touch - not just the read, but also
-- before installing the SetFont hook itself (hooksecurefunc on a forbidden object's
-- method is equally unsafe):
if text.IsForbidden and text:IsForbidden() then return end
local ok, font, _, flags = pcall(text.GetFont, text) -- pcall as defense-in-depth too
if ok and font then text:SetFont(font, fontSize, flags) end
```

#### Icon spacing (horizontal/vertical, independent axes)

```lua
-- ElvUI's Retail AuraContainer takes THREE independent spacing axes on the
-- container object - elementSpacing (within a row), lineSpacing (between rows),
-- groupSpacing (between aura groups) - see ElvUI's Containers.lua
-- E:Auras_GetSpacing / E:Auras_UpdateLayout:
function E:Auras_GetSpacing(container)
    return container.elementSpacing or container.spacing or 1
end
-- layout.elementSpacing/.lineSpacing/.groupSpacing are all fed from this fallback.
--
-- BUT ElvUI's own options UI only ever feeds container.spacing, a SINGLE combined
-- value (Unitframes > Player > Debuffs > Spacing -> Elements/Auras.lua
-- Configure_Auras: `auras.spacing = settings.spacing`). Since the 12.1 AuraContainer
-- rewrite that one value can look visibly uneven between the two axes - this is an
-- ElvUI options-UI gap, not a VT bug or something wrong with the user's setting.
--
-- Fix: set container.elementSpacing / container.lineSpacing / container.groupSpacing
-- directly on the ElvUF_Player.Debuffs object - the SAME mechanism ElvUI's own
-- Configure_Auras uses to feed it settings.spacing, so this is not a new
-- taint/secure-frame risk (ElvUI writes dozens of plain custom fields onto this
-- exact object already). 0 in VT's own UI means "defer to ElvUI's Spacing setting",
-- which must map to Lua nil, not literal 0 - the fallback above is
-- `container.elementSpacing or container.spacing`, and 0 is truthy in Lua, so
-- passing a literal 0 zeroes spacing instead of deferring.
--
-- E:Auras_UpdateLayout (which reads these fields) only runs inside
-- UF:Configure_Auras's Retail branch (via E:Auras_SetContainer), NOT on every
-- UNIT_AURA update - it is baked into a Blizzard-native layout call once per
-- Configure_Auras, then the AuraContainer widget reflows itself natively as auras
-- add/remove. So after setting the fields, an explicit
-- UF:Configure_Auras(player, "Debuffs") rebuild is required to make them take
-- effect - just setting the fields with no rebuild is a silent no-op until
-- something else happens to trigger a Configure_Auras call.
```

#### BUG (STILL UNRESOLVED): inconsistent gap between icons — groupSpacing alone did not fix it

```lua
-- Root-caused (the "why") by reading ElvUI source (UF:GroupFilters,
-- Elements/Auras.lua) - a single Debuffs container is NOT always one contiguous
-- flow of icons. Any priority filter enabled under Unitframes > Player > Debuffs >
-- Filters (Dispellable, Important, Big Defensive, Crowd Control, etc.) gets its OWN
-- group.KEY entry in container.filters, and E:Auras_SetContainer lays each group
-- out separately (E:Auras_UpdateGroup / E:Auras_AddGroup, confirmed via /vtdebuffs:
-- filterGroups=2 on this user's profile). The boundary BETWEEN two groups uses
-- groupSpacing, not elementSpacing - ElvUI's own options UI never sets it, so it
-- silently fell back to ElvUI's combined container.spacing while every other gap
-- used our override, matching the reported "first gap bigger, and inconsistently
-- so" symptom (WHICH icon the boundary lands after shifts with how many debuffs
-- are currently in the priority group).
--
-- ATTEMPT 1 (CONFIRMED STILL BROKEN in-game): set container.groupSpacing to the
-- SAME value as elementSpacing (e.g. both 4.4). /vtdebuffs confirmed the field was
-- correctly applied (group=4.4, no longer falling back to ElvUI's 4) - but the user
-- confirmed the gap was still inconsistent after this fix landed. So matching the
-- two values is NOT sufficient on its own.
--
-- ATTEMPT 2 (result unconfirmed - could not verify either way, see below):
-- container:AddAuraGroup / :SetAuraGroupLayout are opaque Blizzard-native widget
-- methods, no further ElvUI Lua source to inspect for how groupSpacing is actually
-- consumed internally. Hypothesis tried: groupSpacing may be ADDITIVE on top of
-- elementSpacing at a group boundary rather than replacing it (so element=group=4.4
-- could yield an 8.8px boundary gap, not 4.4px). Set groupSpacing=0 (pure
-- elementSpacing at the boundary, no add-on) instead of matching elementSpacing.
--
-- Direct pixel measurement to verify either attempt is NOT POSSIBLE from Lua at
-- all - confirmed via TWO separate blocked approaches, both since removed from
-- /vtdebuffs:
--   1. button:GetLeft/GetTop/GetWidth/GetHeight() - returns secret values (same
--      class of restriction as debuffs:GetSize() elsewhere in this module, just
--      confirmed to extend to per-button geometry too). /vtdebuffs printed
--      "0 with plain geometry" for all 5 sampled buttons.
--   2. button:GetPoint() - threw "Attempt to access forbidden object from code
--      tainted by an AddOn" on the BUTTON itself (not just its child textFrame.time
--      FontString, the only forbidden-object case previously documented in this
--      section - see the "duration text FontString can be a FORBIDDEN object" bug
--      above). This is a NEW, broader instance of that same protection class,
--      apparently triggered by repeated rapid Configure_Auras rebuilds during
--      testing. IsForbidden() guards were added to every button touch in
--      OverrideDurationFont and the click-through hook as defense-in-depth,
--      matching the established FontString-forbidden pattern.
--
-- Bottom line: gap sizing on this container can only be judged VISUALLY
-- (screenshots), never measured programmatically. Whether groupSpacing=0 actually
-- fixed the inconsistent gap has not been confirmed either way as of this writing.
```

#### BUG (fixed, pending live confirmation): row gap collapses to zero on wrapped debuffs — stale layout never rebuilt, not a native-widget limitation

```lua
-- DIFFERENT bug from the groupSpacing one above (that one is about the boundary
-- BETWEEN filter groups, filterGroups>1; this one is the gap between WRAPPED LINES
-- within a single group - lineSpacing, filterGroups=1). Reported 2026-08-23:
-- verticalSpacing set to 8, /vtdebuffs confirmed line=8 filterGroups=1 correctly on
-- the container, yet a screenshot showed the real (non-preview) gap between two
-- wrapped rows was visually zero. The ElvUI "test aura" preview looked correctly
-- spaced, but that's NOT comparable evidence - confirmed via source read that
-- E:Auras_UpdatePreviewIcons is an entirely separate, manually-positioned preview
-- system that only reads container.spacing (one combined value) and never touches
-- lineSpacing at all.
--
-- ROOT-CAUSED (2026-08-24, via a dedicated debugger-agent investigation, not a
-- guess): setting debuffs.lineSpacing only sets a plain Lua field - by itself it does
-- NOT reach the native AuraContainer widget. ElvUI only pushes it via
-- container:SetAuraGroupLayout()/AddAuraGroup(), called from E:Auras_SetContainer,
-- itself only reached through UF:Configure_Auras - a REAL rebuild is required, not
-- just setting the field. This module's own Update() (the login/PLAYER_ENTERING_WORLD
-- path) deliberately does NOT force one, per this file's own prior comment - an
-- earlier attempt to force one unconditionally broke debuff visibility entirely and
-- was reverted without full root-cause. So a spacing override set at login could
-- render using stale pre-override layout data indefinitely, until something else
-- (any other Debuffs setting change, a profile reload) happened to trigger a real
-- Configure_Auras.
--
-- This RULES OUT the alternative theory (a native-widget limitation, matching the
-- groupSpacing wall above): EllesmereUI's EUI_UnitFrames_AuraContainers.lua and
-- ElvUI's own Top Auras feature (Auras.lua's header.lineSpacing) both independently
-- push lineSpacing through this exact SetAuraGroupLayout/AddAuraGroup path
-- successfully for real, non-preview, multi-row rendering - proof the native widget
-- DOES honor it once actually pushed. Also ruled out a flow-axis mismatch (RIGHT_DOWN
-- growth, matching the user's 3-per-row-wrap-down screenshot, is FLOWAXIS.Horizontal
-- as expected - lineSpacing is the correct field for the row-to-row gap here).
--
-- FIX: DetachedDebuffs.lua's Update() now calls RestoreAttachDebounced() (the SAME
-- debounced C_Timer path the spacing sliders' own set handlers already use safely)
-- after ApplyIconSpacing(), instead of setting the fields and never rebuilding. Using
-- the debounced path rather than a raw, synchronous RestoreAttach() is the one
-- meaningful difference from the earlier attempt that broke visibility - the most
-- likely reason this one should behave differently.
--
-- NOT YET independently live-confirmed that this specific change fixes the row gap
-- from a cold login/reload (as opposed to only after manually nudging a spacing
-- slider, which already worked via the same debounced call). If debuff visibility
-- breaks again after this change, revert just the RestoreAttachDebounced() call added
-- to Update() rather than re-guessing further - that would mean even the debounced
-- path isn't safe at THIS call site (login-time), and the real fix needs a different
-- trigger point (e.g. deferred further, or gated on some readiness condition not yet
-- identified).
```

#### NOT a VT bug: ElvUI's own allowlist/blocklist filter doesn't affect player Debuffs

```lua
-- Reported symptom: debuffs that should be filtered by ElvUI's own Allowlist/
-- Blocklist (Unitframes > Player > Debuffs > Filters) aren't being filtered on the
-- detached display. CONFIRMED NOT caused by this module: the user tested with
-- "Detach from Frame" OFF (so ElvUI's Debuffs container is 100% native, completely
-- untouched by DetachedDebuffs.lua - no hooks, no field overrides, nothing) and the
-- filter was STILL broken, even after a full /reload (rules out a live-refresh-
-- propagation issue too - the filter data isn't reaching the container correctly
-- from a cold start, detached or not). This module's own header comment already
-- states filtering is entirely deferred to ElvUI ("All debuff filtering is still
-- handled by ElvUI's player frame aura settings") and grep confirms zero references
-- to allowList/blockList/aurafilters anywhere in DetachedDebuffs.lua.
--
-- This is either an ElvUI bug or a filter-configuration misunderstanding on the
-- ElvUI side - out of scope for ValuTools to fix or work around. Do not re-attempt
-- a VT-side fix without new evidence that detachment is actually implicated.
```

#### ElvUI 16.0 (2026-10-14): re-read against v16.00, no code change needed

```lua
-- The module's three dependencies were re-checked against the installed v16.00
-- source after the major update: hooksecurefunc(E, "Auras_UpdateButton") still gets
-- (E, container, button) and the button itself (SetMouseMotionEnabled) is unchanged.
-- WRONG at the time, found 2026-11-25: the duration font override still targeted
-- textFrame.time, which ElvUI 16 creates but never fills - the visible countdown is
-- button.cooldown.Text (E:RegisterCooldown -> E:CooldownText -> FontTemplate). The
-- override silently did nothing until it was pointed at cooldown.Text. The container spacing
-- fields (elementSpacing/lineSpacing/groupSpacing) are still read straight off the
-- container by E:Auras_UpdateLayout; UF:Configure_Auras(frame, "Debuffs") keeps its
-- signature. What DID change is lifecycle - containers are created hidden and
-- built on first Show (needsGroups), UF:Configure_Auras sets auras.allowEnable
-- instead of Show()/SetEnabled() - which is harmless here because this module
-- never reparents the container and only re-anchors it (our SetPoint hook still
-- fires off Configure_Auras's auras:Point(...)). See the "ElvUI 16.0 audit" entry
-- under BlizzardTweaks for the full list and for what still needs a live check.
```

#### Duration font still ignored after the cooldown.Text fix (2026-12-11): post-hook E:CooldownText

```lua
-- User report: the Duration Text Size override still didn't apply. ElvUI 16 re-styles
-- the countdown in E:CooldownText -> text:FontTemplate(db.font, db.fontSize, ...) from
-- E:CooldownUpdate, which E:Auras_UpdateButton triggers through E:RegisterCooldown on
-- every update; FontTemplate also records the size in E.texts[fs], which
-- E:UpdateFontTemplates later re-applies. Now: hooksecurefunc(E, "CooldownText") (main
-- text only, secondary == false) for cooldowns whose parent button is in the player
-- Debuffs container's .buttons, re-applying via text:FontTemplate(fontName, ourSize,
-- fontStyle) so ElvUI's own record holds our size. The raw SetFont hook stays as a
-- backstop. Errors print unconditionally (rate-limited 10s). Setting the slider back to
-- 0 calls E:CooldownSettings("unitframe") to restore ElvUI's size. NOT YET LIVE-CONFIRMED.
```

#### Debug

```
-- /vtdebuffs (dumped ElvUF_Player.Debuffs container type + up to 5 live button
-- fields - shown/texture/time text) was removed 2026-09-17 along with every
-- other pure-debug slash command in the addon (direct user request, see
-- Core.lua's "Debug Mode" section). If a future ElvUI aura-system change needs
-- this same field-name verification again, write a fresh probe through
-- VT:DebugPrint("detachedDebuffs", ...) rather than assuming a resurrected
-- /vtdebuffs would still show the same shape - this module's own history above
-- is full of ElvUI-side field renames that a stale assumption would miss.
```

### SoundAlerts

**Purpose:** custom sounds for ready checks, queue pops, Bloodlust, suppress raid warning audio.

#### BigWigs queue-pop timer: icon removed, hidden when our bar covers queue pops (2026-12-11)

```lua
-- BigWigs/Tools/LFGTimer.lua hangs a 40s StatusBar under LFGDungeonReadyPopup and
-- formats its text "|T...minimap_raid|t%.1f" through a file-local NumericRuleFormatter.
-- It sends BigWigs_FrameCreated(frame, "QueueTimer") once (inside the first
-- LFG_PROPOSAL_SHOW) as its official skin hook. We alpha its .text to 0, add our own
-- FontString driven by our own C_DurationUtil Duration + DurationTextBinding ("%.1f"),
-- start it right away (the hook arrives mid-event) and on later LFG_PROPOSAL_SHOW via
-- HookScript("OnEvent") on BigWigs' frame. If our Alert Timer Bar is enabled with
-- showOnQueuePop, the whole BigWigs bar is alpha 0 so only one bar shows.
-- NOT YET LIVE-CONFIRMED.
```

#### Raid warning sound IDs (CRITICAL)

```lua
local RAID_WARNING_SOUND_IDS = { 567397, 876098 }
-- 567397 = Sound\\Interface\\RaidWarning (confirmed from BigWigs Media.lua)
-- 567394 was WRONG (off by 3 — do not use)
-- Persistent mute: MuteSoundFile(id) / UnmuteSoundFile(id)
-- RaidWarningFrame uses EventRegistry in 12.x — GetScript("OnEvent") returns nil.
-- Cannot hook the frame-level OnEvent. Use MuteSoundFile instead.
```

#### LFG queue pop guard

```lua
-- PVPQUEUE_ANYWHERE_SHOW can fire without a real queue pop (spurious events).
-- Always gate behind a C_Timer.After(0) + PVPReadyDialog:IsShown() check:
C_Timer.After(0, function()
    if PVPReadyDialog:IsShown() then PlayAlert("queuePop") end
end)
```

#### BUG (fix retracted - was chasing the wrong layer; real fix is CLEU detection below)

```lua
-- Reported 2026-08-26: "bloodlust sound is not working". FIRST THEORY (WRONG,
-- caught during a later re-read of this file, not a live retest): assumed
-- GetSoundForAlert(alertKey) returns a plain SoundKit number for "custom" presets
-- but a string file path for "media" (LSM-registered custom sound), and that
-- PlayAlert's call to PlaySoundID(sound, ...) silently no-oped on the string case
-- because "PlaySoundID only accepts a numeric ID". That premise was FALSE: this
-- file's own local PlaySoundID (top of file, shadows the Blizzard global on
-- purpose) already branches internally - PlaySoundFile for a string path,
-- PlaySoundKitID/PlaySound for a number, both pcall-wrapped - and was ALREADY
-- being called that way before this "fix". The type-branch added to PlayAlert
-- itself was therefore pure duplication of logic PlaySoundID already had -
-- harmless, but a no-op fix for the actual reported bug. Removed again; PlayAlert
-- just calls PlaySoundID(GetSoundForAlert(alertKey), ...) directly.
--
-- The real bug is almost certainly in DETECTION, not playback - see the
-- COMBAT_LOG_EVENT_UNFILTERED fix under "Bloodlust — detect the SATED DEBUFF"
-- below, added specifically because the report was "during fights or M+", not
-- generally - matching this addon's own established aura-restriction pattern
-- (AddonTweaks' auraRestrictionFix) rather than a playback-layer bug.
```

#### Low HP alert — REMOVED (impossible in 12.x). Do NOT re-add.

```lua
-- A low-HP SOUND alert cannot be built in 12.x and was removed (2026-07). Confirmed
-- in-game: the player's own health % comes back a SECRET value (even /vtlhp showed
-- lastReadablePct=nil(secret in combat) with the check loop running fine, checks=778).
-- You CANNOT compare a secret in Lua (pct < threshold throws), and there is no
-- "play sound from a secret" path — *FromBoolean (SetAlphaFromBoolean/…) only drive
-- WIDGETS. UnitHealthPercent(unit,true,ScaleTo100) also returns a SECRET number in
-- combat (it's display-only, fed to C). DBM reached the same conclusion: its
-- UnitHealth("player") low-health warning is gated `not private.isRetail` (Classic only).
-- If a future build makes player health plain, the only viable trigger is raw
-- hp/maxHp guarded by issecretvalue — but assume NOT possible until proven otherwise.
```

#### Bloodlust — detect the SATED DEBUFF, never the lust BUFF

```lua
-- The lust BUFF (2825 Bloodlust, 32182 Heroism, 80353 Time Warp, 264667 Primal
-- Rage, 390386 Fury of the Aspects, LW drums …) is a SECRET aura in 12.x.
-- GetPlayerAuraBySpellID(2825) returns nil in combat — and combat is the ONLY
-- time lust is ever up, so a buff-based check can never fire when it matters.
-- (GetPlayerAuraBySpellID is fine as an API; 2825 is simply not on Blizzard's
-- non-secret whitelist. Ayije_CDM's NON_SECRET_SPELL_IDS omits it too.)

-- DETECT the lockout DEBUFF instead. It lands in the same instant as the buff,
-- is NOT secret, and reads fine mid-fight:
local SATED_DEBUFFS = {
    [57723]=true,  -- Exhaustion (Heroism, Drums)
    [57724]=true,  -- Sated (Bloodlust)
    [80354]=true,  -- Temporal Displacement (Time Warp)
    [95809]=true,  -- Insanity (Ancient Hysteria)
    [160455]=true, -- Fatigued (Netherwinds)
    [264689]=true, -- Fatigued (Primal Rage)
    [390435]=true, -- Exhaustion (Fury of the Aspects)
    -- 428628 ("Exhaustion (variant)") was tried and removed 2026-08-28 - live
    -- testing (C_Secrets.ShouldSpellAuraBeSecret probe) showed it's the ONLY
    -- ID of this whole set ever flagged secret, consistently, across separate
    -- sessions - almost certainly not a real Bloodlust-related debuff at all.
    -- See SoundAlerts.lua's own bug history for the full investigation.
}
-- Rising edge = lust was just cast on you. Read UNIT_AURA's updateInfo.addedAuras
-- (RegisterUnitEvent "player"); SKIP updateInfo.isFullUpdate — zoning/login resend
-- the whole aura table and would re-fire on a debuff you already carry. Add a short
-- PLAYER_ENTERING_WORLD guard (~1.5s) and a 40s dedupe (lust lasts 40s).
-- 12.1 BREAKING CHANGE: updateInfo.isFullUpdate is now a secret boolean (was plain).
-- `if updateInfo.isFullUpdate then` / `or updateInfo.isFullUpdate` throws "attempt to
-- perform boolean test on ... a secret boolean value". Branch via EvalBool instead:
--   local isFull = EvalBool and EvalBool(updateInfo.isFullUpdate, true, false)
--   if isFull ~= false then return end -- missing EvalBool/nil field => treat as full
-- The debuff outlives the buff (~10 min), so NEVER treat "debuff present" as
-- "lust active" — only the ADD edge means anything.
```

#### BUG (fixed): CLEU detection path was structurally impossible — COMBAT_LOG_EVENT_UNFILTERED registration is hard-blocked in 12.x, for every addon

```lua
-- User re-reported 2026-08-27, after the playback "fix" further up this section
-- was retracted as a no-op: "Bloodlust sound does not seem to work during fights
-- or m+" specifically. That phrasing matched this addon's own established pattern
-- (AddonTweaks' auraRestrictionFix, CLAUDE.md's E:IsRestrictedAuras() notes) where
-- an aura-read API goes dark during Challenge Mode/Encounter restriction - so a
-- SECOND, independent detection path via COMBAT_LOG_EVENT_UNFILTERED was added
-- (CLEU spellId is documented PLAIN even under that restriction, matching
-- BigWigs_CommonAuras' own technique).
--
-- That path never got a chance to be tested against the actual theory: simply
-- REGISTERING the event threw "[ADDON_ACTION_FORBIDDEN] ... tried to call the
-- protected function 'Frame:RegisterEvent()'" (29x, confirmed via BugSack), and
-- the SAME error recurred identically across THREE separate fix attempts -
-- calling it directly from init(), deferring via C_Timer.After(0) from init(),
-- and moving the whole call into this module's own update() hook (this
-- codebase's own established, already-proven-safe deferred point -
-- PLAYER_ENTERING_WORLD + a further C_Timer.After(1), per Core.lua's
-- Initialize()). None of the three ever cleared it - the same call, the same
-- error, no matter how cleanly the surrounding execution context was isolated.
--
-- ROOT CAUSE (confirmed 2026-08-28, via a real external addon's own source, not a
-- guess): the user pointed at a locally-downloaded copy of KiraUI-Plugin (a
-- Bloodlust-tracker addon by streamer Kiratank_tv) as proof this class of feature
-- IS achievable, and grepping it for its own CLEU usage settled the question
-- outright. KiraUI-Plugin_ToS.lua's own header comment: "On 12.x
-- COMBAT_LOG_EVENT_UNFILTERED is flagged HasRestrictions, so an addon
-- registering it triggers ADDON_ACTION_FORBIDDEN - it is not a thing that can be
-- pcall'd around." KiraUI-Plugin_CombatText.lua and _Externals.lua both
-- independently confirm the identical restriction. This is a HARD CLIENT
-- RESTRICTION in 12.x ("Midnight"), not a taint/timing issue at all - every fix
-- attempt above was chasing the wrong kind of bug (see the new top-level "WoW
-- 12.x — Other API Notes" entry for this). In hindsight this addon's OWN
-- GroupInterrupts.lua already knew this and had already worked around it via
-- UNIT_SPELLCAST_SUCCEEDED instead - that fact just hadn't been cross-referenced
-- into this file before CLEU was reached for a second time in a different module.
--
-- FIX: removed COMBAT_LOG_EVENT_UNFILTERED entirely rather than working around
-- it (there is no way to work around it). Ported KiraUI-Plugin's own detection
-- design in its place: it never registers CLEU either, and never inspects the
-- UNIT_AURA event's own payload (addedAuras/isFullUpdate) - on every UNIT_AURA
-- fire it re-queries C_UnitAuras.GetPlayerAuraBySpellID fresh for ground truth
-- and edge-detects against its own remembered boolean, baselined silently on
-- PLAYER_ENTERING_WORLD so a debuff already active on zone-in can't read as a
-- fresh edge:
local bloodlustWasActive = false

local function IsSatedActive()
    for spellID in pairs(SATED_DEBUFFS) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if ok and aura then return true end
    end
    return false
end

-- on PLAYER_ENTERING_WORLD: bloodlustWasActive = IsSatedActive() (silent baseline)
-- on UNIT_AURA: isActive = IsSatedActive()
--               if isActive and not bloodlustWasActive then TryTriggerBloodlustAlert() end
--               bloodlustWasActive = isActive
```

This sidesteps the whole isFullUpdate/addedAuras secrecy question this file's history
had already been fighting (see the "half working" bug below) rather than working
around it, and is proven live by a real, working reference addon.

#### BUG (fixed): STILL "not working in instance" after CLEU removal — added a second, independent signal + fixed a second taint-avoidance gap

```lua
-- Re-scanned KiraUI-Plugin_Bloodlust.lua again specifically for an instance-case
-- workaround (2026-08-28, per direct request) - it has none. It uses the exact
-- same presence-based C_UnitAuras.GetPlayerAuraBySpellID query this file already
-- had, and its own /kiralust diagnostic can't distinguish "not sated" from "query
-- silently returned nil" either - there is no hidden trick in that reference for
-- this case, it shares the same potential blind spot. This file's own "reads fine
-- mid-fight" claim for the Sated-class debuff was apparently never verified
-- specifically against Challenge Mode/Encounter restriction, only against general
-- open-world combat - the same "expected plain, turned out more-restricted-than-
-- assumed" class of bug this addon has hit repeatedly elsewhere (CooldownManagerCenter,
-- DetachedDebuffs).
--
-- FIX PART 1 - a genuinely independent second signal: UNIT_SPELLCAST_SUCCEEDED for
-- the lust ability ITSELF, not its debuff. A successful spell CAST is a completely
-- different Blizzard data channel from an aura read, so a restriction on one does
-- not imply a restriction on the other. Ported this addon's OWN already-proven
-- pattern from GroupInterrupts.lua (interrupt tracking), which already reads this
-- event reliably for party members inside an instance today: spellID is PLAIN for
-- "player"'s own cast, but MAY be secret for party members' casts - guard with
-- issecretvalue before comparing, exactly as GroupInterrupts.lua's own party-cast
-- handler does. Player + party1-4 covers a full M+ group (the user's own stated
-- context); raid-wide lust is still covered by the aura-based path, this is a
-- 5-man-focused supplementary path.
--
-- FIX PART 2 - a second taint-avoidance gap, found by finally cross-referencing
-- GroupInterrupts.lua properly: that file's own event frames carry an explicit
-- comment - "Event frames — created at FILE-LOAD SCOPE to avoid
-- ADDON_ACTION_FORBIDDEN inside VT:Initialize()" - a lesson ALREADY sitting in
-- this codebase that would have shortcut the entire COMBAT_LOG_EVENT_UNFILTERED
-- chase had it been found sooner. All three Bloodlust detection frames (the
-- aura-based one and the two new cast-based ones) now register at file-load
-- scope, not via a function called from init() - matching GroupInterrupts.lua's
-- own proven-safe structure exactly, rather than inventing a new one.
```

#### "Bloodlust Ready" alert (falling edge) — added, then REMOVED same day per user request

```lua
-- User reported (2026-08-28) that a friend's KiraUI-Plugin setup plays BOTH a
-- sound when lust is USED and a distinct "ready" sound once its lockout debuff
-- falls off. Added db.bloodlustReady as a fully separate MakeAlertGroup entry
-- (own enable/sound/channel, TryTriggerBloodlustReadyAlert() mirroring
-- TryTriggerBloodlustAlert(), fired off the falling edge of the same aura-based
-- detector used for the rising/"used" edge).
--
-- REMOVED the same day, still mid-investigation into why even the ORIGINAL
-- "used" alert wasn't reliably firing during encounters/M+: user clarified
-- "I just want the sound when bloodlust is active, I don't care about the
-- rest" - a deliberate scope-down, not a bug report. Only db.bloodlust (the
-- rising-edge "used" alert) remains; the falling-edge branch, db.bloodlustReady,
-- ReportBloodlustEdge's per-label parameter, and the options group were all
-- removed rather than left disabled-by-default, to stop adding surface area
-- while the core alert's own reliability is still unresolved. BuffReminders'
-- Bloodlust ICON (desaturated + countdown while on cooldown) is untouched -
-- this removal was sound-only, the user never asked to change the icon.
```

#### BUG (still being chased): user reports NEITHER alert fires during an encounter or M+ — added real error visibility instead of another guess

```lua
-- Even with three independent detection paths now in place (aura-based rising/
-- falling edge + two UNIT_SPELLCAST_SUCCEEDED paths), the user reports still
-- hearing nothing "during encounter or m+" specifically. If all three fail
-- TOGETHER, the most likely shared cause is IsSatedActive()'s per-ID pcall
-- silently swallowing a THROW (not just a nil return) on every single call
-- during that restriction, with nothing ever reported anywhere - the exact
-- "silently-swallowed pcall hides a persistent problem" class of bug this
-- addon's own CastColors ticker history already warns about, just never
-- actually checked for HERE until now.
--
-- FIX (diagnostic, not yet a confirmed root-cause fix): IsSatedActive() now
-- reports the pcall's error message via ReportBloodlustError when ok == false
-- (previously a bare `if ok and aura then` silently discarded a false ok with
-- zero visibility), AND probes C_Secrets.ShouldSpellAuraBeSecret(spellID) per ID
-- before the read, printing a distinct, rate-limited (30s) notice when a
-- Sated-class ID is flagged secret by the client. This makes a genuine
-- restriction DISTINGUISHABLE, in chat, from "just not sated right now" -
-- real data the next time this is tested, without requiring the user to run a
-- debug command or report back deliberately.
--
-- NOT YET ROOT-CAUSED. If the user (or a future session) sees a "VT SoundAlerts
-- (bloodlust):" message in chat during a real encounter/M+, that text IS the
-- next lead - read it before guessing further. If NO such message ever appears
-- and the alert still doesn't fire, the aura-read layer is not the problem and
-- the next place to look is PlayAlert/PlaySoundID itself, or whether
-- db.bloodlust.enable / db.bloodlustReady.enable are actually true in the live
-- profile.
```

#### Diagnostic fixed + extended (2026-08-28): the secret-aura probe was silently hiding data, and edge detection had no visibility at all

```lua
-- Live data came back from the fix above: repeated "aura 428628 is currently
-- flagged secret" notices during a real encounter/M+ - but ONLY for 428628, never
-- for any of the other 7 tracked IDs (including the two that actually matter
-- most, 57724 Sated and 57723 Exhaustion). Read at face value this looked like
-- good news (the real Sated-class IDs aren't restricted) - but the diagnostic
-- itself had a bug that makes that reading unreliable.
--
-- BUG (fixed): ReportSatedRestricted used ONE shared cooldown timer
-- (lastSatedRestrictedPrint) across ALL 8 spell IDs, not one per ID. If more
-- than one ID were flagged secret in the same pass, only whichever one pairs()
-- happened to visit first would ever print - the rest would be silently
-- suppressed by that same shared 30s window. So "only 428628 showed up" could
-- easily have been an artifact of the bug rather than the true picture. FIX:
-- lastSatedRestrictedPrint is now a table keyed by spellID, so every affected ID
-- gets its own independent cooldown and nothing can mask another.
--
-- Also added: 428628 ("Exhaustion (variant)") was always a speculative,
-- unconfirmed entry in SATED_DEBUFFS to begin with - worth treating its result
-- with suspicion regardless of the rate-limit bug, since it may not even
-- correspond to a real Bloodlust-relevant debuff at all. Left in place at the
-- time (removing it doesn't reduce false positives now that reporting is
-- per-ID and won't drown out the IDs that actually matter) - see the follow-up
-- entry below; it was later removed once its result was confirmed reproducible.
--
-- Separately: NONE of the restriction/error diagnostics can distinguish "an
-- edge was never detected" from "an edge fired but nothing played because the
-- alert toggle is off" - after this much focus on detection reliability, the
-- toggle itself was never actually confirmed live. Added ReportBloodlustEdge(),
-- called from TryTriggerBloodlustAlert(): edges are rare (once or twice per
-- key at most) so an unconditional print here isn't spammy, and it prints
-- specifically when an edge WAS detected but the alert's own Enable toggle is
-- off - the single most likely oversight left unexamined by every fix so far
-- in this saga.
```

#### CONFIRMED (2026-08-28, live, two separate test sessions): 428628 was noise, not signal — removed

```lua
-- With per-ID reporting now correctly surfacing every affected spell ID
-- independently (the bug above fixed), the user tested twice more (including
-- after a fresh /reload) and got the IDENTICAL result both times: only 428628
-- was ever flagged secret, never any of the other 7 real Sated-class IDs -
-- including 57724 Sated and 57723 Exhaustion, the ones that actually matter.
-- This rules out the "hiding other IDs" theory conclusively - 428628 really is
-- the only one, consistently, across independent sessions.
--
-- CONCLUSION: 428628 was always a speculative, unconfirmed "Exhaustion
-- (variant)" entry with no real source, and this result strongly suggests it
-- isn't even a genuine Bloodlust-related debuff - just some other secret-
-- flagged debuff that happens to share a numeric ID coincidentally present in
-- this table. It was never once observed to correspond to a present aura
-- either (no TryTriggerBloodlustAlert() call was ever preceded by it), so
-- removing it costs nothing. Removed from SATED_DEBUFFS (SoundAlerts.lua) and
-- LUST_SATED_DEBUFFS (BuffReminders.lua, kept in sync per this addon's own
-- per-module-copy convention).
--
-- This also settles the broader question the whole secret-probe diagnostic was
-- added to answer: the core Sated-class detection is NOT broadly restricted by
-- Challenge Mode/Encounter secrecy, contrary to the leading hypothesis that
-- drove the COMBAT_LOG_EVENT_UNFILTERED and UNIT_SPELLCAST_SUCCEEDED work
-- earlier in this saga. If the "used" alert is still unreliable, the aura-read
-- layer is very unlikely to be why - the next place to look, if it recurs, is
-- ReportBloodlustEdge's own output (toggle state) or PlayAlert/PlaySoundID
-- itself, not detection.
```

#### BUG (fixed): Bloodlust sound "half working (only out of combat)" — trusted the event's own spellId field

```lua
-- The design above was right (detect the Sated-class DEBUFF, not the secret lust
-- buff) but the original implementation read spellId back off each entry in
-- UNIT_AURA's updateInfo.addedAuras and matched THAT against SATED_DEBUFFS, guarded
-- with issecretvalue(sid). That field can be secret far more often than assumed -
-- the same "expected plain, turned out mostly secret" class of bug already hit
-- elsewhere in this addon (CooldownManagerCenter's External Defensives text, the
-- removed Stagger filter's button.texture) - so the guard silently skipped the
-- match almost every time a real lust landed mid-fight, matching the reported
-- "half working (working out of combat)" symptom exactly (out of combat, other
-- detection paths happened to still catch it).
--
-- FIX: use UNIT_AURA only as a trigger ("something was added, go check") and query
-- by OUR OWN known Sated-class spell IDs via C_UnitAuras.GetPlayerAuraBySpellID
-- instead of ever reading spellId back off the event payload. All three EllesmereUI
-- reference implementations of this exact feature (EllesmereUIQoL_Bloodlust.lua,
-- EllesmereUICdmBuffBars.lua, EllesmereUICdmHooks.lua) independently do it this way.
-- Bundled with two more general hardening fixes while in there: guard
-- issecretvalue(updateInfo) on the WHOLE payload table (not just its
-- .isFullUpdate field - confirmed as needed by the same three references), and
-- pcall-wrap the entire OnEvent body with a rate-limited error print (10s) so a
-- persistent throw can't spam chat every UNIT_AURA, matching CastColors' TickBody
-- pattern.
```

#### BUG (fixed): the "used" alert fired after EVERY loading screen where Sated was on cooldown at all, not just a fresh use

```lua
-- Reported 2026-09-06, precisely enough to point straight at the bug: fires
-- after every loading screen "since bloodlust is active only 45 sec or so,
-- should not be triggered... if [the debuff has been up longer than that] or
-- the 10 min cd is less than 9:15" - i.e. NOT limited to a genuinely fresh
-- use (within ~45s), any zone transition while Sated happened to be on
-- cooldown at all misfired, regardless of how long ago it was actually applied.
--
-- ROOT CAUSE: bloodlustWasActive (the edge-detection baseline) was captured
-- SYNCHRONOUSLY, inline, at the exact instant PLAYER_ENTERING_WORLD fires:
--   bloodlustWasActive = IsSatedActive()
--   bloodlustZoneGuard = GetTime() + 1.5
-- The player's own aura payload is not guaranteed fully resynced the instant
-- a loading screen clears - if that read came back false when Sated was
-- genuinely still active, the baseline was simply wrong from that point on.
-- The existing 1.5s zone guard only delayed the NEXT comparison
-- (UNIT_AURA-triggered) - it never re-armed the baseline itself once the
-- delay elapsed, so the first post-guard check compared fresh, correct data
-- against a baseline that was wrong from the start. Matches the reported
-- shape exactly: misfires on ANY zone-in with Sated up, not just a recent one.
--
-- FIX: defer the baseline capture itself by the same 1.5s window, instead of
-- capturing it inline and only delaying the comparison:
if event == "PLAYER_ENTERING_WORLD" then
    bloodlustZoneGuard = GetTime() + 1.5
    C_Timer.After(1.5, function()
        local dOk, dErr = pcall(function() bloodlustWasActive = IsSatedActive() end)
        if not dOk then ReportBloodlustError(dErr) end
    end)
    return
end
-- Matches this addon's own established "data may not be ready yet right at
-- zone-in" pattern (BuffReminders' own delayed post-zone refresh). NOT YET
-- LIVE-CONFIRMED as of this writing.
```

#### REWRITTEN (2026-09-18, user request): sound alert switched from the lockout debuff back to the buff itself, to shrink the reload-false-positive window

```lua
-- User report: gets the "Bloodlust" sound right after a /reload, purely
-- because the Sated-class lockout DEBUFF is still active from an earlier real
-- cast - a variant of the exact reload-race bug already fixed once above (the
-- deferred-baseline fix), still recurring. User's own diagnosis, confirmed
-- correct: the debuff's OWN ~10-minute duration is the real problem - any
-- /reload during that entire window is a chance for the edge-detection
-- baseline to race the debuff's true state, no matter how well-deferred the
-- baseline capture is. The buff itself only lasts 40s, so switching the SOUND
-- alert back to tracking the buff shrinks that risk window from ~10 minutes
-- down to ~40 seconds - by the time anyone reloads, the buff has almost
-- always already expired on its own, so there's rarely a stale "true"
-- baseline left to race against at all.
--
-- TRADE-OFF, explicitly surfaced before making the change, not silently
-- accepted: the buff IS still confirmed secret to addon code during real
-- combat/encounters - the exact reason the debuff-based workaround existed in
-- the first place (see the section above this one). This alert may now miss
-- a lust cast while heavily restricted, in exchange for the debuff-based
-- version's reload false-positive going away. User's own framing, correcting
-- an overstatement in how this was explained to them: the reason Bloodlust
-- detection actually works day-to-day was never really the
-- UNIT_SPELLCAST_SUCCEEDED secondary signals (those were only ever a backup,
-- added during the "not working during encounters" saga in case the aura read
-- went dark) - it's simply reading your own aura and edge-detecting it, which
-- is exactly the same core technique now used for Blessing of Protection too.
-- Both two-signal secondary paths (player's own cast, a party member's cast)
-- were removed rather than kept alongside the buff-based read - they existed
-- specifically to route around the DEBUFF maybe being restricted, which
-- stopped being relevant once detection reads the buff directly.
--
-- BuffReminders.lua's OWN Bloodlust availability icon deliberately KEEPS
-- using the debuff (its own LUST_SATED_DEBUFFS copy, untouched by this
-- change) - that feature's job is "how long until lust is available again",
-- which is exactly what the debuff's ~10-minute duration represents; the
-- 40s-long buff would be the wrong signal for THAT job. Two different jobs,
-- deliberately different signals now - not an oversight that the two modules
-- read different spell ID sets.
--
-- NOT YET LIVE-CONFIRMED. If the sound doesn't fire during a real
-- encounter/M+ pull now, that's the accepted trade-off surfacing, not
-- necessarily a bug - turn on Debug Mode (with "Sound Alerts" checked in the
-- Developer tab's module list) and look for a "buff ... is currently flagged
-- secret" print before assuming otherwise.
```

#### REWRITTEN AGAIN (2026-09-18, same day): the disclosed trade-off above fired for real within hours — back to the debuff, but with the reload-race eliminated structurally instead of shrunk

```lua
-- User report, same session: "bloodlust sound does not trigger in fight
-- anymore" - exactly the accepted trade-off the rewrite above disclosed up
-- front (the lust BUFF is confirmed secret during real combat/encounters),
-- now confirmed to actually matter rather than staying theoretical.
--
-- Rather than trade reload-safety against combat-reliability again (the buff
-- rewrite's whole premise - shrink the race window from ~10 minutes to ~40s -
-- was still a race, just a smaller one), eliminated the race itself. The
-- earlier debuff-based design's problem was never really "wrong data source",
-- it was the EDGE-DETECTION MECHANISM: remembering bloodlustWasActive across
-- a session and guessing when it's safe to (re)capture that baseline after a
-- zone transition. Every fix attempt on that design (immediate capture,
-- deferred capture, wider zone guard) was tuning WHEN to trust a remembered
-- boolean - never fixing the fact that a remembered boolean can always be
-- wrong at the wrong moment.
--
-- FIX: stop remembering anything. C_UnitAuras.GetPlayerAuraBySpellID's own
-- AuraData table carries duration and expirationTime - `expirationTime -
-- duration` is the exact moment THIS application started, a fact independent
-- of any session state. Comparing that against GetTime() on every UNIT_AURA
-- fire answers "was this a genuinely fresh cast" directly, with nothing to
-- desync across a /reload: a debuff still active from 5 minutes ago always
-- reports an old applied time, reload or not, so there's no baseline left to
-- race against at all - not a smaller window, structurally zero window.
-- Guarded with the same issecretvalue() check BuffReminders.lua's own
-- Bloodlust availability icon already uses successfully on this exact table
-- (duration/expirationTime can be secret even when the aura's mere presence
-- isn't - confirmed elsewhere in this file).
--
-- Back to reading the Sated-class DEBUFF (SATED_DEBUFFS, the same 7-ID list
-- confirmed reliable across multiple independent live sessions earlier in
-- this saga - see "428628 was noise, not signal" above), not the buff - the
-- whole reason to prefer the debuff was always that it reads reliably in
-- combat; the only thing ever wrong with it was the edge-detection baseline
-- built on top of it, which is now gone. The two UNIT_SPELLCAST_SUCCEEDED
-- secondary signals from the ORIGINAL debuff-based design are still not
-- reinstated - they existed to route around the debuff maybe being
-- restricted, which was never actually confirmed to happen (see "428628 was
-- noise" above) and the freshness check doesn't need a backup signal either.
--
-- NOT YET LIVE-CONFIRMED. If this still doesn't fire during a real pull,
-- that would mean the Sated-class debuff itself has become restricted in a
-- way it wasn't during any of the earlier live tests - a genuinely new
-- finding, not a repeat of anything already ruled out. Turn on Debug Mode
-- ("Sound Alerts" checked) and look for a "debuff ... is currently flagged
-- secret" print before assuming that, though - the C_Secrets probe is still
-- in place and would catch it.
```

#### C_Secrets.ShouldSpellAuraBeSecret(spellID)

```lua
-- 12.x runtime probe: returns true if that spell's aura will come back secret.
-- Lets you branch BEFORE querying instead of hardcoding a whitelist.
-- Guard for existence (absent pre-12.0):
local function IsAuraReadable(id)
    if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret then
        return not C_Secrets.ShouldSpellAuraBeSecret(id)
    end
    return true
end
```

#### Stagger battle text (Monk)

```lua
-- CombatText_OnEvent hook for stagger:
-- REORDER CLUE: UnregisterEvent then RegisterEvent so our clueFrame fires FIRST
-- MakeStaggerWrapper: time-based check only, NO CombatLogGetCurrentEventInfo inside wrapper
-- Suppression: 300ms window, stagger spell IDs 124273/124274/124275
-- luacheck: ignore 111 122 on lines assigning _G.CombatText_OnEvent
```

#### Blessing of Protection alert (2026-09-17) — Blizzard's own TTS engine, not a sound file

```lua
-- User request: "an alert to say 'Protection' when I get a Blessing of
-- Protection", specifically "the moment the buff is applied" - a genuinely
-- SPOKEN callout, not just another sound-kit alert like Ready Check/Queue
-- Pop/Bloodlust already are.
--
-- C_VoiceChat.SpeakText(voiceID, text, rate, volume) is Blizzard's own
-- accessibility text-to-speech engine (confirmed via `gh api` against
-- Blizzard_APIDocumentationGenerated/VoiceChatDocumentation.lua, not
-- guessed) - explicitly `SecretArguments = "AllowedWhenTainted"`, i.e. always
-- safe to call from addon code, no combat-lockdown/taint concern at all.
-- Confirmed live-usable via a real, currently-installed addon too -
-- Immersion/Display/Onload.lua already calls this exact function for its own
-- NPC-dialogue narration. No "channel" argument exists for this API at all -
-- TTS is a completely separate audio pipeline from WoW's own Master/SFX/
-- Music sliders, so unlike every other SoundAlerts entry this one has no
-- channel picker; voice/rate/volume are read directly from C_TTSSettings
-- (the same settings behind WoW's own Accessibility > Text to Speech panel)
-- rather than adding a second, independent set of controls to configure.
--
-- Detection deliberately reuses the exact edge-detection shape already
-- proven (the hard way, across five separate rounds) for Bloodlust in this
-- same file - rising edge on UNIT_AURA("player"), a PLAYER_ENTERING_WORLD
-- baseline deferred 1.5s (not captured synchronously - the same zone-in
-- aura-payload race Bloodlust's own history already hit), and a
-- C_Secrets.ShouldSpellAuraBeSecret probe so a genuine restriction is
-- distinguishable in chat from "just not up right now" rather than guessed.
-- One real difference from Bloodlust: Blessing of Protection is
-- SINGLE-target, not raid-wide, so there's no safe "the caster's spell
-- succeeded" secondary signal here - a successful cast doesn't tell you WHO
-- it landed on, only reading the player's OWN aura directly answers "did it
-- land on ME" correctly regardless of who cast it. No secondary signal was
-- added for this reason, unlike Bloodlust's three independent paths.
--
-- NOT YET LIVE-CONFIRMED. Spell ID 1022 for Blessing of Protection is
-- long-standing, unchanged-since-vanilla game data (not "Midnight"/12.1-era
-- content that could have shifted), so that part isn't in question - what's
-- unverified is whether the BUFF itself is secret to addon code during a
-- real encounter/M+, the same class of restriction that's already bitten
-- party/raid Debuffs and Bloodlust's own buff (though not its lockout
-- debuff) elsewhere in this file. If the alert doesn't fire live, turn on
-- Debug Mode (Developer tab, "Sound Alerts" checked) first and read what (if
-- anything) prints before touching this again - don't guess a fix blind, per
-- this exact module's own repeatedly-learned lesson.
```

### BuffReminders

**Purpose:** icon reminders for missing buffs and consumables.

#### Bloodlust / Heroism availability icon

```lua
-- Added 2026-08-26 (user request). Third special "always-first" slot type
-- alongside Battle Res's own isBR (see that section below) - isBloodlust,
-- positioned between BR and the regular buff slots in LayoutVisible's now
-- three-pass loop. Shows a Bloodlust-styled icon (C_Spell.GetSpellTexture(2825),
-- consistent for every class the same way BR always shows Rebirth's icon)
-- whenever in a group.
--
-- Availability detection reuses SoundAlerts.lua's own established, hardened
-- technique (own copy of the LUST_SATED_DEBUFFS table - this addon's convention
-- is to duplicate small reference tables per-module, see GroupInterrupts.lua vs
-- CastColors.lua's separate interrupt-spell copies, rather than share via a
-- common file): the lust BUFF itself is secret mid-fight, so availability is
-- inferred from the ABSENCE of the Sated-class lockout debuff instead, queried
-- directly via C_UnitAuras.GetPlayerAuraBySpellID per known ID - never by
-- reading a possibly-secret spellId back off an aura event.
--
-- CHANGED 2026-08-27 (user request): rather than hiding once lust has been used
-- this pull, the icon now stays in place the whole time (keeps the layout
-- stable, nothing shifts position) - desaturated (tex:SetDesaturated(true)) with
-- a live cooldown swipe/countdown showing the Sated-class debuff's own remaining
-- time while on cooldown, back to full color the instant it's available again.
-- duration/expirationTime read off the GetPlayerAuraBySpellID AuraData table are
-- guarded with issecretvalue() before any comparison - this exact table has
-- returned secret fields for the player's own aura elsewhere in this addon (see
-- CooldownManagerCenter's button.texture bug), so the same defensive pattern
-- applies here rather than assuming these two fields are plain. Test Mode fakes
-- a partial cooldown (matching the BR slot's own established test-mode
-- convention) so the desaturated/countdown look can be previewed while
-- positioning, without needing a real lockout debuff.
--
-- Also found and fixed in passing: the UNIT_AURA→UpdateAllIcons throttled
-- refresh path (the primary trigger for this debuff appearing/expiring) called
-- UpdateAllIcons() directly with no pcall, unlike the module's main event frame -
-- a pre-existing gap, not something this change introduced, but now the most
-- likely path to actually exercise a secret-value throw given the new
-- duration/expirationTime read living in it. Wrapped in pcall with the same
-- rate-reported E:Print pattern the rest of this file already uses.
--
-- Refreshes for free off BuffReminders' own existing UNIT_AURA→UpdateAllIcons
-- throttled refresh (0.5s debounce, already unscoped/all-units) - no new event
-- registration needed. Toggle: db.bloodlust.enable (default true).
```

#### BUG (fixed): "Earth Shield (Ally)" (and every other checkAny reminder) never cleared for a target out of visual range

```lua
-- Reported 2026-08-31: "shaman ally earth shield is always showing in buff
-- reminders even when an ally is buffed." Root-caused via static investigation
-- (no live/debug round-trip needed) by re-reading BuildValidUnitCache, the group
-- roster cache every checkAny/CountMissingBuff scan runs against:
--   if UnitExists(unit) and (unit == "player" or (UnitIsPlayer(unit)
--       and UnitIsConnected(unit) and UnitCanAssist("player", unit)
--       and UnitIsVisible(unit) and UnitPhaseReason(unit) == nil)) then
-- UnitIsVisible(unit) required the target to be within the client's 3D render
-- distance just to enter the cache AT ALL - a Resto Shaman's Earth Shield target
-- (almost always the tank) routinely falls outside that while the tank pulls
-- ahead in M+, which is constant, not an edge case. Once excluded, the checkAny
-- loop for earthShieldOthers has nobody left to find the buff on, so it reports
-- "missing" no matter how correctly the shield is actually placed and active.
--
-- Confirmed wrong via EllesmereUI's own equivalent (_unitOk /
-- BuffExistsOnAnyGroupMember, EllesmereUIAuraBuffReminders.lua): it gates only on
-- UnitExists/UnitIsConnected/alive, never visibility - aura data syncs to the
-- client for any connected group member regardless of whether their model is
-- currently rendered, the same reason raid frames show HP/buffs for people you
-- can't see across a room. Git history confirms this was an oversight, not a
-- deliberate choice: commit 07d1dd68 REMOVED an equivalent UnitIsVisible check
-- from the per-unit isCheckable filters in CountMissingBuff and the checkAny loop
-- in this same file, in the same commit that added it here - the intent was
-- clearly to stop gating on visibility, this one call site just got missed.
--
-- FIX: drop UnitIsVisible from BuildValidUnitCache's membership gate entirely.
-- UnitCanAssist and UnitPhaseReason==nil already cover the real exclusion cases
-- (hostile/uninteractable, out-of-phase); visibility was never a legitimate one.
--
-- Not Earth-Shield-specific: this was silently under-reporting/over-reporting
-- for EVERY checkAny def (Soulstone, Source of Magic, Blistering Scales,
-- Symbiotic Relationship, Beacon of Light, Beacon of Faith) and skipping
-- out-of-range members entirely in the raid-buff missing-count, any time the
-- relevant unit was simply far away on-screen.
--
-- Distinct from the top-level "Range check: UnitInRange returns secret bool -
-- use UnitIsVisible instead" pattern documented elsewhere in this file - that's
-- about a completely different usage (dimming a frame for out-of-spell-range),
-- where UnitIsVisible IS the correct, safe choice. Gating group-roster
-- membership on it is not the same operation and was never safe here - same
-- "verify the SPECIFIC operation, not just the function" lesson as CastColors'
-- EvaluateColorValueFromBoolean bug.
```

#### BUG (fixed, regression from the fix above): raid-buff reminder started nagging about out-of-range members

```lua
-- Reported 2026-09-06: "BuffReminders does not detect range anymore, I should
-- not be asked to apply buffs with no one in range." This fix's own comment
-- above had already flagged the exact tradeoff at the time ("skipping
-- out-of-range members entirely in the raid-buff missing-count") as an
-- ACCEPTED side effect of removing UnitIsVisible from BuildValidUnitCache -
-- it turned out not to be acceptable, just unnoticed until now: the shared
-- cache had been doing double duty as BOTH group-roster membership (for
-- checkAny) AND the only range filter CountMissingBuff (the ordinary "someone
-- is missing Fortitude/MotW, go rebuff" reminder) ever had. Removing it fixed
-- checkAny correctly but silently deleted range-awareness from the OTHER
-- feature too, since both draw from the same currentValidUnits list.
--
-- FIX: add UnitIsVisible back, but scoped to ONLY CountMissingBuff's own
-- per-unit isCheckable check (not BuildValidUnitCache's shared cache) - the
-- exact "OTHER, legitimate usage" this file's own top-level pattern note and
-- the comment above already distinguished, just not yet actually
-- implemented anywhere after the cache-level check was removed. checkAny
-- defs (Earth Shield, Soulstone, etc.) are untouched - they still correctly
-- ignore range, unaffected by this change since it lives in a different
-- function now instead of the shared cache.
```

#### BUG (fixed 2026-12-11): position shifted after /reload, mover didn't match the icon size

```lua
-- The anchor was created 36x36 and only resized in LayoutVisible. ElvUI's mover is
-- created at the anchor's size at that moment and follows later SetSize calls only
-- through a hook that returns early in combat (Movers.lua SizeChanged). The saved
-- point is "BOTTOM,..." and the anchor sits CENTER on the mover, so every size
-- mismatch moved the icons by half the difference. Now: the anchor is sized from
-- db.iconSize (E:Scale) BEFORE E:CreateMover, and SyncAnchorSize() sets the mover's
-- size explicitly (deferred to PLAYER_REGEN_ENABLED in combat). The old comment that
-- "movers are thin overlays that track their target frame's bounds" was only true
-- out of combat. NOT YET LIVE-CONFIRMED - the user may need to re-drag it once.
```

#### Placement rewritten (2026-12-14): constant top edge + half-pixel movers

```lua
-- User report: icons aligned under the group frames; when the Healer Mana Bar (ABOVE) shows, the gap
-- to the group frames grows. Also sizes/gaps "a little off" when placing with the mover.
-- 1. Bar top was E:Scale(half - barH) + E:Scale(barH), icon top was E:Scale(iconSize) / 2. With the
--    user's values (31 / 9, E.mult 0.667) that is 22px vs 23px. Everything now hangs off one TOPLEFT
--    corner, sizes/gaps are scaled once and offsets are plain sums (no re-scaling), so the block's top
--    is the same corner with or without the bar.
-- 2. ElvUI movers save whole UI units (Movers.lua GetPoint: %d + E:Round). At 4K / 0.533 one unit is
--    1.5px, so odd values put the frame on a half pixel and each edge rounds on its own. `content`
--    (child of anchorFrame, parent of the icons) is moved onto the pixel grid by AlignContent, run from
--    a post-hook on our mover's SetPoint and from every layout. A drag also leaves the mover at a
--    fractional offset until reload; AlignContent uses the rounded value at once.
-- 3. Because the mover steps 1.5px, some pixels can't be reached: "Fine Position X/Y" (nudgeX/nudgeY)
--    adds whole screen pixels.
-- Also: icon border lines were a raw 1 unit (1.5px), now E:Scale(1). 0.1 slider steps still floor to
-- whole pixels like ElvUI (1 px = 0.667 units here), so several steps look identical.
-- Replaces the CENTER-based offsets described in the pixel-perfect entry below.
-- NOT YET LIVE-CONFIRMED. Group Kicks and other VT movers still sit on ElvUI's whole units.
```

#### Test Mode — preview/position the whole layout without real missing buffs or a real healer

```lua
-- Icons only ever show when a buff is actually missing, and the Healer Mana Bar
-- requires a real party instance with a real healer present - impossible to see
-- the full configured layout at once to position it via /moveui otherwise.
-- db.testMode (options toggle, or /vtbufftest for quick access - VT.ToggleBuffRemindersTestMode
-- in BuffReminders.lua, called from Core.lua) force-shows every enabled reminder
-- icon (using its real icon via GetRemindIcon), a sample BR charge/cooldown, and
-- a fake Healer Mana Bar at 65%, regardless of real game state.
```

#### BUG (fixed): pixel-perfect misalignment — three separate unscaled-value bugs, found via user's own screenshots

```lua
-- Reported: reminder icons and the Healer Mana Bar consistently 1-2px off from
-- ElvUI-drawn edges (party frame border etc.), and separately the /moveui mover's
-- own highlight border didn't line up with the actual rendered icon's border no
-- matter how precisely it was dragged. Three distinct causes, all the same root
-- pattern: raw pixel values that were never run through E:Scale() (ElvUI's own
-- pixel-perfect snapping function, PixelPerfect.lua - floors to the nearest real
-- device pixel, confirmed against ElvUI's own E:SetTemplate in Toolkit.lua:
-- `edgeSize = noScale and edgeSize or E:Scale(edgeSize)`). A raw unscaled value
-- has no guarantee of landing on an actual screen pixel depending on E.mult, so
-- comparing it against an ElvUI element that IS E:Scale()'d produces a fixed,
-- one-directional bias - not random jitter, which is why "nudge the mover N
-- pixels" only sort of worked and kept needing more (the border-thickness bugs
-- below were still live while nudging, so the target kept moving).
--
-- 1. LayoutVisible's icon size/spacing and PositionManaBar's offsets (AddonTweaks.lua...
--    no, BuffReminders.lua) were raw arithmetic. Fixed by scaling iconSize/
--    iconSpacing once up front (so SetSize and the spacing math agree on the same
--    pixel-perfect size - mismatched raw vs. scaled size here causes icons to
--    overlap/gap inconsistently as more line up) and scaling each final combined
--    offset again right before SetPoint (E:Scale() is a floor/modulo snap, not
--    linear, so summing already-scaled per-step deltas isn't guaranteed to stay
--    clean - scale the final number, not the components separately).
-- 2. GlobalStyle.lua's VT_BACKDROP (used by every frame that calls
--    VT:ApplySegmentStyle, including these icons) hardcoded edgeSize=1 and
--    insets={1,1,1,1} instead of E:Scale(1). Same for the Healer Mana Bar's own
--    SEPARATE backdrop (BuffReminders.lua - it doesn't go through
--    ApplySegmentStyle at all, so needed its own fix), including the inner
--    statusbar's TOPLEFT/BOTTOMRIGHT inset which has to match the border's own
--    E:Scale(1) or the fill sits the wrong distance from the now-correct edge.
-- 3. anchorFrame (what /moveui actually highlights and drags) was created once at
--    a hardcoded SetSize(36, 36) and never resized again - if the configured icon
--    size isn't 36, the mover's own visible border can structurally never match
--    the real icon's rendered edge, independent of the border-thickness bugs
--    above. Fixed by resizing anchorFrame to the same scaled icon size inside
--    LayoutVisible (already runs on every refresh); movers are thin overlays that
--    track their target frame's actual bounds, so this alone re-syncs the mover
--    highlight too, no separate mover-specific code needed.
--
-- Lesson for any future VT positioning/sizing code: raw pixel arithmetic against
-- an ElvUI-drawn reference point needs E:Scale() (or E:Round()) - this class of
-- bug is easy to introduce by pattern-matching existing VT code that was ALSO
-- never scaled, and three separate instances of it existed in this one module.
```

#### HasBuff function

```lua
-- ALWAYS use C_UnitAuras.GetUnitAuraBySpellID — NEVER GetAuraDataBySpellID
local function HasBuff(unit, spellID)
    return C_UnitAuras.GetUnitAuraBySpellID(unit, spellID, "HELPFUL") ~= nil
end
```

#### Combat aura checks on GROUP MEMBERS (do NOT blanket-skip)

```lua
-- Friendly party/raid auras are NOT secret in 12.x — WeakAuras/raid frames read
-- them in combat. Blizzard whitelists the core raid buffs (COMBAT_SAFE_SPELLS:
-- 21562 Fortitude, 6673 Battle Shout, 1126 MotW, 1459 Int, 462854 Skyfury, …) so
-- they CAN be queried on party/raid units mid-combat. This is what makes the
-- "rebuff the battle-rezzed ally" reminder appear during a boss fight.
-- BUG that was here: HasBuff did `if unit ~= "player" and inCombat then return true`,
-- which treated every group member as buffed in combat → the reminder only showed
-- AFTER combat and vanished on the next pull. Fix: query whitelisted IDs per-unit
-- in combat (gate each id on COMBAT_SAFE_SPELLS[id]); only treat NON-whitelisted
-- ids as "present". GetAuraDataByIndex scan is out-of-combat only.
```

#### REWRITTEN (2026-09-19): class-level beneficiary lists + a spec-level exclude list on top → one spec-keyed table, direct user request

```lua
-- User report: "buff reminder still tells me to rebuff or get buffs for
-- wrong specs" - the Battle Shout (attackPower) and Arcane Intellect
-- (intellect) reminders were still misfiring for specs that don't actually
-- use that stat. User's own explicit framing, and the actual root cause:
-- "always spec based not class based cause some class have different specs
-- that need different type of buffs" - e.g. Demon Hunter's Havoc/Vengeance
-- are Agility, but its third spec Devourer (added in Midnight, confirmed
-- via live web research - Devourer is a genuine Intellect-scaling melee/
-- caster hybrid, spec ID 1480) is Intellect. Same split exists on Paladin,
-- Druid, Shaman, Monk - every one of these classes needed its OLD design's
-- TWO tables (a class-level allow-list, BUFF_BENEFICIARIES, PLUS a spec-level
-- exclude-list, receiverSpecExclude, layered on top) to agree independently
-- for every one of its specs.
--
-- Auditing the actual numbers (cross-checked against warcraft.wiki.gg/wiki/
-- SpecID for the full, current 40-spec roster) found the two tables' DATA
-- was actually still internally consistent at the time of this rewrite -
-- the real bug was a separate, silent behavioral flip buried in
-- CountMissingBuff's per-unit spec check:
--   -- When spec is unknown (0), be conservative and skip the unit to avoid
--   -- false-positive reminders (e.g. Holy Paladin triggering Battle Shout reminder).
--   local specExcluded = false
--   if def.receiverSpecExclude then
--       if data.spec and data.spec ~= 0 then ... end
--       -- spec == 0 (unknown): ... Include the unit rather than exclude —
--       -- a false-positive reminder is less harmful than silently missing
--       -- members who definitely benefit ...
-- Two comments in the SAME function directly contradicted each other - the
-- first claims unknown spec is SKIPPED (excluded), the second (and the
-- actual code: specExcluded only ever becomes true when data.spec is known
-- AND matches an exclude entry) says unknown spec is INCLUDED. The real
-- behavior matched the second comment: C_PlayerInfo.GetPlayerSpecializationID
-- returning 0 for a group member whose spec hadn't synced yet caused them to
-- be counted as "missing" the buff regardless of whether their real spec
-- would have excluded them - a Holy Paladin (spec 65, excluded from
-- attackPower) read as spec=0 would incorrectly nag the group's Warrior to
-- cast Battle Shout on them. This is very plausibly the actual mechanism
-- behind the reported symptom, not a data error in the exclude lists
-- themselves.
--
-- FIX: replaced BOTH tables with ONE spec-keyed table, SPEC_PRIMARY_STAT
-- (BuffReminders.lua) - every real spec ID mapped directly to "STR"/"AGI"/
-- "INT", nothing keyed by class at all. def.statGroup ("PHYSICAL" for
-- attackPower, "INT" for intellect) is checked via
-- SpecBenefitsFromStatGroup(specID, statGroup) - a single function, single
-- source of truth, that ALSO flips the unknown-spec default: unknown (0) or
-- an unrecognized spec ID now returns false (does NOT benefit) rather than
-- true. This is the opposite of this file's own OLD standing rule (quoted
-- above, now superseded) - direct user feedback confirmed the false-positive
-- cost was the actual problem being hit repeatedly, not a theoretical
-- tradeoff. GROUP_ROSTER_UPDATE/PLAYER_SPECIALIZATION_CHANGED still trigger
-- a fresh rescan the moment a member's spec actually resolves, so this only
-- ever under-counts for the brief window before that happens (near-instant
-- for the local player; the same event fires for OTHER units too per
-- Blizzard's own docs, not just the local player), never a permanent miss.
--
-- Every other raid buff in this file (stamina, versatility, bronze,
-- skyfury) has no def.statGroup at all and is unaffected - those benefit
-- every spec regardless of stat, by design, and SpecBenefitsFromStatGroup
-- returns true unconditionally when statGroup is nil.
--
-- NOT YET LIVE-CONFIRMED as of this writing.
```

#### REWRITTEN AGAIN (2026-09-23): the unknown-spec fallback's OTHER direction — a Rogue standing next to the reporting Warrior never got nagged for Battle Shout

```lua
-- User report: "buff reminder still broken, now I have a rogue in my group,
-- am on a warrior, it does not tell me to buff even tho he is right next to
-- me and no warrior buff [is] active." This is the exact mirror image of the
-- 2026-09-19 fix's own reported bug (Holy Paladin false-positive-nagged) -
-- both are the SAME underlying fragility (C_PlayerInfo.
-- GetPlayerSpecializationID(unit) for an OTHER group member resolving late,
-- or possibly never, this session) surfacing in the OPPOSITE direction
-- depending on which way "unknown spec" was defaulted. Flipping the default
-- again would just trade one false result for the other a third time - the
-- real problem is depending on spec resolution for a case where it was
-- never actually needed.
--
-- ROOT INSIGHT: every Rogue spec (259/260/261) is Agility. Every Warrior,
-- Death Knight, Hunter, Mage, Priest, Warlock, and Evoker spec is likewise
-- uniform within its class (STR/AGI/INT/INT/INT/INT/INT respectively) - 8 of
-- the game's 13 classes need ZERO spec information to answer "does this
-- unit benefit from Battle Shout/Arcane Intellect" correctly. Only Paladin,
-- Druid, Shaman, Monk, and Demon Hunter genuinely mix stats across their own
-- specs (the whole reason this file went spec-based on 2026-09-19) and
-- actually require a real, resolved spec ID.
--
-- FIX: SpecBenefitsFromStatGroup now takes class as well as specID and
-- checks a new CLASS_UNIFORM_STAT table FIRST - if the unit's class is one
-- of the 8 uniform ones, the answer is immediate and can never be wrong
-- regardless of whether C_PlayerInfo.GetPlayerSpecializationID has resolved
-- for that unit yet, or ever. Only for the remaining 5 mixed classes does it
-- fall through to the spec-keyed SPEC_PRIMARY_STAT lookup from the previous
-- rewrite, unknown-spec-defaults-to-false unchanged - the exact same
-- fallback as before, just now scoped to a fifth of the classes that used
-- to depend on it, and only for units where spec genuinely can change the
-- answer. Both CountMissingBuff call sites (player-only and full-group)
-- updated to pass class through.
--
-- NOT YET LIVE-CONFIRMED as of this writing.
```

#### CLIENT CRASH (2026-10-05): GetInstanceInfo() null-reads inside Wow.exe in The Venomous Abyss — mitigated by not polling it

```lua
-- Five WoW crash reports (_retail_/Errors/, build 12.1.0.69933) - 2026-09-28,
-- 09-30 and three on 10-05 (21:28/22:01/23:06) - are byte-for-byte the same
-- crash: ACCESS_VIOLATION reading 0x0, the SAME faulting instruction in
-- Wow.exe every time (same low 16 bits of the address, ASLR moves the rest),
-- Lua stack top = `[C]: in function 'GetInstanceInfo'` called from
-- BuffReminders.lua:1829 (the Battle Res slot's difficulty check) via
-- UpdateAllIcons. ALL FIVE were in MapId 3004, The Venomous Abyss raid (various
-- subzones), at random points 33min-3h into a session. (The two other crashes
-- on this build, 09-30 14:11 and 10-05 14:45, are PRIV_INSTRUCTION at load with
-- 0 time in world - a different bug, unrelated.)
--
-- This is a Blizzard client bug, not misuse: GetInstanceInfo() takes no
-- arguments, so there is nothing for an addon to pass wrong. ValuTools is only
-- the one getting caught - UpdateAllIcons ran on EVERY throttled UNIT_AURA burst
-- (0.5s timer), i.e. effectively ~2 calls/second all raid long, while other
-- addons call it only on zone events. A rare client-side race inside that call
-- therefore almost always lands on this caller.
--
-- MITIGATION (BuffReminders.lua): GetCachedInstance() reads instanceType/
-- difficultyID once and re-reads only after PLAYER_ENTERING_WORLD (again at the
-- +3s delayed refresh), PLAYER_DIFFICULTY_CHANGED or ZONE_CHANGED_NEW_AREA.
-- Cuts calls from ~2/s to a handful per session, and none at all when the Battle
-- Res icon option is off (the lookup is skipped before the enable check). A 6th
-- crash at 23:12 (6min after launch) still showed BuffReminders.lua:1829 - that
-- client had launched BEFORE this edit, so it was the OLD code and says nothing
-- about the fix: Lua files load at login/reload only. A post-fix crash will show
-- the call at GetCachedInstance (~line 621) instead. It does NOT remove the client
-- bug - if a crash with this exact stack still happens, the trigger is the
-- call itself at one of those events, and the only remaining lever is not
-- calling GetInstanceInfo at all (IsInInstance for the type + C_ChallengeMode
-- for M+ would be the substitutes to try).
--
-- NOT YET LIVE-CONFIRMED. luacheck and stylua --check pass (run after a CLI
-- restart cleared the Smart App Control block). 12.1.5 (2026-10-07) may fix the
-- client bug itself; the cache stays either way - it is harmless and cheaper.
```

#### API modernization + perf pass (2026-10-14): C_Timer.After never returned a handle, a spec API that doesn't exist, and a spell-cooldown call to a deleted global

```lua
-- Requested after the ElvUI 16.0 update: "if there is a better way for BuffReminders
-- go for it ... in adequation with Elv16/new WoW API". Everything below was checked
-- against Blizzard's live source (`gh api` on Gethe/wow-ui-source, Blizzard_API
-- DocumentationGenerated + Blizzard_Deprecated*), not remembered.
--
-- 1. BUG, found while reading: the aura throttle never throttled.
--      auraTimer = C_Timer.After(0.5, function() auraTimer = nil ... end)
--    C_Timer.After has NO return value (UITimerDocumentation.lua: no Returns block;
--    only NewTimer/NewTicker return a handle). auraTimer was therefore always nil, the
--    `if not auraTimer` guard always passed, and EVERY UNIT_AURA from ANY unit
--    (nameplates, target, focus, bosses, the whole raid) plus every BAG_UPDATE queued
--    its own full UpdateAllIcons() 0.5s later. Same bug on manaUpdateTimer for
--    UNIT_POWER_UPDATE. Fixed with plain boolean "queued" flags (auraRefreshQueued,
--    mainRefreshQueued, manaRefreshQueued). RULE: never store C_Timer.After's result;
--    use NewTimer when you need a Cancel handle, a boolean flag when you only need
--    "already scheduled".
--
-- 2. Event scoping / call volume
--    * UNIT_AURA only arms a refresh for player, pet, party1-4, raid1-40
--      (RELEVANT_AURA_UNITS), and only while the module is enabled.
--    * BAG_UPDATE -> BAG_UPDATE_DELAYED (one event per batch), and only acted on while
--      a ready check is running (the healthstone icon is readyCheckOnly).
--    * UNIT_POWER_UPDATE is no longer registered globally. SetHealerUnit() registers it
--      with RegisterUnitEvent for the ONE tracked healer and drops it when there isn't
--      one; the handler lives outside any pcall(function() ... end) so there is no
--      closure allocation per event. (Single-unit RegisterUnitEvent is fine; only the
--      multi-unit form is broken, see "Event Registration Rules".)
--    * The power tick runs UpdateManaBar(true) = value/text only. Styling and placement
--      are cached (manaStyle/manaPos) and re-applied only when the options change.
--    * Roster/zone/combat events go through RequestRefresh() (one refresh on the next
--      frame) instead of a synchronous full refresh per event; PLAYER_SPECIALIZATION_
--      CHANGED is registered for "player" only. UNIT_PET("player") was ADDED: a pet
--      dying/being summoned never touches the player's auras, so the pet reminders only
--      refreshed by coincidence before.
--
-- 3. Allocation/C-call volume per refresh
--    RAID_UNITS/PARTY_UNITS token tables instead of "raid"..i concatenation;
--    PLAYER_CLASS (E.myclass) instead of UnitClass("player") per check; the player's
--    spec ID cached (InvalidatePlayerSpec on PLAYER_SPECIALIZATION_CHANGED, 0 never
--    cached); currentValidUnits entry tables reused between passes; GetBuffIDs(def)
--    resolves the aura ID list + lookup set once per def; IsIDsCombatSafe memoized per
--    list (COMBAT_SAFE_SPELLS is static). The out-of-combat "scan player-cast auras on a
--    group member" fallback in HasBuff used pcall(function() return aura.spellId == id
--    end) per aura per ID per member per refresh - now an issecretvalue-guarded set
--    lookup. Icon texture/texcoord, label text, stack-text anchor, per-slot size and
--    position are only written when they changed (_vt* fields on our OWN icon frames,
--    never on Blizzard frames); the unscaled SetSize in UpdateAllIcons was dropped
--    because LayoutVisible always overwrote it with the pixel-scaled size anyway.
--
-- 4. API modernization (all via VT.API in Core.lua so no module probes for globals)
--    The old globals only exist while the Blizzard_Deprecated* addons are loaded
--    (CVar loadDeprecationFallbacks; Blizzard's own header: "removed at the next
--    expansion") and ElvUI 16 dropped its fallbacks to them:
--      IsSpellKnown(id,isPet)  -> C_SpellBook.IsSpellInSpellBook(id, bank, false)
--      IsPlayerSpell(id)       -> C_SpellBook.IsSpellKnown(id, Enum.SpellBookSpellBank.Player)
--      GetSpecialization/Info  -> C_SpecializationInfo.* (same returns)
--      GetItemCount            -> C_Item.GetItemCount
--      IsEncounterInProgress   -> C_InstanceEncounter.IsEncounterInProgress
--      GetWeaponEnchantInfo    -> C_PaperDollInfo.GetTemporaryEnchantmentInfo(INVSLOT_*)
--                                 (TemporaryItemEnchantInfo | nil; enchantID, remainingTimeMs, ...)
--      Get*BarIndex globals    -> C_ActionBar.* (VehicleBar _barIdx; the restricted-
--                                 environment snippet already maps to C_ActionBar)
--      GetItemInfo(...) class  -> C_Item.GetItemInfoInstant (numeric classID; the old
--                                 check compared the LOCALIZED class name to "Weapon",
--                                 wrong on every non-English client, and nil when uncached)
--    IsSpellKnown keeps the removed global's exact semantics (spellbook entry, overrides
--    off) on purpose - do not "upgrade" it to IsSpellKnownOrInSpellBook without
--    re-checking every requiresSpellID/excludeSpellID def.
--
-- 5. BUG, found while porting: GetSpellCooldown no longer exists AT ALL (it is in no
--    Blizzard_Deprecated* file, only C_Spell.GetSpellCooldown remains).
--    `local GetSpellCooldown = GetSpellCooldown` was nil and the reminder icons'
--    `pcall(GetSpellCooldown, castID)` silently returned false, so the "this spell is
--    on cooldown" swipe on missing-buff icons has been dead since the 11.x removal.
--    Restored through C_Spell.GetSpellCooldownDuration(spellID, ignoreGCD=true) +
--    Cooldown:SetCooldownFromDurationObject (a duration object is the only form that
--    survives cooldown secrecy, SecretWhenCooldownsRestricted). ignoreGCD is on so the
--    swipe doesn't flash on every global cooldown. Visible behavior change: icons show
--    a real cooldown swipe again.
--
-- 6. BUG, found while porting: C_PlayerInfo.GetPlayerSpecializationID DOES NOT EXIST
--    (zero hits in Blizzard's live source, and ValuTools is the only installed addon
--    that mentions it). BuildValidUnitCache called it behind an `and` guard, so every
--    non-player group member had spec 0 since that line was written - the 2026-09-19/
--    09-23 "spec resolves later via GROUP_ROSTER_UPDATE" reasoning above never applied.
--    There is no API for another player's spec (ElvUI scans the unit tooltip; the real
--    C_SpecializationInfo.GetInspectSpecialization needs a finished inspect).
--    The 8 class-uniform classes were never affected (CLASS_UNIFORM_STAT). For the 5
--    mixed classes the group ROLE now narrows it (ROLE_PRIMARY_STAT, from
--    UnitGroupRolesAssigned): Paladin/Monk resolve for every role, Druid/Shaman/DH only
--    where the role fixes the stat (Resto/Guardian, Resto, Vengeance); a DAMAGER Druid/
--    Shaman/DH stays "doesn't benefit" (Balance vs Feral, Elemental vs Enhancement,
--    Havoc vs Devourer are indistinguishable by role). Net effect: a Retribution
--    Paladin or Windwalker Monk now gets Battle Shout reminders, a Holy Paladin/
--    Mistweaver still doesn't. Role is NONE in hand-made groups - unchanged from before.
--
-- NOT live-tested (no client access): confirm after a /reload that reminder icons still
-- appear/clear, the healer mana bar tracks in a dungeon, and the cooldown swipe shows.
```

#### Other modules, same pass (2026-10-14)

```lua
-- ClassResources: UNIT_MAXHEALTH/UNIT_AURA/UNIT_POWER_FREQUENT/UNIT_MAXPOWER now
--   RegisterUnitEvent(..., "player") - UNIT_POWER_FREQUENT for every unit in the game
--   used to reach a handler that allocates a closure before its `unit ~= "player"` check.
-- DetachedPortraits: the 15 UNIT_* events (spellcast, portrait, model, connection) fire
--   for every unit in range; OnCastEnd scheduled a C_Timer.After(0, closure) for ALL of
--   them. Now dropped up front unless anchors[unit] exists (player/target only) and the
--   handler body is a named function (no per-event closure).
-- CastColors: UNIT_SPELLCAST_START/CHANNEL_START/(NOT_)INTERRUPTIBLE/STOP/INTERRUPTED/
--   CHANNEL_STOP are dropped unless the unit is target/focus/nameplate1-60; before,
--   each cast by any raid/boss/party unit paid a pcall'd C_NamePlate.GetNamePlateForUnit
--   (which THROWS for party/raid/boss tokens in 12.x) just to find out there was no
--   castbar to paint.
-- VehicleBar/HealerLayout/ClassResources/AbilityTimeline/CastColors: moved off the
--   deprecated globals via VT.API (see above); HealerLayout's pcall around
--   GetSpecializationInfo was dropped (a plain C API, nothing to catch).
```

#### Group NPCs (Delve companions etc.) must be excluded from the unit cache

```lua
-- BuildValidUnitCache() (the raid-buff scan) and the casterClass check in
-- CheckConsumable() both used to gate group units on `UnitClass(unit) ~= nil` alone.
-- NPC "party members" - Delve companions (Brann Bronzebeard), and other group content
-- that puts an NPC in a party slot - can pass that check (UnitClass can return a
-- non-nil value for them), get added as a real group member, and then be counted as
-- permanently "missing" a raid buff they can structurally never receive → the
-- rebuff reminder never clears. Fix: gate every non-"player" unit on UnitIsPlayer(unit)
-- as well, in BOTH BuildValidUnitCache and the casterClass IterateGroup callback.
```

#### Combat gating for food/flask

```lua
-- Food (buffIconID=136000) and flask (non-safe IDs) hidden in combat.
-- Use ENCOUNTER_START/END (not PLAYER_REGEN_ENABLED) for the inCombat flag.
```

#### GROW_OFFSETS / GROW_INV

```lua
local GROW_OFFSETS = { UP={0,1}, DOWN={0,-1}, LEFT={-1,0}, RIGHT={1,0} }
local GROW_INV     = { UP="BOTTOM", DOWN="TOP", LEFT="RIGHT", RIGHT="LEFT" }
```

#### Resurrection spells tracked

```lua
-- 20484 = Rebirth (Druid), 61999 = Raise Ally (DK), 20707 = Soulstone (Warlock),
-- 351338 = Return (Evoker)
```

### FriendlyNameplates

**Purpose:** name-only nameplates for friendly units.

#### TableUtil.TrySet (12.x pattern)

```lua
-- Force name-only display for friendly NPCs:
TableUtil.TrySet(nameplate, "showOnlyName")

-- Force class-color name for friendly players:
TableUtil.TrySet(nameplate.optionTable, "colorNameBySelection")

-- NEVER call self.name:SetTextColor() — throws "bad self" in 12.x
```

#### Instance gating

```lua
-- NPCShouldBeActive() checks instance type before showing/hiding
-- SafeSetCVar generates ADDON_ACTION_BLOCKED noise (pcall-caught) but CVars apply
```

### PrivateAuras — REMOVED (2026-08-28, user request: "useless module, remove it")

```lua
-- Repositioned Blizzard private auras (player + co-tank rows) to freely placed
-- anchors via C_UnitAuras.AddPrivateAuraAnchor. Earlier in this same session the
-- user asked to remove it on the (incorrect) premise that private auras had been
-- removed from the game entirely - that premise was checked and found FALSE, so
-- the module was kept at the time. User circled back and asked again, this time
-- on different, concrete grounds: the mover anchor was still showing, and in some
-- dungeons debuffs were appearing at that anchor unwanted - regardless of whether
-- the underlying API still exists, the module wasn't earning its place. Deleted
-- Modules/PrivateAuras.lua outright and removed its line from the .toc. No other
-- module in this addon referenced VT's own PrivateAuras sub-module or its DB key
-- (confirmed via grep before deleting), so removal was clean - no cross-file
-- cleanup needed. E.db.ValuTools.privateAuras is left orphaned in existing
-- SavedVariables (harmless, unread by anything now) rather than migrated/cleaned,
-- matching this addon's usual proportional-effort bar for a fully-removed feature.
```

### CastColors

**Purpose:** color enemy cast bars by interrupt cooldown state.

> The module was rewritten at some point from an older 3-color design (kickReady /
> kickComing / kickDown, with separate per-context "unitframes"/"nameplates" color
> tables) to the current 2-state design below. This doc previously still described
> the old design — if behavior and docs disagree, trust the code and fix the doc.

#### Color logic (current)

```lua
-- kick on CD AND cast interruptible → kickDown color (the only real override)
-- everything else (kick ready, OR cast not interruptible)  → repaint ElvUI's OWN
--   true current color, recomputed FRESH every call via ElvUI's own public color
--   functions (never cached/read-back) - see the "REWRITTEN" section below for why.
```

#### ElvUI's OWN nameplate cast color scheme (counter-intuitive — check before assuming a bug)

```lua
-- ElvUI/Game/Shared/Modules/Nameplates/Elements/Castbar.lua NP:Castbar_CheckInterrupt:
--   interruptible cast     → NP.db.colors.castColor            (default grey  0.4/0.4/0.4)
--   NOT interruptible cast → NP.db.colors.castNoInterruptColor  (default red   0.78/0.25/0.25)
-- i.e. grey = normal/interruptible, red = warning/can't-interrupt - backwards from
-- what most people expect. "The cast bar is grey when my kick is up" can be entirely
-- correct, expected ElvUI behavior, not a ValuTools bug - check the user's actual
-- configured castColor (Nameplates > Colors > Cast Color) before assuming otherwise.
```

#### BUG (fixed): SetCastbarColor latching froze a stale base color forever

```lua
-- UpdateCastbar used to call SetCastbarColor() UNCONDITIONALLY every update, even for
-- the "no real override, just show ElvUI's color" case - computing r/g/b as the
-- current _vtBase and calling SetCastbarColor(castbar, r, g, b) "to be safe". That
-- call sets castbar._vtHasOverride = true, which makes the hooksecurefunc on
-- SetStatusBarColor (see below) intercept and discard EVERY subsequent call to it -
-- including ElvUI's own legitimate color updates. Once _vtHasOverride latched true,
-- _vtBase could never be refreshed again: it stayed frozen on whatever ElvUI's color
-- happened to be at the moment it was last captured (e.g. ElvUI's brief post-interrupt
-- "castInterruptedColor" tint), and every future "kick ready, show default" decision
-- re-painted that stale, wrong color forever - confirmed in-game as a dark grey that
-- matched NEITHER the user's configured kickDown color NOR their actual ElvUI
-- castColor (traced by comparing hex values directly against E.db.nameplates.colors).
--
-- FIX (v1, CONFIRMED STILL BROKEN - see v2 below): only call SetCastbarColor when a
-- real override is wanted; call ClearCastbarColor() otherwise, so ElvUI's NEXT
-- SetStatusBarColor call flows through and gets captured as the new _vtBase. The
-- FIRST attempt computed the want-override decision by chaining
-- EvaluateColorValueFromBoolean into a single float and comparing it in Lua, on the
-- theory that its documented-plain return made that safe:
--   local wantOverride = ev(zero, 0, ev(ni, 0, 1)) > 0.5  -- STILL THREW IN-GAME
-- This looked identical in spirit to the SAFE pattern already used elsewhere in this
-- file (chaining ev() and feeding the result to a Blizzard C fn) but is NOT the same
-- operation: every other use only ever feeds the chained result to SetAlpha (a C fn);
-- this one COMPARED it in Lua (`> 0.5`). That comparison threw despite the "returns
-- plain float" doc, and the error was swallowed silently by the 0.2s ticker's
-- fire-and-forget pcall (no print) - so the override simply never applied, AND it
-- cascaded taint into unrelated Blizzard code (Blizzard_MawBuffs, ObjectiveTracker)
-- every tick, same failure mode as DetachedDebuffs' secret-table-key bug.
--
-- FIX (v2, working): decide want-override from ALREADY-PLAIN sources only -
-- ReadRealKickRemaining() / GetKickState(), both explicitly issecretvalue-guarded -
-- never from icd/ni at all. icd/ni stay secret-only, fed exclusively to Blizzard C
-- fns (UpdateTickPosition's Evaluate.../SetValue/SetAlpha) for the tick/fill geometry:
local realRem = ReadRealKickRemaining()
local kickReadyPlain = (realRem ~= nil) and (realRem <= 0) or (GetKickState() ~= false)
local wantOverride = not kickReadyPlain
if wantOverride then
    SetCastbarColor(castbar, kickDownR, kickDownG, kickDownB)
else
    ClearCastbarColor(castbar) -- do NOT re-paint a remembered base color
end
-- LESSON: "this function's return is documented plain" does not make EVERY use of
-- that return safe - only the SPECIFIC usage pattern that was actually verified
-- (feed-to-C-fn) is proven. A new usage of an already-"safe" value (comparing it in
-- Lua) is a NEW claim and needs its own in-game verification, not inherited trust.
```

#### BUG (fixed): EvaluateColorValueFromBoolean throws on nil, not just secret

```lua
-- CONFIRMED in-game: "bad argument #1 to 'EvaluateColorValueFromBoolean' (Usage:
-- ...(boolean, valueIfTrue, valueIfFalse))". This function requires an ACTUAL
-- true/false - unlike a plain Lua `if`, it does NOT treat nil as falsy. GetNotInterruptible()
-- returns nil whenever there's no active cast info at read time (pcall failed, or
-- nothing is casting), and that nil was flowing straight into
-- C_CurveUtil.EvaluateColorValueFromBoolean(ni, 0, 1) inside UpdateTickPosition.
--
-- Do NOT fix this with `ni or false` - see the "CRITICAL: never use and/or" comment
-- on GetNotInterruptible itself: and/or on this exact secret value already caused a
-- DIFFERENT bug once (uninterruptible channels wrongly showed the ready-window fill),
-- contradicting the general "x or y is safe" claim in the top-level secret-value
-- section below - that general claim is evidently not universal either. Use `ni ==
-- nil` instead (a safe existence check per the same top-level section, since it never
-- tests truthiness) and substitute a literal false, at the SOURCE (inside
-- GetNotInterruptible) so every caller gets a real boolean:
if ni == nil then ni = false end
```

#### Per-castbar state (avoids taint on Blizzard frame fields)

```lua
castbar._vtHooked   = true    -- prevent double-hooking
castbar._vtBaseR    = r       -- ElvUI's original color saved here
castbar._vtBaseG    = g
castbar._vtBaseB    = b
castbar._vtApplying = true    -- guard flag: skip our hook while we call SetStatusBarColor
castbar._vtHasOverride = true -- INVARIANT: only ever true while we actively want an
                               -- override. Leaving this true when we don't starves
                               -- _vtBase of ElvUI's real color forever (see bug above).
```

#### BUG (fixed): _vtBase seeded with a hardcoded guess, not the bar's real color

```lua
-- HookCastbarIfNeeded used to seed _vtBaseR/G/B = 1, 1, 1 (a hardcoded white guess)
-- on first install, instead of reading the bar's actual current color. This function
-- only runs ONCE per castbar OBJECT (guarded by _vtHooked) - the first time an
-- override is needed for a given enemy's nameplate. The moment that first override
-- later cleared, ClearCastbarColor painted the WRONG seeded color (not ElvUI's real
-- one) until ElvUI happened to call SetStatusBarColor again on its own to self-correct.
--
-- This recurred far more than "once per session": nameplates get FRESH castbar frame
-- objects fairly often (a new enemy doesn't always reuse a pooled frame), so a bad
-- seed here could retrigger on every new enemy you fought, not just once - matching
-- the reported "most of the time, not a one-off glitch" symptom, and surviving two
-- earlier rounds of fixes that addressed different bugs in the same feature (the
-- SetCastbarColor-latching bug and the EvaluateColorValueFromBoolean Lua-compare bug)
-- without touching this seeding code at all.
--
-- FIX: read the bar's real current color instead of guessing:
local curR, curG, curB = castbar:GetStatusBarColor() -- plain UI getter, no secret concern
castbar._vtBaseR, castbar._vtBaseG, castbar._vtBaseB = curR or 1, curG or 1, curB or 1
```

#### BUG (fixed, then reported STILL BROKEN): pooled nameplate castbar frame could leak a stale color onto a DIFFERENT enemy

```lua
-- Reported 2026-08-24: "sometimes I have my kick up and it shows a dark grey or still
-- pink cast bar" in M+. Root-caused via a dedicated debugger-agent investigation (not
-- a guess) that also cross-referenced EllesmereUI's own kick/castbar-color code
-- (EllesmereUI_Kick.lua) for comparison.
--
-- ROOT CAUSE: NAME_PLATE_UNIT_REMOVED never cleared any active color override on the
-- outgoing enemy's castbar - unlike every actual cast-end event (UNIT_SPELLCAST_STOP/
-- INTERRUPTED/CHANNEL_STOP), which already called ResetCastbarForUnit ->
-- ClearCastbarColor. Nameplate castbar frame OBJECTS are Blizzard-pooled and get
-- reused for a DIFFERENT enemy later - _vtHasOverride/_vtBaseR/G/B/A lived on that
-- pooled frame object with nothing else keying them to "this enemy", so they survived
-- across reuse.
--
-- FIX SHIPPED: NAME_PLATE_UNIT_REMOVED made to call the same ResetCastbarForUnit
-- already used by every other cast-end event, clearing any override before the frame
-- could be handed to a new enemy.
--
-- USER RETEST (2026-08-24, same day): still broken. This fix closed the ONE leak path
-- it targeted but the user correctly pointed out (after declining to type debug
-- commands mid-M+-tank, reasonably) that patching individual leak paths one at a time
-- in a fundamentally cache-and-replay design was never going to converge - EllesmereUI
-- already solves this class of bug structurally, so port that instead of finding the
-- NEXT leak path by guessing. See the "REWRITTEN" section immediately below - the
-- entire _vtHasOverride/_vtBase caching mechanism this bug lived in has since been
-- removed, not just this one call site's gap in it.
```

#### REWRITTEN (2026-08-24): color caching removed entirely — ported EllesmereUI's structural fix

```lua
-- After the pooled-frame leak fix above still reproduced, stopped patching individual
-- leak paths (this was already the 4th round: latching, a hardcoded seed, the missing
-- NAME_PLATE_UNIT_REMOVED reset, still broken) and removed the underlying cache-and-
-- replay design instead. Read EllesmereUI_Kick.lua's ComputeCastBarTint in full: it
-- never caches or reads back a previously-painted color AT ALL - it recomputes the
-- base tint fresh from its OWN live config on every single call. There is structurally
-- nothing to go stale, because nothing is ever remembered from "whatever was last
-- painted" in the first place.
--
-- Ported that idea, but reading ElvUI's OWN config through ElvUI's OWN public color
-- functions instead of a separate ValuTools color table - so a user's ElvUI
-- customization (custom cast colors, class-color casts, reaction-color casts) is
-- still respected exactly as ElvUI intends, just never cached:
--   Nameplates:      castbar:CheckInterrupt(unit) - this IS ElvUI's own
--                     NP.Castbar_CheckInterrupt (Nameplates/Elements/CastBar.lua:22-41),
--                     unconditionally wired onto EVERY nameplate castbar at
--                     construction (CastBar.lua:191, castbar.CheckInterrupt =
--                     NP.Castbar_CheckInterrupt - confirmed via grep the ONLY place
--                     .CheckInterrupt is ever assigned anywhere in ElvUI, so checking
--                     for its presence safely distinguishes nameplate castbars from
--                     unit-frame ones). Reads NP.db.colors.castColor/
--                     castNoInterruptColor fresh from self.notInterruptible every call.
--   Target/Focus UF: UF.GetInterruptColor(castbar, db, unit) - ElvUI's own PURE getter
--                     (UnitFrames/Elements/Castbar.lua:515-540), called with the
--                     castbar itself as `self` via dot-syntax (matching ElvUI's own
--                     internal caller at Castbar.lua:681 exactly:
--                     `UF.GetInterruptColor(self, db, unit)` where that `self` is the
--                     castbar). Reads ElvUF.colors.castColor/castNoInterrupt, or a
--                     custom/class-color/reaction-color override, fresh every call,
--                     and just RETURNS r,g,b - it never paints anything itself.
-- Both are ElvUI's OWN functions, called directly - nothing reimplemented, so any
-- future ElvUI color feature (a new custom-color option, a new class-color rule) is
-- picked up automatically without this addon needing to track it.
--
-- REENTRANCY GUARD (nameplates only): this module ALSO hooks Castbar_CheckInterrupt
-- (to re-run our own UpdateCastbar whenever ElvUI itself repaints, e.g. on the
-- interruptible-state-change events ElvUI listens for). Since our OWN "defer to
-- ElvUI" path now calls castbar:CheckInterrupt(unit) - the EXACT function we hooked -
-- without a guard that call would re-trigger the hook, which calls UpdateCastbar
-- again, which could call ClearCastbarColor again: infinite recursion. Guarded with a
-- plain reentrancy flag (castbar._vtApplyingNative) set around our own call, checked
-- at the top of the hook - same pattern as CastColors' existing _vtApplying guard
-- used to be, just for this one call site now instead of every SetStatusBarColor call.
-- No equivalent risk on the unit-frame side: UF.GetInterruptColor is a pure getter
-- that never calls SetStatusBarColor itself, so nothing we hook there can be re-
-- entered by calling it.
--
-- ELIMINATED entirely by this rewrite: HookCastbarIfNeeded, the SetStatusBarColor
-- hooksecurefunc interception, and every _vt* field that lived on a castbar object
-- (_vtHooked/_vtApplying/_vtOverride*/_vtBase*/_vtHasOverride) - there is nothing left
-- to cache, so the entire "stale cached color" bug class (four rounds of fixes,
-- described in the entries above) cannot recur in this shape again. The
-- NAME_PLATE_UNIT_REMOVED reset from the previous fix is kept (harmless, gives an
-- immediate visual reset the instant a plate disappears) but is no longer load-
-- bearing - a pooled frame reused for a new enemy now always repaints fresh for that
-- new enemy regardless of what it last showed, with or without that reset.
--
-- NOT YET LIVE-CONFIRMED. The user explicitly declined to test this live mid-M+ while
-- tanking (reasonably - typing debug commands mid-pull is not something to ask of
-- someone holding threat), so this shipped from static analysis + cross-referencing
-- ElvUI's own source, not a debug-command retest. Confirmed via source: .CheckInterrupt
-- is nameplate-only (grepped the whole ElvUI addon, one assignment site), and
-- UF.GetInterruptColor's calling convention matches ElvUI's own internal caller
-- exactly. Debug: /vtcastcolors now prints only `actual` per castbar (no more
-- base/hasOverride - nothing is cached to report) plus our configured Kick Down color
-- and ElvUI's own castColor/castNoInterruptColor, for comparison.
--
-- USER RETEST (2026-08-25): STILL reported broken - "cast bar staying fully pink
-- when my kick is up". The user distinguishes colors precisely (light grey = ElvUI
-- interruptible default, red = ElvUI non-interruptible default, dark grey = ElvUI
-- interrupted-flash default, pink = OUR kickDown override) - confirmed it's
-- specifically OUR override stuck showing, not ElvUI's own castNoInterruptColor
-- being mistaken for a bug (the leading alternative theory going into this retest).
-- /vtcastcolors, checked out of combat, confirmed activeKickSpell is the CORRECT
-- spell for the user's class/spec and cd=ready - ruling out a wrong-spell-tracked or
-- misread-cooldown explanation, at least at rest.
--
-- NEAR-MISS CAUGHT IN REVIEW (2026-08-25, before another live round-trip): re-reading
-- ClearCastbarColor's own nameplate branch found `pcall(castbar.CheckInterrupt,
-- castbar, unit)` with the result completely discarded - the exact "silently-
-- discarded pcall around a fire-and-forget call" anti-pattern this file's own
-- comments already warn about (see the ORIGINAL SetCastbarColor-staleness bug's
-- history above - identical mistake, reintroduced during this rewrite). If
-- CheckInterrupt ever throws, the repaint silently never happens and the bar is left
-- stuck on whatever was painted before it - e.g. stuck on our own kickDown color even
-- after the kick comes back off cooldown, matching the reported symptom exactly.
-- FIX: capture ok/err and report via ReportCastColorsError (moved earlier in the file,
-- right after IsEnabled(), so ClearCastbarColor can reach it) instead of discarding it.
--
-- NOT YET CONFIRMED this pcall was actually throwing - only confirmed it COULD have
-- been silently hiding the real cause if it was. If a "VT CastColors:" error now
-- appears in chat when the stuck-pink symptom happens, that error text IS the next
-- lead - do not guess further, read it. If no error appears and the bug still
-- reproduces, this rules out an exception in ElvUI's CheckInterrupt and the next
-- place to look is whether UpdateCastbar's per-tick re-check is even running for that
-- castbar at all when it should be (ticker stopped, unit dropped from
-- activePlateUnits, etc.) - not the wantOverride decision math itself, which
-- /vtcastcolors already showed reads correctly at rest.
```

#### Legacy SavedVariables cleanup

```lua
-- E.db.ValuTools.castColors accumulated dead keys from the old 3-color design over
-- successive rewrites: kickComingR/G/B, a separate "unitframes"/"nameplates"
-- sub-table each with noKick*/kickReady* colors, and an even older "kickIndicator"
-- table. None are read by any current code path - AceDB's CopyDefaults only ever ADDS
-- missing keys, never removes stale ones, so they just accumulate silently. A
-- CleanupLegacyKeys() call in init() wipes them once. If you ever see a saved color
-- value that doesn't match any current option, check here before assuming a live bug -
-- compare the hex value directly against E.db.ValuTools.castColors and
-- E.db.nameplates.colors / E.db.unitframe colors in the account SavedVariables
-- (WTF/Account/<ACCT>/SavedVariables/ElvUI.lua) to find where a suspicious color
-- actually lives.
```

#### STILL OPEN (2026-09-13): user re-reported the stuck-pink bug, unchanged - re-verified the whole mechanism against ElvUI's ACTUAL current source, found nothing wrong statically, fixed the real gap that was blocking further diagnosis instead

```lua
-- Re-read the entire color-decision/application chain (UpdateCastbar,
-- ClearCastbarColor, ReadRealKickRemaining/GetKickState) against this
-- addon's OWN currently-installed ElvUI - not memory, not the mirror -
-- specifically NP:Castbar_CheckInterrupt (Nameplates/Elements/Castbar.lua),
-- NP:SetStatusBarColor (Nameplates.lua), and UF:GetInterruptColor
-- (UnitFrames/Elements/CastBar.lua), since ElvUI ships near-daily and any of
-- these could have silently drifted since the 2026-08-24 rewrite. All three
-- matched this file's own assumptions exactly - same signatures, same
-- self-binding via the castbar.CheckInterrupt = NP.Castbar_CheckInterrupt
-- field-copy pattern, same E:NotSecretValue-guarded secret-boolean handling on
-- ElvUI's own side. No divergence found - the mechanism this file already
-- built is still structurally sound against the real, current client.
--
-- What WAS found, and is fixed: ReportCastColorsError - the ONE place that
-- would ever surface a throw inside ClearCastbarColor's own pcall (the exact
-- "next lead" this file's history already pointed at) - printed via
-- VT:DebugPrint, gated behind E.db.ValuTools.debugMode (OFF by default). A
-- persistent, non-debug-mode user - which is the default state, not an edge
-- case - would see NOTHING even if this exact bug were throwing every single
-- 0.2s tick, forever. This is the identical class of gap already found and
-- fixed once before in AddonTweaks.lua's GameTooltip_ClearWidgetSet history
-- ("a persistent, non-debug-mode user would never see this print even if the
-- exact same known bug were still firing every single time") - just never
-- cross-referenced into this file until now. Switched to E:Print
-- (unconditional, still rate-limited 10s) - the same fix, the same reasoning,
-- applied here.
--
-- ALSO ADDED: lastWantOverride[unit], a plain diagnostic table (never read by
-- any color-decision code, string-unit-keyed only) recording the actual
-- wantOverride this file computed on its last pass for that unit.
-- /vtcastcolors now prints it next to each castbar's real rendered color.
-- This bisects the two remaining hypotheses live, the next time the bug
-- happens: lastWantOverride=false but the bar still reads as the configured
-- Kick Down color -> ClearCastbarColor's own repaint call isn't taking effect
-- (points at ElvUI's side, or a throw the E:Print fix above should now
-- surface); lastWantOverride=true and stuck -> the decision itself
-- (ReadRealKickRemaining/GetKickState) is reading wrong for this unit's kick,
-- not the application layer.
--
-- NEITHER of these is a claimed fix for the underlying bug - per this file's
-- own repeatedly-learned lesson, do not guess a fifth round blind. They
-- remove the specific obstacle that made every prior "read the error, don't
-- guess further" instruction unactionable. The next real lead is whatever the
-- options panel's "Print State" button (Cast Colors > Debug - the standalone
-- /vtcastcolors command was removed 2026-09-17) or an unprompted E:Print
-- actually shows live, during a real recurrence - read that before touching
-- this file again.
```

### BossModTweaks

**Purpose:** suppress/modify BigWigs and other boss mod UI elements.

#### BigWigs anonymous frame identification

```lua
-- "Who Has a Key?" frame: UIParent child with GetFrameLevel()==9400 and no GetName()
for _, child in ipairs({UIParent:GetChildren()}) do
    local ok, lvl = pcall(child.GetFrameLevel, child)
    if ok and lvl == 9400 and (not child:GetName() or child:GetName() == "") then
        -- found it
    end
end

-- BigWigs message frames (normal + emphasized):
-- UIParent children at strata "FULLSCREEN_DIALOG", levels 20 (normal) and 30 (emphasized)
-- Both have no GetName(). Check strata with issecretvalue() before comparing:
local ok1, strata = pcall(child.GetFrameStrata, child)
if ok1 and not issecretvalue(strata) and strata == "FULLSCREEN_DIALOG" then
    local ok2, lvl = pcall(child.GetFrameLevel, child)
    if ok2 and (lvl == 20 or lvl == 30) then -- message frames
    end
end
```

#### BigWigs weekly dungeon labels

```lua
-- BigWigs/Tools/Keystones.lua injects FontStrings above ChallengesFrame.DungeonIcons[i]
-- Identify them by anchor: relativeTo==icon AND relativePoint=="TOPLEFT" or "TOPRIGHT"
-- Hook ChallengesFrame:OnShow with C_Timer.After(0) so our hook runs AFTER BigWigs'
-- (BigWigs registers first; After(0) queues us behind it in the same frame)
```

### AutoLogger

**Purpose:** automatically start/stop combat logging.

#### BigWigs message triggers

```lua
-- M+ initial countdown:
BigWigsLoader.RegisterMessage(receiver, "BigWigs_StartCountdown", function(event, sender, _, countdownType)
    if countdownType == "mythicplus" then LoggingCombat(true) end
end)

-- Raid pull timer (BigWigs wraps C_PartyInfo.DoCountdown):
BigWigsLoader.RegisterMessage(receiver, "Blizz_StartCountdown", function()
    local _, instType = IsInInstance()
    if instType == "raid" then LoggingCombat(true) end
end)
```

#### WoW event fallbacks

```lua
-- When BigWigs messages not received:
ENCOUNTER_START    → start logging in raid instances
CHALLENGE_MODE_START → start logging
ENCOUNTER_END      → stop logging in raid instances
CHALLENGE_MODE_COMPLETED / CHALLENGE_MODE_RESET → stop logging
```

#### NOT a VT bug (ROOT CAUSE: downstream, not this addon): M+ runs show "Depleted" in an external log viewer despite being timed in-game

```lua
-- Reported 2026-08-23: ran M+ on several tank characters, then found every resulting
-- log segment classified "Depleted" by an external log viewer, even though the keys
-- were completed in time in-game. Initial hypothesis was LoggingCombat(false) firing
-- early (around the first boss) - instrumented every StartLogging()/StopLogging()
-- call site with a `reason` string, and every event branch (ENCOUNTER_START/END,
-- CHALLENGE_MODE_START/COMPLETED/RESET, both BigWigs messages) with an unconditional
-- DebugTrace line (instType/weStartedLogging/relevant enabled flag), so a SKIPPED
-- branch would be as visible as an acted-on one.
--
-- LIVE TRACE (2026-08-23, a real 29:46 timed +11 Murder Row, "new record", +340
-- rating, "Keystone upgraded +1") CONCLUSIVELY CLEARS this addon:
--   ENCOUNTER_START/END x2 (both bosses)  → instType=party the whole time (never
--                                            "raid" - rules out the legacy-raid-zone
--                                            IsInInstance() quirk that was the leading
--                                            suspect), weStartedLogging=true throughout
--                                            (never toggled off mid-run)
--   CHALLENGE_MODE_COMPLETED               → fired exactly at Blizzard's own
--                                            confirmation of a timed, upgraded key
-- LoggingCombat() was ON for the full span from pull to completion, no early stop
-- anywhere. Since Blizzard's OWN systems already agreed the run was timed (rating
-- gain, keystone upgrade) at the exact moment logging stopped, there is no gap for
-- an addon-side timing bug to hide in - the log content itself covers the whole key.
--
-- CONCLUSION: "Depleted" is being decided by whatever tool reads the resulting log
-- file afterward (Warcraft Logs website, a local parser, etc.), not by when this
-- addon starts/stops LoggingCombat(). Do not re-investigate AutoLogger.lua for this
-- symptom again without new evidence the addon-side boundary is actually wrong - the
-- trace above already proves it isn't, for at least this run. Web research (2026-08-23,
-- forums.combatlogforums.com) surfaced one plausible external mechanism worth checking
-- next, structural rather than timing-related: an uploader that only parses a finished
-- log file cold (rather than watching the key start live) can fail to capture M+-
-- specific metadata (keystone level/affixes) and default to a generic/depleted
-- classification independent of whether the combat data itself is complete - not
-- confirmed against this user's specific tool, which is still unidentified as of this
-- writing. Ask which tool is producing the "Depleted" label before investigating
-- further; the fix, if any, lives in that tool's upload/parsing flow, not here.
```

#### Debug migrated to the general mechanism (2026-09-17)

```lua
-- This module used to carry its OWN separate debug toggle - autoLogger.debug,
-- a "Debug Trace" checkbox under its own options group, and a `/vtlogger
-- debug` slash sub-command - predating the addon-wide VT:DebugPrint gate and
-- never migrated onto it (this file's own PingIndicator section had already
-- flagged this exact gap once, before it was actually revisited). Removed all
-- three; DebugTrace now calls VT:DebugPrint("autoLogger", ...) like every
-- other module, controlled from the same Developer tab checklist. The
-- unconditional "Autologging start/end" prints (the real, always-visible
-- status message, not a debug trace) are untouched. /vtlogger itself keeps
-- its one real feature - force-starting logging immediately - with its old
-- verbose one-shot dump removed alongside the debug sub-command.
```

### BonusRollConfirm

**Purpose:** a plain confirmation popup ("Are you sure you want to use your bonus
roll?") before a bonus roll actually fires, so a misclick during loot doesn't spend it.

```lua
-- Ported 2026-08-26 from a reference addon (BonusRollConfirm) the user tried but
-- didn't want to install standalone - rewritten same-day after a live report that it
-- "hides the frame for bonus roll".
--
-- ROOT CAUSE (confirmed via Blizzard's actual client source,
-- Blizzard_UIPanels_Game/Mainline/GroupLootFrame.lua, not a guess): the ORIGINAL port
-- recursively hooked EVERY Button-type descendant of BonusRollFrame, treating any
-- non-Roll button as a "Pass" button and wrapping it with a confirmation popup too.
-- Two problems: (1) there is no "Pass" button in the current client at all - grepped
-- the whole file for "pass" (any case), zero matches; passing is just letting the
-- timer expire, the reference addon's Pass feature is stale/legacy. (2)
-- BonusRollFrame DOES have other real buttons (e.g.
-- PromptFrame.EncounterJournalLinkButton, opens the Encounter Journal) that the
-- recursive walk wrapped too - clicking one showed an irrelevant "Pass on this bonus
-- roll?" popup. BonusRollFrame itself is a genuinely time-limited AlertFrame
-- subsystem (frame.endTime = time() + duration, its own visible countdown) - any
-- delay from a wrongly-triggered popup risked the roll opportunity itself expiring
-- while the user dismissed something unrelated, which is what "hides the frame"
-- almost certainly was: not a crash, the bonus roll timing out.
--
-- FIX: only hook the ONE confirmed, stable, by-name button -
-- BonusRollFrame.PromptFrame.RollButton (confirmed via source: BonusRollFrame's
-- StartBonusRoll reconfigures the SAME persistent frame/buttons on every new bonus
-- roll opportunity, never recreates them - hooking once is safe). No recursive walk,
-- no Pass feature. Captures the button's real OnClick and only calls it from the
-- popup's OnAccept:
StaticPopupDialogs["VT_BONUS_ROLL_CONFIRM"] = {
    text = "Are you sure you want to use your bonus roll?",
    button1 = "Confirm", button2 = "Cancel",
    OnAccept = nil, -- set per-use, right before StaticPopup_Show
    timeout = 0, whileDead = false, hideOnEscape = true, preferredIndex = 3,
}
local originalOnClick = btn:GetScript("OnClick")
btn:SetScript("OnClick", function(self, button, down)
    if not IsEnabled() then originalOnClick(self, button, down); return end
    StaticPopupDialogs["VT_BONUS_ROLL_CONFIRM"].OnAccept = function() originalOnClick(self, button, down) end
    StaticPopup_Show("VT_BONUS_ROLL_CONFIRM")
end)
-- Re-hooked (once, guarded by rollButtonHooked) on both
-- hooksecurefunc("BonusRollFrame_StartBonusRoll", ...) and BONUS_ROLL_STARTED, plus
-- an immediate attempt at init in case the frame already exists (e.g. after a UI
-- reload mid-prompt).
```

#### NOT a VT bug, likely NOT fixable at all: end-of-raid cinematic can outlast the bonus roll window

```lua
-- Reported 2026-09-01: killing the final boss of the new raid plays a cinematic;
-- the bonus roll prompt appears, then the cutscene, then the prompt is simply
-- gone - "even if I wanted [to use it], I could not." Confirmed via grep: zero
-- ValuTools code anywhere touches CinematicFrame/MovieFrame, and
-- BonusRollConfirm.lua's only active hook is the Roll BUTTON's OnClick (see its
-- own section above) - it never fires passively, so it can't explain a prompt
-- that vanishes without being clicked.
--
-- ROOT CAUSE (confirmed via Blizzard's own live source,
-- Blizzard_UIPanels_Game/Mainline/GroupLootFrame.lua, fetched via `gh api`, not
-- guessed): BonusRollFrame's countdown is a real wall-clock deadline, not a pure
-- UI timer:
--   function BonusRollFrame_StartBonusRoll(...)
--       ...
--       frame.endTime = time() + duration;   -- absolute deadline, set once
--   end
--   function BonusRollFrame_OnUpdate(self, elapsed)
--       if self.state == "prompt" then
--           self.remaining = self.remaining - elapsed;   -- only runs while SHOWN
--       end
--   end
--   function BonusRollFrame_OnShow(self)
--       --Update the remaining time in case we were hidden for some reason
--       if self.state == "prompt" then
--           self.remaining = self.endTime - time();      -- Blizzard's OWN comment
--       end                                                -- anticipates exactly this
--   end
-- OnUpdate only fires while the frame is actually shown, so hiding it (a
-- cinematic hiding the UI, same as any other frame) PAUSES the visible
-- countdown - but OnShow unconditionally recomputes `remaining` from the
-- original absolute `endTime`, wall-clock, regardless of how long the frame was
-- hidden. Blizzard's own code comment ("in case we were hidden for some
-- reason") shows this exact scenario was anticipated - but only as far as
-- correcting the displayed time, not extending the deadline itself.
--
-- CONCLUSION: if a cinematic (this new raid's final-boss death cutscene, in
-- this report) runs LONGER than the bonus roll's own duration, the wall-clock
-- deadline elapses while the frame is hidden - by the time it could show again,
-- `endTime - time()` is already <= 0, and the opportunity is genuinely gone.
-- This is a Blizzard content/timer design gap (a forced cinematic can outlast a
-- short loot-decision window), not a bug either ValuTools or any other addon is
-- causing, and NOT fixable from an addon: the deadline is wall-clock/server-
-- driven, not a value any UI code can pause or extend. The only mitigation
-- available to the user is skipping the cinematic quickly (ESC / the client's
-- own skip control) to get back to the prompt before time runs out - not
-- guaranteed to be enough if the window is short and the cutscene long.
--
-- Do not attempt a UI-side "restore the prompt after the cinematic" fix without
-- new evidence this is actually a visibility bug rather than a genuine expired
-- deadline - the source above says it's very unlikely to be the former.
```

### AlertFrameDirection (new 2026-10-14)

**Purpose:** Misc > QoL > "Loot / Alert Frames" - force ElvUI's Loot / Alert Frames mover to
always grow up or always grow down. Default Automatic = ElvUI's own behavior, nothing installed.

```lua
-- User question: "the default elvui loot/alert frame does not have a toggle for grow
-- down/up, it adjusts automatically based on position on the screen - is there a way to
-- have our own toggle". Verified first that ElvUI really has none (ElvUI_Options: no
-- alert-direction key anywhere; only general.lootRoll spacing/size under Loot Roll).
-- E.PostAlertMove (Blizzard/AlertFrame.lua) decides: perks (Trading Post) -> up, else
-- `AlertFrameMover center Y < UIParent top * 0.5` -> up, else down, and writes the result
-- into FILE-LOCAL upvalues (POSITION/POINT/X_OFFSET/Y_OFFSET/BASE_YOFFSET). Those are
-- unreachable, and E.PostAlertMove itself is captured BY VALUE (mover postdrag,
-- BL:SecureHook(AlertFrame, "UpdateAnchors", E.PostAlertMove), the Perks hooks), so
-- replacing E.PostAlertMove does nothing. What IS replaceable is every CONSUMER of those
-- locals, all looked up on the BL/M tables at call time:
--   BL:GetAlertAnchors()                    -> also feeds M:PositionGroupLootContainer/
--                                              UpdateGroupLootContainer (the loot rolls)
--   BL.AdjustQueuedAnchors / AdjustAnchors / AdjustAnchorsNonAlert -> copied onto each
--                                              Blizzard alert subsystem by value by
--                                              BL:AdjustSubSystemPosition
-- Modules/AlertFrameDirection.lua swaps those four fields and re-runs
-- BL:AdjustSubSystemPosition over AlertFrame.alertFrameSubSystems (subsystems added later
-- read the BL fields at call time and pick ours up on their own). Every replacement is
-- derived from ElvUI's OWN return values - when ElvUI's chosen position differs from the
-- forced one it flips position/point and negates yOffset - so ElvUI's spacing (+/-5), its
-- Trading Post special case (passed through untouched when `perks` is set) and its
-- roll-bar anchor logic (M:UpdateLootRollAnchors, re-run for the flipped position) are
-- never duplicated. With the option on Automatic every replacement delegates to the
-- original on its first line, and nothing is installed until a direction is forced.
--
-- The three Adjust* bodies ARE copies of ElvUI's (a few lines each, over Blizzard's alert
-- subsystem API: alertFramePool:EnumerateActive / alertFrame / anchorFrame). If ElvUI
-- reshuffles any of the names Install() checks it prints one red line and leaves the option
-- inert instead of half-installing.
--
-- Label: ElvUI sets "<mover> (Grow Up|Down)" through AlertFrameMover:SetFormattedText on
-- every PostAlertMove; a hooksecurefunc on that method re-labels it "(Grow Up - Forced)" and
-- doubles as the point where our cached direction (`state`) is refreshed, since that is
-- exactly when ElvUI recomputes its own. Same ordering ElvUI has: a layout pass uses the
-- direction from the PREVIOUS PostAlertMove; changing the option calls
-- AlertFrame:UpdateAnchors() + M:PositionGroupLootContainer() so it takes effect at once.
--
-- NOT YET LIVE-CONFIRMED. Test with ElvUI's own alert tests (see the comment block at the
-- bottom of AlertFrame.lua, e.g. /run MoneyWonAlertSystem:AddAlert(81500)) with the mover
-- both above and below the screen middle, and a loot roll if lootRoll is enabled.
```

### LootCouncil (new 2026-12-17)

**Purpose:** a personal loot council client: answer for your loot, and see answers and vote when on
the council, and lead a session yourself. RCLootCouncil 3.26.3 and SimpleLootCouncil 1.4.11.
Neither addon needs to be installed. Plan, wire formats and phases: `docs/loot-council-plan.md`.

```lua
-- Files: LootCouncilCore.lua (settings, session model, gear/auto-pass, restrictions, lead side:
-- loot list / award / trade help, loot history, version log, options), LootCouncilRCLC.lua (RCLC
-- adapter + RCLCs sync), LootCouncilSLC.lua (SLC adapter, own framing over C_EncodingUtil CBOR +
-- Deflate), LootCouncilExtras.lua (the options past the basics: button sets per item group, whisper
-- answers, award reasons, auto award, award later, rolls, usage prompt, history export/prune,
-- attendance, and LC.LayoutOptions), LootCouncilWindow.lua (My Loot / Council / Lead / History panes).
-- An adapter implements GetButtons/GetResponseInfo/Respond/Vote/IsCouncil/CanVote/VoteRules/
-- Timeout/Lead/IsPlayerLead/IsNewer and, to lead, StartLeadSession/Award/EndLeadSession.
-- Lead settings use RCLC profile key names on purpose (settings sync maps 1:1). History lives in
-- E.global.ValuTools.lootCouncil.history in RCLC lootDB shape; the trade queue next to it.
-- SimpleLootCouncil is All Rights Reserved: formats only, never its code.
-- The lead never passes group loot (both adapters check); the core rolls Need for it.
-- Option parity with both addons (what is done, what is left): docs/loot-council-plan.md "Option parity".
-- Options layout: LC.LayoutOptions turns each header into a boxed inline group and each numbered
-- button / reason into its own box, every option full width (user: alignment broke with panel width).
-- Libs/AceSerializer-3.0 and Libs/LibDeflate are embedded (ElvUI ships AceComm only); both are
-- excluded from luacheck/stylua.
--
-- Rules that matter:
--   * Off when RCLootCouncil / SimpleLootCouncil / EllesmereUISimpleLootCouncil is loaded (the lead
--     would get two answers).
--   * The lead's mldb carries ONLY values that differ from RCLC's defaults, so DEFAULT_BUTTONS /
--     DEFAULT_RESPONSES in LootCouncilRCLC.lua must match the targeted RCLC version's Defaults.lua.
--   * Version replies claim RC.targetVersion so the lead sees us up to date; any newer version seen
--     on RCLCv prints one warning per session (Options > Loot Council > Versions lists them).
--   * Raiders auto-pass Blizzard group loot rolls when the lead's mldb.autoGroupLoot and handleLoot are
--     on (RCLC Utils/GroupLoot.lua does the same; without it a raider can win items meant for the lead).
--   * Messages wait in a queue during encounter / challenge mode restrictions (bits 0x6 of
--     ADDON_RESTRICTION_STATE_CHANGED, like RCLC).
--   * The window is NOT in UISpecialFrames (secure CloseSpecialWindows reads it, see VendorQuickBuy).
--   * SLC extras (sweep, tradeable, start requests, shared bags, history, coins, attendance pull,
--     config_offer, run snapshots / restore) are listed with their formats in the plan doc,
--     "SimpleLootCouncil extras". The Test Window's adapter is isTest: awards are shown, never sent.
-- NOT YET LIVE-TESTED: needs a lead or raiders running RCLC / SLC (a friend, or a second account).
-- The options' Test Window only checks the UI, it sends nothing.
```

### DamageMeter (new 2026-12-18)

**Purpose:** a Details-style meter window (to replace Details) over Blizzard's own `C_DamageMeter` data.
Idea from LuckyoneUI's DamageMeter module (`D:\blizzard\World of Warcraft\addons_dev\LuckyoneUI`), own code.

```lua
-- Modules/DamageMeter.lua, one window, mover VTDamageMeterMover, options tab "Damage Meter".
-- Data: GetCombatSessionFromType(sessionType, meterType) / FromID(sessionID, ...), sorted by Blizzard.
-- 11 views (Enum.DamageMeterType). There is NO overhealing view in Blizzard's data.
-- Secrets: in combat totalAmount / amountPerSecond / maxAmount (and often name, specIconID always)
-- are secret. They only go to C sinks: StatusBar SetValue, AbbreviateNumbers, Ambiguate,
-- SetText/SetFormattedText. Percent and the hover spell breakdown run only when issecretvalue says
-- plain. specIconID is only tested with `~= nil`. classFilename / isLocalPlayer are NeverSecret.
-- Numbers: AbbreviateNumbers with ElvUI's E.Abbreviate.short.config plus one extra rule below 1000
-- (whole numbers) - the extra breakpoint's semantics are assumed from ElvUI's own table, not seen live.
-- Header/footer datatexts are real ElvUI panels: DT:RegisterPanel + panel.db + DT:UpdatePanelInfo;
-- the slot assignments live in E.db.datatexts.panels.VT_DamageMeterHeader/Footer (P defaults added),
-- so ElvUI > DataTexts > Panels lists them too. `enable` there is driven by our slot count.
-- "Hide Blizzard's Meter" sets damageMeterEnabled / damageMeterResetOnNewInstance to 0 and restores
-- only what it turned off (blizzardWasOn flags). GroupKicks proved the data flows with the CVar at 0.
-- Auto reset: own NONE/ASK/AUTO on a new party/raid/scenario instance ID (GetInstanceInfo on PEW only).
-- Header/footer are separated from the bars by a 1px line in E.media.bordercolor (no gap).
-- Footer "Addon Compartment" (LEFT/RIGHT) is OUR button + menu built from
-- AddonCompartmentFrame.registeredAddons (same fields Blizzard's mixin uses); Blizzard's button is untouched.
-- Icons: DamageMeter / DMAddons in tools/generate-icons.js. Header buttons (reset/segments/settings) were
-- removed 2026-12-19 (user request): right-click the header for Reset Data + Segments; left-click the title opens
-- the type picker. Settings: /vt or /ec.
-- Breakdown tooltip lines are named like Blizzard's DamageMeterSpellEntryMixin:GetNameText: spell, or
-- "Spell (Pet)" (creatureName), "Spell (Unit)" / the unit alone (combatSpellDetails.unitName). Enemy
-- Damage Taken lines are per attacker with no spell - reading only the spell name gave "Unknown".
-- No damage-school coloring: neither the meter data nor C_Spell exposes a spell's school.
-- Header title: "[time] Title #id". Time = GetSessionDurationSeconds(sessionType) for Current/Overall,
-- the GetAvailableCombatSessions entry for a numbered fight (Blizzard's meter uses the same); left out
-- when nil/secret. A 1s ticker runs only in combat. The title collapses when empty; UpdateTitle owns
-- the header datatext anchors.
-- Death rows: tooltip from C_DeathRecap.GetRecapEvents (newest first, index 1 = killing blow). Left-click
-- PRINTS C_DeathRecap.GetRecapLink instead of calling OpenDeathRecapUI: opening the recap frame from
-- addon code would taint its data (same lesson as LootRollHistory).
-- Meter type picker (2026-12-19, user request, Details-style): right-click on the bars/window shows every type
-- in two columns over the bars area (Damage | Healing + Actions, CATEGORIES); left-click picks, right-click closes.
-- Left-click on the header title opens it too (TypeMenu dropdown removed). Re-laid out only when size or type changes.
-- Header/footer each have dtFontSize + dtColor (old shared dtFontSize migrated once). dtColor only
-- colors the datatext label; values use ElvUI's global Value Color. A post-hook on DT.UpdatePanelInfo
-- re-applies the color after ElvUI's own panel refreshes.
-- NOT YET LIVE-TESTED.
```

### MythicPlusTimer (new 2026-12-19)

**Purpose:** a compact M+ timer to replace the MPlusTimer addon, without its history/comparison parts.

```lua
-- Modules/MythicPlusTimer.lua, mover VTMythicPlusTimerMover, options tab "Mythic+ Timer", debug key mplusTimer.
-- Shows: +level and dungeon, affix icons, deaths (-time lost, tooltip), timer colored by the chest you are on
-- pace for (+3 <= 60% of the limit, +2 <= 80%), a bar with ticks at 60/80%, time left for +3/+2, one line per
-- boss (green + kill time once dead) and the enemy forces bar (green + time when done). On completion the timer
-- shows GetChallengeCompletionInfo().time (ms) and +N / Depleted.
-- Data (Blizzard API docs + ScenarioObjectiveTracker, live branch): GetWorldElapsedTimers/GetWorldElapsedTime
-- (type Enum.WorldElapsedTimerTypes.ChallengeMode), C_ChallengeMode.GetActiveChallengeMapID/GetMapUIInfo/
-- GetActiveKeystoneInfo/GetDeathCount, C_ScenarioInfo.GetCriteriaInfo. None secret: the scenario calls only
-- restrict secret ARGUMENTS from tainted callers. criteria.elapsed = seconds since it was completed, so kill
-- time = timer now - elapsed (survives /reload). Forces: quantityString = raw count + "%", totalQuantity = total.
-- MPlusTimer is All Rights Reserved: only looked at for which elements it shows, no code taken.
-- "Hide Blizzard's Tracker" = ObjectiveTrackerFrame:SetAlpha(0) while a key runs, never Hide() (container
-- framework, see the BlizzardTweaks WQ popup history); its quest item buttons stay clickable.
-- Fonts/backdrop are only re-applied when settings change (restyle flag); the 0.25s ticker only sets text/values.
-- Layout (2026-12-19, user request): the frame is a vertical stack of blocks (BLOCKS: header, timer, deaths,
-- bar, bosses, forces), each a Blocks.<key>(snap, y, inner, lineH, rowH) returning ONLY its own height; Render
-- puts db.blockGap between any two blocks that drew something and db.padding (the PAD upvalue) around them, so
-- the spacing is the same whatever the order (it was not: blocks used to add their own 2-3px). Deaths is its own
-- block (always shown, 0 too, so nothing jumps on the first death); BlockOrder inserts a block missing from an
-- old save right after its predecessor in BLOCKS. Order lives in db.order (BlockOrder() repairs old/partial
-- saves, e.g. the dropped "chests" block). Layout tab: one inline group per block, ordered by a function (its
-- current position), with a Show toggle (show<Block>) and up/down arrows (ElvUI's ArrowUp, the down one flipped
-- with imageCoords) that swap neighbours and NotifyChange("ElvUI").
-- Texts tab = where each text sits, independently: title + affix side, timer + deaths, boss name (L/C/R) + kill
-- time (own column left/right, or INLINE "name [time]" / "[time] name"), forces text. A text on the same side as
-- a neighbour (affixes, boss time column) is pushed past it; centered ones are narrowed on both sides.
-- FontString gotcha (reported live: texts lagged / timer and forces text never moved): a changed SetJustifyH is
-- not drawn until the text changes, and in Preview (or for the forces text) it never does. Justify()/SetText()
-- mark the string stale and re-set it via SetText(""). Text/layout options call Render() only (no restyle).
-- Edges (reported live: boss texts 1-2px inside the bars' edges): ElvUI's CreateBackdrop draws the border
-- OUTSIDE the bar (SetOutside by E:Scale(E.Border)). PlaceBar() insets bars (and affix icons) by that border so
-- its outer edge is the content edge, and counts it in the block height. Block heights use the measured text
-- height (TextH = GetStringHeight), not the font size. Width changes also re-set the text (same redraw gotcha).
-- Chest timers belong to the bar block: INSIDE = each right-aligned just before its tick (+1 before the bar end,
-- bar grows to the text height); BELOW / ABOVE = a row under / over the bar, +3 and +2 centered on their ticks,
-- +1 right-aligned at the end. Modes All / Only Relevant, labels and +1 optional. Tick color: colors.tick.
-- Layering: a FontString draws at its parent's frame level, and the bars are child frames, so texts parented to
-- `frame` were BEHIND the bars (reported: Inside chest timers under the fill). Chest texts now live on
-- frame.textLayer (frame level + 10).
-- Current pull (showPull/pullText, colors.pull with alpha): in combat, every hostile nameplate with
-- UnitAffectingCombat is summed through C_ScenarioInfo.GetUnitCriteriaProgressValues(unit) (actualValue = raw
-- count; the value Blizzard's unit tooltip shows in a key). Docs flag it SecretWhenUnitIdentityRestricted, but
-- BigWigs (Tools/Keystones.lua) reads it in keys with nil checks only, so it is assumed plain there; a secret value
-- is skipped and reported once under Debug Mode. Drawn as a texture (ARTWORK 7) anchored to the fill's right edge,
-- width capped at what is left to 100%. Only nameplate-range units count; mobs fighting someone else count too.
-- FIRST LIVE TEST: overlay never showed, no error (a secret value or a secret UnitAffectingCombat on the enemy were
-- both skipped silently). Now: secret values are drawn as chained StatusBars (SetValue(secret), each anchored to the
-- previous fill, clipped by forces.clip) with no text; the forces text moved to textLayer so those bars can't cover
-- it. The first pull of each key prints its counts (plates / readable / hidden values / no value / hidden combat
-- state / not in combat): unconditionally when nothing was usable, else under Debug Mode.
-- CONFIRMED live (2026-12-19): in a key the values ARE secret ("0 readable, 2 hidden values"); combat state is
-- plain; the chained bars show. A per-mob list in the text ("(+1.20% +0.82%)") was tried and dropped as too long.
-- EllesmereUIMythicTimer (D:\blizzard\World of Warcraft\addons_dev\EUI) draws the same chained bars with NO text
-- ("the pull total is never computed in Lua"), and notes that on 12.2 SetValue only takes TAGGED secrets and these
-- are untagged, so the hidden segments may stop drawing on 12.2 - recheck then.
-- Reading the segments' fill widths back (GetStatusBarTexture():GetWidth()) was tried: CONFIRMED SECRET live too.
-- No pull number is reachable in a key (values, widths and unit identity all hidden), so the pull TEXT and its
-- pullText option were removed (user: "keep overlay only for now"). Only the overlay remains.
-- Boss names: the criteria description is "<Boss> Defeated" (localized, shown before the kill too); BossName()
-- strips the suffix for en/fr/de/es/pt/it clients, other locales keep the full text.
-- NOT YET LIVE-TESTED. The Preview toggle shows sample data for placing it.
```

### Lockouts (new 2026-12-19)

**Purpose:** the parts of SavedInstances the user wants: one column per character, rows for keystone, Great
Vault (raid / dungeons / world) and every instance at least one shown character is saved to.

```lua
-- Modules/Lockouts.lua, window VT_LockoutsWindow (draggable, position in E.global), /vt saved (also /vt lockouts,
-- /vt si), datatext "ValuTools Lockouts" (registered at file load). Debug key lockouts.
-- Storage: E.global.ValuTools.lockouts.chars["Name-Realm"], scanned by each character itself (login, BOSS_KILL,
-- ENCOUNTER_END, UPDATE_INSTANCE_INFO, WEEKLY_REWARDS_UPDATE, BAG_UPDATE_DELAYED...). .display[key] = SHOW (column
-- when it has data) | HIDE | ALWAYS (column even empty), set per character in the Characters options tab.
-- Instance cells: raids "8/8H 4/8M" (L/N/H/M by difficulty ID), dungeons only the Mythic (23) lockout; hover lists
-- bosses green (killed) / red. GetSavedInstanceInfo (14 returns) + GetSavedInstanceEncounterInfo (pcall'd; still
-- on warcraft.wiki for 12.x, but no installed addon uses it - if it is gone, cells keep the counts and the
-- tooltip loses the boss names).
-- Week handling: weekEnd = now + GetSecondsUntilWeeklyReset at scan. Past it, key and vault progress are last
-- week's and not shown; a vault with unlocked slots then marks the character "rewards waiting" (lockbox icon).
-- Vault slot labels follow Blizzard_WeeklyRewards SetProgressText (raid difficulty, H / +level via
-- GetDifficultyIDForActivityTier, world tier).
-- Not in UISpecialFrames (secure CloseSpecialWindows), so Escape does not close it.
-- NOT YET LIVE-TESTED.
```

### Tab icons (redrawn 2026-12-17)

Every module tab icon is a 32x32 TGA drawn by `tools/generate-icons.js` (`node tools/generate-icons.js
Media/Icons`): one colored shape, 2px white outline, white details, a different color and picture per
module (user request: the old mix of white glyphs and colored icons looked messy). Interrupt.tga and
LootCouncil.tga use the same style. A new module gets a new shape in that script, not a reused file.

### GroupFinderCounts (new 2026-12-13)

**Purpose:** Misc > QoL > "Group Finder" - keep the tank/healer/damage numbers of your own listing right.

```lua
-- User report: LFGList.lua:1796 "compare a secret number" / :1741 "boolean test on 'censored'", both
-- "tainted by 'TalentTreeTweaks'", plus role counts not updating (or very slowly) while recruiting a raid.
-- NOT a TalentTreeTweaks bug as such: it has no group finder code, and BugGrabber holds the same errors
-- attributed to ElvUI, ElvUI_WindTools and Details. C_LFGList.GetActiveEntryInfo is
-- SecretInChatMessagingLockdown, so any tainted run of LFGListApplicationViewer_UpdateInfo throws there.
-- LIKELY taint route (not proven): an addon opens/closes a panel through ShowUIPanel, Blizzard's
-- FramePositionDelegate stores tainted left/center/right fields, and the next PVEFrame open reads them,
-- so LFGListFrame.activePanel ends up tainted too and later events run tainted. Not fixable from here.
--
-- Link to the counts (read from source): LFGListApplicationViewer_OnShow calls UpdateInfo BEFORE
-- UpdateGroupData, so the throw skips the counts on every open. On GROUP_ROSTER_UPDATE the counts come
-- first, so that path should be fine: if they are still late with this module on, look at late roles.
--
-- The module is a child frame of ApplicationViewer that calls GetGroupMemberCountsForDisplay (plain) and
-- SetText on RoleCount's three texts, on show / roster / roles, and once more 1s later. No hook, no
-- wrapper, no field written on Blizzard's tables (see the GameTooltip widget-set lesson in AddonTweaks).
-- The errors themselves still show. Dungeon listings (one icon per player) are not covered.
-- NOT YET LIVE-CONFIRMED.
```

### VendorQuickBuy (new 2026-10-18)

**Purpose:** Misc > QoL > "Vendor Quick Buy" - hold a modifier and click a vendor item to buy it with
no confirmation popup, or hold a second one to pick a quantity in a small window and buy that many
with one click, including more than one stack. The overlays are fully invisible by request (a tint
over every item while the key was held was tried and removed) - do not add visual feedback back.

```lua
-- User request: right-click buying items that carry a confirm popup is two clicks per item, and
-- Blizzard's shift-click stack split is capped at one stack per confirmation.
--
-- Blizzard facts (MerchantFrame.lua / GameDialogDefs.lua, Gethe/wow-ui-source `live`):
--   * CONFIRM_PURCHASE_TOKEN_ITEM, CONFIRM_PURCHASE_NONREFUNDABLE_ITEM, CONFIRM_HIGH_COST_ITEM
--     (and CONFIRM_PURCHASE_ITEM_DELAYED) all do ONE thing on Yes:
--       BuyMerchantItem(MerchantFrame.itemIndex, MerchantFrame.count)
--     The confirmation is purely client UI; BuyMerchantItem is not protected.
--   * The item button XML OnClick sends ANY click with IsModifiedClick() true (Shift link/split,
--     Ctrl dress-up, ...) to MerchantItemButton_OnModifiedClick instead of OnClick, so a
--     post-hook on MerchantFrame_ConfirmExtendedItemCost would silently never fire for most
--     modifiers. Do not rebuild this as hooks on Blizzard's click/confirm functions.
--
-- Design: nothing in Blizzard's click path or StaticPopup system is hooked, wrapped or touched
-- (that is what caused every taint saga above). While a configured modifier is held
-- (MODIFIER_STATE_CHANGED, only acted on while a merchant is open) a transparent Button is shown
-- as a CHILD of each MerchantItem<N>ItemButton, SetAllPoints'd, with SetPropagateMouseMotion(true)
-- so Blizzard's own hover tooltip keeps working while the overlay swallows the click. The click
-- calls BuyMerchantItem itself (quick: BuyMerchantItem(index) = one purchase unit of stackCount
-- items, same as Blizzard's right-click; quantity: our own window -> StartJob).
-- Modifier specs are "NONE" | "ALT" | "CTRL" | "SHIFT" | "CTRL-ALT" | ... ; when both specs are
-- down the one with more keys wins (default quick = ALT, quantity = CTRL-ALT, so Shift-link and
-- Ctrl-dress-up are untouched).
--
-- StartJob: BuyMerchantItem takes at most one max stack per call (GetMerchantItemMaxStack,
-- rounded down to a multiple of info.stackCount), so N items run as a C_Timer.NewTicker(0.15)
-- loop. Before every step the job checks GetMerchantItemLink(index) is still the item it started
-- with (limited-stock items reshuffle the list when they sell out) and that the merchant is open.
-- The affordable cap is computed ONCE up front (money / info.price, item costs via
-- VT.API.GetItemCount, currency costs via C_CurrencyInfo.GetCurrencyInfoFromLink(link).quantity,
-- numAvailable) - not per tick, because the server's money/item update lags the next tick.
-- Quantities are in ITEMS and multiples of info.stackCount, like Blizzard's split frame.
-- Items whose single cost is a limited-currency ITEM (C_Item.GetLimitedCurrencyItemInfo) are NOT
-- bypassed: Blizzard gives those a 5s accept delay on purpose; the click prints a hint instead.
--
-- Escape closes the quantity window only via the focused EditBox's OnEscapePressed: it is
-- deliberately NOT added to UISpecialFrames (that table is read by secure CloseSpecialWindows).
--
-- NOT YET LIVE-CONFIRMED. Three things only a client can answer:
--   1. SetPropagateMouseMotion(true) on a child Button really forwards OnEnter to the item button
--      (if not: the click still works, only the hover tooltip is missing while the modifier is held).
--   2. BuyMerchantItem repeated at 0.15s intervals is accepted without a hardware event each time
--      (it is not protected; BuyEmAll-style addons loop it from timers).
--   3. info.numAvailable is "remaining purchases" (assumed) rather than remaining items; only
--      matters for limited-stock items sold in bundles.
-- Debug Mode + "Vendor Quick Buy" prints every BuyMerchantItem call it makes.
```

### GroupKicks (new 2026-11-02)

**Purpose:** a list of the group's interrupts - one row per member (icon greyed with a timer while the
kick is down, class-colored name on the left/right), working with ONLY ValuTools installed. Slim port of
the idea in EllesmereUI's Mythic Timer kick engine (`EUI_MythicTimer_KickEngine.lua` / `_KickBars.lua`,
reference copy in `D:\WoW_addons_dev_references`): no nameplate markers, no arena, no addon comms.
Files: `Modules/GroupKicksData.lua` (pure data: `VT.KickData` - interrupt spell table, cooldown
modifiers, `KickSpell(class, spec, role, talents, pet)`, `Cooldown(spell, spec, talents)`) and
`Modules/GroupKicks.lua`. Options tab "Group Kicks"; mover `VTGroupKicksMover`; Debug Mode key `groupKicks`.
"Show Player Interrupt" (default OFF) lists your own kick, driven by your own UNIT_SPELLCAST_SUCCEEDED.

```lua
-- WHY NO COMMS NEEDED: in instanced content no cast, aura or combat log line names who kicked, and
-- other members' casts never reach the client. Blizzard's damage meter does see it:
--   C_DamageMeter.GetCombatSessionSourceFromType(Enum.DamageMeterSessionType.Current,
--       Enum.DamageMeterType.Interrupts, guid) -> { combatSpells = { ... }, totalAmount }
--   * a source exists only AFTER that member interrupted something, and combatSpells (the enemy spells
--     they kicked) is a plain-length list -> "source appeared" / "list grew" = a SURE kick;
--   * totalAmount (the count) is SECRET in combat. It can still be handed to native sinks.
--   Event: DAMAGE_METER_COMBAT_SESSION_UPDATED(type, sessionID), filtered on type == Interrupts;
--   DAMAGE_METER_RESET and PLAYER_REGEN_DISABLED re-baseline (Rebase).
--   A warlock's demon kick is credited to the PET's GUID source (SourceGUID).
--
-- GATE TRICK ("candidate" kicks whose list length did not move, count unknown to Lua): per candidate a
-- hidden StatusBar (alpha 0) gets SetMinMaxValues(0, countAfter) / SetValue(countBefore) - secret values
-- are allowed into StatusBar sinks. Its fill is whole when the count did not change. A clip Frame
-- (SetClipsChildren) is anchored TOPLEFT/BOTTOMLEFT to the fill's TOPRIGHT/BOTTOMRIGHT and
-- TOPRIGHT/BOTTOMRIGHT to the gate bar, and the gate is 100 x (icon+4) wide with its right edge 2px past
-- the icon -> the clip is EMPTY when the count is unchanged and covers the whole icon when it rose.
-- The greyed icon, swipe and timer live INSIDE the clip, so Lua never learns who kicked and never
-- compares or reads a secret number. Do not "simplify" by reading totalAmount in Lua: it throws.
-- Cap: MAX_LAYERS (12) layers per member, oldest dropped (a non-kicking member gets an invisible
-- candidate layer on every Interrupts update).
--
-- The CVar damageMeterEnabled is deliberately NOT touched: it only gates Blizzard's own meter WINDOW
-- (DamageMeter.lua ShouldBeShown); the data API is gated by C_DamageMeter.IsDamageMeterAvailable()
-- (CheckAvailable prints its failureReason once, unconditionally, if false). EllesmereUI and Details read
-- the data with the CVar at 0; LuckyoneUI flips the CVar with its own meter. If the list never reacts
-- on a live client with the CVar at 0, try SetCVar("damageMeterEnabled", 1) FIRST (Debug Mode prints the
-- CVar value on activation) before suspecting the gate - and then hide Blizzard's window without hooking it.
--
-- COOLDOWNS ARE A MODEL, not a measurement: base cooldown + the cooldown modifiers in MODS (talents read
-- by inspect, Restoration Shaman passive), "landed" modifiers (Coldthirst, Light of the Sun) applied
-- because every kick seen from others interrupted something. A kick that stops nothing is NOT seen for
-- others (no source/list change). Healers have no kick except Restoration Shaman (spec assumed from the
-- HEALER role). Unknown spec -> the class's `main` interrupt only. Spec/talents come from
-- NotifyInspect/INSPECT_READY/C_Traits one member at a time, ONLY out of combat, not while a key runs
-- (KeyRunning) and not while an inspect window is open (InspectWindowUp), 3 tries per member.
-- GetInstanceInfo is cached (client crash history, see BuffReminders) and re-read only on
-- PLAYER_ENTERING_WORLD / ZONE_CHANGED_NEW_AREA / PLAYER_DIFFICULTY_CHANGED.
--
-- Runs only in 5-man instances (Show In: Mythic+ only / Mythic and Mythic+ (default) / all dungeons).
-- Activation (RegisterEvent) is deferred out of combat (pendingEvaluate -> PLAYER_REGEN_ENABLED).
-- Known residual risks: a stale-high baseline after a delayed session restart with equal list lengths
-- misses one gated kick; the meter's Current session semantics at combat start were read from source,
-- not observed.
--
-- PARTIALLY LIVE-CONFIRMED (2026-11-03, random-group dungeon, damageMeterEnabled=0): the module
-- activates, the Interrupts session events fire with the CVar at 0 (no "unavailable" message), and the
-- gated path draws a grey icon + timer when a kick happens - "at least one icon went grey and the kick was
-- done" every time. NOT verified: that it is always the RIGHT member, and the absence of false positives.
-- No "kicked (sure)" line had appeared in that run (the debug trace now prints `list a->b` sizes and a
-- `skipped (reason)` line to show whether the plain lists ever change). Still to check: (1) a member who
-- did NOT kick never lights (cheap test: kick something yourself with "Show Player Interrupt" off - no row
-- may go grey), (2) a "sure" kick draws on the right member, (3) Toggle Preview lays rows out and the
-- mover works in /moveui.
--
-- FALSE POSITIVES REPORTED (2026-11-10, live): one kick put EVERY listed interrupt on cooldown, i.e. the
-- gate opened for members who did not kick. Cause NOT confirmed. The first-run log fits this hypothesis:
-- candidate lines printed for all three members from the very first event and no "sure" line ever did,
-- so the meter probably returns an entry (count 0) even for members who never kicked, and my earlier
-- assumption "a source exists only after the first kick" was wrong. A zero count feeds
-- SetMinMaxValues(0, 0) - min == max, a degenerate bar whose fill can collapse to empty - which would open
-- the clip for every such member. Mitigation shipped: the gate's minimum is -1 (fraction (b+1)/(a+1), 1
-- whenever b == a, still well under the icon span for counts up to ~98).
-- ALSO added: when both counts are PLAIN numbers (not secret) the comparison is done in Lua
-- ("kicked (exact)", exact attribution, no gate), and the debug line prints `amount a->b` for plain counts.
-- If a plain-amount trace shows counts moving while list sizes (`list a->b`) never do, combatSpells is not a
-- usable "sure" signal and the "sure" path can be dropped.
-- Re-test: pull with a group, one member kicks once - only that member's icon may go grey. If everyone
-- still does, the next suspect is the clip/fill anchoring itself (a fill with a secret-derived size), not
-- the zero count.
--
-- MOVER / SIZE FIX (2026-12-13, user report: "the mover does not align correctly with the rest of elvui
-- movers"): (1) the container was created 180x100 and only got its real size in Layout, and ElvUI's mover
-- follows SetSize only out of combat (Movers.lua SizeChanged) - Layout now runs before E:CreateMover and
-- SyncMoverSize retries on PLAYER_REGEN_ENABLED (same bug class as BuffReminders' 2026-12-11 entry);
-- (2) the container's origin point was LEFT, which ElvUI reuses to pin it to the mover, so a height mismatch
-- shifted the list by half the difference - now TOPLEFT; (3) icon + gap + name width were E:Scale'd one by
-- one, up to 2px narrower than an ElvUI frame of the same total width - now scaled once as a sum, the name
-- takes the remainder. The mover box is the full row width x 4 rows (5 with Show Player Interrupt), so it
-- includes the reserved Name Width. Size sliders step by 0.1; sizes still snap to whole pixels.
-- CONFIRMED live by the user (2026-12-13): the mover lines up. Kick attribution and cooldowns still untested.
--
-- NAME LENGTH (2026-12-13): nameChars 0 = full name cut at Name Width, 5/10 = E:ShortenString like the name
-- tags. No 15/20: player names are 12 characters at most.
--
-- ACCEPTED LIMIT (2026-11-10): a kick that interrupts nothing is never seen for another member. The clearest
-- case is the Balance druid's Solar Beam (78675), a ground silence that is cast whether or not anything is
-- casting: it only moves the meter's Interrupts count when it actually stops a cast, so a "dry" Solar Beam
-- leaves that druid's row showing the kick as ready. There is no other channel: another member's casts do not
-- reach the client on a dungeon map (EllesmereUI's author hit the same wall, field 2026-10-21: an unfiltered
-- UNIT_SPELLCAST_SUCCEEDED listener heard none; its engine registers the player's and pet's casts only).
-- CONFIRMED against Blizzard's own API docs (Blizzard_APIDocumentationGenerated/UnitDocumentation.lua, `live`):
-- UNIT_SPELLCAST_SUCCEEDED/START/... carry SecretWhenUnitSpellCastRestricted, defined in
-- SecretPredicatesDocumentation.lua as "secret values if the unit being queried for cast information is not
-- the player or their pet. Individual spells may be flagged as never or always secret, which takes priority".
-- So a party member's spellID and castGUID are secret by rule, on any map. The only theoretical opening is a
-- per-spell "never secret" flag, which Blizzard's Lua cannot list but the client can answer:
-- /run print(C_Secrets.GetSpellCastSecrecy(78675), C_Secrets.ShouldUnitSpellCastBeSecret("party1", 78675))
-- (expected: secret; only a "never" result would reopen this). Also, another member's
-- cooldowns cannot be read, and Solar Beam has no cast bar. Do not re-investigate cast events for this. The
-- only workable idea left, NOT built because the user chose to accept the limit, is a manual mark: left-click
-- a member's icon to start their kick timer by hand, right-click to clear it.
```

### ReleaseGuard

**Purpose:** while dead near a boss, disable the Release Spirit button and require
holding Ctrl for a couple seconds (with a countdown on the button itself) to actually
release - guards against a misclick forfeiting a pending battle rez.

```lua
-- Ported 2026-08-26 from a reference addon (DoNotRelease) the user tried but didn't
-- want to install standalone - re-scoped TWICE after feedback on the first two
-- versions:
--   1. Only relevant around a BOSS (ENCOUNTER_START/END + a 60s grace window after),
--      not any death anywhere in a dungeon/raid - trash deaths don't warrant this
--      friction, nobody's saving a battle rez for trash.
--   2. Hold-CTRL-for-holdSeconds (default 2) to confirm, with a live countdown drawn
--      directly on Blizzard's own release button, instead of a Shift+Click backstop.
--   3. NO full-screen warning text at all ("DO NOT RELEASE" etc. in the middle of the
--      screen) - removed entirely per explicit feedback. The disabled button plus its
--      own cooldown-swipe + countdown number IS the guard now; state info (a pending
--      rez offer, or one incoming) moved to the button's hover tooltip instead, since
--      that's information you only need if you go looking for it.
--   4. The on-button countdown text (font/size/outline/color) and the hold modifier
--      itself (Ctrl/Shift/Alt) are both user-configurable - see options below.
--
-- A separate, standalone reference addon (DoNotRelease) was found ACTUALLY INSTALLED
-- and enabled in the live AddOns folder (not just sitting in Downloads, as assumed
-- when this was first ported) - it was the real source of a "DO NOT RELEASE" message
-- the user kept seeing even after this module's own overlay text was removed, since
-- it's a fully separate addon with its own text, untouched by anything in
-- ReleaseGuard.lua. Deleted outright (2026-08-27) once confirmed via grep of its own
-- source that it was the actual origin.
--
-- CONDITION IS DELIBERATELY COMBAT-AGNOSTIC within its boss window: a rez can be
-- offered or incoming whether or not combat is still technically active (e.g. right
-- after a kill), and RepopMe() (Release Spirit) is NOT a protected action, so the
-- whole guard stays in the insecure environment and needs no secure-frame handling
-- either way.
--
-- Mechanism: finds the live release button off whichever StaticPopup is showing
-- (matched by button text containing "release" + "spirit"/"corpse", with a
-- RELEASE_SPIRIT global-string fast path first), hard-:Disable()'s it, and parents an
-- invisible overlay Button (with a child Cooldown widget + countdown FontString) to
-- cover it exactly. Holding Ctrl (MODIFIER_STATE_CHANGED + a 0.25s ticker fallback so
-- a key already held when the overlay appears is still caught) starts a
-- SetCooldown(start, holdSeconds) swipe and a live ".Xs" countdown text; releasing
-- Ctrl early cancels it (SetCooldown(0,0), hide text); reaching 0 calls RepopMe()
-- directly. Hovering the overlay shows a tooltip with the hold instructions plus,
-- when relevant, "A resurrection is being offered - accept that instead!" (green) or
-- "A resurrection is incoming - releasing now would waste it!" (gold) -
-- HasPendingRezOffer()/RezIsIncoming() are only ever read for this tooltip now, not
-- for any on-screen text.
--
-- A 0.25s ticker (only runs while actually dead in a group) catches state changes
-- that fire no event - a rez offer being declined or timing out, and the boss grace
-- window expiring on its own.
--
-- Modifier + text customization (added 2026-08-27, user request): db.modifier
-- ("CTRL"/"SHIFT"/"ALT") picks which key IsGuardModifierDown() polls, via a
-- MODIFIER_CHECKS lookup table rather than a hardcoded IsControlKeyDown() call -
-- MODIFIER_STATE_CHANGED already fires for any modifier, so no event-registration
-- change was needed, just what the poll checks. Changing the modifier mid-hold
-- cancels any in-progress hold (CancelHold() in the option's set()) rather than
-- letting a hold started against the old modifier carry over. The countdown
-- FontString's font/size/outline/color are all read from the profile via
-- ApplyHoldTextFont(), called once at creation and again from every relevant
-- option's set() - font lookup follows this addon's own established LSM pattern
-- (dialogControl="LSM30_Font", dynamic values=function() ... lsm:HashTable("font")
-- end matching GlobalStyle.lua's fontName option, never a static snapshot or
-- lsm:List) with a guard for the empty-string "no override" default (empty string
-- is truthy in Lua - `db.font and lsm:Fetch(...)` alone would call Fetch("") on
-- the default; needs an explicit `db.font ~= ""` check too).
```

#### BUG (fixed): Disable() blocks the click but doesn't grey the button - looked fully clickable while guarded

```lua
-- User report, 2026-08-31: "I see it not greyed out, try to click it... kinda bait
-- me to think I can just release when I cannot without holding." Confirmed: btn:
-- Disable() correctly blocks the click (the functional guard was never broken),
-- but this StaticPopup button's template doesn't visually grey its text on
-- disable the way a standard UIPanelButtonTemplate button normally would - so it
-- reads as a perfectly normal, clickable button the whole time it's actually
-- inert. Exactly the "looks safe to click, isn't" trap this module exists to
-- prevent, just relocated from the missing full-screen warning (removed earlier
-- per user feedback, see above) onto the button's own disabled-state styling.
--
-- FIX: stop trusting Blizzard's disabled-state styling and force the button's
-- own FontString color directly - SetReleaseButtonGreyed(btn, greyed) dims it to
-- a flat grey (0.5/0.5/0.5) while the hold hasn't started, and restores its real
-- captured color (read once via GetTextColor(), before we ever touch it) while
-- actively holding. Wired into the exact two transition points that already
-- exist for this (StartHold/CancelHold), not into UpdateReleaseBlocker's own
-- per-poll disable call - UpdateReleaseBlocker runs on a 0.25s ticker AND events,
-- so re-greying unconditionally there would stomp the "un-greyed while holding"
-- state on every subsequent tick during an in-progress hold (StartHold's own
-- holdStart guard means it never reruns to re-apply the un-grey). CancelHold/
-- StartHold are the only places the hold state actually changes, so they're the
-- only places the color needs to change too - self-correcting regardless of how
-- often UpdateReleaseBlocker itself is called.
--
-- origButtonTextColor is captured once per guard session and cleared in
-- RestoreReleaseButton (alongside the real :Enable()) - so a death that never
-- gets held through still leaves the button in its real, original color once the
-- guard clears, not stuck grey.
```

#### BUG (fixed, REDESIGNED): the grey-text fix above leaked onto UNRELATED popups

```lua
-- User report, 2026-09-03: "the fix you did to grey out the button when dead
-- now grey out every popup first option even tho I can click." The FontString
-- SetReleaseButtonGreyed touched directly (btn:GetFontString()) is NOT private
-- to the release-spirit prompt - it belongs to one of only 4 physical button
-- objects (StaticPopup1Button1..StaticPopup4Button1) Blizzard reuses for EVERY
-- popup in the entire game. Any gap in restoring it left the grey color
-- permanently stuck on that shared object, and the NEXT unrelated popup
-- Blizzard happened to hand that same physical button to inherited the stuck
-- grey text - exactly the reported symptom.
--
-- A concrete leak was found: the Hold Modifier option's own set() handler calls
-- CancelHold() (which greys the button) unconditionally, completely outside the
-- guard's normal active window - if a stale disabledButton reference existed at
-- that moment, this alone could grey a button with nothing dead going on. There
-- may be other gaps too; rather than patch this one hole and keep whack-a-moling
-- the next one, the whole mechanism was redesigned to make the leak class
-- structurally impossible.
--
-- Also re-examined the ORIGINAL premise: Blizzard's own XML (GameDialog.xml,
-- fetched via `gh api`, not guessed) shows StaticPopupButtonTemplate already
-- declares a NormalFont/DisabledFont pair - Disable() was very likely ALREADY
-- visually correct on Blizzard's own side. The manual color override this fix
-- introduced was probably never necessary in the first place (the true cause of
-- the original "not greyed out" report is unconfirmed - possibly ElvUI's own
-- StaticPopup skin defeating the disabled-font distinction, not "Blizzard
-- doesn't grey it at all"), and even if some visual reinforcement is still
-- useful, it should never be implemented by mutating shared state.
--
-- FIX: never touch the real button's own FontString/color again. Draw a
-- semi-transparent dark texture on OUR OWN overlay frame instead (already
-- parented and SetAllPoints()'d over the real button for the countdown swipe) -
-- SetReleaseOverlayDimmed(dimmed) just Shows/Hides that private texture. A
-- private object nothing else can ever be handed, so there is nothing to leak
-- onto a future popup even if hiding it were somehow delayed - the entire class
-- of bug this session kept hitting elsewhere (pooled/shared Blizzard objects:
-- UIWidget containers, GameTooltip clones, and now StaticPopup buttons) is
-- avoided by construction rather than patched case by case. Disable()/Enable()
-- on the real button is untouched - that part was never the problem.
--
-- Any StaticPopup slot already contaminated by the old bug stays stuck grey
-- until the user's next /reload (nothing else ever calls SetTextColor on it to
-- clear it) - the fix stops new contamination, it doesn't retroactively clean
-- up what's already stuck.
```

#### BUG (fixed, 2026-09-21): finishing the hold released instantly and hid the popup — mid-fight "prepare" left nothing to click after the encounter

```lua
-- User report: "release blocker should unlock the button, not try to instant
-- release. Every time the fight is not over, I press control to prepare and it
-- makes the panel disappear, and once the boss encounter is over I can't
-- release then."
--
-- ROOT CAUSE (Blizzard's own source, Blizzard_StaticPopup_Game/Mainline/
-- GameDialogDefs.lua fetched via `gh api`): the DEATH popup's OnUpdate
-- re-applies Button1's enabled state EVERY frame -
--   local encounterSuppressRelease = C_InstanceEncounter.IsEncounterSuppressingRelease()
--   if encounterSuppressRelease then Button1:SetEnabled(false) ...
--   else Button1:SetEnabled(not hasNoReleaseAura) ...
-- so while a boss encounter suppresses releasing, RepopMe() is a no-op. This
-- module's DoRelease() (run when the hold completed) called RepopMe() AND THEN
-- StaticPopup_Hide("DEATH") - the release silently did nothing, but the popup
-- was gone, and the popup is the only way to release. Holding the modifier
-- "to prepare" mid-fight therefore destroyed the only Release button until the
-- next death.
--
-- FIX: DoRelease() is gone. Completing the hold now calls UnlockRelease(): it
-- sets guardUnlocked, restores Blizzard's button and hides our click-eating
-- overlay - it NEVER calls RepopMe() or hides the popup. The player clicks
-- Blizzard's own Release button themselves, and Blizzard's own rules still
-- decide when that works (still greyed while the encounter suppresses release,
-- live as soon as it ends). guardUnlocked is checked in UpdateReleaseBlocker
-- (so the 0.25s ticker doesn't re-lock it) and reset in ClearReleaseGuard
-- (popup gone / alive / boss window over), so the next death starts locked
-- again. Tooltip and options text now say "unlock", not "release".
--
-- REFINED (same day, user clarification: "the modifier should be held to
-- release... I should be holding the button for at least 2 sec and if I release
-- the hold it should be blocked again"): the unlock is NOT a one-time latch. It
-- lasts only while the modifier stays down. UnlockRelease() makes the overlay
-- click-through (EnableMouse(false), still shown so PollHoldKey keeps watching
-- the key) and hands Blizzard's button back; the moment PollHoldKey sees the
-- modifier up while guardUnlocked, RelockRelease() re-enables the overlay's
-- mouse, re-dims it and lets UpdateReleaseBlocker re-Disable() the real button.
-- Intended flow: hold Ctrl 2s -> countdown ends -> click Release while STILL
-- holding -> let go and it's locked again. The Hold Modifier option's set()
-- also calls RelockRelease() now, so switching the key mid-unlock can't leave
-- it stuck open.
--
-- NOT YET LIVE-CONFIRMED.
```

### PingIndicator (new 2026-09-16)

**Purpose:** show a small, resizable icon (same config shape as ElvUI's own Combat
Icon element - one size slider, one anchor-point select, anchored to `frame.Health`)
on a unit frame while someone's ping is actively pinned to that unit - e.g. someone
alt-clicks a raid member to call "Attack" on them.

> **DISPLAY side CONFIRMED impossible in 12.x as of 2026-09-18** (live
> `type=nil` diagnostic - see the "Diagnostic visibility bug" and "PingManager
> itself may be structurally inaccessible" entries near the end of this
> section for the full evidence trail). Do not re-attempt detection without a
> genuinely new lead. The SEND side (clicking one of these frames to ping
> someone yourself, `ApplyPingReceiver`) is unaffected and confirmed working.

```lua
-- ROOT FINDING (confirmed via Blizzard's real source, `gh api` against
-- Gethe/wow-ui-source, not guessed): Blizzard's ping system only shows its own
-- native marker on a unit's frame if that frame is a registered "ping-receiver" -
-- a secure attribute plus a tiny PingableTypeMixin (GetIsPingable/
-- GetAllowRadialWheel/GetTargetInfo), applied via PingableUnitFrameTemplate in
-- Blizzard's own CompactUnitFrame.xml/TargetFrame.xml/PetFrame.xml/
-- PartyFrameTemplates.xml. ElvUI's own unit frames are plain CreateFrame()/oUF
-- objects, never built from those XML templates, so they never get this
-- attribute or mixin - pinging a raid member while using ElvUI's frames does
-- nothing visible on their frame at all, confirmed by the complete absence of
-- any "ping"/"Pingable" reference anywhere in ElvUI's own installed source.
--
-- FIX: PingableTypeMixin turned out to be nothing more than 3 small Lua
-- methods (confirmed via Blizzard_SharedXML/PingableType.lua) with zero
-- XML-only requirements, so it's replicated directly on ElvUI's frames:
frame.GetIsPingable = function() return true end
frame.GetAllowRadialWheel = function() return true end
frame.GetTargetInfo = function(self) return { guid = UnitGUID(self.__unit) } end
-- ...plus the secure attribute Blizzard's own PingReceiverAttributeTemplate sets:
frame:SetAttribute("ping-receiver", true)
-- Party/raid frames are SecureGroupHeader children - writing that attribute in
-- combat is the same protected-write risk this addon's own HealerLayout module
-- already defers to PLAYER_REGEN_ENABLED for, so it's deferred the same way here
-- (a shared pending-set + one PLAYER_REGEN_ENABLED listener, not a fresh frame
-- per call) regardless of whether the specific frame is a header child, since
-- deferring costs nothing when already out of combat (the common case).
--
-- Detection/display: hooksecurefunc on PingManager:OnPingPinFrameAdded/
-- OnPingPinFrameRemoved (Blizzard_PingUI/Blizzard_PingManager.lua) - a plain
-- Lua table method, same safe hooksecurefunc category as every other
-- ElvUI-table hook already used throughout this addon, NOT a secure C method.
-- NOTE the leading `_` in the hook signature - hooksecurefunc on a colon-method
-- (self:OnPingPinFrameAdded(...)) passes `self` as the callback's first
-- argument, the same gotcha this file's own AddonTweaks auraRestrictionFix hook
-- already documented once for a different ElvUI table. Filtered by a
-- module-local `trackedFrames[frame]` set (not a field written onto the
-- Blizzard/oUF frame - this file's own "module-local table keyed by frame"
-- pitfall note) so only frames we actually set up ever get shown/hidden.
--
-- Default icon uses Blizzard's own per-ping-type atlas (`Ping_Marker_Icon_%s`,
-- uiTextureKit from the callback - confirmed via Blizzard_PingUI.lua's own
-- PingPinFrameMixin:SetPinStyle), falling back to a plain icon texture if the
-- atlas ever fails to apply - so Attack/Assist/Warning/OnMyWay pings show their
-- own distinct look for free, without ValuTools needing to track ping type
-- itself.
--
-- Hooked at the same generic per-frame point HealerLayout already uses
-- (hooksecurefunc(UF, "Configure_HealthBar", ...) - fires for every ElvUI unit
-- frame regardless of type), plus the usual lazy-global retry (ADDON_LOADED +
-- PLAYER_ENTERING_WORLD) in case Blizzard_PingUI isn't loaded yet at this
-- addon's own init() time.
--
-- NOT YET LIVE-CONFIRMED. This is the first time anything in this addon has
-- touched Blizzard's Ping subsystem - static source-reading strongly supports
-- this design, but the secure "ping-receiver" attribute write and the actual
-- pin-frame-added callback firing correctly for an ElvUI-built frame have not
-- been tested live. Watch for any "VT PingIndicator:" error the first time
-- this is actually used, and confirm the icon both (a) appears when someone
-- else pings a tracked unit and (b) lets you send a ping yourself by clicking
-- one of these frames directly.
```

#### FIRST LIVE REPORT (2026-09-17): "pinged myself while targeting myself, no icon on target" — added player-frame support + a real diagnostic instead of guessing which of several theories was right

```lua
-- No error printed (the pcall-wrapped hook bodies stayed silent), which itself
-- narrows things: either OnPingPinFrameAdded never fired at all for this ping,
-- or it fired with a frame this module was never tracking. Several real,
-- unresolved-by-static-reading candidates existed at once:
--
-- 1. The "player" unit was NEVER added to this module's tracked unit list on
--    purpose (self-pings didn't seem meaningful when first designed) - if the
--    user actually clicked their OWN player frame to send the ping, it was
--    never a registered ping-receiver at all, so Blizzard's hit-test would
--    have fallen through to a world-point ping instead of a unit ping -
--    explaining "no icon anywhere" regardless of anything else.
-- 2. Even pinging via the TARGET frame while self-targeted sends a plain unit
--    ping whose guid equals the sender's own GUID - Blizzard's OWN
--    PingableType_PlayerUnitFrameMixin (confirmed via source) never lets a
--    self-ping through that path at all; it specifically routes self-pings as
--    an isPlayerResource=true "resource" ping (e.g. "my cooldown is up"), not
--    a normal attack/assist/warning target. A plain self-targeted unit ping
--    without that flag may simply be rejected/no-op'd server-side.
--
-- FIX (candidate 1, concrete and now fixed): added "player" to the tracked
-- unit list, with its own GetTargetInfo returning
-- `{ guid = UnitGUID("player"), isPlayerResource = true }` - mirrors Blizzard's
-- own mixin's actual semantic (simplified: ElvUI's player frame has no
-- PlayerFrameContainer.PlayerPortrait to branch on like Blizzard's own
-- PlayerFrame does, so this always treats a player-frame ping as a resource
-- ping rather than replicating that exact hover distinction - the more
-- common/sane case regardless).
--
-- Candidate 2 is NOT fixed and may not be fixable from this addon at all - if
-- self-targeting then pinging via the TARGET frame specifically is what's
-- unsupported by Blizzard's own ping-send validation, no amount of ElvUI-side
-- setup routes around that. Not guessed at further; the right test is pinging
-- via the PLAYER frame directly (now supported) rather than via a self-target.
--
-- DIAGNOSTIC added instead of a blind third guess: a live print on every
-- OnPingPinFrameAdded call (matched or not), showing the frame name, unit,
-- texture kit, and tracked status.
--
-- FIRST VERSION OF THIS DIAGNOSTIC (shipped, then corrected the same day,
-- user feedback): gated it behind a brand-new db.debugPins toggle
-- (/vtping debug) instead of the addon's existing general debug mode. Wrong
-- call, flagged directly: this addon already has exactly one mechanism for
-- "silent by default, verbose trace on demand, addon-wide" -
-- E.db.ValuTools.debugMode / VT:DebugPrint / `/vtdebug` (Core.lua) - and
-- spinning up a fresh per-module toggle every time a new investigation needs
-- one is exactly the proliferation the user asked to stop. Re-routed through
-- VT:DebugPrint instead, no new toggle - `/vtdebug` now covers this
-- diagnostic (and should be the default home for any future one too).
-- `/vtping` (no args) is kept as a plain one-shot state dump (current tracked
-- frames, whether PingManager got hooked) - not a toggle, not overlapping
-- with the general debug mode's job, the same category as this addon's other
-- existing one-shot dumps (/vtdebuffs, /vtcastcolors).
--
-- AutoLogger.lua has an older instance of the exact pattern just corrected
-- here (its own db.debug flag, toggled via `/vtlogger debug`, predating this
-- fix) - not touched as part of this pass since it wasn't what was reported,
-- but the same "route through /vtdebug instead" question applies there too
-- if it's ever revisited.
--
-- NOT YET RE-CONFIRMED LIVE. If pinging via the player frame directly still
-- shows nothing, turn on `/vtdebug`, ping again, and read what (if anything)
-- prints - that data is the next real lead, not another static guess.
```

#### REWRITTEN (2026-09-17): detection was hooked to the WRONG Blizzard system the whole time — the hook itself never fired

```lua
-- User re-reported: "pings not showing, debug not printing anything related
-- to pings" - with /vtdebug ON. Since ReportPingPin was called UNCONDITIONALLY
-- inside the OnPingPinFrameAdded hook (matched or not), a complete silence
-- meant the hook itself was never being reached at all - not a downstream
-- matching bug, the entry point itself.
--
-- ROOT CAUSE (confirmed via Blizzard's real, current source, `gh api` against
-- Gethe/wow-ui-source, not guessed - fetched Blizzard_PingManager.lua,
-- Blizzard_PingUI.lua, PingableType.lua, PingManagerSecureDocumentation.lua,
-- CompactUnitFrame.lua, and TargetFrame.lua directly): PingManager:
-- OnPingPinFrameAdded was NEVER the right hook for this feature.
--   - It drives PingPinFrameMixin, the big animated "flying pin" overlay
--     (intro/outro animations, flip-book icon, ground vs. unit pin styles) -
--     used for world-point pings and the target frame's own separate
--     contextual marker system.
--   - It is fed by C_PingSecure.SetPingPinFrameAddedCallback, a genuinely
--     C-side allocation decision this addon has no visibility or influence
--     into - our own "ping-receiver" attribute + GetTargetInfo/GetIsPingable/
--     GetAllowRadialWheel setup (ApplyPingReceiver) was ALWAYS irrelevant to
--     it, because that whole mixin/attribute system is scoped to the SEND
--     side only (C_PingSecure.GetTargetPingReceiver, a cursor-position hit
--     test used when the LOCAL player clicks to send a ping) - confirmed via
--     GetTargetPingReceiverInfo_Insecure in Blizzard_PingManager.lua, which
--     never appears anywhere near OnPingPinFrameAdded's own call chain.
--
-- The actual mechanism behind the small, persistent ping icon on Blizzard's
-- OWN party/raid/target frames - the exact feature being replicated here - is
-- a completely different, much simpler system: UnitPingIconFrameMixin
-- (Blizzard_PingUI/Blizzard_PingUI.lua). Confirmed via the real wiring in
-- Blizzard_UnitFrame/Shared/CompactUnitFrame.lua and Blizzard_UnitFrame/
-- Mainline/TargetFrame.lua:
--   frame.pingIconFrame:SetGUIDMatch(function(guid)
--       return frame.unit and guid == UnitGUID(frame.unit)
--   end)
-- and UnitPingIconFrameMixin:OnLoad itself:
--   self:RegisterEvent("UNIT_PING_PIN_ADDED")
--   self:RegisterEvent("UNIT_PING_PIN_REMOVED")
-- Two plain WoW events (confirmed via PingManagerSecureDocumentation.lua):
-- UNIT_PING_PIN_ADDED fires with (guid, uiTextureKit), UNIT_PING_PIN_REMOVED
-- fires with (guid) - NO frame/region argument at all, and Blizzard's own
-- OnEvent does a bare `guid == UnitGUID(unit)` Lua comparison with zero
-- issecretvalue guard anywhere in that path - confirms the guid itself is not
-- secret (matches this file's own established "verify the SPECIFIC operation"
-- rule: a doc flag like PingManagerSecureDocumentation's `HasRestrictions`
-- on the event entry did NOT mean "cannot register" here, same lesson as the
-- COMBAT_LOG_EVENT_UNFILTERED false-generalization documented elsewhere in
-- this file - the actual test was reading real, working Blizzard code, not
-- the doc flag alone).
--
-- FIX: dropped PingManager/TryHookPingManager entirely - nothing in this
-- module depends on PingManager or Blizzard_PingUI being loaded anymore, so
-- the old ADDON_LOADED("Blizzard_PingUI")/PLAYER_ENTERING_WORLD retry frame is
-- gone too, nothing left to retry. Replaced with a single file-load-scope
-- event frame registering UNIT_PING_PIN_ADDED/UNIT_PING_PIN_REMOVED directly,
-- matching the incoming guid against every currently tracked frame's own
-- UnitGUID(frame.__unit) - a guid can legitimately match MORE than one
-- tracked frame at once (e.g. your current target is also visible in your
-- party frames), so every match gets shown/hidden, not just the first.
--
-- Also switched the icon atlas from Ping_Marker_Icon_%s (the flying-pin
-- family, was always the wrong atlas for this context, just never visibly
-- wrong before because the hook never fired to use it) to Ping_Frame_%s -
-- Blizzard's OWN atlas for this exact small unit-frame icon, read directly
-- off UnitPingIconFrameMixin:ShowPing.
--
-- ApplyPingReceiver (the "ping-receiver" attribute + mixin methods, the SEND
-- side - lets you click one of these frames to send a ping) is UNCHANGED and
-- still believed correct; this rewrite only replaces the RECEIVE/DISPLAY
-- side. The two were always independent systems, confirmed by this same
-- source read - the original 2026-09-16 design's mistake was assuming
-- OnPingPinFrameAdded was the shared entry point for both, when it was
-- actually neither for the receive side.
--
-- NOT YET LIVE-CONFIRMED. Debug Mode should now print an
-- "UNIT_PING_PIN_ADDED guid=... matched=N tracked=N" line for every ping,
-- proving the event itself fires, before anything about matching or display
-- needs to be trusted - if that line never appears either, the event names or
-- payload shape have changed since this was verified and need re-checking
-- against real source again, not guessed.
```

#### HARDENED (2026-09-17, same day): the rewrite above was STILL completely silent live — added failure visibility instead of guessing a third mechanism

```lua
-- Second live report, same session: "debug trace still not showing anything
-- when pinging and ping not showing on frames" - i.e. the UNIT_PING_PIN_ADDED
-- rewrite immediately above did not fix it either, and produced the exact
-- same total silence the OLD PingManager hook did. With no live client
-- access to trace further, guessing a THIRD detection mechanism blind would
-- repeat the same mistake this file's own standing rule already warns
-- against ("do not guess a fix blind... read the actual error text").
--
-- Instead, hardened the parts of the 2026-09-17 rewrite that could fail
-- SILENTLY and look identical to "the event just never fires" from a static
-- read alone:
--   1. pingEventFrame:RegisterEvent("UNIT_PING_PIN_ADDED"/"REMOVED") was
--      never pcall'd - if either throws (unknown event, a restriction this
--      file hasn't hit before), the failure was invisible.
--   2. The OnEvent handler's own body ran un-pcall'd outside the one call it
--      already wrapped (ReportPingEvent) - any error earlier in the handler
--      (e.g. inside the trackedFrames loop) would abort silently before ever
--      reaching that print.
-- Both now pcall'd with an UNCONDITIONAL E:Print on failure (not gated behind
-- debugMode - this is squarely "a real, always-visible loss" per this file's
-- own established distinction between VT:DebugPrint and E:Print). `/vtping`
-- now also reports whether registration actually succeeded
-- (pingEventsRegistered).
--
-- This is NOT a claimed fix - it's the same move this file made for
-- CastColors' "STILL OPEN" stuck-pink bug (2026-09-13 entry): remove the
-- specific obstacle blocking further diagnosis, then read whatever the next
-- real test actually shows rather than re-guessing the mechanism a third
-- time. Two outcomes on the next test: an error prints now (told exactly
-- what's failing, act on that) or nothing still prints even with these
-- guards in place (which would mean the event genuinely never fires at all,
-- and the next lead is re-verifying the event name/payload against a NEWER
-- client patch than what was checked here, not another guess at the
-- mechanism).
```

#### REVERTED (2026-09-18): UNIT_PING_PIN_ADDED is PROVEN impossible for a third-party addon — confirmed via live BugSack ADDON_ACTION_FORBIDDEN

```lua
-- The hardening above worked exactly as designed: on the next real test
-- (a full game relaunch first, to rule out any /reload staleness, then Debug
-- Mode + the new per-module checklist turned on for "Ping Icon" specifically),
-- the user got a real error instead of silence -
--   11x [ADDON_ACTION_FORBIDDEN] AddOn 'ElvUI_ValuTools' tried to call the
--   protected function 'UNKNOWN()'.
--   [ElvUI_ValuTools/Modules/PingIndicator.lua]:347: in main chunk
-- Line 347 was exactly the pcall'd pingEventFrame:RegisterEvent("UNIT_PING_
-- PIN_ADDED") call, at pure file-load scope - the SAME escape hatch already
-- proven to work for the similarly HasRestrictions-flagged
-- COMBAT_LOG_EVENT_UNFILTERED elsewhere in this file (SoundAlerts.lua's own
-- Bloodlust history: "a pcall'd Frame:RegisterEvent(...) at pure FILE-LOAD
-- SCOPE... registered successfully, live"). It did NOT work here.
--
-- CONFIRMS a genuinely new lesson, not a repeat of the CLEU one: file-load
-- scope is not a universal bypass for every HasRestrictions-flagged event -
-- it happened to work for COMBAT_LOG_EVENT_UNFILTERED specifically, but
-- UNIT_PING_PIN_ADDED throws ADDON_ACTION_FORBIDDEN regardless of WHERE the
-- registering call is made. This is a hard, addon-side wall: Blizzard's own
-- UnitPingIconFrameMixin can register it because Blizzard's own code runs
-- untainted; nothing outside Blizzard's own code can, under any calling
-- convention found so far.
--
-- Also confirms something about WoW's error-reporting model worth keeping in
-- mind for future work in this file: pcall DID catch the Lua-level throw
-- (this module's own registration-failure branch would have run) - but
-- ADDON_ACTION_FORBIDDEN is ALSO independently reported to the client's
-- error/violation tracking system (BugGrabber/BugSack) as a SEPARATE
-- notification, regardless of whether a local pcall caught the Lua-side
-- error. A pcall around a protected-function call stops the exception from
-- propagating up your own call stack; it does NOT prevent the security
-- violation itself from being logged. Don't assume "no unconditional E:Print
-- fired" means "no error happened" for this specific class of protected-call
-- violation - it can still show up in BugSack even when your own code handled
-- it gracefully.
--
-- FIX: reverted PingIndicator.lua's detection back to hooking
-- PingManager:OnPingPinFrameAdded/OnPingPinFrameRemoved via hooksecurefunc -
-- a plain Lua table-method hook, never an event registration, and the ONE
-- mechanism across this entire saga (three detection designs now) that has
-- never once thrown any error, in any test. The 2026-09-16 original design's
-- own assumption - that this hook only drives the big animated flying pin and
-- never fires for a plain unit ping - was never actually confirmed, only
-- inferred from PingPinFrameTemplate's XML comment split ("world or units")
-- reading ambiguously. Since the "definitely correct" replacement mechanism
-- is now proven unreachable for any addon, this hook is the only detection
-- avenue left at all, confirmed-safe-to-call even if its unit-ping coverage
-- is still unconfirmed.
--
-- STILL OPEN, NOT YET LIVE-CONFIRMED: whether OnPingPinFrameAdded actually
-- fires for a plain unit ping. Every test so far has been a SELF-ping
-- (clicking one's own frame/target), which depends entirely on the SEND side
-- (ApplyPingReceiver's "ping-receiver" attribute + hit-test setup) - never
-- independently confirmed to work, and Blizzard's own
-- PingableType_PlayerUnitFrameMixin source hints a self-targeted unit ping
-- may be rejected/no-op'd server-side regardless of addon-side setup (see the
-- 2026-09-17 FIRST LIVE REPORT entry above). The user was asked to test with
-- a REAL other-player ping (a group member alt-clicking the user's own raid
-- frame) specifically to separate "this hook doesn't cover unit pings at all"
-- from "self-pinging specifically doesn't produce a real ping to detect" -
-- that data point is the next thing to read here, not another guess.
```

#### Hardened again (2026-09-18): a `/reload` retest still showed nothing, and no live data - closed the one remaining diagnostic gap

```lua
-- User reloaded (not a full relaunch this time) and retested after the
-- revert above: no errors anymore (confirming the hooksecurefunc approach
-- itself is safe, as expected), but STILL no icon and STILL no debug print
-- at all. Unlike the previous round, this leaves a real gap in what's
-- actually been ruled out: nothing ever confirmed whether
-- TryHookPingManager() actually SUCCEEDED at all. If _G.PingManager or its
-- two methods never materialize for some reason, every one of the three
-- retry points (init, ADDON_LOADED, PLAYER_ENTERING_WORLD) would keep
-- silently failing forever, with zero visibility - a hooksecurefunc call
-- that's simply never reached prints nothing, unlike the previous UNIT_
-- PING_PIN_ADDED design which at least reported a registration failure
-- unconditionally.
--
-- FIX (diagnostic, not a claimed root-cause fix): a C_Timer.After(15) check
-- in init() reports, UNCONDITIONALLY (not debugMode-gated - a hook that never
-- installs is a real, always-visible loss), whether pingManagerHooked is
-- still false well after every retry point should have had its chance. This
-- closes the LAST remaining silent-failure gap in this module - between this
-- and the existing per-pin ReportPingPin diagnostic, there is no longer any
-- unaccounted-for path from "nothing happens" back to "why." Three possible
-- outcomes on the next test now: (a) the hook-never-installed warning fires -
-- a genuinely new, different problem from anything investigated so far;
-- (b) the hook installs fine (no warning) but STILL nothing prints even for a
-- REAL other-player ping - meaning OnPingPinFrameAdded genuinely doesn't
-- cover unit pings, and no addon-side detection avenue remains for this
-- feature at all; or (c) it works for another player's ping but not a
-- self-ping - meaning the self-ping send path specifically is the
-- (separately already-flagged, likely unfixable) limitation. Do not guess
-- past whichever of these three the next real test actually shows.
```

#### FALSE ALARM (2026-09-18, same day): the "PingManager never became available" warning fired, then the user confirmed ping itself works fine

```lua
-- Outcome (a) from the diagnostic above actually happened - the 15s-deadline
-- warning fired, in chat, exactly as designed. But the user immediately
-- pointed out ping itself works ("is always available since I can literally
-- target myself and ping") - so PingManager genuinely does exist and get
-- used, just not within OUR specific 15-second window after login.
--
-- ROOT CAUSE (inferred from this behavior, not yet independently source-
-- confirmed - Gethe/wow-ui-source's "live" branch's own last PingManager.lua
-- commit is from build 12.1.0/69214, 2026-08-11, checked via `gh api` to rule
-- out an obviously stale mirror before assuming anything else): Blizzard_PingUI
-- (or whatever addon actually contains PingManager - never independently
-- confirmed either) most plausibly lazy-loads on the player's FIRST actual
-- ping-related action, not at login/PLAYER_ENTERING_WORLD. The retry design
-- this whole time had two structural gaps that made this invisible: the
-- ADDON_LOADED listener was filtered to a SPECIFIC addon name
-- ("Blizzard_PingUI") that was assumed, never confirmed against real source -
-- if that name is wrong, the listener silently never matches anything; and
-- the whole retry mechanism gave up after a ONE-SHOT 15s deadline, which
-- cannot ever succeed against something that loads on-demand at an
-- unpredictable later moment (the user's own first ping, whenever that
-- happens to be).
--
-- FIX: replaced the deadline with a persistent, low-cost RECURRING ticker
-- (C_Timer.NewTicker(3, ...), self-cancels the moment TryHookPingManager
-- succeeds) instead of giving up after a fixed window, and widened the
-- ADDON_LOADED listener to react to EVERY addon load instead of filtering by
-- a name that was never actually verified. TryHookPingManager() itself is
-- just two cheap type() checks when it fails, so retrying indefinitely every
-- 3s costs nothing meaningful. The premature "never became available"
-- E:Print was removed entirely, since it's now a false-alarm generator by
-- design rather than a useful signal - if PingManager truly never loads this
-- session (e.g. the player never pings at all), there is genuinely nothing
-- to detect anyway, so there's no useful warning to give.
--
-- NOT YET LIVE-CONFIRMED that this fixes the underlying detection (whether
-- OnPingPinFrameAdded fires for a unit ping at all is STILL the open
-- question from the entries above) - this only fixes the retry mechanism
-- itself so the hook has an actual chance to install before that real
-- question can be tested. Next real test: ping (self AND, ideally, from
-- another player) with Debug Mode + "Ping Icon" checked, same as before.
```

#### LIKELY DEAD END (2026-09-18): PingManager itself may be structurally inaccessible from a normal addon - a third, independent detection avenue confirmed exhausted

```lua
-- User retest: STILL nothing - no "PingManager hooked successfully" print,
-- no per-pin trace, across BOTH a self-targeted-then-ping test AND clicking
-- the player frame directly. Critically, the persistent 3s retry ticker from
-- the fix immediately above got an unbounded amount of time to succeed and
-- never did - this rules out pure timing/load-order as the explanation,
-- the exact theory the previous entry's fix was built on.
--
-- Re-checked Blizzard's source for anything that changed since the last read
-- (2026-08-11, build 12.1.0/69214) - nothing has: `gh api` against the "live"
-- branch's commit history for the whole Blizzard_PingUI folder shows no newer
-- commit, and Blizzard_PingManager.lua still opens with a plain top-level
-- `PingManager = {};` (no `local`), exactly as read before. The source
-- reading was never wrong - what's newly relevant is a TOC line that was
-- never checked before: Blizzard_PingUI.toc declares
-- `## UseSecureEnvironment: 1`. Cross-referencing which OTHER Blizzard addons
-- carry this same flag (via `gh api` code search) turned up a suggestive
-- pattern: Blizzard_AuraContainer, Blizzard_PrivateAurasUI,
-- Blizzard_CombatLogProcessor, Blizzard_StoreUI - i.e. exactly the class of
-- system this addon has independently found to be restricted from addon code
-- in OTHER ways elsewhere in this file (DetachedDebuffs' AuraContainer
-- struggles, COMBAT_LOG_EVENT_UNFILTERED's own registration wall).
--
-- HYPOTHESIS (NOT independently confirmed via Blizzard's own documentation -
-- searched warcraft.wiki.gg's RestrictedEnvironment article directly and it
-- describes which APIs a restricted addon may CALL, not whether a NORMAL
-- addon can read a restricted addon's own file-scope globals from outside):
-- a UseSecureEnvironment addon's globals may simply never populate the
-- shared _G a normal addon reads from at all - a structural isolation wall,
-- not a load-order race. This would explain every single result in this
-- entire saga with zero contradiction: the hook never fires because we can
-- never even get a real reference to hook in the first place, regardless of
-- how long or how many ways we retry.
--
-- Also checked whether a plain, non-secure polling alternative exists before
-- accepting this conclusion: C_Ping (Environment="All", confirmed via
-- PingManagerDocumentation.lua, distinct from the secure C_PingSecure
-- namespace) exposes GetCooldownInfo/GetDefaultPingOptions/
-- GetTextureKitForType/IsPingSystemEnabled and two HasRestrictions-flagged
-- send functions - NOTHING that reports current ping-pin state for any unit.
-- There is no addon-safe way to poll "is a ping currently active on this
-- unit" at all, confirmed via the complete C_Ping function list, not assumed.
--
-- ADDED (not yet a fix, one more precision diagnostic before concluding):
-- after 10 failed retry attempts (~30s, long past any plausible load time),
-- an UNCONDITIONAL one-time print now reports the ACTUAL type() of
-- _G.PingManager at that point - nil (the global genuinely never appears)
-- vs. a table missing the expected methods (a different, more interesting
-- finding that would reopen the investigation in a new direction) - rather
-- than resting purely on the UseSecureEnvironment inference without a live
-- data point to back it.
--
-- IF this next print confirms type=nil (or an error reading it): treat this
-- feature's DISPLAY side (showing an icon when someone else's ping lands on
-- a tracked unit) as a genuine, Blizzard-side technical wall - the same
-- category as this file's own "3D enemy portraits in instances" and "ID-based
-- aura allow/blocklist for friendly debuffs" conclusions elsewhere, not a bug
-- to keep chasing. The SEND side (ApplyPingReceiver - clicking one of these
-- frames to send a ping) is UNCHANGED and structurally unrelated to any of
-- this - confirmed working in the sense that pinging itself works for the
-- user, whether or not it's actually going through OUR ping-receiver setup
-- specifically or Blizzard's own separate mechanism. Do not attempt a FOURTH
-- detection mechanism without a genuinely new lead - two are now confirmed
-- blocked (UNIT_PING_PIN_ADDED registration, live ADDON_ACTION_FORBIDDEN) or
-- very strongly suspected blocked (PingManager table access), and the
-- complete C_Ping surface has already been checked for an alternative.
```

#### Diagnostic visibility bug found (2026-09-18, same day): the two-outcome diagnostic above had an unequal-visibility gap, making "no message" ambiguous

```lua
-- User retest report: "pings does not show any message from the debug" -
-- with no further detail on which of the diagnostic's TWO possible prints
-- (success confirmation vs. 30s failure warning) was expected but missing.
-- Re-reading TryHookPingManager() found a real asymmetry: the 30s failure
-- print (E:Print, unconditional) and the one-time success confirmation
-- ("PingManager hooked successfully", VT:DebugPrint, gated behind Debug Mode
-- + the "Ping Icon" module checkbox) are a matched pair answering the SAME
-- question - did the hook install - but were shipped at different visibility
-- levels for no principled reason. That makes "I saw no message" genuinely
-- ambiguous between two very different situations: the hook never installed
-- (the failure print should have fired but somehow didn't - a new problem),
-- or the hook installed FINE and Debug Mode simply wasn't on at the time
-- (in which case everything downstream - including whether OnPingPinFrameAdded
-- fires for a real unit ping, the actual open question this whole saga is
-- trying to answer - is still completely untested).
--
-- FIX (diagnostic-only, not a new detection mechanism - does not violate the
-- "no fourth mechanism" rule above, since it changes visibility of an
-- existing print, not what's being detected): promoted the success
-- confirmation from VT:DebugPrint to an unconditional E:Print, matching the
-- failure print's own visibility. Safe to do because this print fires AT
-- MOST ONCE per session (guarded by pingManagerHooked) - unlike the per-pin
-- ReportPingPin trace, which fires on every ping and correctly stays gated
-- behind Debug Mode to avoid spam. Now BOTH halves of "did the hook
-- install" are visible with zero configuration, closing the ambiguity for
-- good - a future "no message" report can only mean the hook is still
-- retrying (neither print has fired yet, still within the first ~30s) or a
-- genuinely new problem, never a Debug Mode oversight.
--
-- This does NOT resolve the underlying open question either way - whether
-- OnPingPinFrameAdded actually fires for a unit ping is still unconfirmed.
-- Next real test: reload, then ping (ideally from ANOTHER player onto a
-- tracked frame, per the standing instruction above, since self-ping
-- validity is a separate unresolved question) and read whichever of the two
-- now-unconditional prints appears. If "hooked successfully" prints but the
-- per-pin trace (Debug Mode + "Ping Icon" checked) never does for a real
-- other-player ping, that is the FIRST conclusive data this entire saga has
-- produced: the hook genuinely doesn't cover unit pings, and no addon-side
-- detection mechanism remains for this feature's display side at all.
```

#### CONFIRMED DEAD END (2026-09-18, same day): the promoted diagnostic answered its own question on the very next login

```lua
-- The unconditional-promotion fix immediately above didn't even need the
-- planned "ping from another player" test to produce its answer - the FAILURE
-- half of the pair fired first, live: "PingManager still not found after 30s
-- (type=nil) - the ping icon feature likely cannot detect pings this
-- session." type=nil is not "not found yet" - it's the actual, current value
-- of _G.PingManager, read directly, after 30 full seconds and every retry
-- point (init, every ADDON_LOADED, PLAYER_ENTERING_WORLD) had already had its
-- chance. This is exactly the data point the "LIKELY DEAD END" entry above
-- was designed to obtain, and it resolves that entry's own open question
-- outright: the global genuinely never appears in a third-party addon's _G,
-- confirming the UseSecureEnvironment isolation-wall hypothesis rather than
-- merely supporting it by correlation.
--
-- STATUS CHANGE: "LIKELY DEAD END" -> CONFIRMED DEAD END. This is now filed
-- in the same category as this file's own "3D enemy portraits in instances"
-- and "ID-based aura allow/blocklist for friendly debuffs" conclusions - a
-- genuine, permanent Blizzard-side technical wall, not a bug to keep
-- chasing. Per this investigation's own standing rule, no fifth detection
-- mechanism should be attempted without a genuinely new lead (a future WoW
-- patch changing Blizzard_PingUI's TOC flags would count; nothing else
-- would).
--
-- CLEANUP (same commit): the perpetual 3s retry ticker and its "still not
-- found" print - both now confirmed to accomplish nothing but repeat a
-- known, accepted limitation on every single future login - were removed
-- entirely. TryHookPingManager() is still attempted opportunistically off
-- ADDON_LOADED/PLAYER_ENTERING_WORLD (near-zero cost, no ongoing timer) in
-- case a future patch ever changes this - no further code changes would be
-- needed if that happens, since the hook already wires up correctly the
-- moment PingManager becomes reachable.
--
-- FINAL STATE: this feature ships as SEND-only. Clicking a tracked frame to
-- ping someone works (ApplyPingReceiver, never in question). An icon
-- appearing on a frame when SOMEONE ELSE'S ping lands on it does not, and
-- cannot, from any addon, in this client version.
```

#### Icon reworked (2026-09-17): matched this addon's own spell-icon convention instead of ElvUI's borderless Combat Icon

```lua
-- User feedback: "icon for ping module is also not good, should be the same
-- type of icon as the rest just a different one." The original icon was a
-- bare, uncropped Texture straight off a raw Blizzard spell icon file
-- (Interface\Icons\Ability_Hunter_MarkedForDeath) - that file still carries
-- its own square beveled border baked into the image, which read as visually
-- inconsistent next to every other icon this addon draws. Checked ElvUI's own
-- real Combat Icon element (Elements/CombatIndicator.lua) first, since the
-- original design explicitly copied its anchoring - confirmed it is ALSO
-- borderless (no crop at all for its DEFAULT texture, a purpose-made
-- spritesheet, not a raw spell icon), so "same as the rest" meant this
-- addon's OWN icons, not ElvUI's.
--
-- FIX: ported BuffReminders.lua's own SkinIcon treatment (used for the
-- Bloodlust availability icon, the Battle Res icon, every reminder icon) -
-- crop with E.TexCoords (the standard {0.08,0.92,0.08,0.92} icon crop) and a
-- plain 1px black border on all four sides, rather than inventing a new
-- style. The icon element is now a small container Frame (holder.tex for the
-- cropped texture, 4 border line textures) instead of a bare Texture -
-- anchoring/sizing (ConfigurePingIcon) is otherwise unchanged, still pinned
-- to frame.Health the same way. ShowPingIcon's SetAtlas call now targets
-- holder.tex specifically; SetAtlas overwrites texcoords itself (Blizzard's
-- atlas art doesn't need the manual crop), so the crop only matters for the
-- DEFAULT_ICON fallback path, which reapplies it explicitly after SetTexture.
```

#### Icon reworked AGAIN (2026-09-18): the underlying graphic itself was still a spell icon — swapped it for Blizzard's own ping atlas

```lua
-- The 2026-09-17 fix above addressed the STYLE (crop+border) but never
-- changed the underlying picture - it was still Interface\Icons\Ability_
-- Hunter_MarkedForDeath, a raw Blizzard SPELL icon. Direct user correction:
-- "you still have not changed the icon... for an icon similar to the rest,
-- not a spell icon from wow." Every OTHER icon in this addon (Bloodlust,
-- Battle Res, every reminder) is ALSO technically a spell icon under the
-- hood, just styled - so "similar to the rest" here means the STYLE
-- convention (border), while "not a spell icon" rules out reusing that same
-- source category for THIS specific feature.
--
-- FIX: switched the underlying graphic to Blizzard's OWN ping-marker atlas -
-- Ping_Marker_Icon_Attack (DEFAULT_ATLAS), the exact atlas family
-- PingPinFrameMixin:SetPinStyle already uses for the live per-ping-type
-- display (Assist/Warning/OnMyWay swap in automatically once a real ping
-- lands) - a purpose-built UI marker glyph, not a spell icon, and
-- thematically exact for a ping feature. Since SetAtlas computes its own
-- clean UVs, the manual E.TexCoords crop from the 2026-09-17 fix is no longer
-- needed at all (it only ever existed to strip a spell icon's own baked-in
-- bevel) - removed. The 1px border treatment is kept, for visual consistency
-- with this addon's other unit-frame indicators.
--
-- The options panel's own tab icon needed a different escape sequence for
-- this: VT:TabIcon only supports a file-path texture markup (|T...|t), not
-- atlases, and rather than change that shared helper (used by every other
-- module with plain file paths), the inline-atlas escape was built directly
-- at this one call site - confirmed via Blizzard's own CreateAtlasMarkup
-- (Blizzard_SharedXMLBase/TextureUtil.lua, fetched via `gh api`, not
-- guessed): |A:atlasName:height:width:offsetX:offsetY|a (note the argument
-- ORDER - height before width, which the source's own format string proves
-- despite CreateAtlasMarkup's own Lua parameter list reading width-then-
-- height; irrelevant here since a square icon's height and width are equal).
```

### Tags

```lua
-- [vt:smart-power-nosign] -- power value, hidden when 0; mana as %, others raw
-- [vt:perhp]              -- health %, hidden when 0/dead/ghost/offline
-- [vt:curhp]               -- current health shortvalue (e.g. "81k"); "Dead" when
--                             dead/ghost, "Offline" (PLAYER_OFFLINE) when disconnected
--                             - checked BEFORE dead/ghost so a disconnected unit always
--                             reads Offline regardless of what alive/dead state it was
--                             frozen in when it dropped
-- [vt:name] / :veryshort / :short / :medium / :long / :fit
--                          -- instance-safe [name:abbrev] equivalent (see below)
-- [vt:marker-name] / :veryshort / :short / :medium / :long / :fit
--                          -- same as the matching vt:name tag, with the unit's raid
--                             target marker icon prepended when one is set (see below)
--
-- NO numeric absorb/heal-absorb tags (deliberately not built, not just missing):
-- in 12.x absorb values are secret even for the player, so a Lua tag can't both
-- "abbreviate (81k)" AND "hide when 0" - AbbreviateNumbers turns a secret 0 into
-- the string "0", TruncateWhenZero hides 0 but won't abbreviate, and you can't
-- branch on a secret value to combine the two. EllesmereUI hits the same wall and
-- renders absorbs as a health-bar overlay instead of text - use ElvUI's own
-- unitframe absorb overlay for this instead of a tag.
--
-- Registered via E:AddTag() / E:AddTagInfo()
-- Tags file loaded LAST in TOC (must come after all other modules)
-- All tag functions run in tainted context (called from ElvUI/oUF UpdateAllElements C chain)
-- TruncateWhenZero handles secret health/power values safely (see taint rules below)
```

#### [vt:name] and friends — instance-safe [name:abbrev]

```lua
-- ElvUI's own [name:abbrev] calls strfind(name, '%s') with NO secret guard. In
-- 12.x, UnitName() returns a SECRET value for enemy units during instance
-- encounters (why ElvUI registers INSTANCE_ENCOUNTER_ENGAGE_UNIT on its own name
-- tags) - every Lua string op inside Abbrev (gsub/strmatch/gmatch/utf8sub) THROWS
-- on a secret, so [name:abbrev] breaks in instances. Abbreviating a secret name is
-- impossible (no C fn abbreviates a secret string) - [vt:name] instead falls back
-- to showing the FULL name when abbreviation isn't safely possible, rather than
-- throwing or blanking. :veryshort/:short/:medium/:long truncate to a fixed
-- character count; :fit auto-truncates to the frame's actual pixel width.
```

#### [vt:marker-name] and friends (2026-09-14) — vt:name with a raid target marker prefix

```lua
-- Added per user request: show the unit's raid target marker (star/circle/
-- diamond/triangle/moon/square/cross/skull) inline before the name, e.g.
-- "{skull} Grellkin" for a marked add, plain "Grellkin" otherwise - a parallel
-- tag family (vt:marker-name, vt:marker-name:veryshort/short/medium/long/fit)
-- rather than a modifier on vt:name itself, since AceGUI/oUF tags are matched
-- by exact registered name - "vt:name:marker:short" would need its own
-- separate E:AddTag call anyway, so a clean parallel family reads better than
-- a combinatorial suffix scheme.
--
-- WRONG, see the 2026-12-11 entry below (it is SecretReturns). Original note: GetRaidTargetIndex(unit) is a plain, never-secret Blizzard global - confirmed
-- via ElvUI's own nameplate RaidTargetIndicator element
-- (Nameplates/Elements/RaidTargetIndicator.lua), which reads it with NO
-- issecretvalue() guard at all even in this exact nameplate/instance context.
-- No new secret-value handling was needed for the marker half of this feature -
-- only the existing vt:name secret-name-fallback rules still apply to the name
-- half, unchanged.
--
-- The icon is Blizzard's own standard inline-icon escape sequence -
-- |TInterface\TargetingFrame\UI-RaidTargetingIcon_<1-8>:0|t - confirmed via
-- ElvUI's own Chat.lua, which pattern-matches this exact format back into a
-- {star}/{skull}/etc. chat token, rather than guessed from memory of the
-- Blizzard icon-string convention.
```

#### REWORKED (2026-11-25): name tags in instances — WrapString for the marker, renderer-side truncation

```lua
-- User report: custom name tags broke in instances. Two causes, both from UnitName()
-- being SECRET for enemies in protected content:
--   1. vt:marker-name* did `prefix .. name` - `..` THROWS on a secret string (confirmed
--      via EllesmereUI's own comment: "any Lua op on it (==, .., format) throws").
--      Now C_StringUtil.WrapString(name, prefix, "") - the same C concat oUF's
--      CreateTagFunc and ElvUI's Modern.lua tags use for secret tag returns.
--   2. The truncating variants returned a secret name in full (Lua can't measure/cut it).
--      Now the tag gives its FontString a width box + SetWordWrap(false) while the name
--      is secret, so the RENDERER ellipsizes it (EllesmereUI's approach: "FontString
--      width boxes ellipsize in the renderer, which also works on SECRET enemy names").
--      Box = chars x 0.55 x font size (fixed lengths) or health-bar width (:fit; :fit
--      keeps the box for plain names too). Plain names still use Abbrev+ShortenString.
-- The FontString is found via a hooksecurefunc on oUF's frame-metatable Tag/Untag
-- (installed from E.oUF:RegisterInitCallback on the first spawned frame), which records
-- fs -> spec. Only a tag string that is JUST the vt name tag (+ *color* tags) gets a
-- box; "[level] [vt:name:short]" keeps the old full-name behavior for secret names.
-- JustifyH is derived from the fs's own anchor point (LEFT/RIGHT/CENTER) and the
-- original justify/word-wrap are restored when the box is removed (SetWidth(0)).
-- Abbreviating a secret name ("S. W. Doctor") remains impossible.
-- NOT YET LIVE-CONFIRMED (no Lua interpreter on this machine either - ParseBoxSpec was
-- only checked by reading). Check in a dungeon: a long enemy name on vt:name:short /
-- :fit ends in "...", vt:marker-name shows the skull before a secret name, no errors.
```

#### BUG (fixed 2026-12-11): marker-name showed no marker in instances - GetRaidTargetIndex is SECRET there

```lua
-- User report: "in instances, the marker-name tags don't work". The 2026-09-14 claim above
-- ("GetRaidTargetIndex is a plain, never-secret global") is WRONG: Blizzard's
-- RaidMarkersDocumentation.lua marks it SecretReturns = true. In instances the index is
-- secret, and WithMarker's `if IsSecret(index) then return name end` silently dropped the
-- marker. Fix: build the icon in C - WrapString(TruncateWhenZero(index), "|T...Icon_",
-- ":0|t") then WrapString(name, icon, "") (both AllowedWhenTainted); plain index + plain
-- name still uses a plain `..`. Only `index == nil` is tested in Lua.
-- Also, per the same request ("should work exactly as elvui name:short/veryshort/etc"),
-- vt:marker-name* no longer reuse vt:name*: they mirror ElvUI's [name]/[name:<len>]
-- (UnitName -> E:ShortenString(name, len), no Abbrev, no dots, full name when secret) and
-- get no renderer width box (ParseBoxSpec only matches vt:name:*). vt:name* is unchanged.
-- NOT YET LIVE-CONFIRMED.
```

#### BUG (fixed, 2026-08-25): [vt:curhp]/[vt:perhp] showed a stale HP for disconnected group members

```lua
-- Reported: "the thing that says dead and formats number when alive" (i.e.
-- [vt:curhp], used across party/raid/target/focus per the user's live
-- SavedVariables) should also show "Offline" instead of a leftover HP number or
-- Dead label when someone disconnects. Confirmed via the user's own live
-- SavedVariables (WTF/Account/<ACCT>/SavedVariables/ElvUI.lua) that [vt:curhp]
-- and [vt:perhp] are the tags actually wired to health text_format across most of
-- their frames - this file's own Tags section had gone stale (still listed a
-- removed [vt:absorbs]/[vt:healabsorbs] pair and never mentioned vt:curhp/vt:perhp/
-- vt:name at all), so identifying "the thing" required reading the live config
-- rather than trusting this doc.
--
-- FIX: both tags now check UnitIsConnected(unit) FIRST, before the existing dead/
-- ghost check - a disconnected unit's dead/alive state is whatever it was frozen
-- at the moment it dropped, not meaningful info, so Offline always wins over Dead.
-- UnitIsConnected is a plain, safe boolean API, same class as UnitIsDeadOrGhost -
-- no secret-value concern. [vt:curhp] returns PLAYER_OFFLINE (the same Blizzard
-- global raid/guild frames use for this exact case - added to .luacheckrc
-- alongside DEAD, which was already there); [vt:perhp] blanks (nil) on offline,
-- matching its existing blank-on-dead behavior rather than introducing a new
-- "show text" behavior for a tag whose whole design is "just the number or
-- nothing".
```

### FCT (Floating Combat Text)

```lua
-- Overrides WorldTextScale_v2 and WorldTextScreenY_v2 on every login
-- Applied via SetCVar / C_CVar.SetCVar
```

### BlizzardTweaks

```lua
-- Boss Banner: "BossBanner" (confirmed real, default OFF) unregisters ALL its
--   events when the toggle is on, per BossBannerToast.lua's own real source -
--   see its own section below for why this is safe. "EncounterBannerFrame" /
--   "BossDefeatedBannerFrame" (confirmed NOT real frame names in the current
--   client - kept as harmless no-op legacy entries) still use the older
--   HookScript OnShow → Hide approach, since their safety was never verified.
--   CinematicFrame is NOT touched by any of this - a prior version of this
--   line said otherwise, stale doc, fixed 2026-09-01.
-- M+ End Banner: TryHideMPlusBanner() — SUSPENDED 2026-09-01 (emptied to a no-op,
--   see BlizzardTweaks.lua's own comment there) after a live tooltip regression;
--   see its own section below. Default was flipped false -> true 2026-08-28 (user
--   request: "hide the end of m+ panel"); that default is untouched, only the
--   frame-hiding behavior itself is currently inert.
-- WQ Popup: event-based (SUPER_TRACKING_CHANGED, zone events) — NO broad UIParent scan
-- UIWidgetBelowMinimapFrame: intentionally EXCLUDED — hiding it taints Blizzard's
--   UIWidget layout system causing 600+ LayoutFrame.lua errors
-- Event Toasts: EventToastManagerFrame hooks
-- Info Panel reanchor: SetPoint above health bar
-- Non-target nameplate alpha: NAME_PLATE_UNIT_ADDED + PLAYER_TARGET_CHANGED listeners
--   that SetAlpha on plate.unitFrame (ElvUI 16 removed NP:PlateFade, so nothing
--   fades the plate back afterwards)
-- Target/Focus nameplate texture: hooksecurefunc(NP, "Update_StatusBars") plus our
--   own NAME_PLATE_UNIT_ADDED/REMOVED + target/focus listeners (ElvUI 16 removed
--   NP:PostUpdateAllElements) - see the ElvUI 16.0 audit entry below.
```

#### FIX (2026-09-06): Boss Banner switched to UnregisterAllEvents() — a strictly safer technique than Hide()

```lua
-- User downloaded a separate ElvUI-plugin addon (LuckyoneUI) to compare feature
-- implementations against this one. Its Blizzard.lua hides BossBanner with one
-- line - frame:UnregisterAllEvents() - instead of hooking Show/Hide. Verified
-- independently against Blizzard's own real source
-- (Blizzard_FrameXML/BossBannerToast.lua, fetched via `gh api`, not copied
-- blind) before adopting: BossBanner registers exactly two events (BOSS_KILL,
-- ENCOUNTER_LOOT_RECEIVED) in its own OnLoad, and nothing else in the game
-- depends on it ever receiving them - no loot mechanics live in that file, it
-- only decides what to animate/display (the actual loot is already granted
-- elsewhere regardless of whether this toast ever shows).
--
-- If it never hears BOSS_KILL, it never calls TopBannerManager_Show for
-- itself, so it never queues an appearance at all - nothing left to fight.
-- This is strictly safer than the old HookScript("OnShow") -> Hide()
-- approach, which lets the whole animation/queue machinery actually start
-- before reacting - exactly the "reach into a frame's own lifecycle from
-- outside it" risk class this file has hit before (the WQ Popup ticker's
-- ObjectiveTrackerTopBannerFrame bug, the M+ End Banner's own history below).
--
-- Toggles both ways so turning the option off live restores native behavior:
-- RegisterEvent("BOSS_KILL")/RegisterEvent("ENCOUNTER_LOOT_RECEIVED") again is
-- a complete restore, since OnLoad's other one-time setup (self.pendingLoot,
-- self.baseHeight) already ran once and persists on the frame regardless of
-- event registration state.
--
-- Only applied to "BossBanner" specifically - "EncounterBannerFrame" and
-- "BossDefeatedBannerFrame" were confirmed (via the same source search) to
-- not exist as real frame names in the current client at all, so their
-- existing Hide()-based fallback (which already just no-ops on a nil frame)
-- was left untouched rather than given a technique swap nobody could verify.
```

#### FEATURE EXTENDED (2026-09-06): Target/Focus Nameplate Texture — added target support, switched to hooking ElvUI's own update functions

```lua
-- Previously focus-only. Added target support (target wins over focus when
-- both point at the same plate) after comparing against LuckyoneUI's own
-- equivalent feature (NamePlates.lua), a separate ElvUI-plugin addon the user
-- downloaded to cross-reference implementations.
--
-- More important than the feature gap: the OLD design registered its OWN
-- independent listeners on the SAME triggering events ElvUI itself reacts to
-- (PLAYER_FOCUS_CHANGED, NAME_PLATE_UNIT_ADDED/REMOVED) and relied on running
-- AFTER ElvUI's own native texture-set call within that event's dispatch
-- order - the exact "hook the event, hope for favorable ordering" mistake
-- already fixed elsewhere in this codebase for a real, confirmed bug
-- (LossOfControl's font race - two addons hooking the same SetUpDisplay call,
-- whichever registered last wins; CastColors' color caching) by hooking the
-- SETTER itself instead of the triggering event.
--
-- FIX: hooksecurefunc on ElvUI's OWN NamePlates update functions, confirmed to
-- exist with this signature/behavior in our own actually-installed ElvUI
-- (Game/Shared/Modules/Nameplates/Nameplates.lua), not assumed from
-- LuckyoneUI's version alone:
--   NP:Update_StatusBars()                  -- whole-module texture refresh
--   NP:PostUpdateAllElements(event)          -- per-plate, on NAME_PLATE_UNIT_ADDED
--   NP:NAME_PLATE_UNIT_REMOVED(event, unit)  -- per-plate cleanup
-- Our write now always happens strictly after whatever ElvUI itself just did
-- for that update, regardless of registration order. NOT confirmed this was
-- ever actually glitching in practice (no live report before this pass) - the
-- same latent risk class already proven to matter elsewhere, closed the same
-- proven way rather than left alone because nothing had complained yet.
--
-- PLAYER_TARGET_CHANGED/PLAYER_FOCUS_CHANGED still get their own direct
-- listener calling our update function ourselves - PostUpdateAllElements only
-- fires for NAME_PLATE_UNIT_ADDED, not when an EXISTING plate becomes/stops
-- being your target/focus without being re-added. Not a race here: ElvUI
-- never resets the statusbar texture just because selection changed, only on
-- an actual new plate or a full refresh - so a plain independent listener
-- calling our own write is safe, unlike the NAME_PLATE_UNIT_ADDED case above.
--
-- Rewritten to a proper diff-based reconciliation (desired-this-pass vs.
-- already-applied, keyed by unitFrame) instead of a single "last styled
-- plate" upvalue, so it scales cleanly to N special units instead of just one.
--
-- SUPERSEDED 2026-10-14 for the PostUpdateAllElements/NAME_PLATE_UNIT_REMOVED
-- hooks (see the ElvUI 16.0 audit entry right below) - only the Update_StatusBars
-- hook survives; per-plate refresh moved to our own listeners.
```

#### ElvUI 16.0 audit (2026-10-14): init error "hooksecurefunc(): PostUpdateAllElements is not a function" + what else was re-verified

```lua
-- Reported on the first login after ElvUI went 15.26 -> 16.00:
--   ElvUI: ValuTools: sub-module init error: BlizzardTweaks.lua:930:
--   hooksecurefunc(): PostUpdateAllElements is not a function
-- Root cause (installed Nameplates.lua vs a v15.26 copy fetched with
-- `gh api -H "Accept: application/vnd.github.raw" repos/tukui-org/ElvUI/contents/<path>?ref=v15.26`
-- and diffed CR-stripped; the `compare` API reports +0/-0 stats for modified
-- files and is useless for this): ElvUI 16 deleted NP:PostUpdateAllElements,
-- NP:PlateFade, NP:ScalePlate and NP:UpdateNumPlates, and the profile key
-- nameplates.fadeIn. The oUF nameplate driver now captures the handlers BY
-- VALUE at init -
--   driver:SetAddedCallback(NP.NAME_PLATE_UNIT_ADDED)
--   driver:SetRemovedCallback(NP.NAME_PLATE_UNIT_REMOVED)
--   driver:SetTargetCallback(NP.PLAYER_TARGET_CHANGED)
-- - so hooksecurefunc(NP, "NAME_PLATE_UNIT_REMOVED", ...) after init compiles and
-- never fires (it was a silent no-op even before the init error aborted the
-- sub-module). pcall around an install like this would only have hidden it.
--
-- FIX (BlizzardTweaks.lua):
--   * Kept hooksecurefunc(NP, "Update_StatusBars") - still exists, still the only
--     ElvUI call that re-sets a plate's health texture after construction
--     (Health.lua sets it once in Construct_Health; NAME_PLATE_UNIT_ADDED never
--     touches it).
--   * Dropped the PostUpdateAllElements and NAME_PLATE_UNIT_REMOVED hooks. The
--     existing `ev` frame now also registers NAME_PLATE_UNIT_ADDED/REMOVED and
--     coalesces them into ONE C_Timer.After(0, ApplyAllTextures) per frame.
--     ApplyAllTextures' reconcile already restores any unitFrame in styledPlates
--     that is no longer target/focus, so a pooled plate that got removed is put
--     back to ElvUI's texture on the next pass without a REMOVED-specific hook.
--   * Deleted the dead C_Timer.After(3) NP.PlateFade hook in the non-target-alpha
--     block (it was guarded `if not NP.PlateFade then return end`, i.e. already a
--     silent no-op). ElvUI 16 has no enemy-plate fade-in; oUF's Fader element is
--     only enabled for the player's own plate (NP:Update_Fader is called only when
--     `nameplate == NP.PlayerFrame`), so a plain SetAlpha on plate.unitFrame sticks.
--     ApplyAlphaToUF's FadeObject patch is kept (harmless, generic E:UIFrameFade
--     field) but nothing in ElvUI 16 sets it on enemy plates anymore.
--
-- RE-VERIFIED against v16.00 source, no change needed:
--   * Every ElvUI function ValuTools hooks still exists with the same arguments:
--     E:Auras_UpdateButton(container, button), E:Auras_UpdateLayout(container),
--     E:UpdateMedia, E:UpdateFrameTemplates, E:UpdateBackdropColors (inside a
--     do-block, grep for `^function E:` misses it), UF:Configure_HealthBar/
--     Configure_Power/Configure_InfoPanel/Configure_CustomTexts, UF:SetStatusBarColor,
--     NP:Castbar_CheckInterrupt, UF.GetInterruptColor(castbar, db, unit),
--     NP:NamePlateCallBack (byte-identical to 15.26, so the BlizzardTweaks token
--     guard around it is still valid).
--   * ElvUI's modern-aura/AuraContainer code paths moved from `E.Retail` to
--     `E.Modern` (= E.Retail or E.Forever, Initialize.lua). ValuTools only ships on
--     mainline so its few `E.Retail` checks
--     (ClassResources) stay correct; do not "port" them to E.Modern.
--   * E:Auras_UpdateLayout still has NO lineSpacing fallback (layout.lineSpacing =
--     container.lineSpacing, elementSpacing = E:Auras_GetSpacing(container)), so
--     AddonTweaks' auraLineSpacingFix is still needed. Default filterLists for
--     player/party/raid debuffs are unchanged (E.filterMax = 8 groups, same group1..5
--     strings), so playerDebuffGroupingFix's token-intersection merge still applies.
--   * E:CoroutineUpdate gained a `finish` arg BEFORE `limit` and now uses a ticker
--     per function (0.1s) - ValuTools never calls it directly (grep), only hooks the
--     functions that start it (UpdateMedia/UpdateFrameTemplates/UpdateBackdropColors).
--
-- Things that changed in 16 and are worth a LIVE check next login (static read says
-- fine, no live confirmation yet):
--   * Aura containers are now created HIDDEN (E:Auras_Create calls container:Hide()
--     and hooks Show/Hide). E:Auras_SetContainer/SetHighlight/SetIndicator return
--     early with container.needsGroups/needsHighlight/needsIndicator = true until the
--     container is shown; the Show hook (E.Auras_Show) then builds the groups.
--     Unit frames hook their own Show/Hide (UF.Show/UF.Hide in UF:AfterStyleCallback)
--     and call E:Auras_ToggleActive on every Auras/Buffs/Debuffs/AuraWatch/AuraBars/
--     AuraHighlight container. DetachedDebuffs only re-anchors the player Debuffs
--     container (never reparents it), so it keeps following the player frame's
--     visibility exactly like before; its debounced UF:Configure_Auras(player,
--     "Debuffs") rebuild still works whether the container is shown (builds now) or
--     hidden (builds on next Show).
--   * UF:Configure_Auras no longer calls auras:Show()/SetEnabled() on Modern - it
--     sets auras.allowEnable and lets E:Auras_ToggleEnable decide. Only matters if a
--     future VT feature wants to force a container visible: set allowEnable, don't
--     call Show() on it yourself.
--   * Party/raid (E.AuraGroupHeaders) containers are disabled+hidden by
--     E:Auras_ToggleEnable whenever E:Auras_AssistUnit finds the unit not visible
--     (UnitIsVisible) or not assistable (UnitCanAssist); highlight containers also
--     need canReach (UnitCanAssist with the range args). Re-evaluated from the
--     per-container events frame (GROUP_ROSTER_UPDATE, UNIT_IN_RANGE_UPDATE,
--     UNIT_DISTANCE_CHECK_UPDATE, UNIT_CONNECTION/FACTION/PHASE/FLAGS). This is
--     ElvUI's own gating - expect party/raid debuff icons to disappear for members
--     outside render distance, which is NOT a ValuTools bug (compare BuffReminders'
--     BuildValidUnitCache history: aura DATA is readable for out-of-range members,
--     ElvUI just chooses not to show it).
--   * SetAuraBorder/ClearAuraBorder -> button:AddDispelTypeTexture/ClearDispelTypeTextures
--     (Enum.CustomAuraButtonDispelTypeTextureStyle). ValuTools never touched either.
--   * E.Libs.Dispel:GetBadList() and the BadDispel debuff color were removed - not
--     referenced anywhere in ValuTools (grep).
--   * Blizzard deprecated GetWeaponEnchantInfo in 12.1.0 (compat shim only); ValuTools
--     now uses C_PaperDollInfo.GetTemporaryEnchantmentInfo everywhere - see the
--     "API modernization + perf pass (2026-10-14)" entry in the BuffReminders section.
```

#### BUG (SUSPENDED, not yet confirmed): M+ End Banner hide correlates with tooltips silently breaking

```lua
-- Reported 2026-09-01: "everytime I quit an instance it fails back with no
-- errors but I don't see tooltip anymore" - reproduced cleanly: tooltips work
-- after /reload, work through an entire M+ run, then stop the moment the run
-- ends and the player ports back to capital. No BugSack error at all, either
-- time it was checked.
--
-- Two candidates were live around the same time. AddonTweaks' TopCenterWidget
-- Fix 7 (see that module's own section) was suspected FIRST and reverted, but it
-- was only ever active for a few minutes before the revert - it doesn't explain
-- an "everytime" pattern by itself. TryHideMPlusBanner() has been live (default
-- ON since 2026-08-28) for several days across many M+ completions, and fires on
-- exactly the reported trigger, CHALLENGE_MODE_COMPLETED, every single time -
-- a much stronger match for "everytime I quit an instance."
--
-- ROOT-CAUSE THEORY (not proven - no error to confirm it, unlike the precedent
-- below): the old implementation called frame:Hide() directly on
-- ChallengeModeDungeonCompleteFrame/ChallengeModeBannerFrame, both from an
-- OnShow hook and immediately if already shown. This addon already has one
-- CONFIRMED instance of the same shape of bug: the WQ Popup ticker's original
-- attempt called Hide()/StopBanner() directly on ObjectiveTrackerTopBannerFrame
-- and desynced its container-framework bookkeeping REGARDLESS of taint (see
-- that section below) - reaching into a Blizzard frame's Show/Hide lifecycle
-- from outside the system that manages it, not necessarily a taint/secret-value
-- problem at all. Not confirmed to be the SAME mechanism here (that case threw
-- real errors; this one doesn't), but the same class of risk.
--
-- NOT swapped to SetAlpha(0) - the WQ Popup section's own proven fix for THAT
-- specific frame - without independent verification first. EllesmereUI's own
-- source (StripTextures helper, EllesmereUIQuestTracker_Skin.lua) documents
-- SetAlpha(0) as ALSO capable of tainting Blizzard-owned pooled objects,
-- alongside SetTexture(nil) - "worked for one frame" doesn't establish it's
-- safe for a structurally different one (a celebration banner vs a quest-
-- tracker texture region). Shipping a second unproven fix while the first
-- candidate is still unconfirmed is exactly the mistake to avoid here.
--
-- FIX (temporary): TryHideMPlusBanner() emptied to a no-op - the frame is never
-- touched at all right now, not even read. The old body (HookScript("OnShow",
-- ...) + an immediate Hide()) and the MPLUS_BANNER_FRAMES/IsMPlusBannerEnabled
-- helpers it used are deleted, not commented out (git log -p
-- -S"MPLUS_BANNER_FRAMES" recovers them) - matching this addon's own convention
-- against inline dead code. The options-panel toggle (Hide M+ End Banner) is
-- left in place but its desc now says it's temporarily inert, so the setting
-- isn't silently misleading.
--
-- NOT YET CONFIRMED either way. Needs one of: (a) tooltips keep working across
-- several more M+ completions with this code inert, which would confirm this
-- was the cause; or (b) tooltips break again even with this suspended, which
-- would clear this candidate and mean the search continues elsewhere (WindTools/
-- ElvUI's own tooltip code have both broken before - see the taint entries in
-- AddonTweaks). Do not re-enable by restoring the old Hide()-calling body without
-- a genuinely safer technique AND live confirmation - guessing twice in a row on
-- this exact symptom is the mistake being avoided here.
```

#### RE-ENABLED (2026-09-06): suspicion cleared by a fix landing elsewhere, shipped with SetAlpha(0) instead of Hide()

```lua
-- User reported the banner still showing at the end of M+ runs (the expected,
-- known consequence of the suspension above, not a new bug - they'd simply
-- forgotten it was suspended). Re-enabling was reasonable this time for two
-- independent reasons that didn't exist back on 2026-09-01:
--
-- 1. The real cause of the tooltip regression has since been found and fixed
--    (AddonTweaks' GameTooltip_ClearWidgetSet guard) - CONFIRMED live, twice,
--    catching real throws via its own suppressed-error prints. Several M+
--    completions have happened since with this banner-hide suspended AND that
--    guard active, tooltips holding up fine throughout - consistent with the
--    guard being the actual fix all along, not this frame.
--
-- 2. Even if this frame WAS somehow also involved, that same guard is now a
--    live safety net for exactly this taint class - if hiding the banner ever
--    triggers it again, the guard catches and reports it instead of tooltips
--    silently breaking. That's a materially different risk position than when
--    this was first suspended blind.
--
-- Shipped with SetAlpha(0) instead of the original Hide() - the one technique
-- already proven safe elsewhere in this file for "don't enter a Blizzard-
-- managed frame's Show/Hide lifecycle from outside it" (the WQ Popup ticker's
-- own fix, immediately below). Not risk-free in isolation (EllesmereUI's own
-- source documents SetAlpha(0) as also capable of tainting a pooled object in
-- some cases), but between the technique swap and the safety net now in
-- place, this is a meaningfully different bet than a blind re-enable would be.
--
-- If a "GameTooltip_ClearWidgetSet threw (suppressed)" print ever correlates
-- with an M+ completion again, suspend this immediately - that's confirmation,
-- not something to re-investigate from scratch.
```

#### REWRITTEN (2026-09-11): "doesn't show, then flashes before disappearing" — SetAlpha(0) lost a write race against Blizzard's own reveal animation

```lua
-- User report matched a very specific shape: the banner briefly doesn't show,
-- then flashes into view, then disappears again a few seconds later - not a
-- clean "still fully visible" regression, and not "works correctly" either.
--
-- ROOT CAUSE (confirmed via Blizzard's real source,
-- Blizzard_ChallengesUI/Mainline/Blizzard_ChallengesUI.lua, fetched via
-- `gh api`, not guessed): ChallengeModeCompleteBannerMixin:PlayBanner() calls
--   self:Show();
--   self.AnimIn:Play();
--   ...
--   self.AnimOutTimer = C_Timer.NewTimer(self.timeToHold, GenerateClosure(self.PerformAnimOut, self));
-- self.timeToHold is 8 seconds. Our HookScript("OnShow", ...) -> SetAlpha(0)
-- correctly fires the INSTANT Show() runs (matching the symptom's first half -
-- "doesn't show"), but AnimIn (a native AnimationGroup) starts playing
-- immediately after and animates alpha through its own reveal sequence -
-- overwriting our one-time SetAlpha(0) call the moment it starts (the
-- "flashes" half). Blizzard's own AnimOutTimer then naturally dismisses it via
-- PerformAnimOut ~8s later regardless of anything we did (the "before
-- disappearing" half) - our fix was never actually suppressing anything past
-- that first instant, it just delayed the reveal by one frame.
--
-- This is the EXACT same failure class already confirmed elsewhere in this
-- file for a DIFFERENT banner: the WQ Popup section's own "banner's own
-- fly-to-tracker animation still visible after the popup itself was hidden"
-- saga (below) - a native AnimationGroup wins the per-frame write race against
-- a Lua-side SetAlpha(0) asserted only once. That saga's own conclusion (racing
-- alpha via OnUpdate and hooking SetAlpha directly were BOTH tried and
-- confirmed ineffective there) is why this fix does not attempt either of
-- those techniques again here.
--
-- FIX: same technique already proven for Boss Banner earlier in this file -
-- prevent the SHOW from ever being triggered at all, by unregistering the ONE
-- event ChallengeModeCompleteBannerMixin:OnLoad() registers on itself
-- (CHALLENGE_MODE_COMPLETED), rather than reacting to Show() after the fact.
-- If it never hears the event, it never calls TopBannerManager_Show/
-- PlayBanner/Show()/AnimIn:Play() at all - nothing left to fight, and (unlike
-- a raw Hide()) no risk of desyncing its own container/animation bookkeeping,
-- the same class of risk already documented for the WQ Popup's
-- ObjectiveTrackerTopBannerFrame.
--
-- ChallengeModeCompleteBanner belongs to the lazily-loaded Blizzard_ChallengesUI
-- addon (unlike BossBanner, always-loaded base FrameXML), so the event
-- unregistration has to survive it not existing yet at this addon's own
-- init() - retried the same way this file's own InstallNameplateTokenGuard
-- handles its own lazy dependency (immediate attempt, staggered C_Timer
-- retries, PLAYER_ENTERING_WORLD), plus an ADDON_LOADED catch specifically for
-- Blizzard_ChallengesUI - the single most reliable trigger, since completing
-- a key requires having already opened the M+ keystone UI that pulls this
-- addon in. Toggles both ways (RegisterEvent/UnregisterEvent) so turning "Hide
-- M+ End Banner" off live restores native behavior immediately.
--
-- The GameTooltip_ClearWidgetSet safety net from the entry above is untouched
-- and still live - this fix doesn't touch tooltip/widget code at all, it just
-- stops the banner from ever entering its show/animate pipeline in the first
-- place, which is strictly less invasive than either the old SetAlpha(0)-on-
-- OnShow technique or a raw Hide() would have been.
```

#### BUG (fixed, same day): the rewrite above only ever protected the 2nd+ completion in a session — the first one always showed in full

```lua
-- User re-reported almost immediately: "end of M+ panel showing completely
-- again... not flashing... almost like disabled" - a materially different
-- symptom from the flash bug the rewrite above fixed (that one showed
-- briefly-then-flashed-then-vanished; this one showed the full native
-- banner for its whole natural 8s hold, as if the addon weren't touching it
-- at all).
--
-- Checked the SavedVariables backup (gvMasse/wow-wtf, synced the same day)
-- before assuming anything about the DB: E.db.ValuTools.blizzardTweaks.
-- mPlusBanner is absent from the account's ElvUI.lua entirely, which per
-- this file's own established "verify config" lesson means it's inheriting
-- the default (true = hide it), not disabled - ruled out a config gap
-- before looking at the code.
--
-- ROOT CAUSE (confirmed via Blizzard's real live source,
-- Blizzard_Game/Mainline/EventImplementation.lua and
-- Blizzard_ChallengesUI/Blizzard_ChallengesUI_Bootstrap.lua, fetched via
-- `gh api`, not guessed): the frame's OWN CHALLENGE_MODE_COMPLETED
-- registration - the ONE thing the rewrite above unregisters - only governs
-- dispatch AFTER Blizzard_ChallengesUI has already loaded once. The actual
-- trigger for the FIRST completion of any session is a completely separate,
-- always-loaded dispatcher:
--   function GameEvent.HandleChallengeModeCompleted(dispatcher, event, ...)
--       ChallengeModeCompleteBanner_OnChallengeModeCompleted(event, ...);
--       dispatcher:UnregisterEvent("CHALLENGE_MODE_COMPLETED");  -- one-shot
--   end
--   function ChallengeModeCompleteBanner_OnChallengeModeCompleted(event, ...)
--       if ChallengeMode_LoadUI() then
--           ChallengeModeCompleteBanner:OnEvent(event, ...);  -- PLAIN CALL
--       end
--   end
-- ChallengeMode_LoadUI() lazy-loads Blizzard_ChallengesUI - which is what
-- creates ChallengeModeCompleteBanner and runs its OnLoad -> RegisterEvent
-- in the first place - and then :OnEvent(...) is invoked as an ordinary
-- method call, completely bypassing whatever the frame's own event
-- registration state is. Our own UnregisterEvent call DOES run first
-- (ADDON_LOADED fires synchronously inside LoadAddOnWithErrorHandling,
-- before ChallengeMode_LoadUI() returns to its caller) and DOES take real
-- effect - it's just irrelevant to this one call, since it was never
-- reached through event dispatch to begin with. The dispatcher's own
-- self-unregister means this bootstrap path fires exactly once per
-- session - every later completion genuinely does route through the
-- frame's (by then correctly unregistered) own registration, which is
-- exactly why the rewrite above looked complete: it IS complete, for every
-- completion except the very first one in a fresh session.
--
-- FIX: wrap the bootstrap global itself -
-- ChallengeModeCompleteBanner_OnChallengeModeCompleted, defined in the
-- eagerly-loaded Bootstrap.lua stub (not the lazy Mainline addon, so it
-- exists far earlier and more reliably than ChallengeModeCompleteBanner
-- itself does) - the same safe "plain, addon-extensible global function"
-- category as the SetItemRef/ToggleLootHistoryFrame wraps in
-- LootRollHistory.lua, not a secure/protected method:
local challengeBannerBootstrapWrapped = false
local function WrapChallengeBannerBootstrap()
    if challengeBannerBootstrapWrapped then return true end
    local orig = _G.ChallengeModeCompleteBanner_OnChallengeModeCompleted
    if not orig then return false end
    challengeBannerBootstrapWrapped = true
    _G.ChallengeModeCompleteBanner_OnChallengeModeCompleted = function(event, ...)
        if IsMPlusBannerEnabled() then
            if _G.ChallengeMode_LoadUI then pcall(_G.ChallengeMode_LoadUI) end
            return
        end
        return orig(event, ...)
    end
    return true
end
-- When the banner is disabled, still calls ChallengeMode_LoadUI() itself -
-- so Blizzard_ChallengesUI still loads normally (nothing else that depends
-- on it silently breaks) and our existing event-unregister still gets
-- installed for every later completion in the session - but never lets
-- THIS occurrence reach :OnEvent(), so the banner never shows even the
-- first time either. Retried from the exact same init()-time guard
-- (immediate attempt, After(0)/After(2), ADDON_LOADED("Blizzard_ChallengesUI")
-- + PLAYER_ENTERING_WORLD) already in place for the event-unregister fix -
-- both checks are idempotent and cheap, so driving them from one shared
-- retry site is safe even though the bootstrap global should in practice
-- already exist well before the frame does.
--
-- Known, accepted side effect (pre-existing, not introduced by this fix):
-- PlayBanner() is also where Blizzard prints the "timer beaten"/dungeon-
-- score chat messages - suppressing the whole OnEvent call suppresses those
-- too, for every completion including the first, not just the visual
-- banner. This was already true for the 2nd+ completion under the original
-- rewrite; this fix just makes it universal. Not something the user asked
-- to change and not flagged as a problem - documented here in case it's
-- ever reported as "no more keystone-upgraded chat message" down the line.
--
-- NOT YET LIVE-CONFIRMED as of this writing.
```

#### WQ Popup ticker (fixed): repeated polling caused TWO separate bugs

```lua
-- Even the already-mitigated event+ticker design (see the file's own comments on why
-- hooksecurefunc/HookScript were tried and abandoned for this feature) had a second-
-- order problem: WQStartTicker polled every 0.1s for 5s (up to 50 calls) after every
-- triggering event, and that repetition itself caused two confirmed in-game bugs:
--
-- 1. [ADDON_ACTION_BLOCKED] Button:SetPassThroughButtons(), firing LATER when the
--    player opened the world map via a normal keybind (TOGGLEWORLDMAP) - a fully
--    Blizzard-native action nowhere near our code. The un-deferred ClearSuperTrack()
--    call inside the ticker appears to reach synchronously into
--    WorldQuestDataProvider's pin-refresh machinery; that pin FramePool REUSES (not
--    recreates) its Button objects, so taint attaches to those specific objects, not
--    just the immediate call stack. A much later, fully legitimate action reusing a
--    tainted pooled Button still gets blocked, with our addon still named as the
--    cause even though we're nowhere in that later stack. Lesson: WoW taint can
--    persist on a POOLED OBJECT well past the call that caused it - deferring a call
--    via C_Timer only avoids nesting inside the SPECIFIC Blizzard function you're
--    worried about, it does not make the call itself taint-free.
--
-- 2. Blizzard_BonusObjectiveTracker.lua: attempt to index local 'container' (a nil
--    value), ~670x - NOT a taint bug, a plain Lua error, no ValuTools frame in the
--    stack at all. FIRST FIX ATTEMPT (WRONG): assumed this was purely the ticker's
--    REPEATED banner:StopBanner()/banner:Hide() calls racing Blizzard, since the
--    OnShow hook "fires in a non-secure context" was assumed safe. Removing the
--    ticker's copy did NOT fix it - error kept recurring at ~the same rate.
--    ROOT CAUSE (confirmed): the OnShow hook's OWN single StopBanner()/Hide() call is
--    itself enough to break it. "Non-secure context" is about TAINT safety only, a
--    completely different hazard from this one: ObjectiveTrackerTopBannerFrame is
--    managed as a "module" inside Blizzard's generic objective-tracker container
--    framework (moduleToContainerMap/containers/poolCollection, visible in the
--    error's locals) - calling Hide()/StopBanner() on it from OUTSIDE that
--    framework's own control flow desyncs its bookkeeping REGARDLESS of taint,
--    exactly like this project's own UIWidgetBelowMinimapFrame lesson elsewhere in
--    this file (hiding it directly tainted Blizzard's UIWidget layout system, 600+
--    LayoutFrame.lua errors).
--
-- FIX (final): never call Hide()/StopBanner() on this frame AT ALL. Use
-- self:SetAlpha(0) in the OnShow hook instead - suppresses it visually without ever
-- entering Blizzard's Show/Hide lifecycle, so the container framework's bookkeeping
-- is never touched. LESSON: "fires in a non-secure context" only rules out ONE
-- specific hazard (taint) - a frame can still be unsafe to Hide()/Show() directly for
-- an entirely different reason (breaking ITS OWN container/pool bookkeeping). Don't
-- assume a fix for one hazard covers a different one just because both produce a
-- similar-looking crash.
--
-- The ticker's ClearSuperTrack repeat rate was ALSO reduced from 0.1s/5s (50 calls)
-- to 0.5s/2s (4 calls), as a mitigation (not a proven fix) for the SEPARATE
-- ADDON_ACTION_BLOCKED Button:SetPassThroughButtons() error (~21x) described in item 1
-- above - that one is a real taint issue, unrelated to the container-bookkeeping
-- issue in item 2.
```

#### BUG (fixed): "can't click WQ/quests, icons stuck top-left" — the trigger EVENTS fired too often, not just the calls-per-trigger

```lua
-- Reported 2026-09-03: "can't click on WQ, can't click on quests on the side,
-- some WQ icons stuck on the top left of screen when I close [the map]" -
-- happening while the big world map was open and being used, exactly the
-- residual risk this section's own history already flagged ("this reduces
-- exposure... by ~12x; it is a mitigation, not a proven full fix").
--
-- Every previous fix attempt reduced calls-PER-trigger (50 -> 4). Nobody had
-- reduced how often the TRIGGER ITSELF fires. wqEventFrame registered
-- AREA_POIS_UPDATED and QUEST_POI_UPDATE since this feature's very first
-- commit - both fire on ANY area/quest-POI data refresh, which happens
-- constantly while the map is open (panning, zooming, other players' pins
-- updating), completely independent of whether a WQ actually got auto-tracked.
-- Every one of those firings calls WQStartTicker(), which re-runs the
-- taint-risky ClearSuperTrack() up to 4 more times - so heavy map browsing
-- could still rack up many multiples of the "reduced" call count.
--
-- Investigated whether there's a way to PREVENT the auto-track at the source
-- instead of reactively clearing it (which is what actually touches the tainted
-- pin pool) - read Blizzard's real source (QuestUtils.lua,
-- Blizzard_QuestSuperTracking.lua, fetched via `gh api`, not guessed).
-- QuestUtil.AllowAutoSuperTrackQuest already refuses to auto-track a WQ/bonus
-- objective if C_SuperTrack.IsSuperTrackingAnything() is true - i.e. Blizzard
-- itself never steals your tracked quest if you already have ANYTHING tracked.
-- Interesting, but doesn't translate into a safer fix: keeping something always
-- tracked still means calling C_SuperTrack.Set/ClearSuperTracked* ourselves,
-- which is the same class of call already confirmed to reach into the pin pool
-- - swapping "clear" for "set-back-to-previous" doesn't avoid that. No CVar
-- gate for "never auto-track world quests" was found either. This avenue is
-- exhausted for now - the only safe lever left is reducing exposure, not
-- eliminating the underlying risky call.
--
-- FIX: removed the AREA_POIS_UPDATED/QUEST_POI_UPDATE registrations entirely.
-- SUPER_TRACKING_CHANGED (already registered) is the actual "something just got
-- auto-tracked" signal, confirmed via source - the two removed events never
-- carried unique information, only extra firing volume. The remaining triggers
-- (ZONE_CHANGED*, QUEST_WATCH_LIST_CHANGED, TRACKED_QUEST_LIST_CHANGED,
-- SUPER_TRACKING_CHANGED, CONTENT_TRACKING_UPDATE) still cover every case that
-- actually signals a real tracking change, just at zone-transition frequency
-- instead of firing continuously while the map sits open.
--
-- NOT YET LIVE-CONFIRMED. This does not eliminate the underlying pin-pool-taint
-- risk (ClearSuperTrack() is still called, still not proven safe) - it only
-- cuts how often the whole chain fires during the specific scenario reported
-- (map open, browsing). If clicking still breaks with this in place, the next
-- lever to pull is disabling the feature outright (the user was offered this
-- and chose to keep investigating instead) - do not keep narrowing the trigger
-- list indefinitely without new evidence of which specific trigger is still
-- firing.
```

#### BUG (STILL OPEN): banner's own fly-to-tracker animation still visible after the popup itself was hidden

```lua
-- After the alpha=0/0.5s-ticker fix above landed, the user confirmed the popup
-- itself is gone, but described the FULL sequence of how WQ popups normally work:
-- popup -> an animation of it moving/flying toward the objective tracker -> the
-- quest appears in the tracker list. Step 1 is fixed; step 2 (the flight) was
-- still visible. Three attempts so far, in order:
--
-- ATTEMPT 1 (per-frame SetAlpha(0) reassertion, 2s window): a separate OnUpdate
-- driver (wqAlphaDriver, own frame, never set directly on Blizzard's banner) that
-- reasserts SetAlpha(0) every rendered frame, independent of the existing
-- 0.5s/4-call ClearSuperTrack ticker (which MUST stay throttled - calling
-- ClearSuperTrack every frame would reintroduce the ADDON_ACTION_BLOCKED pin-taint
-- bug documented above). Live tracer showed alpha held rock-solid at 0 from
-- t=0.1 through t=1.7, then jumped to ~0.98 and fell (0.98 -> 0.80 -> 0.44)
-- starting exactly at t=1.8 - the animation apparently doesn't even begin until
-- then, well past a naive expectation of "starts immediately".
--
-- ATTEMPT 2 (WRONG - extend the window to 5s): reasoned the animation just starts
-- late, so extend wqAlphaDeadline from 2s to 5s to cover it. A second live tracer
-- run DISPROVED this: alpha broke free at the exact same t=1.8 regardless of a 2s
-- or 5s deadline, so the deadline was never the actual constraint. The tracer's
-- added SlideAnim:IsPlaying() sampling showed it flips to true at t=1.1, ~0.7s
-- before alpha escapes - once a native AnimationGroup is actively driving a
-- property every frame, a competing Lua OnUpdate SetAlpha call is not guaranteed
-- to win that frame's write.
--
-- ATTEMPT 3 (REVERTED - stop SlideAnim directly instead of fighting its output):
-- check SlideAnim:IsPlaying() every tick and Stop() it the moment it's caught
-- playing. On retest this DID fully suppress the animation - alpha held at 0 for
-- an entire 8s trace, slide never observed true. But the world quest then never
-- appeared in the tracker list at ALL. REVERTED: this is the exact failure mode
-- this file's own WQ Popup ticker section already warns about for this frame -
-- ObjectiveTrackerTopBannerFrame is managed as a "module" inside Blizzard's
-- generic objective-tracker container framework, and reaching into its lifecycle
-- from OUTSIDE that framework's own control flow desyncs its bookkeeping
-- regardless of taint (the established lesson was about Hide()/StopBanner();
-- stopping its own AnimationGroup mid-play is the same class of interference -
-- most likely the actual "add quest to tracker" step is wired to this animation's
-- OnFinished callback, which Stop() does not reliably fire). A broken tracker is
-- a strictly worse outcome than a visible cosmetic animation.
--
-- ATTEMPT 4 (REMOVED, CONFIRMED INEFFECTIVE - not a regression): hooked SetAlpha
-- itself via hooksecurefunc, on the theory that it runs synchronously right after
-- the ORIGINAL call regardless of caller, so it would catch the native animation's
-- writes without ever touching Play/Stop/lifecycle - meaningfully safer in kind
-- than Attempt 3. Retest showed the IDENTICAL alpha curve (0.97 -> 0.76 -> 0.38 at
-- t=1.8-2.0) as every run WITHOUT the hook - conclusive evidence hooksecurefunc
-- never intercepted the animation's writes at all. Blizzard's native animation
-- engine almost certainly sets alpha through a C-side path that doesn't route
-- through the addon-visible SetAlpha Lua method, so there was nothing there to
-- hook. Confirmed NOT a regression this time (user: quest still showed in the
-- tracker correctly, just the animation stayed visible) - removed as dead code.
--
-- Prior art checked for a suppression technique specific to this animation:
-- Plumber's ObjectiveTrackerModule.lua (marked unused) confirms Blizzard's tracker
-- framework has a real AddAnim AnimationGroup mechanism for "module added" events,
-- but that's an in-place pulse/glow on a header, a weak match for cross-screen
-- flight. EllesmereUI's quest-tracker files contain no animation-suppression code
-- at all. Neither offered a reusable technique.
--
-- CURRENT STATE (back to Attempt 1's SetAlpha(0)-only reassertion, window left at
-- 5s since the window size was never the actual issue): reliably suppresses the
-- popup itself and holds through most of the transition, but can still lose the
-- per-frame write race against the native animation for a brief window once it
-- starts playing (observed breaking free around t=1.8, settling somewhere past
-- t=2.0). That residual flicker is the accepted tradeoff. Both non-invasive
-- techniques (racing alpha via OnUpdate, hooking SetAlpha directly) are now
-- exhausted and confirmed ineffective; the one technique that DID work visually
-- (Stop()'ing the animation) broke the tracker. Do NOT attempt to touch SlideAnim,
-- or this frame's animation/position/lifecycle in general, again without a way to
-- confirm the add-to-tracker step still completes afterward - Attempt 3 looked
-- fully fixed by every signal observable (alpha, position, chat) and still broke a
-- real feature. The temporary live tracer (WQTraceAnimation) was removed once this
-- investigation reached a conclusive answer; write a fresh one if this is revisited.
```

### AddonTweaks

**Purpose:** fixes for specific third-party addons (Immersion, WaypointUI, TrueStatValues,
ElvUI_WindTools, Details!) plus, more recently, workarounds for ElvUI's OWN Retail-only
regressions in player-frame Debuffs filtering — patched from the outside, without editing
ElvUI (or any other addon's) files directly.

#### Details!: stray unconditional debug print, suppressed by filtering print() itself

```lua
-- Reported 2026-08-25: "Details! (debug) auto swapping." spamming chat on every
-- combat start (pulls, M+ starts, instance-transition combat), with no debug
-- setting visible anywhere in Details' own options to turn it off.
--
-- CONFIRMED via source read (Details/classes/class_instance.lua:1017, inside the
-- SERVER_COMBAT_STARTED handler): the print is NOT actually gated by any debug
-- flag at all, despite the "(debug)" label - it's unconditional inside the event
-- handler whenever detailsFramework.IsAddonApocalypseWow() is true. There is
-- genuinely no in-Details setting to disable it; this is a stray developer print
-- that shipped in a release build.
--
-- hooksecurefunc can't suppress a call - it only runs something AFTER the
-- original, and the message would already have printed by then. The only way to
-- stop it is to filter print() itself for this one exact message string:
local DETAILS_DEBUG_MSG = "Details! (debug) auto swapping."
local origPrint = _G.print
_G.print = function(msg, ...)
    if msg == DETAILS_DEBUG_MSG then return end
    return origPrint(msg, ...)
end
-- Overriding _G.print is a well-established, safe technique for exactly this -
-- print is a plain global Lua convenience function, not a Blizzard secure/
-- protected widget method, a fundamentally different category from "NEVER
-- override a secure C method on GameTooltip" documented elsewhere in this file.
-- Captures whatever print was BEFORE this line runs and always chains to it for
-- every other message, so this coexists correctly with any other addon (BugSack,
-- etc.) that also wraps print, regardless of load order.
--
-- Installed at FILE LOAD TIME (top-level code, not deferred to init()) - combat,
-- and therefore this print, can happen before VT:Initialize() ever runs.
-- Toggle: detailsDebugPrintFix (default true).
```

#### BUG (fixed, CONFIRMED via BugSack): this print() wrapper broke BigWigs' own auto-gossip-selection feature

```lua
-- User reported "BigWigs normally auto accepts some dialogs [for dungeon
-- interactable things]... does not seem to work since our fixes". First
-- suspected a load-order timing race (fixed the Immersion/WaypointUI
-- IsAddOnLoaded one-shot-check gap, a real bug in its own right - see above) -
-- WRONG explanation for THIS symptom, confirmed by a live BugSack capture the
-- user pasted:
--   14x AddonTweaks.lua:48: attempt to compare local 'msg' (a secret string
--   value, while execution tainted by 'ElvUI_ValuTools')
--   in function 'print' <- BigWigs_Core/Core.lua:389 Print() <-
--   BigWigs_Core/BossPrototype.lua:2836 SelectGossipID() <-
--   LittleWigs/Midnight/DenOfNalorakk/Trash.lua:75
--
-- ROOT CAUSE: _G.print is NOT a Details!-exclusive channel - it's the raw Lua
-- print(), called by literally any addon for any reason. BigWigs' own
-- BossPrototype:SelectGossipID (LittleWigs' auto-gossip-selection for dungeon
-- trash mechanics - exactly the "BigWigs auto-accepts dialogs" feature the user
-- meant) calls self:Print(...) -> BigWigs Core's Print() -> the global print(),
-- and in that instanced context the message argument is SECRET. The wrapper's
-- `msg == DETAILS_DEBUG_MSG` then throws - the exact "never compare a secret
-- value directly" mistake this file's own top-level Secret Value Taint section
-- already warns about, just not applied to this one wrapper when it was written.
-- The throw was UNCAUGHT inside SelectGossipID, aborting it mid-execution, so
-- the auto-gossip-select never completed - not a timing issue, this print
-- wrapper was directly breaking a completely unrelated addon's core function
-- every single time it tried to print anything secret.
--
-- FIX: guard the comparison with issecretvalue(), AND pcall the whole decision
-- (defense in depth - this runs on EVERY print() call from EVERY addon in the
-- game, so nothing here may ever propagate into the caller uncaught, even an
-- edge case not anticipated by the guard):
local function FilteredPrint(msg, ...)
    local ok, suppress = pcall(function()
        return IsEnabled("detailsDebugPrintFix") and not issecretvalue(msg) and msg == DETAILS_DEBUG_MSG
    end)
    if ok and suppress then return end
    return origPrint(msg, ...)
end
--
-- LESSON: "overriding _G.print is safe because it's a plain Lua global, not a
-- secure C method" (the reasoning that shipped the original fix) is true for
-- the OVERRIDE MECHANISM itself, but says nothing about what VALUES might flow
-- through it. A global this broadly shared can be handed ANYTHING by ANY addon,
-- including secret values from restricted content - any comparison inside a
-- wrapper on a "just a global function" still needs the same secret-value
-- guards as code that reads aura/combat data directly.
```

#### NOT a VT bug: Details!'s own playerclass.lua secret-key indexing error

```lua
-- Same BugSack paste that surfaced the print() bug above also showed 27x
-- "Details/functions/playerclass.lua:417: attempted to index a table that
-- cannot be indexed with secret keys", via Details' own AceTimer-3.0 callback
-- chain. Zero ValuTools frames anywhere in that stack - this is Details!
-- indexing a table with a secret value somewhere in its own player-class
-- lookup code, unrelated to anything in this addon. Not something to fix here;
-- report upstream to Details! if it recurs.
```

#### REMOVED (2026-10-14): the three GameTooltip widget-set wrappers below were themselves the source of the "tainted by 'ElvUI_ValuTools'" errors

```lua
-- Everything in the next two entries (the GameTooltip_ClearWidgetSet pcall wrap, the
-- GameTooltip_AddWidgetSet pcall wrap and the per-instance widgetContainer:
-- UnregisterForWidgetSet wrap, option gameTooltipWidgetSetFix) is DELETED from
-- AddonTweaks.lua. Kept below only as history. Trigger: a BugSack paste -
--   29x/38x Blizzard_UIWidgetTemplateBase.lua:1638/1694 "arithmetic on a secret number
--        (execution tainted by 'ElvUI_ValuTools')", Setup <- ContinuableContainer callback
--   1327x Blizzard_UIWidgetTemplateTextWithState.lua:35 "arithmetic on local 'textHeight'
--        (secret, tainted by 'ElvUI_ValuTools')", Setup <- ProcessWidget <- a ticker
--   (plus 50x "!BugGrabber insecure scripts exceeded execution limit" = BugGrabber being
--   fed that spam, and an Immersion-only ADDON_ACTION_BLOCKED SetPropagateMouseClicks)
-- Every dumped container had `_vtUnregisterWrapped=true`, a field only our
-- GameTooltip_AddWidgetSet wrapper sets, and one stack (the 'Immersion'-attributed 1694)
-- showed AddonTweaks.lua:187 in the chain between AreaPoiUtil and RegisterForWidgetSet.
--
-- ROOT CAUSE (Blizzard_UIWidgetManager.lua / GameTooltip.lua, Gethe/wow-ui-source `live`):
--   1. GameTooltip_AddWidgetSet is a global called by Blizzard's secure AreaPoiUtil. Once
--      our function sits in that global slot, the execution is tainted by us from the
--      moment secure code reads it, and RegisterForWidgetSet -> ProcessAllWidgets ->
--      ProcessWidget -> widgetFrame:Setup() all run tainted. Secure code may do arithmetic
--      on secret numbers (widget heights/widths derived from secret strings); tainted code
--      throws. The pcall hid the first throw and made the rest look like "someone else's".
--   2. Work started inside that tainted run outlives the pcall. UIWidgetContainerMixin:
--      RegisterTimerWidget creates `self.ticker = C_Timer.NewTicker(TIMER_UPDATE_...,
--      function() for id, widget in pairs(self.timerWidgets) do self:ProcessWidget(...)`
--      from inside Setup (hasTimer widgets such as "Patrols will rotate in: ..."), and item
--      widgets register ContinuableContainer callbacks. Closures created tainted run tainted
--      forever, so each tick/callback throws on its own with NO ValuTools frame in its
--      stack. One hover on a timer pin = hundreds of identical errors.
--   3. The UnregisterForWidgetSet instance wrapper is the same mistake on the OnHide side:
--      GameTooltip_OnHide -> GameTooltip_ClearWidgetSet reads a tainted field on the
--      container, so UpdateWidgetLayout runs tainted.
--   The earlier claim "CONFIRMED WORKING (2026-09-03): suppressed prints tainted by
--   'ElvUI_ValuTools' prove the guard does its job" in the entry below was wrong: those
--   prints were this same mechanism. Replacing a bare global is NOT safer than replacing a
--   frame method when Blizzard's secure code calls it - the "NEVER override a secure C
--   method" pitfall applies to both.
--
-- FIX: removed all three wrappers and the option. A hooksecurefunc post-hook would not
-- taint but cannot catch a throw, so there is no taint-free way to keep this guard.
-- Errors in a paste that name 'Immersion' or 'ElvUI_WindTools' are their addon's own taint
-- (Immersion's Tooltip:SetFocus / pooled tooltip clones, map pin code) and are not
-- fixable here. If tooltips ever break again with Debug-free, ValuTools-free stacks, wrap
-- THAT addon's own entry method in pcall (e.g. Immersion's), never a Blizzard global.
-- Other places in this addon that replace a Blizzard global/method called by secure code
-- (BlizzardTweaks' ChallengeModeCompleteBanner_OnChallengeModeCompleted wrap, AddonTweaks'
-- _G.print filter) have the same theoretical exposure; neither is implicated by any trace so
-- far - look there first if a new "tainted by 'ElvUI_ValuTools'" appears. The same list used
-- to include LootRollHistory's SetItemRef/ToggleLootHistoryFrame/SetLootHistoryFrameToEncounter
-- wraps - those WERE implicated by a trace (36x/176x loot history tooltip errors) and are
-- gone, see the LootRollHistory section. NOT live-confirmed (no client access): after a
-- /reload the ValuTools-attributed widget errors should be gone.
```

#### FIX (REMOVED 2026-10-14, see above): GameTooltip_ClearWidgetSet — Blizzard-side secret-number bug caused "no tooltips" after M+ runs

```lua
-- Investigation for "no tooltips" (see BlizzardTweaks' own M+ End Banner section,
-- SUSPENDED the same day chasing a different, unconfirmed candidate) got real
-- evidence this time: user pasted a live BugSack error, 776x in one session:
--   Blizzard_SharedXML/LayoutFrame.lua:491: attempt to compare a secret number
--   value (execution tainted by 'Immersion')
--   ... DefaultWidgetLayout (Blizzard_UIWidgetManager.lua:213)
--   ... layoutFunc (GameTooltip.lua:584) ... UpdateWidgetLayout (:606)
--   ... UnregisterForWidgetSet (:295) ... GameTooltip_ClearWidgetSet (GameTooltip.lua:614)
--
-- CONFIRMED NOT caused by ValuTools: zero ValuTools frames in the stack, taint
-- explicitly attributed to 'Immersion'. Read Immersion's own installed source to
-- find the trigger: Components/Tooltip.lua's Tooltip:SetFocus() calls
-- GameTooltip_ShowCompareItem(parent) on a pooled GameTooltip-template clone
-- (Logic/Inspector.lua's tooltipFramePool, inherit='ImmersionItemTooltipTemplate')
-- - showing/hiding one of these with secret widget data at the wrong moment is
-- Immersion's specific trigger for a Blizzard-side bug, not an Immersion bug per
-- se: this file's own TrueStatValues fix ALREADY reasoned about not causing this
-- exact throw itself (see that section's "NB: we deliberately do NOT override
-- GameTooltip.GetFrameLevel" comment, which names HandyNotes map pins as another
-- possible trigger) - LayoutFrame.lua:491 is missing an issecretvalue() guard on
-- Blizzard's own side, and ANY addon showing a tooltip with secret widget data
-- can hit it.
--
-- MECHANISM (confirmed via Blizzard's live source, fetched via `gh api`, not
-- guessed): GameTooltip_ClearWidgetSet(self) is called from GameTooltip_OnHide
-- (self) - the shared OnHide script for EVERY GameTooltip-type frame, including
-- the MAIN _G.GameTooltip, not just Immersion's clones:
--   GameTooltip_ClearMoney(self); GameTooltip_ClearStatusBars(self);
--   GameTooltip_ClearProgressBars(self); GameTooltip_ClearWidgetSet(self); -- throws here, uncaught
--   TooltipComparisonManager:Clear(self); GameTooltip_HideBattlePetTooltip();
--   if self.ItemTooltip then EmbeddedItemTooltip_Hide(self.ItemTooltip) end
--   self:ClearPadding(); ...
-- An uncaught throw here ABORTS every line after it in OnHide, every time it
-- fires. 776x in one session plausibly leaves GameTooltip's internal bookkeeping
-- (padding, embedded item tooltip, comparison manager) accumulating inconsistent
-- state until a later Show() simply fails to render correctly - no NEW error
-- required for that, which fits "tooltips just stop showing, no error" better
-- than a theory that would need to keep throwing to matter.
--
-- FIX: pcall-wrap GameTooltip_ClearWidgetSet itself, not any specific triggering
-- addon - it's the outermost point in the chain that is a plain, addon-
-- extensible global function (same safe category as the print()/SetItemRef/
-- ToggleLootHistoryFrame wraps elsewhere in this file), NOT the "NEVER override
-- a secure C method on GameTooltip" category the TrueStatValues comment warns
-- about (a bare global function, not a method ON a frame object). NEVER
-- inspects or compares the arguments - just calls the original inside pcall -
-- so this can't repeat the Details! print() wrapper's exact mistake (comparing
-- a possibly-secret value directly):
local origGameTooltipClearWidgetSet = _G.GameTooltip_ClearWidgetSet
_G.GameTooltip_ClearWidgetSet = function(...)
    local ok, err = pcall(origGameTooltipClearWidgetSet, ...)
    if not ok then E:Print("...threw (suppressed): " .. tostring(err)) end -- rate-limited 10s
end
-- Installed at FILE LOAD TIME, not deferred to init() - tooltips can fire before
-- VT:Initialize() ever runs. Toggle: gameTooltipWidgetSetFix (default true).
--
-- NOT YET LIVE-CONFIRMED as fixing the actual "no tooltips" symptom (only the
-- throw mechanism and its plausible consequences are confirmed) - a much
-- stronger, evidence-based candidate than the M+ End Banner theory it sits
-- alongside, but still worth watching across a few more M+ completions before
-- calling this closed.
--
-- CONFIRMED WORKING (2026-09-03): live "threw (suppressed)" prints appeared,
-- this time tainted by 'ElvUI_ValuTools' itself rather than Immersion. NOT a
-- new bug to chase down: ReleaseGuard.lua's overlay button is the only place in
-- this addon that calls GameTooltip:SetOwner/:Hide() at all (its OnLeave
-- handler), and the mechanism is caller-agnostic - the taint attributes to
-- WHOEVER'S code is on the stack when :Hide() triggers GameTooltip_OnHide ->
-- GameTooltip_ClearWidgetSet, regardless of which addon actually attached the
-- secret widget-set data to the shared _G.GameTooltip in the first place. Since
-- literally any addon's Hide() call on the single shared tooltip can be the
-- unlucky trigger, ValuTools tripping it via a completely ordinary
-- SetOwner/Hide pair (moving the mouse off the release button) is expected, not
-- concerning - and it's direct proof the guard is doing exactly its job.
```

#### FIX (2026-09-09, REMOVED 2026-10-14, see above): the wrap above only ever suppressed the throw — it never undid the state corruption behind "still bugging, needs multiple reloads"

```lua
-- Reported 2026-09-09: tooltips still bugging, need multiple reload/relaunch to
-- fix, NO error this time (unlike the 2026-09-01/09-03 reports above, which both
-- had a live "threw (suppressed)" print to point at). That absence is itself a
-- clue, not proof of a new cause: VT:DebugPrint (which the suppressed-throw
-- message above goes through) is gated on E.db.ValuTools.debugMode, OFF by
-- default - a persistent, non-debug-mode user would never see this print even
-- if the exact same known bug were still firing every single time.
--
-- Re-read Blizzard's own UnregisterForWidgetSet (Blizzard_UIWidgetManager.lua,
-- fetched via `gh api`, not guessed) end to end - it runs in this order:
--   self:RemoveAllWidgets(); self:UpdateWidgetLayout();  -- <- can throw here
--   self.widgetSetID = nil; self.layoutFunc = nil; self.initFunc = nil
--   self.dirtyLayout = nil
--   self:UnregisterEvent("UPDATE_ALL_UI_WIDGETS"); ...UPDATE_UI_WIDGET...
--   UIWidgetManager:OnWidgetContainerUnregistered(self)
-- The GameTooltip_ClearWidgetSet wrap above stops the throw from propagating
-- into GameTooltip_OnHide (so the REST of OnHide still runs), but it does NOT
-- undo the fact that UnregisterForWidgetSet itself died BEFORE reaching its own
-- cleanup tail - self.widgetSetID is left pointing at the OLD, already-hidden
-- widget set FOREVER, for the rest of the session.
--
-- That stale ID is load-bearing: RegisterForWidgetSet (called the next time ANY
-- tooltip needs a DIFFERENT widget set) checks `if self.widgetSetID then ...
-- self:UnregisterForWidgetSet() end` before it will ever set the new ID or call
-- ProcessAllWidgets - and THAT internal call is a raw, unwrapped
-- `self:UnregisterForWidgetSet()`, completely unprotected by the
-- GameTooltip_ClearWidgetSet wrap (which only ever sees the call made from
-- GameTooltip_OnHide, not this reentrant one). If the underlying secret-value
-- condition is still present, this second call throws too, this time aborting
-- RegisterForWidgetSet before it ever sets the new widgetSetID or populates the
-- container - the tooltip's widget data silently never shows. No NEW error is
-- needed to explain that, and (per the debugMode gate above) nothing prints by
-- default either. Matches "no errors, tooltip just doesn't show right, needs a
-- reload" better than the suppression-only fix: a reload is the only thing that
-- recreates GameTooltip.widgetContainer with a fresh, non-stale widgetSetID.
--
-- FIX: wrap UnregisterForWidgetSet directly on GameTooltip's OWN
-- widgetContainer INSTANCE, from inside SafeGameTooltipAddWidgetSet (the field
-- is created unconditionally near the top of the original GameTooltip_
-- AddWidgetSet, before RegisterForWidgetSet is ever called, so it exists
-- whether or not that call just succeeded). Deliberately NOT the shared
-- UIWidgetContainerMixin table - see the "UIWidgetContainerMixin:
-- UpdateWidgetLayout — REMOVED" entry in AddonTweaks.lua for why a shared-mixin
-- wrap was reverted before (nameplates build their own WidgetContainer off the
-- SAME mixin). Mixin() copies each method BY VALUE onto the object it's mixed
-- into, so patching one instance's own field cannot reach any other UIWidget
-- container's separate copy - no shared-mixin blast radius this time, only the
-- one specific object already implicated by the live BugSack traces above. On a
-- throw, manually completes the exact cleanup tail Blizzard's own function
-- never reached, so a stale widgetSetID can never survive a failed unregister -
-- this covers BOTH the GameTooltip_OnHide call path AND RegisterForWidgetSet's
-- own internal reentrant call, since both resolve `self:UnregisterForWidgetSet()`
-- to this same wrapped instance field automatically.
--
-- NOT YET LIVE-CONFIRMED. If tooltips still need a reload after this, that
-- clears this specific mechanism (widgetSetID staleness) as the cause - the
-- next lever is turning on Debug Mode (Developer tab, "Addon Tweaks" checked)
-- so any future "threw (recovered)"/"threw (suppressed)" print actually reaches
-- chat instead of being silently gated off, since that print is currently the
-- only way to tell "this known bug fired again" from "something new is wrong."
```

#### WindTools (ElvUI_WindTools) Fix 5: keystone announcement re-fires on every loot, sends a REAL party/raid chat message

```lua
-- Reported 2026-08-25: "My new keystone is [Keystone: ...]." popping up every
-- time the user loots ANYTHING, well after they already had (and knew about)
-- that exact keystone. Not just chat clutter - confirmed via source read this can
-- send a REAL chat message: WindTools' own default profile
-- (Settings/Profile.lua) sets announcement.keystone.channel.party = "PARTY", and
-- Announcement:SendMessage (Modules/Announcement/Core.lua) routes a "PARTY"
-- channel through ChatThrottleLib:SendChatMessage - an actual network send, not
-- a local print. So this was spamming the user's own M+ group on every loot
-- drop, not just their own chat window.
--
-- ROOT CAUSE (not fully isolated - the exact internal trigger wasn't proven, only
-- the mechanism): KeystoneInfo:CheckPlayerKeystone (Core/KeystoneInfo.lua) runs
-- on EVERY ITEM_PUSH/ITEM_CHANGED event (registered directly, no keystone-
-- specific filter - i.e. every single item looted, not just keystones), and
-- compares a fresh C_Container bag scan against its own last-known
-- self.PlayerKeystone.mapID/level. When that comparison sees a difference it
-- fires WINDTOOLS_PLAYER_KEYSTONE_CHANGED, which Announcement:Keystone turns
-- into the chat send. Something about that comparison intermittently reads as
-- "changed" even when the actual keystone hasn't (leading guess: the bag scan
-- racing the loot animation on a totally unrelated item pickup) - not confirmed
-- live, per this project's standing rule not to guess a fix from an
-- unreproduced internal race.
--
-- FIX v1 (AddonTweaks.lua's WindTools section, Fix 6, part of the existing
-- windToolsFix toggle): dedupe one layer downstream instead of touching
-- KeystoneInfo's own detection logic - wrap Announcement:Keystone (the ONE
-- method that can actually trigger an outgoing chat message) and skip the call
-- through to the original when the item link matches the last one actually
-- announced. The link encodes item ID + keystone level + challenge map ID, so
-- it's stable for a repeat of the same keystone and different for a genuinely
-- new one - this catches the bug regardless of what's actually causing
-- KeystoneInfo's internal state to flag a false change.
```

#### FIX v2 (2026-09-01): v1's dedupe wasn't enough — gate on Blizzard's own authoritative keystone getter instead

```lua
-- User confirmed still reproducing: "I still get this [message]... after
-- looting boss in raid, it should not only trigger when I loot the key or my
-- key change" - and separately confirmed the message itself comes from
-- WindTools' own Announcement module (they identified it directly). v1's
-- dedupe-by-repeated-link only suppresses CONSECUTIVE repeats of the SAME
-- false positive - lastAnnouncedLink starts nil every login/reload, so the
-- FIRST bag-scan glitch each session (e.g. the very first raid-boss loot after
-- zoning in) always passed straight through untouched. A raid boss loot has
-- zero keystone involvement at all, confirming the underlying issue is exactly
-- what v1's own comment already suspected: KI:CheckPlayerKeystone's bag-scan
-- intermittently misfires on ANY loot event, not just keystone ones.
--
-- Read WindTools' own actual, currently-installed source (Core/KeystoneInfo.lua)
-- rather than reasoning from memory: KI:GetPlayerKeystone() already PREFERS
-- Blizzard's own authoritative getter when available -
--   local challengeMapID = C_MythicPlus_GetOwnedKeystoneChallengeMapID and C_MythicPlus_GetOwnedKeystoneChallengeMapID()
--   local level = C_MythicPlus_GetOwnedKeystoneLevel and C_MythicPlus_GetOwnedKeystoneLevel()
--   if challengeMapID and level and challengeMapID > 0 and level > 0 then return challengeMapID, level, link end
--   -- else falls back to parsing the item link's own encoded map/level
-- - only falling back to parsing the item link when that returns 0. The BUG is
-- entirely in KI:CheckPlayerKeystone's comparison (self.PlayerKeystone.mapID ~=
-- mapID or ... .level ~= level), which trusts whatever GetPlayerKeystone()
-- returned this particular scan - including a transient bad read - and never
-- re-checks against ground truth itself.
--
-- FIX v2: stop trusting WindTools' comparison result at all. Gate
-- Announcement:Keystone on OUR OWN independent read of the SAME authoritative
-- API (C_MythicPlus.GetOwnedKeystoneChallengeMapID/GetOwnedKeystoneLevel),
-- tracked in a closure primed ONCE at fix-install time (not left nil) so the
-- first call each session is already compared against real ground truth:
local function GetRealOwnedKeystone()
    local mapID = C_MythicPlus.GetOwnedKeystoneChallengeMapID and C_MythicPlus.GetOwnedKeystoneChallengeMapID()
    local level = C_MythicPlus.GetOwnedKeystoneLevel and C_MythicPlus.GetOwnedKeystoneLevel()
    if mapID and mapID > 0 and level and level > 0 then return mapID, level end
    return nil, nil
end
local lastRealMapID, lastRealLevel = GetRealOwnedKeystone() -- primed at install
AN.Keystone = function(self, mapID, level, link)
    local realMapID, realLevel = GetRealOwnedKeystone()
    if realMapID == lastRealMapID and realLevel == lastRealLevel then
        return -- Blizzard's own getter disagrees with WindTools' bag-scan: false positive
    end
    lastRealMapID, lastRealLevel = realMapID, realLevel
    return origKeystone(self, mapID, level, link)
end
-- Confirmed SAFE to gate every call unconditionally, not just dedupe repeats:
-- A:Keystone (Modules/Announcement/Keystone.lua) is ONLY ever invoked from
-- A:WINDTOOLS_PLAYER_KEYSTONE_CHANGED (Modules/Announcement/Events.lua) - no
-- other call site exists (grepped the whole addon). The "!keys" chat-command
-- reply is a SEPARATE function, A:KeystoneLink, untouched here - so there is no
-- legitimate manual "just remind the group what key I have" use of THIS
-- specific function this fix could accidentally suppress.
--
-- NOT YET LIVE-CONFIRMED as of this writing.
```

#### BUG (fixed): aura row (line) spacing reads 0 for any "1 icon per row" layout, on ANY frame

```lua
-- Reported 2026-08-25: player Buffs configured 1 icon per row / N rows (a single
-- column) - ElvUI's own Spacing slider set to 10, actual rendered gap 0. Not
-- specific to the player frame or to Buffs - confirmed via source read
-- (Containers.lua) this is a general ElvUI inconsistency that affects every aura
-- container on every frame, just most visible in a 1-per-row layout where the
-- row-to-row gap IS the entire visible spacing.
--
-- ROOT CAUSE: E:Auras_GetSpacing(container) gives elementSpacing (within-row gap)
-- a fallback to the combined container.spacing value:
--   function E:Auras_GetSpacing(container)
--       return container.elementSpacing or container.spacing or 1
--   end
-- but E:Auras_UpdateLayout never gives lineSpacing (row-to-row gap) the same
-- treatment:
--   layout.lineSpacing = container.lineSpacing              -- NO fallback
--   layout.elementSpacing = E:Auras_GetSpacing(container)    -- falls back
-- ElvUI's own options UI only ever sets container.spacing (the single combined
-- slider) - it never sets container.lineSpacing directly (that's a ValuTools-only
-- mechanism, see DetachedDebuffs.lua's Icon Spacing feature, which is why player
-- Debuffs with "Detach from Frame" on was never affected by this - only Buffs, and
-- Debuffs with detach off, hit the missing fallback).
--
-- FIX (AddonTweaks.lua, auraLineSpacingFix toggle, default ON): hooksecurefunc on
-- the shared E:Auras_UpdateLayout itself, completing the fallback ElvUI's own code
-- already does for elementSpacing:
local function FixAuraLineSpacing(_, container)
    local layout = container.layout
    if layout and layout.lineSpacing == nil then
        layout.lineSpacing = layout.elementSpacing
    end
end
-- Hooking the shared layout function (not a specific frame) means this covers
-- EVERY aura container - Buffs, Debuffs, any unit, any nameplate - automatically,
-- not just the player frame that was actually reported. A one-time
-- UF:Configure_Auras(player, "Buffs"/"Debuffs") rebuild at init/update makes it
-- apply immediately to the player's own frame without needing a profile change or
-- /reload to trigger ElvUI's next natural rebuild; every other frame picks it up
-- the next time ElvUI rebuilds it for any other reason.
```

#### ElvUI v15.25: likely REAL root cause of the party-debuffs-invisible saga found, in ElvUI itself

```lua
-- ElvUI's own changelog (checked live, in-game, by the user - not fetched by
-- Claude): v15.25 "Auras" section, "a day ago ◦ Aura container range event
-- removed, as it was causing auras to not appear on frames." Confirmed via
-- source diff: the whole UNIT_IN_RANGE_UPDATE / E.AuraGates / Auras_UpdateRange
-- mechanism (Containers.lua) that existed in v15.24 is GONE in v15.25 - zero
-- references anywhere. That mechanism was:
--   E.AuraGates = { party=true, raid1=true, raid2=true, raid3=true,
--                   raidpet=true, tank=true, assist=true }  -- PARTY/RAID ONLY,
--                                                            -- never player/target
--   function E:Auras_UpdateRange(container, isInRange)
--       container:SetAlphaFromBoolean(isInRange, 1, 0)      -- zeroes the WHOLE
--   end                                                       -- container's alpha
-- This explains everything the auraRestrictionFix investigation's probes found
-- and DIDN'T find: filterLists/filters/active were always correctly configured
-- (confirmed via /vtpartydebuffs and live screenshots), because the config was
-- never the problem - a separate, party/raid-ONLY range-gating mechanism could
-- alpha-zero the entire container regardless of how correctly it was filtered.
-- Matches "party debuffs broken, player's own frame fine" exactly, since the
-- gate only ever applied to party/raid/tank/assist container types.
--
-- NOT independently confirmed by Claude to be THE cause (no live client access,
-- same limitation as everything else in this file) - but the user's own
-- before/after correlates: broken on v15.24, updated to v15.25, re-tested.
-- If it recurs on v15.25, this specific mechanism is ruled out and the
-- investigation should resume from this section's own last state (the
-- /vtpartydebuffs and /vtauraraw probes that gathered it were removed
-- 2026-09-17 along with every other pure-debug slash command - write fresh
-- ones through VT:DebugPrint if this needs live data again, don't assume
-- they're still sitting in Core.lua).
--
-- SEPARATELY, v15.25 also completely restructured the default filterLists
-- scheme again (source-confirmed, Defaults/Profile.lua) - player/party/raid1
-- debuffs now share ONE unified 5-group scheme (previously player had 5, party/
-- raid1 had a different 6-group scheme):
--   group1: HARMFUL||RAID                                                    (useBlocklist)
--   group2: HARMFUL||!RAID, isBossOrRoleAura=required, isFromPlayerOrPlayerPet=excluded   (useBlocklist)
--   group3: HARMFUL||!RAID, isPriorityAura=required, isBossOrRoleAura=excluded, isFromPlayerOrPlayerPet=excluded  (useBlocklist)
--   group4: HARMFUL||DISPELLABLE||!RAID, isBossOrRoleAura=excluded, isPriorityAura=excluded  (useBlocklist)
--   group5: HARMFUL||!RAID||!DISPELLABLE, isBossOrRoleAura=excluded, isPriorityAura=excluded, isFromPlayerOrPlayerPet=excluded  (useBlocklist)
-- IMPORTANT and CROWD_CONTROL tokens are gone from the default scheme entirely
-- (replaced by DISPELLABLE as the new secondary axis, RAID stays the primary
-- split). Verified mutually exclusive same as the old scheme, EXCEPT the same
-- class of gap as before still exists: a self-applied (isFromPlayerOrPlayerPet),
-- non-raid, non-boss/role, non-priority, non-dispellable debuff matches NONE of
-- the 5 groups. Not confirmed whether this is a deliberate design choice or an
-- oversight - if a "truly everything" debuff filter is ever wanted again, this
-- is the boundary condition to know about.
--
-- Party/raid1 buffs' default also changed - the BIG_DEFENSIVE group's PLAYER
-- restriction was DROPPED (group1 is now 'HELPFUL||BIG_DEFENSIVE||!EXTERNAL_DEFENSIVE',
-- no PLAYER token) - party/raid1 now shows big defensives from ANY source, not
-- just self-cast, matching what this file's own "externals + big CDs" filter
-- advice already recommended weeks before ElvUI shipped it. player.buffs kept
-- the old PLAYER-restricted version, unchanged.
--
-- Also confirmed via source diff (Auras_UpdateLayout, Containers.lua): groupSpacing
-- handling changed - `layout.groupSpacing = container.groupSpacing` now (was
-- `E:Scale(container.groupSpacing or container.spacing or 1)`). No more E:Scale
-- wrapping, no more fallback to the combined spacing value when unset. This is
-- very likely what the changelog's "Aura container spacing adjusted" line refers
-- to, and may have resolved DetachedDebuffs' own "STILL UNRESOLVED: inconsistent
-- gap between icons" bug (that module's own section, below) as a side effect -
-- DetachedDebuffs' existing `groupSpacing = (h>0) and 0 or nil` code produces the
-- same effective value either way for its explicit-0 case, so no ValuTools code
-- change was needed, but the underlying ElvUI behavior it was fighting may no
-- longer need fighting. Not live-confirmed - check next time someone looks at
-- debuff icon spacing.
```

#### BUG (fix shipped, NOT live-confirmed): party/raid debuff and aura icons show nothing for the whole duration of a M+ run or raid encounter

```lua
-- Reported: correctly-configured party/raid Debuffs filterLists (confirmed via
-- live screenshots - all 6 groups green/enabled with the right filter strings,
-- not a config gap) show literally nothing during M+ ("can't see who to dispel,
-- can't see danger debuffs"), and a player.auras "externals + big CDs" tab shows
-- nothing either. ElvUI updated mid-investigation, v15.23 -> v15.24 (same day,
-- a same-day hotfix) - confirmed via ElvUI_Mainline.toc and the official
-- changelog (github.com/tukui-org/ElvUI/blob/main/CHANGELOG.md, fetched, not
-- guessed): v15.23 shipped "Filter Defaults - All filter defaults were updated;
-- past configurations are no longer used", v15.24 shipped "Party buffs weren't
-- displaying properly for player." User confirmed being on v15.24 for 24+ hours
-- with the bug still present, ruling that specific changelog fix out as the
-- (full) explanation.
--
-- ROOT CAUSE (source-confirmed, matches the reported symptom shape exactly):
-- E:IsRestrictedAuras() (Game/Shared/General/API.lua as of v15.24 - was
-- E:Auras_IsInRestriction() in Containers.lua before v15.24's reorg into a
-- shared helper, identical 4 checks):
--   function E:IsRestrictedAuras()
--       return E:IsRestrictedChallengeMode() or E:IsRestrictedEncounter()
--           or E:IsRestrictedCombat() or E:IsRestrictedPvPMatch()
--   end
-- gates Auras_UpdateButtons/Auras_UpdateIndicators (Containers.lua) as a FULL
-- no-op - no icon, cooldown, border, or count text ever gets (re)applied to any
-- aura button - for as long as any of those four restriction states is active.
-- Confirmed via Blizzard's own Patch 12.0 API documentation
-- (warcraft.wiki.gg/wiki/Patch_12.0.0/Planned_API_changes, fetched) that
-- ChallengeMode restriction spans "a mythic keystone run has started and not
-- yet completed" - the ENTIRE run, not brief moments - and that "aura access is
-- currently secret... during Encounter, ChallengeMode, PvPMatch, and Combat".
-- A filterLists problem can't explain a symptom specific to "during an M+ run
-- or raid encounter" (the same config governs the frame everywhere); this can.
--
-- FIRST INSTINCT (retracted, user-corrected): assumed the config itself was
-- broken because groups 1-6 were absent from a logged-out SavedVariables
-- snapshot, leaving only the custom group7 (class-debuff allowlist) visible.
-- WRONG - live in-game screenshots showed every group I-VII green/enabled in
-- ElvUI's own Filters UI. AceDB doesn't write values that match the default to
-- SavedVariables (confirmed sparse-storage behavior, established earlier this
-- same investigation for player.debuffs) - "absent from the file" means
-- "inherited from ElvUI's default", not "disabled". Don't repeat this
-- misreading: a filterLists group missing from a SavedVariables dump is not
-- evidence of anything broken on its own - check the live options UI (or ask
-- the user to) before concluding a group is gone.
--
-- WHETHER A FIX IS EVEN POSSIBLE (user pushed back hard on the initial "wait
-- for ElvUI, don't touch it" stance, correctly): EllesmereUI (a different
-- unit-frame addon) successfully shows debuffs live during actual raid
-- encounter restriction - concrete proof this is not a hard Blizzard wall
-- ElvUI is powerless against. This addon's own CooldownManagerCenter
-- investigation ("vtCooldown text missing IN COMBAT" bug, that module's own
-- section) had already reverse-engineered EllesmereUI's technique for this
-- exact class of problem: guard every aura-instance/duration read with
-- issecretvalue() before touching it, AND pcall the call itself. ElvUI's
-- blanket E:IsRestrictedAuras() skip is the safe-but-lazy route (avoid the
-- whole class of problem by never touching restricted data at all), not
-- evidence the data is unreachable.
--
-- FIX (AddonTweaks.lua, auraRestrictionFix toggle, default ON): hooksecurefunc
-- onto Auras_UpdateButtons/Auras_UpdateIndicators; whenever
-- E:IsRestrictedAuras() says ElvUI's own call just skipped, retry it ourselves
-- - PER BUTTON, each in its own pcall so one bad button can't stop the rest,
-- with a 10s-rate-limited error print (not a silent swallow - the CastColors
-- ticker bug taught this file that a silently-swallowed pcall inside a
-- frequently-firing callback can hide a real, cascading problem for a long
-- time). Reuses ElvUI's OWN Auras_UpdateButton/Auras_UpdateIndicator directly -
-- no styling logic reimplemented, just calls the same function ElvUI itself
-- would have called, from outside the gate. Applies everywhere this system is
-- used (unitframes, nameplates, top auras), not just party/raid.
--
-- CAUGHT AND FIXED BEFORE SHIPPING (not a live bug, a review catch): first
-- draft wrote the hook callbacks as function(container) - WRONG.
-- hooksecurefunc(E, "MethodName", cb) on a colon-method passes `self` (E) as
-- the callback's FIRST argument (E:Auras_UpdateButtons(container) desugars to
-- E.Auras_UpdateButtons(E, container)) - confirmed against this addon's own
-- existing hooksecurefunc(E, "Auras_UpdateButton", function(_, container,
-- button) ... end) in DetachedDebuffs.lua on this same object. Fixed to
-- function(_, container) before shipping.
--
-- NOT PROVEN SAFE - genuinely could not be tested outside a live client. pcall
-- prevents a CRASH from propagating; it does NOT undo any taint already
-- applied by the operation that threw (this file's own top-level Secret Value
-- Taint section) - if this starts causing NEW errors naming ElvUI_ValuTools
-- elsewhere, especially anything resembling the DetachedDebuffs/CastColors
-- taint-cascade history, turn auraRestrictionFix off FIRST before investigating
-- further, don't assume "it reuses ElvUI's own code" means it's automatically
-- safe.
--
-- Zero-risk way to test without spending a real key (found specifically
-- because the user, reasonably, refused to burn a competitive M+ run just to
-- gather debug data): Blizzard ships CVars purely for simulating these exact
-- restriction states for addon testing (warcraft.wiki.gg/wiki/
-- Patch_12.0.0/Planned_API_changes, fetched; cross-checked against ElvUI's own
-- source, which reads this exact cvar name) -
-- /console addonChallengeModeRestrictionsForced 1 forces
-- E:IsRestrictedChallengeMode() true from anywhere, no dungeon required;
-- .../...0 turns it back off (none of these cvars persist across a
-- reload/relog if left on).
```

#### SUSPENDED (2026-09-03): the standing "turn it off FIRST" warning above was triggered for real

```lua
-- Live BugSack, 5x, tainted by 'ElvUI_ValuTools' (not another addon incidentally
-- on the stack - Blizzard's own attribution):
--   Blizzard_UIWidgets/Blizzard_UIWidgetTemplateBase.lua:1030: attempt to perform
--   arithmetic on local 'barWidth' (a secret number value, while execution
--   tainted by 'ElvUI_ValuTools')
--   ... InitPartitions ... Setup (Blizzard_UIWidgetTemplateStatusBar.lua) ...
--   ProcessWidget (Blizzard_UIWidgetManager.lua)
-- A StatusBar-type UIWidget (drawing a partition tick-mark, not the aura
-- container itself) throwing while genuinely tainted BY US, in a subsystem
-- (UIWidgetManager/ProcessWidget) this addon has zero other code touching right
-- now (TopCenterWidget Fix 5/7 were removed/reverted weeks earlier - grepped to
-- confirm). auraRestrictionFix is the one piece of currently-shipped code that
-- deliberately reads restricted/secret aura data mid-encounter from OUTSIDE
-- ElvUI's own E:IsRestrictedAuras() gate - exactly the scenario its own comment
-- (immediately above, written when this fix first shipped) already anticipated.
--
-- NOT proven this fix is the actual mechanism - pcall stops the crash from
-- propagating, it does not undo taint already applied by the read that threw
-- (this file's own top-level Secret Value Taint notes) - but it's the single
-- strongest, most literal match for a warning this codebase had already written
-- for itself. Per that same standing rule and this session's broader pattern
-- (M+ End Banner, TopCenterWidget Fix 7 - both suspended on correlating evidence
-- rather than guessing a patch), disabled by default (AddonTweaks.lua:
-- auraRestrictionFix now false) rather than investigated further blind.
--
-- Toggle remains available in options for anyone who wants party/raid debuff
-- visibility back during Mythic+/raid encounters and is fine accepting this
-- risk - turning it back on does not fix anything, it just re-accepts the same
-- risk this suspension exists to avoid. If re-enabled and this exact error
-- recurs, that's confirmation, not new evidence to re-investigate from scratch.
```

#### Patch-day recurring pattern: "tooltip not showing" (WaypointUI) + "can't select a quest" (ElvUI) together

```lua
-- Recurring symptom pair, confirmed by the user to have happened before too, at
-- the start of a previous patch: tooltips stop showing AND quest selection on
-- the map breaks, together, "works after a reload, breaks again at some random
-- point" during play, including mid-instance with ordinary (non-world) quests.
-- User-confirmed root-cause split from that earlier occurrence: WaypointUI causes
-- the tooltip half, ElvUI causes the quest-selection half - two SEPARATE bugs
-- that happen to land on the same patch day and get reported together, not one
-- shared cascade. Do not try to find one unified cause for both halves.
--
-- First instinct this time (WRONG - user corrected it before any code was
-- touched): assumed the tooltip+quest-select combo was the already-documented WQ
-- Popup ClearSuperTrack ticker cascade (see that section below). Ruled out by the
-- user directly: reproduces with ordinary quests, not just world quests (that
-- ticker's own code is gated behind `IsWorldQuest(qid)` and never runs at all for
-- a non-WQ), and the "random point mid-instance" timing doesn't match a
-- map-open-triggered ticker either. Lesson: "these two symptoms showed up
-- together" is not evidence they share a cause - especially on a patch day where
-- multiple unrelated addons update at once.
--
-- WAYPOINTUI HALF (fixed, VT-side gap): see SetupWaypointUIFix's own comment
-- block in AddonTweaks.lua for the full root cause (WaypointUI's pin FramePool
-- creates dynamically-named frames well after our one-time login scan, so any pin
-- created later in the session - "at some random point" - kept its raw
-- unconditional GameTooltip:Hide() unpatched). Fixed by adding a periodic
-- C_Timer.NewTicker(3, PatchAllWUITooltips) rescan alongside the existing
-- login-time calls, instead of only ever scanning once near login.
--
-- ELVUI HALF (NOT fixed here, upstream): per the user, this is ElvUI's own
-- regression, same as it was at the start of the previous patch - it self-
-- resolved then via ElvUI's own hotfix, not a ValuTools-side workaround. Not
-- root-caused this session (no BugSack text captured yet). If it recurs and
-- doesn't resolve on its own within a few ElvUI point-releases, get the actual
-- error text (BugSack/BugGrabber) while it's happening before attempting any
-- external patch - guessing a fix for this class of bug without live data has
-- burned this addon before (see the WQ Popup section's own attempt history).
```

#### NOT a VT bug: ElvUI's own minimap Store-button click throws ADDON_ACTION_FORBIDDEN (2026-09-01)

```lua
-- User reported "no more tooltips" + a BugSack error naming 'ElvUI' (not
-- ElvUI_ValuTools) as the tainting addon:
--   [ADDON_ACTION_FORBIDDEN] AddOn 'ElvUI' tried to call the protected function
--   'UNKNOWN()' ... EventStoreUISetShown ... Blizzard_CatalogShop_Inbound.lua
--   SetShown ... ToggleStoreUI ... MainMenuBarMicroButtons.lua ... Click ...
--   ElvUI/Game/Shared/Modules/Maps/Minimap.lua:76 ... Blizzard_Menu Pick
--
-- CONFIRMED NOT caused by ValuTools: zero ValuTools frames anywhere in the stack,
-- and grepping this addon's own Modules/ for Minimap/StoreUI/MicroMenu/CatalogShop
-- turns up only WaypointUI's minimap-PIN scanning (AddonTweaks.lua, a completely
-- different mechanism - pin frames parented under Minimap, not the right-click
-- menu) and an unrelated comment. Read ElvUI's own source directly
-- (ElvUI/Game/Shared/Modules/Maps/Minimap.lua:76, confirmed against the locally
-- installed copy, not guessed): ElvUI builds its own minimap right-click dropdown
-- menu and wires the "Store" entry directly to
-- `func = function() _G.StoreMicroButton:Click() end`. That click cascades through
-- Blizzard's own MainMenuBarMicroButtons -> ToggleStoreUI ->
-- Blizzard_CatalogShop_Inbound's SetShown -> the protected EventStoreUISetShown,
-- called from inside ElvUI's own secure Menu Pick handler chain - a pure
-- ElvUI-internal bug in how their minimap menu invokes the Store button, not
-- something this addon touches or could safely patch without reimplementing
-- ElvUI's own menu handler. Rarely-hit path (manually opening the Blizzard Shop
-- via the minimap right-click menu) - not worth a workaround unless it recurs
-- more disruptively.
--
-- "No more tooltips" was NOT explained by this trace (a minimap dropdown click,
-- not a tooltip codepath) and no separate BugSack error was captured for it -
-- BugSack does not persist its error log to SavedVariables between sessions
-- (confirmed again this session: BugSack.lua on disk holds only settings), so it
-- can't be recovered after the fact. Per this file's own established rule for
-- tooltip-class bugs ("get the actual error text while it's happening before
-- attempting any external patch" - see WindTools/ElvUI GameTooltip taint entries
-- below, and the Patch-day recurring pattern entry in AddonTweaks), do NOT guess
-- a tooltip fix without a live BugSack capture of THAT specific symptom - ask for
-- it next time it happens, same as those prior investigations required.
```

#### NOT a VT bug: ElvUI's own EditMode/GameTooltip taint (2026-08-17)

```lua
-- User reported 3 more BugSack errors, this time all naming 'ElvUI' itself (not
-- ElvUI_ValuTools) as the tainting addon:
--   1. ADDON_ACTION_BLOCKED SetParent(), via ElvUI/Game/Shared/Modules/UnitFrames/
--      UnitFrames.lua:1780 -> Blizzard_EditMode's BreakFromFrameManager/
--      ApplySystemAnchor/UpdateSystem -> secureexecuterange - triggered by closing
--      Edit Mode (a system being reparented back out of EditMode's frame manager).
--   2 & 3. The same GameTooltip_AddWidgetSet/ClearWidgetSet -> UpdateWidgetLayout ->
--      LayoutFrame secret-number taint already documented under AddonTweaks' WindTools
--      entry (2026-08-16) - identical bug class, this time from ElvUI's own tooltip/
--      widget code instead of WindTools'.
--
-- CONFIRMED NOT caused by ValuTools: zero ValuTools frames in any of the 3 stacks,
-- and error 1's own captured locals name addonName="ElvUI" directly. Verified this
-- addon has no EditMode references anywhere (grep, 0 hits), no POIButton/tooltip-
-- widget code, and its only SetParent calls (CustomBackgrounds.lua, PartyCooldowns.lua)
-- reparent frames ValuTools itself created, never ElvUI's own UnitFrames.lua objects
-- or anything touching the Edit Mode frame manager. Pure ElvUI-internal bugs - report
-- upstream if they recur, not something to chase here.
```

#### NOT a VT bug: WindTools' own GameTooltip/map-pin taint (2026-08-16)

```lua
-- User reported 3 BugSack errors in one session, all explicitly naming
-- 'ElvUI_WindTools' as the tainting addon, not ElvUI_ValuTools:
--   1. LayoutFrame.lua:491 compare secret number, via GameTooltip_AddWidgetSet ->
--      RegisterForWidgetSet -> UpdateWidgetLayout -> DefaultWidgetLayout ->
--      LayoutFrame - triggered by hovering an AreaPOI map pin.
--   2. Blizzard_UIWidgetTemplateTextWithState.lua:35 arithmetic on secret
--      textHeight, same GameTooltip widget-set chain - triggered by a Vignette
--      pin with a timer widget ("Patrols will rotate in: ...").
--   3. ADDON_ACTION_BLOCKED Button:SetPassThroughButtons(), via TOGGLEWORLDMAP ->
--      ShowUIPanel -> RefreshAllDataProviders -> secureexecuterange -> AddQuest ->
--      AcquirePin -> CheckMouseButtonPassthrough - the SAME pooled-MapCanvas-pin
--      taint class this addon's own WQ ticker used to trigger itself (see
--      BlizzardTweaks' WQ Popup ticker bug section) before being throttled.
--
-- CONFIRMED NOT caused by ValuTools: none of the 3 stack traces contain any
-- ValuTools frame, and error 3's own captured locals name addonName=
-- "ElvUI_WindTools" directly (Blizzard's own taint-attribution mechanism, not an
-- inference). Verified what ValuTools' own WindTools fixes (this file, "WindTools
-- (ElvUI_WindTools): two 12.x fixes" section) actually touch: KeystoneInfo:UnitData,
-- MoveFrames:Frame_StartMoving, ChatText:INITIAL_CLUBS_LOADED, and the LossOfControl
-- font fix above - none go anywhere near GameTooltip, AreaPOI/Vignette map data, or
-- MapCanvas quest-pin machinery.
--
-- Errors 1 and 2 are the exact bug class this addon's OWN TrueStatValues fix has a
-- standing comment warning about avoiding (search "NB: we deliberately do NOT
-- override GameTooltip.GetFrameLevel") - overriding a secure GameTooltip-adjacent
-- method with a Lua closure launders a tainted number into Blizzard's own
-- GameTooltip_AddWidgetSet -> UpdateWidgetLayout -> LayoutFrame chain. WindTools'
-- own tooltip-skinning code appears to do something in that same family; that's a
-- WindTools bug to report upstream, not something ValuTools can fix from outside.
--
-- RE-CHECKED 2026-10-18, after the ValuTools tooltip/widget wrappers were removed (see
-- "REMOVED (2026-10-14)" above): a fresh BugSack paste is attributed ENTIRELY to
-- 'ElvUI_WindTools' (687x LayoutFrame.lua:493 via GameTooltip_OnHide ->
-- GameTooltip_ClearWidgetSet with an OPie ring tooltip in the stack, 5x/3x/1x
-- UIWidgetTemplateTextWithState:35 / TemplateBase:1638 / :1694, 4x GameTooltip.lua:768
-- EmbeddedItemTooltip_UpdateSize from a world-map TaskPOI_OnEnter, 1x
-- ADDON_ACTION_BLOCKED Button:SetPassThroughButtons). Zero ElvUI_ValuTools frames or
-- attributions - which is the confirmation the removals worked.
--
-- WindTools code that puts itself in those paths (all read from the installed source):
--   * Modules/Skins/Blizzard/UIWidget.lua  - SecureHooks the StatusBar/UnitPowerBar/CaptureBar
--     mixins (Setup, InitPartitions), hooksecurefunc's each skinned FontString's SetText, and
--     hooksecurefunc(container, "ProcessWidget") on the TopCenter/BelowMinimap containers;
--     ES.SkinTextWithStateWidget is REPLACED with E.noop (an ElvUI-owned table slot).
--     Gate: E.private.WT.skins.blizzard.uiWidget
--   * Modules/Skins/Blizzard/Tooltips.lua + Skins/Core.lua S:ReskinCustomGameTooltips -
--     skins GameTooltip/EmbeddedItemTooltip, ET:SetStyle(tt), HandleIcon on
--     tt.ItemTooltip.Icon, S:SecureHook(tt, "Show", ...), hooksecurefunc("GameTooltip_AddWidgetSet").
--     Gate: E.private.WT.skins.blizzard.tooltips
--   (both default ON and the user's profile does not override them)
-- Same mechanism as the ValuTools wrappers (addon-written slot/field read by secure code
-- -> Blizzard runs tainted -> secret-number arithmetic throws), so there is NO taint-free
-- ValuTools tweak that could mask it: a wrapper/pcall would just become the next culprit.
-- Stopgap for the user: WindTools > Skins > Blizzard > untick "Tooltips" and "UI Widget"
-- (needs /reload). Real fix = report upstream to WindTools with the stacks.
```

#### BUG (fixed): Loss of Control font fix "worked sometimes, not others"

```lua
-- The original Fix 4 (see LossOfControlFrame section elsewhere in this file) hooked
-- ONLY LossOfControlFrame:SetUpDisplay and assumed our hook would always be
-- registered LAST among every addon hooking that same Blizzard method, since we
-- install with retries up to several seconds after login. That assumption doesn't
-- hold: WindTools' own SetUpDisplay hook installs on its OWN timeline, and if
-- WindTools finishes initializing AFTER our final retry, ITS hook lands after ours
-- in hooksecurefunc's registration order and wins on every SUBSEQUENT call -
-- explaining "works sometimes, inconsistent other times" (a real login-timing race)
-- rather than a clean always-broken or always-working result.
--
-- FIX: stop fighting over hook REGISTRATION ORDER - hook SetFont on the FontStrings
-- THEMSELVES instead, the same technique already established for DetachedDebuffs'
-- duration-text font (Blizzard's own widget re-applies its font on refresh; hooking
-- SetFont on the text corrects ANY future caller in place, regardless of who calls
-- it or when). Guard against our own corrective SetFont call recursing by comparing
-- against VT:GetFont()'s own return values before re-applying.
```

#### FEATURE REMOVED (2026-08-29): TopCenterWidget (encounter mechanic text) font-consistency fix — pulled after a live taint correlation, not currently active

```lua
-- ORIGINAL BUG: the top-center encounter/mechanic text display - what ElvUI
-- itself labels "TopCenterWidget" (WidgetsUI.lua:153, for Blizzard's
-- UIWidgetTopCenterContainerFrame) - sometimes showed the configured
-- Expressway/Outline/16px font, sometimes a completely different, oversized
-- one. Root cause (WindTools' own one-time __windSkin reskin guard defeated by
-- Blizzard's frame pooling for this template - a reused frame keeps its PRIOR
-- life's skip flag) documented in the git history of this section; not repeated
-- here since the fix built on it was pulled.
--
-- FIX (shipped, commit history): hooksecurefunc'd SetFont on each widget's Text
-- FontString, forcing VT:ApplyFontStyle(text, 16) unconditionally on every call
-- (reentrancy-guarded), hooked into container:ProcessWidget so it re-ran for
-- every widget the container ever populated. Shipped as "UNCONFIRMED LIVE" from
-- day one - never got a clean confirmation before the next incident below.
--
-- REMOVED (2026-08-29, commit 64ebbc3): a NEW live BugSack error appeared in
-- the exact same functional area shortly after:
--   Blizzard_GameTooltip/Mainline/GameTooltip.lua:779: calling 'Hide' on bad
--   self (Attempt to access forbidden object from code tainted by an AddOn)
--   ... in function 'EmbeddedItemTooltip_Hide'
--   ... Blizzard_UIWidgetTemplateSpellDisplay.lua / Blizzard_UIWidgetTemplateBase.lua OnLeave
-- SpellDisplay-type widgets share UIWidgetBaseTemplateMixin with TextWithState
-- (confirmed via Blizzard's own source - both call UIWidgetBaseTemplateMixin:
-- Setup, which wires up a shared tooltip system) - so a container hosting BOTH
-- widget types at once (plausible for a rich encounter widget: mechanic text
-- plus an associated spell icon) means code touching one widget type's objects
-- runs in the same tainted execution as the shared tooltip infrastructure other
-- widgets in that container rely on. The exact propagation mechanism was never
-- pinned down further (no live client access to trace it) - this is a
-- correlation, not a proven causal chain - but per this file's own established
-- rule for unproven fixes correlating with a new error ("turn it off FIRST
-- before investigating further, don't assume it's automatically safe"), and
-- given a minor font-consistency cosmetic fix isn't worth risking Blizzard's
-- own tooltip/gossip system over, the hook was removed entirely rather than
-- narrowed - narrowing further would have been an equally unverified guess.
--
-- 2026-08-31: user reported the regression again ("texts in TopCenterWidget
-- are now not the ones I set") - the KNOWN, INTENDED consequence of the
-- removal above, not a new, unrelated accident. User chose "re-attempt,
-- narrower" over leaving it removed or re-adding the old hook as-is - see the
-- REPLACEMENT FIX (Fix 7) in AddonTweaks.lua's WindTools section below, which
-- takes a deliberately different approach that never touches the FontString or
-- calls SetFont at all.
```

#### FIX (2026-08-31, genuinely different mechanism): TopCenterWidget font — fix WindTools' OWN stale-flag bug instead of forcing a font ourselves

```lua
-- Re-investigated from scratch rather than re-adding the pulled hook. Root cause
-- was already correctly identified before removal - WindTools' own
-- ReskinUIWidgetContainer (Modules/Skins/Blizzard/UIWidget.lua) guards its
-- one-time font-skin with widget.__windSkin, but Blizzard's UIWidgetContainerMixin
-- reuses the SAME pooled frame object for a DIFFERENT widgetID after a
-- release/reacquire cycle - CONFIRMED this time via Blizzard's own live source
-- (Blizzard_UIWidgetManager.lua, fetched via `gh api`, not guessed):
--   function UIWidgetContainerMixin:CreateWidget(widgetID, widgetType, ...)
--       local widgetFrame = self:GetWidgetFromPools(...)
--       widgetFrame.widgetID = widgetID   -- reassigned on every reuse
--       ...                                -- __windSkin is NEVER touched here
--       self.widgetFrames[widgetID] = widgetFrame
--   end
-- self.widgetFrames is keyed BY widgetID - RemoveWidget releases a frame back to
-- the pool and clears self.widgetFrames[widgetID], and a later CreateWidget for a
-- DIFFERENT widgetID can acquire that SAME physical frame back out of the pool.
-- __windSkin is a WindTools-only field Blizzard's CreateWidget/ResetWidget know
-- nothing about, so it survives the reuse untouched - exactly the mechanism this
-- file's own earlier (pre-removal) investigation inferred, now nailed down against
-- real Blizzard source rather than analogy.
--
-- WHY THIS IS GENUINELY DIFFERENT from the removed fix, not just a retry: the
-- removed fix hooksecurefunc'd SetFont on the widget's FontString and called
-- VT:ApplyFontStyle on it directly, forever, on every future SetFont call from
-- anyone - a persistent method-hook on a Blizzard-pooled, tooltip-integrated
-- object, which is what correlated with the GameTooltip taint error. This fix
-- NEVER touches the FontString and NEVER calls SetFont. It only clears WindTools'
-- OWN __windSkin field - a single plain boolean write, using WindTools' OWN field
-- name (not a VT invention, but not a Blizzard field either) - whenever
-- ProcessWidget hands us a widgetID that doesn't match what was last recorded for
-- that SAME frame object. Once cleared, WindTools' OWN pre-existing
-- ReskinUIWidgetContainer (hooked on the same ProcessWidget event, registered
-- separately by WindTools itself) does the actual font work, via the exact code
-- path that already runs correctly on every widget's FIRST use - never
-- reimplemented here.
--
-- A plain custom-field write is a materially smaller footprint than a persistent
-- native-method hook: WindTools itself already writes widget.__windSkin = true
-- pervasively, on every widget type, all the time, with no documented taint
-- incident anywhere in this codebase's history - the risk in the removed fix was
-- much more plausibly the repeated SetFont calls (a real Blizzard C method,
-- called by our code on an object whose Setup() also wires up shared tooltip
-- infrastructure) than a bare table-field toggle. Not proven zero-risk - nothing
-- touching this widget system has been - but a meaningfully different and smaller
-- one, which is what was asked for.
--
-- ORDERING CAVEAT (accepted, not fixed): WindTools registers its own
-- ProcessWidget hook well before VT's init() runs, so our hook (registered later)
-- runs AFTER WindTools' on the SAME invocation - the very first refresh right
-- after a reuse can still show one frame of stale font, since WindTools checks
-- __windSkin before we've had a chance to clear it. It self-corrects on the NEXT
-- ProcessWidget call, which fires for ANY widget change in that container -
-- frequent for a live mechanic-text/timer widget - so correctness doesn't depend
-- on winning an addon load-order race, unlike a fix that needed to run first to
-- matter at all.
--
-- Toggle: reuses the existing windToolsFix toggle (AddonTweaks options) rather
-- than adding a new one - this is one more WindTools-specific fix among several
-- already grouped under it. Gated on ElvUI_WindTools actually being loaded and
-- _G.UIWidgetTopCenterContainerFrame existing, with the same try-now/retry-on-
-- PLAYER_ENTERING_WORLD/retry-after-3s pattern SetupWindToolsFix already uses for
-- WindTools' own modules.
--
-- NOT YET LIVE-CONFIRMED as of this writing - ships from source-verified static
-- analysis, matching the standing rule not to ask for a live mid-key retest.
```

#### REVERTED (2026-09-01), same day it shipped: the fix above correlated with tooltips silently breaking

```lua
-- Shortly after Fix 7 (above) landed, the user reported "no more tooltips" -
-- crucially, NO BugSack error at all this time, tooltips just silently stopped
-- appearing. That's a WEAKER correlation than the original TopCenterWidget fix's
-- removal (which had an actual thrown error naming the exact taint chain) - this
-- time there's no error to point at, so it is NOT confirmed this fix is even the
-- cause. But per this file's own standing rule ("turn off unproven fixes
-- correlating with new errors FIRST, don't assume it's automatically safe") and
-- given the user's own explicit, general feedback earlier this same session about
-- weighing cross-module blast radius before shipping - reverted immediately as the
-- prime suspect rather than left active while investigated further, since it
-- touches the exact functional area (UIWidgetTopCenterContainerFrame's pooled,
-- tooltip-integrated widget objects) already once linked to a tooltip regression.
--
-- SetupWindToolsFix/ApplyTopCenterWidgetFix/ClearStaleWindSkin/
-- lastSeenTopCenterWidgetID all removed from AddonTweaks.lua; SetupWindToolsFix is
-- back to exactly its pre-Fix-7 body. The __windSkin root-cause analysis above is
-- still believed correct (confirmed against real Blizzard source, not guessed) -
-- what's unresolved is only whether clearing that field via this hook point is
-- actually safe. Do not re-attempt without a live BugSack capture showing this
-- specific hook is (or isn't) implicated - a silent, error-free "just stops
-- working" symptom needs real data, not another guess, per this file's own
-- repeated lesson about this exact bug class.
```

#### FIX 8 (2026-09-04, shipped, NOT yet live-confirmed): re-attempted a third time, this time backed by real evidence instead of caution alone

```lua
-- User re-reported the font symptom persisting across two more M+ runs
-- ("everything is fine" otherwise - no tooltip regression, no other issue -
-- just "texts in topcenterwidget are not as they should be"). Expected,
-- documented consequence of Fix 7's revert (nothing has touched this area
-- since), not new breakage.
--
-- What changed this time: while investigating two unrelated live BugSack
-- reports (a Blizzard_Journeys.lua Renown-panel crash, and a repeat of the
-- exact GameTooltip.lua:779/EmbeddedItemTooltip_Hide crash that got Fix 5
-- pulled back in August), read Blizzard's actual source for the crash site
-- (UIWidgetTemplateTooltipFrameMixin:OnLeave, Blizzard_UIWidgetTemplateBase.lua)
-- and found it calls EmbeddedItemTooltip:Hide() - a mixin shared by nearly
-- every UIWidget type via mouse hover, with ZERO code overlap with anything a
-- font-consistency fix touches (widget.Text/.Label FontStrings, never
-- widget.Spell or this mixin). Crucially: BOTH of those live crashes happened
-- with ZERO ValuTools code anywhere near UIWidgetTopCenterContainerFrame -
-- Fix 5 and Fix 7 have both been fully removed/reverted for days at that
-- point (grepped to confirm) - and one of the two came from a completely
-- unrelated Blizzard panel (Renown/Journeys) that has nothing to do with
-- encounter widgets at all. Conclusive: EmbeddedItemTooltip going forbidden
-- is an independent, pre-existing Blizzard-side problem this addon has never
-- caused, and a font fix cannot possibly fix or break it further. The
-- "guilt by proximity" that got Fix 5 pulled doesn't hold up against real
-- source - though pulling it was still the reasonable call with what was
-- known at the time (no live client access, a suspicious-looking timing
-- correlation).
--
-- FIX (AddonTweaks.lua, windToolsFix toggle, no new toggle added): reuses the
-- SAME ForceFont(text, size) helper already shipped and stable in production
-- for the Loss of Control font fix (Fix 4) - hooksecurefunc SetFont on
-- widget.Text itself, guarded by OUR OWN text._vtFontHooked field, NEVER
-- WindTools' own __windSkin (the field both Fix 5 and Fix 7 revolved around
-- touching). Structurally different from Fix 5 in the one way that actually
-- matters: Fix 5 re-applied a font UNCONDITIONALLY on every ProcessWidget
-- call for every widget in the container, every single time - this only
-- ever installs ONE hook per FontString object, ever, then lets the hook
-- itself correct any future SetFont call regardless of who makes it. Never
-- touches .Bar/.Label/.Spell, __windSkin, or any WindTools function directly
-- - only observes ProcessWidget to discover widgets, the same way WindTools'
-- own hook does, without interacting with it at all.
--
-- NOT YET LIVE-CONFIRMED as of this writing. If tooltips break again with
-- this active, that would be much stronger evidence than either prior
-- attempt had (given the crash-site analysis above), and this should be
-- pulled again immediately per this file's own standing rule - but the
-- static case for this being genuinely safe is the strongest it's been
-- across all three attempts.
```

#### ElvUI's Allowlist/Blocklist "doesn't apply" — ROOT CAUSE CONFIRMED: hard Blizzard restriction, not a bug

```lua
-- ROOT CAUSE (2026-08-23, confirmed via ElvUI's OWN in-game Filters guide/tooltip,
-- not a guess - supersedes every theory below): Blizzard restricts ID-based aura
-- allow/block filtering to exactly two combinations, always, with no addon-side way
-- around it:
--   1. Allow List → can ONLY allow BUFFS on FRIENDLY units, by spell ID.
--   2. Block List → can ONLY block DEBUFFS on ENEMY units, by spell ID.
--   3. You canNOT allow-list DEBUFFS on FRIENDLY units, by ID. (this is the one that
--      bit both investigations below - player's own Debuffs AND party Debuffs are
--      both "debuffs on a friendly unit")
--   4. You canNOT block-list BUFFS on ENEMY units, by ID.
-- This is a documented, permanent Blizzard API restriction on the underlying
-- SetAuraGroupCandidateFilters widget method, not a version-specific regression, a
-- cap, or anything ElvUI (or ValuTools) can route around - "no errors, but doesn't
-- work as intended" is the EXPECTED behavior for an unsupported combination, not a
-- malfunction. Coarse category tokens (HARMFUL, isFromPlayerOrPlayerPet,
-- isBossOrRoleAura, DISPELLABLE, etc.) are a SEPARATE mechanism from the ID list and
-- are NOT covered by this restriction - that's why a friendly-Debuffs group with an
-- allowlist still correctly shows "every player/pet-sourced debuff" (the category
-- token works) while silently ignoring the specific ID narrowing (the disallowed
-- combination). Both the "player Debuffs allowlist/blocklist" investigation AND the
-- "party ClassDebuffs allowlist showing every player/pet debuff" report are THE SAME
-- restriction, rule 3 specifically - not two separate bugs, and not a cap issue.
--
-- CONSEQUENCE: an ID-based allow OR block list on any FRIENDLY unit's Debuffs
-- (player, party, raid) can never work natively, full stop - regardless of ElvUI
-- version, list size, or profile config. If you want to include/exclude specific
-- debuffs on a friendly frame, it has to be done via the coarse filter tokens
-- (Dispellable / Important / Big Defensive / Crowd Control / Raid / etc.) or not at
-- all - there is no "allow just these 3 spell IDs" path for friendly debuffs, ever.
-- Symmetric case for reference: an ID block-list on ENEMY buffs (e.g. "hide this one
-- enemy buff icon by ID on a target/nameplate frame") is equally unsupported.
--
-- Do NOT re-investigate this as if it were fixable - the fix is "don't rely on an
-- ID allow/block list for friendly debuffs", not a workaround to find. The prior
-- addon-side texture-matching workaround (removed) and the "64-entry cap" theory
-- (below, now superseded) were both chasing a symptom that Blizzard's own
-- documentation already explains directly.
--
-- --- History kept for context (root cause was NOT yet known at the time) ---
--
-- Traced the entire addon-side chain via source reading and every link checked out:
-- the "Use Blocklist"/"Use Allowlist" toggle was on, the correct named list was
-- selected, and ElvUI_Options' own input handler (Game/Shared/Filters.lua
-- AddOrRemoveSpellID: `value = tonumber(value)`) stores spell IDs as numeric keys,
-- matching what E:Auras_GetFilter (Containers.lua, `type(spellID) == 'number'`)
-- requires - config was never the problem, matching what we now know is a Blizzard-
-- side restriction rather than an addon-side misconfiguration.
--
-- Also found a SEPARATE regression while investigating (still true, unrelated to the
-- above): UF:Aura_OnClick (the right-click "add aura to filter list" handler) is only
-- ever wired up in Construct_AuraIcon - the OLD non-Retail oUF-style aura button
-- constructor. E:Auras_CreateButton (Containers.lua, the Retail path) has no
-- RegisterForClicks/OnClick at all - right-clicking an aura to filter it does nothing
-- on Retail.
--
-- CONFIRMED NOT FIXABLE FROM AN ADDON, EVER (2026-08-24, static trace of the actual
-- button-population pipeline, not a guess): a shift/right-click-to-blacklist feature
-- (user request) would need SOME way to read a spell ID off a clicked button. Traced
-- E:Auras_GenerateButton (Containers.lua:491-503) - the exact callback Blizzard's
-- native AuraContainer calls to hand ElvUI a button to populate:
--   function E:Auras_GenerateButton(container, key, filter, data)
--       return function(button)
--           button.key = key; button.data = data; button.filter = filter -- all
--           -- describe the FILTER GROUP config, never the specific aura instance
--           E:Auras_CreateButton(button); E:Auras_UpdateButton(container, button)
--       end
--   end
-- Blizzard calls this closure with ONLY `button` - the aura's spellId/auraInstanceID/
-- name is never handed to Lua at any point in this pipeline, for ANY button this
-- constructor makes (player, target, nameplate - same function, same generation path).
-- This is a stronger conclusion than the secret-value wall documented elsewhere in
-- this file (which is context-dependent - combat, instance type, etc.): here there is
-- structurally NOTHING to read, in any context, because Blizzard's
-- CustomAuraContainerTemplate/DisableUntrustedLayoutScriptsTemplate never exposes
-- aura identity to addon code at the button level at all. Re-wiring OnClick (even if
-- it worked on Retail, which it doesn't per the paragraph above) would have nothing
-- to read once clicked. Do not re-investigate this as "maybe possible in some
-- context" - it isn't, anywhere, confirmed via the generation code itself rather than
-- failed attempts to read fields after the fact.
--
-- Attempted workaround (REMOVED, dead end - now known unnecessary; the restriction
-- can't be routed around from an addon regardless): hooksecurefunc(E,
-- "Auras_UpdateButton", ...) matching icon TEXTURE against C_Spell.GetSpellTexture
-- (spellID) per enabled list entry, Hide()ing on a match. Confirmed dead end anyway -
-- button.texture:GetTexture() came back secret for every sampled button, even for a
-- purely self-applied debuff (Stagger, zero enemy involvement), and no other
-- identifying field survives either (no spellID/name, geometry secret, GetPoint
-- throws forbidden-object).
```

#### Player Debuffs "player" vs "others" split, inconsistent gap (fixed — settings-toggle approach, not container writes)

```lua
-- UF:GroupFilters (Elements/Auras.lua) splits a Debuffs container into TWO aura
-- groups - group.player and group.others - whenever ANY priority filter is enabled
-- for either list, preventing ElvUI's own frame.noFilter auto-collapse. The
-- boundary between the two groups uses container.groupSpacing, which does NOT
-- produce a consistent gap regardless of value (tried matching elementSpacing,
-- then 0 - both dead ends, see DetachedDebuffs). The only reliable fix is to not
-- have two groups in the first place.
--
-- REVERTED same-day attempt: hooksecurefunc(UF, "GroupFilters", ...) that wiped
-- container.filters and force-wrote a single entry. Shipped, then the user hit a
-- confirmed taint cascade ("128x GetAuraDuration()... tainted by 'ElvUI_ValuTools'")
-- shortly after - reverted on the strength of the timing match.
--
-- UPDATE: that cascade's real, confirmed source was unrelated - CooldownManagerCenter's
-- dropped pcall guard (see that module's bug section) - the timing match was
-- coincidental. A follow-up check found the ORIGINAL container.filters write was
-- likely never actually taint-risky: ElvUI's own UF:GroupFilters does the identical
-- write (wipe+reassign container.filters) natively for every Retail user on every
-- Configure_Auras call - if that pattern alone caused cascades, ElvUI itself would
-- trigger them constantly. No credible taint mechanism was found for the write.
--
-- FIX (shipped, AddonTweaks.lua - safer than the reverted approach regardless of
-- whether the write itself was ever actually dangerous): never touch Blizzard-native
-- container.filters at all. Instead drive ElvUI's OWN frame.noFilter auto-collapse
-- by setting the ~20 ElvUI DB flags that formula depends on
-- (E.db.unitframe.units.player.debuffs.isAuraPlayer / isAuraDispellable / etc. -
-- see NOFILTER_KEYS in AddonTweaks.lua for the full, source-verified list) to false
-- directly - the SAME settings ElvUI's own options UI writes when you uncheck those
-- boxes. Goes through ElvUI's own UF:UpdateFilters/UF:GroupFilters entirely; never
-- writes to an AuraContainer's own bookkeeping from an addon closure.
--
-- Originals saved to the PROFILE (E.db.ValuTools.addonTweaks.playerDebuffGroupingSaved),
-- not a Lua upvalue - same reasoning as HealerLayout's saved/applied pattern: a
-- /reload while active would otherwise re-capture our own zeroed values as "the
-- originals" and they could never be restored.
--
-- Known limitation (disclosed in the options UI description, not hidden): NOT
-- self-enforcing against a LATER re-toggle of any of these flags in ElvUI's own
-- options, or ElvUI's "Reset Filter" button - group split silently returns until
-- this fix's init/toggle logic runs again. Toggle: playerDebuffGroupingFix
-- (default true).
```

#### REWRITTEN (2026-09-14): the fix above had been a silent no-op for months — ElvUI removed the mechanism it targeted

```lua
-- User re-reported the debuff gap as "less inconsistent than before but still"
-- happening. Re-verified this fix against the actual, currently-installed
-- ElvUI source (not memory) rather than assuming the FIX (shipped) block above
-- still applies - it doesn't: `frame.noFilter` and every one of the ~20 legacy
-- flag names (isAuraPlayer, isAuraDispellable, etc.) are GONE from ElvUI
-- entirely, confirmed via grep across the whole addon (zero matches). ElvUI
-- replaced the old flag-driven single-group formula with a fixed
-- `filterLists.group1`..`.group5` scheme months ago (see the "ElvUI v15.25"
-- entry elsewhere in this section) - player Debuffs now ships with all 5
-- enabled by default, each its own real aura group, each boundary between them
-- using the same inconsistent-gap-prone container.groupSpacing as the old
-- 2-group design. Since `settings[key]` was always nil for every legacy key,
-- `changed` never became true and this fix never even reached
-- RebuildPlayerDebuffs() - it had been doing precisely nothing since whichever
-- ElvUI update made that rewrite, and nobody (including this file) checked back
-- on it until this report.
--
-- FIX: merge every currently-ENABLED filterLists group into group1, disable
-- the rest. Checked Blizzard's own real source first this time
-- (Blizzard_FrameXMLUtil/AuraUtil.lua's IsValidFilterString/AuraFilters, via
-- `gh api`) before assuming a filter string could just be OR'd together like a
-- boolean expression - it can't: `string.split("| ", filterString)` tokenizes
-- into a FLAT list of named flags (each optionally `!`-negated) that must ALL
-- match, a pure AND with no OR/parentheses support at all. Since every group is
-- a pure AND of flags and the 5-group scheme's own RAID/!RAID split is a
-- complete partition of every debuff into exactly one side, the real
-- union-preserving merge is: keep only the flag tokens IDENTICAL across every
-- active group (e.g. "HARMFUL", present in all 5 stock groups) and drop every
-- token that varies between them (RAID vs !RAID, DISPELLABLE vs
-- !DISPELLABLE) - dropping a distinguishing AND-condition only WIDENS the
-- match set, so the result is guaranteed to show at least as much as the
-- original 5 groups combined, by construction. `candidates` (each group's
-- priority-bucket exclusions) are emptied on the merged group for the same
-- reason - kept as an empty table rather than nil, since ElvUI's own Filters
-- options UI (Core.lua's candidateGet/candidateSet) indexes
-- group.candidates[key] with no nil guard and would throw the moment that
-- group's panel is opened otherwise.
--
-- Reads the LIVE filterLists (not a hardcoded copy of the stock defaults), so
-- a customized profile merges correctly too, and bails out (leaves groups
-- untouched) if the active groups share no common flag at all, rather than
-- guessing a filter string with no confirmed-safe fallback.
--
-- LESSON for next time this area is touched: this fix's own "shipped" state
-- gave zero indication it had stopped doing anything - no error, no changed
-- behavior report for months, since a no-op single-group-forcing fix just
-- looks identical to "the user hasn't touched Filters." A fix that reads
-- config keys should be re-verified against the actual installed ElvUI source
-- whenever the SYMPTOM IT WAS BUILT FOR reappears, not assumed still-wired
-- just because it shipped once and nothing complained. See CLAUDE.md's own
-- "ElvUI ships near-daily" banner at the top of this file.
--
-- NOT YET LIVE-CONFIRMED as of this writing.
```

#### FIX: Power Prediction custom color's alpha silently discarded (ElvUI bug)

```lua
-- User report 2026-09-10: "using ElvUI power prediction custom color, set it
-- to white but with a lot of opacity [transparency] but I get a full white
-- opaque [result]." Confirmed via ElvUI's own source (UnitFrames.lua,
-- UF:SetStatusBarColor): the VISIBLE fill texture's alpha (mainA) is computed
-- purely from `bar.isTransparent`/`UF.multiplier` - the custom color's own
-- `.a` field is only ever written into `backA`, which feeds the BACKGROUND
-- texture (`bar.bg`), never the actual bar fill you look at. ElvUI's own
-- "Custom Color" toggle for Power Prediction lets you pick an alpha in the
-- color swatch, but that alpha is never applied to what you actually see -
-- confirmed a genuine upstream ElvUI bug, not anything ValuTools was doing.
--
-- FIX (AddonTweaks.lua, powerPredictionAlphaFix toggle, default true):
-- hooksecurefunc on each Power Prediction bar's OWN status bar texture
-- SetVertexColor, discovered per-instance via E.oUF.objects (the same
-- proven-reliable registry from ClassResources' removed Power Auto-Hide
-- history above). Deliberately NOT hooking the shared UF.PostUpdatePowerColor
-- table method - that's a plain field copy taken once at element-construction
-- time, so hooking the table method would be a permanent no-op for every bar
-- that already exists by the time this addon's init() runs (the exact mistake
-- already made and fixed once for a different feature, same section above).
-- The "already hooked" guard is keyed by the TEXTURE OBJECT itself, set
-- BEFORE calling hooksecurefunc - not by reading back the texture's own
-- SetVertexColor field afterward (the OTHER mistake from that same history) -
-- SetVertexColor is a shared, metatable-backed native method here, not a
-- plain per-instance field, so keying by object is correct and matches
-- GlobalStyle.lua's own proven-safe per-instance backdrop/bg color hooks.
-- Corrects ONLY the alpha component, only while Power Prediction's own Custom
-- Color toggle is enabled - R/G/B and ElvUI's own default alpha behavior are
-- untouched.
```

#### BUG (fixed, CONFIRMED live via BugSack, 1516x): comparing GetVertexColor's own return value directly threw on a secret number

```lua
-- Shipped same day as the fix above. Live error:
--   AddonTweaks.lua:1186: attempt to compare local 'a' (a secret number
--   value, while execution tainted by 'ElvUI_ValuTools')
--   ... in function <PostUpdateColor> ... oUF power.lua ... UpdateAllElements
--   ... SecureStateDriver.lua
-- Locals dump showed r/g/b/a ALL secret at the moment of the throw
-- (c={a=0.358072,r=1,g=1,b=1} - the user's own chosen color, perfectly plain -
-- but GetVertexColor()'s CURRENT return, reflecting whatever ElvUI/oUF's own
-- power-color update had JUST fed the texture, was tainted).
--
-- ROOT CAUSE: the original code did
--   local ok, r, g, b, a = pcall(tex.GetVertexColor, tex)
--   if not ok or a == c.a then return end -- <- throws: comparing a secret directly
-- - the exact "never compare a secret value directly" mistake this file's own
-- top-level Secret Value Taint section has warned about since this addon's
-- earliest history, just not applied to this brand-new fix when it was
-- written. Firing from deep inside oUF's UpdateAllElements/SecureStateDriver
-- chain (per the live stack trace) at 1516x in one session - this update path
-- runs very frequently during real play.
--
-- FIX: guard the comparison with issecretvalue() (same pattern as the
-- Details! print() wrapper and every other secret-value guard in this file);
-- when the current alpha can't be safely compared, just re-set it
-- unconditionally instead of trying to skip a redundant write - feeding
-- secret r/g/b values INTO SetVertexColor (a Blizzard C function) is safe,
-- only comparing them in Lua is not. Also wrapped the WHOLE function body in
-- one pcall with a rate-limited (10s) error print, matching this file's
-- "Common Patterns" guidance for any hooksecurefunc callback running inside a
-- Blizzard update chain - the previous version only individually pcall'd the
-- GetVertexColor/SetVertexColor calls, leaving the `a == c.a` comparison
-- itself completely unguarded in between them.
```

### LootRollHistory

```lua
-- The loot roll window is _G.GroupLootHistoryFrame.
--
-- CORRECTED (2026-08-30, via Blizzard's actual live source, not a guess): every
-- earlier version of this file assumed GroupLootHistoryFrame lived in a lazy
-- addon ("Blizzard_GroupLootHistoryFrame") that had to be loaded on demand -
-- that lazy addon NEVER EXISTED in the current client. Fetched
-- Blizzard_FrameXML/Mainline/LootHistory.lua directly (raw.githubusercontent.com,
-- Gethe/wow-ui-source): GroupLootHistoryFrame, ToggleLootHistoryFrame(), and
-- SetLootHistoryFrameToEncounter() are all defined there, in base FrameXML,
-- always loaded from login. There was never anything to lazy-load - the old
-- C_AddOns.LoadAddOn("Blizzard_GroupLootHistoryFrame") call was a harmless
-- no-op (unknown addon name, silently fails) that happened to never matter
-- because the frame was already there regardless. Removed the dead lazy-load
-- code entirely.
--
-- Options live under the blizzardTweaks group (loads earlier in the TOC).
--
-- CURRENT DESIGN (REWRITTEN 2026-10-14, supersedes every entry below it): the only thing
-- the module does is UnregisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER") on the frame (the
-- single automatic opener in Blizzard's source; Toggle/SetLootHistoryFrameToEncounter are
-- manual). No SetItemRef / ToggleLootHistoryFrame / SetLootHistoryFrameToEncounter wraps,
-- no OnShow gate, no forced Show(). /vtloot (VT.OpenLootHistory) no longer opens the frame
-- itself - it prints Blizzard's own slash (SLASH_OPEN_LOOT_HISTORY1) and only falls back to
-- frame:Show() if that string doesn't exist.
```

#### BUG (fixed 2026-10-14, the module's own design): 36x SharedTooltipTemplates.lua:213 and 176x FrameUtil.lua:223 "tainted by 'ElvUI_ValuTools'" when hovering loot roll rows

```lua
-- Trace (BugSack): LootHistory.lua:26 OnEnter -> SetTooltip (:71) -> Init -> LayoutFrame:
-- Layout -> GetUnscaledFrameRect "attempt to perform arithmetic on local 'frameLeft' (a
-- secret number value, while execution tainted by 'ElvUI_ValuTools')", and SetTooltip (:72)
-- -> GameTooltip_InsertFrame comparing a secret frameWidth. No ValuTools frame in either
-- stack - the OnEnter itself is Blizzard's.
--
-- ROOT CAUSE: taint is sticky on DATA, not just on the call. Every path that opened the
-- window went through addon code: wrapped globals (SetItemRef/ToggleLootHistoryFrame/
-- SetLootHistoryFrameToEncounter are read by Blizzard's secure chat-link code, so the
-- execution is tainted the moment it reads our replacement), our forced
-- pcall(frame.Show, frame), and /vtloot's frame:Show(). OnShow -> OpenToEncounterInternal ->
-- DoFullRefresh then ran tainted and stored the roll tables (self.encounterInfo, each
-- element's self.dropInfo with its rollInfos) as tainted fields. Later, the mouse-driven
-- OnEnter is secure code that READS dropInfo, which taints it by us, and SetTooltip then
-- compares/does arithmetic on secret roll widths -> throws, every hover. Same mechanism as
-- the AddonTweaks GameTooltip widget-set wrappers (REMOVED the same day, see that section).
--
-- WHY THE OLD DESIGN EXISTED: the OnShow gate needed to know "manual click vs auto-open",
-- which is only possible by wrapping the globals before Blizzard's Show() (a post-hook runs
-- too late - see the SetItemRef entry below). Once LOOT_HISTORY_GO_TO_ENCOUNTER is
-- unregistered there is no auto-open left to tell apart. The "already selected: true,
-- found: false" corner case was self-inflicted: the gate's Hide() ran during the event
-- handler's Show(), OnHide reset selectedEncounterID = nil, then the handler's
-- OpenToEncounter() re-set it on a HIDDEN frame, so the next link click hit Blizzard's
-- early return. A frame that was never auto-opened never gets there.
--
-- Do NOT reintroduce a wrapper, HookScript-that-Hide()s or a forced Show() here. Anything
-- that opens this window from addon code taints its roll tooltips. If a future change needs
-- to open it programmatically, the only clean route is a Blizzard-initiated one (their slash
-- command / chat link), not our own call. The entries below are history.
--
-- NOT YET LIVE-CONFIRMED. The old wrap-based design was confirmed live (2026-08-31); the
-- new one relies on the event unregister ALONE, which shipped 2026-09-06 only as a
-- supplement. Check after a /reload: (1) kill a boss with Block Auto-Open on - the window
-- must NOT open; (2) click the chat "[View Loot Rolls]" link - it opens; (3) hover roll
-- rows - no "tainted by 'ElvUI_ValuTools'" errors. If (1) fails, the cause is another
-- opener, not a missing gate: find it in LootHistory.lua before adding anything - a
-- HookScript OnShow gate that Hide()s is itself a taint source (its OnHide writes nil
-- into selectedEncounterID from our execution, which the next link click then reads).
```

#### HISTORY (superseded 2026-10-14, see above): the wrap-based design


#### BUG (fixed): hooksecurefunc on SetItemRef always ran too late

```lua
-- Two earlier designs both tried to recognise "a [Loot] link click, not an
-- auto-open" from the OUTSIDE, via a hooksecurefunc("SetItemRef", ...) POST-hook:
--   v1: exact lastBlocked == GetTime() match
--   v2: a "within N seconds" window (lastLinkClick)
-- Both were built on the same wrong assumption: that our post-hook would run at
-- roughly the same time as the frame's Show(). CONFIRMED in-game via temporary debug
-- prints that this is backwards - GroupLootHistoryFrame:Show() happens SYNCHRONOUSLY,
-- NESTED INSIDE Blizzard's own SetItemRef execution. A hooksecurefunc post-hook only
-- runs after the ENTIRE original call - including anything nested inside it -
-- returns. So OnShow always fired using a STALE lastLinkClick from long before the
-- actual click (confirmed by print order: "OnShow fired" printed BEFORE "SetItemRef
-- fired" for the same click), and every manual click got hidden as if it were an
-- auto-open. No amount of window-tuning could ever fix an ordering bug.
--
-- FIX: wrap SetItemRef directly instead of hooksecurefunc, so lastLinkClick updates
-- BEFORE the original runs (and therefore before anything it Show()s):
local origSetItemRef = _G.SetItemRef
_G.SetItemRef = function(...)
    lastLinkClick = GetTime()
    return origSetItemRef(...)
end
-- SetItemRef is a plain, addon-extensible global (the standard hyperlink-click entry
-- point) - not a secure/protected widget method - so wrapping it directly is the
-- established, safe pattern many addons already use for chat-link interception. This
-- is NOT the same class of risk as "NEVER override a secure C method on GameTooltip"
-- elsewhere in this file - that warning is about overriding a PROTECTED FRAME'S OWN
-- method that Blizzard's secure layout system relies on internally, a fundamentally
-- different target.
```

#### BUG (fixed): the SetItemRef fix above never covered the actual [Loot]/[View Loot Rolls] click

```lua
-- User report: clicking [Loot]/[View Loot Rolls] in chat still didn't open the
-- window (with Block Auto-Open on) - the SetItemRef fix directly above looked
-- complete (right ordering fix, right "wrap don't hooksecurefunc" reasoning) but
-- was solving for the wrong link type the whole time.
--
-- CONFIRMED via Blizzard's actual current client source (github.com/Gethe/
-- wow-ui-source, Interface/AddOns/Blizzard_ChatFrameBase/Shared/SlashCommands.lua,
-- fetched via `gh api repos/Gethe/wow-ui-source/contents/...`, not guessed):
--   OPEN_LOOT_HISTORY = "OPEN_LOOT_HISTORY",
--   ...
--   SlashCommandUtil.CheckAddSlashCommand(SLASH_COMMAND.OPEN_LOOT_HISTORY, ...,
--       function(msg) ToggleLootHistoryFrame(); ...)
-- "[Loot]"/"[View Loot Rolls]" is NOT a hyperlink - it's a slash-command-style
-- chat link. Clicking it runs a registered slash command that calls
-- ToggleLootHistoryFrame() directly, never touching SetItemRef at all. So
-- lastLinkClick never got set for this specific click, the "was this a recent
-- manual click" check always failed, and our own OnShow hook immediately hid the
-- window Blizzard had just correctly opened - the click wasn't being ignored, we
-- were closing it ourselves a moment later. The SetItemRef wrap isn't wrong, it's
-- just aimed at a different (real, but unrelated) class of chat link.
--
-- FIX: wrap ToggleLootHistoryFrame the same way, for the same ordering reason
-- (very plausibly Shows the frame synchronously inside itself too - same nested-
-- call trap the SetItemRef fix above already had to solve once, no reason to
-- assume this one is different without checking, so it gets the same treatment
-- rather than a hooksecurefunc):
local origToggle = _G.ToggleLootHistoryFrame
_G.ToggleLootHistoryFrame = function(...)
    lastLinkClick = GetTime()
    return origToggle(...)
end
-- Same safety class as the SetItemRef wrap - plain, addon-extensible Blizzard
-- global invoked from chat/slash-command handling, not secure/combat UI.
```

#### BUG (fixed): the ToggleLootHistoryFrame wrap above never covered the actual [View Loot Rolls] click either — it was a one-shot check with no retry

```lua
-- User reported the click stopped working again later, with no code changes to
-- this file in between. Root cause: the wrap above was installed via a ONE-TIME
-- `if _G.ToggleLootHistoryFrame then ... end` check, run only once from init().
-- If that global didn't exist YET at that exact moment, the wrap never got
-- installed for the rest of the session, ever - unlike GroupLootHistoryFrame's
-- own frame hook, which already retries via ADDON_LOADED, the FUNCTION wrap had
-- no equivalent retry at all.
--
-- Checked Blizzard's current live source tree for where GroupLootHistoryFrame /
-- ToggleLootHistoryFrame actually live now (via the GitHub API - contents
-- listing, git trees API to rule out pagination truncation, not a guess):
-- Blizzard_GroupLootHistoryFrame does NOT exist as its own top-level addon
-- folder in the current tree at all (confirmed via a full, untruncated 348-entry
-- listing of Interface/AddOns). ToggleLootHistoryFrame is still called from
-- Blizzard_ChatFrameBase/Shared/SlashCommands.lua (confirmed via direct fetch),
-- but its DEFINITION couldn't be located anywhere in the mirrored tree - Blizzard
-- has very plausibly consolidated the loot-history lazy addon into something
-- else without leaving an obvious file to point at.
--
-- FIX: rather than guess the new location, made the wrap robust to not knowing
-- it. EnsureToggleWrapped() is now idempotent (guarded by a toggleWrapped flag)
-- and retried from multiple points instead of a single check: immediately at
-- init, on EVERY ADDON_LOADED (widened from just the one specific lazy addon
-- name, since which addon actually defines it is no longer known), and on a
-- short timer (1/3/5/10/15s) for the first ~15 seconds after login - so
-- whenever Blizzard actually defines the global during that window, this addon
-- catches it instead of depending on a one-shot check racing it.
```

#### RESOLVED: the "lazy addon" was never real — found via Blizzard's actual source, plus a second link-click mechanism identified

```lua
-- The retry fix above still didn't make the panel appear for a "lootHistory:2898"
-- style link click (confirmed via diagnostics: SetItemRef WAS firing with the
-- link). Rather than guess a further retry tweak, fetched Blizzard's actual live
-- source directly (raw.githubusercontent.com/Gethe/wow-ui-source,
-- Blizzard_FrameXML/Mainline/LootHistory.lua) and got the definitive answer:
--
-- GroupLootHistoryFrame, ToggleLootHistoryFrame(), and a THIRD function,
-- SetLootHistoryFrameToEncounter(encounterID), are ALL defined in base
-- FrameXML - always loaded from login, never a lazy addon. The
-- "Blizzard_GroupLootHistoryFrame" lazy addon this file had assumed existed
-- since the very first version was never real in the current client - every
-- C_AddOns.LoadAddOn() call against it was a harmless no-op the whole time,
-- coincidentally never mattering because the frame was already there
-- regardless. Removed the dead lazy-load code entirely (HISTORY_FRAMES
-- simplified to a single confirmed name, LAZY_ADDON and its ADDON_LOADED
-- listener removed, replaced with a plain PLAYER_ENTERING_WORLD retry as
-- cheap insurance).
--
-- Also found: "[View Loot Rolls]"-in-chat and "lootHistory:<id>" links are TWO
-- DIFFERENT mechanisms, both confirmed live in this session. The first goes
-- through the OPEN_LOOT_HISTORY slash command -> ToggleLootHistoryFrame() (the
-- one this file already wrapped). The second goes through
-- SetLootHistoryFrameToEncounter(), whose own Blizzard source reads:
local function SetLootHistoryFrameToEncounter(encounterID)
    if GroupLootHistoryFrame.selectedEncounterID == encounterID then return end -- no-op
    -- ...only Show()s if encounterID is found in C_LootHistory.GetAllEncounterInfos()
end
-- Two ways this can legitimately do NOTHING, entirely Blizzard-side, regardless
-- of anything this addon does: the encounter is already selected, or its loot
-- history has aged out of the client's buffer. Added a diagnostic wrap on
-- SetLootHistoryFrameToEncounter itself reporting both conditions.
```

#### BUG (fixed): "already selected" was a real, fixable gap, not just a diagnostic data point

```lua
-- CONFIRMED live (2026-08-30): a real click produced
-- "SetLootHistoryFrameToEncounter(2922) called - already selected: true, found
-- in current history: false". The "already selected" branch is genuinely worth
-- fixing: Blizzard's own function returns immediately in that case, and Show()
-- only ever happens as a side effect of the OpenToEncounter path that early
-- return skips - so if the panel is actually hidden right now (Block Auto-Open
-- closed it, or the user closed it manually), that guard leaves it hidden even
-- though the click was an unambiguous request to see it.
--
-- FIX: force the panel open ourselves when this specific case is detected
-- (already selected AND not currently shown):
local result = origSetEncounter(encounterID, ...)
if alreadySelected and frame and not frame:IsShown() then
    allowShow = true
    pcall(frame.Show, frame)
end
return result
-- Deliberately did NOT also force a DoFullRefresh: the SAME click showed
-- "found in current history: false" too - this encounter's data has aged out
-- of C_LootHistory entirely, and DoFullRefresh indexes self.encounterInfo
-- fields directly with no nil guard on Blizzard's side. Revealing whatever the
-- panel already has cached is safe; forcing a refresh against data Blizzard's
-- own client has already discarded is not, and there is nothing this addon can
-- do to bring that data back regardless.
```

#### CONFIRMED (2026-08-31, live, real boss kill): the fix works — diagnostic prints removed

```lua
-- User's chat log from a real boss kill showed the exact intended path firing in
-- order: SetItemRef() caught a "lootHistory:3497" link -> SetLootHistoryFrameTo-
-- Encounter(3497) hit the "already selected: true, found in current history:
-- false" case -> the force-Show() fired -> GroupLootHistoryFrame's OnShow saw
-- allowShow and let it stay open. Not a synthetic test - the panel visibly opened
-- right when the boss died. This closes the "already selected" investigation for
-- good; the "found in current history: false" half remains a genuine Blizzard-
-- side data-retention limit (see above), not something to chase further.
--
-- ReportLootDiag and every call site (onshow_allow/onshow_recent/onshow_hide,
-- toggle_wrapped/toggle_called, set_encounter_called, setitemref_loot) removed
-- now that they've done their job - this file's own established convention for
-- debug scaffolding once a bug is confirmed fixed live (see "Debug Slash
-- Commands" at the end of this file). The underlying fix logic (SetItemRef/
-- ToggleLootHistoryFrame/SetLootHistoryFrameToEncounter wraps, the OnShow gate)
-- is untouched - only the chat-print layer is gone.
```

#### HARDENING (2026-09-06): unregister LOOT_HISTORY_GO_TO_ENCOUNTER outright, on top of the OnShow gate above

```lua
-- Found by comparing against LuckyoneUI (a separate ElvUI-plugin addon the
-- user downloaded to cross-reference feature implementations), which does
-- exactly this for the same problem. Verified independently against
-- Blizzard's own real source (Blizzard_FrameXML/Mainline/LootHistory.lua,
-- fetched via `gh api`, not copied blind):
--   local LootHistoryFrameAlwaysListenEvents = {
--       "LOOT_HISTORY_GO_TO_ENCOUNTER", "LOOT_HISTORY_CLEAR_HISTORY",
--   };  -- registered once in OnLoad, independent of Show/Hide state
--   function LootHistoryFrameMixin:OnEvent(event, ...)
--       if event == "LOOT_HISTORY_GO_TO_ENCOUNTER" then
--           local encounterID = ...;
--           self:Show();
--           self:OpenToEncounter(encounterID);
-- This is THE dedicated "auto-show and jump to this encounter" trigger -
-- structurally separate from both manual paths this file already handles
-- (ToggleLootHistoryFrame, only ever called by a real [View Loot Rolls]
-- click; SetLootHistoryFrameToEncounter, only ever called by a
-- lootHistory:<id> link) - unregistering it can't affect either.
--
-- Added as a SUPPLEMENT to the OnShow-block mechanism above, not a
-- replacement - that system is confirmed live and working (real boss kill,
-- 2026-08-31). SetGoToEncounterEventRegistered(registered) toggles the one
-- event both ways, wired into init, the existing PLAYER_ENTERING_WORLD retry,
-- and the options toggle's own set() - so turning "Block Auto-Open" off live
-- correctly re-registers the event rather than leaving it silently disabled.
-- LOOT_HISTORY_CLEAR_HISTORY is left untouched (unrelated to auto-open).
```

---

## WoW 12.x — Secret Value Taint (CRITICAL)

Secret values are a WoW 12.x security mechanism. Most Lua operations on them throw errors.

### Operations that THROW on secret values

```lua
if secretBool then             -- ERROR: "attempt to use a secret value as a boolean"
not secretBool                 -- ERROR: "attempt to negate a secret boolean value"
secretBool == true             -- ERROR
secretString:match(...)        -- ERROR
secretString ~= ""             -- ERROR
secretNum == 0                 -- ERROR
secretNum > 0                  -- ERROR
hp / hpMax * 100               -- ERROR if either is tainted
string.format("%s", secret)    -- propagates taint (Lua C functions taint output)
FontString:GetText()           -- returns secret if SetText(secret) was called
frame:GetAlpha()               -- returns secret after SetEventIconTextures
tostring(secretBool)           -- sometimes throws (not always safe)
someTable[secretValue]         -- ERROR: "attempted to index a table that cannot be
                                --  indexed with secret keys" - confirmed in-game via
                                --  button.texture:GetTexture() (see DetachedDebuffs)
                                --  returning secret even for the PLAYER'S OWN aura icon
```

### Safe operations on secret values

```lua
secretBool ~= nil                            -- existence check ONLY
issecretvalue(x)                             -- check if tainted (returns bool, plain)
x or y                                       -- safe or-chain
C_CurveUtil.EvaluateColorValueFromBoolean(secretBool, v_true, v_false)  -- returns plain float
frame:SetAlphaFromBoolean(secretBool, a_true, a_false)                   -- safe Blizzard method
not v                                        -- SAFE on secret numbers, NOT on secret booleans
-- Passing secret values to Blizzard C functions (SetText, etc.) is safe
```

### An uncaught error touching a secret value can cascade into UNRELATED Blizzard code

```lua
-- Confirmed in-game (DetachedDebuffs stagger filter): an unguarded someTable[secretTex]
-- inside a hooksecurefunc(E, "Auras_UpdateButton", ...) callback threw - and that
-- callback runs synchronously INSIDE Blizzard's own update chain (Configure_Auras ->
-- Auras_UpdateButtons -> Auras_UpdateButton). The uncaught error left the REST of that
-- execution tick tainted by our addon, and later, unrelated Blizzard code running in
-- the same tick (Blizzard_MawBuffs, ObjectiveTracker) started throwing too:
--   "GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by
--    'ElvUI_ValuTools'"
-- The lesson generalizes beyond this one hook: ANY hooksecurefunc callback that runs
-- inside a Blizzard update chain (not just Auras_UpdateButton) should pcall-wrap its
-- body. An error there isn't contained to "this hook breaks" - it can break other
-- addons' and Blizzard's own UI for the rest of that tick.
--
-- CONFIRMED A SECOND TIME (CastColors, different mechanism): a C_Timer.NewTicker
-- callback comparing an EvaluateColorValueFromBoolean-derived value in Lua threw on
-- EVERY tick, and produced the IDENTICAL Blizzard_MawBuffs/ObjectiveTracker cascade -
-- so this is not specific to hooksecurefunc/Auras_UpdateButton, it is a property of
-- secret-value errors during ANY frequently-recurring addon callback (ticker, event
-- handler, hook). ALSO: the ticker's own pcall wrapper swallowed the error SILENTLY
-- (no E:Print), which is why the bug was invisible except via its cascade - prefer the
-- ok/err-capturing pcall pattern (see "Common Patterns" below) over a bare
-- pcall(function() ... end) with the result discarded, especially inside anything that
-- runs on a timer.
--
-- "Documented plain" is not the same claim as "every usage is safe": a function whose
-- return is confirmed plain for one usage pattern (e.g. feeding it straight to a
-- Blizzard C fn like SetAlpha) is NOT thereby confirmed plain for a DIFFERENT usage
-- (e.g. comparing that same return with `> 0.5` in Lua) - CastColors' kick-ready
-- decision looked like it was reusing an already-proven-safe EvaluateColorValueFromBoolean
-- pattern, but comparing its chained result in Lua was a new, never-verified claim
-- that turned out to be false. Verify the SPECIFIC operation, not just the function.
```

### FORBIDDEN objects are a stricter, separate protection from secret VALUES

```lua
-- Confirmed in-game (DetachedDebuffs duration-font hook): "calling 'GetFont' on bad
-- self (Attempt to access forbidden object from code tainted by an AddOn)". This is
-- NOT the same mechanism as everything else in this section. A secret VALUE still
-- lets you call read-only Blizzard C methods on the object that holds it (GetFont,
-- GetText, etc. all work fine even if what they RETURN is secret). A FORBIDDEN OBJECT
-- blocks ALL method calls on it outright, including plain read-only getters - there is
-- no safe operation to fall back on, only "don't touch it".
--
-- This FontString was part of Blizzard's secure CustomAuraContainerTemplate (same
-- 12.1 AuraContainer system as DetachedDebuffs' other bugs) and became forbidden
-- under some not-yet-pinned-down circumstance. Guard with IsForbidden() before EVERY
-- touch - reads AND writes, AND before installing any hook on the object, since
-- hooksecurefunc itself touches the object's method table:
if obj.IsForbidden and obj:IsForbidden() then return end
```

### Key patterns

```lua
-- Range check: UnitInRange returns secret bool — use UnitIsVisible instead
local visible = UnitIsVisible(unit)  -- plain bool

-- Zero-check for possibly-tainted numbers:
if not issecretvalue(v) and v == 0 then ... end

-- Mana percent: UnitPowerPercent returns 0.0–1.0 in 12.x (NOT 0–100)
local pct = UnitPower(unit) / UnitPowerMax(unit) * 100  -- guard with issecretvalue

-- Absorbs tag pattern:
if issecretvalue(v) then TruncateWhenZero(v) else AbbreviateNumbers(v) end
-- TruncateWhenZero: plain 0→nil, tainted 0→"" (truthy), non-zero→string. Never compare return.

-- EvalBool for restricted (not addon-tainted) secret bools:
EvalBool(secretBool, val_if_true, val_if_false)  -- safe for GetSpellCooldown results
```

---

## WoW 12.x — Event Registration Rules

```lua
-- NEVER call RegisterEvent inside ENCOUNTER_START — ADDON_ACTION_FORBIDDEN in 12.x
-- Always pre-register at init time with an inCombat flag guard.

-- RegisterUnitEvent multi-unit form SILENTLY FAILS in 12.x:
frame:RegisterUnitEvent("UNIT_HEALTH", "player", "target")  -- WRONG: only fires for one

-- Correct pattern:
frame:RegisterEvent("UNIT_HEALTH")
frame:SetScript("OnEvent", function(_, _, unit)
    if unit ~= "player" then return end
    -- ...
end)
```

---

## WoW 12.x — C_UnitAuras in Combat

```lua
-- During encounters, GetUnitAuraBySpellID / GetAuraDataBySpellID return nil
-- for non-whitelisted spell IDs. Combat-safe spell IDs are hardcoded by Blizzard.
-- Pattern: maintain COMBAT_SAFE_SPELLS table; set inCombat=true on ENCOUNTER_START.

-- NEVER use GetAuraDataBySpellID for general use — may not exist in all 12.x builds.
-- Use GetUnitAuraBySpellID instead.
-- GetAuraDataByIndex is NOT safe in combat (may throw or return nil).

-- Whether an aura is readable is a property of the SPELL ID, not of the API you
-- call: a secret aura (e.g. Bloodlust 2825) comes back nil from every query path
-- in combat. Probe with C_Secrets.ShouldSpellAuraBeSecret(id) rather than guessing,
-- and if the aura you want is secret, find a NON-secret proxy for it — for lust
-- that's the Sated debuff. See the SoundAlerts → Bloodlust section.
```

---

## WoW 12.x — Other API Notes

```lua
-- Merchant API (12.x)
C_MerchantFrame.GetItemInfo(index)  -- NOT GetMerchantItemInfo
-- returns: name(1), texture(2), price(3), qty(4), numAvail(5), isPurchasable(6), isUsable(7), extendedCost(8)
_G.GetMerchantNumItems()            -- still a global (not moved to C_MerchantFrame)
_G.GetMerchantItemCostInfo/Item     -- still globals

-- Item API
C_Item.GetItemInfo(id)   -- preferred; _G.GetItemInfo also works
GetItemSpell(itemID)     -- returns (spellName, spellID) — need second return for IsSpellKnown

-- Action bar helpers
local fn = _G["GetOverrideBarIndex"] or (C_ActionBar and C_ActionBar.GetOverrideBarIndex)
-- Many "Has*ActionBar" globals removed — use secure state driver macros instead

-- Cast info return counts:
UnitCastingInfo(unit)   -- 9 values: +protected as 6th, +notInterruptible, +spellID
UnitChannelInfo(unit)   -- 8 values: NO protected field

-- SetRaidTarget: fully protected in 12.x (ADDON_ACTION_FORBIDDEN) — AutoMarker impossible

-- C_Spell.GetSpellInfo.castTime: restricted secret value — comparisons always fail
-- Use pcall + fallback window instead

-- COMBAT_LOG_EVENT_UNFILTERED is HasRestrictions-flagged in 12.x ("Midnight") — ANY
-- addon calling Frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED") throws
-- ADDON_ACTION_FORBIDDEN, unconditionally, for every addon, confirmed via a real
-- external addon's own source (KiraUI-Plugin, inspected 2026-08-28 at the user's
-- direction: KiraUI-Plugin_ToS.lua's own header comment states "COMBAT_LOG_EVENT_
-- UNFILTERED is flagged HasRestrictions, so an addon registering it triggers
-- ADDON_ACTION_FORBIDDEN - it is not a thing that can be pcalled around" and
-- KiraUI-Plugin_CombatText.lua/Externals.lua both independently confirm the same
-- thing). This is a hard client restriction, NOT a taint/timing issue — it is NOT
-- fixable by pcall, by deferring via C_Timer.After, or by moving the call to a
-- later lifecycle hook (update() instead of init(), etc.) - three separate attempts
-- at exactly that, chasing a SoundAlerts.lua Bloodlust-detection bug, all failed
-- identically before this was root-caused. GroupInterrupts.lua already knew this
-- and works around it via UNIT_SPELLCAST_SUCCEEDED instead (see its own comment:
-- "COMBAT_LOG_EVENT_UNFILTERED is blocked via Frame:RegisterEvent() in WoW 12.x") -
-- that fact just hadn't made it into this file until now.
--
-- CORRECTED (2026-09-07, via a live in-game test, not a guess): the restriction is
-- NARROWER than "unconditionally, for every addon" - it's specifically about
-- registering from INSIDE a function call chain. A pcall'd
-- Frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED") at pure FILE-LOAD SCOPE (plain
-- top-level code, before any function ever runs - the exact technique
-- GroupInterrupts.lua's own event frames already use for a DIFFERENT
-- ADDON_ACTION_FORBIDDEN case) registered successfully, live, on this client. All
-- three of the original failed attempts registered from inside a function (init(),
-- a deferred C_Timer.After(0), and update()) - none tried file-load scope, so the
-- "hard client restriction, not a taint/timing issue" conclusion above was itself
-- an overgeneralization from incomplete evidence. Do NOT re-open the original
-- SoundAlerts.lua Bloodlust chase based on this alone - that detection already
-- works via the UNIT_SPELLCAST_SUCCEEDED design and there's no reason to touch a
-- working feature - but for a NEW feature needing raw combat log access, file-load
-- scope is worth trying before assuming it's blocked.
--
-- That said: for a live DPS/HPS-style meter specifically, prefer Blizzard's own
-- native C_DamageMeter API (see its own section below) over parsing
-- COMBAT_LOG_EVENT_UNFILTERED directly - it's sanctioned, pre-aggregated, and
-- confirmed via LuckyoneUI's own installed source to be what modern meter addons
-- actually build on in this expansion rather than raw combat-log parsing.

-- CORRECTED AGAIN (2026-09-18, PingIndicator.lua's own saga, live BugSack
-- proof): the "file-load scope bypasses the restriction" finding above does
-- NOT generalize to every HasRestrictions-flagged event. UNIT_PING_PIN_ADDED/
-- REMOVED (PingManagerSecureDocumentation.lua, also HasRestrictions=true)
-- throws ADDON_ACTION_FORBIDDEN for a third-party addon's RegisterEvent call
-- EVEN AT PURE FILE-LOAD SCOPE - confirmed live, not guessed
-- ("[ElvUI_ValuTools/Modules/PingIndicator.lua]:347: in main chunk", 11x via
-- BugSack). Each HasRestrictions event needs its own live verification before
-- assuming a workaround proven for ONE of them (scope, pcall, deferral, etc.)
-- carries over to another - "Blizzard's own code registers this with a plain
-- RegisterEvent and no guard" is also NOT sufficient evidence it's safe for an
-- addon (Blizzard's own frames run untainted; nothing outside Blizzard's own
-- code does, regardless of technique).
--
-- Also confirmed live, independently useful beyond this one event: pcall
-- catches the Lua-level throw from a protected-function violation (your own
-- ok/err branch runs correctly), but ADDON_ACTION_FORBIDDEN is ALSO reported
-- to BugGrabber/BugSack as a separate, independent notification regardless of
-- whether a local pcall caught it. Do not treat "no unconditional error print
-- fired from my own code" as proof "no protected-call violation happened" -
-- check BugSack too, since this class of error can surface there even when
-- your own pcall handled it gracefully.

-- Interface version: 120100 (WoW 12.1); the TOC also lists 120105 (12.1.5, expected 2026-10-07)
-- so the addon isn't flagged out of date the day that patch lands.
```

---

## WoW 12.x — Native C_DamageMeter API (found 2026-09-07, foundation for a future ValuTools meter)

```lua
-- Blizzard ships a NATIVE damage/healing meter in this expansion
-- (Blizzard_DamageMeter, _G.DamageMeter) - found while investigating whether a
-- custom ValuTools meter (to replace Details!) was even possible. LuckyoneUI's
-- own "DamageMeter" module (a separate ElvUI-plugin addon compared against this
-- one) turned out to NOT parse the combat log at all - it skins/re-lays-out
-- Blizzard's own native frame and reads C_DamageMeter directly. Confirmed
-- against Blizzard's real generated API docs (Blizzard_APIDocumentationGenerated/
-- DamageMeterDocumentation.lua, fetched via `gh api`, not guessed).
--
-- This sidesteps the whole COMBAT_LOG_EVENT_UNFILTERED question above entirely
-- for a DPS/HPS-style display - no raw combat-log parsing needed, Blizzard
-- already aggregates it.

-- Availability / enable:
C_DamageMeter.IsDamageMeterAvailable()  -- (isAvailable, failureReason)
SetCVar("damageMeterEnabled", 1)        -- CVar that turns the native system on/off entirely

-- Reading data:
C_DamageMeter.GetAvailableCombatSessions()               -- list of {sessionID, name, durationSeconds}
C_DamageMeter.GetCombatSessionFromType(sessionType, type) -- the live/current session, aggregated
C_DamageMeter.GetCombatSessionFromID(sessionID, type)     -- a specific past session
C_DamageMeter.GetCombatSessionSourceFromType(sessionType, type, sourceGUID, sourceCreatureID) -- one unit's breakdown
C_DamageMeter.GetSessionDurationSeconds(sessionType)
C_DamageMeter.ResetAllCombatSessions()

-- Events (all UniqueEvent, i.e. coalesced - fine to just re-pull on any of them):
DAMAGE_METER_COMBAT_SESSION_UPDATED(type, sessionID)
DAMAGE_METER_CURRENT_SESSION_UPDATED()
DAMAGE_METER_RESET()

-- DamageMeterCombatSession = { combatSources = {DamageMeterCombatSource, ...},
--                               maxAmount, totalAmount, durationSeconds }
-- DamageMeterCombatSource = { sourceGUID, sourceCreatureID, name, classFilename,
--                              specIconID, totalAmount, amountPerSecond,
--                              isLocalPlayer, deathRecapID, deathTimeSeconds,
--                              classification, sourceDisplayType, factionGroup }
--   ^ deathTimeSeconds/deathRecapID mean "deaths" for a simple meter can come
--     from THIS SAME structure - no separate UNIT_DIED tracking needed.
--   ^ CORRECTED (2026-09-07): interrupts and deaths ARE first-class native
--     meter types, not absent from this API as an earlier pass of this file
--     claimed. Enum.DamageMeterType has 11 values, not just damage/healing:
--       DamageDone=0, Dps=1, HealingDone=2, Hps=3, Absorbs=4, Interrupts=5,
--       Dispels=6, DamageTaken=7, AvoidableDamageTaken=8, Deaths=9,
--       EnemyDamageTaken=10
--     A simple meter's "kicks" column can query
--     GetCombatSessionFromType(sessionType, Enum.DamageMeterType.Interrupts)
--     directly - the SAME struct/API as damage/healing, just a different
--     DamageMeterType - rather than needing a separate tracking path.
--     GroupInterrupts.lua's own UNIT_SPELLCAST_SUCCEEDED-based tracking is
--     still a fine, already-proven alternative if the native Interrupts type
--     turns out to be secret/restricted in some context this hasn't been
--     tested against yet - not required as a fallback by default.
-- Enum.DamageMeterSessionType: Overall=0, Current=1, Expired=2.

-- CRITICAL - secret-value regime applies here too, same as everywhere else in
-- this file: GetCombatSessionFromID/FromType and
-- GetCombatSessionSourceFromID/FromType are ALL flagged SecretWhenInCombat=true
-- in Blizzard's own docs. Within DamageMeterCombatSource, `name` is
-- ConditionalSecret (may be secret sometimes); classFilename/specIconID/
-- isLocalPlayer/deathRecapID/classification are explicitly NeverSecret.
-- totalAmount/amountPerSecond (the actual DPS/HPS numbers) carry NO
-- NeverSecret/ConditionalSecret annotation in the docs - treat them as
-- POTENTIALLY secret while in combat until proven otherwise live, and guard
-- every read with issecretvalue() + pcall per this file's own established
-- pattern, exactly like every other combat-adjacent read in this codebase.
-- NOT yet live-tested - this is API-surface research from Blizzard's own docs,
-- not a confirmed-safe implementation.
```

---

## WoW 12.x — Countdown Events

```lua
-- Manual pull timers (BigWigs wraps C_PartyInfo.DoCountdown):
START_PLAYER_COUNTDOWN(_, _, timeSeconds)     -- fires
CANCEL_PLAYER_COUNTDOWN()                     -- fires

-- WoW built-in game countdowns (arenas, scenarios, etc.):
START_TIMER(timerType, timeSeconds, totalTime) -- fires
STOP_TIMER()                                   -- fires (may not exist on all builds)
-- WARNING: BG prep timers fire START_TIMER too, often at 60s+. Cap display at ≤ 30s.

-- M+ initial countdown: NOT a WoW event. Comes via BigWigs message bus only.
-- IsEncounterInProgress() guard: only use for START_PLAYER_COUNTDOWN.
-- Arenas fire START_TIMER BEFORE combat begins — do NOT skip with that guard.
```

---

## Stagger (Brewmaster Monk) — NO hard cap in the current patch

```lua
-- Checked live via web research 2026-09-12 (WebSearch/WebFetch against
-- warcraft.wiki.gg, Method's own Midnight 12.1 Brewmaster guide, Wowhead's
-- Stagger spell page, MMO-Champion) rather than assumed from training
-- knowledge - this addon's own session predates the Midnight expansion's
-- release, so pre-Midnight assumptions about Stagger balance are not
-- trustworthy without a fresh check.
--
-- Blizzard's own tiers (unrelated to any cap - these just drive the
-- Light/Moderate/Heavy bar color Blizzard shows natively):
--   Light    < 30% max HP
--   Moderate 30-59% max HP
--   Heavy    >= 60% max HP (the ceiling of this tier is NOT the pool's ceiling)
--
-- There is NO current hard cap on how high the Stagger pool itself can climb -
-- confirmed across all four sources above. A HARD cap did exist once (Legion
-- patch 7.2.5: staggered damage could not exceed 1000% of max health, with
-- excess bypassing Stagger and applying directly) but that cap is gone from
-- current patch notes and current wiki documentation. The pool can keep
-- accumulating past 100%, 150%, 200%+ indefinitely on sustained heavy hits as
-- long as the Monk survives to keep taking more - real M+/raid reports of
-- exceeding 200% before purifying are documented on the community forums.
--
-- The only UI-visible "cap" anyone sees is a display quirk: some frames/addons
-- visually top out their percentage readout around 99-100%, which is NOT the
-- same as the underlying pool being capped there.
--
-- Practical consequence for this addon: ClassResources.lua's Stagger color
-- tiers (colorOver100/colorOver150/colorOver200, see that module's own
-- section) are NOT chasing a fixed ceiling - they're just checkpoints on an
-- open-ended climb, and a future tier above 200% would be equally legitimate
-- to add if ever requested again.
```

---

## WoW 12.x — Sound IDs

```lua
-- Raid Warning (Sound\\Interface\\RaidWarning): FileDataID = 567397
-- (567394 was wrong — off by 3. Source of truth: BigWigs/Media/Media.lua)
-- 876098 = Sound\\Interface\\UI_RaidBossWhisperWarning (also muted for raid warnings)

-- Persistent mute (survives across sessions until UnmuteSoundFile):
MuteSoundFile(567397)
UnmuteSoundFile(567397)
-- vs PlaySoundFile mute: only affects one playback, not persistent
```

---

## WoW 12.x — secureexecuterange (THE UGLY)

```lua
-- MapCanvas executes callbacks inside secureexecuterange().
-- ANY hooksecurefunc on these functions causes ADDON_ACTION_FORBIDDEN:
--   C_QuestLog.AddWorldQuestWatch
--   C_SuperTrack.SetSuperTrackedQuestID / SetSuperTrackedContent
--   QuestUtil.TrackWorldQuest
--   C_ContentTracking.SetTrackedContent
-- Use events instead: SUPER_TRACKING_CHANGED, QUEST_WATCH_LIST_CHANGED,
--   CONTENT_TRACKING_UPDATE, ZONE_CHANGED_NEW_AREA
```

---

## WoW 12.x — Font & Cursor

```lua
-- ARIALN.TTF glyph support:
--   ≡ (U+2261 IDENTICAL TO)    — works
--   ● (U+25CF BLACK CIRCLE)    — works
--   ■ (U+25A0 BLACK SQUARE)    — works
--   ◆ (U+25C6 BLACK DIAMOND)   — NOT in subset, renders as tofu □

-- Cursor API (12.x):
SetCursor("Buy")          -- yellow buy arrow (works)
SetCursor("Gauntlet")     -- BLACK SQUARE (broken, do not use)
ShowInspectCursor()       -- magnifying glass cursor (works)
-- No "stop", "forbidden", or grey cursor available in 12.x addon API
-- Enum.CursorType exists but only covers internal types, not settable by addons
```

---

## BigWigs — Addon Internals

### Message Bus (NOT AceEvent)

BigWigs uses its own callback map. **Always use dot syntax.** Colon syntax is explicitly blocked.

```lua
local receiver = {}  -- any table; serves as the "self" namespace

-- Register:
BigWigsLoader.RegisterMessage(receiver, "EventName", function(event, sender, ...)
    -- ...
end)

-- Unregister:
BigWigsLoader.UnregisterMessage(receiver, "EventName")

-- Send (rarely needed from our code):
BigWigsLoader.SendMessage(receiver, "EventName", ...)
```

### Key Messages

| Message | Fired when | Callback signature |
|---|---|---|
| `BigWigs_StartCountdown` | M+ key start, pull timers | `(event, sender, nil, countdownType, duration, ...)` |
| `Blizz_StartCountdown` | BigWigs wraps C_PartyInfo.DoCountdown | `(event)` |
| `BigWigs_StopCountdown` | Pull cancelled | `(event, sender)` |

- `countdownType == "mythicplus"` for M+ key starts
- `countdownType == "pvp"` for arena pull timers (also via BigWigs)
- `duration` for M+ start is typically 9 (for the 10-second wall period, fires at 9s remaining)

### Registration Timing

```lua
-- Register AFTER PLAYER_ENTERING_WORLD + C_Timer.After(2) so all BigWigs plugins load:
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function()
    C_Timer.After(2, function()
        if registered or not BigWigsLoader then return end
        registered = true
        BigWigsLoader.RegisterMessage(receiver, ...)
    end)
end)
```

### Anonymous Frame Identification

BigWigs creates several frames with no global name. Identified by structural characteristics:

| Frame | How to identify |
|---|---|
| "Who Has a Key?" keystone popup | `UIParent` child, `GetFrameLevel()==9400`, `GetName()==nil or ""` |
| Message frames (normal) | `UIParent` child, strata `FULLSCREEN_DIALOG`, level 20, no name |
| Message frames (emphasized) | `UIParent` child, strata `FULLSCREEN_DIALOG`, level 30, no name |
| Weekly dungeon labels | `FontString` region on `ChallengesFrame.DungeonIcons[i]` anchored at `TOPLEFT`/`TOPRIGHT` |

> When scanning for strata: always check `not issecretvalue(strata)` before comparing —
> `GetFrameStrata` can return a secret value for some frames in 12.x.

### BigWigs Media Registration (BigWigs/Media/Media.lua)

```lua
-- BigWigs registers sounds via LibSharedMedia:
media:Register("sound", "BigWigs: Alert", "Interface\\AddOns\\BigWigs\\Media\\Sounds\\Alert.ogg")
media:Register("sound", "BigWigs: Alarm", "Interface\\AddOns\\BigWigs\\Media\\Sounds\\Alarm.ogg")
media:Register("sound", "BigWigs: Info",  "Interface\\AddOns\\BigWigs\\Media\\Sounds\\Info.ogg")
media:Register("sound", "BigWigs: Long",  "Interface\\AddOns\\BigWigs\\Media\\Sounds\\Long.ogg")
-- Source of truth for sound FileDataIDs: BigWigs/Media/Media.lua
-- FileDataID 567397 confirmed there for Sound\\Interface\\RaidWarning
```

### BigWigs Countdown Voice Packs

Registered via `addonTbl.API:RegisterCountdown(id, displayName, soundTable)`. Countdowns are arrays of sound paths for seconds 10→1. English packs: "Amy", "David", "Jim". Also locale-specific packs (enUS, deDE, etc.) in Heroes folder.

---

## ElvUI — Internals

### Module System

```lua
local E, L, V, P, G = unpack(ElvUI)
-- E = ElvUI core (main module)
-- L = locale table
-- V = visual/profile data (per-character)
-- P = profile defaults
-- G = global settings

local VT = E:NewModule("ValuTools", "AceEvent-3.0")   -- creates module with AceEvent mixin
local M  = E:GetModule("SomeModule")                   -- get existing module
local M  = E:GetModule("SomeModule", true)             -- silent (nil if not found)
```

### oUF Integration

```lua
-- oUF unit frames have .__elements table (registered element list)
-- NEVER use .unit to detect if something is an oUF frame (GameTooltip.unit is set by Blizzard)
-- IsOwnedByUnitFrame(frame): walk up 2-3 parent levels, check .__elements

-- ElvUI UF names:
"ElvUF_Player"   "ElvUF_Target"   "ElvUF_Focus"   "ElvUF_Pet"
"ElvUF_Party1"   etc.
```

### Key Globals/Fields

```lua
E.mult           -- pixel multiplier (screen DPI factor)
E.UIParent       -- ElvUI's UIParent substitute
E.media.normFont -- default ElvUI font path
E.media.blankTex -- 1×1 white texture path
E.TexCoords      -- {0.08, 0.92, 0.08, 0.92} (standard icon crop, use unpack())
E.InversePoints  -- table: "TOP"→"BOTTOM", "LEFT"→"RIGHT", etc.
E.Libs.LAB       -- LibActionButton-1.0
E.Libs.LSM       -- LibSharedMedia-3.0
```

### ConfigMode (Mover Filter)

```lua
-- Run once in VT:Initialize():
tinsert(E.ConfigModeLayouts, "VALUTOOLS")
E.ConfigModeLocalizedStrings["VALUTOOLS"] = "|cff52dccdValu|r|cffffd100Tools|r"
-- This makes /moveui → "ValuTools" show only VT movers
```

### ElvUI Template / Skinning

```lua
-- Apply ElvUI border template to a frame:
E:SetTemplate(frame, "Default")
-- or just set backdrop manually via VT:ApplySegmentStyle(frame)

-- Skin a StatusBar:
E:SetStatusBarTemplate(bar)
```

#### E.frames global registry — any frame touched by SetTemplate/CreateBackdrop gets auto-managed forever

```lua
-- Confirmed in-game (VehicleBar backdrop bug): once E:SetTemplate(frame, ...) or
-- frame:CreateBackdrop() (Toolkit.lua) has ever run on a frame, that frame is added to
-- E.frames, ElvUI's global registry of "frames I own the look of". Some time after
-- login, ElvUI's own coroutine-batched update system calls E:UpdateFrameTemplate() on
-- every entry in that registry, which does `self:SetTemplate(self.template, ...)` -
-- silently resetting ANY color you set afterward via a direct
-- SetBackdropColor()/SetBackdrop() call back to ElvUI's own default template.
-- This is invisible unless you trace it: it fires once, well after your own init
-- code already ran and looked correct.
--
-- If a VT frame uses ElvUI's own CreateBackdrop()/SetTemplate() (not a plain
-- CreateFrame() + manual SetBackdrop() call, which never touches E.frames at all),
-- opt it out immediately after creation:
frame.ignoreFrameTemplates = true   -- skips it in E:UpdateFrameTemplate() entirely
-- (E:UpdateFrameTemplate also honors self.ignoreUpdates, a broader flag - prefer
-- ignoreFrameTemplates since it's scoped to just this one refresh mechanism.)
```

---

## LibActionButton-1.0 (LAB)

```lua
-- Access via E.Libs.LAB
-- Create a button:
local btn = E.Libs.LAB:CreateButton(slot, name, parent, config)

-- Field names (casing is critical):
btn.icon       -- Texture (lowercase)
btn.cooldown   -- Cooldown frame (lowercase)
btn.Count      -- FontString for stack count (capital C)
btn.HotKey     -- FontString for keybind (capital H+K)
btn.IconBorder -- border frame (if exists)

-- GetDisplayCount works only in vehicle state
-- For skyriding, check C_ActionBar.GetActionDisplayCount(slot 121-132)
```

---

## Blizzard Frame Hierarchy Tips

### Scanning UIParent children safely

```lua
-- ipairs({UIParent:GetChildren()}) — creates a snapshot table to iterate safely
-- Always pcall per-child operations; some frames error on method calls
-- Check issecretvalue() on strata/level before comparing
```

### Finding frames with no global name

```lua
-- Pattern: look for unique structural properties (level, strata, size, parent)
-- Store result in a module-level upvalue after first find (avoid re-scanning every frame)
-- Always nil-guard; frame may not exist if addon not loaded

-- Hook pattern to suppress a found frame:
if not frame.vtHooked then
    frame.vtHooked = true
    hooksecurefunc(frame, "Show", function(self)
        if isEnabled() then C_Timer.After(0, function() pcall(self.Hide, self) end) end
    end)
end
```

---

## Common Patterns — The Good

```lua
-- Safe pcall wrap for entire event handler bodies:
frame:SetScript("OnEvent", function(_, event, ...)
    local ok, err = pcall(function() -- body -- end)
    if not ok then E:Print("|cffff0000VT Module:|r " .. tostring(err)) end
end)

-- API fallback guard for functions moved in 12.x:
local fn = _G["FuncName"] or (C_Something and C_Something.FuncName)

-- Sub-module guard for containers that may not be ready:
if not container then return end

-- Defer BigWigs / slow-loading addon registration:
C_Timer.After(2, function()
    if not BigWigsLoader then return end
    -- ...
end)

-- Invalidate cached backdrop on texture change:
VT_BACKDROP = nil
RefreshAllStyles()

-- Capture loop variable before closure (avoids classic Lua closure bug):
local hookDef = def
hooksecurefunc(v, "Method", function() use(hookDef) end)
```

---

## Common Pitfalls — The Bad & The Ugly

```lua
-- BAD: RegisterUnitEvent multi-unit silently fires for only one unit in 12.x
frame:RegisterUnitEvent("UNIT_HEALTH", "player", "target")  -- only fires player
-- GOOD: RegisterEvent + manual filter

-- BAD: GetAuraDataBySpellID — may not exist, restricted in combat
C_UnitAuras.GetAuraDataBySpellID(...)  -- fragile
-- GOOD: GetUnitAuraBySpellID for existence checks

-- BAD: hooksecurefunc on secureexecuterange-called functions (WQ tracking)
-- causes ADDON_ACTION_FORBIDDEN. Use events instead.

-- BAD: writing fields to Blizzard/oUF frames (frame.myField = x) — can propagate taint
-- GOOD: module-local table keyed by frame: myTable[frame] = x

-- BAD: CreateTexture on a foreign frame — taints it
-- GOOD: E.UIParent:CreateTexture(...) then reparent or SetPoint to target

-- BAD: declaring local after a function that uses it (not captured)
local function Foo() return myVar end  -- myVar is nil in closure
local myVar = 42                       -- captured too late!
-- GOOD: declare before first use

-- BAD: [healthpercent<X] RegisterAttributeDriver condition — not valid in 12.x
-- GOOD: UNIT_HEALTH event + arithmetic (pcall-wrapped)

-- BAD: GetScript("OnEvent") on frames using EventRegistry (e.g. RaidWarningFrame) → nil
-- GOOD: MuteSoundFile for audio suppression; hook Show for visibility

-- BAD: C_Timer.After(0) inside a hook that runs inline — one frame delay is visible
-- GOOD for "suppress on show": After(0) is intentional (hide the frame next frame)
-- BAD for "react to layout": run inline instead

-- BAD: BigWigsLoader:RegisterMessage(...)  — colon syntax blocked
-- GOOD: BigWigsLoader.RegisterMessage(receiver, ...)  — dot syntax

-- BAD: Not checking issecretvalue(strata) before string comparison
-- if strata == "FULLSCREEN_DIALOG" then  -- may throw
-- GOOD: if not issecretvalue(strata) and strata == "FULLSCREEN_DIALOG" then

-- UGLY: C_Spell.GetSpellInfo.castTime is secret — any comparison throws.
-- Use pcall + KICK_COMING_WINDOW fallback (3.0s).

-- UGLY: UnitPowerPercent returns 0.0–1.0, not 0–100. Every caller expects 0–100.
-- Must multiply by 100 yourself, guarded by issecretvalue.

-- UGLY: GetAlpha() after SetEventIconTextures returns a secret value.
-- Show all textures BEFORE calling SetEventIconTextures.

-- UGLY: GameTooltip.unit gets set by Blizzard during tooltip display.
-- Using .unit to detect oUF frames false-positives on GameTooltipStatusBar,
-- spreading taint into MoneyFrame and UIWidget layout.
-- Use .__elements check instead.

-- UGLY: NEVER override a secure C method on GameTooltip (or any Blizzard frame)
-- with a Lua closure, e.g. GameTooltip.GetFrameLevel = function(self) ... end.
-- A Lua function returns ADDON-TAINTED values, so Blizzard's own secure widget
-- layout (GameTooltip_ClearWidgetSet -> UpdateWidgetLayout -> LayoutFrame) then
-- compares a "secret number tainted by ElvUI_ValuTools" and throws thousands of
-- errors whenever a tooltip with a widget set is hidden (e.g. HandyNotes pins).
-- If a third-party addon does unsafe arithmetic on a secret GetFrameLevel/etc.,
-- wrap THAT addon's own entry method in pcall instead (see AddonTweaks TSV fix).
```

---

## Slash Commands

> **No pure-debug slash commands exist anymore** (removed 2026-09-17, direct user
> request - see Core.lua's own "Debug Mode" section under Key VT Methods above for
> the full reasoning and the complete list of what was removed). Debug Mode lives
> entirely in the ValuTools options panel now (Developer tab: a master toggle plus a
> per-module "Modules to Debug" checklist) - there is nothing to type for it. Every
> diagnostic that used to require running a command now prints itself automatically,
> gated by that same options-panel state, the instant the relevant event happens.

```
/vt           — open ValuTools config panel
/vt lc        — show the Loot Council window again (also /vt loot, /vt council); works in combat
/vt saved     — toggle the Lockouts panel (also /vt lockouts, /vt si)
/vtloot       — prints Blizzard's own loot history slash command (VT.OpenLootHistory); opening
                the frame from addon code taints its roll tooltips, see LootRollHistory
/vtbufftest   — toggle BuffReminders Test Mode (VT.ToggleBuffRemindersTestMode) —
                real feature (mirrors the options-panel toggle)
/vtlogger     — force-start Auto Logger's combat logging right now — real feature.
                (its own separate debug sub-command and verbose dump were removed the
                same day, migrated onto the general Debug Mode mechanism above)
```

Removed 2026-08-15: /vtdebuguf, /vtvendor, /vtvehicle, /vtnameplates, /vtcursor,
/vtcooldown, /vttimeline, /vtwq, /vtcdm2, /vtbuff, /vtcastbar — one-off research
commands for investigations that are resolved or superseded.
Removed 2026-09-09: /vtpowerhide — its whole feature (Class Resources' Power
Auto-Hide) was removed the same day it shipped, see that section above.
Removed 2026-09-17 (direct user request, "I DON'T WANT ANY /VTWHATEVER AS COMMANDS
ANYMORE"): /vtdebug, /vtcastcolors, /vtcdmextdef, /vtdebuffs, /vtpartydebuffs,
/vtauraraw, /vtping, and AutoLogger's own `/vtlogger debug` sub-command — every one of
these was either a manual toggle for the general debug gate (now the Developer tab's
own checkbox) or a one-shot investigation probe (now either an automatic, rate-limited
VT:DebugPrint at the moment the interesting condition occurs, or - for probes whose
investigation is dormant - deleted outright rather than left as unreachable dead code).

If a NEW investigation needs a fresh probe, don't add a slash command for it - wire it
into VT:DebugPrint(moduleKey, ...) (registering a debugKey/debugLabel for that module
if it doesn't have one yet) so it shows up automatically under Debug Mode instead of
becoming one more command to remember and later forget to remove.

---

## Installed Addons Reference

> Addons live in the WoW `Interface/AddOns/` folder (wherever the user installed WoW).
> A separate dev-reference folder contains source snapshots of third-party addons
> used for reverse-engineering. Current path (re-added 2026-09-14, was previously
> removed): `D:\WoW_addons_dev_references\` - confirmed present, currently holding
> BonusRollConfirm-v1.1.2, DoNotRelease_1.6.1, EllesmereUI-v9.1.6, KiraUI-Plugin 1.15,
> LuckyoneUI. This folder's contents can change session to session (added/removed by
> the user as needed) - verify with `ls` before trusting this list, don't assume it's
> still accurate; ask the user for the current path only if it's missing entirely.

| Addon | Relevant to |
|---|---|
| ElvUI + ElvUI_Libraries + ElvUI_Options | Core dependency — all modules |
| ElvUI_FCT | Floating combat text reference |
| BigWigs (full suite) + LittleWigs | BossModTweaks, AutoLogger, AbilityTimeline |
| DBM (full suite) | Alternative boss mod reference |
| Details (full suite) | Combat log / DPS meter reference; AddonTweaks (stray debug print fix) |
| Masque + Masque_ElvUI | Icon skinning reference |
| SharedMedia + SharedMedia_MyMedia + SharedMedia_Causese | LSM sound/font/texture names |
| Plumber, MPlusTimer | M+ utility reference |
| RCLootCouncil | Loot frame reference |
| MythicDungeonTools | Dungeon route / timeline reference |
| HandyNotes suite | Map integration reference |
| BugSack + !BugGrabber | Error capture for in-game testing. **The error log IS persisted**: `WTF/Account/<ACCT>/SavedVariables/!BugGrabber.lua` (`BugGrabberDB.errors[]`: message/time/session/counter/stack/locals, flushed on /reload or logout, deduped by message+stack with a counter; BugSack.lua next to it holds only settings - an older note here claiming errors aren't persisted was wrong). Read it instead of asking for a paste: `awk '/^\["message"\] = /{m=$0} /^\["time"\] = /{t=$0} /^},$/{print t, m}'` + sort, then `sed 's/\\n/\n/g'` on one entry to read its stack. Read-only - never write into WTF. |
| AdvancedInterfaceOptions | CVar inspection |
