local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.friendlyNameplates = {
	enable = false,
	showPlayers = true,
	playerOnlyInInst = true,
	nameOnlyPlayers = true,
	classColor = true,
	showNPCs = false,
	npcContext = "dungeon_raids", -- "always" | "dungeon" | "raid" | "dungeon_raids"
	fontSize = 12,
	fontStyle = "OUTLINE",
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.friendlyNameplates end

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
	if ctx == "dungeon" then return instType == "party" end
	if ctx == "raid" then return instType == "raid" end
	if ctx == "dungeon_raids" then return instType == "party" or instType == "raid" end
	return false
end

----------------------------------------------------------------
-- State
----------------------------------------------------------------
local isActive = false
local _refreshGuard = false
local _pendingRefresh = false
-- Cached active flags — updated in RefreshState, read by hot nameplate hooks
local _cachedPlayerActive = false
local _cachedNpcActive = false

----------------------------------------------------------------
-- CVar logic
----------------------------------------------------------------
local function ApplyCVars(playerOn, npcOn)
	local db = GetDB()
	if not db then return end

	SafeSetCVar("nameplateshowfriendlyPlayers", playerOn and "1" or "0")

	SafeSetCVar(
		"nameplateShowOnlyNameForFriendlyPlayerUnits",
		(playerOn and db.nameOnlyPlayers) and "1" or "0"
	)

	SafeSetCVar(
		"nameplateUseClassColorForFriendlyPlayerUnitNames",
		(playerOn and db.classColor) and "1" or "0"
	)

	local friendsVal = (playerOn or npcOn) and "1" or "0"
	SafeSetCVar("nameplateShowFriends", friendsVal)
	SafeSetCVar("nameplateshowfriends", friendsVal)

	if npcOn then SafeSetCVar("nameplateshowfriendsonly", "0") end

	isActive = playerOn or npcOn
end

local function RefreshState()
	-- SetCVar for nameplate CVars fires CVAR_UPDATE synchronously, which triggers
	-- Masque (and possibly other addons) in combat — causing ADDON_ACTION_BLOCKED.
	-- Defer until PLAYER_REGEN_ENABLED (out of combat).
	if InCombatLockdown() then
		_pendingRefresh = true
		return
	end
	if _refreshGuard then return end
	_refreshGuard = true
	local ok, err = pcall(function()
		if not IsEnabled() then
			_cachedPlayerActive = false
			_cachedNpcActive = false
			if isActive then ApplyCVars(false, false) end
			return
		end
		_cachedPlayerActive = PlayerShouldBeActive()
		_cachedNpcActive = NPCShouldBeActive()
		ApplyCVars(_cachedPlayerActive, _cachedNpcActive)
	end)
	_refreshGuard = false
	if not ok then
		VT:DebugPrint(
			"friendlyNameplates",
			"|cffff0000ValuTools FriendlyNameplates error:|r " .. tostring(err)
		)
	end
end

local function SafeRefreshState()
	local ok, err = pcall(RefreshState)
	if not ok then
		VT:DebugPrint(
			"friendlyNameplates",
			"|cffff0000ValuTools FriendlyNameplates error:|r " .. tostring(err)
		)
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "friendlyNameplates",
	debugLabel = "Friendly Nameplates",
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_LOGIN")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		ef:RegisterEvent("ZONE_CHANGED")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")

		ef:SetScript("OnEvent", function(_, event)
			if event == "PLAYER_REGEN_ENABLED" then
				if _pendingRefresh then
					_pendingRefresh = false
					SafeRefreshState()
				end
			elseif event == "PLAYER_LOGIN" then
				SafeRefreshState()
			else
				C_Timer.After(1, SafeRefreshState)
				C_Timer.After(3, SafeRefreshState)
			end
		end)

		C_Timer.After(2, SafeRefreshState)
		C_Timer.After(5, SafeRefreshState)

		-- Use Blizzard's native showOnlyName option system via TableUtil.TrySet,
		-- matching the DFFriendlyNameplates approach.
		if not (NamePlateUnitFrameMixin and TableUtil and TableUtil.TrySet) then return end

		-- Named bodies avoid the closure-per-call allocation that pcall(function()…end) creates.
		-- UpdateNameClassColor fires on every health bar update for every visible nameplate;
		-- creating a closure there at 60+ fps causes GC pressure and FPS spikes.
		--
		-- REVERTED (2026-09-07): a UnitIsFriend("player", self.unit) guard was added
		-- here for a few hours to chase a taint-cascade bug (CompactUnitFrame
		-- forbidden-object/secret-key errors), then reverted the same day - the
		-- user reported friendly nameplates lost their name-only display and
		-- nameplates generally misbehaved after it shipped, and correctly pushed
		-- back that nameplates should not have been touched at all on the strength
		-- of a static-only diagnosis. Reverting to this exact pre-guard body
		-- restores the known-working behavior; the underlying CompactUnitFrame
		-- error investigation needs to restart from scratch, with live data (which
		-- specific unit/frame is actually forbidden, whether the guard's own
		-- UnitIsFriend read was excluding units this feature is meant to cover)
		-- before touching this again - not another guess.
		local function OnUnitSetBody(self)
			if self:IsPlayer() then return end
			TableUtil.TrySet(self, "showOnlyName")
		end

		-- Only operate on forbidden (NPC) nameplates; self.name:SetTextColor is NOT safe here.
		local function UpdateNameClassColorBody(self)
			if self:IsPlayer() then return end
			if C_NamePlate and C_NamePlate.GetNamePlateForUnit(self.unit) then return end
			if self.optionTable then TableUtil.TrySet(self.optionTable, "colorNameBySelection") end
			if self.HealthBarsContainer and self.HealthBarsContainer.healthBar then
				TableUtil.TrySet(self.HealthBarsContainer.healthBar, "showOnlyName")
			end
			if self.castBar then
				TableUtil.TrySet(self.castBar, "showOnlyName")
				TableUtil.TrySet(self.castBar, "widgetsOnly")
			end
		end

		-- OnUnitSet: mark friendly NPC frames as name-only (DFF pattern).
		if NamePlateUnitFrameMixin.OnUnitSet then
			hooksecurefunc(NamePlateUnitFrameMixin, "OnUnitSet", function(self)
				if not _cachedNpcActive then return end
				local ok, err = pcall(OnUnitSetBody, self)
				if not ok then
					VT:DebugPrint(
						"friendlyNameplates",
						"|cffff0000ValuTools FriendlyNameplates error:|r " .. tostring(err)
					)
				end
			end)
		end

		-- UpdateNameClassColor: apply reaction color + name-only on health/cast bars.
		-- Uses cached _cachedNpcActive to avoid IsInInstance() on every nameplate update.
		if NamePlateUnitFrameMixin.UpdateNameClassColor then
			hooksecurefunc(NamePlateUnitFrameMixin, "UpdateNameClassColor", function(self)
				if not _cachedNpcActive then return end
				local ok, err = pcall(UpdateNameClassColorBody, self)
				if not ok then
					VT:DebugPrint(
						"friendlyNameplates",
						"|cffff0000ValuTools FriendlyNameplates error:|r " .. tostring(err)
					)
				end
			end)
		end
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end

		local NPC_CONTEXT_VALUES = {
			always = "Always",
			dungeon = "Dungeons Only",
			raid = "Raids Only",
			dungeon_raids = "Dungeons & Raids",
		}

		-- Moved under Misc > QoL (2026-09-08, options revamp) alongside
		-- ReleaseGuard and BonusRollConfirm.
		local qol = args.tweaks and args.tweaks.args and args.tweaks.args.qol
		if not (qol and qol.args) then return end

		qol.args.friendlyNameplates = {
			order = 3,
			type = "group",
			name = "Friendly Nameplates",
			args = {
				header = { order = 0, type = "header", name = "Friendly Nameplates" },
				desc = {
					order = 1,
					type = "description",
					name = "Show name-only nameplates for friendly players and NPCs.\n"
						.. "Changes apply immediately via a quick nameplate system refresh.\n"
						.. "If nameplates don't appear, try entering/leaving a combat area.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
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
					order = 11,
					type = "toggle",
					name = "Show Friendly Players",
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
					order = 12,
					type = "toggle",
					name = "Instances Only",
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
					order = 13,
					type = "toggle",
					name = "Name Only",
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
					order = 14,
					type = "toggle",
					name = "Class Colors",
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
					order = 21,
					type = "toggle",
					name = "Show Friendly NPCs",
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
					order = 22,
					type = "select",
					name = "Show NPC Plates In",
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
					order = 31,
					type = "range",
					name = "Font Size",
					desc = "Font size for friendly nameplate names.",
					min = 6,
					max = 32,
					step = 0.1,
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
					order = 32,
					type = "select",
					name = "Font Style",
					desc = "Outline style applied to nameplate name text.",
					values = { OUTLINE = "Outline", THICKOUTLINE = "Thick Outline", [""] = "None" },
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
