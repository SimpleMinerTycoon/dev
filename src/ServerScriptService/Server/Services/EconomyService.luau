--!nonstrict
-- ServerScriptService.Server.Services.EconomyService  [T11]  Order 30
-- 코인의 유일한 입구(계획 4.4 '게임 서비스', 4.10, 기준서 SB-AC-09·SB-AC-12·SB-AC-14, PR-08). 코인 보유·증감은 이 서비스만 쓴다.
--   getCoins(player) / canAfford(player, amount) / add(player, amount, source, meta?) / spend(player, amount, sink, meta?)
--   add·spend는 { ok, code, balance? }를 돌려준다. code = OK · NoCoins(spend) · BadArgs · NotLoaded(프로필 없음) · Denied(Debug인데 Studio가 아님).
--   Denied는 서버 안 문자열이다(Names.Code에 없다. 클라이언트로 보내지 않는다).
-- 규칙(작업 T11 (가) 2, 결정 W3-06·W3-21)
--  * amount는 유한한 양의 정수, source는 Sell·Tutorial·Explore·Debug, sink는 Shop·Debug다. 아니면 아무것도 바꾸지 않고 BadArgs와 ECON_INVARIANT 1건.
--  * add에서 합이 Tables.Play.Economy.maxCoins를 넘으면 maxCoins로 자르고 OK를 돌려준다(Log.warn만, ECON_INVARIANT가 아니다).
--    ECON_INVARIANT는 입력이 잘못됐거나 쓰기 직후 값이 깨졌을 때만 낸다(그때는 쓰기 전 값으로 되돌린다).
--  * add의 같은 TX에서 Zones.TeaserPeak = max(TeaserPeak, Coins). LifetimeCoins는 Debug가 아닌 add가 성공했을 때만, 실제로 더한 양만큼 올린다.
--    spend는 LifetimeCoins와 TeaserPeak를 건드리지 않는다.
--  * Debug 출처·싱크는 RunService:IsStudio()가 거짓이면 아무것도 바꾸지 않고 Denied(ECON_INVARIANT 없음). 판정은 값을 받는 순수 함수(_studioGate)다.
--  * 잔액은 프로필(profile.Data.Coins)에서 읽는다. 속성 Coins는 값이 바뀔 때만 쓰고, OnPlayerReady에서 첫 값을 발행한다.
--    프로필이 없으면(종료 중 포함) 아무것도 바꾸지 않고 신호도 내지 않는다(NotLoaded).
--  * 검사 -> 쓰기는 TX 블록 하나다(양보 없음). 속성 쓰기·신호·로그는 TX 블록이 끝난 뒤에 한다. 저장 요청은 부르는 쪽 몫이다(W3-06: 사건이 난 자리에서 프로필에 바로 쓴다).
-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): EconomyService._deps = { log = 로거, enforcement = { signal }, playTable = 표, isStudio = false }.
--   isStudio는 조이기만 한다(false로 라이브를 흉내 낼 수 있고, 라이브에서 true로 바꿔도 소용없다).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Server = script.Parent.Parent -- ServerScriptService.Server (점검용 사본에서는 그 사본의 루트)
local Names = require(ReplicatedStorage.Shared.Names)

local EconomyService = {}
EconomyService.Name = "EconomyService"
EconomyService.Order = 30
EconomyService._deps = nil

-- Tables.Play.Economy.maxCoins를 읽지 못할 때만 쓴다(계획 4.6과 같은 값. Sanitizer의 FALLBACK_MAX_COINS와 같다).
local FALLBACK_MAX_COINS = 9e15
local SOURCES = { Sell = true, Tutorial = true, Explore = true, Debug = true } -- 계획 4.4
local SINKS = { Shop = true, Debug = true } -- 계획 4.4

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local shown = setmetatable({}, { __mode = "k" }) -- [player] = 마지막으로 속성에 쓴 Coins 값
local loaded = {}

local function dep(key, loader)
	local d = EconomyService._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

-- 같은 서버의 서비스가 아닌 모듈(Core·Security·Tables)을 늦게 찾는다. 없으면 nil. 다른 서비스는 Init으로 받은 S로만 부른다.
local function late(folderName, moduleName)
	local cached = loaded[moduleName]
	if cached ~= nil then
		return cached
	end
	local folder = Server:FindFirstChild(folderName)
	local inst = folder and folder:FindFirstChild(moduleName)
	if inst ~= nil and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		if ok then
			loaded[moduleName] = mod
			return mod
		end
	end
	return nil
end
EconomyService._late = late

local function note(level, msg, fields)
	local logger = dep("log", function()
		local Log = late("Core", "Log")
		return if Log ~= nil then Log.get("Economy") else nil
	end)
	if logger ~= nil then
		pcall(logger[level], logger, msg, fields)
	end
end

local function signalInvariant(player, detail)
	local enforcement = dep("enforcement", function()
		return late("Security", "Enforcement")
	end)
	if enforcement ~= nil and type(enforcement.signal) == "function" then
		pcall(enforcement.signal, player, "ECON_INVARIANT", detail)
	end
end

-- 값(isStudio)을 인자로 받는 순수 판정이라 Edit에서 비 Studio 사례를 시험할 수 있다(PR-08).
local function studioGate(isStudio)
	return isStudio == true
end
EconomyService._studioGate = studioGate

local function envIsStudio()
	local d = EconomyService._deps
	if d ~= nil and d.isStudio == false then
		return false
	end
	return RunService:IsStudio()
end

