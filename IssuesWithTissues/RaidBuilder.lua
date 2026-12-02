-- Members > Raid builder: officers and the Guild Master put a 10, 20, 25 or 40-player raid
-- together from guildmates at level 55 or more, as tanks, healers and DPS. How many tanks and
-- healers each size wants can be changed. Everything stays on this PC (IwTDB.raidBuilder): it is
-- never sent to the guild.

local _, ns = ...

local RB = ns.RegisterModule("RaidBuilder", {})
ns.RaidBuilder = RB

RB.SIZES = { 10, 20, 25, 40 }
RB.MIN_LEVEL = 55
RB.NEEDS = { [10] = { tank = 2, healer = 3 }, [20] = { tank = 3, healer = 5 },
	[25] = { tank = 3, healer = 6 }, [40] = { tank = 5, healer = 10 } }
RB.ROLES = { "tank", "healer", "dps" }
RB.LABEL = { tank = "Tank", healer = "Healer", dps = "DPS" }
RB.PLURAL = { tank = "Tanks", healer = "Healers", dps = "DPS" }
RB.COLOR = { tank = { 0.45, 0.7, 1 }, healer = { 0.4, 0.9, 0.4 }, dps = { 1, 0.5, 0.45 } }
-- A first guess from the class. A role picked for someone is remembered for next time.
RB.GUESS = { PRIEST = "healer", PALADIN = "healer", SHAMAN = "healer", DRUID = "healer", WARRIOR = "tank" }

local function IsSize(n)
	for _, s in ipairs(RB.SIZES) do if s == n then return true end end
	return false
end

function RB.State()
	local s = ns.db.raidBuilder
	if type(s) ~= "table" then s = {}; ns.db.raidBuilder = s end
	if not IsSize(s.size) then s.size = 40 end
	s.needs = type(s.needs) == "table" and s.needs or {}
	s.raid = type(s.raid) == "table" and s.raid or {}   -- character -> role, in this raid
	s.roles = type(s.roles) == "table" and s.roles or {} -- character -> the role last picked for them
	s.lineups = type(s.lineups) == "table" and s.lineups or {} -- name -> { size, needs, raid }
	return s
end

-- { tank, healer, dps } wanted at this size (DPS fill the rest).
function RB.Needs(size)
	local s = RB.State()
	size = size or s.size
	local n = s.needs[size] or RB.NEEDS[size]
	return { tank = n.tank, healer = n.healer, dps = math.max(0, size - n.tank - n.healer) }
end

function RB.SetSize(size)
	if not IsSize(size) then return false end
	RB.State().size = size
	return true
end

-- Tanks or healers wanted at the current size, kept so the two never add up to more than it.
function RB.SetNeed(role, n)
	if role ~= "tank" and role ~= "healer" then return false end
	local s = RB.State()
	local need = RB.Needs()
	local other = role == "tank" and need.healer or need.tank
	n = math.max(0, math.min(tonumber(n) or 0, s.size - other))
	need[role] = n
	s.needs[s.size] = { tank = need.tank, healer = need.healer }
	return n
end

function RB.RoleOf(name)
	local s = RB.State()
	if s.roles[name] then return s.roles[name] end
	local m = ns.Roster.Get(name)
	return m and RB.GUESS[m.classFile] or "dps"
end

