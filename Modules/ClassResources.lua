local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local UnitPower = UnitPower
local UnitPowerMax = UnitPowerMax
local UnitStagger = UnitStagger
local UnitHealthMax = UnitHealthMax
local GetRuneCooldown = GetRuneCooldown
local GetShapeshiftForm = GetShapeshiftForm
local GetSpecialization = GetSpecialization
local GetTime = GetTime
local max = math.max
local ipairs = ipairs

-- Maelstrom Weapon (Enhancement Shaman aura stack)
local MAELSTROM_SPELL_ID = 344179

local function GetMaelstromStacks()
	if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
		local aura = C_UnitAuras.GetPlayerAuraBySpellID(MAELSTROM_SPELL_ID)
		if aura then return aura.applications or 0 end
	end
	-- Fallback: AuraUtil name scan
	if AuraUtil and AuraUtil.FindAuraByName then
		local _, _, count = AuraUtil.FindAuraByName("Maelstrom Weapon", "player", "HELPFUL")
		if count then return count end
	end
	return 0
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
	{ key = "CHI", count = 5, label = "Monk: Chi", colorStyle = "standard" },
	{ key = "HOLYPOWER", count = 5, label = "Paladin: Holy Power", colorStyle = "standard" },
	{ key = "SOULSHARDS", count = 5, label = "Warlock: Soul Shards", colorStyle = "standard" },
	{ key = "ARCANECHARGES", count = 4, label = "Mage: Arcane Charges", colorStyle = "standard" },
	{ key = "ESSENCE", count = 6, label = "Evoker: Essence", colorStyle = "binary", colorMinLabel = "Recharging", colorMaxLabel = "Full" },
	{ key = "COMBOPOINTS", count = 8, label = "Rogue/Druid: Combo Points", colorStyle = "standard" },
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
	PowerMap.ROGUE = { resourceKey = "COMBOPOINTS", powerType = PT.ComboPoints }
	PowerMap.DRUID = { resourceKey = "COMBOPOINTS", powerType = PT.ComboPoints, formRestrict = 2 }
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
	-- Suppress PERIODIC_DAMAGE_PLAYER floating combat text (stagger ticks)
	blockBattleText = true,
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
	return entry
end

----------------------------------------------------------------
-- Runtime resolution
----------------------------------------------------------------
local function GetCurrentResourceKey()
	local base = PowerMap[E.myclass]
	if not base then return nil end
	if base.specMap then
		local spec = GetSpecialization and GetSpecialization()
		local info = spec and base.specMap[spec]
		return info and info.resourceKey
	end
	return base.resourceKey
end

local function GetCurrentPowerType()
	local base = PowerMap[E.myclass]
	if not base then return nil end
	if base.specMap then
		local spec = GetSpecialization and GetSpecialization()
		local info = spec and base.specMap[spec]
		return info and info.powerType
	end
	return base.powerType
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

local function GetStaggerColor(pct, rdb)
	if not rdb then return 0.5, 0.5, 0.5 end
	if pct <= 0 then return rdb.colorPausedR or 0.5, rdb.colorPausedG or 0.5, rdb.colorPausedB or 0.5 end
	if pct >= 60 then return rdb.colorMaxR, rdb.colorMaxG, rdb.colorMaxB end
	if pct >= 30 then return rdb.colorNearMaxR, rdb.colorNearMaxG, rdb.colorNearMaxB end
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
local origCombatTextOnEvent -- saved original function when hook is installed
local combatTextHookedFrame -- frame whose GetScript was hooked (for restoration)
local origCombatTextAddMessage -- saved when Method 3 (CombatText_AddMessage) is used
local combatTextHookDone = false -- true only when a real hook is installed (NOT the sentinel)

-- Stagger spell IDs (Light / Moderate / Heavy Stagger periodic bleed)
local STAGGER_SPELLS = { [124273] = true, [124274] = true, [124275] = true }
local staggerSuppressUntil = 0 -- suppress combat text until this GetTime() value
local clueFrame -- COMBAT_LOG_EVENT_UNFILTERED listener
local segCache = {} -- [key] = { seg, ... }
local barCache = {} -- [key] = { frame, fill, ticks={} }

