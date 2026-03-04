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
local _refreshGuard     = false  -- re-entrancy guard to prevent infinite recursion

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

	-- Only clear the friends-only restriction when NPC plates are enabled
	-- (NPCs are not on the friends list, so this CVar would block them).
	if npcOn then
		SafeSetCVar("nameplateshowfriendsonly", "0")
	end

	isActive = (playerOn or npcOn)
	ReloadNP()
end

local function RefreshState()
	-- Re-entrancy guard: NP.Update hook → RefreshState → SetCVar → ElvUI reacts
	-- → NP.Update again. Without this guard that becomes infinite recursion.
	if _refreshGuard then return end
	_refreshGuard = true
	if not IsEnabled() then
		if isActive then ApplyCVars(false, false) end
		_refreshGuard = false
		return
	end
	ApplyCVars(PlayerShouldBeActive(), NPCShouldBeActive())
	_refreshGuard = false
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

		-- Hook ElvUI nameplate module to re-apply after ElvUI resets CVars.
		-- The re-entrancy guard in RefreshState prevents any recursive loops.
		local NP = E:GetModule("NamePlates")
		if NP and NP.Update then
			pcall(hooksecurefunc, NP, "Update", function()
				local ok, err = pcall(function()
					if IsEnabled() then RefreshState() end
				end)
				if not ok then
					E:Print("|cffff0000ValuTools FriendlyNameplates:|r " .. tostring(err))
				end
			end)
		end
		if NP and NP.Enable then
			pcall(hooksecurefunc, NP, "Enable", function()
				local ok, err = pcall(function()
					if IsEnabled() then C_Timer.After(0.5, SafeRefreshState) end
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
					get = function() return IsEnabled() and true or false end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						RefreshState()
					end,
				},

				-- ── Player Nameplates ─────────────────────────────────────
				playerSection = { order = 10, type = "header", name = "Player Nameplates" },
				showPlayers = {
					order = 11, type = "toggle", name = "Show Friendly Players",
					desc = "Show nameplates for friendly players.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return not db or db.showPlayers ~= false
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.showPlayers = v end
						RefreshState()
					end,
				},
				playerOnlyInInst = {
					order = 12, type = "toggle", name = "Instances Only",
					desc = "Only show friendly player nameplates inside dungeons, raids, and battlegrounds.",
					disabled = function()
						local db = GetDB()
						return not IsEnabled() or not (db and db.showPlayers ~= false)
					end,
					get = function()
						local db = GetDB()
						return not db or db.playerOnlyInInst ~= false
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.playerOnlyInInst = v end
						RefreshState()
					end,
				},
				nameOnlyPlayers = {
					order = 13, type = "toggle", name = "Name Only",
					desc = "Show only the player name — no health bar or status textures.",
					disabled = function()
						local db = GetDB()
						return not IsEnabled() or not (db and db.showPlayers ~= false)
					end,
					get = function()
						local db = GetDB()
						return not db or db.nameOnlyPlayers ~= false
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.nameOnlyPlayers = v end
						RefreshState()
					end,
				},
				classColor = {
					order = 14, type = "toggle", name = "Class Colors",
					desc = "Color friendly player names by class.",
					disabled = function()
						local db = GetDB()
						return not IsEnabled() or not (db and db.showPlayers ~= false)
					end,
					get = function()
						local db = GetDB()
						return not db or db.classColor ~= false
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.classColor = v end
						RefreshState()
					end,
				},

				-- ── NPC Nameplates ────────────────────────────────────────
				npcSection = { order = 20, type = "header", name = "NPC Nameplates" },
				showNPCs = {
					order = 21, type = "toggle", name = "Show Friendly NPCs",
					desc = "Show nameplates for friendly NPCs (best-effort via CVar).",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.showNPCs or false
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.showNPCs = v end
						RefreshState()
					end,
				},
				npcContext = {
					order = 22, type = "select", name = "Show NPC Plates In",
					desc = "Where to show friendly NPC nameplates.",
					values = NPC_CONTEXT_VALUES,
					disabled = function()
						local db = GetDB()
						return not IsEnabled() or not (db and db.showNPCs)
					end,
					get = function()
						local db = GetDB()
						return (db and db.npcContext) or "dungeon_raids"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.npcContext = v end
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
					get = function()
						local db = GetDB()
						return (db and db.fontSize) or 12
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.fontSize = v end
					end,
				},
				fontStyle = {
					order = 32, type = "select", name = "Font Style",
					desc = "Outline style applied to nameplate name text.",
					values = { OUTLINE="Outline", THICKOUTLINE="Thick Outline", [""]="None" },
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.fontStyle) or "OUTLINE"
					end,
					set = function(_, v)
						local db = GetDB()
						if db then db.fontStyle = v end
					end,
				},
			},
		}
	end,
})
