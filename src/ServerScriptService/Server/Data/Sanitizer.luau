--!nonstrict
-- ServerScriptService.Server.Data.Sanitizer  [T03]
-- 프로필 새니타이저(계획 4.5 규칙, 4.4 Data.Sanitizer, 보안 기준 SB-DT-04·05).
-- 로드 직후 Reconcile 다음에 DataService가 부른다. 이상한 값은 고치되 지우지 않는 것을 우선한다:
--  * 코인·수량: 유한·정수·범위. 단계: 1..#Config.Pickaxes/Bags, MaxUnlocked: 1..#Config.Zones.
--  * 알 수 없는 광석 id: Quarantine.Bag[id] = tostring(개수)로 보관한다(삭제 금지). Stats.OreCounts의 모르는 id는 Quarantine.OreCounts로.
--  * Quarantine: 항목 50개 · 키와 값 문자열 64자 이하. 넘치면 버리고 'Quarantine.cap' 항목을 남긴다(PR-13).
--  * Settings: 스키마 키만(Config.Play.Settings.keys), 값은 범위 안의 정수, 키 수 상한 maxKeys(24).
--  * Explore.Found: 상자 id 4개만. Codex.Places: Mid · Deep · Spire만. Tutorial.Rewarded: 알려진 단계 id(두 목표 표의 합집합)만.
--  * Tutorial.RewardedCoins: 0..Config.Tutorial.rewardCoins(100) 정수.
--  * Security: Flags 20 · Kicks 10 · Sessions 10(오래된 것부터 버림, Sessions 항목은 숫자 필드만). Purchases.Receipts 200.
--  * 마지막에 전체 표를 한 번 더 훑어 NaN·inf, 지원하지 않는 값(함수·Instance 등), 256바이트 넘는 문자열, 1000개 넘는 항목,
--    섞인 표·구멍 난 배열, 깊이 8 넘는 중첩을 정리한다(어떤 칸에 5MB 문자열이 들어와도 저장이 깨지지 않게, RT-101).
--
-- run(data, cfg?, limits?): (changed: boolean, items: {string})
--   data   프로필 데이터(제자리에서 고친다). 한 번 더 부르면 바뀌는 것이 없다(멱등).
--   cfg    선택(4장 끝 선택 인자, Edit 자체 점검만 쓴다): 가짜 Config 주입. 없으면 ReplicatedStorage.Shared.Config를 쓴다.
--          Config를 읽을 수 없으면 오류를 던진다(검증 없이 통과시키지 않는다. DataService는 로드 실패로 보고 킥한다).
--   limits 선택(시험용): { maxCoins = number }. 없으면 Server.Tables.Play.Economy.maxCoins(없으면 9e15).
--   반환   바뀌었으면 true + 바뀐 곳의 짧은 고정 이름 목록(최대 32개, DATA_SANITIZED 시스템 신호의 단서). 값 자체는 싣지 않는다.
--
-- sizeOf(value): 프로필 크기 추정(문자열 길이 + 숫자 8바이트 + 키 길이의 재귀 합, 외부 호출 없이 직접 센다). 1MB(SIZE_ALERT_BYTES)가 경보 임계다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ProfileTemplate = require(script.Parent.ProfileTemplate)

local Sanitizer = {}

local LIMITS = table.freeze({
	FALLBACK_MAX_COINS = 9e15, -- Server.Tables.Play.Economy.maxCoins와 같은 값(그 표를 읽지 못할 때만 쓴다)
	GENERIC_MAX_NUMBER = 9e15,
	MAX_COUNTER = 1e12, -- Stats.*
	MAX_ORE_COUNT = 1e6, -- 가방의 광석 한 종류 개수
	MAX_XP = 1e12,
	MAX_SCORE = 1e6,
	QUARANTINE_KEYS = 50,
	QUARANTINE_STR = 64,
	SECURITY_FLAGS = 20,
	SECURITY_KICKS = 10,
	SECURITY_SESSIONS = 10,
	SESSION_FIELDS = 16,
	RECEIPTS = 200,
	FLAGS_MAP = 50,
	SETTINGS_KEYS = 24, -- Config.Play.Settings.maxKeys가 없을 때
	STRING_MAX = 256,
	KEY_MAX = 64,
	ENTRIES_MAX = 1000,
	DEPTH_MAX = 8,
	ITEMS_MAX = 32,
})
Sanitizer.LIMITS = LIMITS
Sanitizer.SIZE_ALERT_BYTES = 1024 * 1024

