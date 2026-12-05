--!nonstrict
-- SecurityConfig · SimpleMinerTycoon 서버 전용 보안 임계값
--
-- 위치   ServerScriptService.Server.Security.SecurityConfig (서버 전용. 계획 3장 트리, 4.6절)
--        레포 미러: departments/dev/src/ServerScriptService/Server/Security/SecurityConfig.luau
--        옛 위치(Server/Core)는 계획 2장으로 폐기됐다. 모듈 이름은 그대로다.
-- 근거   값과 묶음 이름의 기준은 계획 docs/plans/phase1-plan.md 4.6절 표다. 값의 출처는 정보보안팀 기준서 v0.2다.
--          Move     §4.3 이동 허용 오차(거리 예산)와 §4.5 패턴
--          Mining   §4.8 채광 사거리 여유          Sell    §4.8 판매 사거리 여유
--          Prompt   §2.4·SB-RM-12 프롬프트 서버 규칙 (보안 재검토 12.4: 최소 홀드 0.7초 확정)
--          Rate     §2.2 속도 제한, SB-DT-13 입장 토큰 버킷
--          Enforce  §9.2 신호와 가중치, SB-EF-01~08
--        개발팀이 임의로 바꾸지 않는다. 바꿀 때는 정보보안팀과 PM을 거치고 validate() 상한도 함께 본다.
--
-- 왜 따로 두나
--   ReplicatedStorage.Shared.Config 는 모든 클라이언트로 복제된다. 익스플로이터는 복제된 모듈을 디컴파일해 값을 읽는다.
--   허용 비율·여유·유예·점수·킥 기준을 알면 한계선 바로 아래로 맞춰 우회한다. 그래서 이 값들은 서버만 읽는 이 모듈에 둔다.
--
-- 규칙
--   1. 이 모듈은 ServerScriptService 안에만 둔다. ReplicatedStorage, ReplicatedFirst, StarterPlayer*, StarterGui,
--      StarterPack, Workspace 에 두거나 복사하지 않는다 (SB-SV-01, SB-SV-03, SB-CX-03).
--   2. 서버 스크립트에서만 require 한다. 클라이언트 코드는 이 모듈을 부르지 않는다.
--   3. 보안과 관련된 숫자와 스위치는 모두 여기에 둔다. 공개 Config 에는 클라이언트가 알아도 되는 값만 둔다.
--   4. 값을 클라이언트로 보내지 않는다: 리모트 인자, 응답, 킥 사유, 속성, 로그가 클라이언트에 보이는 곳에 싣지 않는다.
--   5. 묶음은 Move, Mining, Sell, Prompt, Rate, Enforce 여섯이다. 소유자(QA) 목록은 여기 두지 않는다
--      (ServerScriptService.QA.QAOwners). 핑은 기록만 하고 슬랙에 쓰지 않으므로(SB-MV-02) 핑 상한 값은 만들지 않는다.
--   6. Move.WINDOW 는 창 길이(기획안 '1초마다'의 1초)일 뿐이다. 이동 표본 주기는 Move.SAMPLE_DT 다.
--   7. validate()는 기준서 §4.8 상한과 모양을 검사한다. 모양을 바꾸면 validate()도 같이 고친다.
--      서버 시작 때 assertValid()를 1회 부른다. 메시지에 설정 값을 싣지 않는다.
--   8. 불러온 뒤에는 깊게 동결된 읽기 전용이다.
--   9. 1주 차에는 Enforce.MODE 에 ban 을 쓸 수 없다. 15분 테스트 게시본의 MODE 는 Q19 결정값(log 또는 revert)이다.

