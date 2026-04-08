local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Tracked spells: spellID → baseCooldown (seconds)
-- Major defensives and utility CDs worth tracking in group content.
----------------------------------------------------------------
local TRACKED_SPELLS = {
	-- ── Death Knight ──────────────────────────────────────────
	[48792] = 180, -- Icebound Fortitude
	[55233] = 120, -- Vampiric Blood
	[49028] = 120, -- Dancing Rune Weapon
	-- ── Demon Hunter ──────────────────────────────────────────
	[196718] = 180, -- Darkness
	[212800] = 120, -- Blur
	[187827] = 180, -- Metamorphosis (Vengeance)
	-- ── Druid ─────────────────────────────────────────────────
	[22812] = 60, -- Barkskin
	[61336] = 120, -- Survival Instincts
	[740] = 180, -- Tranquility
	[33891] = 180, -- Incarnation: Tree of Life
	-- ── Evoker ────────────────────────────────────────────────
	[363916] = 120, -- Obsidian Scales
	[374348] = 90, -- Renewing Blaze
	-- ── Hunter ────────────────────────────────────────────────
	[186265] = 120, -- Aspect of the Turtle
	[264735] = 120, -- Survival of the Fittest
	-- ── Mage ──────────────────────────────────────────────────
	[45438] = 240, -- Ice Block
	[110959] = 240, -- Greater Invisibility
	-- ── Monk ──────────────────────────────────────────────────
	[115203] = 120, -- Fortifying Brew
	[116849] = 120, -- Life Cocoon
	[122278] = 90, -- Dampen Harm
	[122783] = 90, -- Diffuse Magic
	-- ── Paladin ───────────────────────────────────────────────
	[642] = 300, -- Divine Shield
	[498] = 60, -- Divine Protection
	[1022] = 300, -- Blessing of Protection
	[633] = 600, -- Lay on Hands
	[31821] = 180, -- Aura Mastery
	[6940] = 120, -- Blessing of Sacrifice
	[31850] = 60, -- Ardent Defender
	-- ── Priest ────────────────────────────────────────────────
	[33206] = 180, -- Pain Suppression
	[47788] = 480, -- Guardian Spirit
	[62618] = 180, -- Power Word: Barrier
	[64843] = 180, -- Divine Hymn
	[19236] = 90, -- Desperate Prayer
	-- ── Rogue ─────────────────────────────────────────────────
	[31224] = 90, -- Cloak of Shadows
	[5277] = 120, -- Evasion
	-- ── Shaman ────────────────────────────────────────────────
	[108271] = 90, -- Astral Shift (Elemental/Enhancement personal defensive)
	[108281] = 120, -- Ancestral Guidance
	[98008] = 180, -- Spirit Link Totem
	[207399] = 120, -- Ancestral Protection Totem
	-- ── Warlock ───────────────────────────────────────────────
	[104773] = 180, -- Unending Resolve
	[108416] = 60, -- Dark Pact
	-- ── Warrior ───────────────────────────────────────────────
	[871] = 240, -- Shield Wall
	[12975] = 180, -- Last Stand
	[97462] = 180, -- Rallying Cry
	[118038] = 45, -- Die by the Sword
}

-- Reverse map: spellName → spellID for UNIT_SPELLCAST_SENT lookup (party members).
-- WoW 12.x restricts UNIT_SPELLCAST_SUCCEEDED spellIDs to player/pet — party spellIDs
-- are tainted/not delivered. UNIT_SPELLCAST_SENT carries an untainted spell name.
-- Populated after PLAYER_LOGIN when spell data is available.
local TRACKED_SPELL_NAMES = {} -- spellName → spellID

local function BuildTrackedNameMap()
	wipe(TRACKED_SPELL_NAMES)
	if not (C_Spell and C_Spell.GetSpellInfo) then return end
	for spellID in pairs(TRACKED_SPELLS) do
		local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and si and si.name and si.name ~= "" then TRACKED_SPELL_NAMES[si.name] = spellID end
	end
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.partyCooldowns = {
	enable = false,
	ignoreSelf = false,
	numIcons = 3,
	iconSize = 20,
	gap = 2,
	attachSide = "RIGHT",
	direction = "DOWN",
	xOffset = 2,
	yOffset = 0,
}

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
-- pcCDData[unit] = array of {spellID, startTime, duration, iconID}
-- Newest at index 1.  Max numIcons entries kept.
local pcCDData = {}
local pcContainers = {} -- unit → container frame
local pcTicker
local RecordCD -- forward declaration (used in SpellCastBody before its definition)

