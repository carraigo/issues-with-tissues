-- Guild kill totals: each character shares its honorable kills and creature kills, and the
-- Home tab adds them up. Only characters running the addon (and still in the guild) count.

local _, ns = ...

local Kills = ns.RegisterModule("Kills", {})
ns.Kills = Kills

-- Data version 2 (1.4.0-beta.2) adds this week's honorable kills: "hk;mobs;s;week;gain".
-- A 1.3 client leaves version 2 records alone (and keeps the last version 1 copy it had).
ns.Sync.Define("kills", { writer = "owner", version = 2,
	upgrade = function(data) return data .. ";0;0" end,
	check = function(...) return ns.Kills.Believable(...) end })

-- "Total kills" in the game's statistics (it includes kills shared with a group). The combat
-- log can't be used instead: this client forbids addons from registering for it.
Kills.STAT_TOTAL = 1197

function Kills.Honor()
	if GetPVPLifetimeStats then
		local ok, hk = pcall(GetPVPLifetimeStats)
		if ok and tonumber(hk) then return tonumber(hk) end
	end
	return 0
end

function Kills.Creatures()
	if GetStatistic then
		local ok, v = pcall(GetStatistic, Kills.STAT_TOTAL)
		v = ok and tonumber(v)
		if v then return v, "stat" end
	end
	return 0, "none"
end

-- Record: "hk;mobs;s|c;week;gain" (s: from the game's statistic, c: counted; week: the weekly
-- reset it counts towards, Kills.Week(); gain: honorable kills since that reset)
function Kills.Encode(k)
	return string.format("%d;%d;%s;%d;%d", k.hk or 0, k.mobs or 0, k.source == "stat" and "s" or "c",
		k.week or 0, k.gain or 0)
end

function Kills.Decode(data)
	local p = ns.Record.Split(data, ";")
	local hk, mobs, src = tonumber(p[1]), tonumber(p[2]), p[3]
	if not hk or not mobs or (src ~= "s" and src ~= "c") then return nil end
	return { hk = hk, mobs = mobs, source = src == "s" and "stat" or "counted",
		week = tonumber(p[4]) or 0, gain = tonumber(p[5]) or 0 }
end
ns.Record.Define("kills", { encode = Kills.Encode, decode = Kills.Decode,
	sample = { hk = 12, mobs = 1500, source = "stat", week = 2968, gain = 4 } })

---------------------------------------------------------------------------
-- Sanity checks on a guildmate's numbers (the game can't vouch for them, so a changed addon
-- could announce anything). A record that fails is turned away, the last believable one stays,
-- and /iwt bug lists it. No speed limit for now: some battlegrounds may give a lot an hour.
---------------------------------------------------------------------------
function Kills.Believable(_, data, oldRec)
	local k = Kills.Decode(data)
	if not k then return false, "not readable" end
	if k.hk < 0 or k.gain < 0 or k.mobs < 0 then return false, "below zero" end
	if k.gain > k.hk then return false, string.format("week %d is more than lifetime %d", k.gain, k.hk) end
	local old = oldRec and Kills.Decode(oldRec.data)
	if old and k.hk < old.hk then return false, string.format("lifetime went down, %d to %d", old.hk, k.hk) end
	return true
end

---------------------------------------------------------------------------
-- The week: Tissue Issuer of the Week is whoever gains the most honorable kills between two
-- weekly resets. A week is named by the time its reset ends it, in whole weeks since 1970.
---------------------------------------------------------------------------
Kills.WEEK = 7 * 86400
-- Without the game's reset timer: Wednesday 07:00 UTC (the EU reset), as seconds into a week
-- counted from 1970's first day, a Thursday.
Kills.RESET_OFFSET = 6 * 86400 + 7 * 3600

function Kills.ResetAt(now)
	now = now or ns.Now()
	local fn = C_DateAndTime and C_DateAndTime.GetSecondsUntilWeeklyReset
	if fn then
		local ok, secs = pcall(fn)
		if ok and tonumber(secs) and secs > 0 then return now + secs end
	end
	local since = (now - Kills.RESET_OFFSET) % Kills.WEEK
	return now - since + Kills.WEEK
end

function Kills.Week(now)
	return math.floor(Kills.ResetAt(now) / Kills.WEEK)
end

-- Honorable kills since this week's reset: the game's count when it has one, else counted from
-- the total at the first look this week (kept per character).
function Kills.ThisWeek(hk, week)
	if GetPVPThisWeekStats then
		local ok, n = pcall(GetPVPThisWeekStats)
		if ok and tonumber(n) then return tonumber(n) end
	end
	local w = ns.char.hkWeek
	if not w or w.week ~= week then
		w = { week = week, start = hk }
		ns.char.hkWeek = w
	end
	return math.max(0, hk - w.start)
end

-- Share this character's numbers (only when they changed).
function Kills.Share()
	Kills.pending = nil
	local me = ns.PlayerName()
	if not me then return false end
	local mobs, source = Kills.Creatures()
	local hk, week = Kills.Honor(), Kills.Week()
	local data = Kills.Encode({ hk = hk, mobs = mobs, source = source, week = week, gain = Kills.ThisWeek(hk, week) })
	if data == ns.Sync.Get("kills", me) then return false end
	return ns.Sync.Set("kills", me, data)
end

-- Kills come in bursts: share at most every two minutes.
local function Soon()
	if Kills.pending then return end
	Kills.pending = true
	ns.Later("killsEvery", Kills.Share)
