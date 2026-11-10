--!strict
--[[
	Names · 서버와 클라이언트가 같이 쓰는 이름 상수 (ReplicatedStorage/Shared/Names)

	키 구조는 계획 4.4 'Shared.Names 키 구조' 표 그대로다. 모든 표는 값 = 키 문자열이고(예외 하나:
	Names.Attr.SettingPrefix = "Setting_") 깊게 동결한다. 리모트 이름·태그·속성·사유·결과 코드·알림 종류·안내 종류·
	행동 모드·설정 키·패키지 id 를 한곳에서 읽어 오타를 막는다. 서버(RemoteDefs, 서비스)와 클라이언트가 같은 상수를 쓴다.

	이 모듈에 넣지 않는 것: QA 이름, 보안 신호 이름, 서버 전용 볼륨 이름(서버 전용 이름 상수 모듈 쪽에 있다).
	새 이름이 필요하면 계획 4.4 표를 먼저 고친다(웨이브 1 이후 동결).
]]

local Names = {
	-- 리모트 (계획 4.1). 서버가 부팅 때 이 이름으로 만든다. 클라이언트→서버 5개, 서버→클라이언트 6개.
	Remote = {
		MineStart = "MineStart",
		MineStop = "MineStop",
		ShopBuy = "ShopBuy",
		Sell = "Sell",
		SettingsSet = "SettingsSet",
		MineState = "MineState",
		MineHit = "MineHit",
		NodeBroken = "NodeBroken",
		OreGained = "OreGained",
		SellResult = "SellResult",
		Notify = "Notify",
	},

	-- CollectionService 태그 (계획 4.2)
	Tag = {
		OreSpawn = "OreSpawn",
		OreNode = "OreNode",
		Merchant = "Merchant",
		ZoneArrival = "ZoneArrival",
		Portal = "Portal",
		ShopStall = "ShopStall",
		Cache = "Cache",
		Ground = "Ground",
		Cliff = "Cliff",
		Structure = "Structure",
		BarrierOnly = "BarrierOnly",
		MapRoot = "MapRoot",
	},

	-- 속성 이름: 플레이어 속성(4.3), 노드·맵·템플릿 속성(4.2), 전역 속성
	Attr = {
		-- 플레이어 (서버만 쓴다)
		DataLoaded = "DataLoaded",
		Coins = "Coins",
		BagKg = "BagKg",
		BagCapacity = "BagCapacity",
		BagValue = "BagValue",
		BagFull = "BagFull",
		PickaxeTier = "PickaxeTier",
		BagTier = "BagTier",
		MaxZone = "MaxZone",
		StrLv = "StrLv",
		SpdLv = "SpdLv",
		OneHitCount = "OneHitCount",
		TutorialStep = "TutorialStep",
		TutorialProgress = "TutorialProgress",
		TutorialRewardLeft = "TutorialRewardLeft",
		GuideKind = "GuideKind",
		GuideTarget = "GuideTarget",
		Rebirths = "Rebirths",
		PortalStage = "PortalStage",
		ExploreMask = "ExploreMask",
		PetsEquipped = "PetsEquipped",
		SettingPrefix = "Setting_", -- 설정 속성은 SettingPrefix .. Names.Setting.<키> (예: Setting_LowFx). 값 = 키 규칙의 유일한 예외
		-- 노드·맵·템플릿
		NodeId = "NodeId",
		OreId = "OreId",
		Grade = "Grade",
		Zone = "Zone",
		Band = "Band",
		Hp = "Hp",
		MaxHp = "MaxHp",
		Weight = "Weight",
		Broken = "Broken",
		Patch = "Patch",
		Variant = "Variant",
		Role = "Role",
		Locked = "Locked",
		CacheId = "CacheId",
		Tier = "Tier",
		DisplayName = "DisplayName",
		Kind = "Kind",
		Width = "Width",
		HalfHeight = "HalfHeight",
		-- 전역 (ReplicatedStorage)
		DataMode = "DataMode",
		DataCritical = "DataCritical",
	},

	-- MineState 사유 (계획 4.1)
	Reason = {
		NodeBroken = "NodeBroken",
		NodeGone = "NodeGone",
		OutOfRange = "OutOfRange",
		BagFull = "BagFull",
		TooHeavy = "TooHeavy",
		NotEquipped = "NotEquipped",
		Dead = "Dead",
		Timeout = "Timeout",
		Error = "Error",
		Shutdown = "Shutdown",
	},

	-- 결과 코드 (구매·판매·리모트 공통)
	Code = {
		OK = "OK",
		Owned = "Owned",
		Order = "Order",
		Locked = "Locked",
		NoCoins = "NoCoins",
		Busy = "Busy",
		BadArgs = "BadArgs",
		NotLoaded = "NotLoaded",
		RateLimited = "RateLimited",
		ServerError = "ServerError",
		Empty = "Empty",
		TooFar = "TooFar",
		Unreachable = "Unreachable",
	},

	-- Notify 종류
	Notify = {
		info = "info",
		success = "success",
		warn = "warn",
		error = "error",
		reward = "reward",
		goal = "goal",
		banner = "banner",
		levelup = "levelup",
		discover = "discover",
		stamp = "stamp",
		chain = "chain",
		cache = "cache",
	},

	-- 안내 종류 (속성 GuideKind)
	GuideKind = {
		none = "none",
		node = "node",
		merchant = "merchant",
		shop = "shop",
		point = "point",
		portal = "portal",
	},

	-- 행동 버튼 모드 (클라이언트 UIState.actionMode)
	ActionMode = {
		Mine = "Mine",
		Sell = "Sell",
		Full = "Full",
		Shop = "Shop",
		Hidden = "Hidden",
	},

	-- 설정 키 (범위·기본값의 원본은 Config.Play.Settings)
	Setting = {
		LowFx = "LowFx",
		Sfx = "Sfx",
		Music = "Music",
		Language = "Language",
		Guide = "Guide",
		UiScale = "UiScale",
		ButtonScale = "ButtonScale",
	},

	-- 존 1 패키지 id의 고정 목록. 설치 여부는 Config.isPackageEnabled(id) 로 본다.
	Package = {
		ObjectiveLadder = "ObjectiveLadder",
		PortalTeaser = "PortalTeaser",
		PassiveStats = "PassiveStats",
		Discovery = "Discovery",
		HiddenCaches = "HiddenCaches",
		StarterPet = "StarterPet",
		FlowChain = "FlowChain",
		BagVisual = "BagVisual",
		StagedBreak = "StagedBreak",
	},
}

-- 깊게 동결한다.
local function deepFreeze(value: any)
	if type(value) ~= "table" or table.isfrozen(value) then
		return
	end
	table.freeze(value)
	for _, child in value do
		deepFreeze(child)
	end
end

deepFreeze(Names)

return Names
