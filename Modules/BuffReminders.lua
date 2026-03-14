local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local GetTime           = GetTime
local UnitExists        = UnitExists
local UnitIsDeadOrGhost = UnitIsDeadOrGhost
local IsInRaid          = IsInRaid
local GetNumGroupMembers = GetNumGroupMembers
local IsSpellKnown      = IsSpellKnown

----------------------------------------------------------------
-- Raid buff definitions
-- spellID:   aura ID(s) to check on each group member
-- class:     provider class (uppercase)
-- castID:    spell the player casts (may differ from aura ID)
-- checkSelf: show when provider in group but doesn't have it on themselves
-- checkAny:  show when provider in group but nobody in group has it
----------------------------------------------------------------
local BUFF_DEFS = {
	-- ── Raid buffs ───────────────────────────────────────────────
	{
		key     = "stamina",
		name    = "Power Word: Fortitude",
		spellID = { 21562 },
		class   = "PRIEST",
	},
	{
		key     = "attackPower",
		name    = "Battle Shout",
		spellID = { 6673 },
		class   = "WARRIOR",
	},
	{
		key     = "intellect",
		name    = "Arcane Intellect",
		spellID = { 1459, 432778 },
		class   = "MAGE",
	},
	{
		key     = "versatility",
		name    = "Mark of the Wild",
		spellID = { 1126, 432661 },
		class   = "DRUID",
	},
	{
		key     = "bronze",
		name    = "Blessing of the Bronze",
		spellID = { 381732, 381741, 381746, 381748, 381749,
		             381750, 381751, 381752, 381753, 381754,
		             381756, 381757, 381758 },
		castID  = 364342,
		class   = "EVOKER",
	},
	{
		key     = "skyfury",
		name    = "Skyfury",
		spellID = { 462854 },
		class   = "SHAMAN",
	},
	-- ── Presence buffs (provider missing their own active buff) ──
	{
		key       = "devotionAura",
		name      = "Devotion Aura",
		spellID   = { 465 },
		class     = "PALADIN",
		checkSelf = true,
	},
	{
		key       = "atrophicNumbingPoison",
		name      = "Atrophic/Numbing Poison",
		spellID   = { 381637, 5761 },
		class     = "ROGUE",
		checkSelf = true,
	},
	-- ── Group buffs (show if nobody in group has it) ─────────────
	{
		key      = "soulstone",
		name     = "Soulstone",
		spellID  = { 20707 },
		class    = "WARLOCK",
		checkAny = true,
	},
	{
		key      = "earthShieldOthers",
		name     = "Earth Shield",
		spellID  = { 974 },
		class    = "SHAMAN",
		checkAny = true,
	},
	{
		key      = "sourceOfMagic",
		name     = "Source of Magic",
		spellID  = { 369459 },
		class    = "EVOKER",
		checkAny = true,
	},
}

-- Build a lookup table by key for fast access
local DefByKey = {}
for _, def in ipairs(BUFF_DEFS) do DefByKey[def.key] = def end

