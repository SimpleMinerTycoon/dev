--!nocheck
-- Config.PlayData · 1주 차 구현 상수 중 클라이언트가 읽는 값(채광 조작·판매 사거리·가방 표시·설정 범위·연출·UI)과 기본 목표 9단계.
-- 새로 쓴 모듈이다(원본 Config.luau에는 없다). 계획 4.6(PlayData)·6.1(기본 목표 9단계). 집계 모듈 Shared.Config 가 Config.Play 로 합친다.
-- 클라이언트가 읽지 않는 판정 상수는 이 모듈에 두지 않는다(계획 4.6, PR-06).

local Config = {}

Config.Play = {
	Mining = {
		keepaliveInterval = 2,
		minResend = 0.15,
		retargetDelay = 0.2,
		targetHz = 8,
		hysteresisStuds = 2,
		aimForgivenessStuds = 3,
		assistHalfAngleDeg = 75,
		assistAngleWeight = 0.1,
		assistForMouse = true,
		othersPenaltyStuds = 6,
		othersPenaltySeconds = 3,
		hitBroadcastRadius = 120,
		faceTurnDegPerSec = 720,
	},
	Sell = { rangeStuds = 12 },
	Bag = { kgDecimals = 2, capacityDecimals = 1, epsilon = 1e-6 },

	-- 기본 목표 9단계 (계획 6.1, 보상 합 100). 패키지 ObjectiveLadder 가 켜지면 14단계가 대신 쓰인다(Config.getObjectives).
	-- 단계 형식(웨이브 1 동결): id, check = { path, atLeast }, reward, text = { key, altKey?, altWhenOff? },
	--   guide = { kind, band?, ore?, tab?, tier?, fallbackKey? }, skip = { path, atLeast }?,
	--   side = { requires, key, resolver?, params? }?, after = { kind }?
	-- 완료 판정은 항상 프로필 경로(check.path >= atLeast). 문구 키는 obj.<id>(Strings.Objective).
	Objectives = {
		{
			id = "first_ore",
			check = { path = "Stats.TotalOres", atLeast = 3 },
			reward = 10,
			text = { key = "obj.first_ore" },
			guide = { kind = "node", band = "Entrance", ore = "Stone", fallbackKey = "TutorialNode" },
		},
		{
			id = "fill_bag",
			check = { path = "Stats.BagFulls", atLeast = 1 },
			reward = 5,
			text = { key = "obj.fill_bag" },
			guide = { kind = "none" },
		},
		{
			id = "first_sell",
			check = { path = "Stats.SalesCount", atLeast = 1 },
			reward = 10,
			text = { key = "obj.first_sell" },
			guide = { kind = "merchant" },
		},
		{
			id = "buy_bag2",
			check = { path = "Gear.BagTier", atLeast = 2 },
			reward = 10,
			text = { key = "obj.buy_bag2" },
			guide = { kind = "shop", tab = "bag", tier = 2 },
			skip = { path = "Zones.TeaserPeak", atLeast = 60 },
		},
		{
			id = "buy_pick2",
			check = { path = "Gear.PickaxeTier", atLeast = 2 },
			reward = 15,
			text = { key = "obj.buy_pick2" },
			guide = { kind = "shop", tab = "pickaxe", tier = 2 },
			skip = { path = "Zones.TeaserPeak", atLeast = 80 },
		},
		{
			id = "one_hit",
			check = { path = "Stats.OneHits", atLeast = 1 },
			reward = 10,
			text = { key = "obj.one_hit" },
			guide = { kind = "node", band = "Entrance", ore = "Stone", fallbackKey = "TutorialNode" },
			skip = { path = "Zones.TeaserPeak", atLeast = 80 },
		},
		{
			id = "buy_bag3",
			check = { path = "Gear.BagTier", atLeast = 3 },
			reward = 20,
			text = { key = "obj.buy_bag3" },
			guide = { kind = "shop", tab = "bag", tier = 3 },
			skip = { path = "Zones.TeaserPeak", atLeast = 160 },
		},
		{
			id = "deep_copper",
			check = { path = "Stats.OreCounts.Copper", atLeast = 3 },
			reward = 20,
			text = { key = "obj.deep_copper" },
			guide = { kind = "node", band = "Deep", ore = "Copper", fallbackKey = "GuideDeep" },
		},
		{
			id = "save_portal",
			check = { path = "Zones.TeaserPeak", atLeast = 400 },
			reward = 0,
			text = { key = "obj.save_portal" },
			guide = { kind = "portal" },
			side = { requires = "HiddenCaches", key = "obj.side.cache", resolver = "HiddenCaches", params = { upTo = 4 } },
			after = { kind = "portal" },
		},
	},

	-- 설정 값은 정수 코드. 키별 범위·기본값의 원본은 여기 하나다(SettingsSet 검증, 설정 화면, 프로필 기본값).
	Settings = {
		maxKeys = 24,
		keys = {
			LowFx = { min = 0, max = 1, default = 0 },
			Sfx = { min = 0, max = 1, default = 1 },
			Music = { min = 0, max = 1, default = 1 },
			Language = { min = 0, max = 2, default = 0 }, -- 0 자동, 1 한국어, 2 English
			Guide = { min = 0, max = 1, default = 1 },
			UiScale = { min = 0, max = 2, default = 1 },
			ButtonScale = { min = 0, max = 1, default = 0 },
		},
	},

	Feel = { predictedImpact = true, hitStopMaxMs = 100, matchWindowMs = 250 }, -- F2
	Fx = { oneHitFullCount = 3, debrisPool = 24, floatTextPool = 8, maxLiveFx = 40, lowFxParticleScale = 0.3 }, -- F3
	Ui = {
		touchMinDp = 44,
		bagWarnAt = 0.6,
		bagHeavyAt = 0.9,
		slowChipMinPct = 5,
		depthMidFrom = 85,
		depthDeepFrom = 173,
		toastSeconds = 2.2,
		bannerSeconds = 2.6,
		toastMax = 3,
		toastDedupe = 1.5,
		countMin = 0.35,
		countMax = 1.0,
		guideNearHide = 14,
		metersPerStud = 0.28,
		edgeFps = 30,
		buyTimeoutSeconds = 3,
		loadingMinSeconds = 1,
		loadingSlowSeconds = 10,
		sellLockSeconds = 0.5,
		shopStallRange = 10,
		settingsDebounceSeconds = 1,
		netBufferMax = 64,
	},
	Analytics = { enabled = false, shopFunnel = "ShopPurchase", f5Lines = true }, -- f5Lines: 15분 테스트 기록 줄. 출시 빌드에서 false
}

return Config
