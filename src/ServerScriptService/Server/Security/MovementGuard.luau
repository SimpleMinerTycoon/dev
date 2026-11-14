--!nonstrict
-- MovementGuard · 이동 검증 (서버 전용, 계획 4.4 '보안', 기준서 §4 SB-MV-01~17) — 거리 예산(누수 버킷) 방식
--
-- 서버가 0.25초(Move.SAMPLE_DT)마다 플레이어 HRP 위치를 읽어 평가한다.
--   예산 value = min(비축 상한, value + 허용 속도 x dt) - 수평 이동 거리.  음수가 부채다.
--   허용 속도 = 최근 2초 동안 서버가 setWalkSpeed 로 정한 값의 최댓값 x 1.2. 비축 상한 = 허용 속도 x 2.5초.
--   부채가 SLACK 을 넘어 부채 상태에 처음 들어갈 때 소프트 신호 1회(점수만), HARD_DEFICIT 를 넘으면 즉시 되돌린다.
--   되돌림은 비축을 채우지 않는다(value = 0). 되돌림 직후 0.5초는 평가를 건너뛴다. 핑은 슬랙에 쓰지 않는다(기록만).
--   세션마다 [1, JITTER_MAX] 지터를 비축·SLACK·HARD_DEFICIT 에 곱한다(허용을 늘리는 쪽으로만).
-- 그 밖의 검사: 비정상 좌표(NaN, 거대) 즉시 되돌림, 구역 밖·미해금 구역 4표본(1초) 연속, 서버 광선 부양(광선 실패는 '알 수 없음'),
--   플링 가해자와 피해자 보호, 솔리드 겹침(되돌림 없음), 되돌림 반복 무시.
-- 유예(입장 5초, 리스폰 3초)는 신호와 되돌림만 보류하고 예산 회계는 계속한다. 서버 텔레포트와 되돌림 직후는 평가를 건너뛴다.
-- 모드: Enforce.MODE 가 log 이면(Q19, 15분 테스트 게시본만) 예산·구역·부양 위반의 위치 되돌림을 하지 않고
--   신호와 WOULD_ACT, TestLog 기록(applied = 0)만 남긴다. 비정상 좌표 보정과 verifyNow 의 거절은 모드와 무관하다.
--   한 번의 이탈은 두 모드에서 같은 횟수(1번)로 센다(W2-48): log 모드는 되돌림 후보를 센 표본 다음 SKIP_REVERT 동안 표본을 평가하지 않고
--   (신호·후보 0) 건너뛰는 표본마다 기준점을 그 표본의 현재 위치로 옮긴다(followUntil). 위치가 되돌려지지 않아 이동이 다음 표본에 이어
--   도착해도 뒤쪽을 다시 세지 않는다. skipUntil 과 따로 둬서 verifyNow 의 거절은 늘지 않는다.
-- 진단: 이동 신호의 d 에는 숫자만 더한다 ping(ms), dtp95(서버 Heartbeat ms), gap(직전 표본 간격 ms), stall(정체 추정 초).
--   되돌릴 때마다 TestLog.event(player, "revert", { stallS, pingMs, applied }) (늦은 require, Core.TestLog 가 없으면 건너뜀).
-- 구조: 평가 핵심(evaluate, verifyCore)은 순수 함수라 Roblox 객체 없이 표본을 넣어 시험할 수 있다. 나머지는 얇은 껍데기다.
-- 서버가 플레이어를 옮기는 모든 코드는 teleport 를 거친다. 이 모듈 밖에서 위치·속도를 직접 바꾸지 않는다(SB-MV-12).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Security = script.Parent
local SecurityConfig = require(Security.SecurityConfig)
local SecLog = require(Security.SecLog)
local Enforcement = require(Security.Enforcement)
local PlayArea = require(Security.PlayArea)

local K = SecurityConfig.Move

-- 기준서 본문에 고정된 값(SecurityConfig 묶음에 없는 것)
local DEFERRED_WINDOW = 60 -- SB-MV-04: 최근 60초의 MOVE_DEFERRED
local DEFERRED_LIMIT = 6 -- 넘으면 MOVE_REACH 로 승격(비 silent 호출만)
local REVERT_WINDOW = 10 -- SB-MV-11: 최근 10초의 되돌림
local RAY_MISS_INTERVAL = 30 -- SB-MV-06: MAP_RAY_MISS 는 30초에 1회
local GOOD_KEEP = 3 -- 되돌림 후보 위치를 3초까지 보관
local GOOD_MAX = 12
local SPEED_KEEP = 16 -- 속도 이력 보관 수
local MOVE_EPS = 0.5 -- 정체 추정: 한 표본에 이만큼 움직였으면 '움직였다'
local DT_RING = 300 -- dtp95 계산용 Heartbeat 간격 보관 수(약 5초)

