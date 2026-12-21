local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local S = E:GetModule("Skins")
local LC = VT.LootCouncil

-- The Loot Council window: "My Loot" (answer for each item) and "Council" (everyone's answers,
-- votes). One window whatever protocol the lead uses; it only talks to LC (LootCouncilCore.lua).

local W = {}
LC.window = W

local WIDTH = 600
local ITEM_ROW_HEIGHT = 58
local MAX_ITEM_ROWS = 8
local CANDIDATE_ROW_HEIGHT = 20
local VISIBLE_CANDIDATES = 15

local frame
local tab = "loot" -- "loot" | "council"
local selected -- session shown in the council pane
local itemRows, candidateRows, sessionButtons = {}, {}, {}

local function Font(fs, size, justify)
	fs:FontTemplate(nil, size or 12)
	if justify then fs:SetJustifyH(justify) end
	return fs
end

local function Button(parent, text, width, height, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, height or 20)
	b:SetText(text)
	S:HandleButton(b)
	b:SetScript("OnClick", onClick)
	return b
end

local function ItemTooltip(owner, link)
	if not link then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetHyperlink(link)
	GameTooltip:Show()
end

local function ItemIcon(parent, size)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(size, size)
	b:SetTemplate()
	b.tex = b:CreateTexture(nil, "ARTWORK")
	b.tex:SetInside()
	b.tex:SetTexCoord(unpack(E.TexCoords))
	b:SetScript("OnEnter", function(self) ItemTooltip(self, self.link) end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	b:SetScript("OnClick", function(self)
		if self.link then HandleModifiedItemClick(self.link) end
	end)
	return b
end

local function SetIcon(icon, link, texture)
	icon.link = link
	if link or texture then
		icon.tex:SetTexture(texture or select(5, C_Item.GetItemInfoInstant(link)))
		icon:Show()
	else
		icon:Hide()
	end
end

local function ColorText(info, fallback)
	local text = info and info.text or fallback or "?"
	local c = info and info.color
	if type(c) ~= "table" then return text end
	return ("|cff%02x%02x%02x%s|r"):format(
		(c[1] or 1) * 255,
		(c[2] or 1) * 255,
		(c[3] or 1) * 255,
		text
	)
end

local function DiffText(diff)
	if type(diff) ~= "number" then return "" end
	if diff > 0 then return ("|cff40ff40+%d|r"):format(diff) end
	if diff < 0 then return ("|cffff5050%d|r"):format(diff) end
	return "0"
end

---------------------------------------------------------------------------
-- My Loot rows
---------------------------------------------------------------------------
local function CreateItemRow(parent, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(WIDTH - 20, ITEM_ROW_HEIGHT)
	row:SetPoint("TOPLEFT", 10, -((index - 1) * (ITEM_ROW_HEIGHT + 4)))
	row:SetTemplate()

	row.icon = ItemIcon(row, 38)
	row.icon:SetPoint("TOPLEFT", 6, -6)

	row.name = Font(row:CreateFontString(nil, "OVERLAY"), 13, "LEFT")
	row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 0)
	row.name:SetWidth(330)
	row.name:SetWordWrap(false)

	row.info = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	row.info:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
	row.info:SetPoint("RIGHT", row, "RIGHT", -8, 0)

	row.gear1 = ItemIcon(row, 18)
	row.gear1:SetPoint("TOPRIGHT", row, "TOPRIGHT", -30, -6)
	row.gear2 = ItemIcon(row, 18)
	row.gear2:SetPoint("RIGHT", row.gear1, "LEFT", -2, 0)
	row.info:SetPoint("RIGHT", row.gear2, "LEFT", -6, 0)

	row.buttons = {}
	row.note = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
	row.note:SetSize(130, 18)
	row.note:SetAutoFocus(false)
	row.note:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 8)
	row.note:SetScript("OnEscapePressed", row.note.ClearFocus)
	row.note:SetScript("OnEnterPressed", row.note.ClearFocus)
	S:HandleEditBox(row.note)
	row.noteLabel = Font(row:CreateFontString(nil, "OVERLAY"), 11, "RIGHT")
	row.noteLabel:SetPoint("RIGHT", row.note, "LEFT", -6, 0)
	row.noteLabel:SetText("Note")

	row.timer = CreateFrame("StatusBar", nil, row)
	row.timer:SetStatusBarTexture(E.media.normTex)
	row.timer:SetStatusBarColor(0.32, 0.86, 0.8, 0.8)
	row.timer:SetPoint("BOTTOMLEFT", 1, 1)
	row.timer:SetPoint("BOTTOMRIGHT", -1, 1)
	row.timer:SetHeight(2)
	return row
end

local function RowButton(row, i)
	local b = row.buttons[i]
	if not b then
		b = Button(
			row,
			"",
			70,
			20,
			function(self) LC:Respond(row.session, self.response, row.note:GetText()) end
		)
		row.buttons[i] = b
	end
	return b
end