local activeKey = nil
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
				local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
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
-- Power update — separated mode
----------------------------------------------------------------
local function UpdateSepPower(def, rdb)
	if not activeSegs then return end
	local fillHoriz = (rdb.fillDirection or "HORIZONTAL") == "HORIZONTAL"

	if def.isRunes then
		local runeData = {}
		for i = 1, 6 do
			local start, duration, runeReady = GetRuneCooldown(i)
			if runeReady then
				runeData[i] = { pct = 1, ready = true }
			elseif start and duration and duration > 0 then
				runeData[i] = { pct = (GetTime() - start) / duration }
			else
				runeData[i] = { pct = 0 }
			end
		end
		for i = 1, 6 do
			local seg = activeSegs[i]
			if seg then
				local rd = runeData[i]
				local r, g, b = GetBinaryColor(rd.ready, rdb)
				UpdateSegmentFill(seg, rd.pct, r, g, b, fillHoriz)
			end
		end
	elseif def.isStagger then
		local stagger = UnitStagger("player") or 0
		local maxHP = max(1, UnitHealthMax("player") or 1)
		local pct = stagger / maxHP * 100
		local r, g, b = GetStaggerColor(pct, rdb)
		local filled = floor(pct / 10)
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
	elseif def.colorStyle == "binary" then
		-- Essence and similar: discrete, binary colour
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
		ApplyVisibleLayout(rdb)
	else
		-- Standard 3-colour discrete
		local pt = GetCurrentPowerType()
		if not pt then return end
		local cur = UnitPower("player", pt)
		local maxRes = max(1, UnitPowerMax("player", pt))
		local r, g, b = GetStateColor(cur, maxRes, rdb)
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
		local stagger = UnitStagger("player") or 0
		local maxHP = max(1, UnitHealthMax("player") or 1)
		local pct = stagger / maxHP * 100
		fillPct = stagger / maxHP
		r, g, b = GetStaggerColor(pct, rdb)
		numDivisions = 10
	elseif def.isMaelstrom then
		local stacks = GetMaelstromStacks()
		fillPct = stacks / def.count
		r, g, b = GetMaelstromColor(stacks, def.count, rdb)
		numDivisions = def.count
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
		r, g, b = GetStateColor(cur, maxRes, rdb)
		numDivisions = maxRes
	end

	bf.fill:SetWidth(max(0.1, barW * (fillPct or 0)))
	bf.fill:SetVertexColor(r, g, b, 1)
	if numDivisions then ApplyBarTicks(activeBar, numDivisions, rdb) end
end

local UpdateMonkStagger -- forward declaration (defined in stagger overlay section below)

local function UpdatePower()
	if not activeKey then return end
	local gdb = GetGlobalDB()
	if not gdb or not gdb.enable then return end
	local def = DefByKey[activeKey]
	if not def then return end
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
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"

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
	-- Hide texts when stagger pool is zero (nothing to display)
	if stagger <= 0 then
		if container.tickText then container.tickText:Hide() end
		if container.pctText then container.pctText:Hide() end
		return
	end
	local maxHP = max(1, UnitHealthMax("player") or 1)
	if db.showTick and container.tickText then
		container.tickText:SetText(FormatShortNumber(stagger / 10))
		container.tickText:Show()
	end
	if db.showPct and container.pctText then
		container.pctText:SetText(string.format("%.1f", stagger / maxHP * 100))
		container.pctText:Show()
	end
end

local function MakeStaggerWrapper(origFn)
	-- Our clueFrame fires before CombatText (reordered at hook-install time), so
	-- staggerSuppressUntil is already set when this wrapper runs for the same event.
	-- No CombatLogGetCurrentEventInfo() here — avoids tainted-value errors in WoW 12.x.
	return function(self, event, ...)
		if event == "COMBAT_LOG_EVENT_UNFILTERED" and GetTime() < staggerSuppressUntil then
			return -- suppress: stagger was detected by our clueFrame handler (fired first)
		end
		return origFn(self, event, ...)
	end
end

