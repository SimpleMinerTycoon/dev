--!nonstrict
-- ServerScriptService.Server.Services.StatsService  [T11]  Order 35
-- 근력(Str)·스피드(Spd) 경험치와 레벨(계획 4.4 '게임 서비스', 4.5, 기준서 SB-AC-14).
--   getStrLevel(player) / getSpdLevel(player) / getDamageMultiplier(player) / addXp(player, stat, amount, source) / onLevelChanged: Signal(player, stat, level)
-- 규칙(작업 T11 (가) 10, 결정 W3-21)
--  * 프로필에는 StatXp.Str·StatXp.Spd(경험치)만 쓴다. 레벨은 매번 Config.Formulas.levelFromTotalXp(StatXp)로 구한다(XP 0 = Lv 1. Lv 2 = 20XP).
--  * addXp: stat은 Str·Spd뿐이다. amount가 음수·NaN이거나 호출당 상한(MAX_XP_PER_CALL)을 넘거나 stat이 다르면 호출을 무시하고 로그 1줄을 남긴다(자르지 않는다).
--  * 레벨이 바뀌면 TX 블록이 끝난 뒤에 속성 StrLv·SpdLv를 쓰고, onLevelChanged를 내보내고, MovementService.refresh를 부른다(이 순서).
--  * getDamageMultiplier = Config.Formulas.strDamageMultiplier(근력 Lv) = 1 + 0.01 x Lv. 늘 유한하고 1 이상이다.
--  * 속성 StrLv·SpdLv는 값이 바뀔 때만 쓴다. OnPlayerReady에서 첫 값을 발행한다.
-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): StatsService._deps = { log = 로거 }.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent -- ServerScriptService.Server (점검용 사본에서는 그 사본의 루트)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local StatsService = {}
StatsService.Name = "StatsService"
StatsService.Order = 35
StatsService._deps = nil

-- addXp 호출당 상한(W3-21). 2주 차 기구 XP(초당 0.25 x 1.3^(Lv-1), 직접 훈련 3배)에서 다시 정한다.
local MAX_XP_PER_CALL = 100
local MAX_XP_TOTAL = 1e12 -- 프로필 StatXp 값의 상한(Sanitizer.LIMITS.MAX_XP와 같다)
local ATTR = { Str = Names.Attr.StrLv, Spd = Names.Attr.SpdLv }

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = setmetatable({}, { __mode = "k" }) -- [player] = { Str = 레벨, Spd = 레벨, shown = { [속성 이름] = 값 } }
local loaded = {}

