local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.privateAuras = {
	enable           = false,
	iconSize         = 40,
	maxIcons         = 5,
	growDir          = "RIGHT",
	spacing          = 4,
	showCountdown    = true,
	showCountdownNum = true,
	borderScale      = 2.5,
}

local MAX_SLOTS = 10

local anchor        -- repositionable parent frame (has ElvUI mover)
local slots  = {}   -- MAX_SLOTS icon slot frames, children of anchor
local slotIDs = {}  -- anchorIDs returned by AddPrivateAuraAnchor

local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.privateAuras
end

----------------------------------------------------------------
-- Slot layout
----------------------------------------------------------------
-- Growth direction: each slot is anchored to the previous one.
-- Slot 1 is always at the center of the anchor frame.
local GROW = {
	RIGHT = { point = "LEFT",   relPoint = "RIGHT",  ox = 1,  oy = 0  },
	LEFT  = { point = "RIGHT",  relPoint = "LEFT",   ox = -1, oy = 0  },
	UP    = { point = "BOTTOM", relPoint = "TOP",    ox = 0,  oy = 1  },
	DOWN  = { point = "TOP",    relPoint = "BOTTOM", ox = 0,  oy = -1 },
}

local function LayoutSlots()
	local db = GetDB()
	if not db or not anchor then return end
	local sz = db.iconSize or 40
	local sp = db.spacing  or 4
	local g  = GROW[db.growDir or "RIGHT"] or GROW["RIGHT"]
	for i = 1, MAX_SLOTS do
		local s = slots[i]
		if s then
			s:SetSize(sz, sz)
			s:ClearAllPoints()
			if i == 1 then
				s:SetPoint("CENTER", anchor, "CENTER", 0, 0)
			else
				s:SetPoint(g.point, slots[i - 1], g.relPoint, g.ox * sp, g.oy * sp)
			end
		end
	end
end

----------------------------------------------------------------
-- Register / unregister with private aura API
----------------------------------------------------------------
local function RemoveAnchors()
	for i = 1, MAX_SLOTS do
		if slotIDs[i] then
			pcall(C_UnitAuras.RemovePrivateAuraAnchor, slotIDs[i])
			slotIDs[i] = nil
		end
	end
end

local function AddAnchors()
	local db = GetDB()
	if not db or not db.enable then return end
	local sz  = db.iconSize or 40
	local max = math.min(db.maxIcons or 5, MAX_SLOTS)
	for i = 1, max do
		local s = slots[i]
		if s then
			local ok, id = pcall(C_UnitAuras.AddPrivateAuraAnchor, {
				unitToken            = "player",
				auraIndex            = i,
				parent               = s,
				showCountdownFrame   = db.showCountdown ~= false,
				showCountdownNumbers = db.showCountdownNum ~= false,
				iconInfo = {
					iconAnchor = {
						point         = "CENTER",
						relativeTo    = s,
						relativePoint = "CENTER",
						offsetX       = 0,
						offsetY       = 0,
					},
					iconWidth   = sz,
					iconHeight  = sz,
					borderScale = db.borderScale or 2.5,
				},
			})
			if ok then slotIDs[i] = id end
		end
	end
end

----------------------------------------------------------------
-- Full apply (called on enable toggle or setting changes)
----------------------------------------------------------------
local function ApplyAll()
	local db = GetDB()
	if not anchor then return end
	RemoveAnchors()
	if not db or not db.enable then
		anchor:Hide()
		if anchor.mover then E:DisableMover(anchor.mover.name) end
		return
	end
	anchor:SetSize(db.iconSize or 40, db.iconSize or 40)
	anchor:Show()
	if anchor.mover then E:EnableMover(anchor.mover.name) end
	LayoutSlots()
	AddAnchors()
end

----------------------------------------------------------------
-- Register sub-module
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Anchor frame: this is what the ElvUI mover moves.
		-- Slot frames are children so they follow it automatically.
		anchor = CreateFrame("Frame", "VT_PrivateAurasAnchor", E.UIParent)
		anchor:SetSize(40, 40)
		anchor:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
		anchor:Hide()

		-- Pre-create all slot frames as children of anchor.
		-- They have no texture — WoW's private aura engine draws on top of them.
		for i = 1, MAX_SLOTS do
			slots[i] = CreateFrame("Frame", nil, anchor)
			slots[i]:SetSize(40, 40)
		end

		E:CreateMover(anchor, "VT_PrivateAurasMover", "Private Auras")

		C_Timer.After(0, ApplyAll)
	end,

	options = function(args)
		local function isOff()
			local db = GetDB()
			return not (db and db.enable)
		end

		args.privateAuras = {
			order = 9, type = "group", name = "Private Auras",
			args = {
				header = { order = 0, type = "header", name = "Private Auras" },
				desc = {
					order = 1, type = "description",
					name = "Reposition private aura icons using an ElvUI mover. "
					    .. "Supports up to " .. MAX_SLOTS .. " simultaneous private auras "
					    .. "(when triggered by BigWigs, DBM, or any other source).\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() return E.db.ValuTools.privateAuras.enable end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.enable = v
						ApplyAll()
					end,
				},

				-- ── Layout ───────────────────────────────────────────────
				layoutHeader = { order = 10, type = "header", name = "Layout" },
				iconSize = {
					order = 11, type = "range", name = "Icon Size",
					desc = "Width and height of each private aura icon in pixels.",
					min = 16, max = 128, step = 1,
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.iconSize or 40 end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.iconSize = v
						ApplyAll()
					end,
				},
				maxIcons = {
					order = 12, type = "range", name = "Max Icons",
					desc = "Maximum number of simultaneous private auras to display.",
					min = 1, max = MAX_SLOTS, step = 1,
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.maxIcons or 5 end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.maxIcons = v
						ApplyAll()
					end,
				},
				growDir = {
					order = 13, type = "select", name = "Growth Direction",
					desc = "Direction in which additional icons are added.",
					values = { RIGHT = "Right", LEFT = "Left", UP = "Up", DOWN = "Down" },
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.growDir or "RIGHT" end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.growDir = v
						LayoutSlots()
					end,
				},
				spacing = {
					order = 14, type = "range", name = "Spacing",
					desc = "Gap in pixels between icons.",
					min = 0, max = 30, step = 1,
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.spacing or 4 end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.spacing = v
						LayoutSlots()
					end,
				},

				-- ── Display ──────────────────────────────────────────────
				displayHeader = { order = 20, type = "header", name = "Display" },
				showCountdown = {
					order = 21, type = "toggle", name = "Show Cooldown Swipe",
					desc = "Show the animated cooldown swipe over private aura icons.",
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.showCountdown ~= false end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.showCountdown = v
						ApplyAll()
					end,
				},
				showCountdownNum = {
					order = 22, type = "toggle", name = "Show Countdown Number",
					desc = "Show the remaining time number on private aura icons.",
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.showCountdownNum ~= false end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.showCountdownNum = v
						ApplyAll()
					end,
				},
				borderScale = {
					order = 23, type = "range", name = "Border Scale",
					desc = "Size of the icon border. Set to 0 to hide the border entirely.",
					min = 0, max = 5, step = 0.1,
					disabled = isOff,
					get = function() return E.db.ValuTools.privateAuras.borderScale or 2.5 end,
					set = function(_, v)
						E.db.ValuTools.privateAuras.borderScale = v
						ApplyAll()
					end,
				},
			},
		}
	end,
})
