--!nonstrict
-- RemoteGuard · 리모트 방어 (서버 전용, 계획 4.1·4.4 '보안', 기준서 §2.3)
--
-- 모든 클라이언트 → 서버 리모트는 이 모듈로만 연결한다. 핸들러가 받는 값은 검증과 정규화가 끝난 값뿐이다.
-- 처리 순서(prepare): 전역·리모트별 토큰 버킷 -> 인자 개수(초과 거절) -> 검증기 -> 프로필 활성 -> pcall(핸들러).
--   실패 코드: RateLimited, BadArgs, NotLoaded, ServerError. RemoteFunction 은 { ok = false, code } 를 돌려준다.
--   속도 제한에 걸리거나 인자가 틀리면 신호(REMOTE_RATELIMITED, REMOTE_BADARGS)를 보고하고, 프로필이 없으면 조용히 버린다.
--   버린 호출이 FLOOD_WINDOW 초에 FLOOD_DROPS 건을 넘으면 REMOTE_FLOOD(hard)를 보고한다.
--   핸들러 예외는 HANDLER_ERROR 로 보고한다(총 카운트는 로그 억제와 무관). 원문은 Studio 에서만 warn 으로 낸다.
-- 의존은 init 으로 받는다: report(player, sig, detail), hasProfile(player).
-- 클라이언트 문자열은 로그에 쓰지 않는다. 리모트 이름은 서버 정의 표에서 온다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Security = script.Parent
local SecurityConfig = require(Security.SecurityConfig)
local SecLog = require(Security.SecLog)

local RATE = SecurityConfig.Rate
local GLOBAL = RATE.Global
local FLOOD_DROPS = RATE.FLOOD_DROPS
local FLOOD_WINDOW = RATE.FLOOD_WINDOW

local ONEOF_MAX_LEN = 32 -- PR-09: oneOf 는 조회 전에 문자열 길이를 먼저 본다

-- 게임이 소유한 컨테이너 (계획 4.1). 엔진 소유 컨테이너(RobloxReplicatedStorage 등)는 보지도 지우지도 않는다.
local OWNED_CONTAINERS = {
	"Workspace",
	"ReplicatedStorage",
	"ReplicatedFirst",
	"StarterGui",
	"StarterPack",
	"StarterPlayer",
	"Players",
	"Lighting",
	"SoundService",
	"Teams",
}

local RemoteGuard = {}

-- 시험용 이음매 (Edit 자체 점검만 쓴다)
RemoteGuard._clock = os.clock
RemoteGuard._isStudio = function()
	return RunService:IsStudio()
end
RemoteGuard._warn = warn
RemoteGuard._bound = {} -- 이름 -> 연결된 처리 함수. OnServerEvent 는 서버에서 부를 수 없어 이 함수를 직접 부른다
RemoteGuard._containers = nil -- audit 이 훑을 컨테이너 목록(시험에서 자기 임시 폴더만 훑게). nil 이면 게임 소유 컨테이너 전부

-- ── 1) 검증기: 통과하면 (true, 정규화된 값) ──────────────────
local V = {}
RemoteGuard.V = V

function V.int(min: number, max: number)
	return function(v: any)
		if typeof(v) ~= "number" or not math.isfinite(v) then
			return false, nil -- NaN, 무한대 거절
		end
		if v % 1 ~= 0 or v < min or v > max then
			return false, nil
		end
		return true, v
	end
end

function V.num(min: number, max: number)
	return function(v: any)
		if typeof(v) ~= "number" or not math.isfinite(v) then
			return false, nil
		end
		if v < min or v > max then
			return false, nil
		end
		return true, v
	end
end

function V.str(maxBytes: number, pattern: string?)
	return function(v: any)
		if typeof(v) ~= "string" or #v == 0 or #v > maxBytes then
			return false, nil
		end
		if utf8.len(v) == nil then
			return false, nil -- 깨진 UTF-8
		end
		if pattern ~= nil and string.match(v, pattern) == nil then
			return false, nil
		end
		return true, v
	end
end

-- 허용 목록. 목록 모양 { "Pickaxe", "Bag" }, 집합 모양 { Pickaxe = true }, 키만 쓰는 표(Config.Play.Settings.keys)를 모두 받는다.
-- 문자열 길이 <= 32 를 먼저 보고 표를 조회한다(수 MB 문자열을 해시하지 않게, PR-09).
function V.oneOf(set: any)
	local lookup: { [string]: boolean } = {}
	if type(set) == "table" then
		for k, val in set do
			if type(k) == "number" then
				if type(val) == "string" then
					lookup[val] = true
				end
			elseif type(k) == "string" and val ~= nil and val ~= false then
				lookup[k] = true
			end
		end
	end
	return function(v: any)
		if typeof(v) ~= "string" or #v > ONEOF_MAX_LEN then
			return false, nil
		end
		if lookup[v] ~= true then
			return false, nil
		end
		return true, v
	end
end