local function FillItemRow(row, item, adapter)
	row.session = item.session
	SetIcon(row.icon, item.link, item.texture)
	row.name:SetText(item.link or "...")
	local g1, g2 = LC:GetGear(item.equipLoc)
	SetIcon(row.gear1, g1)
	SetIcon(row.gear2, g2)
	local diff = LC:IlvlDiff(item.link, item.ilvl, g1, g2)
	row.info:SetText(
		("%s  %s"):format(
			item.ilvl and ("ilvl " .. item.ilvl) or "",
			(g1 or g2) and DiffText(diff) or ""
		)
	)

	local list = {}
	if item.isRoll then
		list[1] = { text = _G.ROLL, response = "ROLL" }
		list[2] = { text = _G.PASS, response = "PASS" }
	else
		for i, button in ipairs(adapter:GetButtons(item)) do
			list[#list + 1] =
				{ text = button.text, response = i, info = adapter:GetResponseInfo(item, i) }
		end
		list[#list + 1] = { text = _G.PASS, response = "PASS" }
	end
	local x = 52
	for i, entry in ipairs(list) do
		local b = RowButton(row, i)
		b.response = entry.response
		b:SetText(entry.text or "?")
		local width = math.max(56, b:GetFontString():GetStringWidth() + 18)
		b:SetWidth(width)
		b:ClearAllPoints()
		b:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", x, 7)
		local c = entry.info and entry.info.color
		if type(c) == "table" then
			b:GetFontString():SetTextColor(c[1] or 1, c[2] or 1, c[3] or 1)
		else
			b:GetFontString():SetTextColor(1, 1, 1)
		end
		b:Show()
		x = x + width + 4
	end
	for i = #list + 1, #row.buttons do
		row.buttons[i]:Hide()
	end
	row.note:SetShown(not item.isRoll)
	row.noteLabel:SetShown(not item.isRoll)
	if row.lastSession ~= item.session then row.note:SetText(item.note or "") end
	row.lastSession = item.session
	row.item = item
	row:Show()
end

---------------------------------------------------------------------------
-- Council rows
---------------------------------------------------------------------------
local COLUMNS = {
	{ key = "name", title = _G.NAME, width = 100 },
	{ key = "response", title = "Answer", width = 120 },
	{ key = "ilvl", title = "ilvl", width = 40 },
	{ key = "diff", title = "Diff", width = 36 },
	{ key = "gear", title = "Gear", width = 44 },
	{ key = "roll", title = _G.ROLL, width = 36 },
	{ key = "votes", title = "Votes", width = 40 },
	{ key = "vote", title = "", width = 56 },
	{ key = "award", title = "", width = 56 },
	{ key = "note", title = "", width = 24 },
}

local function CreateCandidateRow(parent, index)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(WIDTH - 40, CANDIDATE_ROW_HEIGHT)
	row:SetPoint("TOPLEFT", 0, -((index - 1) * CANDIDATE_ROW_HEIGHT))
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	row.bg:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0)
	row.cells = {}
	local x = 4
	for _, col in ipairs(COLUMNS) do
		if col.key == "gear" then
			row.gear1 = ItemIcon(row, 16)
			row.gear1:SetPoint("LEFT", x, 0)
			row.gear2 = ItemIcon(row, 16)
			row.gear2:SetPoint("LEFT", row.gear1, "RIGHT", 2, 0)
		elseif col.key == "vote" then
			row.vote = Button(
				row,
				"Vote",
				col.width - 4,
				18,
				function(self) LC:Vote(selected, self.candidate) end
			)
			row.vote:SetPoint("LEFT", x, 0)
		elseif col.key == "award" then
			row.award = Button(row, "Award", col.width - 4, 18, function(self, mouse)
				if mouse == "RightButton" then
					return W:AwardMenu(self, selected, self.candidate)
				end
				LC:Award(selected, self.candidate)
			end)
			row.award:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			row.award:SetPoint("LEFT", x, 0)
		elseif col.key == "note" then
			row.noteIcon = CreateFrame("Frame", nil, row)
			row.noteIcon:SetSize(16, 16)
			row.noteIcon:SetPoint("LEFT", x, 0)
			local tex = row.noteIcon:CreateTexture(nil, "ARTWORK")
			tex:SetAllPoints()
			tex:SetAtlas("poi-workorders")
			row.noteIcon:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(self.note or "", 1, 1, 1, true)
				GameTooltip:Show()
			end)
			row.noteIcon:SetScript("OnLeave", GameTooltip_Hide)
		else
			local fs = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
			fs:SetPoint("LEFT", x, 0)
			fs:SetWidth(col.width - 4)
			fs:SetWordWrap(false)
			row.cells[col.key] = fs
		end
		x = x + col.width
	end
	-- Recent awards when hovering the name (RCLootCouncil's "more info").
	row.nameHover = CreateFrame("Frame", nil, row)
	row.nameHover:SetPoint("TOPLEFT", row.cells.name, "TOPLEFT")
	row.nameHover:SetPoint("BOTTOMRIGHT", row.cells.name, "BOTTOMRIGHT")
	row.nameHover:SetScript("OnEnter", function(self)
		if not (self.name and LC:DB().moreInfo) then return end
		local awards, total = LC:RecentAwards(self.name, 5)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(LC:ClassColoredName(self.name))
		if total == 0 then
			GameTooltip:AddLine("No awards in your loot history.", 0.7, 0.7, 0.7)
		else
			GameTooltip:AddLine(
				("%d awards in your loot history, latest:"):format(total),
				0.7,
				0.7,
				0.7
			)
			for _, e in ipairs(awards) do
				local c = type(e.color) == "table" and e.color or { 1, 1, 1 }
				GameTooltip:AddDoubleLine(
					e.lootWon or "?",
					("%s  %s"):format(e.response or "", e.date or ""),
					1,
					1,
					1,
					c[1],
					c[2],
					c[3]
				)
			end
		end
		GameTooltip:Show()
	end)
	row.nameHover:SetScript("OnLeave", GameTooltip_Hide)
	row.voters = CreateFrame("Frame", nil, row)
	row.voters:SetPoint("TOPLEFT", row.cells.votes, "TOPLEFT")
	row.voters:SetPoint("BOTTOMRIGHT", row.cells.votes, "BOTTOMRIGHT")
	row.voters:SetScript("OnEnter", function(self)
		if not self.list or #self.list == 0 then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Voters")
		for _, name in ipairs(self.list) do
			GameTooltip:AddLine(LC:ClassColoredName(name))
		end
		GameTooltip:Show()
	end)
	row.voters:SetScript("OnLeave", GameTooltip_Hide)
	return row
end

-- Answer buttons first (1, 2, 3...), then the rest, then by votes.
local function ResponseRank(response)
	if type(response) == "number" then return response end
	local order = {
		AWARDED = 0,
		PASS = 800,
		AUTOPASS = 801,
		TIMEOUT = 504,
		WAIT = 503,
		ANNOUNCED = 502,
		NOTHING = 506,
	}
	return order[response] or 500
end

local function SortedCandidates(item)
	local list = {}
	for name, c in pairs(item.candidates) do
		list[#list + 1] = { name = name, c = c }
	end
	table.sort(list, function(a, b)
		local ra, rb = ResponseRank(a.c.response), ResponseRank(b.c.response)
		if ra ~= rb then return ra < rb end
		if (a.c.votes or 0) ~= (b.c.votes or 0) then return (a.c.votes or 0) > (b.c.votes or 0) end
		return a.name < b.name
	end)
	return list
end

local function FillCandidateRow(row, item, entry, adapter)
	local name, c = entry.name, entry.c
	row.cells.name:SetText(LC:ClassColoredName(name, c.class))
	row.nameHover.name = name
	local info = adapter:GetResponseInfo(item, c.response)
	local responseText = ColorText(info, tostring(c.response))
	if item.awarded == name then responseText = "|cffffd100Awarded|r" end
	row.cells.response:SetText(responseText)
	row.cells.ilvl:SetText(type(c.ilvl) == "number" and ("%d"):format(c.ilvl) or "")
	row.cells.diff:SetText(DiffText(c.diff))
	SetIcon(row.gear1, c.gear1)
	SetIcon(row.gear2, c.gear2)
	row.cells.roll:SetText(c.roll and tostring(c.roll) or "")
	row.cells.votes:SetText((c.votes or 0) > 0 and tostring(c.votes) or "")
	local voters = {}
	for voter in pairs(c.voters or {}) do
		voters[#voters + 1] = voter
	end
	table.sort(voters)
	row.voters.list = voters
	row.vote.candidate = name
	row.vote:SetShown(LC:CanVoteFor(item, name))
	row.award.candidate = name
	row.award:SetShown(LC:LeadsSession() and item.awarded ~= name or false)
	row.vote:SetText(item.myVotes[name] and "Unvote" or "Vote")
	row.noteIcon.note = c.note
	row.noteIcon:SetShown(c.note and c.note ~= "")
	row:Show()
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function SavePosition()
	local point, _, relativePoint, x, y = frame:GetPoint()
	LC:DB().point = { point, relativePoint, x, y }
end

local function SelectTab(which)
	tab = which
	W:Refresh()
end

local function Build()
	frame = CreateFrame("Frame", "VT_LootCouncilFrame", E.UIParent)
	frame:SetSize(WIDTH, 200)
	frame:SetTemplate("Transparent")
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	frame:Hide()

	frame.title = Font(frame:CreateFontString(nil, "OVERLAY"), 14, "LEFT")
	frame.title:SetPoint("TOPLEFT", 10, -10)
	frame.title:SetText("|cff52dccdLoot|r |cffffd100Council|r")

	frame.lead = Font(frame:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	frame.lead:SetPoint("LEFT", frame.title, "RIGHT", 10, 0)

	frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	frame.close:SetPoint("TOPRIGHT", 2, 2)
	S:HandleCloseButton(frame.close)

	frame.historyTab = Button(frame, "History", 70, 20, function() SelectTab("history") end)
	frame.historyTab:SetPoint("TOPRIGHT", -28, -8)
	frame.leadTab = Button(frame, "Lead", 60, 20, function() SelectTab("lead") end)
	frame.leadTab:SetPoint("RIGHT", frame.historyTab, "LEFT", -4, 0)
	frame.councilTab = Button(frame, "Council", 70, 20, function() SelectTab("council") end)
	frame.councilTab:SetPoint("RIGHT", frame.leadTab, "LEFT", -4, 0)
	frame.lootTab = Button(frame, "My Loot", 70, 20, function() SelectTab("loot") end)
	frame.lootTab:SetPoint("RIGHT", frame.councilTab, "LEFT", -4, 0)

	W:BuildLead()
	W:BuildHistory()

	-- My Loot
	frame.loot = CreateFrame("Frame", nil, frame)
	frame.loot:SetPoint("TOPLEFT", 0, -38)
	frame.loot:SetPoint("TOPRIGHT", 0, -38)
	frame.loot:SetHeight(10)
	frame.empty = Font(frame.loot:CreateFontString(nil, "OVERLAY"), 12, "CENTER")
	frame.empty:SetPoint("TOP", 0, -10)
	frame.more = Font(frame.loot:CreateFontString(nil, "OVERLAY"), 11, "CENTER")

	-- Council
	frame.council = CreateFrame("Frame", nil, frame)
	frame.council:SetPoint("TOPLEFT", 0, -38)
	frame.council:SetPoint("TOPRIGHT", 0, -38)
	frame.council:SetHeight(10)

	frame.selectedName = Font(frame.council:CreateFontString(nil, "OVERLAY"), 13, "LEFT")
	frame.selectedName:SetPoint("TOPLEFT", 10, -40)
	frame.selectedName:SetWidth(WIDTH - 20)
	frame.selectedName:SetWordWrap(false)

	local header = CreateFrame("Frame", nil, frame.council)
	header:SetPoint("TOPLEFT", 10, -62)
	header:SetSize(WIDTH - 40, 16)
	local x = 4
	for _, col in ipairs(COLUMNS) do
		local fs = Font(header:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
		fs:SetPoint("LEFT", x, 0)
		fs:SetTextColor(1, 0.82, 0)
		fs:SetText(col.title)
		x = x + col.width
	end

	frame.scroll = CreateFrame("ScrollFrame", nil, frame.council, "UIPanelScrollFrameTemplate")
	frame.scroll:SetPoint("TOPLEFT", 10, -80)
	frame.scroll:SetSize(WIDTH - 40, VISIBLE_CANDIDATES * CANDIDATE_ROW_HEIGHT)
	S:HandleScrollBar(frame.scroll.ScrollBar)
	frame.list = CreateFrame("Frame", nil, frame.scroll)
	frame.list:SetSize(WIDTH - 40, 10)
	frame.scroll:SetScrollChild(frame.list)

	frame.notCouncil = Font(frame.council:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	frame.notCouncil:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 8)
	frame.notCouncil:SetText("|cff999999You are not on the council: you can watch, not vote.|r")

	local elapsed = 0
	frame:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < 0.1 then return end
		elapsed = 0
		W:Tick()
	end)

	W:ApplyScale()
	local p = LC:DB().point
	frame:ClearAllPoints()
	frame:SetPoint(p[1] or "CENTER", E.UIParent, p[2] or "CENTER", p[3] or 0, p[4] or 0)
end

function W:ApplyScale()
	if frame then frame:SetScale(LC:DB().scale or 1) end
end

-- Countdown bars. The "TIMEOUT" answer itself is sent by LootCouncilCore's ticker, window open or not.
function W:Tick()
	if tab ~= "loot" then return end
	local now = GetTime()
	for _, row in ipairs(itemRows) do
		local item = row:IsShown() and row.item
		if item and item.expires and not item.rolled then
			local total = (
				LC.session
				and LC.session.adapter.Timeout
				and LC.session.adapter:Timeout()
			) or 60
			local left = item.expires - now
			row.timer:SetMinMaxValues(0, total)
			row.timer:SetValue(math.max(0, left))
			row.timer:Show()
		else
			row.timer:Hide()
		end
	end
end

local function RefreshLoot(session)
	local pending = LC:PendingItems()
	local adapter = session and session.adapter
	for i, ses in ipairs(pending) do
		if i > MAX_ITEM_ROWS then break end
		itemRows[i] = itemRows[i] or CreateItemRow(frame.loot, i)
		FillItemRow(itemRows[i], session.items[ses], adapter)
	end
	for i = math.min(#pending, MAX_ITEM_ROWS) + 1, #itemRows do
		itemRows[i]:Hide()
	end
	local shown = math.min(#pending, MAX_ITEM_ROWS)
	frame.empty:SetShown(shown == 0)
	frame.empty:SetText(session and "Nothing left to answer." or "No loot session running.")
	frame.more:SetShown(#pending > MAX_ITEM_ROWS)
	frame.more:SetText(("+%d more after these"):format(#pending - MAX_ITEM_ROWS))
	frame.more:ClearAllPoints()
	frame.more:SetPoint("TOP", 0, -(shown * (ITEM_ROW_HEIGHT + 4)) - 2)
	local height =
		math.max(30, shown * (ITEM_ROW_HEIGHT + 4) + (#pending > MAX_ITEM_ROWS and 18 or 0))
	frame:SetHeight(38 + height + 8)
end

local function RefreshCouncil(session)
	local adapter = session and session.adapter
	local sessions = {}
	if session then
		for ses in pairs(session.items) do
			sessions[#sessions + 1] = ses
		end
	end
	table.sort(sessions)
	if not (selected and session and session.items[selected]) then selected = sessions[1] end

	for i, ses in ipairs(sessions) do
		local b = sessionButtons[i]
		if not b then
			b = ItemIcon(frame.council, 30)
			b:SetPoint("TOPLEFT", 10 + (i - 1) * 34, -2)
			b:SetScript("OnClick", function(self)
				if IsModifiedClick() then return HandleModifiedItemClick(self.link) end
				selected = self.session
				W:Refresh()
			end)
			sessionButtons[i] = b
		end
		local item = session.items[ses]
		b.session = ses
		SetIcon(b, item.link, item.texture)
		b:SetBackdropBorderColor(
			unpack(ses == selected and { 0.32, 0.86, 0.8 } or E.media.bordercolor)
		)
		b.tex:SetDesaturated(item.awarded and true or false)
	end
	for i = #sessions + 1, #sessionButtons do
		sessionButtons[i]:Hide()
	end

	local item = selected and session.items[selected]
	local list = item and SortedCandidates(item) or {}
	frame.selectedName:SetText(
		item and ((item.link or "...") .. (item.awarded and "  |cffffd100(awarded)|r" or ""))
			or "No loot session running."
	)
	for i, entry in ipairs(list) do
		candidateRows[i] = candidateRows[i] or CreateCandidateRow(frame.list, i)
		FillCandidateRow(candidateRows[i], item, entry, adapter)
	end
	for i = #list + 1, #candidateRows do
		candidateRows[i]:Hide()
	end
	frame.list:SetHeight(math.max(10, #list * CANDIDATE_ROW_HEIGHT))
	frame.notCouncil:SetShown(adapter and not adapter:CanVote() or false)
	frame:SetHeight(38 + 80 + VISIBLE_CANDIDATES * CANDIDATE_ROW_HEIGHT + 26)
end

---------------------------------------------------------------------------
-- Lead pane: the loot list (drop items on it), start / end the session, items to trade
---------------------------------------------------------------------------
local LEAD_ROWS = 10
local leadRows = {}

local function AddCursorItem()
	local kind, _, link = GetCursorInfo()
	if kind == "item" and link then
		LC:AddLeadItem(link, nil, true)
		ClearCursor()
	end
end

function W:BuildLead()
	local pane = CreateFrame("Frame", nil, frame)
	pane:SetPoint("TOPLEFT", 0, -38)
	pane:SetPoint("TOPRIGHT", 0, -38)
	pane:SetHeight(10)
	frame.leadPane = pane

	pane.drop = CreateFrame("Button", nil, pane)
	pane.drop:SetPoint("TOPLEFT", 10, 0)
	pane.drop:SetSize(WIDTH - 20, 34)
	pane.drop:SetTemplate()
	pane.drop.text = Font(pane.drop:CreateFontString(nil, "OVERLAY"), 12, "CENTER")
	pane.drop.text:SetPoint("CENTER")
	pane.drop.text:SetText(
		"|cff999999Drop an item here (or loot it in a raid) to add it to the loot list|r"
	)
	pane.drop:SetScript("OnReceiveDrag", AddCursorItem)
	pane.drop:SetScript("OnClick", AddCursorItem)

	for i = 1, LEAD_ROWS do
		local row = CreateFrame("Frame", nil, pane)
		row:SetSize(WIDTH - 20, 24)
		row:SetPoint("TOPLEFT", 10, -40 - (i - 1) * 26)
		row.icon = ItemIcon(row, 22)
		row.icon:SetPoint("LEFT", 0, 0)
		row.text = Font(row:CreateFontString(nil, "OVERLAY"), 12, "LEFT")
		row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.text:SetWidth(WIDTH - 230)
		row.text:SetWordWrap(false)
		row.remove = Button(row, "Remove", 70, 20, function()
			if row.later then
				LC:RemoveLater(row.index)
			else
				LC:RemoveLeadItem(row.index)
			end
		end)
		row.remove:SetPoint("RIGHT", 0, 0)
		row.move = Button(row, "Award Later", 90, 20, function()
			if row.later then
				LC:LaterToList(row.index)
			else
				local item = tremove(LC.leadItems, row.index)
				if item then LC:AddLater(item.link) end
			end
		end)
		row.move:SetPoint("RIGHT", row.remove, "LEFT", -4, 0)
		leadRows[i] = row
	end

	pane.status = Font(pane:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	pane.status:SetPoint("TOPLEFT", 10, -40 - LEAD_ROWS * 26 - 6)
	pane.status:SetWidth(WIDTH - 330)
	pane.start = Button(pane, "Start Session", 110, 22, function() LC:StartLeadSession() end)
	pane.start:SetPoint("TOPRIGHT", -10, -40 - LEAD_ROWS * 26 - 4)
	pane.stop = Button(pane, "End Session", 90, 22, function() LC:EndLeadSession() end)
	pane.stop:SetPoint("RIGHT", pane.start, "LEFT", -4, 0)
	-- Send your council list and answer buttons to your target (SimpleLootCouncil "config_offer").
	pane.offer = Button(pane, "Offer Settings", 100, 22, function()
		local slc = LC.adapters.slc
		local name = UnitExists("target")
			and UnitIsPlayer("target")
			and LC:NormalizeName(GetUnitName("target", true))
		if not (slc and name) or name == LC:PlayerName() then
			LC:Print(
				"Target a group member first: they get your council list and answer buttons (SimpleLootCouncil)."
			)
			return
		end
		slc:SendConfigOffer(name)
	end)
	pane.offer:SetPoint("RIGHT", pane.start, "LEFT", -98, 0)

	pane.trade = Font(pane:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	pane.trade:SetPoint("TOPLEFT", 10, -40 - LEAD_ROWS * 26 - 34)
	pane.trade:SetWidth(WIDTH - 20)
	pane.trade:SetJustifyV("TOP")
end

local function RefreshLead()
	local pane = frame.leadPane
	-- The loot list first, then the "award later" items (kept in your bags).
	local later = LC:LaterList()
	for i, row in ipairs(leadRows) do
		local item, isLater, index = LC.leadItems[i], false, i
		if not item then
			index = i - #LC.leadItems
			item, isLater = later[index], true
		end
		if item then
			row.index, row.later = index, isLater
			SetIcon(row.icon, item.link)
			local suffix = isLater and "  |cffffd100(award later)|r"
				or (item.owner and ("  |cff999999(" .. LC:ShortName(item.owner) .. ")|r") or "")
			row.text:SetText(item.link .. suffix)
			row.move:SetText(isLater and "To List" or "Award Later")
			row:Show()
		else
			row:Hide()
		end
	end
	local isLead = LC:IsLead()
	local adapter = LC:LeadAdapter()
	local requester = not isLead and LC:StartRequestAdapter()
	if requester then
		pane.status:SetText(
			"|cffffd100You are on the council:|r Start Session asks the lead to start it with these items."
		)
	elseif isLead then
		pane.status:SetText(
			("|cff40ff40You lead (%s).|r %d item(s) on the list%s"):format(
				adapter.label,
				#LC.leadItems,
				#LC.leadItems > LEAD_ROWS and (", " .. LEAD_ROWS .. " shown") or ""
			)
		)
	else
		pane.status:SetText(
			"|cff999999You aren't the loot master of this group (see Options > Loot Council > Lead).|r"
		)
	end
	pane.start:SetEnabled((isLead or requester) and #LC.leadItems > 0 and true or false)
	local slc = LC.adapters.slc
	pane.offer:SetShown(
		slc ~= nil and LC:IsSourceEnabled("slc") and (isLead or slc:IsCouncil()) and true or false
	)
	pane.start:SetText(LC:LeadsSession() and "Add to Session" or "Start Session")
	pane.stop:SetShown(LC:LeadsSession() and true or false)
	local lines = {}
	for _, entry in ipairs(LC:TradeQueue()) do
		local left = math.max(0, 7200 - (time() - entry.time))
		lines[#lines + 1] = ("%s  ->  %s  |cff999999(%dm left to trade)|r"):format(
			entry.link,
			LC:ClassColoredName(entry.winner),
			left / 60
		)
	end
	local text = #lines > 0
			and ("|cffffd100To trade|r (open a trade with the winner)\n" .. table.concat(
				lines,
				"\n"
			))
		or ""
	local textLines = #lines > 0 and (#lines + 1) or 0
	-- What the lead and council can still trade (SimpleLootCouncil shared bags).
	local bagLines = {}
	for owner, bag in pairs(LC.sharedBags or {}) do
		if owner ~= LC:PlayerName() and time() - bag.at < 7200 then
			for _, entry in ipairs(bag.items) do
				local link = type(entry) == "table"
					and type(entry.l) == "string"
					and (select(2, C_Item.GetItemInfo(entry.l)) or entry.l)
				if link then
					local left = math.max(0, (tonumber(entry.s) or 0) - (time() - bag.at))
					bagLines[#bagLines + 1] = ("%s  |cff999999%s, %dm left|r"):format(
						link,
						LC:ClassColoredName(owner),
						left / 60
					)
				end
			end
		end
	end
	if #bagLines > 0 then
		text = text
			.. (textLines > 0 and "\n\n" or "")
			.. "|cffffd100Tradeable in the council bags|r\n"
			.. table.concat(bagLines, "\n")
		textLines = textLines + (textLines > 0 and 2 or 1) + #bagLines
	end
	pane.trade:SetText(text)
	frame:SetHeight(38 + 40 + LEAD_ROWS * 26 + 40 + textLines * 13 + 10)
end

function W:AwardMenu(owner, ses, name)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(("Award to %s"):format(LC:ShortName(name)))
		root:CreateButton("For their answer", function() LC:Award(ses, name) end)
		local db = LC:LeadDB()
		for i = 1, db.numAwardReasons do
			root:CreateButton(db.awardReasons[i].text, function() LC:Award(ses, name, i) end)
		end
		root:CreateDivider()
		root:CreateTitle("This item")
		root:CreateButton("Random rolls for everyone", function() LC:RandomRolls(ses) end)
		root:CreateButton("Ask everyone to /roll", function() LC:RequestRolls(ses) end)
	end)
end

---------------------------------------------------------------------------
-- History pane
---------------------------------------------------------------------------
local HISTORY_ROWS = 20
local historyRows = {}

function W:BuildHistory()
	local pane = CreateFrame("Frame", nil, frame)
	pane:SetPoint("TOPLEFT", 0, -38)
	pane:SetPoint("TOPRIGHT", 0, -38)
	pane:SetHeight(10)
	frame.historyPane = pane
	pane.filter = CreateFrame("EditBox", nil, pane, "InputBoxTemplate")
	pane.filter:SetSize(160, 20)
	pane.filter:SetPoint("TOPLEFT", 16, 0)
	pane.filter:SetAutoFocus(false)
	S:HandleEditBox(pane.filter)
	pane.filter:SetScript("OnTextChanged", function() W:Refresh() end)
	pane.filter:SetScript("OnEscapePressed", pane.filter.ClearFocus)
	pane.filterLabel = Font(pane:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	pane.filterLabel:SetPoint("LEFT", pane.filter, "RIGHT", 6, 0)
	pane.filterLabel:SetText("|cff999999Filter: player, item, boss or answer|r")
	pane.csv = Button(pane, "Export CSV", 80, 20, function() LC:ShowExport(",") end)
	pane.csv:SetPoint("TOPRIGHT", -10, 0)
	pane.tsv = Button(pane, "Export TSV", 80, 20, function() LC:ShowExport("\t") end)
	pane.tsv:SetPoint("RIGHT", pane.csv, "LEFT", -4, 0)
	pane.scroll = CreateFrame("ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
	pane.scroll:SetPoint("TOPLEFT", 10, -26)
	pane.scroll:SetSize(WIDTH - 40, HISTORY_ROWS * 20)
	S:HandleScrollBar(pane.scroll.ScrollBar)
	pane.list = CreateFrame("Frame", nil, pane.scroll)
	pane.list:SetSize(WIDTH - 40, 10)
	pane.scroll:SetScrollChild(pane.list)
	pane.empty = Font(pane:CreateFontString(nil, "OVERLAY"), 12, "CENTER")
	pane.empty:SetPoint("TOP", 0, -36)
	pane.empty:SetText("No awards yet. The lead's awards (and synced histories) show here.")
end

local function HistoryRow(i)
	local row = historyRows[i]
	if row then return row end
	row = CreateFrame("Frame", nil, frame.historyPane.list)
	row:SetSize(WIDTH - 40, 20)
	row:SetPoint("TOPLEFT", 0, -(i - 1) * 20)
	row.date = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	row.date:SetPoint("LEFT", 4, 0)
	row.date:SetWidth(70)
	row.name = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	row.name:SetPoint("LEFT", 76, 0)
	row.name:SetWidth(90)
	row.icon = ItemIcon(row, 16)
	row.icon:SetPoint("LEFT", 168, 0)
	row.item = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	row.item:SetPoint("LEFT", 188, 0)
	row.item:SetWidth(220)
	row.item:SetWordWrap(false)
	row.response = Font(row:CreateFontString(nil, "OVERLAY"), 11, "LEFT")
	row.response:SetPoint("LEFT", 412, 0)
	row.response:SetWidth(140)
	row.response:SetWordWrap(false)
	historyRows[i] = row
	return row
end

local function RefreshHistory()
	local pane = frame.historyPane
	local list = {}
	local filter = strtrim(pane.filter:GetText() or ""):lower()
	local function Matches(name, e)
		if filter == "" then return true end
		for _, field in ipairs({ name, e.lootWon, e.boss, e.response, e.instance }) do
			if type(field) == "string" and field:lower():find(filter, 1, true) then return true end
		end
		return false
	end
	for name, entries in pairs(LC:History()) do
		for _, entry in ipairs(entries) do
			if Matches(name, entry) then
				list[#list + 1] =
					{ name = name, e = entry, key = (entry.date or "") .. (entry.time or "") }
			end
		end
	end
	table.sort(list, function(a, b) return a.key > b.key end)
	for i, h in ipairs(list) do
		if i > 200 then break end
		local row = HistoryRow(i)
		row.date:SetText(h.e.date or "")
		row.name:SetText(LC:ClassColoredName(h.name, h.e.class))
		SetIcon(row.icon, h.e.lootWon)
		row.item:SetText(h.e.lootWon or "?")
		local c = h.e.color
		row.response:SetText(
			ColorText(
				{ text = h.e.response, color = type(c) == "table" and c or nil },
				h.e.response
			)
		)
		row:Show()
	end
	for i = math.min(#list, 200) + 1, #historyRows do
		historyRows[i]:Hide()
	end
	pane.list:SetHeight(math.max(10, math.min(#list, 200) * 20))
	pane.empty:SetShown(#list == 0)
	frame:SetHeight(38 + 26 + HISTORY_ROWS * 20 + 16)
end

function W:Refresh(newItems)
	if not frame then return end
	local session = LC.session
	local adapter = session and session.adapter
	local isCouncil = adapter and adapter:IsCouncil()
	if newItems and isCouncil and #LC:PendingItems() == 0 then tab = "council" end
	local othersBags = false
	for owner in pairs(LC.sharedBags or {}) do
		if owner ~= LC:PlayerName() then othersBags = true end
	end
	local showLead = LC:IsLead()
		or #LC.leadItems > 0
		or #LC:TradeQueue() > 0
		or #LC:LaterList() > 0
		or othersBags
		or LC:StartRequestAdapter() ~= nil
	frame.councilTab:SetShown(isCouncil and true or false)
	frame.leadTab:SetShown(showLead and true or false)
	if tab == "council" and not isCouncil then tab = "loot" end
	if tab == "lead" and not showLead then tab = "loot" end
	frame.loot:SetShown(tab == "loot")
	frame.council:SetShown(tab == "council")
	frame.leadPane:SetShown(tab == "lead")
	frame.historyPane:SetShown(tab == "history")
	for name, b in pairs({
		loot = frame.lootTab,
		council = frame.councilTab,
		lead = frame.leadTab,
		history = frame.historyTab,
	}) do
		b:SetAlpha(tab == name and 1 or 0.6)
	end
	local lead = adapter and adapter.Lead and adapter:Lead()
	frame.lead:SetText(
		lead
				and ("|cff999999%s - lead: |r%s"):format(
					adapter.label or "",
					LC:ClassColoredName(lead)
				)
			or ""
	)
	if tab == "loot" then
		RefreshLoot(session)
	elseif tab == "council" then
		RefreshCouncil(session)
	elseif tab == "lead" then
		RefreshLead()
	else
		RefreshHistory()
	end
end

function W:OpenTab(which)
	tab = which
	self:Show()
end

function W:Show()
	if not frame then Build() end
	frame:Show()
	self:Refresh()
end

function W:Hide()
	if frame then frame:Hide() end
end

function W:Toggle()
	if frame and frame:IsShown() then
		self:Hide()
	else
		self:Show()
	end
end

---------------------------------------------------------------------------
-- Test session: a few of your equipped items and fake candidates. Sends nothing.
---------------------------------------------------------------------------
local TestAdapter = {
	source = "test",
	label = "Test",
	isTest = true, -- LC:LeadsSession / LC:Award: you lead the test, awards are shown but never sent
	IsPlayerLead = function() return true end,
	Award = function() end,
	EndLeadSession = function() LC:EndSession() end,
	GetButtons = function()
		return {
			{ text = _G.NEED },
			{ text = _G.GREED },
			{ text = "Minor Upgrade", requireNotes = true },
		}
	end,
	GetResponseInfo = function(_, _, response)
		local info = {
			[1] = { text = "Mainspec/Need", color = { 0, 1, 0, 1 } },
			[2] = { text = "Offspec/Greed", color = { 1, 0.5, 0, 1 } },
			[3] = { text = "Minor Upgrade", color = { 0, 0.7, 0.7, 1 } },
			PASS = { text = _G.PASS, color = { 0.7, 0.7, 0.7, 1 } },
			AUTOPASS = { text = "Auto pass", color = { 0.7, 0.7, 0.7, 1 } },
			WAIT = { text = "Choosing", color = { 1, 1, 0, 1 } },
			TIMEOUT = { text = "Didn't answer in time", color = { 1, 0, 0, 1 } },
			ANNOUNCED = { text = "Waiting for an answer", color = { 1, 0, 1, 1 } },
		}
		return info[response] or { text = tostring(response) }
	end,
	Respond = function(_, item, response)
		local c = LC:Candidate(item.session, LC:PlayerName())
		if c then c.response = response end
	end,
	Vote = function(_, item, candidate, delta)
		local c = LC:Candidate(item.session, candidate)
		c.votes = (c.votes or 0) + delta
		c.voters[LC:PlayerName()] = delta == 1 or nil
	end,
	IsCouncil = function() return true end,
	CanVote = function() return true end,
	Timeout = function() return 60 end,
	Lead = function() return LC:PlayerName() end,
}

function W:ShowTest()
	local items = {}
	for i, slot in ipairs({ 1, 5, 13, 16 }) do
		local link = GetInventoryItemLink("player", slot)
		if link then
			items[i] = { session = i, string = LC:CleanItemString(link), expires = GetTime() + 60 }
		end
	end
	if not next(items) then
		LC:Print("Equip some items first: the test uses your own gear.")
		return
	end
	LC:WhenCached(items, function()
		LC:StartSession(TestAdapter, items)
		local fake =
			{ { "Tankadin", "PALADIN" }, { "Shadowpriest", "PRIEST" }, { "Huntard", "HUNTER" } }
		for ses in pairs(items) do
			for n, f in ipairs(fake) do
				local c = LC:Candidate(ses, LC:NormalizeName(f[1]))
				c.class, c.response, c.ilvl, c.diff, c.roll =
					f[2], (n % 3) + 1, 640 + n, 3 * n, math.random(1, 100)
				c.note = n == 1 and "BiS for me" or nil
			end
		end
		W:Show()
	end)
end
