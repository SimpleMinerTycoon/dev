--!strict
-- Strings.Objective · 목표 카드 문구 (계획 A-T17, 웨이브 3 W3-30). 접두사 obj.* 15개 + 보조 줄 틀 obj.side.cache·obj.side.cache.done = 17개 키.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }. 키는 '영역.이름' 소문자, 자리표시는 {name}. 문체는 UI 스펙 §8.1(한국어 '~요' 체).
-- 단계 문구 키는 obj.<단계 id> 이고 기본 9단계(Config.Play.Objectives)의 id 와 1:1 이다. BootCheck 의 ObjectiveText 행이 이 9개를 본다.
-- 14단계(패키지 ObjectiveLadder)의 문구와 대체 문구(obj.<id>.coins)는 패키지 모듈 Strings.Pkg_ObjectiveLadder 가 갖는다(이 모듈에 두지 않는다).
-- 보조 줄 틀의 숫자 4 는 숨은 상자 개수이고 화면 이름은 '숨은 보물'(Q26 답, 내부 id 는 그대로)이다. {hint} 는 리졸버가 돌려주는 문장이다.
-- goal.skip 은 Strings.Core 에 있으므로 여기서 다시 정의하지 않는다.
return {
	ko = {
		["obj.header"] = "목표 {i}/{n}",
		["obj.next"] = "다음: {text}",
		["obj.first_ore"] = "화살표를 따라 돌을 캐요",
		["obj.fill_bag"] = "가방을 가득 채워요",
		["obj.first_sell"] = "상인에게 광석을 팔아요",
		["obj.buy_bag2"] = "상점에서 천 가방 사기",
		["obj.buy_pick2"] = "상점에서 돌 곡괭이 사기",
		["obj.buy_bag3"] = "상점에서 가죽 가방 사기",
		["obj.one_hit"] = "돌을 한 방에 깨 봐요!",
		["obj.deep_copper"] = "심층에서 구리 캐기",
		["obj.save_portal"] = "코인 {goal} 모으기",
		["obj.save_portal.sub"] = "포탈 2 '사막 협곡'은 곧 열려요",
		["obj.progress"] = "{cur}/{goal}",
		["obj.done_all"] = "첫 목표를 모두 끝냈어요!",
		["obj.open_shop"] = "상점 열기",
		["obj.side.cache"] = "숨은 보물 {n}/4 · {hint}",
		["obj.side.cache.done"] = "숨은 보물을 모두 찾았어요! ({n}/4)",
	},
	en = {
		["obj.header"] = "Goal {i}/{n}",
		["obj.next"] = "Next: {text}",
		["obj.first_ore"] = "Follow the arrow and mine rocks",
		["obj.fill_bag"] = "Fill up your bag",
		["obj.first_sell"] = "Sell your ore to the merchant",
		["obj.buy_bag2"] = "Buy the Cloth Bag at the shop",
		["obj.buy_pick2"] = "Buy the Stone Pickaxe at the shop",
		["obj.buy_bag3"] = "Buy the Leather Bag at the shop",
		["obj.one_hit"] = "Smash a rock in one hit!",
		["obj.deep_copper"] = "Mine copper in the deep area",
		["obj.save_portal"] = "Save up {goal} coins",
		["obj.save_portal.sub"] = "Portal 2 'Desert Canyon' opens soon",
		["obj.progress"] = "{cur}/{goal}",
		["obj.done_all"] = "All starter goals complete!",
		["obj.open_shop"] = "Open shop",
		["obj.side.cache"] = "Hidden treasure {n}/4 · {hint}",
		["obj.side.cache.done"] = "All hidden treasures found! ({n}/4)",
	},
}
