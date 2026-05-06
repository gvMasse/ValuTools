# ElvUI_ValuTools — Claude Development Notes

Project-level context for Claude Code. Contains WoW 12.x API rules, addon patterns, and commit conventions that must be respected in every session.

---

## Commit Rules

- Follow [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<scope>): <description>`
- Allowed types: `feat` · `fix` · `refactor` · `perf` · `style` · `docs` · `chore` · `test` · `revert`
- **NEVER** add a `Co-Authored-By` trailer to any commit message.

---

## WoW 12.x — Secret Value Taint (CRITICAL)

WoW 12.x introduced "secret values" — tainted values that throw errors on most Lua operations.

### Operations that THROW on secret values

```lua
if secretBool then          -- ERROR
not secretBool              -- ERROR ("attempt to negate a secret boolean value")
secretBool == true          -- ERROR
secretString:match(...)     -- ERROR
secretString ~= ""          -- ERROR
secretNum == 0              -- ERROR
secretNum > 0               -- ERROR
hp / hpMax * 100            -- ERROR if hp is tainted
string.format("%s", secret) -- also returns secret (Lua C functions propagate taint)
FontString:GetText()        -- returns secret if SetText(secret) was called
GetAlpha()                  -- returns secret after SetEventIconTextures
```

### Safe operations on secret values

```lua
secretBool ~= nil                           -- existence check only
issecretvalue(x)                            -- check if tainted
x or y                                      -- or-chain is safe
C_CurveUtil.EvaluateColorValueFromBoolean(secretBool, v_true, v_false)  -- plain float
frame:SetAlphaFromBoolean(secretBool, a_true, a_false)                   -- safe
not v      -- safe ONLY on secret numbers, NOT secret booleans
```

### Key taint patterns

```lua
-- Range check: UnitInRange returns secret bool — use UnitIsVisible instead
local visible = UnitIsVisible(unit)  -- plain bool

-- Zero-check for addon-tainted numbers
if not issecretvalue(v) and v == 0 then ... end

-- Absorbs tag: TruncateWhenZero never compare its return value
if issecretvalue(v) then TruncateWhenZero(v) else AbbreviateNumbers(v) end

-- UnitPowerPercent returns 0.0–1.0 in 12.x (NOT 0–100)
local pct = UnitPower(unit) / UnitPowerMax(unit) * 100  -- guard with issecretvalue
```

---

## WoW 12.x — CLUE / Event Registration Rules

- **NEVER** call `RegisterEvent` inside `ENCOUNTER_START` — throws `ADDON_ACTION_FORBIDDEN` in 12.x.
- Always pre-register events at init time with an `inCombat` flag guard.
- `RegisterUnitEvent(frame, event, "target", "focus")` multi-unit form **silently fails** in 12.x.
  Register each unit separately, or use `RegisterEvent` with a manual unit filter in the handler.

```lua
-- WRONG in 12.x:
frame:RegisterUnitEvent("UNIT_HEALTH", "player", "target")

-- CORRECT:
frame:RegisterEvent("UNIT_HEALTH")
frame:SetScript("OnEvent", function(_, _, unit)
    if unit ~= "player" then return end
    -- ...
end)
```

---

## WoW 12.x — C_UnitAuras in Combat

- `GetUnitAuraBySpellID` and `GetAuraDataBySpellID` return nil for non-whitelisted spell IDs during encounters.
- Use a `COMBAT_SAFE_SPELLS` table; set `inCombat = true` on `ENCOUNTER_START` (not just `PLAYER_REGEN_DISABLED`).
- `GetAuraDataByIndex` is NOT safe in combat.

---

## WoW 12.x — Other Rules

- **Foreign frames**: Never write fields to Blizzard/oUF frames. Use module-local tables keyed by frame.
- **Textures**: Never `CreateTexture` on a foreign frame — it taints it. Use `E.UIParent:CreateTexture(...)`.
- **Locals**: Locals declared after a function that uses them are NOT captured by that closure. Declare before first use.
- **secureexecuterange**: Never `hooksecurefunc` functions called inside MapCanvas's `secureexecuterange` (e.g. `C_QuestLog.AddWorldQuestWatch`, `C_SuperTrack.*`, `QuestUtil.TrackWorldQuest`). Use events instead.
- **SetRaidTarget**: Fully protected in 12.x — addon AutoMarker patterns are impossible.
- `C_Spell.GetSpellInfo.castTime` is a restricted secret value — comparisons always fail, must use pcall and fallback windows.

---

## WoW 12.x — API Changes

```lua
-- Merchant API
C_MerchantFrame.GetItemInfo(index)  -- NOT GetMerchantItemInfo
-- Returns: name(1), texture(2), price(3), qty(4), numAvail(5), isPurchasable(6), isUsable(7), extendedCost(8)

-- Action bar index helpers
local fn = _G["GetOverrideBarIndex"] or (C_ActionBar and C_ActionBar.GetOverrideBarIndex)

-- Item API
C_Item.GetItemInfo(id)   -- preferred; _G.GetItemInfo also works

-- Many "Has*ActionBar" globals removed — use state driver macros instead