-- ── 2) 외부 연결(주입): 신호 보고, 프로필 활성 여부 ─────────────
local function noReport(_player: any, _sig: string, _detail: string) end
local function noProfile(_player: any): boolean
	return false -- init 전에는 아무 호출도 처리하지 않는다(닫힌 쪽으로 실패)
end
local reportFn = noReport
local hasProfileFn = noProfile

local function report(player: any, sig: string, detail: string)
	local ok = pcall(reportFn, player, sig, detail)
	if not ok and RemoteGuard._isStudio() then
		RemoteGuard._warn("[SEC] report failed")
	end
end

function RemoteGuard.init(deps: { report: (any, string, string) -> (), hasProfile: (any) -> boolean })
	reportFn = deps.report or noReport
	hasProfileFn = deps.hasProfile or noProfile
end

-- PromptGuard 가 같은 프로필 판정을 쓰도록 여는 읽기 함수 (계약에 더한 접근자)
function RemoteGuard.hasProfile(player: any): boolean
	local ok, res = pcall(hasProfileFn, player)
	return ok and res == true
end

-- ── 3) 플레이어별 상태: 토큰 버킷, 처리·드롭 카운트, 플러드 창 ────────
local players: { [any]: any } = setmetatable({}, { __mode = "k" })
local hooked = false

local function stateOf(player: any)
	local st = players[player]
	if st == nil then
		st = {
			glob = nil,
			remotes = {},
			handled = {},
			dropped = {},
			ring = table.create(FLOOD_DROPS + 1, -math.huge),
			ringIdx = 0,
		}
		players[player] = st
	end
	return st
end

local function ensureHooks()
	if hooked then
		return
	end
	hooked = true
	Players.PlayerRemoving:Connect(function(p)
		-- 같은 퇴장 처리 안에서 stats 를 읽는 쪽이 끝난 뒤에 지운다
		task.defer(function()
			players[p] = nil
		end)
	end)
end

local function take(b: any, rate: any, now: number): boolean
	b.tokens = math.min(rate.burst, b.tokens + math.max(now - b.last, 0) * rate.perSec)
	b.last = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

-- 전역과 리모트별 두 겹. 한쪽이 막혀도 두 버킷 모두 센다(막힌 호출이 전역 몫을 공짜로 쓰지 못하게).
local function allow(st: any, name: string, rate: any, now: number): boolean
	local g = st.glob
	if g == nil then
		g = { tokens = GLOBAL.burst, last = now }
		st.glob = g
	end
	local b = st.remotes[name]
	if b == nil then
		b = { tokens = rate.burst, last = now }
		st.remotes[name] = b
	end
	local okGlobal = take(g, GLOBAL, now)
	local okRemote = take(b, rate, now)
	return okGlobal and okRemote
end

-- 버린 호출을 센다. 최근 FLOOD_DROPS + 1 건의 시각을 고리에 두고, 가장 오래된 것이 FLOOD_WINDOW 안이면 플러드다.
local function noteDrop(player: any, st: any, name: string, now: number)
	st.dropped[name] = (st.dropped[name] or 0) + 1
	local size = #st.ring
	local idx = st.ringIdx % size + 1
	st.ringIdx = idx
	st.ring[idx] = now
	local oldest = st.ring[idx % size + 1]
	if now - oldest <= FLOOD_WINDOW then
		for i = 1, size do
			st.ring[i] = -math.huge -- 한 번 알린 뒤에는 새로 센다
		end
		report(player, "REMOTE_FLOOD", name)
	end
end

local function cleanErr(s: string): string
	local str = string.gsub(s, '[%c"]', " ")
	return string.sub(str, 1, 160)
end

-- 검증기 실행. 검증기가 오류를 내면 거절로 본다(닫힌 쪽으로 실패).
local function runValidators(args: { any }, raw: { any }, n: number): { any }?
	local clean = table.create(n)
	for i = 1, n do
		local ok, v = args[i](raw[i])
		if not ok then
			return nil
		end
		clean[i] = v
	end
	return clean
end

-- 공통 전처리: 실패 코드 또는 정리된 인자
local function prepare(player: any, name: string, spec: any, now: number, ...): (string?, { any }?)
	local st = stateOf(player)
	if not allow(st, name, spec.rate, now) then
		return "RateLimited", nil -- 가장 싼 검사부터
	end
	local n = #spec.args
	if select("#", ...) > n then
		return "BadArgs", nil -- 초과 인자 거절
	end
	local raw = table.pack(...)
	local okRun, clean = pcall(runValidators, spec.args, raw, n)
	if not okRun or clean == nil then
		return "BadArgs", nil
	end
	if spec.needsProfile ~= false and not RemoteGuard.hasProfile(player) then
		return "NotLoaded", nil
	end
	return nil, clean
end

