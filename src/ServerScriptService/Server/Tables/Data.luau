--!nonstrict
-- ServerScriptService.Server.Tables.Data  [T03]
-- 서버 전용 데이터 상수(계획 4.6 '서버 전용 표'). ServerScriptService 아래라 클라이언트로 복제되지 않는다.
-- 게시본마다 PM이 고치는 칸: ENV, ROUND, TESTLOG_ENABLED, DEV_STORE_ALLOWED. 나머지는 계획 값 그대로다.
return table.freeze({
	-- 라이브 프로필 스토어 이름: ENV = "Test"이면 <STORE_BASE>_Test_R<ROUND>, ENV = "Prod"이면 <STORE_BASE>_Prod(ROUND 무시).
	ENV = "Test",
	ROUND = 0, -- 0 = CEO 실폰 점검용. 15분 테스트는 회차마다 1부터 올린다(같은 테스터도 새 회차에는 빈 프로필로 시작)
	STORE_BASE = "SMT_Profiles",
	KEY_PREFIX = "Player_", -- 프로필 키 = Player_<UserId>
	PROBE_STORE = "SMT_Probe", -- 예약(미사용). Dev 접근은 DataService가 ProfileStore.DataStoreState로 판정(T07 검토 6장 2)
	TESTLOG_STORE = "SMT_TestLog",
	TESTLOG_ENABLED = true, -- 출시 전 ENV = "Prod"로 바꿀 때 false (BootCheck가 둘의 일관성을 본다, G-28)
	AUTO_SAVE_SECONDS = 60, -- ProfileStore AUTO_SAVE_PERIOD (DataService.Init이 SetConstant로 한 번 맞춘다, SB-DT-12)
	LOAD_TIMEOUT_SECONDS = 90, -- 로드 제한. 세션 인수(5 + 10 x ceil(40/10) = 45초)보다 길게 잡는다
	SAVE_MIN_INTERVAL_SECONDS = 15, -- requestSave는 플레이어당 이 간격에 1회로 합친다
	SHUTDOWN_WAIT_SECONDS = 25, -- 종료 때 세션 해제·TestLog 쓰기를 기다리는 상한(Main의 onClose)
	DEV_STORE_ALLOWED = true, -- T07 ProfileStore 판정 '사용 가능'(2026-11-10)에 따라 PM이 켰다(W4-10, 2026-11-21). Studio에서 QA_PERSIST 속성이 있을 때만 _Dev를 쓰고 없으면 Mock이다. 게시본은 이 칸과 관계없이 Live다
})
