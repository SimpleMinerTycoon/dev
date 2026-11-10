--!strict
-- Strings.Items · 콘텐츠 이름 (계획 4.8): ore.<OreId>, pickaxe.<tier>, bag.<tier>, zone.<n>, grade.<id>.
-- 한국어는 Config 의 name 에서 만든다(이름의 원본은 Config 하나). 영어는 UI 스펙 §8.8 이고 존 1만 Meadow Quarry 다.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }.
local Config = require(script.Parent.Parent:WaitForChild("Config") :: ModuleScript)

-- 존 1~8 (8.8의 존 1 'Grassland Quarry' 대신 Config 의 id MeadowQuarry 에 맞춰 Meadow Quarry)
local ZONE_EN: { [number]: string } = {
	"Meadow Quarry",
	"Desert Canyon",
	"Ice Cave",
	"Jungle Ruins",
	"Volcanic Depths",
	"Crystal Abyss",
	"Sky Island",
	"Meteor Crater",
}

-- 광석 24종, Config 의 id 로 찾는다
local ORE_EN: { [string]: string } = {
	Stone = "Stone",
	Coal = "Coal",
	Copper = "Copper",
	Sandstone = "Sandstone",
	Iron = "Iron",
	Topaz = "Topaz",
	IceStone = "Frost Stone",
	Silver = "Silver",
	Sapphire = "Sapphire",
	MossStone = "Mossy Stone",
	Gold = "Gold",
	Emerald = "Emerald",
	Basalt = "Basalt",
	Obsidian = "Obsidian",
	Ruby = "Ruby",
	Quartz = "Quartz",
	Amethyst = "Amethyst",
	Diamond = "Diamond",
	CloudStone = "Cloudstone",
	Mithril = "Mithril",
	Orichalcum = "Orichalcum",
	Meteorite = "Meteorite",
	StarShard = "Star Shard",
	CosmicCore = "Cosmic Core",
}

-- 곡괭이 1~16
local PICKAXE_EN: { [number]: string } = {
	"Worn Pickaxe",
	"Stone Pickaxe",
	"Copper Pickaxe",
	"Iron Pickaxe",
	"Steel Pickaxe",
	"Silver Pickaxe",
	"Gold Pickaxe",
	"Emerald Pickaxe",
	"Obsidian Pickaxe",
	"Ruby Pickaxe",
	"Diamond Pickaxe",
	"Crystal Pickaxe",
	"Mithril Pickaxe",
	"Orichalcum Pickaxe",
	"Starlight Pickaxe",
	"Cosmic Pickaxe",
}

-- 가방 1~14
local BAG_EN: { [number]: string } = {
	"Small Pouch",
	"Cloth Bag",
	"Leather Bag",
	"Miner's Backpack",
	"Reinforced Backpack",
	"Large Backpack",
	"Explorer's Backpack",
	"Steel Container",
	"Jungle Backpack",
	"Volcano Backpack",
	"Crystal Container",
	"Sky Backpack",
	"Dimensional Backpack",
	"Cosmic Backpack",
}

-- 등급 7개 (광석은 앞 3개)
local GRADE_EN: { [string]: string } = {
	Common = "Common",
	Uncommon = "Uncommon",
	Rare = "Rare",
	Epic = "Epic",
	Legendary = "Legendary",
	Mythic = "Mythic",
	Secret = "Secret",
}

local ko: { [string]: string } = {}
local en: { [string]: string } = {}

for _, zone in Config.Zones do
	ko["zone." .. zone.index] = zone.name
	en["zone." .. zone.index] = ZONE_EN[zone.index]
end
for _, ore in Config.Ores do
	ko["ore." .. ore.id] = ore.name
	en["ore." .. ore.id] = ORE_EN[ore.id]
end
for _, pickaxe in Config.Pickaxes do
	ko["pickaxe." .. pickaxe.tier] = pickaxe.name
	en["pickaxe." .. pickaxe.tier] = PICKAXE_EN[pickaxe.tier]
end
for _, bag in Config.Bags do
	ko["bag." .. bag.tier] = bag.name
	en["bag." .. bag.tier] = BAG_EN[bag.tier]
end
for _, rarity in Config.Rarities do
	ko["grade." .. rarity.id] = rarity.name
	en["grade." .. rarity.id] = GRADE_EN[rarity.id]
end

return { ko = ko, en = en }
