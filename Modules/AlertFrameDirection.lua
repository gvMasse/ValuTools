local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local BL = E:GetModule("Blizzard")
local M = E:GetModule("Misc")

-- ElvUI's "Loot / Alert Frames" mover has no grow-direction setting: E.PostAlertMove
-- (Blizzard/AlertFrame.lua) picks it every time from where the mover sits - below the
-- vertical middle of the screen grows UP, above it grows DOWN - and stores the result in
-- file-local upvalues (POSITION/POINT/X_OFFSET/Y_OFFSET/BASE_YOFFSET) that nothing outside
-- that file can read or write. The alert layout functions it installs on every Blizzard
-- alert subsystem (BL.AdjustQueuedAnchors/AdjustAnchors/AdjustAnchorsNonAlert) and
-- BL:GetAlertAnchors (also read by the loot roll bars/container) are the only consumers.
--
-- So forcing a direction means taking over those consumers, not the decision: while a
-- direction is forced, the three Adjust* functions and GetAlertAnchors lay out with the
-- opposite of whatever ElvUI picked. Everything is derived FROM ElvUI's own return values
-- (its offsets, its perks/Trading Post special case, its roll-bar anchor logic) and only
-- mirrored, so nothing about its spacing is duplicated here. With the option on Automatic
-- every replacement delegates straight to ElvUI's original, and nothing is installed at all
-- until a direction is actually forced.
P.ValuTools.alertFrame = {
	direction = "AUTO", -- AUTO | DOWN | UP
}

-- ElvUI's POSITION anchor per direction: DOWN stacks each alert's TOP under the previous
-- one's BOTTOM, UP stacks BOTTOM on top of TOP.
local FORCED_POSITION = { DOWN = "TOP", UP = "BOTTOM" }
local FLIP = { TOP = "BOTTOM", BOTTOM = "TOP" }

local origGetAlertAnchors, origAdjustQueued, origAdjust, origAdjustNonAlert
local installed = false
local state -- resolved layout values for the current direction, see RefreshState

local function Forced()
	local db = E.db.ValuTools and E.db.ValuTools.alertFrame
	return db and FORCED_POSITION[db.direction]
end

-- Same return list as ElvUI's BL:GetAlertAnchors, flipped when ElvUI auto-picked the other
-- direction. The Trading Post (perks) case is left exactly as ElvUI has it.
local function GetAlertAnchors(self)
	local perks, anchor, position, point, x, y, base = origGetAlertAnchors(self)
	local forced = Forced()
	if perks or not forced or position == forced or not FLIP[point] then
		return perks, anchor, position, point, x, y, base
	end

	position, point, y = forced, FLIP[point], -y
	-- The roll bars were just stacked for ElvUI's direction; stack them for ours.
	if E.private.general.lootRoll then
		anchor = M:UpdateLootRollAnchors(position) or _G.AlertFrameHolder
	end
	return perks, anchor, position, point, x, y, base
end

-- The Adjust* functions run once per alert subsystem per layout pass, so they read this
-- cached copy instead of going through GetAlertAnchors (which re-anchors the roll bars).
local function RefreshState()
	local perks, _, position, point, x, y, base = BL:GetAlertAnchors()
	state = state or {}
	state.position, state.point, state.x, state.y, state.base = position, point, x, y, base
	return perks
end

local function GetState()
	if not state then RefreshState() end
	return state
end

