--!nonstrict
-- RemoteGuard · 리모트 방어 (서버 전용, 계획 4.1·4.4 '보안', 기준서 §2.3)
--
-- 모든 클라이언트 → 서버 리모트는 이 모듈로만 연결한다. 핸들러가 받는 값은 검증과 정규화가 끝난 값뿐이다.
-- 처리 순서(prepare): 전역·리모트별 토큰 버킷 -> 인자 개수(초과 거절) -> 검증기 -> 프로필 활성 -> pcall(핸들러).
--   실패 코드: RateLimited, BadArgs, NotLoaded, ServerError. RemoteFunction 은 { ok = false, code } 를 돌려준다.
--   속도 제한에 걸리거나 인자가 틀리면 신호(REMOTE_RATELIMITED, REMOTE_BADARGS)를 보고하고, 프로필이 없으면 조용히 버린다.
--   버린 호출이 FLOOD_WINDOW 초에 FLOOD_DROPS 건을 넘으면 REMOTE_FLOOD(hard)를 보고한다.
--   핸들러 예외는 HANDLER_ERROR 로 매번 보고한다(총 카운트는 로그 억제와 무관). d 에는 '이름 h=<오류 문자열 crc32>'만 싣고 원문은 쓰지 않는다.
--   [SEC] 줄은 SecLog 가 (sig, d)당 300초에 1줄로 줄이고, 원문은 Studio 에서만 키 '이름|해시'당 300초에 1번 warn 으로 낸다(SB-LG-02·06).
--   audit 은 감사 1회에 UNREGISTERED_REMOTE 한 줄('found=<수> first=<위치>')을 남긴다. 위치에는 표시 이름 대신 uid 를 쓴다(SB-LG-03). Players 서비스 바로 아래 리모트는 플레이어 객체가 아니라 uid 가 없어 'Players/<이름>'으로 남긴다(W1-83).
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
local HANDLER_WARN_SECONDS = 300 -- 같은 (이름, 오류)의 Studio 원문 warn 간격 (SB-LG-02)
local HANDLER_WARN_KEYS_MAX = 64 -- 그 키 표의 상한: 넘으면 표를 비운다(그때는 warn 이 한 번씩 더 나올 뿐)
local ERR_HASH_BYTES = 1024 -- 오류 문자열 지문은 앞쪽 이 바이트로 만든다
local AUDIT_DEPTH_MAX = 100 -- 감사 위치 설명이 위로 올라가는 최대 깊이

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
RemoteGuard._playersRoot = nil -- audit 위치 설명이 '플레이어 아래'로 보는 뿌리(시험용). nil 이면 Players 서비스
RemoteGuard._userIdOf = nil -- function(child): number? 뿌리 바로 아래 항목의 UserId(시험용). nil 이면 Player.UserId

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
	if #str > 160 then
		str = string.sub(str, 1, 160)
		local cut = 0
		while cut < 3 and #str > 0 and utf8.len(str) == nil do
			str = string.sub(str, 1, #str - 1) -- UTF-8 한가운데서 잘렸으면 깨진 끝 바이트를 뗀다
			cut += 1
		end
	end
	return str
end

-- 오류 문자열의 지문: crc32(앞쪽 ERR_HASH_BYTES 바이트)를 16진 8자리로. 서버가 계산한 숫자라 로그에 써도 된다(SB-LG-06).
local crcTable: { number }? = nil
local function crc32hex(s: string): string
	local t = crcTable
	if t == nil then
		t = table.create(256, 0)
		for i = 0, 255 do
			local c = i
			for _ = 1, 8 do
				c = bit32.bxor(bit32.rshift(c, 1), if bit32.band(c, 1) == 1 then 0xEDB88320 else 0)
			end
			t[i + 1] = c
		end
		crcTable = t
	end
	local r = 0xFFFFFFFF
	for i = 1, math.min(#s, ERR_HASH_BYTES) do
		r = bit32.bxor(t[bit32.bxor(bit32.band(r, 0xFF), string.byte(s, i)) + 1], bit32.rshift(r, 8))
	end
	return string.format("%08x", bit32.bxor(r, 0xFFFFFFFF))
end

-- Studio 원문 warn 한도: 키 '이름|해시'당 HANDLER_WARN_SECONDS 에 1번
local warnedAt: { [string]: number } = {}
local warnedKeys = 0
local function shouldWarn(key: string): boolean
	local now = RemoteGuard._clock()
	local last = warnedAt[key]
	if last ~= nil and now - last < HANDLER_WARN_SECONDS then
		return false
	end
	if last == nil then
		if warnedKeys >= HANDLER_WARN_KEYS_MAX then
			table.clear(warnedAt)
			warnedKeys = 0
		end
		warnedKeys += 1
	end
	warnedAt[key] = now
	return true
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
	local text = if type(err) == "string" then err else "<" .. typeof(err) .. ">" -- 문자열이 아닌 오류 값은 주소가 아니라 종류로 지문을 만든다
	local hash = crc32hex(text)
	-- 카운트는 매번 올린다. d 에는 이름과 해시만 싣는다(원문 금지). 오류 문구는 클라이언트로 보내지 않는다
	report(player, "HANDLER_ERROR", name .. " h=" .. hash)
	if RemoteGuard._isStudio() and shouldWarn(name .. "|" .. hash) then
		RemoteGuard._warn("[SEC] handler error " .. name .. " h=" .. hash .. ": " .. cleanErr(text)) -- Studio 전용 원문, 같은 오류는 300초에 1번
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

-- 감사 로그용 위치 설명 (SB-LG-03: 표시 이름 금지, uid 만)
--   Players 아래:  "<ClassName> Players.<uid>.<그 플레이어 아래 경로>"
--   Players 서비스 바로 아래(리모트 자신이 뿌리의 자식, uid 없음):  "<ClassName> Players/<이름>"  (W1-83)
--   그 밖:        "<ClassName> <최상위 컨테이너>/<이름>"  (가운데 경로는 싣지 않는다)
local function userIdOf(child: Instance): number?
	local fn = RemoteGuard._userIdOf
	if fn ~= nil then
		local ok, v = pcall(fn, child)
		if ok and type(v) == "number" and v == v and v % 1 == 0 then
			return v
		end
		return nil
	end
	if child:IsA("Player") then
		return child.UserId
	end
	return nil
end

local function describe(inst: Instance): string
	local root: Instance = RemoteGuard._playersRoot or Players
	local chain = { inst } -- inst 에서 위로 올라간 조상들: DataModel 바로 아래까지, 또는 root(Players) 바로 아래까지
	local underRoot = false
	local cur = inst
	while #chain < AUDIT_DEPTH_MAX do
		local parent = cur.Parent
		if parent == nil or parent == game then
			break
		end
		if parent == root then
			underRoot = true
			break
		end
		table.insert(chain, parent)
		cur = parent
	end
	if underRoot then
		if #chain == 1 then
			-- 뿌리(Players 서비스) 바로 아래가 리모트 자신이다: 플레이어 객체가 아니라 UserId 가 없다. ClassName 과 이름을 남긴다(W1-83)
			return inst.ClassName .. " Players/" .. inst.Name
		end
		local uid = userIdOf(chain[#chain])
		local rest = {}
		for i = #chain - 1, 1, -1 do
			table.insert(rest, chain[i].Name)
		end
		return string.format(
			"%s Players.%s%s",
			inst.ClassName,
			if uid ~= nil then string.format("%.0f", uid) else "?",
			if #rest > 0 then "." .. table.concat(rest, ".") else ""
		)
	end
	if #chain == 1 then
		return inst.ClassName .. " " .. inst.Name
	end
	return inst.ClassName .. " " .. chain[#chain].Name .. "/" .. inst.Name
end

-- 미등록 통신 객체 점검 (SB-RM-01, 계획 4.1). registered = 서버가 만든 리모트 집합.
-- 게임 소유 컨테이너만 훑고 BaseRemoteEvent(RemoteEvent, UnreliableRemoteEvent)와 RemoteFunction 을 찾는다.
-- removeUnknown 은 Studio 에서만 따른다(라이브에서는 경보만, 정상 객체를 지울 위험). 찾은 수를 돌려준다.
-- 찾은 객체에는 핸들러를 연결하지 않는다. 감사 1회가 끝나면 시스템 경보 UNREGISTERED_REMOTE 한 줄로 'found=<수> first=<첫 위치>'를 남긴다
-- (총 카운트는 찾은 수만큼 올라간다).
function RemoteGuard.audit(registered: { [any]: boolean }, removeUnknown: boolean): number
	local found = 0
	local firstAt: string? = nil -- 첫 미등록 객체의 위치 설명(지우기 전에 만든다)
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
				if firstAt == nil then
					firstAt = describe(inst)
				end
				if mayRemove then
					pcall(inst.Destroy, inst)
				end
			end
		end
	end
	if found > 0 then
		-- 시스템 경보(점수 0): 첫 줄에 찾은 수와 첫 위치, 나머지는 (uid 0, sig) 억제로 줄 없이 카운트만 올라간다
		SecLog.event("WARN", 0, "UNREGISTERED_REMOTE", 0, string.format("found=%d first=%s", found, firstAt or "?"), "none")
		for _ = 2, found do
			SecLog.event("WARN", 0, "UNREGISTERED_REMOTE", 0, "", "none")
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