end
Kills.Soon = Soon

function Kills.Totals()
	local t = { hk = 0, mobs = 0, chars = 0 }
	for who, data in ns.Sync.Each("kills") do
		local k = ns.Roster.IsMember(who) and Kills.Decode(data)
		if k then
			t.hk, t.mobs, t.chars = t.hk + k.hk, t.mobs + k.mobs, t.chars + 1
		end
	end
	return t
end

-- One character's numbers, or nil when it hasn't shared any (no addon yet).
function Kills.Of(name)
	return Kills.Decode(ns.Sync.Get("kills", ns.FullName(name) or name))
end

-- The guildmate with the most honorable kills: { who, hk }, or nil before anyone has one.
function Kills.EliteSoldier()
	local best
	for who, data in ns.Sync.Each("kills") do
		local k = ns.Roster.IsMember(who) and Kills.Decode(data)
		if k and k.hk > 0 and (not best or k.hk > best.hk or (k.hk == best.hk and who < best.who)) then
			best = { who = who, hk = k.hk }
		end
	end
	return best
end

-- 1234567 -> "1,234,567"
function Kills.Format(n)
	local s = tostring(math.floor(n or 0))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

-- This week's leader: { who, gain }, or nil before anyone has a kill this week. Only reads
-- (Home draws with it); Kills.TrackWeek remembers the best.
function Kills.WeekLeader(week)
	week = week or Kills.Week()
	local best
	for who, data in ns.Sync.Each("kills") do
		local k = ns.Roster.IsMember(who) and Kills.Decode(data)
		if k and k.week == week and k.gain > 0 and (not best or k.gain > best.gain or (k.gain == best.gain and who < best.who)) then
			best = { who = who, gain = k.gain }
		end
	end
	return best
end

-- Each week's best is remembered on this PC (IwTDB.weekWinners, this week and the KEEP_WEEKS
-- before it), so Home can show last week's winner, the guild news can name the winner once the
-- week is over, and the website can list past winners.
Kills.KEEP_WEEKS = 4

function Kills.Winners()
	local db = ns.db
	if type(db.weekWinners) ~= "table" then
		db.weekWinners = {}
		-- 1.4 kept only the week's best (and 1.5.0 betas last week's too)
		for _, b in ipairs({ db.lastWeekBest or false, db.weekBest or false }) do
			if type(b) == "table" and b.week and b.who then
				db.weekWinners[#db.weekWinners + 1] = { week = b.week, who = b.who, gain = b.gain or 0, told = b.told }
			end
		end
		db.weekBest, db.lastWeekBest = nil, nil
	end
	return db.weekWinners
end

local function Entry(week)
	for _, e in ipairs(Kills.Winners()) do if e.week == week then return e end end
end

-- Remember the best seen for this week (or `week`). Run when kills records change and at login.
function Kills.TrackWeek(week)
	local now = Kills.Week()
	week = week or now
	local best = Kills.WeekLeader(week)
	if not best or week < now - Kills.KEEP_WEEKS then return best end
	local e = Entry(week)
	if not e then
		local list = Kills.Winners()
		list[#list + 1] = { week = week, who = best.who, gain = best.gain }
		table.sort(list, function(a, b) return a.week > b.week end)
		for k = #list, 1, -1 do
			if list[k].week < now - Kills.KEEP_WEEKS then table.remove(list, k) end
		end
	elseif best.gain > e.gain or (best.gain == e.gain and best.who == e.who) then
		e.who, e.gain = best.who, best.gain
	end
	return best
end

-- Last week's winner { who, gain }, or nil when this PC didn't see last week's numbers.
function Kills.LastWeek()
	return Entry(Kills.Week() - 1)
end

-- Winners of finished weeks, newest first: { week, who, gain }.
function Kills.PastWinners()
	local out, now = {}, Kills.Week()
	for _, e in ipairs(Kills.Winners()) do
		if e.week < now then out[#out + 1] = e end
	end
	table.sort(out, function(a, b) return a.week > b.week end)
	return out
end

-- Finished weeks whose winner hasn't been in the guild news yet go in now (once each).
function Kills.CloseWeek()
	local now, told = Kills.Week(), false
	local past = Kills.PastWinners()
	for k = #past, 1, -1 do -- oldest first, so the news reads in order
		local b = past[k]
		if b.week < now and not b.told then
			b.told, told = true, true
			if ns.News then
				ns.News.Add("week", b.who, string.format("%s was Tissue Issuer of the Week with %s kills",
					ns.Roster.DisplayName(b.who), Kills.Format(b.gain)), { gain = b.gain })
			end
		end
	end
	return told
end

-- After each fight (and new honorable kills), share the new numbers.
pcall(ns.On, "PLAYER_REGEN_ENABLED", Soon)
pcall(ns.On, "PLAYER_PVP_KILLS_CHANGED", Soon)

function Kills:OnLogin()
	ns.Later("kills", function()
		Kills.TrackWeek(Kills.Week() - 1) -- last week's records still in, before they move on
		Kills.TrackWeek()
		Kills.CloseWeek()
		Kills.Share()
	end)
end
local WeekSoon = ns.Coalesce(function() Kills.TrackWeek(); Kills.CloseWeek() end, 2)
ns.Listen("SYNC_CHANGED", function(set) if set == "kills" then WeekSoon() end end)
