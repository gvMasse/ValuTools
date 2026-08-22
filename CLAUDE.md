# ElvUI_ValuTools — Developer Reference

> **⚠️ Document last updated: 2026-08-22 (WoW 12.1 / Interface 120100, ElvUI v15.25)**
> This file captures findings from reading installed addon source code and in-game testing.
> Other addons (BigWigs, ElvUI, etc.) may have changed since this snapshot. Treat anything
> addon-specific as a strong hint, not a guarantee — re-read the source if behaviour diverges.
> ElvUI has been shipping near-daily updates to its aura/filter system this week (v15.19
> through v15.25 in about a week) — if you're reading this later, re-verify the filterLists
> schema and Containers.lua mechanics described below before trusting them; they have not
> been stable version-to-version.

---

## Commit Rules

- Follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<scope>): <description>`
- Allowed types: `feat` · `fix` · `refactor` · `perf` · `style` · `docs` · `chore` · `test` · `revert`
- **NEVER** add a `Co-Authored-By` trailer — not for Claude, not for anyone.

---

## Project Architecture

```
Core.lua              — creates VT module, sub-module registry, all /vt* slash commands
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
- ElvUI UF backdrop conflict: ElvUI registers `callbackBackdropColor` on power-bar backdrops. It resets color to opaque black on every `UpdateBackdropColors`. Our workaround: replace `callbackBackdropColor` with our own function instead of calling `SetBackdropColor` after.
- `IsOwnedByUnitFrame(frame)`: checks `frame.__elements` two levels up. **Never** use `.unit` to detect oUF frames — `GameTooltip.unit` is set by Blizzard tooltips and causes false positives that spread taint into the tooltip layout system.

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
button.textFrame.time      -- FontString for duration text (was button.Cooldown.Text pre-12.1)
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

#### Debug

```
/vtdebuffs — dumps ElvUF_Player.Debuffs container type + up to 5 live button fields
             (shown/texture/time text). Use this to verify field names after any
             future ElvUI aura-system change before touching this module blind.
```

### SoundAlerts

**Purpose:** custom sounds for ready checks, queue pops, Bloodlust, suppress raid warning audio.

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
    [428628]=true, -- Exhaustion (variant)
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

