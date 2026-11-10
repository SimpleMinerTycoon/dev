--!nonstrict
-- Enforcement · 신호를 점수로 쌓아 단계적으로 조치한다 (서버 전용, 계획 4.4 '보안', 기준서 §9 SB-EF-01~08)
--
-- 규칙
--   1. 단일 신호로 킥하지 않는다. 신호는 가중치(w)·범주(cat)·class(hard/soft)·간격(cd)을 가진 점수로 쌓이고 시간에 따라 감쇠한다.
--      킥 후보: 점수 >= KICK_SCORE, 또는 REMOTE_FLOOD, 또는 최근 CAT_WINDOW 초 안에 서로 다른 범주 3개가 각각 2회 이상
--      반복되고 그중 hard 신호가 1개 이상일 때. system 범주와 가중치 0 신호는 범주 집계에서 뺀다.
--   2. 모드 MODE = log | revert | kick (1주 차 ban 금지). WOULD_ACT 기록은 모든 모드에서 남긴다(킥 후보가 생긴 순간).
--      log 와 revert 는 킥을 하지 않는다. kick 은 20~90초 지연 뒤 킥한다(플러드는 즉시).
--      Studio 에서는 DRY_RUN_IN_STUDIO 면 킥 대신 플레이어 속성 SEC_WouldAct 표식만 남긴다(라이브에는 없다).
--      위치 되돌림은 신호를 낸 쪽(MovementGuard)이 한다. MovementGuard 는 mode()로 log 인지 안다.
--   3. 킥 문구는 일반 문구(사유 비공개, SB-EF-05). 밴(BanAsync)은 2주 차 이후라 이 모듈에 없다.
--   4. 점수 이월(SB-EF-08): persist 는 퇴장 때 양보 없이 Data.Security 에 점수와 시각을 쓰고, restore 는 입장 때
--      max(0, 저장 - 경과초 x 감쇠)로 이어 간다.
--   5. 증거 링버퍼(SB-LG-04): 점수가 반영된 신호만, 같은 신호는 5초에 1건, 최근 20건을 Data.Security.Flags 에 남긴다.
--   6. 의존은 init 으로 받는다: getRecord(player) = DataService.getProfile(player).Data.Security (종료 중에도 동작).
--      Data.Security 필드: Score, ScoreAt, Kicks[{ t, hard }], Flags[{ t, sig }].
--   7. 시험용 이음매는 이름이 밑줄로 시작하는 필드뿐이다. Studio 전용 함수는 첫 줄에서 Studio 가 아니면 아무것도 하지 않는다(PR-08).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Security = script.Parent
local SecurityConfig = require(Security.SecurityConfig)
local SecLog = require(Security.SecLog)

local Cfg = SecurityConfig.Enforce
local DECAY = Cfg.DECAY_PER_SEC

local FLAG_RING = 20 -- Data.Security.Flags 상한 (템플릿 규칙)
local KICK_RING = 10 -- Data.Security.Kicks 상한
local FLAG_SAME_SIGNAL_SECONDS = 5 -- 같은 신호는 이 초에 1건만 증거 링버퍼에 남긴다

local KICK_FALLBACK = {
	ko = "연결이 끊어졌습니다. 다시 접속해 주세요.",
	en = "You were disconnected. Please rejoin.",
}

local Enforcement = {}

-- 시험용 이음매 (Edit 자체 점검만 쓴다)
Enforcement._isStudio = function()
	return RunService:IsStudio()
end
Enforcement._delay = task.delay
Enforcement._unix = os.time
Enforcement._random = math.random

-- Studio 에서만 도는 함수의 문. 값을 인자로 받는 순수 판정이라 비 Studio 를 모사해 시험할 수 있다.
function Enforcement._studioGate(isStudio: boolean): boolean
	return isStudio == true
end