-- 태그 이름은 Shared.Names 상수에서 읽는다(모듈을 읽을 때 한 번만, 표본 반복 안에서 다시 읽지 않는다).
-- Names 모듈 인스턴스가 없을 때(Edit 점검용 복제본)만 같은 글자의 폴백을 쓴다. 모듈이 있으면 pcall 없이 읽는다:
-- 불러오기 오류는 그대로 올라가고, 키가 비어 있지 않은 문자열이 아니면 그 자리에서 error 로 드러낸다(W1-84).
local sharedFolder = ReplicatedStorage:FindFirstChild("Shared")
local namesModule = if sharedFolder ~= nil then sharedFolder:FindFirstChild("Names") else nil
local function tagName(key: string, fallback: string): string
	if namesModule == nil then
		return fallback
	end
	local mod = require(namesModule)
	local tags = if type(mod) == "table" then mod.Tag else nil
	local v = if type(tags) == "table" then tags[key] else nil
	if type(v) ~= "string" or #v == 0 then
		error("MovementGuard: Names.Tag." .. key .. " is not a non-empty string", 2)
	end
	return v
end
local TAG_GROUND = tagName("Ground", "Ground")
local TAG_CLIFF = tagName("Cliff", "Cliff")
local TAG_STRUCTURE = tagName("Structure", "Structure")

-- 지면 광선: 가운데 하나와 사방 1스터드. 가장 가까운 지면을 쓴다(턱 가장자리에 서 있어도 '공중'으로 읽지 않게)
local RAY_OFFSETS = {
	Vector3.new(0, 0, 0),
	Vector3.new(1, 0, 0),
	Vector3.new(-1, 0, 0),
	Vector3.new(0, 0, 1),
	Vector3.new(0, 0, -1),
}

-- 플링 피해자일 수 있는 이동 신호 (SB-MV-14)
local VICTIM_OK = {
	MOVE_SPEED = true,
	MOVE_TELEPORT = true,
	MOVE_FLY = true,
	MOVE_REACH = true,
	MOVE_OUTSIDE = true,
	MOVE_ZONE = true,
}

local ZERO_DIAG = { pingMs = 0, dtp95Ms = 0, gapMs = 0 }

local MovementGuard = {}

-- 시험용 이음매 (Edit 자체 점검만 쓴다)
MovementGuard._clock = os.clock
MovementGuard._isStudio = function()
	return RunService:IsStudio()
end
MovementGuard._testLog = nil -- function(player, key, fields): Core.TestLog 대신 기록을 가로챈다

-- Studio 에서만 도는 함수의 문. 값을 인자로 받는 순수 판정이라 비 Studio 를 모사해 시험할 수 있다.
function MovementGuard._studioGate(isStudio: boolean): boolean
	return isStudio == true
end

-- ===========================================================================
-- 1. 순수 계산 (Roblox 객체 없이 시험 가능)
-- ===========================================================================

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

local function finiteVec(v: Vector3): boolean
	return isFinite(v.X) and isFinite(v.Y) and isFinite(v.Z)
end

