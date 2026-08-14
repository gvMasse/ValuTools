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

-- 12.1 rewrote ElvUI's Retail unit-frame auras onto the Blizzard AuraContainer widget
-- (E:Auras_Create). Buttons no longer carry a readable .name field (that only exists
-- on the old oUF-style Classic element), and Stagger's spellId is a secret value in
-- 12.x anyway, so neither the aura blocklist nor a name/id compare works. Match by
-- icon texture instead - button.texture is our own Texture object (set via
-- button:SetIcon in E:Auras_UpdateButton) and spell icon lookups on our own hardcoded
-- spell IDs are plain, not secret.
local STAGGER_SPELL_IDS = { 124273, 124274, 124275 } -- Light, Moderate, Heavy Stagger
local staggerTextures

local function GetStaggerTextures()
	if staggerTextures then return staggerTextures end
	staggerTextures = {}
	for _, spellID in ipairs(STAGGER_SPELL_IDS) do
		local ok, tex = pcall(C_Spell.GetSpellTexture, spellID)
		if ok and tex then staggerTextures[tex] = true end
	end
	return staggerTextures
end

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

	-- The Retail AuraContainer's GetSize() can return secret numbers (its dimensions
	-- depend on secret aura state in some execution contexts) - never compare directly.
	local w, h = debuffs:GetSize()
	if w and h and not issecretvalue(w) and not issecretvalue(h) and w > 0 and h > 0 then anchorFrame:SetSize(w, h) end
end

----------------------------------------------------------------
-- Duration font override
----------------------------------------------------------------
-- Blizzard's own AuraButton widget re-applies its own font to this FontString every
-- time the duration text refreshes (i.e. every tick while a debuff is counting down),
-- which stomps a one-time SetFont from us moments after it lands - the size visibly
-- "doesn't stick". Hook SetFont on the text itself so any future call (from Blizzard,
-- from us, from anywhere) re-snaps to our chosen size. Guarded by size == fontSize so
-- our own corrective call doesn't recurse into the hook.
local hookedTimeTexts = setmetatable({}, { __mode = "k" })

local function InstallDurationFontHook(text)
	if not text or not text.SetFont or hookedTimeTexts[text] then return end
	-- CONFIRMED in-game: this FontString (part of Blizzard's secure
	-- CustomAuraContainerTemplate) can be a FORBIDDEN object, not just carry secret
	-- VALUES - a stricter protection where even a read-only method call throws
	-- ("Attempt to access forbidden object from code tainted by an AddOn"). Never
	-- touch it - not even to install the hook - without checking IsForbidden() first.
	if text.IsForbidden and text:IsForbidden() then return end
	hookedTimeTexts[text] = true

	pcall(hooksecurefunc, text, "SetFont", function(self, font, size, flags)
		if self.IsForbidden and self:IsForbidden() then return end
		local db = GetDB()
		local fontSize = db and db.durationFontSize
		if not fontSize or fontSize == 0 or not font or size == fontSize then return end
		self:SetFont(font, fontSize, flags)
	end)
end

local function OverrideDurationFont(button)
	local text = button and button.textFrame and button.textFrame.time
	if not text or not text.GetFont then return end
	if text.IsForbidden and text:IsForbidden() then return end

	InstallDurationFontHook(text)

	local db = GetDB()
	local fontSize = db and db.durationFontSize
	if not fontSize or fontSize == 0 then return end

	local ok, font, _, flags = pcall(text.GetFont, text)
	if ok and font then text:SetFont(font, fontSize, flags) end
end

local function ApplyDurationFontToAll()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not debuffs.buttons then return end

	for button in next, debuffs.buttons do
		OverrideDurationFont(button)
	end
end

-- E:Auras_UpdateButton is the shared per-button update function for every Retail
-- AuraContainer (unit frames, nameplates, top auras) - filter on container identity
-- so we only ever touch the detached player Debuffs container. Hooked once on the
-- shared engine function rather than per-frame, since the container instance can be
-- rebuilt (e.g. on profile change) while E persists for the addon's lifetime.
local auraUpdateHooked = false

-- All three Auras_UpdateButton hooks below pcall-wrap their body: this function runs
-- inside Blizzard's own update cycle (Configure_Auras -> Auras_UpdateButtons), and an
-- uncaught error here doesn't just fail quietly - it was confirmed in-game to poison
-- the REST of that update cycle with ElvUI_ValuTools taint, breaking unrelated
-- Blizzard code (Blizzard_MawBuffs, ObjectiveTracker) later in the same tick.
local function HookPostUpdate()
	if auraUpdateHooked then return end
	auraUpdateHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end
		local ok, err = pcall(function()
			local db = GetDB()
			if db and db.enable then OverrideDurationFont(button) end
		end)
		if not ok then E:Print("|cffff0000VT DetachedDebuffs (duration font):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Stagger filter (workaround for the aura blocklist being bypassed)
----------------------------------------------------------------
local staggerUpdateHooked = false

local function HookStaggerFilter()
	if staggerUpdateHooked then return end
	staggerUpdateHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end
		local ok, err = pcall(function()
			local db = GetDB()
			if not (db and db.hideStagger) then return end
			if not button then return end

			-- No IsShown() pre-check: on the Retail AuraContainer that can return a
			-- secret boolean, and `not secretBool` throws (same class of bug as
			-- SyncAnchorSize's GetSize compare above). Hide() on an already-hidden
			-- button is a harmless no-op, so just always attempt it on a texture match.
			--
			-- button.texture:GetTexture() can ALSO return a secret value (confirmed
			-- in-game) - indexing GetStaggerTextures() with a secret key throws
			-- "attempted to index a table that cannot be indexed with secret keys".
			-- issecretvalue() itself is safe to call on a secret value; only the
			-- subsequent table-index was the problem.
			local tex = button.texture and button.texture.GetTexture and button.texture:GetTexture()
			if tex and not issecretvalue(tex) and GetStaggerTextures()[tex] then pcall(button.Hide, button) end
		end)
		if not ok then E:Print("|cffff0000VT DetachedDebuffs (stagger filter):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Click-through (ElvUI's own regression: UF:Configure_Auras only maps
-- settings.clickThrough -> auras.noMouse on the non-Retail branch; the Retail
-- AuraContainer branch never sets it, so ElvUI's "Click Through" toggle under
-- Unitframes > Player > Debuffs silently does nothing on Retail. Enforce it here.)
----------------------------------------------------------------
local clickThroughHooked = false

local function HookClickThrough()
	if clickThroughHooked then return end
	clickThroughHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end
		local ok, err = pcall(function()
			if not button or not button.SetMouseMotionEnabled then return end

			local settings = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units.player
			local clickThrough = settings and settings.debuffs and settings.debuffs.clickThrough
			button:SetMouseMotionEnabled(not clickThrough)
		end)
		if not ok then E:Print("|cffff0000VT DetachedDebuffs (click-through):|r " .. tostring(err)) end
	end)
end

----------------------------------------------------------------
-- Update (called on PLAYER_ENTERING_WORLD and option changes)
----------------------------------------------------------------
local function Update()
	if not anchorFrame then return end

	HookStaggerFilter()
	HookClickThrough()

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
