local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local KD = VT.KickData

-- Group Kicks: one row per party member with an interrupt - its icon, greyed with a countdown while
-- it is on cooldown - and the member's name. Works with ValuTools alone (no addon messages).
--
-- How a kick is seen. Other members' casts don't reach us in a dungeon, but Blizzard's damage meter
-- does count interrupts per member (Interrupts type, Current session). Each member's meter source has
-- a list of the enemy spells they stopped (its length is readable) and a count (readable out of
-- combat, hidden - secret - in combat). After every meter update each member is compared with the
-- previous reading:
--   * the source just appeared or its list got longer: they kicked;
--   * both counts readable: they kicked if the count went up;
--   * counts hidden: the mark is drawn "unsure". A probe StatusBar (reverse fill, invisible) gets
--     min -1, max = new count, value = old count, so its fill is full when nothing changed. A clip
--     frame spans from the probe's left edge to the fill's left edge: empty when the count is the
--     same, as wide as the icon (and more) when it rose. The greyed icon, swipe and countdown sit in
--     that clip, so only the member who really kicked shows it, without Lua ever reading the count.
-- Cooldowns come from GroupKicksData (base, spec and talents read by inspecting before the key).
-- The meter's data API works with Blizzard's meter window hidden (damageMeterEnabled 0).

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

local Meter = C_DamageMeter
local TYPE_INTERRUPTS = Enum.DamageMeterType and Enum.DamageMeterType.Interrupts
local SESSION_CURRENT = Enum.DamageMeterSessionType and Enum.DamageMeterSessionType.Current
local INSPECT_CONFIG = Constants
		and Constants.TraitConsts
		and Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID
	or -1

local PARTY = { "party1", "party2", "party3", "party4" }
local PET_OF = {
	player = "pet",
	party1 = "partypet1",
	party2 = "partypet2",
	party3 = "partypet3",
	party4 = "partypet4",
}
local DIFFICULTY_KEYSTONE, DIFFICULTY_MYTHIC = 8, 23
local MARKS_PER_ROW = 12 -- unsure marks pile up on members who don't kick; the oldest go first
local PROBE_ICONS = 100 -- probe length in icon widths: keeps a rise visible up to ~99 counted kicks
local INSPECT_TIMEOUT, INSPECT_MAX_FAILS = 3, 3

local PREVIEW = {
	{ unit = "preview1", name = "Tankington", class = "WARRIOR", spell = 6552, cd = 15 },
	{ unit = "preview2", name = "Stabsworth", class = "ROGUE", spell = 1766, cd = 15, elapsed = 6 },
	{ unit = "preview3", name = "Frostbolt", class = "MAGE", spell = 2139, cd = 20 },
	{ unit = "preview4", name = "Windfury", class = "SHAMAN", spell = 57994, cd = 12, elapsed = 7 },
}

local members = {} -- unit -> member (player + party)
local lastRead = {} -- unit -> { guid, entries, count } from the previous meter reading
local rows = {} -- unit -> row frame (rows[unit].marks = its live marks, newest last)
local liveMarks, spareMarks = {}, {}
local shownList = {}

local holder, meterEvents, selfCasts, petCasts, zoneEvents
local paintTicker, inspectTicker, rosterTimer
local running, previewing = false, false
local startWhenOutOfCombat, resizeMoverOutOfCombat = false, false
local inspecting -- { unit, guid, since }
local zoneKind, zoneDifficulty
local lastMeterUpdate = -1
local warnedUnavailable, lastErrorAt = false, 0

local Layout

local function DB() return E.db.ValuTools and E.db.ValuTools.groupKicks end

local function Plain(v)
	if v ~= nil and not issecretvalue(v) then return v end
	return nil
end

local function Fail(err)
	local now = GetTime()
	if now - lastErrorAt < 10 then return end
	lastErrorAt = now
	E:Print("|cffff0000VT GroupKicks:|r " .. tostring(err))
end

local function Trace(msg) VT:DebugPrint("groupKicks", msg) end

---------------------------------------------------------------------------
-- When it runs: 5-man instances of the chosen difficulty. GetInstanceInfo is only read on zone events
-- (calling it often has crashed the client before, see BuffReminders).
---------------------------------------------------------------------------
local function ReadZone()
	local _, kind, difficulty = GetInstanceInfo()
	zoneKind, zoneDifficulty = kind or "none", difficulty or 0
end