-- Signal: :Connect(fn)이 :Disconnect()를 가진 표를 돌려준다. 핸들러마다 task.spawn(W3-04). 본보기는 Client.Core.UIState의 newSignal.
local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(fn)
		local entry = { fn = fn }
		local connection = { Connected = true }
		handlers[#handlers + 1] = entry
		function connection:Disconnect()
			if not connection.Connected then
				return
			end
			connection.Connected = false
			local index = table.find(handlers, entry)
			if index then
				table.remove(handlers, index)
			end
		end
		return connection
	end
	local function fire(...)
		for _, entry in ipairs(table.clone(handlers)) do
			task.spawn(entry.fn, ...)
		end
	end
	return signal, fire
end

local onLevelChanged, fireLevelChanged = newSignal()
StatsService.onLevelChanged = onLevelChanged

local function dep(key, loader)
	local d = StatsService._deps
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
StatsService._late = late

local function note(level, msg, fields)
	local logger = dep("log", function()
		local Log = late("Core", "Log")
		return if Log ~= nil then Log.get("Stats") else nil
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

-- 로그에 싣는 출처 이름: 서버가 정한 짧은 영문 이름만(아니면 '-')
local function sourceName(source)
	if type(source) == "string" and #source <= 24 and string.match(source, "^[%w_]+$") ~= nil then
		return source
	end
	return "-"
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

-- 프로필의 StatXp[stat]에서 레벨을 구한다(순수). 값이 깨져 있으면 XP 0으로 본다.
local function levelOf(data, stat)
	local root = data.StatXp
	local xp = if type(root) == "table" then root[stat] else nil
	if type(xp) ~= "number" or xp ~= xp or xp < 0 then
		xp = 0
	elseif xp > MAX_XP_TOTAL then
		xp = MAX_XP_TOTAL
	end
	local level = Config.Formulas.levelFromTotalXp(xp)
	if type(level) ~= "number" or level ~= level or level < 1 or level == math.huge then
		return 1
	end
	return math.floor(level)
end
StatsService._levelOf = levelOf

-- 속성은 값이 바뀔 때만 쓴다
local function show(player, st, stat, level)
	local attr = ATTR[stat]
	if st.shown[attr] ~= level then
		st.shown[attr] = level
		player:SetAttribute(attr, level)
	end
end

-- 레벨 변화는 MovementService.refresh로 걷기 속도에 반영한다(없으면 건너뛴다. 오류는 이 호출을 막지 않는다)
local function refreshMovement(player)
	local movement = S and S.MovementService
	if movement ~= nil and type(movement.refresh) == "function" then
		local ok, err = pcall(movement.refresh, player)
		if not ok then
			note("error", "movement refresh failed", { uid = uidOf(player), err = string.sub(tostring(err), 1, 120) })
		end
	end
end

function StatsService.getStrLevel(player)
	local data = getData(player)
	if data == nil then
		return 1
	end
	return levelOf(data, "Str")
end

function StatsService.getSpdLevel(player)
	local data = getData(player)
	if data == nil then
		return 1
	end
	return levelOf(data, "Spd")
end

function StatsService.getDamageMultiplier(player)
	local multiplier = Config.Formulas.strDamageMultiplier(StatsService.getStrLevel(player))
	if type(multiplier) ~= "number" or multiplier ~= multiplier or multiplier == math.huge then
		return 1
	end
	return math.max(1, multiplier)
end

function StatsService.addXp(player, stat, amount, source)
	local attr = ATTR[stat]
	if attr == nil then
		note("warn", "addXp ignored: unknown stat", { uid = uidOf(player), src = sourceName(source) })
		return
	end
	if type(amount) ~= "number" or amount ~= amount or amount < 0 or amount > MAX_XP_PER_CALL then
		note("warn", "addXp ignored: bad amount", { uid = uidOf(player), stat = stat, src = sourceName(source) })
		return
	end
	if amount == 0 then
		return
	end
	local data = getData(player)
	if data == nil then
		return
	end
	local st = states[player]
	if st == nil then -- OnPlayerReady 전: 기준 레벨을 지금 프로필에서 잡는다
		st = { Str = levelOf(data, "Str"), Spd = levelOf(data, "Spd"), shown = {} }
		states[player] = st
	end
	local written, changed, newLevel = false, false, nil
	-- ===== TX BEGIN (yield 금지) =====
	local root = data.StatXp
	if type(root) == "table" then
		local before = root[stat]
		if type(before) ~= "number" or before ~= before or before < 0 then
			before = 0
		end
		root[stat] = math.min(MAX_XP_TOTAL, before + amount)
		newLevel = levelOf(data, stat)
		written = true
		if newLevel ~= st[stat] then
			st[stat] = newLevel
			changed = true
		end
	end
	-- ===== TX END =====
	if not written or not changed then
		return
	end
	show(player, st, stat, newLevel)
	fireLevelChanged(player, stat, newLevel)
	refreshMovement(player)
end

---------------------------------------------------------------- 서비스 틀

function StatsService.Init(registry)
	S = registry
end

function StatsService.Start()
	if S == nil or S.DataService == nil then
		error("StatsService: DataService missing")
	end
end

-- 속성 첫 값을 DataLoaded가 true가 되기 전에 낸다(계획 2.4 (2)). MovementService는 아직 이 플레이어를 모를 수 있다(refresh는 오류 없이 기대 속도만 저장한다).
function StatsService.OnPlayerReady(player, data)
	local st = { Str = levelOf(data, "Str"), Spd = levelOf(data, "Spd"), shown = {} }
	states[player] = st
	show(player, st, "Str", st.Str)
	show(player, st, "Spd", st.Spd)
	refreshMovement(player)
end

function StatsService.OnPlayerLeaving(player)
	states[player] = nil
end

return StatsService