----------------------------------------------------------------
-- Battle Resurrection
----------------------------------------------------------------
local BR_SPELLS = {
	[20484]  = true,  -- Rebirth (Druid)
	[61999]  = true,  -- Raise Ally (Death Knight)
	[20707]  = true,  -- Soulstone (Warlock)
	[351338] = true,  -- Return (Evoker)
}
local BR_SPELL_LIST  = { 20484, 61999, 20707, 351338 }
local BR_REGEN_TIME  = 90

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.buffReminders = {
	enable        = false,
	iconSize      = 36,
	growDirection = "RIGHT",
	iconSpacing   = 4,
	buffs = {
		stamina               = true,
		attackPower           = true,
		intellect             = true,
		versatility           = true,
		bronze                = true,
		skyfury               = true,
		devotionAura          = true,
		atrophicNumbingPoison = true,
		soulstone             = true,
		earthShieldOthers     = true,
		sourceOfMagic         = true,
	},
	battleRes = {
		enable     = true,
		showTimer  = true,
		showStacks = true,
	},
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.buffReminders
end

local function GetBRDB()
	local db = GetDB()
	return db and db.battleRes
end

-- Check if a buff aura is on a unit
local function HasBuff(unit, spellIDs)
	if not C_UnitAuras then return false end
	for _, id in ipairs(spellIDs) do
		local ok, data = pcall(C_UnitAuras.GetAuraDataBySpellID, unit, id, "HELPFUL")
		if ok and data then return true end
	end
	return false
end

-- Iterate all group members including player
local function IterateGroup(fn)
	fn("player")
	local n = GetNumGroupMembers()
	if n > 0 then
		local prefix = IsInRaid() and "raid" or "party"
		for i = 1, n do
			local unit = prefix .. i
			if UnitExists(unit) then fn(unit) end
		end
	end
end

-- Returns: providerInGroup, buffMissing, isPlayerProvider
local function CheckBuff(def)
	local providerInGroup  = false
	local buffMissing      = false
	local anyHas           = false
	local isPlayerProvider = false

	local _, playerClass = UnitClass("player")
	if playerClass == def.class then
		local castID = def.castID or def.spellID[1]
		if IsSpellKnown(castID) then isPlayerProvider = true end
	end

	IterateGroup(function(unit)
		local _, cls = UnitClass(unit)
		local isDead = UnitIsDeadOrGhost(unit)

		if cls == def.class then
			providerInGroup = true
			-- checkSelf: show when provider is missing their own buff
			if def.checkSelf and not isDead and not HasBuff(unit, def.spellID) then
				buffMissing = true
			end
		end

		if not isDead and HasBuff(unit, def.spellID) then
			anyHas = true
		end

		-- Default raid: any alive member missing the buff
		if not def.checkSelf and not def.checkAny then
			if not isDead and not HasBuff(unit, def.spellID) then
				buffMissing = true
			end
		end
	end)

	-- checkAny: show if provider in group but nobody has the buff
	if def.checkAny and providerInGroup then
		buffMissing = not anyHas
	end

	return providerInGroup, buffMissing, isPlayerProvider
end

-- Returns the spell ID of the player's known BR spell, or nil
local function GetPlayerBRSpell()
	for _, sid in ipairs(BR_SPELL_LIST) do
		if IsSpellKnown(sid) then return sid end
	end
	return nil
end

----------------------------------------------------------------
-- Grow offset
----------------------------------------------------------------
local GROW_OFFSETS = {
	UP    = function(sz, sp, i) return 0,             (i - 1) * (sz + sp) end,
	DOWN  = function(sz, sp, i) return 0,            -(i - 1) * (sz + sp) end,
	RIGHT = function(sz, sp, i) return  (i - 1) * (sz + sp), 0 end,
	LEFT  = function(sz, sp, i) return -(i - 1) * (sz + sp), 0 end,
}

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
local anchorFrame
local iconSlots   = {}  -- {frame, key} per slot

-- BR state
local brSpellID    = nil
local brCharges    = 0
local brMaxCharges = 0
local brNextTime   = 0

----------------------------------------------------------------
-- Icon skinning
----------------------------------------------------------------
local function SkinIcon(frame)
	if not frame then return end
	if frame.tex then
		local tc = E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }
		frame.tex:SetTexCoord(unpack(tc))
	end
	if not frame._vtBorderDone then
		local function MakeLine(parent)
			local t = parent:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local t = MakeLine(frame)
		t:SetPoint("TOPLEFT",  frame, "TOPLEFT",  0, 0)
		t:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
		t:SetHeight(1)
		local b = MakeLine(frame)
		b:SetPoint("BOTTOMLEFT",  frame, "BOTTOMLEFT",  0, 0)
		b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		b:SetHeight(1)
		local l = MakeLine(frame)
		l:SetPoint("TOPLEFT",    frame, "TOPLEFT",    0,  0)
		l:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0,  0)
		l:SetWidth(1)
		local r = MakeLine(frame)
		r:SetPoint("TOPRIGHT",    frame, "TOPRIGHT",    0, 0)
		r:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		r:SetWidth(1)
		frame._vtBorderDone = true
	end
	VT:ApplySegmentStyle(frame)
end

