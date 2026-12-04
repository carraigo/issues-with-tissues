-- Members > Raid builder: the page. The line-up, roles, saved line-ups and invites live in
-- RaidBuilder.lua; this file only draws them.

local _, ns = ...

local RB = ns.RaidBuilder

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local pool, raid, status, classes, nameBox, sizeButtons, needText = nil, nil, nil, nil, nil, {}, {}

local function RoleCell(role)
	local c = RB.COLOR[role] or RB.COLOR.dps
	return RB.LABEL[role] or role, c[1], c[2], c[3]
end

local function Cell(row, key)
	local shade = row.online and 1 or 0.6
	if key == "name" then return row.name, ns.UI.ClassColor(row.classFile) end
	if key == "level" then return tostring(row.level), shade, shade, shade end
	if key == "role" then return RoleCell(row.role) end
	if key == "raids" then
		if row.noSheet then return "no sheet", 0.4, 0.4, 0.4 end
		return ns.RaidTab.Marks(row.has, true, row.saved)
	end
end

function RB.Refresh()
	if not RB.panel or not RB.panel:IsShown() then return end
	local s, need = RB.State(), RB.Needs()
	for size, b in pairs(sizeButtons) do ns.UI.SetSelected(b, size == s.size) end
	needText.tank:SetText(tostring(need.tank))
	needText.healer:SetText(tostring(need.healer))
	status:SetText(RB.Status())
	local cl = RB.ClassLine()
	classes:SetText(cl ~= "" and ("|cff999999" .. cl .. "|r") or "")
	if nameBox and not nameBox:HasFocus() then nameBox:SetText(s.current or "") end
	pool:SetRows(RB.Candidates(), Cell)
	raid:SetRows(RB.Members(), Cell)
end

local function Changed() RB.Refresh() end

local ROLE_ORDER = { tank = 1, healer = 2, dps = 3 }
local function RoleSort(r) return ROLE_ORDER[r.role] or 4 end
local function RaidCount(r)
	local n = 0
	for _, a in ipairs(ns.Sheet.ATTUNEMENTS) do
		if a.raid and r.has[a.code] then n = n + 1 end
	end
	return n
end

local function Columns()
	return {
		{ key = "name", label = "Name", width = 100, sort = true },
		{ key = "level", label = "Lvl", width = 26, sort = true, desc = true },
		{ key = "role", label = "Role", width = 50, sort = RoleSort },
		{ key = "raids", label = "Raids", width = 120, sort = RaidCount, desc = true },
	}
end

-- The Raid page's tooltip (attunements, lockouts) plus what a click does here.
local function Tip(line, row, hint1, hint2)
	ns.RaidTab.Tooltip(line, row, true)
	if row.noSheet then GameTooltip:AddLine("Hasn't shared a sheet (no addon, or an old version)", 0.5, 0.5, 0.5) end
	GameTooltip:AddLine(hint1, 1, 1, 1)
	GameTooltip:AddLine(hint2, 0.5, 0.5, 0.5)
end

