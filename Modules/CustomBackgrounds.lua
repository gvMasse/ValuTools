local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local pairs, format = pairs, format
local CreateFrame = CreateFrame

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.customBG = { panels = {} }

local PanelDefaults = {
	enable = true,
	width = 200,
	height = 100,
	backdropR = 0,
	backdropG = 0,
	backdropB = 0,
	backdropA = 0.5,
	borderR = 0,
	borderG = 0,
	borderB = 0,
	borderA = 1,
	strata = "BACKGROUND",
	clickThrough = true,
}

----------------------------------------------------------------
-- Panel management
----------------------------------------------------------------
local createdPanels = {}

local function FrameName(name) return "VT_BG_" .. name end

local function UpdatePanel(name)
	local db = E.db.ValuTools.customBG.panels[name]
	local frame = createdPanels[name]
	if not frame or not db then return end

	frame:SetSize(db.width, db.height)
	frame:SetFrameStrata(db.strata)
	frame:EnableMouse(not db.clickThrough)
	frame:SetTemplate("Transparent")
	frame:SetBackdropColor(db.backdropR, db.backdropG, db.backdropB, db.backdropA)
	frame:SetBackdropBorderColor(db.borderR, db.borderG, db.borderB, db.borderA)

	if db.enable then
		frame:Show()
		E:EnableMover(frame.moverName)
	else
		frame:Hide()
		E:DisableMover(frame.moverName)
	end
end