-- Core.Clock.now() = os.clock() + QA 오프셋 (T04). 아직 없거나 오류면 os.clock.
local clockModule = nil
local lastClockTry = -math.huge
local function coreNow(): number
	if clockModule == nil and os.clock() - lastClockTry > 5 then
		lastClockTry = os.clock()
		local server = Security.Parent
		local core = if server ~= nil then server:FindFirstChild("Core") else nil
		local m = if core ~= nil then core:FindFirstChild("Clock") else nil
		if m ~= nil and m:IsA("ModuleScript") then
			local ok, mod = pcall(require, m)
			if ok and type(mod) == "table" and type(mod.now) == "function" then
				clockModule = mod
			end
		end
	end
	if clockModule ~= nil then
		local ok, t = pcall(clockModule.now)
		if ok and type(t) == "number" and t == t then
			return t
		end
	end
	return os.clock()
end
Enforcement._clock = coreNow

type Hit = { t: number, cat: string, hard: boolean }

local mode: string = Cfg.MODE
local recs: { [any]: any } = setmetatable({}, { __mode = "k" })
local getRecord: (any) -> any = function(_player)
	return nil
end
local kickHook: ((any) -> ())? = nil

local function newRec(score: number, now: number)
	return {
		score = score, -- 마지막 갱신 시점의 점수
		t = now, -- 마지막 갱신 시각(Core.Clock)
		hits = {}, -- 최근 CAT_WINDOW 초의 점수 신호 { t, cat, hard }. system 과 가중치 0 은 넣지 않는다
		last = {}, -- 신호별 점수 반영 시각(cd)
		lastFlag = {}, -- 신호별 증거 링버퍼 기록 시각
		signals = {}, -- 신호별 점수가 반영된 횟수(QA state)
		pending = false, -- 지연 킥 대기 중
		cool = -math.huge, -- 이 시각 전에는 새 킥 후보를 만들지 않는다
		wouldAct = 0, -- WOULD_ACT 횟수(킥 후보와 되돌림 후보)
		lastAct = "none",
	}
end

function Enforcement.init(deps: { getRecord: (any) -> any, kick: ((any) -> ())? })
	getRecord = deps.getRecord or function(_player)
		return nil
	end
	kickHook = deps.kick
end

-- 현재 모드. MovementGuard 가 log 인지 알려고 읽는다 (계약에 더한 읽기 함수)
function Enforcement.mode(): string
	return mode
end

local function decayed(r: any, now: number): number
	return math.max(0, r.score - math.max(now - r.t, 0) * DECAY)
end

-- 최근 CAT_WINDOW 초의 점수 신호에서 '2회 이상 쌓인 범주 수'와 hard 신호 존재 여부 (SB-EF-01)
local function summarize(r: any, now: number): (number, boolean)
	local counts: { [string]: number } = {}
	local hasHard = false
	local i = 1
	while i <= #r.hits do
		local h: Hit = r.hits[i]
		if now - h.t > Cfg.CAT_WINDOW then
			table.remove(r.hits, i)
		else
			counts[h.cat] = (counts[h.cat] or 0) + 1
			hasHard = hasHard or h.hard
			i += 1
		end
	end
	local n = 0
	for _, c in counts do
		if c >= 2 then
			n += 1
		end
	end
	return n, hasHard
end

-- 킥 문구: Shared.Strings 의 kick.generic 이 있으면 쓰고 없으면 내장 일반 문구. 사유를 말하지 않는다.
local function kickMessage(player: any): string
	local lang = "en"
	local okLocale, locale = pcall(function()
		return player.LocaleId
	end)
	if okLocale and type(locale) == "string" and string.sub(locale, 1, 2) == "ko" then
		lang = "ko"
	end
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local sm = if shared ~= nil then shared:FindFirstChild("Strings") else nil
	if sm ~= nil and sm:IsA("ModuleScript") then
		local ok, Strings = pcall(require, sm)
		if ok and type(Strings) == "table" and type(Strings.get) == "function" then
			local ok2, text = pcall(Strings.get, "kick.generic", nil, lang)
			if ok2 and type(text) == "string" and #text > 0 and #text <= 400 and string.sub(text, 1, 3) ~= "⟨" then
				return text
			end
		end
	end
	return KICK_FALLBACK[lang]
