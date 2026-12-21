local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local pairs, ipairs, format = pairs, ipairs, format
local max = math.max
local CreateFrame = CreateFrame

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
-- panels     = user-created movable background panels
-- chat       = black backdrop behind the chat message body
-- details    = black backdrop behind each Details! window's bar rows
-- chatOffset = per-side px the chat backdrop extends beyond ChatFrame1.  Exposed
--              because ElvUI insets ChatFrame1 inside LeftChatPanel by an amount
--              that varies with config, so a fixed margin lands 1px off grid frames.
P.ValuTools.customBG = {
	panels = {},
	chat = false,
	details = false,
	chatOffset = { top = 4, bottom = 4, left = 4, right = 4 },
}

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
	frame:SetTemplate("Transparent", nil, nil, true) -- forcePixelMode: no 1px outside border (see CreatePanel)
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
	-- forcePixelMode (4th arg) skips ElvUI's extra outer border, which in non-pixel
	-- mode is drawn 1px OUTSIDE the frame and made a panel placed at grid Y visually
	-- sit 1px off.  The frame's own 1px border stays inside the rect, so the panel's
	-- visible edge matches its mover/grid position exactly.
	frame:SetTemplate("Transparent", nil, nil, true)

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
-- Built-in backgrounds: Chat body + Details bars
-- Unlike the movable panels above, these attach a black ElvUI-transparent
-- backdrop behind external frames (the chat message body, and each Details!
-- window's bar rows).  Anchors are live relationships, so they follow the
-- target frame's moves/resizes automatically.
----------------------------------------------------------------
local chatBG
local detailsBGs = {} -- [instance] = backdrop frame

local function UpdateChatBG()
	local d = E.db.ValuTools.customBG
	local chat = _G.ChatFrame1
	if not (d and d.chat) or not chat then
		if chatBG then chatBG:Hide() end
		return
	end

	local leftPanel = _G.LeftChatPanel
	local parent = leftPanel or chat:GetParent() or E.UIParent
	if not chatBG then
		chatBG = CreateFrame("Frame", "VT_ChatBodyBG", parent, "BackdropTemplate")
		-- forcePixelMode so the border is drawn inside the frame (no 1px-outside
		-- border), matching the custom panels — otherwise the two don't line up at
		-- the same grid position.
		chatBG:SetTemplate("Transparent", nil, nil, true)
	else
		chatBG:SetParent(parent)
	end

	-- Cover the chat message body, extending beyond ChatFrame1 by the per-side
	-- offsets (tune these to line the backdrop's edges up with grid frames).
	-- PixelUtil snaps the edges to real pixels (ChatFrame1 isn't necessarily on grid).
	local o = d.chatOffset or {}
	local ot, ob, ol, orr = o.top or 4, o.bottom or 4, o.left or 4, o.right or 4
	chatBG:ClearAllPoints()
	if _G.PixelUtil then
		_G.PixelUtil.SetPoint(chatBG, "TOPLEFT", chat, "TOPLEFT", -ol, ot)
		_G.PixelUtil.SetPoint(chatBG, "BOTTOMRIGHT", chat, "BOTTOMRIGHT", orr, -ob)
	else
		chatBG:SetPoint("TOPLEFT", chat, "TOPLEFT", -ol, ot)
		chatBG:SetPoint("BOTTOMRIGHT", chat, "BOTTOMRIGHT", orr, -ob)
	end
	-- Sit behind the chat text: use the ElvUI panel's (backdrop) level when present,
	-- otherwise one below the chat frame.
	chatBG:SetFrameLevel(
		leftPanel and leftPanel:GetFrameLevel() or max(chat:GetFrameLevel() - 1, 0)
	)
	chatBG:Show()
end

-- Details bar rows draw a 1px "full border" OUTSIDE the row frame (DetailsFramework
-- CreateFullBorder anchors each edge texture just past the frame boundary), so each
-- visible bar is 1px larger than its frame on every side.  Outset the backdrop by
-- that amount so it covers the bars including their border instead of stopping 1px short.
local BAR_BORDER = 1

-- Anchor a Details backdrop to exactly the number of bars the window can show
-- (rows_fit_in_window) rather than the full window, which is sometimes taller.
-- bars_grow_direction: 1 = top_to_bottom (bar 1 at top), 2 = bottom_to_top.
local function AnchorDetailsBG(bg, instance)
	local rows = instance.rowframe
	local barras = instance.barras
	local n = instance.rows_fit_in_window
	local growUp = instance.bars_grow_direction == 2 -- bottom_to_top

	bg:ClearAllPoints()
	if n and n >= 1 and barras and barras[1] and barras[n] then
		-- Exact: span the topmost visible bar's top edge to the bottommost bar's
		-- bottom edge (the bar area only — excludes any spare window height),
		-- outset by the bars' outside border so the edges line up.
		local topBar = growUp and barras[n] or barras[1]
		local bottomBar = growUp and barras[1] or barras[n]
		bg:SetPoint("TOPLEFT", topBar, "TOPLEFT", -BAR_BORDER, BAR_BORDER)
		bg:SetPoint("TOPRIGHT", topBar, "TOPRIGHT", BAR_BORDER, BAR_BORDER)
		bg:SetPoint("BOTTOM", bottomBar, "BOTTOM", 0, -BAR_BORDER)
	elseif n and n >= 1 and instance.row_height and rows then
		-- Fallback: N rows tall, anchored to the end the bars grow from.
		bg:SetHeight(n * instance.row_height + BAR_BORDER * 2)
		if growUp then
			bg:SetPoint("BOTTOMLEFT", rows, "BOTTOMLEFT", -BAR_BORDER, -BAR_BORDER)
			bg:SetPoint("BOTTOMRIGHT", rows, "BOTTOMRIGHT", BAR_BORDER, -BAR_BORDER)
		else
			bg:SetPoint("TOPLEFT", rows, "TOPLEFT", -BAR_BORDER, BAR_BORDER)
			bg:SetPoint("TOPRIGHT", rows, "TOPRIGHT", BAR_BORDER, BAR_BORDER)
		end
	elseif rows then
		bg:SetAllPoints(rows)
	end
end

-- Fill + explicit 1px border textures (NOT an ElvUI template border): a template
-- edge sitting on the Details bars' fractional-pixel positions can vanish (the
-- missing bottom border).  Plain color textures anchored to the frame edges always
-- render.  Because the frame is outset 1px onto the bars' own outside border, these
-- edges overlap the bars' borders into a single clean square instead of doubling.
local function StyleDetailsBG(bg)
	if not bg.vtFill then
		bg.vtFill = bg:CreateTexture(nil, "BACKGROUND")
		bg.vtFill:SetAllPoints(bg)
		bg.vtBorders = {}
		for _, edge in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
			bg.vtBorders[edge] = bg:CreateTexture(nil, "BORDER")
		end
	end

	local c = E.media.backdropfadecolor
	bg.vtFill:SetColorTexture(c and c[1] or 0, c and c[2] or 0, c and c[3] or 0, c and c[4] or 0.7)

	local bc = E.media.bordercolor
	local br, bgg, bb = bc and bc[1] or 0, bc and bc[2] or 0, bc and bc[3] or 0
	for _, t in pairs(bg.vtBorders) do
		t:SetColorTexture(br, bgg, bb, 1)
	end

	local topB, botB, leftB, rightB =
		bg.vtBorders.TOP, bg.vtBorders.BOTTOM, bg.vtBorders.LEFT, bg.vtBorders.RIGHT
	topB:ClearAllPoints()
	topB:SetPoint("TOPLEFT", bg)
	topB:SetPoint("TOPRIGHT", bg)
	topB:SetHeight(BAR_BORDER)
	botB:ClearAllPoints()
	botB:SetPoint("BOTTOMLEFT", bg)
	botB:SetPoint("BOTTOMRIGHT", bg)
	botB:SetHeight(BAR_BORDER)
	leftB:ClearAllPoints()
	leftB:SetPoint("TOPLEFT", bg)
	leftB:SetPoint("BOTTOMLEFT", bg)
	leftB:SetWidth(BAR_BORDER)
	rightB:ClearAllPoints()
	rightB:SetPoint("TOPRIGHT", bg)
	rightB:SetPoint("BOTTOMRIGHT", bg)
	rightB:SetWidth(BAR_BORDER)
end

local function UpdateDetailsBG()
	local Details = _G.Details
	local d = E.db.ValuTools.customBG
	if not (d and d.details) or not Details or not Details.GetAllInstances then
		for _, bg in pairs(detailsBGs) do
			bg:Hide()
		end
		return
	end

	local ok, instances = pcall(Details.GetAllInstances, Details)
	if not ok or type(instances) ~= "table" then return end

	for _, instance in ipairs(instances) do
		local base = instance and instance.baseframe
		local rows = instance and instance.rowframe
		if base and rows then
			local bg = detailsBGs[instance]
			if not bg then
				bg = CreateFrame("Frame", nil, base, "BackdropTemplate")
				StyleDetailsBG(bg)
				detailsBGs[instance] = bg
			end
			bg:SetParent(base)
			-- Below the bar rows (child of baseframe, which sits under rowframe's rows).
			bg:SetFrameLevel(max(base:GetFrameLevel(), 0))
			AnchorDetailsBG(bg, instance)
			bg:SetShown(base:IsShown())
		elseif detailsBGs[instance] then
			detailsBGs[instance]:Hide()
		end
	end
end

local function UpdateBuiltins()
	UpdateChatBG()
	UpdateDetailsBG()
end

-- Details rebuilds/resizes its windows dynamically (new windows, changed
-- rows_fit_in_window).  Run a light ticker while the Details background is on so
-- those changes are picked up; nothing is needed for chat (its anchors are live).
local builtinTicker
local function UpdateBuiltinTicker()
	local d = E.db.ValuTools.customBG
	local want = d and d.details
	if want and not builtinTicker then
		builtinTicker = C_Timer.NewTicker(3, UpdateDetailsBG)
	elseif not want and builtinTicker then
		builtinTicker:Cancel()
		builtinTicker = nil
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
					values = {
						BACKGROUND = "Background",
						LOW = "Low",
						MEDIUM = "Medium",
						HIGH = "High",
					},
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

	update = function()
		UpdateAllPanels()
		UpdateBuiltins()
		UpdateBuiltinTicker()
	end,

	options = function(args)
		if not (args.appearance and args.appearance.args) then return end
		args.appearance.args.customBG = {
			order = 2,
			type = "group",
			name = "Custom Backgrounds",
			args = {
				-- ── Built-in backgrounds ──────────────────────────────
				builtinHeader = { order = 0, type = "header", name = "Built-in Backgrounds" },
				builtinDesc = {
					order = 0.1,
					type = "description",
					name = "Black backdrops that attach to existing frames.\n",
				},
				chatBG = {
					order = 0.2,
					type = "toggle",
					name = "Chat Background",
					desc = "Adds a black backdrop behind the chat message body (ChatFrame1).",
					get = function() return E.db.ValuTools.customBG.chat end,
					set = function(_, v)
						E.db.ValuTools.customBG.chat = v
						UpdateChatBG()
					end,
				},
				chatOffsetTop = {
					order = 0.21,
					type = "range",
					name = "Chat: Top Offset",
					desc = "Pixels the chat backdrop extends above ChatFrame1. Nudge to align its edge with grid frames.",
					min = -10,
					max = 20,
					step = 1,
					disabled = function() return not E.db.ValuTools.customBG.chat end,
					get = function() return E.db.ValuTools.customBG.chatOffset.top end,
					set = function(_, v)
						E.db.ValuTools.customBG.chatOffset.top = v
						UpdateChatBG()
					end,
				},
				chatOffsetBottom = {
					order = 0.22,
					type = "range",
					name = "Chat: Bottom Offset",
					desc = "Pixels the chat backdrop extends below ChatFrame1. Increase by 1 if the backdrop sits 1px too high.",
					min = -10,
					max = 20,
					step = 1,
					disabled = function() return not E.db.ValuTools.customBG.chat end,
					get = function() return E.db.ValuTools.customBG.chatOffset.bottom end,
					set = function(_, v)
						E.db.ValuTools.customBG.chatOffset.bottom = v
						UpdateChatBG()
					end,
				},
				chatOffsetLeft = {
					order = 0.23,
					type = "range",
					name = "Chat: Left Offset",
					desc = "Pixels the chat backdrop extends left of ChatFrame1.",
					min = -10,
					max = 20,
					step = 1,
					disabled = function() return not E.db.ValuTools.customBG.chat end,
					get = function() return E.db.ValuTools.customBG.chatOffset.left end,
					set = function(_, v)
						E.db.ValuTools.customBG.chatOffset.left = v
						UpdateChatBG()
					end,
				},
				chatOffsetRight = {
					order = 0.24,
					type = "range",
					name = "Chat: Right Offset",
					desc = "Pixels the chat backdrop extends right of ChatFrame1.",
					min = -10,
					max = 20,
					step = 1,
					disabled = function() return not E.db.ValuTools.customBG.chat end,
					get = function() return E.db.ValuTools.customBG.chatOffset.right end,
					set = function(_, v)
						E.db.ValuTools.customBG.chatOffset.right = v
						UpdateChatBG()
					end,
				},
				detailsBG = {
					order = 0.3,
					type = "toggle",
					name = "Details Background",
					desc = "Adds a black backdrop behind each Details! window's bar rows, sized to exactly the number of bars the window can show.",
					get = function() return E.db.ValuTools.customBG.details end,
					set = function(_, v)
						E.db.ValuTools.customBG.details = v
						UpdateDetailsBG()
						UpdateBuiltinTicker()
					end,
				},

				-- ── Movable panels ────────────────────────────────────
				header = { order = 3, type = "header", name = "Custom Background Panels" },
				desc = {
					order = 4,
					type = "description",
					name = "Create movable background panels with ElvUI styling. Position them with /moveui.\n",
				},
				newName = {
					order = 5,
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
		optionsRef = args.appearance.args.customBG.args
		BuildPanelArgs()
	end,
})