local function TryInstallCombatTextHook()
	if combatTextHookDone then return end

	-- Reorder CLUE dispatch: unregister CombatText then re-register it so our clueFrame
	-- fires FIRST for the same CLUE event, ensuring staggerSuppressUntil is set before
	-- any CombatText_AddMessage wrapper or wrapped OnEvent handler runs.
	do
		local ct = _G.CombatText -- luacheck: ignore 113
		if ct then
			pcall(ct.UnregisterEvent, ct, "COMBAT_LOG_EVENT_UNFILTERED")
			pcall(ct.RegisterEvent, ct, "COMBAT_LOG_EVENT_UNFILTERED")
		end
	end

	-- Method 1: _G.CombatText_OnEvent global (older WoW)
	local fnGlobal = _G.CombatText_OnEvent -- luacheck: ignore 113
	if fnGlobal then
		origCombatTextOnEvent = fnGlobal
		_G.CombatText_OnEvent = MakeStaggerWrapper(fnGlobal) -- luacheck: ignore 111 122
		combatTextHookDone = true
		if clueFrame then clueFrame:UnregisterEvent("ADDON_LOADED") end
		return
	end

	-- Method 2: hook the CombatText frame's OnEvent script directly (WoW 12.x)
	local ctFrame = _G.CombatText -- luacheck: ignore 113
	if ctFrame and ctFrame.GetScript then
		local ok, origScript = pcall(ctFrame.GetScript, ctFrame, "OnEvent")
		if ok and origScript then
			local wrapped = MakeStaggerWrapper(origScript)
			local setOk = pcall(ctFrame.SetScript, ctFrame, "OnEvent", wrapped)
			if setOk then
				origCombatTextOnEvent = origScript
				combatTextHookedFrame = ctFrame
				combatTextHookDone = true
				if clueFrame then clueFrame:UnregisterEvent("ADDON_LOADED") end
				return
			end
		end
	end

	-- Method 3: replace CombatText_AddMessage (named global Lua function, not protected)
	local origAddMsg = _G.CombatText_AddMessage -- luacheck: ignore 113
	if origAddMsg then
		origCombatTextAddMessage = origAddMsg
		_G.CombatText_AddMessage = function(text, scrollFn, r, g, b, ...) -- luacheck: ignore 111 122
			-- staggerSuppressUntil is set by our clueFrame CLUE handler which fires
			-- BEFORE CombatText due to the dispatch reordering done above.
			if GetTime() < staggerSuppressUntil then return end
			return origAddMsg(text, scrollFn, r, g, b, ...)
		end
		origCombatTextOnEvent = origAddMsg
		combatTextHookDone = true
		if clueFrame then clueFrame:UnregisterEvent("ADDON_LOADED") end
		return
	end

	-- All methods unavailable — Blizzard_CombatText not loaded yet.
	-- Keep ADDON_LOADED registered so we retry when it loads.
	-- Fallback suppression: staggerSuppressUntil + COMBAT_TEXT_UPDATE hide (see below).
end

-- Deferred enable: RegisterEvent is protected in combat; set this flag and
-- re-enable when PLAYER_REGEN_ENABLED fires.
local blockBattleTextPending = false

local fctSuppressFrame -- COMBAT_TEXT_UPDATE frame for fallback FCT hiding

local function HideCombatTextChildren()
	for _, name in ipairs({ "CombatText", "CombatTextFrame" }) do -- luacheck: ignore 113
		local ct = _G[name]
		if ct then
			for _, child in ipairs({ ct:GetChildren() }) do
				if child:IsShown() then pcall(child.Hide, child) end
			end
		end
	end
end

-- Workaround: WorldTextScale_v2 set to 1000 pushes all FCT off-screen when
-- no CVar exists specifically for stagger in WoW 12.x. Restored to 100 on disable.
-- (Keep issue open — revisit if Blizzard exposes a stagger-specific CVar.)
local function ApplyWorldTextScaleWorkaround(enable)
	local scaleVal = enable and "2000" or "100"
	local yVal = enable and "2000" or "0"
	if C_CVar and C_CVar.SetCVar then
		pcall(C_CVar.SetCVar, "WorldTextScale_v2", scaleVal)
		pcall(C_CVar.SetCVar, "WorldTextScreenY_v2", yVal)
	elseif _G.SetCVar then -- luacheck: ignore 113
		pcall(_G.SetCVar, "WorldTextScale_v2", scaleVal) -- luacheck: ignore 113
		pcall(_G.SetCVar, "WorldTextScreenY_v2", yVal) -- luacheck: ignore 113
	end
