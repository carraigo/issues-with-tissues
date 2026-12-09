-- Quests > Need more: the page. The asks, who can go and the pings live in Need.lua; this file
-- only draws them.

local _, ns = ...

local Need = ns.Need

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------
local placeButtons, roleButtons, countText, sendButton, list = {}, {}, nil, nil, nil
Need.pick = { code = "ubrs", count = 1, role = "any" }

function Need.Refresh()
	if not Need.panel or not Need.panel:IsShown() then return end
	local p = Need.pick
	for code, b in pairs(placeButtons) do ns.UI.SetSelected(b, code == p.code) end
	for role, b in pairs(roleButtons) do ns.UI.SetSelected(b, role == p.role) end
	countText:SetText(tostring(p.count))
	local n = Need.Eligible(p.code)
	sendButton:SetText(string.format("Ask for %s (%d online could go)", Need.Wants(p.count, p.role), n))
	list:SetRows(Need.Recent(), function(row, key)
		if key == "who" then
			local m = ns.Roster.Get(row.who)
			return ns.Roster.DisplayName(row.who), ns.UI.ClassColor(m and m.classFile)
		end
		if key == "wants" then return Need.Wants(row.count, row.role) .. " for " .. Need.BY_CODE[row.code].long end
		if key == "when" then return ns.UI.TimeAgo(row.at), 0.6, 0.6, 0.6 end
	end)
end

local function Build(panel)
	Need.panel = panel
	local UI = ns.UI
	for i, p in ipairs(Need.PLACES) do
		local b = UI.Button(panel, p.name, 116, 22)
		b:SetPoint("TOPLEFT", ((i - 1) % 5) * 122, -math.floor((i - 1) / 5) * 26)
		b:SetScript("OnClick", function() Need.pick.code = p.code; Need.Refresh() end)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(p.long)
			GameTooltip:AddLine("Level " .. p.min .. "+" .. (p.attune and ", attuned" or ""), 0.7, 0.7, 0.7)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		placeButtons[p.code] = b
	end
	local hm = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hm:SetPoint("TOPLEFT", 0, -63)
	hm:SetText("How many")
	local minus = UI.Button(panel, "-", 20, 22)
	minus:SetPoint("TOPLEFT", 64, -58)
	minus:SetScript("OnClick", function() Need.pick.count = math.max(1, Need.pick.count - 1); Need.Refresh() end)
	countText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countText:SetPoint("TOPLEFT", 90, -63)
	local plus = UI.Button(panel, "+", 20, 22)
	plus:SetPoint("TOPLEFT", 104, -58)
	plus:SetScript("OnClick", function() Need.pick.count = math.min(Need.MAX_COUNT, Need.pick.count + 1); Need.Refresh() end)
	local x = 140
	for _, r in ipairs({ { "any", "Anyone" }, { "tank", "Tank" }, { "healer", "Healer" }, { "dps", "DPS" } }) do
		local b = UI.Button(panel, r[2], 64, 22)
		b:SetPoint("TOPLEFT", x, -58)
		b:SetScript("OnClick", function() Need.pick.role = r[1]; Need.Refresh() end)
		roleButtons[r[1]] = b
		x = x + 68
	end
	sendButton = UI.Button(panel, "Ask", 600, 26, "primary")
	sendButton:SetPoint("TOPLEFT", 0, -88)
	sendButton:SetScript("OnClick", function()
		local p = Need.pick
		local ok, why = Need.Ask(p.code, p.count, p.role)
		if ok then ns.Print("Asked the guild for %s for %s: %d online could go.", Need.Wants(p.count, p.role), Need.BY_CODE[p.code].long, why)
		else ns.Print("Not sent: %s", why) end
	end)
	local listArea = CreateFrame("Frame", nil, panel)
	listArea:SetPoint("TOPLEFT", 0, -124)
	listArea:SetPoint("BOTTOMRIGHT", 0, 0)
	list = UI.CreateList(listArea, {
		top = -4, rows = 11, state = {},
		columns = {
			{ key = "who", label = "Asked by", width = 160 },
			{ key = "wants", label = "Needs", width = 330 },
			{ key = "when", label = "When", width = 116 },
		},
		count = function(shown) return #shown .. " asks in the last half hour. Click one to whisper." end,
		onClick = function(row) UI.Whisper(row.who) end,
	})
	list:SetEmpty("No asks in the last half hour. Asks from guildmates show here, and in chat when you can go.")
	panel:SetScript("OnShow", Need.Refresh)
	Need.Refresh()
end
ns.UI.AddPage("Quests", "Need more", Build, { order = 20 })

local Soon = ns.Coalesce(function() Need.Refresh() end)
ns.Listen("NEED_CHANGED", Soon)
ns.Listen("ROSTER_UPDATED", Soon)