local PARTY_UNITS = { "player", "party1", "party2", "party3", "party4" }
local PARTY_UNIT_SET = { player = true, party1 = true, party2 = true, party3 = true, party4 = true }

-- unit → ElvUI unit frame, built via UF.headers (MiniCC pattern).
-- More robust than hardcoded global names that vary by ElvUI config.
local pcFrameCache = {}

-- unit → frame for UNIT_SPELLCAST_SUCCEEDED (one frame per unit, MiniCC pattern)

-- Register a frame into the cache if its unit is one we track.
-- Checks both the Lua .unit field and the secure GetAttribute("unit").
local function TryCacheFrame(frame)
	if not frame then return end
	local unit = frame.unit
	if not unit and frame.GetAttribute then
		local ok, v = pcall(frame.GetAttribute, frame, "unit")
		if ok then unit = v end
	end
	if unit and PARTY_UNIT_SET[unit] then pcFrameCache[unit] = frame end
end

-- Scan GetAttribute("child"..i) on a SecureGroupHeaderTemplate.
-- Limit 20 covers all party slots (members + pets + targets).
local function ScanHeaderChildren(header)
	if not header or not header.GetAttribute then return end
	for i = 1, 20 do
		local ok, child = pcall(header.GetAttribute, header, "child" .. i)
		if not ok or not child then break end
		TryCacheFrame(child)
	end
end

local function BuildFrameCache()
	wipe(pcFrameCache)

	-- Primary: E.oUF.objects contains every oUF-spawned unit frame including
	-- party member frames created inside SecureGroupHeaderTemplate sub-groups.
	-- This is more reliable than attribute/child iteration because:
	--   ElvUF_Party is a SecureHandlerStateTemplate (no child1..N attributes).
	--   Member frames live on ElvUF_PartyGroup1 (SecureGroupHeaderTemplate child).
	if E.oUF and E.oUF.objects then
		for _, frame in ipairs(E.oUF.objects) do
			TryCacheFrame(frame)
		end
	end

	-- Secondary: UF.headers sub-group scan as fallback.
	-- Covers ElvUF_PartyGroup1 (group.groups[1]) whose children are member frames.
	local ok, UF = pcall(E.GetModule, E, "UnitFrames")
	if ok and UF and UF.headers then
		for groupName in pairs(UF.headers) do
			local group = UF[groupName]
			if group then
				ScanHeaderChildren(group)
				-- party/raid: member frames are on Header.groups[i] sub-headers
				if group.groups then
					for _, subGroup in ipairs(group.groups) do
						ScanHeaderChildren(subGroup)
					end
				end
			end
		end
	end

	-- Player standalone frame is not always inside a header group
	if not pcFrameCache["player"] then
		if ok and UF and UF.units and UF.units["player"] then
			pcFrameCache["player"] = UF.units["player"]
		elseif _G["ElvUF_Player"] then
			pcFrameCache["player"] = _G["ElvUF_Player"]
		end
	end
end

local function GetDB() return E.db.ValuTools and E.db.ValuTools.partyCooldowns end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Icon slot helpers
----------------------------------------------------------------
local MAX_SLOTS = 10 -- hard upper limit for pool

local function GetOrCreateSlot(container, idx)
	if not container.slots[idx] then
		local s = CreateFrame("Frame", nil, container)
		s:SetSize(20, 20)

		local border = s:CreateTexture(nil, "BACKGROUND")
		border:SetColorTexture(0, 0, 0, 1)
		border:SetPoint("TOPLEFT", s, "TOPLEFT", -1, 1)
		border:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", 1, -1)
		s.vtBorder = border

		local tex = s:CreateTexture(nil, "ARTWORK")
		tex:SetAllPoints(s)
		tex:SetTexCoord(unpack(E.TexCoords))
		s.vtTex = tex

		local cd = CreateFrame("Cooldown", nil, s, "CooldownFrameTemplate")
		cd:SetAllPoints(s)
		cd:SetDrawSwipe(true)
		cd:SetDrawEdge(false)
		cd:SetDrawBling(false)
		cd:SetHideCountdownNumbers(false)
		s.vtCD = cd

		s:Hide()
		container.slots[idx] = s
	end
	return container.slots[idx]