local Move = {
	SAMPLE_DT = 0.25, -- 이동 표본 주기(초). WINDOW(창 길이)와 별개다
	SPEED_MULT = 1.2, -- 허용 속도 배율: 서버가 정한 WalkSpeed 의 이 배율까지 허용 (기획안 120%)
	WINDOW = 1, -- 창 길이(초). 기획안 '1초마다'의 1초이고 표본 주기가 아니다
	SPEED_HISTORY = 2, -- 허용 속도 = 최근 이 초 동안 서버가 설정한 WalkSpeed 최댓값 × SPEED_MULT
	FALLBACK_SPEED = 16, -- 속도 이력이 없을 때 쓰는 WalkSpeed
	CAP_SECONDS = 2.5, -- 비축 상한 = 허용 속도 × 이 초 (정직한 정체 흡수, 랙스위치 이득의 상한)
	SLACK = 6, -- 부채가 이 값을 넘어 부채 상태에 처음 들어갈 때 소프트 신호(스터드)
	HARD_DEFICIT = 12, -- 부채가 이 값을 넘으면 즉시 되돌림(스터드)
	JITTER_MAX = 1.15, -- 세션마다 [1, JITTER_MAX] 무작위 배율을 CAP·SLACK·HARD_DEFICIT 에 곱한다
	ACTION_CAP_SECONDS = 1, -- 조치 시점 도달 가능성(verifyNow)의 비축 상한(초)
	ACTION_SLACK = 4, -- 조치 시점 여유(스터드)
	LASTGOOD_AGE = 1, -- 되돌림 지점은 이 초 이상 전에 검사를 통과한 위치
	MAX_COORD = 1e5, -- 좌표 크기 상한(넘으면 비정상 값)
	JOIN_GRACE = 5, -- 입장 유예(초): 신호와 되돌림만 보류하고 회계는 계속
	GRACE_RESPAWN = 3, -- 리스폰 유예(초)
	SKIP_TELEPORT = 1.5, -- 서버 텔레포트 직후 평가 건너뛰기(초)
	SKIP_REVERT = 0.5, -- 되돌림 직후 평가 건너뛰기(초)
	STREAM_MAX = 15, -- 도착지 스트리밍을 기다리는 최대(초)
	OUT_SAMPLES = 4, -- 구역 밖 연속 표본 수
	STAND_HEIGHT = 3.1, -- 서 있을 때 HRP 중심의 지면 높이
	GROUND_TOL = 1.5, -- 지면으로 치는 오차
	AIR_OK = 10, -- 서 있는 높이보다 이만큼 넘게 떠야 부양 후보
	AIR_SAMPLES = 6, -- 부양 후보 연속 표본 수
	AIR_FALL_RATIO = 0.35, -- 자유낙하 곡선 대비 낙하량이 이 비율 미만이면 위반
	RAY_DEPTH = 300, -- 지면 광선 길이
	ANG_MAX = 50, -- 각속도 상한(rad/s)
	FLAT_VEL_MAX = 100, -- 수평 선속도 상한(스터드/초)
	FLING_SAMPLES = 2, -- 플링 연속 표본 수
	NEAR_STUDS = 4, -- 플링 이웃 반경(스터드)
	NEAR_SECONDS = 1, -- 플링 이웃을 기억하는 시간(초)
	IGNORED_REVERTS = 3, -- 10초 안에 되돌림이 이만큼이면 되돌림 무시 신호
	CLIP_SAMPLES = 4, -- 솔리드 겹침 연속 표본 수
}

local Mining = {
	RANGE_SLACK = 3, -- 채광 사거리(공개 10)에 서버가 더 허용하는 여유(스터드)
	DEAD_NODE_GRACE = 1.0, -- 방금 죽은 노드로 늦게 온 MineStart 를 신호 없이 거절하는 시간(초). 0이면 끈다(W4-62)
}

local Sell = {
	SELL_SLACK = 3, -- 판매 사거리(공개 12)에 서버가 더 허용하는 여유(스터드)
}

local Prompt = {
	CACHE_SERVER_DISTANCE = 12, -- 프롬프트를 서버가 아는 좌표에서 이 거리 안에서만 받는다
	CACHE_MIN_HOLD = 0.7, -- 서버 수신 시각 차로 잰 최소 홀드(초). 프롬프트 HoldDuration 1.0, 모바일 지터 여유 0.3
	CACHE_RATE_SECONDS = 0.5, -- 같은 플레이어의 같은 프롬프트 최소 간격(초)
}

