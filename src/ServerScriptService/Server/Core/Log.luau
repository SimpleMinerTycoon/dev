--!nonstrict
-- ServerScriptService.Server.Core.Log  [T04]
-- 서버 로그 단일 입구(계획 4.4). print·warn을 직접 쓰지 않는다.
--   형식  [SMT][범주][D/I/W/E] msg k=v ...   (키 알파벳순)
--   uid만 남긴다. 이름·표시 이름은 쓰지 않는다(SB-LG-03): Player를 넘기면 UserId로 바뀌고, 이름 키는 버린다.
--   오류 문장 같은 글자 속에 지금 서버 플레이어의 이름·표시 이름이 들어 있으면(예: 'Workspace.<이름>.HumanoidRootPart')
--   msg와 문자열 값을 내보내기 전에 uid:<UserId>로 바꾼다.
--   예외: Log.trip 의 필드 값은 서버가 정한 값(band 등)이라 이름 치환을 건너뛴다(표시 이름이 Deep 이어도 band=Deep 이 그대로 나온다, W1-86).
--   그래서 Log.trip·Log.beat 의 필드 값에는 계정 이름·표시 이름을 넣지 않는다(식별은 uid). msg·err 같은 자유 문장과 다른 로그 함수는 지금처럼 치환한다.
--   깨진 UTF-8(한글이 바이트 단위로 잘려 들어온 오류 문장 등)은 깨진 바이트를 ?로 바꿔서, 출력 줄은 늘 유효한 UTF-8이다.
--   (범주, msg)당 5초에 1줄, 다음에 나오는 줄에 suppressed=N. 전역 토큰 버킷은 초당 20줄.
--   beat·trip(F5)은 (범주, msg) 억제에서 빼고 전역 버킷만 적용한다(PR-01). summary·boot·system 줄은 별도 한도.
--   호출하는 쪽은 서버가 정한 이름과 숫자만 넘긴다. 클라이언트가 만든 문자열은 원문으로 쓰지 않는다(SB-LG-06).
-- TestLog는 Log를 require하지 않는다(Log -> TestLog 한 방향).

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Log = {}

local SUPPRESS_SECONDS = 5
local BUCKET_CAPACITY = 20 -- 전역: 초당 20줄
local BUCKET_REFILL_PER_SEC = 20
local DROP_REPORT_SECONDS = 10
local SYSTEM_CAPACITY = 40 -- 시스템 줄(BootCheck 표, 부팅 줄)은 따로 센다
local SYSTEM_REFILL_PER_SEC = 8
local SUMMARY_MIN_SECONDS = 5
local DT_WINDOW = 300 -- 최근 약 5초(60Hz) Heartbeat 간격

local LEVELS = { D = 1, I = 2, W = 3, E = 4 }
local BANNED_KEYS = { name = true, displayname = true, username = true, playername = true, nick = true }

-- 시험용 이음매(Edit 자체 점검만 쓴다): _sink(level, line)를 두면 출력 대신 받는다. _clock은 가짜 시계. _f5는 F5 줄 스위치.
-- _players는 Players:GetPlayers() 대신 쓸 가짜 목록을 돌려주는 함수(항목은 Name·DisplayName·UserId를 가진 표).
Log._sink = nil
Log._clock = nil
Log._f5 = nil
Log._minLevel = nil
Log._players = nil

local isStudio = RunService:IsStudio()

local function now()
	local clock = Log._clock
	if clock then
		return clock()
	end
	return os.clock()
end

local function minLevel()
	if Log._minLevel then
		return Log._minLevel
	end
	return if isStudio then LEVELS.D else LEVELS.I
end

local function output(level, line)
	local sink = Log._sink
	if sink then
		sink(level, line)
	elseif level == "W" or level == "E" then
		warn(line)
	else
		print(line)
	end
end

-- 글자 수(바이트가 아니라)로 자른다. 한글이 반으로 잘리지 않게 한다.
local function truncate(s, maxChars)
	local len = utf8.len(s)
	if len == nil then
		return string.sub(s, 1, maxChars)
	end
	if len <= maxChars then
		return s
	end
	return string.sub(s, 1, utf8.offset(s, maxChars + 1) - 1)
end