local function Build(panel)
	RB.panel = panel
	local UI = ns.UI

	-- Row 1: size, tanks and healers; Copy and Clear.
	local label = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	label:SetPoint("TOPLEFT", 0, -5)
	label:SetText("Size")
	local x = 32
	for _, size in ipairs(RB.SIZES) do
		local b = UI.Button(panel, tostring(size), 34, 22)
		b:SetPoint("TOPLEFT", x, 0)
		b:SetScript("OnClick", function() RB.SetSize(size); Changed() end)
		sizeButtons[size] = b
		x = x + 38
	end
	x = x + 12
	for _, role in ipairs({ "tank", "healer" }) do
		local t = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		t:SetPoint("TOPLEFT", x, -5)
		t:SetText(RB.PLURAL[role])
		x = x + (role == "tank" and 38 or 48)
		local minus = UI.Button(panel, "-", 20, 22)
		minus:SetPoint("TOPLEFT", x, 0)
		minus:SetScript("OnClick", function() RB.SetNeed(role, RB.Needs()[role] - 1); Changed() end)
		local n = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		n:SetPoint("TOPLEFT", x + 20, -5)
		n:SetWidth(22)
		needText[role] = n
		local plus = UI.Button(panel, "+", 20, 22)
		plus:SetPoint("TOPLEFT", x + 42, 0)
		plus:SetScript("OnClick", function() RB.SetNeed(role, RB.Needs()[role] + 1); Changed() end)
		x = x + 72
	end
	local clear = UI.Button(panel, "Clear", 56, 22)
	clear:SetPoint("TOPRIGHT", -4, 0)
	clear:SetScript("OnClick", function() RB.Clear(); RB.State().current = nil; Changed() end)
	local copy = UI.Button(panel, "Copy", 56, 22)
	copy:SetPoint("RIGHT", clear, "LEFT", -4, 0)
	copy:SetScript("OnClick", function() UI.ShowCopyBox("Raid", RB.Text()) end)

	-- Row 2: line-ups by name; invite.
	local lt = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	lt:SetPoint("TOPLEFT", 0, -31)
	lt:SetText("Line-up")
	nameBox = UI.CreateInput(panel, 130, "Name, e.g. Ony Tuesday")
	nameBox:SetPoint("TOPLEFT", 50, -26)
	local save = UI.Button(panel, "Save", 46, 22)
	save:SetPoint("TOPLEFT", 186, -26)
	save:SetScript("OnClick", function()
		local name = RB.SaveLineup(nameBox:GetText())
		if name then ns.Print("Raid line-up saved: %s", name) end
		if nameBox.ClearFocus then nameBox:ClearFocus() end
		Changed()
	end)
	nameBox.onEnter = function() save:Click() end
	local open = UI.Button(panel, "Next saved", 76, 22)
	open:SetPoint("TOPLEFT", 236, -26)
	open:SetScript("OnClick", function()
		if not RB.OpenNext() then ns.Print("No saved line-ups yet: type a name and press Save.") end
		Changed()
	end)
	local del = UI.Button(panel, "Delete", 52, 22)
	del:SetPoint("TOPLEFT", 316, -26)
	del:SetScript("OnClick", function()
		local cur = RB.State().current
		if cur and RB.DeleteLineup(cur) then ns.Print("Raid line-up deleted: %s", cur) end
		Changed()
	end)
	local invite = UI.Button(panel, "Invite line-up", 116, 22, "primary")
	invite:SetPoint("TOPRIGHT", -4, -26)
	invite:SetScript("OnClick", function()
		local now, total = RB.Invite()
		if total == 0 then ns.Print("Nobody in the line-up is online.")
		else ns.Print("Inviting %d of %d online; the rest follow once the group is a raid.", now, total) end
	end)

	-- Rows 3 and 4: roles against what's wanted, and the classes.
	status = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	status:SetPoint("TOPLEFT", 0, -54)
	status:SetWidth(606)
	status:SetJustifyH("LEFT")
	classes = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	classes:SetPoint("TOPLEFT", 0, -68)
	classes:SetWidth(606)
	classes:SetJustifyH("LEFT")
	classes:SetWordWrap(false)

	-- Left: who can go. Right: the raid.
	local left = CreateFrame("Frame", nil, panel)
	left:SetPoint("TOPLEFT", 0, -84)
	left:SetPoint("BOTTOMLEFT", 0, 0)
	left:SetWidth(300)
	pool = UI.CreateList(left, {
		width = 296, top = -26, rows = 12, save = "raidPool", filterWidth = 54,
		filters = {
			{ key = "all", label = "All" },
			{ key = "online", label = "Online", test = function(r) return r.online end },
		},
		state = { sort = "level", desc = true },
		columns = Columns(),
		search = { width = 110, hint = "Search names", text = function(r) return r.name end,
			onEnter = function(first) RB.Add(first.full); Changed() end },
		count = function(shown) return string.format("%d at level %d+ not in the raid", #shown, RB.MIN_LEVEL) end,
		onClick = function(row, button)
			if button == "RightButton" then RB.SetRole(row.full, RB.NextRole(row.role))
			else
				local ok, why = RB.Add(row.full)
				if not ok then ns.Print("%s: %s", row.name, why) end
			end
			Changed()
		end,
		onEnter = function(line, row)
			Tip(line, row, "Click to add as " .. RB.LABEL[row.role], "Right-click to change their role")
		end,
	})
	pool:SetEmpty("Nobody at level " .. RB.MIN_LEVEL .. " or more is free.")

	local right = CreateFrame("Frame", nil, panel)
	right:SetPoint("TOPLEFT", 310, -84)
	right:SetPoint("BOTTOMLEFT", 310, 0)
	right:SetWidth(300)
	raid = UI.CreateList(right, {
		width = 296, top = -26, rows = 12, save = "raidBuilt", filterWidth = 54,
		filters = {
			{ key = "all", label = "Raid" },
			{ key = "tank", label = "Tanks", test = function(r) return r.role == "tank" end },
			{ key = "healer", label = "Healers", test = function(r) return r.role == "healer" end },
			{ key = "dps", label = "DPS", test = function(r) return r.role == "dps" end },
		},
		state = { sort = "role" },
		columns = Columns(),
		count = function(shown, all) return string.format("%d shown of %d in the raid", #shown, #all) end,
		onClick = function(row, button)
			if button == "RightButton" then RB.Remove(row.full)
			else RB.SetRole(row.full, RB.NextRole(row.role)) end
			Changed()
		end,
		onEnter = function(line, row)
			Tip(line, row, "Click to change role (now " .. RB.LABEL[row.role] .. ")", "Right-click to take them out")
		end,
	})
	raid:SetEmpty("Click names on the left to add them.")
	RB.pool, RB.raid = pool, raid

	panel:SetScript("OnShow", function() ns.Roster.Request(); ns.Sheet.AskRaidInfo(); RB.Refresh() end)
	RB.Refresh()
end

-- Officers and the Guild Master only.
function RB.Visible() return ns.OfficerTab.Visible() end
ns.UI.AddPage("Members", "Raid builder", Build, { order = 16, visible = RB.Visible })

local Soon = ns.Coalesce(function() RB.Refresh() end)
ns.Listen("ROSTER_UPDATED", Soon)
ns.Listen("SYNC_CHANGED", function(set) if set == "sheet" then Soon() end end)
