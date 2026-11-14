--!nonstrict
-- SecLog · 보안 로그 (서버 전용, 계획 4.4 '보안', 기준서 §8 SB-LG-01·02·03·06, PR-01)
--
-- 한 줄 key=value 형식, 머리말 [SEC]:
--   [SEC] t=<Unix 초> lvl=<INFO|WARN|ALERT> uid=<UserId> sig=<신호> sc=<점수> n=<억제된 반복 포함 횟수> act=<조치> d="<상세>"
-- 규칙
--   1. (uid, sig)당 5초에 1줄이고 사이의 반복은 n 에 합산한다. 예외: sig=HANDLER_ERROR 는 플레이어와 무관하게 (sig, d)당 300초에
--      1줄이다(고장 난 핸들러 하나가 플레이어마다 찍지 못하게, SB-LG-02. d 는 호출하는 쪽이 '이름 h=<해시>'만 넣는다).
--      전역은 초당 20줄(토큰 버킷)이며 넘으면 버리고 10초에 한 줄 sig=LOG_DROP 만 남긴다.
--      버린 줄도 그 키의 억제 기록을 남긴다(W1-85): 같은 창 안의 같은 키 호출은 n 에 합쳐지고 버린 줄로 또 세어지지 않는다.
--   2. 억제는 출력 줄에만 적용한다. 신호별 총 카운트(totals)와 플레이어별 카운트(totalsFor)는 억제와 무관하게 항상 늘어난다.
--      LOG_DROP 의 총 카운트도 버린 줄마다 올린다(출력은 10초에 1줄이어도 합계는 버린 줄 수와 같다).
--   3. uid 만 쓴다(표시 이름·채팅 금지). d 는 서버가 계산한 숫자와 서버가 정한 이름으로만 만든다.
--      클라이언트가 만든 문자열은 넣지 않는다. 제어문자·따옴표를 지우고 120자로 자른다.
--   4. 요약 줄 [SEC][SUM]은 억제와 별도 한도(키당 분당 2줄)다. 퇴장 때 플레이어 1줄, 60초마다·종료 때 서버 1줄을
--      호출하는 쪽(Main, PlayerService)이 부른다. Studio와 라이브가 같다(PR-01).
--   5. 정상 행동은 로그하지 않는다. 로그는 신호, 경보, 시스템 이벤트에만 쓴다.

local SecLog = {}

local DETAIL_MAX = 120
local SUPPRESS_SECONDS = 5 -- (uid, sig)당 이 초에 1줄
local HANDLER_SIG = "HANDLER_ERROR" -- 이 신호만 (sig, d) 키와 아래 창을 쓴다
local HANDLER_SUPPRESS_SECONDS = 300 -- HANDLER_ERROR 는 (sig, d)당 이 초에 1줄
local HANDLER_KEYS_MAX = 64 -- HANDLER_ERROR 억제 표의 키 상한: 넘으면 표를 비운다(그때는 줄이 한 번씩 더 나올 뿐)
local LINE_BURST = 20 -- 전역 토큰 버킷: 초당 20줄
local LINE_PER_SEC = 20
local DROP_REPORT_SECONDS = 10 -- 넘친 줄은 버리고 이 초에 한 줄만 LOG_DROP
local SUM_WINDOW = 60 -- 요약 줄 한도 창(초)
local SUM_MAX = 2 -- 창 안에서 키(플레이어 또는 서버)당 최대 줄 수
local SUM_LIST_MAX = 24 -- 요약 줄에 싣는 신호 수 상한

-- 시험용 이음매 (Edit 자체 점검만 쓴다)
SecLog._clock = os.clock
SecLog._unix = os.time
SecLog._sink = function(level: string, line: string)
	if level == "INFO" then
		print(line)
	else
		warn(line)
	end
end

local totalsAll: { [string]: number } = {}
local totalsBy: { [number]: { [string]: number } } = {}
local lastBy: { [number]: { [string]: { t: number, n: number } } } = {}
local lastHandler: { [string]: { t: number, n: number } } = {} -- HANDLER_ERROR 억제 표: 정리한 d -> 마지막 출력
local handlerKeys = 0
local revertsBy: { [number]: number } = {}
local revertsAll = 0
local bucket = { tokens = LINE_BURST, at = nil }
local droppedLines = 0
local lastDropReport = nil
local sumTimes: { [any]: { number } } = {}

