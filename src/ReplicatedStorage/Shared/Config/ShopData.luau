--!nocheck
-- Config.ShopData · 스텝업 랜덤 상자·게임 패스·개발자 상품·정책·매출·광고.
-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절).

-- 퍼센트 → 만분율(bp). 소수 둘째 자리(0.01%)까지만 허용한다.
local function pct(percent: number): number
	local bp = math.floor(percent * 100 + 0.5)
	assert(math.abs(percent * 100 - bp) < 1e-6, "pct(): 확률은 소수 둘째 자리(0.01%)까지만 쓸 수 있다")
	return bp
end

local Config = {}

-- ---------------------------------------------------------------------------
-- 2.7 랜덤 상자(스텝업)   [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화]
-- ---------------------------------------------------------------------------

-- 화면과 대외 글에서는 로블록스 공식 용어인 '유료 랜덤 아이템' 또는 '랜덤 상자'로 쓴다(기획안 v0.2).
-- 단계별 가격 구조는 '스텝업 랜덤 상자'(펫 알·곡괭이 상자 2종)다. 아래 StepUp.displayName 이 화면에 쓰는 이름이다.
-- 단계: 1회 → 3회 → 5회 → 10회 → 10회, 5단계를 사야 1단계로 돌아간다(한 바퀴 29회).
-- 3단계는 마지막 1회 영웅 이상 확정, 4단계는 마지막 1회 전설 이상 확정, 5단계는 신화(·비밀) 확률 2배.
-- 확정 칸은 해당 등급 이상의 확률만 다시 100%로 나눈 표다. 이 표를 서버 추첨과 UI 가 똑같이 읽는다.
-- 천장: 신화 이상 50회, 단계와 상관없이 누적. (확률 보기·천장 규칙·누적 횟수는 UI 에 항상 표시)
local petEggBanner: StepUpBanner = {
	id = "PetEgg",
	name = "프리미엄 펫 알",
	odds = {
		Base = { Rare = pct(50), Epic = pct(35), Legendary = pct(12), Mythic = pct(2.7), Secret = pct(0.3) },
		Boosted = { Rare = pct(46), Epic = pct(35), Legendary = pct(13), Mythic = pct(5.4), Secret = pct(0.6) },
	},
	steps = {
		{ step = 1, id = "PetEggStep1", pulls = 1, priceRobux = 5, oddsKey = "Base", assetId = 0 },
		{ step = 2, id = "PetEggStep2", pulls = 3, priceRobux = 25, oddsKey = "Base", assetId = 0 },
		{
			step = 3,
			id = "PetEggStep3",
			pulls = 5,
			priceRobux = 49,
			oddsKey = "Base",
			guarantee = { minRarity = "Epic", odds = { Epic = pct(70), Legendary = pct(24), Mythic = pct(5.4), Secret = pct(0.6) } },
			assetId = 0,
		},
		{
			step = 4,
			id = "PetEggStep4",
			pulls = 10,
			priceRobux = 119,
			oddsKey = "Base",
			guarantee = { minRarity = "Legendary", odds = { Legendary = pct(80), Mythic = pct(18), Secret = pct(2) } },
			assetId = 0,
		},
		{ step = 5, id = "PetEggStep5", pulls = 10, priceRobux = 179, oddsKey = "Boosted", assetId = 0 },
	},
	cyclePulls = 29,
	cyclePriceRobux = 377,
	pity = { threshold = 50, minRarity = "Mythic", resolvesTo = "Mythic", countsAcrossSteps = true, resetsOnMythicOrAbove = true },
	docMeanRobuxToMythic = 300, -- 기획안 '약 300'(stepup.py 299)
	docMedianRobuxToMythic = 198,
	docWorstRobuxToMythic = 754,
}

local pickaxeCrateBanner: StepUpBanner = {
	id = "PickaxeCrate",
	name = "곡괭이 상자",
	odds = {
		Base = { Rare = pct(55), Epic = pct(32), Legendary = pct(11), Mythic = pct(2) },
		Boosted = { Rare = pct(53), Epic = pct(32), Legendary = pct(11), Mythic = pct(4) },
	},
	steps = {
		{ step = 1, id = "PickaxeCrateStep1", pulls = 1, priceRobux = 9, oddsKey = "Base", assetId = 0 },
		{ step = 2, id = "PickaxeCrateStep2", pulls = 3, priceRobux = 29, oddsKey = "Base", assetId = 0 },
		{
			step = 3,
			id = "PickaxeCrateStep3",
			pulls = 5,
			priceRobux = 69,
			oddsKey = "Base",
			-- 기획안은 71.1 / 24.4 / 4.4 (합 99.9%)로 적었다. 합을 정확히 100%로 맞추려고 0.1%p 를 전설에 붙였다. (config-notes.md 참고)
			guarantee = { minRarity = "Epic", odds = { Epic = pct(71.1), Legendary = pct(24.5), Mythic = pct(4.4) } },
			assetId = 0,
		},
		{
			step = 4,
			id = "PickaxeCrateStep4",
			pulls = 10,
			priceRobux = 149,
			oddsKey = "Base",
			guarantee = { minRarity = "Legendary", odds = { Legendary = pct(84.6), Mythic = pct(15.4) } },
			assetId = 0,
		},
		{ step = 5, id = "PickaxeCrateStep5", pulls = 10, priceRobux = 229, oddsKey = "Boosted", assetId = 0 },
	},
	cyclePulls = 29,
	cyclePriceRobux = 485,
	pity = { threshold = 50, minRarity = "Mythic", resolvesTo = "Mythic", countsAcrossSteps = true, resetsOnMythicOrAbove = true },
	docMeanRobuxToMythic = 490, -- 기획안 '약 490'(stepup.py 488)
	docMedianRobuxToMythic = 485,
	docWorstRobuxToMythic = 970,
}

