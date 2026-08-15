local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.addonTweaks = {
	immersionFix = true,
	waypointUITooltipFix = true,
	trueStatValuesFix = true,
	windToolsFix = true,
	playerDebuffFilterFix = true,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.addonTweaks end
local function IsEnabled(key)
	local db = GetDB()
	return db and db[key]
end

----------------------------------------------------------------
-- Immersion: rescue stuck gossip dialogs.
-- An intro/outro animation collision can leave ImmersionFrame shown but at
-- alpha 0, so the dialog never appears. Re-fire GOSSIP_SHOW if it hasn't shown
-- within 0.4s. Don't ForceClose first -- that ends the gossip session.
----------------------------------------------------------------
local gossipActive = false
local savedGossipKit = nil

local function ImmersionRescue()
	if not IsEnabled("immersionFix") then return end
	if not gossipActive then return end
	local frame = _G["ImmersionFrame"]
	if not frame then return end
	-- IsVisible() stays true at alpha 0, so check alpha too.
	if frame:IsVisible() and frame:GetAlpha() > 0.1 then return end
	pcall(frame.OnEvent, frame, "GOSSIP_SHOW", savedGossipKit)
end

local function SetupImmersionFix()
	if not C_AddOns.IsAddOnLoaded("Immersion") then return end
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("GOSSIP_SHOW")
	ef:RegisterEvent("GOSSIP_CLOSED")
	ef:SetScript("OnEvent", function(_, event, kit)
		if event == "GOSSIP_SHOW" then
			gossipActive = true
			savedGossipKit = kit
			C_Timer.After(0.4, ImmersionRescue)
		else
			gossipActive = false
			savedGossipKit = nil
		end
	end)
end

----------------------------------------------------------------
-- WaypointUI: stop map pins from hiding a tooltip they don't own.
-- Its HideTooltip calls GameTooltip:Hide() unconditionally, so leaving a pin
-- closes a tooltip another frame (quest pin, NPC, etc.) just opened. Wrap
-- HideTooltip so it only fires while the pin still owns GameTooltip.
----------------------------------------------------------------
local WUI_MAIN_FRAMES = {
	"WUIMapPinFrame",
	"WUIMinimapPinFrame",
	"WUIPathStepWaypointFrame",
	"WUIPathStepWaypointMinimapFrame",
}

local function PatchWUIFrame(frame)
	if not frame or frame.vtTooltipPatched then return end
	if not frame.HideTooltip then return end
	frame.vtTooltipPatched = true
	local origHide = frame.HideTooltip
	frame.HideTooltip = function(self)
		if not IsEnabled("waypointUITooltipFix") then
			origHide(self)
			return
		end
		local ok, owner = pcall(GameTooltip.GetOwner, GameTooltip)
		if ok and owner == self then origHide(self) end
	end
end

local function ScanContainerForWUIFrames(container)
	if not container then return end
	for _, child in ipairs({ container:GetChildren() }) do
		-- WUI pin frames have HideTooltip + ShowTooltip + priorityHitbox
		if child.HideTooltip and child.ShowTooltip and child.priorityHitbox then PatchWUIFrame(child) end
	end
end

local function PatchAllWUITooltips()
	if not IsEnabled("waypointUITooltipFix") then return end
	for _, name in ipairs(WUI_MAIN_FRAMES) do
		PatchWUIFrame(_G[name])
	end
	-- Stored map-pin frames live inside WorldMapFrame's scroll container
	if WorldMapFrame and WorldMapFrame.ScrollContainer then ScanContainerForWUIFrames(WorldMapFrame.ScrollContainer) end
	-- Minimap pins are parented under Minimap
	ScanContainerForWUIFrames(Minimap)
end

local function SetupWaypointUIFix()
	if not C_AddOns.IsAddOnLoaded("WaypointUI") then return end
	-- WaypointUI creates pin frames in a Preload.AddonReady callback.
	-- Delay past PLAYER_ENTERING_WORLD so that callback has fired.
	local wuiEv = CreateFrame("Frame")
	wuiEv:RegisterEvent("PLAYER_ENTERING_WORLD")
	wuiEv:SetScript("OnEvent", function() C_Timer.After(3, PatchAllWUITooltips) end)
	C_Timer.After(5, PatchAllWUITooltips) -- fallback for first login
end

----------------------------------------------------------------
-- TrueStatValues: two 12.x tooltip fixes.
--   1. A leading color escape (10 bytes) pushes the stat-label match past the
--      hard-coded position<=11 guard, so no stats show. Strip escapes, drop guard.
--   2. tooltip:GetItem() can return a secret link (and tooltip:GetFrameLevel()
--      can return a secret number that TSV_ShowProgressBar does arithmetic on).
--      Both throw. Wrap OnTooltip in pcall so the whole stat/progress-bar path
--      fails soft: the True/Lost Rating lines are added before any throw, only
--      the visual progress bar is skipped when the frame level is secret.
--
-- NB: we deliberately do NOT override GameTooltip.GetFrameLevel to launder the
-- secret frame level. Replacing a secure C method with a Lua closure makes every
-- caller — including Blizzard's own secure widget-layout code (GameTooltip_Clear-
-- WidgetSet -> UpdateWidgetLayout -> LayoutFrame) — receive a ValuTools-tainted
-- number, which then throws "compare a secret number value (tainted by
-- ElvUI_ValuTools)" whenever a tooltip with a widget set is hidden (e.g. HandyNotes
-- map pins). The OnTooltip pcall below already prevents TSV's own throw, so the
-- override was pure taint for no benefit.
----------------------------------------------------------------
local function ApplyTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	if not C_AddOns.IsAddOnLoaded("TrueStatValues") then return end

	-- Both fixes patch the tsv AceAddon object methods.
	local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
	local tsv = AceAddon and AceAddon:GetAddon("TrueStatValues", true)
	if not tsv then return end

	-- Bug 1: strip color escapes before searching so the label still matches,
	-- and remove the fragile s<=11 position guard.
	if tsv.HandleLabel and not tsv._vtHandleLabelFixed then
		tsv._vtHandleLabelFixed = true
		tsv.HandleLabel = function(self, label, tooltip, statId, text)
			if not label then return end
			label = label:gsub("%-", "%%-")
			-- Strip |cXXXXXXXX color and |r escapes so a leading color tag
			-- doesn't push the match position past 11.
			local stripped = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			if stripped:find(label) then self:AddTrueStatValuesTooltip(tooltip, statId) end
		end
	end

	-- Bug 2: wrap OnTooltip in pcall to suppress secret-link errors in the item
	-- tooltip path AND the secret frame-level arithmetic in the progress-bar path,
	-- without affecting the stat tooltip path's already-added output lines.
	if tsv.OnTooltip and not tsv._vtOnTooltipFixed then
		tsv._vtOnTooltipFixed = true
		local orig = tsv.OnTooltip
		tsv.OnTooltip = function(self, ev, tooltip, ...) pcall(orig, self, ev, tooltip, ...) end
	end
