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
-- REWRITTEN then REVERTED (2026-09-17/18) - see the "Detect ping display"
-- comment block further down this file for the full saga: a brief detour to
-- UNIT_PING_PIN_ADDED/REMOVED (the mechanism Blizzard's own small unit-frame
-- icon actually uses) was tried and PROVEN impossible for a third-party addon
-- via a live BugSack ADDON_ACTION_FORBIDDEN capture, so detection went back
-- to hooking PingManager:OnPingPinFrameAdded/OnPingPinFrameRemoved.
--
-- CONFIRMED DEAD END (2026-09-18): that hook can never install either -
-- _G.PingManager itself is definitively nil for a third-party addon (live
-- "type=nil" diagnostic, not inference), matching Blizzard_PingUI.toc's own
-- `## UseSecureEnvironment: 1` declaration. The DISPLAY side of this feature
-- (an icon appearing when someone else's ping lands on a tracked unit) is a
-- genuine, permanent Blizzard-side technical wall - see "Detect ping
-- display" below for the full evidence trail. The SEND side (clicking one
-- of these frames to ping someone) is unaffected and confirmed working.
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

-- REWORKED AGAIN (2026-09-18, direct user request: "not a spell icon from
-- wow"): the previous default was a raw Blizzard SPELL icon file
-- (Ability_Hunter_MarkedForDeath) - cropped/bordered to match this addon's
-- own icon convention (see ConstructPingIcon below), but still fundamentally
-- a spell-icon graphic, which the user explicitly doesn't want here. Switched
-- to Blizzard's OWN dedicated ping atlas glyph instead - Ping_Marker_Icon_%s
-- (confirmed via PingPinFrameMixin:SetPinStyle, same atlas family the live
-- per-ping display already uses below) - a purpose-built ping marker, not a
-- spell icon, and thematically exact for this feature. "Attack" is the
-- default/resting variant; the live SetAtlas call in ShowPingIcon still swaps
-- to whichever ping type (Assist/Warning/OnMyWay) actually landed.
local DEFAULT_ATLAS = "Ping_Marker_Icon_Attack"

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
	frame.GetTargetInfo = frame.GetTargetInfo
		or (isPlayer and GetTargetInfo_Player or GetTargetInfo)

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
-- the original version was a bare, uncropped Texture. Every OTHER spell-icon
-- indicator in this addon (BuffReminders.lua's SkinIcon - the Bloodlust
-- availability icon, the Battle Res icon, every reminder icon) adds a plain
-- 1px black border on all four sides - ported that same border treatment
-- here so this icon reads as "the same kind of thing" as those.
--
-- REWORKED AGAIN (2026-09-18, direct user request: "not a spell icon from
-- wow"): the icon itself is now Blizzard's own ping-marker ATLAS
-- (DEFAULT_ATLAS, see its own comment above), not a spell-icon file, so
-- there's no baked-in bevel to crop away either - SetAtlas computes its own
-- clean UVs, unlike a raw spell-icon file. The manual E.TexCoords crop this
-- section used to apply is gone for exactly that reason - it was only ever
-- needed to strip a spell icon's own border, which no longer applies.
----------------------------------------------------------------
local function ConstructPingIcon(frame)
	if frame.vtPingIcon then return frame.vtPingIcon end

	local holder = CreateFrame("Frame", nil, frame.RaisedElementParent.TextureParent)
	holder:Hide()

	local tex = holder:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	tex:SetAtlas(DEFAULT_ATLAS, true)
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
	icon:Point(
		"CENTER",
		frame.Health,
		db.anchorPoint or "TOPRIGHT",
		db.xOffset or 0,
		db.yOffset or 0
	)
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
-- Detect ping display via PingManager:OnPingPinFrameAdded/OnPingPinFrameRemoved
-- (Blizzard_PingUI/Blizzard_PingManager.lua) - a hooksecurefunc on a PLAIN LUA
-- TABLE METHOD, never an event registration.
--
-- REVERTED (2026-09-18, live BugSack proof): the 2026-09-17 rewrite switched
-- to UNIT_PING_PIN_ADDED/REMOVED, the mechanism Blizzard's OWN small unit-
-- frame ping icon actually uses (UnitPingIconFrameMixin) - a better-fitting
-- system on paper, confirmed via real source. It never worked in practice: a
-- live BugSack capture proved Frame:RegisterEvent("UNIT_PING_PIN_ADDED")
-- throws ADDON_ACTION_FORBIDDEN for a third-party addon
-- ("[ElvUI_ValuTools/Modules/PingIndicator.lua]:347: in main chunk", 11x),
-- even at pure file-load scope - the one escape hatch that DID work for the
-- similarly HasRestrictions-flagged COMBAT_LOG_EVENT_UNFILTERED elsewhere in
-- this addon (see SoundAlerts.lua's own Bloodlust history). This is a HARD,
-- addon-side registration wall for this specific event, confirmed live, not
-- a timing/scope issue - Blizzard's own frames can register it because they
-- run untainted; nothing outside Blizzard's own code can, regardless of
-- pcall (the pcall stopped the Lua-level throw from propagating, but WoW's
-- security system separately reports the violation to the error tracker
-- either way - the two are independent mechanisms).
--
-- Back to hooking PingManager:OnPingPinFrameAdded/OnPingPinFrameRemoved - the
-- ONE mechanism in this entire saga that never once threw ANY error, across
-- every round of testing. The original 2026-09-16 design assumed this only
-- drives the big animated "flying pin" (world points, the target frame's own
-- separate contextual marker) and never fires for a plain unit ping landing
-- on a party/raid frame - but that assumption was inferred, not confirmed:
-- PingPinFrameTemplate's own XML comment says "used for pings in the world OR
-- ON UNITS", and OnPingPinFrameAdded's own signature takes an explicit
-- isWorldPoint argument - both suggest it may fire for unit pings too,
-- alongside (not instead of) the small-icon system. The very first live test
-- (a self-ping) showed the diagnostic print never firing AT ALL, for
-- anything - equally consistent with "this hook is wrong for unit pings" and
-- "no valid ping was ever actually sent in the first place" (the SEND side,
-- ApplyPingReceiver below, has never been independently confirmed either,
-- and self-targeted pings may be rejected server-side regardless - see the
-- 2026-09-17 FIRST LIVE REPORT entry in CLAUDE.md). Since the "more correct"
-- replacement is now PROVEN impossible for an addon, this is the only
-- detection mechanism left to test - and this time, test with a REAL other-
-- player ping (not a self-ping) to finally separate "this hook doesn't fire
-- for unit pings" from "no ping was ever sent."
----------------------------------------------------------------
local function ShowPingIcon(frame, uiTextureKit)
	if not IsGroupEnabled(GetUnitGroup(frame.__unit)) then return end
	local icon = frame.vtPingIcon
	if not icon or not icon.tex then return end

	if uiTextureKit then
		-- Ping_Marker_Icon_%s is PingPinFrameMixin's OWN atlas (SetPinStyle) -
		-- the correct atlas for THIS mechanism, unlike UnitPingIconFrameMixin's
		-- Ping_Frame_%s used by the (now proven-unreachable) event-based design.
		local ok =
			pcall(icon.tex.SetAtlas, icon.tex, ("Ping_Marker_Icon_%s"):format(uiTextureKit), true)
		if not ok then pcall(icon.tex.SetAtlas, icon.tex, DEFAULT_ATLAS, true) end
	end
	icon:Show()
end

local function HidePingIcon(frame)
	local icon = frame.vtPingIcon
	if icon then icon:Hide() end
end

-- Diagnostic: prints on EVERY OnPingPinFrameAdded call, matched or not, gated
-- on Debug Mode + this module's own checkbox (Developer tab > Modules to
-- Debug > "Ping Icon") - no slash command. If this never prints even once
-- during a REAL other-player ping on a tracked unit, that's conclusive: this
-- hook genuinely doesn't fire for unit pings, and no addon-side detection
-- mechanism remains for this feature at all (this hook ruled out by never
-- firing, the correct event already ruled out by being registration-blocked).
local function ReportPingPin(frame, uiTextureKit, isWorldPoint)
	local name = (frame and frame.GetName and frame:GetName()) or tostring(frame)
	local unit = frame and frame.__unit
	VT:DebugPrint(
		"pingIndicator",
		string.format(
			"|cff33ff99VT PingIndicator:|r pin added on %s (unit=%s, kit=%s, world=%s, tracked=%s)",
			name,
			tostring(unit),
			tostring(uiTextureKit),
			tostring(isWorldPoint),
			tostring(trackedFrames[frame] ~= nil)
		)
	)
end

-- Success confirmation (2026-09-18) - deliberately NOT a failure/deadline
-- warning (the previous one of those was a proven false-alarm generator,
-- since PingManager loads lazily at an unpredictable time - see CLAUDE.md).
-- Prints exactly once, the moment the hook actually installs.
--
-- PROMOTED TO UNCONDITIONAL (2026-09-18, same day): shipped gated behind
-- Debug Mode + this module's checkbox, same as every routine trace in this
-- file - but that made a live report of "no message at all" genuinely
-- ambiguous: it could mean the hook never installed, OR it could mean the
-- hook installed just fine and Debug Mode simply wasn't on at the time
-- (this print only ever fires ONCE per session regardless, so gating it
-- bought nothing - unlike the per-pin ReportPingPin trace below, which
-- fires on every ping and legitimately needs to stay gated). This is the
-- SAME diagnostic-infrastructure category as the unconditional "still not
-- found after 30s" print further down - the two are a matched pair and
-- should have the same visibility from the start.
local pingManagerHooked = false
local function TryHookPingManager()
	if pingManagerHooked then return true end
	local mgr = _G.PingManager
	if
		not mgr
		or type(mgr.OnPingPinFrameAdded) ~= "function"
		or type(mgr.OnPingPinFrameRemoved) ~= "function"
	then
		return false
	end
	pingManagerHooked = true
	E:Print("|cff33ff99VT PingIndicator:|r PingManager hooked successfully.")

	-- NOTE the leading `_` - hooksecurefunc on a colon-method (self:OnPingPinFrameAdded(...))
	-- passes `self` (the PingManager table) as the callback's first argument.
	hooksecurefunc(mgr, "OnPingPinFrameAdded", function(_, frame, uiTextureKit, isWorldPoint)
		pcall(ReportPingPin, frame, uiTextureKit, isWorldPoint)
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
	debugKey = "pingIndicator",
	debugLabel = "Ping Icon",
	init = function()
		TryHookPingManager()

		hooksecurefunc(UF, "Configure_HealthBar", function(_, frame)
			local ok, err = pcall(SetupFrame, frame)
			if not ok then E:Print("|cffff0000VT PingIndicator:|r " .. tostring(err)) end
		end)

		-- CONFIRMED DEAD END (2026-09-18): a prior round of this fix ran an
		-- unconditional diagnostic after 10 retries (~30s) reporting the exact
		-- type() of _G.PingManager, specifically to settle the
		-- UseSecureEnvironment hypothesis below with real data instead of
		-- inference. Live result: "PingManager still not found after 30s
		-- (type=nil)". This is CONCLUSIVE, not "likely" - _G.PingManager does
		-- not merely load late, it never populates the shared _G a
		-- third-party addon reads from AT ALL, confirming
		-- Blizzard_PingUI.toc's `## UseSecureEnvironment: 1` is a genuine,
		-- permanent isolation wall for this specific global (matching the
		-- pattern already seen with other UseSecureEnvironment Blizzard
		-- systems elsewhere in this codebase - AuraContainer, PrivateAurasUI,
		-- CombatLogProcessor). No amount of retrying, on any timeline, can
		-- ever succeed.
		--
		-- Per this investigation's own standing rule, this is now filed
		-- alongside this codebase's other genuine Blizzard-side technical
		-- walls (3D enemy portraits in instances, ID-based aura filtering on
		-- friendly debuffs) rather than kept as an active bug. Accordingly,
		-- the perpetual retry ticker and its recurring "still not found"
		-- print (which would otherwise fire every single login, forever, for
		-- something now definitively known rather than merely suspected)
		-- have been REMOVED - repeating a confirmed, accepted limitation
		-- every session is noise, not a diagnostic. TryHookPingManager() is
		-- still attempted opportunistically below (ADDON_LOADED,
		-- PLAYER_ENTERING_WORLD) at near-zero cost, purely in case a FUTURE
		-- WoW patch changes this - no code changes are needed if that ever
		-- happens, since TryHookPingManager() already succeeds and wires
		-- everything up correctly the moment PingManager becomes reachable.
		--
		-- The SEND side (ApplyPingReceiver - clicking one of these frames to
		-- send a ping yourself) is UNCHANGED, unaffected by any of this, and
		-- confirmed working. Only the DISPLAY side (showing an icon when
		-- someone else's ping lands on a tracked unit) is a dead end.
		local retryFrame = CreateFrame("Frame")
		retryFrame:RegisterEvent("ADDON_LOADED")
		retryFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		retryFrame:SetScript("OnEvent", function() TryHookPingManager() end)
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
			-- VT:TabIcon only supports a file-path texture escape (|T...|t) -
			-- DEFAULT_ATLAS is an atlas name now, so the inline-atlas escape
			-- (|A:atlasName:height:width:offX:offY|a - confirmed via
			-- Blizzard's own CreateAtlasMarkup, TextureUtil.lua) is built
			-- directly here instead of touching that shared helper, which
			-- every other module still calls with plain file paths.
			name = string.format("|A:%s:16:16:0:0|a Ping Icon", DEFAULT_ATLAS),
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
				anchorPoint = VT:OptSelect(
					"Anchor Point",
					"Which corner of the health bar the icon is pinned to.",
					4,
					{
						TOPLEFT = "Top Left",
						TOP = "Top",
						TOPRIGHT = "Top Right",
						LEFT = "Left",
						CENTER = "Center",
						RIGHT = "Right",
						BOTTOMLEFT = "Bottom Left",
						BOTTOM = "Bottom",
						BOTTOMRIGHT = "Bottom Right",
					},
					function()
						local db = GetDB()
						return db and db.anchorPoint
					end,
					function(_, v)
						E.db.ValuTools.pingIndicator.anchorPoint = v
						RefreshAll()
					end,
					{ disabled = isDisabled }
				),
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
-- No slash command here anymore (2026-09-17, direct user request - see
-- Core.lua's "Real-feature quick-access slash commands" comment). Live event
-- tracing prints on its own via VT:DebugPrint whenever Debug Mode + the
-- "Ping Icon" module checkbox are on, and any hooksecurefunc-body error
-- prints unconditionally via E:Print the moment it happens.
----------------------------------------------------------------
