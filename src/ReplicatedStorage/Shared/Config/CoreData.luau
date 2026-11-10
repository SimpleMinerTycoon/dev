--!nocheck
-- Config.CoreData · 메타·서버·보안(공개 키 하나)·규칙·저장·분석·개인정보·접근성·시작 상태, 로드맵·롤아웃.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

local ODDS_TOTAL = 10000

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

return Config