local function CreateIconFrame(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(36, 36)

	local tex = f:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	f.tex = tex

	local cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
	cd:SetAllPoints()
	cd:SetSwipeColor(0, 0, 0, 0.8)
	cd:SetDrawEdge(false)
	cd:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
	f.cooldown = cd

	local st = f:CreateFontString(nil, "OVERLAY")
	st:SetFont(E.media.normFont or "Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
	st:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
	f.stackText = st

	SkinIcon(f)
	return f
end

----------------------------------------------------------------
-- Layout
----------------------------------------------------------------
local function LayoutVisible(slots)
	local db = GetDB()
	if not db or not anchorFrame then return end
	local sz  = db.iconSize or 36
	local sp  = db.iconSpacing or 4
	local dir = db.growDirection or "RIGHT"
	local fn  = GROW_OFFSETS[dir] or GROW_OFFSETS.RIGHT
	local idx = 0
	for _, slot in ipairs(slots) do
		if slot.frame:IsShown() then
			idx = idx + 1
			slot.frame:SetSize(sz, sz)
			local ox, oy = fn(sz, sp, idx)
			slot.frame:ClearAllPoints()
			slot.frame:SetPoint("CENTER", anchorFrame, "CENTER", ox, oy)
		end
	end
end

----------------------------------------------------------------
-- Update
----------------------------------------------------------------
local function UpdateAllIcons()
	local db = GetDB()
	if not db or not db.enable or not anchorFrame then
		if anchorFrame then anchorFrame:Hide() end
		return
	end
	anchorFrame:Show()

	local buffDB = db.buffs or {}
	local brdb   = db.battleRes
	local sz     = db.iconSize or 36

	-- Buff icons
	for _, slot in ipairs(iconSlots) do
		if slot.isBR then break end

		local def = DefByKey[slot.key]
		if not def or not buffDB[slot.key] then
			slot.frame:Hide()
		else
			local inGroup, missing, _ = CheckBuff(def)
			if inGroup and missing then
				local castID = def.castID or def.spellID[1]
				local tex = C_Spell.GetSpellTexture(castID)
				slot.frame.tex:SetTexture(tex)
				slot.frame.cooldown:SetCooldown(0, 0)
				slot.frame.stackText:Hide()
				slot.frame:SetSize(sz, sz)
				slot.frame:Show()
			else
				slot.frame:Hide()
			end
		end
	end

	-- BR icon (last slot)
	local brSlot = iconSlots[#iconSlots]
	if brSlot and brSlot.isBR then
		if not brdb or not brdb.enable then
			brSlot.frame:Hide()
		else
			if not brSpellID then brSpellID = GetPlayerBRSpell() end
			if not brSpellID then
				brSlot.frame:Hide()
			else
				local tex = C_Spell.GetSpellTexture(brSpellID)
					or [[Interface\Icons\Spell_Holy_BlessingOfProtection]]
				brSlot.frame.tex:SetTexture(tex)
				brSlot.frame:SetSize(sz, sz)
				brSlot.frame:Show()

				if brdb.showTimer then
					local cdInfo = C_Spell.GetSpellCooldown(brSpellID)
					if cdInfo then
						brSlot.frame.cooldown:SetCooldown(cdInfo.startTime, cdInfo.duration)
					else
						brSlot.frame.cooldown:SetCooldown(0, 0)
					end
				else
					brSlot.frame.cooldown:SetCooldown(0, 0)
				end

				if brdb.showStacks and brMaxCharges > 0 then
					brSlot.frame.stackText:SetText(brCharges)
					brSlot.frame.stackText:Show()
				else
					brSlot.frame.stackText:Hide()
				end
			end
		end
	end

	LayoutVisible(iconSlots)
end

----------------------------------------------------------------
-- BR tracking
----------------------------------------------------------------
local function InitBRCharges()
	local _, _, diff = GetInstanceInfo()
	if diff == 16 or diff == 17 then
		brMaxCharges = 1
	else
		brMaxCharges = 3
	end
	brCharges  = brMaxCharges
	brNextTime = 0
end

local brLogFrame
local function SetupBRTracking()
	if brLogFrame then return end
	-- COMBAT_LOG_EVENT_UNFILTERED is restricted during combat lockdown in 12.x.
	-- Defer until out of combat if needed.
	if InCombatLockdown() then
		local waitFrame = CreateFrame("Frame")
		waitFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		waitFrame:SetScript("OnEvent", function(self)
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			SetupBRTracking()
		end)
		return
	end
	brLogFrame = CreateFrame("Frame")
	brLogFrame:RegisterEvent("ENCOUNTER_START")
	brLogFrame:RegisterEvent("ENCOUNTER_END")
	brLogFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
	brLogFrame:SetScript("OnEvent", function(_, event)
		local ok, err = pcall(function()
			if event == "ENCOUNTER_START" then
				InitBRCharges()
			elseif event == "ENCOUNTER_END" then
				brCharges = 0; brMaxCharges = 0; brNextTime = 0
			else
				local _, sub, _, _, _, _, _, _, _, _, _, spellID =
					CombatLogGetCurrentEventInfo()
				if sub == "SPELL_CAST_SUCCESS" and BR_SPELLS[spellID] then
					if brCharges > 0 then brCharges = brCharges - 1 end
					if brNextTime == 0 then brNextTime = GetTime() + BR_REGEN_TIME end
				end
			end
			UpdateAllIcons()
		end)
		if not ok then E:Print("|cffff0000VT BuffReminders:|r " .. tostring(err)) end
	end)

	C_Timer.NewTicker(1, function()
		local db = GetDB()
		if not db or not db.enable then return end
		if brNextTime > 0 and GetTime() >= brNextTime then
			if brCharges < brMaxCharges then brCharges = brCharges + 1 end
			brNextTime = (brCharges < brMaxCharges) and (GetTime() + BR_REGEN_TIME) or 0
			UpdateAllIcons()
		end
	end)
end

----------------------------------------------------------------
-- Full refresh (called on option changes + events)
----------------------------------------------------------------
local function RefreshAll()
	UpdateAllIcons()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Anchor + mover
		anchorFrame = CreateFrame("Frame", "VT_BuffRemindersAnchor", E.UIParent)
		anchorFrame:SetSize(36, 36)
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
		anchorFrame:Hide()
		E:CreateMover(anchorFrame, "VTBuffRemindersMover",
			"ValuTools: Buff Reminders", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		-- Create one icon slot per buff def
		for _, def in ipairs(BUFF_DEFS) do
			local slot = { key = def.key, frame = CreateIconFrame(anchorFrame) }
			slot.frame:Hide()
			iconSlots[#iconSlots + 1] = slot
		end

		-- BR slot (last)
		local brSlot = { isBR = true, frame = CreateIconFrame(anchorFrame) }
		brSlot.frame:Hide()
		iconSlots[#iconSlots + 1] = brSlot

		-- Defer BR tracking setup out of ElvUI's protected init context
		C_Timer.After(0, SetupBRTracking)

		-- Event handler
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("GROUP_ROSTER_UPDATE")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		ef:RegisterEvent("SPELLS_CHANGED")
		ef:SetScript("OnEvent", function(_, event)
			local ok, err = pcall(function()
				if event == "PLAYER_SPECIALIZATION_CHANGED"
					or event == "SPELLS_CHANGED" then
					brSpellID = nil
				end
				UpdateAllIcons()
			end)
			if not ok then E:Print("|cffff0000VT BuffReminders:|r " .. tostring(err)) end
		end)

		-- Unit aura updates → throttled refresh
		local auraFrame = CreateFrame("Frame")
		auraFrame:RegisterEvent("UNIT_AURA")
		local auraTimer
		auraFrame:SetScript("OnEvent", function()
			if not auraTimer then
				auraTimer = C_Timer.After(0.5, function()
					auraTimer = nil
					UpdateAllIcons()
				end)
			end
		end)

		C_Timer.After(1, RefreshAll)
	end,

	update = RefreshAll,

	options = function(args)
		local function isOff() return not (GetDB() and GetDB().enable) end

		-- Buff option helpers
		local function buffGet(key)
			return function()
				local db = GetDB()
				local buffs = db and db.buffs
				if not buffs then return true end
				if buffs[key] == nil then return true end
				return buffs[key]
			end
		end
		local function buffSet(key)
			return function(_, v)
				local db = GetDB()
				if not db then return end
				if not db.buffs then db.buffs = {} end
				db.buffs[key] = v
				RefreshAll()
			end
		end

		-- Build buff toggle args
		local buffArgs = {
			buffHeader = {
				order = 20, type = "header",
				name = "Raid Buffs",
			},
			buffDesc = {
				order = 21, type = "description",
				name = "Icons appear when the provider class is in your group and the buff is missing.\n"
				    .. "Presence buffs check if the provider has their own buff active.\n"
				    .. "Group buffs check if anyone in the group has the buff.\n",
			},
		}
		local bOrder = 22
		for _, def in ipairs(BUFF_DEFS) do
			local k = def.key
			local cls = def.class:sub(1,1) .. def.class:sub(2):lower()
			local suffix = def.checkSelf and " — presence" or def.checkAny and " — group" or ""
			buffArgs[k] = {
				order = bOrder, type = "toggle",
				name  = def.name .. " (" .. cls .. suffix .. ")",
				disabled = isOff,
				get  = buffGet(k),
				set  = buffSet(k),
			}
			bOrder = bOrder + 1
		end

		args.buffReminders = {
			order = 12, type = "group", name = "Buff Reminders",
			args = {
				header = { order = 0, type = "header", name = "Buff Reminders" },
				desc = {
					order = 1, type = "description",
					name = "Show reminder icons for missing raid buffs and tracked cooldowns.\n"
					    .. "Position the anchor with /moveui → ValuTools: Buff Reminders.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() local d = GetDB(); return d and d.enable end,
					set = function(_, v)
						local d = GetDB(); if d then d.enable = v end
						RefreshAll()
					end,
				},
				iconSize = {
					order = 3, type = "range", name = "Icon Size",
					min = 12, max = 64, step = 1, disabled = isOff,
					get = function() local d = GetDB(); return d and d.iconSize or 36 end,
					set = function(_, v)
						local d = GetDB(); if d then d.iconSize = v end; RefreshAll()
					end,
				},
				iconSpacing = {
					order = 4, type = "range", name = "Icon Spacing",
					min = 0, max = 20, step = 1, disabled = isOff,
					get = function() local d = GetDB(); return d and d.iconSpacing or 4 end,
					set = function(_, v)
						local d = GetDB(); if d then d.iconSpacing = v end; RefreshAll()
					end,
				},
				growDirection = {
					order = 5, type = "select", name = "Grow Direction",
					values = { UP = "Up", DOWN = "Down", LEFT = "Left", RIGHT = "Right" },
					disabled = isOff,
					get = function() local d = GetDB(); return d and d.growDirection or "RIGHT" end,
					set = function(_, v)
						local d = GetDB(); if d then d.growDirection = v end; RefreshAll()
					end,
				},
			},
		}

		-- Merge buff args
		for k, v in pairs(buffArgs) do
			args.buffReminders.args[k] = v
		end

		-- Battle Res section
		args.buffReminders.args.brHeader = {
			order = 50, type = "header", name = "Battle Resurrection",
		}
		args.buffReminders.args.brDesc = {
			order = 51, type = "description",
			name = "Tracks raid battle resurrection charges. Stack count = charges remaining this encounter.\n"
			    .. "Cooldown overlay = your personal BR spell cooldown.\n",
		}
		args.buffReminders.args.brEnable = {
			order = 52, type = "toggle", name = "Enable",
			disabled = isOff,
			get = function() local d = GetBRDB(); return d and d.enable end,
			set = function(_, v)
				local d = GetBRDB(); if d then d.enable = v end; RefreshAll()
			end,
		}
		args.buffReminders.args.brShowTimer = {
			order = 53, type = "toggle", name = "Show Cooldown Overlay",
			disabled = function() return isOff() or not (GetBRDB() and GetBRDB().enable) end,
			get = function() local d = GetBRDB(); return d and d.showTimer end,
			set = function(_, v)
				local d = GetBRDB(); if d then d.showTimer = v end; UpdateAllIcons()
			end,
		}
		args.buffReminders.args.brShowStacks = {
			order = 54, type = "toggle", name = "Show Charge Count",
			disabled = function() return isOff() or not (GetBRDB() and GetBRDB().enable) end,
			get = function() local d = GetBRDB(); return d and d.showStacks end,
			set = function(_, v)
				local d = GetBRDB(); if d then d.showStacks = v end; UpdateAllIcons()
			end,
		}
	end,
})
