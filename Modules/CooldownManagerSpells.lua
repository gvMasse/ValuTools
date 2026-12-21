local E, _, _, _, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Edits what Blizzard's Cooldown Manager tracks (lists, order, layouts) from our options.
-- Changing the live CooldownViewerSettings objects from addon code would taint the viewers, so all
-- edits happen on a private copy built from Blizzard's own mixins. Apply writes that copy with
-- C_CooldownViewer.SetLayoutData and reloads, and Blizzard reads it back at load.

local C_CooldownViewer = C_CooldownViewer
local ipairs, next, pairs, pcall, tostring = ipairs, next, pairs, pcall, tostring
local ceil, floor, max = math.ceil, math.floor, math.max
local GetTime, InCombatLockdown = GetTime, InCombatLockdown

G.ValuTools = G.ValuTools or {}
G.ValuTools.cdmLayoutBackup = {} -- ["Name-Realm"] = layout data before our last write

local STARTER = 0 -- Blizzard's id for "no layout, use the defaults"
local QUESTION_MARK = 134400

local Spells = {}
VT.CooldownManagerSpells = Spells

local showUnlearned = false
local charKey = E.myname .. "-" .. E.myrealm

local function Report(msg) E:Print("|cffff0000ValuTools:|r Cooldown Manager: " .. msg) end

local function Backups()
	E.global.ValuTools.cdmLayoutBackup = E.global.ValuTools.cdmLayoutBackup or {}
	return E.global.ValuTools.cdmLayoutBackup
end

----------------------------------------------------------------
-- Private copy of the layouts
----------------------------------------------------------------
local model -- { manager, provider, serializer, source, spec }
local dirty = false
local checkedAt
local rows = {} -- [list key] = cooldown IDs, in display order

local function BuildModel(source, spec)
	local manager = CreateFromMixins(CooldownViewerLayoutManagerMixin)
	local provider = CreateFromMixins(CooldownViewerSettingsDataProviderMixin)
	local serializer = CreateFromMixins(CooldownViewerDataStoreSerializationMixin)
	-- Both fire global events that the live viewers listen to: the copy must stay silent.
	manager.NotifyListeners = E.noop
	manager.SetHasPendingChanges = E.noop
	local storage = {
		GetSerializedData = function() return source end,
		SetSerializedData = E.noop,
		ClearSerializedData = E.noop,
	}
	manager:Init(provider, serializer)
	serializer:Init(manager, storage)
	provider:SetLayoutManager(manager) -- not provider:Init, which registers events
	manager:SwitchToBestLayoutForSpec()
	return {
		manager = manager,
		provider = provider,
		serializer = serializer,
		source = source,
		spec = spec,
	}
end

local function Discard()
	model, dirty, checkedAt = nil, false, nil
	wipe(rows)
end

local failedSource -- layout data that could not be read: reported once, not on every redraw

local function Rebuild(source, spec)
	if dirty then Report("your specialization changed, unsaved edits were discarded.") end
	dirty = false
	local ok, result = pcall(BuildModel, source, spec)
	model = ok and result or nil
	failedSource = not ok and source or nil
	if not ok then Report("could not read the layouts: " .. tostring(result)) end
end

local function IsStale(source, spec)
	if not model then return source ~= failedSource end
	return model.spec ~= spec or (not dirty and model.source ~= source)
end

-- Every option getter goes through here; the checks run once per frame.
local function Model()
	local now = GetTime()
	if checkedAt == now then return model end
	checkedAt = now
	wipe(rows)
	local source = C_CooldownViewer.GetLayoutData()
	local spec = CooldownViewerUtil.GetCurrentClassAndSpecTag()
	if not source or not spec then
		model = nil
		return nil
	end
	if IsStale(source, spec) then Rebuild(source, spec) end
	if model then model.provider:MarkDirty() end -- talents may have changed what is known
	return model
end

local function Refresh() E.Libs.AceConfigRegistry:NotifyChange("ElvUI") end

-- Runs fn(model) on the copy. fn returns an error text, or nothing when the edit went through.
local function Edit(fn)
	local m = Model()
	if not m then return end
	local ok, problem = pcall(fn, m)
	if ok and not problem then
		dirty = true
	else
		Report(tostring(problem))
		if not ok then Discard() end -- half-done edit: start again from the saved data
	end
	if model then model.provider:MarkDirty() end
	wipe(rows)
	Refresh()
end

