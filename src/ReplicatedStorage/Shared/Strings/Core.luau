--!strict
-- Strings.Core · 공통 문구 (계획 A-T01): 킥 문구, 로딩 화면, 목표 건너뛰기 알림. 정확히 8개 키.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }. 키는 '영역.이름' 소문자, 자리표시는 {name}. 문체는 UI 스펙 §8.1(한국어 '~요' 체).
-- 킥은 모두 kick.generic 하나다(사유를 밝히지 않는 일반 문구). 설정·HUD·토스트·상점·목표 문구는 다른 모듈이 갖는다.
return {
	ko = {
		["kick.generic"] = "접속이 종료됐어요. 잠시 뒤 다시 접속해 주세요.",
		["loading.title"] = "광산을 여는 중…",
		["loading.slow"] = "이전 접속을 정리하는 중이에요. 잠시만 기다려 주세요",
		["loading.tip.1"] = "버튼을 꾹 누르면 곡괭이가 자동으로 휘둘러져요",
		["loading.tip.2"] = "가방이 가득 차면 상인에게 가서 팔아요",
		["loading.tip.3"] = "곡괭이를 올리면 돌이 한 방에 깨져요",
		["loading.tip.4"] = "깊이 들어갈수록 비싼 광석이 나와요",
		["goal.skip"] = "목표를 건너뛰었어요",
	},
	en = {
		["kick.generic"] = "You were disconnected. Please rejoin in a moment.",
		["loading.title"] = "Opening the mine…",
		["loading.slow"] = "Cleaning up your previous session. Please wait a moment",
		["loading.tip.1"] = "Hold to swing your pickaxe automatically",
		["loading.tip.2"] = "When your bag is full, sell to the merchant",
		["loading.tip.3"] = "Upgrade your pickaxe to smash rocks in one hit",
		["loading.tip.4"] = "Dig deeper for more valuable ore",
		["goal.skip"] = "Goal skipped",
	},
}