function RB.NextRole(role)
	for i, r in ipairs(RB.ROLES) do
		if r == role then return RB.ROLES[i % #RB.ROLES + 1] end
	end
	return "dps"
end

-- A row with what their sheet says (attunements, raids they're saved to), from the cache the
-- other pages share, with lockouts that have reset left out.
local function Row(name, m, role, now)
	local sh = ns.Sheet.All()[name]
	local live = false
	if sh then
		live = { has = sh.has, quests = sh.quests, wish = sh.wish, locks = {} }
		for _, l in ipairs(sh.locks) do
			if l.resetAt > now then live.locks[#live.locks + 1] = l end
		end
	end
	local row = ns.Sheet.Row(name, m, live)
	row.role = role
	row.saved = ns.RaidTab.SavedSet(row.locks)
	return row
end

-- The raid as rows. Anyone who has left the guild is taken out.
function RB.Members()
	local s, rows, now = RB.State(), {}, ns.Now()
	for name, role in pairs(s.raid) do
		local m = ns.Roster.Get(name)
		if m then rows[#rows + 1] = Row(name, m, role, now)
		elseif next(ns.Roster.members) then s.raid[name] = nil end
	end
	return rows
end

-- Guildmates at level 55 or more who aren't in the raid yet.
function RB.Candidates()
	local s, rows, now = RB.State(), {}, ns.Now()
	for name, m in pairs(ns.Roster.members) do
		if (m.level or 0) >= RB.MIN_LEVEL and not s.raid[name] then rows[#rows + 1] = Row(name, m, RB.RoleOf(name), now) end
	end
	return rows
end

function RB.Counts()
	local c = { tank = 0, healer = 0, dps = 0, total = 0, classes = {} }
	for _, r in ipairs(RB.Members()) do
		c[r.role] = (c[r.role] or 0) + 1
		c.total = c.total + 1
		local cls = r.class ~= "" and r.class or (r.classFile or "?")
		c.classes[cls] = (c.classes[cls] or 0) + 1
	end
	return c
end

-- "Mage 4, Priest 6, Warrior 3": the raid's classes, most first (for buffs and curses).
function RB.ClassLine()
	local list = {}
	for cls, n in pairs(RB.Counts().classes) do list[#list + 1] = { cls = cls, n = n } end
	table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.cls < b.cls end)
	local out = {}
	for i, e in ipairs(list) do out[i] = e.cls .. " " .. e.n end
	return table.concat(out, ", ")
end

-- "needs 1 tank, 2 healers", "ready", or "2 too many DPS".
function RB.Missing()
	local c, need = RB.Counts(), RB.Needs()
	local short, over = {}, {}
	for _, role in ipairs(RB.ROLES) do
		local d = need[role] - c[role]
		local word = role == "dps" and "DPS" or (math.abs(d) == 1 and RB.LABEL[role]:lower() or RB.PLURAL[role]:lower())
		if d > 0 then short[#short + 1] = d .. " " .. word
		elseif d < 0 then over[#over + 1] = (-d) .. " too many " .. (role == "dps" and "DPS" or RB.PLURAL[role]:lower()) end
	end
	if #short == 0 and #over == 0 then return "ready", true end
	local parts = {}
	if #short > 0 then parts[1] = "needs " .. table.concat(short, ", ") end
	if #over > 0 then parts[#parts + 1] = table.concat(over, ", ") end
	return table.concat(parts, "; "), false
end

---------------------------------------------------------------------------
-- Line-ups: the raid being built can be saved by name ("Ony Tuesday") and opened again.
---------------------------------------------------------------------------
local function Copy(t)
	local out = {}
	for k, v in pairs(t or {}) do out[k] = v end
	return out
end

function RB.LineupNames()
	local out = {}
	for name in pairs(RB.State().lineups) do out[#out + 1] = name end
	table.sort(out, function(a, b) return a:lower() < b:lower() end)
	return out
end

function RB.SaveLineup(name)
	name = tostring(name or ""):gsub("|", ""):match("^%s*(.-)%s*$"):sub(1, 30)
	if name == "" then return false end
	local s = RB.State()
	s.lineups[name] = { size = s.size, needs = Copy(s.needs[s.size]), raid = Copy(s.raid) }
	s.current = name
	return name
end

function RB.OpenLineup(name)
	local s = RB.State()
	local l = s.lineups[name]
	if not l then return false end
	s.size = IsSize(l.size) and l.size or s.size
	if l.needs and l.needs.tank then s.needs[s.size] = Copy(l.needs) end
	s.raid = Copy(l.raid)
	s.current = name
	return true
end

-- The saved line-up after the current one (wrapping round), opened.
function RB.OpenNext()
	local names = RB.LineupNames()
	if #names == 0 then return nil end
	local cur, pick = RB.State().current, names[1]
	for i, n in ipairs(names) do
		if n == cur then pick = names[i % #names + 1] end
	end
	RB.OpenLineup(pick)
	return pick
end

function RB.DeleteLineup(name)
	local s = RB.State()
	if not s.lineups[name] then return false end
	s.lineups[name] = nil
	if s.current == name then s.current = nil end
	return true
end

---------------------------------------------------------------------------
-- Inviting the line-up: a party holds 5, so the first four go out, the group becomes a raid
-- once someone joins, and the rest follow.
---------------------------------------------------------------------------
RB.pending = {}
local function InGroup() return (IsInGroup and IsInGroup()) or (GetNumGroupMembers and GetNumGroupMembers() > 0) end
local function InRaid() return IsInRaid and IsInRaid() end
local function Groupmates()
	local set = {}
	local n = GetNumGroupMembers and GetNumGroupMembers() or 0
	for i = 1, n do
		local unit = InRaid() and ("raid" .. i) or ("party" .. i)
		local name = UnitName and UnitName(unit)
		if name then set[name] = true end
	end
	return set
end

function RB.InviteNext()
	local room = InRaid() and 40 or 4
	local sent = 0
	local mates = Groupmates()
	for i = #RB.pending, 1, -1 do
		local key = RB.pending[i]
		local first = ns.Roster.FirstName and ns.Roster.FirstName(key) or key
		if mates[first] or mates[ns.Roster.DisplayName(key)] then table.remove(RB.pending, i) end
	end
	while #RB.pending > 0 and sent < room do
		ns.UI.Invite(table.remove(RB.pending, 1))
		sent = sent + 1
	end
	return sent
end

-- Invite everyone in the line-up who's online (and not you). Returns how many are asked now.
function RB.Invite()
	local me = ns.PlayerName()
	wipe(RB.pending)
	for _, r in ipairs(RB.Members()) do
		if r.online and r.full ~= me then RB.pending[#RB.pending + 1] = r.full end
	end
	table.sort(RB.pending)
	local total = #RB.pending
	return RB.InviteNext(), total
end

pcall(ns.On, "GROUP_ROSTER_UPDATE", function()
	if #RB.pending == 0 then return end
	if InGroup() and not InRaid() then
		local convert = (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid
		if convert then pcall(convert) end
	end
	if InRaid() then RB.InviteNext() end
end)

-- Add someone (in their remembered role unless one is given). false, why when they can't go in.
function RB.Add(name, role)
	local s = RB.State()
	if s.raid[name] then return false, "already in the raid" end
	local m = ns.Roster.Get(name)
	if not m then return false, "not in the guild" end
	if (m.level or 0) < RB.MIN_LEVEL then return false, "below level " .. RB.MIN_LEVEL end
	if RB.Counts().total >= s.size then return false, "the raid is full" end
	s.raid[name] = role or RB.RoleOf(name)
	return true
end

function RB.Remove(name)
	local s = RB.State()
	if not s.raid[name] then return false end
	s.raid[name] = nil
	return true
end

-- Their role in this raid, remembered for next time too.
function RB.SetRole(name, role)
	if not RB.COLOR[role] then return false end
	local s = RB.State()
	s.roles[name] = role
	if s.raid[name] then s.raid[name] = role end
	return true
end

function RB.Clear() wipe(RB.State().raid) end

-- "25-player raid: 17 of 25 / Tanks 2 of 3 / ..." with names, to paste into chat or Discord.
function RB.Text()
	local s, need = RB.State(), RB.Needs()
	local by = { tank = {}, healer = {}, dps = {} }
	for _, r in ipairs(RB.Members()) do table.insert(by[r.role], r.name) end
	local c = RB.Counts()
	local out = { string.format("%d-player raid: %d of %d", s.size, c.total, s.size) }
	for _, role in ipairs(RB.ROLES) do
		table.sort(by[role])
		out[#out + 1] = string.format("%s (%d of %d): %s", RB.PLURAL[role], #by[role], need[role],
			#by[role] > 0 and table.concat(by[role], ", ") or "-")
	end
	local classes = RB.ClassLine()
	if classes ~= "" then out[#out + 1] = "Classes: " .. classes end
	return table.concat(out, "\n")
end

-- "Tanks 2/3   Healers 5/6   DPS 10/16   17 of 25", each count green once it's met.
function RB.Status()
	local c, need, s = RB.Counts(), RB.Needs(), RB.State()
	local parts = {}
	for _, role in ipairs(RB.ROLES) do
		local colour = c[role] == need[role] and "|cff66dd66" or c[role] > need[role] and "|cffff9050" or "|cffffffff"
		parts[#parts + 1] = string.format("%s %s%d/%d|r", RB.PLURAL[role], colour, c[role], need[role])
	end
	parts[#parts + 1] = string.format("|cffffd100%d of %d|r", c.total, s.size)
	local missing, ready = RB.Missing()
	parts[#parts + 1] = (ready and "|cff66dd66" or "|cff999999") .. missing .. "|r"
	return table.concat(parts, "    ")
end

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