----------------------------------------------------------------
-- Writing
----------------------------------------------------------------
local function WriteAndReload(data)
	Backups()[charKey] = C_CooldownViewer.GetLayoutData()
	C_CooldownViewer.SetLayoutData(data)
	if C_CooldownViewer.GetLayoutData() ~= data then
		Report("the game didn't keep the new layouts as sent, so nothing was reloaded.")
		return
	end
	C_UI.Reload()
end

-- What stops us from writing right now, if anything.
local function WriteProblem()
	if InCombatLockdown() then return "leave combat first." end
	-- closing that window would save its own copy over ours
	if CooldownViewerSettings and CooldownViewerSettings:IsShown() then
		return "close Blizzard's Cooldown Manager window first."
	end
end

local function Apply()
	local m = Model()
	if not m or not dirty then return end
	local problem = WriteProblem()
	if problem then return Report(problem) end
	if C_CooldownViewer.GetLayoutData() ~= m.source then
		Report(
			"the layouts were changed elsewhere since you started. Your edits here were discarded."
		)
		Discard()
		return Refresh()
	end
	local ok, data = pcall(m.serializer.SerializeLayouts, m.serializer)
	if ok then
		WriteAndReload(data)
	else
		Report("could not save: " .. tostring(data))
	end
end

local function RestoreBackup()
	local problem = WriteProblem()
	if problem then return Report(problem) end
	if Backups()[charKey] then WriteAndReload(Backups()[charKey]) end
end

-- Blizzard saves its edits when its window closes: show them here right away.
local function OnBlizzardWindowClosed()
	if dirty and model and C_CooldownViewer.GetLayoutData() ~= model.source then
		Report(
			"the layouts were changed in Blizzard's window. Your unsaved edits here were discarded."
		)
		Discard()
	end
	checkedAt = nil
	Refresh()
end
EventRegistry:RegisterCallback("CooldownViewerSettings.OnHide", OnBlizzardWindowClosed, Spells)

----------------------------------------------------------------
-- Lists
----------------------------------------------------------------
-- Blizzard only lets a spell move inside its own side (cooldowns or buffs). Hidden lists have no
-- strip: their spells are offered by the + button.
local LISTS, HIDDEN, listByCategory

local function BuildLists()
	local cat = Enum.CooldownViewerCategory
	HIDDEN = { cat.HiddenActive, cat.HiddenPassive }
	LISTS = {
		{ key = "essential", side = 1, name = "Essential", cats = { cat.Essential } },
		{ key = "utility", side = 1, name = "Utility", cats = { cat.Utility } },
		{ key = "buffs", side = 2, name = "Tracked Buffs", cats = { cat.TrackedBuff } },
		{ key = "bars", side = 2, name = "Tracked Bars", cats = { cat.TrackedBar } },
		{
			key = "hiddenCooldowns",
			side = 1,
			hidden = true,
			name = "Not shown",
			cats = { HIDDEN[1] },
		},
		{ key = "hiddenBuffs", side = 2, hidden = true, name = "Not shown", cats = { HIDDEN[2] } },
		{
			key = "itemCooldowns",
			side = 1,
			hidden = true,
			items = true,
			name = "Items",
			cats = { cat.EquipSlotEssential, cat.SpecAgnosticEssential },
		},
		{
			key = "itemBuffs",
			side = 2,
			hidden = true,
			items = true,
			name = "Items",
			cats = { cat.EquipSlotTracked, cat.SpecAgnosticTracked },
		},
	}
	listByCategory = {}
	for _, list in ipairs(LISTS) do
		LISTS[list.key] = list
		for _, category in ipairs(list.cats) do
			listByCategory[category] = list
		end
	end
end

