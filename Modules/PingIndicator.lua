local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/L 211/V 211/G
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Purpose: show a small, ValuTools-configurable icon on party/raid/target/
-- focus/pet frames while a Blizzard ping is actively pinned to that unit -
-- e.g. someone alt-clicks a raid member to call "Attack" on them, and you see
-- an icon on their frame instead of nothing (ElvUI's own custom unit frames
-- were never wired into Blizzard's native Ping UI at all - see below).
--
-- ROOT FINDING (2026-09-16, confirmed via Blizzard's real source, `gh api`
-- against Gethe/wow-ui-source, not guessed): Blizzard's ping system only shows
-- its own native marker on a unit's frame if that frame is a registered
-- "ping-receiver" - a secure attribute plus a small PingableTypeMixin
-- (GetIsPingable/GetAllowRadialWheel/GetTargetInfo), applied via
-- PingableUnitFrameTemplate in Blizzard's own CompactUnitFrame.xml/
-- TargetFrame.xml/PetFrame.xml/PartyFrameTemplates.xml. ElvUI's own unit
-- frames are plain CreateFrame()/oUF objects, never built from those XML
-- templates, so they never get this attribute or mixin - pinging a raid
-- member while using ElvUI's frames does nothing visible on their frame at
-- all, confirmed by the complete absence of any "ping"/"Pingable" reference
-- anywhere in ElvUI's own installed source.
--
-- FIX: replicate PingableUnitFrameTemplate's own two ingredients directly on
-- ElvUI's frames in Lua (nothing here is XML-only) - see ApplyPingReceiver()
-- below - then hook Blizzard's own PingManager:OnPingPinFrameAdded/
-- OnPingPinFrameRemoved (Blizzard_PingUI/Blizzard_PingManager.lua) to show/
-- hide OUR OWN texture instead of (or alongside) Blizzard's native marker,
-- sized/anchored the same way ElvUI's own Combat Icon element works
-- (Elements/CombatIndicator.lua: anchored to frame.Health, one size slider,
-- one anchor-point select) - the user's own explicit ask, "same config as
-- combat icon."
--
-- NOT YET LIVE-CONFIRMED. This is the first time anything in this addon has
-- touched Blizzard's Ping subsystem - static source-reading strongly supports
-- this design (PingableType_UnitFrameMixin is a tiny, freely-composable Lua
-- mixin with zero XML-only requirements, and hooksecurefunc on a plain table
-- method like OnPingPinFrameAdded is the same safe category as every other
-- ElvUI-table hook already used throughout this addon), but the secure
-- "ping-receiver" attribute write and the actual pin-frame-added callback
-- firing correctly for an ElvUI-built frame have not been tested live. Watch
-- for any "VT PingIndicator:" error the first time this is actually used.
----------------------------------------------------------------
P.ValuTools.pingIndicator = {
	enable = true,
	size = 20,
	anchorPoint = "TOPRIGHT",
	xOffset = 0,
	yOffset = 0,
	units = {
		party = true,
		raid = true,
		target = true,
		focus = true,
		pet = false,
		player = true,
	},
	debugPins = false, -- /vtping debug - see ReportPingPin below
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
-- Module-local tables keyed by frame, not fields written onto the Blizzard/
-- oUF frame itself - matches this file's own established "BAD: writing
-- fields to Blizzard/oUF frames, GOOD: module-local table keyed by frame"
-- pitfall note (frame.vtPingIcon below is the one exception: a plain Texture
-- WE created and own, the same pattern ElvUI's own CombatIndicator.lua uses
-- for frame.CombatIndicator).
local trackedFrames = setmetatable({}, { __mode = "k" }) -- [frame] = true once set up

local DEFAULT_ICON = "Interface\\Icons\\Ability_Hunter_MarkedForDeath"

local function GetDB() return E.db.ValuTools and E.db.ValuTools.pingIndicator end

local UNIT_GROUP_PATTERNS = {
	{ "party", "^party%d+$" },
	{ "party", "^partypet%d+$" },
	{ "raid", "^raid%d+$" },
	{ "raid", "^raidpet%d+$" },
	{ "target", "^target$" },
	{ "focus", "^focus$" },
	{ "pet", "^pet$" },
	{ "player", "^player$" },
}

local function GetUnitGroup(unit)
	if not unit then return nil end
	for _, entry in ipairs(UNIT_GROUP_PATTERNS) do
		if unit:match(entry[2]) then return entry[1] end
	end
	return nil
end

local function IsGroupEnabled(group)
	local db = GetDB()
	return db and db.enable and db.units and db.units[group]
end

----------------------------------------------------------------
-- Ping-receiver setup (Lua-only equivalent of Blizzard's own
-- PingableUnitFrameTemplate + PingableType_UnitFrameMixin)
----------------------------------------------------------------
-- Party/raid frames are children of a SecureGroupHeader - changing an
-- attribute on them in combat is the same protected-write risk this file's
-- own HealerLayout module already defers to PLAYER_REGEN_ENABLED for.
-- Target/focus/pet frames aren't header children and are always safe, but
-- routing everything through the same deferred queue is simpler than two
-- separate paths and costs nothing when already out of combat (the common
-- case - frames are normally (re)configured at login/zone-in, not mid-fight).
local pendingReceivers = {}
local deferFrame = CreateFrame("Frame")
deferFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
deferFrame:SetScript("OnEvent", function()
	for frame in pairs(pendingReceivers) do
		pendingReceivers[frame] = nil
		pcall(frame.SetAttribute, frame, "ping-receiver", true)
	end
end)

local function GetTargetInfo(frame) return { guid = UnitGUID(frame.__unit) } end

-- Blizzard's OWN PingableType_PlayerUnitFrameMixin (PingableType.lua) treats a
-- ping on your OWN player frame as a "resource" ping (isPlayerResource=true,
-- e.g. "my cooldown is up") rather than a normal attack/assist/warning target -
-- pinging yourself as a combat target doesn't make sense, and Blizzard's own
-- ping-send validation may reject/no-op a plain unit ping whose guid equals the
-- sender's own GUID. That mixin also branches on whether the mouse is over
-- Blizzard's OWN PlayerFrame.PlayerFrameContainer.PlayerPortrait - a child
-- structure ElvUI's own player frame doesn't have, so simplified here to
-- always treat a player-frame ping as a resource ping (the more common/sane
-- case) rather than trying to replicate that exact hover distinction.
local function GetTargetInfo_Player() return { guid = UnitGUID("player"), isPlayerResource = true } end

local function ApplyPingReceiver(frame)
	if frame.vtPingReceiverApplied then return end
	frame.vtPingReceiverApplied = true

	local isPlayer = frame.__unit == "player"

	-- Plain Lua methods - PingableTypeMixin itself is nothing more than these
	-- three, confirmed via Blizzard's own PingableType.lua.
	frame.GetIsPingable = frame.GetIsPingable or function() return true end
	frame.GetAllowRadialWheel = frame.GetAllowRadialWheel or function() return not isPlayer end
	frame.GetTargetInfo = frame.GetTargetInfo or (isPlayer and GetTargetInfo_Player or GetTargetInfo)

	if InCombatLockdown() then
		pendingReceivers[frame] = true
	else
		pcall(frame.SetAttribute, frame, "ping-receiver", true)
	end
end

----------------------------------------------------------------
-- Icon element (mirrors ElvUI's own Combat Icon element construction -
-- Elements/CombatIndicator.lua - so it layers/anchors consistently with it)
----------------------------------------------------------------
local function ConstructPingIcon(frame)
	if frame.vtPingIcon then return frame.vtPingIcon end
	local icon = frame.RaisedElementParent.TextureParent:CreateTexture(nil, "OVERLAY")
	icon:SetTexture(DEFAULT_ICON)
	icon:Hide()
	frame.vtPingIcon = icon
	return icon
end

local function ConfigurePingIcon(frame)
	local icon = frame.vtPingIcon
	if not icon or not frame.Health then return end
	local db = GetDB()
	if not db then return end

	icon:ClearAllPoints()
	icon:Point("CENTER", frame.Health, db.anchorPoint or "TOPRIGHT", db.xOffset or 0, db.yOffset or 0)
	icon:SetSize(db.size or 20, db.size or 20)
end

local function SetupFrame(frame)
	if trackedFrames[frame] then
		ConfigurePingIcon(frame)
		return
	end
	local group = GetUnitGroup(frame.__unit)
	if not group then return end

	ConstructPingIcon(frame)
	ConfigurePingIcon(frame)
	ApplyPingReceiver(frame)
	trackedFrames[frame] = true
end

----------------------------------------------------------------
-- Hook Blizzard's PingManager - show/hide our icon while a pin is actually
-- attached to one of our tracked frames. Retried like this addon's other
-- lazy-global hooks (ChallengeModeCompleteBanner_OnChallengeModeCompleted,
-- WindTools' modules) in case Blizzard_PingUI isn't loaded yet at our own
-- init() time.
----------------------------------------------------------------
local pingManagerHooked = false

-- Diagnostic (added 2026-09-17, first real-world report: "pinged myself while
-- targeting myself, no icon on target"): gated behind its OWN db.debugPins
-- toggle (/vtping), not the general VT:DebugPrint/debugMode flag - this file's
-- own established lesson (CastColors/AddonTweaks history) is that gating a
-- diagnostic behind the general debug flag makes it invisible to a user who
-- never turned that on, but printing unconditionally forever would spam chat
-- every time anyone in a raid pings anyone. Prints on EVERY OnPingPinFrameAdded
-- call while armed, matched or not, so the next real ping shows whether
-- Blizzard's own callback fires at all, what frame it names, and whether that
-- frame is one we track - real data instead of guessing a second time. Remove
-- once this is confirmed working live (see this file's own "Debug Slash
-- Commands" convention elsewhere in the addon).
local function ReportPingPin(frame, uiTextureKit)
	local name = (frame and frame.GetName and frame:GetName()) or tostring(frame)
	local unit = frame and frame.__unit
	E:Print(
		string.format(
			"|cff33ff99VT PingIndicator:|r pin added on %s (unit=%s, kit=%s, tracked=%s)",
			name,
			tostring(unit),
			tostring(uiTextureKit),
			tostring(trackedFrames[frame] ~= nil)
		)
	)
end

local function ShowPingIcon(frame, uiTextureKit)
	if not IsGroupEnabled(GetUnitGroup(frame.__unit)) then return end
	local icon = frame.vtPingIcon
	if not icon then return end

	if uiTextureKit then
		local ok = pcall(icon.SetAtlas, icon, ("Ping_Marker_Icon_%s"):format(uiTextureKit), true)
		if not ok then pcall(icon.SetTexture, icon, DEFAULT_ICON) end
	end
	icon:Show()
end

local function HidePingIcon(frame)
	local icon = frame.vtPingIcon
	if icon then icon:Hide() end
end

local function TryHookPingManager()
	if pingManagerHooked then return true end
	local mgr = _G.PingManager
	if not mgr or type(mgr.OnPingPinFrameAdded) ~= "function" or type(mgr.OnPingPinFrameRemoved) ~= "function" then return false end
	pingManagerHooked = true

	-- NOTE the leading `_` - hooksecurefunc on a colon-method (self:OnPingPinFrameAdded(...))
	-- passes `self` (the PingManager table) as the callback's first argument, the
	-- same gotcha this file's own AddonTweaks auraRestrictionFix hook already hit once.
	hooksecurefunc(mgr, "OnPingPinFrameAdded", function(_, frame, uiTextureKit)
		if GetDB() and GetDB().debugPins then pcall(ReportPingPin, frame, uiTextureKit) end
		if not trackedFrames[frame] then return end
		local ok, err = pcall(ShowPingIcon, frame, uiTextureKit)
		if not ok then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(err)) end
	end)

	hooksecurefunc(mgr, "OnPingPinFrameRemoved", function(_, frame)
		if not trackedFrames[frame] then return end
		local ok, err = pcall(HidePingIcon, frame)
		if not ok then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(err)) end
	end)

	return true
end

----------------------------------------------------------------
-- Update (refresh styling on every tracked frame, called on option changes)
----------------------------------------------------------------
local function RefreshAll()
	for frame in pairs(trackedFrames) do
		ConfigurePingIcon(frame)
	end
end

----------------------------------------------------------------
-- Register with ValuTools
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		TryHookPingManager()

		hooksecurefunc(UF, "Configure_HealthBar", function(_, frame)
			local ok, err = pcall(SetupFrame, frame)
			if not ok then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(err)) end
		end)

		local retryFrame = CreateFrame("Frame")
		retryFrame:RegisterEvent("ADDON_LOADED")
		retryFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		retryFrame:SetScript("OnEvent", function(self, event, addonName)
			if event == "ADDON_LOADED" and addonName ~= "Blizzard_PingUI" then return end
			if TryHookPingManager() then
				self:UnregisterEvent("ADDON_LOADED")
				self:UnregisterEvent("PLAYER_ENTERING_WORLD")
			end
		end)
	end,

	update = function()
		TryHookPingManager()
		RefreshAll()
	end,

	options = function(args)
		local function isDisabled()
			local db = GetDB()
			return not (db and db.enable)
		end

		local function unitToggle(key, label, order)
			return VT:OptToggle(label, nil, order, function()
				local db = GetDB()
				return db and db.units and db.units[key]
			end, function(_, v)
				local db = GetDB()
				if db and db.units then db.units[key] = v end
			end, { disabled = isDisabled })
		end

		args.pingIndicator = {
			order = 140,
			type = "group",
			name = VT:TabIcon("Ping Icon", DEFAULT_ICON),
			args = {
				header = VT:OptHeader("Ping Icon", 0),
				desc = VT:OptDesc(
					"Shows a small icon on a unit frame while someone's ping is actively pinned to that "
						.. "unit (ElvUI's own frames aren't wired into Blizzard's native Ping UI at all, so "
						.. "without this you'd see nothing when a raid member gets pinged). Also makes these "
						.. "frames valid ping targets themselves, so you can ping someone by clicking their "
						.. "frame directly.\n",
					1
				),
				enable = VT:OptToggle("Enable", nil, 2, function()
					local db = GetDB()
					return db and db.enable
				end, function(_, v)
					E.db.ValuTools.pingIndicator.enable = v
					RefreshAll()
				end),
				size = VT:OptSlider("Size", nil, 3, 8, 40, 1, function()
					local db = GetDB()
					return db and db.size
				end, function(_, v)
					E.db.ValuTools.pingIndicator.size = v
					RefreshAll()
				end, { disabled = isDisabled }),
				anchorPoint = VT:OptSelect("Anchor Point", "Which corner of the health bar the icon is pinned to.", 4, {
					TOPLEFT = "Top Left",
					TOP = "Top",
					TOPRIGHT = "Top Right",
					LEFT = "Left",
					CENTER = "Center",
					RIGHT = "Right",
					BOTTOMLEFT = "Bottom Left",
					BOTTOM = "Bottom",
					BOTTOMRIGHT = "Bottom Right",
				}, function()
					local db = GetDB()
					return db and db.anchorPoint
				end, function(_, v)
					E.db.ValuTools.pingIndicator.anchorPoint = v
					RefreshAll()
				end, { disabled = isDisabled }),
				xOffset = VT:OptSlider("X Offset", nil, 5, -30, 30, 1, function()
					local db = GetDB()
					return db and db.xOffset
				end, function(_, v)
					E.db.ValuTools.pingIndicator.xOffset = v
					RefreshAll()
				end, { disabled = isDisabled }),
				yOffset = VT:OptSlider("Y Offset", nil, 6, -30, 30, 1, function()
					local db = GetDB()
					return db and db.yOffset
				end, function(_, v)
					E.db.ValuTools.pingIndicator.yOffset = v
					RefreshAll()
				end, { disabled = isDisabled }),
				unitsHeader = VT:OptHeader("Frames", 10),
				unitsDesc = VT:OptDesc("Which unit frames get the icon.\n", 11),
				party = unitToggle("party", "Party", 12),
				raid = unitToggle("raid", "Raid", 13),
				target = unitToggle("target", "Target", 14),
				focus = unitToggle("focus", "Focus", 15),
				pet = unitToggle("pet", "Pet", 16),
				player = unitToggle("player", "Player", 17),
			},
		}
	end,
})

----------------------------------------------------------------
-- Debug slash command
----------------------------------------------------------------
SLASH_VTPING1 = "/vtping"
SlashCmdList["VTPING"] = function(msg)
	local db = GetDB()
	if not db then
		print("|cff52dccd[VT PingIndicator]|r Ping Icon isn't enabled - nothing to toggle.")
		return
	end

	if msg == "debug" then
		db.debugPins = not db.debugPins
		print("|cff52dccd[VT PingIndicator]|r Pin debug trace: " .. (db.debugPins and "ON" or "OFF") .. " - watch chat next time a ping lands.")
		return
	end

	print("=== VT PingIndicator Debug ===")
	print("  enable:", db.enable)
	print("  PingManager hooked:", pingManagerHooked)
	local count, list = 0, {}
	for frame in pairs(trackedFrames) do
		count = count + 1
		list[#list + 1] = string.format("%s(%s)", frame.__unit or "?", (frame.GetName and frame:GetName()) or "unnamed")
	end
	print("  tracked frames:", count, "-", table.concat(list, ", "))
	print("  Run '/vtping debug' then ping something to trace every pin add live.")
end
