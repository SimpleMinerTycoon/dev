--!nonstrict
-- ServerScriptService.Server.Services.SellService  [T13]  Order 75
-- 판매(계획 4.4·4.10 판매·6.2 F5 / 결정 W3-13·W3-19·W3-22·W3-65·W3-72 / 정보보안 조건 T13-1·T13-2·T13-7).
--   Sell 리모트의 입구는 sell(player) 하나다. 결과는 거절일 때도 항상 SellResult로 보낸다(프로필이 없을 때만 아무것도 보내지 않는다).
--   순서: 1 쿨다운·재진입 가드(맨 앞, Core.Clock) → 2 프로필 → 3 verifyNow(false)(Unreachable) → 4 상인까지 3D 거리(TooFar + SELL_RANGE)
--         → 5 빈 가방(Empty) → 6 판매 TX(한 블록, 양보 없음).
--   판매 TX: peek → BagService.valueOfCounts로 합계·줄을 먼저 계산 → EconomyService.add가 ok일 때만 takeAll과 Stats.SalesCount
--           → takeAll 결과를 valueOfCounts에 넣은 값이 SellResult의 합계·줄이다(미리 계산한 값과 다르면 오류 기록만).
--   TX 뒤: SellResult → TutorialService.notify('sell') → SessionMetrics → TestLog.event → Log.trip(F5, 아홉 키).
--   트립 계측: MovementService.onSample의 ok 표본만 쓴다(band·idle·가방 가득 시각). 키오스크 벽·뚜껑 모양에 기대지 않는다.
--   배율 훅은 1주 차 0개라 배율 1이다. 훅 결과가 유한하지 않거나 음수이거나 10을 넘으면 1로 본다.
-- 훅은 양보하지 않는다. 시계는 Core.Clock.now()만 쓴다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent
local Log = require(Server.Core.Log)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local SellService = {}
SellService.Name = "SellService"
SellService.Order = 75

-- 시험용 이음매(Edit 자체 점검만 쓴다): clock, remotes, movementGuard, enforcement, playArea, sessionMetrics, testLog,
-- tablesPlay, securityConfig, config. 다른 모듈은 부르지 않는다.
SellService._deps = nil

local Code = Names.Code
local IDLE_STUDS = 0.5 -- 결정 W3-19: 직전 ok 표본보다 수평으로 이만큼 미만 움직였으면 가만히 있던 것
local MULT_MAX = 10 -- 결정 2.4: 배율 훅 결과 상한

local logger = Log.get("Sell")

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = {} -- player -> { selling, lastAttemptAt, trip }
local cache = {}
local hooks = {} -- 배율 훅 { name, order, fn, seq }
local hookSeq = 0
local entrance = nil -- ZoneEntrance 마커 위치(처음 얻으면 기억한다)
local merchantMissingLogged = false

local function dep(key, loader)
	local d = SellService._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

-- 같은 서버의 다른 모듈(늦은 require). 없으면 nil. 불러오기 오류는 모듈 이름을 msg에 넣어 남긴다.
local function lateModule(folderName, moduleName)
	local key = folderName .. "." .. moduleName
	if cache[key] ~= nil then
		return cache[key]
	end
	local folder = Server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			cache[key] = result
			return result
		end
		logger:error("module require failed " .. moduleName, { module = moduleName })
	end
	return nil
end

local function mod(key, folderName, moduleName)
	return dep(key, function()
		return lateModule(folderName, moduleName)
	end)
end

local function now()
	local clock = mod("clock", "Core", "Clock")
	if clock ~= nil and type(clock.now) == "function" then
		return clock.now()
	end
	return 0
end

local function svc(name)
	return S and S[name] or nil
end

local function cfg()
	return dep("config", function()
		return Config
	end)
end

local function finiteNumber(v)
	return type(v) == "number" and v == v and math.abs(v) ~= math.huge
end

local function round(x, decimals)
	local m = 10 ^ decimals
	return math.floor(x * m + 0.5) / m
end

local function dataOf(player)
	local dataService = svc("DataService")
	if dataService == nil then
		return nil
	end
	local data = dataService.getData(player)
	if type(data) ~= "table" then
		return nil
	end
	return data
end

local function stateOf(player)
	local st = states[player]
	if st == nil then
		st = { selling = false, lastAttemptAt = nil, trip = SellService._newTrip(nil) }
		states[player] = st
	end
	return st
