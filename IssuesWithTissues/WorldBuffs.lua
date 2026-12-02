-- World buff alerts: when a city herald yells that a buff is about to drop (Rend's head, Onyxia's
-- or Nefarian's head, the Heart of Hakkar), this PC shows a big warning and tells the guild in one
-- short addon message, so guildmates elsewhere know it went out. Times are remembered on this PC:
-- /iwt buffs lists when each was last seen.

local _, ns = ...

local WB = ns.RegisterModule("WorldBuffs", {})
ns.WorldBuffs = WB

-- Who yells, and a word their yell has (the heralds say other things now and then).
WB.BUFFS = {
	{ code = "rend", name = "Warchief's Blessing (Rend)", npc = { "Thrall" }, word = "Rend" },
	{ code = "ony", name = "Rallying Cry (Onyxia)", npc = { "Overlord Runthak", "Major Mattingly" }, word = "Onyxia" },
	{ code = "nef", name = "Rallying Cry (Nefarian)", npc = { "High Overlord Saurfang", "Field Marshal Afrasiabi" }, word = "Nefarian" },
	{ code = "zg", name = "Spirit of Zandalar (ZG)", npc = { "Molthor" }, word = "Hakkar" },
}
WB.BY_CODE = {}
for _, b in ipairs(WB.BUFFS) do WB.BY_CODE[b.code] = b end
WB.SAME = 120 -- seconds: the same buff seen by several guildmates is one alert

local function Seen()
	ns.db.worldBuffs = type(ns.db.worldBuffs) == "table" and ns.db.worldBuffs or {}
	return ns.db.worldBuffs
end

-- Which buff a yell announces, or nil.
function WB.Match(text, npc)
	text, npc = tostring(text or ""), tostring(npc or "")
	for _, b in ipairs(WB.BUFFS) do
		for _, n in ipairs(b.npc) do
			if npc == n and text:lower():find(b.word:lower(), 1, true) then return b end
		end
	end
end

local function Warn(text)
	if ns.db.settings.worldBuffAlerts == false then return false end
	ns.Print("|cffff8040%s|r", text)
	if RaidNotice_AddMessage and RaidWarningFrame then
		pcall(RaidNotice_AddMessage, RaidWarningFrame, text, (ChatTypeInfo and ChatTypeInfo.RAID_WARNING) or { r = 1, g = 0.5, b = 0.25 })
	end
	if ns.db.settings.sounds and PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959) end
	return true
end

-- Seen here or heard from a guildmate. Returns true when it's news (not already alerted).
function WB.Note(code, where, who)
	local b = WB.BY_CODE[code]
	if not b then return false end
	local now, seen = ns.Now(), Seen()
	if seen[code] and now - seen[code].at < WB.SAME then return false end
	seen[code] = { at = now, where = where ~= "" and where or nil, who = who }
	if who then
		Warn(string.format("%s: dropping in %s (seen by %s)", b.name, where ~= "" and where or "a city", ns.Roster.DisplayName(who)))
	else
		Warn(string.format("%s is about to drop here!", b.name))
	end
	return true
end

pcall(ns.On, "CHAT_MSG_MONSTER_YELL", function(_, text, npc)
	local b = WB.Match(text, npc)
	if not b then return end
	local where = (GetRealZoneText and GetRealZoneText()) or ""
	if WB.Note(b.code, where) and ns.InGuild() then ns.Comm.Send("WB", ns.Comm.Pack(b.code, where)) end
end)

ns.Comm.Register("WB", function(sender, payload)
	if sender == ns.PlayerName() then return end
	local code, where = ns.Comm.Unpack(payload)
	WB.Note(code, where or "", sender)
end)

-- "Rend: 23 min ago in Orgrimmar" for each buff seen.
function WB.Lines(now)
	now = now or ns.Now()
	local out, seen = {}, Seen()
	for _, b in ipairs(WB.BUFFS) do
		local s = seen[b.code]
		out[#out + 1] = b.name .. ": " .. (s and (ns.UI.TimeAgo(s.at, now) .. (s.where and (" in " .. s.where) or "")) or "not seen yet")
	end
	return out
end

ns.RegisterCommand("buffs", "when each world buff was last seen dropping", function()
	ns.Print("World buffs last seen (by you or a guildmate):")
	for _, l in ipairs(WB.Lines()) do ns.Print("  %s", l) end
end)
