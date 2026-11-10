--!nocheck
-- Config.EngagementData · 리텐션·튜토리얼·첫 15분·벤치마크.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

local Config = {}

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

return Config
