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

----------------------------------------------------------------
-- State (declared before any function that uses them)
----------------------------------------------------------------
local isActive          = false
local lastNPCVarRefresh = 0

----------------------------------------------------------------
-- CVar logic
----------------------------------------------------------------
local function ApplyCVars(playerOn, npcOn)
	local db = GetDB()
	if not db then return end

	SafeSetCVar("nameplateshowfriendlyPlayers", playerOn and "1" or "0")

	SafeSetCVar("nameplateShowOnlyNameForFriendlyPlayerUnits",
		(playerOn and db.nameOnlyPlayers) and "1" or "0")

	SafeSetCVar("nameplateUseClassColorForFriendlyPlayerUnitNames",
		(playerOn and db.classColor) and "1" or "0")

	local friendsVal = (playerOn or npcOn) and "1" or "0"
	SafeSetCVar("nameplateShowFriends", friendsVal)
	SafeSetCVar("nameplateshowfriends", friendsVal)

	-- Clear friends-only restriction whenever any friendly plates are enabled;
	-- it blocks NPC nameplates (NPCs are never on the friends list).
	if playerOn or npcOn then
		SafeSetCVar("nameplateshowfriendsonly", "0")
	end

	isActive = (playerOn or npcOn)
	ReloadNP()
end

local function RefreshState()
	if not IsEnabled() then
		if isActive then ApplyCVars(false, false) end
		return
	end
	ApplyCVars(PlayerShouldBeActive(), NPCShouldBeActive())
end

local function SafeRefreshState()
	local ok, err = pcall(RefreshState)
	if not ok then
		E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
	end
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
			local ok, err = pcall(function()
				if event == "NAME_PLATE_UNIT_ADDED" then
					ApplyFontToUnit(unit)
					-- Throttle CVar re-apply: at most once every 5 s from nameplate events.
					local now = GetTime()
					if IsEnabled() and (now - lastNPCVarRefresh) > 5 then
						lastNPCVarRefresh = now
						RefreshState()
					end
				elseif event == "PLAYER_LOGIN" then
					RefreshState()
				else
					C_Timer.After(1, SafeRefreshState)
					C_Timer.After(3, SafeRefreshState)
					C_Timer.After(6, SafeRefreshState)
				end
			end)
			if not ok then
				E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
			end
		end)

		C_Timer.After(2, SafeRefreshState)
		C_Timer.After(5, SafeRefreshState)

		-- Hook ElvUI nameplate module so we re-apply after ElvUI resets CVars.
		local NP = E:GetModule("NamePlates")
		if NP and NP.Update then
			hooksecurefunc(NP, "Update", function()
				local ok, err = pcall(function()
					if IsEnabled() then RefreshState() end
				end)
				if not ok then
					E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
				end
			end)
		end
		if NP and NP.Enable then
			hooksecurefunc(NP, "Enable", function()
				local ok, err = pcall(function()
					if IsEnabled() then C_Timer.After(0.5, SafeRefreshState) end
				end)
				if not ok then
					E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
				end
			end)
		end

		-- Blizzard NamePlateUnitFrameMixin hooks for name-only NPC display.
		-- All callbacks are pcall-protected and guard against missing 12.x APIs.
		if NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.OnUnitSet then
			hooksecurefunc(NamePlateUnitFrameMixin, "OnUnitSet", function(self)
				local ok, err = pcall(function()
					if not IsEnabled() then return end
					local db = GetDB()
					if not (db and db.showNPCs) then return end
					if not NPCShouldBeActive() then return end
					if self.IsPlayer and self:IsPlayer() then return end
					if TableUtil and TableUtil.TrySet then
						TableUtil.TrySet(self, "showOnlyName")
					end
				end)
				if not ok then
					E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
				end
			end)
		end

		if NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.UpdateNameClassColor then
			hooksecurefunc(NamePlateUnitFrameMixin, "UpdateNameClassColor", function(self)
				local ok, err = pcall(function()
					if not IsEnabled() then return end
					local db = GetDB()
					if C_NamePlate and C_NamePlate.GetNamePlateForUnit(self.unit) then return end
					if TableUtil and TableUtil.TrySet and self.optionTable then
						TableUtil.TrySet(self.optionTable, "colorNameBySelection")
					end
					if (db and db.showNPCs) and NPCShouldBeActive()
							and self.IsPlayer and not self:IsPlayer() then
						if self.HealthBarsContainer and self.HealthBarsContainer.healthBar then
							TableUtil.TrySet(self.HealthBarsContainer.healthBar, "showOnlyName")
						end
						if self.castBar then
							TableUtil.TrySet(self.castBar, "showOnlyName")
							TableUtil.TrySet(self.castBar, "widgetsOnly")
						end
					end
				end)
				if not ok then
					E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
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
