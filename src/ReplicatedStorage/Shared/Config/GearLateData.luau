--!nocheck
-- Config.GearLateData · 곡괭이 11~16·가방 11~14. 집계 Config 가 GearData 뒤에 순서대로 이어 붙인다.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

local Config = {}

local pickaxes: { Pickaxe } = {
	{ tier = 11, id = "DiamondPickaxe", name = "다이아 곡괭이", damage = 2_700, swingInterval = 0.33, priceCoins = 12_000_000, unlockZone = 6 },
	{ tier = 12, id = "CrystalPickaxe", name = "크리스탈 곡괭이", damage = 5_200, swingInterval = 0.32, priceCoins = 53_000_000, unlockZone = 6 },
	{ tier = 13, id = "MithrilPickaxe", name = "미스릴 곡괭이", damage = 9_800, swingInterval = 0.30, priceCoins = 230_000_000, unlockZone = 7 },
	{ tier = 14, id = "OrichalcumPickaxe", name = "오리할콘 곡괭이", damage = 18_000, swingInterval = 0.28, priceCoins = 980_000_000, unlockZone = 7 },
	{ tier = 15, id = "StarlightPickaxe", name = "별빛 곡괭이", damage = 35_000, swingInterval = 0.27, priceCoins = 4_200_000_000, unlockZone = 8 },
	{ tier = 16, id = "CosmicPickaxe", name = "코스믹 곡괭이", damage = 66_000, swingInterval = 0.25, priceCoins = 18_000_000_000, unlockZone = 8 },
}
Config.Pickaxes = pickaxes

local bags: { Bag } = {
	{ tier = 11, id = "CrystalContainer", name = "수정 컨테이너", capacityKg = 120, priceCoins = 43_000_000, unlockZone = 6 },
	{ tier = 12, id = "SkyBackpack", name = "천공 배낭", capacityKg = 150, priceCoins = 220_000_000, unlockZone = 7 },
	{ tier = 13, id = "DimensionBackpack", name = "차원 배낭", capacityKg = 190, priceCoins = 1_200_000_000, unlockZone = 7 },
	{ tier = 14, id = "CosmicBackpack", name = "코스믹 배낭", capacityKg = 250, priceCoins = 6_100_000_000, unlockZone = 8 },
}
Config.Bags = bags

return Config