end

----------------------------------------------------------------
-- Position / resize a container relative to its party frame
----------------------------------------------------------------
local function PositionContainer(container, db, partyFrame)
	local side = db.attachSide or "RIGHT"
	local xOff = db.xOffset or 2
	local yOff = db.yOffset or 0
	local sz = math.max(4, db.iconSize or 20)
	local gap = math.max(0, db.gap or 2)
	local n = math.max(1, math.min(MAX_SLOTS, db.numIcons or 3))
	local dir = db.direction or "DOWN"

	-- Container size
	local cw, ch
	if dir == "RIGHT" or dir == "LEFT" then
		cw = n * sz + (n - 1) * gap
		ch = sz
	else
		cw = sz
		ch = n * sz + (n - 1) * gap
	end
	container:SetSize(cw, ch)

	-- Anchor container to party frame
	container:ClearAllPoints()
	if side == "RIGHT" then
		container:SetPoint("LEFT", partyFrame, "RIGHT", xOff, yOff)
	elseif side == "LEFT" then
		container:SetPoint("RIGHT", partyFrame, "LEFT", xOff, yOff)
	elseif side == "TOP" then
		container:SetPoint("BOTTOM", partyFrame, "TOP", xOff, yOff)
	else -- BOTTOM
		container:SetPoint("TOP", partyFrame, "BOTTOM", xOff, yOff)
	end
end

----------------------------------------------------------------
-- Layout icon slots within a container for a given unit
----------------------------------------------------------------
local function RefreshContainerSlots(unit, db)
	local container = pcContainers[unit]
	if not container then return end

	local sz = math.max(4, db.iconSize or 20)
	local gap = math.max(0, db.gap or 2)
	local n = math.max(1, math.min(MAX_SLOTS, db.numIcons or 3))
	local dir = db.direction or "DOWN"
	local now = GetTime()
	local data = pcCDData[unit] or {}

	for i = 1, n do
		local slot = GetOrCreateSlot(container, i)
		local entry = data[i]

		slot:SetSize(sz, sz)
		slot:ClearAllPoints()
		if i == 1 then
			slot:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
		else
			local prev = container.slots[i - 1]
			if dir == "RIGHT" then
				slot:SetPoint("TOPLEFT", prev, "TOPRIGHT", gap, 0)
			elseif dir == "LEFT" then
				slot:SetPoint("TOPRIGHT", prev, "TOPLEFT", -gap, 0)
			elseif dir == "DOWN" then
				slot:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
			else -- UP
				slot:SetPoint("BOTTOMLEFT", prev, "TOPLEFT", 0, gap)
			end
		end

		if entry then
			if entry.iconID then slot.vtTex:SetTexture(entry.iconID) end
			local remain = math.max(0, entry.startTime + entry.duration - now)
			if remain > 0 then
				slot.vtTex:SetDesaturated(true)
				slot.vtTex:SetVertexColor(0.6, 0.6, 0.6, 1)
				slot.vtCD:SetCooldown(entry.startTime, entry.duration)
			else
				slot.vtTex:SetDesaturated(false)
				slot.vtTex:SetVertexColor(1, 1, 1, 1)
				slot.vtCD:SetCooldown(0, 0)
			end
			slot:Show()
		else
			slot:Hide()
		end
	end

	-- Hide any extra slots beyond current numIcons
	for i = n + 1, MAX_SLOTS do
		local slot = container.slots[i]
		if slot then slot:Hide() end
	end
end

local function FindPartyFrame(unit)
	local f = pcFrameCache[unit]
	if f then return f end
	BuildFrameCache()
	return pcFrameCache[unit]
end

----------------------------------------------------------------
-- Create or update a container for a party unit
----------------------------------------------------------------
local function SetupContainer(unit, db)
	local partyFrame = FindPartyFrame(unit)
	if not partyFrame then return end

	if not pcContainers[unit] then
		local c = CreateFrame("Frame", nil, partyFrame)
		c.slots = {}
		pcContainers[unit] = c
	end

	local container = pcContainers[unit]
	PositionContainer(container, db, partyFrame)
	RefreshContainerSlots(unit, db)
	container:Show()
end