-- UnitCastingInfo: 9 return values (adds "protected" as 6th field)
-- UnitChannelInfo: 8 return values (NO "protected" field)

-- Interface version: 120000
```

---

## WoW 12.x — AbilityTimeline / SetEventIconTextures

```lua
-- NEVER read GetAlpha() after SetEventIconTextures — returns a SECRET value
-- Always Show() all textures BEFORE calling SetEventIconTextures
-- (API sets texture+alpha internally but does NOT call Show)
for _, tex in ipairs(textures) do tex:Show() end
C_EncounterTimeline.SetEventIconTextures(eventID, mask, textureList)
```

---

## WoW 12.x — Built-in Countdown Events

```lua
-- Manual pull timers (BigWigs wraps C_PartyInfo.DoCountdown):
-- Fires: START_PLAYER_COUNTDOWN, CANCEL_PLAYER_COUNTDOWN
-- Args:  (_, event, _, timeSeconds)

-- WoW built-in countdowns (arenas, scenarios, etc.):
-- Fires: START_TIMER (timerType, timeSeconds, totalTime), STOP_TIMER
-- IMPORTANT: long BG prep timers can be 60s+ — cap display at ≤ 30s

-- M+ initial countdown fires via BigWigs message bus (NOT a WoW event):
-- BigWigsLoader.RegisterMessage(receiver, "BigWigs_StartCountdown", func)
-- Callback: (event, sender, nil, countdownType, duration, ...)
-- countdownType == "mythicplus" for key starts
```

---

## WoW 12.x — Sound IDs

```lua
-- Raid Warning sound (Sound\\Interface\\RaidWarning): FileDataID = 567397
-- (NOT 567394 — off by 3; confirmed from BigWigs Media.lua)
-- Use MuteSoundFile(567397) / UnmuteSoundFile(567397) for persistent mute
```

---

## WoW 12.x — Font / Cursor

```lua
-- ARIALN.TTF supports: ≡ (U+2261), ● (U+25CF), ■ (U+25A0)
-- NOT supported: ◆ (U+25C6, BLACK DIAMOND) — renders as tofu box

-- SetCursor("Buy")         → yellow buy arrow (works)
-- SetCursor("Gauntlet")    → BLACK SQUARE (broken, avoid)
-- ShowInspectCursor()      → magnifying glass cursor (works)
-- No "stop"/"forbidden"/grey cursor available in 12.x addon API
```

---

## BigWigs Addon Patterns

### Message Bus

BigWigs uses its own callback system — NOT AceEvent. Use dot syntax only:

```lua
local receiver = {}

-- CORRECT — dot syntax (self is receiver table, not BigWigsLoader)
BigWigsLoader.RegisterMessage(receiver, "BigWigs_StartCountdown", function(event, sender, _, countdownType, duration)
    if countdownType == "mythicplus" then ... end
end)

-- WRONG — colon syntax is blocked by BigWigs
BigWigsLoader:RegisterMessage(receiver, ...)
```

### Key Messages

| Message | When fired | Callback args |
|---|---|---|
| `BigWigs_StartCountdown` | Key start, pull timers | `(event, sender, nil, countdownType, duration, ...)` |
| `Blizz_StartCountdown` | BigWigs wraps `C_PartyInfo.DoCountdown` | `(event)` |

### Frame Identification (no global names)

BigWigs creates several anonymous frames (no `GetName()`):

| Frame | How to find |
|---|---|
| "Who Has a Key?" | `UIParent` child with `GetFrameLevel() == 9400` and no name |
| Message frames | `UIParent` children at strata `FULLSCREEN_DIALOG`, levels 20 (normal) and 30 (emphasized) |
| Dungeon labels | `FontString` regions anchored to `ChallengesFrame.DungeonIcons[i]` at `TOPLEFT`/`TOPRIGHT` |

---

## ElvUI Addon Patterns

```lua
local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Defaults: P.ValuTools.<key> = { ... }
-- Options:  args.<key> = { ... } inside options callback
-- Mover:    E:CreateMover(frame, "VTFooMover", "ValuTools: Foo", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
-- LSM picker values: lsm:HashTable(mediaType)  -- NOT lsm:List()
-- Apply font: VT:ApplyFontStyle(fontString, size)
-- Style refresh: VT:RegisterStyleRefresh(callback)
```

---

## Installed Addons (reference reading)

Path: `C:/Program Files (x86)/World of Warcraft/_retail_/Interface/AddOns/`

Key addons installed:
- ElvUI, ElvUI_Libraries, ElvUI_Options, ElvUI_FCT
- BigWigs (full suite), LittleWigs, DBM (full suite)
- Details (full suite)
- Masque, Masque_ElvUI
- SharedMedia, SharedMedia_MyMedia, SharedMedia_Causese
- Plumber, MPlusTimer, RCLootCouncil, MythicDungeonTools
- HandyNotes (full suite), OPie, Immersion, TalentTreeTweaks
- BugSack, !BugGrabber, AdvancedInterfaceOptions

Dev reference addons: `D:/WoW_addons_Utils/` (AyijeCDM, EllesmereUI, ExwindTools, MiniCC)