local Rate = {
	Global = { burst = 40, perSec = 30 }, -- 플레이어 전역
	Remotes = { -- C2S 리모트 5개 (이름은 계획 4.1)
		MineStart = { burst = 20, perSec = 6 },
		MineStop = { burst = 10, perSec = 8 },
		ShopBuy = { burst = 5, perSec = 2 },
		Sell = { burst = 3, perSec = 1 },
		SettingsSet = { burst = 5, perSec = 1 },
	},
	FLOOD_DROPS = 100, -- FLOOD_WINDOW 초 안에 이 건수를 넘게 버리면 플러드 신호
	FLOOD_WINDOW = 10,
	Join = { BURST = 3, REFILL_PER_MIN = 4, IDLE_FORGET = 600 }, -- 입장 토큰 버킷(SB-DT-13)
}

local Enforce = {
	MODE = "revert", -- "log" | "revert" | "kick" (1주 차 ban 금지). 15분 테스트 게시본은 Q19 결정값
	DRY_RUN_IN_STUDIO = true, -- Studio 에서는 킥 대신 표식만 남긴다
	KICK_SCORE = 20,
	DECAY_PER_SEC = 0.1,
	CAT_WINDOW = 120, -- 범주 집계 창(초)
	COOL_AFTER_ACT = 60,
	KICK_DELAY_MIN = 20,
	KICK_DELAY_MAX = 90,
	BAN_AFTER_KICKS = 3, -- 2주 차 이후 (기준서 SB-EF-04)
	BAN_HOURS = { 24, 168, 720 },
	RULES_VERSION = 2,
	-- 신호: w 가중치, cat 범주, class hard/soft, cd 같은 신호의 점수 반영 간격(초). 기준서 §9.2 표 + 계획 4.6 추가 4개.
	-- system 범주는 점수 0이고 범주 집계에서 빠진다(class 는 쓰이지 않아 soft 로 채웠다).
	SIGNALS = {
		MOVE_SPEED = { w = 2, cat = "move", class = "soft", cd = 0.5 },
		MOVE_FLY = { w = 3, cat = "move", class = "soft", cd = 1 },
		MOVE_TELEPORT = { w = 4, cat = "move", class = "soft", cd = 1 },
		MOVE_REACH = { w = 1, cat = "move", class = "soft", cd = 0.5 },
		MOVE_OUTSIDE = { w = 4, cat = "move", class = "soft", cd = 1 },
		MOVE_ZONE = { w = 4, cat = "move", class = "soft", cd = 1 },
		MOVE_CLIP = { w = 1, cat = "move", class = "soft", cd = 2 },
		MOVE_INVALID = { w = 8, cat = "move", class = "hard", cd = 1 },
		MOVE_FLING = { w = 4, cat = "move", class = "hard", cd = 2 },
		MOVE_REVERT_IGNORED = { w = 4, cat = "move", class = "soft", cd = 2 }, -- soft 로 시작. RT-35 결과를 본 뒤 PM이 hard 로 바꾼다
		MINE_NONODE = { w = 0.2, cat = "mine", class = "soft", cd = 1 },
		MINE_FAR = { w = 1, cat = "mine", class = "soft", cd = 1 },
		REMOTE_RATELIMITED = { w = 0.2, cat = "remote", class = "soft", cd = 1 },
		REMOTE_FLOOD = { w = 10, cat = "remote", class = "hard", cd = 10 },
		REMOTE_BADARGS = { w = 3, cat = "remote", class = "hard", cd = 1 },
		HONEYPOT = { w = 10, cat = "trap", class = "hard", cd = 1 }, -- 2주 차용. 1주 차에는 허니팟이 없다
		SELL_RANGE = { w = 3, cat = "econ", class = "soft", cd = 1 },
		BUY_INVALID = { w = 3, cat = "econ", class = "hard", cd = 1 },
		BUY_ORDER = { w = 0.5, cat = "econ", class = "soft", cd = 1 },
		TOOL_STRAY = { w = 1, cat = "mine", class = "soft", cd = 2 },
		PROMPT_FAST = { w = 1, cat = "econ", class = "soft", cd = 1 },
		PROMPT_RANGE = { w = 1, cat = "econ", class = "soft", cd = 1 },
		MOVE_FLUNG = { w = 0, cat = "system", class = "soft", cd = 5 },
		MOVE_DEFERRED = { w = 0, cat = "system", class = "soft", cd = 5 },
		MAP_RAY_MISS = { w = 0, cat = "system", class = "soft", cd = 5 },
		UNREGISTERED_REMOTE = { w = 0, cat = "system", class = "soft", cd = 5 },
		JOIN_THROTTLED = { w = 0, cat = "system", class = "soft", cd = 5 },
		WOULD_ACT = { w = 0, cat = "system", class = "soft", cd = 5 },
		ECON_INVARIANT = { w = 0, cat = "system", class = "soft", cd = 5 },
		GUARD_ERROR = { w = 0, cat = "system", class = "soft", cd = 5 },
		HANDLER_ERROR = { w = 0, cat = "system", class = "soft", cd = 5 },
		DATA_SANITIZED = { w = 0, cat = "system", class = "soft", cd = 5 },
	},
}

