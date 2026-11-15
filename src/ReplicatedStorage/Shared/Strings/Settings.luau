--!strict
-- Strings.Settings · 설정 화면 문구 (계획 A-T17, 웨이브 3 W3-30). 접두사 settings.* 정확히 16개 키.
-- 형식: { ko = { [키] = 문구 }, en = { [키] = 문구 } }. 키는 '영역.이름' 소문자, 자리표시는 {name}. 문체는 UI 스펙 §8.1(한국어 '~요' 체).
-- 문구 원본은 UI 스펙 §8.7. settings.button_size 의 한국어는 '채굴 버튼 크기'만 쓴다(스펙 표의 괄호 설명은 문구가 아니다).
-- 칸 이름은 settings.opt.* 를 보통·크게·작게로 재사용한다(UI 크기와 채굴 버튼 크기 행이 같이 쓴다).
-- loading.*, kick.*, goal.skip, world.* 는 Strings.Core 에 있으므로 여기서 다시 정의하지 않는다.
-- settings.version 의 {ver}·{id} 는 설정 꼬리와 로딩 화면이 같이 쓰는 틀이다(W3-43). 값은 쓰는 쪽이 문자열로 넣는다.
return {
	ko = {
		["settings.title"] = "설정",
		["settings.lowfx"] = "이펙트 줄이기",
		["settings.lowfx.desc"] = "기기가 느릴 때 켜 보세요",
		["settings.sfx"] = "효과음",
		["settings.music"] = "배경음악",
		["settings.ui_scale"] = "UI 크기",
		["settings.opt.small"] = "작게",
		["settings.opt.normal"] = "보통",
		["settings.opt.large"] = "크게",
		["settings.button_size"] = "채굴 버튼 크기",
		["settings.language"] = "언어",
		["settings.language.auto"] = "자동",
		["settings.language.ko"] = "한국어",
		["settings.language.en"] = "English",
		["settings.guide"] = "길 안내 표시",
		["settings.version"] = "빌드 {ver} · 서버 {id}",
	},
	en = {
		["settings.title"] = "Settings",
		["settings.lowfx"] = "Reduce effects",
		["settings.lowfx.desc"] = "Turn on if your device lags",
		["settings.sfx"] = "Sound effects",
		["settings.music"] = "Music",
		["settings.ui_scale"] = "UI size",
		["settings.opt.small"] = "Small",
		["settings.opt.normal"] = "Normal",
		["settings.opt.large"] = "Large",
		["settings.button_size"] = "Mine button size",
		["settings.language"] = "Language",
		["settings.language.auto"] = "Auto",
		["settings.language.ko"] = "한국어",
		["settings.language.en"] = "English",
		["settings.guide"] = "Show guide arrows",
		["settings.version"] = "Build {ver} · Server {id}",
	},
}
