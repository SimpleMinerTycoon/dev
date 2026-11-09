--!strict
--[[
	SecurityConfig · SimpleMinerTycoon 서버 전용 보안 임계값 (개발팀 balance/config)

	위치   ServerScriptService/Server/Core/SecurityConfig   (서버 전용. 아키텍처 안 A 결정 D9 가 정한 이름이다)
	       레포 미러: departments/dev/src/ServerScriptService/Server/Core/SecurityConfig.luau
	       PM 계획이 경로를 바꾸면(예: 보안 기준서 §1 의 ServerStorage/Security/SecurityConfig) 파일 위치만 옮기고 내용은 그대로 둔다.
	       모듈 이름 SecurityConfig 는 바꾸지 않는다.
	원본   이동 검사 두 값: 기획안 v0.3 '기술 구조 > 이동속도' (서버가 1초마다 위치 변화를 검사해 허용 속도의 120% 를 넘으면 되돌린다)
	근거   정보보안팀 검토 2026-11-09 발견 1 (departments/security/reviews/2026-11-09-config-review.md), 보안 기준 SB-SV-03

	왜 따로 두나
	  ReplicatedStorage/Shared/Config 는 모든 클라이언트로 복제된다. 익스플로이터는 복제된 모듈을 디컴파일해 값을 읽는다.
	  허용 비율·슬랙·유예·점수·킥 기준을 알면 한계선 바로 아래로 맞춰 우회한다. 그래서 이 값들은 서버만 읽는 이 모듈에 둔다.
	  지금 들어 있는 두 값(120%, 1초)은 기획안이 이미 공개한 숫자라 새로 유출되는 비밀은 없다. 이 파일의 목적은 '패턴'이다.
	  앞으로 생기는 모든 보안 임계값이 공개 Config 가 아니라 여기에 들어가야 한다.

	규칙
	  1. 이 모듈은 ServerScriptService(또는 ServerStorage) 안에만 둔다. ReplicatedStorage, ReplicatedFirst, StarterPlayer*,
	     StarterGui, StarterPack, Workspace 에 두거나 복사하지 않는다 (SB-SV-01).
	  2. 서버 스크립트에서만 require 한다. 클라이언트 코드(LocalScript, 클라이언트가 실행하는 모듈)는 이 모듈을 부르지 않는다.
	  3. 보안과 관련된 숫자·스위치는 모두 여기에 둔다: 이동 검사(허용 비율, 검사 주기, 슬랙, 유예, 순간이동 상한),
	     채광 거리 슬랙, 전역 레이트 상한, 점수 가중치, 경고·킥·밴 기준, 킥 스위치, 소유자 허용 목록.
	     공개 Config.Security 에는 serverAuthoritative 처럼 클라이언트가 알아도 되는 값만 둔다.
	  4. 값은 정보보안팀 기준서(security-baseline.md §4.3 이동 허용 오차, §9.2 신호와 가중치)와 레드팀 결과로 정한다.
	     개발팀은 구현 단계에서 그 값을 아래 묶음에 옮기고 임의로 바꾸지 않는다.
	  5. 값을 클라이언트로 보내지 않는다: 리모트 인자, 응답, 킥 사유, 속성(Attribute), 로그가 클라이언트에 보이는 곳에 싣지 않는다.
	  6. 모양을 바꿀 때는 이 파일의 validate() 도 같이 고친다. 서버 시작 시 SecurityConfig.assertValid() 를 1회 부른다.
	  7. 불러온 뒤에는 읽기 전용(동결)이다.

	앞으로 이곳에 추가될 묶음 (지금은 만들지 않는다. 구현 단계에서 기준서의 초깃값을 옮긴다)
	  Move 확장   SAMPLE_DT, SLACK, PING_CAP, 허용속도 기록 길이, 유예(입장·리스폰·서버 텔레포트·되돌림 직후), 순간이동 상한, 구역 이탈 샘플 수, 부양 검사
	  Mining      서버가 채광 거리에 더해 허용하는 여유(공개 Config.Mining.rangeStuds = 10 은 클라이언트의 표적 선택에도 쓰이는 공개 값)
	  Rate        전역 레이트 상한(버스트, 초당)
	  Enforce     점수 가중치, 경고·킥 임계, 감쇠, 킥 스위치(15분 테스트는 로그와 되돌리기만), 밴 단계
	  Owners      QA·디버그 소유자 허용 목록 (Studio 전용)
]]

-- ===========================================================================
-- 1. 타입
-- ===========================================================================

-- 이동 검사. 서버가 플레이어 위치를 주기적으로 보고 허용 속도를 넘게 움직였으면 되돌린다.
export type MoveConfig = {
	SPEED_MULT: number, -- 허용 속도 배율. 서버가 정한 WalkSpeed 의 이 배율까지만 움직일 수 있다 (기획안: 허용 속도의 120%)
	WINDOW: number, -- 속도 검사 창이자 주기(초) (기획안: 1초마다 위치 변화를 검사)
}

export type SecurityConfigModule = {
	Move: MoveConfig,
	validate: () -> { string },
	assertValid: () -> (),
}

-- ===========================================================================
-- 2. 데이터
-- ===========================================================================

-- v0.2 까지 공개 Config.Security 에 있던 두 값을 옮겼다 (허용 속도 비율 → SPEED_MULT, 검사 주기 → WINDOW).
-- 예전 이름과 옮긴 내용은 departments/dev/docs/config-notes.md 의 '8. v0.3 동기화 (2026-11-09)'에 있다.
local Move: MoveConfig = {
	SPEED_MULT = 1.2,
	WINDOW = 1,
}

-- ===========================================================================
-- 3. 검사
-- ===========================================================================

-- 문제가 없으면 빈 목록을 돌려준다. 메시지에 값을 싣지 않는다(서버 로그라도 값이 새어 나갈 길을 만들지 않는다).
-- NaN 도 걸리도록 '맞는 조건'을 부정하는 모양으로 쓴다.
local function validate(): { string }
	local problems: { string } = {}
	if not (Move.SPEED_MULT >= 1 and Move.SPEED_MULT < math.huge) then
		table.insert(problems, "Move.SPEED_MULT: 1 이상의 유한한 수여야 한다 (서버가 정한 속도보다 느리게 허용할 수 없다)")
	end
	if not (Move.WINDOW > 0 and Move.WINDOW < math.huge) then
		table.insert(problems, "Move.WINDOW: 0 보다 큰 유한한 수여야 한다")
	end
	return problems
end

-- 문제가 있으면 오류를 낸다. 서버 시작 시 1회 부른다.
local function assertValid()
	local problems = validate()
	if #problems > 0 then
		error(string.format("SecurityConfig 검사 실패 (%d건):\n- %s", #problems, table.concat(problems, "\n- ")), 2)
	end
end

-- ===========================================================================
-- 4. 동결 후 반환
-- ===========================================================================

local SecurityConfig: SecurityConfigModule = {
	Move = Move,
	validate = validate,
	assertValid = assertValid,
}

table.freeze(Move)
table.freeze(SecurityConfig)

return SecurityConfig
