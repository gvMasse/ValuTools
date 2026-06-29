local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.addonTweaks = {
	immersionFix         = true,
	waypointUITooltipFix = true,
	trueStatValuesFix    = true,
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
local gossipActive   = false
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
			gossipActive   = true
			savedGossipKit = kit
			C_Timer.After(0.4, ImmersionRescue)
		else
			gossipActive   = false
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
		if not IsEnabled("waypointUITooltipFix") then origHide(self); return end
		local ok, owner = pcall(GameTooltip.GetOwner, GameTooltip)
		if ok and owner == self then origHide(self) end
	end
end

local function ScanContainerForWUIFrames(container)
	if not container then return end
	for _, child in ipairs({container:GetChildren()}) do
		-- WUI pin frames have HideTooltip + ShowTooltip + priorityHitbox
		if child.HideTooltip and child.ShowTooltip and child.priorityHitbox then
			PatchWUIFrame(child)
		end
	end
end

local function PatchAllWUITooltips()
	if not IsEnabled("waypointUITooltipFix") then return end
	for _, name in ipairs(WUI_MAIN_FRAMES) do
		PatchWUIFrame(_G[name])
	end
	-- Stored map-pin frames live inside WorldMapFrame's scroll container
	if WorldMapFrame and WorldMapFrame.ScrollContainer then
		ScanContainerForWUIFrames(WorldMapFrame.ScrollContainer)
	end
	-- Minimap pins are parented under Minimap
	ScanContainerForWUIFrames(Minimap)
end

local function SetupWaypointUIFix()
	if not C_AddOns.IsAddOnLoaded("WaypointUI") then return end
	-- WaypointUI creates pin frames in a Preload.AddonReady callback.
	-- Delay past PLAYER_ENTERING_WORLD so that callback has fired.
	local wuiEv = CreateFrame("Frame")
	wuiEv:RegisterEvent("PLAYER_ENTERING_WORLD")
	wuiEv:SetScript("OnEvent", function()
		C_Timer.After(3, PatchAllWUITooltips)
	end)
	C_Timer.After(5, PatchAllWUITooltips)  -- fallback for first login
end

----------------------------------------------------------------
-- TrueStatValues: three 12.x tooltip fixes.
--   1. GetFrameLevel() can return a secret value; TSV does arithmetic on it
--      and throws. Override it on GameTooltip to pcall + fall back to a constant.
--   2. A leading color escape (10 bytes) pushes the stat-label match past the
--      hard-coded position<=11 guard, so no stats show. Strip escapes, drop guard.
--   3. tooltip:GetItem() can return a secret link; string.find on it throws.
--      Wrap OnTooltip in pcall.
----------------------------------------------------------------
local function ApplyTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	if not C_AddOns.IsAddOnLoaded("TrueStatValues") then return end

	-- Bug 1: patch GameTooltip.GetFrameLevel to never return a secret value.
	-- Setting a method directly on a Frame userdata creates a per-instance
	-- override; other frames and other callers are unaffected.
	if GameTooltip and not GameTooltip._vtTSVFrameLevelFixed then
		local origGetFL = GameTooltip.GetFrameLevel
		if origGetFL then
			GameTooltip._vtTSVFrameLevelFixed = true
			GameTooltip.GetFrameLevel = function(self)
				local ok, lvl = pcall(origGetFL, self)
				if ok and lvl ~= nil and not issecretvalue(lvl) then return lvl end
				return 5
			end
		end
	end

	-- Bugs 2+3: patch the tsv AceAddon object methods.
	local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
	local tsv = AceAddon and AceAddon:GetAddon("TrueStatValues", true)
	if not tsv then return end

	-- Bug 2: strip color escapes before searching so the label still matches,
	-- and remove the fragile s<=11 position guard.
	if tsv.HandleLabel and not tsv._vtHandleLabelFixed then
		tsv._vtHandleLabelFixed = true
		tsv.HandleLabel = function(self, label, tooltip, statId, text)
			if not label then return end
			label = label:gsub("%-", "%%-")
			-- Strip |cXXXXXXXX color and |r escapes so a leading color tag
			-- doesn't push the match position past 11.
			local stripped = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			if stripped:find(label) then
				self:AddTrueStatValuesTooltip(tooltip, statId)
			end
		end
	end

	-- Bug 3: wrap OnTooltip in pcall to suppress secret-link errors in the
	-- item tooltip path without affecting the stat tooltip path's output.
	if tsv.OnTooltip and not tsv._vtOnTooltipFixed then
		tsv._vtOnTooltipFixed = true
		local orig = tsv.OnTooltip
		tsv.OnTooltip = function(self, ev, tooltip, ...)
			pcall(orig, self, ev, tooltip, ...)
		end
	end
end

local function SetupTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	-- Bug 1 can be applied immediately (patches GameTooltip, no TSV dependency).
	-- Bugs 2+3 need TSV's AceAddon object, which exists after PLAYER_ENTERING_WORLD.
	ApplyTrueStatValuesFix()  -- catches the case where TSV is already loaded at init time

	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:SetScript("OnEvent", function()
		ef:UnregisterEvent("PLAYER_ENTERING_WORLD")
		ApplyTrueStatValuesFix()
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
	end,

	options = function(args)
		args.addonTweaks = {
			order = 15,
			type  = "group",
			name  = "Addon Tweaks",
			args  = {
				header = { order = 0, type = "header", name = "Addon Tweaks" },
				desc = {
					order = 1,
					type  = "description",
					name  = "Fixes for specific third-party addons. Each fix is a no-op if the target addon is not loaded.\n",
				},

				-- ── Immersion ──────────────────────────────────────────
				immersionHeader = { order = 10, type = "header", name = "Immersion" },
				immersionDesc = {
					order = 11,
					type  = "description",
					name  = "Fixes occasional stuck gossip dialogs where NPC dialogue options don't appear "
					     .. "and a /reload is needed to recover. If ImmersionFrame hasn't opened within "
					     .. "0.4 seconds of GOSSIP_SHOW, the handler is re-invoked to unstick the "
					     .. "animation state.\n",
				},
				immersionFix = {
					order = 12,
					type  = "toggle",
					name  = "Fix Stuck Gossip Dialog",
					get   = function() return E.db.ValuTools.addonTweaks.immersionFix end,
					set   = function(_, v) E.db.ValuTools.addonTweaks.immersionFix = v end,
				},

				-- ── WaypointUI ─────────────────────────────────────────
				waypointUIHeader = { order = 20, type = "header", name = "WaypointUI" },
				waypointUIDesc = {
					order = 21,
					type  = "description",
					name  = "Fixes WaypointUI map pins closing GameTooltip when they don't own it. "
					     .. "Without this fix, leaving a WaypointUI pin hides any tooltip another "
					     .. "frame (quest pin, NPC, etc.) had just opened.\n",
				},
				waypointUITooltipFix = {
					order = 22,
					type  = "toggle",
					name  = "Fix Tooltip Blocking",
					get   = function() return E.db.ValuTools.addonTweaks.waypointUITooltipFix end,
					set   = function(_, v)
						E.db.ValuTools.addonTweaks.waypointUITooltipFix = v
						if v then PatchAllWUITooltips() end
					end,
				},

				-- ── TrueStatValues ─────────────────────────────────────
				trueStatValuesHeader = { order = 30, type = "header", name = "TrueStatValues" },
				trueStatValuesDesc = {
					order = 31,
					type  = "description",
					name  = "Fixes three WoW 12.x compatibility bugs in TrueStatValues:\n"
					     .. "  \u{2022} GetFrameLevel() arithmetic throws on secret frame levels — progress bar fails to render.\n"
					     .. "  \u{2022} Color-code prefixes break the stat-label position check — TSV silently shows nothing.\n"
					     .. "  \u{2022} tooltip:GetItem() can return a secret link — string.find on it throws for item tooltips.\n",
				},
				trueStatValuesFix = {
					order = 32,
					type  = "toggle",
					name  = "Fix TrueStatValues Tooltips",
					get   = function() return E.db.ValuTools.addonTweaks.trueStatValuesFix end,
					set   = function(_, v)
						E.db.ValuTools.addonTweaks.trueStatValuesFix = v
						if v then ApplyTrueStatValuesFix() end
					end,
				},
			},
		}
	end,
})
