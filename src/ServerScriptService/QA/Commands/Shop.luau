--!nonstrict
-- ServerScriptService.QA.Commands.Shop  [T13]  (Studio 전용 QA 명령, 계획 4.9 / 결정 W3-12·2.2의 11 / 정보보안 조건 T13-8)
-- 명령 둘과 state: setTier(kind, tier), triggerSell(times). QABootstrap이 폴더를 훑어 합친다.
--  * 이 모듈이 돌려주는 표에는 명령 함수와 state만 둔다(도우미는 local이다).
--  * 프로필을 바꾸는 명령은 Studio이고 DataService.getMode()가 Mock 또는 Dev일 때만 한다(Commands/Data.luau의 guard와 같다).
--  * setTier는 kind가 고정 표(Pickaxe, Bag)에 있고 tier가 1~목록 길이일 때만 한다. 단계 쓰기·Tool 교체·가방 용량·속성은
--    ShopService 안의 함수가 한다(속성을 쓰는 주체는 하나다).
--  * triggerSell은 SellService.sell과 같은 입구를 times번 부른다(쿨다운·재진입 가드를 우회하지 않는다). times는 20 이하.
--  * state는 cfg = { sellRange, prices }만 낸다. sellRange는 공개 값이다. prices = { pickaxe = { 단계 1부터 가격... }, bag = { ... } }
--    (문자열 키와 1부터 이어지는 배열만). pickaxeTier·bagTier는 Economy 명령 모듈의 state가 낸다.
--  * 서비스는 맨 위에서 require하지 않고 함수 안에서 늦게 읽는다.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent.Parent:FindFirstChild("Server")

local MAX_TIMES = 20

local Commands = {}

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

-- Studio이고 Mock·Dev일 때만 통과(nil). 아니면 거절 표
local function guard()
	if not RunService:IsStudio() then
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

local function isInteger(value)
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge and value % 1 == 0
end

-- setTier { kind = "Pickaxe" | "Bag", tier = 1..목록 길이 }
function Commands.setTier(player, args)
	local g = guard()
	if g then
		return g
	end
	args = if type(args) == "table" then args else {}
	if args.kind ~= "Pickaxe" and args.kind ~= "Bag" then
		return { ok = false, code = "BadArgs" }
	end
	if not isInteger(args.tier) then
		return { ok = false, code = "BadArgs" }
	end
	local shop = late("Services", "ShopService")
	if shop == nil or type(shop.qaSetTier) ~= "function" then
		return { ok = false, code = "Unavailable" }
	end
	local ok, code = shop.qaSetTier(player, args.kind, args.tier)
	return { ok = ok == true, code = if type(code) == "string" then code else "Error" }
end

-- triggerSell { times = 1..20 }. 결과 코드는 호출 순서대로 배열에 담는다.
function Commands.triggerSell(player, args)
	local g = guard()
	if g then
		return g
	end
	args = if type(args) == "table" then args else {}
	local times = if args.times == nil then 1 else args.times
	if not isInteger(times) or times < 1 or times > MAX_TIMES then
		return { ok = false, code = "BadArgs" }
	end
	local sell = late("Services", "SellService")
	if sell == nil or type(sell.sell) ~= "function" then
		return { ok = false, code = "Unavailable" }
	end
	local codes = {}
	for i = 1, times do
		local ok, code = pcall(sell.sell, player)
		codes[i] = if ok and type(code) == "string" then code else "Error"
	end
	return { ok = true, times = times, codes = codes }
end

-- 가격표(단계 1부터 이어지는 배열)
local function priceList(list)
	local out = {}
	if type(list) == "table" then
		for i, entry in ipairs(list) do
			out[i] = entry.priceCoins
		end
	end
	return out
end

-- state: cfg = { sellRange, prices }만 낸다(다른 칸은 다른 모듈 몫이다)
function Commands.state(player, args)
	local ok, Config = pcall(require, ReplicatedStorage.Shared.Config)
	if not ok then
		return {}
	end
	return {
		cfg = {
			sellRange = Config.Play.Sell.rangeStuds,
			prices = { pickaxe = priceList(Config.Pickaxes), bag = priceList(Config.Bags) },
		},
	}
end

return Commands