end

-- 킥 조치 (지연 뒤). 이미 나갔거나 새 기록으로 바뀌었으면 하지 않는다.
local function act(player: any, r: any, hasHard: boolean)
	r.pending = false
	if player.Parent ~= Players or recs[player] ~= r then
		return
	end
	if Enforcement._studioGate(Enforcement._isStudio()) and Cfg.DRY_RUN_IN_STUDIO then
		-- Studio 드라이런: 킥 대신 서버 전용 표식. 라이브에는 만들지 않는다
		player:SetAttribute("SEC_WouldAct", "kick")
		r.lastAct = "kick(dry)"
		return
	end
	local rec = getRecord(player)
	if rec ~= nil then
		if type(rec.Kicks) ~= "table" then
			rec.Kicks = {}
		end
		table.insert(rec.Kicks, { t = Enforcement._unix(), hard = hasHard })
		while #rec.Kicks > KICK_RING do
			table.remove(rec.Kicks, 1)
		end
	end
	r.lastAct = "kick"
	SecLog.event("ALERT", player.UserId, "ACT_KICK", r.score, if hasHard then "hard" else "soft", "kick")
	if kickHook ~= nil then
		pcall(kickHook, player)
	else
		pcall(function()
			player:Kick(kickMessage(player))
		end)
	end
end

-- 신호 하나를 받아 점수에 반영한다. 완화(되돌리기 등)는 신호를 낸 쪽이 이미 했다.
-- 총 카운트는 SecLog.event 안에서 로그 억제와 무관하게 센다.
function Enforcement.signal(player: any, sig: string, detail: string)
	if player == nil then
		return
	end
	local uid = player.UserId
	local def = Cfg.SIGNALS[sig]
	if def == nil then
		SecLog.event("WARN", uid, "UNKNOWN_SIGNAL", 0, "sig=" .. tostring(sig), "none") -- 오타를 조용히 삼키지 않는다
		return
	end
	local now = Enforcement._clock()
	local r = recs[player]
	if r == nil then
		r = newRec(0, now)
		recs[player] = r
	end
	local scored = false
	if now - (r.last[sig] or -math.huge) >= def.cd then -- 같은 신호의 점수 중복 반영 방지
		r.last[sig] = now
		r.score = decayed(r, now) + def.w
		r.t = now
		scored = def.w > 0
		if scored then
			r.signals[sig] = (r.signals[sig] or 0) + 1
			if def.cat ~= "system" then
				table.insert(r.hits, { t = now, cat = def.cat, hard = def.class == "hard" })
			end
			-- 증거 링버퍼: 점수가 반영된 신호만, 같은 신호는 5초에 1건 (SB-LG-04)
			local rec = getRecord(player)
			if rec ~= nil and now - (r.lastFlag[sig] or -math.huge) >= FLAG_SAME_SIGNAL_SECONDS then
				r.lastFlag[sig] = now
				if type(rec.Flags) ~= "table" then
					rec.Flags = {}
				end
				table.insert(rec.Flags, { t = Enforcement._unix(), sig = sig })
				while #rec.Flags > FLAG_RING do
					table.remove(rec.Flags, 1)
				end
			end
		end
	end
	if sig == "WOULD_ACT" then
		r.wouldAct += 1
		r.lastAct = "revert(would)"
	end
	SecLog.event("WARN", uid, sig, decayed(r, now), detail, "none")

	if not scored then
		return
	end
	local nCats, hasHard = summarize(r, now)
	local flood = sig == "REMOTE_FLOOD"
	local candidate = decayed(r, now) >= Cfg.KICK_SCORE or (nCats >= 3 and hasHard) or flood
	if r.pending or now < r.cool or not candidate then
		return
	end

	-- 킥 후보. WOULD_ACT 는 모든 모드에서 이 순간에 남긴다 (SB-EF-03)
	r.cool = now + Cfg.COOL_AFTER_ACT -- 같은 후보로 WOULD_ACT 가 연달아 쌓이지 않게
	r.wouldAct += 1
	r.lastAct = "kick(dry)"
	SecLog.event("ALERT", uid, "WOULD_ACT", decayed(r, now), if hasHard then "hard" else "soft", "kick(dry)")
	if mode ~= "kick" then
		return -- log 와 revert 는 킥하지 않는다
	end
	r.pending = true
	local delay = if flood or Enforcement._studioGate(Enforcement._isStudio())
		then 0
		else Enforcement._random(Cfg.KICK_DELAY_MIN, Cfg.KICK_DELAY_MAX) -- 가시적 조치는 지연 (SB-EF-05)
	Enforcement._delay(delay, function()
		act(player, r, hasHard)
	end)