end

local function SetupTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	-- Both fixes need TSV's AceAddon object, which usually exists only after
	-- PLAYER_ENTERING_WORLD; try once now in case TSV is already loaded at init time.
	ApplyTrueStatValuesFix()

	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:SetScript("OnEvent", function()
		ef:UnregisterEvent("PLAYER_ENTERING_WORLD")
		ApplyTrueStatValuesFix()
	end)
end

----------------------------------------------------------------
-- WindTools (ElvUI_WindTools): two 12.x fixes, patched from the outside so we
-- never edit WindTools' own files (which get overwritten on update).
--   1. Keystone tooltip: KeystoneInfo:UnitData() -> LibOpenRaid -> GetUnitName()
--      on an inspected party/raid unit. In 12.x the unit's realm is a secret
--      string, and Blizzard's GetUnitName does `server ~= ""` on it and throws.
--      Wrap UnitData in pcall: on throw it returns nil, so the keystone line is
--      just skipped for that unit instead of spamming errors.
--   2. MoveFrames: Frame_StartMoving() calls moveTarget:StartMoving() on the
--      PROTECTED PlayerSpellsFrame -> ADDON_ACTION_BLOCKED. That block is a
--      security event, not a catchable Lua error, so it must be PREVENTED, not
--      pcall'd. WindTools only skips protected frames while in combat and checks
--      the wrong frame (the drag surface, not the move target); we skip whenever
--      the move target itself is protected, closing the out-of-combat gap.
--
-- Reachability: WindTools publishes _G.WindTools = { W, ... } (W is its AceAddon),
-- so W:GetModule(name, true) gives us KeystoneInfo / MoveFrames. Method swaps take
-- effect because WindTools calls these by name (SecureHookScript / direct method
-- calls resolve self[method] at call time).
----------------------------------------------------------------
local function GetWindToolsAddon()
	local wt = _G.WindTools
	local W = wt and wt[1]
	if W and type(W.GetModule) == "function" then return W end
	return nil
