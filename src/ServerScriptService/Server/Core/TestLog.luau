--!nonstrict
-- ServerScriptService.Server.Core.TestLog  [T04]
-- 15분 테스트 판정 자료(계획 4.4 Core.TestLog). 플레이어별 요약을 서버 메모리에 쌓고, 퇴장·종료 때 DataStore "SMT_TestLog"에
-- 한 건씩 쓴다. 값은 uid·숫자·서버가 정한 키뿐이다(클라이언트 문자열 없음).
--   켜짐 조건: not IsStudio() and Tables.Data.ENV == "Test" and Tables.Data.TESTLOG_ENABLED. Studio에서는 메모리에만 두고 QA로 읽는다.
--   키   R<ROUND>/<YYYYMMDD>/<JobId 앞 8자>/<uid>/<n>  (n = 이 서버에서 그 uid의 접속 순번. 재접속해도 첫 세션 기록을 덮어쓰지 않는다.
--        서버 요약은 R<ROUND>/<YYYYMMDD>/<JobId 앞 8자>/server). 50자 이하. SetAsync 옵션 userIds = { uid }.
--        YYYYMMDD는 UTC 날짜다(os.date("!%Y%m%d")). 한국 시간 오전 9시 전에 한 테스트는 전날 날짜로 저장되니, 수집(계획 9.4)은
--        날짜가 아니라 R<ROUND>/ 접두사로 읽거나 UTC 날짜를 쓴다.
--   종료 때 쓰기 조건(SB-DT-06(3)의 기록된 예외): 병렬 시작 / 프로필 EndSession이 먼저 / 실패가 종료·저장에 영향 0
--        (pcall, 재시도 3회, SHUTDOWN_WAIT_SECONDS 상한) / ENV Test 게시본에서만 / 건수 상한과 프로필 저장 몫을 남기는 예산 임계(NR-02).
--   Log를 require하지 않는다(print·warn 직접). HttpService를 쓰지 않고 레코드 크기는 직접 센다.
-- 기록 이벤트 키: event(player, "revert", { stallS, pingMs, applied }), ("nodeWait" | "firstSwing" | "fullToSell", { secs }).

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local TestLog = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): isStudio, data, store, budget, wait, clock, time, jobId, placeVersion,
-- secLog, nodeService, remoteGuard, sessionMetrics
TestLog._deps = nil

local RECORD_VERSION = 1
local MAX_BEATS = 200
local MAX_TRIPS = 100
local MAX_REVERTS = 50
local MAX_FULL_TO_SELL = 30
local MAX_NODE_WAIT_SAMPLES = 300
local MAX_COUNT_KEYS = 32
local MAX_SEC_KEYS = 60
local MAX_RECORDS = 60
local MAX_RECORD_BYTES = 64000
local MAX_ATTEMPTS = 3
local SERVER_MIN_WRITE_SECONDS = 60
local DEFAULT_SHUTDOWN_WAIT = 25
local TRIP_KEYS = { "secs", "band", "idle", "kg", "coins", "pingMs", "pick", "bag", "lv" }
local NODE_STAT_KEYS = { "breaks", "lastHitRatio", "damageShare", "lowHpHits" }

local EMPTY = {}

local function deps()
	return TestLog._deps or EMPTY
end

local function osClock()
	local f = deps().clock
	if f then
		return f()
	end
	return os.clock()
end

local function osTime()
	local f = deps().time
	if f then
		return f()
	end
	return os.time()
end

local function pause(seconds)
	local f = deps().wait
	if f then
		f(seconds)
	else
		task.wait(seconds)
	end
end

local function isStudio()
	local v = deps().isStudio
	if v ~= nil then
		return v
	end
	return RunService:IsStudio()
end

local function finite(x)
	return type(x) == "number" and x == x and math.abs(x) ~= math.huge
end

local function round1(x)
	return math.floor(x * 10 + 0.5) / 10
end

