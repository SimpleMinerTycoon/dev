--!nonstrict
-- ServerScriptService.Server.Services.ShopService  [T13]  Order 80
-- 상점 구매(계획 4.4·4.10 구매 / 결정 W3-19·W3-72 / 정보보안 조건 T13-3·T13-6·T13-8).
--   ShopBuy(kind, tier)는 RemoteFunction이고 핸들러 전체가 양보하지 않는다. 처리 순서:
--   재진입 가드(Busy) → kind를 고정 표로만 찾는다(Pickaxe → Config.Pickaxes, Bag → Config.Bags)
--   → tier가 목록 길이를 넘으면 BadArgs + BUY_INVALID → 이미 가졌으면 Owned(신호 없음) → 다음 단계가 아니면 Order + BUY_ORDER
--   → 단계의 unlockZone이 프로필 Zones.MaxUnlocked나 Config.getMaxZone()보다 크면 Locked → 코인이 모자라면 NoCoins
--   → TX(EconomyService.spend가 ok일 때만 프로필 Gear.PickaxeTier 또는 Gear.BagTier를 올린다).
--   TX 뒤 순서: Tool 교체(곡괭이) → BagService.refresh → MovementService.refresh → 속성 PickaxeTier·BagTier
--               → TutorialService.notify('buy') → DataService.requestSave('Shop') → Log.beat('buy', 'pickaxe.<단계>' 또는 'bag.<단계>').
--   반환은 { ok, code, tier?, coins? }의 코드와 숫자뿐이다(오류 문구·서버 경로·가격표 없음). 현재 단계는 프로필에서 읽는다(속성이 아니다).
--   속성 PickaxeTier·BagTier는 이 서비스만 쓴다(OnPlayerReady에서 첫 값을 발행하고 값이 바뀔 때만 쓴다).
-- 훅은 양보하지 않는다.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent
local Log = require(Server.Core.Log)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local ShopService = {}
ShopService.Name = "ShopService"
ShopService.Order = 80

-- 시험용 이음매(Edit 자체 점검만 쓴다): remotes, enforcement, config, isStudio(false만 받는다: 비 Studio 모사). 다른 모듈은 부르지 않는다.
ShopService._deps = nil

local Code = Names.Code

local logger = Log.get("Shop")

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = {} -- player -> { buying, pub }
local cache = {}

local function dep(key, loader)
	local d = ShopService._deps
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
		st = { buying = false, pub = {} }
		states[player] = st
	end
	return st
end

-- 고정 표 ---------------------------------------------------------------------------------------
-- kind 문자열은 아래 두 표 가운데 하나를 고르는 데만 쓴다. 설정 표를 이름으로 찾지 않는다.

local PICKAXE = { name = "Pickaxe", beat = "pickaxe" }
local BAG = { name = "Bag", beat = "bag" }

local function specOf(kindName)
	if kindName == "Pickaxe" then
		return PICKAXE
	elseif kindName == "Bag" then
		return BAG
	end
	return nil
end

local function listOf(cfgTable, spec)
	if spec == PICKAXE then
		return cfgTable.Pickaxes
	end
	return cfgTable.Bags
end

local function tierOf(gear, spec)
	local value
	if spec == PICKAXE then
		value = gear.PickaxeTier
	else
		value = gear.BagTier
	end
	if not finiteNumber(value) or value < 1 then
		return 1
	end
	return value
end

local function setTierOf(gear, spec, value)
	if spec == PICKAXE then
		gear.PickaxeTier = value
	else
		gear.BagTier = value
	end
end

-- 구매 판정(순수 함수) -----------------------------------------------------------------------------

