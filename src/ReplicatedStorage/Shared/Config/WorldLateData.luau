--!nocheck
-- Config.WorldLateData · 존 6~8 행(Zones·Ores). 집계 Config 가 WorldData 뒤에 순서대로 이어 붙인다.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

local Config = {}

local zones: { Zone } = {
	{ index = 6, id = "CrystalChasm", name = "수정 심연", portalCostCoins = 38_000_000, requiredTotalLevel = 105, recommendedPickaxe = 11, oreIds = { "Quartz", "Amethyst", "Diamond" } },
	{ index = 7, id = "SkyIsland", name = "천공 섬", portalCostCoins = 660_000_000, requiredTotalLevel = 135, recommendedPickaxe = 13, oreIds = { "CloudStone", "Mithril", "Orichalcum" } },
	{ index = 8, id = "MeteorCrater", name = "운석 분화구", portalCostCoins = 11_000_000_000, requiredTotalLevel = 160, recommendedPickaxe = 15, oreIds = { "Meteorite", "StarShard", "CosmicCore" } },
}
Config.Zones = zones

local ores: { Ore } = {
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

return Config