-- ===========================================================================
-- 검사
-- ===========================================================================

-- 클라이언트 → 서버 리모트 5개의 이름 상수 (계획 4.1). Rate.Remotes 에 모두 행이 있어야 한다.
local C2S_REMOTES = { "MineStart", "MineStop", "ShopBuy", "Sell", "SettingsSet" }

-- 서버 모듈이 실제로 내보내는 신호. 표에서 빠지면 신호가 조용히 사라지므로 검사한다.
local REQUIRED_SIGNALS = {
	"MOVE_SPEED", "MOVE_FLY", "MOVE_TELEPORT", "MOVE_REACH", "MOVE_OUTSIDE", "MOVE_ZONE", "MOVE_CLIP", "MOVE_INVALID",
	"MOVE_FLING", "MOVE_REVERT_IGNORED", "MINE_NONODE", "MINE_FAR", "REMOTE_RATELIMITED", "REMOTE_FLOOD", "REMOTE_BADARGS",
	"HONEYPOT", "SELL_RANGE", "BUY_INVALID", "BUY_ORDER", "TOOL_STRAY", "PROMPT_FAST", "PROMPT_RANGE", "MOVE_FLUNG",
	"MOVE_DEFERRED", "MAP_RAY_MISS", "UNREGISTERED_REMOTE", "JOIN_THROTTLED", "WOULD_ACT", "ECON_INVARIANT",
	"GUARD_ERROR", "HANDLER_ERROR", "DATA_SANITIZED",
}

