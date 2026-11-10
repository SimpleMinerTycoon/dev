--!nocheck
--[[
	ConfigCheck · Config 검사 (서버 전용: ServerScriptService/Server/Core/ConfigCheck)

	공개 Config(ReplicatedStorage/Shared/Config)에 있던 validate · audit · assertValid 를 옮겨 왔다. 클라이언트로 복제되지 않는다.
	검사 본체(runValidate · runAudit)와 helper 는 원래 Config.luau 의 줄 그대로이고, 계획 4.6 의 새 검사를 runPlanChecks 에 더했다.
	프로필 템플릿은 호출하는 쪽이 넘긴다: 이 모듈은 Server.Data.ProfileTemplate 을 require 하지 않는다(병렬 작업의 순서 의존을 없앤다).

	쓰는 법 (Server.Main 부팅 때)
	  ConfigCheck.assertValid(Config, ProfileTemplate.get())                                 -- 문제가 있으면 목록과 함께 오류로 멈춘다
	  ConfigCheck.assertValid(Config, ProfileTemplate.get(), { requireProductIds = true })   -- 출시 점검용. asset ID 가 0 인 상품도 문제로 센다
	  ConfigCheck.validate(후보표, ProfileTemplate.get())                                    -- 밸런스 패치 후보를 미리 검사 (문제 목록, 없으면 빈 표)
	  ConfigCheck.audit(Config)                                                              -- 기획안 규칙에서 벗어난 곳(경고 목록, 검사 실패가 아니라 '확인할 것')

	새 검사 (계획 4.6)
	  - 목표 표 둘(Play.Objectives, 있으면 Package.ObjectiveLadder.steps): 보상 합 = Tutorial.rewardCoins, id 중복 없음,
	    문구 키 형식(obj.<id>), side.requires · text.altWhenOff 는 Names.Package 의 id, 안내·보조 줄·끝 안내 형식, 모르는 필드 없음
	  - 경로 규칙(check.path · skip.path): ① 정적 경로는 템플릿에 실제로 있고 끝이 number
	    ② 딕셔너리는 Stats.OreCounts.<Config.Ores 의 id> 만
	  - Play 표의 형태, Play.Settings 기본값이 범위 안(키 = Names.Setting, 값 0~9), 패키지 모듈의 형태(Names.Package 의 id, enabled)
	  - 공개 Play 표에 서버 전용 칸(Server.Tables.Play 의 칸 이름)이 없다 (PR-06)
	  - Server.Tables.Play 의 형태와 상한
	시험 전용 이음매: ConfigCheck._names, ConfigCheck._serverPlay (가짜 Names 표 · 가짜 서버 전용 Play 표를 주입한다. 다른 모듈은 쓰지 않는다)
]]

local ODDS_TOTAL = 10000

local ConfigCheck = {}

type ValidateOptions = {
	requireProductIds: boolean?, -- true 면 asset ID 가 0(미설정)인 상품도 문제로 센다 (출시 점검용)
}

-- 시험 전용 이음매가 있으면 그것을, 없으면 실제 모듈을 읽는다.
local function getNames(): any
	if ConfigCheck._names ~= nil then
		return ConfigCheck._names
	end
	return require(game:GetService("ReplicatedStorage").Shared.Names)
end

local function getServerPlay(): any
	if ConfigCheck._serverPlay ~= nil then
		return ConfigCheck._serverPlay
	end
	return require(script.Parent.Parent.Tables.Play)
end

-- 아래 indexBy · makeFormulas 는 집계 Shared.Config 에 있는 것과 같은 줄이다.
-- 검사가 후보 표로 공식을 다시 만들어 쓰므로(audit) 이 모듈에도 복사해 둔다.
local function indexBy(list: { any }, key: string): { [string]: any }
	local map: { [string]: any } = {}
	for _, item in list do
		map[item[key]] = item
	end
	return map
end