local function SetupAllContainers()
	local db = GetDB()
	if not db or not db.enable then return end
	for _, unit in ipairs(PARTY_UNITS) do
		if unit == "player" and db.ignoreSelf then
			local c = pcContainers[unit]
			if c then c:Hide() end
		else
			SetupContainer(unit, db)
		end
	end
end

local function HideAllContainers()
	for _, c in pairs(pcContainers) do
		c:Hide()
	end
end

----------------------------------------------------------------
-- External spells: cast on OTHER players, so UNIT_AURA fires on the recipient,
-- not the caster. Skip these in AuraBody (only UNIT_SPELLCAST_SUCCEEDED has the
-- caster's unit token and can record them on the right frame).
----------------------------------------------------------------
local EXTERNAL_SPELLS = {
	[47788] = true, -- Guardian Spirit (Holy Priest)
	[33206] = true, -- Pain Suppression (Disc Priest)
	[1022] = true, -- Blessing of Protection (Paladin)
	[6940] = true, -- Blessing of Sacrifice (Paladin)
	[116849] = true, -- Life Cocoon (Mistweaver Monk)
}

----------------------------------------------------------------
-- Spell cast handler.
-- Player spellID is plain (local events are unencrypted).
-- Party member spellID may be secret in 12.x M+/arena; use pcall so a secret
-- key lookup silently fails rather than erroring.  UNIT_AURA is a secondary
-- path for party members that catches buff-based defensives regardless.
----------------------------------------------------------------
local function SpellCastBody(unit, spellID)
	if not IsEnabled() then return end
	if not PARTY_UNIT_SET[unit] then return end
	local db = GetDB()
	if not db then return end
	if unit == "player" and db.ignoreSelf then return end
	local cd
	if unit == "player" then
		cd = TRACKED_SPELLS[spellID]
	else
		-- spellID may be a secret value; pcall prevents taint errors
		local ok, val = pcall(function() return TRACKED_SPELLS[spellID] end)
		if ok then cd = val end
	end
	if not cd then return end
	RecordCD(unit, spellID, cd)
	local container = pcContainers[unit]
	if container and container:IsShown() then RefreshContainerSlots(unit, db) end
end

local pcDebug = false

-- Aura-based detection for party members.
local function AuraBody(unit, updateInfo)
	if not IsEnabled() then return end
	if not PARTY_UNIT_SET[unit] then return end
	if unit == "player" then return end
	local db = GetDB()
	if not db then return end
	if not updateInfo or not updateInfo.addedAuras then
		if pcDebug then E:Print("PC AuraBody " .. unit .. ": no addedAuras (updateInfo=" .. tostring(updateInfo ~= nil) .. ")") end
		return
	end
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID) then return end
	for _, aura in ipairs(updateInfo.addedAuras) do
		local instanceID = aura.auraInstanceID
		if instanceID then
			local notHelpful = C_UnitAuras.IsAuraFilteredOutByInstanceID and C_UnitAuras.IsAuraFilteredOutByInstanceID(unit, instanceID, "HELPFUL")
			if not notHelpful then
				local fresh = C_UnitAuras.GetAuraDataByAuraInstanceID(unit, instanceID)
				if fresh then
					local sid = fresh.spellId
					if pcDebug then E:Print("PC AuraBody " .. unit .. " sid=" .. tostring(sid)) end
					if sid and not (issecretvalue and issecretvalue(sid)) then -- luacheck: ignore 113
						local cd = TRACKED_SPELLS[sid]
						if cd and not EXTERNAL_SPELLS[sid] then
							RecordCD(unit, sid, cd)
							local container = pcContainers[unit]
							if container and container:IsShown() then RefreshContainerSlots(unit, db) end
						end
					end
				end
			end
		end
	end
end

function VT.PCDebugToggle()
	pcDebug = not pcDebug
	E:Print("PC debug: " .. tostring(pcDebug))
end