-- 실패 처리: 드롭을 세고 신호를 보고한다. NotLoaded 는 정직한 로딩 중일 수 있어 신호 없이 센다.
local function rejected(player: any, name: string, code: string, now: number)
	noteDrop(player, stateOf(player), name, now)
	if code ~= "NotLoaded" then
		report(player, "REMOTE_" .. string.upper(code), name)
	end
end

local function handlerFailed(player: any, name: string, err: any)
	report(player, "HANDLER_ERROR", name) -- 오류 문구는 클라이언트로 보내지 않는다. 총 카운트는 억제와 무관하다
	if RemoteGuard._isStudio() then
		RemoteGuard._warn("[SEC] handler error " .. name .. ": " .. cleanErr(tostring(err))) -- Studio 전용 원문
	end
end

-- 연결할 때 spec 모양을 본다: 속도 제한 행이 없으면 부팅 때 바로 오류를 낸다(호출 때마다 조용히 실패하지 않게)
local function checkSpec(name: string, spec: any)
	if
		type(spec) ~= "table"
		or type(spec.args) ~= "table"
		or type(spec.rate) ~= "table"
		or type(spec.rate.burst) ~= "number"
		or type(spec.rate.perSec) ~= "number"
		or type(spec.handler) ~= "function"
	then
		error("RemoteGuard: bad spec for " .. tostring(name), 3)
	end
end

-- 리모트 이벤트 연결. spec = { args = {검증기...}, rate = { burst, perSec }, needsProfile = boolean?, handler }
function RemoteGuard.bindEvent(remote: any, name: string, spec: any)
	checkSpec(name, spec)
	ensureHooks()
	local function onEvent(player: any, ...)
		local now = RemoteGuard._clock()
		local code, clean = prepare(player, name, spec, now, ...)
		if code ~= nil or clean == nil then
			rejected(player, name, code or "BadArgs", now)
			return -- 조용히 버린다
		end
		local st = stateOf(player)
		st.handled[name] = (st.handled[name] or 0) + 1
		local ok, err = pcall(spec.handler, player, table.unpack(clean, 1, #spec.args))
		if not ok then
			handlerFailed(player, name, err)
		end
	end
	RemoteGuard._bound[name] = onEvent
	remote.OnServerEvent:Connect(onEvent)
end

-- RemoteFunction: 성공/실패 코드만 돌려준다. 핸들러는 양보하지 않는다.
function RemoteGuard.bindFunction(remote: any, name: string, spec: any)
	checkSpec(name, spec)
	ensureHooks()
	local function onInvoke(player: any, ...)
		local now = RemoteGuard._clock()
		local code, clean = prepare(player, name, spec, now, ...)
		if code ~= nil or clean == nil then
			local failure = code or "BadArgs"
			rejected(player, name, failure, now)
			return { ok = false, code = failure }
		end
		local st = stateOf(player)
		st.handled[name] = (st.handled[name] or 0) + 1
		local ok, result = pcall(spec.handler, player, table.unpack(clean, 1, #spec.args))
		if not ok then
			handlerFailed(player, name, result)
			return { ok = false, code = "ServerError" }
		end
		return result
	end
	RemoteGuard._bound[name] = onInvoke
	remote.OnServerInvoke = onInvoke
end

-- 미등록 통신 객체 점검 (SB-RM-01, 계획 4.1). registered = 서버가 만든 리모트 집합.
-- 게임 소유 컨테이너만 훑고 BaseRemoteEvent(RemoteEvent, UnreliableRemoteEvent)와 RemoteFunction 을 찾는다.
-- removeUnknown 은 Studio 에서만 따른다(라이브에서는 경보만, 정상 객체를 지울 위험). 찾은 수를 돌려준다.
function RemoteGuard.audit(registered: { [any]: boolean }, removeUnknown: boolean): number
	local found = 0
	local mayRemove = removeUnknown == true and RemoteGuard._isStudio()
	local containers = RemoteGuard._containers
	if containers == nil then
		containers = {}
		for _, containerName in OWNED_CONTAINERS do
			local container = game:FindService(containerName)
			if container ~= nil then
				table.insert(containers, container)
			end
		end
	end
	for _, container in containers do
		for _, inst in container:GetDescendants() do
			if (inst:IsA("BaseRemoteEvent") or inst:IsA("RemoteFunction")) and registered[inst] ~= true then
				found += 1
				-- 시스템 경보(점수 0). 핸들러는 연결하지 않는다
				SecLog.event("WARN", 0, "UNREGISTERED_REMOTE", 0, inst.ClassName .. " " .. inst:GetFullName(), "none")
				if mayRemove then
					pcall(inst.Destroy, inst)
				end
			end
		end
	end
	return found
end

-- 플레이어별 처리·드롭 횟수 사본 (TestLog와 QA state 가 읽는다)
function RemoteGuard.stats(player: any): { handled: { [string]: number }, dropped: { [string]: number } }
	local st = players[player]
	if st == nil then
		return { handled = {}, dropped = {} }
	end
	return { handled = table.clone(st.handled), dropped = table.clone(st.dropped) }
end

return RemoteGuard
