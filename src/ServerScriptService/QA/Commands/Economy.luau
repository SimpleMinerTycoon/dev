--!nonstrict
-- ServerScriptService.QA.Commands.Economy  [T11]  (Studio 전용 QA 명령, 계획 4.9)
-- 명령 4개와 state: grantCoins(amount), fillBag(oreId?, fraction?), clearBag, setCapacity(kg).
-- 인자는 args 표의 칸으로 받는다: grantCoins { amount }, fillBag { oreId, fraction }, setCapacity { kg }(첫 칸 args[1]도 같은 뜻이다).
-- 규칙(작업 T11 (가) 11, 결정 W3-12, 조건 T11-2·T11-5·T11-12)
--  * 넷 다 Studio이고 DataService.getMode()가 Mock 또는 Dev일 때만 동작한다. 아니면 { ok = false, code = "Denied" }다(SB-QA-06).
--  * grantCoins는 EconomyService.add(..., "Debug")로만 코인을 넣는다. 넣은 뒤 TutorialService가 있으면 notify(player, "coins")를 부른다.
--  * fillBag: oreId는 Config 광석 id일 때만(기본 Stone), fraction은 0~1일 때만(기본 1) 받는다. 용량의 fraction까지 그 광석으로 채운다(BagService.addOre만 쓴다).
--  * setCapacity: BagService.registerCapacityBonus("QA", fn)으로만 용량을 바꾼다(BagService 내부 표를 직접 쓰지 않는다). fn은 비율을 돌려준다.
--    받은 값(0·음수·NaN·inf 포함)을 거르지 않고 그대로 이 경로에 넣어 BagService의 용량 정리(max(1, 유한한 수))를 거치게 한다(RT-100).
--    훅의 음수는 0으로 보므로 기본 용량보다 작은 용량은 만들 수 없다. 원래대로 돌리려면 그 가방 단계의 용량 값을 다시 넣는다.
--  * state(player, args)는 값을 속성이 아니라 프로필(DataService.getData)과 서비스 상태에서 읽는다. 내는 칸은 coins, bag = { kg, capacity, items },
--    pickaxeTier, bagTier, zoneMax뿐이다(W3-12. 다른 모듈의 칸을 쓰지 않는다). items는 { [광석 id] = 개수 }(문자열 키)다.
-- 이 모듈이 돌려주는 표에는 명령 함수와 state만 둔다(그 밖의 함수 키는 QABootstrap이 명령으로 등록한다). 도우미는 local이다.
-- 시험용 이음매(Edit 자체 점검만 쓴다): Commands._deps = { isStudio = false }는 비 Studio를 흉내 낸다(조이기만 한다).

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent.Parent:FindFirstChild("Server") -- ServerScriptService.Server (점검용 사본에서는 그 사본의 루트)
local Config = require(ReplicatedStorage.Shared.Config)

local Commands = {}
Commands._deps = nil

local DEFAULT_ORE = "Stone" -- fillBag의 기본 광석: 존 1의 가장 흔한 일반 광석(QA 편의 값)
local capacityKg = setmetatable({}, { __mode = "k" }) -- [player] = setCapacity로 받은 원시 값(검증하지 않는다)

-- 서비스는 함수 안에서 늦게 읽는다(맨 위에서 require하지 않는다)
local function late(folderName, moduleName)
	local folder = Server and Server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function denied(code)
	return { ok = false, code = code or "Denied" }
end

local function unavailable()
	return { ok = false, code = "Unavailable" }
end

local function isStudio()
	local d = Commands._deps
	if d ~= nil and d.isStudio == false then
		return false
	end
	return RunService:IsStudio()
end

-- Studio이고 Mock·Dev일 때만 통과(nil). 아니면 거절 표
local function guard()
	if not isStudio() then
		return denied("Denied")
	end
	local dataService = late("Services", "DataService")
	local mode = nil
	if dataService ~= nil and type(dataService.getMode) == "function" then
		local ok, result = pcall(dataService.getMode)
		if ok then
			mode = result
		end
	end
	if mode ~= "Mock" and mode ~= "Dev" then
		return denied("Denied")
	end
	return nil
end

local function argOf(args, name)
	if type(args) ~= "table" then
		return nil
	end
	local value = args[name]
	if value == nil and (name == "amount" or name == "kg") then
		value = args[1]
	end
	return value
end