end

local function ApplyWindToolsFix()
	if not IsEnabled("windToolsFix") then return true end
	if not C_AddOns.IsAddOnLoaded("ElvUI_WindTools") then return true end -- nothing to patch
	local W = GetWindToolsAddon()
	if not W then return false end

	local done = true

	-- Fix 1: guard KeystoneInfo:UnitData against the secret-server GetUnitName throw.
	local KI = W:GetModule("KeystoneInfo", true)
	if KI then
		if not KI._vtUnitDataGuarded and type(KI.UnitData) == "function" then
			KI._vtUnitDataGuarded = true
			local origUnitData = KI.UnitData
			KI.UnitData = function(self, unit)
				if not IsEnabled("windToolsFix") then return origUnitData(self, unit) end
				local ok, data = pcall(origUnitData, self, unit)
				if ok then return data end
				return nil
			end
		end
	else
		done = false
	end

	-- Fix 2: stop MoveFrames from StartMoving a protected move target.
	local MF = W:GetModule("MoveFrames", true)
	if MF then
		if not MF._vtStartMovingGuarded and type(MF.Frame_StartMoving) == "function" then
			MF._vtStartMovingGuarded = true
			local origStart = MF.Frame_StartMoving
			MF.Frame_StartMoving = function(self, this, button)
				if IsEnabled("windToolsFix") then
					-- GetMoveTarget is WindTools' own public getter (moveTargets[this]).
					local mt = type(self.GetMoveTarget) == "function" and self:GetMoveTarget(this)
					if mt then
						local okp, prot = pcall(mt.IsProtected, mt)
						if okp and prot then return end -- protected: StartMoving would be blocked
					end
				end
				return origStart(self, this, button)
			end
		end
	else
		done = false
	end

	-- Fix 3: ChatText:INITIAL_CLUBS_LOADED iterates C_Club.GetClubMembers(), which
	-- returns a secret table in 12.x, so ipairs() throws "table expected, got secret".
	-- Wrap in pcall so the guild class-colour cache just stays empty instead of
	-- erroring on login.  origClubs throws before it can UnregisterEvent itself, so
	-- on failure we unregister to stop it re-firing (and re-erroring) each broadcast.
	local CT = W:GetModule("ChatText", true)
	if CT then
		if not CT._vtClubsGuarded and type(CT.INITIAL_CLUBS_LOADED) == "function" then
			CT._vtClubsGuarded = true
			local origClubs = CT.INITIAL_CLUBS_LOADED
			CT.INITIAL_CLUBS_LOADED = function(self, ...)
				if not IsEnabled("windToolsFix") then return origClubs(self, ...) end
				local ok = pcall(origClubs, self, ...)
				if not ok then pcall(self.UnregisterEvent, self, "INITIAL_CLUBS_LOADED") end
			end
		end
	else
		done = false
	end

	-- Fix 4: Loss of Control icon shows a pixelated/oversized font instead of a
	-- clean one. Root cause: ElvUI's OWN Blizzard skin (Game/Mainline/Skins/
	-- LossControl.lua) AND WindTools' own skin (Modules/Skins/Blizzard/
	-- LossOfControl.lua) both independently hooksecurefunc LossOfControlFrame:
	-- SetUpDisplay and each apply their OWN font (ElvUI: FontTemplate(nil, 20,
	-- 'OUTLINE'); WindTools: F.SetFontWithDB using its own font DB entry) -
	-- table-method hooksecurefunc runs every registered hook in registration
	-- order, so whichever addon hooked LAST wins the visible font for that call,
	-- and it need not be the "clean" one the user sees everywhere else in the UI.
	-- Rather than chase which one is losing or why, hook in AFTER both and force
	-- ValuTools' own font system (VT:ApplyFontStyle, already used throughout this
	-- addon) on top, so the result no longer depends on either skin's own logic.
	local LOC = LossOfControlFrame
	if LOC and LOC.SetUpDisplay then
		if not LOC._vtFontFixed then
			LOC._vtFontFixed = true
			hooksecurefunc(LOC, "SetUpDisplay", function(frame)
				if not IsEnabled("windToolsFix") then return end
				if not frame then return end
				if frame.AbilityName then VT:ApplyFontStyle(frame.AbilityName, 20) end
				if frame.TimeLeft then
					if frame.TimeLeft.NumberText then VT:ApplyFontStyle(frame.TimeLeft.NumberText, 20) end
					if frame.TimeLeft.SecondsText then VT:ApplyFontStyle(frame.TimeLeft.SecondsText, 20) end
				end
			end)
		end
	else
		done = false
	end

	return done