-- One pass sorts every tracked spell into its list.
local function FillRows(provider)
	for _, list in ipairs(LISTS) do
		rows[list.key] = {}
	end
	for _, id in ipairs(provider:GetOrderedCooldownIDs()) do
		local info = provider:GetCooldownInfoForID(id)
		local list = listByCategory[info.category]
		if list and (info.isKnown or showUnlearned) then
			local ids = rows[list.key]
			ids[#ids + 1] = id
		end
	end
end

local function Rows(listKey)
	local m = Model()
	if not m then return end
	if not next(rows) then FillRows(m.provider) end
	return rows[listKey]
end

local itemData -- Blizzard's item mixin, only for its potion / healthstone names and icons
local function SharedCooldownText(info)
	itemData = itemData or CreateFromMixins(CooldownViewerItemDataMixin)
	itemData.cooldownInfo = info
	local ok, name = pcall(itemData.GetSpellCategoryTooltipTitle, itemData)
	local _, icon = pcall(itemData.GetSpellCategoryIcon, itemData)
	return ok and name, ok and icon
end

local function SpellID(info)
	return info.overrideTooltipSpellID or info.overrideSpellID or info.spellID
end

local function EquipmentText(slot)
	local itemID = GetInventoryItemID("player", slot)
	local name = itemID and C_Item.GetItemNameByID(itemID)
	return name or ("Item slot " .. slot), GetInventoryItemTexture("player", slot)
end

local function NameAndIcon(info)
	if info.equipSlot then return EquipmentText(info.equipSlot) end
	if info.spellCategoryID then
		local name, icon = SharedCooldownText(info)
		if name then return name, icon end
	end
	local id = SpellID(info)
	if not id then return "Cooldown " .. info.cooldownID end
	return C_Spell.GetSpellName(id) or ("Spell " .. id), (C_Spell.GetSpellTexture(id))
end

----------------------------------------------------------------
-- Spell edits
----------------------------------------------------------------
local function StatusText(status)
	local codes = Enum.CooldownLayoutStatus
	if status == codes.Success then return end
	if status == codes.AttemptToModifyDefaultLayoutWouldCreateTooManyLayouts then
		return "you already have the maximum number of layouts. Pick or delete one in Layouts first."
	end
	return "the change was refused (code " .. tostring(status) .. ")."
end

-- Puts a spell in a list, before or after anchorID (nil: at the end).
local function PlaceSpell(id, listKey, anchorID, after)
	Edit(function(m)
		local ids = Rows(listKey)
		if not anchorID then
			anchorID, after = ids[#ids], true
		end
		if not anchorID then
			return StatusText(m.provider:SetCooldownToCategory(id, LISTS[listKey].cats[1]))
		end
		local order = m.provider:GetOrderedCooldownIDs()
		local from, to = tIndexOf(order, id), tIndexOf(order, anchorID)
		return StatusText(m.provider:ChangeOrderIndex(from, to, after and 1 or 0)) -- also moves it to that list
	end)
end

local function HideSpell(id)
	Edit(function(m)
		local default = m.provider:GetCooldownDefaults(id).category
		local home = listByCategory[default]
		-- trinkets and potions go back to their own hidden list
		return StatusText(
			m.provider:SetCooldownToCategory(id, home.items and default or HIDDEN[home.side])
		)
	end)
end

----------------------------------------------------------------
-- Icon strip (options widget): one list as icons, with a + button at the end
----------------------------------------------------------------
local WIDGET = "VT_CooldownSpellStrip"
local ICON_SIZE, ICON_GAP, LABEL_HEIGHT = 32, 4, 20

local strips = {} -- [strip] = true while it is on screen
local drag -- the icon that follows the cursor, created on the first drag

local function SpellInfo(id) return model and model.provider:GetCooldownInfoForID(id) end

local function ShowSpellTooltip(owner, id)
	local info = SpellInfo(id)
	if not info then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	local spellID = SpellID(info)
	if info.equipSlot and GetInventoryItemID("player", info.equipSlot) then
		GameTooltip:SetInventoryItem("player", info.equipSlot)
	elseif spellID and not info.spellCategoryID then
		GameTooltip:SetSpellByID(spellID)
	else
		GameTooltip:SetText((NameAndIcon(info)))
	end
	if not info.isKnown then
		GameTooltip:AddLine("Not learned with your current talents", 1, 0.3, 0.3)
	end
	GameTooltip:AddLine("Drag to move, right-click to remove", 0.5, 0.8, 1)
	GameTooltip:Show()
end

local function AddMenuSection(root, list, listKey)
	local ids = Rows(list.key)
	if not ids or #ids == 0 then return false end
	root:CreateTitle(list.name)
	for _, id in ipairs(ids) do
		local name, icon = NameAndIcon(SpellInfo(id))
		if not SpellInfo(id).isKnown then name = "|cff808080" .. name .. "|r" end
		local text = ("|T%s:18:18:0:0:64:64:5:59:5:59|t %s"):format(icon or QUESTION_MARK, name)
		root:CreateButton(text, function() PlaceSpell(id, listKey) end)
	end
	return true
end

-- Everything Blizzard allows in this list: hidden spells first, then those of the other list.
local function AddMenuLists(listKey)
	local hidden, shown = {}, {}
	for _, list in ipairs(LISTS) do
		if list.side == LISTS[listKey].side and list.key ~= listKey then
			tinsert(list.hidden and hidden or shown, list)
		end
	end
	tAppendAll(hidden, shown)
	return hidden
end

-- Blizzard's menus take their layer from their owner, and the button's own layer put them behind
-- the options window. This invisible owner sits above it, and hides (closing the menu) with it.
local menuOwner
local function MenuOwner(button)
	menuOwner = menuOwner or CreateFrame("Frame")
	menuOwner:SetParent(button)
	menuOwner:SetAllPoints(button)
	menuOwner:SetFrameStrata("TOOLTIP")
	menuOwner:SetFrameLevel(5000)
	return menuOwner
end

local function OpenAddMenu(button, listKey)
	if not Model() then return end
	MenuUtil.CreateContextMenu(MenuOwner(button), function(_, root)
		root:SetScrollMode(400)
		local any = false
		for _, list in ipairs(AddMenuLists(listKey)) do
			any = AddMenuSection(root, list, listKey) or any
		end
		if not any then root:CreateTitle("Nothing left to add") end
	end)
end

-- Where the cursor would drop the dragged spell: strip, icon under the cursor, after it or not.
local function DropTarget()
	for strip in pairs(strips) do
		if LISTS[strip.listKey].side == drag.side and strip.frame:IsMouseOver() then
			for i = 1, strip.count do
				local button = strip.buttons[i]
				if button:IsMouseOver(0, 0, -ICON_GAP / 2, ICON_GAP / 2) then
					local x = GetCursorPosition() / button:GetEffectiveScale()
					return strip, button, x > button:GetCenter()
				end
			end
			return strip, strip.buttons[strip.count], true
		end
	end
end

local function MoveDragIcon(button, after)
	local x, y = GetCursorPosition()
	local scale = drag:GetEffectiveScale()
	drag:ClearAllPoints()
	drag:SetPoint("CENTER", E.UIParent, "BOTTOMLEFT", x / scale, y / scale)
	drag.marker:SetShown(button ~= nil)
	if button then
		drag.marker:ClearAllPoints()
		if after then
			drag.marker:SetPoint("CENTER", button, "RIGHT", ICON_GAP / 2, 0)
		else
			drag.marker:SetPoint("CENTER", button, "LEFT", -ICON_GAP / 2, 0)
		end
	end
end

local function UpdateDrag()
	local strip, button, after = DropTarget()
	if IsMouseButtonDown("LeftButton") then return MoveDragIcon(button, after) end
	drag:Hide()
	local anchorID = button and button.id
	if strip and anchorID ~= drag.id then PlaceSpell(drag.id, strip.listKey, anchorID, after) end
end

local function CreateDrag()
	drag = CreateFrame("Frame", nil, E.UIParent)
	drag:SetFrameStrata("TOOLTIP")
	drag:SetSize(ICON_SIZE, ICON_SIZE)
	drag.icon = drag:CreateTexture(nil, "ARTWORK")
	drag.icon:SetAllPoints()
	drag.icon:SetTexCoord(unpack(E.TexCoords))
	drag.icon:SetAlpha(0.8)
	drag.marker = drag:CreateTexture(nil, "OVERLAY")
	drag.marker:SetSize(2, ICON_SIZE + 4)
	drag.marker:SetColorTexture(0.3, 0.85, 0.8)
	drag:SetScript("OnUpdate", UpdateDrag)
end

local function StartDrag(button)
	local info = button.id and SpellInfo(button.id)
	if not info then return end
	if not drag then CreateDrag() end
	drag.id, drag.side = button.id, listByCategory[info.category].side
	drag.icon:SetTexture(button.icon:GetTexture())
	GameTooltip:Hide()
	drag:Show()
end

local function ClickButton(button, mouse)
	GameTooltip:Hide()
	if not button.id then
		OpenAddMenu(button, button.strip.listKey)
	elseif mouse == "RightButton" then
		HideSpell(button.id)
	end
end

local function EnterButton(button)
	if drag and drag:IsShown() then return end
	button:SetBackdropBorderColor(unpack(E.media.rgbvaluecolor))
	if button.id then
		ShowSpellTooltip(button, button.id)
	else
		GameTooltip:SetOwner(button, "ANCHOR_TOP")
		GameTooltip:SetText("Add a spell")
		GameTooltip:Show()
	end
end

local function LeaveButton(button)
	button:SetBackdropBorderColor(unpack(E.media.bordercolor))
	GameTooltip:Hide()
end

local function GetStripButton(strip, index)
	local button = strip.buttons[index]
	if button then return button end
	button = CreateFrame("Button", nil, strip.frame, "BackdropTemplate")
	button:SetSize(ICON_SIZE, ICON_SIZE)
	button:SetTemplate()
	button.strip = strip
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetScript("OnClick", ClickButton)
	button:SetScript("OnDragStart", StartDrag)
	button:SetScript("OnEnter", EnterButton)
	button:SetScript("OnLeave", LeaveButton)
	strip.buttons[index] = button
	return button
end

-- id nil: the + button
local function FillStripButton(button, id)
	button.id = id
	local icon, inset = button.icon, id and E.Border or ICON_SIZE / 4
	icon:ClearAllPoints()
	icon:SetPoint("TOPLEFT", inset, -inset)
	icon:SetPoint("BOTTOMRIGHT", -inset, inset)
	local info = id and SpellInfo(id)
	if info then
		local _, texture = NameAndIcon(info)
		icon:SetTexture(texture or QUESTION_MARK)
		icon:SetTexCoord(unpack(E.TexCoords))
		icon:SetVertexColor(1, 1, 1)
		icon:SetDesaturated(not info.isKnown)
	else
		icon:SetTexture(E.Media.Textures.Plus)
		icon:SetTexCoord(0, 1, 0, 1)
		icon:SetVertexColor(0.3, 0.9, 0.4)
		icon:SetDesaturated(false)
	end
	button:Show()
end

local stripMethods = {}

function stripMethods:OnAcquire()
	self.count, self.columns = 0, nil
	strips[self] = nil
end

function stripMethods:OnRelease()
	strips[self], self.listKey = nil, nil
	for _, button in ipairs(self.buttons) do
		button:Hide()
	end
end

function stripMethods:SetLabel(text) self.label:SetText(text) end
function stripMethods:SetDisabled() end

-- The option's value is the key of the list to show.
function stripMethods:SetText(listKey)
	local ids = Rows(listKey) or {}
	self.listKey, self.count, self.columns = listKey, #ids, nil
	strips[self] = model and true or nil
	for i = 1, self.count do
		FillStripButton(GetStripButton(self, i), ids[i])
	end
	FillStripButton(GetStripButton(self, self.count + 1), nil)
	for i = self.count + 2, #self.buttons do
		self.buttons[i]:Hide()
	end
	self:OnWidthSet(self.frame:GetWidth())
end

function stripMethods:OnWidthSet(width)
	local step = ICON_SIZE + ICON_GAP
	local columns = max(floor((width + ICON_GAP) / step), 1)
	if columns == self.columns then return end
	self.columns = columns
	for i, button in ipairs(self.buttons) do
		local column, row = (i - 1) % columns, floor((i - 1) / columns)
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", column * step, -(LABEL_HEIGHT + row * step))
	end
	self:SetHeight(LABEL_HEIGHT + ceil((self.count + 1) / columns) * step + 6)
end

local function CreateStrip()
	local frame = CreateFrame("Frame", nil, E.UIParent)
	frame:Hide()
	local strip = { type = WIDGET, frame = frame, buttons = {}, count = 0 }
	strip.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	strip.label:SetPoint("TOPLEFT", 0, -2)
	for name, method in pairs(stripMethods) do
		strip[name] = method
	end
	return E.Libs.AceGUI:RegisterAsWidget(strip)
end
E.Libs.AceGUI:RegisterWidgetType(WIDGET, CreateStrip, 1)

----------------------------------------------------------------
-- Layouts
----------------------------------------------------------------
local function ActiveLayoutID()
	local m = Model()
	return m and m.manager:GetActiveLayoutID() or STARTER
end

local function LayoutValues()
	local values = { [STARTER] = "|cff52dccdStarter (Blizzard's defaults)|r" }
	local m = Model()
	if not m then return values end
	for id, layout in m.manager:EnumerateLayouts() do
		if CooldownManagerLayout_GetClassAndSpecTag(layout) == m.spec then
			values[id] = CooldownManagerLayout_GetName(layout)
		end
	end
	return values
end

local function SelectLayout(_, id)
	Edit(function(m)
		if id == STARTER then
			m.manager:UseDefaultLayout()
		else
			m.manager:SetActiveLayoutByID(id)
		end
	end)
end

local function CreateLayout(_, name)
	Edit(function(m)
		if m.manager:AreLayoutsFullyMaxed() then
			return "you already have the maximum number of layouts."
		end
		if not m.manager:IsValidLayoutName(name) then return "that layout name isn't allowed." end
		local active = m.manager:GetActiveLayout()
		local layout
		if active then
			layout = m.manager:ImportLayout(name, m.manager:CopyLayout(active))
		else
			layout = m.manager:AddLayout(name, m.spec)
		end
		m.manager:SetActiveLayout(layout)
	end)
end

local function RenameLayout(_, name)
	Edit(function(m)
		if not m.manager:IsValidLayoutName(name) then return "that layout name isn't allowed." end
		m.manager:RenameLayout(m.manager:GetActiveLayoutID(), name)
	end)
end

local function DeleteLayout()
	Edit(function(m)
		m.manager:RemoveLayout(m.manager:GetActiveLayoutID())
		m.manager:UseDefaultLayout()
	end)
end

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
local function SpellArgs()
	local args = {
		help = VT:OptDesc(
			"Drag an icon to move it, also between Essential and Utility or between Buffs and Bars. "
				.. "Right-click removes it, + adds one.\n",
			1
		),
		unlearned = VT:OptToggle(
			"Show Unlearned",
			"Also show spells you don't have with your current talents (in grey).",
			2,
			function() return showUnlearned end,
			function(_, value)
				showUnlearned = value
				wipe(rows)
			end
		),
	}
	for i, list in ipairs(LISTS) do
		if not list.hidden then
			args[list.key] = VT:OptInput(
				list.name,
				nil,
				10 + i,
				function() return list.key end,
				E.noop,
				{ dialogControl = WIDGET, width = "full" }
			)
		end
	end
	return args
end

local function LayoutArgs()
	local function noLayout() return ActiveLayoutID() == STARTER end
	return {
		active = VT:OptSelect(
			"Layout",
			"The layout this specialization uses. Blizzard's Cooldown Manager lists the same ones.",
			1,
			LayoutValues,
			ActiveLayoutID,
			SelectLayout,
			{ width = "double" }
		),
		create = VT:OptInput(
			"New Layout",
			"Type a name and press Enter: makes a copy of the current layout and selects it.",
			2,
			function() return "" end,
			CreateLayout
		),
		rename = VT:OptInput("Rename Layout", nil, 3, function()
			local id = ActiveLayoutID()
			return id ~= STARTER and LayoutValues()[id] or ""
		end, RenameLayout, { disabled = noLayout }),
		delete = VT:OptExecute("Delete Layout", nil, 4, DeleteLayout, {
			disabled = noLayout,
			confirm = function()
				return ("Delete '%s'?"):format(LayoutValues()[ActiveLayoutID()] or "")
			end,
		}),
		backupHeader = VT:OptHeader("Backup", 10),
		restore = VT:OptExecute(
			"Undo Last Apply",
			"Puts back this character's layouts as they were before the last Apply, and reloads.",
			11,
			RestoreBackup,
			{
				disabled = function() return not Backups()[charKey] end,
				confirm = function()
					return "Put back the layouts from before your last Apply? This reloads the interface."
				end,
			}
		),
	}
end

local function StatusLine()
	if not Model() then
		return "|cffff6060The Cooldown Manager's data isn't available right now.|r"
	end
	local name = LayoutValues()[ActiveLayoutID()] or ""
	local state = dirty and "|cffffd100Unsaved changes: press Apply & Reload to use them.|r"
		or "Changes are used after Apply & Reload."
	return ("Layout: %s\n%s"):format(name, state)
end

function Spells.Options(order)
	local group = { order = order, type = "group", name = "Spells", childGroups = "tab", args = {} }
	if not (CooldownViewerLayoutManagerMixin and CooldownViewerDataStoreSerializationMixin) then
		group.args.missing =
			VT:OptDesc("Blizzard's Cooldown Manager isn't loaded, or changed in this patch.", 1)
		return group
	end
	BuildLists()
	local function clean() return not dirty end
	group.args = {
		status = VT:OptDesc(StatusLine, 1),
		apply = VT:OptExecute(
			"Apply & Reload",
			"Saves your changes to Blizzard's Cooldown Manager and reloads the interface.",
			2,
			Apply,
			{ disabled = clean }
		),
		discard = VT:OptExecute("Discard Changes", nil, 3, function()
			Discard()
			Refresh()
		end, { disabled = clean }),
		spells = { order = 10, type = "group", name = "Tracked Spells", args = SpellArgs() },
		layouts = { order = 11, type = "group", name = "Layouts", args = LayoutArgs() },
	}
	return group
end