----------------------------------------------------------------
-- Record a new CD for a unit
----------------------------------------------------------------
RecordCD = function(unit, spellID, duration)
	if not pcCDData[unit] then pcCDData[unit] = {} end
	local data = pcCDData[unit]
	local iconID = nil
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, si = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and si then iconID = si.iconID end
	end

	-- If already tracked (same spell used again), update in-place and move to front
	for i, entry in ipairs(data) do
		if entry.spellID == spellID then
			entry.startTime = GetTime()
			entry.duration = duration
			table.remove(data, i)
			table.insert(data, 1, entry)
			return
		end
	end

	table.insert(data, 1, { spellID = spellID, startTime = GetTime(), duration = duration, iconID = iconID })

	-- Trim to numIcons
	local db = GetDB()
	local n = db and math.max(1, math.min(MAX_SLOTS, db.numIcons or 3)) or 3
	while #data > n do
		data[#data] = nil
	end
end

----------------------------------------------------------------
-- Full refresh (for ticker and option changes)
----------------------------------------------------------------
local function RefreshAll()
	local db = GetDB()
	if not db then return end
	for _, unit in ipairs(PARTY_UNITS) do
		-- Lazily create containers for frames that weren't ready at initial setup
		if not pcContainers[unit] and UnitExists(unit) then SetupContainer(unit, db) end
		local container = pcContainers[unit]
		if container and container:IsShown() then RefreshContainerSlots(unit, db) end
	end
end

local function FullRebuild()
	local db = GetDB()
	if not db or not db.enable then
		HideAllContainers()
		return
	end
	SetupAllContainers()
end

----------------------------------------------------------------
-- Ticker
----------------------------------------------------------------
local function StartTicker()
	if pcTicker then return end
	pcTicker = C_Timer.NewTicker(0.5, function()
		if IsEnabled() then RefreshAll() end
	end)
end

local function StopTicker()
	if pcTicker then
		pcTicker:Cancel()
		pcTicker = nil
	end
end

-- WoW 12.x (Midnight): UNIT_SPELLCAST_SUCCEEDED spellIDs restricted to player/pet.
-- Player: UNIT_SPELLCAST_SUCCEEDED (plain spellID).
-- Party1-4: UNIT_SPELLCAST_SENT (untainted spell name matched via TRACKED_SPELL_NAMES).
-- All frames registered at FILE-LOAD SCOPE to avoid ADDON_ACTION_FORBIDDEN.

do -- player: UNIT_SPELLCAST_SUCCEEDED, plain spellID
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit, _, spellID)
		local ok, err = pcall(SpellCastBody, unit, spellID)
		if not ok then E:Print("|cffff0000ValuTools PC:|r " .. tostring(err)) end
	end)
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
end

do -- party members: UNIT_SPELLCAST_SENT, untainted spell name
	for _, unit in ipairs({ "party1", "party2", "party3", "party4" }) do
		local u = unit
		local f = CreateFrame("Frame")
		f:SetScript("OnEvent", function(_, _, _, spellName)
			if not IsEnabled() then return end
			local db = GetDB()
			if not db then return end
			if not spellName then return end
			local sid = TRACKED_SPELL_NAMES[spellName]
			if not sid then return end
			local cd = TRACKED_SPELLS[sid]
			if not cd then return end
			RecordCD(u, sid, cd)
			local container = pcContainers[u]
			if container and container:IsShown() then RefreshContainerSlots(u, db) end
		end)
		f:RegisterUnitEvent("UNIT_SPELLCAST_SENT", u)
	end
end

----------------------------------------------------------------
-- Initialize
----------------------------------------------------------------
local function InitPartyCooldowns()
	local db = GetDB()
	if not db then return end
	if db.enable then StartTicker() end
end

