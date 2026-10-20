local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway")) or E.media.normFont

local CreateFrame = CreateFrame
local UnitPower = UnitPower
local UnitPowerMax = UnitPowerMax
local UnitStagger = UnitStagger
local UnitHealthMax = UnitHealthMax
local GetRuneCooldown = GetRuneCooldown
local GetShapeshiftForm = GetShapeshiftForm
local GetSpecialization = VT.API.GetSpecialization
local GetTime = GetTime
local GetPowerRegenForPowerType = GetPowerRegenForPowerType
local max = math.max
local min = math.min
local ipairs = ipairs

-- Maelstrom Weapon (Enhancement Shaman aura stack)
local MAELSTROM_SPELL_ID = 344179

-- Cached max HP — updated on UNIT_MAXHEALTH when non-secret; used for > 100%/150% checks
local cachedMaxHP = 1

-- BUG (fixed): the whole module had zero pcall protection anywhere - unlike
-- every other module in this addon that touches aura/secret-value-adjacent
-- data (see CLAUDE.md's own "Common Patterns" section) - and this function
-- specifically read aura.applications with no issecretvalue guard before
-- returning it to callers that do arithmetic/comparisons on it (stack-count
-- loops, color thresholds). Found during a full-addon audit prompted by a
-- suspected quiet Blizzard secret-value tightening (2026-08-29) - not
-- confirmed as the actual cause, but this was a genuine, pre-existing gap
-- regardless. Hardened defensively: pcall the query, and treat a secret
-- applications count the same as "couldn't read it" (fall through to the
-- AuraUtil fallback, which returns a plain count).
local function GetMaelstromStacks()
	if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, MAELSTROM_SPELL_ID)
		if ok and aura then
			local apps = aura.applications
			if apps and not (issecretvalue and issecretvalue(apps)) then return apps end -- luacheck: ignore 113
		end
	end
	-- Fallback: AuraUtil name scan
	if AuraUtil and AuraUtil.FindAuraByName then
		local ok, _, _, count = pcall(AuraUtil.FindAuraByName, "Maelstrom Weapon", "player", "HELPFUL")
		if ok and count and not (issecretvalue and issecretvalue(count)) then return count end -- luacheck: ignore 113
	end
	return 0
end

-- Proc recolor (Paladin: Divine Purpose). Cached by the UNIT_AURA handler so the
-- frequent power-update path never queries auras itself.
local procActive = false
local procHintShown = false
local lastProcErrorPrint = 0

local BUFF_VIEWERS = { "BuffIconCooldownViewer", "BuffBarCooldownViewer" }

local function ProcIDSet(def)
	if not def.procSet then
		def.procSet = {}
		for _, id in ipairs(def.procAuras) do
			def.procSet[id] = true
		end
	end
	return def.procSet
end

local function ProcName(def)
	if not def.procName then def.procName = C_Spell.GetSpellName(def.procAuras[1]) end
	return def.procName
end

local function IDMatches(ids, id) return id ~= nil and not issecretvalue(id) and ids[id] == true end

local function CooldownInfoMatches(info, ids, name)
	if IDMatches(ids, info.spellID) or IDMatches(ids, info.overrideSpellID) then return true end
	if info.linkedSpellIDs then
		for _, id in ipairs(info.linkedSpellIDs) do
			if IDMatches(ids, id) then return true end
		end
	end
	local spellID = info.spellID
	return name ~= nil and spellID ~= nil and not issecretvalue(spellID) and C_Spell.GetSpellName(spellID) == name
end

-- Blizzard's own tracked-buff item: isActive is set by its own (untainted) logic and can itself be a
-- secret boolean in combat, in which case the item being shown is the stand-in, since viewers hide
-- inactive buffs unless the user turned "hide when inactive" off.
local function ViewerItemUp(frame)
	local active = frame.isActive
	if active ~= nil and not issecretvalue(active) then return active == true end
	return frame.hideWhenInactive == true and frame:IsShown()
end

-- Returns (tracked, up): whether the Cooldown Manager tracks this buff at all, and whether it's up now.
local function ScanCooldownViewers(def)
	local ids, name = ProcIDSet(def), ProcName(def)
	local tracked = false
	for _, viewerName in ipairs(BUFF_VIEWERS) do
		local viewer = _G[viewerName]
		local pool = viewer and viewer.itemFramePool
		if pool and pool.EnumerateActive then
			for frame in pool:EnumerateActive() do
				local info = frame.cooldownInfo
				if not info then
					local cooldownID = frame.cooldownID
					if cooldownID and not issecretvalue(cooldownID) then info = C_CooldownViewer.GetCooldownViewerCooldownInfo(cooldownID) end
				end
				if info and CooldownInfoMatches(info, ids, name) then
					tracked = true
					if ViewerItemUp(frame) then return true, true end
				end
			end
		end
	end
	return tracked, false
end

local function ReportProcError(err)
	local now = GetTime()
	if now - lastProcErrorPrint < 30 then return end
	lastProcErrorPrint = now
	E:Print("|cffff0000VT ClassResources:|r " .. tostring(err))
end

-- Combat procs are restriction-flagged: GetPlayerAuraBySpellID answers nothing for them, and nothing
-- else an addon can query says whether they're up. Blizzard's Cooldown Manager is the one place that
-- still knows, so it only works for buffs the user tracks there (Tracked Buffs).
local function HintCooldownManager(def)
	if procHintShown then return end
	procHintShown = true
	E:Print(
		("ValuTools Class Resources: %s is hidden from addons in combat. To recolor the bar, add it to Cooldown Manager > Tracked Buffs."):format(
			ProcName(def) or def.procLabel
		)
	)
end

-- Returns (active, source).
local function ReadProcActive(def)
	if not (def and def.procAuras) then return false end

	local anyFlagged = false
	if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
		for _, id in ipairs(def.procAuras) do
			local flagged = false
			if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret then
				local ok, isSecret = pcall(C_Secrets.ShouldSpellAuraBeSecret, id)
				flagged = ok and isSecret == true
			end
			if flagged then
				anyFlagged = true
			else
				local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
				if ok and aura then return true, "aura id " .. id end
			end
		end

		-- The applied aura's id can differ from the talent-tooltip id, so match by name too. Skipped when
		-- the ids are flagged: a restricted query throws, and building that error is the expensive part.
		local name = not anyFlagged and ProcName(def)
		if name and C_UnitAuras.GetAuraDataBySpellName then
			local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL")
			if ok and aura then return true, "aura name" end
		end
	end

	local scanOk, tracked, up = pcall(ScanCooldownViewers, def)
	if not scanOk then
		ReportProcError(tracked)
		return false
	end
	if up then return true, "cooldown manager" end
	if anyFlagged and not tracked then HintCooldownManager(def) end
	return false
end

-- Returns true when the cached proc state changed.
local function RefreshProcActive(def)
	local now, source = ReadProcActive(def)
	if now == procActive then return false end
	procActive = now
	VT:DebugPrint("classResources", (def and def.procLabel or "Proc") .. (now and (" proc up (via " .. source .. ")") or " proc gone"))
	return true
end

local function ApplyProcColor(def, rdb, r, g, b)
	if procActive and def.procAuras and rdb.procEnable ~= false then return rdb.colorProcR or 0.35, rdb.colorProcG or 0.65, rdb.colorProcB or 1.0 end
	return r, g, b
end

----------------------------------------------------------------
-- Resource definitions
--   colorStyle: "standard" = 3 colours (default/nearMax/max)
--               "binary"   = 2 colours (min/max labels from def)
--               "stagger"  = 4 colours (low/medium/high/paused)
----------------------------------------------------------------
local ResourceDefs = {
	{
		key = "RUNES",
		count = 6,
		label = "DK: Runes",
		isRunes = true,
		colorStyle = "binary",
		colorMinLabel = "On Cooldown",
		colorMaxLabel = "Available",
	},
	{
		key = "STAGGER",
		count = 10,
		label = "Monk: Stagger",
		isStagger = true,
		colorStyle = "stagger",
	},
	{
		key = "CHI",
		count = 6,
		label = "Monk: Chi",
		colorStyle = "standard",
		perMaxConfig = true,
		perMaxHi = 6,
		perMaxLabel = "Max Chi",
		perMaxNoun = "chi",
	},
	{
		key = "HOLYPOWER",
		count = 5,
		label = "Paladin: Holy Power",
		colorStyle = "standard",
		procAuras = { 223819, 408458 }, -- Divine Purpose: Holy/Protection buff, Retribution buff
		procLabel = "Divine Purpose",
	},
	{ key = "SOULSHARDS", count = 5, label = "Warlock: Soul Shards", colorStyle = "standard" },
	{ key = "ARCANECHARGES", count = 4, label = "Mage: Arcane Charges", colorStyle = "standard" },
	{
		key = "ESSENCE",
		count = 6,
		label = "Evoker: Essence",
		colorStyle = "binary",
		colorMinLabel = "Recharging",
		colorMaxLabel = "Full",
		isEssence = true,
		perMaxConfig = true,
		perMaxHi = 6,
		perMaxLabel = "Max Essence",
		perMaxNoun = "essence",
	},
	{ key = "COMBOPOINTS_ROGUE", count = 8, label = "Rogue: Combo Points", colorStyle = "standard", perMaxConfig = true },
	{ key = "COMBOPOINTS_DRUID", count = 8, label = "Druid: Combo Points", colorStyle = "standard", perMaxConfig = true },
	{ key = "MAELSTROMWEAPON", count = 10, label = "Shaman (Enh): Maelstrom Weapon", isMaelstrom = true, colorStyle = "standard" },
}

local DefByKey = {}
for _, def in ipairs(ResourceDefs) do
	DefByKey[def.key] = def
end

