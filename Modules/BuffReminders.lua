local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Battle Resurrection spell IDs by class
----------------------------------------------------------------
local BR_SPELLS = {
	[20484]  = true,  -- Rebirth (Druid)
	[61999]  = true,  -- Raise Ally (Death Knight)
	[20707]  = true,  -- Soulstone (Warlock)
	[351338] = true,  -- Return (Evoker)
}

-- Ordered list for fallback icon lookup
local BR_SPELL_LIST = { 20484, 61999, 20707, 351338 }

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.buffReminders = {
	enable         = false,
	iconSize       = 36,
	growDirection  = "RIGHT",  -- UP / DOWN / LEFT / RIGHT
	iconSpacing    = 4,
	battleRes = {
		enable      = true,
		showTimer   = true,   -- cooldown overlay
		showStacks  = true,   -- charge count text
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

-- Returns (spellID, texture) for the player's known BR spell, or nil
local function GetPlayerBRSpell()
	for _, sid in ipairs(BR_SPELL_LIST) do
		if IsSpellKnown(sid) then
			local tex = GetSpellTexture(sid)
			return sid, tex
		end
	end
	return nil, nil
end

-- Offset step for a given grow direction
local GROW_OFFSETS = {
	UP    = function(sz, sp, i) return 0, (i - 1) * (sz + sp) end,
	DOWN  = function(sz, sp, i) return 0, -(i - 1) * (sz + sp) end,
	RIGHT = function(sz, sp, i) return (i - 1) * (sz + sp), 0 end,
	LEFT  = function(sz, sp, i) return -(i - 1) * (sz + sp), 0 end,
}

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
local anchorFrame
local icons = {}   -- array of icon frames in layout order

-- Trackers for battle res
local brSpellID    -- player's own BR spell ID
local brCharges    = 0   -- raid BR charges available this encounter
local brMaxCharges = 0
local brNextTime   = 0   -- GetTime() when next regen tick fires (0 = not tracked)
local BR_REGEN_TIME = 90  -- seconds per regen tick

----------------------------------------------------------------
-- Icon skinning
----------------------------------------------------------------
local function SkinIcon(frame)
	if not frame then return end
	if frame.tex then
		frame.tex:SetTexCoord(unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
	end
	if not frame.vtBorder then
		local function MakeLine(parent)
			local t = parent:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local t = MakeLine(frame); t:SetPoint("TOPLEFT", frame, 0, 0); t:SetPoint("TOPRIGHT", frame, 0, 0); t:SetHeight(1)
		local b = MakeLine(frame); b:SetPoint("BOTTOMLEFT", frame, 0, 0); b:SetPoint("BOTTOMRIGHT", frame, 0, 0); b:SetHeight(1)
		local l = MakeLine(frame); l:SetPoint("TOPLEFT", frame, 0, 0); l:SetPoint("BOTTOMLEFT", frame, 0, 0); l:SetWidth(1)
		local r = MakeLine(frame); r:SetPoint("TOPRIGHT", frame, 0, 0); r:SetPoint("BOTTOMRIGHT", frame, 0, 0); r:SetWidth(1)
		frame.vtBorder = true
	end
	VT:ApplySegmentStyle(frame)
end

----------------------------------------------------------------
-- Layout
----------------------------------------------------------------
local function LayoutIcons()
	local db = GetDB()
	if not db or not anchorFrame then return end
	local sz  = db.iconSize      or 36
	local sp  = db.iconSpacing   or 4
	local dir = db.growDirection or "RIGHT"
	local fn  = GROW_OFFSETS[dir] or GROW_OFFSETS.RIGHT

	for i, frame in ipairs(icons) do
		local ox, oy = fn(sz, sp, i)
		frame:SetSize(sz, sz)
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", anchorFrame, "CENTER", ox, oy)
	end
end

----------------------------------------------------------------
-- Battle Res icon
----------------------------------------------------------------
local brFrame  -- the one icon for battle res

local function CreateBRFrame()
	if brFrame then return end
	brFrame = CreateFrame("Frame", "VT_BuffReminders_BattleRes", anchorFrame)
	brFrame:SetSize(36, 36)

	local tex = brFrame:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	brFrame.tex = tex

	-- Cooldown frame
	local cd = CreateFrame("Cooldown", nil, brFrame, "CooldownFrameTemplate")
	cd:SetAllPoints()
	cd:SetSwipeColor(0, 0, 0, 0.8)
	cd:SetDrawEdge(false)
	cd:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
	brFrame.cooldown = cd

	-- Stack/charge count text
	local st = brFrame:CreateFontString(nil, "OVERLAY")
	st:SetFont(E.media.normFont or "Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
	st:SetPoint("BOTTOMRIGHT", brFrame, "BOTTOMRIGHT", -1, 1)
	brFrame.stackText = st

	SkinIcon(brFrame)
	icons[#icons + 1] = brFrame
end

local function UpdateBRIcon()
	if not brFrame then return end
	local db    = GetDB()
	local brdb  = GetBRDB()
	if not db or not db.enable or not brdb or not brdb.enable then
		brFrame:Hide()
		return
	end

	brSpellID = brSpellID or (function() local id = GetPlayerBRSpell(); return id end)()
	local tex = brSpellID and GetSpellTexture(brSpellID)
		or [[Interface\Icons\Spell_Holy_BlessingOfProtection]]

	brFrame.tex:SetTexture(tex)
	brFrame:Show()

	-- Cooldown overlay (player's own BR spell)
	if brdb.showTimer and brSpellID then
		local start, duration = GetSpellCooldown(brSpellID)
		if start and start > 0 and duration and duration > 1.5 then
			brFrame.cooldown:SetCooldown(start, duration)
		else
			brFrame.cooldown:SetCooldown(0, 0)
		end
	else
		brFrame.cooldown:SetCooldown(0, 0)
	end

	-- Stack text (raid BR charges)
	if brdb.showStacks and brMaxCharges > 0 then
		brFrame.stackText:SetText(brCharges)
		brFrame.stackText:Show()
	else
		brFrame.stackText:Hide()
	end
end

----------------------------------------------------------------
-- BR charge tracking
----------------------------------------------------------------
local logFrame

local function InitBRCharges()
	-- Determine difficulty-based max charges (simple heuristic)
	local _, _, diff = GetInstanceInfo()
	if diff == 16 or diff == 17 then  -- Mythic / Mythic+
		brMaxCharges = 1
	else
		brMaxCharges = 3
	end
	brCharges  = brMaxCharges
	brNextTime = 0
end

local function SetupBRTracking()
	if logFrame then return end
	logFrame = CreateFrame("Frame")
	logFrame:RegisterEvent("ENCOUNTER_START")
	logFrame:RegisterEvent("ENCOUNTER_END")
	logFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
	logFrame:SetScript("OnEvent", function(self, event, eid)
		if event == "ENCOUNTER_START" then
			InitBRCharges()
			UpdateBRIcon()
		elseif event == "ENCOUNTER_END" then
			brCharges    = 0
			brMaxCharges = 0
			brNextTime   = 0
			UpdateBRIcon()
		elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
			local _, subEvent, _, _, _, _, _, _, _, _, _, spellID =
				CombatLogGetCurrentEventInfo()
			if subEvent == "SPELL_CAST_SUCCESS" and BR_SPELLS[spellID] then
				if brCharges > 0 then brCharges = brCharges - 1 end
				if brNextTime == 0 then brNextTime = GetTime() + BR_REGEN_TIME end
				UpdateBRIcon()
			end
		end
	end)

	-- Regen ticker
	local ticker
	ticker = C_Timer.NewTicker(1, function()
		local db = GetDB()
		if not db or not db.enable then return end
		if brNextTime > 0 and GetTime() >= brNextTime then
			if brCharges < brMaxCharges then
				brCharges = brCharges + 1
			end
			brNextTime = (brCharges < brMaxCharges) and (GetTime() + BR_REGEN_TIME) or 0
			UpdateBRIcon()
		end
	end)
	logFrame.ticker = ticker
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local function RefreshAll()
	local db = GetDB()
	if not anchorFrame then return end
	if not db or not db.enable then
		anchorFrame:Hide()
		return
	end
	anchorFrame:Show()
	if db.battleRes and db.battleRes.enable then
		CreateBRFrame()
	end
	LayoutIcons()
	UpdateBRIcon()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Anchor frame with ElvUI mover
		anchorFrame = CreateFrame("Frame", "VT_BuffRemindersAnchor", E.UIParent)
		anchorFrame:SetSize(36, 36)
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
		anchorFrame:Hide()

		E:CreateMover(anchorFrame, "VTBuffRemindersMover",
			"ValuTools: Buff Reminders", nil, nil, nil, "ALL,GENERAL")

		SetupBRTracking()

		-- Update when spells become available (spec change, etc.)
		local specFrame = CreateFrame("Frame")
		specFrame:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		specFrame:RegisterEvent("SPELLS_CHANGED")
		specFrame:SetScript("OnEvent", function()
			brSpellID = nil  -- force re-detection
			UpdateBRIcon()
		end)

		C_Timer.After(0, RefreshAll)
	end,

	update = RefreshAll,

	options = function(args)
		local function isOff() return not (GetDB() and GetDB().enable) end

		args.buffReminders = {
			order = 12, type = "group", name = "Buff Reminders",
			args = {
				header = { order = 0, type = "header", name = "Buff Reminders" },
				desc = {
					order = 1, type = "description",
					name = "Show reminder icons for missing buffs or tracked cooldowns.\n"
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
						local d = GetDB(); if d then d.iconSize = v end
						LayoutIcons()
					end,
				},
				iconSpacing = {
					order = 4, type = "range", name = "Icon Spacing",
					min = 0, max = 20, step = 1, disabled = isOff,
					get = function() local d = GetDB(); return d and d.iconSpacing or 4 end,
					set = function(_, v)
						local d = GetDB(); if d then d.iconSpacing = v end
						LayoutIcons()
					end,
				},
				growDirection = {
					order = 5, type = "select", name = "Grow Direction",
					values = { UP = "Up", DOWN = "Down", LEFT = "Left", RIGHT = "Right" },
					disabled = isOff,
					get = function() local d = GetDB(); return d and d.growDirection or "RIGHT" end,
					set = function(_, v)
						local d = GetDB(); if d then d.growDirection = v end
						LayoutIcons()
					end,
				},
				-- ── Battle Res ────────────────────────────────────────────
				brHeader = { order = 10, type = "header", name = "Battle Resurrection" },
				brDesc = {
					order = 11, type = "description",
					name = "Shows one icon tracking battle resurrection availability for your class.\n"
					    .. "Stack count tracks how many raid BR uses remain this encounter.\n"
					    .. "Cooldown overlay shows your personal BR spell cooldown.\n",
				},
				brEnable = {
					order = 12, type = "toggle", name = "Enable",
					disabled = isOff,
					get = function() local d = GetBRDB(); return d and d.enable end,
					set = function(_, v)
						local d = GetBRDB(); if d then d.enable = v end
						RefreshAll()
					end,
				},
				brShowTimer = {
					order = 13, type = "toggle", name = "Show Cooldown Overlay",
					desc = "Show a swipe overlay tracking your own BR spell cooldown.",
					disabled = function()
						return isOff() or not (GetBRDB() and GetBRDB().enable)
					end,
					get = function() local d = GetBRDB(); return d and d.showTimer end,
					set = function(_, v)
						local d = GetBRDB(); if d then d.showTimer = v end
						UpdateBRIcon()
					end,
				},
				brShowStacks = {
					order = 14, type = "toggle", name = "Show Charge Count",
					desc = "Show the number of raid BR charges remaining as a stack count.",
					disabled = function()
						return isOff() or not (GetBRDB() and GetBRDB().enable)
					end,
					get = function() local d = GetBRDB(); return d and d.showStacks end,
					set = function(_, v)
						local d = GetBRDB(); if d then d.showStacks = v end
						UpdateBRIcon()
					end,
				},
			},
		}
	end,
})