local function getData(player)
	local dataService = S and S.DataService
	if dataService == nil then
		return nil
	end
	local ok, data = pcall(dataService.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

-- 값은 복사해 두지 않고 쓸 때마다 읽는다(Tables.Play는 동결되지 않는다)
local function maxCoins()
	local play = dep("playTable", function()
		return late("Tables", "Play")
	end)
	local economy = if type(play) == "table" then play.Economy else nil
	local value = if type(economy) == "table" then economy.maxCoins else nil
	if type(value) == "number" and value == value and value > 0 and value < math.huge then
		return value
	end
	return FALLBACK_MAX_COINS
end

-- 거래 금액: 유한한 양의 정수
local function isAmount(x)
	return type(x) == "number" and x == x and x >= 1 and x < math.huge and x % 1 == 0
end

-- 잔액: 유한한 정수, 0 이상 maxCoins 이하
local function isBalance(x, cap)
	return type(x) == "number" and x == x and x >= 0 and x <= cap and x % 1 == 0
end

local function uidOf(player)
	local ok, uid = pcall(function()
		return player.UserId
	end)
	return if ok and type(uid) == "number" then uid else 0
end

-- 속성 Coins는 값이 바뀔 때만 쓴다(서비스가 마지막으로 쓴 값을 자기 표에 두고 비교한다)
local function publish(player, value)
	if shown[player] ~= value then
		shown[player] = value
		player:SetAttribute(Names.Attr.Coins, value)
	end
end

function EconomyService.getCoins(player)
	local data = getData(player)
	if data ~= nil and isBalance(data.Coins, maxCoins()) then
		return data.Coins
	end
	return 0
end

function EconomyService.canAfford(player, amount)
	if type(amount) ~= "number" or amount ~= amount or amount < 0 or amount == math.huge then
		return false
	end
	return EconomyService.getCoins(player) >= amount
end

-- meta는 호출하는 쪽이 붙이는 서버 쪽 참고 표다(지금은 쓰지 않는다. 계획 4.4의 자리만 둔다).
function EconomyService.add(player, amount, source, meta)
	if source == "Debug" and not studioGate(envIsStudio()) then
		return { ok = false, code = "Denied" }
	end
	local data = getData(player)
	if data == nil then
		return { ok = false, code = "NotLoaded" }
	end
	if not isAmount(amount) or SOURCES[source] ~= true then
		signalInvariant(player, "add_args")
		return { ok = false, code = "BadArgs" }
	end
	local cap = maxCoins()
	local violated, clamped = false, false
	-- ===== TX BEGIN (yield 금지) =====
	local coinsBefore = data.Coins
	local lifeBefore = data.LifetimeCoins
	local zones = if type(data.Zones) == "table" then data.Zones else nil
	local peakBefore = if zones ~= nil then zones.TeaserPeak else nil
	if not isBalance(coinsBefore, cap) then
		violated = true
	else
		local target = coinsBefore + amount
		if target > cap then
			target = cap
			clamped = true
		end
		data.Coins = target
		if source ~= "Debug" then
			local lifeBase = if isBalance(lifeBefore, cap) then lifeBefore else 0
			data.LifetimeCoins = math.min(cap, lifeBase + (target - coinsBefore))
		end
		if zones ~= nil then
			local peakBase = if isBalance(peakBefore, cap) then peakBefore else 0
			zones.TeaserPeak = math.max(peakBase, target)
		end
		if not isBalance(data.Coins, cap) then -- 쓰기 직후 검사: 깨졌으면 쓰기 전 값으로 되돌린다
			data.Coins = coinsBefore
			data.LifetimeCoins = lifeBefore
			if zones ~= nil then
				zones.TeaserPeak = peakBefore
			end
			violated = true
		end
	end
	-- ===== TX END =====
	if violated then
		signalInvariant(player, "add_result")
		return { ok = false, code = "BadArgs" }
	end
	publish(player, data.Coins)
	if clamped then
		note("warn", "coins clamped at max", { uid = uidOf(player), source = source })
	end
	return { ok = true, code = "OK", balance = data.Coins }
end

function EconomyService.spend(player, amount, sink, meta)
	if sink == "Debug" and not studioGate(envIsStudio()) then
		return { ok = false, code = "Denied" }
	end
	local data = getData(player)
	if data == nil then
		return { ok = false, code = "NotLoaded" }
	end
	if not isAmount(amount) or SINKS[sink] ~= true then
		signalInvariant(player, "spend_args")
		return { ok = false, code = "BadArgs" }
	end
	local cap = maxCoins()
	local violated, short = false, false
	local coinsBefore = nil
	-- ===== TX BEGIN (yield 금지) =====
	coinsBefore = data.Coins
	if not isBalance(coinsBefore, cap) then
		violated = true
	elseif coinsBefore < amount then
		short = true
	else
		data.Coins = coinsBefore - amount
		if not isBalance(data.Coins, cap) then -- 쓰기 직후 검사
			data.Coins = coinsBefore
			violated = true
		end
	end
	-- ===== TX END =====
	if violated then
		signalInvariant(player, "spend_result")
		return { ok = false, code = "BadArgs" }
	end
	if short then
		return { ok = false, code = "NoCoins", balance = coinsBefore }
	end
	publish(player, data.Coins)
	return { ok = true, code = "OK", balance = data.Coins }
end

---------------------------------------------------------------- 서비스 틀

function EconomyService.Init(registry)
	S = registry
end

function EconomyService.Start()
	if S == nil or S.DataService == nil then
		error("EconomyService: DataService missing")
	end
end

-- 속성 첫 값을 DataLoaded가 true가 되기 전에 낸다(계획 2.4 (2))
function EconomyService.OnPlayerReady(player, data)
	local coins = if type(data) == "table" and isBalance(data.Coins, maxCoins()) then data.Coins else 0
	shown[player] = nil
	publish(player, coins)
end

function EconomyService.OnPlayerLeaving(player)
	shown[player] = nil
end

return EconomyService
