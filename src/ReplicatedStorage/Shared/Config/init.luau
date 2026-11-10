--!strict
--[[
	Config · SimpleMinerTycoon 단일 설정 모듈 (개발팀 balance/config) — 집계 모듈

	위치   ReplicatedStorage/Shared/Config   (서버·클라이언트 공용. 불러온 뒤에는 읽기 전용으로 동결된다)
	구성   이 모듈은 집계다. 데이터는 자식 모듈에 있다: CoreData · WorldData · WorldLateData · GearData · GearLateData · GrowthData ·
	       PetData · ShopData · LongTermData · EngagementData · PlayData. 여기서는 자식을 합치고(존·광석·곡괭이·가방은 앞 조각 뒤에
	       뒤 조각을 이어 붙인다), Package 폴더의 항목(존 1 패키지)을 자동으로 찾아 붙이고, ById · Formulas · 조회 함수를 만든 뒤
	       전체를 깊게 동결한다. 공개 API(Config.<표>, ById, Formulas, isFeatureEnabled, getMaxZone, getMaxRebirthStar, listProducts)는
	       나누기 전과 같다. 검사 함수(validate · audit · assertValid)는 서버 전용 모듈로 옮겼다 (departments/dev/docs/config-notes.md 9절).
	원본   docs/SimpleMinerTycoon_기획안.md  v0.3 (2026-11-09, @정민)  ← 숫자의 유일한 원본 (같은 폴더의 .docx 는 v0.1 그대로라 보지 않는다)
	교차   sim/balance.py · rebirth.py · stepup.py 와 표를 맞춰 보았다. 어긋난 곳은 기획안 표를 썼다.
	       어긋난 목록과 이유, 기획안에 값이 없어 가정한 목록: departments/dev/docs/config-notes.md
	서버 전용  보안 임계값은 이 모듈과 자식 모듈에 없다. 서버만 읽는 별도 모듈에 있다(이름과 위치: departments/dev/docs/config-notes.md 8절).
	       이 파일에는 그 모듈의 이름을 적지 않는다(보안 기준 §14.2: 클라이언트 복제 컨테이너 검색에서 0건이어야 한다).

	쓰는 법
	  local Config = require(ReplicatedStorage.Shared.Config)
	  local zone = Config.Zones[2]                 -- 존·단계·레벨 번호로 바로 접근 (1부터)
	  local ore = Config.ById.Ore.Stone            -- id 로 접근
	  local dmg = Config.Formulas.swingDamage(2, strLevel)
	  local steps = Config.getObjectives()         -- 지금 쓰는 목표 표 (패키지 ObjectiveLadder 가 켜져 있으면 14단계, 아니면 기본 9단계)
	  if Config.isPackageEnabled("PortalTeaser") then ... end   -- 존 1 패키지 항목이 설치돼 켜져 있나

	지켜야 할 규칙
	  1. 밸런스 숫자·표·확률은 이 모듈과 자식 모듈에만 둔다. 다른 코드에 숫자를 직접 쓰지 않는다. (기획안 '기술 구조')
	  2. id(영문 PascalCase)는 저장 데이터와 코드가 쓰는 키다. 정한 뒤에는 바꾸거나 다른 항목에 재사용하지 않는다.
	     새 항목은 목록 뒤에 추가한다. 저장 데이터에는 id 또는 단계 번호만 넣고 이름·숫자는 넣지 않는다.
	     → 숫자를 바꿔도, 2단계 이후 시스템(펫·환생 등)을 붙여도 세이브 이전(migration)이 필요 없다.
	     (v0.3 에서 랜덤 상자 관련 id 와 그룹 가입 보상 키의 이름을 한 번 바꿨다. 코드와 저장 데이터가 생기기 전이라 가능했다.
	      이제부터는 위 규칙대로 바꾸지 않는다.)
	  3. name 은 한국어 표시 이름이다. 영어 표시는 id 를 키로 하는 번역표(LocalizationService)로 붙인다.
	  4. 확률은 만분율(basis points, 10000 = 100%) 정수로 저장한다. 소스에는 pct(2.7)처럼 퍼센트로 쓴다.
	     → 합 검사에 부동소수점 오차가 없고, 서버 추첨(1~10000 정수 굴림)과 UI 표시가 같은 표를 읽는다.
	  5. 기획안에 값이 없어 정한 곳에는 '가정' 주석을 달았다.
	  6. 지금 단계(1주 차 프로토타입)에서 쓰지 않는 시스템의 값도 모두 들어 있다.
	     단계별로 켜는 스위치는 Config.Roadmap / Config.isFeatureEnabled(id) 다.
	  7. 기획안 표에 실린 반올림 값은 그대로 저장한다(예: 달걀 280, 사암 무게 1.2). 파이썬 시뮬레이터의 round() 는
	     '짝수로 반올림'이라 Luau 에서 다시 계산하면 290, 1.3 이 나오는 칸이 있다. 표를 다시 계산해 덮어쓰지 않는다.
	  8. 보안 임계값은 이 파일에 두지 않는다. 이 파일은 모든 클라이언트로 복제되고 익스플로이터가 읽는다.
	     허용 비율·검사 주기·슬랙·유예·점수·킥 기준 같은 값은 서버 전용 보안 설정 모듈에 둔다.
	     Config.Security 에는 클라이언트가 알아도 되는 값(serverAuthoritative)만 있고, validate() 가 그 밖의 키를 막는다.
	  9. 서버만 알아야 하는 값(코드 목록, 소유자 허용 목록, 서버 추첨 상태)도 이 파일에 넣지 않는다.
	 10. 플레이어에게 보이는 이름은 '랜덤 상자'(단계별 구조는 '스텝업 랜덤 상자')다 (기획안 v0.2).
	     내부 용어를 화면이나 대외 글에 쓰지 않는다. 확률표는 구매 전에 모두 공개한다.
]]