end

-- 프로필 로드 뒤 DataService 가 부른다: 저장된 점수에 경과 시간만큼 감쇠를 적용해 이어 간다 (SB-EF-08)
function Enforcement.restore(player: any)
	local rec = getRecord(player)
	local score = 0
	if rec ~= nil and type(rec.Score) == "number" and rec.Score == rec.Score and rec.Score ~= math.huge then
		local at = if type(rec.ScoreAt) == "number" then rec.ScoreAt else 0
		local elapsed = math.max(0, Enforcement._unix() - at)
		score = math.max(0, rec.Score - elapsed * DECAY)
	end
	recs[player] = newRec(score, Enforcement._clock())
end

-- 퇴장 때 DataService 가 finalize 안에서 부른다. 양보 없이 Data.Security 에 점수와 시각을 쓴다 (SB-EF-08)
function Enforcement.persist(player: any)
	local r = recs[player]
	local rec = getRecord(player)
	if r ~= nil and rec ~= nil then
		rec.Score = decayed(r, Enforcement._clock())
		rec.ScoreAt = Enforcement._unix()
	end
end

function Enforcement.forget(player: any)
	recs[player] = nil
end

-- 지금(감쇠 반영) 점수
function Enforcement.score(player: any): number
	local r = recs[player]
	if r == nil then
		return 0
	end
	return decayed(r, Enforcement._clock())
end

-- ── Studio 전용 (QA) ─────────────────────────────────────────

function Enforcement.qaSetMode(newMode: string)
	if not Enforcement._studioGate(Enforcement._isStudio()) then
		return
	end
	if newMode == "log" or newMode == "revert" or newMode == "kick" then
		mode = newMode
	end
end

-- 점수를 n 으로 맞추고 쿨다운·대기 상태를 비운다(같은 시험을 되풀이할 수 있게)
function Enforcement.qaSetScore(player: any, n: number)
	if not Enforcement._studioGate(Enforcement._isStudio()) then
		return
	end
	if type(n) ~= "number" or n ~= n or n < 0 or n == math.huge then
		return
	end
	local now = Enforcement._clock()
	local r = recs[player]
	if r == nil then
		r = newRec(0, now)
		recs[player] = r
	end
	r.score = n
	r.t = now
	r.cool = -math.huge
	r.pending = false
end

function Enforcement.qaSnapshot(player: any): { [string]: any }
	if not Enforcement._studioGate(Enforcement._isStudio()) then
		return {}
	end
	local r = recs[player]
	local signals = {}
	local score = 0
	local wouldAct = 0
	local lastAct = "none"
	if r ~= nil then
		score = decayed(r, Enforcement._clock())
		wouldAct = r.wouldAct
		lastAct = r.lastAct
		for k, v in r.signals do
			signals[k] = v
		end
	end
	return {
		score = score,
		signals = signals, -- 점수가 반영된 횟수
		totals = SecLog.totalsFor(player.UserId), -- 억제와 무관한 총 카운트
		wouldAct = wouldAct,
		lastAct = lastAct,
		mode = mode,
	}
end

return Enforcement