local EMPTY = table.freeze({})

local function toInt(x: any): number
	if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge then
		return 0
	end
	return math.floor(x)
end

-- 제어문자와 따옴표를 공백으로 바꾸고 maxLen 바이트로 자른다 (로그 주입 방지)
local function clean(s: any, maxLen: number): string
	local str = string.gsub(tostring(s), '[%c"]', " ")
	if #str > maxLen then
		str = string.sub(str, 1, maxLen)
		-- UTF-8 한가운데서 잘렸으면 끝의 깨진 바이트를 뗀다(최대 3바이트)
		local cut = 0
		while cut < 3 and #str > 0 and utf8.len(str) == nil do
			str = string.sub(str, 1, #str - 1)
			cut += 1
		end
	end
	return str
end

-- HANDLER_ERROR 억제 표에 키를 기록한다(출력한 줄마다, 버린 줄도 W1-85). pending = 아직 줄로 나가지 못한 반복 수. 키가 상한을 넘게 늘면 표를 비운다.
local function rememberHandler(key: string, now: number, pending: number?)
	if lastHandler[key] == nil then
		if handlerKeys >= HANDLER_KEYS_MAX then
			table.clear(lastHandler)
			handlerKeys = 0
		end
		handlerKeys += 1
	end
	lastHandler[key] = { t = now, n = pending or 0 }
end

-- 서버가 정한 신호 이름으로만 부른다. detail 은 서버가 계산한 숫자와 서버가 정의한 이름으로 만든다(SB-LG-06).
function SecLog.event(lvl: string, uid: number, sig: string, score: number, detail: string, act: string)
	local id = toInt(uid)
	local name = clean(sig, 48)
	local action = clean(act, 16)
	if lvl ~= "INFO" and lvl ~= "ALERT" then
		lvl = "WARN"
	end

	-- 총 카운트는 억제보다 먼저, 억제와 무관하게 센다
	totalsAll[name] = (totalsAll[name] or 0) + 1
	local mine = totalsBy[id]
	if mine == nil then
		mine = {}
		totalsBy[id] = mine
	end
	mine[name] = (mine[name] or 0) + 1
	if action == "revert" then
		revertsBy[id] = (revertsBy[id] or 0) + 1
		revertsAll += 1
	end

	-- 억제: 보통은 (uid, sig)당 5초에 1줄. HANDLER_ERROR 는 플레이어와 무관하게 (sig, d)당 300초에 1줄이다(d = 같은 오류의 지문)
	local now = SecLog._clock()
	local isHandler = name == HANDLER_SIG
	local text = nil -- 정리한 상세. HANDLER_ERROR 에서는 억제 키라서 먼저 만든다
	local byUid = nil
	local e = nil
	local window = SUPPRESS_SECONDS
	if isHandler then
		text = clean(detail, DETAIL_MAX)
		e = lastHandler[text]
		window = HANDLER_SUPPRESS_SECONDS
	else
		byUid = lastBy[id]
		if byUid == nil then
			byUid = {}
			lastBy[id] = byUid
		end
		e = byUid[name]
	end
	if e ~= nil and now - e.t < window then
		e.n += 1 -- 사이의 반복은 n 에 합산한다
		return
	end

	-- 전역 토큰 버킷
	if bucket.at == nil then
		bucket.at = now
	end
	bucket.tokens = math.min(LINE_BURST, bucket.tokens + math.max(now - bucket.at, 0) * LINE_PER_SEC)
	bucket.at = now
	if bucket.tokens < 1 then
		droppedLines += 1
		totalsAll["LOG_DROP"] = (totalsAll["LOG_DROP"] or 0) + 1 -- 버린 줄마다 센다: 출력이 10초에 1줄이어도 합계는 버린 줄 수와 같다
		-- 버린 줄도 그 키의 억제 기록을 남긴다(W1-85). 안 남기면 같은 창 안의 같은 키 호출이 하나하나 '버린 줄'로 또 세어져 LOG_DROP 이 부푼다
		-- (버킷이 빈 순간 미등록 리모트 3개를 감사하면 실제로 잃은 줄은 1줄인데 +3). 아직 줄로 나가지 못한 반복 수(e.n)는 그대로 이어 간다.
		local pending = if e ~= nil then e.n else 0
		if isHandler then
			rememberHandler(text, now, pending)
		else
			byUid[name] = { t = now, n = pending }
		end
		if lastDropReport == nil or now - lastDropReport >= DROP_REPORT_SECONDS then
			lastDropReport = now
			SecLog._sink("WARN", string.format('[SEC] t=%d lvl=WARN uid=0 sig=LOG_DROP sc=0 n=%d act=none d=""', SecLog._unix(), droppedLines))
			droppedLines = 0
		end
		return
	end
	bucket.tokens -= 1

	local n = (if e ~= nil then e.n else 0) + 1
	if isHandler then
		rememberHandler(text, now)
	else
		byUid[name] = { t = now, n = 0 }
	end
	SecLog._sink(
		lvl,
		string.format(
			'[SEC] t=%d lvl=%s uid=%d sig=%s sc=%d n=%d act=%s d="%s"',
			SecLog._unix(),
			lvl,
			id,
			name,
			toInt(score),
			n,
			action,
			if text ~= nil then text else clean(detail, DETAIL_MAX)
		)
	)
end

-- 플레이어와 무관한 시스템 이벤트 (UNREGISTERED_REMOTE, JOIN_THROTTLED 등)
function SecLog.system(sig: string, uid: number?)
	SecLog.event("WARN", uid or 0, sig, 0, "", "none")
end

-- 서버 전체의 신호별 총 카운트 사본 (억제와 무관)
function SecLog.totals(): { [string]: number }
	return table.clone(totalsAll)
end

-- 같은 카운트의 플레이어별 사본 (TestLog와 [SEC][SUM]이 읽는다)
function SecLog.totalsFor(uid: number): { [string]: number }
	local mine = totalsBy[toInt(uid)]
	if mine == nil then
		return {}
	end
	return table.clone(mine)
end

-- 퇴장 처리의 마지막(TestLog.capture와 요약 줄 뒤)에 PlayerService가 부른다
function SecLog.forget(uid: number)
	local id = toInt(uid)
	totalsBy[id] = nil
	lastBy[id] = nil
	revertsBy[id] = nil
	sumTimes[id] = nil
end

-- [SEC][SUM] 한 줄: uid 가 있으면 그 플레이어, 없으면 서버 전체. 숫자만 싣는다.
--   [SEC][SUM] t=.. scope=player|server uid=.. events=.. wouldAct=.. reverts=.. drops=.. <신호>=<횟수> ...
-- 한도는 이벤트 줄의 억제와 별개다: 키(플레이어 또는 서버)당 60초에 2줄.
function SecLog.summary(uid: number?)
	local isServer = uid == nil
	local id = if isServer then 0 else toInt(uid)
	local key = if isServer then "server" else id
	local now = SecLog._clock()
	local times = sumTimes[key]
	if times == nil then
		times = {}
		sumTimes[key] = times
	end
	while #times > 0 and now - times[1] >= SUM_WINDOW do
		table.remove(times, 1)
	end
	if #times >= SUM_MAX then
		return
	end
	table.insert(times, now)

	local counts = if isServer then totalsAll else (totalsBy[id] or EMPTY)
	local names = {}
	local total = 0
	for sigName, c in counts do
		table.insert(names, sigName)
		total += c
	end
	table.sort(names)
	local parts = {}
	for i, sigName in names do
		if i > SUM_LIST_MAX then
			break
		end
		table.insert(parts, sigName .. "=" .. tostring(counts[sigName]))
	end
	if #names > SUM_LIST_MAX then
		table.insert(parts, "more=" .. tostring(#names - SUM_LIST_MAX))
	end
	local reverts = if isServer then revertsAll else (revertsBy[id] or 0)
	local line = string.format(
		"[SEC][SUM] t=%d scope=%s uid=%d events=%d wouldAct=%d reverts=%d drops=%d",
		SecLog._unix(),
		if isServer then "server" else "player",
		id,
		total,
		counts["WOULD_ACT"] or 0,
		reverts,
		counts["REMOTE_RATELIMITED"] or 0
	)
	if #parts > 0 then
		line = line .. " " .. table.concat(parts, " ")
	end
	SecLog._sink("INFO", line)
end

return SecLog
