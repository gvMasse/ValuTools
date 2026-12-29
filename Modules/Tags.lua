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
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then
	ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true
end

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
-- on a secret value to combine them. Use ElvUI's unitframe absorb overlay on the
-- health bar instead. Kept out on purpose.

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana: integer % (0-100) via UnitPowerPercent+ScaleTo100 — avoids arithmetic
--   on tainted values (UnitPower/UnitPowerMax are tainted in the tag context).
-- Other power types: raw current value via TruncateWhenZero.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS =
	"UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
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
local VT_HP_EVENTS =
	"UNIT_HEALTH UNIT_MAXHEALTH UNIT_CONNECTION PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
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

-- [vt:name] family and [vt:marker-name] family - instance-safe name tags.
--
-- In 12.x UnitName() returns a SECRET string for enemy units in protected content
-- (instances, encounters). Every Lua string op on it THROWS: strfind/gsub/#/byte
-- (ElvUI's Abbrev and E:ShortenString) and also `..` concatenation. Passing it to a
-- C function is fine, and oUF hands a tag's return to SetFormattedText untouched
-- (CreateTagFunc wraps a secret return with C_StringUtil.WrapString instead of
-- format), so returning the raw secret name is always display-safe.
--
-- 2026-11-25 rework (user report: "custom name tags don't work in instances"):
--   * vt:marker-name* built "prefix .. name": with a secret name that `..` threw, so
--     the whole tag broke in instances. The prefix now goes through
--     C_StringUtil.WrapString(name, prefix, ""), the same secret-safe concat oUF and
--     ElvUI's own Modern.lua tags use.
--   * The truncating variants (:veryshort/:short/:medium/:long/:fit) returned a secret
--     name in full, so long boss/mob names overflowed in instances. Lua can't measure
--     or cut a secret string, but the renderer can: a FontString with an explicit
--     width and word wrap off ellipsizes on its own ("Shadowfury Witc..."), secret or
--     Each truncating tag therefore gives its FontString a width box while the
--     name is secret (chars x ~0.55 x font size for the fixed lengths, the frame's
--     health-bar width for :fit) and removes it again when the name is plain, where
--     the old Lua abbreviate + ShortenString path still runs unchanged. :fit keeps the
--     box for plain names too - pixel-exact beats the 0.55 glyph estimate.
--   * Abbreviation ("S. W. Doctor") of a secret name stays impossible - no C function
--     does it. A secret name shows as "Shadowfury Witch Do..." instead.
--
-- Finding the FontString: tag functions only receive the unit, and oUF sets
-- _FRAME (the unit frame) but not the FontString. oUF's frame:Tag(fs, tagString)
-- is a Lua method on its frame metatable's __index; a hooksecurefunc post-hook on it
-- (installed from oUF's own init callback, the first time any frame is spawned -
-- all of this is ElvUI_Libraries' Lua, nothing Blizzard-secure) records which
-- FontStrings carry one of our truncating tags. Only a FontString whose tag string
-- is ONLY that name tag (plus color tags like [classcolor]) gets a box: a box on
-- "[level] [vt:name:short]" would also cut the level.
----------------------------------------------------------------
local strfind, strmatch, gsub = strfind, strmatch, gsub
local floor = math.floor
local issecretvalue = issecretvalue
local WrapString = C_StringUtil and C_StringUtil.WrapString
local Abbrev = E.TagFunctions and E.TagFunctions.Abbrev

local function IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) end

local VT_NAME_LENGTHS = { veryshort = 5, short = 10, medium = 15, long = 20 }
local NAME_FIT_PAD = 6 -- px kept clear at the frame edges
local NAME_FIT_PX_RATIO = 0.55 -- avg glyph advance as a fraction of font size
local NAME_FIT_FALLBACK_SIZE = 12 -- font size assumed when we can't read one

local boxSpec = setmetatable({}, { __mode = "k" }) -- fs -> { chars = n } | { fit = true }
local boxState = setmetatable({}, { __mode = "k" }) -- fs -> saved/applied box state

local function ParseBoxSpec(ts)
	if type(ts) ~= "string" then return nil end
	local spec, extra = nil, false
	local rest = gsub(ts, "%b[]", function(bracket)
		local inner = gsub(strmatch(bracket, "^%[(.*)%]$") or "", "{.-}", "")
		local name = strmatch(inner, ">(.-)<")
			or strmatch(inner, ">(.*)$")
			or strmatch(inner, "^(.-)<")
			or inner
		if strfind(name, "color", 1, true) then return "" end
		local suffix = strmatch(name, "^vt:name:(%a+)$")
		if suffix and (suffix == "fit" or VT_NAME_LENGTHS[suffix]) then
			if spec then extra = true end
			spec = suffix == "fit" and { fit = true } or { chars = VT_NAME_LENGTHS[suffix] }
			return ""
		end
		extra = true
		return ""
	end)
	if extra or not spec or strfind(rest, "%S") then return nil end
	return spec
end

local function ClearBox(fs)
	local st = boxState[fs]
	if not st then return end
	boxState[fs] = nil
	fs:SetWidth(0)
	fs:SetJustifyH(st.justify)
	fs:SetWordWrap(st.wrap)
end

local function FontSize(fs)
	local ok, _, size = pcall(fs.GetFont, fs)
	if ok and size and not IsSecret(size) and size > 0 then return size end
	return NAME_FIT_FALLBACK_SIZE
end

local function PlainWidth(region)
	if not region then return nil end
	local ok, w = pcall(region.GetWidth, region)
	if ok and w and not IsSecret(w) and w > 0 then return w end
	return nil
end

local JUSTIFY_BY_POINT = {
	LEFT = "LEFT",
	TOPLEFT = "LEFT",
	BOTTOMLEFT = "LEFT",
	RIGHT = "RIGHT",
	TOPRIGHT = "RIGHT",
	BOTTOMRIGHT = "RIGHT",
}

-- The side ElvUI's settings put this text on. Needed in instances: once the text is anchored to
-- something secret, GetPoint is secret too.
local function CustomTextSide(fs, frame)
	local settings = frame.db and frame.db.customTexts
	if not (settings and frame.customTexts) then return nil end
	for name, object in next, frame.customTexts do
		if object == fs then return settings[name] and settings[name].justifyH end
	end
	return nil
end

local function NameSide(db) return db and db.name and db.name.position end

local function ConfiguredPoint(fs, frame)
	if fs ~= frame.Name then return CustomTextSide(fs, frame) end
	if not frame.isNameplate then return NameSide(frame.db) end
	local side = NameSide(E:GetModule("NamePlates"):PlateDB(frame))
	return side and E.InversePoints[side]
end

local function BoxJustify(fs, frame)
	local ok, point = pcall(fs.GetPoint, fs, 1)
	if not ok or IsSecret(point) or not point then point = ConfiguredPoint(fs, frame) end
	return JUSTIFY_BY_POINT[point or "CENTER"] or "CENTER"
end

local function ApplyBox(fs, frame, spec)
	local size = FontSize(fs)
	local width
	if spec.fit then
		width = PlainWidth(frame.Health) or PlainWidth(frame)
		if not width then
			ClearBox(fs)
			return false
		end
		width = width - NAME_FIT_PAD
	else
		width = spec.chars * size * NAME_FIT_PX_RATIO
	end
	width = floor(width)
	if width < 1 then width = 1 end

	local justify = BoxJustify(fs, frame)

	local st = boxState[fs]
	if not st then
		st = { justify = fs:GetJustifyH(), wrap = fs:CanWordWrap() }
		boxState[fs] = st
		fs:SetWordWrap(false)
	end
	if st.width ~= width then
		st.width = width
		fs:SetWidth(width)
	end
	if st.applied ~= justify then
		st.applied = justify
		fs:SetJustifyH(justify)
	end
	return true
end

-- Returns true when a :fit box is active on this frame (the renderer then does the
-- fitting, so the caller skips the Lua estimate).
local function UpdateNameBoxes(frame, secret)
	local tags = frame and frame.__tags
	if not tags then return false end
	local fitBoxed = false
	for fs in next, tags do
		local spec = boxSpec[fs]
		if spec then
			if spec.fit or secret then
				if ApplyBox(fs, frame, spec) and spec.fit then fitBoxed = true end
			else
				ClearBox(fs)
			end
		end
	end
	return fitBoxed
end

local function OnTag(_, fs, ts)
	if not fs then return end
	local spec = ParseBoxSpec(ts)
	boxSpec[fs] = spec
	if not spec then ClearBox(fs) end
end

local function OnUntag(_, fs)
	if not fs then return end
	boxSpec[fs] = nil
	ClearBox(fs)
end

if ElvUF and ElvUF.RegisterInitCallback then
	local tagHooked = false
	ElvUF:RegisterInitCallback(function(object)
		if tagHooked then return end
		local mt = getmetatable(object)
		local methods = mt and mt.__index
		if type(methods) ~= "table" or type(methods.Tag) ~= "function" then return end
		tagHooked = true
		hooksecurefunc(methods, "Tag", OnTag)
		if type(methods.Untag) == "function" then hooksecurefunc(methods, "Untag", OnUntag) end
	end)
end

local function GetName(unit)
	local name = UnitName(unit)
	if not name then return nil, false end
	if IsSecret(name) then return name, true end
	if Abbrev and strfind(name, "%s") then name = Abbrev(name) end
	return name, false
end

local function FitBudget(frame)
	local width = PlainWidth(frame.Health) or PlainWidth(frame)
	if not width then return nil end
	local pxPerChar = NAME_FIT_FALLBACK_SIZE * NAME_FIT_PX_RATIO
	local nameFS = frame.Name
	if nameFS and nameFS.GetFont then pxPerChar = FontSize(nameFS) * NAME_FIT_PX_RATIO end
	local budget = floor((width - NAME_FIT_PAD) / pxPerChar)
	return budget < 1 and 1 or budget
end

-- GetRaidTargetIndex is SecretReturns (RaidMarkersDocumentation.lua): in instances the
-- index of an enemy's marker is secret, so it can't be format()ed or used as a key. The
-- icon escape is built entirely in C instead: TruncateWhenZero turns the (secret) index
-- into its digit string and WrapString puts the |T...|t around it and the name after it;
-- both are SecretArguments = "AllowedWhenTainted". The result is a secret string when any
-- part was secret, which oUF's CreateTagFunc passes to SetFormattedText untouched.
local GetRaidTargetIndex = GetRaidTargetIndex
local RAID_ICON_PREFIX = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_"
local RAID_ICON_SUFFIX = ":0|t"

local function WithMarker(unit, name)
	if not name then return nil end
	local index = GetRaidTargetIndex(unit)
	if index == nil then return name end
	if not IsSecret(index) and not IsSecret(name) then
		return RAID_ICON_PREFIX .. index .. RAID_ICON_SUFFIX .. name
	end
	if not (TruncateWhenZero and WrapString) then return name end
	local icon = WrapString(TruncateWhenZero(index), RAID_ICON_PREFIX, RAID_ICON_SUFFIX)
	return WrapString(name, icon, "")
end

-- vt:marker-name* mirror ElvUI's own [name] / [name:veryshort|short|medium|long]
-- (Tags/Shared.lua): the full name, cut by E:ShortenString(name, len) without dots or
-- abbreviation when it is plain, shown whole when it is secret - plus the marker.
local function PlainName(unit)
	local name = UnitName(unit)
	return name, IsSecret(name)
end

local function MarkerLengthTag(len)
	return function(unit)
		local name, secret = PlainName(unit)
		if name and not secret then name = E:ShortenString(name, len) end
		return WithMarker(unit, name)
	end
end

local function MarkerFitTag(unit)
	local name, secret = PlainName(unit)
	if name and not secret then
		local frame = _FRAME -- luacheck: ignore 113 (oUF sets this in the tag env)
		local budget = frame and FitBudget(frame)
		if budget then name = E:ShortenString(name, budget) end
	end
	return WithMarker(unit, name)
end

local function NameTag(unit) return (GetName(unit)) end

local function LengthTag(len)
	return function(unit)
		local name, secret = GetName(unit)
		UpdateNameBoxes(_FRAME, secret) -- luacheck: ignore 113 (oUF sets this in the tag env)
		if secret or not name then return name end
		return E:ShortenString(name, len, true)
	end
end

local function FitTag(unit)
	local name, secret = GetName(unit)
	local frame = _FRAME -- luacheck: ignore 113 (oUF sets this in the tag env)
	if not frame then return name end
	local boxed = UpdateNameBoxes(frame, secret)
	if secret or boxed or not name then return name end
	local budget = FitBudget(frame)
	if not budget then return name end
	return E:ShortenString(name, budget, true)
end

local VT_NAME_EVENTS = "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT"
local VT_MARKER_NAME_EVENTS = "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT RAID_TARGET_UPDATE"

E:AddTag("vt:name", VT_NAME_EVENTS, NameTag)
E:AddTag(
	"vt:marker-name",
	VT_MARKER_NAME_EVENTS,
	function(unit) return WithMarker(unit, (PlainName(unit))) end
)

for suffix, len in pairs(VT_NAME_LENGTHS) do
	E:AddTag("vt:name:" .. suffix, VT_NAME_EVENTS, LengthTag(len))
	E:AddTag("vt:marker-name:" .. suffix, VT_MARKER_NAME_EVENTS, MarkerLengthTag(len))
end

E:AddTag("vt:name:fit", VT_NAME_EVENTS, FitTag)
E:AddTag("vt:marker-name:fit", VT_MARKER_NAME_EVENTS, MarkerFitTag)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo(
		"vt:smart-power-nosign",
		"ValuTools",
		"Power value without sign (hidden when 0); mana as %, others as raw value."
	)
	E:AddTagInfo("vt:perhp", "ValuTools", "Health percent (hidden when 0, dead, or offline).")
	E:AddTagInfo(
		"vt:curhp",
		"ValuTools",
		"Current health, short form e.g. 81k ('Dead'/'Ghost' instead of 0, 'Offline' when disconnected)."
	)
	E:AddTagInfo(
		"vt:status",
		"ValuTools",
		"Blank when alive/connected; otherwise exactly one of 'Dead', 'Ghost', 'Offline'."
	)
	E:AddTagInfo(
		"vt:name",
		"ValuTools",
		"Abbreviated name (like name:abbrev) but instance-safe: shows the full name when abbreviation isn't possible."
	)
	E:AddTagInfo(
		"vt:name:veryshort",
		"ValuTools",
		"vt:name truncated to ~5 chars with '...' (instance-safe)."
	)
	E:AddTagInfo(
		"vt:name:short",
		"ValuTools",
		"vt:name truncated to ~10 chars with '...' (instance-safe)."
	)
	E:AddTagInfo(
		"vt:name:medium",
		"ValuTools",
		"vt:name truncated to ~15 chars with '...' (instance-safe)."
	)
	E:AddTagInfo(
		"vt:name:long",
		"ValuTools",
		"vt:name truncated to ~20 chars with '...' (instance-safe)."
	)
	E:AddTagInfo(
		"vt:name:fit",
		"ValuTools",
		"vt:name auto-truncated to ~the frame width with '...' (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name",
		"ValuTools",
		"Unit name (like ElvUI [name]) with the raid target marker in front (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name:veryshort",
		"ValuTools",
		"Like ElvUI [name:veryshort] with the raid target marker in front (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name:short",
		"ValuTools",
		"Like ElvUI [name:short] with the raid target marker in front (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name:medium",
		"ValuTools",
		"Like ElvUI [name:medium] with the raid target marker in front (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name:long",
		"ValuTools",
		"Like ElvUI [name:long] with the raid target marker in front (instance-safe)."
	)
	E:AddTagInfo(
		"vt:marker-name:fit",
		"ValuTools",
		"Name cut to ~the frame width (no dots, full name when secret) with the raid target marker icon in front."
	)
elseif E.TagInfo then
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
	E.TagInfo["vt:perhp"] = {
		category = "ValuTools",
		description = "Health percent (hidden when 0, dead, or offline).",
	}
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
		description = "Unit name (like ElvUI [name]) with the raid target marker in front (instance-safe).",
	}
	for suffix, chars in pairs({ veryshort = 5, short = 10, medium = 15, long = 20 }) do
		E.TagInfo["vt:marker-name:" .. suffix] = {
			category = "ValuTools",
			description = "Like ElvUI [name:"
				.. suffix
				.. "] with the raid target marker in front (instance-safe).",
		}
	end
	E.TagInfo["vt:marker-name:fit"] = {
		category = "ValuTools",
		description = "Name cut to ~the frame width (no dots, full name when secret) with the raid target marker icon in front.",
	}
end