Config.StepUp = {
	displayName = "스텝업 랜덤 상자", -- 단계별 구조를 화면과 대외 글에서 부르는 이름 (기획안 v0.2)
	paidRandomItemName = "랜덤 상자", -- 유료 랜덤 아이템 전체를 부르는 이름 (확정 구매 탭과 구분할 때 쓴다)
	banners = { petEggBanner, pickaxeCrateBanner } :: { StepUpBanner },
	cycleRestartsAfterStep = 5, -- 5단계를 사야 1단계로 돌아간다(싼 단계만 골라 살 수 없다)
	serverHoldsStep = true, -- 스텝업 단계·천장 카운트는 서버(프로필)가 들고 있다. 클라이언트가 건너뛸 수 없다.
}

-- ---------------------------------------------------------------------------
-- 2.8 상품(패스·개발자 상품)   [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화]
-- ---------------------------------------------------------------------------

-- 영구 패스 6종. assetId 0 = 게임 패스 미생성. 효과는 판매 배율(Formulas.sellMultiplier)과 슬롯·용량 규칙에서 읽는다.
local gamePasses: { GamePass } = {
	{ id = "DoubleCoins", name = "2배 코인", priceRobux = 199, effectText = "판매 코인 ×2", assetId = 0, sellMultiplier = 2 },
	-- VIP 판매 보너스(sellBonus)는 과금 격차 조정 손잡이다(리스크 표: 격차가 크면 VIP 보너스·프리미엄 펫 존 보정을 낮춘다).
	{ id = "Vip", name = "VIP", priceRobux = 149, effectText = "판매 +20%, 수레 보관 시간 2배, 이름표", assetId = 0, sellBonus = 0.2, cartHoursMultiplier = 2, nameTag = true },
	{ id = "BagPlus50", name = "가방 +50%", priceRobux = 149, effectText = "가방 용량 +50%", assetId = 0, bagCapacityBonus = 0.5 },
	{ id = "PetSlotsPlus2", name = "펫 장착 +2", priceRobux = 199, effectText = "장착 슬롯 +2", assetId = 0, petEquipSlots = 2 },
	{ id = "CampSlotsPlus2", name = "캠프 +2", priceRobux = 199, effectText = "펫 캠프 슬롯 +2", assetId = 0, campSlots = 2 },
	{ id = "TripleHatch", name = "3연속 부화", priceRobux = 49, effectText = "코인 알 3개 동시 부화(편의)", assetId = 0, hatchCount = 3 },
}
Config.GamePasses = gamePasses

