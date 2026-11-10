--!nocheck
-- Config.GearData · 곡괭이 1~10·희귀 곡괭이·가방 1~10. 곡괭이 11~16·가방 11~14 는 GearLateData.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

local Config = {}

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
}
Config.Bags = bags

return Config
