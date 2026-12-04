-- The roster's +/- rows: open someone's row to see their other characters in the guild (main
-- and alts) underneath. Which rows are open is kept per PC, so they stay open after a refresh,
-- a /reload or a new session. Each player's list is worked out once and kept until the roster,
-- alts, professions or kills change.

local _, ns = ...

local Alts = ns.RegisterModule("RosterAlts", {})
local Tab = ns.RosterTab

-- Open rows, by row key (saved as db.rosterOpen).
Tab.expanded = {}

function Alts:OnLogin()
	ns.db.rosterOpen = ns.db.rosterOpen or {}
	Tab.expanded = ns.db.rosterOpen
end

-- Child rows by the character a row shows; emptied whenever what they show can change.
local cache, cached = {}, 0
function Tab.ForgetCharacters() wipe(cache); cached = 0 end
Tab.cacheStats = { hits = 0, builds = 0 }

local function Build(shown)
	local main = ns.Alts.MainOf(shown)
	local all = {}
	if main and ns.Roster.members[main] then all[#all + 1] = main end
	for _, alt in ipairs(ns.Alts.AltsOf(main)) do
		if ns.Roster.members[alt] then all[#all + 1] = alt end
	end
	local out = {}
	for _, full in ipairs(all) do
		if full ~= shown then
			local c = ns.Roster.members[full]
			local profs = {}
			for _, p in ipairs(ns.Professions.Of(full)) do profs[#profs + 1] = p.name .. " " .. p.rank end
			local child = { child = true, full = full, tell = full, name = Tab.Short(full), level = c.level or 0,
				class = c.class or "", classFile = c.classFile, rank = c.rank or "", online = c.online and true or false,
				offlineDays = c.offlineDays or 0, zone = c.zone, isMain = full == main and #all > 1,
				profs = table.concat(profs, ", "), alts = {}, otherAlts = {} }
			child.where = Tab.Where(child)
			local k = ns.Kills.Of(full)
			child.hk = k and k.hk or -1
			out[#out + 1] = child
		end
	end
	table.sort(out, function(a, b)
		if a.isMain ~= b.isMain then return a.isMain end
		if a.level ~= b.level then return a.level > b.level end
		return a.name < b.name
	end)
	return out
end

-- Everyone else on the same player's account in the guild, as child rows: main first, then by level.
function Tab.CharactersOf(shown)
	local out = cache[shown]
	if out then
		Tab.cacheStats.hits = Tab.cacheStats.hits + 1
		return out
	end
	out = Build(shown)
	Tab.cacheStats.builds = Tab.cacheStats.builds + 1
	if cached > 2000 then Tab.ForgetCharacters() end
	cache[shown], cached = out, cached + 1
	return out
end

ns.Listen("ROSTER_UPDATED", Tab.ForgetCharacters)
ns.Listen("ROSTER_DETAILS", Tab.ForgetCharacters)
ns.Listen("SYNC_CHANGED", Tab.ForgetCharacters) -- alts, professions, kills

-- Open or close a row. Closing also drops rows of people no longer in the guild.
function Tab.Toggle(row)
	if row.child or not row.chars or #row.chars == 0 then return false end
	Tab.expanded[row.full] = not Tab.expanded[row.full] or nil
	if ns.Roster.count and ns.Roster.count > 0 then
		for key in pairs(Tab.expanded) do
			if not ns.Roster.members[key] then Tab.expanded[key] = nil end
		end
	end
	Tab.Refresh()
	return true
end

local PLUS = "|TInterface\\Buttons\\UI-PlusButton-Up:12:12|t "
local MINUS = "|TInterface\\Buttons\\UI-MinusButton-Up:12:12|t "
function Tab.Sign(key) return Tab.expanded[key] and MINUS or PLUS end

-- A line under an opened row: one of the player's other characters.
function Tab.ChildCell(row, key)
	local shade = row.online and 1 or 0.6
	if key == "name" then
		local tag = row.isMain and " |cff7fd4ff(main)|r" or ""
		return "      " .. row.name .. tag, ns.UI.ClassColor(row.classFile)
	end
	if key == "hk" then
		if row.profs ~= "" then return row.profs, 0.6, 0.9, 1 end
		return "|cff666666no professions shared|r"
	end
	if key == "rankIndex" then return "" end
	if key == "where" then
		if row.online then return "Online", 0.25, 1, 0.25 end
		return row.where, 0.6, 0.6, 0.6
	end
	return tostring(row[key] or ""), shade, shade, shade
end

function Tab.ChildTooltip(r)
	GameTooltip:AddLine(r.name, ns.UI.ClassColor(r.classFile))
	GameTooltip:AddLine(string.format("Level %d %s, %s", r.level, r.class, r.rank), 1, 1, 1)
	GameTooltip:AddLine(r.online and ("Online: " .. (r.zone or "")) or ("Last online: " .. r.where), 1, 1, 1)
	GameTooltip:AddLine("Right-click to whisper or invite this character", 0.5, 0.5, 0.5)
end