-- 계획 4.2 Cache 태그의 CacheId 4개, 계획 4.5 Codex.Places 키 3개(고정 목록)
local CACHE_IDS = table.freeze({ OakBack = true, NorthEastLedge = true, MidWestShoulder = true, SpireBack = true })
local PLACE_IDS = table.freeze({ Mid = true, Deep = true, Spire = true })
local STAT_COUNTERS = table.freeze({ "TotalOres", "SalesCount", "OneHits", "BagFulls", "Deaths", "Swings", "NodesBroken" })

---------------------------------------------------------------- 도우미

local function isFinite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function trimStr(s, n)
	if #s <= n then
		return s
	end
	local r = string.sub(s, 1, n)
	local guard = 0
	while #r > 0 and utf8.len(r) == nil and guard < 4 do -- 글자 중간에서 잘렸으면 앞으로 물린다(저장이 깨지지 않게)
		r = string.sub(r, 1, #r - 1)
		guard += 1
	end
	return r
end

local function deepCopy(v, depth)
	if type(v) ~= "table" then
		return v
	end
	depth = depth or 0
	if depth > 32 then
		error("Sanitizer: table nested too deep")
	end
	local c = {}
	for k, x in pairs(v) do
		c[k] = deepCopy(x, depth + 1)
	end
	return c
end

local function sortedKeys(t)
	local ks = {}
	for k in pairs(t) do
		ks[#ks + 1] = k
	end
	table.sort(ks, function(a, b)
		local ta, tb = type(a), type(b)
		if ta ~= tb then
			return ta < tb
		end
		if ta == "number" or ta == "string" then
			return a < b
		end
		return tostring(a) < tostring(b)
	end)
	return ks
end

local function mark(ctx, tag)
	ctx.changed = true
	if not ctx.seen[tag] then
		ctx.seen[tag] = true
		if #ctx.items < LIMITS.ITEMS_MAX then
			ctx.items[#ctx.items + 1] = tag
		end
	end
end

-- parent[key]가 표가 아니면 템플릿 기본값의 복사본으로 바꾼다
local function group(ctx, parent, key, tmplNode, path)
	local v = parent[key]
	if type(v) ~= "table" then
		parent[key] = deepCopy(tmplNode)
		mark(ctx, path)
		return parent[key]
	end
	return v
end

local function fixNum(ctx, parent, key, path, lo, hi, default, integer)
	local v = parent[key]
	local nv
	if not isFinite(v) then
		nv = default
	else
		nv = v
		if integer then
			nv = math.floor(nv)
		end
		if nv < lo then
			nv = lo
		elseif nv > hi then
			nv = hi
		end
	end
	if nv ~= v then
		parent[key] = nv
		mark(ctx, path)
	end
end

local function fixBool(ctx, parent, key, path, default)
	if type(parent[key]) ~= "boolean" then
		parent[key] = default
		mark(ctx, path)
	end
end

local function fixStr(ctx, parent, key, path, maxLen, pattern, default)
	local v = parent[key]
	local nv = v
	if type(v) ~= "string" then
		nv = default
	else
		if #v > maxLen then
			nv = trimStr(v, maxLen)
		end
		if pattern ~= nil and string.find(nv, pattern) == nil then
			nv = default
		end
	end
	if nv ~= v then
		parent[key] = nv
		mark(ctx, path)
	end
end

-- 연속 배열(1..n)로 정리한다: 숫자 키가 아닌 항목은 버리고 구멍은 앞으로 당긴다
local function normalizeArray(ctx, tbl, tag)
	local ints, dirty = {}, false
	for k in pairs(tbl) do
		if type(k) == "number" and k == math.floor(k) and k >= 1 then
			ints[#ints + 1] = k
		else
			dirty = true
		end
	end
	table.sort(ints)
	if not dirty then
		for i, k in ipairs(ints) do
			if k ~= i then
				dirty = true
				break
			end
		end
	end
	if not dirty then
		return
	end
	local vals = {}
	for i, k in ipairs(ints) do
		vals[i] = tbl[k]
	end
	for k in pairs(tbl) do
		tbl[k] = nil
	end
	for i, v in ipairs(vals) do
		tbl[i] = v
	end
	mark(ctx, tag)
end

local function filterArray(ctx, arr, valid, tag)
	local n = #arr
	local out, dropped = {}, false
	for i = 1, n do
		local e = arr[i]
		if valid(e) then
			out[#out + 1] = e
		else
			dropped = true
		end
	end
	if dropped then
		for i = 1, n do
			arr[i] = nil
		end
		for i, e in ipairs(out) do
			arr[i] = e
		end
		mark(ctx, tag)
	end
end

-- 뒤(최근)에 쌓는 배열: 오래된 앞쪽을 버려 마지막 max개만 남긴다
local function trimTail(ctx, arr, max, tag)
	local n = #arr
	if n <= max then
		return
	end
	local keep = {}
	for i = n - max + 1, n do
		keep[#keep + 1] = arr[i]
	end
	for i = 1, n do
		arr[i] = nil
	end
	for i, v in ipairs(keep) do
		arr[i] = v
	end
	mark(ctx, tag)
end

-- 숫자 필드만 남긴 기록으로 만든다. 남은 필드가 없으면 false
local function cleanNumericRecord(ctx, rec, maxFields, tag)
	if type(rec) ~= "table" then
		return false
	end
	local keys = {}
	for k in pairs(rec) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local kept = 0
	for _, k in ipairs(keys) do
		local v = rec[k]
		if type(k) == "string" and #k >= 1 and #k <= 24 and isFinite(v) and kept < maxFields then
			kept += 1
		else
			rec[k] = nil
			mark(ctx, tag)
		end
	end
	return kept > 0
end

---------------------------------------------------------------- Config 읽기

local function loadConfig()
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local inst = shared and shared:FindFirstChild("Config")
	if inst == nil or not inst:IsA("ModuleScript") then
		error("Sanitizer: ReplicatedStorage.Shared.Config is missing")
	end
	return require(inst)
end

local function lookupMaxCoins()
	local tables = script.Parent.Parent:FindFirstChild("Tables")
	local play = tables and tables:FindFirstChild("Play")
	if play ~= nil and play:IsA("ModuleScript") then
		local ok, res = pcall(require, play)
		if ok and type(res) == "table" and type(res.Economy) == "table" then
			local m = res.Economy.maxCoins
			if isFinite(m) and m > 0 then
				return m
			end
		end
	end
	return LIMITS.FALLBACK_MAX_COINS
end

local function idSet(list, label)
	if type(list) ~= "table" then
		error("Sanitizer: Config." .. label .. " is missing")
	end
	local set, count = {}, 0
	for _, item in ipairs(list) do
		if type(item) == "table" and type(item.id) == "string" then
			set[item.id] = true
			count += 1
		end
	end
	if count == 0 then
		error("Sanitizer: Config." .. label .. " is empty")
	end
	return set
end

local function listCount(list, label)
	if type(list) ~= "table" or #list < 1 then
		error("Sanitizer: Config." .. label .. " is missing")
	end
	return #list
end

-- 두 목표 표(기본 9단계 + 활성 표, Z1이 켜져 있으면 사다리 14단계)의 단계 id 합집합
local function stepIdSet(cfg)
	local set, count = {}, 0
	local function add(steps)
		if type(steps) ~= "table" then
			return
		end
		for _, s in ipairs(steps) do
			if type(s) == "table" and type(s.id) == "string" and not set[s.id] then
				set[s.id] = true
				count += 1
			end
		end
	end
	if type(cfg.Play) == "table" then
		add(cfg.Play.Objectives)
	end
	if type(cfg.Package) == "table" and type(cfg.Package.ObjectiveLadder) == "table" then
		add(cfg.Package.ObjectiveLadder.steps)
	end
	if type(cfg.getObjectives) == "function" then
		local ok, steps = pcall(cfg.getObjectives)
		if ok then
			add(steps)
		end
	end
	if count == 0 then
		error("Sanitizer: Config has no objective step ids")
	end
	return set
end

---------------------------------------------------------------- 격리 보관

local function quarantineAdd(ctx, section, key, value)
	if ctx.qCount >= LIMITS.QUARANTINE_KEYS then
		mark(ctx, "Quarantine.cap") -- 넘치면 버리고 신호만 남긴다
		return
	end
	local q = ctx.data.Quarantine
	local sec = q[section]
	if type(sec) ~= "table" then
		sec = {}
		q[section] = sec
	end
	local k = trimStr(tostring(key), LIMITS.QUARANTINE_STR)
	if sec[k] == nil then
		ctx.qCount += 1
	end
	sec[k] = trimStr(tostring(value), LIMITS.QUARANTINE_STR)
end

-- 이미 저장된 Quarantine도 상한을 지키게 하고, 남은 개수를 센다
local function sanitizeQuarantine(ctx, data)
	local q = group(ctx, data, "Quarantine", {}, "Quarantine")
	local count = 0
	local maxKeys, maxStr = LIMITS.QUARANTINE_KEYS, LIMITS.QUARANTINE_STR
	for _, name in ipairs(sortedKeys(q)) do
		local v = q[name]
		if type(name) ~= "string" or #name > maxStr then
			q[name] = nil
			mark(ctx, "Quarantine.shape")
		elseif type(v) == "string" then
			if count >= maxKeys then
				q[name] = nil
				mark(ctx, "Quarantine.cap")
			else
				count += 1
				if #v > maxStr then
					q[name] = trimStr(v, maxStr)
					mark(ctx, "Quarantine.long")
				end
			end
		elseif type(v) == "table" then
			for _, k2 in ipairs(sortedKeys(v)) do
				local v2 = v[k2]
				if type(k2) ~= "string" or #k2 > maxStr or type(v2) ~= "string" then
					v[k2] = nil
					mark(ctx, "Quarantine.shape")
				elseif count >= maxKeys then
					v[k2] = nil
					mark(ctx, "Quarantine.cap")
				else
					count += 1
					if #v2 > maxStr then
						v[k2] = trimStr(v2, maxStr)
						mark(ctx, "Quarantine.long")
					end
				end
			end
		else
			q[name] = nil
			mark(ctx, "Quarantine.shape")
		end
	end
	ctx.qCount = count
end

---------------------------------------------------------------- 템플릿 기준 일반 정리(모양·형·기본값)

local function genericPass(ctx, data, tmpl, path)
	for _, k in ipairs(sortedKeys(tmpl)) do
		local tv = tmpl[k]
		local p = if path == "" then k else (path .. "." .. k)
		local tt = type(tv)
		if tt == "table" then
			local sub = group(ctx, data, k, tv, p)
			if next(tv) ~= nil then -- 구조가 있는 그룹만 안으로 내려간다(빈 표는 자유 컨테이너)
				genericPass(ctx, sub, tv, p)
			end
		elseif tt == "number" then
			fixNum(ctx, data, k, p, 0, LIMITS.GENERIC_MAX_NUMBER, tv, false)
		elseif tt == "boolean" then
			fixBool(ctx, data, k, p, tv)
		elseif tt == "string" then
			fixStr(ctx, data, k, p, LIMITS.STRING_MAX, nil, tv)
		end
	end
end

---------------------------------------------------------------- 그룹별 규칙

local function sanitizeScalars(ctx, data, tmpl)
	fixNum(ctx, data, "SchemaVersion", "SchemaVersion", 1, 1e6, ProfileTemplate.SCHEMA_VERSION, true)
	fixNum(ctx, data, "Coins", "Coins", 0, ctx.maxCoins, 0, true)
	fixNum(ctx, data, "LifetimeCoins", "LifetimeCoins", 0, ctx.maxCoins, 0, true)
	fixNum(ctx, data, "HouseLevel", "HouseLevel", 1, ctx.houseMax, 1, true)

	local gear = group(ctx, data, "Gear", tmpl.Gear, "Gear")
	fixNum(ctx, gear, "PickaxeTier", "Gear.PickaxeTier", 1, ctx.pickaxeCount, 1, true)
	fixNum(ctx, gear, "BagTier", "Gear.BagTier", 1, ctx.bagCount, 1, true)
	fixStr(ctx, gear, "PickaxeSkinId", "Gear.PickaxeSkinId", 48, nil, "")
	fixNum(ctx, gear, "PickaxeEnhance", "Gear.PickaxeEnhance", 0, 1000, 0, true)

	local zones = group(ctx, data, "Zones", tmpl.Zones, "Zones")
	fixNum(ctx, zones, "MaxUnlocked", "Zones.MaxUnlocked", 1, ctx.zoneCount, 1, true)
	fixNum(ctx, zones, "TeaserPeak", "Zones.TeaserPeak", 0, ctx.maxCoins, 0, true)

	local machines = group(ctx, data, "Machines", tmpl.Machines, "Machines")
	fixNum(ctx, machines, "BenchPress", "Machines.BenchPress", 1, 1000, 1, true)
	fixNum(ctx, machines, "Treadmill", "Machines.Treadmill", 1, 1000, 1, true)

	local xp = group(ctx, data, "StatXp", tmpl.StatXp, "StatXp")
	fixNum(ctx, xp, "Str", "StatXp.Str", 0, LIMITS.MAX_XP, 0, false)
	fixNum(ctx, xp, "Spd", "StatXp.Spd", 0, LIMITS.MAX_XP, 0, false)

	local session = group(ctx, data, "Session", tmpl.Session, "Session")
	for _, k in ipairs({ "FirstLogin", "LastLogin", "PlaySeconds", "LoginCount" }) do
		fixNum(ctx, session, k, "Session." .. k, 0, LIMITS.MAX_COUNTER, 0, false)
	end
end

local function sanitizeBag(ctx, data, tmpl)
	local bag = group(ctx, data, "Bag", tmpl.Bag, "Bag")
	local ore = group(ctx, bag, "Ore", {}, "Bag.Ore")
	for _, id in ipairs(sortedKeys(ore)) do
		local v = ore[id]
		if type(id) ~= "string" or ctx.oreIds[id] ~= true then
			ore[id] = nil
			quarantineAdd(ctx, "Bag", id, v) -- 알 수 없는 광석 id: 삭제하지 않고 보관한다
			mark(ctx, "Bag.Ore.unknown")
		elseif not isFinite(v) or v < 0 then
			ore[id] = nil
			quarantineAdd(ctx, "Bag", id, v)
			mark(ctx, "Bag.Ore.invalid")
		else
			local n = math.floor(v)
			if n > LIMITS.MAX_ORE_COUNT then
				n = LIMITS.MAX_ORE_COUNT
			end
			if n ~= v then
				ore[id] = n
				mark(ctx, "Bag.Ore.count")
			end
		end
	end
end

local function sanitizeStats(ctx, data, tmpl)
	local stats = group(ctx, data, "Stats", tmpl.Stats, "Stats")
	for _, k in ipairs(STAT_COUNTERS) do
		fixNum(ctx, stats, k, "Stats." .. k, 0, LIMITS.MAX_COUNTER, 0, true)
	end
	local counts = group(ctx, stats, "OreCounts", {}, "Stats.OreCounts")
	for _, id in ipairs(sortedKeys(counts)) do
		local v = counts[id]
		if type(id) ~= "string" or ctx.oreIds[id] ~= true then
			counts[id] = nil
			quarantineAdd(ctx, "OreCounts", id, v)
			mark(ctx, "Stats.OreCounts.unknown")
		else
			fixNum(ctx, counts, id, "Stats.OreCounts.value", 0, LIMITS.MAX_COUNTER, 0, true)
		end
	end
end

local function sanitizeSettings(ctx, data, tmpl)
	local settings = group(ctx, data, "Settings", tmpl.Settings, "Settings")
	local schema = ctx.settingKeys
	for _, k in ipairs(sortedKeys(settings)) do
		if type(k) ~= "string" or schema[k] == nil then
			settings[k] = nil -- 스키마 키만 둔다
			mark(ctx, "Settings.unknownKey")
		end
	end
	for _, k in ipairs(sortedKeys(schema)) do
		local rule = schema[k]
		fixNum(ctx, settings, k, "Settings." .. k, rule.min, rule.max, rule.default, true)
	end
	local keys = sortedKeys(settings)
	if #keys > ctx.settingMaxKeys then
		for i = ctx.settingMaxKeys + 1, #keys do
			settings[keys[i]] = nil
		end
		mark(ctx, "Settings.cap")
	end
end

-- 허용된 키만 두고 값은 true로 맞춘다(발견·도장 기록)
local function sanitizeKeyed(ctx, parent, key, allowed, path)
	local t = group(ctx, parent, key, {}, path)
	for _, k in ipairs(sortedKeys(t)) do
		if type(k) ~= "string" or allowed[k] ~= true then
			t[k] = nil
			mark(ctx, path .. ".unknownKey")
		elseif t[k] ~= true then
			t[k] = true
			mark(ctx, path .. ".value")
		end
	end
end

local function sanitizeTutorial(ctx, data, tmpl)
	local t = group(ctx, data, "Tutorial", tmpl.Tutorial, "Tutorial")
	fixNum(ctx, t, "StepIndex", "Tutorial.StepIndex", 1, 99, 1, true)
	fixBool(ctx, t, "Completed", "Tutorial.Completed", false)
	fixNum(ctx, t, "RewardedCoins", "Tutorial.RewardedCoins", 0, ctx.rewardCoins, 0, true)
	fixStr(ctx, t, "Ladder", "Tutorial.Ladder", 32, "^[%w_]*$", "")
	sanitizeKeyed(ctx, t, "Rewarded", ctx.stepIds, "Tutorial.Rewarded")
end

local function sanitizeSecurity(ctx, data, tmpl)
	local sec = group(ctx, data, "Security", tmpl.Security, "Security")
	fixNum(ctx, sec, "Score", "Security.Score", 0, LIMITS.MAX_SCORE, 0, false)
	fixNum(ctx, sec, "ScoreAt", "Security.ScoreAt", 0, LIMITS.GENERIC_MAX_NUMBER, 0, true)

	local kicks = group(ctx, sec, "Kicks", {}, "Security.Kicks")
	normalizeArray(ctx, kicks, "Security.Kicks")
	filterArray(ctx, kicks, function(e)
		return type(e) == "table" and isFinite(e.t) and type(e.hard) == "boolean"
	end, "Security.Kicks.entry")
	trimTail(ctx, kicks, LIMITS.SECURITY_KICKS, "Security.Kicks")

	local flags = group(ctx, sec, "Flags", {}, "Security.Flags")
	normalizeArray(ctx, flags, "Security.Flags")
	filterArray(ctx, flags, function(e)
		return type(e) == "table"
			and isFinite(e.t)
			and type(e.sig) == "string"
			and #e.sig >= 1
			and #e.sig <= 32
			and string.find(e.sig, "^[%w_]+$") ~= nil
	end, "Security.Flags.entry")
	trimTail(ctx, flags, LIMITS.SECURITY_FLAGS, "Security.Flags")

	local sessions = group(ctx, sec, "Sessions", {}, "Security.Sessions")
	normalizeArray(ctx, sessions, "Security.Sessions")
	filterArray(ctx, sessions, function(e)
		return cleanNumericRecord(ctx, e, LIMITS.SESSION_FIELDS, "Security.Sessions.field")
	end, "Security.Sessions.entry")
	trimTail(ctx, sessions, LIMITS.SECURITY_SESSIONS, "Security.Sessions")
end

local function sanitizePurchases(ctx, data, tmpl)
	local p = group(ctx, data, "Purchases", tmpl.Purchases, "Purchases")
	local receipts = group(ctx, p, "Receipts", {}, "Purchases.Receipts")
	local keys = sortedKeys(receipts)
	if #keys > LIMITS.RECEIPTS then
		table.sort(keys, function(a, b)
			local va = isFinite(receipts[a]) and receipts[a] or 0
			local vb = isFinite(receipts[b]) and receipts[b] or 0
			if va ~= vb then
				return va < vb
			end
			return tostring(a) < tostring(b)
		end)
		for i = 1, #keys - LIMITS.RECEIPTS do -- 가장 오래된(시각이 작은) 것부터 버린다
			receipts[keys[i]] = nil
		end
		mark(ctx, "Purchases.Receipts.cap")
	end
end

local function sanitizeFlagsMap(ctx, data)
	local flags = group(ctx, data, "Flags", {}, "Flags")
	local kept = 0
	for _, k in ipairs(sortedKeys(flags)) do
		local v = flags[k]
		local okKey = type(k) == "string" and #k >= 1 and #k <= 32
		local okVal = type(v) == "boolean" or isFinite(v)
		if not okKey or not okVal then
			flags[k] = nil
			mark(ctx, "Flags.entry")
		elseif kept >= LIMITS.FLAGS_MAP then
			flags[k] = nil
			mark(ctx, "Flags.cap")
		else
			kept += 1
		end
	end
end

---------------------------------------------------------------- 마지막 일반 정리(전체 표)

local scrub

local function scrubValue(ctx, tbl, k, depth)
	local v = tbl[k]
	local tv = type(v)
	if tv == "number" then
		if not isFinite(v) then
			tbl[k] = 0
			mark(ctx, "Scrub.number")
		end
	elseif tv == "string" then
		if #v > LIMITS.STRING_MAX then
			tbl[k] = trimStr(v, LIMITS.STRING_MAX)
			mark(ctx, "Scrub.string")
		end
	elseif tv == "boolean" then
		return
	elseif tv == "table" then
		if depth + 1 >= LIMITS.DEPTH_MAX then
			tbl[k] = nil
			mark(ctx, "Scrub.depth")
		else
			scrub(ctx, v, depth + 1)
		end
	else
		tbl[k] = nil -- 함수·Instance·Vector3 같은 저장할 수 없는 값
		mark(ctx, "Scrub.type")
	end
end

scrub = function(ctx, tbl, depth)
	local strKeys, intKeys = {}, {}
	for k in pairs(tbl) do
		local tk = type(k)
		if tk == "string" then
			if #k > LIMITS.KEY_MAX then
				tbl[k] = nil
				mark(ctx, "Scrub.key")
			else
				strKeys[#strKeys + 1] = k
			end
		elseif tk == "number" and k == math.floor(k) and k >= 1 and k <= 2147483647 then
			intKeys[#intKeys + 1] = k
		else
			tbl[k] = nil
			mark(ctx, "Scrub.key")
		end
	end
	if #strKeys > 0 and #intKeys > 0 then
		for _, k in ipairs(intKeys) do
			tbl[k] = nil -- 섞인 표는 문자열 키만 둔다(ProfileStore는 숫자 키만 저장한다)
		end
		intKeys = {}
		mark(ctx, "Scrub.mixed")
	end
	if #strKeys > LIMITS.ENTRIES_MAX then
		table.sort(strKeys)
		local kept = {}
		for i, k in ipairs(strKeys) do
			if i <= LIMITS.ENTRIES_MAX then
				kept[i] = k
			else
				tbl[k] = nil
			end
		end
		strKeys = kept
		mark(ctx, "Scrub.size")
	end
	if #intKeys > 0 then
		table.sort(intKeys)
		local n = #intKeys
		if intKeys[n] ~= n or n > LIMITS.ENTRIES_MAX then
			local first = math.max(1, n - LIMITS.ENTRIES_MAX + 1) -- 넘치면 오래된 앞쪽을 버린다
			local vals = {}
			for i = first, n do
				vals[#vals + 1] = tbl[intKeys[i]]
			end
			for _, k in ipairs(intKeys) do
				tbl[k] = nil
			end
			for i, v in ipairs(vals) do
				tbl[i] = v
			end
			mark(ctx, if n > LIMITS.ENTRIES_MAX then "Scrub.size" else "Scrub.array")
			n = #vals
		end
		intKeys = {}
		for i = 1, n do
			intKeys[i] = i
		end
	end
	for _, k in ipairs(strKeys) do
		scrubValue(ctx, tbl, k, depth)
	end
	for _, k in ipairs(intKeys) do
		scrubValue(ctx, tbl, k, depth)
	end
end

---------------------------------------------------------------- 공개 함수

function Sanitizer.run(data, cfg, limits)
	if type(data) ~= "table" then
		error("Sanitizer.run: data must be a table")
	end
	cfg = cfg or loadConfig()
	local settingsRule = type(cfg.Play) == "table" and cfg.Play.Settings or nil
	if type(settingsRule) ~= "table" or type(settingsRule.keys) ~= "table" then
		error("Sanitizer: Config.Play.Settings.keys is missing")
	end
	for name, rule in pairs(settingsRule.keys) do
		if type(name) ~= "string" or type(rule) ~= "table" or not isFinite(rule.min) or not isFinite(rule.max) or not isFinite(rule.default) then
			error("Sanitizer: Config.Play.Settings.keys has a malformed rule")
		end
	end
	local rewardCoins = 100
	if type(cfg.Tutorial) == "table" and isFinite(cfg.Tutorial.rewardCoins) and cfg.Tutorial.rewardCoins >= 0 then
		rewardCoins = math.floor(cfg.Tutorial.rewardCoins)
	end
	local houseMax = 64
	if type(cfg.Houses) == "table" and #cfg.Houses > 0 then
		houseMax = #cfg.Houses
	end
	local ctx = {
		data = data,
		cfg = cfg,
		changed = false,
		items = {},
		seen = {},
		qCount = 0,
		maxCoins = (limits and limits.maxCoins) or lookupMaxCoins(),
		oreIds = idSet(cfg.Ores, "Ores"),
		stepIds = stepIdSet(cfg),
		rewardCoins = rewardCoins,
		houseMax = houseMax,
		pickaxeCount = listCount(cfg.Pickaxes, "Pickaxes"),
		bagCount = listCount(cfg.Bags, "Bags"),
		zoneCount = listCount(cfg.Zones, "Zones"),
		settingKeys = settingsRule.keys,
		settingMaxKeys = if type(settingsRule.maxKeys) == "number" then settingsRule.maxKeys else LIMITS.SETTINGS_KEYS,
	}
	local tmpl = ProfileTemplate.get()

	genericPass(ctx, data, tmpl, "") -- 모양·형·기본값
	sanitizeQuarantine(ctx, data) -- 격리 보관이 아래 단계보다 먼저(남은 칸 수를 알아야 한다)
	sanitizeScalars(ctx, data, tmpl)
	sanitizeBag(ctx, data, tmpl)
	sanitizeStats(ctx, data, tmpl)
	sanitizeSettings(ctx, data, tmpl)
	sanitizeTutorial(ctx, data, tmpl)
	local explore = group(ctx, data, "Explore", tmpl.Explore, "Explore")
	fixNum(ctx, explore, "CoinsGranted", "Explore.CoinsGranted", 0, ctx.maxCoins, 0, true)
	sanitizeKeyed(ctx, explore, "Found", CACHE_IDS, "Explore.Found")
	local codex = group(ctx, data, "Codex", tmpl.Codex, "Codex")
	sanitizeKeyed(ctx, codex, "Places", PLACE_IDS, "Codex.Places")
	sanitizeSecurity(ctx, data, tmpl)
	sanitizePurchases(ctx, data, tmpl)
	sanitizeFlagsMap(ctx, data)
	scrub(ctx, data, 0) -- 마지막: 전체 표의 형·크기·깊이

	return ctx.changed, ctx.items
end

-- 문자열 길이 + 숫자 8바이트 + 불리언 1바이트 + 키 길이(문자열 키는 길이, 숫자 키는 8바이트)의 재귀 합
function Sanitizer.sizeOf(value, depth)
	local t = type(value)
	if t == "string" then
		return #value
	elseif t == "number" then
		return 8
	elseif t == "boolean" then
		return 1
	elseif t == "table" then
		depth = depth or 0
		if depth > 32 then
			return 0
		end
		local total = 2
		for k, v in pairs(value) do
			total += (if type(k) == "string" then #k else 8) + Sanitizer.sizeOf(v, depth + 1)
		end
		return total
	end
	return 0
end

return Sanitizer