-- ===========================================================================
-- 1. 타입
-- ===========================================================================

-- 확률표. 등급 id → 만분율(bp). 합은 정확히 10000 이어야 한다.
export type OddsBp = { [string]: number }

-- 7단계 등급. 광석은 앞 3개(일반·고급·희귀), 곡괭이 상자는 희귀~신화, 펫은 전부 쓴다.
export type Rarity = { id: string, index: number, name: string }

export type OreGrade = {
	id: string, -- Common | Uncommon | Rare (Rarity 의 앞 3개와 같은 id)
	index: number,
	name: string,
	valueMultiplier: number, -- 일반 대비 가치 배율
	hpMultiplier: number,
	weightMultiplier: number,
	respawnSeconds: number, -- 노드가 다시 생기는 시간(서버 공유)
}

export type DepthBand = {
	id: string,
	index: number,
	name: string,
	distanceStuds: number, -- 존 입구에서 거리(스터드)
	gradeSharesBp: OddsBp, -- 광석 등급 구성(합 100%)
}

export type Zone = {
	index: number,
	id: string,
	name: string,
	portalCostCoins: number, -- 이 존으로 가는 포탈 비용(1번 존은 기본 해금이라 0)
	requiredTotalLevel: number, -- 근력+스피드 총 Lv
	recommendedPickaxe: number, -- 진입 권장 곡괭이 단계
	oreIds: { string }, -- { 일반, 고급, 희귀 } 순서
}

export type Ore = {
	id: string,
	name: string,
	zone: number,
	grade: string, -- OreGrade.id
	value: number, -- 판매 가치(코인)
	hp: number,
	weight: number, -- kg
}

export type Pickaxe = {
	tier: number,
	id: string,
	name: string,
	damage: number, -- 1회 데미지
	swingInterval: number, -- 스윙 간격(초)
	priceCoins: number,
	unlockZone: number, -- 이 존을 해금하면 상점에서 살 수 있다
}

export type RarePickaxeGrade = {
	rarity: string,
	damageMultiplier: number,
	doubleDropBp: number, -- 더블 드롭 확률(bp)
	effectId: string?,
	effectName: string?,
}

export type Bag = {
	tier: number,
	id: string,
	name: string,
	capacityKg: number,
	priceCoins: number,
	unlockZone: number,
}

export type StrSample = { level: number, damageMultiplier: number?, maxSlowdownPct: number }
export type SpdSample = { level: number, walkSpeed: number }

export type MachineDef = { id: string, name: string, stat: string }
export type MachineSample = { level: number, xpPerSecond: number, upgradeCost: number? }

export type MachineBoost = {
	tier: number,
	id: string,
	name: string,
	multiplier: number,
	priceRobux: number,
	extraLevelsPerStat: number, -- 기획안이 적은 '추가 레벨(스탯당)' 표기
	assetId: number, -- 개발자 상품 ID. 0 = 아직 만들지 않음
}

export type House = {
	level: number,
	id: string,
	name: string, -- 외형 이름
	priceCoins: number,
	petEquipSlots: number,
	campSlots: number,
	cartHours: number, -- 광산 수레 보관 시간(시간)
	machineMaxLevel: number,
	sellBonus: number, -- 판매 보너스(0.05 = +5%)
}

