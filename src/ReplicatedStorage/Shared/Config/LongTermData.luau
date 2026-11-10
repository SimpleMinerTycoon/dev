--!nocheck
-- Config.LongTermData · 환생·심연·시즌·라이브 운영.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

local Config = {}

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

return Config
