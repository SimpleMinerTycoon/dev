--!nonstrict
-- JoinLimit · UserId별 입장 토큰 버킷 (서버 전용, 기준서 SB-DT-13)
--
-- DataService.loadAsync 가 StartSessionAsync 를 부르기 전에 allow(userId, now)로 묻는다. 소진되면 로드를 거절한다.
-- 값은 SecurityConfig.Rate.Join (BURST, REFILL_PER_MIN, IDLE_FORGET)이다.
-- 버킷은 퇴장 때 지우지 않는다(재접속이 우회하지 못하게). IDLE_FORGET 초 동안 안 쓴 항목만 정리한다.
-- 정리는 allow 안에서 때때로 하므로 백그라운드 루프가 없다. now 는 호출하는 쪽의 시계(Core.Clock.now)다.

local Security = script.Parent
local Join = require(Security.SecurityConfig).Rate.Join

local SWEEP_EVERY = 120 -- 이 초(now 기준)마다 한 번 유휴 항목을 정리한다

local JoinLimit = {}

local buckets: { [number]: { tokens: number, last: number } } = {}
local lastSweep = nil
local latestNow = nil

local function refilled(b: { tokens: number, last: number }, now: number): number
	return math.min(Join.BURST, b.tokens + math.max(now - b.last, 0) * Join.REFILL_PER_MIN / 60)
end

local function sweep(now: number)
	if lastSweep ~= nil and now - lastSweep < SWEEP_EVERY then
		return
	end
	lastSweep = now
	for id, b in buckets do
		if now - b.last > Join.IDLE_FORGET then
			buckets[id] = nil
		end
	end
end

-- 입장을 허용하면 true 이고 토큰 1개를 쓴다. 소진이면 false.
function JoinLimit.allow(userId: number, now: number): boolean
	if latestNow == nil or now > latestNow then
		latestNow = now
	end
	sweep(now)
	local b = buckets[userId]
	if b == nil then
		b = { tokens = Join.BURST, last = now }
		buckets[userId] = b
	end
	b.tokens = refilled(b, now)
	b.last = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

-- 남은 토큰(마지막으로 allow 가 본 시각까지 채운 값). 읽기 전용이라 버킷을 바꾸지 않는다.
function JoinLimit.tokens(userId: number): number
	local b = buckets[userId]
	if b == nil then
		return Join.BURST
	end
	if latestNow == nil then
		return b.tokens
	end
	return refilled(b, latestNow)
end

return JoinLimit