-- 깨진 UTF-8(호출하는 쪽이 한글 오류 문장을 바이트 단위로 잘라 넘긴 경우 등)은 깨진 바이트를 ?로 바꾼다.
-- 깨진 글자가 출력에 섞이면 Studio 출력을 읽는 도구(MCP)가 응답하지 않을 수 있어서, 줄은 늘 유효한 UTF-8로 내보낸다(규칙 (9)(e)).
local function repairUtf8(s)
	if utf8.len(s) ~= nil then
		return s
	end
	local parts, pos = {}, 1
	for _ = 1, #s do -- 한 번에 1바이트 이상 나아가므로 #s번이면 끝난다
		local len, bad = utf8.len(s, pos)
		if len ~= nil then
			parts[#parts + 1] = string.sub(s, pos)
			return table.concat(parts)
		end
		parts[#parts + 1] = string.sub(s, pos, bad - 1)
		parts[#parts + 1] = "?"
		pos = bad + 1
	end
	return table.concat(parts)
end

local function cleanText(s, maxChars)
	s = repairUtf8(s)
	s = string.gsub(s, "%c", " ")
	s = string.gsub(s, '"', "'")
	return truncate(s, maxChars)
end

-- 이름표 값(종류·id 등 서버가 정한 짧은 글자): 영문·숫자·_ . - : 만 남긴다.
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

local function formatNumber(v)
	if v ~= v then
		return "nan"
	elseif v == math.huge then
		return "inf"
	elseif v == -math.huge then
		return "-inf"
	elseif v == math.floor(v) and math.abs(v) < 1e15 then
		return string.format("%d", v)
	end
	return string.format("%.4g", v)
end

-- 글자 속 플레이어 이름 지우기 (SB-LG-03) ----------------------------------------------
-- pcall 오류 문장에는 'Workspace.<플레이어 이름>.HumanoidRootPart' 같은 인스턴스 경로가 들어갈 수 있다. 내보내기 전에
-- 지금 서버에 있는 플레이어의 Name·DisplayName을 uid:<UserId>로 바꾼다. 긴 이름부터 바꿔서 한 이름이 다른 이름 안에 들어 있어도
-- 남는 글자가 없게 한다. 3자 미만은 일반 낱말과 가를 수 없어 건너뛴다(Roblox 이름은 3자 이상이다).
local MIN_NAME_CHARS = 3

local function replacePlain(text, find, replacement)
	local first, last = string.find(text, find, 1, true)
	if first == nil then
		return text
	end
	local parts, pos = {}, 1
	while first ~= nil do
		parts[#parts + 1] = string.sub(text, pos, first - 1)
		parts[#parts + 1] = replacement
		pos = last + 1
		first, last = string.find(text, find, pos, true)
	end
	parts[#parts + 1] = string.sub(text, pos)
	return table.concat(parts)
end

local function scrubNames(text)
	local provider = Log._players
	local list = if provider then provider() else Players:GetPlayers()
	local hide = {}
	for _, p in ipairs(list) do
		local tag = "uid:" .. formatNumber(if type(p.UserId) == "number" then p.UserId else 0)
		for _, name in ipairs({ p.Name, p.DisplayName }) do
			if type(name) == "string" and #name >= MIN_NAME_CHARS then
				hide[#hide + 1] = { name = name, tag = tag }
			end
		end
	end
	if #hide == 0 then
		return text
	end
	table.sort(hide, function(a, b)
		return #a.name > #b.name
	end)
	for _, item in ipairs(hide) do
		text = replacePlain(text, item.name, item.tag)
	end
	return text
end

local function formatValue(v, noScrub)
	local kind = typeof(v)
	if kind == "number" then
		return formatNumber(v)
	elseif kind == "boolean" then
		return if v then "true" else "false"
	elseif kind == "string" then
		if not noScrub then
			v = scrubNames(v)
		end
		if #v <= 64 and string.match(v, "^[%w_%.%-:/]+$") then
			return v
		end
		return '"' .. cleanText(v, 120) .. '"'
	elseif kind == "Instance" then
		if v:IsA("Player") then
			return formatNumber(v.UserId) -- 이름 대신 UserId
		end
		return v.ClassName
	end
	return "<" .. kind .. ">"
end

-- noScrub = true 이면 문자열 값의 이름 치환을 건너뛴다(Log.trip 전용, W1-86)
local function fieldString(fields, noScrub)
	if type(fields) ~= "table" then
		return ""
	end
	local keys = {}
	for k in pairs(fields) do
		if type(k) == "string" and string.match(k, "^[%a_][%w_]*$") and not BANNED_KEYS[string.lower(k)] then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	local parts = table.create(#keys)
	for i, k in ipairs(keys) do
		parts[i] = k .. "=" .. formatValue(fields[k], noScrub)
	end
	return table.concat(parts, " ")
end

local function uidOf(player)
	if type(player) == "number" then
		return player
	end
	if type(player) == "table" or typeof(player) == "Instance" then
		local uid = player.UserId
		if type(uid) == "number" then
			return uid
		end
	end
	return 0
end

-- 전역 토큰 버킷 ---------------------------------------------------------------

local bucket = { tokens = BUCKET_CAPACITY, at = nil }
local system = { tokens = SYSTEM_CAPACITY, at = nil }
local dropped = 0
local lastDropReport = -math.huge

local function take(b, capacity, refill, t)
	if b.at == nil then
		b.at = t
	end
	b.tokens = math.min(capacity, b.tokens + (t - b.at) * refill)
	b.at = t
	if b.tokens >= 1 then
		b.tokens -= 1
		return true
	end
	return false
end

local function noteDrop(t)
	dropped += 1
	if t - lastDropReport >= DROP_REPORT_SECONDS then
		lastDropReport = t
		output("W", string.format("[SMT][LogDrop] n=%d", dropped))
		dropped = 0
	end
end

-- (범주, msg) 억제 -------------------------------------------------------------

local lastEmit = {}
local lastEmitCount = 0

local function emit(level, category, msg, fields)
	if LEVELS[level] < minLevel() then
		return
	end
	msg = cleanText(scrubNames(tostring(msg)), 160)
	local t = now()
	local key = category .. "|" .. msg
	local entry = lastEmit[key]
	if entry and t - entry.t < SUPPRESS_SECONDS then
		entry.n += 1
		return
	end
	if not take(bucket, BUCKET_CAPACITY, BUCKET_REFILL_PER_SEC, t) then
		noteDrop(t)
		return
	end
	local suppressed = if entry then entry.n else 0
	if entry then
		entry.t = t
		entry.n = 0
	else
		if lastEmitCount >= 512 then
			lastEmit = {}
			lastEmitCount = 0
		end
		lastEmit[key] = { t = t, n = 0 }
		lastEmitCount += 1
	end
	local line = string.format("[SMT][%s][%s] %s", category, level, msg)
	local extra = fieldString(fields)
	if extra ~= "" then
		line ..= " " .. extra
	end
	if suppressed > 0 then
		line ..= " suppressed=" .. suppressed
	end
	output(level, line)
end

local loggers = {}

function Log.get(category)
	category = tostring(category)
	if not string.match(category, "^[%w_]+$") then
		category = "Misc"
	end
	local existing = loggers[category]
	if existing then
		return existing
	end
	local logger = {}
	function logger:debug(msg, fields)
		emit("D", category, msg, fields)
	end
	function logger:info(msg, fields)
		emit("I", category, msg, fields)
	end
	function logger:warn(msg, fields)
		emit("W", category, msg, fields)
	end
	function logger:error(msg, fields)
		emit("E", category, msg, fields)
	end
	loggers[category] = logger
	return logger
end

-- 시스템 줄: 서버가 만든 표·요약. (범주, msg) 억제와 전역 버킷은 면제, 별도 한도(용량 40, 초당 8줄)만 적용한다.
function Log.system(category, level, msg, fields)
	category = if string.match(tostring(category), "^[%w_]+$") then tostring(category) else "Misc"
	if not LEVELS[level] then
		level = "I"
	end
	if not take(system, SYSTEM_CAPACITY, SYSTEM_REFILL_PER_SEC, now()) then
		return
	end
	local line = string.format("[SMT][%s][%s] %s", category, level, cleanText(scrubNames(tostring(msg)), 160))
	local extra = fieldString(fields)
	if extra ~= "" then
		line ..= " " .. extra
	end
	output(level, line)
end

-- 늦은 require ------------------------------------------------------------------

local testLogModule = nil

local function testLog()
	if testLogModule == nil then
		-- 형제 모듈을 이름으로 찾는 줄도 pcall 안에 둔다(TestLog가 없는 사본 폴더에서 오류가 나지 않게)
		local ok, m = pcall(function()
			return require(script.Parent.TestLog)
		end)
		testLogModule = if ok then m else false
	end
	return testLogModule or nil
end

local function sessionMetrics()
	local ok, m = pcall(require, script.Parent.SessionMetrics)
	return if ok then m else nil
end

local f5Cache = nil

local function f5Lines()
	if Log._f5 ~= nil then
		return Log._f5
	end
	if f5Cache ~= nil then
		return f5Cache
	end
	local ok, value = pcall(function()
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local cfg = require(shared.Config)
		return cfg.Play.Analytics.f5Lines
	end)
	if ok and type(value) == "boolean" then
		f5Cache = value
		return value
	end
	return true -- Config가 아직 없으면 켜진 것으로 본다(캐시하지 않는다)
end

-- F5 비트·트립 ------------------------------------------------------------------

-- [SMT][Beat] uid= t= kind= id=   (+ TestLog.beat). 5초 억제에서 빠지고 전역 버킷만 쓴다.
function Log.beat(player, kind, id)
	local tl = testLog()
	local t = 0
	if tl then
		local ok, result = pcall(tl.beat, player, kind, id)
		if ok and type(result) == "number" then
			t = result
		end
	end
	if not f5Lines() then
		return
	end
	local clock = now()
	if not take(bucket, BUCKET_CAPACITY, BUCKET_REFILL_PER_SEC, clock) then
		noteDrop(clock)
		return
	end
	output(
		"I",
		string.format("[SMT][Beat] uid=%s t=%s kind=%s id=%s", formatNumber(uidOf(player)), formatNumber(t), token(kind), token(id))
	)
end

-- [SMT][Trip] uid= t= 나머지 키 알파벳순   (+ TestLog.trip). f5Lines가 꺼져도 TestLog에는 쌓는다.
-- 필드 값은 이름 치환을 건너뛴다(W1-86): 서버가 정한 값만 넘기고 계정 이름·표시 이름은 넣지 않는다(식별은 uid).
function Log.trip(player, fields)
	local tl = testLog()
	local t = 0
	if tl then
		local ok, result = pcall(tl.trip, player, fields)
		if ok and type(result) == "number" then
			t = result
		end
	end
	if not f5Lines() then
		return
	end
	local clock = now()
	if not take(bucket, BUCKET_CAPACITY, BUCKET_REFILL_PER_SEC, clock) then
		noteDrop(clock)
		return
	end
	local extra = fieldString(fields, true) -- 필드 값은 이름 치환을 건너뛴다(W1-86)
	local line = string.format("[SMT][Trip] uid=%s t=%s", formatNumber(uidOf(player)), formatNumber(t))
	if extra ~= "" then
		line ..= " " .. extra
	end
	output("I", line)
end

-- 서버 Heartbeat 간격 -------------------------------------------------------------

local dtSamples = {}
local dtIndex = 0
local heartbeat = nil

local function startSampler()
	if heartbeat then
		return
	end
	heartbeat = RunService.Heartbeat:Connect(function(dt)
		dtIndex = dtIndex % DT_WINDOW + 1
		dtSamples[dtIndex] = dt
	end)
end

-- 최근 표본의 95퍼센타일(ms). 표본이 없으면 0.
function Log.dtP95()
	local n = #dtSamples
	if n == 0 then
		return 0
	end
	local copy = table.clone(dtSamples)
	table.sort(copy)
	return copy[math.max(1, math.ceil(n * 0.95))] * 1000
end

-- 요약·부팅 ------------------------------------------------------------------------

local lastSummary = -math.huge
local bootDone = false

-- [SMT][SUM] players= dtP95= sells= nodes=  서버 1줄. 숫자만. force = true면 간격 제한을 건너뛴다(종료 마지막 줄).
function Log.summary(force)
	local t = now()
	if not force and t - lastSummary < SUMMARY_MIN_SECONDS then
		return
	end
	lastSummary = t
	local totals = {}
	local sm = sessionMetrics()
	if sm and sm.serverTotals then
		totals = sm.serverTotals()
	end
	local players = #Players:GetPlayers()
	local p95 = Log.dtP95()
	local tl = testLog()
	if tl and tl.sampleServer then
		pcall(tl.sampleServer, players, p95)
	end
	output(
		"I",
		string.format(
			"[SMT][SUM] players=%d dtP95=%s sells=%d nodes=%d",
			players,
			string.format("%.1f", p95),
			math.floor(totals.trips or 0),
			math.floor(totals.nodesBroken or 0)
		)
	)
end

-- [SMT][Boot] mode= env= round= enforce= qa= testlog= ver=  서버당 1회, Server.Main만 부른다(두 번째 호출은 무시).
function Log.boot(fields)
	if bootDone then
		return
	end
	bootDone = true
	startSampler()
	fields = if type(fields) == "table" then fields else {}
	local tl = testLog()
	if tl and tl.setBoot then
		pcall(tl.setBoot, fields)
	end
	output(
		"I",
		string.format(
			"[SMT][Boot] mode=%s env=%s round=%s enforce=%s qa=%s testlog=%s ver=%s",
			token(fields.mode, 16),
			token(fields.env, 16),
			token(fields.round, 16),
			token(fields.enforce, 16),
			token(fields.qa, 16),
			token(fields.testlog, 16),
			token(fields.ver, 24)
		)
	)
end

return Log
