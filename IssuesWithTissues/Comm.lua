-- Guild comms: hidden addon messages between guildmates' addons.
--
-- Wire format (prefix "IWT"). A message body is "<sender>\t<type>\t<payload>", where sender is
-- the sender's own "First Surname": the game only stamps the first name, and guildmates can
-- share one. The claim is only taken when its first name matches the game's.
--   S<body>                            a whole message that fits in one packet
--   M<id>:<index>:<total>:<data>       one piece of a longer body
-- Only GUILD and WHISPER are used. Every handler declares who may send it:
--   "member"  the sender is in our guild roster (the default)
--   "officer" the sender's rank in OUR roster is GM or Officer (ns.Roster.IsOfficer)
--   "any"     anyone (whispers from outside the guild, e.g. a version check)
-- Outgoing packets are queued and paced by size (Comm.rate bytes a second). When the game
-- refuses one for speed, the pace halves and then creeps back up while sends go through, to the
-- pace this PC has found it can keep (Comm.ceiling). In
-- combat they wait until it ends; in a raid or dungeon they go out slowly (one a second), so the addon
-- never competes with the fight.

local _, ns = ...

local Comm = ns.RegisterModule("Comm", {})
ns.Comm = Comm

Comm.PREFIX = "IWT"
Comm.MAX_PACKET = 250          -- the game allows 255 bytes
Comm.SEND_INTERVAL = 0.1       -- seconds between queued packets, at the full pace
-- Pace in bytes a second: a full 250-byte packet every 0.1s at most. A refusal halves it (to no
-- less than RATE_MIN); each RATE_RECOVER seconds without one it goes back up by a quarter.
Comm.RATE_MAX = 2500
Comm.RATE_MIN = 400
Comm.RATE_RECOVER = 10
-- The pace this PC can keep (1.4.2): a refusal sets it a fifth under the pace that was refused,
-- and speeding up stops there. It's saved (IwTDB.commCeiling) and tried a tenth higher at the
-- next login, so a PC finds its pace instead of being refused again every session.
Comm.CEILING_START = 2000
-- The game's own limit (1.4.3 perf logs: refusals came with queues of 50 to 60 packets, at any
-- byte pace): a burst of about 10 addon messages, then about one a second. Packets are counted
-- out of a bucket of BURST that refills REFILL a second, so a big answer goes out steadily
-- instead of being refused and resent.
Comm.BURST = 10
Comm.REFILL = 1
local function Clock() return (GetTime and GetTime()) or ns.Now() end
-- Packets sent just before a /reload can come back after it, when the record
-- of what we sent is gone. In this window they are our own echoes, not forgeries.
Comm.ECHO_GRACE = 20
Comm.loadedAt = Clock()
Comm.ceiling = Comm.CEILING_START
Comm.rate = Comm.CEILING_START
Comm.RAID_INTERVAL = 1         -- in a raid or a dungeon
Comm.HOLD_CHECK = 2            -- in combat: how often to look again
Comm.THROTTLE_WAIT = 1.5       -- the game said "too fast": wait this long, then send it again
Comm.MAX_TRIES = 4             -- give up on a packet the game keeps refusing
Comm.PARTIAL_TIMEOUT = 30      -- seconds to wait for the rest of a split message
Comm.MAX_PIECES = 64

Comm.handlers = {}
-- Outgoing packets, first to last: a ring of indexes (qhead..qtail), so taking the next packet
-- doesn't shift the whole list (a big catch-up can queue hundreds).
Comm.queue, Comm.qhead, Comm.qtail = {}, 1, 0
function Comm.Queued() return Comm.qtail - Comm.qhead + 1 end
local function Push(item)
	Comm.qtail = Comm.qtail + 1
	Comm.queue[Comm.qtail] = item
end
local function PushFront(item)
	Comm.qhead = Comm.qhead - 1
	Comm.queue[Comm.qhead] = item
end
local function Pop()
	if Comm.qhead > Comm.qtail then return nil end
	local item = Comm.queue[Comm.qhead]
	Comm.queue[Comm.qhead] = nil
	Comm.qhead = Comm.qhead + 1
	if Comm.qhead > Comm.qtail then Comm.qhead, Comm.qtail = 1, 0 end -- empty: start again at 1
	return item
end
function Comm.Peek() return Comm.queue[Comm.qhead] end
Comm.partial = {}              -- sender .. "\1" .. id -> { total, got, parts, started }
Comm.sendHook = nil            -- tests replace the real send with this
local nextId = math.random(0, 9998) -- two guildmates with one first name rarely pick the same ids
Comm.sent = {}                 -- body -> time, to tell our own echo from someone posing as us
Comm.echoes = {}               -- message type -> when our own copy last came back

