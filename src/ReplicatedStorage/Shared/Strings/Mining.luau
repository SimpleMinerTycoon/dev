--!strict
-- Strings.Mining · 채굴·노드·입력 힌트 문구 (T15, 결정 W3-30). 접두사 mine.*, key.*, rarity.* 정확히 17개.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }. 문구는 UI 스펙 §8.3 표 그대로다(문체 '~요', 느낌표 하나 이하, 숫자 서식 없음).
-- mine.hint.*, mine.no_target, mine.bag_full, key.* 는 T16 이 화면에 쓰지만 정의는 이 모듈 몫이다. 남의 접두사 키는 정의하지 않는다.
-- rarity.* 는 상점 카드 같은 곳이 쓴다(광석 이름은 Strings.Items 의 ore.<id>).
return {
	ko = {
		["mine.hint.touch"] = "버튼을 꾹 누르면 캐요",
		["mine.hint.mouse"] = "마우스 왼쪽 버튼을 꾹 누르세요",
		["mine.hint.gamepad"] = "R2를 꾹 누르세요",
		["mine.no_target"] = "광석에 가까이 가세요",
		["mine.bag_full"] = "가방이 가득 찼어요",
		["mine.one_hit"] = "한 방!",
		["mine.too_heavy"] = "자리가 부족해요",
		["key.mouse_left"] = "좌클릭 꾹",
		["key.interact"] = "E",
		["key.shop"] = "B",
		["rarity.common"] = "일반",
		["rarity.uncommon"] = "고급",
		["rarity.rare"] = "희귀",
		["rarity.epic"] = "영웅",
		["rarity.legendary"] = "전설",
		["rarity.mythic"] = "신화",
		["rarity.secret"] = "비밀",
	},
	en = {
		["mine.hint.touch"] = "Hold the button to mine",
		["mine.hint.mouse"] = "Hold the left mouse button",
		["mine.hint.gamepad"] = "Hold R2",
		["mine.no_target"] = "Get closer to an ore",
		["mine.bag_full"] = "Your bag is full",
		["mine.one_hit"] = "One hit!",
		["mine.too_heavy"] = "No room",
		["key.mouse_left"] = "Hold LMB",
		["key.interact"] = "E",
		["key.shop"] = "B",
		["rarity.common"] = "Common",
		["rarity.uncommon"] = "Uncommon",
		["rarity.rare"] = "Rare",
		["rarity.epic"] = "Epic",
		["rarity.legendary"] = "Legendary",
		["rarity.mythic"] = "Mythic",
		["rarity.secret"] = "Secret",
	},
}