export type PetRarity = {
	rarity: string, -- Rarity.id
	bagBonus: number, -- 존 1 알 기준 가방 보너스(0.05 = +5%)
	docBagBonusZone8Pct: number, -- 기획안 표의 '존 8 알' 값(정수 %, 표시·검산용)
	autoMinePower: number, -- 캠프 자동 채광 계수(0 = 캠프 배치 불가)
	sources: { string }, -- CoinEgg | PremiumEgg | Zone3Quest
}

export type StepUpGuarantee = { minRarity: string, odds: OddsBp }

export type StepUpStep = {
	step: number,
	id: string,
	pulls: number,
	priceRobux: number,
	oddsKey: string, -- "Base" | "Boosted"
	guarantee: StepUpGuarantee?, -- 마지막 1회 확정 칸(해당 등급 이상만 다시 100%)
	assetId: number,
}

export type StepUpPity = {
	threshold: number, -- 누적 N회째에 확정
	minRarity: string,
	resolvesTo: string, -- 확정 칸에서 실제로 주는 등급(가정: 최소 등급 그대로)
	countsAcrossSteps: boolean,
	resetsOnMythicOrAbove: boolean, -- 가정
}

export type StepUpBanner = {
	id: string,
	name: string,
	odds: { Base: OddsBp, Boosted: OddsBp },
	steps: { StepUpStep },
	cyclePulls: number,
	cyclePriceRobux: number,
	pity: StepUpPity,
	docMeanRobuxToMythic: number, -- 기획안 20만 회 몬테카를로 결과(참고용)
	docMedianRobuxToMythic: number,
	docWorstRobuxToMythic: number,
}

export type GamePass = {
	id: string,
	name: string,
	priceRobux: number,
	effectText: string,
	assetId: number,
	sellMultiplier: number?,
	sellBonus: number?,
	cartHoursMultiplier: number?,
	nameTag: boolean?,
	bagCapacityBonus: number?,
	petEquipSlots: number?,
	campSlots: number?,
	hatchCount: number?,
}

export type DevProduct = {
	id: string,
	name: string,
	kind: string, -- SeasonPass | Boost | ConfirmedPurchase
	priceRobux: number,
	assetId: number,
	effectText: string,
	durationMinutes: number?,
	durationWeeks: number?,
	multiplier: number?,
	scope: string?,
	grantKind: string?, -- ConfirmedPurchase 가 주는 것: Pet | Pickaxe
	rarity: string?,
}

-- 판매 가능한 모든 것의 평평한 목록(영수증 처리·ID 점검용). Config.listProducts() 참고.
export type ProductRef = { id: string, kind: string, priceRobux: number, assetId: number, isGamePass: boolean }

export type RebirthStar = {
	star: number,
	requiredZone: number,
	requiredAbyssFloor: number,
	costCoins: number,
	cumulativeSellMultiplier: number, -- 기획안 표: 토큰을 모두 판매 노드에 넣은 경우
}

export type TokenNode = {
	id: string,
	name: string,
	effectText: string,
	maxLevel: number,
	tokensPerLevel: number,
	perLevel: { [string]: number }, -- 레벨당 효과(키는 효과 이름)
}

export type RebirthTagTier = { minStar: number, name: string, hex: string }

export type F2PZoneEntry = {
	zone: number,
	pickaxe: number,
	bag: number,
	house: number,
	machineLevel: number, -- 벤치프레스(근력) 중앙값
	strPlusSpd: number,
	capacityKg: number,
	eggsHatched: number,
	autoMineSharePct: number?,
}

export type BuyRef = { kind: string, tier: number } -- kind: Pickaxe | Bag | Machine(tier = 목표 기구 레벨)

export type Milestone = {
	step: number, -- 온보딩 퍼널 단계 번호(LogOnboardingFunnelStepEvent)
	minute: number,
	id: string,
	name: string,
	feature: string?, -- 필요한 기능(Roadmap.features 의 id)
	requiresZone: number?,
	buy: BuyRef?,
	showProductId: string?,
	questId: string?,
	note: string,
}

export type RoadmapPhase = {
	index: number,
	id: string,
	name: string,
	weekFrom: number,
	weekTo: number,
	maxZone: number, -- 이 단계가 끝났을 때 열려 있는 존 수
	maxStar: number, -- 이 단계가 끝났을 때 열려 있는 ★ 상한
	features: { string }, -- 이 단계에서 새로 켜지는 기능
	gateId: string?,
	gateName: string?,
	gateCriteria: string?,
}

