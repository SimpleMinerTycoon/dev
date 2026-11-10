--!strict
--[[
	Tables.Play · 서버 전용 판정 상수 (ServerScriptService/Server/Tables/Play, 계획 4.6, PR-06)

	클라이언트가 읽지 않는 판정 상수다. 공개 Config(Config.Play)에는 두지 않는다 — 리스폰 연기 한도·반경 같은
	괴롭힘 허용치를 모든 클라이언트에 복제하지 않기 위해서다. 서버 코드만 require 한다.

	읽는 곳: 채광(Mining), 노드(Nodes), 판매(Sell), 사망 후 부활(Respawn), 경제(Economy), 가방(Bag), 안내(Tutorial).
	형태와 상한은 ConfigCheck 가 서버 부팅 때 검사한다(ConfigCheck.assertValid).

	동결하지 않는다: Studio 전용 QA 명령(예: setRewardMode)이 해당 칸을 바꿀 수 있다. 읽는 쪽은 값을 복사해 두지 말고 쓸 때마다 읽는다.
]]

local Play = {
	-- rewardMode: "LastHit"(마지막 타격자) | "MostDamage"(그 노드에 피해를 준 사람 중 지금 서버에 있는 최대 기여자) (D-3)
	Mining = { keepaliveTimeout = 5, firstSwingDelay = 0.15, joinHitDelay = 0.5, maxCatchup = 2, rewardMode = "LastHit" },
	Nodes = {
		respawnTick = 0.25,
		respawnBlockRadius = 3,
		respawnRetry = 1,
		respawnMaxDefer = 10,
		spawnBatch = 20,
		maxNodes = 400,
		brokenLinger = 0.35,
	},
	Sell = { cooldownSeconds = 0.4 },
	-- mode: "DeathPoint"(사망 지점 부활) | "Spawn" (D-2, 끼임 규칙)
	Respawn = { mode = "DeathPoint", stuckRadius = 5, stuckWindowSeconds = 60, stuckSearchRadius = 30 },
	Economy = { maxCoins = 9e15 },
	Bag = { deathDropsBag = false },
	Tutorial = { guideRefreshSeconds = 2, guideMoveEpsilon = 3 },
}

return Play
