local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.friendlyNameplates = {
	enable           = false,
	showPlayers      = true,
	playerOnlyInInst = true,
	nameOnlyPlayers  = true,
	classColor       = true,
	showNPCs         = false,
	npcContext       = "dungeon_raids", -- "always" | "dungeon" | "raid" | "dungeon_raids"
	fontSize         = 12,
	fontStyle        = "OUTLINE",
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.friendlyNameplates
end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

local function SafeSetCVar(key, value)
	if C_CVar and C_CVar.SetCVar then
		pcall(C_CVar.SetCVar, key, value)
	elseif SetCVar then
		pcall(SetCVar, key, value)
	end
end

local function SafeGetCVar(key)
	if C_CVar and C_CVar.GetCVar then
		local ok, v = pcall(C_CVar.GetCVar, key)
		if ok then return v end
	end
	if GetCVar then
		local ok, v = pcall(GetCVar, key)
		if ok then return v end
	end
end

-- Force the nameplate system to re-evaluate CVar changes without a zone change.
-- Setting UnitNameFriendlyPlayerName to its own current value triggers a
-- nameplate refresh while leaving all other settings intact.
-- (Same approach used by DFFriendlyNameplates.)
local function ReloadNP()
	local v = SafeGetCVar("UnitNameFriendlyPlayerName")
	if v then SafeSetCVar("UnitNameFriendlyPlayerName", v) end
end

----------------------------------------------------------------
-- Instance check helpers
----------------------------------------------------------------
local function GetInstanceType()
	local inInst, instType = IsInInstance()
	return inInst, instType
end

local function PlayerShouldBeActive()
	local db = GetDB()
	if not db or not db.showPlayers then return false end
	if db.playerOnlyInInst then
		local inInst = GetInstanceType()
		return inInst
	end
	return true
end

local function NPCShouldBeActive()
	local db = GetDB()
	if not db or not db.showNPCs then return false end
	local ctx = db.npcContext or "dungeon_raids"
	if ctx == "always" then return true end
	local inInst, instType = GetInstanceType()
	if not inInst then return false end
	if ctx == "dungeon"       then return instType == "party" end
	if ctx == "raid"          then return instType == "raid"  end
	if ctx == "dungeon_raids" then return instType == "party" or instType == "raid" end
	return false
end

local isActive = false  -- whether CVars are currently applied

local function ApplyCVars(playerOn, npcOn)
	local db = GetDB()
	if not db then return end

	-- Player friendly nameplates
	SafeSetCVar("nameplateshowfriendlyPlayers", playerOn and "1" or "0")

	-- Name-only for friendly players (no health bar)
	SafeSetCVar("nameplateShowOnlyNameForFriendlyPlayerUnits",
		(playerOn and db.nameOnlyPlayers) and "1" or "0")

	-- Class-coloured names for friendly players
	SafeSetCVar("nameplateUseClassColorForFriendlyPlayerUnitNames",
		(playerOn and db.classColor) and "1" or "0")

	-- Master switch for ALL friendly nameplates.
	-- "nameplateShowFriends" returns nil in 12.x (CVar may have been renamed);
	-- also try the all-lowercase variant used by some 12.x builds.
	local friendsVal = (playerOn or npcOn) and "1" or "0"
	SafeSetCVar("nameplateShowFriends", friendsVal)
	SafeSetCVar("nameplateshowfriends", friendsVal)

	-- NPC-specific: don't restrict to friends-list only
	if npcOn then
		SafeSetCVar("nameplateshowfriendsonly", "0")
	end

	isActive = (playerOn or npcOn)

	-- Force the nameplate system to reload and pick up the new CVars immediately
	ReloadNP()
end

local function RefreshState()
	if not IsEnabled() then
		if isActive then ApplyCVars(false, false) end
		return
	end
	ApplyCVars(PlayerShouldBeActive(), NPCShouldBeActive())
end

local function ApplyFontToUnit(unit)
	local db = GetDB()
	if not db then return end

	local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then return end

	local nameFS = plate.unitFrame and plate.unitFrame.name
	if nameFS and nameFS.SetFont then
		local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
		nameFS:SetFont(font, db.fontSize or 12, db.fontStyle or "OUTLINE")
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_LOGIN")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		ef:RegisterEvent("ZONE_CHANGED")
		ef:RegisterEvent("NAME_PLATE_UNIT_ADDED")

		ef:SetScript("OnEvent", function(_, event, unit)
			if event == "NAME_PLATE_UNIT_ADDED" then
				ApplyFontToUnit(unit)
			elseif event == "PLAYER_LOGIN" then
				-- Apply CVars immediately on login before world loads
				RefreshState()
			else
				-- Delay so IsInInstance() reflects the new zone.
				-- ElvUI initialises nameplates at ~1 s; we apply at 1, 3, and 6 s
				-- to win any race where ElvUI re-sets CVars after us.
				C_Timer.After(1, RefreshState)
				C_Timer.After(3, RefreshState)
				C_Timer.After(6, RefreshState)
			end
		end)

		-- Belt-and-suspenders: also apply several seconds after initial load
		C_Timer.After(2, RefreshState)
		C_Timer.After(5, RefreshState)

		-- Hook ElvUI's nameplate module update if accessible,
		-- so we re-apply CVars every time ElvUI touches nameplate settings.
		local NP = E:GetModule("NamePlates")
		if NP and NP.Update then
			hooksecurefunc(NP, "Update", function()
				if IsEnabled() then RefreshState() end
			end)
		end
		if NP and NP.Enable then
			hooksecurefunc(NP, "Enable", function()
				if IsEnabled() then C_Timer.After(0.5, RefreshState) end
			end)
		end

		-- NPC name-only via Blizzard's nameplate unit frame mixin (DFFriendlyNameplates approach).
		-- Players are handled by the nameplateShowOnlyNameForFriendlyPlayerUnits CVar above.
		-- ElvUI does not skin allied nameplates in instances, so Blizzard's system is active.
		if NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.OnUnitSet then
			hooksecurefunc(NamePlateUnitFrameMixin, "OnUnitSet", function(self)
				if not IsEnabled() then return end
				local db = GetDB()
				if not (db and db.showNPCs) then return end
				if not NPCShouldBeActive() then return end
				if self:IsPlayer() then return end
				TableUtil.TrySet(self, "showOnlyName")
			end)
		end

		-- Second hook: UpdateNameClassColor fires after OnUnitSet and is where the
		-- health bar's showOnlyName flag must be set (DFFriendlyNameplates approach).
		-- C_NamePlate.GetNamePlateForUnit returns nil for forbidden (allied) nameplates
		-- and a frame for accessible (enemy) nameplates — so "not np" = allied unit.
		if NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.UpdateNameClassColor then
			hooksecurefunc(NamePlateUnitFrameMixin, "UpdateNameClassColor", function(self)
				if not IsEnabled() then return end
				local db = GetDB()
				-- Only process forbidden (allied) nameplates; enemy plates return non-nil.
				if C_NamePlate and C_NamePlate.GetNamePlateForUnit(self.unit) then return end

				-- Reaction-based name color for all allied units (DFF: colorNameBySelection)
				if TableUtil and TableUtil.TrySet and self.optionTable then
					TableUtil.TrySet(self.optionTable, "colorNameBySelection")
				end

				-- NPC-specific: hide health bar and cast bar
				if (db and db.showNPCs) and NPCShouldBeActive() and not self:IsPlayer() then
					TableUtil.TrySet(self.HealthBarsContainer.healthBar, "showOnlyName")
					if self.castBar then
						TableUtil.TrySet(self.castBar, "showOnlyName")
						TableUtil.TrySet(self.castBar, "widgetsOnly")
					end
				end
			end)
		end
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		local NPC_CONTEXT_VALUES = {
			always        = "Always",
			dungeon       = "Dungeons Only",
			raid          = "Raids Only",
			dungeon_raids = "Dungeons & Raids",
		}

		args.friendlyNameplates = {
			order = 12, type = "group", name = "Friendly Nameplates",
			args = {
				header = { order = 0, type = "header", name = "Friendly Nameplates" },
				desc = {
					order = 1, type = "description",
					name = "Show name-only nameplates for friendly players and NPCs.\n"
					    .. "Changes apply immediately via a quick nameplate system refresh.\n"
					    .. "If nameplates don't appear, try entering/leaving a combat area.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					desc = "Enable friendly nameplate management.",
					get = function() return IsEnabled() end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.enable = v
						RefreshState()
					end,
				},

				-- ── Player Nameplates ─────────────────────────────────────
				playerSection = { order = 10, type = "header", name = "Player Nameplates" },
				showPlayers = {
					order = 11, type = "toggle", name = "Show Friendly Players",
					desc = "Show nameplates for friendly players.",
					disabled = isDisabled,
					get = function() return GetDB().showPlayers ~= false end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.showPlayers = v
						RefreshState()
					end,
				},
				playerOnlyInInst = {
					order = 12, type = "toggle", name = "Instances Only",
					desc = "Only show friendly player nameplates inside dungeons, raids, and battlegrounds.",
					disabled = function() return isDisabled() or not GetDB().showPlayers end,
					get = function() return GetDB().playerOnlyInInst ~= false end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.playerOnlyInInst = v
						RefreshState()
					end,
				},
				nameOnlyPlayers = {
					order = 13, type = "toggle", name = "Name Only",
					desc = "Show only the player name — no health bar or status textures.",
					disabled = function() return isDisabled() or not GetDB().showPlayers end,
					get = function() return GetDB().nameOnlyPlayers ~= false end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.nameOnlyPlayers = v
						RefreshState()
					end,
				},
				classColor = {
					order = 14, type = "toggle", name = "Class Colors",
					desc = "Color friendly player names by class.",
					disabled = function() return isDisabled() or not GetDB().showPlayers end,
					get = function() return GetDB().classColor ~= false end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.classColor = v
						RefreshState()
					end,
				},

				-- ── NPC Nameplates ────────────────────────────────────────
				npcSection = { order = 20, type = "header", name = "NPC Nameplates" },
				showNPCs = {
					order = 21, type = "toggle", name = "Show Friendly NPCs",
					desc = "Show nameplates for friendly NPCs (best-effort via CVar).",
					disabled = isDisabled,
					get = function() return GetDB().showNPCs end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.showNPCs = v
						RefreshState()
					end,
				},
				npcContext = {
					order = 22, type = "select", name = "Show NPC Plates In",
					desc = "Where to show friendly NPC nameplates.",
					values = NPC_CONTEXT_VALUES,
					disabled = function() return isDisabled() or not GetDB().showNPCs end,
					get = function() return GetDB().npcContext or "dungeon_raids" end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.npcContext = v
						RefreshState()
					end,
				},

				-- ── Font ──────────────────────────────────────────────────
				fontSection = { order = 30, type = "header", name = "Font" },
				fontSize = {
					order = 31, type = "range", name = "Font Size",
					desc = "Font size for friendly nameplate names.",
					min = 6, max = 32, step = 0.1,
					disabled = isDisabled,
					get = function() return GetDB().fontSize or 12 end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.fontSize = v
					end,
				},
				fontStyle = {
					order = 32, type = "select", name = "Font Style",
					desc = "Outline style applied to nameplate name text.",
					values = { OUTLINE="Outline", THICKOUTLINE="Thick Outline", [""]="None" },
					disabled = isDisabled,
					get = function() return GetDB().fontStyle or "OUTLINE" end,
					set = function(_, v)
						E.db.ValuTools.friendlyNameplates.fontStyle = v
					end,
				},
			},
		}
	end,
})