end

local function SetBlockBattleText(enable)
	-- Apply/remove WorldTextScale_v2 workaround regardless of hook state
	ApplyWorldTextScaleWorkaround(enable)

	if enable and not combatTextHookDone then
		-- CLUE listener: fires on COMBAT_LOG to detect stagger ticks, and on
		-- ADDON_LOADED to retry the CombatText hook if the addon wasn't loaded yet.
		if not clueFrame then
			clueFrame = CreateFrame("Frame")
			clueFrame:SetScript("OnEvent", function(_, event)
				if event == "ADDON_LOADED" then
					TryInstallCombatTextHook()
					return
				end
				if event == "PLAYER_REGEN_ENABLED" then
					-- We were in combat when enable was requested; register now.
					if blockBattleTextPending then
						blockBattleTextPending = false
						clueFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
						clueFrame:RegisterEvent("ADDON_LOADED")
					end
					return
				end
				-- COMBAT_LOG_EVENT_UNFILTERED
				local _, subEvent, _, _, _, _, _, destGUID, _, _, _, spellID = CombatLogGetCurrentEventInfo()
				if subEvent == "SPELL_PERIODIC_DAMAGE" and destGUID == UnitGUID("player") and STAGGER_SPELLS[spellID] then
					staggerSuppressUntil = GetTime() + 0.3
					if fctSuppressFrame then fctSuppressFrame:Show() end
				end
			end)
		end

		-- OnUpdate fallback: actively hides FCT children every frame during the suppress window.
		-- More reliable than COMBAT_TEXT_UPDATE because it doesn't depend on event ordering
		-- or specific eventType values which vary across WoW versions.
		if not fctSuppressFrame then
			fctSuppressFrame = CreateFrame("Frame")
			fctSuppressFrame:Hide()
			fctSuppressFrame:SetScript("OnUpdate", function()
				if GetTime() >= staggerSuppressUntil then
					fctSuppressFrame:Hide()
				else
					HideCombatTextChildren()
				end
			end)
		end

		-- RegisterEvent is a protected call — cannot be called during combat lockdown.
		if InCombatLockdown() then
			-- Defer: register after combat ends via PLAYER_REGEN_ENABLED.
			blockBattleTextPending = true
			clueFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		else
			clueFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
			clueFrame:RegisterEvent("ADDON_LOADED")
		end
		TryInstallCombatTextHook()
		-- Retry in 1s and 5s in case Blizzard_CombatText loads after our init
		C_Timer.After(1, TryInstallCombatTextHook)
		C_Timer.After(5, TryInstallCombatTextHook)
	elseif not enable and combatTextHookDone then
		if clueFrame then clueFrame:UnregisterAllEvents() end
		if fctSuppressFrame then fctSuppressFrame:Hide() end
		if combatTextHookedFrame then
			-- Restore frame script hook (Method 2)
			pcall(combatTextHookedFrame.SetScript, combatTextHookedFrame, "OnEvent", origCombatTextOnEvent)
			combatTextHookedFrame = nil
		elseif origCombatTextAddMessage then
			-- Restore CombatText_AddMessage global (Method 3)
			_G.CombatText_AddMessage = origCombatTextAddMessage -- luacheck: ignore 111 122
			origCombatTextAddMessage = nil
		else
			-- Restore CombatText_OnEvent global (Method 1)
			_G.CombatText_OnEvent = origCombatTextOnEvent -- luacheck: ignore 111 122
		end
		origCombatTextOnEvent = nil
		combatTextHookDone = false
		staggerSuppressUntil = 0
	end
end