local function RawSend(packet, distribution, target)
	if Comm.sendHook then return Comm.sendHook(Comm.PREFIX, packet, distribution, target) end
	if C_ChatInfo and C_ChatInfo.SendAddonMessage then
		return C_ChatInfo.SendAddonMessage(Comm.PREFIX, packet, distribution, target)
	elseif SendAddonMessage then
		return SendAddonMessage(Comm.PREFIX, packet, distribution, target)
	end
end

-- Split "<sender>\t<type>\t<payload>" into packets.
function Comm.Encode(msgType, payload)
	local body = (ns.PlayerName() or "") .. "\t" .. msgType .. "\t" .. (payload or "")
	Comm.sent[body] = ns.Now()
	Comm.lastBody = body
	if #body + 1 <= Comm.MAX_PACKET then return { "S" .. body } end
	nextId = (nextId % 9999) + 1
	local id = tostring(nextId)
	-- header "M<id>:<i>:<n>:" is at most 1 + 4 + 1 + 2 + 1 + 2 + 1 = 12 bytes
	local size = Comm.MAX_PACKET - 12
	local total = math.ceil(#body / size)
	if total > Comm.MAX_PIECES then return nil, "message too long" end
	local packets = {}
	for i = 1, total do
		packets[i] = string.format("M%s:%d:%d:%s", id, i, total, body:sub((i - 1) * size + 1, i * size))
	end
	return packets
end

-- Did the game refuse a packet? Older clients answer true/false, newer ones a result code
-- (0 = sent; the throttle codes mean "too many messages, try again shortly").
function Comm.Refused(result)
	if result == nil or result == true or result == 0 then return false end
	if result == false then return true end
	local E = Enum and Enum.SendAddonMessageResult
	if E and result == E.Success then return false end
	return type(result) == "number"
end

-- "combat" (hold everything), "raid" (go slowly: in a raid or a dungeon) or nil.
Comm.SLOW_INSTANCES = { raid = true, party = true }
function Comm.Held()
	if InCombatLockdown and InCombatLockdown() then return "combat" end
	if IsInInstance then
		local inside, kind = IsInInstance()
		if inside and Comm.SLOW_INSTANCES[kind] then return "raid" end
	end
end

local HELD_TEXT = { combat = "Sending paused: in combat", raid = "Sending slowly: in a raid or dungeon" }
function Comm.Pump()
	local held = Comm.Held()
	if held ~= Comm.lastHeld then
		ns.Trace("comm", "%s", HELD_TEXT[held] or "Sending at the normal pace")
		Comm.lastHeld = held
	end
	if held == "combat" then
		ns.After(Comm.HOLD_CHECK, Comm.Pump)
		return
	end
	Comm.SpeedUp()
	local now = Clock()
	Comm.tokens = math.min(Comm.BURST, (Comm.tokens or Comm.BURST) + (now - (Comm.tokensAt or now)) * Comm.REFILL)
	Comm.tokensAt = now
	if Comm.tokens < 1 and Comm.Queued() > 0 then
		ns.After((1 - Comm.tokens) / Comm.REFILL, Comm.Pump)
		return
	end
	local item = Pop()
	if item then Comm.tokens = Comm.tokens - 1 end
	local wait = held == "raid" and Comm.RAID_INTERVAL or Comm.SEND_INTERVAL
	if item then wait = math.max(wait, #item.packet / Comm.rate) end
	local refused = item and Comm.Refused(RawSend(item.packet, item.distribution, item.target))
	-- Remember it from when it actually went out: a packet held through a long fight could
	-- otherwise come back after the record was swept and look like someone posing as us.
	if item and not refused and item.body then Comm.sent[item.body] = ns.Now() end
	if refused then
		item.tries = (item.tries or 0) + 1
		Comm.throttled = (Comm.throttled or 0) + 1
		Comm.SlowDown()
		if item.tries < Comm.MAX_TRIES then
			PushFront(item) -- keep the order: a split message needs every piece
			wait = Comm.THROTTLE_WAIT
			ns.Trace("comm", "The game refused a packet (try %d of %d): sending again in %ss", item.tries, Comm.MAX_TRIES, Comm.THROTTLE_WAIT)
		else
			Comm.dropped = (Comm.dropped or 0) + 1
			ns.Trace("error", "A packet was refused %d times and dropped", Comm.MAX_TRIES)
		end
	end
	if Comm.Queued() > 0 then
		ns.After(wait, Comm.Pump)
	else
		Comm.pumping = false
	end
end

-- The game refused a packet for speed: halve the pace.
function Comm.SlowDown()
	local was = Comm.rate
	-- Only a refusal at (or near) the ceiling moves it: one while already slowed down is the
	-- backlog of the first, not a sign the pace is still too fast.
	if was >= Comm.ceiling * 0.9 then
		Comm.ceiling = math.max(Comm.RATE_MIN * 2, math.floor(was * 0.8))
		if ns.db then ns.db.commCeiling = Comm.ceiling end
	end
	Comm.rate = math.max(Comm.RATE_MIN, math.floor(Comm.rate / 2))
	Comm.rateAt = ns.Now()
	Comm.slowest = math.min(Comm.slowest or Comm.RATE_MAX, Comm.rate)
	if Comm.rate ~= was then ns.Trace("comm", "Slowing down to %d bytes a second", Comm.rate) end
end

-- A quarter faster for every RATE_RECOVER seconds since the last change without a refusal
-- (sending or not), up to the full pace.
function Comm.SpeedUp()
	if Comm.rate >= Comm.ceiling then return end
	local steps = math.floor((ns.Now() - (Comm.rateAt or 0)) / Comm.RATE_RECOVER)
	if steps < 1 then return end
	Comm.rate = math.min(Comm.ceiling, math.floor(Comm.rate * 1.25 ^ steps))
	Comm.rateAt = ns.Now()
	ns.Trace("comm", "Speeding up to %d bytes a second", Comm.rate)
end

-- Send to the guild (distribution "GUILD") or to one player ("WHISPER", target).
function Comm.Send(msgType, payload, distribution, target)
	distribution = distribution or "GUILD"
	if distribution == "GUILD" and IsInGuild and not IsInGuild() then return false end
	local packets, err = Comm.Encode(msgType, payload)
	if not packets then
		ns.ReportError("Comm.Send " .. msgType .. ": " .. err)
		return false
	end
	for _, p in ipairs(packets) do
		Push({ packet = p, distribution = distribution, target = target, body = Comm.lastBody })
	end
	Comm.sentCount, Comm.sentBytes = (Comm.sentCount or 0) + 1, (Comm.sentBytes or 0) + #payload
	Comm.peakQueue = math.max(Comm.peakQueue or 0, Comm.Queued())
	ns.Trace("send", "%s to %s, %d bytes in %d packet%s", msgType, distribution == "WHISPER" and tostring(target) or "the guild",
		#payload, #packets, #packets == 1 and "" or "s")
	if Comm.immediate then -- tests: deliver at once
		local item = Pop()
		while item do
			RawSend(item.packet, item.distribution, item.target)
			item = Pop()
		end
	elseif not Comm.pumping then
		Comm.pumping = true
		Comm.Pump()
	end
	return true
end

-- Comm.Register("POLL", fn(sender, payload, distribution), "officer")
function Comm.Register(msgType, fn, who)
	assert(not msgType:find("[\t:]"), "message types cannot contain tab or colon")
	Comm.handlers[msgType] = { fn = fn, who = who or "member" }
end

function Comm.Allowed(who, sender, distribution, verified)
	if who == "any" then return true end
	if who == "officer" then return ns.Roster.IsOfficer(sender, not verified) end
	return ns.Roster.IsMember(sender)
end

-- Who sent it. The Forever client stamps "First Surname" (seen in game, 1.60.1): then that is
-- the sender, whatever the message claims (verified). If the game only gave a first name, the
-- claimed "First Surname" is taken when its first name matches (not verified).
function Comm.Identify(rawSender, claimed)
	local stamped = ns.Roster.ParseName(rawSender)
	if stamped and stamped:find(" ", 1, true) then return stamped, true end
	local first = ns.Roster.FirstName(rawSender)
	local who = ns.Roster.ParseName(claimed)
	if not who or ns.Roster.FirstName(who) ~= first then who = ns.FullName(rawSender) end
	return who, false
end

local function Dispatch(rawSender, body, distribution)
	local claimed, msgType, payload = body:match("^([^\t]*)\t([^\t]+)\t(.*)$")
	if not msgType then return end
	local sender, verified = Comm.Identify(rawSender, claimed)
	if not sender then return end
	local forged = false
	if sender == ns.PlayerName() then
		if Comm.sent[body] then Comm.echoes[msgType] = ns.Now() end -- the self-test looks for these
		if Comm.sent[body] and not Comm.hearSelf then return end -- our own message coming back
		if not Comm.sent[body] then
			forged = true
			-- just after a /reload it is most likely our own echo: still handled, not reported
			if Clock() - Comm.loadedAt >= Comm.ECHO_GRACE then ns.ReportError(string.format("comm: a %s message arrived in your name that this addon did not send", msgType)) end
		end
	end
	local h = Comm.handlers[msgType]
	if not h then return end
	if not Comm.Allowed(h.who, sender, distribution, verified) then
		ns.Log("comm: dropped %s from %s (not allowed)", msgType, tostring(sender))
		return
	end
	Comm.heardCount, Comm.heardBytes = (Comm.heardCount or 0) + 1, (Comm.heardBytes or 0) + #payload
	ns.Trace("recv", "%s from %s, %d bytes%s", msgType, sender, #payload, distribution == "WHISPER" and " (whispered)" or "")
	ns.Measure("comm " .. msgType, h.fn, sender, payload, distribution, forged, verified)
end

function Comm.Receive(prefix, packet, distribution, sender)
	if prefix ~= Comm.PREFIX or type(packet) ~= "string" then return end
	if type(sender) ~= "string" or sender == "" then return end
	local kind = packet:sub(1, 1)
	if kind == "S" then
		Dispatch(sender, packet:sub(2), distribution)
	elseif kind == "M" then
		local id, i, n, data = packet:match("^M(%d+):(%d+):(%d+):(.*)$")
		i, n = tonumber(i), tonumber(n)
		if not id or not i or not n or n < 1 or n > Comm.MAX_PIECES or i < 1 or i > n then return end
		local key = sender .. "\1" .. id
		local now = ns.Now()
		local p = Comm.partial[key]
		if not p or p.total ~= n or now - p.started > Comm.PARTIAL_TIMEOUT then
			p = { total = n, got = 0, parts = {}, started = now }
			Comm.partial[key] = p
		end
		if not p.parts[i] then
			p.parts[i] = data
			p.got = p.got + 1
		end
		if p.got == p.total then
			Comm.partial[key] = nil
			Dispatch(sender, table.concat(p.parts), distribution)
		end
	end
end

-- Drop half-received messages that will never finish.
function Comm.Sweep()
	local now = ns.Now()
	for key, p in pairs(Comm.partial) do
		if now - p.started > Comm.PARTIAL_TIMEOUT then Comm.partial[key] = nil end
	end
	for body, t in pairs(Comm.sent) do
		if now - t > 120 then Comm.sent[body] = nil end
	end
end

function Comm:OnLoad()
	local saved = tonumber(ns.db.commCeiling)
	Comm.ceiling = saved and math.min(Comm.RATE_MAX, math.max(Comm.RATE_MIN * 2, math.floor(saved * 1.1))) or Comm.CEILING_START
	Comm.rate = Comm.ceiling
	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
		C_ChatInfo.RegisterAddonMessagePrefix(Comm.PREFIX)
	elseif RegisterAddonMessagePrefix then
		RegisterAddonMessagePrefix(Comm.PREFIX)
	end
	ns.Every("commSweep", Comm.Sweep)
end

ns.On("CHAT_MSG_ADDON", function(_, prefix, packet, distribution, sender, ...)
	if prefix == Comm.PREFIX then
		-- For the bug report: everything the game says about a sender (does Forever give more
		-- than the first name anywhere?)
		local extra = {}
		for i = 1, select("#", ...) do extra[i] = tostring((select(i, ...))) end
		Comm.lastSender = tostring(sender) .. " | " .. table.concat(extra, ", ")
	end
	Comm.Receive(prefix, packet, distribution, sender)
end)

-- Fields inside a payload are separated by "\31" (unit separator); helpers keep it consistent.
local SEP = "\31"
Comm.SEP = SEP
function Comm.Pack(...)
	local t = { ... }
	for i = 1, select("#", ...) do
		local v = t[i]
		v = v == nil and "" or tostring(v)
		t[i] = v:gsub(SEP, "")
	end
	return table.concat(t, SEP, 1, select("#", ...))
end
function Comm.Unpack(payload)
	local out = {}
	for field in ((payload or "") .. SEP):gmatch("(.-)" .. SEP) do out[#out + 1] = field end
	return unpack(out)
end

-- Version check: who in the guild runs which version.
-- A HELLO goes to the guild at login. Whoever hears one from someone new whispers theirs back
-- ("<version>;r"), so a guildmate who logs in later still learns who was already online.
Comm.versions = {}
Comm.Register("HELLO", function(sender, payload, distribution)
	local version, reply = tostring(payload or ""):match("^([^;]*);?(r?)$")
	version = version or ""
	local new = Comm.versions[sender] == nil
	Comm.versions[sender] = version
	ns.Trace("roster", "%s is running %s", sender, tostring(version))
	ns.Send("VERSION_SEEN", sender, version)
	ns.Send("ADDON_HELLO", sender, reply == "r")
	if new and reply ~= "r" and sender ~= ns.PlayerName() then
		Comm.Send("HELLO", ns.VERSION .. ";r", "WHISPER", sender)
	end
end)
function Comm:OnLogin()
	ns.Later("hello", function() Comm.Send("HELLO", ns.VERSION) end)
end
