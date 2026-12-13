local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local KD = VT.KickData

-- Group interrupt list: one row per group member with an interrupt - its icon (greyed with a timer
-- while down) and the member's name in class color. No addon communication: nobody else needs
-- anything installed.
--
-- In Mythic content no cast, aura or combat log line names who kicked, and another member's casts
-- never reach the client at all. What does is Blizzard's own damage meter: its Interrupts type keeps a
-- per-member source whose entry list (the enemy spells they kicked) is plain, while the count is
-- secret in combat. A kick therefore shows in one of two ways:
--   * "sure": a member's source appeared, or its entry list grew - they kicked, plainly.
--   * "gated": the count is handed to a hidden StatusBar as value (the count before the update) and
--     maximum (after). The fill is whole when the count did not move; a clip hung from the fill's
--     right edge only opens over the icon when it rose. Lua never learns who kicked, so nothing
--     here compares or reads those numbers - they are only ever passed to native sinks.
-- The cooldown is a model (base cooldown plus the talents read by inspect), not a measurement.
--
-- The damageMeterEnabled CVar only decides whether Blizzard's own meter WINDOW shows; the data API is
-- gated by C_DamageMeter.IsDamageMeterAvailable(), so the CVar is left alone.

P.ValuTools.groupKicks = {
	enable = true,
	showPlayer = false,
	where = "MYTHIC",
	growDirection = "DOWN",
	nameSide = "RIGHT",
	iconSize = 28,
	spacing = 3,
	nameGap = 6,
	nameWidth = 110,
	nameChars = 0, -- 0: whole name, cut at nameWidth
	nameFontSize = 13,
	classColorName = true,
	nameColorR = 1,
	nameColorG = 1,
	nameColorB = 1,
	timerFontSize = 14,
	timerColorR = 1,
	timerColorG = 1,
	timerColorB = 1,
	decimals = true,
	desaturate = true,
	showSwipe = true,
}

local DM = C_DamageMeter
local INT = Enum.DamageMeterType and Enum.DamageMeterType.Interrupts
local CUR = Enum.DamageMeterSessionType and Enum.DamageMeterSessionType.Current
local INSPECT_CFG = Constants and Constants.TraitConsts and Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID or -1

local WHITE = "Interface\\Buttons\\WHITE8X8"
local GATE_SPAN, GATE_EDGE, GATE_PAD = 100, 2, 4
local MAX_LAYERS = 12
local TICK = 0.1
local INSPECT_WAIT, INSPECT_RETRY, INSPECT_TRIES = 3, 10, 3
local MYTHIC_KEYSTONE, MYTHIC_DUNGEON = 8, 23

local GROUP_UNITS = { "player", "party1", "party2", "party3", "party4" }
local PET_UNITS = { player = "pet", party1 = "partypet1", party2 = "partypet2", party3 = "partypet3", party4 = "partypet4" }
local DEMON_BY_NPC = { [417] = "Felhunter", [17252] = "Felguard", [58965] = "Felguard", [110397] = "Felguard" }
local DEMON_NO_KICK = { [416] = true, [1860] = true, [1863] = true, [184600] = true }

local SAMPLE = {
	{ unit = "preview1", name = "Tankington", class = "WARRIOR", kick = 6552, cd = 15 },
	{ unit = "preview2", name = "Stabsworth", class = "ROGUE", kick = 1766, cd = 15, shown = 9 },
	{ unit = "preview3", name = "Frostbolt", class = "MAGE", kick = 2139, cd = 20 },
	{ unit = "preview4", name = "Windfury", class = "SHAMAN", kick = 57994, cd = 12, shown = 5 },
}

local roster = {}
local base = {}
local rows = {}
local layersOf = {}
local activeLayers = {}
local freeLayers = {}
local memberList = {}
local readQueue, reading, readWaiting = {}, nil, false
local container, engine, castFrame, petCastFrame, control, ticker
local active, preview, pendingEvaluate, pendingMoverSize = false, false, false, false
local lastUpdateT, rosterQueued, unavailablePrinted, errorPrintedAt = -1, false, false, 0
local instanceType, instanceDiff

local Layout, NextInspect, BaseUnit

local function DB() return E.db.ValuTools and E.db.ValuTools.groupKicks end

local function PlainString(v)
	if type(v) == "string" and not issecretvalue(v) then return v end
	return nil
end

local function ReportError(err)
	local now = GetTime()
	if now - errorPrintedAt < 10 then return end
	errorPrintedAt = now
	E:Print("|cffff0000VT GroupKicks:|r " .. tostring(err))
end

----------------------------------------------------------------
-- Where it runs
----------------------------------------------------------------
local function InvalidateInstance()
	instanceType, instanceDiff = nil, nil
end

local function GetInstance()
	if instanceType == nil then
		local _, itype, diff = GetInstanceInfo()
		instanceType, instanceDiff = itype or "none", diff or 0
	end
	return instanceType, instanceDiff
end