local function dataOf(player)
	local dataService = late("Services", "DataService")
	if dataService == nil or type(dataService.getData) ~= "function" then
		return nil
	end
	local ok, data = pcall(dataService.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

-- 코인을 EconomyService로만 넣는다. 성공하면 목표 서비스에 'coins'를 알린다(건너뛰기 시험에서 코인을 준 뒤 바로 다시 평가되게).
function Commands.grantCoins(player, args)
	local g = guard()
	if g then
		return g
	end
	local economy = late("Services", "EconomyService")
	if economy == nil then
		return unavailable()
	end
	local result = economy.add(player, argOf(args, "amount"), "Debug")
	if result.ok then
		local tutorial = late("Services", "TutorialService")
		if tutorial ~= nil and type(tutorial.notify) == "function" then
			pcall(tutorial.notify, player, "coins")
		end
	end
	return { ok = result.ok, code = result.code, balance = result.balance }
end

-- 용량의 fraction까지 oreId로 채운다. 한 번에 addOre로 넣고, 부동소수 경계로 안 들어가면 하나씩 줄여 다시 해 본다(최대 4번).
function Commands.fillBag(player, args)
	local g = guard()
	if g then
		return g
	end
	local oreId = if type(args) == "table" and args.oreId ~= nil then args.oreId else DEFAULT_ORE
	local ore = if type(oreId) == "string" then Config.ById.Ore[oreId] else nil
	local fraction = if type(args) == "table" and args.fraction ~= nil then args.fraction else 1
	if ore == nil or type(fraction) ~= "number" or fraction ~= fraction or fraction < 0 or fraction > 1 then
		return { ok = false, code = "BadArgs" }
	end
	local bag = late("Services", "BagService")
	if bag == nil then
		return unavailable()
	end
	local target = bag.getCapacityKg(player) * fraction
	local count = math.floor((target - bag.getKg(player)) / ore.weight + 1e-9)
	local added = 0
	for _ = 1, 4 do
		if count < 1 then
			break
		end
		if bag.addOre(player, oreId, count) then
			added = count
			break
		end
		count -= 1
	end
	return { ok = true, added = added, kg = bag.getKg(player), capacity = bag.getCapacityKg(player), full = bag.isFull(player) }
end

function Commands.clearBag(player, args)
	local g = guard()
	if g then
		return g
	end
	local bag = late("Services", "BagService")
	if bag == nil then
		return unavailable()
	end
	local cleared = 0
	for _, count in pairs(bag.takeAll(player)) do
		cleared += count
	end
	return { ok = true, cleared = cleared, kg = bag.getKg(player) }
end

-- 용량 보너스 훅 함수: 받은 kg를 그 플레이어의 가방 단계 용량에 대한 비율(kg / 기본 용량 - 1)로 바꾼다. 거르지 않는다.
local function capacityHook(player)
	local kg = capacityKg[player]
	if kg == nil then
		return 0
	end
	local data = dataOf(player)
	local gear = if data ~= nil then data.Gear else nil
	local tier = if type(gear) == "table" then gear.BagTier else nil
	local base = Config.Bags[tier] or Config.Bags[1]
	return kg / base.capacityKg - 1
end

function Commands.setCapacity(player, args)
	local g = guard()
	if g then
		return g
	end
	local kg = argOf(args, "kg")
	if type(kg) ~= "number" then
		return { ok = false, code = "BadArgs" }
	end
	local bag = late("Services", "BagService")
	if bag == nil then
		return unavailable()
	end
	capacityKg[player] = kg
	bag.registerCapacityBonus("QA", capacityHook)
	bag.refresh(player)
	return { ok = true, capacity = bag.getCapacityKg(player) }
end

-- QABootstrap의 state 합성에 더하는 칸(W3-12): coins, bag = { kg, capacity, items }, pickaxeTier, bagTier, zoneMax. 프로필이 없으면 비운다.
function Commands.state(player, args)
	local data = dataOf(player)
	if data == nil then
		return {}
	end
	local gear = if type(data.Gear) == "table" then data.Gear else {}
	local zones = if type(data.Zones) == "table" then data.Zones else {}
	local items = {}
	local ores = if type(data.Bag) == "table" and type(data.Bag.Ore) == "table" then data.Bag.Ore else {}
	for oreId, count in pairs(ores) do
		items[tostring(oreId)] = count
	end
	local bagState = { items = items }
	local bag = late("Services", "BagService")
	if bag ~= nil then
		bagState.kg = bag.getKg(player)
		bagState.capacity = bag.getCapacityKg(player)
	end
	return {
		coins = data.Coins,
		bag = bagState,
		pickaxeTier = gear.PickaxeTier,
		bagTier = gear.BagTier,
		zoneMax = zones.MaxUnlocked,
	}
end

return Commands