end

-- 배율 ---------------------------------------------------------------------------------------

-- 순수 함수: 훅 결과 하나를 거른다. 유한하지 않거나 음수이거나 10을 넘으면 1로 본다.
function SellService._cleanMultiplier(value)
	if not finiteNumber(value) or value < 0 or value > MULT_MAX then
		return 1
	end
	return value
end

-- 배율 훅 등록(2주 차). fn(player, ctx) -> number. 같은 이름은 바꿔 넣고 order 오름차순으로 곱한다.
function SellService.registerMultiplier(name, order, fn)
	if type(name) ~= "string" or not finiteNumber(order) or type(fn) ~= "function" then
		error("SellService.registerMultiplier: 인자가 잘못됐다")
	end
	for i = #hooks, 1, -1 do
		if hooks[i].name == name then
			table.remove(hooks, i)
		end
	end
	hookSeq += 1
	hooks[#hooks + 1] = { name = name, order = order, fn = fn, seq = hookSeq }
	table.sort(hooks, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.seq < b.seq
	end)
end

-- 지금 이 플레이어의 판매 배율. 훅이 없으면 1(1주 차). 미리보기(BagService.valueOf)는 ctx 없이 부른다.
function SellService.multiplier(player, ctx)
	local product = 1
	for _, hook in ipairs(hooks) do
		local ok, value = pcall(hook.fn, player, ctx or {})
		if not ok then
			logger:error("multiplier hook failed " .. hook.name, { hook = hook.name })
			value = 1
		end
		local clean = SellService._cleanMultiplier(value)
		if ok and clean ~= value then
			logger:warn("multiplier hook out of range " .. hook.name, { hook = hook.name })
		end
		product *= clean
	end
	if not finiteNumber(product) then
		return 1
	end
	return product
end

-- 트립 계측(순수 함수들) -----------------------------------------------------------------------

function SellService._newTrip(startAt)
	return { startAt = startAt, lastSaleAt = nil, maxDist = 0, idle = 0, prevPos = nil, prevT = nil, fullAt = nil }
end

-- 수평 거리 최댓값 → band. depthMidFrom 미만 Entrance, depthDeepFrom 미만 Mid, 그 이상 Deep.
function SellService._bandOf(maxDist, midFrom, deepFrom)
	if maxDist < midFrom then
		return "Entrance"
	elseif maxDist < deepFrom then
		return "Mid"
	end
	return "Deep"
end

-- 표본 하나를 트립에 반영한다. ok가 아닌 표본은 아무것도 바꾸지 않는다.
--   entrancePos: ZoneEntrance 마커(없으면 nil) / full: 그 순간 BagService.isFull
function SellService._applySample(trip, position, t, ok, entrancePos, full)
	if ok ~= true then
		return
	end
	if entrancePos ~= nil then
		local dx, dz = position.X - entrancePos.X, position.Z - entrancePos.Z
		local dist = math.sqrt(dx * dx + dz * dz)
		if dist > trip.maxDist then
			trip.maxDist = dist
		end
	end
	if trip.prevPos ~= nil then
		local mx, mz = position.X - trip.prevPos.X, position.Z - trip.prevPos.Z
		if math.sqrt(mx * mx + mz * mz) < IDLE_STUDS then
			local gap = t - trip.prevT
			if gap > 0 then
				trip.idle += gap
			end
		end
	end
	trip.prevPos, trip.prevT = position, t
	if full then
		if trip.fullAt == nil then
			trip.fullAt = t -- 가방이 가득 찬 시각(처음 true가 된 때)
		end
	else
		trip.fullAt = nil -- 다시 가득이 아니면(가방이 커졌다) 마지막으로 가득 찬 때부터 센다
	end
end

-- 판매가 끝난 순간 트립을 닫고 다음 트립을 연다. 반환: { secs, idle, band, sellGap?, fullToSell? }
function SellService._closeTrip(trip, at, midFrom, deepFrom)
	local startAt = trip.startAt or at
	local secs = math.max(0, at - startAt)
	local result = {
		secs = secs,
		idle = math.min(trip.idle, secs),
		band = SellService._bandOf(trip.maxDist, midFrom, deepFrom),
	}
	if trip.lastSaleAt ~= nil then
		result.sellGap = math.max(0, at - trip.lastSaleAt) -- 둘째 판매부터
	end
	if trip.fullAt ~= nil then
		result.fullToSell = math.max(0, at - trip.fullAt)
	end
	trip.startAt, trip.lastSaleAt = at, at
	trip.maxDist, trip.idle = 0, 0
	trip.prevPos, trip.prevT, trip.fullAt = nil, nil, nil
	return result
end

local function entranceMarker()
	if entrance ~= nil then
		return entrance
	end
	local zones = svc("ZoneService")
	if zones ~= nil then
		local ok, position = pcall(zones.getMarker, 1, "ZoneEntrance")
		if ok and typeof(position) == "Vector3" then
			entrance = position
		end
	end
	return entrance
end

-- MovementService.onSample 핸들러(Start에서 연결). 양보하지 않는다.
local function onSample(player, position, t, ok)
	local st = states[player]
	if st == nil or ok ~= true then
		return
	end
	if typeof(position) ~= "Vector3" or not finiteNumber(t) then
		return
	end
	local full = false
	local bag = svc("BagService")
	if bag ~= nil then
		local okFull, value = pcall(bag.isFull, player)
		full = okFull and value == true
	end
	SellService._applySample(st.trip, position, t, true, entranceMarker(), full)
end
SellService._onSample = onSample -- 시험용 이음매

-- 보내기·검사 도우미 ------------------------------------------------------------------------------

local function reply(player, ok, code, total, lines)
	local remotes = mod("remotes", "Net", "Remotes")
	if remotes == nil then
		return
	end
	local fired = pcall(remotes.fire, player, Names.Remote.SellResult, ok, code, total, lines)
	if not fired then
		logger:warn("SellResult fire failed", { uid = player.UserId })
	end
end

local function signal(player, name, detail)
	local enforcement = mod("enforcement", "Security", "Enforcement")
	if enforcement ~= nil then
		pcall(enforcement.signal, player, name, detail)
	end
end

-- 줄 모양을 { ore, count, coins }로 고정한다(서버가 정한 문자열과 숫자만 클라이언트로 간다, T13-6).
local function cleanLines(lines)
	local out = {}
	if type(lines) == "table" then
		for _, line in ipairs(lines) do
			if type(line) == "table" and type(line.ore) == "string" and finiteNumber(line.count) and finiteNumber(line.coins) then
				out[#out + 1] = { ore = line.ore, count = line.count, coins = line.coins }
			end
		end
	end
	return out
end

local function reachable(player)
	local guard = mod("movementGuard", "Security", "MovementGuard")
	if guard == nil then
		return false
	end
	local ok, result = pcall(guard.verifyNow, player, false)
	return ok and result == true
end

local function partsOf(player)
	local playerService = svc("PlayerService")
	if playerService ~= nil and type(playerService.getParts) == "function" then
		return playerService.getParts(player)
	end
	return nil
end

local function zoneOf(position)
	local area = mod("playArea", "Security", "PlayArea")
	if area ~= nil then
		local ok, zone = pcall(area.zoneAt, position)
		if ok and type(zone) == "number" then
			return zone
		end
	end
	return 1
end

local function merchantAt(zone)
	local zones = svc("ZoneService")
	if zones == nil then
		return nil
	end
	local ok, position = pcall(zones.getMerchantPosition, zone)
	if ok and typeof(position) == "Vector3" then
		return position
	end
	return nil
end

-- 서버가 쓰는 판매 한도: 공개 사거리 + 서버 여유
local function sellLimit()
	local base = cfg().Play.Sell.rangeStuds
	local security = mod("securityConfig", "Security", "SecurityConfig")
	local slack = security and security.Sell and security.Sell.SELL_SLACK or 0
	return base + slack
end

local function cooldownSeconds()
	local play = mod("tablesPlay", "Tables", "Play")
	local seconds = play and play.Sell and play.Sell.cooldownSeconds
	if finiteNumber(seconds) and seconds >= 0 then
		return seconds
	end
	return 0.4
end

local function pingMs(player)
	local ok, ping = pcall(function()
		return player:GetNetworkPing()
	end)
	if ok and finiteNumber(ping) and ping >= 0 then
		return math.floor(ping * 1000 + 0.5)
	end
	return 0
end

local function totalLevel(player)
	local stats = svc("StatsService")
	if stats == nil then
		return 0
	end
	local okStr, str = pcall(stats.getStrLevel, player)
	local okSpd, spd = pcall(stats.getSpdLevel, player)
	local sum = 0
	if okStr and finiteNumber(str) then
		sum += str
	end
	if okSpd and finiteNumber(spd) then
		sum += spd
	end
	return sum
end

-- 판매가 끝난 뒤의 기록(튜토리얼 알림 → SessionMetrics → TestLog → Log.trip). 어느 단계가 실패해도 나머지는 간다.
local function afterSale(player, st, data, at, coins, kg)
	local tutorial = svc("TutorialService")
	if tutorial ~= nil and type(tutorial.notify) == "function" then
		local ok = pcall(tutorial.notify, player, "sell")
		if not ok then
			logger:error("tutorial notify failed", { uid = player.UserId })
		end
	end
	local play = cfg().Play.Ui
	local trip = SellService._closeTrip(st.trip, at, play.depthMidFrom, play.depthDeepFrom)
	local metrics = mod("sessionMetrics", "Core", "SessionMetrics")
	if metrics ~= nil then
		pcall(metrics.add, player, "trips", 1)
		pcall(metrics.sample, player, "trip", trip.secs)
		if trip.sellGap ~= nil then
			pcall(metrics.sample, player, "sellGap", trip.sellGap)
		end
	end
	if trip.fullToSell ~= nil then
		local testLog = mod("testLog", "Core", "TestLog")
		if testLog ~= nil then
			pcall(testLog.event, player, "fullToSell", { secs = round(trip.fullToSell, 1) })
		end
	end
	local gear = data.Gear
	local fields = {
		secs = round(trip.secs, 1),
		band = trip.band,
		idle = round(trip.idle, 1),
		kg = round(kg, 2),
		coins = coins,
		pingMs = pingMs(player),
		pick = if type(gear) == "table" and finiteNumber(gear.PickaxeTier) then gear.PickaxeTier else 0,
		bag = if type(gear) == "table" and finiteNumber(gear.BagTier) then gear.BagTier else 0,
		lv = totalLevel(player),
	}
	local ok = pcall(Log.trip, player, fields)
	if not ok then
		logger:error("trip log failed", { uid = player.UserId })
	end
end

-- 판매 본체 -------------------------------------------------------------------------------------

-- 쿨다운·재진입 가드를 이미 통과한 뒤의 처리. 반환: 코드, 합계
local function process(player, st, at)
	-- 2 프로필: 없으면(종료 중 포함) 아무것도 바꾸거나 보내지 않고 끝낸다(공통-5)
	local data = dataOf(player)
	if data == nil then
		return "NoProfile", 0
	end
	-- 3 조치 시점 도달 가능성(거절하면 MOVE_REACH는 verifyNow가 낸다)
	local parts = partsOf(player)
	if not reachable(player) or parts == nil then
		reply(player, false, Code.Unreachable, 0, {})
		return Code.Unreachable, 0
	end
	-- 4 상인까지 3D 거리(HRP 중심 ~ 상인 피벗). 위치는 서버 표(ZoneService)에서 읽는다
	local position = parts.root.Position
	local merchant = merchantAt(zoneOf(position))
	if merchant == nil then
		-- 상인 표가 비었다(맵 결함): 허용으로 새지 않게 닫되, 정직한 플레이어가 신호를 받지 않게 한다(W3-72)
		if not merchantMissingLogged then
			merchantMissingLogged = true
			logger:error("merchant position missing")
		end
		reply(player, false, Code.TooFar, 0, {})
		return Code.TooFar, 0
	end
	local limit = sellLimit()
	local distance = (position - merchant).Magnitude
	if not (distance <= limit) then
		signal(player, "SELL_RANGE", string.format("d=%.1f max=%.1f", distance, limit))
		reply(player, false, Code.TooFar, 0, {})
		return Code.TooFar, 0
	end

	local bag = svc("BagService")
	local economy = svc("EconomyService")
	if bag == nil or economy == nil then
		logger:error("sell services missing")
		reply(player, false, Code.Busy, 0, {})
		return Code.Busy, 0
	end

	-- 배율 훅은 오류를 기록할 수 있어서 TX 앞에서 먼저 구한다(양보가 없어 이 사이에 가방이 바뀌지 않는다)
	local preCounts = bag.peek(player)
	local ctx = { counts = preCounts }
	if #hooks > 0 then
		ctx.base = bag.valueOfCounts(preCounts, 1)
	end
	local mult = SellService.multiplier(player, ctx)

	-- 5·6 빈 가방 확인과 판매
	local code = Code.Busy
	local addCode = nil
	local takeFailed = false
	local mismatch = false
	local total, lines, soldTotal, soldLines, kg = 0, {}, 0, {}, 0
	-- ===== TX BEGIN (yield 금지) =====
	local counts = bag.peek(player)
	total, lines = bag.valueOfCounts(counts, mult)
	if not finiteNumber(total) then
		addCode = "total"
	elseif total <= 0 then
		code = Code.Empty
	else
		local added = economy.add(player, total, "Sell")
		if type(added) == "table" and added.ok == true then
			local okKg, kgNow = pcall(bag.getKg, player)
			kg = if okKg and finiteNumber(kgNow) then kgNow else 0
			local tookOk, taken = pcall(bag.takeAll, player)
			if tookOk and type(taken) == "table" then
				local stats = data.Stats
				if type(stats) == "table" then
					stats.SalesCount = (tonumber(stats.SalesCount) or 0) + 1
				end
				local valued, soldA, soldB = pcall(bag.valueOfCounts, taken, mult)
				if valued and finiteNumber(soldA) then
					soldTotal, soldLines = soldA, soldB
				else
					soldTotal, soldLines = total, lines
				end
				mismatch = soldTotal ~= total
				code = Code.OK
			else
				takeFailed = true
			end
		else
			addCode = if type(added) == "table" and type(added.code) == "string" then added.code else "none"
		end
	end
	-- ===== TX END =====

	if code == Code.OK then
		if mismatch then
			logger:error("sell total mismatch", { uid = player.UserId, before = total, after = soldTotal })
		end
		reply(player, true, Code.OK, soldTotal, cleanLines(soldLines))
		afterSale(player, st, data, at, soldTotal, kg)
		return Code.OK, soldTotal
	elseif code == Code.Empty then
		reply(player, false, Code.Empty, 0, {}) -- 로그·신호 없음
		return Code.Empty, 0
	end
	if takeFailed then
		logger:error("sell takeAll failed after add", { uid = player.UserId })
		signal(player, "ECON_INVARIANT", "sell")
	else
		logger:error("sell add failed", { uid = player.UserId, code = addCode or "none" })
	end
	reply(player, false, Code.Busy, 0, {})
	return Code.Busy, 0
end

-- Sell 리모트와 QA triggerSell이 같은 입구를 쓴다. 반환: 코드, 합계(리모트는 쓰지 않는다)
function SellService.sell(player)
	local st = stateOf(player)
	local at = now()
	-- 1 쿨다운과 재진입 가드(맨 앞). 시도마다 시각을 기록한다
	if st.selling or (st.lastAttemptAt ~= nil and at - st.lastAttemptAt < cooldownSeconds()) then
		reply(player, false, Code.Busy, 0, {})
		return Code.Busy, 0
	end
	st.lastAttemptAt = at
	st.selling = true
	local ok, code, total = pcall(process, player, st, at)
	st.selling = false -- 오류가 나도 가드가 남지 않는다
	if not ok then
		error(code, 0) -- RemoteGuard가 HANDLER_ERROR로 센다
	end
	return code, total
end

-- 서비스 틀 -----------------------------------------------------------------------------------------

function SellService.Init(registry)
	S = registry
end

function SellService.Start()
	for _, name in ipairs({ "DataService", "EconomyService", "BagService", "ZoneService", "PlayerService" }) do
		if svc(name) == nil then
			error("SellService: " .. name .. "가 필요하다")
		end
	end
	local remotes = mod("remotes", "Net", "Remotes")
	if remotes == nil then
		error("SellService: Net.Remotes가 필요하다")
	end
	remotes.on(Names.Remote.Sell, function(player)
		SellService.sell(player)
	end)
	local movement = svc("MovementService")
	if movement ~= nil and movement.onSample ~= nil then
		movement.onSample:Connect(onSample)
	else
		logger:warn("onSample missing")
	end
end

function SellService.OnPlayerReady(player, data)
	states[player] = nil
	stateOf(player)
end

function SellService.OnCharacterReady(player, character, humanoid)
	local st = stateOf(player)
	if st.trip.startAt == nil then
		st.trip.startAt = now() -- 첫 판매의 트립은 첫 OnCharacterReady부터 잰다
	end
end

function SellService.OnPlayerLeaving(player)
	states[player] = nil
end

return SellService