local function isNum(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- 문제가 없으면 빈 목록을 돌려준다. 메시지에는 항목 이름만 싣고 설정 값은 싣지 않는다.
-- cfg 를 인자로 받는 것은 시험용이다(고친 사본으로 오류가 나는지 본다).
local function validateConfig(cfg: any): { string }
	local problems: { string } = {}
	local function bad(msg: string)
		table.insert(problems, msg)
	end
	local function section(name: string): any
		local t = cfg[name]
		if type(t) ~= "table" then
			bad(name .. ": 묶음이 없다")
			return nil
		end
		return t
	end
	-- t[key]가 유한한 수이고 [lo, hi] 안인지 본다. lo, hi 는 없을 수 있다.
	local function range(t: any, group: string, key: string, lo: number?, hi: number?, integer: boolean?)
		if t == nil then
			return
		end
		local v = t[key]
		if not isNum(v) then
			bad(group .. "." .. key .. ": 없거나 유한한 수가 아니다")
			return
		end
		if lo ~= nil and v < lo then
			bad(group .. "." .. key .. ": 허용 하한보다 작다")
		end
		if hi ~= nil and v > hi then
			bad(group .. "." .. key .. ": 허용 상한을 넘었다")
		end
		if integer == true and v % 1 ~= 0 then
			bad(group .. "." .. key .. ": 정수여야 한다")
		end
	end

	local move, mining, sell, prompt = section("Move"), section("Mining"), section("Sell"), section("Prompt")
	local rate, enforce = section("Rate"), section("Enforce")

	-- Move: 키가 모두 있고 유한한 수, 기준서 §4.8 상한
	if move ~= nil then
		range(move, "Move", "SAMPLE_DT", 0.05, 1)
		range(move, "Move", "SPEED_MULT", 1, 1.3)
		range(move, "Move", "WINDOW", 0, nil)
		range(move, "Move", "SPEED_HISTORY", 0, nil)
		range(move, "Move", "FALLBACK_SPEED", 0, nil)
		range(move, "Move", "CAP_SECONDS", 0, 3.5)
		range(move, "Move", "SLACK", 0, 10)
		range(move, "Move", "HARD_DEFICIT", 0, 20)
		range(move, "Move", "JITTER_MAX", 1, 2)
		range(move, "Move", "ACTION_CAP_SECONDS", 0, 1.5)
		range(move, "Move", "ACTION_SLACK", 0, nil)
		range(move, "Move", "LASTGOOD_AGE", 0, nil)
		range(move, "Move", "MAX_COORD", 1, nil)
		range(move, "Move", "JOIN_GRACE", 0, nil)
		range(move, "Move", "GRACE_RESPAWN", 0, nil)
		range(move, "Move", "SKIP_TELEPORT", 0, nil)
		range(move, "Move", "SKIP_REVERT", 0, nil)
		range(move, "Move", "STREAM_MAX", 0, nil)
		range(move, "Move", "OUT_SAMPLES", 1, nil, true)
		range(move, "Move", "STAND_HEIGHT", 0, nil)
		range(move, "Move", "GROUND_TOL", 0, nil)
		range(move, "Move", "AIR_OK", 0, nil)
		range(move, "Move", "AIR_SAMPLES", 1, nil, true)
		range(move, "Move", "AIR_FALL_RATIO", 0, 1)
		range(move, "Move", "RAY_DEPTH", 1, nil)
		range(move, "Move", "ANG_MAX", 0, nil)
		range(move, "Move", "FLAT_VEL_MAX", 0, nil)
		range(move, "Move", "FLING_SAMPLES", 1, nil, true)
		range(move, "Move", "NEAR_STUDS", 0, nil)
		range(move, "Move", "NEAR_SECONDS", 0, nil)
		range(move, "Move", "IGNORED_REVERTS", 1, nil, true)
		range(move, "Move", "CLIP_SAMPLES", 1, nil, true)
		if isNum(move.SLACK) and isNum(move.HARD_DEFICIT) and move.HARD_DEFICIT < move.SLACK then
			bad("Move.HARD_DEFICIT: SLACK 보다 작을 수 없다")
		end
	end
	range(mining, "Mining", "RANGE_SLACK", 0, 4)
	range(mining, "Mining", "DEAD_NODE_GRACE", 0, 2)
	range(sell, "Sell", "SELL_SLACK", 0, 4)
	range(prompt, "Prompt", "CACHE_SERVER_DISTANCE", 0, 15)
	range(prompt, "Prompt", "CACHE_MIN_HOLD", 0.5, nil)
	range(prompt, "Prompt", "CACHE_RATE_SECONDS", 0.3, nil)

	-- Rate: 전역, C2S 리모트 5개의 행, 플러드, 입장 버킷
	if rate ~= nil then
		local function rateRow(row: any, label: string)
			if type(row) ~= "table" then
				bad(label .. ": 행이 없다")
				return
			end
			range(row, label, "burst", 1, nil)
			range(row, label, "perSec", 0.001, nil)
		end
		rateRow(rate.Global, "Rate.Global")
		if type(rate.Remotes) ~= "table" then
			bad("Rate.Remotes: 묶음이 없다")
		else
			for _, name in C2S_REMOTES do
				rateRow(rate.Remotes[name], "Rate.Remotes." .. name)
			end
		end
		range(rate, "Rate", "FLOOD_DROPS", 1, nil, true)
		range(rate, "Rate", "FLOOD_WINDOW", 0.001, nil)
		if type(rate.Join) ~= "table" then
			bad("Rate.Join: 묶음이 없다")
		else
			range(rate.Join, "Rate.Join", "BURST", 1, nil)
			range(rate.Join, "Rate.Join", "REFILL_PER_MIN", 0.001, nil)
			range(rate.Join, "Rate.Join", "IDLE_FORGET", 1, nil)
		end
	end

	-- Enforce: 모드, 숫자, 신호 표
	if enforce ~= nil then
		local mode = enforce.MODE
		if mode ~= "log" and mode ~= "revert" and mode ~= "kick" then
			bad("Enforce.MODE: log, revert, kick 중 하나여야 한다")
		end
		if type(enforce.DRY_RUN_IN_STUDIO) ~= "boolean" then
			bad("Enforce.DRY_RUN_IN_STUDIO: 불리언이어야 한다")
		end
		range(enforce, "Enforce", "KICK_SCORE", 0.001, nil)
		range(enforce, "Enforce", "DECAY_PER_SEC", 0, nil)
		range(enforce, "Enforce", "CAT_WINDOW", 0.001, nil)
		range(enforce, "Enforce", "COOL_AFTER_ACT", 0, nil)
		range(enforce, "Enforce", "KICK_DELAY_MIN", 0, nil)
		range(enforce, "Enforce", "KICK_DELAY_MAX", 0, nil)
		if isNum(enforce.KICK_DELAY_MIN) and isNum(enforce.KICK_DELAY_MAX) and enforce.KICK_DELAY_MAX < enforce.KICK_DELAY_MIN then
			bad("Enforce.KICK_DELAY_MAX: KICK_DELAY_MIN 보다 작을 수 없다")
		end
		range(enforce, "Enforce", "BAN_AFTER_KICKS", 1, nil, true)
		range(enforce, "Enforce", "RULES_VERSION", 1, nil, true)
		if type(enforce.BAN_HOURS) ~= "table" or #enforce.BAN_HOURS == 0 then
			bad("Enforce.BAN_HOURS: 비어 있지 않은 목록이어야 한다")
		else
			for i, h in enforce.BAN_HOURS do
				if not isNum(h) or h <= 0 then
					bad("Enforce.BAN_HOURS." .. tostring(i) .. ": 0 보다 큰 수여야 한다")
				end
			end
		end
		local signals = enforce.SIGNALS
		if type(signals) ~= "table" then
			bad("Enforce.SIGNALS: 표가 없다")
		else
			for name, def in signals do
				local label = "Enforce.SIGNALS." .. tostring(name)
				if type(def) ~= "table" then
					bad(label .. ": 행이 아니다")
				else
					if not isNum(def.w) or def.w < 0 then
						bad(label .. ".w: 0 이상의 유한한 수여야 한다")
					end
					if type(def.cat) ~= "string" or #def.cat == 0 then
						bad(label .. ".cat: 문자열이어야 한다")
					end
					if def.class ~= "hard" and def.class ~= "soft" then
						bad(label .. ".class: hard 또는 soft 여야 한다")
					end
					if not isNum(def.cd) or def.cd < 0 then
						bad(label .. ".cd: 0 이상의 유한한 수여야 한다")
					end
				end
			end
			for _, name in REQUIRED_SIGNALS do
				if signals[name] == nil then
					bad("Enforce.SIGNALS." .. name .. ": 필수 신호가 없다")
				end
			end
		end
	end
	return problems
end

-- ===========================================================================
-- 모듈
-- ===========================================================================

local SecurityConfig = {
	Move = Move,
	Mining = Mining,
	Sell = Sell,
	Prompt = Prompt,
	Rate = Rate,
	Enforce = Enforce,
	_validate = validateConfig, -- 시험용: 고친 사본으로 검사 규칙을 본다
}

-- 문제가 없으면 빈 목록
function SecurityConfig.validate(): { string }
	return validateConfig(SecurityConfig)
end

-- 문제가 있으면 오류를 낸다. 서버 시작 때 1회 부른다. 오류 문구에 설정 값과 모듈 이름을 싣지 않는다.
function SecurityConfig.assertValid()
	local problems = validateConfig(SecurityConfig)
	if #problems > 0 then
		error(string.format("보안 설정 검사 실패 (%d건):\n- %s", #problems, table.concat(problems, "\n- ")), 2)
	end
end

local function deepFreeze(t: any)
	for _, v in t do
		if type(v) == "table" and not table.isfrozen(v) then
			deepFreeze(v)
		end
	end
	table.freeze(t)
end

deepFreeze(SecurityConfig)

return SecurityConfig
