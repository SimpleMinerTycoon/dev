--!nonstrict
-- ServerScriptService.Server.Services.SettingsService  [T14]  Order 55
-- 설정 7개(Config.Play.Settings)를 서버가 소유한다(계획 4.1·4.3·4.4, 정보보안 조건 T14-4, 웨이브 3 결정 W3-45·W3-67).
--   SettingsSet 리모트의 핸들러다(검증기는 RemoteGuard: 키 허용 목록 + 정수 0~9). set(player, key, value)는 부른 경로와 무관하게
--   키와 범위를 다시 검사한다: 키가 스키마에 없거나 값이 그 키의 [min, max] 정수가 아니면 쓰지 않고 REMOTE_BADARGS 신호만 낸다(클램프 없음).
--   통과하면 프로필 Settings[키]와 속성 Setting_<키>를 같이 쓰고 DataService.requestSave(player, "Settings")를 부른다.
--   속성 이름에 이어 붙이는 키는 스키마를 돌며 찾은 서버 상수뿐이다(클라이언트가 보낸 문자열을 이어 붙이지 않는다).
--   접속 때 OnPlayerReady에서 프로필 값으로 7개 속성을 모두 발행한다(DataLoaded가 true가 되기 전). 속성은 값이 바뀔 때만 쓴다.
--   설정 값은 경제·이동·채광 판정에 읽지 않는다. 프로필은 사건이 난 자리(set)에서 바로 쓰고 OnPlayerLeaving·OnShutdown에서 쓰지 않는다.
--   훅·핸들러는 양보하지 않는다. 이 모듈은 시계를 쓰지 않는다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SettingsService = {}
SettingsService.Name = "SettingsService"
SettingsService.Order = 55

-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): names, config, enforcement, remotes
SettingsService._deps = nil

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = setmetatable({}, { __mode = "k" }) -- player -> { published = { [속성 이름] = 마지막으로 쓴 값 } }

local function dep(depName, loader)
	local d = SettingsService._deps
	if d and d[depName] ~= nil then
		return d[depName]
	end
	return loader()
end

-- 같은 서버의 서비스가 아닌 모듈(늦은 require). 없거나 불러오기에 실패하면 nil. 사본 폴더에서 불러와도 오류가 나지 않는다.
local function late(folderName, moduleName)
	local server = script.Parent.Parent
	local folder = server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function names()
	return dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
end

local function config()
	return dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
end

local function enforcementModule()
	return dep("enforcement", function()
		return late("Security", "Enforcement")
	end)
end

local function remotesModule()
	return dep("remotes", function()
		return late("Net", "Remotes")
	end)
end

-- 활성 프로필 데이터. 없거나 종료 중이면 nil이고, 호출한 쪽은 아무것도 바꾸지 않고 오류·신호 없이 끝낸다.
local function dataOf(player)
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

-- 값이 그 키의 [min, max] 안의 정수인가(유한하지 않은 값·소수·숫자가 아닌 값은 모두 거짓)
local function isInRange(value, rule)
	return type(value) == "number" and value == math.floor(value) and value >= rule.min and value <= rule.max
end

-- 값이 바뀔 때만 쓴다(마지막으로 쓴 값을 st.published에 둔다)
local function publish(player, st, attributeName, value)
	if st.published[attributeName] ~= value then
		st.published[attributeName] = value
		player:SetAttribute(attributeName, value)
	end
end

-- 범위 밖 값과 모르는 키: 쓰지 않고 신호만 낸다. d는 고정 이름이고 어떤 값도 싣지 않는다.
local function rejectBadArgs(player)
	local enforcement = enforcementModule()
	if enforcement ~= nil then
		pcall(enforcement.signal, player, "REMOTE_BADARGS", "SettingsSet")
	end
end

local function requestSave(player)
	local dataService = S and S.DataService
	if dataService ~= nil then
		pcall(dataService.requestSave, player, "Settings")
	end
end

-- 서비스 틀 ----------------------------------------------------------------------------------

function SettingsService.Init(registry)
	S = registry
end

-- SettingsSet 핸들러를 Remotes.on으로 단 한 번 붙인다(이름당 하나. 두 번 붙이면 Remotes가 오류를 낸다)
local function register(remotes)
	remotes.on(names().Remote.SettingsSet, function(player, key, value)
		SettingsService.set(player, key, value)
	end)
end

function SettingsService.Start()
	local remotes = remotesModule()
	if remotes == nil or type(remotes.on) ~= "function" then
		error("SettingsService: Remotes.on을 찾지 못했다")
	end
	register(remotes)
end

function SettingsService.OnPlayerReady(player, data)
	local st = { published = {} }
	states[player] = st
	local schema = config().Play.Settings.keys
	local list = {}
	for schemaKey in pairs(schema) do
		list[#list + 1] = schemaKey
	end
	table.sort(list)
	local prefix = names().Attr.SettingPrefix
	local stored = if type(data) == "table" and type(data.Settings) == "table" then data.Settings else nil
	for _, schemaKey in ipairs(list) do
		local rule = schema[schemaKey]
		local value = if stored ~= nil then stored[schemaKey] else nil
		if not isInRange(value, rule) then
			value = rule.default
		end
		publish(player, st, prefix .. schemaKey, value)
	end
end

function SettingsService.OnPlayerLeaving(player)
	states[player] = nil
end

-- 공개 함수 ----------------------------------------------------------------------------------

-- 설정 하나를 바꾼다. 돌려주는 값: 쓰기까지 갔으면 true, 아니면 false(프로필이 없을 때와 거절 모두).
function SettingsService.set(player, key, value)
	local data = dataOf(player)
	if data == nil then
		return false
	end
	-- 키는 스키마(서버 상수)를 돌며 같은 글자인 것을 찾는다. 찾은 서버 상수만 쓰고 받은 문자열은 이어 붙이지 않는다.
	local schema = config().Play.Settings.keys
	local matched = nil
	local rule = nil
	if type(key) == "string" then
		for schemaKey, schemaRule in pairs(schema) do
			if schemaKey == key then
				matched = schemaKey
				rule = schemaRule
				break
			end
		end
	end
	local valid = matched ~= nil and isInRange(value, rule)
	-- ===== TX BEGIN (yield 금지) =====
	if valid then
		if type(data.Settings) ~= "table" then
			data.Settings = {}
		end
		data.Settings[matched] = value
	end
	-- ===== TX END =====
	if not valid then
		rejectBadArgs(player)
		return false
	end
	local st = states[player]
	if st ~= nil then
		publish(player, st, names().Attr.SettingPrefix .. matched, value)
	end
	requestSave(player)
	return true
end

-- 시험용 이음매(Edit 자체 점검만 쓴다): Start 없이 핸들러 등록을 확인한다
SettingsService._register = register

return SettingsService
