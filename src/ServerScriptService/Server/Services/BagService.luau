--!nonstrict
-- ServerScriptService.Server.Services.BagService  [T11]  Order 40
-- 가방(계획 4.3·4.4·4.10, 기준서 SB-AC-05·SB-AC-14). 프로필에는 Bag.Ore(광석 id -> 정수 개수)만 저장한다. kg·가치는 저장하지 않고 Config에서 매번 새로 계산한다.
--   getCapacityKg / getKg / getFreeKg / canFit(player, kg) / isFull(player) / addOre(player, oreId, count) / takeAll(player) / peek(player)
--   valueOfCounts(counts, multiplier) -> (total, lines) / valueOf(player) / registerCapacityBonus(name, fn) / refresh(player)
-- 규칙(작업 T11 (가) 3·4, 결정 W3-13·W3-19)
--  * kg = Bag.Ore의 개수 x Config 광석 무게를 매번 더해 소수 kgDecimals(2)자리로 반올림한다. 알 수 없는 광석 id나 깨진 개수는 0으로 본다(NaN이 나오지 않는다).
--  * 용량 = Config.Formulas.effectiveBagCapacity(Config.Bags[BagTier].capacityKg, 용량 보너스 훅의 비율 합, false)를 max(1, 유한한 수)로 정리해 소수 첫째 자리로 한다.
--    훅 결과가 유한하지 않거나 음수면 0으로 본다. 훅 오류는 pcall로 격리하고 Log.error를 남긴다. 훅은 TX 밖에서 모은다.
--  * canFit(kg) = 남은 용량 >= kg - epsilon. addOre도 같은 함수로 판정한다(전부 또는 아무것도). kg가 용량을 넘어도 광석을 지우지 않고 가득으로 본다(판매는 된다).
--  * BagFull = 남은 용량 < (존 1에서 가장 가벼운 광석의 무게 - epsilon). 거짓 -> 참으로 바뀔 때 같은 계산 안에서 Stats.BagFulls를 +1 한다.
--    접속 때의 첫 계산은 기준값만 정하고 올리지 않는다. 가득 찬 시각을 알리는 새 API는 없다(T13이 1초 표본에서 isFull을 읽는다, W3-19).
--  * valueOfCounts(counts, multiplier): total = floor(Σ(개수 x 가치) x 배율), lines = { { ore, count, coins } }. valueOf(player)는 지금 가방과 배율
--    (S.SellService.multiplier가 있으면 그 값, 없거나 오류면 1)을 여기에 넣은 total이고 속성 BagValue의 값이다. 판매 합계·줄도 T13이 이 함수로 만든다.
--  * takeAll은 Bag.Ore를 비우고 속성을 갱신하고 MovementService.refresh를 부른다. 속성 BagKg·BagCapacity·BagValue·BagFull은 바뀔 때만 쓴다(OnPlayerReady에서 첫 값을 발행한다).
--  * 검사 -> 쓰기(addOre, takeAll)는 TX 블록 하나다(양보 없음). 속성 쓰기·MovementService.refresh는 TX 블록이 끝난 뒤에 한다.
-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): BagService._deps = { log = 로거 }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent -- ServerScriptService.Server (점검용 사본에서는 그 사본의 루트)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local BagService = {}
BagService.Name = "BagService"
BagService.Order = 40
BagService._deps = nil

local BAG_FULL_ZONE = 1 -- 계획 4.3: BagFull = 남은 용량 < 존의 가장 가벼운 광석. 1주 차에는 존 1뿐이다.
local MIN_CAPACITY_KG = 1 -- 용량 정리(T11-4): max(1, 유한한 수)

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = setmetatable({}, { __mode = "k" }) -- [player] = { full = 마지막 BagFull 값(기준값), shown = { [속성 이름] = 값 } }
local bonusHooks = {} -- { { name, fn } } 등록 순서. 같은 이름은 자리에서 바꾼다
local loaded = {}

local function dep(key, loader)
	local d = BagService._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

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
BagService._late = late

local function note(level, msg, fields)
	local logger = dep("log", function()
		local Log = late("Core", "Log")
		return if Log ~= nil then Log.get("Bag") else nil
	end)
	if logger ~= nil then
		pcall(logger[level], logger, msg, fields)
	end
end

local function uidOf(player)
	local ok, uid = pcall(function()
		return player.UserId
	end)
	return if ok and type(uid) == "number" then uid else 0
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