local function Allowed()
	local cfg = DB()
	if not (cfg and cfg.enable and DM and INT and CUR) then return false end
	local itype, diff = GetInstance()
	if itype ~= "party" then return false end
	if cfg.where == "ALL" then return true end
	if cfg.where == "MYTHICPLUS" then return diff == MYTHIC_KEYSTONE end
	return diff == MYTHIC_KEYSTONE or diff == MYTHIC_DUNGEON
end

local function KeyRunning()
	if not (C_ChallengeMode and C_ChallengeMode.IsChallengeModeActive) then return false end
	local ok, running = pcall(C_ChallengeMode.IsChallengeModeActive)
	return ok and running == true
end

----------------------------------------------------------------
-- Roster
----------------------------------------------------------------
local function PetFamily(unit)
	local pet = PET_UNITS[unit]
	if not (pet and UnitExists(pet)) then return nil end
	local guid = PlainString(UnitGUID(pet))
	local npc = guid and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
	if npc and DEMON_BY_NPC[npc] then return DEMON_BY_NPC[npc] end
	if npc and DEMON_NO_KICK[npc] then return "Other" end
	return "Felhunter"
end

local function IsPlayerUnit(unit)
	local ok, v = pcall(UnitIsPlayer, unit)
	return ok and not issecretvalue(v) and v == true
end

local function ResolveKick(m)
	local kick, spec
	if m.class then
		kick, spec = KD.KickSpell(m.class, m.specID, m.role, m.talents, m.pet)
	end
	local cd, landed
	if kick then
		cd, landed = KD.Cooldown(kick, spec, m.talents)
	end
	local changed = m.kick ~= (kick or false) or m.cd ~= cd or m.landedCd ~= landed
	m.kick, m.cd, m.landedCd = kick or false, cd, landed
	return changed
end

local function RefreshPlayer()
	local m = roster.player
	if not (m and m.guid) then return false end
	local index = VT.API.GetSpecialization()
	local id = index and VT.API.GetSpecializationInfo(index)
	m.specID = (type(id) == "number" and id > 0) and id or nil
	local talents = m.talents or {}
	wipe(talents)
	for spellID in pairs(KD.WATCHED_TALENTS) do
		if VT.API.IsPlayerSpell(spellID) then talents[spellID] = true end
	end
	m.talents = talents
	m.pet = PetFamily("player")
	return ResolveKick(m)
end