local function WantRunning()
	local cfg = DB()
	if not (cfg and cfg.enable and Meter and TYPE_INTERRUPTS and SESSION_CURRENT) then
		return false
	end
	if not zoneKind then ReadZone() end
	if zoneKind ~= "party" then return false end
	if cfg.where == "ALL" then return true end
	if cfg.where == "MYTHICPLUS" then return zoneDifficulty == DIFFICULTY_KEYSTONE end
	return zoneDifficulty == DIFFICULTY_KEYSTONE or zoneDifficulty == DIFFICULTY_MYTHIC
end

local function KeystoneActive()
	local ok, active = pcall(C_ChallengeMode.IsChallengeModeActive)
	return ok and active == true
end

---------------------------------------------------------------------------
-- Members
---------------------------------------------------------------------------
local function NpcFromGUID(guid)
	local id = select(6, strsplit("-", guid))
	return tonumber(id)
end

-- nil: no pet out; 0: a pet we could not identify; else its NPC ID.
local function PetNpc(unit)
	local pet = PET_OF[unit]
	if not (pet and UnitExists(pet)) then return nil end
	local guid = Plain(UnitGUID(pet))
	return guid and NpcFromGUID(guid) or 0
end

local function IsRealPlayer(unit)
	if unit == "player" then return true end
	local ok, isPlayer = pcall(UnitIsPlayer, unit)
	return ok and Plain(isPlayer) == true
end

-- Recomputes the interrupt and its cooldowns; true when anything shown changed.
local function Recompute(m)
	local spell, spec = KD.ForMember(m.class, m.spec, m.role, m.talents, m.pet)
	local cd, cdHit
	if spell then
		cd, cdHit = KD.Cooldowns(spell, spec, m.talents)
	end
	if m.spell == spell and m.cd == cd and m.cdHit == cdHit then return false end
	m.spell, m.cd, m.cdHit = spell, cd, cdHit
	return true
end

local function ReadOwnBuild(m)
	local index = VT.API.GetSpecialization()
	local spec = index and VT.API.GetSpecializationInfo(index)
	m.spec = (type(spec) == "number" and spec > 0) and spec or nil
	m.talents = m.talents or {}
	wipe(m.talents)
	for spellID in pairs(KD.TALENTS) do
		if VT.API.IsPlayerSpell(spellID) then m.talents[spellID] = true end
	end
	m.inspected = true
end

-- Refreshes one group slot; true when its row needs redrawing.
local function UpdateMember(unit)
	local guid = UnitExists(unit) and IsRealPlayer(unit) and Plain(UnitGUID(unit)) or nil
	local m = members[unit]
	if not guid then
		if not m then return false end
		members[unit], lastRead[unit] = nil, nil
		return true
	end
	local fresh = not m or m.guid ~= guid
	if fresh then
		m = { unit = unit, guid = guid }
		members[unit], lastRead[unit] = m, nil
	end
	local _, class = UnitClass(unit)
	m.class = Plain(class) or m.class
	local ok, role = pcall(UnitGroupRolesAssigned, unit)
	if ok then m.role = Plain(role) or m.role end
	m.name = Plain((UnitName(unit))) or m.name
	m.pet = PetNpc(unit)
	if unit == "player" then ReadOwnBuild(m) end
	local changed = Recompute(m)
	return fresh or changed
end

---------------------------------------------------------------------------
-- Meter readings
---------------------------------------------------------------------------
-- Demon interrupts are credited to the demon's own meter source.
local function SourceOf(m)
	if KD.IsPetInterrupt(m.spell) then
		local pet = PET_OF[m.unit]
		local guid = pet and UnitExists(pet) and Plain(UnitGUID(pet))
		if guid then return guid end
	end
	return m.guid
end

-- Length of the kicked-spells list (nil when the meter has no source for this GUID yet) and the count.
local function ReadSource(guid)
	local ok, source =
		pcall(Meter.GetCombatSessionSourceFromType, SESSION_CURRENT, TYPE_INTERRUPTS, guid)
	if not ok or type(source) ~= "table" or issecretvalue(source) then return nil end
	local list = source.combatSpells
	if type(list) ~= "table" or issecretvalue(list) then return nil end
	return #list, source.totalAmount
end

local function Remember(unit)
	local m = members[unit]
	if not m then
		lastRead[unit] = nil
		return
	end
	local guid = SourceOf(m)
	local entries, count = ReadSource(guid)
	lastRead[unit] = { guid = guid, entries = entries, count = count }
