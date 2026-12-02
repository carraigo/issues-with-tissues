-- The Home tab (first): a short overview of the guild, this character and its main, and
-- this character's professions with a button that scans their recipe lists.

local _, ns = ...

local General = ns.RegisterModule("GeneralTab", {})
ns.GeneralTab = General

-- Plain facts the page shows, kept apart from the drawing so tests can read them.
function General.Facts()
	local f = {}
	local R = ns.Roster
	f.guild = GetGuildInfo and GetGuildInfo("player") or nil
	f.members, f.online = R.count or 0, R.online or 0

	-- Players (alts counted once) and guildmates seen running the addon this session.
	local people = {}
	for key in pairs(R.members) do people[ns.Alts.MainOf(key)] = true end
	local n = 0
	for _ in pairs(people) do n = n + 1 end
	f.players = n
	local users = { [ns.PlayerName() or ""] = true }
	for who in pairs(ns.Comm.versions) do users[who] = true end
	local u = 0
	for _ in pairs(users) do u = u + 1 end
	f.addonUsers = u

	local away = 0
	for _, m in pairs(R.members) do if not m.online and (m.offlineDays or 0) >= 30 then away = away + 1 end end
	f.away30 = away

	-- This character
	local me = ns.PlayerName()
	local m = R.Get(me)
	f.me = R.DisplayName(me)
	f.rank = m and m.rank
	f.main = ns.Alts.MainOf(me)
	f.isMain = f.main == me
	f.accountMain = ns.Alts.AccountMain()
	f.alts = {}
	for _, alt in ipairs(ns.Alts.AltsOf(f.isMain and me or f.main)) do
		if alt ~= me then f.alts[#f.alts + 1] = R.DisplayName(alt) end
	end
	if not f.isMain then table.insert(f.alts, 1, R.DisplayName(f.main) .. " (main)") end

	-- Professions
	f.profs = {}
	for _, p in ipairs(ns.Professions.ReadSkills()) do
		local count = ns.Professions.SharedCount(p.name)
		f.profs[#f.profs + 1] = {
			name = p.name, rank = p.rank, max = p.max,
			recipes = count, noRecipes = ns.Professions.NO_RECIPES[p.name] or false,
		}
	end
	local crafters, recipes = {}, 0
	for _, r in ipairs(ns.Professions.AllRecipes()) do
		crafters[r.crafter] = true
		recipes = recipes + 1
	end
	local c = 0
	for _ in pairs(crafters) do c = c + 1 end
	f.guildCrafters, f.guildRecipes = c, recipes
	f.kills = ns.Kills.Totals()
	f.elite = ns.Kills.EliteSoldier()
	f.weekLeader = ns.Kills.WeekLeader()
	f.lastWeek = ns.Kills.LastWeek()
	-- What's on (Guild life)
	f.openPolls, f.firstPoll = ns.Polls.OpenCount()
	f.donations = ns.Donations.Progress()
	-- Honorable kills are of the other faction.
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	f.enemyFaction = faction == "Alliance" and "Horde" or faction == "Horde" and "Alliance" or "Enemy player"
	return f
end

-- The newest few lines of guild news, with "and N more" (the rest are in its tooltip).
General.NEWS_LINES = 3
function General.NewsText()
	local away, since = ns.News.SinceText()
	local lines, total = ns.News.Lines(General.NEWS_LINES - (away and 1 or 0))
	if away then
		table.insert(lines, 1, string.format("|cffffd100Since you were last on (%s):|r %s", ns.UI.TimeAgo(since), away))
	end
	if total == 0 then
		if not away then return "|cff999999Nothing new this week.|r" end
	elseif total > #lines - (away and 1 or 0) then
		lines[#lines + 1] = "|cff999999and " .. (total - (#lines - (away and 1 or 0))) .. " more|r"
	end
	return table.concat(lines, "\n")
end

function General.ScanLabel()
	local s = ns.Professions.scan
	if s then return "Scanning (" .. s.done .. "/" .. s.total .. " done)" end
	return "Scan my recipes"
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local texts = {}
local mainButton, scanButton, scanHint
local HINT = "Press, then open your professions (your profession book key) and click each profession tab on the right of that window. The addon reads each tab as it appears. Skill levels are shared automatically."

local function Section(panel, x, y, title)
	local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetText(title)
	return fs
end

local function Body(panel, x, y, width)
	local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetWidth(width)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	return fs
end

function General.Refresh()
	if not General.panel or not General.panel:IsShown() then return end
	local f = General.Facts()
	texts.guildTitle:SetText(f.guild or "No guild")
	texts.guild:SetText(table.concat({
		string.format("%d characters, %d players (alts counted once)", f.members, f.players),
		string.format("|cff40ff40%d online now|r, %d away 30 days or more", f.online, f.away30),
		ns.Sync.Status() and ("|cffffd100" .. ns.Sync.Status() .. "|r")
			or string.format("%d using Issues with Tissues this session", f.addonUsers),
		string.format("|cffff9050Enemy Kills: %s|r", ns.Kills.Format(f.kills.mobs)),
		string.format("|cffff9050%s Kills: %s|r", f.enemyFaction, ns.Kills.Format(f.kills.hk)),
		string.format("|cff999999(added up from %d characters using the addon)|r", f.kills.chars),
		f.elite and string.format("|cffffd100Elite Soldier: %s|r |cff999999(%s)|r", ns.Roster.DisplayName(f.elite.who), ns.Kills.Format(f.elite.hk))
			or "|cffffd100Elite Soldier:|r |cff999999nobody yet|r",
		f.weekLeader and string.format("|cffffd100Tissue Issuer of the Week: %s|r |cff999999(%s)|r", ns.Roster.DisplayName(f.weekLeader.who), ns.Kills.Format(f.weekLeader.gain))
			or "|cffffd100Tissue Issuer of the Week:|r |cff999999nobody yet|r",
		f.lastWeek and string.format("|cff999999Last week: %s (%s)|r", ns.Roster.DisplayName(f.lastWeek.who), ns.Kills.Format(f.lastWeek.gain)) or nil,
	}, "\n"))

	local lines = { f.me .. (f.rank and ("  |cff999999" .. f.rank .. "|r") or "") }
	if f.isMain and f.accountMain == ns.PlayerName() then
		lines[#lines + 1] = "|cff7fd4ffThis is your main.|r"
	elseif f.isMain then
		lines[#lines + 1] = "Not linked to a main."
	else
		lines[#lines + 1] = "Alt of " .. ns.Roster.DisplayName(f.main)
	end
	if #f.alts > 0 then lines[#lines + 1] = "|cff999999Also: " .. table.concat(f.alts, ", ") .. "|r" end
	texts.me:SetText(table.concat(lines, "\n"))
	if f.accountMain == ns.PlayerName() then
		mainButton:SetText("Main (set)")
		mainButton:Disable()
	else
		mainButton:SetText("Set as my main")
		mainButton:Enable()
	end

	texts.polls:SetText(f.openPolls > 0 and (f.firstPoll.question .. (f.openPolls > 1 and
		("\n|cff999999and " .. (f.openPolls - 1) .. " more|r") or "")) or "|cff999999No open polls|r")
	texts.donations:SetText(f.donations.title .. "\n|cff999999" .. ns.Donations.ProgressText(f.donations) .. "|r")
	texts.news:SetText(General.NewsText())

	local pl = {}
	for _, p in ipairs(f.profs) do
		local recipes
		if p.noRecipes then recipes = "|cff999999no recipes|r"
		elseif p.recipes then recipes = "|cff40ff40" .. p.recipes .. " recipes shared|r"
		else recipes = "|cffff8040not scanned|r" end
		pl[#pl + 1] = string.format("%s %d/%d  %s", p.name, p.rank, p.max, recipes)
	end
	if #pl == 0 then pl[1] = "No professions on this character." end
	texts.profs:SetText(table.concat(pl, "\n"))
	scanButton:SetText(General.ScanLabel())
	local s = ns.Professions.scan
	if s and #s.left > 0 then
		scanHint:SetText("|cffffd100Now click each profession tab on the right of the profession window. Still to do: "
			.. table.concat(s.left, ", ") .. "|r")
	else
		scanHint:SetText(HINT)
	end
end

local function Build(panel)
	General.panel = panel
	-- The cards stack down the page (UI.Stack) inside a scroll frame: a page taller than the
	-- window scrolls instead of running under the tab bar.
	local content = ns.UI.ScrollPage(panel)
	local stack = ns.UI.Stack(content, 616, 8)
	local guildCard, meCard = stack:Row(172, { 300, 308 })
	local profCard = stack:Row(122, { 616 })
	local onCard = stack:Row(100, { 616 })

	texts.guildTitle = Section(guildCard, 12, -10, "Issues with Tissues")
	texts.guild = Body(guildCard, 12, -30, 280)

	Section(meCard, 12, -10, "This character")
	texts.me = Body(meCard, 12, -30, 284)
	mainButton = ns.UI.Button(meCard)
	mainButton:SetSize(140, 24)
	mainButton:SetPoint("TOPLEFT", 12, -108)
	mainButton:SetScript("OnClick", function() ns.Alts.SetMain(); General.Refresh() end)

	Section(profCard, 12, -10, "Your professions")
	texts.profs = Body(profCard, 12, -30, 390)
	scanButton = ns.UI.Button(profCard, nil, nil, nil, "primary")
	scanButton:SetSize(180, 26)
	scanButton:SetPoint("TOPLEFT", 420, -10)
	scanButton:SetScript("OnClick", function() ns.Professions.Scan(); General.Refresh() end)
	scanHint = profCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	scanHint:SetPoint("TOPLEFT", 420, -44)
	scanHint:SetWidth(184)
	scanHint:SetJustifyH("LEFT")
	scanHint:SetText(HINT)

	-- What's on: open polls, the donation goal (Guild life tab) and this week's guild news.
	Section(onCard, 12, -8, "What's on")
	local function Column(x, title, page)
		local t = onCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		t:SetPoint("TOPLEFT", x, -28)
		t:SetText(title)
		t:SetTextColor(0.65, 0.61, 0.54)
		local body = Body(onCard, x, -42, 188)
		local open = CreateFrame("Button", nil, onCard)
		open:SetPoint("TOPLEFT", x - 4, -24)
		open:SetSize(198, 70)
		if page then open:SetScript("OnClick", function() ns.UI.Open(page) end) end
		local hl = ns.UI.Fill(open:CreateTexture(nil, "HIGHLIGHT"), ns.UI.COLORS.hover)
		hl:SetAllPoints()
		return body, open
	end
	texts.polls = Column(12, "Open polls", "Polls")
	texts.donations = Column(216, "Donation goal", "Donations")
	local newsArea
	texts.news, newsArea = Column(420, "Guild news", "Guild news")
	texts.news:SetFontObject("GameFontHighlightSmall") -- four short lines fit the card
	texts.news:SetWordWrap(false)
	-- Hover: the week in full; click: the Guild news page.
	newsArea:SetScript("OnEnter", function(self)
		local all = ns.News.List()
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Guild news this week")
		for i, e in ipairs(all) do
			if i > 12 then GameTooltip:AddLine("and " .. (#all - 12) .. " more", 0.6, 0.6, 0.6) break end
			GameTooltip:AddLine(ns.News.Text(e), 1, 1, 1)
		end
		if #all == 0 then GameTooltip:AddLine("Nothing this week.", 0.6, 0.6, 0.6) end
		GameTooltip:AddLine("Click for the last month", 0.5, 0.5, 0.5)
		GameTooltip:Show()
	end)
	newsArea:SetScript("OnLeave", function() GameTooltip:Hide() end)

	panel:SetScript("OnShow", General.Refresh)
	General.Refresh()
end
ns.UI.AddPage("Home", "Home", Build)

local Soon = ns.Coalesce(function() General.Refresh() end)
for _, msg in ipairs({ "ROSTER_UPDATED", "SYNC_CHANGED", "SCAN_CHANGED", "VERSION_SEEN", "GUILD_LIFE_CHANGED", "NEWS_CHANGED", "SYNC_PROGRESS" }) do
	ns.Listen(msg, Soon)
end
