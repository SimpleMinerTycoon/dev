--!strict
--[[
	Config · SimpleMinerTycoon 단일 설정 모듈 (개발팀 balance/config)

	위치   ReplicatedStorage/Shared/Config   (서버·클라이언트 공용. 불러온 뒤에는 읽기 전용으로 동결된다)
	원본   docs/SimpleMinerTycoon_기획안.md  v0.3 (2026-11-09, @정민)  ← 숫자의 유일한 원본 (같은 폴더의 .docx 는 v0.1 그대로라 보지 않는다)
	교차   sim/balance.py · rebirth.py · stepup.py 와 표를 맞춰 보았다. 어긋난 곳은 기획안 표를 썼다.
	       어긋난 목록과 이유, 기획안에 값이 없어 가정한 목록: departments/dev/docs/config-notes.md
	서버 전용  보안 임계값은 이 파일에 없다. 서버만 읽는 별도 모듈에 있다(이름과 위치: departments/dev/docs/config-notes.md 8절).
	       이 파일에는 그 모듈의 이름을 적지 않는다(보안 기준 §14.2: 클라이언트 복제 컨테이너 검색에서 0건이어야 한다).

	쓰는 법
	  local Config = require(ReplicatedStorage.Shared.Config)
	  Config.assertValid()                         -- 서버 시작 시 1회 (확률 합 100%, 단계 단조 증가, 필수 필드)
	  local zone = Config.Zones[2]                 -- 존·단계·레벨 번호로 바로 접근 (1부터)
	  local ore = Config.ById.Ore.Stone            -- id 로 접근
	  local dmg = Config.Formulas.swingDamage(2, strLevel)

	지켜야 할 규칙
	  1. 밸런스 숫자·표·확률은 이 파일에만 둔다. 다른 코드에 숫자를 직접 쓰지 않는다. (기획안 '기술 구조')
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

local ODDS_TOTAL = 10000

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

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

export type ValidateOptions = {
	config: any?, -- 검사할 설정 표(기본: 이 모듈). 밸런스 패치 후보를 미리 검사할 때 쓴다.
	requireProductIds: boolean?, -- true 면 asset ID 가 0(미설정)인 상품도 문제로 센다 (출시 점검용)
}

-- ===========================================================================
-- 2. 데이터
-- ===========================================================================

local Config = {}

-- ---------------------------------------------------------------------------
-- 2.0 메타 · 서버 · 보안 · 규칙
-- ---------------------------------------------------------------------------

Config.Meta = {
	gameName = "SimpleMinerTycoon",
	docVersion = "0.3", -- 기획안 버전
	docDate = "2026-11-09",
	-- 숫자나 구조를 바꿀 때마다 올린다(분석 이벤트·패치 기록용).
	-- 2: 기획안 v0.3 동기화(서버 5명, 랜덤 상자 이름, 그룹 가입 보상, 광고·정책 항목, 보안 임계값을 서버 전용 모듈로 분리)
	configVersion = 2,
	languages = { "ko", "en" }, -- [기획안 §기술 구조 접근성] 한국어·영어 동시 출시
	oddsTotalBp = ODDS_TOTAL, -- 확률표의 합(10000 = 100%). 서버 추첨은 NextInteger(1, oddsTotalBp)
}

-- [기획안 §월드·포탈 구조 '맵 배치', v0.3] 서버당 5명. 중앙 광장에 포탈 8개(존 수대로)가 있고 그 둘레에 개인 집 부지가 놓인다.
-- 서버 인원: 크리에이터 허브 설정이 5명이다(GAME_DESIGN §4, Open Cloud 로 serverSize 5 확인 2026-11-09).
--   Studio 의 Players.MaxPlayers 는 늦게 바뀔 수 있다.
-- 집 부지 수: CEO 가 검토 중이라 정해지지 않았다(8칸에서 바꿀지 미정. 집은 2주 차 범위라 그 전에 정한다).
--   homePlots 는 모양을 지키려고 둔 임시 값이다. 코드와 맵에 부지 수를 직접 쓰지 말고 이 값(또는 맵에 놓인 부지 수)에서 읽는다.
--   확정되면 homePlots 를 고치고 homePlotsDecided 를 true 로 바꾼다. 조건은 homePlots >= maxPlayers (플레이어마다 부지 1칸).
Config.Server = {
	maxPlayers = 5,
	portalsInPlaza = 8,
	homePlots = 8, -- 임시 값(미정)
	homePlotsDecided = false, -- CEO 결정 전까지 false
	homeFacilities = { "PickaxeShop", "BagShop", "BenchPress", "Treadmill", "PetStorage", "PremiumEggAltar" },
	zoneEntranceFacilities = { "Merchant", "CoinEgg", "PetCamp", "PlazaPortal" },
}

-- [기획안 §기술 구조] 판정은 전부 서버. 이 표는 모든 클라이언트로 복제되므로 클라이언트가 알아도 되는 값만 둔다.
-- 이동 검사의 허용 비율·검사 주기(v0.2 까지 여기 있었다)와 앞으로 생기는 모든 보안 임계값(슬랙, 유예, 점수, 킥 기준 등)은
-- 서버만 읽는 별도 모듈에 있다 (정보보안팀 검토 2026-11-09 발견 1, 보안 기준 SB-SV-03. 이름과 위치는 config-notes.md 8절).
-- validate() 는 이 표에 허용 목록(SECURITY_PUBLIC_KEYS) 밖의 키가 생기면 막는다.
Config.Security = {
	serverAuthoritative = true,
}

-- 기획안이 못 박은 '하지 않는다 / 한다' 규칙. 코드·상품 기획이 어기지 않도록 한곳에 둔다.
Config.Rules = {
	houseLevelCappedByUnlockedZone = true, -- [집] 집 레벨은 해금한 존 번호까지만
	machineMaxLevelFromHouse = true, -- [근력·스피드] 기구 최대 레벨은 집 레벨이 정한다
	noInfiniteBagPass = true, -- [가방과 무게] '무한 가방' 패스 없음
	noSellAnywherePass = true, -- [가방과 무게] '어디서나 판매' 패스 없음
	coinsNotSoldForRobux = true, -- [랜덤 상자(유료 랜덤 아이템)와 수익화] 코인은 로벅스로 팔지 않는다(코인 알을 유료 랜덤 아이템 범위 밖에 두기 위해)
	petTradingAllowed = false, -- [펫] 거래 없음
	rarePickaxeSurvivesShopUpgrade = true, -- [곡괭이] 상점 단계를 올려도 희귀 곡괭이는 버려지지 않는다
	premiumPetUsesHighestUnlockedZone = true, -- [펫] 프리미엄 펫은 '해금한 최고 존' 기준
	campPetGivesNoBagBonus = true, -- [펫 캠프] 배치한 펫은 가방 보너스를 주지 않는다
	eventCurrencyExpires = true, -- [장기 플레이 라이브 운영] 이벤트 화폐는 종료 시 소멸
	eventEggsSoldForRobux = false, -- 이벤트 알은 로벅스로 팔지 않는다
	abyssCrystalCosmeticOnly = true, -- [심연] 결정은 외형 전용 상점에만 쓴다
	receiptRecordedBeforeGrant = true, -- [기술 구조 결제] 영수증 ID 를 프로필에 기록한 뒤에만 PurchaseGranted 를 돌려준다
	zoneGimmicksDeferred = true, -- [월드·포탈 구조] 존별 기믹(모래바람, 용암 등)은 v1.0 이후로 미룬다
	noRewardForLikes = true, -- [리텐션 장치, v0.2] 좋아요(평가)를 대가로 주는 보상은 두지 않는다. 그룹 가입 보상만 있다
}

-- [기획안 §기술 구조 '저장'] ProfileStore(세션 잠금·자동 저장)로 플레이어당 프로필 1개.
-- 2단계 이후 시스템(펫·환생·시즌 등)의 필드도 처음부터 기본값으로 템플릿에 넣어 두면 나중에 세이브 이전이 필요 없다.
-- 라이브러리는 기획안 링크(ISFOR1 포크)가 아니라 원본 MadStudioRoblox/ProfileStore(Apache-2.0)를 쓴다(GAME_DESIGN §4).
Config.Save = {
	library = "ProfileStore",
	profilesPerPlayer = 1,
	profileContents = {
		"Coins", "PickaxeTier", "BagTier", "HouseLevel", "MachineLevels", "StatXp", "UnlockedZone", "Pets",
		"StepUpProgress", "PityCounters", "Rebirths", "TokenTree", "AbyssBestFloor", "SeasonProgress",
		"ProcessedReceiptIds", "LastSeenAt",
	},
}

-- [기획안 §기술 구조 '분석'] AnalyticsService 이벤트 용도
Config.Analytics = {
	onboardingFunnelApi = "LogOnboardingFunnelStepEvent", -- 첫 15분 단계(First15.milestones.step)
	economyApi = "LogEconomyEvent", -- 코인 획득·소비
	shopFunnelApi = "LogFunnelStepEvent", -- 상점 진입부터 구매까지
}

-- [기획안 §기술 구조 '개인정보', v0.2] 게임 진행 정보(UserId 포함)만 Roblox 안(DataStore, AnalyticsService)에 저장한다.
-- 외부 서버(HttpService)로 UserId나 채팅을 보내지 않는다. 밖에 쓰는 문구도 '개인정보를 수집하지 않음'이 아니라
-- '게임 진행 정보만 Roblox 안에 저장'으로 쓴다.
Config.Privacy = {
	storeInsideRobloxOnly = true,
	sendUserIdOrChatToExternalServer = false,
	publicWording = "게임 진행 정보만 Roblox 안에 저장",
}

-- [기획안 §핵심 요약, §기술 구조 '접근성'] 로블록스 유저의 80%가 모바일. 모바일 우선 UI, 저사양 이펙트 축소 옵션.
Config.Accessibility = {
	mobileFirst = true,
	mobileUserShare = 0.8,
	lowEffectsOption = true,
}

-- 처음 시작할 때의 상태. [기획안 §첫 15분 '0분'] + sim/balance.py P() 기본값
Config.StartingState = {
	coins = 0,
	pickaxeTier = 1,
	bagTier = 1,
	unlockedZone = 1,
	houseLevel = 1,
	strLevel = 1,
	spdLevel = 1,
	strXp = 0,
	spdXp = 0,
	machineLevels = { BenchPress = 1, Treadmill = 1 },
}

-- ---------------------------------------------------------------------------
-- 2.1 등급 · 광석 · 깊이 · 존   [기획안 §코어 루프, §월드·포탈 구조]
-- ---------------------------------------------------------------------------

local rarities: { Rarity } = {
	{ id = "Common", index = 1, name = "일반" },
	{ id = "Uncommon", index = 2, name = "고급" },
	{ id = "Rare", index = 3, name = "희귀" },
	{ id = "Epic", index = 4, name = "영웅" },
	{ id = "Legendary", index = 5, name = "전설" },
	{ id = "Mythic", index = 6, name = "신화" },
	{ id = "Secret", index = 7, name = "비밀" },
}
Config.Rarities = rarities

-- [광물 가치표] 고급은 일반 대비 가치 ×3·HP ×3.5·무게 ×1.2, 희귀는 가치 ×8·HP ×10·무게 ×1.5
-- [기획안 §월드·포탈 구조] 광석 노드는 서버 공유, 일반 15초·고급 30초·희귀 60초 뒤 다시 생긴다
local oreGrades: { OreGrade } = {
	{ id = "Common", index = 1, name = "일반", valueMultiplier = 1, hpMultiplier = 1, weightMultiplier = 1, respawnSeconds = 15 },
	{ id = "Uncommon", index = 2, name = "고급", valueMultiplier = 3, hpMultiplier = 3.5, weightMultiplier = 1.2, respawnSeconds = 30 },
	{ id = "Rare", index = 3, name = "희귀", valueMultiplier = 8, hpMultiplier = 10, weightMultiplier = 1.5, respawnSeconds = 60 },
}
Config.OreGrades = oreGrades

-- [기획안 §월드·포탈 구조] 다음 존의 일반 광석은 가치 8배·HP 4배·무게 1.25배, 포탈 비용은 존마다 17.5배
-- (새 존을 붙일 때 시뮬레이터로 표를 만들기 위한 성장 규칙. 표 자체는 아래 Ores/Zones 에 숫자로 있다)
-- [기획안 §밸런스 검증] 조정 손잡이 2개: 전체 속도는 portalCost(존당 ×17.5), 과금 격차는 VIP 판매 보너스와 프리미엄 펫 존 보정.
Config.ZoneGrowth = {
	oreValue = 8,
	oreHp = 4,
	oreWeight = 1.25,
	portalCost = 17.5, -- ← 전체 속도 손잡이
	baseOre = { value = 1, hp = 8, weight = 1 }, -- 존 1 일반 광석(돌)
}

-- [깊이 선택] 구역별 입구에서 거리와 광석 구성. 거리는 기획안의 대표값이고 구간 경계는 레벨 디자인이 정한다.
local depthBands: { DepthBand } = {
	{ id = "Entrance", index = 1, name = "입구", distanceStuds = 50, gradeSharesBp = { Common = pct(100), Uncommon = pct(0), Rare = pct(0) } },
	{ id = "Mid", index = 2, name = "중층", distanceStuds = 130, gradeSharesBp = { Common = pct(60), Uncommon = pct(40), Rare = pct(0) } },
	{ id = "Deep", index = 3, name = "심층", distanceStuds = 240, gradeSharesBp = { Common = pct(40), Uncommon = pct(35), Rare = pct(25) } },
}
Config.DepthBands = depthBands

-- [월드·포탈 구조 표] 8개 존. 1번 존의 포탈 비용 '기본'은 0, 필요 총 Lv '-'는 0.
local zones: { Zone } = {
	{ index = 1, id = "MeadowQuarry", name = "초원 채석장", portalCostCoins = 0, requiredTotalLevel = 0, recommendedPickaxe = 1, oreIds = { "Stone", "Coal", "Copper" } },
	{ index = 2, id = "DesertCanyon", name = "사막 협곡", portalCostCoins = 400, requiredTotalLevel = 10, recommendedPickaxe = 3, oreIds = { "Sandstone", "Iron", "Topaz" } },
	{ index = 3, id = "IceCave", name = "얼음 동굴", portalCostCoins = 7_000, requiredTotalLevel = 25, recommendedPickaxe = 5, oreIds = { "IceStone", "Silver", "Sapphire" } },
	{ index = 4, id = "JungleRuins", name = "정글 유적", portalCostCoins = 120_000, requiredTotalLevel = 50, recommendedPickaxe = 7, oreIds = { "MossStone", "Gold", "Emerald" } },
	{ index = 5, id = "VolcanoDepths", name = "화산 심층", portalCostCoins = 2_100_000, requiredTotalLevel = 80, recommendedPickaxe = 9, oreIds = { "Basalt", "Obsidian", "Ruby" } },
	{ index = 6, id = "CrystalChasm", name = "수정 심연", portalCostCoins = 38_000_000, requiredTotalLevel = 105, recommendedPickaxe = 11, oreIds = { "Quartz", "Amethyst", "Diamond" } },
	{ index = 7, id = "SkyIsland", name = "천공 섬", portalCostCoins = 660_000_000, requiredTotalLevel = 135, recommendedPickaxe = 13, oreIds = { "CloudStone", "Mithril", "Orichalcum" } },
	{ index = 8, id = "MeteorCrater", name = "운석 분화구", portalCostCoins = 11_000_000_000, requiredTotalLevel = 160, recommendedPickaxe = 15, oreIds = { "Meteorite", "StarShard", "CosmicCore" } },
}
Config.Zones = zones

-- [광물 가치표] 가치(코인) / HP / 무게(kg). 기획안 표의 값 그대로(유효숫자 2자리 반올림).
local ores: { Ore } = {
	{ id = "Stone", name = "돌", zone = 1, grade = "Common", value = 1, hp = 8, weight = 1.0 },
	{ id = "Coal", name = "석탄", zone = 1, grade = "Uncommon", value = 3, hp = 28, weight = 1.2 },
	{ id = "Copper", name = "구리", zone = 1, grade = "Rare", value = 8, hp = 80, weight = 1.5 },
	{ id = "Sandstone", name = "사암", zone = 2, grade = "Common", value = 8, hp = 32, weight = 1.2 },
	{ id = "Iron", name = "철", zone = 2, grade = "Uncommon", value = 24, hp = 110, weight = 1.5 },
	{ id = "Topaz", name = "토파즈", zone = 2, grade = "Rare", value = 64, hp = 320, weight = 1.9 },
	{ id = "IceStone", name = "빙석", zone = 3, grade = "Common", value = 64, hp = 130, weight = 1.6 },
	{ id = "Silver", name = "은", zone = 3, grade = "Uncommon", value = 190, hp = 450, weight = 1.9 },
	{ id = "Sapphire", name = "사파이어", zone = 3, grade = "Rare", value = 510, hp = 1_300, weight = 2.3 },
	{ id = "MossStone", name = "이끼석", zone = 4, grade = "Common", value = 510, hp = 510, weight = 2.0 },
	{ id = "Gold", name = "금", zone = 4, grade = "Uncommon", value = 1_500, hp = 1_800, weight = 2.3 },
	{ id = "Emerald", name = "에메랄드", zone = 4, grade = "Rare", value = 4_100, hp = 5_100, weight = 2.9 },
	{ id = "Basalt", name = "현무암", zone = 5, grade = "Common", value = 4_100, hp = 2_000, weight = 2.4 },
	{ id = "Obsidian", name = "흑요석", zone = 5, grade = "Uncommon", value = 12_000, hp = 7_200, weight = 2.9 },
	{ id = "Ruby", name = "루비", zone = 5, grade = "Rare", value = 33_000, hp = 20_000, weight = 3.7 },
	{ id = "Quartz", name = "석영", zone = 6, grade = "Common", value = 33_000, hp = 8_200, weight = 3.1 },
	{ id = "Amethyst", name = "자수정", zone = 6, grade = "Uncommon", value = 98_000, hp = 29_000, weight = 3.7 },
	{ id = "Diamond", name = "다이아몬드", zone = 6, grade = "Rare", value = 260_000, hp = 82_000, weight = 4.6 },
	{ id = "CloudStone", name = "구름석", zone = 7, grade = "Common", value = 260_000, hp = 33_000, weight = 3.8 },
	{ id = "Mithril", name = "미스릴", zone = 7, grade = "Uncommon", value = 790_000, hp = 110_000, weight = 4.6 },
	{ id = "Orichalcum", name = "오리할콘", zone = 7, grade = "Rare", value = 2_100_000, hp = 330_000, weight = 5.7 },
	{ id = "Meteorite", name = "운석", zone = 8, grade = "Common", value = 2_100_000, hp = 130_000, weight = 4.8 },
	{ id = "StarShard", name = "별조각", zone = 8, grade = "Uncommon", value = 6_300_000, hp = 460_000, weight = 5.7 },
	{ id = "CosmicCore", name = "코스믹 코어", zone = 8, grade = "Rare", value = 17_000_000, hp = 1_300_000, weight = 7.2 },
}
Config.Ores = ores

-- [기획안 §코어 루프 '채광 조작'] 홀드 방식. 서버가 거리(10스터드 이내)·스윙 간격·노드 HP 를 계산해 가방에 넣는다.
Config.Mining = {
	rangeStuds = 10,
	holdToMine = true,
	holdInputs = { "MouseButton1", "Touch", "ButtonR2" }, -- 마우스 왼쪽 버튼, 터치, 게임패드 R2
	clickSpamMining = false, -- 클릭 연타는 배제(오토클리커 방지)
	hitsRoundUp = true, -- 채광 시간 = ceil(HP ÷ 1회 데미지) × 스윙 간격
	nodesSharedPerServer = true,
	bagFullStopsMining = true, -- 가방이 차면 채광 정지 + '가방 가득' 알림 + 입구 방향 화살표
	bagFullShowsEntranceArrow = true,
	doubleDropAddsWeight = false, -- 가정: 더블 드롭은 가치만 늘리고 가방 무게는 늘리지 않는다(sim/balance.py trip() 과 같음)
}

-- ---------------------------------------------------------------------------
-- 2.2 곡괭이   [기획안 §곡괭이]
-- ---------------------------------------------------------------------------

-- 16단계. 단계마다 초당 데미지 약 2배, 스윙 간격 0.50 → 0.25초. 초당 데미지는 damage ÷ swingInterval (Formulas.pickaxeDps).
local pickaxes: { Pickaxe } = {
	{ tier = 1, id = "WornPickaxe", name = "낡은 곡괭이", damage = 4, swingInterval = 0.50, priceCoins = 0, unlockZone = 1 },
	{ tier = 2, id = "StonePickaxe", name = "돌 곡괭이", damage = 8, swingInterval = 0.48, priceCoins = 25, unlockZone = 1 },
	{ tier = 3, id = "CopperPickaxe", name = "구리 곡괭이", damage = 15, swingInterval = 0.47, priceCoins = 110, unlockZone = 2 },
	{ tier = 4, id = "IronPickaxe", name = "철 곡괭이", damage = 29, swingInterval = 0.45, priceCoins = 460, unlockZone = 2 },
	{ tier = 5, id = "SteelPickaxe", name = "강철 곡괭이", damage = 55, swingInterval = 0.43, priceCoins = 2_000, unlockZone = 3 },
	{ tier = 6, id = "SilverPickaxe", name = "은 곡괭이", damage = 110, swingInterval = 0.42, priceCoins = 8_500, unlockZone = 3 },
	{ tier = 7, id = "GoldPickaxe", name = "금 곡괭이", damage = 200, swingInterval = 0.40, priceCoins = 36_000, unlockZone = 4 },
	{ tier = 8, id = "EmeraldPickaxe", name = "에메랄드 곡괭이", damage = 390, swingInterval = 0.38, priceCoins = 160_000, unlockZone = 4 },
	{ tier = 9, id = "ObsidianPickaxe", name = "흑요석 곡괭이", damage = 760, swingInterval = 0.37, priceCoins = 670_000, unlockZone = 5 },
	{ tier = 10, id = "RubyPickaxe", name = "루비 곡괭이", damage = 1_400, swingInterval = 0.35, priceCoins = 2_900_000, unlockZone = 5 },
	{ tier = 11, id = "DiamondPickaxe", name = "다이아 곡괭이", damage = 2_700, swingInterval = 0.33, priceCoins = 12_000_000, unlockZone = 6 },
	{ tier = 12, id = "CrystalPickaxe", name = "크리스탈 곡괭이", damage = 5_200, swingInterval = 0.32, priceCoins = 53_000_000, unlockZone = 6 },
	{ tier = 13, id = "MithrilPickaxe", name = "미스릴 곡괭이", damage = 9_800, swingInterval = 0.30, priceCoins = 230_000_000, unlockZone = 7 },
	{ tier = 14, id = "OrichalcumPickaxe", name = "오리할콘 곡괭이", damage = 18_000, swingInterval = 0.28, priceCoins = 980_000_000, unlockZone = 7 },
	{ tier = 15, id = "StarlightPickaxe", name = "별빛 곡괭이", damage = 35_000, swingInterval = 0.27, priceCoins = 4_200_000_000, unlockZone = 8 },
	{ tier = 16, id = "CosmicPickaxe", name = "코스믹 곡괭이", damage = 66_000, swingInterval = 0.25, priceCoins = 18_000_000_000, unlockZone = 8 },
}
Config.Pickaxes = pickaxes

-- 희귀 곡괭이(로벅스 상자) = '외형 + 배율'. 현재 상점 단계의 데미지에 배율을 곱한다.
-- 확률·가격은 StepUp(곡괭이 상자) 에 있다.
local rarePickaxes: { RarePickaxeGrade } = {
	{ rarity = "Rare", damageMultiplier = 1.2, doubleDropBp = pct(0) },
	{ rarity = "Epic", damageMultiplier = 1.4, doubleDropBp = pct(5) },
	{ rarity = "Legendary", damageMultiplier = 1.7, doubleDropBp = pct(10), effectId = "MiningParticles", effectName = "채광 파티클" },
	{ rarity = "Mythic", damageMultiplier = 2.2, doubleDropBp = pct(15), effectId = "ExclusiveAura", effectName = "전용 오라(외형)" },
}
Config.RarePickaxes = rarePickaxes

-- 더블 드롭: 그 광석의 가치를 한 번 더 준다(가정: 시뮬레이터는 기댓값으로 가치 ×(1+확률)).
-- 중복 곡괭이: 같은 곡괭이를 1회당 +5% 강화, 최대 5회. 가정: 등급 배율에 (1 + 0.05 × 횟수)를 곱한다(합연산).
Config.RarePickaxeRules = {
	doubleDropValueMultiplier = 2,
	duplicateBonusPerCopy = 0.05,
	duplicateMaxCopies = 5,
}

-- ---------------------------------------------------------------------------
-- 2.3 가방 · 이동 · 스탯   [기획안 §가방과 무게, §근력·스피드와 훈련 기구]
-- ---------------------------------------------------------------------------

-- 14단계(10kg → 250kg). 실제 용량 = 가방 용량 × (1 + 장착 펫 보너스 합 + 가방 패스 50%) (Formulas.effectiveBagCapacity)
local bags: { Bag } = {
	{ tier = 1, id = "SmallPouch", name = "작은 주머니", capacityKg = 10, priceCoins = 0, unlockZone = 1 },
	{ tier = 2, id = "ClothBag", name = "천 가방", capacityKg = 13, priceCoins = 15, unlockZone = 1 },
	{ tier = 3, id = "LeatherBag", name = "가죽 가방", capacityKg = 16, priceCoins = 80, unlockZone = 1 },
	{ tier = 4, id = "MinerBackpack", name = "광부 배낭", capacityKg = 21, priceCoins = 410, unlockZone = 2 },
	{ tier = 5, id = "ReinforcedBackpack", name = "강화 배낭", capacityKg = 27, priceCoins = 2_100, unlockZone = 2 },
	{ tier = 6, id = "LargeBackpack", name = "대형 배낭", capacityKg = 34, priceCoins = 11_000, unlockZone = 3 },
	{ tier = 7, id = "ExplorerBackpack", name = "탐험가 배낭", capacityKg = 44, priceCoins = 58_000, unlockZone = 4 },
	{ tier = 8, id = "IronContainer", name = "철제 컨테이너", capacityKg = 56, priceCoins = 300_000, unlockZone = 4 },
	{ tier = 9, id = "JungleBackpack", name = "정글 배낭", capacityKg = 72, priceCoins = 1_600_000, unlockZone = 5 },
	{ tier = 10, id = "VolcanoBackpack", name = "화산 배낭", capacityKg = 92, priceCoins = 8_200_000, unlockZone = 5 },
	{ tier = 11, id = "CrystalContainer", name = "수정 컨테이너", capacityKg = 120, priceCoins = 43_000_000, unlockZone = 6 },
	{ tier = 12, id = "SkyBackpack", name = "천공 배낭", capacityKg = 150, priceCoins = 220_000_000, unlockZone = 7 },
	{ tier = 13, id = "DimensionBackpack", name = "차원 배낭", capacityKg = 190, priceCoins = 1_200_000_000, unlockZone = 7 },
	{ tier = 14, id = "CosmicBackpack", name = "코스믹 배낭", capacityKg = 250, priceCoins = 6_100_000_000, unlockZone = 8 },
}
Config.Bags = bags

-- 이동속도: WalkSpeed = (16 + 28·SPD/(SPD+100)) × (1 − P·적재량/용량),  P = 0.5·50/(50+STR)   (Formulas.walkSpeed)
-- 스피드는 한계 없이 올라도 속도가 44(=16+28)에 수렴한다.
Config.Movement = {
	baseWalkSpeed = 16, -- 로블록스 기본 이동속도
	speedBonusMax = 28,
	speedBonusHalfLevel = 100,
	maxLoadSlowdown = 0.5, -- 가득 찬 가방의 최대 감속(근력 0 기준)
	strHalfLevel = 50,
	speedAsymptote = 44,
	-- 기획안 표의 예시값(검산용)
	strSamples = {
		{ level = 1, maxSlowdownPct = 49 }, -- 본문: 근력 Lv 1 에서 49%
		{ level = 25, damageMultiplier = 1.25, maxSlowdownPct = 33 },
		{ level = 50, damageMultiplier = 1.50, maxSlowdownPct = 25 },
		{ level = 100, damageMultiplier = 2.00, maxSlowdownPct = 17 },
	} :: { StrSample },
	spdSamples = {
		{ level = 25, walkSpeed = 21.6 },
		{ level = 50, walkSpeed = 25.3 },
		{ level = 100, walkSpeed = 30.0 },
	} :: { SpdSample },
}

-- 근력·스피드 레벨 곡선. 다음 레벨까지 필요한 XP 는 레벨마다 12% 늘고(Lv 1 에서 20 XP), 상한은 없다.
-- 근력은 채광 데미지 +1%/Lv 와 무게 감속 완화를, 스피드는 이동속도를 올린다. 포탈 조건은 근력+스피드 총 Lv.
Config.Stats = {
	startLevel = 1,
	xpBase = 20,
	xpGrowth = 1.12,
	strDamagePerLevel = 0.01,
	hasLevelCap = false,
}

-- ---------------------------------------------------------------------------
-- 2.4 훈련 기구   [기획안 §근력·스피드와 훈련 기구]
-- ---------------------------------------------------------------------------

-- 집에 있는 기구 2대가 접속 중 자동으로 훈련한다. 올라타서 직접 훈련하면 3배.
-- 초당 XP = 0.25 × 1.3^(Lv−1),  다음 Lv 비용 = 15 × 1.55^(Lv−1) 을 2자리 유효숫자로 반올림(Formulas.machineUpgradeCost)
-- 기구 최대 레벨은 집 레벨이 정한다(Houses.machineMaxLevel).
Config.Machines = {
	list = {
		{ id = "BenchPress", name = "벤치프레스", stat = "STR" },
		{ id = "Treadmill", name = "러닝머신", stat = "SPD" },
	} :: { MachineDef },
	startLevel = 1,
	xpPerSecondBase = 0.25,
	xpPerSecondGrowth = 1.3,
	upgradeCostBase = 15,
	upgradeCostGrowth = 1.55,
	standingMultiplier = 3, -- 올라타서 직접 훈련
	-- 기획안 표의 예시값(검산용). 40 레벨은 '최대'라 비용이 없다.
	samples = {
		{ level = 1, xpPerSecond = 0.25, upgradeCost = 15 },
		{ level = 5, xpPerSecond = 0.71, upgradeCost = 85 },
		{ level = 10, xpPerSecond = 2.65, upgradeCost = 770 },
		{ level = 15, xpPerSecond = 9.84, upgradeCost = 6_900 },
		{ level = 20, xpPerSecond = 36.6, upgradeCost = 62_000 },
		{ level = 25, xpPerSecond = 136, upgradeCost = 550_000 },
		{ level = 30, xpPerSecond = 504, upgradeCost = 5_000_000 },
		{ level = 35, xpPerSecond = 1_871, upgradeCost = 44_000_000 },
		{ level = 40, xpPerSecond = 6_946 },
	} :: { MachineSample },
}

-- 기구 속도 배율(로벅스, 영구, 순서대로 구매). 두 기구에 모두 적용된다. 필요 XP 가 레벨당 1.12배라
-- 배율 M 은 같은 시간 대비 약 log(M)/log(1.12) 레벨을 더 준다. assetId 0 = 개발자 상품 미생성.
local machineBoosts: { MachineBoost } = {
	{ tier = 1, id = "MachineBoostX2", name = "기구 속도 x2", multiplier = 2, priceRobux = 5, extraLevelsPerStat = 6, assetId = 0 },
	{ tier = 2, id = "MachineBoostX3", name = "기구 속도 x3", multiplier = 3, priceRobux = 15, extraLevelsPerStat = 10, assetId = 0 },
	{ tier = 3, id = "MachineBoostX5", name = "기구 속도 x5", multiplier = 5, priceRobux = 29, extraLevelsPerStat = 14, assetId = 0 },
	{ tier = 4, id = "MachineBoostX8", name = "기구 속도 x8", multiplier = 8, priceRobux = 49, extraLevelsPerStat = 18, assetId = 0 },
	{ tier = 5, id = "MachineBoostX12", name = "기구 속도 x12", multiplier = 12, priceRobux = 99, extraLevelsPerStat = 22, assetId = 0 },
	{ tier = 6, id = "MachineBoostX20", name = "기구 속도 x20", multiplier = 20, priceRobux = 199, extraLevelsPerStat = 26, assetId = 0 },
	{ tier = 7, id = "MachineBoostX35", name = "기구 속도 x35", multiplier = 35, priceRobux = 349, extraLevelsPerStat = 31, assetId = 0 },
	{ tier = 8, id = "MachineBoostX60", name = "기구 속도 x60", multiplier = 60, priceRobux = 599, extraLevelsPerStat = 36, assetId = 0 },
}
Config.MachineBoosts = machineBoosts

-- ---------------------------------------------------------------------------
-- 2.5 집(하우스)   [기획안 §집(하우스)]
-- ---------------------------------------------------------------------------

-- 집 외형: 텐트 → 오두막 → 통나무집 → 광산 저택 → 요새 → 수정 궁전 → 하늘 성 → 우주 기지
-- (기획안 본문의 '테트'는 '텐트'의 오타로 보고 텐트로 썼다.) 레벨 1의 가격 '기본'은 0, 수레 '-'는 0시간.
local houses: { House } = {
	{ level = 1, id = "Tent", name = "텐트", priceCoins = 0, petEquipSlots = 3, campSlots = 0, cartHours = 0, machineMaxLevel = 5, sellBonus = 0 },
	{ level = 2, id = "Hut", name = "오두막", priceCoins = 400, petEquipSlots = 3, campSlots = 1, cartHours = 1, machineMaxLevel = 10, sellBonus = 0.05 },
	{ level = 3, id = "LogCabin", name = "통나무집", priceCoins = 6_500, petEquipSlots = 4, campSlots = 1, cartHours = 2, machineMaxLevel = 15, sellBonus = 0.10 },
	{ level = 4, id = "MineManor", name = "광산 저택", priceCoins = 100_000, petEquipSlots = 4, campSlots = 2, cartHours = 3, machineMaxLevel = 20, sellBonus = 0.15 },
	{ level = 5, id = "Fortress", name = "요새", priceCoins = 1_700_000, petEquipSlots = 5, campSlots = 2, cartHours = 4, machineMaxLevel = 25, sellBonus = 0.20 },
	{ level = 6, id = "CrystalPalace", name = "수정 궁전", priceCoins = 27_000_000, petEquipSlots = 5, campSlots = 3, cartHours = 6, machineMaxLevel = 30, sellBonus = 0.25 },
	{ level = 7, id = "SkyCastle", name = "하늘 성", priceCoins = 440_000_000, petEquipSlots = 6, campSlots = 3, cartHours = 8, machineMaxLevel = 35, sellBonus = 0.30 },
	{ level = 8, id = "SpaceBase", name = "우주 기지", priceCoins = 7_100_000_000, petEquipSlots = 6, campSlots = 4, cartHours = 12, machineMaxLevel = 40, sellBonus = 0.40 },
}
Config.Houses = houses

-- ---------------------------------------------------------------------------
-- 2.6 펫 · 코인 알 · 캠프   [기획안 §펫]
-- ---------------------------------------------------------------------------

-- 가방 보너스 = 기본값 × (1 + 0.25 × (부화한 존 − 1))  (Formulas.petBagBonus)
-- 프리미엄 펫은 '내가 해금한 최고 존'을 부화 존으로 계산한다. 영웅 이상만 캠프 자동 채광을 한다.
local petRarities: { PetRarity } = {
	{ rarity = "Common", bagBonus = 0.05, docBagBonusZone8Pct = 14, autoMinePower = 0, sources = { "CoinEgg" } },
	{ rarity = "Uncommon", bagBonus = 0.10, docBagBonusZone8Pct = 28, autoMinePower = 0, sources = { "CoinEgg" } },
	{ rarity = "Rare", bagBonus = 0.20, docBagBonusZone8Pct = 55, autoMinePower = 0, sources = { "CoinEgg", "PremiumEgg" } },
	{ rarity = "Epic", bagBonus = 0.35, docBagBonusZone8Pct = 96, autoMinePower = 0.05, sources = { "CoinEgg", "PremiumEgg", "Zone3Quest" } },
	{ rarity = "Legendary", bagBonus = 0.60, docBagBonusZone8Pct = 165, autoMinePower = 0.10, sources = { "CoinEgg", "PremiumEgg" } },
	{ rarity = "Mythic", bagBonus = 1.00, docBagBonusZone8Pct = 275, autoMinePower = 0.20, sources = { "PremiumEgg" } },
	{ rarity = "Secret", bagBonus = 1.50, docBagBonusZone8Pct = 413, autoMinePower = 0.35, sources = { "PremiumEgg" } },
}

Config.Pets = {
	rarities = petRarities,
	bagBonusZoneScale = 0.25,
	storageSlots = 50, -- 펫 보관함
	tradable = false,
}

-- 코인 알: 각 존 입구에서 판다. 확률은 존과 관계없이 같다. 코인 알 확률도 구매 전에 공개한다.
-- 환생 토큰 '행운의 알'은 영웅 확률을 +0.5%p/Lv 올린다(표시 확률도 함께 갱신). 가정: 올라간 만큼 일반 확률에서 뺀다.
Config.CoinEggs = {
	pricesByZone = { 30, 280, 2_700, 26_000, 240_000, 2_300_000, 22_000_000, 210_000_000 },
	odds = { Common = pct(55), Uncommon = pct(30), Rare = pct(11), Epic = pct(3.5), Legendary = pct(0.5) } :: OddsBp,
	luckTakesFromRarity = "Common",
	showOddsBeforePurchase = true,
}

-- [펫 캠프 규칙] 자동 채광력 = 배치한 존의 진입 권장 곡괭이 초당 데미지 × 등급 계수(Pets.rarities.autoMinePower)
-- 펫이 캔 광석은 즉시 코인으로 환산돼 캠프 옆 '광산 수레'에 쌓이고, 수레를 터치하면 정산된다.
-- 수레는 집 레벨에 따라 1~12시간분까지 담고 오프라인 중에도 찬다. (존 3 진입 퀘스트 보상 = Retention.zoneQuests.zone3Reward)
Config.Camp = {
	minRarity = "Epic",
	placedPetGivesBagBonus = false,
	powerBasis = "ZoneRecommendedPickaxeDps",
	cartSettleByTouch = true,
	cartFillsWhileOffline = true,
	-- 가정(sim/balance.py passive_rate): 캠프 펫은 그 존의 일반 광석만 캐고, 수레 정산에도 판매 배율이 붙는다.
	minedOreGrade = "Common",
	appliesSellMultiplier = true,
}

-- ---------------------------------------------------------------------------
-- 2.7 랜덤 상자(스텝업)   [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화]
-- ---------------------------------------------------------------------------

-- 화면과 대외 글에서는 로블록스 공식 용어인 '유료 랜덤 아이템' 또는 '랜덤 상자'로 쓴다(기획안 v0.2).
-- 단계별 가격 구조는 '스텝업 랜덤 상자'(펫 알·곡괭이 상자 2종)다. 아래 StepUp.displayName 이 화면에 쓰는 이름이다.
-- 단계: 1회 → 3회 → 5회 → 10회 → 10회, 5단계를 사야 1단계로 돌아간다(한 바퀴 29회).
-- 3단계는 마지막 1회 영웅 이상 확정, 4단계는 마지막 1회 전설 이상 확정, 5단계는 신화(·비밀) 확률 2배.
-- 확정 칸은 해당 등급 이상의 확률만 다시 100%로 나눈 표다. 이 표를 서버 추첨과 UI 가 똑같이 읽는다.
-- 천장: 신화 이상 50회, 단계와 상관없이 누적. (확률 보기·천장 규칙·누적 횟수는 UI 에 항상 표시)
local petEggBanner: StepUpBanner = {
	id = "PetEgg",
	name = "프리미엄 펫 알",
	odds = {
		Base = { Rare = pct(50), Epic = pct(35), Legendary = pct(12), Mythic = pct(2.7), Secret = pct(0.3) },
		Boosted = { Rare = pct(46), Epic = pct(35), Legendary = pct(13), Mythic = pct(5.4), Secret = pct(0.6) },
	},
	steps = {
		{ step = 1, id = "PetEggStep1", pulls = 1, priceRobux = 5, oddsKey = "Base", assetId = 0 },
		{ step = 2, id = "PetEggStep2", pulls = 3, priceRobux = 25, oddsKey = "Base", assetId = 0 },
		{
			step = 3,
			id = "PetEggStep3",
			pulls = 5,
			priceRobux = 49,
			oddsKey = "Base",
			guarantee = { minRarity = "Epic", odds = { Epic = pct(70), Legendary = pct(24), Mythic = pct(5.4), Secret = pct(0.6) } },
			assetId = 0,
		},
		{
			step = 4,
			id = "PetEggStep4",
			pulls = 10,
			priceRobux = 119,
			oddsKey = "Base",
			guarantee = { minRarity = "Legendary", odds = { Legendary = pct(80), Mythic = pct(18), Secret = pct(2) } },
			assetId = 0,
		},
		{ step = 5, id = "PetEggStep5", pulls = 10, priceRobux = 179, oddsKey = "Boosted", assetId = 0 },
	},
	cyclePulls = 29,
	cyclePriceRobux = 377,
	pity = { threshold = 50, minRarity = "Mythic", resolvesTo = "Mythic", countsAcrossSteps = true, resetsOnMythicOrAbove = true },
	docMeanRobuxToMythic = 300, -- 기획안 '약 300'(stepup.py 299)
	docMedianRobuxToMythic = 198,
	docWorstRobuxToMythic = 754,
}

local pickaxeCrateBanner: StepUpBanner = {
	id = "PickaxeCrate",
	name = "곡괭이 상자",
	odds = {
		Base = { Rare = pct(55), Epic = pct(32), Legendary = pct(11), Mythic = pct(2) },
		Boosted = { Rare = pct(53), Epic = pct(32), Legendary = pct(11), Mythic = pct(4) },
	},
	steps = {
		{ step = 1, id = "PickaxeCrateStep1", pulls = 1, priceRobux = 9, oddsKey = "Base", assetId = 0 },
		{ step = 2, id = "PickaxeCrateStep2", pulls = 3, priceRobux = 29, oddsKey = "Base", assetId = 0 },
		{
			step = 3,
			id = "PickaxeCrateStep3",
			pulls = 5,
			priceRobux = 69,
			oddsKey = "Base",
			-- 기획안은 71.1 / 24.4 / 4.4 (합 99.9%)로 적었다. 합을 정확히 100%로 맞추려고 0.1%p 를 전설에 붙였다. (config-notes.md 참고)
			guarantee = { minRarity = "Epic", odds = { Epic = pct(71.1), Legendary = pct(24.5), Mythic = pct(4.4) } },
			assetId = 0,
		},
		{
			step = 4,
			id = "PickaxeCrateStep4",
			pulls = 10,
			priceRobux = 149,
			oddsKey = "Base",
			guarantee = { minRarity = "Legendary", odds = { Legendary = pct(84.6), Mythic = pct(15.4) } },
			assetId = 0,
		},
		{ step = 5, id = "PickaxeCrateStep5", pulls = 10, priceRobux = 229, oddsKey = "Boosted", assetId = 0 },
	},
	cyclePulls = 29,
	cyclePriceRobux = 485,
	pity = { threshold = 50, minRarity = "Mythic", resolvesTo = "Mythic", countsAcrossSteps = true, resetsOnMythicOrAbove = true },
	docMeanRobuxToMythic = 490, -- 기획안 '약 490'(stepup.py 488)
	docMedianRobuxToMythic = 485,
	docWorstRobuxToMythic = 970,
}

Config.StepUp = {
	displayName = "스텝업 랜덤 상자", -- 단계별 구조를 화면과 대외 글에서 부르는 이름 (기획안 v0.2)
	paidRandomItemName = "랜덤 상자", -- 유료 랜덤 아이템 전체를 부르는 이름 (확정 구매 탭과 구분할 때 쓴다)
	banners = { petEggBanner, pickaxeCrateBanner } :: { StepUpBanner },
	cycleRestartsAfterStep = 5, -- 5단계를 사야 1단계로 돌아간다(싼 단계만 골라 살 수 없다)
	serverHoldsStep = true, -- 스텝업 단계·천장 카운트는 서버(프로필)가 들고 있다. 클라이언트가 건너뛸 수 없다.
}

-- ---------------------------------------------------------------------------
-- 2.8 상품(패스·개발자 상품)   [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화]
-- ---------------------------------------------------------------------------

-- 영구 패스 6종. assetId 0 = 게임 패스 미생성. 효과는 판매 배율(Formulas.sellMultiplier)과 슬롯·용량 규칙에서 읽는다.
local gamePasses: { GamePass } = {
	{ id = "DoubleCoins", name = "2배 코인", priceRobux = 199, effectText = "판매 코인 ×2", assetId = 0, sellMultiplier = 2 },
	-- VIP 판매 보너스(sellBonus)는 과금 격차 조정 손잡이다(리스크 표: 격차가 크면 VIP 보너스·프리미엄 펫 존 보정을 낮춘다).
	{ id = "Vip", name = "VIP", priceRobux = 149, effectText = "판매 +20%, 수레 보관 시간 2배, 이름표", assetId = 0, sellBonus = 0.2, cartHoursMultiplier = 2, nameTag = true },
	{ id = "BagPlus50", name = "가방 +50%", priceRobux = 149, effectText = "가방 용량 +50%", assetId = 0, bagCapacityBonus = 0.5 },
	{ id = "PetSlotsPlus2", name = "펫 장착 +2", priceRobux = 199, effectText = "장착 슬롯 +2", assetId = 0, petEquipSlots = 2 },
	{ id = "CampSlotsPlus2", name = "캠프 +2", priceRobux = 199, effectText = "펫 캠프 슬롯 +2", assetId = 0, campSlots = 2 },
	{ id = "TripleHatch", name = "3연속 부화", priceRobux = 49, effectText = "코인 알 3개 동시 부화(편의)", assetId = 0, hatchCount = 3 },
}
Config.GamePasses = gamePasses

-- 개발자 상품 중 기구 속도 배율(Config.MachineBoosts)과 스텝업(Config.StepUp)을 뺀 나머지.
-- ConfirmedPurchase: PolicyService 가 유료 랜덤 아이템을 제한한 유저에게 랜덤 상자 대신 보여 주는 '확정 구매' (기댓값 기준 가격)
-- 이 유저는 랜덤 상자를 살 수 없다. 화면에서 숨기는 것만으로는 부족하고 서버도 구매를 거부한다(Policy.serverRejectsRestrictedPaidRandom).
local devProducts: { DevProduct } = {
	{ id = "SeasonPass", name = "시즌 패스", kind = "SeasonPass", priceRobux = 99, assetId = 0, effectText = "프리미엄 트랙 보상(한정 외형·부스트)", durationWeeks = 4 },
	{ id = "CoinBoost", name = "코인 부스트", kind = "Boost", priceRobux = 19, assetId = 0, effectText = "30분간 코인 ×2", durationMinutes = 30, multiplier = 2, scope = "SellCoins" },
	{ id = "TrainingTurbo", name = "훈련 터보", kind = "Boost", priceRobux = 15, assetId = 0, effectText = "30분간 기구 ×3", durationMinutes = 30, multiplier = 3, scope = "MachineXp" },
	{ id = "ConfirmedEpicPet", name = "영웅 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 39, assetId = 0, effectText = "영웅 펫 1마리", grantKind = "Pet", rarity = "Epic" },
	{ id = "ConfirmedLegendaryPet", name = "전설 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 109, assetId = 0, effectText = "전설 펫 1마리", grantKind = "Pet", rarity = "Legendary" },
	{ id = "ConfirmedMythicPet", name = "신화 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 299, assetId = 0, effectText = "신화 펫 1마리", grantKind = "Pet", rarity = "Mythic" },
	{ id = "ConfirmedEpicPickaxe", name = "영웅 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 49, assetId = 0, effectText = "영웅 곡괭이 1개", grantKind = "Pickaxe", rarity = "Epic" },
	{ id = "ConfirmedLegendaryPickaxe", name = "전설 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 149, assetId = 0, effectText = "전설 곡괭이 1개", grantKind = "Pickaxe", rarity = "Legendary" },
	{ id = "ConfirmedMythicPickaxe", name = "신화 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 489, assetId = 0, effectText = "신화 곡괭이 1개", grantKind = "Pickaxe", rarity = "Mythic" },
}
Config.DevProducts = devProducts

-- [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화 '로블록스 정책 준수'] + '매출 감각'
Config.Policy = {
	showOddsBeforePurchase = true, -- 모든 결과와 실제 확률을 구매 전에 표시. 합은 정확히 100%
	showPityRuleAndCounterAlways = true, -- 천장·단계별 확정 칸의 규칙과 현재 누적 횟수를 항상 표시
	restrictedFallback = "ConfirmedPurchaseTab", -- PolicyService:ArePaidRandomItemsRestricted 가 참인 유저에게는 랜덤 상자 대신 '확정 구매' 탭을 보여 준다
	serverRejectsRestrictedPaidRandom = true, -- [v0.2] 제한 유저가 랜덤 상자 상품을 직접 호출해도 서버가 구매를 거부한다. 화면에서 숨기는 것만으로는 부족하다
	cachePolicyOnJoin = true, -- 입장 시 GetPolicyInfoForPlayerAsync 결과를 캐시. 서버의 구매 처리도 같은 결과로 제한 유저를 거른다
	koreaDisclosureRevenueThresholdKrw = 100_000_000, -- 한국 게임산업법: 3년 평균 매출 1억원 초과 사업자부터 확률 공개 의무
	koreaDisclosureScopeConfirmed = false, -- [v0.2] 현재 비해당으로 보이나 확정이 아니다(해외 플랫폼을 거치는 경우 등). 확인되면 true
	koreaDisclosureExternalCheckBeforeRevenue = true, -- 매출이 나기 전에 외부 전문가에게 적용 범위를 확인한다. 게임 안 확률 표기는 처음부터 지킨다
}

Config.Business = {
	targetAgeGroup = "Teens", -- 결정 사항: 타깃 10대 → 저가 상품 중심의 가격 정책(v0.2 표현)
	developerShare = 0.7, -- 패스·개발자 상품 매출의 개발자 몫
	devExUsdPerRobux = 0.0038,
	mainPriceBandRobux = { min = 5, max = 199 }, -- 저가 상품 중심: 주요 상품 5~199
	passPriceBandRobux = { min = 49, max = 199 },
	firstPurchaseRobux = 5,
	-- 기획안 리스크 표: '5로벅스 첫 결제 상품 3종'. 곡괭이 상자 1단계는 표에서 9로벅스라 5로벅스가 아니다(노트 참고).
	firstPurchaseProductIds = { "MachineBoostX2", "PetEggStep1", "PickaxeCrateStep1" },
}

-- [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화 '광고 비중', v0.2] 광고 비중은 낮게 잡는다.
-- 보상형 동영상 광고는 출시 빌드에 넣지 않는다(enabledAtLaunch = false). 나중에 넣을 때도 만 13세 미만에게는 광고 버튼 자체를 숨기고
-- 절대 보여 주지 않는다. 넣더라도 '광고 보고 30분 코인 ×1.5'를 하루 3회까지 선택형으로만 두고, 강제 노출 광고는 넣지 않는다.
-- 출시 후에 쓸 값(boost*, dailyLimit)은 지우지 않고 남겨 둔다.
Config.Ads = {
	rewardedVideo = {
		enabledAtLaunch = false, -- 출시 빌드 제외. 출시 후에 켤 때만 true
		minAge = 13, -- 이 나이 미만에게는 보여 주지 않는다
		hiddenBelowMinAge = true, -- 만 13세 미만에게는 광고 버튼 자체를 숨긴다
		optionalOnly = true,
		boostDurationMinutes = 30,
		boostCoinMultiplier = 1.5,
		dailyLimit = 3,
	},
	forcedAds = false,
}

-- ---------------------------------------------------------------------------
-- 2.9 환생 · 심연 · 시즌 · 라이브 운영   [기획안 §장기 플레이]
-- ---------------------------------------------------------------------------

-- 환생(★): 조건을 채우면 코인을 내고 존 1부터 다시 시작하는 대신 판매 배율과 환생 토큰을 영구로 얻는다.
-- 배율 = 1 + 0.3×★ (+ 토큰: 상인 흥정 +2%/Lv). 표의 누적 배율은 토큰을 모두 판매 노드에 넣은 경우(★당 +4%p).
-- ★11부터: 심연 요구 층이 10씩, 비용이 2.5배씩 늘어 끝이 없다(Formulas.rebirthRequirement).
local rebirthStars: { RebirthStar } = {
	{ star = 1, requiredZone = 5, requiredAbyssFloor = 0, costCoins = 10_500_000, cumulativeSellMultiplier = 1.34 },
	{ star = 2, requiredZone = 6, requiredAbyssFloor = 0, costCoins = 190_000_000, cumulativeSellMultiplier = 1.68 },
	{ star = 3, requiredZone = 7, requiredAbyssFloor = 0, costCoins = 3_300_000_000, cumulativeSellMultiplier = 2.02 },
	{ star = 4, requiredZone = 8, requiredAbyssFloor = 0, costCoins = 55_000_000_000, cumulativeSellMultiplier = 2.36 },
	{ star = 5, requiredZone = 8, requiredAbyssFloor = 0, costCoins = 138_000_000_000, cumulativeSellMultiplier = 2.70 },
	{ star = 6, requiredZone = 8, requiredAbyssFloor = 0, costCoins = 344_000_000_000, cumulativeSellMultiplier = 3.04 },
	{ star = 7, requiredZone = 8, requiredAbyssFloor = 0, costCoins = 859_000_000_000, cumulativeSellMultiplier = 3.38 },
	{ star = 8, requiredZone = 8, requiredAbyssFloor = 0, costCoins = 2_150_000_000_000, cumulativeSellMultiplier = 3.72 },
	{ star = 9, requiredZone = 8, requiredAbyssFloor = 10, costCoins = 5_370_000_000_000, cumulativeSellMultiplier = 4.06 },
	{ star = 10, requiredZone = 8, requiredAbyssFloor = 20, costCoins = 13_400_000_000_000, cumulativeSellMultiplier = 4.40 },
}

-- 환생 토큰 트리(환생마다 토큰 2개). 캠프 확장만 레벨당 토큰 5개다.
-- 가정: 나머지 노드는 레벨당 토큰 1개(sim/rebirth.py: 토큰 1개 = 판매 +2%). 노드마다 perLevel 의 키는 효과 이름이다.
local tokenNodes: { TokenNode } = {
	{ id = "MerchantHaggle", name = "상인 흥정", effectText = "판매 +2%", maxLevel = 25, tokensPerLevel = 1, perLevel = { sellBonus = 0.02 } },
	{ id = "BigPouch", name = "큰 주머니", effectText = "가방 용량 +5%", maxLevel = 10, tokensPerLevel = 1, perLevel = { bagCapacityBonus = 0.05 } },
	{ id = "HeadStart", name = "선행 투자", effectText = "환생 직후 곡괭이 시작 단계 +1", maxLevel = 4, tokensPerLevel = 1, perLevel = { startPickaxeTier = 1 } },
	{ id = "SteadyTraining", name = "꾸준한 훈련", effectText = "기구 XP +10%", maxLevel = 10, tokensPerLevel = 1, perLevel = { machineXpBonus = 0.10 } },
	{ id = "CampExpansion", name = "캠프 확장", effectText = "펫 캠프 슬롯 +1", maxLevel = 2, tokensPerLevel = 5, perLevel = { campSlots = 1 } },
	{ id = "LuckyEgg", name = "행운의 알", effectText = "코인 알 영웅 확률 +0.5%p", maxLevel = 4, tokensPerLevel = 1, perLevel = { coinEggEpicBp = pct(0.5) } },
}

Config.Rebirth = {
	stars = rebirthStars,
	tokensPerRebirth = 2,
	sellBonusPerStar = 0.3,
	sellBonusPerMerchantLevel = 0.02,
	-- ★ 11 이상. requiredZone 은 마지막 표 항목(★10)과 같다.
	beyondTable = { abyssFloorStep = 10, costGrowth = 2.5 },
	-- 비용 규칙(sim/rebirth.py fee_table): ★1~3 = 요구 존 포탈 비용 × 5, ★4 이후 ★마다 ×2.5. 표는 이 값을 반올림한 것이다.
	feeRule = { portalCostMultiplier = 5, growthFromStar4 = 2.5 },
	-- 초기화되는 것 / 유지되는 것
	resets = { "Coins", "PickaxeTier", "BagTier", "UnlockedZones", "HouseLevel", "MachineLevels", "StrSpdLevelAndXp" },
	keeps = { "Pets", "RandomBoxPickaxes", "RobuxProductEffects", "TokenTree", "OreCodex", "AbyssBestFloor", "UnlockedHouseSkins" },
	tokenTree = tokenNodes,
	-- ★ 표시. 머리 위 이름표 '★7 닉네임', 채팅 [★7] 태그, 리더보드 '환생' 칸. 색은 구간별(CEO 초안 스크립트와 같은 값).
	display = {
		attributeName = "Rebirths", -- player:SetAttribute("Rebirths", n) — scripts/RebirthStars.server.lua
		leaderstatName = "환생",
		nameFormat = "★%d %s",
		chatTagFormat = "[★%d]",
		tagTiers = {
			{ minStar = 10, name = "보라", hex = "#B388FF" },
			{ minStar = 5, name = "골드", hex = "#F5C518" },
			{ minStar = 1, name = "브론즈", hex = "#CD7F32" },
		} :: { RebirthTagTier },
	},
}

-- 끝없는 심연(존 8 첫 도달 시 해금, 기록은 계정에 남음)
Config.Abyss = {
	unlockZone = 8,
	recordedOnAccount = true,
	-- 층마다 광석 가치 ×2.2, HP ×2, 무게 +3%.
	-- 가정: '+3%'는 ×2.2·×2 와 같은 층별 복리(×1.03)로 읽었다. 기준 광석은 존 8 광석, 첫 층의 배율은 미정(노트 참고).
	perFloor = { valueMultiplier = 2.2, hpMultiplier = 2, weightGrowth = 1.03 },
	oresToClearFloor = 50, -- 그 층 광석 50개를 캐면 다음 층이 열린다
	-- 상점 곡괭이 16단계 뒤의 '곡괭이 강화': +1마다 데미지 ×1.25, 비용 ×3 (기본 비용은 기획안에 없음 → 구현 전 확정)
	pickaxeEnhancement = { startsAfterPickaxeTier = 16, damageMultiplierPerLevel = 1.25, costMultiplierPerLevel = 3 },
	crystal = { everyFloors = 5, cosmeticShopOnly = true }, -- 5층마다 '심연 결정'. 능력치는 팔지 않는다
	paletteChangeEveryFloors = 10, -- 10층마다 팔레트만 바꿔 새 아트 없이 풍경이 변한다
	leaderboards = { weeklyBestFloor = true, weeklyResets = true, allTimeBestFloor = true },
}

Config.Season = {
	durationWeeks = 4,
	tiers = 30,
	tracks = { "Free", "Premium" },
	premiumProductId = "SeasonPass", -- 99로벅스(DevProducts)
	premiumRewards = { "LimitedPetSkin", "PickaxeSkin", "Boost" },
	xpSources = { "DailyQuest", "WeeklyQuest" },
}

-- [라이브 운영 주기 표] 매일 퀘스트 3개(약 15분)는 풀에서 자동 추첨, 매주 퀘스트 5개·심연 주간 순위 보상·밸런스 패치(Config 수정),
-- 2주마다 이벤트(기존 존 재활용), 4주마다 시즌, 6~8주마다 신규 존과 ★ 상한 확장(로우폴리 키트 재색칠).
Config.LiveOps = {
	dailyQuests = { count = 3, minutes = 15, drawnFromPool = true },
	weeklyQuests = { count = 5 },
	weeklyAbyssRankingRewards = true,
	event = { everyWeeks = 2, reusesExistingZones = true },
	seasonEveryWeeks = 4,
	newZoneEveryWeeks = { min = 6, max = 8 },
	questRewardKinds = { "Coins", "Boost", "SeasonXp" },
}

-- ---------------------------------------------------------------------------
-- 2.10 리텐션 · 튜토리얼   [기획안 §리텐션 장치, §첫 15분]
-- ---------------------------------------------------------------------------

Config.Retention = {
	attendance = {
		days = 7,
		-- 1~6일차: 코인(현재 존 기준 5~10분 수입)·훈련 터보·코인 부스트. 일차별 배정은 기획안에 없다(디자인 확인 필요).
		coinIncomeMinutes = { min = 5, max = 10 },
		daysOneToSixPool = { "Coins", "TrainingTurbo", "CoinBoost" },
		-- 7일차: 펫 알 스텝업 1단계 1회 무료(무료 랜덤 보상도 확률을 똑같이 표시)
		daySeven = { kind = "PetEggStepUp", step = 1, pulls = 1, free = true },
	},
	playtimeRewardMinutes = { 5, 15, 30, 60 }, -- 부스트와 코인(세부 보상은 기획안에 없음)
	offlineCartSource = "Houses.cartHours", -- 캠프 펫 수입이 접속하지 않은 동안에도 집 레벨만큼 쌓인다
	-- 그룹 가입 보상: 판매 +5% 영구. 좋아요(평가)를 대가로 주는 보상은 두지 않는다(로블록스 정책 위반 소지, v0.2. Rules.noRewardForLikes)
	groupJoinSellBonus = 0.05,
	zoneQuests = {
		perZone = 3,
		zone3Reward = { kind = "Pet", rarity = "Epic", count = 1 },
		zone4Reward = { kind = "StepUpPickaxeCrate", step = 1, pulls = 1 },
	},
	codex = {
		oresPerZone = 3, -- 존별 3종을 모두 채굴하면
		zoneCompleteBagBonus = 0.02, -- 가방 +2% 영구
		totalOres = 24, -- 24종을 모두 모으면 칭호(이름은 기획안에 없음)
		completeTitleId = "OreCodexComplete",
	},
	leaderboards = { "StrServer", "StrGlobal", "CumulativeMinedCoins", "Rebirth" },
	-- SNS 공지용 코드 → 부스트 지급. 이 표는 클라이언트로 복제되므로 실제 코드를 여기에 채우지 않는다.
	-- 운영 때 코드 목록은 서버 전용 모듈(ServerStorage 쪽)에 두고, 여기에는 모양만 남긴다 (보안 기준 §1: 코드 목록은 서버 전용).
	codes = {} :: { { code: string, reward: string } },
}

-- 튜토리얼 퀘스트가 코인 약 100을 보상으로 준다(기획안 '약 100'을 100으로 썼다).
-- 튜토리얼 펫의 등급은 기획안에 없어 sim 과 같게 일반(존 1)으로 정했다.
Config.Tutorial = {
	rewardCoins = 100,
	startingPets = { { rarity = "Common", originZone = 1, premium = false } },
	arrowToFirstOre = true, -- 0분: 화살표가 입구의 돌을 가리킨다
}

-- [기획안 §코어 루프와 첫 15분] '15분 테스트' 게이트의 목표. 가격은 중복해서 쓰지 않고 표를 가리킨다(buy.kind/tier).
Config.First15 = {
	durationMinutes = 15,
	testGate = { testers = 5, maxDropoffs = 0 }, -- 로드맵: 5명 중 이탈 0
	milestones = {
		{ step = 1, minute = 0, id = "Start", name = "시작", feature = "Tutorial", note = "낡은 곡괭이·작은 주머니(10kg)·튜토리얼 펫 1마리로 시작. 화살표가 입구의 돌을 가리킨다" },
		{ step = 2, minute = 1, id = "FirstSale", name = "첫 판매", feature = "Selling", buy = { kind = "Bag", tier = 2 }, note = "첫 판매 후 천 가방(15코인)" },
		{ step = 3, minute = 2, id = "StonePickaxe", name = "돌 곡괭이", feature = "Zone1Upgrades", buy = { kind = "Pickaxe", tier = 2 }, note = "돌 곡괭이(25코인). 돌이 한 방에 깨지는 첫 쾌감" },
		{ step = 4, minute = 5, id = "TrainingIntro", name = "훈련 기구 안내", feature = "TrainingMachines", buy = { kind = "Machine", tier = 2 }, showProductId = "MachineBoostX2", note = "집의 러닝머신·벤치프레스 안내, 기구 Lv2(15코인). '기구 속도 x2' 상품을 여기서 처음 보여준다" },
		{ step = 5, minute = 8, id = "LeatherBagDeepCopper", name = "가죽 가방과 심층 구리", feature = "Zone1Upgrades", buy = { kind = "Bag", tier = 3 }, questId = "DeepCopper", note = "가죽 가방(80코인)과 함께 심층 구리 채광 퀘스트" },
		{ step = 6, minute = 15, id = "UnlockPortal2", name = "포탈 2 해금", requiresZone = 2, note = "포탈 2 '사막 협곡' 해금(400코인, 총 Lv 10)" },
	} :: { Milestone },
}

-- ---------------------------------------------------------------------------
-- 2.11 벤치마크(시뮬레이션 기대값)   [기획안 §밸런스 검증, §장기 플레이, §코어 루프]
-- ---------------------------------------------------------------------------

-- 실측(분석 이벤트)과 비교할 기대값. 로드맵 '실측 검증' 게이트: 시뮬레이션 ±30% 이내.
local f2pZoneEntry: { F2PZoneEntry } = {
	{ zone = 1, pickaxe = 1, bag = 1, house = 1, machineLevel = 1, strPlusSpd = 2, capacityKg = 10, eggsHatched = 0 },
	{ zone = 2, pickaxe = 2, bag = 2, house = 1, machineLevel = 1, strPlusSpd = 16, capacityKg = 14, eggsHatched = 0 },
	{ zone = 3, pickaxe = 4, bag = 4, house = 1, machineLevel = 4, strPlusSpd = 38, capacityKg = 36, eggsHatched = 2 },
	{ zone = 4, pickaxe = 6, bag = 5, house = 2, machineLevel = 9, strPlusSpd = 66, capacityKg = 36, eggsHatched = 3, autoMineSharePct = 11 },
	{ zone = 5, pickaxe = 8, bag = 7, house = 3, machineLevel = 15, strPlusSpd = 99, capacityKg = 71, eggsHatched = 7, autoMineSharePct = 10 },
	{ zone = 6, pickaxe = 10, bag = 9, house = 5, machineLevel = 19, strPlusSpd = 129, capacityKg = 142, eggsHatched = 16, autoMineSharePct = 9 },
	{ zone = 7, pickaxe = 12, bag = 10, house = 5, machineLevel = 24, strPlusSpd = 162, capacityKg = 258, eggsHatched = 31, autoMineSharePct = 14 },
	{ zone = 8, pickaxe = 14, bag = 11, house = 7, machineLevel = 29, strPlusSpd = 194, capacityKg = 461, eggsHatched = 51, autoMineSharePct = 23 },
}

Config.Benchmarks = {
	-- 트립 시간 = 광석 수 × (타수 × 스윙 간격 + 0.5초) + 왕복 거리 ÷ 이동속도(복귀 시 무게 감속) + 판매 2초
	tripModel = { moveSecondsBetweenOres = 0.5, sellSeconds = 2 },
	tripSeconds = { early = 30, lateMin = 240, lateMax = 420 }, -- 초반 약 30초 → 후반 4~7분
	zoneStayMinutes = { min = 15, max = 420 }, -- 존당 체류 15분 → 7시간
	pacing = {
		firstPortalMinutes = 15, -- 무과금 첫 포탈
		-- 환생 없이 한 회차, 시드 7개 중앙값(2026-11-08). 마지막 포탈까지(분)
		finalPortalMinutes = { f2p = 905, light = 461, heavy = 191 }, -- 15h05m / 7h41m / 3h11m
		finalPortalDesignTargetHours = 15,
		f2pWithTenPercentStandingMinutes = 975, -- 플레이 시간의 10%를 기구 위에서 보내면 16h15m
		lightSpeedupApprox = 2,
		heavySpeedupApprox = 4.7,
		midZoneFasterThanTargetPct = { min = 13, max = 14 }, -- 존 5~6 은 설계 목표보다 13~14% 빠르다
		fieldToleranceRatio = 0.30, -- 실측 검증 게이트: 시뮬레이션 ±30% 이내
	},
	-- 환생 포함, 시드 5개 중앙값(rebirth.py). ★9·10 은 심연 조건을 뺀 최소치
	rebirthHours = {
		f2p = { firstRebirth = 3.4, firstZone8 = 22, star8 = 93, star10 = 271 },
		light = { star10 = 137 },
		-- 환생 한 번의 길이: 초반 3~7시간, ★7→8 구간 약 30시간
		perRebirthApprox = { earlyMin = 3, earlyMax = 7, star7to8 = 30 },
		-- 하루 1시간 기준 1·3·6개월(그림의 기준선)
		referenceLinesHours = { 30, 90, 180 },
	},
	-- 라이트 = 2배 코인 + 기구 x2(204로벅스). 헤비 = 패스 5종 + 기구 x8까지 + 스텝업 랜덤 상자 각 한 바퀴(1,855로벅스)
	profiles = {
		Light = { name = "라이트", productIds = { "DoubleCoins", "MachineBoostX2" }, stepUpBannerIds = {} :: { string }, totalRobux = 204 },
		Heavy = {
			name = "헤비",
			productIds = { "DoubleCoins", "MachineBoostX2", "Vip", "BagPlus50", "PetSlotsPlus2", "CampSlotsPlus2", "MachineBoostX3", "MachineBoostX5", "MachineBoostX8" },
			stepUpBannerIds = { "PetEgg", "PickaxeCrate" },
			totalRobux = 1_855,
		},
	},
	f2pZoneEntry = f2pZoneEntry,
}

-- ---------------------------------------------------------------------------
-- 2.12 로드맵 · 단계별 기능 스위치   [기획안 §개발 로드맵과 리스크, 로드맵 그림]
-- ---------------------------------------------------------------------------

-- 5단계와 게이트 4개. 출시 빌드에서 빠지는 것: 존 6~8, 끝없는 심연, ★2 이상, 도감, 리더보드, 시즌 패스.
-- features 는 '그 단계에서 새로 켜지는' 기능이다. 지금 단계는 Config.Rollout.currentPhase.
-- (리텐션 장치·일일/주간 퀘스트·코드는 기획안에 단계가 없다. 정해지면 features 에 붙인다.)
local roadmapPhases: { RoadmapPhase } = {
	{
		index = 1,
		id = "Prototype",
		name = "프로토타입",
		weekFrom = 1,
		weekTo = 1,
		maxZone = 1,
		maxStar = 0,
		features = { "HoldMining", "BagWeight", "Selling", "Zone1Upgrades", "ProfileSave", "Tutorial" },
		gateId = "Test15Min",
		gateName = "15분 테스트",
		gateCriteria = "5명 중 이탈 0",
	},
	{
		index = 2,
		id = "LaunchBuild",
		name = "출시 빌드",
		weekFrom = 2,
		weekTo = 3,
		maxZone = 5,
		maxStar = 1,
		features = { "TrainingMachines", "House", "Pets", "PetCamp", "Rebirth", "Shop", "StepUpRandomBox" },
		gateId = "LaunchCheck",
		gateName = "출시 점검",
		gateCriteria = "결제·정책·확률 합",
	},
	{
		index = 3,
		id = "PublicLaunch",
		name = "공개 출시",
		weekFrom = 4,
		weekTo = 4,
		maxZone = 5,
		maxStar = 1,
		features = { "Analytics" },
		gateId = "FieldValidation",
		gateName = "실측 검증",
		gateCriteria = "시뮬레이션 ±30% 이내",
	},
	{
		index = 4,
		id = "WeeklyUpdates",
		name = "주간 업데이트",
		weekFrom = 5,
		weekTo = 7,
		maxZone = 8, -- 매주 존 1개(6~8)
		maxStar = 4, -- ★2~4
		features = { "OreCodex", "Leaderboards" },
		gateId = "V1Check",
		gateName = "v1.0 점검",
		gateCriteria = "심연·환생 재검증",
	},
	{
		index = 5,
		id = "V1",
		name = "v1.0",
		weekFrom = 8,
		weekTo = 8,
		maxZone = 8,
		maxStar = 10,
		features = { "EndlessAbyss", "Season", "Events" },
	},
}

Config.Roadmap = {
	phases = roadmapPhases,
	-- 일정이 밀리면 존 4~5 를 출시 다음 주 업데이트로 미룬다(리스크 표)
	scheduleFallback = { deferZonesToNextWeek = { 4, 5 } },
}

-- 지금 단계(1주 차 프로토타입). 단계를 넘길 때만 바꾼다.
Config.Rollout = { currentPhase = "Prototype" }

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

-- 문제가 없으면 빈 목록을 돌려준다. 설정 표의 구조가 크게 어긋나 검사 도중 오류가 나도 목록의 한 줄로 돌려준다.
-- (서버 시작 시 Config.assertValid() 로 부른다. 기획안: '서버 시작 시 합이 100%인지 검사한다')
function Config.validate(options: ValidateOptions?): { string }
	local cfg: any = Config
	if options ~= nil and options.config ~= nil then
		cfg = options.config
	end
	local requireProductIds = options ~= nil and options.requireProductIds == true
	local problems: { string } = {}
	local ok, err = pcall(runValidate, cfg, requireProductIds, problems)
	if not ok then
		addProblem(problems, "검사 도중 오류가 났다(설정 표의 구조가 크게 어긋났을 수 있다): %s", tostring(err))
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
function Config.audit(options: ValidateOptions?): { string }
	local cfg: any = Config
	if options ~= nil and options.config ~= nil then
		cfg = options.config
	end
	local warnings: { string } = {}
	local ok, err = pcall(runAudit, cfg, warnings)
	if not ok then
		table.insert(warnings, string.format("점검 도중 오류가 났다(설정 표의 구조가 크게 어긋났을 수 있다): %s", tostring(err)))
	end
	return warnings
end

-- 문제가 있으면 오류를 낸다. 서버 시작 시 1회 부른다.
function Config.assertValid(options: ValidateOptions?)
	local problems = Config.validate(options)
	if #problems > 0 then
		error(string.format("Config 검사 실패 (%d건):\n- %s", #problems, table.concat(problems, "\n- ")), 2)
	end
end

-- ===========================================================================
-- 6. 조회 함수
-- ===========================================================================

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

-- ===========================================================================
-- 7. 동결 후 반환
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

return Config
