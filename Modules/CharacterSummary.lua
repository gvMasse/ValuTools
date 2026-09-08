local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- GLOBALS: ElvDB

----------------------------------------------------------------
-- Purpose: an on-demand panel listing every character on the account - gold,
-- equipped item level, current keystone, weekly Great Vault progress, and
-- raids actually locked this week - so alts can be checked without logging
-- into them.
--
-- STORAGE DESIGN (read this before touching the schema):
-- E.db.ValuTools.* is PROFILE-scoped (confirmed via ElvUI's own
-- Game/Shared/General/Initialize.lua) - two characters on DIFFERENT ElvUI
-- profiles have independent, invisible-to-each-other E.db tables. A
-- cross-character snapshot stored there would silently fail to show other
-- characters unless every character happens to share one profile.
-- E.global is also not safe: ElvUI deep-copies ElvDB.global into a
-- disconnected E.global table at login (Initialize.lua's E:CopyTable) -
-- writes to E.global afterward are not proven to propagate back to the real
-- SavedVariables table.
--
-- FIX (mirrors ElvUI's own Gold.lua datatext, which solves this identical
-- problem the same way): bypass E.db/E.global entirely for the
-- cross-character data and read/write directly on the raw ElvDB table -
-- `ElvDB.gold[E.myrealm][E.myname] = GetMoney()` is Gold.lua's own pattern.
-- ElvDB.gold/.class/.faction/.serverID are all top-level keys ElvUI itself
-- already bolts onto ElvDB outside AceDB's reserved schema
-- (.profiles/.profileKeys/.global) - proven-safe precedent for adding our
-- own sibling key, ElvDB.VT_CharacterSummary, keyed by "Name - Realm"
-- (matching SavedInstances' own toon-key convention).
--
-- Settings (enable toggle, column visibility, panel state) stay in the
-- normal profile-scoped P.ValuTools.characterSummary / E.db.ValuTools.characterSummary,
-- same as every other module - only the cross-character SNAPSHOT data lives
-- on ElvDB directly.
----------------------------------------------------------------

----------------------------------------------------------------
-- Second pass (same night): the grid is now transposed - characters run
-- left-to-right across the top as column headers, categories run
-- top-to-bottom down the left as row labels (previously the other way
-- around). Vault and Raids cells now carry a hover tooltip with the full
-- per-slot/per-boss breakdown; Raids renders one line per locked raid
-- instead of one comma-joined string. See GetRaidLockouts' own comment for
-- why the per-boss breakdown turned out to be fully buildable after all.
----------------------------------------------------------------

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.characterSummary = {
	enable = true,
	showCurrentWeekOnly = true,
	columns = {
		gold = true,
		itemLevel = true,
		keystone = true,
		vault = true,
		weeklyRaids = true,
	},
	-- Panel text - independent of GlobalStyle.lua's shared VT font, matching
	-- this addon's own established per-module font-option pattern (see
	-- ReleaseGuard.lua's font/fontSize/fontOutline).
	font = nil, -- nil = ElvUI's own default font
	fontSize = 12,
	fontOutline = "", -- "" | "OUTLINE" | "THICKOUTLINE"
	showTitle = true,
	charGap = 12, -- horizontal gap between character columns
	rowGap = 0, -- vertical gap between category rows
}

----------------------------------------------------------------
-- Forward declarations (assigned later; declared first so closures below
-- close over these upvalues instead of accidentally reading them as globals)
----------------------------------------------------------------
local panelFrame
local RefreshPanel
local RefreshPanelIfShown

local function GetDB() return E.db.ValuTools and E.db.ValuTools.characterSummary end

local function IsEnabled()
	local db = GetDB()
	return not db or db.enable ~= false
end

----------------------------------------------------------------
-- ElvDB schema helpers
----------------------------------------------------------------
local function GetSummaryDB()
	ElvDB.VT_CharacterSummary = ElvDB.VT_CharacterSummary or {}
	return ElvDB.VT_CharacterSummary
end

local function MyToonKey() return E.myname .. " - " .. E.myrealm end

local function GetOrCreateMyEntry()
	local db = GetSummaryDB()
	local key = MyToonKey()
	local entry = db[key]
	if not entry then
		entry = {}
		db[key] = entry
	end
	entry.realm = E.myrealm
	local _, classFile = UnitClass("player")
	entry.classFile = classFile
	return entry
end

-- The weekly-reset boundary currently in effect, as an absolute timestamp.
-- Stable across every character regardless of when each one logs in during
-- the week (GetSecondsUntilWeeklyReset() is always relative to "now", so
-- now + secondsUntil - one week lands on the same instant every time it's
-- computed this week).
local WEEK_SECONDS = 7 * 24 * 60 * 60

local function GetCurrentWeekStart()
	if not (C_DateAndTime and C_DateAndTime.GetSecondsUntilWeeklyReset) then return nil end
	local ok, secondsUntil = pcall(C_DateAndTime.GetSecondsUntilWeeklyReset)
	if not ok or type(secondsUntil) ~= "number" then return nil end
	return time() + secondsUntil - WEEK_SECONDS
end

-- 300s tolerance for clock/rounding drift between the moment this was written
-- and the moment it's displayed - not a meaningful staleness gap either way.
local function IsEntryCurrentWeek(entry)
	local db = GetDB()
	if db and db.showCurrentWeekOnly == false then return true end
	local currentWeekStart = GetCurrentWeekStart()
	if not currentWeekStart or not entry.weekStart then return true end -- can't tell: don't hide data
	return entry.weekStart >= (currentWeekStart - 300)
end

local function StampEntry(entry)
	entry.lastSeen = time()
	entry.weekStart = GetCurrentWeekStart()
end

----------------------------------------------------------------
-- Data gathering (all self-only, non-combat, persistent meta-progression
-- data - none of it falls into any WoW 12.x secret-value category CLAUDE.md
-- documents, but every read is still pcall-guarded per this addon's own
-- standing discipline).
----------------------------------------------------------------

-- Mirrors AddonTweaks.lua's own GetRealOwnedKeystone() - the established,
-- already-proven-safe usage of these two getters (no issecretvalue guard
-- needed; ValuTools' own WindTools keystone-spam fix already compares their
-- results with plain == against a live client).
local function GetOwnedKeystone()
	local mapID = C_MythicPlus and C_MythicPlus.GetOwnedKeystoneChallengeMapID and C_MythicPlus.GetOwnedKeystoneChallengeMapID()
	local level = C_MythicPlus and C_MythicPlus.GetOwnedKeystoneLevel and C_MythicPlus.GetOwnedKeystoneLevel()
	if mapID and mapID > 0 and level and level > 0 then return mapID, level end
	return nil, nil
end

-- VERIFIED (not a guess): C_ChallengeMode.GetMapUIInfo(mapChallengeModeID)'s
-- first return is documented as `name` (Blizzard's own generated API docs,
-- Blizzard_APIDocumentationGenerated/ChallengeModeInfoDocumentation.lua,
-- mirrored at Ketho/vscode-wow-api and fetched via `gh api`) - a full dungeon
-- name (e.g. "King's Rest"), not an abbreviation. `mapID` here is a
-- challengeMapID (from GetOwnedKeystoneChallengeMapID, itself documented as
-- returning a `challengeMapID`), matching what GetMapUIInfo expects - the two
-- IDs are the same ID space, confirmed via both functions' own doc naming.
-- Blizzard's own ChallengesUI (ChallengesDungeonIconMixin:OnEnter etc., real
-- FrameXML source) calls GetMapUIInfo(mapID) directly the same way, with no
-- priming/async call needed first. FormatKeystone below already does
-- `format("%s +%d", ks.name or ..., level)`, which is exactly the
-- "King's Rest +11" format requested - this was already correct.
local function GetKeystoneName(mapID)
	if not (C_ChallengeMode and C_ChallengeMode.GetMapUIInfo) then return nil end
	local ok, name = pcall(C_ChallengeMode.GetMapUIInfo, mapID)
	if ok and type(name) == "string" and name ~= "" then return name end
	return nil
end

local function EnumVaultType(name)
	local t = Enum and Enum.WeeklyRewardChestThresholdType
	return t and t[name]
end

-- Each C_WeeklyRewards.GetActivities() entry shares one running progress
-- count but a different .threshold per reward tier (e.g. 1/4/8 dungeon runs).
-- The entry with the highest threshold is the "final slot" and gives the
-- most informative X/Y summary; the highest .level among COMPLETED tiers is
-- the best reward currently banked for this track. `entries` (added for the
-- hover tooltip) keeps every tier's own progress/threshold pair, sorted
-- ascending by threshold, so the tooltip can show whether EACH reward slot -
-- not just the highest - is actually capped.
local function GetVaultTrack(thresholdType)
	if not (C_WeeklyRewards and C_WeeklyRewards.GetActivities and thresholdType) then return nil end
	local ok, activities = pcall(C_WeeklyRewards.GetActivities, thresholdType)
	if not ok or type(activities) ~= "table" or #activities == 0 then return nil end

	local best, completedLevel
	local entries = {}
	for _, info in ipairs(activities) do
		if type(info) == "table" and info.threshold then
			entries[#entries + 1] = { progress = info.progress or 0, threshold = info.threshold, level = info.level }
			if not best or info.threshold > best.threshold then best = info end
			if info.progress and info.progress >= info.threshold and info.level then
				if not completedLevel or info.level > completedLevel then completedLevel = info.level end
			end
		end
	end
	if not best then return nil end

	table.sort(entries, function(a, b) return a.threshold < b.threshold end)
	return { progress = best.progress or 0, threshold = best.threshold or 0, level = completedLevel, entries = entries }
end

local function GetVaultRewardWaiting()
	if not (C_WeeklyRewards and C_WeeklyRewards.HasAvailableRewards and C_WeeklyRewards.CanClaimRewards) then return false end
	local ok, waiting = pcall(function() return C_WeeklyRewards.HasAvailableRewards() and C_WeeklyRewards.CanClaimRewards() end)
	return ok and waiting or false
end

local function GetVaultSnapshot()
	return {
		dungeons = GetVaultTrack(EnumVaultType("Activities")),
		raid = GetVaultTrack(EnumVaultType("Raid")),
		world = GetVaultTrack(EnumVaultType("World")),
		rewardWaiting = GetVaultRewardWaiting(),
	}
end

-- Per-boss kill list for one saved raid lockout.
--
-- CHECKED (not assumed): GetSavedInstanceEncounterInfo(instanceIndex,
-- encounterIndex) IS a real, long-standing Blizzard API returning
-- (bossName, fileDataID, isKilled, unknown4) - confirmed via Blizzard's own
-- generated API docs (Blizzard_APIDocumentationGenerated, mirrored at
-- Ketho/vscode-wow-api's Wiki.lua/ChallengeModeInfoDocumentation-style
-- annotation files, fetched via `gh api`) AND via a real, currently-published
-- third-party addon (husandro/WoWTools, Plus/Friends/Blizzard_RaidFrame.lua)
-- that hooks Blizzard's own RaidInfoFrame_InitButton and calls
-- `select(3, GetSavedInstanceEncounterInfo(index, j))` to draw the exact
-- green/red-per-boss checklist the built-in Raid Info panel shows. This means
-- the per-boss breakdown is fully buildable from real Blizzard data with no
-- hand-maintained Encounter-Journal boss-ID table - the "out of scope" note
-- this function used to carry (see git history) no longer applies.
local function GetBossKillList(instanceIndex, numEncounters)
	local bosses = {}
	if not (numEncounters and numEncounters > 0 and GetSavedInstanceEncounterInfo) then return bosses end
	for encounterIndex = 1, numEncounters do
		local ok, bossName, _, isKilled = pcall(GetSavedInstanceEncounterInfo, instanceIndex, encounterIndex)
		if ok and bossName then bosses[#bosses + 1] = { name = bossName, killed = isKilled == true } end
	end
	return bosses
end

-- Only raids the character is ACTUALLY locked to right now - never a
-- hardcoded always-shown list, so a raid nobody ran this week structurally
-- can't appear. Mythic+ dungeons don't use this lockout system at all in
-- modern retail, so this is raids (and any legacy locking 5-mans) only.
--
-- GetSavedInstanceInfo() also exposes numEncounters (11th return) and
-- encounterProgress (12th return) - confirmed via the same Blizzard doc
-- source above, and via the same WoWTools reference reading them the exact
-- same way (`_, _, _, _, locked, extended, _, _, _, _, numEncounters,
-- encounterProgress = GetSavedInstanceInfo(index)`) - so the X/Y boss count
-- doesn't need the per-boss list at all; only the boss NAMES/kill state
-- (for the hover tooltip) need GetBossKillList above.
local function GetRaidLockouts()
	local result = {}
	if not (GetNumSavedInstances and GetSavedInstanceInfo) then return result end
	local okNum, numSaved = pcall(GetNumSavedInstances)
	if not okNum or type(numSaved) ~= "number" then return result end

	for i = 1, numSaved do
		local ok, name, _, _, _, locked, extended, _, isRaid, _, diffName, numEncounters, encounterProgress = pcall(GetSavedInstanceInfo, i)
		if ok and name and isRaid and (locked or extended) then
			result[#result + 1] = {
				name = name,
				diffName = diffName,
				numEncounters = numEncounters,
				encounterProgress = encounterProgress,
				bosses = GetBossKillList(i, numEncounters),
			}
		end
	end

	table.sort(result, function(a, b) return a.name < b.name end)
	return result
end

----------------------------------------------------------------
-- Write functions - each updates its own field(s) plus lastSeen/weekStart.
-- A full snapshot (all five) always runs once per login via update(), so
-- weekStart reliably reflects "the state of this data as of the last full
-- scan" even between the lighter, event-driven partial writes below.
----------------------------------------------------------------
local function WriteGold()
	if not IsEnabled() then return end
	local entry = GetOrCreateMyEntry()
	entry.money = GetMoney()
	StampEntry(entry)
	RefreshPanelIfShown()
end

local function WriteItemLevel()
	if not IsEnabled() then return end
	-- GetAverageItemLevel() can return 0 during logout/loading screens - only
	-- store a real reading.
	local _, ILe = GetAverageItemLevel()
	if not (ILe and ILe > 0) then return end
	local entry = GetOrCreateMyEntry()
	entry.ilvlEquipped = ILe
	StampEntry(entry)
	RefreshPanelIfShown()
end

local function WriteKeystone()
	if not IsEnabled() then return end
	local entry = GetOrCreateMyEntry()
	local mapID, level = GetOwnedKeystone()
	if mapID and level then
		entry.keystone = { mapID = mapID, level = level, name = GetKeystoneName(mapID) }
	else
		entry.keystone = nil
	end
	StampEntry(entry)
	RefreshPanelIfShown()
end

local function WriteVault()
	if not IsEnabled() then return end
	local entry = GetOrCreateMyEntry()
	entry.vault = GetVaultSnapshot()
	StampEntry(entry)
	RefreshPanelIfShown()
end

local function WriteRaidLockouts()
	if not IsEnabled() then return end
	local entry = GetOrCreateMyEntry()
	entry.raidsThisWeek = GetRaidLockouts()
	StampEntry(entry)
	RefreshPanelIfShown()
end

local function WriteFullSnapshot()
	WriteGold()
	WriteItemLevel()
	WriteKeystone()
	WriteVault()
	WriteRaidLockouts()
end

----------------------------------------------------------------
-- Debounce helper - coalesces a burst of events (bag updates, weekly reward
-- refreshes, etc.) into a single write instead of spamming ElvDB. Cancelling
-- and rescheduling on every call also gives PLAYER_EQUIPMENT_CHANGED a plain
-- "wait until gear stops changing" debounce for free.
----------------------------------------------------------------
local pendingTimers = {}

local function ScheduleDebounced(key, delay, fn)
	local existing = pendingTimers[key]
	if existing then existing:Cancel() end
	pendingTimers[key] = C_Timer.NewTimer(delay, function()
		pendingTimers[key] = nil
		local ok, err = pcall(fn)
		if not ok then VT:DebugPrint("|cffff0000VT CharacterSummary:|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Panel UI - on-demand window (not a mover-based HUD element), matching the
-- "a simple panel that I can open" requirement.
--
-- Grid orientation: characters run left-to-right as column headers across the
-- top; categories (Gold/Ilvl/Keystone/Vault/Raids) run top-to-bottom as row
-- labels down the left. A "category row" spans the full content width and
-- holds one cell per character; a cell is 1+ stacked "lines" (always exactly
-- 1 for every category except Raids, which is 0..N - one per raid the
-- character is locked to this week). Category row height is
-- (max lines needed by any character in that category) * ROW_HEIGHT.
----------------------------------------------------------------
local PADDING = 12
local TITLE_HEIGHT = 22
local CHARHEADER_HEIGHT = 18
local ROW_HEIGHT = 20
local CATEGORY_LABEL_WIDTH = 150
local CHAR_COLUMN_WIDTH = 230

local CATEGORY_DEFS = {
	{ key = "gold", label = "Gold" },
	{ key = "itemLevel", label = "Ilvl" },
	{ key = "keystone", label = "Keystone" },
	{ key = "vault", label = "Vault" },
	{ key = "weeklyRaids", label = "Raids This Week" },
}

----------------------------------------------------------------
-- Panel font - independent of GlobalStyle.lua's shared VT font (matches this
-- addon's own established per-module font-option pattern - see
-- ReleaseGuard.lua's ApplyHoldTextFont and FriendlyNameplates.lua's
-- fontStyle option) rather than VT:ApplyFontStyle/VT:GetFont, so the whole
-- panel can be sized/fonted on its own without affecting (or being affected
-- by) every other VT frame's font. Applied fresh on every RefreshPanel call
-- (not just at widget creation) so a font/size/outline option change is
-- reflected immediately on next refresh with no separate style-refresh
-- plumbing needed.
----------------------------------------------------------------
local function GetPanelFontSize()
	local db = GetDB()
	return (db and db.fontSize) or 12
end

local function ApplyPanelFont(fontString, sizeOverride)
	if not fontString then return end
	local db = GetDB()
	local lsm = E.Libs and E.Libs.LSM
	local path = (db and db.font and db.font ~= "" and lsm and lsm:Fetch("font", db.font)) or E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local size = sizeOverride or GetPanelFontSize()
	local outline = (db and db.fontOutline) or ""
	fontString:SetFont(path, size, outline)
end

-- Abbreviated ("150k" not "150000g") - none of ElvUI's own FormatMoney styles
-- do this (SMART/FULL spell out every digit, SHORT only abbreviates below
-- 1 gold). AbbreviateNumbers is the same Blizzard function used throughout
-- the default UI for exactly this (currency, XP bars, etc.).
local function FormatGold(entry)
	if not entry.money then return "—" end
	return AbbreviateNumbers(floor(entry.money / 10000)) .. "g"
end

local function FormatItemLevel(entry)
	if not entry.ilvlEquipped then return "—" end
	return format("%.1f", entry.ilvlEquipped)
end

-- Initials of every word ("The Blinding Vale" -> "TBV") - more abbreviated
-- than the full dungeon name, per request ("TBV 11" instead of "The Blinding
-- Vale +11").
local function AbbreviateDungeonName(name)
	if not name or name == "" then return name end
	local initials = {}
	for word in name:gmatch("%S+") do
		local first = word:sub(1, 1):upper()
		if first:match("%a") then initials[#initials + 1] = first end
	end
	return #initials > 0 and table.concat(initials) or name
end

local function FormatKeystone(entry)
	local ks = entry.keystone
	if not ks then return "—" end
	local name = ks.name or ("Map " .. tostring(ks.mapID))
	return format("%s %d", AbbreviateDungeonName(name), ks.level or 0)
end

local function FormatVault(entry, isStale)
	if isStale then return "—" end
	local vault = entry.vault
	if not vault then return "—" end

	local parts = {}
	local function AddPart(label, track)
		if track and track.threshold and track.threshold > 0 then parts[#parts + 1] = format("%s %d/%d", label, track.progress or 0, track.threshold) end
	end
	AddPart("D", vault.dungeons)
	AddPart("R", vault.raid)
	AddPart("W", vault.world)
	if #parts == 0 then return "—" end

	local text = table.concat(parts, "  ")
	if vault.rewardWaiting then text = "|cff00ff00" .. text .. " !|r" end
	return text
end

local DIFFICULTY_LETTER = {
	["Mythic"] = "M",
	["Heroic"] = "H",
	["Normal"] = "N",
	["Looking For Raid"] = "LFR",
	["Raid Finder"] = "LFR",
}

-- Falls back to the full difficulty name for anything not in the table above,
-- rather than guessing an abbreviation - safer than mislabeling a difficulty.
local function AbbreviateDifficulty(diffName)
	if not diffName then return nil end
	return DIFFICULTY_LETTER[diffName] or diffName
end

local function FormatRaidLine(raid)
	local diff = AbbreviateDifficulty(raid.diffName)
	if raid.numEncounters and raid.numEncounters > 0 then
		local killed = raid.encounterProgress or 0
		if diff then return format("%s %d/%d (%s)", raid.name, killed, raid.numEncounters, diff) end
		return format("%s %d/%d", raid.name, killed, raid.numEncounters)
	end
	if diff then return format("%s (%s)", raid.name, diff) end
	return raid.name
end

-- Vault hover tooltip: the compact cell text only ever shows the single
-- "final slot" progress/threshold per track (GetVaultTrack's `best`) - this
-- shows EVERY reward slot's own progress/threshold so a lower, not-yet-capped
-- tier (e.g. still 8/11 while slots 1-2 already read 11/11) is visible too.
local VAULT_TRACK_ORDER = {
	{ key = "dungeons", label = "Dungeons" },
	{ key = "raid", label = "Raid" },
	{ key = "world", label = "World" },
}

local function AddVaultTrackTooltipLines(tt, label, track)
	if not track or not track.entries or #track.entries == 0 then return end
	tt:AddLine(label, 1, 0.82, 0)
	for i, tier in ipairs(track.entries) do
		local capped = tier.progress and tier.threshold and tier.threshold > 0 and tier.progress >= tier.threshold
		local r, g, b = 1, 1, 1
		if capped then
			r, g, b = 0.2, 1, 0.2
		end
		tt:AddDoubleLine(format("  Slot %d", i), format("%d/%d", tier.progress or 0, tier.threshold or 0), 1, 1, 1, r, g, b)
	end
end

local function BuildVaultTooltip(entry)
	return function(tt)
		tt:AddLine("Great Vault Progress")
		local vault = entry.vault
		if not vault then return end
		for _, track in ipairs(VAULT_TRACK_ORDER) do
			AddVaultTrackTooltipLines(tt, track.label, vault[track.key])
		end
		if vault.rewardWaiting then
			tt:AddLine(" ")
			tt:AddLine("A reward is ready to claim!", 0.2, 1, 0.2)
		end
	end
end

-- Raid hover tooltip: every boss in the raid, green if killed this lockout,
-- red if not - falls back to a plain note if GetBossKillList came back empty
-- (e.g. numEncounters wasn't available at write time) rather than showing a
-- misleadingly empty list.
local function BuildRaidTooltip(raid)
	return function(tt)
		local diff = AbbreviateDifficulty(raid.diffName)
		tt:AddLine(diff and format("%s (%s)", raid.name, diff) or raid.name)
		if raid.numEncounters and raid.numEncounters > 0 then
			tt:AddLine(format("%d/%d bosses defeated", raid.encounterProgress or 0, raid.numEncounters), 0.9, 0.9, 0.9)
		end
		if raid.bosses and #raid.bosses > 0 then
			tt:AddLine(" ")
			for _, boss in ipairs(raid.bosses) do
				if boss.killed then
					tt:AddLine(boss.name, 0.2, 1, 0.2)
				else
					tt:AddLine(boss.name, 1, 0.2, 0.2)
				end
			end
		else
			tt:AddLine(" ")
			tt:AddLine("No per-boss data available.", 0.7, 0.7, 0.7)
		end
	end
end

-- Category builders - each returns an array of { text = string, tooltip =
-- fn(GameTooltip)|nil } lines for one character's cell in that category.
-- Every category except Raids always returns exactly 1 line; Raids returns
-- one line per locked raid (or a single "—" line when there are none).
local function BuildGoldLines(entry) return { { text = FormatGold(entry) } } end
local function BuildItemLevelLines(entry) return { { text = FormatItemLevel(entry) } } end
local function BuildKeystoneLines(entry) return { { text = FormatKeystone(entry) } } end

local function BuildVaultLines(entry, isStale)
	local text = FormatVault(entry, isStale)
	if text == "—" then return { { text = text } } end
	return { { text = text, tooltip = BuildVaultTooltip(entry) } }
end

local function BuildWeeklyRaidsLines(entry, isStale)
	if isStale then return { { text = "—" } } end
	local raids = entry.raidsThisWeek
	if not raids or #raids == 0 then return { { text = "—" } } end
	local lines = {}
	for _, raid in ipairs(raids) do
		lines[#lines + 1] = { text = FormatRaidLine(raid), tooltip = BuildRaidTooltip(raid) }
	end
	return lines
end

local CATEGORY_BUILDERS = {
	gold = BuildGoldLines,
	itemLevel = BuildItemLevelLines,
	keystone = BuildKeystoneLines,
	vault = BuildVaultLines,
	weeklyRaids = BuildWeeklyRaidsLines,
}

local function BuildVisibleCategories()
	local db = GetDB()
	local cats = {}
	for _, def in ipairs(CATEGORY_DEFS) do
		if not db or not db.columns or db.columns[def.key] ~= false then cats[#cats + 1] = def end
	end
	return cats
end

local function BuildSortedKeys(summaryDB)
	local keys = {}
	for key in pairs(summaryDB) do
		keys[#keys + 1] = key
	end
	local myKey = MyToonKey()
	table.sort(keys, function(a, b)
		if a == myKey then return true end
		if b == myKey then return false end
		return a < b
	end)
	return keys
end

-- charHeaderPool[i]       -> FontString, one per character column (positional -
--                            the character SET only grows, mirrors the old
--                            per-character rowPool's own positional pooling).
-- categoryRowPool[def.key] -> row Frame, one per category (categories are a
--                            small, stable key set, so pooled by key instead
--                            of position - toggling a column's visibility
--                            on/off doesn't require re-creating its row).
local charHeaderPool = {}
local categoryRowPool = {}

local function CreateCharHeaderText(parent)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs:SetJustifyH("LEFT")
	return fs
end

local function CreateCategoryRow()
	local row = CreateFrame("Frame", nil, panelFrame.content)

	row.labelText = row:CreateFontString(nil, "OVERLAY")
	row.labelText:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
	row.labelText:SetJustifyH("LEFT")

	row.cellPool = {} -- row.cellPool[characterIndex] = array of line widgets
	return row
end

-- A "line" is an interactive Frame (FontStrings can't take mouse scripts) -
-- one per raid lockout for the Raids category, exactly one for every other
-- category - so each can carry its own independent hover tooltip.
local function GetOrCreateCellLine(row, charIndex, lineIndex)
	local charPool = row.cellPool[charIndex]
	if not charPool then
		charPool = {}
		row.cellPool[charIndex] = charPool
	end

	local widget = charPool[lineIndex]
	if not widget then
		widget = CreateFrame("Frame", nil, row)
		widget:SetHeight(ROW_HEIGHT)
		widget:EnableMouse(true)

		widget.text = widget:CreateFontString(nil, "OVERLAY")
		widget.text:SetPoint("TOPLEFT", widget, "TOPLEFT", 0, 0)
		widget.text:SetJustifyH("LEFT")

		widget:SetScript("OnEnter", function(self)
			if not self.tooltipFn then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			self.tooltipFn(GameTooltip)
			GameTooltip:Show()
		end)
		widget:SetScript("OnLeave", function() GameTooltip:Hide() end)

		charPool[lineIndex] = widget
	end
	return widget
end

local function CreatePanel()
	if panelFrame then return panelFrame end

	local f = CreateFrame("Frame", "VT_CharacterSummaryFrame", E.UIParent, "BackdropTemplate")
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetSize(400, 200)
	f:SetPoint("CENTER")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:Hide()
	VT:ApplySegmentStyle(f)

	local title = f:CreateFontString(nil, "OVERLAY")
	title:SetPoint("TOPLEFT", f, "TOPLEFT", PADDING, -PADDING)
	-- SetFont before SetText - a FontString throws "Font not set" if SetText is
	-- called before any font has ever been applied to it. RefreshPanel below
	-- re-applies this on every refresh (font/size/outline option changes), but
	-- CreatePanel itself only ever runs once (from init()), so it needs its own
	-- first application here rather than relying on RefreshPanel running first.
	ApplyPanelFont(title, GetPanelFontSize() + 2)
	title:SetText("Character Summary")
	f.title = title

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)

	-- Character name headers, running left-to-right across the top.
	local charHeader = CreateFrame("Frame", nil, f)
	charHeader:SetPoint("TOPLEFT", f, "TOPLEFT", PADDING + CATEGORY_LABEL_WIDTH + PADDING, -(PADDING + TITLE_HEIGHT))
	charHeader:SetSize(1, CHARHEADER_HEIGHT)
	f.charHeader = charHeader

	-- Category rows (label + every character's cell for that category) grow
	-- top-to-bottom down the left, below the character header row.
	local content = CreateFrame("Frame", nil, f)
	content:SetPoint("TOPLEFT", f, "TOPLEFT", PADDING, -(PADDING + TITLE_HEIGHT + CHARHEADER_HEIGHT + 4))
	content:SetSize(1, 1)
	f.content = content

	local emptyText = f:CreateFontString(nil, "OVERLAY")
	emptyText:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
	ApplyPanelFont(emptyText) -- see the title's own comment above for why this must come before SetText
	emptyText:SetText("No character data yet - it's written a few seconds after you log in.")
	emptyText:Hide()
	f.emptyText = emptyText

	panelFrame = f
	return f
end

RefreshPanel = function()
	if not panelFrame then return end

	local db = GetDB()
	local summaryDB = GetSummaryDB()
	local keys = BuildSortedKeys(summaryDB)
	local visibleCategories = BuildVisibleCategories()
	local myKey = MyToonKey()

	-- Title is optional (2026-09-08 request) - when hidden, the space it took
	-- collapses too rather than leaving a blank gap, so charHeader/content are
	-- re-anchored here (not just once in CreatePanel) using whatever height
	-- the title actually occupies this refresh.
	local showTitle = db.showTitle ~= false
	panelFrame.title:SetShown(showTitle)
	if showTitle then ApplyPanelFont(panelFrame.title, GetPanelFontSize() + 2) end
	local titleH = showTitle and TITLE_HEIGHT or 0
	panelFrame.charHeader:ClearAllPoints()
	panelFrame.charHeader:SetPoint("TOPLEFT", panelFrame, "TOPLEFT", PADDING + CATEGORY_LABEL_WIDTH + PADDING, -(PADDING + titleH))
	panelFrame.content:ClearAllPoints()
	panelFrame.content:SetPoint("TOPLEFT", panelFrame, "TOPLEFT", PADDING, -(PADDING + titleH + CHARHEADER_HEIGHT + 4))

	ApplyPanelFont(panelFrame.emptyText)

	-- Character column x-offsets, running left-to-right across the top.
	local charGap = db.charGap or 12
	local charX = {}
	local x = 0
	for i = 1, #keys do
		charX[i] = x
		x = x + CHAR_COLUMN_WIDTH + charGap
	end
	local contentWidth = CATEGORY_LABEL_WIDTH + PADDING + x

	-- Character headers
	for _, fs in pairs(charHeaderPool) do
		fs:Hide()
	end
	for i = 1, #keys do
		local key = keys[i]
		local fs = charHeaderPool[i] or CreateCharHeaderText(panelFrame.charHeader)
		charHeaderPool[i] = fs
		ApplyPanelFont(fs)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", panelFrame.charHeader, "TOPLEFT", charX[i], 0)
		fs:SetWidth(CHAR_COLUMN_WIDTH)

		local entry = summaryDB[key]
		local name = key:match("^(.-) %- .+$") or key
		local color = entry.classFile and E:ClassColor(entry.classFile)
		if color then
			fs:SetTextColor(color.r, color.g, color.b)
		else
			fs:SetTextColor(1, 1, 1)
		end
		fs:SetText(key == myKey and (name .. [[ |TInterface\COMMON\Indicator-Green:12|t]]) or name)
		fs:Show()
	end

	-- Category rows: label on the left, every character's cell(s) to the
	-- right. Hide any pooled row whose category was toggled off first.
	local visibleCategorySet = {}
	for _, def in ipairs(visibleCategories) do
		visibleCategorySet[def.key] = true
	end
	for key, row in pairs(categoryRowPool) do
		if not visibleCategorySet[key] then row:Hide() end
	end

	local rowGap = db.rowGap or 0
	local contentHeight = ROW_HEIGHT
	if #keys > 0 then
		local y = 0
		for _, def in ipairs(visibleCategories) do
			local builder = CATEGORY_BUILDERS[def.key]
			local perCharacterLines = {}
			local maxLines = 1
			for i = 1, #keys do
				local entry = summaryDB[keys[i]]
				local isStale = not IsEntryCurrentWeek(entry)
				local lines = (builder and builder(entry, isStale)) or {}
				if #lines == 0 then lines = { { text = "—" } } end
				perCharacterLines[i] = lines
				if #lines > maxLines then maxLines = #lines end
			end
			local rowH = maxLines * ROW_HEIGHT

			local row = categoryRowPool[def.key] or CreateCategoryRow()
			categoryRowPool[def.key] = row

			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", panelFrame.content, "TOPLEFT", 0, -y)
			row:SetSize(contentWidth, rowH)

			ApplyPanelFont(row.labelText)
			row.labelText:SetWidth(CATEGORY_LABEL_WIDTH)
			row.labelText:SetText(def.label)

			for i = 1, #keys do
				local lines = perCharacterLines[i]
				for j, line in ipairs(lines) do
					local widget = GetOrCreateCellLine(row, i, j)
					ApplyPanelFont(widget.text)
					widget:ClearAllPoints()
					widget:SetPoint("TOPLEFT", row, "TOPLEFT", CATEGORY_LABEL_WIDTH + PADDING + charX[i], -(j - 1) * ROW_HEIGHT)
					widget:SetWidth(CHAR_COLUMN_WIDTH)
					widget.text:SetWidth(CHAR_COLUMN_WIDTH)
					widget.text:SetText(line.text or "")
					widget.tooltipFn = line.tooltip
					widget:Show()
				end
				local charPool = row.cellPool[i]
				if charPool then
					for j = #lines + 1, #charPool do
						charPool[j]:Hide()
					end
				end
			end

			for i = #keys + 1, #row.cellPool do
				local charPool = row.cellPool[i]
				if charPool then
					for _, widget in ipairs(charPool) do
						widget:Hide()
					end
				end
			end

			row:Show()
			y = y + rowH + rowGap
		end
		y = y - rowGap -- no trailing gap after the last row
		contentHeight = math.max(y, ROW_HEIGHT)
	end

	panelFrame.emptyText:SetShown(#keys == 0)
	panelFrame.content:SetSize(contentWidth, contentHeight)

	local totalWidth = PADDING + contentWidth + PADDING
	local totalHeight = PADDING + titleH + CHARHEADER_HEIGHT + 4 + contentHeight + PADDING
	panelFrame:SetSize(totalWidth, totalHeight)
end

RefreshPanelIfShown = function()
	if panelFrame and panelFrame:IsShown() then RefreshPanel() end
end

----------------------------------------------------------------
-- Public API (mirrors LootRollHistory.lua's VT.OpenLootHistory precedent) -
-- a later pass wires these to a /vtcharsummary slash command in Core.lua.
----------------------------------------------------------------
function VT.OpenCharacterSummary()
	CreatePanel()
	RefreshPanel()
	panelFrame:Show()
end

function VT.ToggleCharacterSummary()
	CreatePanel()
	if panelFrame:IsShown() then
		panelFrame:Hide()
	else
		RefreshPanel()
		panelFrame:Show()
	end
end

----------------------------------------------------------------
-- Events - write triggers. None of these are combat-restricted registrations
-- (unlike GroupInterrupts'/SoundAlerts' CLEU case), so registering them all
-- at init() is safe.
----------------------------------------------------------------
local EVENT_HANDLERS = {
	PLAYER_MONEY = WriteGold,
	PLAYER_EQUIPMENT_CHANGED = function() ScheduleDebounced("ilvl", 1, WriteItemLevel) end,
	BAG_UPDATE_DELAYED = function() ScheduleDebounced("keystone", 2, WriteKeystone) end,
	CHALLENGE_MODE_COMPLETED = function() ScheduleDebounced("keystone", 2, WriteKeystone) end,
	WEEKLY_REWARDS_UPDATE = function() ScheduleDebounced("vault", 2, WriteVault) end,
	CHALLENGE_MODE_MAPS_UPDATE = function() ScheduleDebounced("vault", 2, WriteVault) end,
	UPDATE_INSTANCE_INFO = function() ScheduleDebounced("raidLockouts", 2, WriteRaidLockouts) end,
}

local eventFrame = CreateFrame("Frame")
eventFrame:SetScript("OnEvent", function(_, event, ...)
	local handler = EVENT_HANDLERS[event]
	if not handler then return end
	local ok, err = pcall(handler, ...)
	if not ok then VT:DebugPrint("|cffff0000VT CharacterSummary:|r " .. tostring(err)) end
end)

----------------------------------------------------------------
-- Module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		CreatePanel()
		for event in pairs(EVENT_HANDLERS) do
			pcall(eventFrame.RegisterEvent, eventFrame, event) -- some events may not exist on every build
		end
	end,

	update = function()
		pcall(RequestRaidInfo) -- needed before GetSavedInstanceInfo is trustworthy
		local ok, err = pcall(WriteFullSnapshot)
		if not ok then VT:DebugPrint("|cffff0000VT CharacterSummary:|r " .. tostring(err)) end
	end,

	options = function(args)
		args.characterSummary = {
			order = 9,
			type = "group",
			name = VT:TabIcon("Character Summary", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Character.png"),
			args = {
				header = VT:OptHeader("Character Summary", 0),
				desc = VT:OptDesc(
					"Cross-character overview - gold, equipped item level, current keystone, weekly vault "
						.. "progress, and raids actually locked this week - for every character on this "
						.. "account. Stored account-wide (not per ElvUI profile), so it stays visible even "
						.. "across characters on different profiles.\n",
					1
				),
				openPanel = VT:OptExecute("Open Panel", "Opens the Character Summary window.", 2, function() VT.OpenCharacterSummary() end),
				enable = VT:OptToggle(
					"Enable",
					"Collect and store this character's data (gold, item level, keystone, vault, raid lockouts). "
						.. "Other characters' stored data stays visible in the panel regardless of this setting.",
					3,
					function() return E.db.ValuTools.characterSummary.enable end,
					function(_, v) E.db.ValuTools.characterSummary.enable = v end
				),
				showCurrentWeekOnly = VT:OptToggle(
					"Current Week Only",
					"Hide a character's vault progress and weekly raid lockouts once a new weekly reset has "
						.. "passed without them logging in, instead of showing last week's leftover data.",
					4,
					function() return E.db.ValuTools.characterSummary.showCurrentWeekOnly end,
					function(_, v)
						E.db.ValuTools.characterSummary.showCurrentWeekOnly = v
						RefreshPanelIfShown()
					end
				),

				columnsHeader = VT:OptHeader("Columns", 10),
				columnGold = VT:OptToggle("Gold", nil, 11, function() return E.db.ValuTools.characterSummary.columns.gold end, function(_, v)
					E.db.ValuTools.characterSummary.columns.gold = v
					RefreshPanelIfShown()
				end),
				columnItemLevel = VT:OptToggle("Item Level", nil, 12, function() return E.db.ValuTools.characterSummary.columns.itemLevel end, function(_, v)
					E.db.ValuTools.characterSummary.columns.itemLevel = v
					RefreshPanelIfShown()
				end),
				columnKeystone = VT:OptToggle("Keystone", nil, 13, function() return E.db.ValuTools.characterSummary.columns.keystone end, function(_, v)
					E.db.ValuTools.characterSummary.columns.keystone = v
					RefreshPanelIfShown()
				end),
				columnVault = VT:OptToggle("Vault", nil, 14, function() return E.db.ValuTools.characterSummary.columns.vault end, function(_, v)
					E.db.ValuTools.characterSummary.columns.vault = v
					RefreshPanelIfShown()
				end),
				columnWeeklyRaids = VT:OptToggle(
					"Weekly Raids",
					nil,
					15,
					function() return E.db.ValuTools.characterSummary.columns.weeklyRaids end,
					function(_, v)
						E.db.ValuTools.characterSummary.columns.weeklyRaids = v
						RefreshPanelIfShown()
					end
				),

				fontHeader = VT:OptHeader("Text", 20),
				font = VT:OptSelect("Font", nil, 21, function()
					local lsm = E.Libs and E.Libs.LSM
					return lsm and lsm:HashTable("font") or {}
				end, function() return E.db.ValuTools.characterSummary.font or "" end, function(_, v)
					E.db.ValuTools.characterSummary.font = v
					RefreshPanelIfShown()
				end, { dialogControl = "LSM30_Font" }),
				fontSize = VT:OptSlider("Font Size", nil, 22, 8, 24, 1, function() return E.db.ValuTools.characterSummary.fontSize end, function(_, v)
					E.db.ValuTools.characterSummary.fontSize = v
					RefreshPanelIfShown()
				end),
				fontOutline = VT:OptSelect(
					"Font Outline",
					nil,
					23,
					{ [""] = "None", OUTLINE = "Outline", THICKOUTLINE = "Thick Outline" },
					function() return E.db.ValuTools.characterSummary.fontOutline end,
					function(_, v)
						E.db.ValuTools.characterSummary.fontOutline = v
						RefreshPanelIfShown()
					end
				),
				showTitle = VT:OptToggle(
					"Show Title",
					"Shows the 'Character Summary' header at the top of the panel.",
					24,
					function() return E.db.ValuTools.characterSummary.showTitle ~= false end,
					function(_, v)
						E.db.ValuTools.characterSummary.showTitle = v
						RefreshPanelIfShown()
					end
				),
				layoutHeader = VT:OptHeader("Layout", 30),
				charGap = VT:OptSlider(
					"Character Column Gap",
					"Horizontal gap between character columns.",
					31,
					0,
					60,
					1,
					function() return E.db.ValuTools.characterSummary.charGap or 12 end,
					function(_, v)
						E.db.ValuTools.characterSummary.charGap = v
						RefreshPanelIfShown()
					end
				),
				rowGap = VT:OptSlider(
					"Category Row Gap",
					"Vertical gap between category rows.",
					32,
					0,
					40,
					1,
					function() return E.db.ValuTools.characterSummary.rowGap or 0 end,
					function(_, v)
						E.db.ValuTools.characterSummary.rowGap = v
						RefreshPanelIfShown()
					end
				),
			},
		}
	end,
})