-- 개발자 상품 중 기구 속도 배율(Config.MachineBoosts)과 스텝업(Config.StepUp)을 뺀 나머지.
-- ConfirmedPurchase: PolicyService 가 유료 랜덤 아이템을 제한한 유저에게 랜덤 상자 대신 보여 주는 '확정 구매' (기댓값 기준 가격)
-- 이 유저는 랜덤 상자를 살 수 없다. 화면에서 숨기는 것만으로는 부족하고 서버도 구매를 거부한다(Policy.serverRejectsRestrictedPaidRandom).
local devProducts: { DevProduct } = {
	{ id = "SeasonPass", name = "시즌 패스", kind = "SeasonPass", priceRobux = 99, assetId = 0, effectText = "프리미엄 트랙 보상(한정 외형·부스트)", durationWeeks = 4 },
	{ id = "CoinBoost", name = "코인 부스트", kind = "Boost", priceRobux = 19, assetId = 0, effectText = "30분간 코인 ×2", durationMinutes = 30, multiplier = 2, scope = "SellCoins" },
	{ id = "TrainingTurbo", name = "훈련 터보", kind = "Boost", priceRobux = 15, assetId = 0, effectText = "30분간 기구 ×3", durationMinutes = 30, multiplier = 3, scope = "MachineXp" },
	{ id = "ConfirmedEpicPet", name = "영웅 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 39, assetId = 0, effectText = "영웅 펫 1마리", grantKind = "Pet", rarity = "Epic" },
	{ id = "ConfirmedLegendaryPet", name = "전설 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 109, assetId = 0, effectText = "전설 펫 1마리", grantKind = "Pet", rarity = "Legendary" },
	{ id = "ConfirmedMythicPet", name = "신화 펫 확정 구매", kind = "ConfirmedPurchase", priceRobux = 299, assetId = 0, effectText = "신화 펫 1마리", grantKind = "Pet", rarity = "Mythic" },
	{ id = "ConfirmedEpicPickaxe", name = "영웅 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 49, assetId = 0, effectText = "영웅 곡괭이 1개", grantKind = "Pickaxe", rarity = "Epic" },
	{ id = "ConfirmedLegendaryPickaxe", name = "전설 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 149, assetId = 0, effectText = "전설 곡괭이 1개", grantKind = "Pickaxe", rarity = "Legendary" },
	{ id = "ConfirmedMythicPickaxe", name = "신화 곡괭이 확정 구매", kind = "ConfirmedPurchase", priceRobux = 489, assetId = 0, effectText = "신화 곡괭이 1개", grantKind = "Pickaxe", rarity = "Mythic" },
}
Config.DevProducts = devProducts

-- [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화 '로블록스 정책 준수'] + '매출 감각'
Config.Policy = {
	showOddsBeforePurchase = true, -- 모든 결과와 실제 확률을 구매 전에 표시. 합은 정확히 100%
	showPityRuleAndCounterAlways = true, -- 천장·단계별 확정 칸의 규칙과 현재 누적 횟수를 항상 표시
	restrictedFallback = "ConfirmedPurchaseTab", -- PolicyService:ArePaidRandomItemsRestricted 가 참인 유저에게는 랜덤 상자 대신 '확정 구매' 탭을 보여 준다
	serverRejectsRestrictedPaidRandom = true, -- [v0.2] 제한 유저가 랜덤 상자 상품을 직접 호출해도 서버가 구매를 거부한다. 화면에서 숨기는 것만으로는 부족하다
	cachePolicyOnJoin = true, -- 입장 시 GetPolicyInfoForPlayerAsync 결과를 캐시. 서버의 구매 처리도 같은 결과로 제한 유저를 거른다
	koreaDisclosureRevenueThresholdKrw = 100_000_000, -- 한국 게임산업법: 3년 평균 매출 1억원 초과 사업자부터 확률 공개 의무
	koreaDisclosureScopeConfirmed = false, -- [v0.2] 현재 비해당으로 보이나 확정이 아니다(해외 플랫폼을 거치는 경우 등). 확인되면 true
	koreaDisclosureExternalCheckBeforeRevenue = true, -- 매출이 나기 전에 외부 전문가에게 적용 범위를 확인한다. 게임 안 확률 표기는 처음부터 지킨다
}

Config.Business = {
	targetAgeGroup = "Teens", -- 결정 사항: 타깃 10대 → 저가 상품 중심의 가격 정책(v0.2 표현)
	developerShare = 0.7, -- 패스·개발자 상품 매출의 개발자 몫
	devExUsdPerRobux = 0.0038,
	mainPriceBandRobux = { min = 5, max = 199 }, -- 저가 상품 중심: 주요 상품 5~199
	passPriceBandRobux = { min = 49, max = 199 },
	firstPurchaseRobux = 5,
	-- 기획안 리스크 표: '5로벅스 첫 결제 상품 3종'. 곡괭이 상자 1단계는 표에서 9로벅스라 5로벅스가 아니다(노트 참고).
	firstPurchaseProductIds = { "MachineBoostX2", "PetEggStep1", "PickaxeCrateStep1" },
}

-- [기획안 §랜덤 상자(유료 랜덤 아이템)와 수익화 '광고 비중', v0.2] 광고 비중은 낮게 잡는다.
-- 보상형 동영상 광고는 출시 빌드에 넣지 않는다(enabledAtLaunch = false). 나중에 넣을 때도 만 13세 미만에게는 광고 버튼 자체를 숨기고
-- 절대 보여 주지 않는다. 넣더라도 '광고 보고 30분 코인 ×1.5'를 하루 3회까지 선택형으로만 두고, 강제 노출 광고는 넣지 않는다.
-- 출시 후에 쓸 값(boost*, dailyLimit)은 지우지 않고 남겨 둔다.
Config.Ads = {
	rewardedVideo = {
		enabledAtLaunch = false, -- 출시 빌드 제외. 출시 후에 켤 때만 true
		minAge = 13, -- 이 나이 미만에게는 보여 주지 않는다
		hiddenBelowMinAge = true, -- 만 13세 미만에게는 광고 버튼 자체를 숨긴다
		optionalOnly = true,
		boostDurationMinutes = 30,
		boostCoinMultiplier = 1.5,
		dailyLimit = 3,
	},
	forcedAds = false,
}

return Config
