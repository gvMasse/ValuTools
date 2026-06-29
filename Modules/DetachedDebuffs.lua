local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedDebuffs = {
	enable = false,
	anchorPoint = "TOPLEFT", -- which corner/edge of the debuffs frame is pinned to the mover
	durationFontSize = 0, -- 0 = use ElvUI's global cooldown text size
	hideStagger = false,
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchorFrame
local detachApplied = false -- recursion guard for SetPoint hook

local function GetDB() return E.db.ValuTools and E.db.ValuTools.detachedDebuffs end

-- Stagger's spellId is a secret value in 12.x, so the aura blocklist guard skips the
-- lookup and lets the aura through. Match by name instead.
local STAGGER_NAMES = { ["Light Stagger"] = true, ["Moderate Stagger"] = true, ["Heavy Stagger"] = true }

local function GetPlayerDebuffs()
	local player = _G["ElvUF_Player"]
	return player and player.Debuffs
end

----------------------------------------------------------------
-- Detach / reattach
----------------------------------------------------------------
local function ApplyDetach()
	if detachApplied then return end
	local db = GetDB()
	if not db or not db.enable then return end

	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	detachApplied = true
	local pt = db.anchorPoint or "TOPLEFT"
	debuffs:ClearAllPoints()
	debuffs:SetPoint(pt, anchorFrame, pt)
	detachApplied = false
end

local function RestoreAttach()
	local player = _G["ElvUF_Player"]
	if player and UF.Configure_Auras then UF:Configure_Auras(player, "Debuffs") end
end

local function HookDebuffs()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or debuffs._vtHooked then return end

	hooksecurefunc(debuffs, "SetPoint", function()
		local db = GetDB()
		if not detachApplied and db and db.enable then C_Timer.After(0, ApplyDetach) end
	end)

	debuffs._vtHooked = true
end

local function SyncAnchorSize()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	local w, h = debuffs:GetSize()
	if w and w > 0 and h and h > 0 then anchorFrame:SetSize(w, h) end
end

----------------------------------------------------------------
-- Duration font override
----------------------------------------------------------------
local function OverrideDurationFont(button)
	local db = GetDB()
	local fontSize = db and db.durationFontSize
	if not fontSize or fontSize == 0 then return end

	local cd = button and button.Cooldown
	local text = cd and cd.Text
	if not text or not text.GetFont then return end

	local font, _, flags = text:GetFont()
	if font then text:SetFont(font, fontSize, flags) end
end

local function ApplyDurationFontToAll()
	local debuffs = GetPlayerDebuffs()
	if not debuffs then return end

	local i = 1
	while debuffs[i] do
		OverrideDurationFont(debuffs[i])
		i = i + 1
	end
end

local function HookPostUpdate()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or debuffs._vtPostHooked then return end

	hooksecurefunc(debuffs, "PostUpdateButton", function(_, _, button)
		local db = GetDB()
		if db and db.enable then OverrideDurationFont(button) end
	end)

	debuffs._vtPostHooked = true
end

----------------------------------------------------------------
-- Stagger filter (workaround for the aura blocklist being bypassed)
----------------------------------------------------------------
local function HookStaggerFilter()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or debuffs._vtStaggerHooked then return end

	hooksecurefunc(debuffs, "PostUpdateButton", function(_, _, button)
		local db = GetDB()
		if not (db and db.hideStagger) then return end
		if not button or not button:IsShown() then return end
		local name = button.name
		if not name or issecretvalue(name) then return end
		if STAGGER_NAMES[name] then button:Hide() end
	end)

	debuffs._vtStaggerHooked = true
end

----------------------------------------------------------------
-- Update (called on PLAYER_ENTERING_WORLD and option changes)
----------------------------------------------------------------
local function Update()
	if not anchorFrame then return end

	HookStaggerFilter()

	local db = GetDB()
	if db and db.enable then
		HookDebuffs()
		HookPostUpdate()
		SyncAnchorSize()
		ApplyDetach()
		ApplyDurationFontToAll()
		anchorFrame:Show()
	else
		anchorFrame:Hide()
		RestoreAttach()
	end
end

----------------------------------------------------------------
-- Register with ValuTools
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		anchorFrame = CreateFrame("Frame", "ElvUI_VT_DetachedDebuffsAnchor", E.UIParent)
		anchorFrame:SetSize(200, 36)
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, -200)

		E:CreateMover(anchorFrame, "VTDetachedDebuffsMover", "ValuTools: Detached Debuffs", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
	end,

	update = Update,

	options = function(args)
		args.detachedDebuffs = {
			order = 1,
			type = "group",
			name = "Player Debuffs",
			args = {
				header = {
					order = 0,
					type = "header",
					name = "Detached Player Debuffs",
				},
				desc = {
					order = 1,
					type = "description",
					name = "Detach the player frame debuffs so you can position them anywhere with /moveui.\n"
						.. "All debuff filtering is still handled by ElvUI's player frame aura settings.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Detach from Frame",
					desc = "Detach debuffs from the player unit frame so you can reposition them independently.",
					get = function() return E.db.ValuTools.detachedDebuffs.enable end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.enable = v
						Update()
					end,
				},
				anchorPoint = {
					order = 3,
					type = "select",
					name = "Anchor Point",
					desc = "Which point of the debuff block is pinned to the mover frame.\n"
						.. "Match this to your ElvUI growth direction: TOPLEFT for right-then-down, "
						.. "BOTTOMLEFT for right-then-up. CENTER/TOP/LEFT etc. enable natural centering.",
					values = {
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
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.anchorPoint or "TOPLEFT" end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.anchorPoint = v
						Update()
					end,
				},
				durationFontSize = {
					order = 4,
					type = "range",
					name = "Duration Text Size",
					desc = "Override the cooldown/duration text size on detached debuffs only. Set to 0 to use ElvUI's default.",
					min = 0,
					max = 32,
					step = 0.1,
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.durationFontSize end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.durationFontSize = v
						ApplyDurationFontToAll()
					end,
				},
				staggerHeader = { order = 9, type = "header", name = "Stagger Filter" },
				hideStagger = {
					order = 10,
					type = "toggle",
					name = "Hide Stagger Debuffs",
					desc = "Hide Light/Moderate/Heavy Stagger from the player debuff display.\n\n"
						.. "Workaround: in 12.x Stagger's spell ID is a secret value, so the aura "
						.. "blocklist guard skips the lookup and the auras slip through even when "
						.. "blacklisted.",
					get = function() return E.db.ValuTools.detachedDebuffs.hideStagger end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.hideStagger = v
						if not v then
							-- Rebuild debuff buttons so previously-hidden stagger icons reappear
							local player = _G["ElvUF_Player"]
							if player and UF.Configure_Auras then UF:Configure_Auras(player, "Debuffs") end
						end
					end,
				},
			},
		}
	end,
})
