local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Keeps the tank/healer/damage numbers of your own group finder listing right. Blizzard's
-- LFGListApplicationViewer_OnShow updates them LAST, after LFGListApplicationViewer_UpdateInfo, which
-- throws on secret listing data as soon as any addon tainted the window - so the numbers stay old.
--
-- Nothing of Blizzard's is hooked, wrapped or written to: that could not stop the throw and would add
-- our own taint. A child frame of the window re-reads the (plain) counts and sets the three texts.
P.ValuTools.groupFinderCounts = {
	enable = true,
}

local watcher
local lateRefreshQueued = false

local function IsEnabled()
	local db = E.db.ValuTools and E.db.ValuTools.groupFinderCounts
	return db and db.enable
end

local function Refresh()
	if not (watcher and watcher:IsVisible() and IsEnabled()) then return end

	-- Listings that draw one icon per player (dungeons) don't use these texts.
	local display = _G.LFGListFrame.ApplicationViewer.DataDisplay
	local roleCount = display and display.RoleCount
	if not (roleCount and roleCount:IsShown()) then return end

	local counts = _G.GetGroupMemberCountsForDisplay()
	roleCount.TankCount:SetText(counts.TANK)
	roleCount.HealerCount:SetText(counts.HEALER)
	roleCount.DamagerCount:SetText(counts.DAMAGER)
end

-- Now, and once more a second later: a new member's role can arrive after the member does.
local function RequestRefresh()
	Refresh()
	if lateRefreshQueued then return end
	lateRefreshQueued = true
	C_Timer.After(1, function()
		lateRefreshQueued = false
		Refresh()
	end)
end

local function Install()
	if watcher then return end
	local viewer = _G.LFGListFrame and _G.LFGListFrame.ApplicationViewer
	if not (viewer and _G.GetGroupMemberCountsForDisplay) then return end

	watcher = CreateFrame("Frame", nil, viewer)
	watcher:SetScript("OnEvent", RequestRefresh)
	watcher:SetScript("OnShow", function(self)
		self:RegisterEvent("GROUP_ROSTER_UPDATE")
		self:RegisterEvent("PLAYER_ROLES_ASSIGNED")
		RequestRefresh()
	end)
	watcher:SetScript("OnHide", watcher.UnregisterAllEvents)
	if watcher:IsVisible() then watcher:GetScript("OnShow")(watcher) end
end

VT:RegisterSubModule({
	init = Install,
	update = Install,

	options = function(args)
		local qol = args.tweaks and args.tweaks.args and args.tweaks.args.qol
		if not (qol and qol.args) then return end

		qol.args.groupFinderCounts = {
			order = 6,
			type = "group",
			name = "Group Finder",
			args = {
				header = VT:OptHeader("Group Finder", 0),
				enable = VT:OptToggle(
					"Keep Role Counts Updated",
					"Keeps the tank, healer and damage numbers right while you look for people for a raid. "
						.. "Blizzard's own update can stop halfway with an error and leave the old numbers.",
					1,
					function() return E.db.ValuTools.groupFinderCounts.enable end,
					function(_, value)
						E.db.ValuTools.groupFinderCounts.enable = value
						Refresh()
					end,
					{ width = "full" }
				),
			},
		}
	end,
})