local function CreatePanel(name)
	if createdPanels[name] then return end

	local fname = FrameName(name)
	local frame = CreateFrame("Frame", fname, E.UIParent, "BackdropTemplate")
	frame:SetSize(200, 100)
	frame:SetPoint("CENTER", E.UIParent, "CENTER")
	frame:SetTemplate("Transparent")

	local moverName = fname .. "_Mover"
	E:CreateMover(frame, moverName, "VT BG: " .. name, nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
	frame.moverName = moverName

	frame:ClearAllPoints()
	frame:SetPoint("BOTTOMLEFT", frame.mover, "BOTTOMLEFT")

	createdPanels[name] = frame
	UpdatePanel(name)
end

local function DeletePanel(name)
	local frame = createdPanels[name]
	if frame then
		frame:Hide()
		E:DisableMover(frame.moverName)
	end
	createdPanels[name] = nil
	E.db.ValuTools.customBG.panels[name] = nil
end

local function CreateAllPanels()
	if not E.db.ValuTools.customBG then return end
	for name in pairs(E.db.ValuTools.customBG.panels) do
		CreatePanel(name)
	end
end

local function UpdateAllPanels()
	for name in pairs(E.db.ValuTools.customBG.panels) do
		if not createdPanels[name] then
			CreatePanel(name)
		else
			UpdatePanel(name)
		end
	end
end

----------------------------------------------------------------
-- Deep-copy helper for new panel defaults
----------------------------------------------------------------
local function CopyDefaults()
	local t = {}
	for k, v in pairs(PanelDefaults) do
		t[k] = v
	end
	return t
end

----------------------------------------------------------------
-- Options builder (dynamic per-panel groups)
----------------------------------------------------------------
local optionsRef -- reference to the module's args table

local function BuildPanelArgs()
	if not optionsRef then return end
	local a = optionsRef

	-- Remove old dynamic groups
	for k in pairs(a) do
		if k:find("^p_") then a[k] = nil end
	end

	local order = 10
	for name in pairs(E.db.ValuTools.customBG.panels) do
		local n = name -- upvalue capture
		a["p_" .. n] = {
			order = order,
			type = "group",
			name = n,
			inline = true,
			args = {
				enable = {
					order = 1,
					type = "toggle",
					name = "Enable",
					get = function() return E.db.ValuTools.customBG.panels[n].enable end,
					set = function(_, v)
						E.db.ValuTools.customBG.panels[n].enable = v
						UpdatePanel(n)
					end,
				},
				width = {
					order = 2,
					type = "range",
					name = "Width",
					min = 10,
					max = 2000,
					step = 0.5,
					get = function() return E.db.ValuTools.customBG.panels[n].width end,
					set = function(_, v)
						E.db.ValuTools.customBG.panels[n].width = v
						UpdatePanel(n)
					end,
				},
				height = {
					order = 3,
					type = "range",
					name = "Height",
					min = 10,
					max = 2000,
					step = 0.5,
					get = function() return E.db.ValuTools.customBG.panels[n].height end,
					set = function(_, v)
						E.db.ValuTools.customBG.panels[n].height = v
						UpdatePanel(n)
					end,
				},
				backdrop = {
					order = 4,
					type = "color",
					name = "Backdrop",
					hasAlpha = true,
					get = function()
						local d = E.db.ValuTools.customBG.panels[n]
						return d.backdropR, d.backdropG, d.backdropB, d.backdropA
					end,
					set = function(_, r, g, b, a2)
						local d = E.db.ValuTools.customBG.panels[n]
						d.backdropR, d.backdropG, d.backdropB, d.backdropA = r, g, b, a2
						UpdatePanel(n)
					end,
				},
				border = {
					order = 5,
					type = "color",
					name = "Border",
					hasAlpha = true,
					get = function()
						local d = E.db.ValuTools.customBG.panels[n]
						return d.borderR, d.borderG, d.borderB, d.borderA
					end,
					set = function(_, r, g, b, a2)
						local d = E.db.ValuTools.customBG.panels[n]
						d.borderR, d.borderG, d.borderB, d.borderA = r, g, b, a2
						UpdatePanel(n)
					end,
				},
				strata = {
					order = 6,
					type = "select",
					name = "Strata",
					values = { BACKGROUND = "Background", LOW = "Low", MEDIUM = "Medium", HIGH = "High" },
					get = function() return E.db.ValuTools.customBG.panels[n].strata end,
					set = function(_, v)
						E.db.ValuTools.customBG.panels[n].strata = v
						UpdatePanel(n)
					end,
				},
				clickThrough = {
					order = 7,
					type = "toggle",
					name = "Click Through",
					get = function() return E.db.ValuTools.customBG.panels[n].clickThrough end,
					set = function(_, v)
						E.db.ValuTools.customBG.panels[n].clickThrough = v
						UpdatePanel(n)
					end,
				},
				delete = {
					order = 8,
					type = "execute",
					name = "|cffff3333Delete|r",
					confirm = true,
					confirmText = format("Delete panel '%s'?", n),
					func = function()
						DeletePanel(n)
						BuildPanelArgs()
						LibStub("AceConfigRegistry-3.0"):NotifyChange("ElvUI")
					end,
				},
			},
		}
		order = order + 1
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function() CreateAllPanels() end,

	update = UpdateAllPanels,

	options = function(args)
		args.customBG = {
			order = 4,
			type = "group",
			name = "Custom Backgrounds",
			args = {
				header = { order = 0, type = "header", name = "Custom Background Panels" },
				desc = {
					order = 1,
					type = "description",
					name = "Create movable background panels with ElvUI styling. Position them with /moveui.\n",
				},
				newName = {
					order = 2,
					type = "input",
					name = "New Panel Name",
					desc = "Type a name and press Enter to create a new panel.",
					get = function() return "" end,
					set = function(_, name)
						if name == "" then return end
						if E.db.ValuTools.customBG.panels[name] then
							E:Print("Panel '" .. name .. "' already exists.")
							return
						end
						E.db.ValuTools.customBG.panels[name] = CopyDefaults()
						CreatePanel(name)
						BuildPanelArgs()
						LibStub("AceConfigRegistry-3.0"):NotifyChange("ElvUI")
					end,
				},
			},
		}
		optionsRef = args.customBG.args
		BuildPanelArgs()
	end,
})
