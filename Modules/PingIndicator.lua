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
-- REWRITTEN (2026-09-17, first live report: "pings not showing, debug not
-- printing anything related to pings"): the ENTIRE detection mechanism below
-- this comment used to be a hooksecurefunc on PingManager:OnPingPinFrameAdded
-- - that never fired for ANY frame, ours or Blizzard's own party/raid frames,
-- which is exactly why /vtdebug printed nothing at all: the hook itself was
-- never being reached, not a matching problem downstream of it.
--
-- ROOT CAUSE (confirmed via Blizzard's real, current source, `gh api` against
-- Gethe/wow-ui-source, not guessed): PingManager:OnPingPinFrameAdded drives
-- PingPinFrameMixin - the big animated "flying pin" overlay used for world-
-- point pings and the target frame's own separate contextual marker. It is
-- NOT what shows the small, persistent ping icon on party/raid/target frames
-- - that is a completely different system, UnitPingIconFrameMixin
-- (Blizzard_PingUI/Blizzard_PingUI.lua), and Blizzard's own unit frames wire
-- it up like this (confirmed via Blizzard_UnitFrame/Shared/
-- CompactUnitFrame.lua and Blizzard_UnitFrame/Mainline/TargetFrame.lua):
--   frame.pingIconFrame:SetGUIDMatch(function(guid)
--       return frame.unit and guid == UnitGUID(frame.unit)
--   end)
-- UnitPingIconFrameMixin:OnLoad just does
-- self:RegisterEvent("UNIT_PING_PIN_ADDED")/("UNIT_PING_PIN_REMOVED") - two
-- plain WoW events whose payload is (guid[, uiTextureKit]) and (guid), with
-- NO frame/region argument at all, and Blizzard's own OnEvent does a bare
-- `guid == UnitGUID(unit)` comparison with no issecretvalue guard anywhere -
-- confirming the guid is not secret. This is a MUCH simpler mechanism than
-- the old hook: no dependency on PingManager or Blizzard_PingUI's own pin-
-- frame allocation, no per-frame registration needed at all, just two global
-- events matched against every tracked frame's own UnitGUID(frame.__unit).
--
-- The "ping-receiver" attribute + GetIsPingable/GetAllowRadialWheel/
-- GetTargetInfo setup below (ApplyPingReceiver) is UNCHANGED and still
-- correct - that's the SEND side (letting you click one of these frames to
-- ping it), a completely separate system from the receive/display side this
-- rewrite fixes, confirmed via the same source read (GetTargetPingReceiver
-- hit-testing in Blizzard_PingManager.lua never touches UnitPingIconFrameMixin
-- or vice versa).
--
-- NOT YET LIVE-CONFIRMED. Watch for any "VT PingIndicator:" error, and if the
-- icon still doesn't show, `/vtdebug` should now at minimum print an
-- "UNIT_PING_PIN_ADDED guid=... matched=0" line proving the event itself
-- fires - if even THAT never prints, the event names or payload shape have
-- changed since this was verified and need re-checking against real source,
-- not guessed further.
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
-- Icon element (anchored/sized the same way ElvUI's own Combat Icon element
-- is - Elements/CombatIndicator.lua - but STYLED to match this addon's OWN
-- other spell-icon indicators instead of ElvUI's borderless Combat Icon.
--
-- REWORKED (2026-09-17, user feedback: "icon for ping module is also not
-- good, should be the same type of icon as the rest just a different one"):
-- the original version was a bare, uncropped Texture straight off
-- DEFAULT_ICON - a raw Blizzard spell icon still carries its own square
-- beveled border baked into the image, which reads as visually inconsistent
-- next to every other icon this addon draws. Every other spell-icon
-- indicator in this addon (BuffReminders.lua's SkinIcon - the Bloodlust
-- availability icon, the Battle Res icon, every reminder icon) crops with
-- E.TexCoords and adds a plain 1px black border on all four sides instead of
-- using the icon's own baked-in edge. Ported that exact treatment here rather
-- than inventing a new one, so this icon now reads as "the same kind of
-- thing" as those, just a different picture.
----------------------------------------------------------------
local function ConstructPingIcon(frame)
	if frame.vtPingIcon then return frame.vtPingIcon end

	local holder = CreateFrame("Frame", nil, frame.RaisedElementParent.TextureParent)
	holder:Hide()

	local tex = holder:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	tex:SetTexture(DEFAULT_ICON)
	tex:SetTexCoord(unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
	holder.tex = tex

	local function MakeLine()
		local t = holder:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetColorTexture(0, 0, 0, 1)
		return t
	end
	local bTop = MakeLine()
	bTop:SetHeight(1)
	bTop:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
	bTop:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)
	local bBot = MakeLine()
	bBot:SetHeight(1)
	bBot:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
	bBot:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
	local bL = MakeLine()
	bL:SetWidth(1)
	bL:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
	bL:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
	local bR = MakeLine()
	bR:SetWidth(1)
	bR:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)
	bR:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)

	frame.vtPingIcon = holder
	return holder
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
-- Detect ping display via UNIT_PING_PIN_ADDED/REMOVED - two plain global
-- events (guid[, uiTextureKit]) / (guid), the same mechanism Blizzard's own
-- party/raid/target frames use (see the REWRITTEN header comment above for
-- why the old PingManager:OnPingPinFrameAdded hook never fired). No
-- Blizzard_PingUI load-order dependency, no per-frame registration - just
-- match the incoming guid against every currently tracked frame's own
-- UnitGUID(frame.__unit). A single guid can legitimately match more than one
-- tracked frame at once (e.g. your current target is also visible in your
-- party frames), so every match gets the icon, not just the first.
----------------------------------------------------------------
local function ShowPingIcon(frame, uiTextureKit)
	if not IsGroupEnabled(GetUnitGroup(frame.__unit)) then return end
	local icon = frame.vtPingIcon
	if not icon or not icon.tex then return end

	if uiTextureKit then
		-- Ping_Frame_%s is Blizzard's OWN atlas for this exact small unit-frame
		-- icon (UnitPingIconFrameMixin:ShowPing) - NOT Ping_Marker_Icon_%s,
		-- which belongs to the animated flying pin (PingPinFrameMixin) this
		-- rewrite stopped trying to replicate. SetAtlas overwrites the
		-- texture's texcoords itself (correct - Blizzard's atlas art doesn't
		-- need our manual crop); only the DEFAULT_ICON fallback needs it
		-- reapplied, since that's a raw file path again.
		local ok = pcall(icon.tex.SetAtlas, icon.tex, ("Ping_Frame_%s"):format(uiTextureKit), true)
		if not ok then
			pcall(icon.tex.SetTexture, icon.tex, DEFAULT_ICON)
			pcall(icon.tex.SetTexCoord, icon.tex, unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
		end
	end
	icon:Show()
end

local function HidePingIcon(frame)
	local icon = frame.vtPingIcon
	if icon then icon:Hide() end
end

-- Diagnostic (added 2026-09-17, first real-world report: "pinged myself while
-- targeting myself, no icon on target"; corrected the same day after a second
-- report - "pings not showing, debug not printing anything related to pings" -
-- proved the OLD hook point never fired at all): routed through VT:DebugPrint,
-- the addon's ONE general debug toggle (E.db.ValuTools.debugMode, /vtdebug),
-- not a new per-module flag. Prints on EVERY UNIT_PING_PIN_ADDED/REMOVED while
-- debugMode is on, matched or not, so the next real ping shows whether the
-- event itself fires at all and how many tracked frames it matched - real
-- data instead of guessing again.
local function ReportPingEvent(event, guid, uiTextureKit, matchCount)
	local trackedCount = 0
	for _ in pairs(trackedFrames) do
		trackedCount = trackedCount + 1
	end
	VT:DebugPrint(
		string.format(
			"|cff33ff99VT PingIndicator:|r %s guid=%s kit=%s matched=%d tracked=%d",
			event,
			tostring(guid),
			tostring(uiTextureKit),
			matchCount,
			trackedCount
		)
	)
end

-- Hardened 2026-09-17 after a second live report of total silence (no debug
-- print, no icon) even after the rewrite above: since we have no live client
-- to test against, a failure that used to be silent (an unpcall'd
-- RegisterEvent throw, or any error inside OnEvent before it ever reached the
-- pcall'd ReportPingEvent call) could look IDENTICAL to "the event just never
-- fires" from a pure static read. Both the registration and the WHOLE handler
-- body are now pcall'd with an UNCONDITIONAL (not debugMode-gated) E:Print on
-- failure - if either one is what's actually happening, the next test will
-- say so directly instead of staying silent a third time.
local pingEventFrame = CreateFrame("Frame")
local pingEventsRegistered = false
do
	local ok1, err1 = pcall(pingEventFrame.RegisterEvent, pingEventFrame, "UNIT_PING_PIN_ADDED")
	local ok2, err2 = pcall(pingEventFrame.RegisterEvent, pingEventFrame, "UNIT_PING_PIN_REMOVED")
	if ok1 and ok2 then
		pingEventsRegistered = true
	else
		E:Print(
			"|cffff0000VT PingIndicator:|r failed to register ping events ("
				.. tostring(err1 or err2)
				.. ") - the ping icon feature cannot work at all this session."
		)
	end
end

pingEventFrame:SetScript("OnEvent", function(_, event, guid, uiTextureKit)
	local ok, err = pcall(function()
		local matchCount = 0
		for frame in pairs(trackedFrames) do
			local guidOk, unitGUID = pcall(UnitGUID, frame.__unit)
			if guidOk and unitGUID and unitGUID == guid then
				matchCount = matchCount + 1
				local applyOk, applyErr
				if event == "UNIT_PING_PIN_ADDED" then
					applyOk, applyErr = pcall(ShowPingIcon, frame, uiTextureKit)
				else
					applyOk, applyErr = pcall(HidePingIcon, frame)
				end
				if not applyOk then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(applyErr)) end
			end
		end
		ReportPingEvent(event, guid, uiTextureKit, matchCount)
	end)
	if not ok then E:Print("|cffff0000VT PingIndicator:|r ping event handler threw: " .. tostring(err)) end
end)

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
		hooksecurefunc(UF, "Configure_HealthBar", function(_, frame)
			local ok, err = pcall(SetupFrame, frame)
			if not ok then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(err)) end
		end)
	end,

	update = function() RefreshAll() end,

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
-- Debug slash command - a one-shot state dump only (current tracked frames).
-- Live event tracing goes through the addon's ONE general debug toggle
-- instead (/vtdebug, see ReportPingEvent above) rather than a second,
-- module-specific toggle living here too.
----------------------------------------------------------------
SLASH_VTPING1 = "/vtping"
SlashCmdList["VTPING"] = function()
	print("=== VT PingIndicator Debug ===")
	local db = GetDB()
	print("  enable:", db and db.enable)
	print("  UNIT_PING_PIN_ADDED/REMOVED registered:", pingEventsRegistered)
	local count, list = 0, {}
	for frame in pairs(trackedFrames) do
		count = count + 1
		list[#list + 1] = string.format("%s(%s)", frame.__unit or "?", (frame.GetName and frame:GetName()) or "unnamed")
	end
	print("  tracked frames:", count, "-", table.concat(list, ", "))
	print("  Run /vtdebug then ping something to trace every pin add live.")
end