local function flat(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function num0(x: any): number
	if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge then
		return 0
	end
	return x
end

local function newState(now: number, jitter: number)
	return {
		b = nil, -- 예산 { value, at, pos }. nil = 기준점 없음(리스폰 직후 몇 프레임)
		graceUntil = now + K.JOIN_GRACE, -- 입장·리스폰 유예: 신호·되돌림만 보류, 회계는 계속 (SB-MV-17)
		skipUntil = 0, -- 서버 텔레포트·되돌림 직후: 평가를 건너뛴다. 예산과 기준점은 그대로 둔다
		followUntil = 0, -- 로그 모드가 되돌림 후보를 센 직후(W2-48): 평가를 건너뛰고 기준점이 표본마다 현재 위치를 따라간다. skipUntil 과 달리 verifyNow 에는 영향이 없다
		speeds = {}, -- 서버가 설정한 WalkSpeed 이력 { t, v }
		good = {}, -- 예산·구역·지면을 통과한 최근 위치 { t, p } (오래된 것이 앞)
		deficit = false, -- 부채 상태에 들어갈 때만 소프트 신호
		airN = 0,
		airY = 0,
		outN = 0,
		flingN = 0,
		clipN = 0,
		extra = 0, -- 서버가 준 일회성 이동량(넉백 등)
		jitter = jitter, -- 세션별 배율 [1, JITTER_MAX] (SB-MV-16)
		deferred = {}, -- 최근 60초의 MOVE_DEFERRED 시각 (SB-MV-04)
		reverts = {}, -- 최근 10초의 적용된 되돌림 시각 (SB-MV-11)
		nearOdd = -math.huge, -- 이상 값의 다른 플레이어가 NEAR_STUDS 안에 있던 마지막 시각 (SB-MV-14)
		lastRayMiss = -math.huge,
		lastMoveAt = now, -- 마지막으로 표본 사이에 움직인 시각(정체 추정)
		lastSampleAt = now, -- 직전 표본 시각(간격 진단)
		expected = nil, -- 서버가 마지막으로 정한 WalkSpeed
	}
end

-- 허용 속도 = 최근 SPEED_HISTORY 초 동안 서버가 설정한 WalkSpeed 중 최댓값 x 배율. 유예 중에도 같다.
local function allowedSpeed(s: any, now: number): number
	local best = 0
	for i = #s.speeds, 1, -1 do
		local e = s.speeds[i]
		best = math.max(best, e.v)
		if now - e.t > K.SPEED_HISTORY then
			break -- 창 시작 시점에 유효했던 값까지만 본다
		end
	end
	if best <= 0 then
		best = K.FALLBACK_SPEED
	end
	return best * K.SPEED_MULT
end

-- 예산 회계: 샘플마다 호출. 예산 = 허용 속도로 갈 수 있는 거리 - 실제로 움직인 거리. 시간이 지나면 비축 상한까지 차오른다
local function spend(s: any, b: any, cur: Vector3, now: number, allowed: number): (number, number)
	local dt = math.max(now - b.at, 0)
	local raw = flat(cur, b.pos)
	local used = math.min(raw, s.extra)
	s.extra -= used -- 서버가 준 이동량은 한 번만 면제
	local moved = raw - used
	b.value = math.min(allowed * K.CAP_SECONDS * s.jitter, b.value + allowed * dt) - moved
	b.at, b.pos = now, cur
	return b.value, moved
end

-- 되돌림 지점: LASTGOOD_AGE 초 이상 전에 검사를 통과한 가장 최근 위치(공격자를 따라가지 않게). 없으면 가장 오래된 것
local function goodPoint(s: any, now: number): Vector3?
	local best = nil
	for _, e in s.good do
		if now - e.t >= K.LASTGOOD_AGE then
			best = e.p
		end
	end
	if best == nil and #s.good > 0 then
		best = s.good[1].p
	end
	return best
end

local function getDiag(c: any)
	if c.diagFn ~= nil then
		return c.diagFn()
	end
	return c.diag or ZERO_DIAG
end

-- 이동 신호의 d: 기본 숫자 뒤에 ping, dtp95, gap, stall 을 숫자로만 붙인다
local function detailOf(c: any, base: string, stall: number): string
	local d = getDiag(c)
	return string.format(
		"%s ping=%d dtp95=%d gap=%d stall=%.2f",
		base,
		math.floor(num0(d.pingMs) + 0.5),
		math.floor(num0(d.dtp95Ms) + 0.5),
		math.floor(num0(d.gapMs) + 0.5),
		num0(stall)
	)
end

-- 이동 신호. 이상 값의 이웃이 방금 있었다면 플링 피해자일 수 있다: 되돌림은 하되 점수는 0 (SB-MV-14)
local function emitSignal(s: any, c: any, ev: { any }, name: string, base: string, stall: number)
	if VICTIM_OK[name] == true and c.now - s.nearOdd <= K.NEAR_SECONDS then
		name = "MOVE_FLUNG"
	end
	table.insert(ev, { kind = "signal", name = name, detail = detailOf(c, base, stall) })
end

-- 표본 하나를 평가한다. 상태 s 를 바꾸고 결과를 ev 에 쌓는다.
--   c = { now, alive, pos, applyRevert, gravity, zoneState, gap, odd, angVel, overlap, spawnPoint?, diagFn? | diag? }
--   zoneState: "off"(볼륨 없음) | "ok" | "outside" | "locked".  gap: 지면까지 거리, nil = 광선 실패('알 수 없음').
--   ev 항목: { kind = "signal", name, detail } | { kind = "system", name, detail } | { kind = "revert", to, applied, stallS }
local function evaluate(s: any, c: any, ev: { any })
	local now = c.now

	local function fallbackPos(): Vector3
		if s.b ~= nil then
			return s.b.pos
		end
		if c.spawnPoint ~= nil then
			return c.spawnPoint()
		end
		return Vector3.zero
	end

	-- 되돌림. forced 는 모드와 무관한 보정(비정상 좌표). log 모드면 위치를 옮기지 않고 지금 위치를 새 기준점으로 삼은 뒤
	-- SKIP_REVERT 동안 기준점이 현재 위치를 따라가게 한다(followUntil, W2-48)
	local function revert(fallback: Vector3, stall: number, forced: boolean)
		local applied = forced or c.applyRevert ~= false
		local to = goodPoint(s, now) or fallback
		if applied then
			s.b = { value = 0, at = now, pos = to } -- 부채만 지운다. 비축은 채워 주지 않는다
			s.good = { { t = now, p = to } }
			s.skipUntil = now + K.SKIP_REVERT -- 클라이언트가 되돌림을 적용하기 전의 낡은 위치를 평가하지 않는다
		else
			s.b = { value = 0, at = now, pos = c.pos }
			s.good = { { t = now, p = c.pos } }
			s.followUntil = now + K.SKIP_REVERT -- skipUntil 이 아니다: 건너뛰는 동안에도 verifyNow 의 거절은 늘지 않는다
		end
		s.deficit, s.airN, s.outN, s.clipN = false, 0, 0, 0
		table.insert(ev, { kind = "revert", to = to, applied = applied, stallS = stall })
		if applied then
			table.insert(s.reverts, now)
			while #s.reverts > 0 and now - s.reverts[1] > REVERT_WINDOW do
				table.remove(s.reverts, 1)
			end
			if #s.reverts >= K.IGNORED_REVERTS then
				s.reverts = {}
				emitSignal(s, c, ev, "MOVE_REVERT_IGNORED", "x" .. tostring(K.IGNORED_REVERTS), stall)
			end
		end
	end

	if not c.alive then
		s.b = nil -- 사망·로딩 중: 기준 폐기. 리스폰 기준점은 CharacterAdded 가 서버가 읽은 위치로 세운다 (SB-MV-17)
		return
	end
	local cur = c.pos
	if cur == nil or not finiteVec(cur) or cur.Magnitude > K.MAX_COORD then -- SB-MV-07
		emitSignal(s, c, ev, "MOVE_INVALID", "pos", 0)
		c.pos = nil
		revert(fallbackPos(), 0, true)
		return
	end
	local b = s.b
	if b == nil then -- 첫 유효 표본(CharacterAdded 가 기준을 못 세운 경우)
		s.b = { value = 0, at = now, pos = cur }
		s.good = { { t = now, p = cur } }
		s.lastMoveAt = now
		return
	end
	if now < s.followUntil then
		-- 로그 모드가 되돌림 후보를 센 직후: 위치가 되돌려지지 않아 같은 이동이 다음 표본에 이어 도착할 수 있다.
		-- 그 뒤쪽을 다시 세지 않도록 평가하지 않고(신호·후보 0), 기준점을 이 표본의 위치로 옮겨 따라간다(W2-48).
		-- 정체 추정은 기준점을 옮기기 전의 위치와 비교해 이어 간다. skipUntil 과 달리 verifyCore 는 이 구간을 거절하지 않는다
		if flat(cur, b.pos) >= MOVE_EPS then
			s.lastMoveAt = now
		end
		s.b = { value = 0, at = now, pos = cur }
		s.good = { { t = now, p = cur } }
		return
	end
	if now < s.skipUntil then
		-- 서버 텔레포트·되돌림 직후: 예산과 기준점을 그대로 두고 건너뛴다. 정체 추정만 이어 간다(걷는 중이면 멈춘 것이 아니다)
		if flat(cur, b.pos) >= MOVE_EPS then
			s.lastMoveAt = now
		end
		return
	end

	local prev = b.pos
	local allowed = allowedSpeed(s, now)
	local value, moved = spend(s, b, cur, now, allowed)
	local stall = now - s.lastMoveAt -- 이번 표본 이전에 위치가 멈춰 있던 시간(정체 추정)
	if moved >= MOVE_EPS then
		s.lastMoveAt = now
	end
	local quiet = now < s.graceUntil -- 입장·리스폰 유예: 신호·되돌림만 보류, 회계는 계속 (SB-MV-17)
	local hard, soft = K.HARD_DEFICIT * s.jitter, K.SLACK * s.jitter

	-- ① 거리 예산: 속도·순간이동·랙스위치·정체를 한 번에 (SB-MV-02, 03)
	if value < -hard then
		if quiet then
			return -- 부채는 그대로 두고, 유예가 끝난 첫 평가에서 되돌린다
		end
		local name = if moved >= allowed * 1.5 then "MOVE_TELEPORT" else "MOVE_SPEED"
		emitSignal(s, c, ev, name, string.format("def=%.1f mv=%.1f a=%.1f", -value, moved, allowed), stall)
		revert(prev, stall, false)
		return
	elseif value < -soft then
		if not s.deficit then
			s.deficit = true -- 이 부채 상태 동안 소프트 신호는 한 번만
			if not quiet then
				emitSignal(s, c, ev, "MOVE_SPEED", string.format("def=%.1f a=%.1f", -value, allowed), stall)
			end
		end
	elseif value >= 0 then
		s.deficit = false
	end
	if quiet then
		return
	end

	-- ② 플링 가해자 (SB-MV-14)
	if c.odd then
		s.flingN += 1
		if s.flingN >= K.FLING_SAMPLES then
			emitSignal(s, c, ev, "MOVE_FLING", string.format("w=%.0f", num0(c.angVel)), stall)
		end
	else
		s.flingN = 0
	end

	-- ③ 구역: 어떤 볼륨에도 없거나 미해금 구역이면 연속 표본 뒤 되돌림 (SB-MV-05). 볼륨이 없으면(off) 검사를 끈다
	if c.zoneState == "outside" or c.zoneState == "locked" then
		s.outN += 1
		if s.outN >= K.OUT_SAMPLES then
			emitSignal(s, c, ev, if c.zoneState == "outside" then "MOVE_OUTSIDE" else "MOVE_ZONE", "zone", stall)
			revert(prev, stall, false)
			return
		end
	else
		s.outN = 0
	end

	-- ④ 부양·비행: 서버 광선으로 지면 간격을 잰다. 광선 실패는 '알 수 없음'이다 (SB-MV-06, 15)
	local air = nil
	if c.gap ~= nil then
		air = c.gap - K.STAND_HEIGHT
	end
	if air == nil then
		if now - s.lastRayMiss > RAY_MISS_INTERVAL then
			s.lastRayMiss = now
			table.insert(ev, { kind = "system", name = "MAP_RAY_MISS", detail = "ray" }) -- 점수 0. 부양 카운터는 건드리지 않는다
		end
	elseif air > K.AIR_OK then
		if s.airN == 0 then
			s.airY = prev.Y
		end
		s.airN += 1
		local t = s.airN * K.SAMPLE_DT
		local minFall = K.AIR_FALL_RATIO * 0.5 * (c.gravity or 196.2) * t * t
		if s.airN >= K.AIR_SAMPLES and (s.airY - cur.Y) < minFall then
			emitSignal(s, c, ev, "MOVE_FLY", string.format("air=%.1f t=%.2f", air, t), stall)
			revert(prev, stall, false)
			return
		end
	else
		s.airN = 0
	end

	-- ⑤ 솔리드 겹침(노클립 의심): 연속 표본일 때만 신호, 되돌림 없음 (SB-MV-09)
	if c.overlap then
		s.clipN += 1
		if s.clipN >= K.CLIP_SAMPLES then
			s.clipN = 0
			emitSignal(s, c, ev, "MOVE_CLIP", "overlap", stall)
		end
	else
		s.clipN = 0
	end

	-- ⑥ 정상 표본: 예산·구역·지면을 통과한 위치만 되돌림 후보로 남긴다 (오래된 것이 앞)
	if value >= 0 and s.outN == 0 and (air == nil or air <= K.GROUND_TOL) then
		table.insert(s.good, { t = now, p = cur })
		while #s.good > 1 and (#s.good > GOOD_MAX or now - s.good[1].t > GOOD_KEEP) do
			table.remove(s.good, 1)
		end
	end
end

-- 조치 시점 도달 가능성 (SB-MV-04). 앵커·예산을 갱신하지 않는다(갱신은 주기 표본만 한다).
--   c = { now, pos, diagFn? | diag? }.  신호는 ev 에 쌓는다: MOVE_DEFERRED(시스템), MOVE_REACH(silent 가 아닐 때만).
local function verifyCore(s: any, c: any, silent: boolean, ev: { any }): boolean
	local now = c.now
	local b = s.b
	if b == nil then
		return false -- 기준점 없음(리스폰 직후 등): 거절만, 점수 0
	end
	if now < s.skipUntil then
		return false -- 건너뛰기 구간: 거절만, 점수 0
	end
	local cur = c.pos
	if cur == nil or not finiteVec(cur) then
		return false
	end
	local allowed = allowedSpeed(s, now) -- 유예 중에도 서버가 아는 최대 WalkSpeed x 배율
	local bank = b.value + allowed * math.max(now - b.at, 0) -- 투영만 한다
	local dist = flat(cur, b.pos)
	if math.min(allowed * K.ACTION_CAP_SECONDS, bank) - dist >= -K.ACTION_SLACK then
		return true
	end
	local stall = now - s.lastMoveAt
	if math.min(allowed * K.CAP_SECONDS * s.jitter, bank) - dist >= -K.SLACK * s.jitter then
		-- 정체 뒤 도착일 수 있다: 점수 없이 거절한다(MOVE_DEFERRED 시스템 카운트만)
		table.insert(ev, { kind = "system", name = "MOVE_DEFERRED", detail = detailOf(c, string.format("d=%.1f", dist), stall) })
		table.insert(s.deferred, now)
		while #s.deferred > 0 and now - s.deferred[1] > DEFERRED_WINDOW do
			table.remove(s.deferred, 1)
		end
		if #s.deferred > DEFERRED_LIMIT and not silent then
			emitSignal(s, c, ev, "MOVE_REACH", "deferred x" .. tostring(DEFERRED_LIMIT), stall)
		end
		return false
	end
	if not silent then
		emitSignal(s, c, ev, "MOVE_REACH", string.format("d=%.1f a=%.1f", dist, allowed), stall)
	end
	return false
end

-- 시험용으로 여는 순수 핵심
MovementGuard._newState = newState
MovementGuard._evaluate = evaluate
MovementGuard._verifyCore = verifyCore
MovementGuard._allowedSpeed = allowedSpeed

-- ===========================================================================
-- 2. Roblox 껍데기
-- ===========================================================================

local states: { [any]: any } = setmetatable({}, { __mode = "k" })
local connections: { RBXScriptConnection } = {}

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Include -- 서버가 아는 맵 지오메트리만 (init 에서 지정)
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Include

local dtRing: { number } = {}
local dtCount, dtIdx = 0, 0
local lastTickDtP95 = 0 -- 마지막 표본 틱의 서버 Heartbeat 간격 95퍼센타일(ms)

local function recordDt(dt: number)
	dtIdx = dtIdx % DT_RING + 1
	dtRing[dtIdx] = dt
	if dtCount < DT_RING then
		dtCount += 1
	end
end

local function dtP95Ms(): number
	if dtCount == 0 then
		return 0
	end
	local copy = table.create(dtCount)
	for i = 1, dtCount do
		copy[i] = dtRing[i]
	end
	table.sort(copy)
	return copy[math.max(1, math.ceil(dtCount * 0.95))] * 1000
end

local function parts(player: any): (Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and not root:IsA("BasePart") then
		root = nil
	end
	return character:FindFirstChildOfClass("Humanoid"), root
end

local function pingMs(player: any): number
	local ok, v = pcall(function()
		return player:GetNetworkPing()
	end)
	if ok and type(v) == "number" and isFinite(v) then
		return v * 1000
	end
	return 0
end

-- 아래로 쏜 광선들 중 가장 가까운 지면까지의 거리. 모두 맞지 않으면 nil = '알 수 없음'. 비행으로 읽지 않는다 (SB-MV-06, 15)
local function floorGap(p: Vector3): number?
	local best = nil
	for _, off in RAY_OFFSETS do
		local hit = workspace:Raycast(p + off, Vector3.new(0, -K.RAY_DEPTH, 0), rayParams)
		if hit ~= nil then
			local g = p.Y - hit.Position.Y
			if best == nil or g < best then
				best = g
			end
		end
	end
	return best
end

-- 몸통을 0.5스터드 줄인 박스가 태그 Ground·Cliff·Structure 의 CanCollide 파트와 겹치는가 (SB-MV-09)
local function overlapsSolid(root: BasePart): boolean
	local size = Vector3.new(math.max(root.Size.X - 0.5, 0.1), math.max(root.Size.Y - 0.5, 0.1), math.max(root.Size.Z - 0.5, 0.1))
	for _, part in workspace:GetPartBoundsInBox(root.CFrame, size, overlapParams) do
		if
			part.CanCollide
			and (
				CollectionService:HasTag(part, TAG_GROUND)
				or CollectionService:HasTag(part, TAG_CLIFF)
				or CollectionService:HasTag(part, TAG_STRUCTURE)
			)
		then
			return true
		end
	end
	return false
end

-- 플링 가해자 후보인가: 각속도 또는 수평 선속도가 이상 값, 값이 유한하지 않아도 이상 값 (SB-MV-14)
local function isOdd(root: BasePart): (boolean, number)
	local lv, av = root.AssemblyLinearVelocity, root.AssemblyAngularVelocity
	if not finiteVec(lv) or not finiteVec(av) then
		return true, 0
	end
	local w = av.Magnitude
	return w > K.ANG_MAX or math.sqrt(lv.X * lv.X + lv.Z * lv.Z) > K.FLAT_VEL_MAX, w
end

local function zoneStateOf(player: any, pos: Vector3): string
	if not PlayArea.hasVolumes(nil) then
		return "off" -- 볼륨이 없으면 구역 검사를 끈다(오탐 방지)
	end
	local zone = PlayArea.zoneAt(pos)
	if zone == nil then
		return "outside"
	end
	if not PlayArea.isUnlocked(player, zone) then
		return "locked"
	end
	return "ok"
end

-- Core.TestLog.event 를 늦게 require 해서 부른다(T04 모듈이라 없을 수 있다)
local testLogModule = nil
local function testLogEvent(player: any, key: string, fields: { [string]: number })
	if MovementGuard._testLog ~= nil then
		pcall(MovementGuard._testLog, player, key, fields)
		return
	end
	if testLogModule == nil then
		local server = Security.Parent
		local core = if server ~= nil then server:FindFirstChild("Core") else nil
		local m = if core ~= nil then core:FindFirstChild("TestLog") else nil
		if m ~= nil and m:IsA("ModuleScript") then
			local ok, mod = pcall(require, m)
			if ok and type(mod) == "table" and type(mod.event) == "function" then
				testLogModule = mod
			end
		end
	end
	if testLogModule ~= nil then
		pcall(testLogModule.event, player, key, fields)
	end
end

-- 서버가 캐릭터를 옮기는 유일한 곳(회전은 그대로)
local function moveCharacter(player: any, root: any, to: Vector3)
	local character = player.Character
	if character == nil then
		return
	end
	local rotation = if root ~= nil then root.CFrame.Rotation else CFrame.new()
	character:PivotTo(CFrame.new(to) * rotation)
	if root ~= nil then
		root.AssemblyLinearVelocity = Vector3.zero
	end
end

-- 평가 결과를 실제 조치로 옮긴다
local function dispatch(player: any, root: any, ev: { any }, c: any)
	for _, e in ev do
		if e.kind == "signal" then
			Enforcement.signal(player, e.name, e.detail)
		elseif e.kind == "system" then
			Enforcement.signal(player, e.name, e.detail or "")
		elseif e.kind == "revert" then
			local ping = math.floor(num0(getDiag(c).pingMs) + 0.5)
			local stallS = math.floor(num0(e.stallS) * 100 + 0.5) / 100
			if e.applied then
				moveCharacter(player, root, e.to)
				SecLog.event(
					"INFO",
					player.UserId,
					"MOVE_REVERT",
					Enforcement.score(player),
					string.format("stall=%.2f ping=%d", stallS, ping),
					"revert"
				)
			else
				-- log 모드: 위치는 그대로 두고 '되돌렸을' 후보만 남긴다 (Q19)
				Enforcement.signal(player, "WOULD_ACT", string.format("revert stall=%.2f ping=%d", stallS, ping))
			end
			testLogEvent(player, "revert", { stallS = stallS, pingMs = ping, applied = if e.applied then 1 else 0 })
		end
	end
end

-- 표본 한 번: 주변 정보를 모아 평가하고 결과를 조치로 옮긴다
local function sampleOne(player: any, s: any, now: number)
	local hum, root = parts(player)
	local alive = hum ~= nil and root ~= nil and hum.Health > 0
	local gapMs = (now - s.lastSampleAt) * 1000
	s.lastSampleAt = now
	local c = {
		now = now,
		alive = alive,
		applyRevert = Enforcement.mode() ~= "log",
		gravity = workspace.Gravity,
		spawnPoint = PlayArea.spawnPoint,
		diagFn = function()
			return { pingMs = pingMs(player), dtp95Ms = lastTickDtP95, gapMs = gapMs }
		end,
	}
	if alive then
		-- SB-MV-01: 서버가 정한 값과 다르면 다시 대입한다(다른 서버 코드가 건드린 사고를 막는 용도)
		if s.expected ~= nil and math.abs(hum.WalkSpeed - s.expected) > 0.01 then
			hum.WalkSpeed = s.expected
		end
		local pos = root.Position
		c.pos = pos
		if finiteVec(pos) and pos.Magnitude <= K.MAX_COORD then
			c.zoneState = zoneStateOf(player, pos)
			c.gap = floorGap(pos)
			c.odd, c.angVel = isOdd(root)
			c.overlap = overlapsSolid(root)
		end
	end
	local ev = {}
	evaluate(s, c, ev)
	dispatch(player, root, ev, c)
end

-- 플레이어마다 '이상 값의 이웃이 반경 안에 있었는가'를 표시한다 (플링 피해자 보호, SB-MV-14)
local function markNeighbors(now: number)
	local list = {}
	for player in states do
		local _, root = parts(player)
		if root ~= nil then
			table.insert(list, { player = player, pos = root.Position, odd = (isOdd(root)) })
		end
	end
	for _, a in list do
		for _, o in list do
			if a ~= o and o.odd and (a.pos - o.pos).Magnitude <= K.NEAR_STUDS then
				local s = states[a.player]
				if s ~= nil then
					s.nearOdd = now
				end
			end
		end
	end
end

local function track(player: any, jitter: number?)
	local s = newState(MovementGuard._clock(), jitter or (1 + math.random() * (K.JITTER_MAX - 1)))
	states[player] = s
	return s
end

-- 캐릭터가 생길 때(리스폰 포함): 유예를 세우고 서버가 읽은 위치를 기준점으로 삼는다 (SB-MV-17)
local function onCharacter(player: any, character: Model)
	local s = states[player]
	if s == nil then
		return
	end
	s.graceUntil = math.max(s.graceUntil, MovementGuard._clock() + K.GRACE_RESPAWN) -- 입장 유예(5초)가 더 길면 그대로 둔다
	s.b, s.good, s.deficit, s.airN, s.outN, s.flingN, s.clipN, s.extra = nil, {}, false, 0, 0, 0, 0, 0
	s.followUntil = 0 -- 새 캐릭터: 서버가 읽은 위치가 기준점이다(W2-48)
	s.lastMoveAt = MovementGuard._clock()
	local root = character:WaitForChild("HumanoidRootPart", 5)
	if root ~= nil and root:IsA("BasePart") and states[player] == s and finiteVec(root.Position) then
		-- 기준은 클라이언트가 움직이기 전에 서버가 읽은 위치다. 첫 표본까지 기다리면 그 사이 이동이 공짜가 된다
		local now = MovementGuard._clock()
		s.b = { value = 0, at = now, pos = root.Position }
		s.good = { { t = now, p = root.Position } }
	end
end

-- 서버 광선과 겹침 검사의 대상 지정(init 이 부른다). 시험에서는 이벤트 연결 없이 이것만 부른다
local function setRoots(mapRoots: { Instance })
	rayParams.FilterDescendantsInstances = mapRoots
	overlapParams.FilterDescendantsInstances = mapRoots
end
MovementGuard._setRoots = setRoots

-- 시험용: 연결을 모두 끊고 상태를 비운다
function MovementGuard._stop()
	for _, cn in connections do
		cn:Disconnect()
	end
	connections = {}
	table.clear(states)
end

-- 시험용: 가짜 플레이어를 등록하고 표본을 한 번 돌린다
function MovementGuard._track(player: any, jitter: number?)
	return track(player, jitter)
end

function MovementGuard._sample(player: any, now: number)
	local s = states[player]
	if s ~= nil then
		sampleOne(player, s, now)
	end
end

function MovementGuard._state(player: any)
	return states[player]
end

-- 서버 부팅 때 한 번. mapRoots = 서버 광선과 겹침 검사 대상(Workspace.Zone* 폴더 전체 + SpawnLocation + Baseplate, SB-MV-15)
function MovementGuard.init(mapRoots: { Instance })
	MovementGuard._stop()
	setRoots(mapRoots)

	local function trackPlayer(player: Player)
		track(player, nil)
		player.CharacterAdded:Connect(function(character: Model)
			onCharacter(player, character)
		end)
		if player.Character ~= nil then
			task.spawn(onCharacter, player, player.Character)
		end
	end
	for _, p in Players:GetPlayers() do
		trackPlayer(p)
	end
	table.insert(connections, Players.PlayerAdded:Connect(trackPlayer))
	table.insert(
		connections,
		Players.PlayerRemoving:Connect(function(p: Player)
			states[p] = nil
		end)
	)

	local acc = 0
	table.insert(
		connections,
		RunService.Heartbeat:Connect(function(dt: number)
			recordDt(dt)
			acc += dt
			if acc < K.SAMPLE_DT then
				return
			end
			acc = 0
			local now = MovementGuard._clock()
			lastTickDtP95 = dtP95Ms()
			markNeighbors(now)
			for player, s in states do
				local ok, err = pcall(sampleOne, player, s, now) -- 한 플레이어의 오류가 전체 검사를 멈추지 않게
				if not ok then
					Enforcement.signal(player, "GUARD_ERROR", "step")
					if MovementGuard._isStudio() then
						warn("[SEC] movement step error: " .. string.sub(string.gsub(tostring(err), '[%c"]', " "), 1, 160))
					end
				end
			end
		end)
	)
end

-- ===========================================================================
-- 3. 서버 코드가 쓰는 입구
-- ===========================================================================

-- (1) WalkSpeed 는 반드시 이 함수로만 바꾼다: 이력이 허용 속도 계산에 쓰인다. [4, 50]으로 자른다
function MovementGuard.setWalkSpeed(player: any, speed: number)
	local s = states[player]
	local hum = parts(player)
	if hum == nil or s == nil or type(speed) ~= "number" or speed ~= speed then
		return
	end
	speed = math.clamp(speed, 4, 50)
	hum.WalkSpeed = speed
	s.expected = speed
	table.insert(s.speeds, { t = MovementGuard._clock(), v = speed })
	if #s.speeds > SPEED_KEEP then
		table.remove(s.speeds, 1)
	end
end

-- (2) 서버가 캐릭터를 옮길 때(포탈, 튜토리얼, QA, 리셋 부활)는 반드시 이 함수로 옮긴다.
--     pending = true 면 도착지 스트리밍이 끝날 때까지(최대 STREAM_MAX) 평가를 건너뛴다
function MovementGuard.teleport(player: any, cf: CFrame, pending: boolean?)
	local s = states[player]
	if s == nil or player.Character == nil or typeof(cf) ~= "CFrame" or not finiteVec(cf.Position) then
		return
	end
	player.Character:PivotTo(cf)
	local now = MovementGuard._clock()
	s.b = { value = 0, at = now, pos = cf.Position } -- 도착지가 새 기준점이다. 예산은 0에서 다시 쌓인다
	s.good = { { t = now, p = cf.Position } }
	s.skipUntil = now + (if pending == true then K.STREAM_MAX else K.SKIP_TELEPORT)
	s.followUntil = 0 -- 서버가 세운 새 기준점을 따라가기가 낡은 위치로 덮지 않게 한다(W2-48)
	s.deficit, s.airN, s.outN, s.clipN = false, 0, 0, 0
	s.lastMoveAt = now
end

-- 포탈: 도착지 스트리밍이 끝난 뒤 부른다. 이때부터 SKIP_TELEPORT 초를 더 건너뛴다
function MovementGuard.arrived(player: any)
	local s = states[player]
	if s ~= nil then
		s.skipUntil = MovementGuard._clock() + K.SKIP_TELEPORT
	end
end

-- (3) 서버가 외부 이동을 줄 때(넉백 등): 준 이동량만큼만 일회성으로 면제한다. 시간이 아니라 거리 기준이다
function MovementGuard.exempt(player: any, studs: number)
	local s = states[player]
	if s ~= nil and type(studs) == "number" and studs == studs then
		s.extra += math.clamp(studs, 0, 200)
	end
end

-- 조치 시점 도달 가능성(채광 시작·타격, 판매, 포탈, 프롬프트). 앵커·예산을 갱신하지 않아 부작용이 없다.
--   silent = true 면 거절해도 MOVE_REACH 점수를 올리지 않는다(채광 타격 루프). 호출자가 정한다.
function MovementGuard.verifyNow(player: any, silent: boolean): boolean
	local s = states[player]
	local _, root = parts(player)
	if s == nil or root == nil then
		return false
	end
	local now = MovementGuard._clock()
	local c = {
		now = now,
		pos = root.Position,
		diagFn = function()
			return { pingMs = pingMs(player), dtp95Ms = lastTickDtP95, gapMs = (now - s.lastSampleAt) * 1000 }
		end,
	}
	local ev = {}
	local ok = verifyCore(s, c, silent == true, ev)
	dispatch(player, root, ev, c)
	return ok
end

-- 사망 지점 부활(D-2)이 읽는 위치: 예산·지면·구역을 통과한 최근 위치
function MovementGuard.lastGoodPosition(player: any): Vector3?
	local s = states[player]
	if s == nil then
		return nil
	end
	return goodPoint(s, MovementGuard._clock())
end

-- QA state 의 move.* (Studio 전용). anchorAge 는 기준점이 없으면 -1
function MovementGuard.qaState(player: any): { [string]: number }
	if not MovementGuard._studioGate(MovementGuard._isStudio()) then
		return {}
	end
	local hum = parts(player)
	local s = states[player]
	if s == nil then
		return {
			walkSpeed = if hum ~= nil then hum.WalkSpeed else 0,
			expected = 0,
			allowed = 0,
			cap = 0,
			hard = 0,
			budget = 0,
			jitter = 1,
			anchorAge = -1,
		}
	end
	local now = MovementGuard._clock()
	local allowed = allowedSpeed(s, now)
	return {
		walkSpeed = if hum ~= nil then hum.WalkSpeed else 0,
		expected = s.expected or 0,
		allowed = allowed,
		cap = allowed * K.CAP_SECONDS * s.jitter,
		hard = K.HARD_DEFICIT * s.jitter,
		budget = if s.b ~= nil then s.b.value else 0,
		jitter = s.jitter,
		anchorAge = if s.b ~= nil then now - s.b.at else -1,
	}
end

return MovementGuard
