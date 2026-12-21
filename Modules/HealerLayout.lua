local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local InCombatLockdown = InCombatLockdown
local GetSpecialization = VT.API.GetSpecialization
local GetSpecializationInfo = VT.API.GetSpecializationInfo
local wipe = wipe
local pairs = pairs

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
-- Healer layout: while you are in a HEALER spec, show yourself in the party frames
-- (visible even when solo) and strip the player frame down to its power bar — you
-- read your health off the party grid with everyone else's, so the player frame
-- only needs to carry mana.  Everything is reverted on leaving the healer spec.
P.ValuTools.healerLayout = {
	enable = false,
	showPlayerInParty = true,
	overrideVisibility = true,
	visibility = "[group:raid] hide; show",
	hidePlayerHealth = true,
	fillPowerBar = true,
	hiddenTexts = {}, -- [customTextName] = true — player-frame custom texts to hide
	detachPower = false,

	-- Internal bookkeeping.  The ElvUI settings we overwrite are saved here, in the
	-- PROFILE rather than a Lua upvalue: a /reload while the layout is applied would
	-- otherwise re-capture our own overrides as the "original" values and we could
	-- never restore them.
	applied = false,
	saved = {},
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local pendingRebuild = {} -- ["party"|"player"] = true when a rebuild was deferred out of combat
local lastSignature -- rebuild the player frame only when the layout actually changes
local hooked = false

local function GetDB() return E.db.ValuTools and E.db.ValuTools.healerLayout end

local function IsHealerSpec()
	local spec = GetSpecialization()
	if not spec then return false end
	local _, _, _, _, role = GetSpecializationInfo(spec)
	return role == "HEALER"
end

local function PlayerFrame() return _G.ElvUF_Player end

----------------------------------------------------------------
-- Player frame: hide health, grow power over it
----------------------------------------------------------------
-- ElvUI has no "disable health" setting — the health bar always fills whatever the
-- power bar leaves over, so it cannot be turned off through the profile.  Alpha 0
-- on the bar takes its backdrop, background, absorb and heal-prediction textures
-- with it (all children of the bar).  The health TEXT is not a child: it is created
-- on the FRAME's RaisedElementParent (Health.lua Construct_HealthBar), so parent
-- alpha never reaches it and has to be hidden separately.
local function SetHealthHidden(hidden)
	local frame = PlayerFrame()
	local health = frame and frame.Health
	if not health then return end

	local alpha = hidden and 0 or 1
	pcall(health.SetAlpha, health, alpha)
	if health.value then pcall(health.value.SetAlpha, health.value, alpha) end
end

-- Grow the power bar over the (now invisible) health bar so the frame occupies the
-- exact same footprint it does outside healer spec — nothing below it shifts.
--
-- Geometry, from Health.lua / Power.lua with B = UF.BORDER, S = UF.SPACING:
--   health bottom = (B+S) + BOTTOM_OFFSET   where BOTTOM_OFFSET = POWERBAR_HEIGHT - (B-S)
--   power  bottom = (B+S)                   (its top anchors to health.backdrop, plus a fixed height)
-- so the power bar's bottom is exactly BOTTOM_OFFSET below the health bar's bottom.
-- Anchoring power from health's TOP down to that same bottom therefore covers both
-- bars and nothing else.  Anchors are relative to the health bar, so any later
-- Configure_HealthBar re-layout carries the power bar with it.
local function FillPowerBar(frame)
	local UF = E:GetModule("UnitFrames", true)
	local power, health = frame.Power, frame.Health
	if not (UF and power and health) then return end

	-- Only the stock attached layout reserves a strip at the bottom of the frame.
	-- Detached / inset / mini / offset power bars live elsewhere already.
	if
		frame.POWERBAR_DETACHED
		or frame.USE_INSET_POWERBAR
		or frame.USE_MINI_POWERBAR
		or frame.USE_POWERBAR_OFFSET
	then
		return
	end

	local drop = (frame.POWERBAR_HEIGHT or 0) - (UF.BORDER - UF.SPACING)

	power:ClearAllPoints()
	power:Point("TOPLEFT", health, "TOPLEFT", 0, 0)
	power:Point("TOPRIGHT", health, "TOPRIGHT", 0, 0)
	power:Point("BOTTOMLEFT", health, "BOTTOMLEFT", 0, -drop)
	power:Point("BOTTOMRIGHT", health, "BOTTOMRIGHT", 0, -drop)
end

----------------------------------------------------------------
-- Player frame: custom texts
----------------------------------------------------------------
-- Custom texts (e.g. a "Per. HP" tag) are FontStrings on frame.customTexts, driven
-- by frame.db.customTexts[name].enable.  Configure_CustomTexts re-Shows them from
-- the profile on every frame update, so re-hide after it rather than only once.
local function ApplyCustomTexts(hide)
	local db = GetDB()
	local frame = PlayerFrame()
	if not (db and frame and frame.customTexts) then return end

	local textDB = frame.db and frame.db.customTexts
	for name, object in pairs(frame.customTexts) do
		if db.hiddenTexts[name] then
			if hide then
				pcall(object.Hide, object)
			else
				local entry = textDB and textDB[name]
				pcall(object.SetShown, object, (entry and entry.enable) or false)
			end
		end
	end
end

----------------------------------------------------------------
-- ElvUI frame rebuilds (the protected paths)
----------------------------------------------------------------
-- Both of these re-run a PROTECTED secure build (a state driver on the party header,
-- SetSize on the player frame).  Called from insecure code in combat they are blocked
-- outright — and an action block is NOT catchable by pcall — so defer to
-- PLAYER_REGEN_ENABLED.  A spec change cannot happen in combat, but
-- PLAYER_ENTERING_WORLD can fire during one.
local function Rebuild(what)
	if InCombatLockdown() then
		pendingRebuild[what] = true
		return
	end

	local UF = E:GetModule("UnitFrames", true)
	if not UF then return end

	if what == "party" then
		pcall(UF.CreateAndUpdateHeaderGroup, UF, "party")
	else
		pcall(UF.CreateAndUpdateUF, UF, "player")
	end
end

----------------------------------------------------------------
-- Apply / restore
----------------------------------------------------------------
local function ApplyUnitFrameSettings(healer)
	local db = GetDB()
	local units = E.db.unitframe and E.db.unitframe.units
	if not (db and units and units.party and units.player and units.player.power) then return end

	local party, power = units.party, units.player.power

	if healer then
		if not db.applied then
			db.saved.partyShowPlayer = party.showPlayer and true or false
			db.saved.partyVisibility = party.visibility
			db.saved.powerDetached = power.detachFromFrame and true or false
			db.applied = true
		end

		if db.showPlayerInParty and not party.showPlayer then
			party.showPlayer = true
			Rebuild("party")
		end

		-- Party frames are hidden solo by ElvUI's stock driver ("[group:party] show; hide"),
		-- which would leave a healer with no health bar at all once we hide the player
		-- frame's.  The header already carries showSolo=true (UnitFrames.lua:1168), so
		-- swapping the visibility driver is all that is needed.
		if db.overrideVisibility and db.visibility ~= "" and party.visibility ~= db.visibility then
			party.visibility = db.visibility
			Rebuild("party")
		end

		if db.detachPower and not power.detachFromFrame then
			power.detachFromFrame = true
			Rebuild("player")
		end
	elseif db.applied then
		if party.showPlayer ~= db.saved.partyShowPlayer then
			party.showPlayer = db.saved.partyShowPlayer
			Rebuild("party")
		end

		if db.saved.partyVisibility and party.visibility ~= db.saved.partyVisibility then
			party.visibility = db.saved.partyVisibility
			Rebuild("party")
		end

		if power.detachFromFrame ~= db.saved.powerDetached then
			power.detachFromFrame = db.saved.powerDetached
			Rebuild("player")
		end

		wipe(db.saved)
		db.applied = false
	end
end

local function Update()
	local db = GetDB()
	if not db then return end

	local healer = (db.enable and IsHealerSpec()) or false
	ApplyUnitFrameSettings(healer)

	-- A layout change needs ElvUI to re-anchor the player frame from scratch (our
	-- hooks then re-apply on top).  Only rebuild when something actually changed —
	-- Update runs on every zone-in.
	local signature = table.concat({
		tostring(healer),
		tostring(db.hidePlayerHealth),
		tostring(db.fillPowerBar),
		tostring(db.detachPower),
	}, "|")

	if signature ~= lastSignature then
		lastSignature = signature
		Rebuild("player")
	end

	SetHealthHidden(healer and db.hidePlayerHealth)
	ApplyCustomTexts(healer)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local UF = E:GetModule("UnitFrames", true)
		if UF and not hooked then
			hooked = true

			-- Any player-frame reconfigure rebuilds the health bar and restores its alpha,
			-- re-anchors the power bar, and re-Shows the custom texts from the profile.
			-- Re-apply after ElvUI is done in each case.
			hooksecurefunc(UF, "Configure_HealthBar", function(_, frame)
				if frame ~= PlayerFrame() then return end
				local db = GetDB()
				if not (db and db.enable and IsHealerSpec()) then return end
				if db.hidePlayerHealth then SetHealthHidden(true) end
			end)

			hooksecurefunc(UF, "Configure_Power", function(_, frame)
				if frame ~= PlayerFrame() then return end
				local db = GetDB()
				if not (db and db.enable and IsHealerSpec()) then return end
				if db.hidePlayerHealth and db.fillPowerBar then FillPowerBar(frame) end
			end)

			hooksecurefunc(UF, "Configure_CustomTexts", function(_, frame)
				if frame ~= PlayerFrame() then return end
				local db = GetDB()
				if not (db and db.enable and IsHealerSpec()) then return end
				ApplyCustomTexts(true)
			end)
		end

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")
		ef:SetScript("OnEvent", function(_, event, unit)
			local ok, err = pcall(function()
				if event == "PLAYER_SPECIALIZATION_CHANGED" then
					if unit ~= "player" then return end
					Update()
				elseif event == "PLAYER_REGEN_ENABLED" then
					if not next(pendingRebuild) then return end
					for what in pairs(pendingRebuild) do
						pendingRebuild[what] = nil
						Rebuild(what)
					end
					Update()
				else
					C_Timer.After(0, Update)
				end
			end)
			if not ok then pcall(E.Print, E, "|cffff0000VT HealerLayout:|r " .. tostring(err)) end
		end)
	end,

	update = Update,

	options = function(args)
		local function dis()
			local db = GetDB()
			return not (db and db.enable)
		end

		local function CustomTextValues()
			local values = {}
			local texts = E.db.unitframe
				and E.db.unitframe.units
				and E.db.unitframe.units.player
				and E.db.unitframe.units.player.customTexts
			if texts then
				for name in pairs(texts) do
					values[name] = name
				end
			end
			return values
		end

		args.healerLayout = {
			order = 90,
			type = "group",
			name = VT:TabIcon(
				"Healer Layout",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Heal.tga"
			),
			args = {
				header = { order = 0, type = "header", name = "Healer Layout" },
				desc = {
					order = 1,
					type = "description",
					name = "Changes the unit frame layout only while you are in a HEALER spec, and reverts it "
						.. "as soon as you switch back. The idea: read your health off the party grid along "
						.. "with everyone else's, and let the player frame carry just your mana.\n"
						.. "The ElvUI settings this overwrites are saved and restored, so it is safe to "
						.. "toggle at any time.\n",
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
						if db then db.enable = v end
						Update()
					end,
				},
				partyHeader = { order = 10, type = "header", name = "Party Frames" },
				showPlayerInParty = {
					order = 11,
					type = "toggle",
					name = "Show Me In Party Frames",
					desc = "Turns on ElvUI's Party → Display Player while you are healing, so you appear in "
						.. "the group grid with everyone else.",
					width = "double",
					disabled = dis,
					get = function()
						local db = GetDB()
						return db and db.showPlayerInParty
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.showPlayerInParty = v end
						Update()
					end,
				},
				overrideVisibility = {
					order = 12,
					type = "toggle",
					name = "Show Party Frames When Solo",
					desc = "Replaces the party frames' visibility driver while healing. ElvUI's stock driver "
						.. "hides them when you are alone — which would leave you with no health bar at all "
						.. "once the player frame's is hidden.",
					width = "double",
					disabled = dis,
					get = function()
						local db = GetDB()
						return db and db.overrideVisibility
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.overrideVisibility = v end
						Update()
					end,
				},
				visibility = {
					order = 13,
					type = "input",
					name = "Healer Visibility Driver",
					desc = "The macro condition used for the party frames while healing. The default shows "
						.. "them in a party AND when solo, and hides them in a raid.",
					width = "full",
					disabled = function()
						local db = GetDB()
						return not (db and db.enable and db.overrideVisibility)
					end,
					get = function()
						local db = GetDB()
						return db and db.visibility or ""
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.visibility = v end
						Update()
					end,
				},
				playerHeader = { order = 20, type = "header", name = "Player Frame" },
				hidePlayerHealth = {
					order = 21,
					type = "toggle",
					name = "Hide Player Health Bar",
					desc = "Hides the health bar and its text on the player frame, leaving only the power bar.",
					width = "double",
					disabled = dis,
					get = function()
						local db = GetDB()
						return db and db.hidePlayerHealth
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.hidePlayerHealth = v end
						Update()
					end,
				},
				fillPowerBar = {
					order = 22,
					type = "toggle",
					name = "Power Bar Fills The Frame",
					desc = "Grows the power bar over the hidden health bar, so the player frame keeps exactly "
						.. "the same footprint as outside healer spec and stays aligned with your other frames.",
					width = "double",
					disabled = function()
						local db = GetDB()
						return not (db and db.enable and db.hidePlayerHealth)
							or (db and db.detachPower)
					end,
					get = function()
						local db = GetDB()
						return db and db.fillPowerBar
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.fillPowerBar = v end
						Update()
					end,
				},
				hiddenTexts = {
					order = 23,
					type = "multiselect",
					name = "Hide Custom Texts",
					desc = "Player-frame custom texts to hide while healing — e.g. a health percentage tag "
						.. "that would otherwise float over the mana bar.",
					disabled = function()
						local db = GetDB()
						return not (db and db.enable)
					end,
					values = CustomTextValues,
					get = function(_, key)
						local db = GetDB()
						return db and db.hiddenTexts[key] or false
					end,
					set = function(_, key, v)
						local db = GetDB()
						if db then db.hiddenTexts[key] = v or nil end
						Update()
					end,
				},
				detachPower = {
					order = 24,
					type = "toggle",
					name = "Detach Power Bar",
					desc = "Turns on ElvUI's Player → Power → Detach From Frame while healing, giving the mana "
						.. "bar its own mover and size so you can place it anywhere (/moveui). This replaces "
						.. "the fill behaviour — the player frame's footprint is no longer preserved.",
					width = "double",
					disabled = dis,
					get = function()
						local db = GetDB()
						return db and db.detachPower
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.detachPower = v end
						Update()
					end,
				},
			},
		}
	end,
})