end

-- Start from the meter as it is now, with no kick drawn (combat start, reset, new zone).
local function RememberAll()
	wipe(lastRead)
	for _, unit in ipairs(PARTY) do
		Remember(unit)
	end
end

---------------------------------------------------------------------------
-- Marks: what is drawn over a row's icon while its kick is down
---------------------------------------------------------------------------
local function CreateMark()
	local mark = {}
	mark.root = CreateFrame("Frame", nil, E.UIParent)
	mark.root:Hide()
	mark.probe = CreateFrame("StatusBar", nil, mark.root)
	mark.probe:SetStatusBarTexture(E.media.blankTex)
	mark.probe:SetReverseFill(true)
	mark.probe:SetAlpha(0)
	mark.edge = mark.probe:GetStatusBarTexture()
	if mark.edge.SetSnapToPixelGrid then
		mark.edge:SetSnapToPixelGrid(false)
		mark.edge:SetTexelSnappingBias(0)
	end
	mark.window = CreateFrame("Frame", nil, mark.root)
	mark.window:SetClipsChildren(true)
	mark.art = mark.window:CreateTexture(nil, "ARTWORK")
	mark.art:SetTexCoord(unpack(E.TexCoords))
	mark.spin = CreateFrame("Cooldown", nil, mark.window, "CooldownFrameTemplate")
	mark.spin:SetHideCountdownNumbers(true)
	mark.spin:SetDrawEdge(false)
	mark.spin:SetDrawBling(false)
	mark.spin:SetSwipeColor(0, 0, 0, 0.65)
	mark.textFrame = CreateFrame("Frame", nil, mark.window)
	mark.text = mark.textFrame:CreateFontString(nil, "OVERLAY")
	mark.text:SetPoint("CENTER")
	return mark
end

-- Newest mark on top: every mark takes four frame levels above the icon.
local function StackMarks(row)
	local base = row.icon:GetFrameLevel() + 1
	for i, mark in ipairs(row.marks) do
		local level = base + (i - 1) * 4
		mark.root:SetFrameLevel(level)
		mark.probe:SetFrameLevel(level)
		mark.window:SetFrameLevel(level + 1)
		mark.spin:SetFrameLevel(level + 2)
		mark.textFrame:SetFrameLevel(level + 3)
	end
end

local function FitMark(mark, row)
	local icon, inset = row.icon, E:Scale(1)
	mark.root:SetParent(icon)
	mark.root:ClearAllPoints()
	mark.root:SetAllPoints(icon)
	for _, region in ipairs({ mark.art, mark.spin }) do
		region:ClearAllPoints()
		region:SetPoint("TOPLEFT", icon, "TOPLEFT", inset, -inset)
		region:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -inset, inset)
	end
	mark.textFrame:ClearAllPoints()
	mark.textFrame:SetAllPoints(icon)
	mark.window:ClearAllPoints()
	if mark.unsure then
		local extra = 4
		local probe = mark.probe
		probe:Show()
		probe:ClearAllPoints()
		probe:SetPoint("LEFT", icon, "LEFT", -extra / 2, 0)
		probe:SetSize(PROBE_ICONS * (row.size + extra), row.size + extra)
		-- min -1: a member whose count is 0 would otherwise get min == max, a bar with no defined fill
		probe:SetMinMaxValues(-1, mark.countNow)
		probe:SetValue(mark.countBefore)
		mark.window:SetPoint("TOPLEFT", probe, "TOPLEFT")
		mark.window:SetPoint("BOTTOMLEFT", probe, "BOTTOMLEFT")
		mark.window:SetPoint("TOPRIGHT", mark.edge, "TOPLEFT")
		mark.window:SetPoint("BOTTOMRIGHT", mark.edge, "BOTTOMLEFT")
	else
		mark.probe:Hide()
		mark.window:SetAllPoints(icon)
	end
end

local function PaintMark(mark, row, cfg)
	mark.art:SetTexture(row.iconTexture)
	mark.art:SetDesaturated(cfg.desaturate)
	local shade = cfg.desaturate and 0.65 or 1
	mark.art:SetVertexColor(shade, shade, shade)
	mark.spin:SetShown(cfg.showSwipe)
	VT:ApplyFontStyle(mark.text, cfg.timerFontSize)
	mark.text:SetTextColor(cfg.timerColorR, cfg.timerColorG, cfg.timerColorB)
