local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- WoW 12.x taint — all tag functions run in a tainted context (called from
-- ElvUI/oUF's UpdateAllElements C chain). Unit API return values are tainted
-- by 'ElvUI_ValuTools'. Rules:
--   SAFE:   not/and/or, issecretvalue(), TruncateWhenZero(), AbbreviateNumbers()
--   THROWS: == != < > comparisons, arithmetic (+/-*/) on tainted values
--
-- UnitPowerType returns a plain (non-secret) integer — safe to compare.
-- UnitPowerPercent returns a 0.0–1.0 fraction in WoW 12.x (NOT 0–100).
--
-- TruncateWhenZero behaviour with tainted input:
--   plain 0   → nil   (oUF hides the tag)
--   tainted 0 → tainted ""  (SetText("") = blank, visually hidden)
--   non-zero  → tainted/plain numeric string

local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero
-- Makes UnitPowerPercent return 0-100 integer instead of 0.0-1.0 fraction.
local ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

-- UPDATE_SHAPESHIFT_FORM has no unit arg so oUF won't fire it for unit tags by
-- default. Register it as a unitless (SharedEvents) event so all frames refresh
-- when a druid (or any shapeshifter) switches form.
local ElvUF = E.oUF
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true end

-- ShortValue: short-form abbreviation (e.g. 81200 -> "81k") via ElvUI's own
-- wrapper. E:AbbreviateNumbers is secret-safe: it only calls C fns
-- (AbbreviateNumbers, BreakUpLargeNumbers) plus tonumber and and/or logic — no
-- Lua comparison or arithmetic on the value. E.Abbreviate.short is the config
-- *table* the wrapper expects (NOT E.Abbreviate.short.config, raw userdata that
-- errors as a direct AbbreviateNumbers arg).
local function ShortValue(v)
	local data = E.Abbreviate and E.Abbreviate.short
	if E.AbbreviateNumbers and data then return E:AbbreviateNumbers(v, data) end
	return v
end

-- NOTE: no numeric absorb / heal-absorb tags.
-- In 12.x absorb values are secret (even for the player), so a Lua tag can't do
-- BOTH "abbreviate (81k)" AND "hide when 0": AbbreviateNumbers turns a secret 0
-- into "0", TruncateWhenZero hides 0 but won't abbreviate, and you can't branch
-- on a secret value to combine them. EllesmereUI hits the same wall and renders
-- absorbs as the health-bar OVERLAY instead of text — do the same here (enable
-- ElvUI's unitframe absorb overlay). Kept out on purpose.

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana: integer % (0-100) via UnitPowerPercent+ScaleTo100 — avoids arithmetic
--   on tainted values (UnitPower/UnitPowerMax are tainted in the tag context).
-- Other power types: raw current value via TruncateWhenZero.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS = "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:smart-power-nosign", VT_POWER_EVENTS, function(unit)
	if not TruncateWhenZero then return nil end
	if UnitPowerType(unit) == Enum.PowerType.Mana then
		if not ScaleTo100 then return nil end
		return TruncateWhenZero(UnitPowerPercent(unit, nil, true, ScaleTo100))
	end
	return TruncateWhenZero(UnitPower(unit))
end)

----------------------------------------------------------------
-- [vt:perhp]
-- Health percent (0-100 integer), hidden when 0 (and when dead/ghost/offline).
-- Mirrors [perhp] but routes through TruncateWhenZero so the tag blanks at 0
-- instead of showing "0". UnitHealthPercent+ScaleTo100 gives an integer % and
-- avoids arithmetic on tainted/secret health (enemy health is secret in 12.x).
-- Ghosts keep a non-zero health percent, so TruncateWhenZero won't blank them —
-- gate dead/ghost explicitly (UnitIsDeadOrGhost is a plain, safe boolean).
-- Offline gated the same way (UnitIsConnected is also a plain, safe boolean) -
-- otherwise a disconnected unit keeps showing whatever % it had at the moment
-- it dropped, which reads as their current health when it's actually stale.
----------------------------------------------------------------
local VT_HP_EVENTS = "UNIT_HEALTH UNIT_MAXHEALTH UNIT_CONNECTION PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:perhp", VT_HP_EVENTS, function(unit)
	if not TruncateWhenZero or not ScaleTo100 then return nil end
	if not UnitIsConnected(unit) then return nil end
	if UnitIsDeadOrGhost(unit) then return nil end
	return TruncateWhenZero(UnitHealthPercent(unit, true, ScaleTo100))
end)