end

local function SetupWindToolsFix()
	if not IsEnabled("windToolsFix") then return end
	-- WindTools' modules may not exist at our init; try now, then retry after
	-- PLAYER_ENTERING_WORLD (and once more shortly after) until both land.
	if ApplyWindToolsFix() then return end
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:SetScript("OnEvent", function(f)
		if ApplyWindToolsFix() then f:UnregisterEvent("PLAYER_ENTERING_WORLD") end
	end)
	C_Timer.After(3, ApplyWindToolsFix)
end

----------------------------------------------------------------
-- Player Debuffs Allow/Block List: ElvUI's own native filtering doesn't apply it.
-- Traced the entire addon-side chain and every link checks out: the "Use
-- Blocklist"/"Use Allowlist" toggle is on, the correct named filter is selected,
-- and ElvUI_Options' own input handler (Game/Shared/Filters.lua AddOrRemoveSpellID:
-- `value = tonumber(value)`) already stores spell IDs as numeric keys, matching
-- what E:Auras_GetFilter (ElvUI's Containers.lua) requires (`type(spellID) ==
-- 'number'`). With every addon-side condition satisfied, the remaining candidate
-- is Blizzard's native AuraContainer filtering itself (container:
-- SetAuraGroupCandidateFilters, an opaque C widget method - no further Lua to
-- inspect) not honoring excludeSpellIDs/includeSpellIDs correctly in this build.
-- User-confirmed: entries present with enable=true, correct list selected, toggle
-- on, filter still not applied.
--
-- Also confirmed a SEPARATE regression while investigating: the right-click
-- "add aura to filter list" handler (UF:Aura_OnClick, wired up in Elements/
-- Auras.lua's Construct_AuraIcon) is only ever attached to the OLD non-Retail oUF-
-- style aura buttons. E:Auras_CreateButton (Containers.lua, the Retail path) has
-- no RegisterForClicks/OnClick at all - right-clicking an aura to filter it does
-- nothing on Retail. Not the cause of the reported bug (entries were added via
-- the options UI, not right-click) but worth knowing if a future report says
-- right-click does nothing.
--
-- Workaround: enforce the selected list ourselves. Retail AuraContainer buttons
-- expose no spellID/name field (the same limitation the since-removed Stagger
-- filter hit) - button.texture is the only per-button handle available, so match
-- by icon TEXTURE against C_Spell.GetSpellTexture(spellID) for each enabled entry,
-- same technique the Stagger filter used. Two different spells sharing one icon
-- texture would over-filter both together - an accepted tradeoff given the API
-- exposes nothing more specific on this button type.
----------------------------------------------------------------
local filterTextureCache = {}
local filterTextureCacheTime = {}
local FILTER_TEXTURE_CACHE_TTL = 1 -- seconds; bounds how fast a live filter-list edit takes effect

local function GetFilterTextures(filterName)
	if not filterName then return nil end
	local now = GetTime()
	if filterTextureCacheTime[filterName] and (now - filterTextureCacheTime[filterName]) < FILTER_TEXTURE_CACHE_TTL then
		return filterTextureCache[filterName]
	end

	local textures = {}
	local filter = E.global.unitframe.aurafilters and E.global.unitframe.aurafilters[filterName]
	local spells = filter and filter.spells
	if spells then
		for spellID, entry in next, spells do
			if entry.enable and type(spellID) == "number" then
				local ok, tex = pcall(C_Spell.GetSpellTexture, spellID) -- luacheck: ignore 113
				if ok and tex then textures[tex] = true end
			end
		end
	end

	filterTextureCache[filterName] = textures
	filterTextureCacheTime[filterName] = now
	return textures
end

local function GetPlayerDebuffsFrame()
	local player = _G["ElvUF_Player"]
	return player and player.Debuffs
end

local playerDebuffFilterHooked = false
local function HookPlayerDebuffFilterFix()
	if playerDebuffFilterHooked then return end
	playerDebuffFilterHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffsFrame() then return end
		local ok, err = pcall(function()
			if not IsEnabled("playerDebuffFilterFix") then return end
			if not button then return end
			if button.IsForbidden and button:IsForbidden() then return end

			local settings = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units.player and E.db.unitframe.units.player.debuffs
			if not settings or not (settings.useBlocklist or settings.useAllowlist) then return end

			local tex = button.texture and button.texture.GetTexture and button.texture:GetTexture()
			if not tex or issecretvalue(tex) then
				-- TEMP DIAGNOSTIC: confirm whether texture reads are actually usable here.
				-- Remove once root-caused.
				print("|cff00ccffVT FilterDebug:|r bailing early, tex=" .. tostring(tex) .. " secret=" .. tostring(tex and issecretvalue(tex)))
				return
			end

			if settings.useBlocklist then
				local blockTex = GetFilterTextures(settings.blockList or "Blacklist")
				local n = 0
				for _ in pairs(blockTex or {}) do
					n = n + 1
				end
				-- TEMP DIAGNOSTIC: verify the block list actually resolved textures, and
				-- whether this button's texture matches one of them. Remove once root-caused.
				print("|cff00ccffVT FilterDebug:|r tex=" .. tostring(tex) .. " blockListEntries=" .. n .. " match=" .. tostring(blockTex and blockTex[tex]))
				if blockTex and blockTex[tex] then
					pcall(button.Hide, button)
					print("|cff00ccffVT FilterDebug:|r Hide() called, IsShown now=" .. tostring(select(2, pcall(button.IsShown, button))))
					return
				end
			end

			if settings.useAllowlist then
				local allowTex = GetFilterTextures(settings.allowList or "Whitelist")
				if allowTex and next(allowTex) and not allowTex[tex] then pcall(button.Hide, button) end
			end
		end)
		if not ok then E:Print("|cffff0000VT AddonTweaks (debuff filter):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Player Debuffs: force a single aura group (no player/others split).
-- UF:GroupFilters (Elements/Auras.lua) splits a Debuffs container into TWO
-- groups - group.player (debuffs the PLAYER applied) and group.others (everyone
-- else's, only built when filters.allowOthers is on) - whenever ANY priority
-- filter (Dispellable / Important / Big Defensive / Crowd Control / Raid In
-- Combat / External Defensive / Cancelable / Raid) is enabled for either list.
-- User confirmed this on their own profile: "others" has nothing checked, but
-- "player" has some (desaturated) priority filters checked - enough to prevent
-- ElvUI's own frame.noFilter auto-collapse (Elements/Auras.lua ~418:
-- `frame.noFilter = db and not (shared or isRaidPlayerDispellable or ...)`).
--
-- The boundary BETWEEN group.player and group.others uses container.groupSpacing,
-- which does NOT produce a consistent gap at that boundary regardless of value -
-- tried matching it to elementSpacing, then 0, neither fixed a reported "gap
-- appears once there are 3+ debuffs, and its position shifts between icons
-- depending on which debuffs are active" symptom (exactly the signature of a
-- group-boundary landing at different visual positions depending on how many
-- debuffs fall in each group). Whatever Blizzard's native flow-layout does at a
-- group transition isn't controlled by groupSpacing alone, so tuning that value
-- further is a dead end - the only reliable fix is to not have two groups.
--
-- ElvUI already has single-group mode (frame.noFilter = true collapses to
-- `group.player = filter..(filters.allowOthers and '' or '|PLAYER')`), but
-- noFilter is recomputed from the live toggle states on every Configure_Auras
-- call, so we can't just set it once and have it stick. Hook AFTER GroupFilters
-- runs instead and forcibly collapse container.filters back to one entry
-- ourselves, scoped to the player Debuffs container only (does not touch
-- nameplates or any other frame's auras) - same outcome as noFilter=true with
-- allowOthers on (shows everything, both player- and other-sourced debuffs,
-- with no priority sub-grouping), just asserted unconditionally instead of
-- depending on the toggle states.
----------------------------------------------------------------
local groupFiltersHooked = false
local function HookForceSingleDebuffGroup()
	if groupFiltersHooked then return end
	if not (UF and UF.GroupFilters) then return end
	groupFiltersHooked = true

	hooksecurefunc(UF, "GroupFilters", function(_, frame, filter)
		if frame ~= GetPlayerDebuffsFrame() then return end
		local ok, err = pcall(function()
			if not IsEnabled("playerDebuffFilterFix") then return end
			if not frame.filters then return end
			wipe(frame.filters)
			frame.filters.player = filter
		end)
		if not ok then E:Print("|cffff0000VT AddonTweaks (debuff grouping):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		SetupImmersionFix()
		SetupWaypointUIFix()
		SetupTrueStatValuesFix()
		SetupWindToolsFix()
		HookPlayerDebuffFilterFix()
		HookForceSingleDebuffGroup()
	end,

	options = function(args)
		args.addonTweaks = {
			order = 15,
			type = "group",
			name = "Addon Tweaks",
			args = {
				header = { order = 0, type = "header", name = "Addon Tweaks" },
				desc = {
					order = 1,
					type = "description",
					name = "Fixes for specific third-party addons. Each fix is a no-op if the target addon is not loaded.\n",
				},

				-- ── Immersion ──────────────────────────────────────────
				immersionHeader = { order = 10, type = "header", name = "Immersion" },
				immersionDesc = {
					order = 11,
					type = "description",
					name = "Fixes occasional stuck gossip dialogs where NPC dialogue options don't appear "
						.. "and a /reload is needed to recover. If ImmersionFrame hasn't opened within "
						.. "0.4 seconds of GOSSIP_SHOW, the handler is re-invoked to unstick the "
						.. "animation state.\n",
				},
				immersionFix = {
					order = 12,
					type = "toggle",
					name = "Fix Stuck Gossip Dialog",
					get = function() return E.db.ValuTools.addonTweaks.immersionFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.immersionFix = v end,
				},

				-- ── WaypointUI ─────────────────────────────────────────
				waypointUIHeader = { order = 20, type = "header", name = "WaypointUI" },
				waypointUIDesc = {
					order = 21,
					type = "description",
					name = "Fixes WaypointUI map pins closing GameTooltip when they don't own it. "
						.. "Without this fix, leaving a WaypointUI pin hides any tooltip another "
						.. "frame (quest pin, NPC, etc.) had just opened.\n",
				},
				waypointUITooltipFix = {
					order = 22,
					type = "toggle",
					name = "Fix Tooltip Blocking",
					get = function() return E.db.ValuTools.addonTweaks.waypointUITooltipFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.waypointUITooltipFix = v
						if v then PatchAllWUITooltips() end
					end,
				},

				-- ── TrueStatValues ─────────────────────────────────────
				trueStatValuesHeader = { order = 30, type = "header", name = "TrueStatValues" },
				trueStatValuesDesc = {
					order = 31,
					type = "description",
					name = "Fixes WoW 12.x compatibility bugs in TrueStatValues:\n"
						.. "  \u{2022} Color-code prefixes break the stat-label position check — TSV silently shows nothing.\n"
						.. "  \u{2022} Secret item links / frame levels throw — the tooltip callback is pcall-wrapped so the\n"
						.. "     True/Lost Rating lines still show (progress bar skipped only when the frame level is secret).\n",
				},
				trueStatValuesFix = {
					order = 32,
					type = "toggle",
					name = "Fix TrueStatValues Tooltips",
					get = function() return E.db.ValuTools.addonTweaks.trueStatValuesFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.trueStatValuesFix = v
						if v then ApplyTrueStatValuesFix() end
					end,
				},

				-- ── WindTools ──────────────────────────────────────────
				windToolsHeader = { order = 40, type = "header", name = "WindTools" },
				windToolsDesc = {
					order = 41,
					type = "description",
					name = "Fixes WoW 12.x compatibility bugs in ElvUI_WindTools:\n"
						.. "  \u{2022} Keystone tooltip throws on inspected units whose realm is a secret string "
						.. "(GetUnitName) — the keystone line is skipped for that unit instead of erroring.\n"
						.. "  \u{2022} Dragging the protected PlayerSpellsFrame triggers ADDON_ACTION_BLOCKED — "
						.. "WindTools no longer tries to move protected frames.\n"
						.. "  \u{2022} Chat guild class-colours throw on login (C_Club member IDs are a secret table) — "
						.. "the cache is skipped instead of erroring.\n"
						.. "  \u{2022} Loss of Control icon shows a pixelated font — ElvUI's and WindTools' own skins "
						.. "both fight over it; ValuTools' own font is now forced on top.\n",
				},
				windToolsFix = {
					order = 42,
					type = "toggle",
					name = "Fix WindTools",
					get = function() return E.db.ValuTools.addonTweaks.windToolsFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.windToolsFix = v
						if v then ApplyWindToolsFix() end
					end,
				},

				-- ── Player Debuffs Filter ──────────────────────────────
				playerDebuffFilterHeader = { order = 50, type = "header", name = "Player Debuffs Filtering" },
				playerDebuffFilterDesc = {
					order = 51,
					type = "description",
					name = "Two fixes for ElvUI's player-frame Debuffs filtering on Retail:\n"
						.. "  \u{2022} Allowlist/Blocklist doesn't apply — the list is populated correctly and the "
						.. "toggle is on, but Blizzard's native filtering doesn't honor it. Enforced ourselves by "
						.. "matching aura icon texture against each enabled spell in the list (Retail aura buttons "
						.. "don't expose a spell ID directly, so texture is the only handle available — two "
						.. "different spells sharing one icon would be filtered together).\n"
						.. '  \u{2022} A visible "player debuffs" vs "other sources\'" split (with any priority '
						.. "filter enabled for either) makes the boundary between them use an inconsistent gap that "
						.. "doesn't respond to any spacing setting. Forces player Debuffs into a single unified "
						.. "group — both your own and others' debuffs still show, just without the split.\n",
				},
				playerDebuffFilterFix = {
					order = 52,
					type = "toggle",
					name = "Fix Debuffs Filtering",
					get = function() return E.db.ValuTools.addonTweaks.playerDebuffFilterFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.playerDebuffFilterFix = v end,
				},
			},
		}
	end,
})
