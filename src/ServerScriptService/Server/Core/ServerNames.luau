--!nonstrict
-- ServerScriptService.Server.Core.ServerNames  [T04]
-- 서버 전용 이름 상수(계획 4.4). 복제 컨테이너에 두지 않는다(SB-CX-03). 값은 키와 같은 문자열이다.
-- ZoneData 볼륨·마커의 Place·Key 속성은 PlayArea.placeAt, ZoneService, TutorialService가 이 이름으로 읽는다.
-- Qa 표(폴더·브리지 이름)는 이 모듈에만 글자로 있다. Server.Main과 Core.BootCheck의 qa= 판정은 이 상수만 쓴다(5장 기록된 예외 ⑤).

local function deepFreeze(t)
	for _, v in pairs(t) do
		if type(v) == "table" then
			deepFreeze(v)
		end
	end
	return table.freeze(t)
end

return deepFreeze({
	Tag = {
		PlayArea = "PlayArea",
		BandZone = "BandZone",
		PlaceZone = "PlaceZone",
		GuideMarker = "GuideMarker",
		Socket = "Socket",
	},
	Attr = {
		QA_PERSIST = "QA_PERSIST",
		QA_FORCE_LIVE = "QA_FORCE_LIVE",
		QA_BOOT_DELAY = "QA_BOOT_DELAY",
		QA_Cmd = "QA_Cmd",
		QA_Result = "QA_Result",
		Place = "Place",
		Key = "Key",
	},
	Qa = {
		Folder = "QA",
		Bridge = "DebugBridge",
	},
})