----------------------------------------------------------------
-- [vt:curhp]
-- Current health in short form (e.g. "81k"), but shows a status word instead
-- of 0/a stale value when the unit isn't in a normal alive-and-connected
-- state. Offline is checked FIRST, same reasoning as [vt:status] below: a
-- disconnected unit's dead/alive state is whatever it was frozen at when it
-- dropped, not meaningful. Mirrors [health:current:short] formatting.
-- UnitIsConnected/UnitIsDead/UnitIsGhost are all plain, safe boolean APIs; the
-- health value itself is abbreviated via AbbreviateNumbers (a safe C fn that
-- accepts tainted/secret input) rather than E:ShortValue, which does
-- arithmetic that throws on secret enemy health in 12.x.
--
-- BUG (fixed): used to check UnitIsDeadOrGhost and return the single Blizzard
-- DEAD global for BOTH dead and ghost, never showing "Ghost" distinctly - user
-- confirmed this reads wrong live (Ghost should show as "Ghost", not "Dead").
-- Dead/Offline still use Blizzard's own DEAD/PLAYER_OFFLINE globals (unchanged);
-- Ghost uses ElvUI's own locale entry L["Ghost"] instead, since Blizzard has no
-- equivalent global for it - confirmed via ElvUI's OWN Tags.lua, which uses this
-- exact `UnitIsDead(unit) and L["Dead"] or UnitIsGhost(unit) and L["Ghost"] or
-- not UnitIsConnected(unit) and L["Offline"]` pattern in multiple places
-- already, on the same plain booleans - proof this and/or chaining is safe here
-- (unlike this file's own top-level warning against and/or on SECRET booleans,
-- which doesn't apply to these plain unit-state queries).
----------------------------------------------------------------
E:AddTag("vt:curhp", VT_HP_EVENTS, function(unit)
	if not UnitIsConnected(unit) then return PLAYER_OFFLINE end
	if UnitIsDead(unit) then return DEAD end
	if UnitIsGhost(unit) then return L["Ghost"] end
	return ShortValue(UnitHealth(unit))
end)

----------------------------------------------------------------
-- [vt:status]
-- Blank when alive and connected; otherwise exactly one of "Dead", "Ghost",
-- "Offline" - via ElvUI's own locale table (L["Dead"]/L["Ghost"]/L["Offline"]),
-- matching ElvUI's own native Tags.lua convention for this exact three-way
-- check (confirmed via its own source, used in multiple of its own tags) rather
-- than hardcoding English - localizes automatically on a non-English client
-- while resolving to exactly "Dead"/"Ghost"/"Offline" on an English one.
-- UnitIsDead/UnitIsGhost are distinct, non-overlapping states (a player is
-- UnitIsDead until they release spirit, then UnitIsGhost until they
-- resurrect) - both plain, safe booleans like UnitIsConnected elsewhere in
-- this file. Offline is checked FIRST, same reasoning as [vt:curhp] above.
----------------------------------------------------------------
E:AddTag("vt:status", VT_HP_EVENTS, function(unit)
	if not UnitIsConnected(unit) then return L["Offline"] end
	if UnitIsDead(unit) then return L["Dead"] end
	if UnitIsGhost(unit) then return L["Ghost"] end
	return nil
end)

----------------------------------------------------------------
-- [vt:name]
-- Uncapped, instance-safe equivalent of ElvUI's [name:abbrev].
--
-- ElvUI's plain [name:abbrev] calls strfind(name, '%s') with NO secret guard.
-- In 12.x, UnitName() returns a SECRET value for enemy units during instance
-- encounters (this is why ElvUI registers INSTANCE_ENCOUNTER_ENGAGE_UNIT on the
-- name tags). strfind — like every Lua string op inside Abbrev (gsub/strmatch/
-- gmatch/utf8sub) — THROWS on a secret, so [name:abbrev] breaks in instances.
--
-- Abbreviating a secret name is impossible (no C fn abbreviates a secret string).
-- Best achievable: abbreviate only when the name is plain; when it's secret,
-- return it raw so Blizzard's SetText renders the FULL name (no error, no blank).
-- ElvUI's [name:abbrev:short/medium/long] already do this but cap the length;
-- [vt:name] is the uncapped version.
----------------------------------------------------------------
local strfind = strfind
local Abbrev = E.TagFunctions and E.TagFunctions.Abbrev
E:AddTag("vt:name", "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT", function(unit)
	local name = UnitName(unit)
	if Abbrev and E:NotSecretValue(name) and name and strfind(name, "%s") then name = Abbrev(name) end
	return name
end)

----------------------------------------------------------------
-- [vt:name:veryshort|short|medium|long]
-- Same as [vt:name] but truncates to a character budget and appends "..." when
-- clipped, so the text stays within a frame/nameplate.  Pick the bucket that fits
-- the frame width (this is how ElvUI fits names too — by length, not pixels;
-- true pixel-width fitting is impossible because a secret name can't be measured).
--
-- E:ShortenString uses #str/str:byte/strsub — all THROW on a secret — so we only
-- abbreviate/truncate when the name is plain; a secret name (enemy in an instance
-- encounter) is returned raw so Blizzard's SetText shows it in full without error.
-- Unlike ElvUI's name:abbrev:<len> (no dots), these add "..." on truncation.
----------------------------------------------------------------
local VT_NAME_LENGTHS = { veryshort = 5, short = 10, medium = 15, long = 20 }
for suffix, length in pairs(VT_NAME_LENGTHS) do
	local len = length
	E:AddTag("vt:name:" .. suffix, "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT", function(unit)
		local name = UnitName(unit)
		if E:NotSecretValue(name) and name then
			if Abbrev and strfind(name, "%s") then name = Abbrev(name) end
			return E:ShortenString(name, len, true) -- true = append "..." when clipped
		end
		return name
	end)
end

----------------------------------------------------------------
-- [vt:name:fit]
-- Auto-truncates to APPROXIMATELY the frame width, with "...". No fixed length:
-- the budget is derived per-frame, so the same tag fits a wide player frame and a
-- narrow nameplate differently.
--
-- oUF sets _ENV._FRAME to the unit frame before each tag call (our function is
-- setfenv'd into that env at registration, exactly like ElvUI's own tags), so we
-- can read _FRAME:GetWidth(). Budget = floor((width - pad) / pxPerChar); pxPerChar
-- is estimated from the name font size when we can find it (≈0.55×size, a typical
-- average glyph advance), else a constant. Deliberately approximate — exact pixel
-- fitting is impossible for a secret name and overkill otherwise.
--
-- Secret names (instance-encounter enemies) can't be measured or truncated, so
-- they're returned raw (full name) like the other vt:name tags.
----------------------------------------------------------------
local floor = math.floor
local NAME_FIT_PAD = 6 -- px kept clear at the frame edges
local NAME_FIT_PX_RATIO = 0.55 -- avg glyph advance as a fraction of font size
local NAME_FIT_FALLBACK_SIZE = 12 -- font size assumed when we can't read one
E:AddTag("vt:name:fit", "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT", function(unit)
	local name = UnitName(unit)
	if not (E:NotSecretValue(name) and name) then return name end
	if Abbrev and strfind(name, "%s") then name = Abbrev(name) end

	local frame = _FRAME -- luacheck: ignore 113 (oUF sets this in the tag env)
	if not frame then return name end
	local okW, width = pcall(frame.GetWidth, frame)
	if not okW or not width or width <= 0 then return name end

	local pxPerChar = NAME_FIT_FALLBACK_SIZE * NAME_FIT_PX_RATIO
	local nameFS = frame.Name -- oUF Name element (present on nameplates/UFs); best-effort
	if nameFS and nameFS.GetFont then
		local okF, _, size = pcall(nameFS.GetFont, nameFS)
		if okF and size and size > 0 then pxPerChar = size * NAME_FIT_PX_RATIO end
	end

	local budget = floor((width - NAME_FIT_PAD) / pxPerChar)
	if budget < 1 then budget = 1 end
	return E:ShortenString(name, budget, true)
end)

----------------------------------------------------------------
-- [vt:marker-name] and [vt:marker-name:veryshort|short|medium|long|fit]
-- Same as the matching vt:name tag above, but prepends the unit's raid target
-- marker icon (star/circle/diamond/triangle/moon/square/cross/skull) when one
-- is set - e.g. "{skull} Grellkin" for a marked add, plain "Grellkin"
-- otherwise. Every vt:name rule still applies (abbreviation, truncation,
-- secret-name fallback) - only the marker prefix is new.
--
-- GetRaidTargetIndex is a plain, never-secret Blizzard global - confirmed via
-- ElvUI's own nameplate RaidTargetIndicator element
-- (Nameplates/Elements/RaidTargetIndicator.lua), which reads it with no
-- issecretvalue() guard at all even in this exact nameplate/instance context.
-- The icon string is Blizzard's own standard inline-icon escape sequence,
-- confirmed via ElvUI's own Chat.lua (which pattern-matches this exact format
-- back into a {star}/{skull}/etc. chat token):
--   |TInterface\TargetingFrame\UI-RaidTargetingIcon_<1-8>:0|t
----------------------------------------------------------------
local format = format
local GetRaidTargetIndex = GetRaidTargetIndex
local RAID_TARGET_ICON_FMT = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d:0|t "

local function MarkerPrefix(unit)
	local index = GetRaidTargetIndex(unit)
	return index and format(RAID_TARGET_ICON_FMT, index) or ""
end

local VT_MARKER_NAME_EVENTS = "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT RAID_TARGET_UPDATE"

E:AddTag("vt:marker-name", VT_MARKER_NAME_EVENTS, function(unit)
	local name = UnitName(unit)
	if Abbrev and E:NotSecretValue(name) and name and strfind(name, "%s") then name = Abbrev(name) end
	if not name then return name end
	return MarkerPrefix(unit) .. name
end)

for suffix, length in pairs(VT_NAME_LENGTHS) do
	local len = length
	E:AddTag("vt:marker-name:" .. suffix, VT_MARKER_NAME_EVENTS, function(unit)
		local name = UnitName(unit)
		if E:NotSecretValue(name) and name then
			if Abbrev and strfind(name, "%s") then name = Abbrev(name) end
			return MarkerPrefix(unit) .. E:ShortenString(name, len, true)
		end
		return name
	end)
end

E:AddTag("vt:marker-name:fit", VT_MARKER_NAME_EVENTS, function(unit)
	local name = UnitName(unit)
	if not (E:NotSecretValue(name) and name) then return name end
	if Abbrev and strfind(name, "%s") then name = Abbrev(name) end

	local frame = _FRAME -- luacheck: ignore 113 (oUF sets this in the tag env)
	if not frame then return MarkerPrefix(unit) .. name end
	local okW, width = pcall(frame.GetWidth, frame)
	if not okW or not width or width <= 0 then return MarkerPrefix(unit) .. name end

	local pxPerChar = NAME_FIT_FALLBACK_SIZE * NAME_FIT_PX_RATIO
	local nameFS = frame.Name
	if nameFS and nameFS.GetFont then
		local okF, _, size = pcall(nameFS.GetFont, nameFS)
		if okF and size and size > 0 then pxPerChar = size * NAME_FIT_PX_RATIO end
	end

	local budget = floor((width - NAME_FIT_PAD) / pxPerChar)
	if budget < 1 then budget = 1 end
	return MarkerPrefix(unit) .. E:ShortenString(name, budget, true)
end)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
	E:AddTagInfo("vt:perhp", "ValuTools", "Health percent (hidden when 0, dead, or offline).")
	E:AddTagInfo("vt:curhp", "ValuTools", "Current health, short form e.g. 81k ('Dead'/'Ghost' instead of 0, 'Offline' when disconnected).")
	E:AddTagInfo("vt:status", "ValuTools", "Blank when alive/connected; otherwise exactly one of 'Dead', 'Ghost', 'Offline'.")
	E:AddTagInfo("vt:name", "ValuTools", "Abbreviated name (like name:abbrev) but instance-safe: shows the full name when abbreviation isn't possible.")
	E:AddTagInfo("vt:name:veryshort", "ValuTools", "vt:name truncated to ~5 chars with '...' (instance-safe).")
	E:AddTagInfo("vt:name:short", "ValuTools", "vt:name truncated to ~10 chars with '...' (instance-safe).")
	E:AddTagInfo("vt:name:medium", "ValuTools", "vt:name truncated to ~15 chars with '...' (instance-safe).")
	E:AddTagInfo("vt:name:long", "ValuTools", "vt:name truncated to ~20 chars with '...' (instance-safe).")
	E:AddTagInfo("vt:name:fit", "ValuTools", "vt:name auto-truncated to ~the frame width with '...' (instance-safe).")
	E:AddTagInfo("vt:marker-name", "ValuTools", "vt:name with the unit's raid target marker icon prepended when one is set.")
	E:AddTagInfo("vt:marker-name:veryshort", "ValuTools", "vt:name:veryshort with the unit's raid target marker icon prepended when one is set.")
	E:AddTagInfo("vt:marker-name:short", "ValuTools", "vt:name:short with the unit's raid target marker icon prepended when one is set.")
	E:AddTagInfo("vt:marker-name:medium", "ValuTools", "vt:name:medium with the unit's raid target marker icon prepended when one is set.")
	E:AddTagInfo("vt:marker-name:long", "ValuTools", "vt:name:long with the unit's raid target marker icon prepended when one is set.")
	E:AddTagInfo("vt:marker-name:fit", "ValuTools", "vt:name:fit with the unit's raid target marker icon prepended when one is set.")
elseif E.TagInfo then
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
	E.TagInfo["vt:perhp"] = { category = "ValuTools", description = "Health percent (hidden when 0, dead, or offline)." }
	E.TagInfo["vt:curhp"] = {
		category = "ValuTools",
		description = "Current health, short form e.g. 81k ('Dead'/'Ghost' instead of 0, 'Offline' when disconnected).",
	}
	E.TagInfo["vt:status"] = {
		category = "ValuTools",
		description = "Blank when alive/connected; otherwise exactly one of 'Dead', 'Ghost', 'Offline'.",
	}
	E.TagInfo["vt:name"] = {
		category = "ValuTools",
		description = "Abbreviated name (like name:abbrev) but instance-safe: shows the full name when abbreviation isn't possible.",
	}
	for suffix, chars in pairs({ veryshort = 5, short = 10, medium = 15, long = 20 }) do
		E.TagInfo["vt:name:" .. suffix] = {
			category = "ValuTools",
			description = "vt:name truncated to ~" .. chars .. " chars with '...' (instance-safe).",
		}
	end
	E.TagInfo["vt:name:fit"] = {
		category = "ValuTools",
		description = "vt:name auto-truncated to ~the frame width with '...' (instance-safe).",
	}
	E.TagInfo["vt:marker-name"] = {
		category = "ValuTools",
		description = "vt:name with the unit's raid target marker icon prepended when one is set.",
	}
	for suffix, chars in pairs({ veryshort = 5, short = 10, medium = 15, long = 20 }) do
		E.TagInfo["vt:marker-name:" .. suffix] = {
			category = "ValuTools",
			description = "vt:name:" .. suffix .. " with the unit's raid target marker icon prepended when one is set.",
		}
	end
	E.TagInfo["vt:marker-name:fit"] = {
		category = "ValuTools",
		description = "vt:name:fit with the unit's raid target marker icon prepended when one is set.",
	}
end