end

local function RemoveValue(list, value)
	for i = #list, 1, -1 do
		if list[i] == value then
			table.remove(list, i)
			return
		end
	end
end

local function DropMark(mark)
	local row = rows[mark.unit]
	if row then RemoveValue(row.marks, mark) end
	RemoveValue(liveMarks, mark)
	mark.root:Hide()
	mark.spin:SetCooldown(0, 0)
	mark.probe:SetMinMaxValues(0, 1)
	mark.probe:SetValue(1)
	mark.unit, mark.countBefore, mark.countNow, mark.lastText = nil, nil, nil, nil
	spareMarks[#spareMarks + 1] = mark
	if row then StackMarks(row) end
end

local function DropRowMarks(unit)
	local row = rows[unit]
	if not row then return end
	for i = #row.marks, 1, -1 do
		DropMark(row.marks[i])
	end
end

local function DropAllMarks()
	for i = #liveMarks, 1, -1 do
		DropMark(liveMarks[i])
	end
end

local function Countdown(left, tenths)
	if left < 10 and tenths then return ("%.1f"):format(left) end
	return tostring(math.ceil(left))
end

local AddMark

local function Paint()
	local cfg, now = DB(), GetTime()
	if previewing then
		for _, sample in ipairs(PREVIEW) do
			local row = rows[sample.unit]
			if sample.elapsed and row and row.inUse and #row.marks == 0 then
				AddMark(sample.unit, now - sample.elapsed, sample.cd)
			end
		end
	end
	for i = #liveMarks, 1, -1 do
		local mark = liveMarks[i]
		local left = mark.ends - now
		if left <= 0 then
			DropMark(mark)
		elseif cfg then
			local text = Countdown(left, cfg.decimals)
			if text ~= mark.lastText then
				mark.lastText = text
				mark.text:SetText(text)
			end
		end
	end
	if #liveMarks == 0 and not previewing and paintTicker then
		paintTicker:Cancel()
		paintTicker = nil
	end
end

-- countBefore/countNow are only given for an unsure kick (hidden counts, see the top of the file).
AddMark = function(unit, start, duration, countBefore, countNow)
	local row, cfg = rows[unit], DB()
	if not (row and row.inUse and cfg and duration) then return end
	if #row.marks >= MARKS_PER_ROW then DropMark(row.marks[1]) end
	local mark = table.remove(spareMarks) or CreateMark()
	mark.unit, mark.ends, mark.lastText = unit, start + duration, nil
	mark.unsure = countBefore ~= nil
	mark.countBefore, mark.countNow = countBefore, countNow
	row.marks[#row.marks + 1] = mark
	liveMarks[#liveMarks + 1] = mark
	FitMark(mark, row)
	PaintMark(mark, row, cfg)
	StackMarks(row)
	mark.spin:SetCooldown(start, duration)
	mark.root:Show()
	if not paintTicker then paintTicker = C_Timer.NewTicker(0.1, Paint) end
end

---------------------------------------------------------------------------
-- Kick detection
---------------------------------------------------------------------------
local function IsNumber(v) return v ~= nil and not issecretvalue(v) and type(v) == "number" end

local function CompareMember(unit, now)
	local m = members[unit]
	if not m then return end
	local guid = SourceOf(m)
	local entries, count = ReadSource(guid)
	local before = lastRead[unit]
	lastRead[unit] = { guid = guid, entries = entries, count = count }
	if entries == nil then return end -- no meter source yet: nothing kicked

	local duration = m.spell and (m.cdHit or m.cd)
	local sameSource = before and before.guid == guid
	local detail = ("list %s->%d"):format(tostring(before and before.entries or "none"), entries)
	if not duration then
		Trace(("%s skipped (no interrupt known), %s"):format(unit, detail))
	elseif not sameSource then
		Trace(("%s skipped (no earlier reading), %s"):format(unit, detail))
	elseif before.entries == nil or entries > before.entries then
		Trace(("%s kicked (list), %s, cooldown %.1fs"):format(unit, detail, duration))
		AddMark(unit, now, duration)
	elseif IsNumber(count) and IsNumber(before.count) then
		if count > before.count then
			Trace(
				("%s kicked (count %d->%d), cooldown %.1fs"):format(
					unit,
					before.count,
					count,
					duration
				)
			)
			AddMark(unit, now, duration)
		end
	elseif count ~= nil and before.count ~= nil then
		Trace(("%s maybe kicked (count hidden), %s, cooldown %.1fs"):format(unit, detail, duration))
		AddMark(unit, now, duration, before.count, count)
	else
		Trace(("%s skipped (no count), %s"):format(unit, detail))
	end
end

local function OnMeterUpdate()
	local now = GetTime()
	if now == lastMeterUpdate then return end -- several events in one frame
	lastMeterUpdate = now
	for _, unit in ipairs(PARTY) do
		CompareMember(unit, now)
	end
end

-- Your own row comes from your own casts (exact, no meter needed).
local function OnOwnCast(_, _, _, _, spellID)
	if issecretvalue(spellID) or not KD.FromOwnCast(spellID) then return end
	local cfg, me = DB(), members.player
	if not (cfg and cfg.showPlayer and me and me.spell and me.cd) then return end
	DropRowMarks("player")
	AddMark("player", GetTime(), me.cd)
end

---------------------------------------------------------------------------
-- Inspecting: spec and talents of the other members, read one at a time out of combat and outside
-- a running key. A step every second sends the next request; a request unanswered after 3s counts
-- as a failure, and a member is given up on after 3 failures.
---------------------------------------------------------------------------
local function UserInspecting()
	if InspectFrame and InspectFrame:IsShown() then return true end
	local talents = PlayerSpellsFrame
	return talents ~= nil and talents.IsInspecting ~= nil and talents:IsInspecting() == true
end

local function ReleaseInspect()
	inspecting = nil
	if ClearInspectPlayer and not UserInspecting() then pcall(ClearInspectPlayer) end
end

-- Spell ID of a talent node's chosen entry, and whether the node has any points at all.
local function NodeSpell(nodeID)
	local node = C_Traits.GetNodeInfo(INSPECT_CONFIG, nodeID)
	local rank = node and node.activeRank
	if not (node and node.activeEntry and type(rank) == "number" and rank > 0) then
		return nil, false
	end
	local entry = C_Traits.GetEntryInfo(INSPECT_CONFIG, node.activeEntry.entryID)
	local definition = entry
		and entry.definitionID
		and C_Traits.GetDefinitionInfo(entry.definitionID)
	return definition and definition.spellID, true
end

local function InspectedTalents()
	if not (C_Traits and C_Traits.HasValidInspectData and C_Traits.HasValidInspectData()) then
		return nil
	end
	local config = C_Traits.GetConfigInfo(INSPECT_CONFIG)
	if not (config and type(config.treeIDs) == "table") then return nil end
	local found, anyPoints = {}, false
	for _, treeID in ipairs(config.treeIDs) do
		for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
			local spellID, spent = NodeSpell(nodeID)
			anyPoints = anyPoints or spent
			if spellID and KD.TALENTS[spellID] then found[spellID] = true end
		end
	end
	return anyPoints and found or nil
end

local function InspectStep()
	if inspecting then
		if GetTime() - inspecting.since < INSPECT_TIMEOUT then return end
		local m = members[inspecting.unit]
		if m and m.guid == inspecting.guid then m.inspectFails = (m.inspectFails or 0) + 1 end
		ReleaseInspect()
	end
	if InCombatLockdown() or KeystoneActive() or UserInspecting() then return end
	for _, unit in ipairs(PARTY) do
		local m = members[unit]
		if
			m
			and not m.inspected
			and (m.inspectFails or 0) < INSPECT_MAX_FAILS
			and CanInspect(unit)
		then
			inspecting = { unit = unit, guid = m.guid, since = GetTime() }
			NotifyInspect(unit)
			return
		end
	end
end

local function OnInspectReady(guid)
	if not (inspecting and Plain(guid) == inspecting.guid) then return end
	local unit = inspecting.unit
	local m = members[unit]
	if m and m.guid == inspecting.guid then
		local ok, spec = pcall(C_SpecializationInfo.GetInspectSpecialization, unit)
		spec = ok and Plain(spec)
		if type(spec) == "number" and spec > 0 then m.spec = spec end
		m.talents = InspectedTalents() or m.talents
		m.inspected = true
		if Recompute(m) then Layout() end
	end
	ReleaseInspect()
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function GetRow(unit)
	local row = rows[unit]
	if row then return row end
	row = CreateFrame("Frame", nil, holder)
	row.marks = {}
	row.icon = CreateFrame("Frame", nil, row, "BackdropTemplate")
	VT:ApplySegmentStyle(row.icon)
	row.art = row.icon:CreateTexture(nil, "ARTWORK")
	row.art:SetTexCoord(unpack(E.TexCoords))
	row.label = row:CreateFontString(nil, "OVERLAY")
	row.label:SetWordWrap(false)
	rows[unit] = row
	return row
end

local function DrawRow(row, entry, cfg, size, width)
	local inset, gap = E:Scale(1), E:Scale(cfg.nameGap)
	row.size = size
	row:SetSize(width, size)
	row.icon:SetSize(size, size)
	row.icon:ClearAllPoints()
	row.label:ClearAllPoints()
	local nameLeft = cfg.nameSide == "LEFT"
	row.icon:SetPoint(nameLeft and "RIGHT" or "LEFT", row, nameLeft and "RIGHT" or "LEFT")
	row.label:SetPoint(
		nameLeft and "RIGHT" or "LEFT",
		row.icon,
		nameLeft and "LEFT" or "RIGHT",
		nameLeft and -gap or gap,
		0
	)
	row.label:SetJustifyH(nameLeft and "RIGHT" or "LEFT")
	-- A name cut to N characters sizes itself; a full name is cut at the reserved width.
	row.label:SetWidth(cfg.nameChars > 0 and 0 or math.max(width - size - gap, 1))
	VT:ApplyFontStyle(row.label, cfg.nameFontSize)
	local classColor = cfg.classColorName and RAID_CLASS_COLORS[entry.class]
	if classColor then
		row.label:SetTextColor(classColor.r, classColor.g, classColor.b)
	else
		row.label:SetTextColor(cfg.nameColorR, cfg.nameColorG, cfg.nameColorB)
	end
	local name = entry.name or entry.class or ""
	row.label:SetText(cfg.nameChars > 0 and E:ShortenString(name, cfg.nameChars) or name)
	row.iconTexture = C_Spell.GetSpellTexture(entry.spell) or 134400
	row.art:SetTexture(row.iconTexture)
	row.art:ClearAllPoints()
	row.art:SetPoint("TOPLEFT", row.icon, "TOPLEFT", inset, -inset)
	row.art:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", -inset, inset)
end

local function Shown()
	wipe(shownList)
	local cfg = DB()
	if previewing then
		for _, sample in ipairs(PREVIEW) do
			shownList[#shownList + 1] = sample
		end
	elseif running and cfg then
		if cfg.showPlayer and members.player and members.player.spell then
			shownList[1] = members.player
		end
		for _, unit in ipairs(PARTY) do
			local m = members[unit]
			if m and m.class and m.spell then shownList[#shownList + 1] = m end
		end
	end
	return shownList
end

-- ElvUI only resizes a mover with its frame out of combat, and doesn't retry later.
local function ResizeMover()
	local mover = holder and holder.mover
	if not mover then return end
	if InCombatLockdown() then
		resizeMoverOutOfCombat = true
		return
	end
	resizeMoverOutOfCombat = false
	mover:SetSize(holder:GetSize())
end

Layout = function()
	local cfg = DB()
	if not (holder and cfg) then return end
	local size = E:Scale(cfg.iconSize)
	local gap = E:Scale(cfg.spacing)
	-- The whole width is scaled once so it matches an ElvUI frame of the same total width.
	local width = E:Scale(cfg.iconSize + cfg.nameGap + cfg.nameWidth)
	local slots = cfg.showPlayer and 5 or 4
	holder:SetSize(width, slots * size + (slots - 1) * gap)
	ResizeMover()

	for _, row in pairs(rows) do
		row.inUse = false
	end
	local upward = cfg.growDirection == "UP"
	for i, entry in ipairs(Shown()) do
		local row = GetRow(entry.unit)
		row.inUse = true
		DrawRow(row, entry, cfg, size, width)
		row:ClearAllPoints()
		local offset = (i - 1) * (size + gap)
		if upward then
			row:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, offset)
		else
			row:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -offset)
		end
		row:Show()
		for _, mark in ipairs(row.marks) do
			FitMark(mark, row)
			PaintMark(mark, row, cfg)
		end
		StackMarks(row)
	end
	for unit, row in pairs(rows) do
		if not row.inUse then
			row:Hide()
			DropRowMarks(unit)
		end
	end
	holder:SetShown(running or previewing)
	if previewing and not paintTicker then paintTicker = C_Timer.NewTicker(0.1, Paint) end
end

---------------------------------------------------------------------------
-- Running
---------------------------------------------------------------------------
local function SyncGroup()
	local changed = UpdateMember("player")
	for _, unit in ipairs(PARTY) do
		if UpdateMember(unit) then changed = true end
		if members[unit] and not lastRead[unit] then Remember(unit) end
	end
	return changed
end

local function SyncGroupSoon()
	if rosterTimer then return end
	rosterTimer = C_Timer.NewTimer(0.2, function()
		rosterTimer = nil
		if running and SyncGroup() then Layout() end
	end)
end

local METER_EVENTS = {
	"DAMAGE_METER_COMBAT_SESSION_UPDATED",
	"DAMAGE_METER_RESET",
	"GROUP_ROSTER_UPDATE",
	"PLAYER_SPECIALIZATION_CHANGED",
	"TRAIT_CONFIG_UPDATED",
	"INSPECT_READY",
	"PLAYER_REGEN_DISABLED",
	"UNIT_PET",
}

local function OnMeterEvent(_, event, arg)
	if event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
		if arg == TYPE_INTERRUPTS then OnMeterUpdate() end
	elseif event == "DAMAGE_METER_RESET" or event == "PLAYER_REGEN_DISABLED" then
		RememberAll()
	elseif event == "GROUP_ROSTER_UPDATE" then
		SyncGroupSoon()
	elseif event == "INSPECT_READY" then
		OnInspectReady(arg)
	elseif event == "TRAIT_CONFIG_UPDATED" then
		if UpdateMember("player") then Layout() end
	elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
		local unit = arg or "player"
		local m = members[unit]
		if unit ~= "player" and m then
			m.spec, m.talents, m.inspected, m.inspectFails = nil, nil, nil, nil -- read them again
		end
		if UpdateMember(unit) then Layout() end
	elseif event == "UNIT_PET" then
		local m = arg and members[arg]
		if m and m.class == "WARLOCK" then
			if UpdateMember(arg) then Layout() end
			if arg ~= "player" then Remember(arg) end
		end
	end
end

local function WarnIfMeterUnavailable()
	if warnedUnavailable then return end
	local ok, available, why = pcall(Meter.IsDamageMeterAvailable)
	if ok and available == false then
		warnedUnavailable = true
		E:Print(
			"Group Kicks: Blizzard's damage meter data is unavailable ("
				.. tostring(why)
				.. "), so other members' interrupts can't be tracked."
		)
	end
end

local function Start()
	running = true
	WarnIfMeterUnavailable()
	for _, event in ipairs(METER_EVENTS) do
		local ok, err = pcall(meterEvents.RegisterEvent, meterEvents, event)
		if not ok then Fail(event .. ": " .. tostring(err)) end
	end
	selfCasts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	if E.myclass == "WARLOCK" then petCasts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "pet") end
	SyncGroup()
	RememberAll()
	if not inspectTicker then inspectTicker = C_Timer.NewTicker(1, InspectStep) end
	Layout()
	Trace(("started, damageMeterEnabled=%s"):format(tostring(GetCVar("damageMeterEnabled"))))
end

local function Stop()
	running = false
	meterEvents:UnregisterAllEvents()
	selfCasts:UnregisterAllEvents()
	petCasts:UnregisterAllEvents()
	if inspectTicker then
		inspectTicker:Cancel()
		inspectTicker = nil
	end
	if inspecting then ReleaseInspect() end
	wipe(lastRead)
	DropAllMarks()
	Layout()
	Trace("stopped")
end

-- Registering events is avoided in combat, so a change waits for the end of the fight.
local function Decide()
	if not meterEvents then return end
	local want = WantRunning()
	if want == running then return end
	if InCombatLockdown() then
		startWhenOutOfCombat = true
		return
	end
	startWhenOutOfCombat = false
	if want then
		Start()
	else
		Stop()
	end
end

local function Refresh()
	Decide()
	Layout()
end

local function OnZoneEvent(_, event)
	if event == "PLAYER_REGEN_ENABLED" then
		if resizeMoverOutOfCombat then ResizeMover() end
		if startWhenOutOfCombat then Refresh() end
		return
	end
	ReadZone()
	if event == "PLAYER_ENTERING_WORLD" then
		DropAllMarks()
		if inspecting then ReleaseInspect() end
	end
	Decide()
	if running then
		SyncGroup()
		if event == "PLAYER_ENTERING_WORLD" then RememberAll() end
		Layout()
	end
end

local function TogglePreview()
	previewing = not previewing
	if not previewing then
		for _, sample in ipairs(PREVIEW) do
			DropRowMarks(sample.unit)
		end
	end
	Layout()
end

local function Guarded(fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then Fail(err) end
	end
end

---------------------------------------------------------------------------
-- Register
---------------------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "groupKicks",
	debugLabel = "Group Kicks",

	init = function()
		holder = CreateFrame("Frame", "VT_GroupKicksFrame", E.UIParent)
		holder:SetPoint("TOPLEFT", E.UIParent, "LEFT", 40, 110)
		holder:Hide()
		Layout() -- the mover copies the frame's size when it is created
		E:CreateMover(
			holder,
			"VTGroupKicksMover",
			"ValuTools: Group Kicks",
			nil,
			nil,
			nil,
			"ALL,GENERAL,VALUTOOLS"
		)

		meterEvents = CreateFrame("Frame")
		meterEvents:SetScript("OnEvent", Guarded(OnMeterEvent))
		selfCasts = CreateFrame("Frame")
		selfCasts:SetScript("OnEvent", Guarded(OnOwnCast))
		petCasts = CreateFrame("Frame")
		petCasts:SetScript("OnEvent", Guarded(OnOwnCast))

		zoneEvents = CreateFrame("Frame")
		for _, event in ipairs({
			"PLAYER_ENTERING_WORLD",
			"ZONE_CHANGED_NEW_AREA",
			"PLAYER_DIFFICULTY_CHANGED",
			"PLAYER_REGEN_ENABLED",
		}) do
			zoneEvents:RegisterEvent(event)
		end
		zoneEvents:SetScript("OnEvent", Guarded(OnZoneEvent))

		VT:RegisterStyleRefresh(Layout)
	end,

	update = function()
		ReadZone()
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
			name = VT:TabIcon(
				"Group Kicks",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Interrupt.tga"
			),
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
						where = VT:OptSelect(
							"Show In",
							nil,
							4,
							{
								MYTHICPLUS = "Mythic+ only",
								MYTHIC = "Mythic and Mythic+",
								ALL = "All dungeons",
							},
							get("where"),
							set("where"),
							{ sorting = { "MYTHICPLUS", "MYTHIC", "ALL" } }
						),
						preview = VT:OptExecute(
							"Toggle Preview",
							"Show sample rows to position and style the list.",
							5,
							TogglePreview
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
						iconSize = VT:OptSlider(
							"Icon Size",
							nil,
							3,
							16,
							64,
							0.1,
							get("iconSize"),
							set("iconSize")
						),
						spacing = VT:OptSlider(
							"Row Spacing",
							nil,
							4,
							0,
							20,
							0.1,
							get("spacing"),
							set("spacing")
						),
						nameGap = VT:OptSlider(
							"Name Gap",
							"Space between the icon and the name.",
							5,
							0,
							30,
							0.1,
							get("nameGap"),
							set("nameGap")
						),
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
						nameFontSize = VT:OptSlider(
							"Name Font Size",
							nil,
							7,
							8,
							28,
							1,
							get("nameFontSize"),
							set("nameFontSize")
						),
						classColorName = VT:OptToggle(
							"Class Color Name",
							nil,
							8,
							get("classColorName"),
							set("classColorName")
						),
						nameColor = VT:OptColor(
							"Name Color",
							"Used when class color is off.",
							9,
							getColor("nameColor"),
							setColor("nameColor"),
							{
								disabled = function() return DB().classColorName end,
							}
						),
						timerFontSize = VT:OptSlider(
							"Timer Font Size",
							nil,
							10,
							8,
							32,
							1,
							get("timerFontSize"),
							set("timerFontSize")
						),
						timerColor = VT:OptColor(
							"Timer Color",
							nil,
							11,
							getColor("timerColor"),
							setColor("timerColor")
						),
						decimals = VT:OptToggle(
							"Tenths Under 10s",
							nil,
							12,
							get("decimals"),
							set("decimals")
						),
						desaturate = VT:OptToggle(
							"Grey Icon On Cooldown",
							nil,
							13,
							get("desaturate"),
							set("desaturate")
						),
						showSwipe = VT:OptToggle(
							"Cooldown Swipe",
							nil,
							14,
							get("showSwipe"),
							set("showSwipe")
						),
					},
				},
			},
		}
	end,
})