local function AskInspect(unit)
	if unit == "player" then return end
	for i = 1, #readQueue do
		if readQueue[i] == unit then return end
	end
	readQueue[#readQueue + 1] = unit
	NextInspect()
end

local function SyncRoster()
	local changed = false
	for _, unit in ipairs(GROUP_UNITS) do
		local m = roster[unit]
		if not m then
			m = { unit = unit }
			roster[unit] = m
		end
		if UnitExists(unit) and (unit == "player" or IsPlayerUnit(unit)) then
			local guid = PlainString(UnitGUID(unit))
			if guid ~= m.guid then
				wipe(m)
				m.unit, m.guid = unit, guid
				changed = true
				if guid then AskInspect(unit) end
			end
			local _, class, classID = UnitClass(unit)
			class = PlainString(class)
			if class then
				m.class = class
				if type(classID) == "number" and not issecretvalue(classID) then m.classID = classID end
			end
			local ok, role = pcall(UnitGroupRolesAssigned, unit)
			role = ok and PlainString(role) or nil
			if role then m.role = role end
			m.name = PlainString((UnitName(unit))) or m.name
			if m.class == "WARLOCK" then m.pet = PetFamily(unit) end
			if unit == "player" then
				if RefreshPlayer() then changed = true end
			elseif ResolveKick(m) then
				changed = true
			end
		elseif m.guid or m.class then
			wipe(m)
			m.unit = unit
			changed = true
		end
	end
	return changed
end

local function QueueRosterSync()
	if rosterQueued then return end
	rosterQueued = true
	C_Timer.After(0.2, function()
		rosterQueued = false
		if not active then return end
		SyncRoster()
		for i = 2, #GROUP_UNITS do
			if base[GROUP_UNITS[i]] == nil then BaseUnit(GROUP_UNITS[i]) end
		end
		Layout()
	end)
end

----------------------------------------------------------------
-- Inspect: spec and talents of the other members, one at a time, out of combat and before a key runs
-- (a key locks that data).
----------------------------------------------------------------
local function InspectWindowUp()
	if InspectFrame and InspectFrame:IsShown() then return true end
	local spells = PlayerSpellsFrame
	return (spells and spells.IsInspecting and spells:IsInspecting()) and true or false
end

local function ReadTree()
	if not (C_Traits and C_Traits.HasValidInspectData and C_Traits.HasValidInspectData()) then return nil end
	local info = C_Traits.GetConfigInfo(INSPECT_CFG)
	local trees = info and info.treeIDs
	if type(trees) ~= "table" then return nil end
	local set, any = {}, false
	for t = 1, #trees do
		local nodes = C_Traits.GetTreeNodes(trees[t])
		if type(nodes) == "table" then
			for i = 1, #nodes do
				local node = C_Traits.GetNodeInfo(INSPECT_CFG, nodes[i])
				local entry = node and node.activeEntry
				if entry and type(node.activeRank) == "number" and node.activeRank > 0 then
					any = true
					local entryInfo = C_Traits.GetEntryInfo(INSPECT_CFG, entry.entryID)
					local defID = entryInfo and entryInfo.definitionID
					local def = defID and C_Traits.GetDefinitionInfo(defID)
					local spellID = def and def.spellID
					if spellID and KD.WATCHED_TALENTS[spellID] then set[spellID] = true end
				end
			end
		end
	end
	return any and set or nil
end

local function InspectLater()
	if readWaiting then return end
	readWaiting = true
	C_Timer.After(INSPECT_RETRY, function()
		readWaiting = false
		if active then NextInspect() end
	end)
end

local function FinishInspect()
	reading = nil
	if ClearInspectPlayer and not InspectWindowUp() then pcall(ClearInspectPlayer) end
	NextInspect()
end

local function OnInspectReady(guid)
	local r = reading
	if not r or issecretvalue(guid) or guid ~= r.guid then return end
	local m = roster[r.unit]
	if m and m.guid == guid then
		local ok, spec = pcall(C_SpecializationInfo.GetInspectSpecialization, r.unit)
		if ok and type(spec) == "number" and not issecretvalue(spec) and spec > 0 then m.specID = spec end
		local talents = ReadTree()
		if talents then m.talents = talents end
		m.readTries = nil
		if ResolveKick(m) then Layout() end
	end
	FinishInspect()
end

local function InspectTimedOut(guid)
	if not (reading and reading.guid == guid) then return end
	local unit = reading.unit
	local m = roster[unit]
	if m then
		m.readTries = (m.readTries or 0) + 1
		if m.readTries < INSPECT_TRIES then readQueue[#readQueue + 1] = unit end
	end
	reading = nil
	if ClearInspectPlayer and not InspectWindowUp() then pcall(ClearInspectPlayer) end
	InspectLater()
end

NextInspect = function()
	if not active or reading or #readQueue == 0 then return end
	if InCombatLockdown() or KeyRunning() or InspectWindowUp() then
		InspectLater()
		return
	end
	for i = 1, #readQueue do
		local unit = readQueue[i]
		local m = roster[unit]
		if not (m and m.guid and UnitExists(unit)) then
			table.remove(readQueue, i)
			return NextInspect()
		end
		if CanInspect(unit) then
			table.remove(readQueue, i)
			reading = { unit = unit, guid = m.guid }
			NotifyInspect(unit)
			local guid = m.guid
			C_Timer.After(INSPECT_WAIT, function() InspectTimedOut(guid) end)
			return
		end
	end
	InspectLater()
end

----------------------------------------------------------------
-- Layers: a kick over a member's icon - the greyed icon, the swipe and the timer
----------------------------------------------------------------
local function NewLayer()
	local root = CreateFrame("Frame", nil, E.UIParent)
	root:Hide()
	local gate = CreateFrame("StatusBar", nil, root)
	gate:SetStatusBarTexture(WHITE)
	gate:SetAlpha(0)
	local fill = gate:GetStatusBarTexture()
	fill:SetVertexColor(0, 0, 0, 0)
	if fill.SetSnapToPixelGrid then
		fill:SetSnapToPixelGrid(false)
		fill:SetTexelSnappingBias(0)
	end
	local clip = CreateFrame("Frame", nil, root)
	clip:SetClipsChildren(true)
	local tex = clip:CreateTexture(nil, "ARTWORK")
	tex:SetTexCoord(unpack(E.TexCoords))
	local swipe = CreateFrame("Cooldown", nil, clip, "CooldownFrameTemplate")
	swipe:SetHideCountdownNumbers(true)
	swipe:SetDrawEdge(false)
	swipe:SetDrawBling(false)
	swipe:SetSwipeColor(0, 0, 0, 0.65)
	local top = CreateFrame("Frame", nil, clip)
	local text = top:CreateFontString(nil, "OVERLAY")
	text:SetPoint("CENTER", top, "CENTER", 0, 0)
	return { root = root, gate = gate, fill = fill, clip = clip, tex = tex, swipe = swipe, top = top, text = text }
end

local function SetLayerLevel(layer, level)
	layer.root:SetFrameLevel(level)
	layer.gate:SetFrameLevel(level)
	layer.clip:SetFrameLevel(level + 1)
	layer.swipe:SetFrameLevel(level + 2)
	layer.top:SetFrameLevel(level + 3)
end

local function RelevelUnit(unit)
	local row, list = rows[unit], layersOf[unit]
	if not (row and list) then return end
	for i = 1, #list do
		SetLayerLevel(list[i], row.icon:GetFrameLevel() + 1 + (i - 1) * 4)
	end
end

local function RemoveFrom(list, item)
	for i = 1, #list do
		if list[i] == item then
			table.remove(list, i)
			return
		end
	end
end

local function FreeLayer(layer)
	RemoveFrom(activeLayers, layer)
	local list = layersOf[layer.unit]
	if list then RemoveFrom(list, layer) end
	layer.root:Hide()
	layer.swipe:SetCooldown(0, 0)
	layer.gate:SetMinMaxValues(0, 1)
	layer.gate:SetValue(1)
	local unit = layer.unit
	layer.unit, layer.before, layer.after, layer.shown = nil, nil, nil, nil
	freeLayers[#freeLayers + 1] = layer
	RelevelUnit(unit)
end

local function FreeUnitLayers(unit)
	local list = layersOf[unit]
	if not list then return end
	for i = #list, 1, -1 do
		FreeLayer(list[i])
	end
end

local function FreeAllLayers()
	for i = #activeLayers, 1, -1 do
		FreeLayer(activeLayers[i])
	end
end

local function StyleLayer(layer, row, cfg)
	layer.tex:SetTexture(row.textureID)
	layer.tex:SetDesaturated(cfg.desaturate)
	if cfg.desaturate then
		layer.tex:SetVertexColor(0.65, 0.65, 0.65)
	else
		layer.tex:SetVertexColor(1, 1, 1)
	end
	layer.swipe:SetShown(cfg.showSwipe)
	VT:ApplyFontStyle(layer.text, cfg.timerFontSize)
	layer.text:SetTextColor(cfg.timerColorR, cfg.timerColorG, cfg.timerColorB)
end

-- The layer over a row's icon. A gated layer's clip hangs from the gate's fill: whole fill leaves it
-- empty, a fill shortened by a rise in the count opens it over the whole icon.
local function PlaceLayer(layer, row)
	local icon, size, px = row.icon, row.size, E:Scale(1)
	layer.root:SetParent(icon)
	layer.root:ClearAllPoints()
	layer.root:SetAllPoints(icon)
	layer.tex:ClearAllPoints()
	layer.tex:SetPoint("TOPLEFT", icon, "TOPLEFT", px, -px)
	layer.tex:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -px, px)
	layer.swipe:ClearAllPoints()
	layer.swipe:SetPoint("TOPLEFT", icon, "TOPLEFT", px, -px)
	layer.swipe:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -px, px)
	layer.top:ClearAllPoints()
	layer.top:SetAllPoints(icon)
	layer.clip:ClearAllPoints()
	if layer.gated then
		local gate = layer.gate
		gate:Show()
		gate:SetSize(GATE_SPAN * (size + GATE_PAD), size + GATE_PAD)
		gate:ClearAllPoints()
		gate:SetPoint("RIGHT", icon, "RIGHT", GATE_EDGE, 0)
		-- min -1, not 0: a member with a zero count makes min == max, a degenerate bar whose fill can collapse
		gate:SetMinMaxValues(-1, layer.after)
		gate:SetValue(layer.before)
		layer.clip:SetPoint("TOPLEFT", layer.fill, "TOPRIGHT", 0, 0)
		layer.clip:SetPoint("BOTTOMLEFT", layer.fill, "BOTTOMRIGHT", 0, 0)
		layer.clip:SetPoint("TOPRIGHT", gate, "TOPRIGHT", 0, 0)
		layer.clip:SetPoint("BOTTOMRIGHT", gate, "BOTTOMRIGHT", 0, 0)
	else
		layer.gate:Hide()
		layer.clip:SetAllPoints(icon)
	end
end

local function FormatTime(remain, decimals)
	if remain >= 10 or not decimals then return ("%d"):format(math.ceil(remain)) end
	return ("%.1f"):format(remain)
end

local function StopTicker()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local AddLayer

local function Paint()
	local cfg = DB()
	local now = GetTime()
	if preview then
		for _, sample in ipairs(SAMPLE) do
			if sample.shown and rows[sample.unit] and not (layersOf[sample.unit] and #layersOf[sample.unit] > 0) then
				AddLayer(sample.unit, false, nil, nil, now - (sample.cd - sample.shown), sample.cd)
			end
		end
	end
	for i = #activeLayers, 1, -1 do
		local layer = activeLayers[i]
		local remain = layer.start + layer.dur - now
		if remain <= 0 then
			FreeLayer(layer)
		elseif cfg then
			local text = FormatTime(remain, cfg.decimals)
			if text ~= layer.shown then
				layer.shown = text
				layer.text:SetText(text)
			end
		end
	end
	if #activeLayers == 0 and not preview then StopTicker() end
end

local function StartTicker()
	if not ticker then ticker = C_Timer.NewTicker(TICK, Paint) end
end

AddLayer = function(unit, gated, before, after, start, dur)
	local row, cfg = rows[unit], DB()
	if not (row and row.used and cfg and dur) then return end
	local list = layersOf[unit]
	if not list then
		list = {}
		layersOf[unit] = list
	end
	if #list >= MAX_LAYERS then FreeLayer(list[1]) end
	local layer = table.remove(freeLayers) or NewLayer()
	layer.unit, layer.gated, layer.before, layer.after = unit, gated, before, after
	layer.start, layer.dur, layer.shown = start, dur, nil
	list[#list + 1] = layer
	activeLayers[#activeLayers + 1] = layer
	PlaceLayer(layer, row)
	StyleLayer(layer, row, cfg)
	SetLayerLevel(layer, row.icon:GetFrameLevel() + 1 + (#list - 1) * 4)
	layer.swipe:SetCooldown(start, dur)
	layer.root:Show()
	StartTicker()
end

----------------------------------------------------------------
-- Rows and layout
----------------------------------------------------------------
local function BuildRow(unit)
	local row = CreateFrame("Frame", nil, container)
	row.unit = unit
	local icon = CreateFrame("Frame", nil, row, "BackdropTemplate")
	VT:ApplySegmentStyle(icon)
	row.icon = icon
	row.tex = icon:CreateTexture(nil, "ARTWORK")
	row.tex:SetTexCoord(unpack(E.TexCoords))
	row.name = row:CreateFontString(nil, "OVERLAY")
	row.name:SetWordWrap(false)
	rows[unit] = row
	return row
end

local function StyleRow(row, cfg, m, size, width)
	local px, gap = E:Scale(1), E:Scale(cfg.nameGap)
	row.size = size
	row:SetSize(width, size)
	row.icon:SetSize(size, size)
	row.icon:ClearAllPoints()
	row.name:ClearAllPoints()
	if cfg.nameSide == "LEFT" then
		row.icon:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		row.name:SetPoint("RIGHT", row.icon, "LEFT", -gap, 0)
		row.name:SetJustifyH("RIGHT")
	else
		row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.name:SetPoint("LEFT", row.icon, "RIGHT", gap, 0)
		row.name:SetJustifyH("LEFT")
	end
	-- Cut by character count, the name sizes itself (width 0) so the pixel width can't cut it again.
	local chars = cfg.nameChars
	row.name:SetWidth(chars > 0 and 0 or math.max(width - size - gap, 1))
	VT:ApplyFontStyle(row.name, cfg.nameFontSize)
	local color = cfg.classColorName and RAID_CLASS_COLORS[m.class]
	if color then
		row.name:SetTextColor(color.r, color.g, color.b)
	else
		row.name:SetTextColor(cfg.nameColorR, cfg.nameColorG, cfg.nameColorB)
	end
	local name = m.name or m.class or "" -- always plain, see PlainString in SyncRoster
	row.name:SetText(chars > 0 and E:ShortenString(name, chars) or name)
	row.textureID = C_Spell.GetSpellTexture(m.kick) or 134400
	row.tex:SetTexture(row.textureID)
	row.tex:ClearAllPoints()
	row.tex:SetPoint("TOPLEFT", row.icon, "TOPLEFT", px, -px)
	row.tex:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", -px, px)
end

local function Members()
	wipe(memberList)
	local cfg = DB()
	if preview then
		for _, sample in ipairs(SAMPLE) do
			memberList[#memberList + 1] = sample
		end
	elseif active and cfg then
		for _, unit in ipairs(GROUP_UNITS) do
			local m = roster[unit]
			if m and m.guid and m.class and m.kick and (unit ~= "player" or cfg.showPlayer) then memberList[#memberList + 1] = m end
		end
	end
	return memberList
end

-- ElvUI resizes a mover with its frame only out of combat, and never retries what it skipped.
local function SyncMoverSize()
	local mover = container and container.mover
	if not mover then return end
	if InCombatLockdown() then
		pendingMoverSize = true
		return
	end
	pendingMoverSize = false
	mover:SetSize(container:GetSize())
end

Layout = function()
	local cfg = DB()
	if not (container and cfg) then return end
	local list = Members()
	local size = E:Scale(cfg.iconSize)
	local gapY = E:Scale(cfg.spacing)
	local step = size + gapY
	-- Rounded once, as a whole: an ElvUI frame set to the same total width gets the same pixel width.
	local width = E:Scale(cfg.iconSize + cfg.nameGap + cfg.nameWidth)
	local maxRows = cfg.showPlayer and 5 or 4
	container:SetSize(width, size * maxRows + gapY * (maxRows - 1))
	SyncMoverSize()
	for _, row in pairs(rows) do
		row.used = false
	end
	for i, m in ipairs(list) do
		local row = rows[m.unit] or BuildRow(m.unit)
		row.used = true
		StyleRow(row, cfg, m, size, width)
		row:ClearAllPoints()
		if cfg.growDirection == "UP" then
			row:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", 0, (i - 1) * step)
		else
			row:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -(i - 1) * step)
		end
		row:Show()
		local layers = layersOf[m.unit]
		if layers then
			for j = 1, #layers do
				PlaceLayer(layers[j], row)
				StyleLayer(layers[j], row, cfg)
			end
			RelevelUnit(m.unit)
		end
	end
	for unit, row in pairs(rows) do
		if not row.used then
			row:Hide()
			FreeUnitLayers(unit)
		end
	end
	container:SetShown(active or preview)
	if preview then StartTicker() end
end

----------------------------------------------------------------
-- Kick detection
----------------------------------------------------------------
local function ReadSource(guid)
	local ok, data = pcall(DM.GetCombatSessionSourceFromType, CUR, INT, guid)
	if ok and type(data) == "table" and not issecretvalue(data) then
		local spells = data.combatSpells
		if type(spells) == "table" and not issecretvalue(spells) then return #spells, data.totalAmount end
	end
	return nil, nil
end

-- A warlock's interrupt is their demon's: the meter keeps the demon as a source of its own.
local function SourceGUID(unit, m)
	local k = m.kick and KD.INTERRUPTS[m.kick]
	if k and k.pet then
		local pet = PET_UNITS[unit]
		if pet and UnitExists(pet) then
			local guid = PlainString(UnitGUID(pet))
			if guid then return guid end
		end
	end
	return m.guid
end

-- One member's counts as they are now: false when the meter has no source for them yet.
BaseUnit = function(unit)
	local m = roster[unit]
	local guid = m and m.guid and SourceGUID(unit, m)
	if not guid then
		base[unit] = nil
		return
	end
	local n, amount = ReadSource(guid)
	base[unit] = n and { guid = guid, n = n, amount = amount } or false
end

-- The counts as they are now, with no kick drawn: a combat start, a reset, a new zone or group.
local function Rebase()
	wipe(base)
	for i = 2, #GROUP_UNITS do
		BaseUnit(GROUP_UNITS[i])
	end
end

local function OnInterruptUpdate()
	local now = GetTime()
	if now == lastUpdateT then return end
	lastUpdateT = now
	for i = 2, #GROUP_UNITS do
		local unit = GROUP_UNITS[i]
		local m = roster[unit]
		local guid = m and m.guid and SourceGUID(unit, m)
		if guid then
			local n, amount = ReadSource(guid)
			local prev = base[unit]
			if n == nil then
				base[unit] = false
			else
				local dur = m.kick and (m.landedCd or m.cd)
				local same = prev and prev.guid == guid
				local plain = amount ~= nil and not issecretvalue(amount) and type(amount) == "number"
				if same and prev.amount ~= nil and (issecretvalue(prev.amount) or type(prev.amount) ~= "number") then plain = false end
				local list = ("list %s->%d"):format(tostring(prev and prev.n or "none"), n)
				if plain and same and prev.amount ~= nil then list = ("%s, amount %s->%s"):format(list, tostring(prev.amount), tostring(amount)) end
				if dur and (prev == false or (same and n ~= prev.n)) then
					VT:DebugPrint("groupKicks", ("%s kicked (sure), %s, cooldown %.1fs"):format(unit, list, dur))
					AddLayer(unit, false, nil, nil, now, dur)
				elseif dur and same and plain and prev.amount ~= nil then
					if amount > prev.amount then
						VT:DebugPrint("groupKicks", ("%s kicked (exact), %s, cooldown %.1fs"):format(unit, list, dur))
						AddLayer(unit, false, nil, nil, now, dur)
					end
				elseif dur and same and amount ~= nil and prev.amount ~= nil then
					VT:DebugPrint("groupKicks", ("%s candidate (gated), %s, amount secret, cooldown %.1fs"):format(unit, list, dur))
					AddLayer(unit, true, prev.amount, amount, now, dur)
				else
					local why = (not dur and "no kick known") or (not same and "no baseline") or "count missing"
					VT:DebugPrint("groupKicks", ("%s skipped (%s), %s"):format(unit, why, list))
				end
				base[unit] = { guid = guid, n = n, amount = amount }
			end
		end
	end
end

local function OnOwnCast(_, _, _, _, spellID)
	if issecretvalue(spellID) then return end
	local cfg, m = DB(), roster.player
	if not (cfg and cfg.showPlayer and m and m.kick and m.cd and KD.CAST_IDS[spellID]) then return end
	FreeUnitLayers("player")
	AddLayer("player", false, nil, nil, GetTime(), m.cd)
end

----------------------------------------------------------------
-- Activation
----------------------------------------------------------------
local ENGINE_EVENTS = {
	"DAMAGE_METER_COMBAT_SESSION_UPDATED",
	"DAMAGE_METER_RESET",
	"GROUP_ROSTER_UPDATE",
	"PLAYER_SPECIALIZATION_CHANGED",
	"TRAIT_CONFIG_UPDATED",
	"INSPECT_READY",
	"PLAYER_REGEN_DISABLED",
	"PLAYER_REGEN_ENABLED",
	"UNIT_PET",
}

local function OnEngineEvent(_, event, a1)
	if event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
		if a1 == INT then OnInterruptUpdate() end
	elseif event == "DAMAGE_METER_RESET" or event == "PLAYER_REGEN_DISABLED" then
		Rebase()
	elseif event == "GROUP_ROSTER_UPDATE" then
		QueueRosterSync()
	elseif event == "TRAIT_CONFIG_UPDATED" then
		if RefreshPlayer() then Layout() end
	elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
		if a1 == nil or a1 == "player" then
			if RefreshPlayer() then Layout() end
		else
			local m = roster[a1]
			if m and m.guid then
				m.specID, m.talents = nil, nil
				if ResolveKick(m) then Layout() end
				AskInspect(a1)
			end
		end
	elseif event == "INSPECT_READY" then
		OnInspectReady(a1)
	elseif event == "PLAYER_REGEN_ENABLED" then
		NextInspect()
	elseif event == "UNIT_PET" then
		local m = a1 and roster[a1]
		if m and m.class == "WARLOCK" then
			m.pet = PetFamily(a1)
			if ResolveKick(m) then Layout() end
			BaseUnit(a1)
		end
	end
end

local function CheckAvailable()
	if unavailablePrinted then return end
	local ok, available, reason = pcall(DM.IsDamageMeterAvailable)
	if ok and available == false then
		unavailablePrinted = true
		E:Print("Group Kicks: Blizzard's damage meter data is unavailable (" .. tostring(reason) .. "), so other members' interrupts can't be tracked.")
	end
end

local function Activate()
	active = true
	CheckAvailable()
	for _, event in ipairs(ENGINE_EVENTS) do
		local ok, err = pcall(engine.RegisterEvent, engine, event)
		if not ok then ReportError(event .. ": " .. tostring(err)) end
	end
	VT:DebugPrint("groupKicks", ("damageMeterEnabled=%s"):format(tostring(GetCVar("damageMeterEnabled"))))
	castFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	if E.myclass == "WARLOCK" then petCastFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "pet") end
	SyncRoster()
	Rebase()
	Layout()
	NextInspect()
	VT:DebugPrint("groupKicks", "active")
end

local function Deactivate()
	active = false
	engine:UnregisterAllEvents()
	castFrame:UnregisterAllEvents()
	petCastFrame:UnregisterAllEvents()
	wipe(base)
	wipe(readQueue)
	reading = nil
	FreeAllLayers()
	Layout()
	VT:DebugPrint("groupKicks", "inactive")
end

local function Evaluate()
	if not engine then return end
	local want = Allowed()
	if want == active then return end
	if InCombatLockdown() then
		pendingEvaluate = true
		return
	end
	pendingEvaluate = false
	if want then
		Activate()
	else
		Deactivate()
	end
end

local function Refresh()
	Evaluate()
	Layout()
end

local function OnControlEvent(_, event)
	if event == "PLAYER_REGEN_ENABLED" then
		if pendingMoverSize then SyncMoverSize() end
		if pendingEvaluate then Refresh() end
		return
	end
	InvalidateInstance()
	if event == "PLAYER_ENTERING_WORLD" then
		FreeAllLayers()
		wipe(readQueue)
		reading = nil
	end
	Evaluate()
	if active then
		SyncRoster()
		if event == "PLAYER_ENTERING_WORLD" then Rebase() end
		Layout()
	end
end

local function SetPreview(on)
	preview = on
	if not on then
		for unit in pairs(rows) do
			if string.sub(unit, 1, 7) == "preview" then FreeUnitLayers(unit) end
		end
	end
	Layout()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "groupKicks",
	debugLabel = "Group Kicks",

	init = function()
		container = CreateFrame("Frame", "VT_GroupKicksFrame", E.UIParent)
		container:SetSize(180, 100)
		container:SetPoint("TOPLEFT", E.UIParent, "LEFT", 40, 110)
		container:Hide()
		Layout() -- real size before the mover copies it
		E:CreateMover(container, "VTGroupKicksMover", "ValuTools: Group Kicks", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		engine = CreateFrame("Frame")
		engine:SetScript("OnEvent", function(...)
			local ok, err = pcall(OnEngineEvent, ...)
			if not ok then ReportError(err) end
		end)
		local function onCast(...)
			local ok, err = pcall(OnOwnCast, ...)
			if not ok then ReportError(err) end
		end
		castFrame = CreateFrame("Frame")
		castFrame:SetScript("OnEvent", onCast)
		petCastFrame = CreateFrame("Frame")
		petCastFrame:SetScript("OnEvent", onCast)

		control = CreateFrame("Frame")
		for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_DIFFICULTY_CHANGED", "PLAYER_REGEN_ENABLED" }) do
			control:RegisterEvent(event)
		end
		control:SetScript("OnEvent", function(...)
			local ok, err = pcall(OnControlEvent, ...)
			if not ok then ReportError(err) end
		end)

		VT:RegisterStyleRefresh(Layout)
	end,

	update = function()
		InvalidateInstance()
		Refresh()
	end,

	options = function(args)
		local function get(key)
			return function() return DB()[key] end
		end
		local function set(key)
			return function(_, v)
				DB()[key] = v
				Refresh()
			end
		end
		local function getColor(prefix)
			return function()
				local cfg = DB()
				return cfg[prefix .. "R"], cfg[prefix .. "G"], cfg[prefix .. "B"]
			end
		end
		local function setColor(prefix)
			return function(_, r, g, b)
				local cfg = DB()
				cfg[prefix .. "R"], cfg[prefix .. "G"], cfg[prefix .. "B"] = r, g, b
				Refresh()
			end
		end

		args.groupKicks = {
			order = 105,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon("Group Kicks", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Interrupt.tga"),
			args = {
				general = {
					order = 1,
					type = "group",
					name = "General",
					args = {
						header = VT:OptHeader("Group Kicks", 0),
						desc = VT:OptDesc(
							"A list of your group's interrupts: each member's kick as an icon, greyed with a timer while it is "
								.. "down, and their name in class color. Nobody else needs any addon - kicks are read from Blizzard's "
								.. "own damage meter data, and each cooldown is a model (base cooldown plus the talents read by "
								.. "inspecting the member before the key), so a kick that interrupts nothing is not seen.\n\n"
								.. "Runs in Mythic and Mythic+ dungeons (5-man groups). Move it with /moveui.\n",
							1
						),
						enable = VT:OptToggle("Enable", nil, 2, get("enable"), set("enable")),
						showPlayer = VT:OptToggle(
							"Show Player Interrupt",
							"Also list your own interrupt (from your own casts). Off by default - it is on your action bars already.",
							3,
							get("showPlayer"),
							set("showPlayer")
						),
						where = VT:OptSelect("Show In", nil, 4, {
							MYTHICPLUS = "Mythic+ only",
							MYTHIC = "Mythic and Mythic+",
							ALL = "All dungeons",
						}, get("where"), set("where"), { sorting = { "MYTHICPLUS", "MYTHIC", "ALL" } }),
						preview = VT:OptExecute(
							"Toggle Preview",
							"Show sample rows to position and style the list.",
							5,
							function() SetPreview(not preview) end
						),
					},
				},
				appearance = {
					order = 2,
					type = "group",
					name = "Appearance",
					args = {
						growDirection = VT:OptSelect(
							"Grow Direction",
							nil,
							1,
							{ DOWN = "Down", UP = "Up" },
							get("growDirection"),
							set("growDirection"),
							{ sorting = { "DOWN", "UP" } }
						),
						nameSide = VT:OptSelect(
							"Name Side",
							"Which side of the icon the name sits on.",
							2,
							{ RIGHT = "Right", LEFT = "Left" },
							get("nameSide"),
							set("nameSide"),
							{ sorting = { "RIGHT", "LEFT" } }
						),
						iconSize = VT:OptSlider("Icon Size", nil, 3, 16, 64, 0.1, get("iconSize"), set("iconSize")),
						spacing = VT:OptSlider("Row Spacing", nil, 4, 0, 20, 0.1, get("spacing"), set("spacing")),
						nameGap = VT:OptSlider("Name Gap", "Space between the icon and the name.", 5, 0, 30, 0.1, get("nameGap"), set("nameGap")),
						nameChars = VT:OptSelect(
							"Name Length",
							"How many characters of the name to show, like the name tags. Full Name shows all of it, cut off at Name Width.",
							5.5,
							{ [0] = "Full Name", [5] = "5 characters", [10] = "10 characters" },
							get("nameChars"),
							set("nameChars"),
							{ sorting = { 0, 5, 10 } }
						),
						nameWidth = VT:OptSlider(
							"Name Width",
							"Space kept for the name, which sets the width of the list and its mover. Only cuts names off when Name Length is Full Name.",
							6,
							40,
							250,
							0.1,
							get("nameWidth"),
							set("nameWidth")
						),
						nameFontSize = VT:OptSlider("Name Font Size", nil, 7, 8, 28, 1, get("nameFontSize"), set("nameFontSize")),
						classColorName = VT:OptToggle("Class Color Name", nil, 8, get("classColorName"), set("classColorName")),
						nameColor = VT:OptColor("Name Color", "Used when class color is off.", 9, getColor("nameColor"), setColor("nameColor"), {
							disabled = function() return DB().classColorName end,
						}),
						timerFontSize = VT:OptSlider("Timer Font Size", nil, 10, 8, 32, 1, get("timerFontSize"), set("timerFontSize")),
						timerColor = VT:OptColor("Timer Color", nil, 11, getColor("timerColor"), setColor("timerColor")),
						decimals = VT:OptToggle("Tenths Under 10s", nil, 12, get("decimals"), set("decimals")),
						desaturate = VT:OptToggle("Grey Icon On Cooldown", nil, 13, get("desaturate"), set("desaturate")),
						showSwipe = VT:OptToggle("Cooldown Swipe", nil, 14, get("showSwipe"), set("showSwipe")),
					},
				},
			},
		}
	end,
})