-- 재진입 가드와 프로필은 부르는 쪽이 이미 봤다. 입력은 서버 값(현재 단계, 코인, 해금 존)과 설정 표뿐이다.
-- 반환: 코드, 신호 이름(없으면 nil), 값(OK일 때만)
function ShopService._decide(cfgTable, kindName, wantTier, current, coins, maxUnlocked, maxZone)
	local spec = specOf(kindName)
	if spec == nil then
		return Code.BadArgs, "BUY_INVALID", nil
	end
	local list = listOf(cfgTable, spec)
	if type(list) ~= "table" or not finiteNumber(wantTier) or wantTier % 1 ~= 0 or wantTier < 1 or wantTier > #list then
		return Code.BadArgs, "BUY_INVALID", nil
	end
	if wantTier <= current then
		return Code.Owned, nil, nil
	end
	if wantTier ~= current + 1 then
		return Code.Order, "BUY_ORDER", nil
	end
	local entry = list[wantTier]
	if entry.unlockZone > maxUnlocked or entry.unlockZone > maxZone then
		return Code.Locked, nil, nil
	end
	if coins < entry.priceCoins then
		return Code.NoCoins, nil, nil
	end
	return Code.OK, nil, entry.priceCoins
end

-- 속성·후처리 --------------------------------------------------------------------------------------

-- 속성 PickaxeTier·BagTier를 프로필 값으로 맞춘다(값이 바뀔 때만 쓴다). 이 서비스만 쓴다.
local function publish(player, st, data)
	local gear = data.Gear
	if type(gear) ~= "table" then
		return
	end
	local pickaxe, bagTier = tierOf(gear, PICKAXE), tierOf(gear, BAG)
	if st.pub.pickaxe ~= pickaxe then
		player:SetAttribute(Names.Attr.PickaxeTier, pickaxe)
		st.pub.pickaxe = pickaxe
	end
	if st.pub.bag ~= bagTier then
		player:SetAttribute(Names.Attr.BagTier, bagTier)
		st.pub.bag = bagTier
	end
end

-- TX 뒤 단계 하나. 실패해도 구매는 이미 끝났으므로 오류만 남기고 다음 단계로 간다.
local function step(label, fn)
	local ok = pcall(fn)
	if not ok then
		logger:error("buy step failed " .. label)
	end
end

-- 단계가 바뀐 뒤 맞출 것: Tool 교체(곡괭이) → 가방 용량 → 이동 속도 → 속성
local function applyChange(player, st, data, spec)
	if spec == PICKAXE then
		step("tool", function()
			svc("ToolService").rebuildPickaxe(player)
		end)
	end
	step("bag", function()
		svc("BagService").refresh(player)
	end)
	step("move", function()
		svc("MovementService").refresh(player)
	end)
	publish(player, st, data)
end

local function signal(player, name, detail)
	local enforcement = mod("enforcement", "Security", "Enforcement")
	if enforcement ~= nil then
		pcall(enforcement.signal, player, name, detail)
	end
end

-- 구매 본체 -----------------------------------------------------------------------------------------

-- 재진입 가드를 이미 통과한 뒤의 처리. 반환은 { ok, code, tier?, coins? }
local function process(player, st, kindName, wantTier)
	local data = dataOf(player)
	local gear = data and data.Gear
	local economy = svc("EconomyService")
	if type(gear) ~= "table" or economy == nil then
		return { ok = false, code = Code.Busy } -- 프로필이 없으면(종료 중 포함) 아무것도 바꾸지 않고 신호도 없다(공통-5)
	end
	local spec = specOf(kindName)
	local current = if spec ~= nil then tierOf(gear, spec) else 1
	local coins = economy.getCoins(player)
	local zones = data.Zones
	local maxUnlocked = if type(zones) == "table" and finiteNumber(zones.MaxUnlocked) then zones.MaxUnlocked else 1
	local config = cfg()
	local code, sig, price = ShopService._decide(config, kindName, wantTier, current, if finiteNumber(coins) then coins else 0, maxUnlocked, config.getMaxZone())
	if code ~= Code.OK then
		if sig == "BUY_INVALID" then
			signal(player, sig, "range")
		elseif sig == "BUY_ORDER" then
			signal(player, sig, "cur=" .. tostring(current))
		end
		return { ok = false, code = code }
	end

	local newTier = current + 1 -- 서버가 계산한 값(요청한 단계와 같다)
	local committed = false
	local failCode = nil
	-- ===== TX BEGIN (yield 금지) =====
	local spent = economy.spend(player, price, "Shop")
	if type(spent) == "table" and spent.ok == true then
		setTierOf(gear, spec, newTier)
		committed = true
	elseif type(spent) == "table" then
		failCode = spent.code
	end
	-- ===== TX END =====

	if not committed then
		if failCode == Code.NoCoins then
			return { ok = false, code = Code.NoCoins }
		end
		logger:error("buy spend failed", { uid = player.UserId, code = if type(failCode) == "string" then failCode else "none" })
		return { ok = false, code = Code.Busy }
	end

	applyChange(player, st, data, spec)
	local tutorial = svc("TutorialService")
	if tutorial ~= nil and type(tutorial.notify) == "function" then
		step("tutorial", function()
			tutorial.notify(player, "buy")
		end)
	end
	step("save", function()
		svc("DataService").requestSave(player, "Shop")
	end)
	step("beat", function()
		Log.beat(player, "buy", spec.beat .. "." .. tostring(newTier))
	end)

	local remaining = if type(spent.balance) == "number" and finiteNumber(spent.balance) then spent.balance else economy.getCoins(player)
	return { ok = true, code = Code.OK, tier = newTier, coins = remaining }