-- Cross-checked: EllesmereUIQoL_Bloodlust.lua and Ayije_CDM/CustomBuffs.lua both
-- track the Sated debuff and self-time the 40s buff window ("we cannot read the
-- actual buff"). BigWigs_CommonAuras reaches the same result from the other side:
-- COMBAT_LOG_EVENT_UNFILTERED / SPELL_CAST_SUCCESS, keying combatLogMap[event][spellId]
-- (CLEU spellId is PLAIN) — use that instead if you ever need to catch a lust cast
-- by ANY group member rather than one that actually landed on you.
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

### BuffReminders

**Purpose:** icon reminders for missing buffs and consumables.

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

#### Spec exclusion (12.x gotcha)

```lua
-- C_PlayerInfo.GetPlayerSpecializationID returns 0 for party members whose spec
-- is not yet loaded. spec=0 means "unknown", NOT "has no spec".
-- Treat spec=0 as includable (not excluded) — a false-positive reminder is
-- less harmful than silently skipping members who definitely benefit.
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

### PrivateAuras

**Purpose:** reposition Blizzard private auras to freely placed anchors.

#### AddPrivateAuraAnchor (12.x)

```lua
-- Always pcall — blocked in combat and can fail silently
local ok, id = pcall(C_UnitAuras.AddPrivateAuraAnchor, anchorTable)

-- anchorTable structure:
{
    unitToken    = "player",   -- or tank unit token
    auraIndex    = 1,          -- 1..N slot
    parent       = slotFrame,
    isContainer  = false,
    showCountdownFrame   = true,
    showCountdownNumbers = true,
    iconInfo = {
        borderScale = N,       -- use (iconSize / 32 * 2) for visible border
                               -- use -10000 to hide dispel border (NOT 0 — 0 still shows)
        iconWidth   = slotSz,
        iconHeight  = slotSz,
        iconAnchor  = { relativeTo=slot, point="CENTER", relativePoint="CENTER", offsetX=0, offsetY=0 },
    },
    -- optional durationAnchor for duration text
}

-- Remove all anchors before rebuilding:
for _, id in ipairs(ids) do pcall(C_UnitAuras.RemovePrivateAuraAnchor, id) end
wipe(ids)
```

#### Tank section

```lua
-- FindTankUnit() scans raid/party for tanks
-- Refresh on GROUP_ROSTER_UPDATE + PLAYER_ROLES_ASSIGNED
-- E:GetModule("PrivateAuras", true)  -- true = silent if module missing
```

#### ElvUI PrivateAuras conflict

```lua
-- ElvUI's paModule.Update() resets anchor positions.
-- Hook it to restore our positioning after every ElvUI update:
hooksecurefunc(paModule, "Update", function()
    pcall(paModule.RemoveAuras, paModule, paModule.Auras)
    pcall(E.DisableMover, E, paModule.Auras.mover.name)
end)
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
-- everything else (kick ready, OR cast not interruptible)  → defer to ElvUI's own
--   color entirely - do NOT re-paint it, see the staleness bug below.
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

### Tags

```lua
-- [vt:absorbs]           -- absorb amount
-- [vt:healabsorbs]       -- heal absorb
-- [vt:smart-power-nosign] -- power without sign
-- Registered via E:AddTag() / E:AddTagInfo()
-- Tags file loaded LAST in TOC (must come after all other modules)
-- All tag functions run in tainted context (called from ElvUI/oUF UpdateAllElements C chain)
-- TruncateWhenZero handles secret absorb values safely (see taint rules below)
```

### FCT (Floating Combat Text)

```lua
-- Overrides WorldTextScale_v2 and WorldTextScreenY_v2 on every login
-- Applied via SetCVar / C_CVar.SetCVar
```

### BlizzardTweaks

```lua
-- Boss Banner: hook CinematicFrame / BossBanner + HookScript OnShow → Hide
-- M+ End Banner: separate hook
-- WQ Popup: event-based (SUPER_TRACKING_CHANGED, zone events) — NO broad UIParent scan
-- UIWidgetBelowMinimapFrame: intentionally EXCLUDED — hiding it taints Blizzard's
--   UIWidget layout system causing 600+ LayoutFrame.lua errors
-- Event Toasts: EventToastManagerFrame hooks
-- Info Panel reanchor: SetPoint above health bar
-- Non-target nameplate alpha: UNIT_NAMEPLATE_SHOW + hooksecurefunc(UpdateAlpha)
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
ElvUI_WindTools) plus, more recently, workarounds for ElvUI's OWN Retail-only regressions
in player-frame Debuffs filtering — patched from the outside, without editing ElvUI itself.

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
-- investigation should resume from /vtpartydebuffs + /vtauraraw's last state
-- (both probes are still in Core.lua, safe to reuse).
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

#### BUG (fixed, unconfirmed live): TopCenterWidget (encounter mechanic text) inconsistent font

```lua
-- User report, live in a dungeon (Den of Nalorak): the top-center encounter/
-- mechanic text display - what ElvUI itself labels "TopCenterWidget" (its own
-- locale string, WidgetsUI.lua:153, for Blizzard's UIWidgetTopCenterContainerFrame)
-- - sometimes shows the configured Expressway/Outline/16px font, sometimes a
-- completely different, oversized one. Different frame from LossOfControl above,
-- same general bug class.
--
-- ROOT CAUSE (root-caused via a dedicated debugger agent, corroborated by an
-- INDEPENDENT third party - not just internal analogy): WindTools' own
-- UIWidget.lua reskins each widget's Text FontString via a ONE-TIME
-- `widget.__windSkin` guard (ReskinUIWidgetContainer), never reset after. That
-- assumption is defeated by Blizzard's own frame pooling for this exact
-- template: EllesmereUI's EllesmereUIQuestTracker_Skin.lua independently
-- documents (from investigating an unrelated bug of its own) that
-- UIWidgetTemplateTextWithState's underlying frames are POOLED and REUSED
-- across different logical widget instances - a reused frame carries
-- __windSkin=true from its PRIOR life, so a brand-new widget assigned to it is
-- silently skipped and keeps whatever font state it happened to have.
-- Plausibly compounded by a second mechanism (not independently confirmed, no
-- local Blizzard source to grep): by analogy to DetachedDebuffs' duration text
-- and LossOfControlFrame above, Blizzard's own TextWithState Setup() may
-- re-apply its own font on every state refresh too.
--
-- Confirmed ELEVATED RISK specific to this widget (checked before assuming the
-- LossOfControl fix technique transfers safely): Blizzard_UIWidgetTemplateText-
-- WithState.lua:35 already threw "arithmetic on a secret number value" for BOTH
-- WindTools and ElvUI earlier this same session (see the "NOT a VT bug"
-- WindTools/ElvUI taint entries above) - so this widget's SetFont size argument
-- may arrive secret. The LossOfControl fix's guard compares Blizzard's returned
-- font/size against our own values in plain Lua - comparing a secret number
-- throws, and an uncaught throw inside a hooksecurefunc running inside
-- Blizzard's widget-update chain risks the exact taint-cascade class this
-- codebase has hit repeatedly (see the top-level Secret Value Taint section).
--
-- FIX: same "hook SetFont on the FontString" technique, but with a DELIBERATELY
-- DIFFERENT, non-comparing guard - never read or compare the incoming
-- font/size/flags at all, just unconditionally re-apply ours every time SetFont
-- fires on it, guarded only by a plain reentrancy flag (matching CastColors'
-- _vtApplying pattern):
local function ForceWidgetTextFont(text)
    if not text or not text.SetFont then return end
    if text.IsForbidden and text:IsForbidden() then return end
    if not text._vtWidgetFontHooked then
        text._vtWidgetFontHooked = true
        hooksecurefunc(text, "SetFont", function(self)
            if self._vtApplyingWidgetFont then return end
            if self.IsForbidden and self:IsForbidden() then return end
            self._vtApplyingWidgetFont = true
            pcall(VT.ApplyFontStyle, VT, self, 16)
            self._vtApplyingWidgetFont = nil
        end)
    end
    VT:ApplyFontStyle(text, 16)
end
-- Hooked into container:ProcessWidget (both WindTools' own hook point and ours),
-- re-scanning container.widgetFrames on every call - this makes the fix robust
-- to EITHER hypothesized root cause (pool-reuse skip or a per-refresh font
-- stomp) without needing to know which one is actually happening, since it
-- doesn't depend on the mechanism, only on "SetFont eventually gets called on
-- this text, whenever and however."
--
-- Scoped to UIWidgetTopCenterContainerFrame only, not BelowMinimap - the user
-- only reported TopCenterWidget, and this file already has a hard-learned,
-- specific caution about BelowMinimap ("hiding it directly tainted Blizzard's
-- UIWidget layout system, 600+ LayoutFrame.lua errors") - no reason to widen
-- the blast radius to an untested frame.
--
-- UNCONFIRMED LIVE as of this writing.
```

#### ElvUI's player Debuffs Allowlist/Blocklist doesn't apply on Retail (worked around)

```lua
-- Traced the entire addon-side chain via source reading, and every link checks out:
-- the "Use Blocklist"/"Use Allowlist" toggle is on, the correct named list is selected,
-- and ElvUI_Options' own input handler (Game/Shared/Filters.lua AddOrRemoveSpellID:
-- `value = tonumber(value)`) already stores spell IDs as numeric keys, matching what
-- E:Auras_GetFilter (ElvUI's Containers.lua, `type(spellID) == 'number'`) requires.
-- User-confirmed on their own profile: entries present with enable=true, correct list
-- selected, toggle on - filter still not applied. With every addon-side condition
-- satisfied, the remaining candidate is Blizzard's native AuraContainer filtering
-- itself (container:SetAuraGroupCandidateFilters, an opaque C widget method - no
-- further Lua to inspect) not honoring excludeSpellIDs/includeSpellIDs correctly.
--
-- Also found a SEPARATE regression while investigating: UF:Aura_OnClick (the
-- right-click "add aura to filter list" handler) is only ever wired up in
-- Construct_AuraIcon - the OLD non-Retail oUF-style aura button constructor.
-- E:Auras_CreateButton (Containers.lua, the Retail path) has no RegisterForClicks/
-- OnClick at all - right-clicking an aura to filter it does nothing on Retail. Not
-- the cause of the reported bug (entries were added via the options UI, not
-- right-click) but worth knowing if a future report says right-click does nothing.
--
-- WORKAROUND: enforce the selected list ourselves via hooksecurefunc(E,
-- "Auras_UpdateButton", ...) filtered to the player Debuffs container, matching
-- icon TEXTURE against C_Spell.GetSpellTexture(spellID) for each enabled entry and
-- Hide()ing on a match - same technique the since-removed Stagger filter used
-- (Retail aura buttons expose no spellID/name field to match on directly). Two
-- different spells sharing one icon texture would be filtered together - an
-- accepted tradeoff given the API exposes nothing more specific on this button type.
--
-- LIKELY ROOT CAUSE (user-sourced, not independently verified against Blizzard's
-- client): Blizzard's native aura-group candidate filter (SetAuraGroupCandidateFilters,
-- the opaque C widget method above) caps combined includeSpellIDs/excludeSpellIDs at
-- 64 entries. ElvUI ships its own default Blocklist/Allowlist entries already
-- populated for the player Debuffs container, so a user's own additions can silently
-- stop taking effect once the combined count crosses that cap - no error, no addon-side
-- symptom, matching exactly what the trace above already found ("every addon-side
-- condition satisfied, filter still not applied"). Not something ValuTools can work
-- around (the enforcement workaround above was already removed as unreliable for a
-- separate reason - texture-based matching is fundamentally broken by secret aura
-- textures, confirmed via a self-applied Stagger test). If a user hits this, the only
-- fix is trimming ElvUI's own list to make room, not an addon-side change here.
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

### LootRollHistory

```lua
-- The loot roll window is _G.GroupLootHistoryFrame, in the lazy addon
-- Blizzard_GroupLootHistoryFrame (does not exist at login). Load it on demand
-- with (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn — _G.LoadAddOn is
-- deprecated/absent in 12.x, so relying on it alone is why /vtloot silently
-- did nothing. VT.OpenLootHistory() loads+shows it regardless of block state.
-- Block on show: HookScript("OnShow") → self:Hide() unless allowShow was armed.
-- Options live under the blizzardTweaks group (loads earlier in the TOC).
```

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

-- Interface version: 120100 (WoW 12.1)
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

## Debug Slash Commands

```
/vt           — open ValuTools config panel
/vtloot       — open loot history (VT.OpenLootHistory) — real feature, not just debug
/vtbufftest   — toggle BuffReminders Test Mode (VT.ToggleBuffRemindersTestMode) —
                real feature (mirrors the options-panel toggle), not just debug
/vtlogger     — AutoLogger debug + force StartLogging() — real feature, not just debug
/vtdebuffs    — DetachedDebuffs container/button field dump (post-12.1 AuraContainer)
/vtcdmextdef  — CDM External Defensives probe (REOPENED 2026-08-17 - see
                CooldownManagerCenter's "vtCooldown text missing IN COMBAT" bug;
                dumps per-button inCombat/iid-secrecy/duration state and the full
                buttonInfo field set). Remove again once that bug is re-confirmed
                fixed with real in-combat data, not before.
```

Removed 2026-08-15: /vtdebuguf, /vtvendor, /vtvehicle, /vtnameplates, /vtcursor,
/vtcooldown, /vttimeline, /vtwq, /vtcdm2, /vtbuff, /vtcastbar — one-off research
commands for investigations that are resolved or superseded. Write a fresh debug
command for a new investigation rather than assuming an old one still applies;
addons referenced by removed commands may have changed since removal.

---

## Installed Addons Reference

> Addons live in the WoW `Interface/AddOns/` folder (wherever the user installed WoW).
> A separate dev-reference folder contains source snapshots of third-party addons
> used for reverse-engineering (AyijeCDM, EllesmereUI, ExwindTools, MiniCC).
> Ask the user for the current path if you need to read those files.

| Addon | Relevant to |
|---|---|
| ElvUI + ElvUI_Libraries + ElvUI_Options | Core dependency — all modules |
| ElvUI_FCT | Floating combat text reference |
| BigWigs (full suite) + LittleWigs | BossModTweaks, AutoLogger, AbilityTimeline |
| DBM (full suite) | Alternative boss mod reference |
| Details (full suite) | Combat log / DPS meter reference |
| Masque + Masque_ElvUI | Icon skinning reference |
| SharedMedia + SharedMedia_MyMedia + SharedMedia_Causese | LSM sound/font/texture names |
| Plumber, MPlusTimer | M+ utility reference |
| RCLootCouncil | Loot frame reference |
| MythicDungeonTools | Dungeon route / timeline reference |
| HandyNotes suite | Map integration reference |
| BugSack + !BugGrabber | Error capture for in-game testing |
| AdvancedInterfaceOptions | CVar inspection |