----------------------------------------------------------------
-- Class → resource mapping
----------------------------------------------------------------
local PowerMap = {}
if E.Retail then
	local PT = Enum.PowerType
	PowerMap.DEATHKNIGHT = { resourceKey = "RUNES" }
	PowerMap.MONK = {
		specMap = {
			[1] = { resourceKey = "STAGGER" },
			[3] = { resourceKey = "CHI", powerType = PT.Chi },
		},
	}
	PowerMap.PALADIN = { resourceKey = "HOLYPOWER", powerType = PT.HolyPower }
	PowerMap.WARLOCK = { resourceKey = "SOULSHARDS", powerType = PT.SoulShards }
	PowerMap.MAGE = { resourceKey = "ARCANECHARGES", powerType = PT.ArcaneCharges }
	PowerMap.EVOKER = { resourceKey = "ESSENCE", powerType = PT.Essence }
	PowerMap.ROGUE = { resourceKey = "COMBOPOINTS_ROGUE", powerType = PT.ComboPoints }
	PowerMap.DRUID = { resourceKey = "COMBOPOINTS_DRUID", powerType = PT.ComboPoints, formRestrict = 2 }
	PowerMap.SHAMAN = {
		specMap = {
			[2] = { resourceKey = "MAELSTROMWEAPON" }, -- Enhancement only
		},
	}
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.classResources = { enable = false, formRestrict = false }
P.ValuTools.classResourceConfig = {}

-- Monk-only stagger info overlay (tick damage text + stagger percent text)
P.ValuTools.monkStagger = {
	enable = false,
	-- Tick damage text (stagger pool / 10)
	showTick = true,
	tickFontSize = 13,
	tickAnchorPt = "CENTER",
	tickOffsetX = 0,
	tickOffsetY = 10,
	tickR = 1.0,
	tickG = 0.85,
	tickB = 0.0,
	-- Stagger percent text (stagger / maxHP * 100, 1 decimal, no % sign)
	showPct = true,
	pctFontSize = 13,
	pctAnchorPt = "CENTER",
	pctOffsetX = 0,
	pctOffsetY = -10,
	pctR = 1.0,
	pctG = 1.0,
	pctB = 1.0,
}

local RESOURCE_DEFAULTS = {
	mode = "separated",
	-- bar mode
	barWidth = 150,
	barHeight = 16,
	showTicks = true,
	-- separated mode
	width = 28,
	height = 28,
	spacing = 2,
	-- common
	orientation = "HORIZONTAL",
	fillDirection = "HORIZONTAL",
	showLabel = false,
	-- label text position / size (separated mode)
	labelAnchor = "CENTER",
	labelOffsetX = 0,
	labelOffsetY = 0,
	labelFontSize = 10,
	-- colours (semantics vary by colorStyle)
	colorDefaultR = 0.9,
	colorDefaultG = 0.1,
	colorDefaultB = 0.1,
	colorNearMaxR = 1.0,
	colorNearMaxG = 0.65,
	colorNearMaxB = 0.0,
	colorMaxR = 0.0,
	colorMaxG = 1.0,
	colorMaxB = 0.0,
}

----------------------------------------------------------------
-- DB helpers
----------------------------------------------------------------
local function GetGlobalDB() return E.db.ValuTools and E.db.ValuTools.classResources end

local function GetMonkStaggerDB()
	if not E.db.ValuTools then return nil end
	local db = E.db.ValuTools.monkStagger
	if not db then
		E.db.ValuTools.monkStagger = {}
		db = E.db.ValuTools.monkStagger
	end
	for k, v in pairs(P.ValuTools.monkStagger) do
		if db[k] == nil then db[k] = v end
	end
	return db
end

local function GetResourceDB(key)
	if not E.db.ValuTools then return nil end
	if not E.db.ValuTools.classResourceConfig then E.db.ValuTools.classResourceConfig = {} end
	local t = E.db.ValuTools.classResourceConfig
	-- A per-max variant key looks like "COMBOPOINTS_ROGUE#7". When one is first
	-- requested, seed it from (in order) the class base config, the legacy shared
	-- "COMBOPOINTS" config, or any existing sibling variant — so a newly reached
	-- max starts as a copy of your current look instead of resetting to defaults.
	local variantBase = key:match("^(.-)#%d+$")
	if variantBase and not t[key] then
		local src = t[variantBase] or t["COMBOPOINTS"]
		if not src then
			for k2, v2 in pairs(t) do
				if type(k2) == "string" and k2:match("^" .. variantBase .. "#%d+$") then
					src = v2
					break
				end
			end
		end
		if src then
			local copy = {}
			for k, v in pairs(src) do
				copy[k] = v
			end
			t[key] = copy
		end
	end
	if not t[key] then
		local d = RESOURCE_DEFAULTS
		t[key] = {
			mode = d.mode,
			barWidth = d.barWidth,
			barHeight = d.barHeight,
			showTicks = d.showTicks,
			width = d.width,
			height = d.height,
			spacing = d.spacing,
			orientation = d.orientation,
			fillDirection = d.fillDirection,
			showLabel = d.showLabel,
			labelAnchor = d.labelAnchor,
			labelOffsetX = d.labelOffsetX,
			labelOffsetY = d.labelOffsetY,
			labelFontSize = d.labelFontSize,
			colorDefaultR = d.colorDefaultR,
			colorDefaultG = d.colorDefaultG,
			colorDefaultB = d.colorDefaultB,
			colorNearMaxR = d.colorNearMaxR,
			colorNearMaxG = d.colorNearMaxG,
			colorNearMaxB = d.colorNearMaxB,
			colorMaxR = d.colorMaxR,
			colorMaxG = d.colorMaxG,
			colorMaxB = d.colorMaxB,
		}
	end
	local entry = t[key]
	-- Lazy-add fields that may be missing from old saved data
	if entry.fillDirection == nil then entry.fillDirection = RESOURCE_DEFAULTS.fillDirection end
	if entry.labelAnchor == nil then entry.labelAnchor = RESOURCE_DEFAULTS.labelAnchor end
	if entry.labelOffsetX == nil then entry.labelOffsetX = RESOURCE_DEFAULTS.labelOffsetX end
	if entry.labelOffsetY == nil then entry.labelOffsetY = RESOURCE_DEFAULTS.labelOffsetY end
	if entry.labelFontSize == nil then entry.labelFontSize = RESOURCE_DEFAULTS.labelFontSize end
	if key == "STAGGER" and entry.colorPausedR == nil then
		entry.colorPausedR = 0.5
		entry.colorPausedG = 0.5
		entry.colorPausedB = 0.5
	end
	if key == "STAGGER" and entry.colorOver100R == nil then
		entry.colorOver100R = 1.0
		entry.colorOver100G = 0.2
		entry.colorOver100B = 0.2
	end
	if key == "STAGGER" and entry.colorOver150R == nil then
		entry.colorOver150R = 0.8
		entry.colorOver150G = 0.1
		entry.colorOver150B = 0.8
	end
	if key == "STAGGER" and entry.colorOver200R == nil then
		entry.colorOver200R = 1.0
		entry.colorOver200G = 1.0
		entry.colorOver200B = 1.0
	end
	if key == "STAGGER" and entry.smoothBar == nil then entry.smoothBar = true end
	if key == "HOLYPOWER" and entry.colorProcR == nil then
		entry.procEnable = true
		entry.colorProcR = 0.35
		entry.colorProcG = 0.65
		entry.colorProcB = 1.0
	end
	return entry
end

----------------------------------------------------------------
-- Runtime resolution
----------------------------------------------------------------
local function GetCurrentResourceKey()
	local base = PowerMap[E.myclass]
	if not base then return nil end
	if base.specMap then
		local spec = GetSpecialization()
		local info = spec and base.specMap[spec]
		return info and info.resourceKey
	end
	return base.resourceKey
end

local function GetCurrentPowerType()
	local base = PowerMap[E.myclass]
	if not base then return nil end
	if base.specMap then
		local spec = GetSpecialization()
		local info = spec and base.specMap[spec]
		return info and info.powerType
	end
	return base.powerType
end

-- Current max for the active resource (used to pick a per-max config variant).
local function GetResourceMax(def)
	local pt = GetCurrentPowerType()
	local m = pt and UnitPowerMax("player", pt) or 0
	if m and m > 0 then return m end
	return 5
end

-- Config storage key. For per-max resources (combo points) the key carries the
-- max power value, so each distinct maximum gets its own independent config.
local function GetConfigKey(baseKey, def, overrideMax)
	if def and def.perMaxConfig then
		local m = overrideMax or GetResourceMax(def)
		return baseKey .. "#" .. m
	end
	return baseKey
end

local function ShouldShow()
	local gdb = GetGlobalDB()
	if not gdb or not gdb.enable then return false end
	local key = GetCurrentResourceKey()
	if not key then return false end
	local base = PowerMap[E.myclass]
	if base and base.formRestrict and gdb.formRestrict then return GetShapeshiftForm() == base.formRestrict end
	return true
end

----------------------------------------------------------------
-- Colour helpers
----------------------------------------------------------------
local function GetStateColor(cur, mx, rdb)
	if not rdb then return 0.9, 0.1, 0.1 end
	if cur >= mx then return rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB end
	if cur >= mx - 1 then return rdb.colorNearMaxR, rdb.colorNearMaxG, rdb.colorNearMaxB end
	return rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB
end

local function GetBinaryColor(isOn, rdb)
	if isOn then return rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB end
	return rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB
end