---------------------------------------------------------------- 순수 계산(Roblox 객체 없이 시험 가능)

local function finite(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function roundTo(x, decimals)
	local scale = 10 ^ decimals
	return math.floor(x * scale + 0.5) / scale
end

-- 개수 한 칸: 유한한 양의 정수만 센다(깨진 값은 0). 상한은 Sanitizer가 정한 광석 한 종류의 상한과 같다(kg·가치가 무한대로 번지지 않게).
local MAX_COUNT = 1e6
local function cleanCount(n)
	if finite(n) and n >= 1 then
		return math.min(MAX_COUNT, math.floor(n))
	end
	return 0
end

-- 추가할 개수: 유한한 양의 정수
local function isCount(x)
	return finite(x) and x >= 1 and x % 1 == 0
end

-- BagFull 기준: 존 BAG_FULL_ZONE에서 가장 가벼운 광석의 무게(Config에서 읽는다. 지금 1.0)
local function lightestWeight()
	local best = nil
	for _, ore in ipairs(Config.Ores) do
		if ore.zone == BAG_FULL_ZONE and (best == nil or ore.weight < best) then
			best = ore.weight
		end
	end
	return best or 1
end
local LIGHTEST = lightestWeight()

local function kgOfCounts(counts)
	local total = 0
	if type(counts) == "table" then
		for oreId, n in pairs(counts) do
			local ore = if type(oreId) == "string" then Config.ById.Ore[oreId] else nil
			if ore ~= nil then
				total += cleanCount(n) * ore.weight
			end
		end
	end
	return roundTo(total, Config.Play.Bag.kgDecimals)
end

local function kgOfData(data)
	local bag = data.Bag
	return kgOfCounts(if type(bag) == "table" then bag.Ore else nil)
end

-- canFit과 addOre가 같이 쓰는 판정: 남은 용량 >= kg - epsilon
local function fits(freeKg, kg)
	return freeKg >= kg - Config.Play.Bag.epsilon
end

-- BagFull: 남은 용량 < 가장 가벼운 광석 - epsilon (kg가 용량을 넘어 남은 용량이 음수여도 가득이다)
local function isFullState(freeKg)
	return freeKg < LIGHTEST - Config.Play.Bag.epsilon
end

BagService._kgOfCounts = kgOfCounts
BagService._fits = fits
BagService._isFullState = isFullState

---------------------------------------------------------------- 용량

-- 용량 보너스 훅 결과의 합(비율). 유한하지 않거나 음수면 0으로 본다. 훅 오류는 격리한다.
local function bonusSum(player)
	local sum = 0
	for _, entry in ipairs(bonusHooks) do
		local ok, value = pcall(entry.fn, player)
		if not ok then
			note("error", "capacity bonus failed " .. entry.name, { name = entry.name, err = string.sub(tostring(value), 1, 120) })
		elseif finite(value) and value > 0 then
			sum += value
		end
	end
	return sum
end

-- 훅을 합친 최종 용량(kg): max(1, 유한한 수), 소수 첫째 자리
local function capacityOf(player, data)
	local gear = data.Gear
	local tier = if type(gear) == "table" then gear.BagTier else nil
	local bag = Config.Bags[tier] or Config.Bags[1]
	local capacity = Config.Formulas.effectiveBagCapacity(bag.capacityKg, bonusSum(player), false)
	if not finite(capacity) or capacity < MIN_CAPACITY_KG then
		capacity = MIN_CAPACITY_KG
	end
	return roundTo(capacity, Config.Play.Bag.capacityDecimals)
end

---------------------------------------------------------------- 가치

-- 합계와 줄. counts = { [oreId] = 개수 }, multiplier = 판매 배율(유한한 0 이상이 아니면 1).
-- total = floor(Σ(개수 x 가치) x 배율). lines[i] = { ore = 광석 id, count = 개수, coins = floor(개수 x 가치 x 배율) }(표시용. 줄 합과 total이 다르면 total이 맞다).
-- 줄 순서는 Config 광석 순서다. 알 수 없는 id·깨진 개수는 건너뛴다.
function BagService.valueOfCounts(counts, multiplier)
	local mult = multiplier
	if not finite(mult) or mult < 0 then
		mult = 1
	end
	local base = 0
	local lines = {}
	if type(counts) == "table" then
		for _, ore in ipairs(Config.Ores) do
			local n = cleanCount(counts[ore.id])
			if n > 0 then
				base += n * ore.value
				lines[#lines + 1] = { ore = ore.id, count = n, coins = math.floor(n * ore.value * mult) }
			end
		end
	end
	return math.floor(base * mult), lines
end

-- 배율: S.SellService.multiplier(player)가 있으면 그 값, 없거나 오류거나 이상한 값이면 1
local function multiplierOf(player)
	local sell = S and S.SellService
	if sell == nil or type(sell.multiplier) ~= "function" then
		return 1
	end
	local ok, value = pcall(sell.multiplier, player)
	if not ok or not finite(value) or value < 0 then
		return 1
	end
	return value
end

---------------------------------------------------------------- 상태·속성

local function show(player, st, attr, value)
	if st.shown[attr] ~= value then
		st.shown[attr] = value
		player:SetAttribute(attr, value)
	end
end

-- 속성 네 개를 바뀔 때만 쓴다(TX 블록이 끝난 뒤에 부른다)
local function present(player, st, data, kg, capacity, full)
	local bag = data.Bag
	local value = BagService.valueOfCounts(if type(bag) == "table" then bag.Ore else nil, multiplierOf(player))
	show(player, st, Names.Attr.BagKg, kg)
	show(player, st, Names.Attr.BagCapacity, capacity)
	show(player, st, Names.Attr.BagValue, value)
	show(player, st, Names.Attr.BagFull, full)
end

-- BagFull이 거짓 -> 참으로 바뀔 때 Stats.BagFulls를 +1 하고 기준값을 갱신한다(같은 계산 안에서. 기준값이 없으면 정하기만 한다)
local function trackFull(data, st, fullNow)
	if st.full == false and fullNow == true then
		local stats = data.Stats
		if type(stats) == "table" and type(stats.BagFulls) == "number" then
			stats.BagFulls += 1
		end
	end
	st.full = fullNow
end

-- 양보 없음. 프로필의 가방으로 kg와 BagFull을 계산하고 BagFulls를 처리한다. capacity는 호출하는 쪽이 미리 구한다(훅은 TX 밖에서 부른다).
local function settle(data, st, capacity)
	local kg = kgOfData(data)
	local full = isFullState(capacity - kg)
	trackFull(data, st, full)
	return kg, full
end

-- 이 플레이어의 상태 표. 없으면 지금 프로필로 기준값만 정해 만든다(올리지 않는다).
local function stateOf(player, data)
	local st = states[player]
	if st == nil then
		st = { full = nil, shown = {} }
		states[player] = st
		st.full = isFullState(capacityOf(player, data) - kgOfData(data))
	end
	return st
end

-- 가방이 바뀌면 걷기 속도가 바뀐다(없으면 건너뛴다. 오류는 이 호출을 막지 않는다)
local function refreshMovement(player)
	local movement = S and S.MovementService
	if movement ~= nil and type(movement.refresh) == "function" then
		local ok, err = pcall(movement.refresh, player)
		if not ok then
			note("error", "movement refresh failed", { uid = uidOf(player), err = string.sub(tostring(err), 1, 120) })
		end
	end
end

local function bagOf(data)
	local bag = data.Bag
	if type(bag) == "table" and type(bag.Ore) == "table" then
		return bag
	end
	return nil
end

---------------------------------------------------------------- 조회(프로필이 없으면 닫힌 쪽: 용량 0, 못 담음, 가득)

function BagService.getCapacityKg(player)
	local data = getData(player)
	if data == nil then
		return 0
	end
	return capacityOf(player, data)
end

function BagService.getKg(player)
	local data = getData(player)
	if data == nil then
		return 0
	end
	return kgOfData(data)
end

-- 남은 용량(kg). 용량을 넘긴 상태(훅이 줄었을 때)는 0이다.
function BagService.getFreeKg(player)
	local data = getData(player)
	if data == nil then
		return 0
	end
	return math.max(0, capacityOf(player, data) - kgOfData(data))
end

function BagService.canFit(player, kg)
	if not finite(kg) or kg < 0 then
		return false
	end
	local data = getData(player)
	if data == nil then
		return false
	end
	return fits(capacityOf(player, data) - kgOfData(data), kg)
end

function BagService.isFull(player)
	local data = getData(player)
	if data == nil then
		return true
	end
	return isFullState(capacityOf(player, data) - kgOfData(data))
end

function BagService.peek(player)
	local out = {}
	local data = getData(player)
	local bag = if data ~= nil then bagOf(data) else nil
	if bag == nil then
		return out
	end
	for oreId, n in pairs(bag.Ore) do
		local count = cleanCount(n)
		if count > 0 then
			out[oreId] = count
		end
	end
	return out
end

function BagService.valueOf(player)
	local data = getData(player)
	local bag = if data ~= nil then bagOf(data) else nil
	if bag == nil then
		return 0
	end
	local total = BagService.valueOfCounts(bag.Ore, multiplierOf(player))
	return total
end

---------------------------------------------------------------- 쓰기

-- 전부 또는 아무것도: 다 들어가면 true, 아니면 아무것도 바꾸지 않고 false
function BagService.addOre(player, oreId, count)
	local ore = if type(oreId) == "string" then Config.ById.Ore[oreId] else nil
	if ore == nil or not isCount(count) then
		return false
	end
	local data = getData(player)
	local bag = if data ~= nil then bagOf(data) else nil
	if bag == nil then
		return false
	end
	local st = stateOf(player, data)
	local capacity = capacityOf(player, data) -- 훅은 TX 밖에서 부른다
	local added = false
	local kg, full = 0, false
	-- ===== TX BEGIN (yield 금지) =====
	local ores = bag.Ore
	if fits(capacity - kgOfData(data), count * ore.weight) then
		ores[oreId] = cleanCount(ores[oreId]) + count
		kg, full = settle(data, st, capacity)
		added = true
	end
	-- ===== TX END =====
	if not added then
		return false
	end
	present(player, st, data, kg, capacity, full)
	refreshMovement(player)
	return true
end

-- 가방을 모두 꺼낸다: { [oreId] = 개수 }. Bag.Ore는 비우고 속성을 갱신하고 걷기 속도를 다시 계산한다.
function BagService.takeAll(player)
	local data = getData(player)
	local bag = if data ~= nil then bagOf(data) else nil
	if bag == nil then
		return {}
	end
	local st = stateOf(player, data)
	local capacity = capacityOf(player, data) -- 훅은 TX 밖에서 부른다
	local taken = {}
	local kg, full = 0, false
	-- ===== TX BEGIN (yield 금지) =====
	local ores = bag.Ore
	for oreId, n in pairs(ores) do
		local count = cleanCount(n)
		if count > 0 then
			taken[oreId] = count
		end
	end
	table.clear(ores)
	kg, full = settle(data, st, capacity)
	-- ===== TX END =====
	present(player, st, data, kg, capacity, full)
	refreshMovement(player)
	return taken
end

-- 용량 보너스 훅: fn(player) -> 비율(0.25 = +25%). 1주 차 등록은 0개(QA 제외). 같은 이름을 다시 등록하면 바꾼다.
function BagService.registerCapacityBonus(name, fn)
	if type(name) ~= "string" or name == "" or type(fn) ~= "function" then
		return
	end
	for _, entry in ipairs(bonusHooks) do
		if entry.name == name then
			entry.fn = fn
			return
		end
	end
	bonusHooks[#bonusHooks + 1] = { name = name, fn = fn }
end

-- 속성·BagFull·걷기 속도를 지금 프로필과 훅으로 다시 맞춘다(구매·용량 훅 변경 뒤)
function BagService.refresh(player)
	local data = getData(player)
	if data == nil or bagOf(data) == nil then
		return
	end
	local st = stateOf(player, data)
	local capacity = capacityOf(player, data)
	local kg, full = settle(data, st, capacity)
	present(player, st, data, kg, capacity, full)
	refreshMovement(player)
end

---------------------------------------------------------------- 서비스 틀

function BagService.Init(registry)
	S = registry
end

function BagService.Start()
	if S == nil or S.DataService == nil then
		error("BagService: DataService missing")
	end
end

-- 속성 첫 값을 DataLoaded가 true가 되기 전에 낸다(계획 2.4 (2)). 첫 계산은 기준값만 정한다(Stats.BagFulls를 올리지 않는다).
-- MovementService는 아직 이 플레이어를 모를 수 있다(refresh는 오류 없이 기대 속도만 저장한다).
function BagService.OnPlayerReady(player, data)
	local st = { full = nil, shown = {} }
	states[player] = st
	local capacity = capacityOf(player, data)
	local kg = kgOfData(data)
	local full = isFullState(capacity - kg)
	st.full = full
	present(player, st, data, kg, capacity, full)
	refreshMovement(player)
end

function BagService.OnPlayerLeaving(player)
	states[player] = nil
end

return BagService