-- Exposed for /vtpc debug command in Core.lua
function VT.PCDebug()
	local db = GetDB()
	print("=== VT PartyCooldowns Internal ===")
	print("  enabled=" .. tostring(db and db.enable) .. "  ignoreSelf=" .. tostring(db and db.ignoreSelf))
	-- Show frame cache state (rebuild first so output is fresh)
	BuildFrameCache()
	print("  frame cache:")
	local units = { "player", "party1", "party2", "party3", "party4" }
	for _, unit in ipairs(units) do
		local f = pcFrameCache[unit]
		print(string.format("    %s → %s", unit, f and tostring(f) or "nil"))
	end
	-- Container / data state
	for _, unit in ipairs(units) do
		local c = pcContainers[unit]
		local data = pcCDData[unit]
		local cInfo = c and string.format("container:shown=%s size=%dx%d", tostring(c:IsShown()), c:GetWidth(), c:GetHeight()) or "no container"
		local dInfo = data and ("#entries=" .. #data) or "no data"
		print(string.format("  %s: %s  %s", unit, cInfo, dInfo))
		if data then
			for i, e in ipairs(data) do
				local remain = math.max(0, e.startTime + e.duration - GetTime())
				print(string.format("    [%d] spellID=%s remain=%.1f", i, tostring(e.spellID), remain))
			end
		end
	end
end

----------------------------------------------------------------
-- Event frame — created at FILE-LOAD SCOPE (same reasoning as GroupInterrupts).
--
-- Roster/container events only — spell cast detection uses per-unit frames
-- created in SetupPCCastFrames() (called from InitPartyCooldowns).
-- UNIT_AURA remains here as the secondary path for buff-based party defensives.
----------------------------------------------------------------
do
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_LOGIN")
	ef:RegisterEvent("GROUP_ROSTER_UPDATE")
	ef:RegisterEvent("UNIT_AURA") -- secondary: catch buff-based defensives for party members
	ef:SetScript("OnEvent", function(_, event, a1, a2)
		local ok, err = pcall(function()
			if event == "PLAYER_LOGIN" then
				C_Timer.After(1, function()
					BuildTrackedNameMap()
					FullRebuild()
				end)
			elseif event == "GROUP_ROSTER_UPDATE" then
				wipe(pcFrameCache) -- invalidate so FindPartyFrame rebuilds for new members
				C_Timer.After(0.5, FullRebuild)
			elseif event == "UNIT_AURA" then
				AuraBody(a1, a2) -- a1=unit, a2=updateInfo
			end
		end)
		if not ok then E:Print("|cffff0000ValuTools PC:|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
VT:RegisterSubModule({
	init = InitPartyCooldowns,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		args.partyCooldowns = {
			order = 71,
			type = "group",
			name = "Party Cooldowns",
			args = {
				header = { order = 0, type = "header", name = "Party Cooldowns" },
				desc = {
					order = 1,
					type = "description",
					name = "Shows major defensive and utility cooldown icons next to each "
						.. "party member's ElvUI unit frame. Frames are found via UF.headers API.\n",
					fontSize = "small",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function()
						local db = GetDB()
						return db and db.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if not db then return end
						db.enable = v
						if v then
							StartTicker()
							FullRebuild()
						else
							StopTicker()
							HideAllContainers()
						end
					end,
				},

				ignoreSelf = {
					order = 3,
					type = "toggle",
					name = "Ignore Self",
					desc = "Do not show cooldown icons on your own party frame.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.ignoreSelf
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.ignoreSelf = v end
						FullRebuild()
					end,
				},

				secLayout = { order = 9, type = "header", name = "Layout" },
				attachSide = {
					order = 10,
					type = "select",
					name = "Attach Side",
					desc = "Which side of the party frame to attach icons to.",
					values = { RIGHT = "Right", LEFT = "Left", TOP = "Top", BOTTOM = "Bottom" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.attachSide) or "RIGHT"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.attachSide = v end
						FullRebuild()
					end,
				},
				direction = {
					order = 11,
					type = "select",
					name = "Icon Growth",
					desc = "Direction icons grow from the first (newest) icon.",
					values = { DOWN = "Down", UP = "Up", RIGHT = "Right", LEFT = "Left" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.direction) or "DOWN"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.direction = v end
						FullRebuild()
					end,
				},
				xOffset = {
					order = 12,
					type = "range",
					name = "X Offset",
					min = -100,
					max = 100,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.xOffset) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.xOffset = v end
						FullRebuild()
					end,
				},
				yOffset = {
					order = 13,
					type = "range",
					name = "Y Offset",
					min = -100,
					max = 100,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.yOffset) or 0
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.yOffset = v end
						FullRebuild()
					end,
				},

				secIcons = { order = 19, type = "header", name = "Icons" },
				numIcons = {
					order = 20,
					type = "range",
					name = "Number of Icons",
					desc = "Maximum cooldown icons shown per party member.",
					min = 1,
					max = 10,
					step = 1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.numIcons) or 3
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.numIcons = v end
						FullRebuild()
					end,
				},
				iconSize = {
					order = 21,
					type = "range",
					name = "Icon Size",
					min = 8,
					max = 60,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.iconSize) or 20
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.iconSize = v end
						FullRebuild()
					end,
				},
				gap = {
					order = 22,
					type = "range",
					name = "Gap Between Icons",
					min = 0,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.gap) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.gap = v end
						FullRebuild()
					end,
				},
			},
		}
	end,
})