-- Stagger colour from plain UnitStagger / UnitHealthMax values.
local function GetStaggerColor(stagger, maxHP, rdb)
	if not rdb then return 0.5, 0.5, 0.5 end
	if stagger <= 0 or maxHP <= 0 then return rdb.colorPausedR or 0.5, rdb.colorPausedG or 0.5, rdb.colorPausedB or 0.5 end
	if stagger >= maxHP * 2.0 then return rdb.colorOver200R or 1.0, rdb.colorOver200G or 1.0, rdb.colorOver200B or 1.0 end
	if stagger >= maxHP * 1.5 then return rdb.colorOver150R or 0.8, rdb.colorOver150G or 0.1, rdb.colorOver150B or 0.8 end
	if stagger >= maxHP then return rdb.colorOver100R or 1.0, rdb.colorOver100G or 0.2, rdb.colorOver100B or 0.2 end
	if stagger / maxHP >= 0.6 then return rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB end
	if stagger / maxHP >= 0.3 then return rdb.colorNearMaxR, rdb.colorNearMaxG, rdb.colorNearMaxB end
	return rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB
end

local ANCHORS9 = {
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

local function FormatShortNumber(n)
	if n >= 1e9 then
		return string.format("%.1fb", n / 1e9)
	elseif n >= 1e6 then
		return string.format("%.1fm", n / 1e6)
	elseif n >= 1e3 then
		return string.format("%.0fk", n / 1e3)
	else
		return tostring(math.floor(n))
	end
end

-- Maelstrom Weapon: nearMax = 5+ stacks (spendable threshold), max = 10
local function GetMaelstromColor(stacks, maxStacks, rdb)
	if not rdb then return 0.9, 0.1, 0.1 end
	if stacks >= maxStacks then return rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB end
	if stacks >= 5 then return rdb.colorNearMaxR, rdb.colorNearMaxG, rdb.colorNearMaxB end
	return rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB
end

----------------------------------------------------------------
-- Segment fill helpers (separated mode)
-- fillHoriz = true  → fill grows left→right (fixed height, variable width)
-- fillHoriz = false → fill grows bottom→top (fixed width, variable height)
----------------------------------------------------------------
local function SetFillAnchors(fill, seg, fillHoriz)
	fill:ClearAllPoints()
	if fillHoriz then
		fill:SetPoint("TOPLEFT", seg, "TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMLEFT", seg, "BOTTOMLEFT", 1, 1)
	else
		fill:SetPoint("BOTTOMLEFT", seg, "BOTTOMLEFT", 1, 1)
		fill:SetPoint("BOTTOMRIGHT", seg, "BOTTOMRIGHT", -1, 1)
	end
end

local function UpdateSegmentFill(seg, pct, r, g, b, fillHoriz)
	local fill = seg.fill
	if not fill then return end
	fill:SetVertexColor(r, g, b, 1)
	if pct <= 0 then
		if fillHoriz then
			fill:SetWidth(0.1)
		else
			fill:SetHeight(0.1)
		end
	else
		if fillHoriz then
			fill:SetWidth(max(0.1, (seg:GetWidth() - 2) * pct))
		else
			fill:SetHeight(max(0.1, (seg:GetHeight() - 2) * pct))
		end
	end
end

local function CreateSegment(parent)
	-- No BackdropTemplate: backdrop draws behind all child regions in WoW,
	-- so backdrop borders get covered by the ARTWORK fill.
	-- Instead: BACKGROUND texture for bg, ARTWORK for fill, OVERLAY lines for border.
	local seg = CreateFrame("Frame", nil, parent)

	local bg = seg:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetTexture(E.media.blankTex)
	seg.vtBg = bg

	local fill = seg:CreateTexture(nil, "ARTWORK")
	fill:SetTexture(E.media.blankTex)
	fill:SetWidth(0.1)
	seg.fill = fill

	-- Border lines at OVERLAY — always render above the ARTWORK fill
	local function MakeBorderLine()
		local t = seg:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetTexture(E.media.blankTex)
		return t
	end
	local top = MakeBorderLine()
	top:SetPoint("TOPLEFT", seg, "TOPLEFT", 0, 0)
	top:SetPoint("TOPRIGHT", seg, "TOPRIGHT", 0, 0)
	top:SetHeight(1)
	local bottom = MakeBorderLine()
	bottom:SetPoint("BOTTOMLEFT", seg, "BOTTOMLEFT", 0, 0)
	bottom:SetPoint("BOTTOMRIGHT", seg, "BOTTOMRIGHT", 0, 0)
	bottom:SetHeight(1)
	local left = MakeBorderLine()
	left:SetPoint("TOPLEFT", seg, "TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", seg, "BOTTOMLEFT", 0, 0)
	left:SetWidth(1)
	local right = MakeBorderLine()
	right:SetPoint("TOPRIGHT", seg, "TOPRIGHT", 0, 0)
	right:SetPoint("BOTTOMRIGHT", seg, "BOTTOMRIGHT", 0, 0)
	right:SetWidth(1)
	seg.vtBorders = { top = top, bottom = bottom, left = left, right = right }

	VT:ApplySegmentStyle(seg)

	local lbl = seg:CreateFontString(nil, "OVERLAY")
	lbl:SetFontObject(NumberFontNormal)
	lbl:SetPoint("CENTER")
	lbl:Hide()
	seg.label = lbl

	return seg
end

----------------------------------------------------------------
-- Container + caches
----------------------------------------------------------------
local container
-- Stagger spell IDs (Light / Moderate / Heavy Stagger periodic bleed)
local STAGGER_SPELLS = { [124273] = true, [124274] = true, [124275] = true } -- luacheck: ignore 211
local segCache = {} -- [key] = { seg, ... }
local barCache = {} -- [key] = { frame, fill, ticks={} }

-- Options-only: which per-max variant is currently being edited, keyed by base key.
local editMax = {}

local activeKey = nil -- config/storage key (may carry a #max suffix)
local activeBaseKey = nil -- base resource key (for def / PowerMap lookups)
local activeMode = nil -- "bar" | "separated"
local activeSegs = nil
local activeBar = nil

local function HideActive()
	if activeSegs then
		for _, seg in ipairs(activeSegs) do
			seg:Hide()
		end
		activeSegs = nil
	end
	if activeBar then
		activeBar.frame:Hide()
		for _, tick in ipairs(activeBar.ticks) do
			tick:Hide()
		end
		activeBar = nil
	end
	activeKey = nil
	activeBaseKey = nil
	activeMode = nil
end

local function GetOrCreateSegs(key, def)
	if not segCache[key] then segCache[key] = {} end
	local segs = segCache[key]
	-- Determine needed count: max of the static definition and the current
	-- UnitPowerMax so talent-based increases (e.g. Ascension → 6 Chi) are covered.
	local pt = GetCurrentPowerType()
	local dynMax = (pt and UnitPowerMax("player", pt)) or 0
	local needed = max(def.count, dynMax)
	while #segs < needed do
		segs[#segs + 1] = CreateSegment(container)
	end
	return segs
end

local function GetOrCreateBar(key)
	if not barCache[key] then
		local bf = CreateFrame("Frame", nil, container, "BackdropTemplate")

		local fill = bf:CreateTexture(nil, "ARTWORK")
		fill:SetTexture(E.media.blankTex)
		fill:SetPoint("TOPLEFT", bf, "TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", 1, 1)
		fill:SetWidth(0.1)
		bf.fill = fill
		bf.ticks = {}

		-- Add OVERLAY border lines so they render above the ARTWORK fill
		local function MakeBorderLine()
			local t = bf:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetTexture(E.media.blankTex)
			return t
		end
		local top = MakeBorderLine()
		top:SetPoint("TOPLEFT", bf, "TOPLEFT", 0, 0)
		top:SetPoint("TOPRIGHT", bf, "TOPRIGHT", 0, 0)
		top:SetHeight(1)
		local bottom = MakeBorderLine()
		bottom:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", 0, 0)
		bottom:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", 0, 0)
		bottom:SetHeight(1)
		local left = MakeBorderLine()
		left:SetPoint("TOPLEFT", bf, "TOPLEFT", 0, 0)
		left:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", 0, 0)
		left:SetWidth(1)
		local right = MakeBorderLine()
		right:SetPoint("TOPRIGHT", bf, "TOPRIGHT", 0, 0)
		right:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", 0, 0)
		right:SetWidth(1)
		bf.vtBorders = { top = top, bottom = bottom, left = left, right = right }

		VT:ApplySegmentStyle(bf)

		-- Stagger only: StatusBar accepts secret UnitStagger values via C-level SetValue;
		-- caps fill at SetMinMaxValues max → no overflow even when stagger > 100% HP.
		if key == "STAGGER" then
			local staggerSB = CreateFrame("StatusBar", nil, bf)
			staggerSB:SetPoint("TOPLEFT", bf, "TOPLEFT", 1, -1)
			staggerSB:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", -1, 1)
			staggerSB:SetStatusBarTexture(E.media.normTex or E.media.blankTex)
			staggerSB:SetMinMaxValues(0, 1)
			staggerSB:SetValue(0)
			if staggerSB.Background then staggerSB.Background:SetAlpha(0) end
			bf.staggerSB = staggerSB
		end

		barCache[key] = { frame = bf, fill = fill, ticks = bf.ticks }
	end
	return barCache[key]
end

----------------------------------------------------------------
-- Bar mode: tick marks
----------------------------------------------------------------
local function ApplyBarTicks(bar, numDivisions, rdb)
	local bf = bar.frame
	local showTicks = rdb.showTicks ~= false
	local barW = (rdb.barWidth or 150) - 2

	for i = 1, numDivisions - 1 do
		local tick = bar.ticks[i]
		if not tick then
			tick = bf:CreateTexture(nil, "OVERLAY")
			tick:SetColorTexture(0, 0, 0, 0.8)
			tick:SetWidth(1)
			bar.ticks[i] = tick
		end
		local x = 1 + (i / numDivisions) * barW
		tick:ClearAllPoints()
		tick:SetPoint("TOPLEFT", bf, "TOPLEFT", x, -1)
		tick:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", x, 1)
		tick:SetShown(showTicks)
	end
	for i = numDivisions, #bar.ticks do
		if bar.ticks[i] then bar.ticks[i]:Hide() end
	end
end

----------------------------------------------------------------
-- Layout
----------------------------------------------------------------
local function LayoutSegs(key, def, rdb)
	if not activeSegs or activeKey ~= key then return end
	local w = rdb.width or 28
	local h = rdb.height or 28
	local spacing = rdb.spacing or 0
	local layoutHoriz = rdb.orientation == "HORIZONTAL"
	local fillHoriz = (rdb.fillDirection or "HORIZONTAL") == "HORIZONTAL"
	local count = #activeSegs

	local totalW = layoutHoriz and (w * count + spacing * (count - 1)) or w
	local totalH = layoutHoriz and h or (h * count + spacing * (count - 1))
	container:SetSize(totalW, totalH)

	for i, seg in ipairs(activeSegs) do
		seg:SetSize(w, h)
		seg:ClearAllPoints()
		if i == 1 then
			seg:SetPoint(layoutHoriz and "LEFT" or "TOP", container)
		else
			local prev = activeSegs[i - 1]
			if layoutHoriz then
				seg:SetPoint("LEFT", prev, "RIGHT", spacing, 0)
			else
				seg:SetPoint("TOP", prev, "BOTTOM", 0, -spacing)
			end
		end
		SetFillAnchors(seg.fill, seg, fillHoriz)
		seg:Show()

		if seg.label then
			if rdb.showLabel then
				local font = VT_FONT or "Fonts\\FRIZQT__.TTF"
				seg.label:SetFont(font, rdb.labelFontSize or 10, "OUTLINE")
				seg.label:ClearAllPoints()
				local lbA = rdb.labelAnchor or "CENTER"
				local lbX = rdb.labelOffsetX or 0
				local lbY = rdb.labelOffsetY or 0
				seg.label:SetPoint(lbA, seg, lbA, lbX, lbY)
				seg.label:SetText(tostring(i))
				seg.label:Show()
			else
				seg.label:Hide()
			end
		end
	end
end

-- After UpdateSepPower shows/hides segments, resize the container to only the
-- visible ones so the bar is centered correctly under the mover.
local function ApplyVisibleLayout(rdb)
	if not activeSegs or not rdb then return end
	local w = rdb.width or 28
	local h = rdb.height or 28
	local spacing = rdb.spacing or 0
	local layoutH = rdb.orientation == "HORIZONTAL"
	local fillH = (rdb.fillDirection or "HORIZONTAL") == "HORIZONTAL"

	-- Collect segments that are currently shown, in order
	local visSegs = {}
	for _, seg in ipairs(activeSegs) do
		if seg:IsShown() then visSegs[#visSegs + 1] = seg end
	end
	local cnt = math.max(1, #visSegs)

	-- Resize container to the visible count only
	local totalW = layoutH and (w * cnt + spacing * (cnt - 1)) or w
	local totalH = layoutH and h or (h * cnt + spacing * (cnt - 1))
	container:SetSize(totalW, totalH)

	-- Re-anchor visible segments sequentially so they sit flush inside the new size
	for i, seg in ipairs(visSegs) do
		seg:SetSize(w, h)
		seg:ClearAllPoints()
		if i == 1 then
			seg:SetPoint(layoutH and "LEFT" or "TOP", container)
		else
			local prev = visSegs[i - 1]
			if layoutH then
				seg:SetPoint("LEFT", prev, "RIGHT", spacing, 0)
			else
				seg:SetPoint("TOP", prev, "BOTTOM", 0, -spacing)
			end
		end
		SetFillAnchors(seg.fill, seg, fillH)
	end
end

local function LayoutBar(key, def, rdb)
	if not activeBar or activeKey ~= key then return end
	local bf = activeBar.frame
	local w = rdb.barWidth or 150
	local h = rdb.barHeight or 16
	bf:SetSize(w, h)
	container:SetSize(w, h)
	bf:ClearAllPoints()
	bf:SetAllPoints(container)
	bf:Show()
end

----------------------------------------------------------------
-- Evoker Essence recharge state
--   UnitPower reports only whole essences for Evokers (its partial/unmodified
--   value doesn't advance like combo points or Destruction shards do), so the
--   charging pip is animated from the essence regen rate on a timer instead.
----------------------------------------------------------------
local essenceNextTick -- GetTime() when the next essence completes
local essenceLastCount -- last observed whole-essence count
local essenceTickDur = 0 -- seconds to recharge one essence

local function ResetEssenceState()
	essenceNextTick = nil
	essenceLastCount = nil
	essenceTickDur = 0
end

-- Seconds to recharge one essence. Regen (essences/sec) can be a secret value in
-- combat under the 12.0 restrictions, so fall back to the last known duration.
local function EssenceTickDuration(pt)
	local fn = GetPowerRegenForPowerType
	if not fn then return essenceTickDur > 0 and essenceTickDur or 5 end
	local regen = fn(pt)
	local sv = issecretvalue -- luacheck: ignore 113
	if not regen or (sv and sv(regen)) then return essenceTickDur > 0 and essenceTickDur or 5 end
	return regen > 0 and (1 / regen) or 5
end

-- Returns cur (whole essences), maxE, frac (0..1 fill of the recharging pip).
local function GetEssenceState()
	local pt = GetCurrentPowerType()
	if not pt then return 0, 6, 0 end
	local cur = UnitPower("player", pt) or 0
	local maxE = UnitPowerMax("player", pt) or 6
	local sv = issecretvalue -- luacheck: ignore 113
	if (sv and sv(maxE)) or maxE <= 0 then maxE = 6 end
	local now = GetTime()

	-- Seed / detect a change in the whole-essence count and (re)start the timer.
	if essenceLastCount == nil then essenceLastCount = cur end
	if cur ~= essenceLastCount then
		if cur < maxE then
			essenceTickDur = EssenceTickDuration(pt)
			essenceNextTick = now + essenceTickDur
		else
			essenceNextTick = nil
		end
		essenceLastCount = cur
	end
	if cur < maxE and not essenceNextTick then
		essenceTickDur = EssenceTickDuration(pt)
		essenceNextTick = now + essenceTickDur
	end
	if cur >= maxE then essenceNextTick = nil end

	local frac = 0
	if essenceNextTick and essenceTickDur > 0 then
		local remaining = max(0, essenceNextTick - now)
		frac = max(0, min(1, 1 - (remaining / essenceTickDur)))
	end
	return cur, maxE, frac
end

----------------------------------------------------------------
-- Power update — separated mode
----------------------------------------------------------------
-- PERF (2026-09-10): runeData used to be a fresh table PLUS a fresh
-- {pct=,ready=} sub-table for each of the 6 runes, reallocated on every call -
-- with the OnUpdate throttle above this still runs 20x/sec for the whole time
-- a DK is showing Runes. Hoisted to a module-level scratch table (6 reused
-- sub-tables, fields overwritten in place) so a steady-state update allocates
-- nothing.
local runeDataScratch = { {}, {}, {}, {}, {}, {} }

local function UpdateSepPower(def, rdb)
	if not activeSegs then return end
	local fillHoriz = (rdb.fillDirection or "HORIZONTAL") == "HORIZONTAL"

	if def.isRunes then
		for i = 1, 6 do
			local rd = runeDataScratch[i]
			local start, duration, runeReady = GetRuneCooldown(i)
			if runeReady then
				rd.pct, rd.ready = 1, true
			elseif start and duration and duration > 0 then
				rd.pct, rd.ready = (GetTime() - start) / duration, false
			else
				rd.pct, rd.ready = 0, false
			end
		end
		for i = 1, 6 do
			local seg = activeSegs[i]
			if seg then
				local rd = runeDataScratch[i]
				local r, g, b = GetBinaryColor(rd.ready, rdb)
				UpdateSegmentFill(seg, rd.pct, r, g, b, fillHoriz)
			end
		end
	elseif def.isStagger then
		local stagger = UnitStagger("player") or 0
		local maxHP = UnitHealthMax("player") or 1
		local sv = issecretvalue -- luacheck: ignore 113
		local staggerOk = not (sv and (sv(stagger) or sv(maxHP))) and maxHP > 0
		local r, g, b
		local filled = 0
		if staggerOk then
			r, g, b = GetStaggerColor(stagger, maxHP, rdb)
			filled = math.min(10, math.floor(stagger / maxHP * 10))
		else
			r, g, b = rdb.colorPausedR or 0.5, rdb.colorPausedG or 0.5, rdb.colorPausedB or 0.5
		end
		for i = 1, 10 do
			local seg = activeSegs[i]
			if seg then UpdateSegmentFill(seg, (i <= filled) and 1 or 0, r, g, b, fillHoriz) end
		end
	elseif def.isMaelstrom then
		local stacks = GetMaelstromStacks()
		local r, g, b = GetMaelstromColor(stacks, def.count, rdb)
		for i = 1, def.count do
			local seg = activeSegs[i]
			if seg then UpdateSegmentFill(seg, (i <= stacks) and 1 or 0, r, g, b, fillHoriz) end
		end
	elseif def.isEssence then
		-- Evoker Essence: full pips use the "Full" colour; the single recharging
		-- pip fills partially in the "Recharging" colour driven by the regen timer.
		local cur, maxE, frac = GetEssenceState()
		for i = 1, #activeSegs do
			local seg = activeSegs[i]
			if seg then
				if i <= maxE then
					seg:Show()
					if i <= cur then
						UpdateSegmentFill(seg, 1, rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB, fillHoriz)
					elseif i == cur + 1 and frac > 0 then
						UpdateSegmentFill(seg, frac, rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB, fillHoriz)
					else
						UpdateSegmentFill(seg, 0, rdb.colorDefaultR, rdb.colorDefaultG, rdb.colorDefaultB, fillHoriz)
					end
				else
					seg:Hide()
				end
			end
		end
		-- PERF (2026-09-10): removed - the unconditional ApplyVisibleLayout(rdb) at
		-- the end of this function already covers this branch too.
	elseif def.colorStyle == "binary" then
		-- Discrete, binary colour (non-Essence binary resources)
		local pt = GetCurrentPowerType()
		if not pt then return end
		local cur = UnitPower("player", pt)
		local maxRes = max(1, UnitPowerMax("player", pt))
		for i = 1, #activeSegs do
			local seg = activeSegs[i]
			if seg then
				if i <= maxRes then
					seg:Show()
					local on = (i <= cur)
					local r, g, b = GetBinaryColor(on, rdb)
					UpdateSegmentFill(seg, on and 1 or 0, r, g, b, fillHoriz)
				else
					seg:Hide()
				end
			end
		end
		-- PERF (2026-09-10): removed - the unconditional ApplyVisibleLayout(rdb) at
		-- the end of this function already covers this branch too.
	else
		-- Standard 3-colour discrete
		local pt = GetCurrentPowerType()
		if not pt then return end
		local cur = UnitPower("player", pt)
		local maxRes = max(1, UnitPowerMax("player", pt))
		local r, g, b = ApplyProcColor(def, rdb, GetStateColor(cur, maxRes, rdb))
		for i = 1, #activeSegs do
			local seg = activeSegs[i]
			if seg then
				if i <= maxRes then
					seg:Show()
					UpdateSegmentFill(seg, (i <= cur) and 1 or 0, r, g, b, fillHoriz)
				else
					seg:Hide()
				end
			end
		end
	end
	-- Resize the container to fit only the visible segments so the bar
	-- stays centered in the mover regardless of talent-based max power.
	ApplyVisibleLayout(rdb)
end

----------------------------------------------------------------
-- Power update — bar mode
----------------------------------------------------------------
local function UpdateBarPower(def, rdb)
	if not activeBar then return end
	local bf = activeBar.frame
	local barW = (rdb.barWidth or 150) - 2

	local fillPct, r, g, b
	local numDivisions

	if def.isRunes then
		local readyCount = 0
		for i = 1, 6 do
			local _, _, runeReady = GetRuneCooldown(i)
			if runeReady then readyCount = readyCount + 1 end
		end
		fillPct = readyCount / 6
		r, g, b = rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB
		numDivisions = 6
	elseif def.isStagger then
		if bf.staggerSB then
			bf.fill:Hide()
			local stagger = UnitStagger("player") or 0
			local maxHP = UnitHealthMax("player") or 1
			local sv = issecretvalue -- luacheck: ignore 113
			local staggerOk = not (sv and (sv(stagger) or sv(maxHP))) and maxHP > 0
			if staggerOk then
				bf.staggerSB:SetMinMaxValues(0, maxHP)
				cachedMaxHP = maxHP
			else
				bf.staggerSB:SetMinMaxValues(0, cachedMaxHP)
			end
			-- Native StatusBar interpolation (SetValue's 2nd arg, confirmed via
			-- Blizzard's own SimpleStatusBarAPIDocumentation.lua, not guessed) -
			-- glides toward the new value instead of snapping every 0.05s poll
			-- tick, which is what read as "clanky" - the poll rate itself was
			-- already fine (20Hz), the bar just never had anything smoothing
			-- between ticks. ExponentialEaseOut is a real Blizzard C-side
			-- animation, not a hand-rolled per-frame lerp - nothing here can
			-- drift or fight the next SetValue call the way a manual smoothing
			-- accumulator could.
			if Enum and Enum.StatusBarInterpolation and rdb.smoothBar then
				bf.staggerSB:SetValue(stagger, Enum.StatusBarInterpolation.ExponentialEaseOut)
			else
				bf.staggerSB:SetValue(stagger)
			end
			local r2, g2, b2
			if staggerOk then
				r2, g2, b2 = GetStaggerColor(stagger, maxHP, rdb)
			else
				r2, g2, b2 = rdb.colorPausedR or 0.5, rdb.colorPausedG or 0.5, rdb.colorPausedB or 0.5
			end
			bf.staggerSB:SetStatusBarColor(r2, g2, b2, 1)
			ApplyBarTicks(activeBar, 10, rdb)
		end
		return
	elseif def.isMaelstrom then
		local stacks = GetMaelstromStacks()
		fillPct = stacks / def.count
		r, g, b = GetMaelstromColor(stacks, def.count, rdb)
		numDivisions = def.count
	elseif def.isEssence then
		-- Smooth fill including the partial recharge of the pending essence.
		local cur, maxE, frac = GetEssenceState()
		fillPct = maxE > 0 and ((cur + frac) / maxE) or 0
		r, g, b = rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB
		numDivisions = maxE
	elseif def.colorStyle == "binary" then
		local pt = GetCurrentPowerType()
		if not pt then return end
		local cur = UnitPower("player", pt)
		local maxRes = max(1, UnitPowerMax("player", pt))
		fillPct = maxRes > 0 and (cur / maxRes) or 0
		r, g, b = rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB
		numDivisions = maxRes
	else
		local pt = GetCurrentPowerType()
		if not pt then return end
		local cur = UnitPower("player", pt)
		local maxRes = max(1, UnitPowerMax("player", pt))
		fillPct = maxRes > 0 and (cur / maxRes) or 0
		r, g, b = ApplyProcColor(def, rdb, GetStateColor(cur, maxRes, rdb))
		numDivisions = maxRes
	end

	bf.fill:SetWidth(max(0.1, barW * (fillPct or 0)))
	bf.fill:SetVertexColor(r, g, b, 1)
	if numDivisions then ApplyBarTicks(activeBar, numDivisions, rdb) end
end

local UpdateMonkStagger -- forward declaration (defined in stagger overlay section below)
local Rebuild -- forward declaration (defined below; UpdatePower may trigger a rebuild)

local function UpdatePower()
	if not activeKey then return end
	local gdb = GetGlobalDB()
	if not gdb or not gdb.enable then return end
	local def = DefByKey[activeBaseKey]
	if not def then return end
	-- Per-max resources: if the live maximum changed (e.g. a talent swap), the
	-- config variant changed too → rebuild against the new variant's frames.
	if def.perMaxConfig and GetConfigKey(activeBaseKey, def) ~= activeKey then
		Rebuild()
		return
	end
	local rdb = GetResourceDB(activeKey)
	if not rdb then return end

	if activeMode == "bar" then
		UpdateBarPower(def, rdb)
	else
		UpdateSepPower(def, rdb)
	end
	if def.isStagger then UpdateMonkStagger() end
end

----------------------------------------------------------------
-- Monk Stagger info overlay
----------------------------------------------------------------
local function ApplyMonkStaggerStyle()
	if not container then return end
	local db = GetMonkStaggerDB()
	if not db then return end
	local font = VT_FONT or "Fonts\\FRIZQT__.TTF"

	local tt = container.tickText
	if tt then
		tt:ClearAllPoints()
		if db.showTick then
			tt:SetFont(font, db.tickFontSize or 13, "OUTLINE")
			tt:SetTextColor(db.tickR or 1, db.tickG or 0.85, db.tickB or 0)
			local pt = db.tickAnchorPt or "CENTER"
			tt:SetPoint(pt, container, pt, db.tickOffsetX or 0, db.tickOffsetY or 10)
			tt:Show()
		else
			tt:Hide()
		end
	end

	local pt2 = container.pctText
	if pt2 then
		pt2:ClearAllPoints()
		if db.showPct then
			pt2:SetFont(font, db.pctFontSize or 13, "OUTLINE")
			pt2:SetTextColor(db.pctR or 1, db.pctG or 1, db.pctB or 1)
			local pt = db.pctAnchorPt or "CENTER"
			pt2:SetPoint(pt, container, pt, db.pctOffsetX or 0, db.pctOffsetY or -10)
			pt2:Show()
		else
			pt2:Hide()
		end
	end
end

UpdateMonkStagger = function()
	if not container then return end
	local db = GetMonkStaggerDB()
	if not db or not db.enable then
		if container.tickText then container.tickText:Hide() end
		if container.pctText then container.pctText:Hide() end
		return
	end
	local stagger = UnitStagger("player") or 0
	local maxHP = UnitHealthMax("player") or 1
	local sv = issecretvalue -- luacheck: ignore 113
	local staggerOk = not (sv and (sv(stagger) or sv(maxHP))) and maxHP > 0 and stagger > 0
	if not staggerOk then
		if container.tickText then container.tickText:Hide() end
		if container.pctText then container.pctText:Hide() end
		return
	end
	if db.showTick and container.tickText then
		container.tickText:SetText(FormatShortNumber(stagger / 10))
		container.tickText:Show()
	end
	if db.showPct and container.pctText then
		container.pctText:SetText(string.format("%.1f", stagger / maxHP * 100))
		container.pctText:Show()
	end
end

local function UpdateMonkStaggerState()
	if not container then return end
	local db = GetMonkStaggerDB()
	if not db or not db.enable or E.myclass ~= "MONK" then
		if container.tickText then container.tickText:Hide() end
		if container.pctText then container.pctText:Hide() end
		return
	end
	ApplyMonkStaggerStyle()
	UpdateMonkStagger()
end

----------------------------------------------------------------
-- Full rebuild
----------------------------------------------------------------
Rebuild = function()
	if not container then return end
	HideActive()

	local baseKey = GetCurrentResourceKey()
	if not baseKey then
		container:Hide()
		return
	end
	local def = DefByKey[baseKey]
	if not def then
		container:Hide()
		return
	end
	local cfgKey = GetConfigKey(baseKey, def)
	local rdb = GetResourceDB(cfgKey)
	if not rdb then
		container:Hide()
		return
	end

	activeBaseKey = baseKey
	activeKey = cfgKey
	activeMode = rdb.mode or "separated"

	-- Start the essence recharge timer fresh whenever the display is (re)built.
	if def.isEssence then ResetEssenceState() end

	if activeMode == "bar" then
		activeBar = GetOrCreateBar(cfgKey)
		LayoutBar(cfgKey, def, rdb)
	else
		activeSegs = GetOrCreateSegs(cfgKey, def)
		LayoutSegs(cfgKey, def, rdb)
	end

	UpdatePower()
end

local function RefreshActive()
	if not activeKey then return end
	local def = DefByKey[activeBaseKey]
	if not def then return end
	local rdb = GetResourceDB(activeKey)
	if not rdb then return end
	local newMode = rdb.mode or "separated"

	if newMode ~= activeMode then
		Rebuild()
		return
	end
	if activeMode == "bar" then
		LayoutBar(activeKey, def, rdb)
	else
		LayoutSegs(activeKey, def, rdb)
	end
	UpdatePower()
end

----------------------------------------------------------------
-- Events
----------------------------------------------------------------
local eventFrame

-- Blizzard's tracked-buff items update from their own UNIT_AURA handling, which may run after ours
-- for the same event, so the Cooldown Manager read is repeated once shortly after.
local procRecheckQueued = false

local function QueueProcRecheck()
	if procRecheckQueued then return end
	procRecheckQueued = true
	C_Timer.After(0.2, function()
		procRecheckQueued = false
		local def = DefByKey[activeBaseKey]
		if not (def and def.procAuras and ShouldShow()) then return end
		local ok, changed = pcall(RefreshProcActive, def)
		if not ok then
			ReportProcError(changed)
		elseif changed then
			UpdatePower()
		end
	end)
end

local function RegisterEvents()
	if not eventFrame then return end
	-- RegisterEvent is protected during combat lockdown in WoW 12.x.
	if InCombatLockdown() then return end
	eventFrame:UnregisterAllEvents()
	eventFrame:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
	eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
	eventFrame:RegisterEvent("UPDATE_SHAPESHIFT_FORM")

	local key = GetCurrentResourceKey()
	local def = key and DefByKey[key]
	if def and def.isRunes then
		eventFrame:RegisterEvent("RUNE_POWER_UPDATE")
	elseif def and def.isStagger then
		eventFrame:RegisterUnitEvent("UNIT_MAXHEALTH", "player") -- still cache max HP for UpdateBarPower fallback
	elseif def and def.isMaelstrom then
		eventFrame:RegisterUnitEvent("UNIT_AURA", "player")
	elseif key then
		eventFrame:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
		eventFrame:RegisterUnitEvent("UNIT_MAXPOWER", "player")
		if def and def.procAuras then eventFrame:RegisterUnitEvent("UNIT_AURA", "player") end
	end
end

-- PERF (2026-09-10): raw per-frame OnUpdate ran UpdatePower() at uncapped
-- framerate (up to 144+/sec) for the entire time a Rune/Stagger/Essence bar is
-- shown - effectively all playtime on those specs. Throttled to 20Hz via an
-- elapsed-time accumulator: visually indistinguishable (stagger ticks and rune
-- cooldown sweeps don't need sub-50ms precision) while cutting the call rate,
-- and everything it triggers (table allocation, SetPoint/SetSize reflow,
-- string formatting), by 3-7x depending on framerate. UpdatePower() itself is
-- untouched - this only changes how OFTEN it's invoked, not what it does.
local RESOURCE_POLL_INTERVAL = 0.05

local function Update()
	if not container then return end
	RegisterEvents()

	local key = GetCurrentResourceKey()
	local def = key and DefByKey[key]
	if def and def.procAuras then
		RefreshProcActive(def)
	else
		procActive = false
	end
	-- Runes and stagger need OnUpdate polling — UnitStagger/GetRuneCooldown return
	-- secret values when called from a UNIT_AURA event fired in tainted combat context.
	-- Essence polls too so its recharging pip animates smoothly between power events.
	if def and (def.isRunes or def.isStagger or def.isEssence) then
		local elapsed = 0
		container:SetScript("OnUpdate", function(_, delta)
			elapsed = elapsed + delta
			if elapsed < RESOURCE_POLL_INTERVAL then return end
			elapsed = 0
			if ShouldShow() then UpdatePower() end
		end)
	else
		container:SetScript("OnUpdate", nil)
	end

	if ShouldShow() then
		container:Show()
		Rebuild()
	else
		container:Hide()
	end
	UpdateMonkStaggerState()
end

----------------------------------------------------------------
-- Options helpers
----------------------------------------------------------------
local function MakeColorArgs(def, rdb_fn, isDisabled, startOrder, isActive)
	local o = startOrder or 30
	local args = { colorHeader = { order = o, type = "header", name = "Colors" } }
	o = o + 1
	local s = def.colorStyle or "standard"

	if s == "stagger" then
		args.colorLow = {
			order = o,
			type = "color",
			name = "Low",
			desc = "Below 30% stagger.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.9, 0.1, 0.1 end
				return d.colorDefaultR, d.colorDefaultG, d.colorDefaultB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorDefaultR, d.colorDefaultG, d.colorDefaultB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorMedium = {
			order = o,
			type = "color",
			name = "Medium",
			desc = "30–60% stagger.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 1.0, 0.65, 0.0 end
				return d.colorNearMaxR, d.colorNearMaxG, d.colorNearMaxB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorNearMaxR, d.colorNearMaxG, d.colorNearMaxB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorHigh = {
			order = o,
			type = "color",
			name = "High",
			desc = "Above 60% stagger.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.0, 1.0, 0.0 end
				return d.colorMaxR, d.colorMaxG, d.colorMaxB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorMaxR, d.colorMaxG, d.colorMaxB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorPaused = {
			order = o,
			type = "color",
			name = "Paused / None",
			desc = "No active stagger.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.5, 0.5, 0.5 end
				return d.colorPausedR or 0.5, d.colorPausedG or 0.5, d.colorPausedB or 0.5
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorPausedR, d.colorPausedG, d.colorPausedB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorOver100 = {
			order = o,
			type = "color",
			name = "Over 100%",
			desc = "Stagger pool exceeds max HP (bar shows full; colour signals danger).",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 1.0, 0.2, 0.2 end
				return d.colorOver100R or 1.0, d.colorOver100G or 0.2, d.colorOver100B or 0.2
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorOver100R, d.colorOver100G, d.colorOver100B = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorOver150 = {
			order = o,
			type = "color",
			name = "Over 150%",
			desc = "Stagger pool exceeds 1.5× max HP.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.8, 0.1, 0.8 end
				return d.colorOver150R or 0.8, d.colorOver150G or 0.1, d.colorOver150B or 0.8
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorOver150R, d.colorOver150G, d.colorOver150B = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorOver200 = {
			order = o,
			type = "color",
			name = "Over 200%",
			desc = "Stagger pool exceeds 2× max HP. Stagger has no hard cap, so this can keep happening on sustained heavy hits.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 1.0, 1.0, 1.0 end
				return d.colorOver200R or 1.0, d.colorOver200G or 1.0, d.colorOver200B or 1.0
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorOver200R, d.colorOver200G, d.colorOver200B = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
	elseif s == "binary" then
		args.colorMin = {
			order = o,
			type = "color",
			name = def.colorMinLabel or "Off",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.9, 0.1, 0.1 end
				return d.colorDefaultR, d.colorDefaultG, d.colorDefaultB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorDefaultR, d.colorDefaultG, d.colorDefaultB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorMax = {
			order = o,
			type = "color",
			name = def.colorMaxLabel or "On",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.0, 1.0, 0.0 end
				return d.colorMaxR, d.colorMaxG, d.colorMaxB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorMaxR, d.colorMaxG, d.colorMaxB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
	else -- standard (including Maelstrom)
		local nearMaxLabel = def.isMaelstrom and "5+ Stacks (Spendable)" or "Near Max"
		local nearMaxDesc = def.isMaelstrom and "5 or more stacks (can be spent on instant casts)." or "One below maximum."
		args.colorDefault = {
			order = o,
			type = "color",
			name = "Default",
			desc = def.isMaelstrom and "1–4 stacks." or "Below near-max.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.9, 0.1, 0.1 end
				return d.colorDefaultR, d.colorDefaultG, d.colorDefaultB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorDefaultR, d.colorDefaultG, d.colorDefaultB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorNearMax = {
			order = o,
			type = "color",
			name = nearMaxLabel,
			desc = nearMaxDesc,
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 1.0, 0.65, 0.0 end
				return d.colorNearMaxR, d.colorNearMaxG, d.colorNearMaxB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorNearMaxR, d.colorNearMaxG, d.colorNearMaxB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		o = o + 1
		args.colorMax = {
			order = o,
			type = "color",
			name = "Max",
			desc = def.isMaelstrom and "10 stacks." or "All resources full.",
			disabled = isDisabled,
			get = function()
				local d = rdb_fn()
				if not d then return 0.0, 1.0, 0.0 end
				return d.colorMaxR, d.colorMaxG, d.colorMaxB
			end,
			set = function(_, r, g, b)
				local d = rdb_fn()
				if d then
					d.colorMaxR, d.colorMaxG, d.colorMaxB = r, g, b
				end
				if isActive() then UpdatePower() end
			end,
		}
		if def.procAuras then
			o = o + 1
			args.procEnable = {
				order = o,
				type = "toggle",
				name = def.procLabel .. " Color",
				desc = "Recolor the bar while the " .. def.procLabel .. " proc (your next spender is free) is up.",
				disabled = isDisabled,
				get = function()
					local d = rdb_fn()
					return d and d.procEnable ~= false
				end,
				set = function(_, v)
					local d = rdb_fn()
					if d then d.procEnable = v end
					if isActive() then UpdatePower() end
				end,
			}
			o = o + 1
			args.colorProc = {
				order = o,
				type = "color",
				name = def.procLabel .. " Proc",
				desc = "Bar color while the " .. def.procLabel .. " proc is up. Overrides Default / Near Max / Max.",
				disabled = function()
					local d = rdb_fn()
					return isDisabled() or not (d and d.procEnable ~= false)
				end,
				get = function()
					local d = rdb_fn()
					if not d then return 0.35, 0.65, 1.0 end
					return d.colorProcR or 0.35, d.colorProcG or 0.65, d.colorProcB or 1.0
				end,
				set = function(_, r, g, b)
					local d = rdb_fn()
					if d then
						d.colorProcR, d.colorProcG, d.colorProcB = r, g, b
					end
					if isActive() then UpdatePower() end
				end,
			}
		end
	end
	return args
end

local function MakeResourceGroup(def, orderIdx)
	local key = def.key
	-- For per-max resources, which max value the options panel is currently editing.
	local function curEditMax()
		if not def.perMaxConfig then return nil end
		if not editMax[key] then
			local m
			if activeBaseKey == key then m = GetResourceMax(def) end
			editMax[key] = (m and m > 0) and m or 5
		end
		return editMax[key]
	end
	local function cfgKey() return GetConfigKey(key, def, curEditMax()) end
	local function rdb() return GetResourceDB(cfgKey()) end
	-- True when the config being edited is the one currently displayed (live refresh).
	local function isActive() return activeKey == cfgKey() end
	local function isDisabled()
		local gdb = GetGlobalDB()
		return not (gdb and gdb.enable)
	end
	local function isBar()
		local d = rdb()
		return d and (d.mode or "separated") == "bar"
	end

	local gArgs = {
		mode = {
			order = 0,
			type = "select",
			name = "Display Mode",
			values = { bar = "Bar", separated = "Segments" },
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.mode or "separated")
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.mode = v end
				if isActive() then RefreshActive() end
			end,
		},
		barWidth = {
			order = 1,
			type = "range",
			name = "Bar Width",
			min = 20,
			max = 600,
			step = 0.1,
			hidden = function() return not isBar() end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.barWidth or 150)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.barWidth = v end
				if isActive() then RefreshActive() end
			end,
		},
		barHeight = {
			order = 2,
			type = "range",
			name = "Bar Height",
			min = 4,
			max = 100,
			step = 0.1,
			hidden = function() return not isBar() end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.barHeight or 16)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.barHeight = v end
				if isActive() then RefreshActive() end
			end,
		},
		showTicks = {
			order = 3,
			type = "toggle",
			name = "Show Tick Marks",
			desc = "Draw dividing lines inside the bar at each resource increment.",
			hidden = function() return not isBar() end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.showTicks ~= false)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.showTicks = v end
				if isActive() then UpdatePower() end
			end,
		},
		smoothBar = {
			order = 3.5,
			type = "toggle",
			name = "Smooth Bar",
			desc = "Glide toward each new value instead of snapping instantly. Stagger-only.",
			hidden = function() return not def.isStagger end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.smoothBar ~= false)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.smoothBar = v end
			end,
		},
		widthOpt = {
			order = 4,
			type = "range",
			name = "Segment Width",
			min = 4,
			max = 100,
			step = 0.1,
			hidden = isBar,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and d.width
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.width = v end
				if isActive() then RefreshActive() end
			end,
		},
		heightOpt = {
			order = 5,
			type = "range",
			name = "Segment Height",
			min = 4,
			max = 100,
			step = 0.1,
			hidden = isBar,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and d.height
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.height = v end
				if isActive() then RefreshActive() end
			end,
		},
		spacing = {
			order = 6,
			type = "range",
			name = "Spacing",
			min = 0,
			max = 20,
			step = 0.1,
			desc = "Pixel gap between segments (visual gap = spacing + 2 border pixels).",
			hidden = isBar,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and d.spacing
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.spacing = v end
				if isActive() then RefreshActive() end
			end,
		},
		showLabel = {
			order = 7,
			type = "toggle",
			name = "Show Number Labels",
			hidden = isBar,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and d.showLabel
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.showLabel = v end
				if isActive() then RefreshActive() end
			end,
		},
		orientation = {
			order = 8,
			type = "select",
			name = "Layout Orientation",
			desc = "Direction segments are arranged.",
			values = { HORIZONTAL = "Horizontal", VERTICAL = "Vertical" },
			hidden = isBar,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and d.orientation
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.orientation = v end
				if isActive() then RefreshActive() end
			end,
		},
		fillDirection = {
			order = 9,
			type = "select",
			name = "Fill Direction",
			desc = "Direction the fill grows within each segment (independent of layout orientation).",
			hidden = isBar,
			disabled = isDisabled,
			values = { HORIZONTAL = "Horizontal (left → right)", VERTICAL = "Vertical (bottom → top)" },
			get = function()
				local d = rdb()
				return d and (d.fillDirection or "HORIZONTAL")
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.fillDirection = v end
				if isActive() then RefreshActive() end
			end,
		},
		-- ── Label text position ────────────────────────────────────────
		labelPosHeader = {
			order = 20,
			type = "header",
			name = "Label Text Position",
			hidden = function() return isBar() or not (rdb() and rdb().showLabel) end,
		},
		labelAnchor = {
			order = 21,
			type = "select",
			name = "Label Anchor",
			desc = "Which corner/edge of the segment the number label is anchored to.",
			hidden = function() return isBar() or not (rdb() and rdb().showLabel) end,
			disabled = isDisabled,
			values = ANCHORS9,
			get = function()
				local d = rdb()
				return d and (d.labelAnchor or "CENTER")
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.labelAnchor = v end
				if isActive() then RefreshActive() end
			end,
		},
		labelOffsetX = {
			order = 22,
			type = "range",
			name = "Label X Offset",
			min = -50,
			max = 50,
			step = 0.1,
			hidden = function() return isBar() or not (rdb() and rdb().showLabel) end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.labelOffsetX or 0)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.labelOffsetX = v end
				if isActive() then RefreshActive() end
			end,
		},
		labelOffsetY = {
			order = 23,
			type = "range",
			name = "Label Y Offset",
			min = -50,
			max = 50,
			step = 0.1,
			hidden = function() return isBar() or not (rdb() and rdb().showLabel) end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.labelOffsetY or 0)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.labelOffsetY = v end
				if isActive() then RefreshActive() end
			end,
		},
		labelFontSize = {
			order = 24,
			type = "range",
			name = "Label Font Size",
			min = 4,
			max = 32,
			step = 0.1,
			hidden = function() return isBar() or not (rdb() and rdb().showLabel) end,
			disabled = isDisabled,
			get = function()
				local d = rdb()
				return d and (d.labelFontSize or 10)
			end,
			set = function(_, v)
				local d = rdb()
				if d then d.labelFontSize = v end
				if isActive() then RefreshActive() end
			end,
		},
	}

	-- Per-max variant selector (combo points, chi, essence): choose which
	-- max-count profile to edit. Labels/range come from the resource def so the
	-- same mechanism serves each resource whose max can change via talents.
	if def.perMaxConfig then
		local low = def.perMaxLow or 5
		local defHi = def.perMaxHi or 8
		local noun = def.perMaxNoun or "points"
		gArgs.maxVariant = {
			order = -1,
			type = "select",
			name = def.perMaxLabel or "Max Combo Points",
			desc = "Resource maximum this profile applies to. Talents can raise your max; "
				.. "at runtime the profile matching your current max is shown automatically. "
				.. "A newly reached max starts as a copy of your existing settings.",
			disabled = isDisabled,
			values = function()
				local vals = {}
				local liveMax = (activeBaseKey == key) and GetResourceMax(def) or 0
				local hi = max(defHi, liveMax)
				for n = low, hi do
					vals[n] = n .. " " .. noun .. ((n == liveMax) and " (current)" or "")
				end
				return vals
			end,
			get = function() return curEditMax() end,
			set = function(_, v) editMax[key] = v end,
		}
	end

	for k, v in pairs(MakeColorArgs(def, rdb, isDisabled, 30, isActive)) do
		gArgs[k] = v
	end

	-- inline=true removed (2026-09-08): was correct for the old flat single-page
	-- layout (every resource rendered as its own inline box on one continuous
	-- page), but the outer group now uses childGroups="tab" (this session's
	-- options revamp) - AceConfig does NOT give inline=true children their own
	-- tab, it renders them all stacked directly on whatever page is current
	-- instead. Confirmed live: this produced exactly "no tabs, list overflows
	-- past the options frame" - every resource's full option set dumped
	-- one after another with no tab selector at all. Removing inline lets each
	-- resource become a real, separate tab, matching the parent's own intent.
	return { order = 10 + orderIdx, type = "group", name = def.label, args = gArgs }
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "classResources",
	debugLabel = "Class Resources",
	init = function()
		container = CreateFrame("Frame", "VT_ClassResourcesFrame", E.UIParent)
		container:SetSize(200, 28)
		container:SetPoint("CENTER", E.UIParent, "CENTER", 0, -150)
		container:Hide()

		E:CreateMover(container, "VTClassResourcesMover", "ValuTools: Class Resources", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		if E.myclass == "MONK" then
			-- textCarrier is a child of container with a much higher frame level so its
			-- FontStrings render above the segment child frames (which sit at container+1).
			local textCarrier = CreateFrame("Frame", nil, container)
			textCarrier:SetAllPoints()
			textCarrier:SetFrameLevel(container:GetFrameLevel() + 100)
			container.textCarrier = textCarrier

			local tt = textCarrier:CreateFontString(nil, "OVERLAY")
			tt:SetFontObject(NumberFontNormal)
			tt:Hide()
			container.tickText = tt

			local pt = textCarrier:CreateFontString(nil, "OVERLAY")
			pt:SetFontObject(NumberFontNormal)
			pt:Hide()
			container.pctText = pt
		end

		eventFrame = CreateFrame("Frame")
		eventFrame:SetScript("OnEvent", function(_, event, unit)
			-- BUG (fixed): this whole handler had no pcall protection anywhere in
			-- the file - the one module in this addon missing it (see CLAUDE.md's
			-- "Common Patterns" section; every other module wraps its OnEvent body).
			-- An uncaught throw anywhere in the UpdatePower chain (stagger/essence/
			-- Maelstrom/rune reads) wouldn't just break this module for that tick -
			-- per this addon's own documented taint-cascade lessons, it could
			-- poison unrelated Blizzard code for the rest of that tick too.
			local ok, err = pcall(function()
				if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
					-- Refresh cachedMaxHP on world entry (UnitHealthMax may be non-secret here)
					local hp = UnitHealthMax("player")
					if hp and not (issecretvalue and issecretvalue(hp)) then -- luacheck: ignore 113
						cachedMaxHP = (hp > 0) and hp or 1
					end
					C_Timer.After(0.5, Update)
				elseif event == "UPDATE_SHAPESHIFT_FORM" then
					C_Timer.After(0.1, Update)
				else
					if unit and unit ~= "player" then return end
					-- Cache max HP when available as a plain value
					if event == "UNIT_MAXHEALTH" then
						local hp = UnitHealthMax("player")
						if hp and not (issecretvalue and issecretvalue(hp)) then -- luacheck: ignore 113
							cachedMaxHP = (hp > 0) and hp or 1
						end
					end
					if event == "UNIT_AURA" then
						local procDef = DefByKey[activeBaseKey]
						if procDef and procDef.procAuras then
							QueueProcRecheck()
							if not RefreshProcActive(procDef) then return end
						end
					end
					if ShouldShow() then
						UpdatePower()
					elseif container then
						container:Hide()
					end
				end
			end)
			if not ok then VT:DebugPrint("classResources", "|cffff0000VT ClassResources:|r " .. tostring(err)) end
		end)

		RegisterEvents()
	end,

	update = Update,

	options = function(args)
		args.classResources = {
			order = 60,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon("Class Resources", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\UnitFrames.tga"),
			args = {
				-- Restructured into tabs (2026-09-08, options revamp): a General
				-- tab for the shared enable/form-restriction settings, then one
				-- tab per resource type - each was already its own MakeResourceGroup
				-- sub-group, so childGroups="tab" on this outer group is enough to
				-- turn them into real tabs on its own.
				general = {
					order = 0,
					type = "group",
					name = "General",
					args = {
						header = { order = 0, type = "header", name = "Class Resources" },
						desc = {
							order = 1,
							type = "description",
							name = "Standalone class resource display. Each resource type is configured independently.\n"
								.. "Only the active resource for your current spec is shown at runtime. Position with /moveui.\n"
								.. "Note: segment spacing=0 gives 2px visual gap (both 1px borders touching).\n",
						},
						enable = {
							order = 2,
							type = "toggle",
							name = "Enable",
							get = function()
								local gdb = GetGlobalDB()
								return gdb and gdb.enable
							end,
							set = function(_, v)
								local gdb = GetGlobalDB()
								if gdb then gdb.enable = v end
								Update()
							end,
						},
						formRestrict = {
							order = 3,
							type = "toggle",
							name = "Only Show in Relevant Form",
							desc = "For Druids: only show combo points while in cat form.",
							hidden = function() return E.myclass ~= "DRUID" end,
							disabled = function()
								local gdb = GetGlobalDB()
								return not (gdb and gdb.enable)
							end,
							get = function()
								local gdb = GetGlobalDB()
								return gdb and gdb.formRestrict
							end,
							set = function(_, v)
								local gdb = GetGlobalDB()
								if gdb then gdb.formRestrict = v end
								Update()
							end,
						},
					},
				},
			},
		}
		for i, def in ipairs(ResourceDefs) do
			args.classResources.args["res_" .. def.key:lower()] = MakeResourceGroup(def, i)
		end

		-- ── Monk Stagger info overlay (Monk-only) ─────────────────────────────
		local function msdb() return GetMonkStaggerDB() end
		local function msEnabled()
			local d = msdb()
			return d and d.enable
		end
		-- inline=true removed for the same reason as MakeResourceGroup above -
		-- this is a sibling under the now-tabbed args.classResources, not a
		-- section nested inside one page.
		args.classResources.args.monkStaggerGroup = {
			order = 200,
			type = "group",
			name = "Monk Stagger Info",
			hidden = function() return E.myclass ~= "MONK" end,
			args = {
				msDesc = {
					order = 0,
					type = "description",
					name = "Displays stagger tick damage (pool/10) and stagger % overlaid on the stagger bar. "
						.. "Use anchor + offset to position each text relative to the bar. "
						.. "Texts hide automatically when stagger pool is zero.\n",
				},
				msEnable = {
					order = 1,
					type = "toggle",
					name = "Enable",
					get = function()
						local d = msdb()
						return d and d.enable
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.enable = v end
						UpdateMonkStaggerState()
					end,
				},
				-- ── Tick damage ────────────────────────────────────────────
				tickHeader = {
					order = 10,
					type = "header",
					name = "Tick Damage",
					hidden = function() return not msEnabled() end,
				},
				showTick = {
					order = 11,
					type = "toggle",
					name = "Show",
					hidden = function() return not msEnabled() end,
					get = function()
						local d = msdb()
						return d and d.showTick ~= false
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.showTick = v end
						ApplyMonkStaggerStyle()
					end,
				},
				tickFontSize = {
					order = 12,
					type = "range",
					name = "Font Size",
					min = 6,
					max = 32,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showTick ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.tickFontSize or 13)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.tickFontSize = v end
						ApplyMonkStaggerStyle()
					end,
				},
				tickColor = {
					order = 13,
					type = "color",
					name = "Color",
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showTick ~= false)
					end,
					get = function()
						local d = msdb()
						if not d then return 1, 0.85, 0 end
						return d.tickR or 1, d.tickG or 0.85, d.tickB or 0
					end,
					set = function(_, r, g, b)
						local d = msdb()
						if d then
							d.tickR, d.tickG, d.tickB = r, g, b
						end
						ApplyMonkStaggerStyle()
					end,
				},
				tickAnchorPt = {
					order = 14,
					type = "select",
					name = "Anchor",
					values = ANCHORS9,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showTick ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.tickAnchorPt or "CENTER")
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.tickAnchorPt = v end
						ApplyMonkStaggerStyle()
					end,
				},
				tickOffsetX = {
					order = 15,
					type = "range",
					name = "X Offset",
					min = -200,
					max = 200,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showTick ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.tickOffsetX or 0)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.tickOffsetX = v end
						ApplyMonkStaggerStyle()
					end,
				},
				tickOffsetY = {
					order = 16,
					type = "range",
					name = "Y Offset",
					min = -200,
					max = 200,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showTick ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.tickOffsetY or 10)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.tickOffsetY = v end
						ApplyMonkStaggerStyle()
					end,
				},
				-- ── Stagger percent ────────────────────────────────────────
				pctHeader = {
					order = 20,
					type = "header",
					name = "Stagger Percent",
					hidden = function() return not msEnabled() end,
				},
				showPct = {
					order = 21,
					type = "toggle",
					name = "Show",
					hidden = function() return not msEnabled() end,
					get = function()
						local d = msdb()
						return d and d.showPct ~= false
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.showPct = v end
						ApplyMonkStaggerStyle()
					end,
				},
				pctFontSize = {
					order = 22,
					type = "range",
					name = "Font Size",
					min = 6,
					max = 32,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showPct ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.pctFontSize or 13)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.pctFontSize = v end
						ApplyMonkStaggerStyle()
					end,
				},
				pctColor = {
					order = 23,
					type = "color",
					name = "Color",
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showPct ~= false)
					end,
					get = function()
						local d = msdb()
						if not d then return 1, 1, 1 end
						return d.pctR or 1, d.pctG or 1, d.pctB or 1
					end,
					set = function(_, r, g, b)
						local d = msdb()
						if d then
							d.pctR, d.pctG, d.pctB = r, g, b
						end
						ApplyMonkStaggerStyle()
					end,
				},
				pctAnchorPt = {
					order = 24,
					type = "select",
					name = "Anchor",
					values = ANCHORS9,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showPct ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.pctAnchorPt or "CENTER")
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.pctAnchorPt = v end
						ApplyMonkStaggerStyle()
					end,
				},
				pctOffsetX = {
					order = 25,
					type = "range",
					name = "X Offset",
					min = -200,
					max = 200,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showPct ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.pctOffsetX or 0)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.pctOffsetX = v end
						ApplyMonkStaggerStyle()
					end,
				},
				pctOffsetY = {
					order = 26,
					type = "range",
					name = "Y Offset",
					min = -200,
					max = 200,
					step = 0.1,
					hidden = function()
						local d = msdb()
						return not (msEnabled() and d and d.showPct ~= false)
					end,
					get = function()
						local d = msdb()
						return d and (d.pctOffsetY or -10)
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.pctOffsetY = v end
						ApplyMonkStaggerStyle()
					end,
				},
			},
		}
	end,
})