end

-- ShopBuy 리모트 입구. 핸들러 전체가 양보하지 않는다.
function ShopService.buy(player, kind, tier)
	local st = stateOf(player)
	if st.buying then
		return { ok = false, code = Code.Busy }
	end
	st.buying = true
	local ok, result = pcall(process, player, st, kind, tier)
	st.buying = false -- 오류가 나도 가드가 남지 않는다
	if not ok then
		error(result, 0) -- RemoteGuard가 HANDLER_ERROR로 센다
	end
	return result
end

-- Studio 전용 QA 입구(QA.Commands.Shop.setTier만 부른다). 비 Studio를 모사해 시험할 수 있게 값을 인자로 받는 순수 판정을 따로 둔다.
function ShopService._studioGate(isStudio)
	return isStudio == true
end

-- 프로필 단계를 정하고 Tool·용량·속도·속성까지 맞춘다. 속성을 쓰는 주체는 이 서비스 하나다. 반환: ok, 코드
function ShopService.qaSetTier(player, kindName, wantTier)
	-- 실제 엔진 값이 먼저다. 시험용 이음매(_deps.isStudio)는 false로 조이는 데만 쓰고 true로는 열지 못한다.
	local isStudio = RunService:IsStudio()
	local d = ShopService._deps
	if d ~= nil and d.isStudio == false then
		isStudio = false
	end
	if not ShopService._studioGate(isStudio) then
		return false, "Denied"
	end
	local spec = specOf(kindName)
	local list = if spec ~= nil then listOf(cfg(), spec) else nil
	if type(list) ~= "table" or not finiteNumber(wantTier) or wantTier % 1 ~= 0 or wantTier < 1 or wantTier > #list then
		return false, Code.BadArgs
	end
	local data = dataOf(player)
	if data == nil or type(data.Gear) ~= "table" then
		return false, Code.NotLoaded
	end
	setTierOf(data.Gear, spec, wantTier)
	applyChange(player, stateOf(player), data, spec)
	return true, Code.OK
end

-- 서비스 틀 -----------------------------------------------------------------------------------------

function ShopService.Init(registry)
	S = registry
end

function ShopService.Start()
	for _, name in ipairs({ "DataService", "EconomyService", "BagService", "MovementService", "ToolService" }) do
		if svc(name) == nil then
			error("ShopService: " .. name .. "가 필요하다")
		end
	end
	local remotes = mod("remotes", "Net", "Remotes")
	if remotes == nil then
		error("ShopService: Net.Remotes가 필요하다")
	end
	remotes.on(Names.Remote.ShopBuy, function(player, kind, tier)
		return ShopService.buy(player, kind, tier)
	end)
end

function ShopService.OnPlayerReady(player, data)
	states[player] = nil
	local st = stateOf(player)
	if type(data) == "table" then
		publish(player, st, data) -- 첫 값은 DataLoaded가 true가 되기 전에 낸다
	end
end

function ShopService.OnPlayerLeaving(player)
	states[player] = nil
end

return ShopService