local function round3(x)
	return math.floor(x * 1000 + 0.5) / 1000
end

local function num(x)
	if finite(x) then
		return round3(x)
	end
	return nil
end

local function token(v, maxChars)
	if v == nil then
		return "-"
	end
	local s = string.gsub(tostring(v), "[^%w_%.%-:]", "_")
	if s == "" then
		return "-"
	end
	return string.sub(s, 1, maxChars or 32)
end

local function deepCopy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = deepCopy(x)
	end
	return out
end

local function copyList(list)
	local out = table.create(#list)
	for i, row in ipairs(list) do
		out[i] = if type(row) == "table" then table.clone(row) else row
	end
	return out
end

-- 다른 모듈(늦은 require) -------------------------------------------------------

local cachedData = nil

local function dataTable()
	local v = deps().data
	if v ~= nil then
		return v
	end
	if cachedData ~= nil then
		return cachedData
	end
	local tables = script.Parent.Parent:FindFirstChild("Tables")
	local module = tables and tables:FindFirstChild("Data")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			cachedData = result
			return result
		end
	end
	return nil
end

local function lateModule(folderName, moduleName, depKey)
	local override = deps()[depKey]
	if override ~= nil then
		return override
	end
	local folder = script.Parent.Parent:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function placeVersion()
	local v = deps().placeVersion
	if v ~= nil then
		return v
	end
	return game.PlaceVersion
end

local function job8()
	local id = deps().jobId
	if id == nil then
		id = game.JobId
	end
	local s = string.gsub(string.sub(id, 1, 8), "[^%w]", "0")
	if s == "" then
		return "00000000"
	end
	return s
end

-- UTC 날짜(키 가운데 칸). 한국 시간과 하루 어긋날 수 있다(위 머리 설명).
local function dayString()
	return os.date("!%Y%m%d", osTime())
end

local function roundNumber()
	local data = dataTable()
	local r = data and tonumber(data.ROUND) or 0
	return math.max(0, math.floor(r))
end

-- 켜짐 조건 ----------------------------------------------------------------------

function TestLog.isEnabled()
	if isStudio() then
		return false
	end
	local data = dataTable()
	return data ~= nil and data.ENV == "Test" and data.TESTLOG_ENABLED == true
end

-- 레코드 -------------------------------------------------------------------------

local records = {}
local byPlayer = setmetatable({}, { __mode = "k" })
local joinCount = {}

local server = {
	startedAt = nil,
	day = nil,
	boot = nil,
	playersMax = 0,
	dtP95Max = 0,
	sessions = 0,
	dropped = {},
	node = { players = 0, breaks = 0, lowHpHits = 0, lastHitRatio = 0, damageShare = 0 },
	lastWrite = -math.huge,
}

local function validPlayer(player)
	return type(player) == "table" or typeof(player) == "Instance"
end

local function trimRecords()
	while #records > MAX_RECORDS do
		local index = 1
		for i, rec in ipairs(records) do
			if rec.captured then
				index = i
				break
			end
		end
		table.remove(records, index)
	end
end

local function newRecord(player)
	local uid = player.UserId
	local n = (joinCount[uid] or 0) + 1
	joinCount[uid] = n
	local rec = {
		uid = uid,
		n = n,
		round = roundNumber(),
		ver = placeVersion(),
		job8 = job8(),
		day = dayString(),
		joinedAt = osTime(),
		t0 = osClock(),
		beats = {},
		trips = {},
		reverts = {},
		counts = {},
		countKeys = 0,
		nodeWaitSamples = {},
		fullToSell = {},
		drop = { beats = 0, trips = 0, reverts = 0, events = 0, counts = 0 },
		captured = false,
		flushed = false,
	}
	byPlayer[player] = rec
	records[#records + 1] = rec
	trimRecords()
	return rec
end

local function recordOf(player)
	if not validPlayer(player) then
		return nil
	end
	return byPlayer[player] or newRecord(player)
end

local function elapsed(rec)
	return round1(osClock() - rec.t0)
end

function TestLog.begin(player)
	recordOf(player)
end

-- [SMT][Beat]의 시각 t를 돌려준다(Log가 같은 값을 줄에 쓴다)
function TestLog.beat(player, kind, id)
	local rec = recordOf(player)
	if rec == nil then
		return 0
	end
	local t = elapsed(rec)
	if #rec.beats >= MAX_BEATS then
		rec.drop.beats += 1
		return t
	end
	rec.beats[#rec.beats + 1] = { t = t, kind = token(kind), id = token(id) }
	return t
end

function TestLog.trip(player, fields)
	local rec = recordOf(player)
	if rec == nil then
		return 0
	end
	local t = elapsed(rec)
	if #rec.trips >= MAX_TRIPS then
		rec.drop.trips += 1
		return t
	end
	local row = { t = t }
	if type(fields) == "table" then
		for _, key in ipairs(TRIP_KEYS) do
			local v = fields[key]
			if type(v) == "number" then
				row[key] = num(v)
			elseif type(v) == "string" and key == "band" then
				row[key] = token(v, 16)
			end
		end
	end
	rec.trips[#rec.trips + 1] = row
	return t
end

function TestLog.count(player, key, delta)
	local rec = recordOf(player)
	if rec == nil or not finite(delta) then
		return
	end
	key = token(key, 24)
	if rec.counts[key] == nil then
		if rec.countKeys >= MAX_COUNT_KEYS then
			rec.drop.counts += 1
			return
		end
		rec.countKeys += 1
		rec.counts[key] = 0
	end
	rec.counts[key] = round3(rec.counts[key] + delta)
end

local function firstNumber(fields, names)
	for _, name in ipairs(names) do
		local v = fields[name]
		if finite(v) then
			return round3(v)
		end
	end
	return nil
end

function TestLog.event(player, key, fields)
	local rec = recordOf(player)
	if rec == nil then
		return
	end
	if type(fields) ~= "table" then
		fields = EMPTY
	end
	if key == "revert" then
		if #rec.reverts >= MAX_REVERTS then
			rec.drop.reverts += 1
			return
		end
		local applied = if fields.applied == 1 or fields.applied == true then 1 else 0
		rec.reverts[#rec.reverts + 1] = {
			t = elapsed(rec),
			stallS = num(fields.stallS) or 0,
			pingMs = num(fields.pingMs) or 0,
			applied = applied,
		}
	elseif key == "nodeWait" then
		local v = firstNumber(fields, { "secs", "s", "value" })
		if v ~= nil and #rec.nodeWaitSamples < MAX_NODE_WAIT_SAMPLES then
			rec.nodeWaitSamples[#rec.nodeWaitSamples + 1] = v
		end
	elseif key == "firstSwing" then
		local v = firstNumber(fields, { "secs", "s", "value" })
		if v ~= nil and rec.firstSwingS == nil then
			rec.firstSwingS = v
		end
	elseif key == "fullToSell" then
		local v = firstNumber(fields, { "secs", "s", "value" })
		if v ~= nil and #rec.fullToSell < MAX_FULL_TO_SELL then
			rec.fullToSell[#rec.fullToSell + 1] = v
		end
	else
		rec.drop.events += 1
	end
end

-- 크기를 직접 센다(HttpService 없이). JSON으로 쓸 때의 대략 바이트 수.
local function approxSize(v)
	local kind = type(v)
	if kind == "table" then
		local n = 2
		for k, x in pairs(v) do
			n += (if type(k) == "string" then #k + 3 else 1) + approxSize(x) + 1
		end
		return n
	elseif kind == "string" then
		return #v + 2
	elseif kind == "number" then
		return #tostring(v)
	elseif kind == "boolean" then
		return 5
	end
	return 4
end
TestLog.approxSize = approxSize

local function percentile(sorted, p)
	if #sorted == 0 then
		return 0
	end
	return sorted[math.max(1, math.ceil(#sorted * p))]
end

local function waitSummary(samples)
	if #samples == 0 then
		return nil
	end
	local sorted = table.clone(samples)
	table.sort(sorted)
	local mid = #sorted % 2 == 1 and sorted[(#sorted + 1) / 2] or (sorted[#sorted / 2] + sorted[#sorted / 2 + 1]) / 2
	return { n = #sorted, median = round3(mid), p90 = round3(percentile(sorted, 0.9)) }
end

-- 크기가 상한을 넘으면 가장 긴 배열부터 반으로 줄인다
local function fit(payload)
	local size = approxSize(payload)
	local guard = 0
	while size > MAX_RECORD_BYTES and guard < 10 do
		guard += 1
		local bigKey, bigLen = nil, 0
		for _, key in ipairs({ "beats", "trips", "reverts" }) do
			local list = payload[key]
			if list and #list > bigLen then
				bigKey, bigLen = key, #list
			end
		end
		if bigKey == nil or bigLen <= 1 then
			break
		end
		local keep = math.floor(bigLen / 2)
		for i = bigLen, keep + 1, -1 do
			payload[bigKey][i] = nil
		end
		payload.drop = payload.drop or {}
		payload.drop[bigKey] = (payload.drop[bigKey] or 0) + (bigLen - keep)
		size = approxSize(payload)
	end
	return payload
end

local function buildPayload(rec)
	local p = {
		v = RECORD_VERSION,
		uid = rec.uid,
		n = rec.n,
		round = rec.round,
		ver = rec.ver,
		job8 = rec.job8,
		joinedAt = rec.joinedAt,
		seconds = rec.seconds or math.floor(osClock() - rec.t0),
		beats = copyList(rec.beats),
		trips = copyList(rec.trips),
		reverts = copyList(rec.reverts),
		wouldAct = rec.wouldAct or 0,
		nodeStats = if rec.nodeStats then table.clone(rec.nodeStats) else {},
	}
	if rec.sec then
		p.sec = table.clone(rec.sec)
	end
	if next(rec.counts) ~= nil then
		p.counts = table.clone(rec.counts)
	end
	local nodeWait = rec.nodeWait or waitSummary(rec.nodeWaitSamples)
	if nodeWait then
		p.nodeWait = table.clone(nodeWait)
	end
	if rec.firstSwingS ~= nil then
		p.firstSwingS = rec.firstSwingS
	end
	if #rec.fullToSell > 0 then
		p.fullToSellS = table.clone(rec.fullToSell)
	end
	if rec.session then
		p.session = table.clone(rec.session)
	end
	local drop = rec.drop
	if drop.beats > 0 or drop.trips > 0 or drop.reverts > 0 or drop.events > 0 or drop.counts > 0 then
		p.drop = table.clone(drop)
	end
	return fit(p)
end

local function playerKey(rec)
	return string.format("R%d/%s/%s/%d/%d", rec.round, rec.day, rec.job8, rec.uid, rec.n)
end

local function serverKey()
	return string.format("R%d/%s/%s/server", roundNumber(), server.day or dayString(), job8())
end

-- NodeService.stats의 반환 모양은 계약에 없다: 계정별 표(userId 키) 또는 한 계정의 표를 모두 받는다.
local function pickNodeStats(raw, uid)
	if type(raw) ~= "table" then
		return nil, nil
	end
	local s = raw
	if type(raw[uid]) == "table" then
		s = raw[uid]
	elseif type(raw[tostring(uid)]) == "table" then
		s = raw[tostring(uid)]
	elseif type(raw.byUser) == "table" and type(raw.byUser[uid]) == "table" then
		s = raw.byUser[uid]
	elseif type(raw.players) == "table" and type(raw.players[uid]) == "table" then
		s = raw.players[uid]
	end
	local out, found = {}, false
	for _, key in ipairs(NODE_STAT_KEYS) do
		local v = num(s[key])
		if v ~= nil then
			found = true
		end
		out[key] = v or 0
	end
	local wait = nil
	if type(s.nodeWait) == "table" then
		wait = { n = num(s.nodeWait.n) or 0, median = num(s.nodeWait.median) or 0, p90 = num(s.nodeWait.p90) or 0 }
	end
	if not found then
		return nil, wait
	end
	return out, wait
end

local function readNodeStats(player, uid)
	local nodeService = lateModule("Services", "NodeService", "nodeService")
	if nodeService == nil or type(nodeService.stats) ~= "function" then
		return nil, nil
	end
	for _, arg in ipairs({ uid, player }) do
		local ok, raw = pcall(nodeService.stats, arg)
		if ok then
			local stats, wait = pickNodeStats(raw, uid)
			if stats then
				return stats, wait
			end
		end
	end
	local ok, raw = pcall(nodeService.stats)
	if ok then
		return pickNodeStats(raw, uid)
	end
	return nil, nil
end

-- 퇴장·종료 때 플레이어 요약을 메모리에서 확정한다(동기, 양보 없음, 1회).
function TestLog.capture(player)
	local rec = recordOf(player)
	if rec == nil or rec.captured then
		return
	end
	rec.captured = true
	rec.seconds = math.floor(osClock() - rec.t0)
	local uid = rec.uid

	local secLog = lateModule("Security", "SecLog", "secLog")
	if secLog and type(secLog.totalsFor) == "function" then
		local ok, totals = pcall(secLog.totalsFor, uid)
		if ok and type(totals) == "table" then
			local sec, count = {}, 0
			for sig, n in pairs(totals) do
				if type(sig) == "string" and finite(n) and count < MAX_SEC_KEYS then
					sec[token(sig, 32)] = n
					count += 1
				end
			end
			rec.sec = sec
			rec.wouldAct = if finite(totals.WOULD_ACT) then totals.WOULD_ACT else 0
		end
	end

	local metrics = lateModule("Core", "SessionMetrics", "sessionMetrics")
	if metrics and type(metrics.peek) == "function" then
		local ok, row = pcall(metrics.peek, player)
		if ok and type(row) == "table" then
			rec.session = row
		end
	end

	local stats, wait = readNodeStats(player, uid)
	rec.nodeStats = stats
	rec.nodeWait = wait

	local guard = lateModule("Security", "RemoteGuard", "remoteGuard")
	if guard and type(guard.stats) == "function" then
		local ok, result = pcall(guard.stats, player)
		if ok and type(result) == "table" and type(result.dropped) == "table" then
			for name, n in pairs(result.dropped) do
				if type(name) == "string" and finite(n) then
					local key = token(name, 32)
					server.dropped[key] = (server.dropped[key] or 0) + n
				end
			end
		end
	end

	server.sessions += 1
	if stats then
		local node = server.node
		node.players += 1
		node.breaks += stats.breaks
		node.lowHpHits += stats.lowHpHits
		node.lastHitRatio += stats.lastHitRatio
		node.damageShare += stats.damageShare
	end

	rec.payload = buildPayload(rec)
end

-- DataStore 쓰기 ------------------------------------------------------------------

local pendingCount = 0
local writeStats = { written = 0, failed = 0, skipped = 0 }

local function shutdownWait()
	local data = dataTable()
	local v = data and tonumber(data.SHUTDOWN_WAIT_SECONDS)
	if v and v > 0 then
		return v
	end
	return DEFAULT_SHUTDOWN_WAIT
end

local function budgetAllows()
	local lowest
	local override = deps().budget
	if override then
		lowest = override()
	else
		local service = game:GetService("DataStoreService")
		lowest = math.huge
		for _, requestType in ipairs({ Enum.DataStoreRequestType.SetIncrementAsync, Enum.DataStoreRequestType.UpdateAsync }) do
			local ok, value = pcall(function()
				return service:GetRequestBudgetForRequestType(requestType)
			end)
			if not ok or type(value) ~= "number" then
				return false
			end
			lowest = math.min(lowest, value)
		end
	end
	if type(lowest) ~= "number" then
		return false
	end
	-- 프로필 저장 몫: 접속 중인 플레이어마다 2건 + 여유 4건을 남긴다
	local reserve = (#Players:GetPlayers() + 1) * 2 + 4
	return lowest - 1 >= reserve
end

local function openStore()
	local override = deps().store
	if override ~= nil then
		return override
	end
	local data = dataTable()
	return game:GetService("DataStoreService"):GetDataStore(data.TESTLOG_STORE)
end

-- 병렬로 시작하고(task.spawn) 오류·예산 부족·시간 초과가 있어도 호출한 쪽에는 아무 영향이 없다.
local function writeAsync(key, payload, userIds)
	pendingCount += 1
	task.spawn(function()
		local outcome = "failed"
		local ok = pcall(function()
			local startedAt = osClock()
			local limit = shutdownWait()
			for attempt = 1, MAX_ATTEMPTS do
				if osClock() - startedAt >= limit then
					break
				end
				if not budgetAllows() then
					writeStats.skipped += 1
					outcome = "skipped(budget)"
					return
				end
				local stored = pcall(function()
					return openStore():SetAsync(key, payload, userIds)
				end)
				if stored then
					writeStats.written += 1
					outcome = "ok"
					return
				end
				if attempt < MAX_ATTEMPTS then
					pause(attempt)
				end
			end
			writeStats.failed += 1
		end)
		if not ok then
			writeStats.failed += 1
		end
		pendingCount -= 1
		if outcome ~= "ok" then
			warn(string.format("[SMT][TestLog][W] write %s key=%s", outcome, key)) -- Log를 거치지 않는다(Log -> TestLog 한 방향)
		end
	end)
end

function TestLog.flush(player)
	local rec = byPlayer[player]
	if rec == nil then
		return
	end
	if not rec.captured then
		TestLog.capture(player)
	end
	if rec.flushed then
		return
	end
	rec.flushed = true -- 접속당 1건
	if not TestLog.isEnabled() then
		return
	end
	writeAsync(playerKey(rec), rec.payload, if rec.uid > 0 then { rec.uid } else nil)
end

-- 서버 기록 -----------------------------------------------------------------------

function TestLog.setBoot(fields)
	if type(fields) ~= "table" then
		return
	end
	local boot = {}
	for _, key in ipairs({ "mode", "env", "round", "enforce", "qa", "testlog", "ver" }) do
		local v = fields[key]
		if type(v) == "number" then
			boot[key] = num(v)
		elseif v ~= nil then
			boot[key] = token(v, 24)
		end
	end
	server.boot = boot
	server.startedAt = server.startedAt or osTime()
	server.day = server.day or dayString()
end

function TestLog.sampleServer(playerCount, dtP95)
	if finite(playerCount) and playerCount > server.playersMax then
		server.playersMax = playerCount
	end
	if finite(dtP95) and dtP95 > server.dtP95Max then
		server.dtP95Max = round1(dtP95)
	end
end

local function serverPayload(reason)
	local startedAt = server.startedAt or osTime()
	local dropped = table.clone(server.dropped)
	local guard = lateModule("Security", "RemoteGuard", "remoteGuard")
	if guard and type(guard.stats) == "function" then
		for _, player in ipairs(Players:GetPlayers()) do
			local ok, result = pcall(guard.stats, player)
			if ok and type(result) == "table" and type(result.dropped) == "table" then
				for name, n in pairs(result.dropped) do
					if type(name) == "string" and finite(n) then
						local key = token(name, 32)
						dropped[key] = (dropped[key] or 0) + n
					end
				end
			end
		end
	end
	local totals = nil
	local secLog = lateModule("Security", "SecLog", "secLog")
	if secLog and type(secLog.totals) == "function" then
		local ok, result = pcall(secLog.totals)
		if ok and type(result) == "table" then
			totals = {}
			local count = 0
			for sig, n in pairs(result) do
				if type(sig) == "string" and finite(n) and count < MAX_SEC_KEYS then
					totals[token(sig, 32)] = n
					count += 1
				end
			end
		end
	end
	local node = server.node
	local nodeStats = { players = node.players, breaks = node.breaks, lowHpHits = node.lowHpHits, lastHitRatio = 0, damageShare = 0 }
	if node.players > 0 then
		nodeStats.lastHitRatio = round3(node.lastHitRatio / node.players)
		nodeStats.damageShare = round3(node.damageShare / node.players)
	end
	return {
		v = RECORD_VERSION,
		round = roundNumber(),
		ver = placeVersion(),
		job8 = job8(),
		reason = token(reason, 16),
		startedAt = startedAt,
		uptime = math.max(0, osTime() - startedAt),
		boot = if server.boot then table.clone(server.boot) else {},
		playersMax = server.playersMax,
		dtP95Max = server.dtP95Max,
		sessions = server.sessions,
		totals = totals or {},
		dropped = dropped,
		nodeStats = nodeStats,
	}
end

-- 서버 요약(5분마다·종료 때). 종료("close")는 시간 간격 제한 없이 쓴다.
function TestLog.flushServer(reason)
	if not TestLog.isEnabled() then
		return
	end
	local t = osClock()
	if reason ~= "close" and t - server.lastWrite < SERVER_MIN_WRITE_SECONDS then
		return
	end
	server.lastWrite = t
	writeAsync(serverKey(), serverPayload(reason), nil)
end

function TestLog.pending()
	return pendingCount
end

-- 종료 처리용: 진행 중인 쓰기가 끝나거나 시간이 다 될 때까지 기다린다. 끝났으면 true.
-- 시간 기준(deadline)과 별개로 반복 횟수에도 상한을 둔다(W1-35). 주입한 시계가 안 가거나 pause가 양보하지 않아도 끝나게 하는 안전망이다.
-- 운영에서는 pause(0.1)마다 시계가 0.1초 이상 가므로 시간 기준으로 먼저 끝나고 횟수 상한은 걸리지 않는다(동작은 그대로).
function TestLog.waitIdle(timeoutSeconds)
	local timeout = timeoutSeconds or DEFAULT_SHUTDOWN_WAIT
	local deadline = osClock() + timeout
	local loops, maxLoops = 0, math.ceil(timeout / 0.1) * 2 + 10
	while pendingCount > 0 and osClock() < deadline and loops < maxLoops do
		loops += 1
		pause(0.1)
	end
	return pendingCount == 0
end

function TestLog.writeStats()
	return table.clone(writeStats)
end

-- QA용 ----------------------------------------------------------------------------

function TestLog.dump(uid)
	local out = { enabled = TestLog.isEnabled(), sessions = {}, pending = pendingCount, writes = table.clone(writeStats) }
	for _, rec in ipairs(records) do
		if uid == nil or rec.uid == uid then
			local view = if rec.payload then deepCopy(rec.payload) else buildPayload(rec)
			view.key = playerKey(rec)
			view.captured = rec.captured
			view.flushed = rec.flushed
			out.sessions[#out.sessions + 1] = view
		end
	end
	if uid == nil then
		out.server = serverPayload("dump")
		out.serverKey = serverKey()
	end
	return out
end

-- 그 플레이어의 메모리 기록 요약(QA state.testLog)
function TestLog.summaryOf(player)
	local rec = if validPlayer(player) then byPlayer[player] else nil
	if rec == nil then
		return nil
	end
	return {
		n = rec.n,
		key = playerKey(rec),
		beats = #rec.beats,
		trips = #rec.trips,
		reverts = #rec.reverts,
		counts = table.clone(rec.counts),
		drop = table.clone(rec.drop),
		captured = rec.captured,
		flushed = rec.flushed,
	}
end

return TestLog