export type SellMultiplierInput = {
	doubleCoins: boolean?,
	vip: boolean?,
	rebirthStars: number?,
	merchantLevel: number?, -- 환생 토큰 '상인 흥정' 레벨
	houseLevel: number?,
	coinBoost: boolean?,
	groupJoinBonus: boolean?, -- 그룹 가입 보상(판매 +5%). 좋아요를 대가로 주는 보상은 없다
}

export type RebirthRequirement = { zone: number, abyssFloor: number, costCoins: number }

export type Formulas = {
	baseWalkSpeed: (spdLevel: number) -> number,
	maxLoadSlowdown: (strLevel: number) -> number,
	walkSpeed: (spdLevel: number, strLevel: number, load: number, capacity: number) -> number,
	strDamageMultiplier: (strLevel: number) -> number,
	xpToNextLevel: (level: number) -> number,
	totalXpForLevel: (level: number) -> number,
	levelFromTotalXp: (totalXp: number) -> number,
	machineXpPerSecond: (machineLevel: number) -> number,
	machineUpgradeCost: (machineLevel: number) -> number,
	pickaxeDps: (tier: number) -> number,
	rarePickaxeMultiplier: (rarityId: string, duplicateCount: number) -> number,
	swingDamage: (pickaxeTier: number, strLevel: number, rareMultiplier: number?) -> number,
	hitsToBreak: (oreHp: number, damage: number) -> number,
	petBagBonus: (rarityId: string, zone: number) -> number,
	effectiveBagCapacity: (bagCapacityKg: number, petBonusSum: number, hasBagPass: boolean, extraBonus: number?) -> number,
	campAutoMineDps: (zoneIndex: number, rarityId: string) -> number,
	sellMultiplier: (input: SellMultiplierInput) -> number,
	rebirthSellMultiplier: (stars: number, merchantLevel: number) -> number,
	rebirthRequirement: (star: number) -> RebirthRequirement,
	drawFromOdds: (odds: OddsBp, roll: number) -> string?,
	formatBp: (bp: number) -> string,
}

-- 목표 단계 한 칸 (계획 6.1, 웨이브 1 동결). 두 목표 표(Play.Objectives 9단계, Package.ObjectiveLadder 14단계)가 같은 형식을 쓴다.
export type StepCheck = { path: string, atLeast: number } -- 프로필 경로 path 의 값이 atLeast 이상이면 만족
export type StepText = { key: string, altKey: string?, altWhenOff: string? } -- altWhenOff 패키지가 꺼져 있으면 altKey 를 쓴다
export type StepGuide = { kind: string, band: string?, ore: string?, tab: string?, tier: number?, fallbackKey: string? }
export type StepSide = { requires: string, key: string, resolver: string?, params: { [string]: any }? } -- 보조 줄
export type Step = {
	id: string,
	check: StepCheck,
	reward: number,
	text: StepText,
	guide: StepGuide,
	skip: StepCheck?, -- 미완료인 채 이 조건을 만족하면 보상 없이 넘어간다
	side: StepSide?,
	after: { kind: string }?, -- 모든 단계를 마친 뒤의 안내
}

-- ===========================================================================
-- 2. 데이터: 자식 모듈을 합친다 (계획 4.6)
-- ===========================================================================

local Config = {}

-- 자식 모듈 하나를 불러온다. 서버는 바로 찾고, 클라이언트는 복제가 끝날 때까지 최대 10초 기다린다.
local function loadChild(name: string): any
	local child = script:FindFirstChild(name) or script:WaitForChild(name, 10)
	if child == nil or not child:IsA("ModuleScript") then
		error("Config: 자식 모듈 " .. name .. " 이(가) 없거나 ModuleScript 가 아니다", 2)
	end
	return require(child :: ModuleScript)
end

-- 나뉜 배열(Zones · Ores · Pickaxes · Bags)은 앞 조각 뒤에 뒤 조각을 순서대로 이어 붙인다.
local function concat(first: { any }, second: { any }): { any }
	local out: { any } = {}
	for _, item in first do
		table.insert(out, item)
	end
	for _, item in second do
		table.insert(out, item)
	end
	return out
end

local core = loadChild("CoreData")
local world = loadChild("WorldData")
local worldLate = loadChild("WorldLateData")
local gear = loadChild("GearData")
local gearLate = loadChild("GearLateData")
local growth = loadChild("GrowthData")
local pets = loadChild("PetData")
local shop = loadChild("ShopData")
local longTerm = loadChild("LongTermData")
local engagement = loadChild("EngagementData")
local play = loadChild("PlayData")

