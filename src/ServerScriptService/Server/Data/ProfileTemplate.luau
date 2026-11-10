--!nonstrict
-- ServerScriptService.Server.Data.ProfileTemplate  [T03]
-- 프로필 템플릿(계획 4.5). ProfileStore가 새 프로필의 기본값과 Reconcile의 기준으로 쓴다. SCHEMA_VERSION = 1.
--
-- 규칙
--  * number · string · boolean · 연속 배열 · 문자열 키 딕셔너리만 쓴다. Instance · Vector3 · NaN · inf는 금지다.
--  * 2단계(펫·환생·시즌·결제 등) 필드의 자리를 지금 만든다. Reconcile이 채우므로 나중에 데이터 이전이 필요 없다(SB-DT-08).
--  * 시작 값은 Config.StartingState와 같아야 한다. 대응표(T03 자체 점검과 BootCheck가 같이 쓴다):
--      coins -> Coins, pickaxeTier -> Gear.PickaxeTier, bagTier -> Gear.BagTier, unlockedZone -> Zones.MaxUnlocked,
--      houseLevel -> HouseLevel, strXp/spdXp -> StatXp.Str/StatXp.Spd, machineLevels.BenchPress/Treadmill -> Machines.BenchPress/Treadmill,
--      strLevel/spdLevel(1) = 경험치 0에서 Config.Formulas로 계산한 레벨(경험치 0 = Lv 1)
--  * 한 값은 한 서비스만 쓴다(오른쪽 주석이 쓰는 서비스). 같은 사실을 두 곳에 두지 않는다
--    (한 방 횟수는 Stats.OneHits 하나로 판정하므로 Seen.OneHitCount는 없다).
--  * Stats 서브키 쓰기: TotalOres·OreCounts·OneHits·Swings·NodesBroken은 MiningService, SalesCount는 SellService,
--    BagFulls는 BagService, Deaths는 MovementService.
--
-- get()은 호출할 때마다 새 표를 만든다(깊은 복사와 같다). 호출한 쪽이 고쳐도 다음 get()에 영향이 없다.
local ProfileTemplate = {}

ProfileTemplate.SCHEMA_VERSION = 1

local function build()
	return {
		SchemaVersion = ProfileTemplate.SCHEMA_VERSION,
		Coins = 0, LifetimeCoins = 0, -- EconomyService
		Gear = { PickaxeTier = 1, BagTier = 1, PickaxeSkinId = "", PickaxeEnhance = 0, SkinEnhance = {} }, -- ShopService (스킨·강화는 2단계)
		HouseLevel = 1, -- (2단계)
		Machines = { BenchPress = 1, Treadmill = 1 }, -- (2단계) Config.Machines.list id
		StatXp = { Str = 0, Spd = 0 }, -- StatsService (레벨은 XP에서 계산, XP 0 = Lv 1)
		Zones = { MaxUnlocked = 1, TeaserPeak = 0 }, -- ZoneService / EconomyService (TeaserPeak = 보유 코인 최고치)
		Bag = { Ore = {} }, -- BagService. 광석 id -> 정수 개수. kg·가치는 저장하지 않는다
		Pets = { Owned = {}, EquippedUids = {}, CampUids = {}, NextUid = 1, Hatched = 0, CartCoins = 0, CartUpdatedAt = 0 }, -- PetService(Z6) / 2단계
		StepUp = {
			PetEgg = { Step = 1, MythicPity = 0, Cycles = 0 },
			PickaxeCrate = { Step = 1, MythicPity = 0, Cycles = 0 },
		}, -- (2단계) 랜덤 상자
		Rebirth = {
			Stars = 0,
			Tokens = 0,
			Tree = { MerchantHaggle = 0, BigPouch = 0, HeadStart = 0, SteadyTraining = 0, CampExpansion = 0, LuckyEgg = 0 },
		},
		Abyss = { BestFloor = 0, Crystals = 0, WeekId = 0, WeekBestFloor = 0 },
		Season = { SeasonId = 0, Xp = 0, PremiumOwned = false, ClaimedFree = {}, ClaimedPremium = {} },
		Purchases = { MachineBoostTier = 0, Receipts = {}, CoinBoostUntil = 0, TrainTurboUntil = 0 }, -- (2단계) 영수증 상한 200
		Cosmetics = { HouseSkins = {}, Titles = {}, Auras = {}, PetSkins = {} }, -- (2~3주 차) Titles는 칭호 체계가 기록에서 계산해 채운다. 1주 차에는 쓰지 않는다
		Codex = { ClaimedZones = {}, TitleClaimed = false, Places = {} }, -- CodexService(Z4)는 Places만 쓴다. 나머지는 도감 일정
		Retention = {
			Attendance = { Streak = 0, LastClaimDay = 0 },
			Playtime = { DayStamp = 0, TodaySeconds = 0, Claimed = {} },
			Quests = { DayStamp = 0, Daily = {}, WeekStamp = 0, Weekly = {} },
			Redeemed = {},
			GroupRewardClaimed = false,
			LastSettledAt = 0,
		},
		Tutorial = { StepIndex = 1, Completed = false, Rewarded = {}, RewardedCoins = 0, Ladder = "" }, -- TutorialService. Ladder: 활성 목표 표 id(Base9/Ladder14), RewardedCoins: 지급 누계(100 이하)
		Stats = { TotalOres = 0, OreCounts = {}, SalesCount = 0, OneHits = 0, BagFulls = 0, Deaths = 0, Swings = 0, NodesBroken = 0 },
		Explore = { Found = {}, CoinsGranted = 0 }, -- ExploreService(Z5)
		Seen = { FlowTip = false, StatsTip = false, PetHatched = false, PortalRitual = false }, -- 한 방 수는 Stats.OneHits 하나로 판정
		Settings = { LowFx = 0, Sfx = 1, Music = 1, Language = 0, Guide = 1, UiScale = 1, ButtonScale = 0 }, -- SettingsService. 키 상한 24
		Session = { FirstLogin = 0, LastLogin = 0, PlaySeconds = 0, LoginCount = 0 }, -- DataService
		Flags = {}, -- 1회성 지급 표시(StarterPetGranted 등)
		Quarantine = {}, -- 알 수 없는 값 보관(삭제 금지, 문자열로)
		Security = { Score = 0, ScoreAt = 0, Kicks = {}, Flags = {}, Sessions = {} }, -- Enforcement / SessionMetrics. 상한 10·20·10
	}
end

function ProfileTemplate.get()
	return build()
end

return table.freeze(ProfileTemplate)
