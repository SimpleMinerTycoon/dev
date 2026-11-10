--!nocheck
-- Config.WorldData · 등급·광석 등급·존 성장·깊이 구간·채광, 존 1~5 행(Zones·Ores). 존 6~8 행은 WorldLateData.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

local Config = {}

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

return Config
