--!nocheck
-- Config.GrowthData · 이동·스탯·훈련 기구·기구 속도 배율·집.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

local Config = {}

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

return Config
