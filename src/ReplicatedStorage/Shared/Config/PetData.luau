--!nocheck
-- Config.PetData · 펫·코인 알·캠프.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

local Config = {}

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

return Config