-- 원래 Config 의 최상위 데이터 표 44개 (자식 → 이름 그대로)
Config.Meta = core.Meta
Config.Server = core.Server
Config.Security = core.Security
Config.Rules = core.Rules
Config.Save = core.Save
Config.Analytics = core.Analytics
Config.Privacy = core.Privacy
Config.Accessibility = core.Accessibility
Config.StartingState = core.StartingState
Config.Roadmap = core.Roadmap
Config.Rollout = core.Rollout

Config.Rarities = world.Rarities
Config.OreGrades = world.OreGrades
Config.ZoneGrowth = world.ZoneGrowth
Config.DepthBands = world.DepthBands
Config.Zones = concat(world.Zones, worldLate.Zones)
Config.Ores = concat(world.Ores, worldLate.Ores)
Config.Mining = world.Mining

Config.Pickaxes = concat(gear.Pickaxes, gearLate.Pickaxes)
Config.RarePickaxes = gear.RarePickaxes
Config.RarePickaxeRules = gear.RarePickaxeRules
Config.Bags = concat(gear.Bags, gearLate.Bags)

Config.Movement = growth.Movement
Config.Stats = growth.Stats
Config.Machines = growth.Machines
Config.MachineBoosts = growth.MachineBoosts
Config.Houses = growth.Houses

Config.Pets = pets.Pets
Config.CoinEggs = pets.CoinEggs
Config.Camp = pets.Camp

Config.StepUp = shop.StepUp
Config.GamePasses = shop.GamePasses
Config.DevProducts = shop.DevProducts
Config.Policy = shop.Policy
Config.Business = shop.Business
Config.Ads = shop.Ads

Config.Rebirth = longTerm.Rebirth
Config.Abyss = longTerm.Abyss
Config.Season = longTerm.Season
Config.LiveOps = longTerm.LiveOps

Config.Retention = engagement.Retention
Config.Tutorial = engagement.Tutorial
Config.First15 = engagement.First15
Config.Benchmarks = engagement.Benchmarks

-- 새 표: 클라이언트가 읽는 1주 차 구현 상수와 기본 목표 9단계
Config.Play = play.Play

-- 새 표: 존 1 패키지 항목. Package 폴더의 ModuleScript 를 이름 그대로 붙인다(모듈이 있고 enabled = true 이면 켜진 것).
-- 모듈을 더하면 그 기능이 생기고 지우면 그 기능만 빠진다.
local packages: { [string]: any } = {}
local packageFolder = script:FindFirstChild("Package") or script:WaitForChild("Package", 10)
if packageFolder ~= nil then
	for _, child in packageFolder:GetChildren() do
		if child:IsA("ModuleScript") then
			packages[child.Name] = require(child)
		end
	end
end
Config.Package = packages

-- 아래 ById 의 원본 줄이 데이터 구간의 지역 변수 이름(rarities, zones, ...)을 그대로 쓰도록, 이어 붙인 배열을 가리키는 별칭을 둔다.
local rarities = Config.Rarities
local oreGrades = Config.OreGrades
local depthBands = Config.DepthBands
local zones = Config.Zones
local ores = Config.Ores
local pickaxes = Config.Pickaxes
local bags = Config.Bags
local houses = Config.Houses
local machineBoosts = Config.MachineBoosts
local petRarities = Config.Pets.rarities
local rarePickaxes = Config.RarePickaxes
local gamePasses = Config.GamePasses
local devProducts = Config.DevProducts
local tokenNodes = Config.Rebirth.tokenTree
local roadmapPhases = Config.Roadmap.phases

-- ===========================================================================
-- 3. 조회 표(id → 항목). 항목 자체는 위 배열과 같은 표를 가리킨다.
-- ===========================================================================

local function indexBy(list: { any }, key: string): { [string]: any }
	local map: { [string]: any } = {}
	for _, item in list do
		map[item[key]] = item
	end
	return map
end

