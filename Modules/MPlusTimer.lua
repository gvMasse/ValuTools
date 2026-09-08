local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- MPlusTimer
--
-- Ported from the reference addon MPlusTimer (installed separately, not kept
-- as its own addon, per user request) - reproduces its live, IN-RUN Mythic+
-- HUD (key level, dungeon name, affixes, elapsed/remaining timer with
-- upgrade-chest countdowns, boss kill progress, enemy forces %, death count)
-- and a wide slice of its visual customization (per-section font/outline/
-- size, per-bar width/height/texture, chest-tier bar colors, chest-timer
-- display mode, chest-threshold tick marks, enemy-forces band colors and
-- count/percent formatting, boss name truncation, death icon/time
-- formatting), positioned via a standard VT mover instead of MPlusTimer's own
-- frame-dragging.
--
-- Deliberately NOT ported (explicit user request - "don't care to know how
-- am I doing comparing to previous keys"):
--   - Best-time tracking / run history / cross-character history
--     (BestTimesUI.lua, PBData.lua, Profiles.lua's history tables)
--   - ComparisonTimer (diff vs personal best), BossSplit (per-boss diff vs
--     personal best), PBInfo (personal-best label/date), ForcesSplits (diff
--     vs personal best forces-completion time)
--
-- Also not ported (peripheral automation, not "the customizable display of
-- the frame" the user asked for, and each pokes at a shared Blizzard system
-- this addon's own CLAUDE.md already has scars from touching casually -
-- ObjectiveTrackerFrame, GossipFrame, tooltip hooks):
--   - Hiding the objective tracker while a key is active
--   - Auto-gossip-selection / auto-close-bags-on-keystone-slot
--   - Enemy-forces-on-tooltip, minimap button, multi-profile support, locale
--     override
--   - Per-player death breakdown tooltip (UNIT_DIED tracking) - the death
--     COUNT itself comes straight from C_ChallengeMode.GetDeathCount(), which
--     needs no event tracking of our own at all
--   - Current Pull Bar - confirmed dead in the reference addon's OWN current
--     source (Display.lua's UpdateEnemyForces hardcodes currentPull = 0 for
--     every real, non-preview run, with its own comment "edit this to
--     whatever new API blizzard hopefully comes up with" - the feature has
--     no live data source in the current client, only in its own preview
--     mode). Not worth porting a customization surface for a feature that
--     never actually renders anything in a real run right now.
--
-- Dungeon name is read live from C_ChallengeMode.GetMapUIInfo() instead of
-- MPlusTimer's own hand-maintained per-season map-ID table - one less thing
-- that needs updating next season.
--
-- Options revamp (2026-09-08): restructured the flat options list into tabs
-- (General, Timer Bar, Forces Bar, Bosses) and cross-referenced every
-- customization the reference addon exposes for the parts we DO port
-- (UI.lua/Data.lua/Display.lua/Functions.lua) to close real gaps: per-section
-- font family + outline (previously one shared font/outline for everything),
-- independent width per bar (previously one shared width), separate Timer
-- Bar / Forces Bar textures (previously one shared texture), configurable
-- chest-tier bar-fill colors and enemy-forces band colors (previously
-- hardcoded constants), a Chest Timer Display mode (Relevant/All/None),
-- chest-threshold tick marks on the timer bar, timer decimal precision and
-- "/" spacing, forces remaining/total count-and-percent toggles, a forces
-- completion-time readout, boss name max length, death icon/time/bracket
-- toggles, dungeon name max length, frame strata, and row spacing.
--
-- Layout rework (2026-09-08, same day, user feedback after the options revamp
-- above shipped): the auto-sizing vertical stack this module started with -
-- each element positioned a fixed rowSpacing below the previous one, the
-- frame resizing to fit whatever was visible - gave no way to rearrange
-- elements relative to each other, and the mover's own box changed size
-- depending on live data (boss count, which fields were enabled). Replaced
-- with a FIXED-SIZE SQUARE canvas (db.canvasSize, one mover, one size for
-- everyone) with an optional background (db.showBackground - off leaves the
-- canvas a fully transparent positioning anchor). Every element previously in
-- the stack (Key Level, Dungeon Name, Affixes, Death Counter, Timer Bar,
-- Chest Countdown Row, Forces Bar, Boss List) now has its own anchor + X/Y
-- offset relative to the canvas, computed fresh every render pass (see
-- PositionRelative()) rather than accumulated from siblings - matching this
-- addon's own QuickCastRing.lua LayoutSlots precedent. Text drawn ON an
-- element (the Timer Bar's own countdown text, the Forces Bar's percent/count
-- text, each Boss row's name/time text) gets its own anchor + offset too,
-- relative to ITS OWN parent element rather than the canvas - the same
-- pattern already proven by SoundAlerts.lua's Accept Timer Bar
-- (timerTextAnchor/OffsetX/OffsetY). rowSpacing's scope narrowed as a result:
-- it used to space every section in the outer stack, now it only spaces
-- individual Boss rows within the Boss List (the one remaining place this
-- module still stacks children on top of each other). keyInfoWidth is kept
-- (existing option, not removed) but is now inert - Key Level/Dungeon
-- Name/Affixes/Death Counter position independently instead of sharing one
-- row's width; its own options-panel description says so.
--
-- Show/hide: visible for the whole current Mythic+ run, INCLUDING the frozen
-- result right after CHALLENGE_MODE_COMPLETED (matches MPlusTimer's own real
-- behavior - the frame doesn't vanish the instant the timer stops, so you can
-- actually see whether you made it), until CHALLENGE_MODE_RESET or the run
-- is left. Test Mode (a static preview snapshot) overrides this so the frame
-- can be positioned/styled without a real key running.
----------------------------------------------------------------

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.mplusTimer = {
	enable = false,
	testMode = false,
	-- Blizzard's own objective tracker shows the identical key level/timer/
	-- boss/forces info this module already renders - left on by default it
	-- visually overlaps this module's own canvas (2026-09-09 report,
	-- screenshot showing both at once). SetAlpha(0)/restore, never Hide()/
	-- Show() - see this module's own hide/restore function for why.
	hideObjectiveTracker = true,

	-- Frame
	scale = 1,
	frameStrata = "HIGH",
	rowSpacing = 3, -- now only spaces individual Boss rows within the Boss List (see Layout rework comment above)
	canvasSize = 300,
	showBackground = true,

	-- Shared status colors - kept global rather than duplicated per-section
	-- (see the module's own comment above the per-section font fields for
	-- why font/outline DID go per-section while these didn't: every section
	-- in the reference addon defaults these to the same white/green/red, so
	-- per-section copies would just be repeated pickers with no practical
	-- difference to set them to).
	textColor = { r = 1, g = 1, b = 1 },
	successColor = { r = 0, g = 1, b = 0 },
	failColor = { r = 1, g = 0.15, b = 0.15 },
	deathColor = { r = 1, g = 1, b = 1 },

	-- Key Info row
	keyInfoWidth = 300,
	keyInfoFont = "", -- "" = fall back to ValuTools' own GlobalStyle font
	keyInfoFontOutline = "OUTLINE",
	keyInfoFontSize = 14,
	-- Per-text font overrides (2026-09-08 request: "having a global setting to
	-- put everything the same quickly is nice but I should be also able to...
	-- have that specific text [be] another size"). Blank font/outline and 0
	-- size mean "inherit the section's own font/outline/size above" - see
	-- ResolveFont/ResolveOutline/ResolveSize. Key Level/Dungeon Name/Death
	-- Counter all shared ONE font/size until now (the "Key Info Row" section
	-- fields above); these let any one of them differ without affecting the
	-- other two or needing its own always-visible font/outline/size trio.
	keyLevelFontOverride = "",
	keyLevelFontOutlineOverride = "",
	keyLevelFontSizeOverride = 0,
	dungeonNameFontOverride = "",
	dungeonNameFontOutlineOverride = "",
	dungeonNameFontSizeOverride = 0,
	deathCounterFontOverride = "",
	deathCounterFontOutlineOverride = "",
	deathCounterFontSizeOverride = 0,
	showKeyLevel = true,
	showDungeonName = true,
	dungeonNameMaxLength = 14,
	showAffixes = true,
	showDeathCounter = true,
	showDeathIcon = true,
	showDeathTime = true,
	deathTimeSquareBrackets = false,

	-- Key Info field positions - anchor + offset relative to the canvas (mainFrame).
	keyLevelAnchor = "TOPLEFT",
	keyLevelOffsetX = 6,
	keyLevelOffsetY = -6,
	dungeonNameAnchor = "TOPLEFT",
	dungeonNameOffsetX = 45,
	dungeonNameOffsetY = -6,
	affixesAnchor = "TOPLEFT",
	affixesOffsetX = 160,
	affixesOffsetY = -6,
	deathCounterAnchor = "TOPRIGHT",
	deathCounterOffsetX = -6,
	deathCounterOffsetY = -6,

	-- Timer Bar
	timerBarWidth = 300,
	timerBarHeight = 24,
	timerBarTexture = "", -- "" = ElvUI's own default statusbar texture
	timerBarAnchor = "TOPLEFT",
	timerBarOffsetX = 0,
	timerBarOffsetY = -28,
	chestTimerDisplay = "all", -- "relevant" | "all" | "none"
	chestColorDeplete = { r = 0.45, g = 0.45, b = 0.47 },
	chestColorOne = { r = 0.85, g = 0.50, b = 0.10 },
	chestColorTwo = { r = 0.85, g = 0.78, b = 0.10 },
	chestColorThree = { r = 0.25, g = 0.80, b = 0.25 },
	-- Each chest-upgrade countdown (+1/+2/+3) positions independently, relative
	-- to the canvas - no longer confined to one shared row (2026-09-08 request:
	-- "should be able to place each chest timer individually"). Defaults keep
	-- the old shared-row's spacing (70px apart) so nothing visually jumps for
	-- an existing profile.
	chestTimerShowLabel = true, -- "+1 12:34" vs just "12:34" - see chestTimerDisplay's own toggle
	chest1Anchor = "TOPRIGHT",
	chest1OffsetX = -6,
	chest1OffsetY = -40,
	chest2Anchor = "TOPRIGHT",
	chest2OffsetX = -76,
	chest2OffsetY = -40,
	chest3Anchor = "TOPRIGHT",
	chest3OffsetX = -146,
	chest3OffsetY = -40,
	showTimerText = true,
	timerFont = "",
	timerFontOutline = "OUTLINE",
	timerFontSize = 14,
	-- Per-text overrides - see the Key Info section's own comment above for the
	-- inherit-from-section convention these follow. chestText covers all 3
	-- chest-upgrade countdowns (one font trio, matching how they already share
	-- one Timer Text font/outline/size above) rather than 3 separate ones.
	timerTextFontOverride = "",
	timerTextFontOutlineOverride = "",
	timerTextFontSizeOverride = 0,
	chestTextFontOverride = "",
	chestTextFontOutlineOverride = "",
	chestTextFontSizeOverride = 0,
	-- Timer text position, relative to the Timer Bar itself (not the canvas).
	timerTextAnchor = "LEFT",
	timerTextOffsetX = 4,
	timerTextOffsetY = 0,
	timerSpaceSeparator = true,
	timerDecimals = 0,
	tick1Enable = true,
	tick1Width = 2,
	tick1Color = { r = 1, g = 1, b = 1 },
	tick2Enable = true,
	tick2Width = 2,
	tick2Color = { r = 1, g = 1, b = 1 },

	-- Forces Bar
	forcesBarWidth = 300,
	forcesBarHeight = 20,
	forcesBarTexture = "",
	forcesBarAnchor = "BOTTOMLEFT",
	forcesBarOffsetX = 0,
	forcesBarOffsetY = 6,
	forcesColorBand1 = { r = 0.85, g = 0.25, b = 0.25 }, -- < 20%
	forcesColorBand2 = { r = 0.90, g = 0.45, b = 0.15 }, -- < 40%
	forcesColorBand3 = { r = 0.90, g = 0.65, b = 0.15 }, -- < 60%
	forcesColorBand4 = { r = 0.80, g = 0.80, b = 0.20 }, -- < 80%
	forcesColorBand5 = { r = 0.35, g = 0.75, b = 0.95 }, -- < 100%
	forcesColorComplete = { r = 0.30, g = 0.85, b = 0.45 },
	forcesFont = "",
	forcesFontOutline = "OUTLINE",
	forcesFontSize = 14,
	-- Per-text overrides - see the Key Info section's own comment above. The
	-- Completion Time text reuses the Percent text's own override too (it
	-- already reuses its position, see ApplyForcesBar - one text slot, two
	-- possible contents depending on run state).
	forcesPercentFontOverride = "",
	forcesPercentFontOutlineOverride = "",
	forcesPercentFontSizeOverride = 0,
	forcesCountFontOverride = "",
	forcesCountFontOutlineOverride = "",
	forcesCountFontSizeOverride = 0,
	showForcesBar = true,
	showForcesPercent = true,
	forcesPercentRemaining = false,
	-- Percent text position, relative to the Forces Bar itself. The
	-- Completion Time text reuses this same anchor/offset when shown (it
	-- visually replaces the percent/count text, see ApplyForcesBar).
	forcesPercentTextAnchor = "LEFT",
	forcesPercentTextOffsetX = 4,
	forcesPercentTextOffsetY = 0,
	showForcesCount = true,
	forcesCountRemaining = false,
	forcesShowTotal = true,
	-- Count text position, relative to the Forces Bar itself.
	forcesCountTextAnchor = "RIGHT",
	forcesCountTextOffsetX = -4,
	forcesCountTextOffsetY = 0,
	showForcesCompletionTime = true,

	-- Current-Pull Forces (2026-09-08 request: a text for "current forces in a
	-- pull" plus a bar overlay). IMPORTANT HONEST LIMIT, per this module's own
	-- header comment on the Current Pull Bar it deliberately did NOT port: a
	-- true forward PROJECTION ("forces will be at X% once this pull ends")
	-- needs per-enemy forces weight for units still alive but already engaged,
	-- data no addon - including the reference addon MPlusTimer itself, whose
	-- own current source hardcodes this to 0 with a "whenever Blizzard adds an
	-- API for it" comment - can read today. What IS honestly buildable from
	-- data this module already polls: how much the forces value has moved
	-- SINCE THE CURRENT PULL BEGAN (a plain delta, tracked across
	-- PLAYER_REGEN_DISABLED/ENABLED - see pullStartForces) and a bar marker at
	-- that starting value, so the space between the marker and the current
	-- fill edge reads as "what this pull has contributed so far". Off by
	-- default - a new, more niche readout than everything else in this module.
	showForcesPullGained = false,
	forcesPullGainedFontOverride = "",
	forcesPullGainedFontOutlineOverride = "",
	forcesPullGainedFontSizeOverride = 0,
	forcesPullGainedTextAnchor = "CENTER",
	forcesPullGainedTextOffsetX = 0,
	forcesPullGainedTextOffsetY = 0,
	showForcesPullMarker = false,
	forcesPullMarkerColor = { r = 1, g = 1, b = 0, a = 0.6 },
	forcesPullMarkerWidth = 2,

	-- Bosses
	showBosses = true,
	maxBosses = 8,
	bossWidth = 300,
	bossRowHeight = 18,
	-- Boss List container position - anchor + offset relative to the canvas.
	-- Individual rows stack downward from here (rowSpacing apart); which
	-- snapshot boss lands in which row is still controlled by growBossesUp.
	bossListAnchor = "TOPLEFT",
	bossListOffsetX = 0,
	bossListOffsetY = -56,
	bossFont = "",
	bossFontOutline = "OUTLINE",
	bossFontSize = 13,
	-- Per-text overrides - see the Key Info section's own comment above.
	bossNameFontOverride = "",
	bossNameFontOutlineOverride = "",
	bossNameFontSizeOverride = 0,
	bossTimeFontOverride = "",
	bossTimeFontOutlineOverride = "",
	bossTimeFontSizeOverride = 0,
	bossNameMaxLength = 22,
	growBossesUp = false,
	-- Boss row name/time text position, relative to each boss row itself.
	bossNameTextAnchor = "LEFT",
	bossNameTextOffsetX = 0,
	bossNameTextOffsetY = 0,
	bossTimeTextAnchor = "RIGHT",
	bossTimeTextOffsetX = 0,
	bossTimeTextOffsetY = 0,
}

----------------------------------------------------------------
-- Constants
----------------------------------------------------------------
local MAX_BOSS_ROWS = 8
local UPDATE_RATE = 0.2 -- matches MPlusTimer's own default tick rate

-- The 9 standard WoW anchor points, shared by every per-element/per-text
-- position picker below (options() and ANCHOR_POINTS are the single source
-- of truth for the values a given anchor field can hold).
local ANCHOR_POINTS = {
	TOPLEFT = "Top Left",
	TOP = "Top",
	TOPRIGHT = "Top Right",
	LEFT = "Left",
	CENTER = "Center",
	RIGHT = "Right",
	BOTTOMLEFT = "Bottom Left",
	BOTTOM = "Bottom",
	BOTTOMRIGHT = "Bottom Right",
}

-- Chest-tier bar-fill color: db field name + fallback default per achievable
-- chest level (0 = deplete, 1-3 = number of upgrade chests still on pace).
local CHEST_TIER_FIELD = { [0] = "chestColorDeplete", [1] = "chestColorOne", [2] = "chestColorTwo", [3] = "chestColorThree" }
local CHEST_TIER_DEFAULT = {
	[0] = { 0.45, 0.45, 0.47 },
	[1] = { 0.85, 0.50, 0.10 },
	[2] = { 0.85, 0.78, 0.10 },
	[3] = { 0.25, 0.80, 0.25 },
}

-- Enemy-forces bar-fill color bands: db field name + fallback default.
local FORCES_BAND_FIELD = { "forcesColorBand1", "forcesColorBand2", "forcesColorBand3", "forcesColorBand4", "forcesColorBand5" }
local FORCES_BAND_DEFAULT = {
	{ 0.85, 0.25, 0.25 },
	{ 0.90, 0.45, 0.15 },
	{ 0.90, 0.65, 0.15 },
	{ 0.80, 0.80, 0.20 },
	{ 0.35, 0.75, 0.95 },
}
local FORCES_COMPLETE_DEFAULT = { 0.30, 0.85, 0.45 }

-- Static preview snapshot for Test Mode - deliberately non-animated (a still
-- picture is easier to position/style against than something that keeps
-- moving), matching BuffReminders' own Test Mode convention of a fixed fake
-- value (its Healer Mana Bar preview is a static 65%, not an animated drain).
local PREVIEW_SNAPSHOT = {
	level = 10,
	dungeonName = "Preview Dungeon",
	affixTex = { "Interface\\Icons\\Achievement_ChallengeMode_Gold", "Interface\\Icons\\Achievement_ChallengeMode_Silver" },
	deaths = 2,
	timeLost = 40,
	timer = 754,
	timeLimit = 1800,
	chest = 3,
	completed = false,
	onTime = nil,
	forcesCurrent = 62,
	forcesTotal = 100,
	forcesPercent = 62,
	forcesCompletionTime = nil,
	pullStartForces = 55, -- demo value for the Current-Pull Forces preview (see that default's own comment)
	bosses = {
		{ name = "Preview Boss One", completed = true, killTime = 185 },
		{ name = "Preview Boss Two", completed = true, killTime = 520 },
		{ name = "Preview Boss Three", completed = false, killTime = nil },
	},
}

----------------------------------------------------------------
-- Runtime state
----------------------------------------------------------------
local mainFrame, canvasOverlay, keyLevelText, dungeonNameText, deathText, deathIcon, affixHolder
local affixIcons = {}
local timerWrap, timerBar, timerText, tick1Tex, tick2Tex
local chestTexts = {}
local forcesWrap, forcesBar, percentText, countText, completionText, pullGainedText, pullMarkerTex
local bossContainer
local bossRows = {}

local ticker
local runActive = false
local runCompleted = false
local completionInfo
local cmap, level, affixes, timeLimit
local bossKillTimes = {}
local forcesCompletionTimeCache
local pullStartForces -- forces count at the start of the CURRENT pull - see the "Current-Pull Forces" default comment
-- Detected via the render ticker's own rising edge (InCombatLockdown false ->
-- true), not PLAYER_REGEN_DISABLED - that event could retrigger mid-encounter
-- on a brief combat-state flicker (picking up a straggler, a feign-death-like
-- effect) well after the "real" pull already started, resetting the baseline
-- to whatever forces happened to be at THAT moment and making "gained" read
-- back near zero even after real progress (2026-09-09 report: "always +0").
-- Polling on the SAME 0.2s ticker already driving every other readout in
-- this module is also simpler than a second, separately-registered event.
local wasInCombat = false

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.mplusTimer end
local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

local function FormatTime(seconds)
	if not seconds or seconds < 0 then seconds = 0 end
	seconds = math.floor(seconds)
	local m = math.floor(seconds / 60)
	local s = seconds % 60
	if m >= 60 then
		local h = math.floor(m / 60)
		m = m % 60
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

-- Only used for the Timer Text "Final Time Decimals" option, and only once a
-- run is completed (matches the reference addon's own TimerText.Decimals,
-- which likewise only applies to the frozen completion time).
local function FormatTimeDecimal(seconds, decimals)
	if not seconds or seconds < 0 then seconds = 0 end
	local whole = math.floor(seconds)
	local base = FormatTime(whole)
	if decimals and decimals > 0 then
		-- Truncate (not round) the fractional part - rounding could carry a
		-- value like .999 up into a whole second, desyncing the fractional
		-- digits shown from `base` (which is already floored above).
		local scaled = math.floor((seconds - whole) * (10 ^ decimals))
		return base .. "." .. string.format("%0" .. decimals .. "d", scaled)
	end
	return base
end

-- Byte-based truncation (dungeon/boss names are effectively ASCII in every
-- locale this addon otherwise handles without UTF-8 awareness elsewhere in
-- this module) - simpler than porting the reference addon's own Utf8Sub for
-- a cosmetic max-length option.
local function TruncateText(text, maxLen)
	text = text or ""
	if maxLen and maxLen > 0 and #text > maxLen then return text:sub(1, maxLen) end
	return text
end

local function GetFontPath(section)
	local db = GetDB()
	local lsm = E.Libs and E.Libs.LSM
	local fontName = db and db[section .. "Font"]
	if lsm and fontName and fontName ~= "" then
		local path = lsm:Fetch("font", fontName)
		if path then return path end
	end
	local sharedOk, sharedPath = pcall(function() return VT.GetFont and select(1, VT:GetFont(12)) end)
	if sharedOk and sharedPath then return sharedPath end
	return (E.media and E.media.normFont) or "Fonts\\FRIZQT__.TTF"
end

local function GetFontOutline(section)
	local db = GetDB()
	return (db and db[section .. "FontOutline"]) or "OUTLINE"
end

-- Per-text overrides layer ON TOP of a section's own font/outline/size
-- (2026-09-08 request: "having a global setting to put everything the same
-- quickly is nice but I should be also able to... have that specific text
-- [be] another size"). Every individual text field below (e.g. "keyLevel")
-- has its own db.<element>FontOverride/FontOutlineOverride/FontSizeOverride -
-- blank font/outline or a 0 size means "inherit the section's own value",
-- exactly like QuickCastRing's own per-ring radius/iconSize overrides use 0
-- to mean "use the module default". `element` is optional - passing nil just
-- returns the section's own value unchanged, so these are safe to call from
-- anywhere GetFontPath/GetFontOutline used to be called directly.
local function ResolveFont(section, element)
	local db = GetDB()
	local override = element and db and db[element .. "FontOverride"]
	if override and override ~= "" then
		local lsm = E.Libs and E.Libs.LSM
		if lsm then
			local path = lsm:Fetch("font", override)
			if path then return path end
		end
	end
	return GetFontPath(section)
end

local function ResolveOutline(section, element)
	local db = GetDB()
	local override = element and db and db[element .. "FontOutlineOverride"]
	if override and override ~= "" then return override end
	return GetFontOutline(section)
end

local function ResolveSize(section, element, sectionDefault)
	local db = GetDB()
	local override = element and db and db[element .. "FontSizeOverride"]
	if override and override > 0 then return override end
	return (db and db[section .. "FontSize"]) or sectionDefault
end

local function GetBarTexture(field)
	local db = GetDB()
	local lsm = E.Libs and E.Libs.LSM
	local texName = db and db[field]
	if lsm and texName and texName ~= "" then
		local path = lsm:Fetch("statusbar", texName)
		if path then return path end
	end
	return (E.media and (E.media.normTex or E.media.blankTex)) or "Interface\\Buttons\\WHITE8x8"
end

local function ColorOr(c, r, g, b) return (c and c.r) or r, (c and c.g) or g, (c and c.b) or b end

-- Every positionable element/text in this module uses the same shape: clear
-- whatever point it had, then re-anchor fresh against its own reference frame
-- (the canvas for a top-level element, the element itself for its own
-- attached text) using ONE shared anchor point for both `self` and
-- `relativePoint` - the same "docked corner" convention already established
-- by SoundAlerts.lua's Accept Timer Bar (timerTextAnchor/OffsetX/OffsetY).
-- Always computed fresh from current DB fields on every call - nothing here
-- accumulates a delta from a previous pass, matching QuickCastRing.lua's own
-- LayoutSlots precedent for "recompute position from scratch every layout".
local function PositionRelative(frame, relativeTo, anchor, x, y)
	frame:ClearAllPoints()
	frame:SetPoint(anchor, relativeTo, anchor, x, y)
end

----------------------------------------------------------------
-- Snapshot building (real run data vs. static Test Mode preview)
----------------------------------------------------------------
local function BuildRealSnapshot()
	local snap = {
		level = level or 0,
		dungeonName = "",
		affixTex = {},
		deaths = 0,
		timeLost = 0,
		timer = 0,
		timeLimit = timeLimit or 0,
		chest = 0,
		completed = runCompleted,
		onTime = nil,
		forcesCurrent = 0,
		forcesTotal = 0,
		forcesPercent = 0,
		forcesCompletionTime = nil,
		pullStartForces = pullStartForces,
		bosses = {},
	}

	if cmap and cmap ~= 0 then
		local nameOk, name = pcall(C_ChallengeMode.GetMapUIInfo, cmap)
		if nameOk and name then snap.dungeonName = name end
	end

	if affixes then
		for i = 1, math.min(#affixes, 4) do
			local ok, _, _, icon = pcall(C_ChallengeMode.GetAffixInfo, affixes[i])
			if ok and icon then snap.affixTex[#snap.affixTex + 1] = icon end
		end
	end

	local deathOk, numDeaths, deathTimeLost = pcall(C_ChallengeMode.GetDeathCount)
	if deathOk then
		snap.deaths = numDeaths or 0
		snap.timeLost = deathTimeLost or 0
	end

	if runCompleted and completionInfo then
		snap.timer = (completionInfo.time or 0) / 1000
		snap.onTime = completionInfo.onTime
		snap.chest = completionInfo.keystoneUpgradeLevels or 0
	else
		local timerOk, _, elapsed = pcall(GetWorldElapsedTime, 1)
		snap.timer = (timerOk and elapsed) or 0
		local limit = snap.timeLimit
		if limit > 0 then
			if snap.timer >= limit then
				snap.chest = 0
			elseif snap.timer >= limit * 0.8 then
				snap.chest = 1
			elseif snap.timer >= limit * 0.6 then
				snap.chest = 2
			else
				snap.chest = 3
			end
		end
	end

	local stepOk, _, _, numSteps = pcall(C_Scenario.GetStepInfo)
	if stepOk and numSteps and numSteps > 0 then
		local bossMax = numSteps
		local lastOk, lastCriteria = pcall(C_ScenarioInfo.GetCriteriaInfo, numSteps)
		local forcesCriteria
		if lastOk and lastCriteria and lastCriteria.isWeightedProgress then
			forcesCriteria = lastCriteria
			bossMax = numSteps - 1
		end

		for i = 1, bossMax do
			local critOk, criteria = pcall(C_ScenarioInfo.GetCriteriaInfo, i)
			if critOk and criteria and criteria.description and criteria.description ~= "" then
				local name = criteria.description:match("^(.+)%s+%S+$") or criteria.description
				local killTime
				if criteria.completed then
					if not bossKillTimes[i] then
						local totalOk, _, totalElapsed = pcall(GetWorldElapsedTime, 1)
						if totalOk and totalElapsed then bossKillTimes[i] = math.max(totalElapsed - (criteria.elapsed or 0), 0) end
					end
					killTime = bossKillTimes[i]
				end
				snap.bosses[#snap.bosses + 1] = { name = name, completed = criteria.completed, killTime = killTime }
			end
		end

		if forcesCriteria then
			local total = forcesCriteria.totalQuantity or 0
			local raw = forcesCriteria.quantityString and tonumber((forcesCriteria.quantityString:gsub("%%", "")))
			snap.forcesTotal = total
			snap.forcesCurrent = raw or 0
			if total > 0 then snap.forcesPercent = (snap.forcesCurrent / total) * 100 end

			-- Cache the elapsed time at the moment forces hit 100%, the same
			-- way boss kill times are cached above - a plain factual readout
			-- (mirrors the reference addon's own ForcesCompletion text), not
			-- a personal-best comparison like the excluded ForcesSplits.
			if snap.forcesPercent >= 100 then
				if not forcesCompletionTimeCache then
					local totalOk, _, totalElapsed = pcall(GetWorldElapsedTime, 1)
					if totalOk and totalElapsed then forcesCompletionTimeCache = totalElapsed end
				end
				snap.forcesCompletionTime = forcesCompletionTimeCache
			end
		end
	end

	return snap
end

local function GetSnapshot()
	local db = GetDB()
	if db and db.testMode then return PREVIEW_SNAPSHOT end
	return BuildRealSnapshot()
end

local function CaptureRunStart()
	local ok = pcall(function()
		cmap = C_ChallengeMode.GetActiveChallengeMapID()
		level, affixes = C_ChallengeMode.GetActiveKeystoneInfo()
		timeLimit = 0
		if cmap and cmap ~= 0 then
			local _, _, tl = C_ChallengeMode.GetMapUIInfo(cmap)
			timeLimit = tl or 0
		end
	end)
	if not ok then VT:DebugPrint("|cffff0000VT MPlusTimer:|r failed to capture run start") end
	wipe(bossKillTimes)
	forcesCompletionTimeCache = nil
	pullStartForces = nil
	wasInCombat = false
	runCompleted = false
	completionInfo = nil
end

----------------------------------------------------------------
-- Frame creation
----------------------------------------------------------------
local function CreateBossRow(parent)
	local row = CreateFrame("Frame", nil, parent)
	local nameText = row:CreateFontString(nil, "OVERLAY")
	nameText:SetPoint("LEFT", row, "LEFT", 0, 0)
	nameText:SetJustifyH("LEFT")
	local timeText = row:CreateFontString(nil, "OVERLAY")
	timeText:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	timeText:SetJustifyH("RIGHT")
	row.nameText = nameText
	row.timeText = timeText
	row:Hide()
	return row
end

local function CreateMainFrame()
	local db = GetDB()
	local canvasSize = (db and db.canvasSize) or 300

	mainFrame = CreateFrame("Frame", "VT_MPlusTimerFrame", E.UIParent, "BackdropTemplate")
	mainFrame:SetPoint("CENTER", E.UIParent, "CENTER", 300, 0)
	mainFrame:SetFrameStrata("HIGH")
	mainFrame:SetSize(canvasSize, canvasSize)
	-- Initial style so the mover shows a properly-styled square immediately,
	-- even before the module is ever active/enabled (RenderNow, which owns
	-- keeping this in sync with db.showBackground afterward, only runs once
	-- the frame is actually shown - see ApplyCanvas).
	VT:ApplySegmentStyle(mainFrame)
	VT._styledFrames[mainFrame] = true
	mainFrame:Hide()

	local edge = E:Scale(1)

	-- Every element positioned directly on the canvas (as opposed to text
	-- drawn ON a bar, which already wins via SetDrawLayer against its own
	-- bar's fill) is parented to this overlay instead of mainFrame itself, and
	-- explicitly raised above every bar frame's own level. Frame-level
	-- ordering, not draw layer, decides who wins between DIFFERENT frames -
	-- draw layer only settles ordering WITHIN one frame's own regions - so a
	-- FontString attached directly to mainFrame could render underneath
	-- timerWrap/forcesWrap (both children of mainFrame with a higher default
	-- level) regardless of its own draw layer. Confirmed via a 2026-09-08
	-- report: the independently-positioned chest timers, which default to
	-- sitting near the Timer Bar, were rendering behind its fill.
	canvasOverlay = CreateFrame("Frame", nil, mainFrame)
	canvasOverlay:SetAllPoints(mainFrame)
	canvasOverlay:SetFrameLevel(mainFrame:GetFrameLevel() + 10)

	-- Key Info fields - each is independently positioned relative to the
	-- canvas (mainFrame) by ApplyKeyInfoRow, so each is parented directly to
	-- the overlay rather than to a shared row frame.
	keyLevelText = canvasOverlay:CreateFontString(nil, "OVERLAY")
	keyLevelText:SetJustifyH("LEFT")
	dungeonNameText = canvasOverlay:CreateFontString(nil, "OVERLAY")
	dungeonNameText:SetJustifyH("LEFT")
	deathText = canvasOverlay:CreateFontString(nil, "OVERLAY")
	deathText:SetJustifyH("RIGHT")
	deathIcon = canvasOverlay:CreateTexture(nil, "ARTWORK")
	deathIcon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_8") -- same skull icon the reference addon uses (Display.lua)
	deathIcon:Hide()
	affixHolder = CreateFrame("Frame", nil, canvasOverlay)
	for i = 1, 4 do
		affixIcons[i] = affixHolder:CreateTexture(nil, "ARTWORK")
		affixIcons[i]:Hide()
	end

	-- Timer bar
	timerWrap = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
	VT:ApplySegmentStyle(timerWrap)
	VT._styledFrames[timerWrap] = true
	timerBar = CreateFrame("StatusBar", nil, timerWrap)
	timerBar:SetPoint("TOPLEFT", timerWrap, "TOPLEFT", edge, -edge)
	timerBar:SetPoint("BOTTOMRIGHT", timerWrap, "BOTTOMRIGHT", -edge, edge)
	timerBar:SetStatusBarTexture(GetBarTexture("timerBarTexture"))
	timerText = timerBar:CreateFontString(nil, "OVERLAY")
	timerText:SetJustifyH("LEFT")
	-- Max OVERLAY sublevel - a StatusBar's own fill texture can otherwise draw
	-- on top of text sharing its default sublevel (2026-09-08 report: "texts
	-- on the bars seems to go behind the fill texture"). Applies to every
	-- FontString/texture created directly on timerBar/forcesBar below too.
	timerText:SetDrawLayer("OVERLAY", 7)

	-- Each chest-upgrade countdown positions independently now (see
	-- ApplyChestTimers) - parented to the overlay, no shared row frame.
	for i = 1, 3 do
		chestTexts[i] = canvasOverlay:CreateFontString(nil, "OVERLAY")
		chestTexts[i]:SetJustifyH("RIGHT")
		chestTexts[i]:SetDrawLayer("OVERLAY", 7)
	end

	-- Chest-threshold tick marks (2-chest / 3-chest boundaries) - a fixed
	-- reference line at each threshold's bar position, always shown once
	-- enabled rather than replicating the reference addon's own
	-- currently-achievable-tier gating (its own Ticks are only shown while
	-- that tier is still ahead of you); simpler and arguably more useful as a
	-- constant landmark on the bar.
	tick1Tex = timerBar:CreateTexture(nil, "OVERLAY")
	tick1Tex:SetDrawLayer("OVERLAY", 6)
	tick1Tex:Hide()
	tick2Tex = timerBar:CreateTexture(nil, "OVERLAY")
	tick2Tex:SetDrawLayer("OVERLAY", 6)
	tick2Tex:Hide()

	-- Boss List container - its own element, positioned independently of
	-- everything else; individual rows stack downward from its own TOPLEFT.
	bossContainer = CreateFrame("Frame", nil, canvasOverlay)
	for i = 1, MAX_BOSS_ROWS do
		bossRows[i] = CreateBossRow(bossContainer)
	end

	-- Enemy forces bar
	forcesWrap = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
	VT:ApplySegmentStyle(forcesWrap)
	VT._styledFrames[forcesWrap] = true
	forcesBar = CreateFrame("StatusBar", nil, forcesWrap)
	forcesBar:SetPoint("TOPLEFT", forcesWrap, "TOPLEFT", edge, -edge)
	forcesBar:SetPoint("BOTTOMRIGHT", forcesWrap, "BOTTOMRIGHT", -edge, edge)
	forcesBar:SetStatusBarTexture(GetBarTexture("forcesBarTexture"))
	percentText = forcesBar:CreateFontString(nil, "OVERLAY")
	percentText:SetJustifyH("LEFT")
	percentText:SetDrawLayer("OVERLAY", 7) -- see timerText's own comment on why
	countText = forcesBar:CreateFontString(nil, "OVERLAY")
	countText:SetJustifyH("RIGHT")
	countText:SetDrawLayer("OVERLAY", 7)
	completionText = forcesBar:CreateFontString(nil, "OVERLAY")
	completionText:SetJustifyH("LEFT")
	completionText:SetDrawLayer("OVERLAY", 7)
	completionText:Hide()
	pullGainedText = forcesBar:CreateFontString(nil, "OVERLAY")
	pullGainedText:SetJustifyH("CENTER")
	pullGainedText:SetDrawLayer("OVERLAY", 7)
	pullGainedText:Hide()
	-- Pull-start marker - see the "Current-Pull Forces" default comment for
	-- what this honestly can and can't show (a starting reference line, not a
	-- forward projection).
	pullMarkerTex = forcesBar:CreateTexture(nil, "OVERLAY")
	pullMarkerTex:SetDrawLayer("OVERLAY", 6)
	pullMarkerTex:Hide()

	E:CreateMover(mainFrame, "VTMPlusTimerMover", "ValuTools: M+ Timer", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
end

----------------------------------------------------------------
-- Rendering
----------------------------------------------------------------
-- Key Level / Dungeon Name / Affixes / Death Counter are independently
-- positioned (each has its own db.<field>Anchor/OffsetX/OffsetY, relative to
-- the canvas) rather than chained left-to-right in a shared row - see the
-- Layout rework comment at the top of this file. Each toggle only ever hides
-- its own element now; there's no shared row visibility to gate anymore.
local function ApplyKeyInfoRow(db, snap)
	local size = db.keyInfoFontSize or 14 -- section default; only used directly for affix icon sizing below
	local tr, tg, tb = ColorOr(db.textColor, 1, 1, 1)

	if db.showKeyLevel ~= false then
		keyLevelText:SetFont(ResolveFont("keyInfo", "keyLevel"), ResolveSize("keyInfo", "keyLevel", 14), ResolveOutline("keyInfo", "keyLevel"))
		keyLevelText:SetTextColor(tr, tg, tb)
		keyLevelText:SetText("+" .. tostring(snap.level or 0))
		PositionRelative(keyLevelText, mainFrame, db.keyLevelAnchor or "TOPLEFT", db.keyLevelOffsetX or 6, db.keyLevelOffsetY or -6)
		keyLevelText:Show()
	else
		keyLevelText:Hide()
	end

	if db.showDungeonName ~= false then
		dungeonNameText:SetFont(ResolveFont("keyInfo", "dungeonName"), ResolveSize("keyInfo", "dungeonName", 14), ResolveOutline("keyInfo", "dungeonName"))
		dungeonNameText:SetTextColor(tr, tg, tb)
		dungeonNameText:SetText(TruncateText(snap.dungeonName, db.dungeonNameMaxLength or 14))
		PositionRelative(dungeonNameText, mainFrame, db.dungeonNameAnchor or "TOPLEFT", db.dungeonNameOffsetX or 45, db.dungeonNameOffsetY or -6)
		dungeonNameText:Show()
	else
		dungeonNameText:Hide()
	end

	if db.showAffixes ~= false then
		local iconSz = math.max(size, 12)
		PositionRelative(affixHolder, mainFrame, db.affixesAnchor or "TOPLEFT", db.affixesOffsetX or 160, db.affixesOffsetY or -6)
		affixHolder:SetSize(iconSz * 4 + 6, iconSz)
		affixHolder:Show()
		for i = 1, 4 do
			local tex = affixIcons[i]
			local iconPath = snap.affixTex and snap.affixTex[i]
			if iconPath then
				tex:SetTexture(iconPath)
				tex:ClearAllPoints()
				if i == 1 then
					tex:SetPoint("LEFT", affixHolder, "LEFT", 0, 0)
				else
					tex:SetPoint("LEFT", affixIcons[i - 1], "RIGHT", 2, 0)
				end
				tex:SetSize(iconSz, iconSz)
				tex:Show()
			else
				tex:Hide()
			end
		end
	else
		affixHolder:Hide()
	end

	if db.showDeathCounter ~= false then
		local dcr, dcg, dcb = ColorOr(db.deathColor, 1, 1, 1)
		deathText:SetFont(ResolveFont("keyInfo", "deathCounter"), ResolveSize("keyInfo", "deathCounter", 14), ResolveOutline("keyInfo", "deathCounter"))
		deathText:SetTextColor(dcr, dcg, dcb)
		local label = string.format("Deaths: %d", snap.deaths or 0)
		if db.showDeathTime ~= false and snap.timeLost and snap.timeLost > 0 then
			local open, close = "(", ")"
			if db.deathTimeSquareBrackets then
				open, close = "[", "]"
			end
			label = string.format("%s %s+%s%s", label, open, FormatTime(snap.timeLost), close)
		end
		deathText:SetText(label)
		PositionRelative(deathText, mainFrame, db.deathCounterAnchor or "TOPRIGHT", db.deathCounterOffsetX or -6, db.deathCounterOffsetY or -6)
		deathText:Show()

		if db.showDeathIcon ~= false then
			deathIcon:SetSize(size, size)
			deathIcon:ClearAllPoints()
			deathIcon:SetPoint("RIGHT", deathText, "LEFT", -4, 0)
			deathIcon:Show()
		else
			deathIcon:Hide()
		end
	else
		deathText:Hide()
		deathIcon:Hide()
	end
end

local function ApplyTimerBar(db, snap)
	local barWidth = db.timerBarWidth or 300
	timerWrap:SetWidth(barWidth)
	timerWrap:SetHeight(db.timerBarHeight or 24)
	PositionRelative(timerWrap, mainFrame, db.timerBarAnchor or "TOPLEFT", db.timerBarOffsetX or 0, db.timerBarOffsetY or -28)
	timerBar:SetStatusBarTexture(GetBarTexture("timerBarTexture"))

	local chest = snap.chest or 0
	local chestField = CHEST_TIER_FIELD[chest] or CHEST_TIER_FIELD[0]
	local chestDefault = CHEST_TIER_DEFAULT[chest] or CHEST_TIER_DEFAULT[0]
	local ccr, ccg, ccb = ColorOr(db[chestField], chestDefault[1], chestDefault[2], chestDefault[3])
	timerBar:SetStatusBarColor(ccr, ccg, ccb, 1)

	local limit = snap.timeLimit or 0
	timerBar:SetMinMaxValues(0, math.max(limit, 1))
	timerBar:SetValue(math.min(snap.timer or 0, math.max(limit, 1)))

	local tr, tg, tb = ColorOr(db.textColor, 1, 1, 1)
	local sr, sg, sb = ColorOr(db.successColor, 0, 1, 0)
	local fr, fg, fb = ColorOr(db.failColor, 1, 0.15, 0.15)

	if db.showTimerText ~= false then
		timerText:SetFont(ResolveFont("timer", "timerText"), ResolveSize("timer", "timerText", 14), ResolveOutline("timer", "timerText"))
		local r, g, b = tr, tg, tb
		if snap.completed then
			if snap.onTime then
				r, g, b = sr, sg, sb
			else
				r, g, b = fr, fg, fb
			end
		end
		timerText:SetTextColor(r, g, b)
		local decimals = db.timerDecimals or 0
		local shownTimer = (snap.completed and decimals > 0) and FormatTimeDecimal(snap.timer, decimals) or FormatTime(snap.timer)
		local sep = (db.timerSpaceSeparator == false) and "/" or " / "
		timerText:SetText(shownTimer .. sep .. FormatTime(limit))
		PositionRelative(timerText, timerBar, db.timerTextAnchor or "LEFT", db.timerTextOffsetX or 4, db.timerTextOffsetY or 0)
		timerText:Show()
	else
		timerText:Hide()
	end

	if db.tick1Enable and limit > 0 then
		local r, g, b = ColorOr(db.tick1Color, 1, 1, 1)
		tick1Tex:SetColorTexture(r, g, b, 1)
		tick1Tex:SetWidth(E:Scale(db.tick1Width or 2))
		tick1Tex:ClearAllPoints()
		tick1Tex:SetPoint("TOP", timerBar, "TOPLEFT", barWidth * 0.8, 0)
		tick1Tex:SetPoint("BOTTOM", timerBar, "BOTTOMLEFT", barWidth * 0.8, 0)
		tick1Tex:Show()
	else
		tick1Tex:Hide()
	end

	if db.tick2Enable and limit > 0 then
		local r, g, b = ColorOr(db.tick2Color, 1, 1, 1)
		tick2Tex:SetColorTexture(r, g, b, 1)
		tick2Tex:SetWidth(E:Scale(db.tick2Width or 2))
		tick2Tex:ClearAllPoints()
		tick2Tex:SetPoint("TOP", timerBar, "TOPLEFT", barWidth * 0.6, 0)
		tick2Tex:SetPoint("BOTTOM", timerBar, "BOTTOMLEFT", barWidth * 0.6, 0)
		tick2Tex:Show()
	else
		tick2Tex:Hide()
	end
end

-- Each chest-upgrade countdown (+1/+2/+3) is its own independently positioned
-- element now (2026-09-08 request: "should be able to place each chest timer
-- individually"), relative to the canvas - no longer confined to a shared
-- row. chestTimerShowLabel controls whether the "+N " prefix is drawn at all
-- (a separate request: "remove the +1/+2/+3... just the info on how many
-- chest it correspond", keeping the timer itself either way).
local CHEST_POSITION_FIELD = {
	{ anchor = "chest1Anchor", x = "chest1OffsetX", y = "chest1OffsetY" },
	{ anchor = "chest2Anchor", x = "chest2OffsetX", y = "chest2OffsetY" },
	{ anchor = "chest3Anchor", x = "chest3OffsetX", y = "chest3OffsetY" },
}
local CHEST_POSITION_DEFAULT = {
	{ anchor = "TOPRIGHT", x = -6, y = -40 },
	{ anchor = "TOPRIGHT", x = -76, y = -40 },
	{ anchor = "TOPRIGHT", x = -146, y = -40 },
}

local function ApplyChestTimers(db, snap)
	local fontPath = ResolveFont("timer", "chestText")
	local outline = ResolveOutline("timer", "chestText")
	local size = ResolveSize("timer", "chestText", 14)
	local tr, tg, tb = ColorOr(db.textColor, 1, 1, 1)
	local sr, sg, sb = ColorOr(db.successColor, 0, 1, 0)
	local fr, fg, fb = ColorOr(db.failColor, 1, 0.15, 0.15)
	local chest = snap.chest or 0
	local limit = snap.timeLimit or 0
	local showLabel = db.chestTimerShowLabel ~= false

	local mode = db.chestTimerDisplay or "all"
	if mode == "none" or limit <= 0 then
		for i = 1, 3 do
			chestTexts[i]:Hide()
		end
		return
	end

	-- The single "relevant" slot is whichever tier boundary you could still
	-- lose: the highest achievable tier's own countdown (falls back to the
	-- 1-chest/deplete boundary once every upgrade is gone).
	local relevantIndex = (chest >= 3 and 3) or (chest >= 2 and 2) or 1
	for i = 1, 3 do
		local show = (mode == "all") or (mode == "relevant" and i == relevantIndex)
		local fs = chestTexts[i]
		if show then
			local threshold = limit * (1 - (i - 1) * 0.2)
			local remaining = threshold - (snap.timer or 0)
			fs:SetFont(fontPath, size, outline)

			local prefix, shown, r, g, b
			if remaining < 0 then
				prefix, shown = "+", -remaining
				r, g, b = fr, fg, fb
			else
				shown = remaining
				if snap.completed then
					prefix = "-"
					r, g, b = sr, sg, sb
				else
					prefix = ""
					r, g, b = tr, tg, tb
				end
			end

			fs:SetTextColor(r, g, b)
			if showLabel then
				fs:SetText(string.format("+%d %s%s", i, prefix, FormatTime(shown)))
			else
				fs:SetText(prefix .. FormatTime(shown))
			end
			local pos, def = CHEST_POSITION_FIELD[i], CHEST_POSITION_DEFAULT[i]
			PositionRelative(fs, mainFrame, db[pos.anchor] or def.anchor, db[pos.x] or def.x, db[pos.y] or def.y)
			fs:Show()
		else
			fs:Hide()
		end
	end
end

-- Boss List container is its own top-level element (positioned independently
-- via db.bossListAnchor/OffsetX/OffsetY, relative to the canvas); individual
-- rows still stack downward from the container's own TOPLEFT, rowSpacing
-- apart - the one remaining place this module stacks children on top of each
-- other (see Layout rework comment at the top of this file). growBossesUp
-- still controls which snapshot boss lands in which row, unchanged.
local function ApplyBosses(db, snap)
	if db.showBosses == false or not snap.bosses or #snap.bosses == 0 then
		bossContainer:Hide()
		for i = 1, MAX_BOSS_ROWS do
			bossRows[i]:Hide()
		end
		return
	end

	local nameFontPath, nameOutline, nameSize = ResolveFont("boss", "bossName"), ResolveOutline("boss", "bossName"), ResolveSize("boss", "bossName", 13)
	local timeFontPath, timeOutline, timeSize = ResolveFont("boss", "bossTime"), ResolveOutline("boss", "bossTime"), ResolveSize("boss", "bossTime", 13)
	local tr, tg, tb = ColorOr(db.textColor, 1, 1, 1)
	local sr, sg, sb = ColorOr(db.successColor, 0, 1, 0)
	local maxLen = db.bossNameMaxLength or 22
	local rowHeight = db.bossRowHeight or 18
	local rowWidth = db.bossWidth or 300
	local spacing = db.rowSpacing or 3
	local nameAnchor = db.bossNameTextAnchor or "LEFT"
	local nameX, nameY = db.bossNameTextOffsetX or 0, db.bossNameTextOffsetY or 0
	local timeAnchor = db.bossTimeTextAnchor or "RIGHT"
	local timeX, timeY = db.bossTimeTextOffsetX or 0, db.bossTimeTextOffsetY or 0

	local n = math.min(#snap.bosses, db.maxBosses or MAX_BOSS_ROWS, MAX_BOSS_ROWS)

	bossContainer:SetSize(rowWidth, math.max(n * rowHeight + math.max(n - 1, 0) * spacing, 1))
	PositionRelative(bossContainer, mainFrame, db.bossListAnchor or "TOPLEFT", db.bossListOffsetX or 0, db.bossListOffsetY or -56)
	bossContainer:Show()

	local y = 0
	for i = 1, MAX_BOSS_ROWS do
		if i <= n then
			local rowIndex = db.growBossesUp and (n - i + 1) or i
			local row = bossRows[rowIndex]
			local boss = snap.bosses[i]
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", bossContainer, "TOPLEFT", 0, -y)
			row:SetSize(rowWidth, rowHeight)
			row.nameText:SetFont(nameFontPath, nameSize, nameOutline)
			row.timeText:SetFont(timeFontPath, timeSize, timeOutline)
			PositionRelative(row.nameText, row, nameAnchor, nameX, nameY)
			PositionRelative(row.timeText, row, timeAnchor, timeX, timeY)
			row.nameText:SetText(TruncateText(boss.name, maxLen))
			if boss.completed then
				row.nameText:SetTextColor(sr, sg, sb)
				row.timeText:SetTextColor(sr, sg, sb)
				row.timeText:SetText(boss.killTime and FormatTime(boss.killTime) or "")
			else
				row.nameText:SetTextColor(tr, tg, tb)
				row.timeText:SetTextColor(tr, tg, tb)
				row.timeText:SetText("")
			end
			row:Show()
			y = y + rowHeight + spacing
		else
			bossRows[i]:Hide()
		end
	end
end

local function ApplyForcesBar(db, snap)
	if db.showForcesBar == false then
		forcesWrap:Hide()
		return
	end

	forcesWrap:SetWidth(db.forcesBarWidth or 300)
	forcesWrap:SetHeight(db.forcesBarHeight or 20)
	PositionRelative(forcesWrap, mainFrame, db.forcesBarAnchor or "BOTTOMLEFT", db.forcesBarOffsetX or 0, db.forcesBarOffsetY or 6)
	forcesWrap:Show()
	forcesBar:SetStatusBarTexture(GetBarTexture("forcesBarTexture"))

	local total = math.max(snap.forcesTotal or 0, 1)
	local current = math.min(math.max(snap.forcesCurrent or 0, 0), total)
	forcesBar:SetMinMaxValues(0, total)
	forcesBar:SetValue(current)

	local pct = snap.forcesPercent or 0
	local bandColor
	if pct >= 100 then
		local r, g, b = ColorOr(db.forcesColorComplete, FORCES_COMPLETE_DEFAULT[1], FORCES_COMPLETE_DEFAULT[2], FORCES_COMPLETE_DEFAULT[3])
		bandColor = { r, g, b }
	else
		local band = math.min(math.max(math.floor(pct / 20) + 1, 1), 5)
		local def = FORCES_BAND_DEFAULT[band]
		local r, g, b = ColorOr(db[FORCES_BAND_FIELD[band]], def[1], def[2], def[3])
		bandColor = { r, g, b }
	end
	forcesBar:SetStatusBarColor(bandColor[1], bandColor[2], bandColor[3], 1)

	local tr, tg, tb = ColorOr(db.textColor, 1, 1, 1)

	-- Percent/Count text positions are relative to the Forces Bar itself. The
	-- Completion Time text visually replaces both when shown, so it reuses
	-- the Percent text's own anchor/offset (and font override) rather than
	-- needing a third pair.
	local percentAnchor = db.forcesPercentTextAnchor or "LEFT"
	local percentX, percentY = db.forcesPercentTextOffsetX or 4, db.forcesPercentTextOffsetY or 0

	local showCompletion = pct >= 100 and db.showForcesCompletionTime ~= false and snap.forcesCompletionTime ~= nil
	if showCompletion then
		completionText:SetFont(ResolveFont("forces", "forcesPercent"), ResolveSize("forces", "forcesPercent", 14), ResolveOutline("forces", "forcesPercent"))
		completionText:SetTextColor(tr, tg, tb)
		completionText:SetText(FormatTime(snap.forcesCompletionTime))
		PositionRelative(completionText, forcesBar, percentAnchor, percentX, percentY)
		completionText:Show()
		percentText:Hide()
		countText:Hide()
	else
		completionText:Hide()

		if db.showForcesPercent ~= false then
			local pctShown = db.forcesPercentRemaining and math.max(100 - pct, 0) or pct
			percentText:SetFont(ResolveFont("forces", "forcesPercent"), ResolveSize("forces", "forcesPercent", 14), ResolveOutline("forces", "forcesPercent"))
			percentText:SetTextColor(tr, tg, tb)
			percentText:SetText(string.format("%.2f%%", pctShown))
			PositionRelative(percentText, forcesBar, percentAnchor, percentX, percentY)
			percentText:Show()
		else
			percentText:Hide()
		end

		if db.showForcesCount ~= false then
			local countVal = db.forcesCountRemaining and math.max(total - current, 0) or current
			countText:SetFont(ResolveFont("forces", "forcesCount"), ResolveSize("forces", "forcesCount", 14), ResolveOutline("forces", "forcesCount"))
			countText:SetTextColor(tr, tg, tb)
			if db.forcesShowTotal == false then
				countText:SetText(tostring(math.floor(countVal + 0.5)))
			else
				countText:SetText(string.format("%d/%d", math.floor(countVal + 0.5), total))
			end
			PositionRelative(countText, forcesBar, db.forcesCountTextAnchor or "RIGHT", db.forcesCountTextOffsetX or -4, db.forcesCountTextOffsetY or 0)
			countText:Show()
		else
			countText:Hide()
		end
	end

	-- Current-Pull Forces (off by default) - see the default's own comment for
	-- the honest scope: a plain delta since the pull began, plus a reference
	-- marker at the pull's starting value. Neither is a forward projection.
	local pullGained = snap.pullStartForces ~= nil and math.max((snap.forcesCurrent or 0) - snap.pullStartForces, 0) or 0
	-- "+0" is noise, not information (2026-09-09 request) - only show once
	-- something has actually died this pull.
	if db.showForcesPullGained and pullGained >= 1 then
		pullGainedText:SetFont(
			ResolveFont("forces", "forcesPullGained"),
			ResolveSize("forces", "forcesPullGained", 14),
			ResolveOutline("forces", "forcesPullGained")
		)
		pullGainedText:SetTextColor(tr, tg, tb)
		pullGainedText:SetText("+" .. tostring(math.floor(pullGained + 0.5)))
		PositionRelative(
			pullGainedText,
			forcesBar,
			db.forcesPullGainedTextAnchor or "CENTER",
			db.forcesPullGainedTextOffsetX or 0,
			db.forcesPullGainedTextOffsetY or 0
		)
		pullGainedText:Show()
	else
		pullGainedText:Hide()
	end

	if db.showForcesPullMarker and snap.pullStartForces ~= nil and total > 0 then
		local frac = math.min(math.max(snap.pullStartForces / total, 0), 1)
		local barWidth = db.forcesBarWidth or 300
		local mc = db.forcesPullMarkerColor
		local mr, mg, mb = ColorOr(mc, 1, 1, 0)
		local ma = (mc and mc.a) or 1
		pullMarkerTex:SetColorTexture(mr, mg, mb, ma)
		pullMarkerTex:SetWidth(E:Scale(db.forcesPullMarkerWidth or 2))
		pullMarkerTex:ClearAllPoints()
		pullMarkerTex:SetPoint("TOP", forcesBar, "TOPLEFT", barWidth * frac, 0)
		pullMarkerTex:SetPoint("BOTTOM", forcesBar, "BOTTOMLEFT", barWidth * frac, 0)
		pullMarkerTex:Show()
	else
		pullMarkerTex:Hide()
	end
end

-- Fixed-size square canvas (see Layout rework comment at the top of this
-- file) - unlike every other element here, mainFrame's own OPTIONAL
-- background is deliberately kept OUT of VT._styledFrames whenever
-- db.showBackground is off, rather than just hidden: VT:RefreshAllStyles()
-- unconditionally re-applies ApplySegmentStyle to every frame still in that
-- registry (e.g. whenever GlobalStyle's border/background settings change
-- elsewhere), which would silently re-show the background the next time that
-- fires. Recomputed fresh on every RenderNow pass, so it self-corrects within
-- one tick regardless of what else touched VT._styledFrames in between.
local function ApplyCanvas(db)
	mainFrame:SetSize(db.canvasSize or 300, db.canvasSize or 300)

	if db.showBackground == false then
		VT._styledFrames[mainFrame] = nil
		mainFrame:SetBackdrop(nil)
	else
		VT:ApplySegmentStyle(mainFrame)
	end
end

local function RenderNow()
	local db = GetDB()
	if not db or not mainFrame then return end

	if not (db.enable and (runActive or db.testMode)) then
		mainFrame:Hide()
		return
	end

	mainFrame:SetScale(db.scale or 1)
	mainFrame:SetFrameStrata(db.frameStrata or "HIGH")
	ApplyCanvas(db)

	local snap = GetSnapshot()

	-- Current-Pull Forces baseline - reset on the rising edge of combat,
	-- polled on this same tick rather than a separate PLAYER_REGEN_DISABLED
	-- registration (see wasInCombat's own comment for why). testMode uses its
	-- own fixed demo baseline (PREVIEW_SNAPSHOT) instead, untouched here.
	if not db.testMode then
		local inCombat = InCombatLockdown()
		if inCombat and not wasInCombat then
			pullStartForces = snap.forcesCurrent
			snap.pullStartForces = pullStartForces -- avoid a one-tick lag on the reset itself
		end
		wasInCombat = inCombat
	end

	ApplyKeyInfoRow(db, snap)
	ApplyTimerBar(db, snap)
	ApplyChestTimers(db, snap)
	ApplyBosses(db, snap)
	ApplyForcesBar(db, snap)

	mainFrame:Show()
end

----------------------------------------------------------------
-- Ticker / active-state management
----------------------------------------------------------------
local function TickerCallback()
	local ok, err = pcall(RenderNow)
	if not ok then VT:DebugPrint("|cffff0000VT MPlusTimer:|r render error: " .. tostring(err)) end
end

local function StartTicker()
	if ticker then return end
	ticker = C_Timer.NewTicker(UPDATE_RATE, TickerCallback)
end

local function StopTicker()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local function UpdateActiveState()
	local db = GetDB()
	if db and db.enable and ((runActive and not runCompleted) or db.testMode) then
		StartTicker()
	else
		StopTicker()
	end
	RenderNow()
end

-- Public: toggle Test Mode from /vtmplustest (Core.lua). Same DB flag and same
-- effect as the options-panel toggle, mirroring BuffReminders' own
-- ToggleBuffRemindersTestMode convention.
function VT.ToggleMPlusTimerTestMode()
	local db = GetDB()
	if not db then return end
	db.testMode = not db.testMode
	UpdateActiveState()
	return db.testMode
end

----------------------------------------------------------------
-- Objective Tracker overlap (2026-09-09 report, with a screenshot showing
-- Blizzard's own tracker and this module's canvas both visible at once,
-- overlapping). Ported technique (not code) from the reference addon
-- MPlusTimer's own EventHandler.lua, at the user's own explicit direction to
-- use its already-proven approach rather than inventing a new one:
-- hooksecurefunc the tracker's OWN "Show" method and re-Hide it immediately
-- whenever our own HUD would be showing the same information. Deliberately
-- NOT SetAlpha(0) (this file's own first instinct, since that's the pattern
-- BlizzardTweaks.lua uses for OTHER objective-tracker-adjacent frames) -
-- MPlusTimer's Hide()-hook technique is what's actually proven safe here, in
-- a real, widely-used addon, for this SPECIFIC frame (ObjectiveTrackerFrame
-- itself - a persistent top-level frame, not a pooled/recycled sub-component
-- like the banner frame CLAUDE.md's own Hide()-lifecycle caution is about).
-- Also checks for "!KalielsTracker" (a popular alternative tracker addon),
-- matching the reference's own compatibility handling.
----------------------------------------------------------------
local objectiveTrackerHooked = false
local function SetupObjectiveTrackerHide()
	if objectiveTrackerHooked then return end
	local frame = (C_AddOns.IsAddOnLoaded("!KalielsTracker") and _G["!KalielsTrackerFrame"]) or _G.ObjectiveTrackerFrame
	if not frame then return end
	objectiveTrackerHooked = true
	hooksecurefunc(frame, "Show", function(self)
		local db = GetDB()
		if db and db.hideObjectiveTracker and db.enable and (runActive or db.testMode) then self:Hide() end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		CreateMainFrame()
		SetupObjectiveTrackerHide()

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("CHALLENGE_MODE_START")
		ef:RegisterEvent("CHALLENGE_MODE_COMPLETED")
		ef:RegisterEvent("CHALLENGE_MODE_RESET")
		ef:RegisterEvent("CHALLENGE_MODE_DEATH_COUNT_UPDATED")
		ef:RegisterEvent("SCENARIO_CRITERIA_UPDATE")
		ef:RegisterEvent("SCENARIO_POI_UPDATE")
		ef:SetScript("OnEvent", function(_, event, ...)
			local ok, err = pcall(function()
				if event == "PLAYER_ENTERING_WORLD" then
					local activeOk, isActive = pcall(C_ChallengeMode.IsChallengeModeActive)
					if activeOk and isActive then
						runActive = true
						CaptureRunStart()
					else
						runActive = false
					end
					UpdateActiveState()
				elseif event == "CHALLENGE_MODE_START" then
					runActive = true
					CaptureRunStart()
					UpdateActiveState()
				elseif event == "CHALLENGE_MODE_COMPLETED" then
					local infoOk, info = pcall(C_ChallengeMode.GetChallengeCompletionInfo)
					if infoOk then completionInfo = info end
					runCompleted = true
					UpdateActiveState()
				elseif event == "CHALLENGE_MODE_RESET" then
					runActive = false
					runCompleted = false
					completionInfo = nil
					UpdateActiveState()
				elseif event == "CHALLENGE_MODE_DEATH_COUNT_UPDATED" or event == "SCENARIO_CRITERIA_UPDATE" or event == "SCENARIO_POI_UPDATE" then
					if runActive then RenderNow() end
				end
			end)
			if not ok then VT:DebugPrint("|cffff0000VT MPlusTimer:|r event error (" .. tostring(event) .. "): " .. tostring(err)) end
		end)

		-- Recover mid-key state if the addon (re)loads while a key is already active.
		local initOk, isActive = pcall(C_ChallengeMode.IsChallengeModeActive)
		if initOk and isActive then
			runActive = true
			CaptureRunStart()
		end
		UpdateActiveState()
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		-- Shared constructors for the "anchor + X offset + Y offset" triplet
		-- every positionable element/text below needs - keeps each one to a
		-- single line instead of three full VT:OptSelect/OptSlider literals.
		local function AnchorOption(label, order, dbField, defaultAnchor)
			return VT:OptSelect(label, nil, order, ANCHOR_POINTS, function()
				local db = GetDB()
				return (db and db[dbField]) or defaultAnchor
			end, function(_, v)
				E.db.ValuTools.mplusTimer[dbField] = v
				RenderNow()
			end, { disabled = isDisabled })
		end
		local function OffsetOption(label, order, dbField, defaultVal)
			return VT:OptSlider(label, nil, order, -300, 300, 1, function()
				local db = GetDB()
				return (db and db[dbField]) or defaultVal
			end, function(_, v)
				E.db.ValuTools.mplusTimer[dbField] = v
				RenderNow()
			end, { disabled = isDisabled })
		end

		-- Shared constructors for the per-text font/outline/size OVERRIDE
		-- triplet (2026-09-08 request - see ResolveFont/ResolveOutline/
		-- ResolveSize's own comment for the inherit-from-section convention:
		-- blank font/outline or a 0 size means "use the section's own value").
		local function FontOverrideOption(label, order, dbField)
			return VT:OptSelect(label, "Blank = use the section font above.", order, function()
				local lsm = E.Libs and E.Libs.LSM
				return lsm and lsm:HashTable("font") or {}
			end, function()
				local db = GetDB()
				return (db and db[dbField]) or ""
			end, function(_, v)
				E.db.ValuTools.mplusTimer[dbField] = v
				RenderNow()
			end, { disabled = isDisabled, dialogControl = "LSM30_Font" })
		end
		local function OutlineOverrideOption(label, order, dbField)
			return VT:OptSelect(
				label,
				"Section Default = use the section outline above.",
				order,
				{ [""] = "Section Default", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" },
				function()
					local db = GetDB()
					return (db and db[dbField]) or ""
				end,
				function(_, v)
					E.db.ValuTools.mplusTimer[dbField] = v
					RenderNow()
				end,
				{ disabled = isDisabled }
			)
		end
		local function SizeOverrideOption(label, order, dbField)
			return VT:OptSlider(label, "0 = use the section size above.", order, 0, 32, 1, function()
				local db = GetDB()
				return (db and db[dbField]) or 0
			end, function(_, v)
				E.db.ValuTools.mplusTimer[dbField] = v
				RenderNow()
			end, { disabled = isDisabled })
		end

		-- ── General ──────────────────────────────────────────────────────
		-- Frame-level settings, shared status colors, quick "apply to every
		-- section" actions (mirrors the reference addon's own AllFonts/
		-- AllOutlines/AllTextures conveniences), and the Key Info row (key
		-- level, dungeon name, affixes, death counter) - bundled here per
		-- the requested tab layout rather than split into its own tab.
		local general = {
			order = 1,
			type = "group",
			name = "General",
			args = {
				header = VT:OptHeader("M+ Timer", 0),
				desc = VT:OptDesc(
					"Live Mythic+ run HUD, ported from MPlusTimer: key level, dungeon, affixes, "
						.. "elapsed/remaining timer with upgrade-chest countdowns, boss kill progress, "
						.. "enemy forces %, and death count. Positioned via a ValuTools mover instead of "
						.. "MPlusTimer's own dragging. No run history / best-time comparison is included.\n",
					1
				),
				enable = VT:OptToggle("Enable", nil, 2, function() return IsEnabled() and true or false end, function(_, v)
					E.db.ValuTools.mplusTimer.enable = v
					UpdateActiveState()
				end),
				testMode = VT:OptToggle(
					"Test Mode",
					"Shows a static preview run so you can position and style the frame without a real key active. Quick toggle: /vtmplustest",
					3,
					function()
						local db = GetDB()
						return db and db.testMode
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.testMode = v
						UpdateActiveState()
					end,
					{ disabled = isDisabled }
				),

				frameHeader = VT:OptHeader("Frame", 10),
				scale = VT:OptSlider("Scale", nil, 11, 0.5, 2, 0.01, function()
					local db = GetDB()
					return (db and db.scale) or 1
				end, function(_, v)
					E.db.ValuTools.mplusTimer.scale = v
					RenderNow()
				end, { disabled = isDisabled }),
				frameStrata = VT:OptSelect("Frame Strata", nil, 12, {
					BACKGROUND = "BACKGROUND",
					LOW = "LOW",
					MEDIUM = "MEDIUM",
					HIGH = "HIGH",
					DIALOG = "DIALOG",
					FULLSCREEN = "FULLSCREEN",
					FULLSCREEN_DIALOG = "FULLSCREEN_DIALOG",
					TOOLTIP = "TOOLTIP",
				}, function()
					local db = GetDB()
					return (db and db.frameStrata) or "HIGH"
				end, function(_, v)
					E.db.ValuTools.mplusTimer.frameStrata = v
					RenderNow()
				end, { disabled = isDisabled }),
				rowSpacing = VT:OptSlider(
					"Row Spacing",
					"Vertical gap between individual Boss rows within the Boss List - every other element "
						.. "positions independently now (see each tab's own Position section), so this is the "
						.. "only place left that still stacks children.",
					13,
					-5,
					15,
					1,
					function()
						local db = GetDB()
						return (db and db.rowSpacing) or 3
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.rowSpacing = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				canvasSize = VT:OptSlider(
					"Canvas Size",
					"Fixed width/height of the square mover frame. Every element position below is relative to this square.",
					14,
					100,
					600,
					1,
					function()
						local db = GetDB()
						return (db and db.canvasSize) or 300
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.canvasSize = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				showBackground = VT:OptToggle(
					"Show Background",
					"Shows a background/border on the canvas square (via ValuTools' shared Global Style). "
						.. "When off, the canvas is fully transparent - just a positioning anchor for its elements.",
					15,
					function()
						local db = GetDB()
						return db and db.showBackground ~= false
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.showBackground = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				hideObjectiveTracker = VT:OptToggle(
					"Hide Blizzard's Objective Tracker",
					"Blizzard's own tracker shows the same key level/timer/boss/forces info this module already "
						.. "renders - left on, the two overlap. Also hides while Test Mode is on, so positioning "
						.. "this canvas doesn't fight the real tracker for space.",
					16,
					function()
						local db = GetDB()
						return db and db.hideObjectiveTracker ~= false
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.hideObjectiveTracker = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),

				colorHeader = VT:OptHeader("Shared Colors", 20),
				colorDesc = VT:OptDesc(
					"Used across every section below (key level/dungeon text, timer completion, chest timers, boss names, death counter).",
					21
				),
				textColor = VT:OptColor("Text Color", nil, 22, function()
					local db = GetDB()
					local c = db and db.textColor
					return (c and c.r) or 1, (c and c.g) or 1, (c and c.b) or 1
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.textColor = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				successColor = VT:OptColor(
					"Success Color",
					"Used for an on-time finish and any chest/upgrade threshold you're still on pace for.",
					23,
					function()
						local db = GetDB()
						local c = db and db.successColor
						return (c and c.r) or 0, (c and c.g) or 1, (c and c.b) or 0
					end,
					function(_, r, g, b)
						E.db.ValuTools.mplusTimer.successColor = { r = r, g = g, b = b }
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				failColor = VT:OptColor("Fail Color", "Used for an over-time finish and any chest/upgrade threshold you've already lost.", 24, function()
					local db = GetDB()
					local c = db and db.failColor
					return (c and c.r) or 1, (c and c.g) or 0.15, (c and c.b) or 0.15
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.failColor = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				deathColor = VT:OptColor("Death Counter Color", nil, 25, function()
					local db = GetDB()
					local c = db and db.deathColor
					return (c and c.r) or 1, (c and c.g) or 1, (c and c.b) or 1
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.deathColor = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),

				applyHeader = VT:OptHeader("Apply To Every Section", 30),
				applyDesc = VT:OptDesc(
					"One-shot actions, matching MPlusTimer's own 'Change All Fonts/Outlines/Textures' shortcuts - pick a value to push it everywhere at once.",
					31
				),
				applyFont = VT:OptSelect("Apply Font Family to All Sections", nil, 32, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function() return "" end, function(_, v)
					local db = GetDB()
					if not db then return end
					db.keyInfoFont, db.timerFont, db.forcesFont, db.bossFont = v, v, v, v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				applyOutline = VT:OptSelect(
					"Apply Font Outline to All Sections",
					nil,
					33,
					{ [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" },
					function() return "" end,
					function(_, v)
						local db = GetDB()
						if not db then return end
						db.keyInfoFontOutline, db.timerFontOutline, db.forcesFontOutline, db.bossFontOutline = v, v, v, v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				applyTexture = VT:OptSelect("Apply Bar Texture to All Bars", nil, 34, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("statusbar") or {}
				end, function() return "" end, function(_, v)
					local db = GetDB()
					if not db then return end
					db.timerBarTexture, db.forcesBarTexture = v, v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Statusbar" }),

				keyInfoHeader = VT:OptHeader("Key Info Row", 40),
				keyInfoWidth = VT:OptSlider(
					"Key Info Width",
					"No longer affects layout - Key Level/Dungeon Name/Affixes/Death Counter each position "
						.. "independently now (see Key Info Positions below). Kept for save-data compatibility.",
					41,
					150,
					600,
					1,
					function()
						local db = GetDB()
						return (db and db.keyInfoWidth) or 300
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.keyInfoWidth = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				keyInfoFont = VT:OptSelect("Font", nil, 42, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function()
					local db = GetDB()
					return (db and db.keyInfoFont) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.keyInfoFont = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				keyInfoFontOutline = VT:OptSelect("Font Outline", nil, 43, { [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" }, function()
					local db = GetDB()
					return (db and db.keyInfoFontOutline) or "OUTLINE"
				end, function(_, v)
					E.db.ValuTools.mplusTimer.keyInfoFontOutline = v
					RenderNow()
				end, { disabled = isDisabled }),
				keyInfoFontSize = VT:OptSlider("Font Size", nil, 44, 8, 32, 1, function()
					local db = GetDB()
					return (db and db.keyInfoFontSize) or 14
				end, function(_, v)
					E.db.ValuTools.mplusTimer.keyInfoFontSize = v
					RenderNow()
				end, { disabled = isDisabled }),

				overridesHeader = VT:OptHeader("Per-Text Overrides", 45),
				overridesDesc = VT:OptDesc(
					"Key Level/Dungeon Name/Death Counter share the font/outline/size above by default - override "
						.. "any one of them individually here without affecting the other two.",
					45.1
				),
				keyLevelFontOverride = FontOverrideOption("Key Level Font", 45.2, "keyLevelFontOverride"),
				keyLevelFontOutlineOverride = OutlineOverrideOption("Key Level Outline", 45.3, "keyLevelFontOutlineOverride"),
				keyLevelFontSizeOverride = SizeOverrideOption("Key Level Size", 45.4, "keyLevelFontSizeOverride"),
				dungeonNameFontOverride = FontOverrideOption("Dungeon Name Font", 45.5, "dungeonNameFontOverride"),
				dungeonNameFontOutlineOverride = OutlineOverrideOption("Dungeon Name Outline", 45.6, "dungeonNameFontOutlineOverride"),
				dungeonNameFontSizeOverride = SizeOverrideOption("Dungeon Name Size", 45.7, "dungeonNameFontSizeOverride"),
				deathCounterFontOverride = FontOverrideOption("Death Counter Font", 45.8, "deathCounterFontOverride"),
				deathCounterFontOutlineOverride = OutlineOverrideOption("Death Counter Outline", 45.9, "deathCounterFontOutlineOverride"),
				deathCounterFontSizeOverride = SizeOverrideOption("Death Counter Size", 45.91, "deathCounterFontSizeOverride"),

				fieldsHeader = VT:OptHeader("Key Info Fields", 50),
				showKeyLevel = VT:OptToggle("Key Level", nil, 51, function()
					local db = GetDB()
					return db and db.showKeyLevel ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showKeyLevel = v
					RenderNow()
				end, { disabled = isDisabled }),
				showDungeonName = VT:OptToggle("Dungeon Name", nil, 52, function()
					local db = GetDB()
					return db and db.showDungeonName ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showDungeonName = v
					RenderNow()
				end, { disabled = isDisabled }),
				dungeonNameMaxLength = VT:OptSlider(
					"Dungeon Name Max Length",
					"Truncate the dungeon name after this many characters.",
					53,
					5,
					30,
					1,
					function()
						local db = GetDB()
						return (db and db.dungeonNameMaxLength) or 14
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.dungeonNameMaxLength = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				showAffixes = VT:OptToggle("Affix Icons", nil, 54, function()
					local db = GetDB()
					return db and db.showAffixes ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showAffixes = v
					RenderNow()
				end, { disabled = isDisabled }),
				showDeathCounter = VT:OptToggle("Death Counter", nil, 55, function()
					local db = GetDB()
					return db and db.showDeathCounter ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showDeathCounter = v
					RenderNow()
				end, { disabled = isDisabled }),
				showDeathIcon = VT:OptToggle("Death Icon", "Shows a skull icon next to the death count.", 56, function()
					local db = GetDB()
					return db and db.showDeathIcon ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showDeathIcon = v
					RenderNow()
				end, { disabled = isDisabled }),
				showDeathTime = VT:OptToggle("Death Time Lost", "Appends the total time lost to deaths, e.g. 'Deaths: 2 (+0:40)'.", 57, function()
					local db = GetDB()
					return db and db.showDeathTime ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showDeathTime = v
					RenderNow()
				end, { disabled = isDisabled }),
				deathTimeSquareBrackets = VT:OptToggle("Square Brackets For Death Time", "Use [+0:40] instead of (+0:40).", 58, function()
					local db = GetDB()
					return db and db.deathTimeSquareBrackets
				end, function(_, v)
					E.db.ValuTools.mplusTimer.deathTimeSquareBrackets = v
					RenderNow()
				end, { disabled = isDisabled }),

				positionsHeader = VT:OptHeader("Key Info Positions", 60),
				positionsDesc = VT:OptDesc("Each Key Info field positions independently - anchor point plus X/Y offset, relative to the canvas square.", 61),
				keyLevelAnchor = AnchorOption("Key Level Anchor", 62, "keyLevelAnchor", "TOPLEFT"),
				keyLevelOffsetX = OffsetOption("Key Level X Offset", 63, "keyLevelOffsetX", 6),
				keyLevelOffsetY = OffsetOption("Key Level Y Offset", 64, "keyLevelOffsetY", -6),
				dungeonNameAnchor = AnchorOption("Dungeon Name Anchor", 65, "dungeonNameAnchor", "TOPLEFT"),
				dungeonNameOffsetX = OffsetOption("Dungeon Name X Offset", 66, "dungeonNameOffsetX", 45),
				dungeonNameOffsetY = OffsetOption("Dungeon Name Y Offset", 67, "dungeonNameOffsetY", -6),
				affixesAnchor = AnchorOption("Affixes Anchor", 68, "affixesAnchor", "TOPLEFT"),
				affixesOffsetX = OffsetOption("Affixes X Offset", 69, "affixesOffsetX", 160),
				affixesOffsetY = OffsetOption("Affixes Y Offset", 70, "affixesOffsetY", -6),
				deathCounterAnchor = AnchorOption("Death Counter Anchor", 71, "deathCounterAnchor", "TOPRIGHT"),
				deathCounterOffsetX = OffsetOption("Death Counter X Offset", 72, "deathCounterOffsetX", -6),
				deathCounterOffsetY = OffsetOption("Death Counter Y Offset", 73, "deathCounterOffsetY", -6),
			},
		}

		-- ── Timer Bar ────────────────────────────────────────────────────
		local timerBarTab = {
			order = 2,
			type = "group",
			name = "Timer Bar",
			args = {
				barHeader = VT:OptHeader("Bar", 0),
				timerBarWidth = VT:OptSlider("Width", nil, 1, 150, 600, 1, function()
					local db = GetDB()
					return (db and db.timerBarWidth) or 300
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerBarWidth = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerBarHeight = VT:OptSlider("Height", nil, 2, 10, 50, 1, function()
					local db = GetDB()
					return (db and db.timerBarHeight) or 24
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerBarHeight = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerBarTexture = VT:OptSelect("Texture", nil, 3, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("statusbar") or {}
				end, function()
					local db = GetDB()
					return (db and db.timerBarTexture) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerBarTexture = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Statusbar" }),

				chestColorHeader = VT:OptHeader("Chest-Tier Bar Color", 10),
				chestColorDesc = VT:OptDesc("Bar fill color for how many upgrade chests you're currently on pace for.", 11),
				chestColorDeplete = VT:OptColor("Deplete Color", "No upgrade chests - over time.", 12, function()
					local db = GetDB()
					return ColorOr(db and db.chestColorDeplete, 0.45, 0.45, 0.47)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.chestColorDeplete = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				chestColorOne = VT:OptColor("+1 Chest Color", nil, 13, function()
					local db = GetDB()
					return ColorOr(db and db.chestColorOne, 0.85, 0.50, 0.10)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.chestColorOne = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				chestColorTwo = VT:OptColor("+2 Chest Color", nil, 14, function()
					local db = GetDB()
					return ColorOr(db and db.chestColorTwo, 0.85, 0.78, 0.10)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.chestColorTwo = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				chestColorThree = VT:OptColor("+3 Chest Color", nil, 15, function()
					local db = GetDB()
					return ColorOr(db and db.chestColorThree, 0.25, 0.80, 0.25)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.chestColorThree = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),

				chestDisplayHeader = VT:OptHeader("Chest Timer Display", 20),
				chestTimerDisplay = VT:OptSelect(
					"Chest Timer Display",
					"Which +1/+2/+3 upgrade countdowns to show.",
					21,
					{ relevant = "Relevant Chest Timer", all = "All Chest Timers", none = "No Chest Timer" },
					function()
						local db = GetDB()
						return (db and db.chestTimerDisplay) or "all"
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.chestTimerDisplay = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				chestTimerShowLabel = VT:OptToggle(
					"Show Chest Number Label",
					"'+1 12:34' when on, just '12:34' when off - the countdown itself is unaffected either way.",
					22,
					function()
						local db = GetDB()
						return db and db.chestTimerShowLabel ~= false
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.chestTimerShowLabel = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				chestTextFontOverride = FontOverrideOption("Chest Timer Font (override)", 23, "chestTextFontOverride"),
				chestTextFontOutlineOverride = OutlineOverrideOption("Chest Timer Outline (override)", 24, "chestTextFontOutlineOverride"),
				chestTextFontSizeOverride = SizeOverrideOption("Chest Timer Size (override)", 25, "chestTextFontSizeOverride"),

				textHeader = VT:OptHeader("Timer Text", 30),
				showTimerText = VT:OptToggle("Show Timer Text", nil, 31, function()
					local db = GetDB()
					return db and db.showTimerText ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showTimerText = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerFont = VT:OptSelect("Font", nil, 32, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function()
					local db = GetDB()
					return (db and db.timerFont) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerFont = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				timerFontOutline = VT:OptSelect("Font Outline", nil, 33, { [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" }, function()
					local db = GetDB()
					return (db and db.timerFontOutline) or "OUTLINE"
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerFontOutline = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerFontSize = VT:OptSlider("Font Size", nil, 34, 8, 32, 1, function()
					local db = GetDB()
					return (db and db.timerFontSize) or 14
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerFontSize = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerSpaceSeparator = VT:OptToggle("Space Around Separator", "'12:34 / 30:00' instead of '12:34/30:00'.", 35, function()
					local db = GetDB()
					return db and db.timerSpaceSeparator ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.timerSpaceSeparator = v
					RenderNow()
				end, { disabled = isDisabled }),
				timerDecimals = VT:OptSlider(
					"Final Time Decimals",
					"Extra decimal precision on the completed run's own time (e.g. 12:34.5).",
					36,
					0,
					3,
					1,
					function()
						local db = GetDB()
						return (db and db.timerDecimals) or 0
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.timerDecimals = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				timerTextFontOverride = FontOverrideOption("Timer Text Font (override)", 37, "timerTextFontOverride"),
				timerTextFontOutlineOverride = OutlineOverrideOption("Timer Text Outline (override)", 38, "timerTextFontOutlineOverride"),
				timerTextFontSizeOverride = SizeOverrideOption("Timer Text Size (override)", 39, "timerTextFontSizeOverride"),

				ticksHeader = VT:OptHeader("Chest Threshold Ticks", 40),
				ticksDesc = VT:OptDesc("Reference lines on the timer bar marking the 2-chest and 3-chest thresholds.", 41),
				tick1Enable = VT:OptToggle("2-Chest Tick", nil, 42, function()
					local db = GetDB()
					return db and db.tick1Enable ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.tick1Enable = v
					RenderNow()
				end, { disabled = isDisabled }),
				tick1Width = VT:OptSlider(
					"2-Chest Tick Width",
					"Pixel-perfect scaled - fine steps let you compensate for your UI scale rounding a whole unit up.",
					43,
					0.1,
					10,
					0.1,
					function()
						local db = GetDB()
						return (db and db.tick1Width) or 2
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.tick1Width = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				tick1Color = VT:OptColor("2-Chest Tick Color", nil, 44, function()
					local db = GetDB()
					return ColorOr(db and db.tick1Color, 1, 1, 1)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.tick1Color = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				tick2Enable = VT:OptToggle("3-Chest Tick", nil, 45, function()
					local db = GetDB()
					return db and db.tick2Enable ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.tick2Enable = v
					RenderNow()
				end, { disabled = isDisabled }),
				tick2Width = VT:OptSlider(
					"3-Chest Tick Width",
					"Pixel-perfect scaled - fine steps let you compensate for your UI scale rounding a whole unit up.",
					46,
					0.1,
					10,
					0.1,
					function()
						local db = GetDB()
						return (db and db.tick2Width) or 2
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.tick2Width = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				tick2Color = VT:OptColor("3-Chest Tick Color", nil, 47, function()
					local db = GetDB()
					return ColorOr(db and db.tick2Color, 1, 1, 1)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.tick2Color = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),

				positionHeader = VT:OptHeader("Timer Bar Position", 50),
				timerBarAnchor = AnchorOption("Timer Bar Anchor", 51, "timerBarAnchor", "TOPLEFT"),
				timerBarOffsetX = OffsetOption("Timer Bar X Offset", 52, "timerBarOffsetX", 0),
				timerBarOffsetY = OffsetOption("Timer Bar Y Offset", 53, "timerBarOffsetY", -28),

				timerTextPosHeader = VT:OptHeader("Timer Text Position", 54),
				timerTextPosDesc = VT:OptDesc("Position of the countdown/remaining-time text, relative to the Timer Bar itself (not the canvas).", 55),
				timerTextAnchor = AnchorOption("Timer Text Anchor", 56, "timerTextAnchor", "LEFT"),
				timerTextOffsetX = OffsetOption("Timer Text X Offset", 57, "timerTextOffsetX", 4),
				timerTextOffsetY = OffsetOption("Timer Text Y Offset", 58, "timerTextOffsetY", 0),

				chestPosHeader = VT:OptHeader("Chest Countdown Positions", 59),
				chestPosDesc = VT:OptDesc(
					"Each +1/+2/+3 countdown positions independently, relative to the canvas - independent of the "
						.. "Timer Bar's own position above and of each other.",
					59.1
				),
				chest1Anchor = AnchorOption("+1 Chest Anchor", 59.2, "chest1Anchor", "TOPRIGHT"),
				chest1OffsetX = OffsetOption("+1 Chest X Offset", 59.3, "chest1OffsetX", -6),
				chest1OffsetY = OffsetOption("+1 Chest Y Offset", 59.4, "chest1OffsetY", -40),
				chest2Anchor = AnchorOption("+2 Chest Anchor", 59.5, "chest2Anchor", "TOPRIGHT"),
				chest2OffsetX = OffsetOption("+2 Chest X Offset", 59.6, "chest2OffsetX", -76),
				chest2OffsetY = OffsetOption("+2 Chest Y Offset", 59.7, "chest2OffsetY", -40),
				chest3Anchor = AnchorOption("+3 Chest Anchor", 59.8, "chest3Anchor", "TOPRIGHT"),
				chest3OffsetX = OffsetOption("+3 Chest X Offset", 59.9, "chest3OffsetX", -146),
				chest3OffsetY = OffsetOption("+3 Chest Y Offset", 59.91, "chest3OffsetY", -40),
			},
		}

		-- ── Forces Bar ───────────────────────────────────────────────────
		local forcesBarTab = {
			order = 3,
			type = "group",
			name = "Forces Bar",
			args = {
				barHeader = VT:OptHeader("Bar", 0),
				showForcesBar = VT:OptToggle("Show Enemy Forces Bar", nil, 1, function()
					local db = GetDB()
					return db and db.showForcesBar ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showForcesBar = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesBarWidth = VT:OptSlider("Width", nil, 2, 150, 600, 1, function()
					local db = GetDB()
					return (db and db.forcesBarWidth) or 300
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesBarWidth = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesBarHeight = VT:OptSlider("Height", nil, 3, 10, 50, 1, function()
					local db = GetDB()
					return (db and db.forcesBarHeight) or 20
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesBarHeight = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesBarTexture = VT:OptSelect("Texture", nil, 4, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("statusbar") or {}
				end, function()
					local db = GetDB()
					return (db and db.forcesBarTexture) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesBarTexture = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Statusbar" }),

				bandHeader = VT:OptHeader("Bar Fill Color By Percent", 10),
				forcesColorBand1 = VT:OptColor("0-20% Color", nil, 11, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorBand1, 0.85, 0.25, 0.25)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorBand1 = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				forcesColorBand2 = VT:OptColor("21-40% Color", nil, 12, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorBand2, 0.90, 0.45, 0.15)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorBand2 = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				forcesColorBand3 = VT:OptColor("41-60% Color", nil, 13, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorBand3, 0.90, 0.65, 0.15)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorBand3 = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				forcesColorBand4 = VT:OptColor("61-80% Color", nil, 14, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorBand4, 0.80, 0.80, 0.20)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorBand4 = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				forcesColorBand5 = VT:OptColor("81-99% Color", nil, 15, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorBand5, 0.35, 0.75, 0.95)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorBand5 = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),
				forcesColorComplete = VT:OptColor("100% Color", nil, 16, function()
					local db = GetDB()
					return ColorOr(db and db.forcesColorComplete, 0.30, 0.85, 0.45)
				end, function(_, r, g, b)
					E.db.ValuTools.mplusTimer.forcesColorComplete = { r = r, g = g, b = b }
					RenderNow()
				end, { disabled = isDisabled }),

				textHeader = VT:OptHeader("Text", 20),
				forcesFont = VT:OptSelect("Font", nil, 21, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function()
					local db = GetDB()
					return (db and db.forcesFont) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesFont = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				forcesFontOutline = VT:OptSelect("Font Outline", nil, 22, { [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" }, function()
					local db = GetDB()
					return (db and db.forcesFontOutline) or "OUTLINE"
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesFontOutline = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesFontSize = VT:OptSlider("Font Size", nil, 23, 8, 32, 1, function()
					local db = GetDB()
					return (db and db.forcesFontSize) or 14
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesFontSize = v
					RenderNow()
				end, { disabled = isDisabled }),
				showForcesPercent = VT:OptToggle("Show Percent", nil, 24, function()
					local db = GetDB()
					return db and db.showForcesPercent ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showForcesPercent = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesPercentRemaining = VT:OptToggle("Percent: Show Remaining", "Show what's left instead of your current progress.", 25, function()
					local db = GetDB()
					return db and db.forcesPercentRemaining
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesPercentRemaining = v
					RenderNow()
				end, { disabled = isDisabled }),
				showForcesCount = VT:OptToggle("Show Count", nil, 26, function()
					local db = GetDB()
					return db and db.showForcesCount ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showForcesCount = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesCountRemaining = VT:OptToggle("Count: Show Remaining", "Show what's left instead of your current progress.", 27, function()
					local db = GetDB()
					return db and db.forcesCountRemaining
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesCountRemaining = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesShowTotal = VT:OptToggle("Count: Show Total", "'62/100' instead of just '62'.", 28, function()
					local db = GetDB()
					return db and db.forcesShowTotal ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesShowTotal = v
					RenderNow()
				end, { disabled = isDisabled }),
				showForcesCompletionTime = VT:OptToggle(
					"Show Completion Time",
					"Once forces reach 100%, replace the percent/count with the run time at which that happened.",
					29,
					function()
						local db = GetDB()
						return db and db.showForcesCompletionTime ~= false
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.showForcesCompletionTime = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				forcesPercentFontOverride = FontOverrideOption("Percent Text Font (override)", 29.1, "forcesPercentFontOverride"),
				forcesPercentFontOutlineOverride = OutlineOverrideOption("Percent Text Outline (override)", 29.2, "forcesPercentFontOutlineOverride"),
				forcesPercentFontSizeOverride = SizeOverrideOption("Percent Text Size (override)", 29.3, "forcesPercentFontSizeOverride"),
				forcesCountFontOverride = FontOverrideOption("Count Text Font (override)", 29.4, "forcesCountFontOverride"),
				forcesCountFontOutlineOverride = OutlineOverrideOption("Count Text Outline (override)", 29.5, "forcesCountFontOutlineOverride"),
				forcesCountFontSizeOverride = SizeOverrideOption("Count Text Size (override)", 29.6, "forcesCountFontSizeOverride"),

				positionHeader = VT:OptHeader("Forces Bar Position", 40),
				forcesBarAnchor = AnchorOption("Forces Bar Anchor", 41, "forcesBarAnchor", "BOTTOMLEFT"),
				forcesBarOffsetX = OffsetOption("Forces Bar X Offset", 42, "forcesBarOffsetX", 0),
				forcesBarOffsetY = OffsetOption("Forces Bar Y Offset", 43, "forcesBarOffsetY", 6),

				textPosHeader = VT:OptHeader("Forces Text Position", 44),
				textPosDesc = VT:OptDesc(
					"Positions are relative to the Forces Bar itself. The Completion Time text (when shown) reuses the Percent text's own position.",
					45
				),
				forcesPercentTextAnchor = AnchorOption("Percent Text Anchor", 46, "forcesPercentTextAnchor", "LEFT"),
				forcesPercentTextOffsetX = OffsetOption("Percent Text X Offset", 47, "forcesPercentTextOffsetX", 4),
				forcesPercentTextOffsetY = OffsetOption("Percent Text Y Offset", 48, "forcesPercentTextOffsetY", 0),
				forcesCountTextAnchor = AnchorOption("Count Text Anchor", 49, "forcesCountTextAnchor", "RIGHT"),
				forcesCountTextOffsetX = OffsetOption("Count Text X Offset", 50, "forcesCountTextOffsetX", -4),
				forcesCountTextOffsetY = OffsetOption("Count Text Y Offset", 51, "forcesCountTextOffsetY", 0),

				pullHeader = VT:OptHeader("Current-Pull Forces", 60),
				pullDesc = VT:OptDesc(
					"How much the forces value has moved since the CURRENT pull began, plus a reference marker at "
						.. "the bar position it started from. This is NOT a forward projection of where forces will "
						.. "end up once the pull is over - that would need per-enemy forces data no addon (including "
						.. "the reference addon this module is ported from) can currently read. Off by default.",
					60.1
				),
				showForcesPullGained = VT:OptToggle("Show Pull Gained Text", "e.g. '+8' - forces gained since this pull started.", 60.2, function()
					local db = GetDB()
					return db and db.showForcesPullGained
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showForcesPullGained = v
					RenderNow()
				end, { disabled = isDisabled }),
				forcesPullGainedFontOverride = FontOverrideOption("Pull Gained Font (override)", 60.3, "forcesPullGainedFontOverride"),
				forcesPullGainedFontOutlineOverride = OutlineOverrideOption("Pull Gained Outline (override)", 60.4, "forcesPullGainedFontOutlineOverride"),
				forcesPullGainedFontSizeOverride = SizeOverrideOption("Pull Gained Size (override)", 60.5, "forcesPullGainedFontSizeOverride"),
				forcesPullGainedTextAnchor = AnchorOption("Pull Gained Text Anchor", 60.6, "forcesPullGainedTextAnchor", "CENTER"),
				forcesPullGainedTextOffsetX = OffsetOption("Pull Gained Text X Offset", 60.7, "forcesPullGainedTextOffsetX", 0),
				forcesPullGainedTextOffsetY = OffsetOption("Pull Gained Text Y Offset", 60.8, "forcesPullGainedTextOffsetY", 0),
				showForcesPullMarker = VT:OptToggle(
					"Show Pull Start Marker",
					"A vertical line on the forces bar at the value it had when this pull started.",
					60.9,
					function()
						local db = GetDB()
						return db and db.showForcesPullMarker
					end,
					function(_, v)
						E.db.ValuTools.mplusTimer.showForcesPullMarker = v
						RenderNow()
					end,
					{ disabled = isDisabled }
				),
				forcesPullMarkerColor = VT:OptColor(
					"Pull Start Marker Color",
					"Alpha lets the line sit subtly on top of the bar rather than fully opaque.",
					60.91,
					function()
						local db = GetDB()
						local c = db and db.forcesPullMarkerColor
						local r, g, b = ColorOr(c, 1, 1, 0)
						return r, g, b, (c and c.a) or 1
					end,
					function(_, r, g, b, a)
						E.db.ValuTools.mplusTimer.forcesPullMarkerColor = { r = r, g = g, b = b, a = a }
						RenderNow()
					end,
					{ disabled = isDisabled, hasAlpha = true }
				),
				forcesPullMarkerWidth = VT:OptSlider("Pull Start Marker Width", nil, 60.92, 0.1, 10, 0.1, function()
					local db = GetDB()
					return (db and db.forcesPullMarkerWidth) or 2
				end, function(_, v)
					E.db.ValuTools.mplusTimer.forcesPullMarkerWidth = v
					RenderNow()
				end, { disabled = isDisabled }),
			},
		}

		-- ── Bosses ───────────────────────────────────────────────────────
		local bosses = {
			order = 4,
			type = "group",
			name = "Bosses",
			args = {
				header = VT:OptHeader("Bosses", 0),
				showBosses = VT:OptToggle("Show Boss List", nil, 1, function()
					local db = GetDB()
					return db and db.showBosses ~= false
				end, function(_, v)
					E.db.ValuTools.mplusTimer.showBosses = v
					RenderNow()
				end, { disabled = isDisabled }),
				maxBosses = VT:OptSlider("Max Boss Rows", nil, 2, 1, MAX_BOSS_ROWS, 1, function()
					local db = GetDB()
					return (db and db.maxBosses) or MAX_BOSS_ROWS
				end, function(_, v)
					E.db.ValuTools.mplusTimer.maxBosses = v
					RenderNow()
				end, { disabled = isDisabled }),
				bossWidth = VT:OptSlider("Row Width", nil, 3, 150, 600, 1, function()
					local db = GetDB()
					return (db and db.bossWidth) or 300
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossWidth = v
					RenderNow()
				end, { disabled = isDisabled }),
				bossRowHeight = VT:OptSlider("Row Height", nil, 4, 10, 40, 1, function()
					local db = GetDB()
					return (db and db.bossRowHeight) or 18
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossRowHeight = v
					RenderNow()
				end, { disabled = isDisabled }),
				growBossesUp = VT:OptToggle("Grow Boss List Upward", "Stack boss rows upward instead of downward.", 5, function()
					local db = GetDB()
					return db and db.growBossesUp
				end, function(_, v)
					E.db.ValuTools.mplusTimer.growBossesUp = v
					RenderNow()
				end, { disabled = isDisabled }),

				textHeader = VT:OptHeader("Text", 10),
				bossFont = VT:OptSelect("Font", nil, 11, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function()
					local db = GetDB()
					return (db and db.bossFont) or ""
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossFont = v
					RenderNow()
				end, { disabled = isDisabled, dialogControl = "LSM30_Font" }),
				bossFontOutline = VT:OptSelect("Font Outline", nil, 12, { [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" }, function()
					local db = GetDB()
					return (db and db.bossFontOutline) or "OUTLINE"
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossFontOutline = v
					RenderNow()
				end, { disabled = isDisabled }),
				bossFontSize = VT:OptSlider("Font Size", nil, 13, 8, 32, 1, function()
					local db = GetDB()
					return (db and db.bossFontSize) or 13
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossFontSize = v
					RenderNow()
				end, { disabled = isDisabled }),
				bossNameMaxLength = VT:OptSlider("Boss Name Max Length", "Truncate each boss name after this many characters.", 14, 5, 40, 1, function()
					local db = GetDB()
					return (db and db.bossNameMaxLength) or 22
				end, function(_, v)
					E.db.ValuTools.mplusTimer.bossNameMaxLength = v
					RenderNow()
				end, { disabled = isDisabled }),
				bossNameFontOverride = FontOverrideOption("Boss Name Font (override)", 15, "bossNameFontOverride"),
				bossNameFontOutlineOverride = OutlineOverrideOption("Boss Name Outline (override)", 16, "bossNameFontOutlineOverride"),
				bossNameFontSizeOverride = SizeOverrideOption("Boss Name Size (override)", 17, "bossNameFontSizeOverride"),
				bossTimeFontOverride = FontOverrideOption("Boss Time Font (override)", 18, "bossTimeFontOverride"),
				bossTimeFontOutlineOverride = OutlineOverrideOption("Boss Time Outline (override)", 18.1, "bossTimeFontOutlineOverride"),
				bossTimeFontSizeOverride = SizeOverrideOption("Boss Time Size (override)", 18.2, "bossTimeFontSizeOverride"),

				positionHeader = VT:OptHeader("Boss List Position", 20),
				positionDesc = VT:OptDesc(
					"The Boss List container is its own element, positioned relative to the canvas. Individual "
						.. "rows stack downward from here, Row Spacing (General tab) apart; Grow Boss List Upward "
						.. "above still controls which boss lands in which row.",
					21
				),
				bossListAnchor = AnchorOption("Boss List Anchor", 22, "bossListAnchor", "TOPLEFT"),
				bossListOffsetX = OffsetOption("Boss List X Offset", 23, "bossListOffsetX", 0),
				bossListOffsetY = OffsetOption("Boss List Y Offset", 24, "bossListOffsetY", -56),

				textPosHeader = VT:OptHeader("Boss Row Text Position", 25),
				textPosDesc = VT:OptDesc("Positions are relative to each boss row itself.", 26),
				bossNameTextAnchor = AnchorOption("Name Text Anchor", 27, "bossNameTextAnchor", "LEFT"),
				bossNameTextOffsetX = OffsetOption("Name Text X Offset", 28, "bossNameTextOffsetX", 0),
				bossNameTextOffsetY = OffsetOption("Name Text Y Offset", 29, "bossNameTextOffsetY", 0),
				bossTimeTextAnchor = AnchorOption("Time Text Anchor", 30, "bossTimeTextAnchor", "RIGHT"),
				bossTimeTextOffsetX = OffsetOption("Time Text X Offset", 31, "bossTimeTextOffsetX", 0),
				bossTimeTextOffsetY = OffsetOption("Time Text Y Offset", 32, "bossTimeTextOffsetY", 0),
			},
		}

		args.mplusTimer = {
			order = 18,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon("M+ Timer", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Map.tga"),
			args = {
				general = general,
				timerBar = timerBarTab,
				forcesBar = forcesBarTab,
				bosses = bosses,
			},
		}
	end,
})