local function UpdateMonkStaggerState()
	if not container then return end
	local db = GetMonkStaggerDB()
	if not db or not db.enable or E.myclass ~= "MONK" then
		if container.tickText then container.tickText:Hide() end
		if container.pctText then container.pctText:Hide() end
		SetBlockBattleText(false)
		return
	end
	ApplyMonkStaggerStyle()
	SetBlockBattleText(db.blockBattleText)
	UpdateMonkStagger()
end

----------------------------------------------------------------
-- Full rebuild
----------------------------------------------------------------
local function Rebuild()
	if not container then return end
	HideActive()

	local key = GetCurrentResourceKey()
	if not key then
		container:Hide()
		return
	end
	local def = DefByKey[key]
	local rdb = GetResourceDB(key)
	if not def or not rdb then
		container:Hide()
		return
	end

	activeKey = key
	activeMode = rdb.mode or "separated"

	if activeMode == "bar" then
		activeBar = GetOrCreateBar(key)
		LayoutBar(key, def, rdb)
	else
		activeSegs = GetOrCreateSegs(key, def)
		LayoutSegs(key, def, rdb)
	end

	UpdatePower()
end

local function RefreshActive()
	if not activeKey then return end
	local def = DefByKey[activeKey]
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
		eventFrame:RegisterEvent("UNIT_AURA")
		eventFrame:RegisterEvent("UNIT_MAXHEALTH")
	elseif def and def.isMaelstrom then
		eventFrame:RegisterEvent("UNIT_AURA")
	elseif key then
		eventFrame:RegisterEvent("UNIT_POWER_FREQUENT")
		eventFrame:RegisterEvent("UNIT_MAXPOWER")
	end
end

local function Update()
	if not container then return end
	RegisterEvents()

	local key = GetCurrentResourceKey()
	local def = key and DefByKey[key]
	-- Runes and stagger need OnUpdate polling; all others are event-driven
	if def and (def.isRunes or def.isStagger) then
		container:SetScript("OnUpdate", function()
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
local function MakeColorArgs(def, rdb_fn, isDisabled, startOrder)
	local o = startOrder or 30
	local args = { colorHeader = { order = o, type = "header", name = "Colors" } }
	o = o + 1
	local s = def.colorStyle or "standard"
	local key = def.key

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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then UpdatePower() end
			end,
		}
	end
	return args
end

local function MakeResourceGroup(def, orderIdx)
	local key = def.key
	local function rdb() return GetResourceDB(key) end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then UpdatePower() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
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
				if activeKey == key then RefreshActive() end
			end,
		},
	}

	for k, v in pairs(MakeColorArgs(def, rdb, isDisabled, 30)) do
		gArgs[k] = v
	end

	return { order = 10 + orderIdx, type = "group", name = def.label, inline = true, args = gArgs }
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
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
			if event == "PLAYER_SPECIALIZATION_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(0.5, Update)
			elseif event == "UPDATE_SHAPESHIFT_FORM" then
				C_Timer.After(0.1, Update)
			else
				if unit and unit ~= "player" then return end
				if ShouldShow() then
					UpdatePower()
				elseif container then
					container:Hide()
				end
			end
		end)

		RegisterEvents()
	end,

	update = Update,

	options = function(args)
		args.classResources = {
			order = 2,
			type = "group",
			name = "Class Resources",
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
		args.classResources.args.monkStaggerGroup = {
			order = 200,
			type = "group",
			name = "Monk Stagger Info",
			inline = true,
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
				-- ── Battle text suppression ────────────────────────────────
				btHeader = {
					order = 30,
					type = "header",
					name = "Battle Text",
					hidden = function() return not msEnabled() end,
				},
				blockBattleText = {
					order = 31,
					type = "toggle",
					name = "Block Stagger Battle Text",
					desc = "Suppresses PERIODIC_DAMAGE_PLAYER floating combat text. "
						.. "For Brewmaster this is primarily stagger ticks. "
						.. "Only has effect if Blizzard floating combat text is enabled.",
					hidden = function() return not msEnabled() end,
					get = function()
						local d = msdb()
						return d and d.blockBattleText
					end,
					set = function(_, v)
						local d = msdb()
						if d then d.blockBattleText = v end
						SetBlockBattleText(v)
					end,
				},
			},
		}
	end,
})
