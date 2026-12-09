-- Quests > Need more: "Need 1 healer for UBRS". The ask goes to the guild as one short addon
-- message; guildmates at the right level (and attuned, for raids that need it) who aren't in a
-- dungeon or raid see a line in chat with a sound. Others don't hear about it. Asks seen in the
-- last half hour are listed on the page, to whisper the asker.
-- /iwt need ubrs 2 healer

local _, ns = ...

local Need = ns.RegisterModule("Need", {})
ns.Need = Need

-- min level; attune = a Sheet.ATTUNEMENTS code the asked must have.
Need.PLACES = {
	{ code = "brd", name = "BRD", long = "Blackrock Depths", min = 52 },
	{ code = "lbrs", name = "LBRS", long = "Lower Blackrock Spire", min = 55 },
	{ code = "ubrs", name = "UBRS", long = "Upper Blackrock Spire", min = 55 },
	{ code = "dm", name = "Dire Maul", long = "Dire Maul", min = 56 },
	{ code = "strat", name = "Strat", long = "Stratholme", min = 56 },
	{ code = "scholo", name = "Scholo", long = "Scholomance", min = 57 },
	{ code = "zg", name = "ZG", long = "Zul'Gurub", min = 60 },
	{ code = "ony", name = "Ony", long = "Onyxia's Lair", min = 60, attune = "ony" },
	{ code = "mc", name = "MC", long = "Molten Core", min = 60, attune = "mc" },
	{ code = "bwl", name = "BWL", long = "Blackwing Lair", min = 60, attune = "bwl" },
}
Need.BY_CODE = {}
for _, p in ipairs(Need.PLACES) do Need.BY_CODE[p.code] = p end
Need.ROLES = { any = "", tank = "tank", healer = "healer", dps = "DPS" }
Need.GAP = 60        -- seconds between asks from this PC
Need.KEEP = 30 * 60  -- asks listed this long
Need.MAX_COUNT = 9

Need.heard = {} -- newest first: { who, code, count, role, at }

-- "1 healer", "2 DPS", "3"
function Need.Wants(count, role)
	local r = Need.ROLES[role] or ""
	if r == "" then return count .. " more" end
	return count .. " " .. (r == "DPS" and r or (count == 1 and r or (r .. "s")))
end

-- Can this character (level, attunement) go?
function Need.CanGo(place, level, has)
	if (level or 0) < place.min then return false end
	if place.attune and not (has and has[place.attune]) then return false end
	return true
end

-- Online guildmates (not you) who could go: the number shown before asking.
function Need.Eligible(code)
	local place, n, me = Need.BY_CODE[code], 0, ns.PlayerName()
	if not place then return 0 end
	local sheets = ns.Sheet.All()
	for name, m in pairs(ns.Roster.members) do
		if m.online and name ~= me then
			local sh = sheets[name]
			if Need.CanGo(place, m.level, sh and sh.has) then n = n + 1 end
		end
	end
	return n
end

-- Send the ask. false, why when it can't go.
function Need.Ask(code, count, role)
	local place = Need.BY_CODE[code]
	if not place then return false, "pick a dungeon or raid" end
	count = math.max(1, math.min(Need.MAX_COUNT, math.floor(tonumber(count) or 1)))
	role = Need.ROLES[role] and role or "any"
	local now = ns.Now()
	if Need.lastAsk and now - Need.lastAsk < Need.GAP then
		return false, string.format("wait %ds before asking again", Need.GAP - (now - Need.lastAsk))
	end
	if not ns.Comm.Send("NEED", ns.Comm.Pack(code, count, role)) then return false, "not in a guild" end
	Need.lastAsk = now
	return true, Need.Eligible(code)
end

local function MyHas()
	local me = ns.PlayerName()
	local sh = me and ns.Sheet.All()[me]
	return sh and sh.has
end

-- An ask arrived: listed, and shown in chat (with a sound) to those who can go.
function Need.Heard(sender, code, count, role)
	local place = Need.BY_CODE[code]
	count = tonumber(count)
	if not place or not count then return false end
	local now = ns.Now()
	for _, h in ipairs(Need.heard) do
		if h.who == sender and h.code == code and now - h.at < Need.GAP then return false end -- once
	end
	table.insert(Need.heard, 1, { who = sender, code = code, count = count, role = Need.ROLES[role] and role or "any", at = now })
	while #Need.heard > 20 do table.remove(Need.heard) end
	ns.Send("NEED_CHANGED")
	if ns.db.settings.needPings == false then return false end
	local me = ns.Roster.Get(ns.PlayerName())
	if not me or not Need.CanGo(place, me.level, MyHas()) then return false end
	if ns.Comm.Held() then return false end -- in combat, or in a dungeon or raid already
	ns.Print("|cffffd100%s needs %s for %s.|r Whisper them, or see Quests > Need more.",
		ns.Roster.DisplayName(sender), Need.Wants(count, role), place.long)
	if ns.db.settings.sounds and PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.TELL_MESSAGE) or 3081) end
	return true
end

ns.Comm.Register("NEED", function(sender, payload)
	if sender == ns.PlayerName() then return end
	local code, count, role = ns.Comm.Unpack(payload)
	Need.Heard(sender, code, count, role)
end)

-- Asks from the last half hour, newest first.
function Need.Recent()
	local out, now = {}, ns.Now()
	for _, h in ipairs(Need.heard) do
		if now - h.at <= Need.KEEP and ns.Roster.IsMember(h.who) then out[#out + 1] = h end
	end
	return out
end

ns.RegisterCommand("need", "ask the guild for more: /iwt need ubrs 2 healer", function(rest)
	local code, count, role = rest:lower():match("^(%S+)%s*(%d*)%s*(%a*)")
	if not code or not Need.BY_CODE[code] then
		local codes = {}
		for _, p in ipairs(Need.PLACES) do codes[#codes + 1] = p.code end
		ns.Print("Usage: /iwt need <%s> [how many] [tank|healer|dps]", table.concat(codes, "|"))
		return
	end
	local ok, why = Need.Ask(code, count ~= "" and count or 1, role ~= "" and role or "any")
	if ok then ns.Print("Asked the guild: %s could go.", why) else ns.Print("Not sent: %s", why) end
end)
