--!nonstrict
-- ServerScriptService.Server.Core.SessionMetrics  [T04]
-- 세션 요약 지표(SB-LG-07, 로그 전용. 제재하지 않는다). 서버가 직접 잰 숫자만 쌓는다.
-- 부르는 법(키 이름은 고정):
--   add(player, "trips" | "resets" | "nodesBroken", delta)   횟수 누적
--   max(player, "mineStreakMax", value)                        최댓값(연속 채광 초)
--   sample(player, "trip", seconds)      판매 사이 트립 길이 -> tripMean, tripStd
--   sample(player, "sellGap", seconds)   판매 간격          -> sellGapCv (표준편차 / 평균)
--   seconds는 begin 때부터 finish까지 서버가 잰다. 모르는 키는 무시한다(uiTouches는 N/A).
-- finish(player, data)는 Data.Security.Sessions에 숫자 필드만 가진 표 1개를 더하고(최대 10개) 플레이어당 1번만 일한다.
-- serverTotals()는 퇴장한 플레이어까지 합친 서버 누계다([SMT][SUM]과 TestLog 서버 기록이 읽는다).

local SessionMetrics = {}

local MAX_SESSIONS = 10

local COUNTERS = { trips = true, resets = true, nodesBroken = true }
local MAXES = { mineStreakMax = true }
local SERIES = { trip = true, sellGap = true }
-- 호출하는 쪽이 출력 키 이름으로 부르더라도 같은 계열로 모은다
local SERIES_ALIAS = { tripMean = "trip", tripStd = "trip", sellGapCv = "sellGap" }

local states = setmetatable({}, { __mode = "k" })
local serverCounters = { trips = 0, resets = 0, nodesBroken = 0, sessions = 0 }

local function finite(x)
	return type(x) == "number" and x == x and math.abs(x) ~= math.huge
end

local function round2(x)
	if not finite(x) then
		return 0
	end
	return math.floor(x * 100 + 0.5) / 100
end

local function stateOf(player)
	local st = states[player]
	if st == nil then
		st = {
			t0 = os.clock(),
			counters = { trips = 0, resets = 0, nodesBroken = 0 },
			maxes = { mineStreakMax = 0 },
			series = {
				trip = { n = 0, mean = 0, m2 = 0 },
				sellGap = { n = 0, mean = 0, m2 = 0 },
			},
			finished = false,
			final = nil,
		}
		states[player] = st
	end
	return st
end

function SessionMetrics.begin(player)
	local st = states[player]
	if st == nil then
		stateOf(player)
	end
end

function SessionMetrics.add(player, key, delta)
	if not COUNTERS[key] or not finite(delta) then
		return
	end
	local st = stateOf(player)
	st.counters[key] += delta
	serverCounters[key] += delta
end

function SessionMetrics.max(player, key, value)
	if not MAXES[key] or not finite(value) then
		return
	end
	local st = stateOf(player)
	if value > st.maxes[key] then
		st.maxes[key] = value
	end
end

-- 평균·표준편차·변동계수용 표본(Welford 방식)
function SessionMetrics.sample(player, key, value)
	key = SERIES_ALIAS[key] or key
	if not SERIES[key] or not finite(value) then
		return
	end
	local s = stateOf(player).series[key]
	s.n += 1
	local d = value - s.mean
	s.mean += d / s.n
	s.m2 += d * (value - s.mean)
end

local function std(s)
	if s.n < 2 then
		return 0
	end
	return math.sqrt(s.m2 / s.n)
end

local function compute(st, endClock)
	local trip = st.series.trip
	local gap = st.series.sellGap
	local cv = 0
	if gap.mean > 0 then
		cv = std(gap) / gap.mean
	end
	return {
		seconds = math.floor((endClock or os.clock()) - st.t0),
		mineStreakMax = round2(st.maxes.mineStreakMax),
		trips = st.counters.trips,
		tripMean = round2(trip.mean),
		tripStd = round2(std(trip)),
		sellGapCv = round2(cv),
		resets = st.counters.resets,
		nodesBroken = st.counters.nodesBroken,
	}
end

-- 지금까지의 지표(쓰지 않는다). finish 뒤에는 확정된 값을 돌려준다. QA state와 TestLog가 읽는다.
function SessionMetrics.peek(player)
	local st = states[player]
	if st == nil then
		return nil
	end
	if st.final then
		return table.clone(st.final)
	end
	return compute(st)
end

-- Data.Security.Sessions에 숫자 필드만 있는 표 1개를 더한다(최대 10개). 플레이어당 1회, 두 번째 호출은 무시.
function SessionMetrics.finish(player, data)
	local st = stateOf(player)
	if st.finished then
		return
	end
	st.finished = true
	st.final = compute(st)
	serverCounters.sessions += 1
	if type(data) ~= "table" or type(data.Security) ~= "table" then
		return
	end
	local sessions = data.Security.Sessions
	if type(sessions) ~= "table" then
		sessions = {}
		data.Security.Sessions = sessions
	end
	table.insert(sessions, table.clone(st.final))
	while #sessions > MAX_SESSIONS do
		table.remove(sessions, 1)
	end
end

function SessionMetrics.serverTotals()
	return table.clone(serverCounters)
end

return SessionMetrics