local function makeFormulas(cfg: any): Formulas
	local rarityOrder: { any } = cfg.Rarities
	local petByRarity: { [string]: any } = indexBy(cfg.Pets.rarities, "rarity")
	local rareByRarity: { [string]: any } = indexBy(cfg.RarePickaxes, "rarity")
	local passById: { [string]: any } = indexBy(cfg.GamePasses, "id")
	local productById: { [string]: any } = indexBy(cfg.DevProducts, "id")

	-- WalkSpeed = (16 + 28·SPD/(SPD+100)) × (1 − P·load/capacity)
	local function baseWalkSpeed(spdLevel: number): number
		local m = cfg.Movement
		return m.baseWalkSpeed + m.speedBonusMax * spdLevel / (spdLevel + m.speedBonusHalfLevel)
	end

	-- P = 0.5·50/(50+STR) : 가득 찬 가방일 때 줄어드는 비율
	local function maxLoadSlowdown(strLevel: number): number
		local m = cfg.Movement
		return m.maxLoadSlowdown * m.strHalfLevel / (m.strHalfLevel + strLevel)
	end

	-- load/capacity 는 0~1 로 자른다(가방은 용량을 넘겨 담을 수 없다).
	local function walkSpeed(spdLevel: number, strLevel: number, load: number, capacity: number): number
		local ratio = 0
		if capacity > 0 then
			ratio = math.clamp(load / capacity, 0, 1)
		end
		return baseWalkSpeed(spdLevel) * (1 - maxLoadSlowdown(strLevel) * ratio)
	end

	-- 근력은 채광 데미지 +1%/Lv
	local function strDamageMultiplier(strLevel: number): number
		return 1 + cfg.Stats.strDamagePerLevel * strLevel
	end

	-- 다음 레벨까지 필요한 XP = 20 × 1.12^(Lv−1)
	local function xpToNextLevel(level: number): number
		return cfg.Stats.xpBase * cfg.Stats.xpGrowth ^ (level - 1)
	end

	-- 레벨 L 에 도달하는 누적 XP (등비급수 합)
	local function totalXpForLevel(level: number): number
		local s = cfg.Stats
		return s.xpBase * (s.xpGrowth ^ (level - 1) - 1) / (s.xpGrowth - 1)
	end

	-- 누적 XP → 레벨. XP 가 0 이하면 1. (경계값에서 부동소수점 오차로 한 단계 모자라지 않게 1e-9 를 더한다)
	local function levelFromTotalXp(totalXp: number): number
		if totalXp <= 0 then
			return 1
		end
		local s = cfg.Stats
		return math.floor(1 + math.log(totalXp * (s.xpGrowth - 1) / s.xpBase + 1) / math.log(s.xpGrowth) + 1e-9)
	end

	-- 기구 초당 훈련 XP = 0.25 × 1.3^(Lv−1)  (속도 배율·직접 훈련 배율은 호출하는 쪽에서 곱한다)
	local function machineXpPerSecond(machineLevel: number): number
		local m = cfg.Machines
		return m.xpPerSecondBase * m.xpPerSecondGrowth ^ (machineLevel - 1)
	end

	-- 2자리 유효숫자로 반올림(100 미만은 5 단위). sim/balance.py round_nice() 와 같은 규칙이다.
	-- 주의: 파이썬은 .5 를 짝수로 반올림하고 여기는 올림이다. 기구 비용 1~39레벨에는 .5 경계가 없어 결과가 같다.
	local function roundNice(x: number): number
		if x < 100 then
			return math.max(5, math.floor(x / 5 + 0.5) * 5)
		end
		local mag = 10 ^ (math.floor(math.log10(x)) - 1)
		return math.floor(x / mag + 0.5) * mag
	end

	-- 기구 다음 Lv 비용 = 15 × 1.55^(Lv−1) 를 반올림
	local function machineUpgradeCost(machineLevel: number): number
		local m = cfg.Machines
		return roundNice(m.upgradeCostBase * m.upgradeCostGrowth ^ (machineLevel - 1))
	end

	-- 곡괭이 초당 데미지 = 1회 데미지 ÷ 스윙 간격 (기획안 표의 '초당 데미지' 열)
	local function pickaxeDps(tier: number): number
		local p = cfg.Pickaxes[tier]
		return p.damage / p.swingInterval
	end

	-- 희귀 곡괭이 배율 = 등급 배율 × (1 + 0.05 × 중복 횟수(최대 5)). 중복 합산 방식은 가정(합연산).
	local function rarePickaxeMultiplier(rarityId: string, duplicateCount: number): number
		local rules = cfg.RarePickaxeRules
		local copies = math.clamp(duplicateCount, 0, rules.duplicateMaxCopies)
		return rareByRarity[rarityId].damageMultiplier * (1 + rules.duplicateBonusPerCopy * copies)
	end

	-- 1회 데미지 = 상점 곡괭이 데미지 × 근력 배율 × 희귀 곡괭이 배율
	local function swingDamage(pickaxeTier: number, strLevel: number, rareMultiplier: number?): number
		return cfg.Pickaxes[pickaxeTier].damage * strDamageMultiplier(strLevel) * (rareMultiplier or 1)
	end

	-- 타수 = ceil(HP ÷ 1회 데미지). 부동소수점 오차로 한 대 더 맞지 않게 1e-9 를 뺀다. 채광 시간 = 타수 × 스윙 간격.
	local function hitsToBreak(oreHp: number, damage: number): number
		return math.max(1, math.ceil(oreHp / damage - 1e-9))
	end

	-- 펫 가방 보너스 = 기본값 × (1 + 0.25 × (부화한 존 − 1)). 프리미엄 펫은 zone 에 '해금한 최고 존'을 넣는다.
	local function petBagBonus(rarityId: string, zone: number): number
		return petByRarity[rarityId].bagBonus * (1 + cfg.Pets.bagBonusZoneScale * (zone - 1))
	end

	-- 실제 용량 = 가방 용량 × (1 + 장착 펫 보너스 합 + 가방 패스 50% + 기타(가정: 도감·환생 토큰도 같은 합산))
	local function effectiveBagCapacity(bagCapacityKg: number, petBonusSum: number, hasBagPass: boolean, extraBonus: number?): number
		local passBonus = 0
		if hasBagPass then
			passBonus = passById.BagPlus50.bagCapacityBonus
		end
		return bagCapacityKg * (1 + petBonusSum + passBonus + (extraBonus or 0))
	end

	-- 캠프 자동 채광력 = 그 존 진입 권장 곡괭이 초당 데미지 × 등급 계수
	local function campAutoMineDps(zoneIndex: number, rarityId: string): number
		return pickaxeDps(cfg.Zones[zoneIndex].recommendedPickaxe) * petByRarity[rarityId].autoMinePower
	end

	-- 환생 판매 배율 = 1 + 0.3×★ + 0.02×상인 흥정 레벨
	local function rebirthSellMultiplier(stars: number, merchantLevel: number): number
		local r = cfg.Rebirth
		return 1 + r.sellBonusPerStar * stars + r.sellBonusPerMerchantLevel * merchantLevel
	end

	-- 판매 배율 = (2배 코인) × (VIP 1.2) × (환생 배율) × (1 + 집 보너스) [× 코인 부스트 × 그룹 가입 보너스]
	-- 앞의 4개는 sim/balance.py sell_mult(), sim/rebirth.py 의 곱셈 구조다. 코인 부스트·그룹 가입 보너스를 곱하는 것은 가정이다.
	local function sellMultiplier(input: SellMultiplierInput): number
		local m = 1
		if input.doubleCoins then
			m *= passById.DoubleCoins.sellMultiplier
		end
		if input.vip then
			m *= 1 + passById.Vip.sellBonus
		end
		m *= rebirthSellMultiplier(input.rebirthStars or 0, input.merchantLevel or 0)
		m *= 1 + cfg.Houses[input.houseLevel or 1].sellBonus
		if input.coinBoost then
			m *= productById.CoinBoost.multiplier
		end
		if input.groupJoinBonus then
			m *= 1 + cfg.Retention.groupJoinSellBonus
		end
		return m
	end

	-- ★ n 의 요구 조건. 표(★1~10)를 넘으면 심연 요구 층 +10, 비용 ×2.5 씩.
	local function rebirthRequirement(star: number): RebirthRequirement
		local stars = cfg.Rebirth.stars
		local row = stars[star]
		if row then
			return { zone = row.requiredZone, abyssFloor = row.requiredAbyssFloor, costCoins = row.costCoins }
		end
		local last = stars[#stars]
		local extra = star - #stars
		local b = cfg.Rebirth.beyondTable
		return {
			zone = last.requiredZone,
			abyssFloor = last.requiredAbyssFloor + b.abyssFloorStep * extra,
			costCoins = last.costCoins * b.costGrowth ^ extra,
		}
	end

	-- 확률표(bp)에서 굴림(1~10000 정수)에 해당하는 등급 id 를 고른다. 등급 순서(일반→비밀)로 누적한다.
	-- 굴림이 1~10000 밖이거나 표가 비어 있으면 nil. 굴림은 서버가 Random:NextInteger(1, 10000) 으로 만든다.
	local function drawFromOdds(odds: OddsBp, roll: number): string?
		if roll < 1 then
			return nil
		end
		local acc = 0
		for _, r in rarityOrder do
			local bp = odds[r.id]
			if bp then
				acc += bp
				if roll <= acc then
					return r.id
				end
			end
		end
		return nil
	end

	-- 확률 표시: 5500 → "55%", 270 → "2.7%", 7110 → "71.1%", 444 → "4.44%"
	local function formatBp(bp: number): string
		if bp % 100 == 0 then
			return string.format("%d%%", bp // 100)
		elseif bp % 10 == 0 then
			return string.format("%.1f%%", bp / 100)
		end
		return string.format("%.2f%%", bp / 100)
	end

	local formulas: Formulas = {
		baseWalkSpeed = baseWalkSpeed,
		maxLoadSlowdown = maxLoadSlowdown,
		walkSpeed = walkSpeed,
		strDamageMultiplier = strDamageMultiplier,
		xpToNextLevel = xpToNextLevel,
		totalXpForLevel = totalXpForLevel,
		levelFromTotalXp = levelFromTotalXp,
		machineXpPerSecond = machineXpPerSecond,
		machineUpgradeCost = machineUpgradeCost,
		pickaxeDps = pickaxeDps,
		rarePickaxeMultiplier = rarePickaxeMultiplier,
		swingDamage = swingDamage,
		hitsToBreak = hitsToBreak,
		petBagBonus = petBagBonus,
		effectiveBagCapacity = effectiveBagCapacity,
		campAutoMineDps = campAutoMineDps,
		sellMultiplier = sellMultiplier,
		rebirthSellMultiplier = rebirthSellMultiplier,
		rebirthRequirement = rebirthRequirement,
		drawFromOdds = drawFromOdds,
		formatBp = formatBp,
	}
	return formulas
end

-- ===========================================================================
-- 5. 검사
-- ===========================================================================

type Shape = { [string]: string } -- 필드 이름 → "number" | "string" | "boolean" | "table"  (끝에 ? 가 있으면 선택)

local function addProblem(problems: { string }, fmt: string, ...: any)
	table.insert(problems, string.format(fmt, ...))
end

local function sortedKeys(t: { [string]: any }): { string }
	local keys: { string } = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

-- 필수 필드와 값의 종류를 검사한다.
local function checkShape(problems: { string }, path: string, value: any, shape: Shape)
	if type(value) ~= "table" then
		addProblem(problems, "%s: 표(table)가 아니다", path)
		return
	end
	for _, name in sortedKeys(shape) do
		local expected = shape[name]
		local optional = string.sub(expected, -1) == "?"
		local want = expected
		if optional then
			want = string.sub(expected, 1, -2)
		end
		local v = value[name]
		if v == nil then
			if not optional then
				addProblem(problems, "%s.%s: 필수 필드가 없다 (%s)", path, name, want)
			end
		elseif type(v) ~= want then
			addProblem(problems, "%s.%s: 종류가 %s 이어야 하는데 %s", path, name, want, type(v))
		end
	end
end

-- 목록 검사: 개수, 항목별 필수 필드, 번호 연속(indexField), id 중복(idField)
local function checkList(problems: { string }, path: string, list: any, expectedCount: number?, shape: Shape, indexField: string?, idField: string?)
	if type(list) ~= "table" then
		addProblem(problems, "%s: 목록이 없다", path)
		return
	end
	if expectedCount ~= nil and #list ~= expectedCount then
		addProblem(problems, "%s: 항목이 %d개여야 하는데 %d개다", path, expectedCount, #list)
	end
	local seen: { [string]: boolean } = {}
	for i, item in list do
		local p = string.format("%s[%d]", path, i)
		checkShape(problems, p, item, shape)
		if type(item) == "table" then
			if indexField ~= nil and item[indexField] ~= i then
				addProblem(problems, "%s.%s: %d 여야 하는데 %s", p, indexField, i, tostring(item[indexField]))
			end
			if idField ~= nil then
				local id = item[idField]
				if type(id) == "string" then
					if seen[id] then
						addProblem(problems, "%s: id '%s' 가 중복된다", p, id)
					end
					seen[id] = true
				end
			end
		end
	end
end

-- 단조성 검사. mode: increasing(엄격 증가) | nonDecreasing | decreasing | nonIncreasing
local function checkMonotonic(problems: { string }, label: string, list: any, field: string, mode: string)
	if type(list) ~= "table" then
		return
	end
	for i = 2, #list do
		local a = list[i - 1][field]
		local b = list[i][field]
		if type(a) == "number" and type(b) == "number" then
			local ok = true
			if mode == "increasing" then
				ok = b > a
			elseif mode == "nonDecreasing" then
				ok = b >= a
			elseif mode == "decreasing" then
				ok = b < a
			else
				ok = b <= a
			end
			if not ok then
				addProblem(problems, "%s: %s 가 %s 이어야 하는데 %d번(%s) → %d번(%s)", label, field, mode, i - 1, tostring(a), i, tostring(b))
			end
		end
	end
end

-- 확률표 검사: 키가 알려진 등급 id, 값이 0 이상의 정수(bp), 합이 정확히 10000
local function checkOdds(problems: { string }, path: string, odds: any, known: { [string]: boolean }?)
	if type(odds) ~= "table" then
		addProblem(problems, "%s: 확률표가 없다", path)
		return
	end
	local total = 0
	local count = 0
	for _, k in sortedKeys(odds) do
		count += 1
		local bp = odds[k]
		if known ~= nil and not known[k] then
			addProblem(problems, "%s.%s: 알 수 없는 등급 id", path, k)
		end
		if type(bp) ~= "number" or bp < 0 or bp ~= math.floor(bp) then
			addProblem(problems, "%s.%s: 확률은 0 이상의 정수(bp)여야 한다 (%s)", path, k, tostring(bp))
		else
			total += bp
		end
	end
	if count == 0 then
		addProblem(problems, "%s: 확률표가 비어 있다", path)
	elseif total ~= ODDS_TOTAL then
		addProblem(problems, "%s: 확률 합이 %s bp 다 (정확히 %d bp = 100%% 여야 한다)", path, tostring(total), ODDS_TOTAL)
	end
end

local function idSet(list: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	if type(list) == "table" then
		for _, item in list do
			if type(item) == "table" and type(item.id) == "string" then
				set[item.id] = true
			end
		end
	end
	return set
end

local SHAPES: { [string]: Shape } = {
	rarity = { id = "string", index = "number", name = "string" },
	oreGrade = { id = "string", index = "number", name = "string", valueMultiplier = "number", hpMultiplier = "number", weightMultiplier = "number", respawnSeconds = "number" },
	depthBand = { id = "string", index = "number", name = "string", distanceStuds = "number", gradeSharesBp = "table" },
	zone = { index = "number", id = "string", name = "string", portalCostCoins = "number", requiredTotalLevel = "number", recommendedPickaxe = "number", oreIds = "table" },
	ore = { id = "string", name = "string", zone = "number", grade = "string", value = "number", hp = "number", weight = "number" },
	pickaxe = { tier = "number", id = "string", name = "string", damage = "number", swingInterval = "number", priceCoins = "number", unlockZone = "number" },
	rarePickaxe = { rarity = "string", damageMultiplier = "number", doubleDropBp = "number", effectId = "string?", effectName = "string?" },
	bag = { tier = "number", id = "string", name = "string", capacityKg = "number", priceCoins = "number", unlockZone = "number" },
	machineDef = { id = "string", name = "string", stat = "string" },
	machineSample = { level = "number", xpPerSecond = "number", upgradeCost = "number?" },
	machineBoost = { tier = "number", id = "string", name = "string", multiplier = "number", priceRobux = "number", extraLevelsPerStat = "number", assetId = "number" },
	house = { level = "number", id = "string", name = "string", priceCoins = "number", petEquipSlots = "number", campSlots = "number", cartHours = "number", machineMaxLevel = "number", sellBonus = "number" },
	petRarity = { rarity = "string", bagBonus = "number", docBagBonusZone8Pct = "number", autoMinePower = "number", sources = "table" },
	stepUpStep = { step = "number", id = "string", pulls = "number", priceRobux = "number", oddsKey = "string", guarantee = "table?", assetId = "number" },
	stepUpBanner = { id = "string", name = "string", odds = "table", steps = "table", cyclePulls = "number", cyclePriceRobux = "number", pity = "table", docMeanRobuxToMythic = "number", docMedianRobuxToMythic = "number", docWorstRobuxToMythic = "number" },
	gamePass = { id = "string", name = "string", priceRobux = "number", effectText = "string", assetId = "number" },
	devProduct = { id = "string", name = "string", kind = "string", priceRobux = "number", assetId = "number", effectText = "string" },
	rebirthStar = { star = "number", requiredZone = "number", requiredAbyssFloor = "number", costCoins = "number", cumulativeSellMultiplier = "number" },
	tokenNode = { id = "string", name = "string", effectText = "string", maxLevel = "number", tokensPerLevel = "number", perLevel = "table" },
	f2pEntry = { zone = "number", pickaxe = "number", bag = "number", house = "number", machineLevel = "number", strPlusSpd = "number", capacityKg = "number", eggsHatched = "number", autoMineSharePct = "number?" },
	milestone = { step = "number", minute = "number", id = "string", name = "string", note = "string", feature = "string?", requiresZone = "number?", buy = "table?", showProductId = "string?", questId = "string?" },
	phase = { index = "number", id = "string", name = "string", weekFrom = "number", weekTo = "number", maxZone = "number", maxStar = "number", features = "table", gateId = "string?", gateName = "string?", gateCriteria = "string?" },
}

-- 공개 Config.Security 에 둘 수 있는 키의 허용 목록. 클라이언트가 알아도 되는 값만 올린다.
-- 이동 검사 허용 비율·주기, 슬랙, 유예, 점수, 킥 기준 같은 보안 임계값은 서버 전용 보안 설정 모듈로 간다.
-- (보안 기준 SB-SV-03, 보안 검토 2026-11-09 발견 1, 레드팀 RT-43: 공개 Config 에 보안 상수 누출 검사)
local SECURITY_PUBLIC_KEYS: { [string]: boolean } = {
	serverAuthoritative = true,
}

-- 판매 가능한 모든 것의 평평한 목록 (게임 패스 6 + 기구 배율 8 + 스텝업 10 + 그 밖의 개발자 상품 9)
local function collectProducts(cfg: any): { ProductRef }
	local list: { ProductRef } = {}
	for _, p in cfg.GamePasses do
		table.insert(list, { id = p.id, kind = "GamePass", priceRobux = p.priceRobux, assetId = p.assetId, isGamePass = true })
	end
	for _, b in cfg.MachineBoosts do
		table.insert(list, { id = b.id, kind = "MachineBoost", priceRobux = b.priceRobux, assetId = b.assetId, isGamePass = false })
	end
	for _, banner in cfg.StepUp.banners do
		for _, s in banner.steps do
			table.insert(list, { id = s.id, kind = "StepUp", priceRobux = s.priceRobux, assetId = s.assetId, isGamePass = false })
		end
	end
	for _, d in cfg.DevProducts do
		table.insert(list, { id = d.id, kind = d.kind, priceRobux = d.priceRobux, assetId = d.assetId, isGamePass = false })
	end
	return list
end

-- 필수 필드·확률 합·단조성·참조 무결성 검사 본체. 찾은 문제를 problems 에 쌓는다.
local function runValidate(cfg: any, requireProductIds: boolean, problems: { string })

	-- 메타·서버·보안
	checkShape(problems, "Meta", cfg.Meta, { gameName = "string", docVersion = "string", docDate = "string", configVersion = "number", languages = "table", oddsTotalBp = "number" })
	if type(cfg.Meta) == "table" and cfg.Meta.oddsTotalBp ~= ODDS_TOTAL then
		addProblem(problems, "Meta.oddsTotalBp: %s 인데 확률 합 기준은 %d(=100%%)다", tostring(cfg.Meta.oddsTotalBp), ODDS_TOTAL)
	end
	checkShape(problems, "Server", cfg.Server, { maxPlayers = "number", portalsInPlaza = "number", homePlots = "number", homePlotsDecided = "boolean", homeFacilities = "table", zoneEntranceFacilities = "table" })
	checkShape(problems, "Security", cfg.Security, { serverAuthoritative = "boolean" })
	checkShape(problems, "Rules", cfg.Rules, {
		houseLevelCappedByUnlockedZone = "boolean",
		machineMaxLevelFromHouse = "boolean",
		noInfiniteBagPass = "boolean",
		noSellAnywherePass = "boolean",
		coinsNotSoldForRobux = "boolean",
		petTradingAllowed = "boolean",
		rarePickaxeSurvivesShopUpgrade = "boolean",
		premiumPetUsesHighestUnlockedZone = "boolean",
		campPetGivesNoBagBonus = "boolean",
		eventCurrencyExpires = "boolean",
		eventEggsSoldForRobux = "boolean",
		abyssCrystalCosmeticOnly = "boolean",
		receiptRecordedBeforeGrant = "boolean",
		zoneGimmicksDeferred = "boolean",
		noRewardForLikes = "boolean",
	})
	checkShape(problems, "Save", cfg.Save, { library = "string", profilesPerPlayer = "number", profileContents = "table" })
	checkShape(problems, "Analytics", cfg.Analytics, { onboardingFunnelApi = "string", economyApi = "string", shopFunnelApi = "string" })
	checkShape(problems, "Privacy", cfg.Privacy, { storeInsideRobloxOnly = "boolean", sendUserIdOrChatToExternalServer = "boolean", publicWording = "string" })
	checkShape(problems, "Accessibility", cfg.Accessibility, { mobileFirst = "boolean", mobileUserShare = "number", lowEffectsOption = "boolean" })
	checkShape(problems, "StartingState", cfg.StartingState, { coins = "number", pickaxeTier = "number", bagTier = "number", unlockedZone = "number", houseLevel = "number", strLevel = "number", spdLevel = "number", strXp = "number", spdXp = "number", machineLevels = "table" })
	if type(cfg.Server) == "table" then
		local s = cfg.Server
		if type(s.maxPlayers) == "number" and (s.maxPlayers < 1 or s.maxPlayers ~= math.floor(s.maxPlayers)) then
			addProblem(problems, "Server.maxPlayers: 1 이상의 정수여야 한다 (%s)", tostring(s.maxPlayers))
		end
		-- 집 부지 수는 CEO 가 검토 중이라 미정이다(homePlotsDecided). 모양만 지키는 임시 값이므로 maxPlayers 와 같을 필요는 없다.
		-- 플레이어마다 부지 1칸이 필요하니 부지 수가 서버 인원보다 작지 않으면 된다.
		if type(s.maxPlayers) == "number" and type(s.homePlots) == "number" and s.homePlots < s.maxPlayers then
			addProblem(problems, "Server: homePlots(%s)는 maxPlayers(%s) 이상이어야 한다(플레이어마다 집 부지 1칸)", tostring(s.homePlots), tostring(s.maxPlayers))
		end
		-- 광장 포탈은 존 수대로 있다 (기획안 v0.3: 포탈은 존 수대로 8개 그대로)
		if type(s.portalsInPlaza) == "number" and type(cfg.Zones) == "table" and s.portalsInPlaza ~= #cfg.Zones then
			addProblem(problems, "Server.portalsInPlaza: 존 수(%d)와 같아야 한다 (%s)", #cfg.Zones, tostring(s.portalsInPlaza))
		end
	end
	-- 공개 Config.Security 에는 허용 목록 안의 키만 둔다. 보안 임계값이 여기 다시 생기면 막는다 (보안 기준 SB-SV-03).
	if type(cfg.Security) == "table" then
		for _, key in sortedKeys(cfg.Security) do
			if not SECURITY_PUBLIC_KEYS[key] then
				addProblem(problems, "Security.%s: 공개 Config 에는 보안 임계값을 두지 않는다. 서버 전용 보안 설정 모듈로 옮겨라", key)
			end
		end
	end

	-- 등급
	checkList(problems, "Rarities", cfg.Rarities, 7, SHAPES.rarity, "index", "id")
	local rarityIds = idSet(cfg.Rarities)
	local oreGradeIds = idSet(cfg.OreGrades)

	-- 광석 등급 · 깊이 구간
	checkList(problems, "OreGrades", cfg.OreGrades, 3, SHAPES.oreGrade, "index", "id")
	for _, field in { "valueMultiplier", "hpMultiplier", "weightMultiplier", "respawnSeconds" } do
		checkMonotonic(problems, "OreGrades", cfg.OreGrades, field, "increasing")
	end
	if type(cfg.OreGrades) == "table" then
		for i, g in cfg.OreGrades do
			if not rarityIds[g.id] then
				addProblem(problems, "OreGrades[%d]: id '%s' 가 Rarities 에 없다", i, tostring(g.id))
			end
		end
	end
	checkList(problems, "DepthBands", cfg.DepthBands, 3, SHAPES.depthBand, "index", "id")
	checkMonotonic(problems, "DepthBands", cfg.DepthBands, "distanceStuds", "increasing")
	if type(cfg.DepthBands) == "table" then
		for i, band in cfg.DepthBands do
			checkOdds(problems, string.format("DepthBands[%d].gradeSharesBp", i), band.gradeSharesBp, oreGradeIds)
		end
		-- 깊이 들어갈수록 일반 비중은 줄고 희귀 비중은 늘어난다
		local prev: any = nil
		for i, band in cfg.DepthBands do
			if type(band.gradeSharesBp) == "table" and prev ~= nil and type(prev.gradeSharesBp) == "table" then
				if (band.gradeSharesBp.Common or 0) > (prev.gradeSharesBp.Common or 0) then
					addProblem(problems, "DepthBands[%d]: 일반 광석 비중이 앞 구간보다 늘었다", i)
				end
				if (band.gradeSharesBp.Rare or 0) < (prev.gradeSharesBp.Rare or 0) then
					addProblem(problems, "DepthBands[%d]: 희귀 광석 비중이 앞 구간보다 줄었다", i)
				end
			end
			prev = band
		end
	end

	-- 존 · 광석
	checkList(problems, "Zones", cfg.Zones, 8, SHAPES.zone, "index", "id")
	checkMonotonic(problems, "Zones", cfg.Zones, "portalCostCoins", "increasing")
	checkMonotonic(problems, "Zones", cfg.Zones, "requiredTotalLevel", "increasing")
	checkMonotonic(problems, "Zones", cfg.Zones, "recommendedPickaxe", "increasing")
	checkList(problems, "Ores", cfg.Ores, 24, SHAPES.ore, nil, "id")
	if type(cfg.Ores) == "table" and type(cfg.Zones) == "table" then
		local oreById: { [string]: any } = {}
		for _, o in cfg.Ores do
			if type(o) == "table" and type(o.id) == "string" then
				oreById[o.id] = o
			end
		end
		for zi, z in cfg.Zones do
			if type(z) == "table" and type(z.oreIds) == "table" then
				if #z.oreIds ~= 3 then
					addProblem(problems, "Zones[%d].oreIds: 광석이 3개(일반·고급·희귀)여야 한다", zi)
				end
				for gi, oreId in z.oreIds do
					local o = oreById[oreId]
					if o == nil then
						addProblem(problems, "Zones[%d].oreIds[%d]: 광석 id '%s' 가 Ores 에 없다", zi, gi, tostring(oreId))
					else
						if o.zone ~= zi then
							addProblem(problems, "Ores.%s: zone 이 %s 인데 Zones[%d] 가 이 광석을 가리킨다", oreId, tostring(o.zone), zi)
						end
						local grade = cfg.OreGrades[gi]
						if type(grade) == "table" and o.grade ~= grade.id then
							addProblem(problems, "Ores.%s: grade 가 %s 인데 Zones[%d].oreIds 의 %d번째 자리는 %s 여야 한다", oreId, tostring(o.grade), zi, gi, tostring(grade.id))
						end
					end
				end
			end
		end
		-- 같은 등급은 존이 깊을수록, 같은 존에서는 일반<고급<희귀 순으로 가치·HP·무게가 커진다
		for _, field in { "value", "hp", "weight" } do
			for gi, grade in cfg.OreGrades do
				local column: { any } = {}
				for _, z in cfg.Zones do
					local o = oreById[z.oreIds[gi]]
					if o ~= nil then
						table.insert(column, o)
					end
				end
				checkMonotonic(problems, string.format("Ores[%s 등급 존별]", tostring(grade.id)), column, field, "increasing")
			end
			for zi, z in cfg.Zones do
				local row: { any } = {}
				for gi = 1, 3 do
					local o = oreById[z.oreIds[gi]]
					if o ~= nil then
						table.insert(row, o)
					end
				end
				checkMonotonic(problems, string.format("Ores[존 %d 등급별]", zi), row, field, "increasing")
			end
		end
	end
	if type(cfg.Ores) == "table" then
		for i, o in cfg.Ores do
			if type(o) == "table" and type(o.grade) == "string" and not oreGradeIds[o.grade] then
				addProblem(problems, "Ores[%d]: grade '%s' 가 OreGrades 에 없다", i, o.grade)
			end
		end
	end
	checkShape(problems, "Mining", cfg.Mining, { rangeStuds = "number", holdToMine = "boolean", holdInputs = "table", clickSpamMining = "boolean", hitsRoundUp = "boolean", nodesSharedPerServer = "boolean", bagFullStopsMining = "boolean" })
	checkShape(problems, "ZoneGrowth", cfg.ZoneGrowth, { oreValue = "number", oreHp = "number", oreWeight = "number", portalCost = "number", baseOre = "table" })

	-- 곡괭이 · 희귀 곡괭이
	checkList(problems, "Pickaxes", cfg.Pickaxes, 16, SHAPES.pickaxe, "tier", "id")
	checkMonotonic(problems, "Pickaxes", cfg.Pickaxes, "damage", "increasing")
	checkMonotonic(problems, "Pickaxes", cfg.Pickaxes, "swingInterval", "nonIncreasing")
	checkMonotonic(problems, "Pickaxes", cfg.Pickaxes, "priceCoins", "increasing")
	checkMonotonic(problems, "Pickaxes", cfg.Pickaxes, "unlockZone", "nonDecreasing")
	if type(cfg.Pickaxes) == "table" then
		for i, p in cfg.Pickaxes do
			if type(p) == "table" and type(p.swingInterval) == "number" and (p.swingInterval < 0.25 or p.swingInterval > 0.5) then
				addProblem(problems, "Pickaxes[%d].swingInterval: 0.25~0.50초 범위여야 한다 (%s)", i, tostring(p.swingInterval))
			end
		end
	end
	checkList(problems, "RarePickaxes", cfg.RarePickaxes, 4, SHAPES.rarePickaxe, nil, nil)
	checkMonotonic(problems, "RarePickaxes", cfg.RarePickaxes, "damageMultiplier", "increasing")
	checkMonotonic(problems, "RarePickaxes", cfg.RarePickaxes, "doubleDropBp", "nonDecreasing")
	if type(cfg.RarePickaxes) == "table" then
		for i, g in cfg.RarePickaxes do
			if type(g) == "table" and not rarityIds[g.rarity] then
				addProblem(problems, "RarePickaxes[%d]: rarity '%s' 가 Rarities 에 없다", i, tostring(g.rarity))
			end
		end
	end
	checkShape(problems, "RarePickaxeRules", cfg.RarePickaxeRules, { doubleDropValueMultiplier = "number", duplicateBonusPerCopy = "number", duplicateMaxCopies = "number" })

	-- 가방 · 이동 · 스탯
	checkList(problems, "Bags", cfg.Bags, 14, SHAPES.bag, "tier", "id")
	checkMonotonic(problems, "Bags", cfg.Bags, "capacityKg", "increasing")
	checkMonotonic(problems, "Bags", cfg.Bags, "priceCoins", "increasing")
	checkMonotonic(problems, "Bags", cfg.Bags, "unlockZone", "nonDecreasing")
	checkShape(problems, "Movement", cfg.Movement, { baseWalkSpeed = "number", speedBonusMax = "number", speedBonusHalfLevel = "number", maxLoadSlowdown = "number", strHalfLevel = "number", speedAsymptote = "number", strSamples = "table", spdSamples = "table" })
	checkShape(problems, "Stats", cfg.Stats, { startLevel = "number", xpBase = "number", xpGrowth = "number", strDamagePerLevel = "number", hasLevelCap = "boolean" })
	if type(cfg.Stats) == "table" and type(cfg.Stats.xpGrowth) == "number" and cfg.Stats.xpGrowth <= 1 then
		addProblem(problems, "Stats.xpGrowth: 1 보다 커야 한다")
	end

	-- 기구 · 기구 속도 배율
	checkShape(problems, "Machines", cfg.Machines, { list = "table", startLevel = "number", xpPerSecondBase = "number", xpPerSecondGrowth = "number", upgradeCostBase = "number", upgradeCostGrowth = "number", standingMultiplier = "number", samples = "table" })
	if type(cfg.Machines) == "table" then
		checkList(problems, "Machines.list", cfg.Machines.list, 2, SHAPES.machineDef, nil, "id")
		checkList(problems, "Machines.samples", cfg.Machines.samples, nil, SHAPES.machineSample, nil, nil)
		checkMonotonic(problems, "Machines.samples", cfg.Machines.samples, "level", "increasing")
		checkMonotonic(problems, "Machines.samples", cfg.Machines.samples, "xpPerSecond", "increasing")
	end
	checkList(problems, "MachineBoosts", cfg.MachineBoosts, 8, SHAPES.machineBoost, "tier", "id")
	checkMonotonic(problems, "MachineBoosts", cfg.MachineBoosts, "multiplier", "increasing")
	checkMonotonic(problems, "MachineBoosts", cfg.MachineBoosts, "priceRobux", "increasing")
	checkMonotonic(problems, "MachineBoosts", cfg.MachineBoosts, "extraLevelsPerStat", "increasing")

	-- 집
	checkList(problems, "Houses", cfg.Houses, 8, SHAPES.house, "level", "id")
	checkMonotonic(problems, "Houses", cfg.Houses, "priceCoins", "increasing")
	checkMonotonic(problems, "Houses", cfg.Houses, "petEquipSlots", "nonDecreasing")
	checkMonotonic(problems, "Houses", cfg.Houses, "campSlots", "nonDecreasing")
	checkMonotonic(problems, "Houses", cfg.Houses, "cartHours", "nonDecreasing")
	checkMonotonic(problems, "Houses", cfg.Houses, "machineMaxLevel", "increasing")
	checkMonotonic(problems, "Houses", cfg.Houses, "sellBonus", "nonDecreasing")

	-- 펫 · 코인 알 · 캠프
	checkShape(problems, "Pets", cfg.Pets, { rarities = "table", bagBonusZoneScale = "number", storageSlots = "number", tradable = "boolean" })
	if type(cfg.Pets) == "table" then
		checkList(problems, "Pets.rarities", cfg.Pets.rarities, 7, SHAPES.petRarity, nil, "rarity")
		checkMonotonic(problems, "Pets.rarities", cfg.Pets.rarities, "bagBonus", "increasing")
		checkMonotonic(problems, "Pets.rarities", cfg.Pets.rarities, "autoMinePower", "nonDecreasing")
		if type(cfg.Pets.rarities) == "table" then
			for i, r in cfg.Pets.rarities do
				if type(r) == "table" then
					if not rarityIds[r.rarity] then
						addProblem(problems, "Pets.rarities[%d]: rarity '%s' 가 Rarities 에 없다", i, tostring(r.rarity))
					end
					local rarityRow = cfg.Rarities[i]
					if type(rarityRow) == "table" and rarityRow.id ~= r.rarity then
						addProblem(problems, "Pets.rarities[%d]: 등급 순서가 Rarities 와 같아야 한다 (%s ≠ %s)", i, tostring(r.rarity), tostring(rarityRow.id))
					end
				end
			end
		end
	end
	checkShape(problems, "CoinEggs", cfg.CoinEggs, { pricesByZone = "table", odds = "table", luckTakesFromRarity = "string", showOddsBeforePurchase = "boolean" })
	if type(cfg.CoinEggs) == "table" then
		if type(cfg.CoinEggs.pricesByZone) == "table" then
			if #cfg.CoinEggs.pricesByZone ~= 8 then
				addProblem(problems, "CoinEggs.pricesByZone: 존마다 하나씩 8개여야 한다 (%d개)", #cfg.CoinEggs.pricesByZone)
			end
			for i = 2, #cfg.CoinEggs.pricesByZone do
				if cfg.CoinEggs.pricesByZone[i] <= cfg.CoinEggs.pricesByZone[i - 1] then
					addProblem(problems, "CoinEggs.pricesByZone: %d번째 가격이 앞 존보다 비싸야 한다", i)
				end
			end
		end
		checkOdds(problems, "CoinEggs.odds", cfg.CoinEggs.odds, rarityIds)
	end
	checkShape(problems, "Camp", cfg.Camp, { minRarity = "string", placedPetGivesBagBonus = "boolean", powerBasis = "string", minedOreGrade = "string", appliesSellMultiplier = "boolean" })
	if type(cfg.Camp) == "table" and type(cfg.Pets) == "table" and type(cfg.Pets.rarities) == "table" then
		local minRow: any = nil
		for _, r in cfg.Pets.rarities do
			if r.rarity == cfg.Camp.minRarity then
				minRow = r
			end
		end
		if minRow == nil then
			addProblem(problems, "Camp.minRarity: '%s' 가 Pets.rarities 에 없다", tostring(cfg.Camp.minRarity))
		else
			-- 캠프 최소 등급 이상만 자동 채광력이 있어야 한다
			local reached = false
			for _, r in cfg.Pets.rarities do
				if r.rarity == cfg.Camp.minRarity then
					reached = true
				end
				if reached and r.autoMinePower <= 0 then
					addProblem(problems, "Pets.rarities.%s: 캠프 배치 가능 등급(%s 이상)인데 autoMinePower 가 0 이다", tostring(r.rarity), tostring(cfg.Camp.minRarity))
				end
				if not reached and r.autoMinePower ~= 0 then
					addProblem(problems, "Pets.rarities.%s: 캠프 배치 불가 등급인데 autoMinePower 가 0 이 아니다", tostring(r.rarity))
				end
			end
		end
	end

	-- 랜덤 상자(스텝업)
	if type(cfg.StepUp) ~= "table" or type(cfg.StepUp.banners) ~= "table" then
		addProblem(problems, "StepUp.banners: 배너 목록이 없다")
	else
		checkShape(problems, "StepUp", cfg.StepUp, { displayName = "string", paidRandomItemName = "string", cycleRestartsAfterStep = "number", serverHoldsStep = "boolean" })
		checkList(problems, "StepUp.banners", cfg.StepUp.banners, 2, SHAPES.stepUpBanner, nil, "id")
		for bi, banner in cfg.StepUp.banners do
			local bp = string.format("StepUp.banners[%d]", bi)
			if type(banner) == "table" then
				if type(banner.odds) == "table" then
					checkOdds(problems, bp .. ".odds.Base", banner.odds.Base, rarityIds)
					checkOdds(problems, bp .. ".odds.Boosted", banner.odds.Boosted, rarityIds)
				else
					addProblem(problems, "%s.odds: 확률표가 없다", bp)
				end
				checkList(problems, bp .. ".steps", banner.steps, 5, SHAPES.stepUpStep, "step", "id")
				checkMonotonic(problems, bp .. ".steps", banner.steps, "priceRobux", "increasing")
				if type(banner.steps) == "table" then
					local pulls = 0
					local price = 0
					local lastUnit = 0
					for si, s in banner.steps do
						if type(s) == "table" and type(s.pulls) == "number" and type(s.priceRobux) == "number" then
							pulls += s.pulls
							price += s.priceRobux
							local unit = s.priceRobux / s.pulls
							if unit <= lastUnit then
								addProblem(problems, "%s.steps[%d]: 회당 단가(%s)가 앞 단계보다 비싸야 한다", bp, si, tostring(unit))
							end
							lastUnit = unit
							if s.oddsKey ~= "Base" and s.oddsKey ~= "Boosted" then
								addProblem(problems, "%s.steps[%d].oddsKey: Base 또는 Boosted 여야 한다 (%s)", bp, si, tostring(s.oddsKey))
							end
							if type(s.guarantee) == "table" then
								if not rarityIds[s.guarantee.minRarity] then
									addProblem(problems, "%s.steps[%d].guarantee.minRarity: '%s' 가 Rarities 에 없다", bp, si, tostring(s.guarantee.minRarity))
								end
								checkOdds(problems, string.format("%s.steps[%d].guarantee.odds", bp, si), s.guarantee.odds, rarityIds)
							end
						end
					end
					if pulls ~= banner.cyclePulls then
						addProblem(problems, "%s.cyclePulls: 단계 합 %d회와 다르다 (%s)", bp, pulls, tostring(banner.cyclePulls))
					end
					if price ~= banner.cyclePriceRobux then
						addProblem(problems, "%s.cyclePriceRobux: 단계 합 %d 와 다르다 (%s)", bp, price, tostring(banner.cyclePriceRobux))
					end
				end
				if type(banner.pity) == "table" then
					checkShape(problems, bp .. ".pity", banner.pity, { threshold = "number", minRarity = "string", resolvesTo = "string", countsAcrossSteps = "boolean", resetsOnMythicOrAbove = "boolean" })
					if not rarityIds[banner.pity.minRarity] then
						addProblem(problems, "%s.pity.minRarity: '%s' 가 Rarities 에 없다", bp, tostring(banner.pity.minRarity))
					end
				end
			end
		end
	end

	-- 상품
	checkList(problems, "GamePasses", cfg.GamePasses, 6, SHAPES.gamePass, nil, "id")
	checkList(problems, "DevProducts", cfg.DevProducts, nil, SHAPES.devProduct, nil, "id")
	if type(cfg.GamePasses) == "table" and type(cfg.DevProducts) == "table" and type(cfg.MachineBoosts) == "table" and type(cfg.StepUp) == "table" and type(cfg.StepUp.banners) == "table" then
		local products = collectProducts(cfg)
		local seenId: { [string]: boolean } = {}
		local seenAsset: { [string]: boolean } = {}
		for _, p in products do
			if type(p.id) == "string" then
				if seenId[p.id] then
					addProblem(problems, "상품 id '%s' 가 여러 곳에 있다", p.id)
				end
				seenId[p.id] = true
			end
			if type(p.priceRobux) ~= "number" or p.priceRobux <= 0 or p.priceRobux ~= math.floor(p.priceRobux) then
				addProblem(problems, "상품 %s: 가격은 양의 정수 로벅스여야 한다 (%s)", tostring(p.id), tostring(p.priceRobux))
			end
			if type(p.assetId) == "number" then
				if p.assetId == 0 then
					if requireProductIds then
						addProblem(problems, "상품 %s: assetId 가 0(미설정)이다", tostring(p.id))
					end
				else
					local key = (p.isGamePass and "pass:" or "product:") .. tostring(p.assetId)
					if seenAsset[key] then
						addProblem(problems, "상품 %s: assetId %s 가 다른 상품과 같다", tostring(p.id), tostring(p.assetId))
					end
					seenAsset[key] = true
				end
			end
		end
		for _, d in cfg.DevProducts do
			if type(d) == "table" and d.kind == "ConfirmedPurchase" and not rarityIds[d.rarity] then
				addProblem(problems, "DevProducts.%s: rarity '%s' 가 Rarities 에 없다", tostring(d.id), tostring(d.rarity))
			end
		end
	end
	checkShape(problems, "Policy", cfg.Policy, { showOddsBeforePurchase = "boolean", showPityRuleAndCounterAlways = "boolean", restrictedFallback = "string", serverRejectsRestrictedPaidRandom = "boolean", cachePolicyOnJoin = "boolean", koreaDisclosureRevenueThresholdKrw = "number", koreaDisclosureScopeConfirmed = "boolean", koreaDisclosureExternalCheckBeforeRevenue = "boolean" })
	checkShape(problems, "Business", cfg.Business, { developerShare = "number", devExUsdPerRobux = "number", mainPriceBandRobux = "table", passPriceBandRobux = "table", firstPurchaseRobux = "number", firstPurchaseProductIds = "table" })
	checkShape(problems, "Ads", cfg.Ads, { rewardedVideo = "table", forcedAds = "boolean" })

	-- 정책 불변 조건 (기획안 '로블록스 정책 준수' · '광고 비중', v0.2). 값이 바뀌면 법무팀 확인 없이 정책을 어기게 되므로 검사가 막는다.
	if type(cfg.Policy) == "table" then
		for _, key in { "showOddsBeforePurchase", "showPityRuleAndCounterAlways", "serverRejectsRestrictedPaidRandom" } do
			if cfg.Policy[key] ~= true then
				addProblem(problems, "Policy.%s: true 여야 한다(로블록스 유료 랜덤 아이템 정책)", key)
			end
		end
	end
	if type(cfg.CoinEggs) == "table" and cfg.CoinEggs.showOddsBeforePurchase ~= true then
		addProblem(problems, "CoinEggs.showOddsBeforePurchase: true 여야 한다(코인 알 확률도 구매 전에 공개한다)")
	end
	if type(cfg.Rules) == "table" and cfg.Rules.noRewardForLikes ~= true then
		addProblem(problems, "Rules.noRewardForLikes: true 여야 한다(좋아요를 대가로 주는 보상은 두지 않는다)")
	end
	if type(cfg.Ads) == "table" then
		if cfg.Ads.forcedAds ~= false then
			addProblem(problems, "Ads.forcedAds: false 여야 한다(강제 노출 광고는 넣지 않는다)")
		end
		local rv = cfg.Ads.rewardedVideo
		if type(rv) == "table" then
			checkShape(problems, "Ads.rewardedVideo", rv, { enabledAtLaunch = "boolean", minAge = "number", hiddenBelowMinAge = "boolean", optionalOnly = "boolean", boostDurationMinutes = "number", boostCoinMultiplier = "number", dailyLimit = "number" })
			if rv.enabledAtLaunch ~= false then
				addProblem(problems, "Ads.rewardedVideo.enabledAtLaunch: false 여야 한다(출시 빌드에는 광고를 넣지 않는다). 출시 후에 넣기로 정하면 이 검사와 값을 함께 바꾼다")
			end
			if type(rv.minAge) == "number" and rv.minAge < 13 then
				addProblem(problems, "Ads.rewardedVideo.minAge: 13 이상이어야 한다(만 13세 미만에게는 보상형 광고를 보여 주지 않는다)")
			end
			if rv.hiddenBelowMinAge ~= true then
				addProblem(problems, "Ads.rewardedVideo.hiddenBelowMinAge: true 여야 한다(만 13세 미만에게는 광고 버튼 자체를 숨긴다)")
			end
			if rv.optionalOnly ~= true then
				addProblem(problems, "Ads.rewardedVideo.optionalOnly: true 여야 한다(선택형으로만 둔다)")
			end
		end
	end

	-- 환생 · 심연 · 시즌 · 라이브 운영
	checkShape(problems, "Rebirth", cfg.Rebirth, { stars = "table", tokensPerRebirth = "number", sellBonusPerStar = "number", sellBonusPerMerchantLevel = "number", beyondTable = "table", feeRule = "table", resets = "table", keeps = "table", tokenTree = "table", display = "table" })
	if type(cfg.Rebirth) == "table" then
		checkList(problems, "Rebirth.stars", cfg.Rebirth.stars, 10, SHAPES.rebirthStar, "star", nil)
		checkMonotonic(problems, "Rebirth.stars", cfg.Rebirth.stars, "requiredZone", "nonDecreasing")
		checkMonotonic(problems, "Rebirth.stars", cfg.Rebirth.stars, "requiredAbyssFloor", "nonDecreasing")
		checkMonotonic(problems, "Rebirth.stars", cfg.Rebirth.stars, "costCoins", "increasing")
		checkMonotonic(problems, "Rebirth.stars", cfg.Rebirth.stars, "cumulativeSellMultiplier", "increasing")
		checkList(problems, "Rebirth.tokenTree", cfg.Rebirth.tokenTree, 6, SHAPES.tokenNode, nil, "id")
		if type(cfg.Rebirth.tokenTree) == "table" then
			for i, n in cfg.Rebirth.tokenTree do
				if type(n) == "table" then
					if type(n.maxLevel) == "number" and n.maxLevel <= 0 then
						addProblem(problems, "Rebirth.tokenTree[%d].maxLevel: 1 이상이어야 한다", i)
					end
					if type(n.tokensPerLevel) == "number" and n.tokensPerLevel <= 0 then
						addProblem(problems, "Rebirth.tokenTree[%d].tokensPerLevel: 1 이상이어야 한다", i)
					end
				end
			end
		end
		if type(cfg.Rebirth.display) == "table" and type(cfg.Rebirth.display.tagTiers) == "table" then
			checkMonotonic(problems, "Rebirth.display.tagTiers", cfg.Rebirth.display.tagTiers, "minStar", "decreasing")
		else
			addProblem(problems, "Rebirth.display.tagTiers: ★ 구간별 색 목록이 없다")
		end
		if type(cfg.Rebirth.stars) == "table" and type(cfg.Zones) == "table" then
			for i, s in cfg.Rebirth.stars do
				if type(s) == "table" and type(s.requiredZone) == "number" and (s.requiredZone < 1 or s.requiredZone > #cfg.Zones) then
					addProblem(problems, "Rebirth.stars[%d].requiredZone: 존 번호가 범위를 벗어났다 (%s)", i, tostring(s.requiredZone))
				end
			end
		end
	end
	checkShape(problems, "Abyss", cfg.Abyss, { unlockZone = "number", recordedOnAccount = "boolean", perFloor = "table", oresToClearFloor = "number", pickaxeEnhancement = "table", crystal = "table", paletteChangeEveryFloors = "number", leaderboards = "table" })
	checkShape(problems, "Season", cfg.Season, { durationWeeks = "number", tiers = "number", tracks = "table", premiumProductId = "string", premiumRewards = "table", xpSources = "table" })
	if type(cfg.Season) == "table" and type(cfg.DevProducts) == "table" then
		local ok = false
		for _, d in cfg.DevProducts do
			if d.id == cfg.Season.premiumProductId then
				ok = true
			end
		end
		if not ok then
			addProblem(problems, "Season.premiumProductId: '%s' 가 DevProducts 에 없다", tostring(cfg.Season.premiumProductId))
		end
	end
	checkShape(problems, "LiveOps", cfg.LiveOps, { dailyQuests = "table", weeklyQuests = "table", weeklyAbyssRankingRewards = "boolean", event = "table", seasonEveryWeeks = "number", newZoneEveryWeeks = "table", questRewardKinds = "table" })
	checkShape(problems, "Retention", cfg.Retention, { attendance = "table", playtimeRewardMinutes = "table", offlineCartSource = "string", groupJoinSellBonus = "number", zoneQuests = "table", codex = "table", leaderboards = "table", codes = "table" })
	if type(cfg.Retention) == "table" then
		local minutes: { any } = {}
		if type(cfg.Retention.playtimeRewardMinutes) == "table" then
			for _, m in cfg.Retention.playtimeRewardMinutes do
				table.insert(minutes, { v = m })
			end
		end
		checkMonotonic(problems, "Retention.playtimeRewardMinutes", minutes, "v", "increasing")
	end
	checkShape(problems, "Tutorial", cfg.Tutorial, { rewardCoins = "number", startingPets = "table", arrowToFirstOre = "boolean" })

	-- 첫 15분 · 벤치마크
	checkShape(problems, "First15", cfg.First15, { durationMinutes = "number", testGate = "table", milestones = "table" })
	if type(cfg.First15) == "table" then
		checkList(problems, "First15.milestones", cfg.First15.milestones, 6, SHAPES.milestone, "step", "id")
		checkMonotonic(problems, "First15.milestones", cfg.First15.milestones, "minute", "nonDecreasing")
		if type(cfg.First15.milestones) == "table" then
			local productIds: { [string]: boolean } = {}
			if type(cfg.GamePasses) == "table" and type(cfg.DevProducts) == "table" and type(cfg.MachineBoosts) == "table" and type(cfg.StepUp) == "table" and type(cfg.StepUp.banners) == "table" then
				for _, p in collectProducts(cfg) do
					productIds[p.id] = true
				end
			end
			for i, m in cfg.First15.milestones do
				if type(m) == "table" then
					local p = string.format("First15.milestones[%d]", i)
					if type(m.minute) == "number" and type(cfg.First15.durationMinutes) == "number" and m.minute > cfg.First15.durationMinutes then
						addProblem(problems, "%s.minute: 첫 15분(%s) 안이어야 한다 (%s)", p, tostring(cfg.First15.durationMinutes), tostring(m.minute))
					end
					if m.showProductId ~= nil and not productIds[m.showProductId] then
						addProblem(problems, "%s.showProductId: 상품 id '%s' 가 없다", p, tostring(m.showProductId))
					end
					if type(m.buy) == "table" then
						local list: any = nil
						if m.buy.kind == "Pickaxe" then
							list = cfg.Pickaxes
						elseif m.buy.kind == "Bag" then
							list = cfg.Bags
						elseif m.buy.kind == "Machine" then
							list = cfg.Houses
						end
						if list == nil then
							addProblem(problems, "%s.buy.kind: Pickaxe, Bag, Machine 중 하나여야 한다 (%s)", p, tostring(m.buy.kind))
						elseif m.buy.kind ~= "Machine" and (type(m.buy.tier) ~= "number" or type(list) ~= "table" or list[m.buy.tier] == nil) then
							addProblem(problems, "%s.buy.tier: %s 표에 없는 단계다 (%s)", p, tostring(m.buy.kind), tostring(m.buy.tier))
						end
					end
					if m.requiresZone ~= nil and (type(cfg.Zones) ~= "table" or cfg.Zones[m.requiresZone] == nil) then
						addProblem(problems, "%s.requiresZone: 없는 존이다 (%s)", p, tostring(m.requiresZone))
					end
				end
			end
		end
	end
	checkShape(problems, "Benchmarks", cfg.Benchmarks, { tripModel = "table", tripSeconds = "table", zoneStayMinutes = "table", pacing = "table", rebirthHours = "table", profiles = "table", f2pZoneEntry = "table" })
	if type(cfg.Benchmarks) == "table" then
		checkList(problems, "Benchmarks.f2pZoneEntry", cfg.Benchmarks.f2pZoneEntry, 8, SHAPES.f2pEntry, "zone", nil)
		for _, field in { "pickaxe", "bag", "house", "machineLevel", "strPlusSpd", "capacityKg", "eggsHatched" } do
			checkMonotonic(problems, "Benchmarks.f2pZoneEntry", cfg.Benchmarks.f2pZoneEntry, field, "nonDecreasing")
		end
		if type(cfg.Benchmarks.pacing) == "table" and type(cfg.Benchmarks.pacing.finalPortalMinutes) == "table" then
			local f = cfg.Benchmarks.pacing.finalPortalMinutes
			if not (type(f.f2p) == "number" and type(f.light) == "number" and type(f.heavy) == "number" and f.f2p > f.light and f.light > f.heavy) then
				addProblem(problems, "Benchmarks.pacing.finalPortalMinutes: 무과금 > 라이트 > 헤비 순으로 느려야 한다")
			end
		else
			addProblem(problems, "Benchmarks.pacing.finalPortalMinutes: 없다")
		end
	end

	-- 로드맵 · 단계 스위치
	checkShape(problems, "Roadmap", cfg.Roadmap, { phases = "table", scheduleFallback = "table" })
	checkShape(problems, "Rollout", cfg.Rollout, { currentPhase = "string" })
	if type(cfg.Roadmap) == "table" then
		checkList(problems, "Roadmap.phases", cfg.Roadmap.phases, 5, SHAPES.phase, "index", "id")
		checkMonotonic(problems, "Roadmap.phases", cfg.Roadmap.phases, "weekFrom", "increasing")
		checkMonotonic(problems, "Roadmap.phases", cfg.Roadmap.phases, "maxZone", "nonDecreasing")
		checkMonotonic(problems, "Roadmap.phases", cfg.Roadmap.phases, "maxStar", "nonDecreasing")
		if type(cfg.Roadmap.phases) == "table" then
			local seenFeature: { [string]: boolean } = {}
			local currentFound = type(cfg.Rollout) == "table" and cfg.Rollout.currentPhase == nil
			for i, ph in cfg.Roadmap.phases do
				if type(ph) == "table" then
					if type(ph.weekFrom) == "number" and type(ph.weekTo) == "number" and ph.weekTo < ph.weekFrom then
						addProblem(problems, "Roadmap.phases[%d]: weekTo 가 weekFrom 보다 앞이다", i)
					end
					if type(ph.maxZone) == "number" and type(cfg.Zones) == "table" and (ph.maxZone < 1 or ph.maxZone > #cfg.Zones) then
						addProblem(problems, "Roadmap.phases[%d].maxZone: 존 번호가 범위를 벗어났다 (%s)", i, tostring(ph.maxZone))
					end
					if type(ph.features) == "table" then
						for _, f in ph.features do
							if seenFeature[f] then
								addProblem(problems, "Roadmap.phases[%d]: 기능 '%s' 가 여러 단계에 있다", i, tostring(f))
							end
							seenFeature[f] = true
						end
					end
					if type(cfg.Rollout) == "table" and ph.id == cfg.Rollout.currentPhase then
						currentFound = true
					end
				end
			end
			if not currentFound then
				addProblem(problems, "Rollout.currentPhase: '%s' 가 Roadmap.phases 에 없다", tostring(cfg.Rollout and cfg.Rollout.currentPhase))
			end
			-- 첫 15분 마일스톤이 요구하는 기능은 로드맵에 있어야 한다
			if type(cfg.First15) == "table" and type(cfg.First15.milestones) == "table" then
				for i, m in cfg.First15.milestones do
					if type(m) == "table" and m.feature ~= nil and not seenFeature[m.feature] then
						addProblem(problems, "First15.milestones[%d].feature: '%s' 가 Roadmap 기능 목록에 없다", i, tostring(m.feature))
					end
				end
			end
		end
	end

end

-- ===========================================================================
-- 6. 계획 4.6 새 검사
-- ===========================================================================

-- 모르는 필드 이름을 막는다(오타가 조용히 무시되지 않게). allowed 는 { 이름 = true }.
local function checkFields(problems: { string }, path: string, value: any, allowed: { [string]: boolean })
	if type(value) ~= "table" then
		return
	end
	local unknown: { string } = {}
	for k in value do
		if allowed[k] ~= true then
			table.insert(unknown, tostring(k))
		end
	end
	table.sort(unknown)
	for _, k in unknown do
		addProblem(problems, "%s.%s: 모르는 필드다", path, k)
	end
end

-- 문구 키 형식: '영역.이름' 소문자·숫자·밑줄·점 (UI 스펙 §8.1)
local function isKeyFormat(key: any): boolean
	return type(key) == "string" and string.match(key, "^[a-z][a-z0-9_]*%.[a-z0-9_%.]*[a-z0-9_]$") ~= nil
end

local function isPathFormat(path: any): boolean
	if type(path) ~= "string" or path == "" then
		return false
	end
	for part in string.gmatch(path .. ".", "([^%.]*)%.") do
		if part == "" or string.find(part, "[^%w_]") ~= nil then
			return false
		end
	end
	return true
end

-- 경로 규칙(계획 4.6): ① 정적 경로는 템플릿에 실제로 있고 끝이 number
-- ② 딕셔너리 경로는 Stats.OreCounts.<Config.Ores 의 id> 만 (템플릿의 OreCounts = {} 는 빈 표라 ①로는 검사할 수 없다)
local function checkTemplatePath(problems: { string }, label: string, path: any, template: any, oreIds: { [string]: boolean })
	if not isPathFormat(path) then
		addProblem(problems, "%s: 경로 형식이 아니다 (%s)", label, tostring(path))
		return
	end
	local oreId = string.match(path, "^Stats%.OreCounts%.([%w_]+)$")
	if oreId ~= nil then
		if not oreIds[oreId] then
			addProblem(problems, "%s: '%s' 는 Config.Ores 의 id 가 아니다 (딕셔너리 경로는 Stats.OreCounts.<광석 id> 만 쓸 수 있다)", label, oreId)
		end
		return
	end
	if type(template) ~= "table" then
		return -- 템플릿이 없는 것은 한 번만 따로 알린다
	end
	local node: any = template
	local walked = ""
	for part in string.gmatch(path, "[^%.]+") do
		if type(node) ~= "table" then
			addProblem(problems, "%s: '%s' 는 템플릿에 없다 ('%s' 가 표가 아니다)", label, path, walked)
			return
		end
		node = node[part]
		walked = if walked == "" then part else walked .. "." .. part
		if node == nil then
			addProblem(problems, "%s: '%s' 는 템플릿에 없다 ('%s' 가 없다)", label, path, walked)
			return
		end
	end
	if type(node) ~= "number" then
		addProblem(problems, "%s: '%s' 는 숫자 칸이 아니다 (%s)", label, path, type(node))
	end
end

local STEP_FIELDS = { id = true, check = true, reward = true, text = true, guide = true, skip = true, side = true, after = true }
local CHECK_FIELDS = { path = true, atLeast = true }
local TEXT_FIELDS = { key = true, altKey = true, altWhenOff = true }
local GUIDE_FIELDS = { kind = true, band = true, ore = true, tab = true, tier = true, fallbackKey = true }
local SIDE_FIELDS = { requires = true, key = true, resolver = true, params = true }
local AFTER_FIELDS = { kind = true }
local GUIDE_TABS = { pickaxe = true, bag = true }

-- 목표 표 하나(9단계 또는 14단계)를 검사한다.
local function checkObjectives(problems: { string }, label: string, steps: any, cfg: any, template: any, names: any, oreIds: { [string]: boolean })
	if type(steps) ~= "table" or #steps == 0 then
		addProblem(problems, "%s: 목표 표가 비었거나 목록이 아니다", label)
		return
	end
	local bandIds = idSet(cfg.DepthBands)
	local seen: { [string]: boolean } = {}
	local sum = 0
	for i, step in steps do
		local p = string.format("%s[%d]", label, i)
		if type(step) ~= "table" then
			addProblem(problems, "%s: 단계가 표가 아니다", p)
			continue
		end
		checkShape(problems, p, step, { id = "string", check = "table", reward = "number", text = "table", guide = "table", skip = "table?", side = "table?", after = "table?" })
		checkFields(problems, p, step, STEP_FIELDS)
		local id = step.id
		if type(id) == "string" then
			if string.match(id, "^[a-z][a-z0-9_]*$") == nil then
				addProblem(problems, "%s.id: 소문자·숫자·밑줄이어야 한다 (%s)", p, id)
			end
			if seen[id] then
				addProblem(problems, "%s: id '%s' 가 중복된다", p, id)
			end
			seen[id] = true
		end
		if type(step.reward) == "number" then
			if step.reward < 0 or step.reward ~= math.floor(step.reward) then
				addProblem(problems, "%s.reward: 0 이상의 정수여야 한다 (%s)", p, tostring(step.reward))
			else
				sum += step.reward
			end
		end
		-- 판정 · 건너뛰기: 경로 규칙
		for _, field in { "check", "skip" } do
			local c = step[field]
			if c ~= nil then
				local cp = p .. "." .. field
				checkShape(problems, cp, c, { path = "string", atLeast = "number" })
				checkFields(problems, cp, c, CHECK_FIELDS)
				if type(c) == "table" and c.path ~= nil then
					checkTemplatePath(problems, cp .. ".path", c.path, template, oreIds)
				end
			end
		end
		-- 문구
		local text = step.text
		if type(text) == "table" then
			local tp = p .. ".text"
			checkShape(problems, tp, text, { key = "string", altKey = "string?", altWhenOff = "string?" })
			checkFields(problems, tp, text, TEXT_FIELDS)
			if type(text.key) == "string" then
				if not isKeyFormat(text.key) then
					addProblem(problems, "%s.key: '영역.이름' 소문자 형식이어야 한다 (%s)", tp, text.key)
				elseif type(id) == "string" and text.key ~= "obj." .. id then
					addProblem(problems, "%s.key: 'obj.%s' 여야 한다 (%s)", tp, id, text.key)
				end
			end
			if (text.altKey == nil) ~= (text.altWhenOff == nil) then
				addProblem(problems, "%s: altKey 와 altWhenOff 는 함께 있거나 함께 없어야 한다", tp)
			end
			if type(text.altKey) == "string" then
				if not isKeyFormat(text.altKey) then
					addProblem(problems, "%s.altKey: '영역.이름' 소문자 형식이어야 한다 (%s)", tp, text.altKey)
				elseif type(id) == "string" and text.altKey ~= "obj." .. id .. ".coins" then
					addProblem(problems, "%s.altKey: 'obj.%s.coins' 여야 한다 (%s)", tp, id, text.altKey)
				end
			end
			if text.altWhenOff ~= nil and (type(text.altWhenOff) ~= "string" or names.Package[text.altWhenOff] == nil) then
				addProblem(problems, "%s.altWhenOff: Names.Package 에 없는 패키지 id 다 (%s)", tp, tostring(text.altWhenOff))
			end
		end
		-- 안내
		local guide = step.guide
		if type(guide) == "table" then
			local gp = p .. ".guide"
			checkShape(problems, gp, guide, { kind = "string", band = "string?", ore = "string?", tab = "string?", tier = "number?", fallbackKey = "string?" })
			checkFields(problems, gp, guide, GUIDE_FIELDS)
			if type(guide.kind) == "string" and names.GuideKind[guide.kind] == nil then
				addProblem(problems, "%s.kind: Names.GuideKind 에 없는 안내 종류다 (%s)", gp, guide.kind)
			end
			if guide.band ~= nil and not bandIds[guide.band] then
				addProblem(problems, "%s.band: Config.DepthBands 에 없는 구역 id 다 (%s)", gp, tostring(guide.band))
			end
			if guide.ore ~= nil and not oreIds[guide.ore] then
				addProblem(problems, "%s.ore: Config.Ores 에 없는 광석 id 다 (%s)", gp, tostring(guide.ore))
			end
			if guide.tab ~= nil and not GUIDE_TABS[guide.tab] then
				addProblem(problems, "%s.tab: pickaxe 또는 bag 이어야 한다 (%s)", gp, tostring(guide.tab))
			end
			if type(guide.tier) == "number" then
				local list: any = nil
				if guide.tab == "bag" then
					list = cfg.Bags
				elseif guide.tab == "pickaxe" then
					list = cfg.Pickaxes
				end
				if guide.tier < 1 or guide.tier ~= math.floor(guide.tier) or (type(list) == "table" and list[guide.tier] == nil) then
					addProblem(problems, "%s.tier: 표에 있는 단계 번호여야 한다 (%s)", gp, tostring(guide.tier))
				end
			end
		end
		-- 보조 줄
		local side = step.side
		if side ~= nil then
			local sp = p .. ".side"
			checkShape(problems, sp, side, { requires = "string", key = "string", resolver = "string?", params = "table?" })
			checkFields(problems, sp, side, SIDE_FIELDS)
			if type(side) == "table" then
				if type(side.requires) == "string" and names.Package[side.requires] == nil then
					addProblem(problems, "%s.requires: Names.Package 에 없는 패키지 id 다 (%s)", sp, side.requires)
				end
				if type(side.key) == "string" and (not isKeyFormat(side.key) or string.sub(side.key, 1, 9) ~= "obj.side.") then
					addProblem(problems, "%s.key: 'obj.side.<이름>' 형식이어야 한다 (%s)", sp, side.key)
				end
			end
		end
		-- 모든 단계를 마친 뒤의 안내
		local after = step.after
		if after ~= nil then
			local ap = p .. ".after"
			checkShape(problems, ap, after, { kind = "string" })
			checkFields(problems, ap, after, AFTER_FIELDS)
			if type(after) == "table" and type(after.kind) == "string" and names.GuideKind[after.kind] == nil then
				addProblem(problems, "%s.kind: Names.GuideKind 에 없는 안내 종류다 (%s)", ap, after.kind)
			end
		end
	end
	if type(cfg.Tutorial) == "table" and type(cfg.Tutorial.rewardCoins) == "number" and sum ~= cfg.Tutorial.rewardCoins then
		addProblem(problems, "%s: 보상 합이 %s 인데 Tutorial.rewardCoins 는 %s 다", label, tostring(sum), tostring(cfg.Tutorial.rewardCoins))
	end
end

-- 공개 Play 표의 형태
local function checkPublicPlay(problems: { string }, cfg: any)
	local play = cfg.Play
	checkShape(problems, "Play", play, { Mining = "table", Sell = "table", Bag = "table", Objectives = "table", Settings = "table", Feel = "table", Fx = "table", Ui = "table", Analytics = "table" })
	if type(play) ~= "table" then
		return
	end
	checkShape(problems, "Play.Mining", play.Mining, { keepaliveInterval = "number", minResend = "number", retargetDelay = "number", targetHz = "number", hysteresisStuds = "number", aimForgivenessStuds = "number", assistHalfAngleDeg = "number", assistAngleWeight = "number", assistForMouse = "boolean", othersPenaltyStuds = "number", othersPenaltySeconds = "number", hitBroadcastRadius = "number", faceTurnDegPerSec = "number" })
	checkShape(problems, "Play.Sell", play.Sell, { rangeStuds = "number" })
	checkShape(problems, "Play.Bag", play.Bag, { kgDecimals = "number", capacityDecimals = "number", epsilon = "number" })
	checkShape(problems, "Play.Feel", play.Feel, { predictedImpact = "boolean", hitStopMaxMs = "number", matchWindowMs = "number" })
	checkShape(problems, "Play.Fx", play.Fx, { oneHitFullCount = "number", debrisPool = "number", floatTextPool = "number", maxLiveFx = "number", lowFxParticleScale = "number" })
	checkShape(problems, "Play.Ui", play.Ui, { touchMinDp = "number", bagWarnAt = "number", bagHeavyAt = "number", slowChipMinPct = "number", depthMidFrom = "number", depthDeepFrom = "number", toastSeconds = "number", bannerSeconds = "number", toastMax = "number", toastDedupe = "number", countMin = "number", countMax = "number", guideNearHide = "number", metersPerStud = "number", edgeFps = "number", buyTimeoutSeconds = "number", loadingMinSeconds = "number", loadingSlowSeconds = "number", sellLockSeconds = "number", shopStallRange = "number", settingsDebounceSeconds = "number", netBufferMax = "number" })
	checkShape(problems, "Play.Analytics", play.Analytics, { enabled = "boolean", shopFunnel = "string", f5Lines = "boolean" })
end

-- Play.Settings: 키 = Names.Setting, 값은 SettingsSet 검증기가 받는 정수 0~9 안, 기본값은 범위 안
local function checkPlaySettings(problems: { string }, cfg: any, names: any)
	local settings = if type(cfg.Play) == "table" then cfg.Play.Settings else nil
	checkShape(problems, "Play.Settings", settings, { maxKeys = "number", keys = "table" })
	if type(settings) ~= "table" or type(settings.keys) ~= "table" then
		return
	end
	local count = 0
	for _, key in sortedKeys(settings.keys) do
		count += 1
		local row = settings.keys[key]
		local p = "Play.Settings.keys." .. key
		if names.Setting[key] == nil then
			addProblem(problems, "%s: Names.Setting 에 없는 설정 키다", p)
		end
		checkShape(problems, p, row, { min = "number", max = "number", default = "number" })
		if type(row) == "table" and type(row.min) == "number" and type(row.max) == "number" and type(row.default) == "number" then
			if row.min ~= math.floor(row.min) or row.max ~= math.floor(row.max) or row.default ~= math.floor(row.default) then
				addProblem(problems, "%s: min · max · default 는 정수여야 한다", p)
			end
			if row.min < 0 or row.max > 9 or row.min > row.max then
				addProblem(problems, "%s: 0 <= min <= max <= 9 여야 한다 (%s ~ %s)", p, tostring(row.min), tostring(row.max))
			end
			if row.default < row.min or row.default > row.max then
				addProblem(problems, "%s.default: 범위 안이어야 한다 (%s, %s ~ %s)", p, tostring(row.default), tostring(row.min), tostring(row.max))
			end
		end
	end
	for name in names.Setting do
		if settings.keys[name] == nil then
			addProblem(problems, "Play.Settings.keys: Names.Setting 의 '%s' 행이 없다", name)
		end
	end
	if type(settings.maxKeys) == "number" and count > settings.maxKeys then
		addProblem(problems, "Play.Settings.keys: 키가 %d개로 maxKeys(%s)를 넘는다", count, tostring(settings.maxKeys))
	end
end

-- 패키지 모듈의 형태: 이름이 Names.Package 의 id, enabled 가 boolean (사다리는 id 와 steps 도)
local function checkPackages(problems: { string }, cfg: any, names: any)
	local packages = cfg.Package
	if type(packages) ~= "table" then
		addProblem(problems, "Package: 표가 없다")
		return
	end
	local ids: { string } = {}
	for id in packages do
		table.insert(ids, tostring(id))
	end
	table.sort(ids)
	for _, id in ids do
		local pkg = packages[id]
		local p = "Package." .. id
		if names.Package[id] == nil then
			addProblem(problems, "%s: Names.Package 에 없는 패키지 id 다", p)
		end
		if type(pkg) ~= "table" then
			addProblem(problems, "%s: 패키지 모듈이 표를 돌려주지 않았다", p)
		else
			if type(pkg.enabled) ~= "boolean" then
				addProblem(problems, "%s.enabled: boolean 이어야 한다", p)
			end
			if id == "ObjectiveLadder" then
				if pkg.id ~= "Ladder14" then
					addProblem(problems, "%s.id: 'Ladder14' 여야 한다 (%s)", p, tostring(pkg.id))
				end
				if type(pkg.steps) ~= "table" then
					addProblem(problems, "%s.steps: 목표 단계 목록이 없다", p)
				end
			end
		end
	end
end

-- 표 안의 숫자·문자열·불린 칸(잎) 이름을 모은다.
local function collectLeafNames(value: any, out: { [string]: boolean }, depth: number)
	if type(value) ~= "table" or depth > 8 then
		return
	end
	for k, v in value do
		if type(v) == "table" then
			collectLeafNames(v, out, depth + 1)
		elseif type(k) == "string" then
			out[k] = true
		end
	end
end

-- 공개 Play 표에 서버 전용 표의 칸 이름이 하나라도 있으면 막는다(클라이언트가 읽지 않는 판정 상수는 서버 전용 표에만, PR-06).
local function scanServerOnlyNames(problems: { string }, path: string, value: any, serverNames: { [string]: boolean }, depth: number)
	if type(value) ~= "table" or depth > 8 then
		return
	end
	for k, v in value do
		if type(v) == "table" then
			scanServerOnlyNames(problems, path .. "." .. tostring(k), v, serverNames, depth + 1)
		elseif type(k) == "string" and serverNames[k] then
			addProblem(problems, "%s.%s: 서버 전용 표(Server.Tables.Play)의 칸 이름이다. 클라이언트가 읽지 않는 판정 상수는 공개 Config 에 두지 않는다", path, k)
		end
	end
end

-- 서버 전용 Play 표의 형태와 상한 (상한은 계획 4.6 값 주변의 안전 범위다. 바꾸려면 이 표와 config-notes.md 9절을 함께 고친다)
local function checkServerPlay(problems: { string }, play: any, cfg: any)
	local label = "Server.Tables.Play"
	checkShape(problems, label, play, { Mining = "table", Nodes = "table", Sell = "table", Respawn = "table", Economy = "table", Bag = "table", Tutorial = "table" })
	if type(play) ~= "table" then
		return
	end
	local function num(path: string, value: any, low: number, high: number, integer: boolean?)
		if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
			addProblem(problems, "%s: 유한한 숫자여야 한다 (%s)", path, tostring(value))
		elseif value < low or value > high then
			addProblem(problems, "%s: %s ~ %s 안이어야 한다 (%s)", path, tostring(low), tostring(high), tostring(value))
		elseif integer == true and value ~= math.floor(value) then
			addProblem(problems, "%s: 정수여야 한다 (%s)", path, tostring(value))
		end
	end
	local mining = play.Mining
	if type(mining) == "table" then
		num(label .. ".Mining.keepaliveTimeout", mining.keepaliveTimeout, 0.5, 10)
		num(label .. ".Mining.firstSwingDelay", mining.firstSwingDelay, 0, 1)
		num(label .. ".Mining.joinHitDelay", mining.joinHitDelay, 0.1, 2)
		num(label .. ".Mining.maxCatchup", mining.maxCatchup, 1, 2, true)
		if mining.rewardMode ~= "LastHit" and mining.rewardMode ~= "MostDamage" then
			addProblem(problems, "%s.Mining.rewardMode: LastHit 또는 MostDamage 여야 한다 (%s)", label, tostring(mining.rewardMode))
		end
		local interval = if type(cfg.Play) == "table" and type(cfg.Play.Mining) == "table" then cfg.Play.Mining.keepaliveInterval else nil
		if type(interval) == "number" and type(mining.keepaliveTimeout) == "number" and mining.keepaliveTimeout <= interval then
			addProblem(problems, "%s.Mining.keepaliveTimeout: 클라이언트 재전송 간격 Play.Mining.keepaliveInterval(%s)보다 길어야 한다 (%s)", label, tostring(interval), tostring(mining.keepaliveTimeout))
		end
	end
	local nodes = play.Nodes
	if type(nodes) == "table" then
		num(label .. ".Nodes.respawnTick", nodes.respawnTick, 0.05, 1)
		num(label .. ".Nodes.respawnBlockRadius", nodes.respawnBlockRadius, 0, 6)
		num(label .. ".Nodes.respawnRetry", nodes.respawnRetry, 0.25, 5)
		num(label .. ".Nodes.respawnMaxDefer", nodes.respawnMaxDefer, 0, 10)
		num(label .. ".Nodes.spawnBatch", nodes.spawnBatch, 1, 50, true)
		num(label .. ".Nodes.maxNodes", nodes.maxNodes, 1, 1000, true)
		num(label .. ".Nodes.brokenLinger", nodes.brokenLinger, 0, 2)
	end
	if type(play.Sell) == "table" then
		num(label .. ".Sell.cooldownSeconds", play.Sell.cooldownSeconds, 0.1, 2)
	end
	local respawn = play.Respawn
	if type(respawn) == "table" then
		if respawn.mode ~= "DeathPoint" and respawn.mode ~= "Spawn" then
			addProblem(problems, "%s.Respawn.mode: DeathPoint 또는 Spawn 이어야 한다 (%s)", label, tostring(respawn.mode))
		end
		num(label .. ".Respawn.stuckRadius", respawn.stuckRadius, 0, 20)
		num(label .. ".Respawn.stuckWindowSeconds", respawn.stuckWindowSeconds, 5, 600)
		num(label .. ".Respawn.stuckSearchRadius", respawn.stuckSearchRadius, 5, 100)
	end
	if type(play.Economy) == "table" then
		num(label .. ".Economy.maxCoins", play.Economy.maxCoins, 1, 9007199254740992, true)
	end
	if type(play.Bag) == "table" and type(play.Bag.deathDropsBag) ~= "boolean" then
		addProblem(problems, "%s.Bag.deathDropsBag: boolean 이어야 한다 (%s)", label, type(play.Bag.deathDropsBag))
	end
	if type(play.Tutorial) == "table" then
		num(label .. ".Tutorial.guideRefreshSeconds", play.Tutorial.guideRefreshSeconds, 0.5, 10)
		num(label .. ".Tutorial.guideMoveEpsilon", play.Tutorial.guideMoveEpsilon, 0, 20)
	end
end

-- 계획 4.6 의 새 검사 본체
local function runPlanChecks(cfg: any, template: any, problems: { string })
	local names = getNames()
	if type(template) ~= "table" then
		addProblem(problems, "템플릿 없음: validate(cfg, template) 의 template 이 표가 아니다 (ProfileTemplate.get() 을 넘겨라)")
	else
		local stats = template.Stats
		if type(stats) ~= "table" or type(stats.OreCounts) ~= "table" then
			addProblem(problems, "템플릿: Stats.OreCounts 표가 없다 (딕셔너리 경로 Stats.OreCounts.<id> 의 부모)")
		end
	end
	local oreIds = idSet(cfg.Ores)
	checkPublicPlay(problems, cfg)
	checkPlaySettings(problems, cfg, names)
	checkObjectives(problems, "Play.Objectives", if type(cfg.Play) == "table" then cfg.Play.Objectives else nil, cfg, template, names, oreIds)
	local ladder = if type(cfg.Package) == "table" then cfg.Package.ObjectiveLadder else nil
	if type(ladder) == "table" then
		checkObjectives(problems, "Package.ObjectiveLadder.steps", ladder.steps, cfg, template, names, oreIds)
	end
	checkPackages(problems, cfg, names)
	-- 서버 전용 Play 표(서버에서만 있다)
	local okPlay, play = pcall(getServerPlay)
	if not okPlay then
		addProblem(problems, "Server.Tables.Play: 불러오지 못했다 (%s)", tostring(play))
	else
		checkServerPlay(problems, play, cfg)
		local serverNames: { [string]: boolean } = {}
		collectLeafNames(play, serverNames, 0)
		scanServerOnlyNames(problems, "Play", cfg.Play, serverNames, 0)
	end
end

-- 문제가 없으면 빈 목록을 돌려준다. 설정 표의 구조가 크게 어긋나 검사 도중 오류가 나도 목록의 한 줄로 돌려준다.
-- cfg: 검사할 설정 표(보통 Config, 밸런스 패치 후보도 된다). template: ProfileTemplate.get() 의 값(호출하는 쪽이 넘긴다).
function ConfigCheck.validate(cfg: any, template: any, options: ValidateOptions?): { string }
	local problems: { string } = {}
	if type(cfg) ~= "table" then
		addProblem(problems, "검사할 설정 표가 없다 (cfg 가 표가 아니다)")
		return problems
	end
	local requireProductIds = options ~= nil and options.requireProductIds == true
	local ok, err = pcall(runValidate, cfg, requireProductIds, problems)
	if not ok then
		addProblem(problems, "검사 도중 오류가 났다(설정 표의 구조가 크게 어긋났을 수 있다): %s", tostring(err))
	end
	local ok2, err2 = pcall(runPlanChecks, cfg, template, problems)
	if not ok2 then
		addProblem(problems, "새 검사 도중 오류가 났다(설정 표의 구조가 크게 어긋났을 수 있다): %s", tostring(err2))
	end
	return problems
end

-- 기획안의 표·공식과 설정이 어긋나는 곳을 경고 목록에 쌓는다 (audit 본체).
local function runAudit(cfg: any, warnings: { string })
	local F: any = makeFormulas(cfg)

	local function near(a: number, b: number, tol: number): boolean
		return math.abs(a - b) <= tol * math.max(math.abs(a), math.abs(b), 1e-12)
	end

	-- 광석: 존마다 가치 ×8·HP ×4·무게 ×1.25 (기획안 값은 반올림이라 6% 허용)
	local g = cfg.ZoneGrowth
	local oreById: { [string]: any } = indexBy(cfg.Ores, "id")
	for _, field in { "value", "hp", "weight" } do
		local growth = if field == "value" then g.oreValue elseif field == "hp" then g.oreHp else g.oreWeight
		for gi, grade in cfg.OreGrades do
			local mult = if field == "value" then grade.valueMultiplier elseif field == "hp" then grade.hpMultiplier else grade.weightMultiplier
			for zi, z in cfg.Zones do
				local o = oreById[z.oreIds[gi]]
				local expected = g.baseOre[field] * mult * growth ^ (zi - 1)
				if o ~= nil and not near(o[field], expected, 0.06) then
					table.insert(warnings, string.format("Ores.%s.%s: %s (성장 규칙 값 %s 에서 6%% 넘게 벗어남)", tostring(o.id), field, tostring(o[field]), tostring(expected)))
				end
			end
		end
	end

	-- 포탈 비용: 존마다 ×17.5 (2번 존은 기본 400 이라 3번 존부터)
	for zi = 3, #cfg.Zones do
		local ratio = cfg.Zones[zi].portalCostCoins / cfg.Zones[zi - 1].portalCostCoins
		if not near(ratio, g.portalCost, 0.10) then
			table.insert(warnings, string.format("Zones[%d].portalCostCoins: 앞 존의 %.2f 배 (규칙 %s 배에서 10%% 넘게 벗어남)", zi, ratio, tostring(g.portalCost)))
		end
	end

	-- 곡괭이: 존마다 2개씩(해금 존 = ceil(단계/2), 진입 권장 = 2·존−1), 단계마다 초당 데미지 약 2배
	for i, p in cfg.Pickaxes do
		if p.unlockZone ~= math.ceil(i / 2) then
			table.insert(warnings, string.format("Pickaxes[%d].unlockZone: %s (존마다 2개씩이면 %d)", i, tostring(p.unlockZone), math.ceil(i / 2)))
		end
		if i > 1 then
			local ratio = F.pickaxeDps(i) / F.pickaxeDps(i - 1)
			if ratio < 1.8 or ratio > 2.3 then
				table.insert(warnings, string.format("Pickaxes[%d]: 초당 데미지가 앞 단계의 %.2f 배 (약 2배여야 함)", i, ratio))
			end
		end
	end
	for zi, z in cfg.Zones do
		if z.recommendedPickaxe ~= 2 * zi - 1 then
			table.insert(warnings, string.format("Zones[%d].recommendedPickaxe: %s (홀수 단계 2·존−1 = %d 이어야 함)", zi, tostring(z.recommendedPickaxe), 2 * zi - 1))
		end
	end

	-- 가방: 단계마다 용량 약 ×1.28
	for i = 2, #cfg.Bags do
		local ratio = cfg.Bags[i].capacityKg / cfg.Bags[i - 1].capacityKg
		if ratio < 1.2 or ratio > 1.4 then
			table.insert(warnings, string.format("Bags[%d].capacityKg: 앞 단계의 %.2f 배 (약 1.28배여야 함)", i, ratio))
		end
	end

	-- 이동·스탯 예시값
	for _, s in cfg.Movement.strSamples do
		local slowdownPct = F.maxLoadSlowdown(s.level) * 100
		if math.abs(slowdownPct - s.maxSlowdownPct) > 0.5 then
			table.insert(warnings, string.format("근력 Lv %d: 최대 감속 %.1f%% 인데 기획안은 %s%%", s.level, slowdownPct, tostring(s.maxSlowdownPct)))
		end
		if s.damageMultiplier ~= nil and not near(F.strDamageMultiplier(s.level), s.damageMultiplier, 1e-9) then
			table.insert(warnings, string.format("근력 Lv %d: 데미지 배율 %s 인데 기획안은 %s", s.level, tostring(F.strDamageMultiplier(s.level)), tostring(s.damageMultiplier)))
		end
	end
	for _, s in cfg.Movement.spdSamples do
		local speed = F.baseWalkSpeed(s.level)
		if math.abs(speed - s.walkSpeed) > 0.05 then
			table.insert(warnings, string.format("스피드 Lv %d: 이동속도 %.2f 인데 기획안은 %s", s.level, speed, tostring(s.walkSpeed)))
		end
	end
	if not near(F.xpToNextLevel(1), 20, 1e-9) then
		table.insert(warnings, "Stats: Lv 1 에서 다음 레벨까지 20 XP 여야 한다")
	end
	if cfg.Movement.speedAsymptote ~= cfg.Movement.baseWalkSpeed + cfg.Movement.speedBonusMax then
		table.insert(warnings, string.format("Movement.speedAsymptote: %s 인데 baseWalkSpeed + speedBonusMax 는 %s", tostring(cfg.Movement.speedAsymptote), tostring(cfg.Movement.baseWalkSpeed + cfg.Movement.speedBonusMax)))
	end

	-- 기구 예시값: 초당 XP 는 3자리 반올림(0.7% 허용), 비용은 반올림 규칙으로 정확히 일치
	for _, s in cfg.Machines.samples do
		if not near(F.machineXpPerSecond(s.level), s.xpPerSecond, 0.007) then
			table.insert(warnings, string.format("기구 Lv %d: 초당 XP %.3f 인데 기획안은 %s", s.level, F.machineXpPerSecond(s.level), tostring(s.xpPerSecond)))
		end
		if s.upgradeCost ~= nil and F.machineUpgradeCost(s.level) ~= s.upgradeCost then
			table.insert(warnings, string.format("기구 Lv %d: 다음 Lv 비용 %s 인데 기획안은 %s", s.level, tostring(F.machineUpgradeCost(s.level)), tostring(s.upgradeCost)))
		end
	end
	local topHouse = cfg.Houses[#cfg.Houses]
	local lastSample = cfg.Machines.samples[#cfg.Machines.samples]
	if topHouse.machineMaxLevel ~= lastSample.level then
		table.insert(warnings, string.format("Machines.samples: 마지막 예시 Lv %d 가 집 최대 기구 레벨 %d 와 다르다", lastSample.level, topHouse.machineMaxLevel))
	end

	-- 기구 속도 배율: 추가 레벨 = 반올림(log(배율)/log(1.12))
	for _, b in cfg.MachineBoosts do
		local extra = math.floor(math.log(b.multiplier) / math.log(cfg.Stats.xpGrowth) + 0.5)
		if extra ~= b.extraLevelsPerStat then
			table.insert(warnings, string.format("MachineBoosts.%s: 추가 레벨 %s 인데 log(M)/log(1.12) 는 %d", tostring(b.id), tostring(b.extraLevelsPerStat), extra))
		end
	end

	-- 펫: '존 8 알' 가방 보너스(기획안은 정수 % 반올림)
	for _, r in cfg.Pets.rarities do
		local exactPct = F.petBagBonus(r.rarity, 8) * 100
		if math.abs(exactPct - r.docBagBonusZone8Pct) > 0.5 + 1e-9 then
			table.insert(warnings, string.format("Pets.%s: 존 8 가방 보너스 %.2f%% 인데 기획안은 %s%%", tostring(r.rarity), exactPct, tostring(r.docBagBonusZone8Pct)))
		end
	end

	-- 랜덤 상자(스텝업): 확정 칸 확률 = 해당 등급 이상만 다시 100% 로 나눈 값(±0.1%p 허용), 5단계는 신화 이상 확률 2배
	for _, banner in cfg.StepUp.banners do
		for si, s in banner.steps do
			if s.guarantee ~= nil then
				local base = banner.odds[s.oddsKey]
				local minIndex = 0
				for _, r in cfg.Rarities do
					if r.id == s.guarantee.minRarity then
						minIndex = r.index
					end
				end
				local total = 0
				for _, r in cfg.Rarities do
					if r.index >= minIndex then
						total += base[r.id] or 0
					end
				end
				for _, r in cfg.Rarities do
					if r.index >= minIndex and total > 0 then
						local exact = (base[r.id] or 0) * ODDS_TOTAL / total
						local got = s.guarantee.odds[r.id] or 0
						if math.abs(exact - got) > 10 then
							table.insert(warnings, string.format("StepUp.%s.steps[%d].guarantee.odds.%s: %d bp 인데 재정규화 값은 %.1f bp", tostring(banner.id), si, tostring(r.id), got, exact))
						end
					end
				end
			end
		end
		for _, rid in { "Mythic", "Secret" } do
			local a = banner.odds.Base[rid]
			local b = banner.odds.Boosted[rid]
			if a ~= nil and b ~= a * 2 then
				table.insert(warnings, string.format("StepUp.%s: 5단계 %s 확률 %s bp 는 기본 %s bp 의 2배여야 한다", tostring(banner.id), rid, tostring(b), tostring(a)))
			end
		end
	end

	-- 환생: 비용 규칙(요구 존 포탈 비용 × 5, ★4 이후 ×2.5/★, 반올림 0.5% 허용)과 누적 배율 공식
	local rb = cfg.Rebirth
	for i, s in rb.stars do
		local exponent = math.max(0, i - 4)
		local expected = cfg.Zones[s.requiredZone].portalCostCoins * rb.feeRule.portalCostMultiplier * rb.feeRule.growthFromStar4 ^ exponent
		if not near(s.costCoins, expected, 0.005) then
			table.insert(warnings, string.format("Rebirth.stars[%d].costCoins: %s 인데 규칙 값은 %s", i, tostring(s.costCoins), tostring(expected)))
		end
		local mult = F.rebirthSellMultiplier(i, rb.tokensPerRebirth * i)
		if not near(s.cumulativeSellMultiplier, mult, 1e-9) then
			table.insert(warnings, string.format("Rebirth.stars[%d].cumulativeSellMultiplier: %s 인데 공식 값은 %s", i, tostring(s.cumulativeSellMultiplier), tostring(mult)))
		end
	end

	-- 과금 프로필 합계(라이트 204, 헤비 1,855)
	local byId: { [string]: any } = {}
	for _, p in collectProducts(cfg) do
		byId[p.id] = p
	end
	local bannerById: { [string]: any } = indexBy(cfg.StepUp.banners, "id")
	for name, profile in cfg.Benchmarks.profiles do
		local total = 0
		for _, pid in profile.productIds do
			if byId[pid] == nil then
				table.insert(warnings, string.format("Benchmarks.profiles.%s: 상품 id '%s' 가 없다", name, tostring(pid)))
			else
				total += byId[pid].priceRobux
			end
		end
		for _, bid in profile.stepUpBannerIds do
			if bannerById[bid] == nil then
				table.insert(warnings, string.format("Benchmarks.profiles.%s: 배너 id '%s' 가 없다", name, tostring(bid)))
			else
				total += bannerById[bid].cyclePriceRobux
			end
		end
		if total ~= profile.totalRobux then
			table.insert(warnings, string.format("Benchmarks.profiles.%s: 상품 합계 %d 로벅스인데 기획안은 %s", name, total, tostring(profile.totalRobux)))
		end
	end

	-- 기구 최대 레벨 = 집 레벨이 정한다 / 집 레벨 = 해금한 존까지
	for i, h in cfg.Houses do
		if h.machineMaxLevel ~= 5 * i then
			table.insert(warnings, string.format("Houses[%d].machineMaxLevel: %s (집 Lv 마다 +5 이면 %d)", i, tostring(h.machineMaxLevel), 5 * i))
		end
	end

end

-- 기획안의 표·공식과 설정이 어긋나는 곳을 경고 목록으로 돌려준다(검사 실패가 아니라 '확인할 것').
-- 밸런스 값을 손으로 조정한 뒤 규칙(성장 배율·반올림 표)에서 얼마나 벗어났는지 볼 때 쓴다.
function ConfigCheck.audit(cfg: any): { string }
	local warnings: { string } = {}
	local ok, err = pcall(runAudit, cfg, warnings)
	if not ok then
		table.insert(warnings, string.format("점검 도중 오류가 났다(설정 표의 구조가 크게 어긋났을 수 있다): %s", tostring(err)))
	end
	return warnings
end

-- 문제가 있으면 오류를 낸다. 서버 시작 시 1회 부른다: ConfigCheck.assertValid(Config, ProfileTemplate.get())
function ConfigCheck.assertValid(cfg: any, template: any, options: ValidateOptions?)
	local problems = ConfigCheck.validate(cfg, template, options)
	if #problems > 0 then
		error(string.format("Config 검사 실패 (%d건):\n- %s", #problems, table.concat(problems, "\n- ")), 2)
	end
end

return ConfigCheck
