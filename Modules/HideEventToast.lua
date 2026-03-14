local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.hideEventToast = {
	enable = false,
}

local function IsEnabled() return E.db.ValuTools and E.db.ValuTools.hideEventToast and E.db.ValuTools.hideEventToast.enable end

----------------------------------------------------------------
-- Target frames
-- ElvUI repositions Blizzard's EventToastManagerFrame (it doesn't
-- replace it), so suppressing that frame covers all event toasts.
-- We also list common child / alternate names as a safety net.
----------------------------------------------------------------
local TOAST_FRAMES = {
	"EventToastManagerFrame",
	"EventToastFrame",
	"EventToastContainerFrame",
}

local hooked = {}

local function SuppressFrame(frame)
	if not frame or hooked[frame] then return end
	hooked[frame] = true
	-- HookScript is permanent and fires even when called from C.
	pcall(frame.HookScript, frame, "OnShow", function(self)
		if IsEnabled() then self:Hide() end
	end)
	-- Also hide children (EventToastManagerFrame pools sub-frames).
	pcall(frame.HookScript, frame, "OnChildAdded", function(_, child)
		if IsEnabled() and child and child.Hide then child:Hide() end
	end)
end

local function ApplyAll()
	if not IsEnabled() then return end
	for _, name in ipairs(TOAST_FRAMES) do
		local f = _G[name]
		if f then
			SuppressFrame(f)
			if f:IsShown() then f:Hide() end
		end
	end
	-- Walk children of EventToastManagerFrame and hide any already shown
	local mgr = _G["EventToastManagerFrame"]
	if mgr then
		for _, child in next, { mgr:GetChildren() } do
			if child:IsShown() then child:Hide() end
		end
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local function SafeApplyAll()
			local ok, err = pcall(ApplyAll)
			if not ok then E:Print("|cffff0000ValuTools HideEventToast:|r " .. tostring(err)) end
		end

		-- Late-bind: EventToastManagerFrame may not exist at load time.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function() C_Timer.After(0, SafeApplyAll) end)

		-- Hook the show methods once ElvUI finishes moving the frame.
		-- ElvUI's WidgetsUI module runs on PLAYER_LOGIN / early PLAYER_ENTERING_WORLD;
		-- a tiny delay ensures the frame exists before we hook it.
		C_Timer.After(2, SafeApplyAll)
	end,

	options = function(args)
		args.hideEventToast = {
			order = 12,
			type = "group",
			name = "Hide Event Toasts",
			args = {
				header = { order = 0, type = "header", name = "Hide Event Toasts" },
				desc = {
					order = 1,
					type = "description",
					name = "Suppress all event toast notifications managed by ElvUI's "
						.. "EventToastWidget (level-up, XP milestones, quest completion banners, etc.).\n"
						.. "Targets Blizzard's EventToastManagerFrame which ElvUI repositions.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					desc = "Hide event toasts while this is enabled.",
					get = function() return E.db.ValuTools.hideEventToast.enable end,
					set = function(_, v)
						E.db.ValuTools.hideEventToast.enable = v
						if v then ApplyAll() end
					end,
				},
			},
		}
	end,
})