-- Blizzard's alert subsystems each lay out their frames by chaining them off the previous one
-- (the returned frame is the next subsystem's anchor). In a forced direction every frame is placed
-- the same way, with the values resolved in RefreshState, so one helper does it for all three kinds.
local function PlaceAfter(frame, relativeTo, extraY)
	local s = GetState()
	frame:ClearAllPoints()
	frame:Point(s.position, relativeTo, s.point, s.x, s.y + extraY)
	return frame
end

-- Queued subsystems (alertFramePool): every active alert in turn; the first one also carries the
-- base gap from the mover.
local function AdjustQueuedAnchors(self, relativeAlert)
	if not Forced() then return origAdjustQueued(self, relativeAlert) end
	local extra = GetState().base
	for alert in self.alertFramePool:EnumerateActive() do
		relativeAlert = PlaceAfter(alert, relativeAlert, extra)
		extra = 0
	end
	return relativeAlert
end

-- Single-frame subsystems: place it only while it is shown, otherwise pass the anchor through.
local function PlaceIfShown(frame, relativeTo)
	if frame and frame:IsShown() then return PlaceAfter(frame, relativeTo, 0) end
	return relativeTo
end

local function AdjustAnchors(self, relativeAlert)
	if not Forced() then return origAdjust(self, relativeAlert) end
	return PlaceIfShown(self.alertFrame, relativeAlert)
end

local function AdjustAnchorsNonAlert(self, relativeAnchor)
	if not Forced() then return origAdjustNonAlert(self, relativeAnchor) end
	return PlaceIfShown(self.anchorFrame, relativeAnchor)
end

-- ElvUI sets "<mover name> (Grow Up|Down)" every time it recomputes its own direction (layout
-- change, mover drag, Trading Post). That is also the moment our cached values go stale, so
-- this post-hook refreshes them and corrects the label.
local fixingText = false
local function OnMoverText(mover)
	if fixingText or not Forced() then return end

	local perks = RefreshState()
	if perks then return end -- Trading Post: ElvUI's own behavior, its label is right

	fixingText = true
	pcall(
		mover.SetFormattedText,
		mover,
		"%s %s",
		mover.textString,
		state.position == "BOTTOM" and "(Grow Up - Forced)" or "(Grow Down - Forced)"
	)
	fixingText = false
end

local function Install()
	if installed then return true end

	local mover = _G.AlertFrameMover
	local alertFrame = _G.AlertFrame
	if
		not (mover and alertFrame and alertFrame.alertFrameSubSystems and alertFrame.UpdateAnchors)
		or type(BL.GetAlertAnchors) ~= "function"
		or type(BL.AdjustQueuedAnchors) ~= "function"
		or type(BL.AdjustAnchors) ~= "function"
		or type(BL.AdjustAnchorsNonAlert) ~= "function"
		or type(BL.AdjustSubSystemPosition) ~= "function"
		or type(M.UpdateLootRollAnchors) ~= "function"
		or type(M.PositionGroupLootContainer) ~= "function"
	then
		E:Print(
			"|cffff0000ValuTools:|r Loot / Alert Frames direction: ElvUI's alert layout code changed, the forced direction is unavailable."
		)
		return false
	end

	origGetAlertAnchors = BL.GetAlertAnchors
	origAdjustQueued, origAdjust, origAdjustNonAlert =
		BL.AdjustQueuedAnchors, BL.AdjustAnchors, BL.AdjustAnchorsNonAlert
	BL.GetAlertAnchors = GetAlertAnchors
	BL.AdjustQueuedAnchors, BL.AdjustAnchors, BL.AdjustAnchorsNonAlert =
		AdjustQueuedAnchors, AdjustAnchors, AdjustAnchorsNonAlert

	-- ElvUI copied the old functions onto each subsystem by value; subsystems added later
	-- (its AddAlertFrameSubSystem hook) read the BL fields at call time and already pick ours up.
	for _, subSystem in ipairs(alertFrame.alertFrameSubSystems) do
		BL:AdjustSubSystemPosition(subSystem)
	end

	hooksecurefunc(mover, "SetFormattedText", OnMoverText)

	installed = true
	return true
end

local function Apply()
	if Forced() and not Install() then return end

	state = nil
	-- UpdateAnchors lays the alerts out again and runs ElvUI's own PostAlertMove hook
	-- (label + loot roll container); the container is repositioned explicitly as well
	-- since a Blizzard-managed alert frame may not exist yet to trigger it.
	pcall(_G.AlertFrame.UpdateAnchors, _G.AlertFrame)
	if installed and E.private.general.lootRoll then pcall(M.PositionGroupLootContainer, M) end
end

VT:RegisterSubModule({
	init = function()
		if Forced() then Apply() end
	end,

	update = function()
		if Forced() then Apply() end
	end,

	options = function(args)
		local qol = args.tweaks and args.tweaks.args and args.tweaks.args.qol
		if not (qol and qol.args) then return end

		qol.args.alertFrames = {
			order = 4,
			type = "group",
			name = "Loot / Alert Frames",
			args = {
				header = VT:OptHeader("Loot / Alert Frames", 0),
				desc = VT:OptDesc(
					"ElvUI has no setting for which way the Loot / Alert Frames mover stacks its alerts "
						.. "and loot rolls: it decides by where the mover sits (below the middle of the "
						.. "screen grows up, above it grows down) and shows the result next to the mover's "
						.. "name in /moveui. Pick a direction here to force it wherever the mover is placed. "
						.. "Automatic leaves ElvUI's behavior completely untouched.\n",
					1
				),
				direction = VT:OptSelect("Grow Direction", nil, 2, {
					AUTO = "Automatic (ElvUI)",
					DOWN = "Always Down",
					UP = "Always Up",
				}, function()
					local db = E.db.ValuTools.alertFrame
					return db and db.direction or "AUTO"
				end, function(_, v)
					E.db.ValuTools.alertFrame.direction = v
					Apply()
				end, { sorting = { "AUTO", "DOWN", "UP" } }),
			},
		}
	end,
})