Config.ById = {
	Rarity = indexBy(rarities, "id") :: { [string]: Rarity },
	OreGrade = indexBy(oreGrades, "id") :: { [string]: OreGrade },
	DepthBand = indexBy(depthBands, "id") :: { [string]: DepthBand },
	Zone = indexBy(zones, "id") :: { [string]: Zone },
	Ore = indexBy(ores, "id") :: { [string]: Ore },
	Pickaxe = indexBy(pickaxes, "id") :: { [string]: Pickaxe },
	Bag = indexBy(bags, "id") :: { [string]: Bag },
	House = indexBy(houses, "id") :: { [string]: House },
	MachineBoost = indexBy(machineBoosts, "id") :: { [string]: MachineBoost },
	PetRarity = indexBy(petRarities, "rarity") :: { [string]: PetRarity },
	RarePickaxe = indexBy(rarePickaxes, "rarity") :: { [string]: RarePickaxeGrade },
	GamePass = indexBy(gamePasses, "id") :: { [string]: GamePass },
	DevProduct = indexBy(devProducts, "id") :: { [string]: DevProduct },
	StepUpBanner = indexBy(Config.StepUp.banners, "id") :: { [string]: StepUpBanner },
	TokenNode = indexBy(tokenNodes, "id") :: { [string]: TokenNode },
	Phase = indexBy(roadmapPhases, "id") :: { [string]: RoadmapPhase },
}

-- ===========================================================================
-- 4. 공식   기획안에 적힌 공식을 한곳에 둔다. 모든 상수는 설정 표에서 읽는다.
-- ===========================================================================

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

Config.Formulas = makeFormulas(Config)

-- ===========================================================================
-- 5. 조회 함수
-- ===========================================================================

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

-- 판매 가능한 모든 것(게임 패스·기구 배율·스텝업 단계·그 밖의 개발자 상품). 영수증 처리·ID 채우기 점검용.
function Config.listProducts(): { ProductRef }
	return collectProducts(Config)
end

-- 단계 번호(1~5)로 지금 열린 단계까지 켜진 기능인지 본다.
function Config.isFeatureEnabled(featureId: string): boolean
	local current = Config.ById.Phase[Config.Rollout.currentPhase]
	if current == nil then
		return false
	end
	for i = 1, current.index do
		if table.find(Config.Roadmap.phases[i].features, featureId) then
			return true
		end
	end
	return false
end

-- 지금 단계에서 열려 있는 존 수 / ★ 상한
function Config.getMaxZone(): number
	local current = Config.ById.Phase[Config.Rollout.currentPhase]
	if current == nil then
		return 1
	end
	return current.maxZone
end

function Config.getMaxRebirthStar(): number
	local current = Config.ById.Phase[Config.Rollout.currentPhase]
	if current == nil then
		return 0
	end
	return current.maxStar
end

-- 존 1 패키지 항목(Config.Package.<Id>)이 설치돼 있고 enabled = true 인가. id 는 Names.Package 의 값이다.
function Config.isPackageEnabled(id: string): boolean
	local pkg = Config.Package[id]
	return pkg ~= nil and pkg.enabled == true
end

-- 지금 쓰는 목표 표. 패키지 ObjectiveLadder 가 켜져 있으면 그 14단계, 아니면 Play.Objectives 의 기본 9단계.
function Config.getObjectives(): { Step }
	if Config.isPackageEnabled("ObjectiveLadder") then
		return Config.Package.ObjectiveLadder.steps
	end
	return Config.Play.Objectives
end

-- 지금 쓰는 목표 표의 id: "Ladder14" 또는 "Base9". 저장된 Tutorial.Ladder 와 비교해 표 전환을 알아챈다.
function Config.getObjectivesId(): string
	if Config.isPackageEnabled("ObjectiveLadder") then
		return "Ladder14"
	end
	return "Base9"
end

-- 집 부지 수. CEO 가 정하기 전(Server.homePlotsDecided = false)에는 오류를 낸다. 1주 차에는 부르는 곳이 없다.
function Config.getHomePlots(): number
	if Config.Server.homePlotsDecided ~= true then
		error("Config.getHomePlots: 집 부지 수가 아직 정해지지 않았다 (Server.homePlotsDecided = false)", 2)
	end
	return Config.Server.homePlots
end

-- ===========================================================================
-- 6. 동결 후 반환
-- ===========================================================================

local function deepFreeze(value: any)
	if type(value) ~= "table" or table.isfrozen(value) then
		return
	end
	table.freeze(value)
	for _, child in value do
		deepFreeze(child)
	end
end

deepFreeze(Config)
-- 자식 모듈이 돌려준 표도 잠근다(이어 붙이기 전의 앞·뒤 조각 배열이 밖에서 바뀌지 않게).
for _, data in { core, world, worldLate, gear, gearLate, growth, pets, shop, longTerm, engagement, play } do
	deepFreeze(data)
end

return Config
