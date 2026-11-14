--!strict
-- Strings.Core · 공통 문구 (계획 A-T01, 웨이브 1 마무리 W1-09, 웨이브 2 W2-02): 킥 문구, 로딩 화면(제목·브랜드·느린 접속·팁), 목표 건너뛰기 알림, 월드 간판. 정확히 22개 키.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }. 키는 '영역.이름' 소문자, 자리표시는 {name}. 문체는 UI 스펙 §8.1(한국어 '~요' 체).
-- 킥은 모두 kick.generic 하나다(사유를 밝히지 않는 일반 문구). 설정·HUD·토스트·상점·목표 문구는 다른 모듈이 갖는다.
-- 월드 간판 13개(world.*)는 디자인팀 build/README.md '간판 문구와 StringKey'(Q28)의 한국어와 영어 제안 그대로다. 문 간판 2개(바위 문 world.door.mid, 수정 문 world.door.deep)는 웨이브 2에서 더했다(W2-02).
-- 간판 TextLabel 의 속성 StringKey 에 이 키가 달려 있고, 채우는 일은 T16 몫이다(스트리밍으로 늦게 오는 간판은 DescendantAdded 로).
-- world.portal2.progress 는 두 줄이고 줄은 \n 하나로 잇는다. 숫자는 {coins}·{level} 자리표시이고, Config.Zones[2] 의
-- portalCostCoins·requiredTotalLevel 을 채우는 쪽이 args 로 넣는다(이 모듈에는 숫자를 두지 않는다).
return {
	ko = {
		["kick.generic"] = "접속이 종료됐어요. 잠시 뒤 다시 접속해 주세요.",
		["loading.title"] = "광산을 여는 중…",
		["loading.brand"] = "심플 마이너 타이쿤",
		["loading.slow"] = "이전 접속을 정리하는 중이에요. 잠시만 기다려 주세요",
		["loading.tip.1"] = "버튼을 꾹 누르면 곡괭이가 자동으로 휘둘러져요",
		["loading.tip.2"] = "가방이 가득 차면 상인에게 가서 팔아요",
		["loading.tip.3"] = "곡괭이를 올리면 돌이 한 방에 깨져요",
		["loading.tip.4"] = "깊이 들어갈수록 비싼 광석이 나와요",
		["goal.skip"] = "목표를 건너뛰었어요",
		["world.zone1.title"] = "초원 채석장",
		["world.zone1.sub"] = "ZONE 1",
		["world.depth.title"] = "채석장 안내",
		["world.depth.entrance"] = "입구 · 돌",
		["world.depth.mid"] = "중층 · 돌, 석탄",
		["world.depth.deep"] = "심층 · 돌, 석탄, 구리",
		["world.depth.tip"] = "깊이 들어갈수록 값비싼 광석이 나와요",
		["world.door.mid"] = "중층 · 석탄이 나와요",
		["world.door.deep"] = "심층 · 구리가 나와요",
		["world.portal2.title"] = "사막 협곡",
		["world.portal2.progress"] = "{coins} 코인 · 총 Lv {level}\n잠겨 있어요",
		["world.camp.sign"] = "펫 캠프 · 곧 열려요",
		["world.return.sign"] = "광장으로 가는 길 · 곧 열려요",
	},
	en = {
		["kick.generic"] = "You were disconnected. Please rejoin in a moment.",
		["loading.title"] = "Opening the mine…",
		["loading.brand"] = "Simple Miner Tycoon",
		["loading.slow"] = "Cleaning up your previous session. Please wait a moment",
		["loading.tip.1"] = "Hold to swing your pickaxe automatically",
		["loading.tip.2"] = "When your bag is full, sell to the merchant",
		["loading.tip.3"] = "Upgrade your pickaxe to smash rocks in one hit",
		["loading.tip.4"] = "Dig deeper for more valuable ore",
		["goal.skip"] = "Goal skipped",
		["world.zone1.title"] = "Meadow Quarry",
		["world.zone1.sub"] = "ZONE 1",
		["world.depth.title"] = "Quarry Guide",
		["world.depth.entrance"] = "Entrance · Stone",
		["world.depth.mid"] = "Middle · Stone, Coal",
		["world.depth.deep"] = "Deep · Stone, Coal, Copper",
		["world.depth.tip"] = "Dig deeper for pricier ore",
		["world.door.mid"] = "Middle · Coal ahead",
		["world.door.deep"] = "Deep · Copper ahead",
		["world.portal2.title"] = "Desert Canyon",
		["world.portal2.progress"] = "{coins} coins · Total Lv {level}\nLocked",
		["world.camp.sign"] = "Pet Camp · Opening soon",
		["world.return.sign"] = "Road to the Plaza · Opening soon",
	},
}
