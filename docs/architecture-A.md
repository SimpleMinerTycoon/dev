> **이 계획(`docs/plans/phase1-plan.md`)으로 대체됨.** 구현 기준은 그 문서의 4장(인터페이스 계약)과 부록 A다. 이 문서는 설계 기록으로만 남긴다. (2026-11-10)

# SimpleMinerTycoon 1주 차 프로토타입 기술 아키텍처 — 제안 A (보안·견고성 우선)

| 항목 | 내용 |
|---|---|
| 작성 | 개발팀 리드 아키텍트 (제안 A) |
| 작성일 | 2026-11-09 |
| 기준 | `docs/SimpleMinerTycoon_기획안.md` v0.1(CEO 안정민), `docs/GAME_DESIGN.md`. 숫자는 모두 기획안이 우선이다 |
| 상태 | 설계 제안. PM 검토·통합 전. Studio는 읽기 전용으로만 조사했다(Edit 컨텍스트에서 속성 조회, 존재하지 않는 키 1회 읽기 시도, `loadstring` 컴파일, 순수 계산만 실행. 인스턴스·스크립트·설정 변경 0건). 커밋은 하지 않았다 |
| 범위 | 로드맵 1단계(1주 차 프로토타입): 존 1 '초원 채석장', 홀드 채광, kg 가방과 무게 감속, 입구 상인 판매, 존 1 업그레이드(곡괭이 1~2·가방 1~3), ProfileStore 저장. 다음 게이트는 '15분 테스트'(5명 중 이탈 0) |
| 제외 | 집, 훈련 기구와 근력·스피드 성장, 펫·캠프, 포탈 2~8, 환생, 가챠, 패스·결제, 분석 전송, 순위표. 단 나중에 끼울 자리(훅)와 저장 칸은 지금 만든다 |
| 이 문서의 읽는 법 | 0~1장은 PM·CEO용 요약과 원칙, 2장 이후는 구현 에이전트용 명세다(2장 계층·소유 영역, 3~10장 기능별 명세, 11장 규약·Config, 12장 테스트, 13~15장 계획·훅·리스크). 모든 이름(경로·함수·리모트·태그·속성)은 이 문서가 정한 그대로 쓴다. 바꾸고 싶으면 먼저 이 문서를 고친다 |

---

## 0. 한 장 요약

**한 줄**: 클라이언트는 '의도'(노드 ID, 구매 항목)만 보내고, 서버가 모든 판정과 모든 숫자를 쥔다. 서버 메모리의 `profile.Data`가 유일한 진실 원본이고, 속성·UI·Tool은 거기서 파생된 화면일 뿐이다.

### 0.1 핵심 결정 16개

| # | 결정 | 이유(보안·견고성) | 대안과 그 비용 |
|---|---|---|---|
| D1 | 모든 C2S 리모트는 단일 `Net` 파이프라인(스키마 검증 → 토큰 버킷 → 상태 확인 → pcall 격리)으로만 받는다. 리모트는 영역별 정의 모듈을 서버가 자동 병합해 만든다 | 검증을 빼먹은 리모트가 생길 수 없다. 정의 한 곳이 곧 문서다 | 리모트를 손으로 만들고 각자 검증 → 구현이 빠르지만 검증 누락이 반드시 생긴다 |
| D2 | 채광은 서버의 단일 Heartbeat 루프가 스윙을 발생시킨다. 클라이언트는 `MineStart(nodeId)`/`MineStop`만 보낸다 | 스윙 속도·피해량을 클라이언트가 조작할 여지가 0이다(기획안 기술 구조와 일치) | 클라이언트가 스윙마다 보고 → 오토클릭·속도 조작에 그대로 노출 |
| D3 | 스윙 시계는 플레이어 단위로 세션과 무관하게 유지한다(`lastSwingAt`) | `MineStart`/`MineStop`을 번갈아 보내 공짜 첫 스윙을 얻는 우회를 막는다 | 세션별 시계 → 우회가 가능하다 |
| D4 | 눌림 킵얼라이브: 클라이언트가 2초마다 같은 `MineStart`를 재전송하고, 서버는 5초 동안 신호가 없으면 세션을 끝낸다 | `InputEnded` 유실·창 포커스 이탈·프리징으로 '유령 채광'이 계속되는 것을 막는다 | 킵얼라이브 없음 → 눌림 고착 버그가 15분 테스트에서 터진다 |
| D5 | `profile.Data`만 쓰고 읽는다. 속성·leaderstats·Tool·UI는 파생물이며 서버는 그것을 다시 읽어 판단하지 않는다 | 종료 시 '마지막 반영' 경합이 없다. 저장이 곧 상태다 | 서비스별 별도 캐시 → BindToClose 경합, 복사 버그 위험 |
| D6 | Studio에서는 기본으로 `ProfileStore.Mock`을 쓴다. 진짜 DataStore는 명시적으로 켠 경우에만, 그것도 `_Dev` 스토어 이름으로 | Studio가 실서비스 프로필을 건드리지 않는다. ProfileStore 내장 감지는 '403/must publish/ConnectFail' 문자열만 보므로 이번 Studio에서 관측한 `502 ... Access forbidden` 같은 오류는 놓칠 수 있다(3.5절) | 내장 감지에 의존 → 오탐으로 로딩 120초 대기 후 킥 |
| D7 | 노드 HP는 노드 `Model` 속성(`Hp`,`MaxHp`)으로 복제해 클라이언트 HP 바를 그린다. 타격 숫자·불꽃은 Unreliable `NodeHit`로 보낸다 | 별도 동기화 코드가 없다. 속성은 늦게 들어온 클라이언트도 현재값을 읽는다. 속성 변경은 한 프레임에 합쳐질 수 있어 숫자는 이벤트로 | 모든 걸 RemoteEvent → 늦은 접속·스트리밍에서 유실 |
| D8 | WalkSpeed는 서버만 정한다. 1초 속도 검사는 기획안의 '1초·120%'를 기본으로 하되 3초 누적 창을 AND 조건으로 더해 지연 오탐을 줄이고, 순간이동 급 점프는 즉시 되돌린다. 서버의 모든 텔레포트는 `MovementService.teleport` 한 곳을 지난다 | 낙하·리스폰·서버 텔레포트가 오탐을 내지 않는다 | 순수 1초 창 → 렉 스파이크마다 되돌림 |
| D9 | 게임플레이 숫자는 `ReplicatedStorage.Shared.Config`(공개), 서버 전용 제재 정책(감점 가중치, 킥 임계·스위치, 전역 레이트 상한)은 `ServerScriptService.Server.Security.SecurityConfig`(비공개). 리모트별 레이트는 정의 모듈에 두며 공개돼도 무해하다 | 익스플로이터가 제재 기준(몇 점에 킥인지, 무엇이 감점인지)을 읽지 못한다 | 전부 Config → 제재 기준이 노출된다 |
| D10 | 서버·클라이언트 모두 '자동 발견' 부트: 폴더 안 모듈을 읽어 `Order` 순서로 `Init`/`Start`. 플레이어 수명주기는 훅(`OnPlayerReady` 등)으로 PlayerService가 호출한다 | 병렬 구현 시 공유 목록 파일이 없다 → 편집 충돌이 없다. 호출 순서가 결정적이다 | 중앙 목록 파일 → 모두가 같은 파일을 고친다 |
| D11 | 후속 단계가 끼우는 자리는 '등록 API'로 지금 만든다: `SellService.registerMultiplier`, `BagService.registerCapacityBonus`, `MiningService.registerDamageModifier/registerDropModifier`, `PurchaseService`(2단계) | 펫·집·패스·환생이 기존 파일을 고치지 않고 붙는다 | 나중에 서비스 본문을 수정 → 회귀 위험 |
| D12 | 프로필 템플릿에 기획안 '기술 구조 > 저장' 항목을 전부(그리고 리텐션·도감 칸까지) 미리 넣는다. 구조 변경은 `SchemaVersion` + 마이그레이션 함수로만 | 후속 단계에 데이터 이전이 없다 | 필요할 때 필드 추가 → `Reconcile`로 대부분 되지만 이름 변경·재구성은 이전 필요 |
| D13 | 디버그 입구는 `ServerStorage.DebugBridge`(BindableFunction, Studio 전용)로 단일화한다. 리모트로 만들지 않는다 | 라이브 서버에 관리자 리모트가 없다. `execute_luau`의 모듈 캐시가 게임과 분리돼도 동작한다(미검증, 12.5절) | `require`로 직접 호출 → 캐시 분리 시 엉뚱한 인스턴스를 만진다 |
| D14 | 캐릭터는 자동 스폰(`CharacterAutoLoads=true`)을 유지하고, 프로필 로드 전에는 루트 파트를 앵커로 잡아 둔다. 로드 실패 시 킥 | 기본 리스폰 로직을 재구현하지 않는다. 빈 프로필로 플레이하는 일이 없다 | `CharacterAutoLoads=false` + 수동 스폰 → 스폰·리스폰 타이머를 직접 책임진다 |
| D15 | 노드 보상은 '마지막 타격자'(`LastHit`)에게. 기여도를 누적해 두므로 정책 교체는 설정 한 줄이다 | 구현이 가장 단순하고 결정적이다 | 기여도 분배·선점 → 규칙이 복잡하다(열린 질문 Q2) |
| D16 | 킥은 `SecurityConfig.KICK_ENABLED`로 끈다. 15분 테스트 빌드는 '로그 전용 + 되돌리기'로 운영해 오탐 킥이 이탈로 집계되지 않게 한다 | 게이트 지표(이탈 0)를 보안 오탐이 망치지 않는다 | 항상 킥 → 지연이 큰 모바일 테스터가 쫓겨날 수 있다 |

### 0.2 이번 주 산출물 규모 (참고)

- 서버 모듈: 서비스 14개 + 코어 9개 + 데이터 3개(+ProfileStore 벤더) + 디버그 2개(+점검 묶음). 클라이언트 모듈: 컨트롤러 12개 + 코어 5개. 공용 모듈: Config 20개(+집계), 유틸 7개, 문자열 11개, `Types`, `Formulas`.
- 리모트: C2S 6개(이벤트 4 + 함수 2), S2C 8개(이벤트 7 + Unreliable 1), 합계 14개. 전부 4장 표에 있다.
- 우선순위 꼬리표: **P0**(15분 테스트에 필수), **P1**(출시 빌드 전까지), **P2**(있으면 좋음). 2.3절 표에 모듈별로 붙였다.

### 0.3 Studio 읽기 전용 조사 결과 (2026-11-09)

이 설계는 아래 사실에 근거한다. (변경은 하지 않았다.)

| 항목 | 관측값 | 설계에 주는 영향 |
|---|---|---|
| 플레이스 | 심플 마이너 타이쿤, PlaceId 95514498463321, UniverseId 10775352099 | 스토어 이름·환경 분리(3.2절) |
| Workspace | `Terrain`, `SpawnLocation`(12×1×12, (0, 0.5, 0), Neutral, 앵커), `Baseplate`(2048×16×2048, 중심 y=-8 → 윗면 y=0, Locked), `Camera` | 맵은 W 영역이 `Workspace.Map`으로 구성. 기존 SpawnLocation은 W가 이관 |
| 스크립트 | 없음. `ReplicatedStorage`, `ReplicatedFirst`, `ServerScriptService`, `StarterGui`, `StarterPack`은 비어 있고 `StarterPlayer`에는 빈 `StarterPlayerScripts`·`StarterCharacterScripts`만 있음 | 2장 계층을 처음부터 만든다 |
| `ServerStorage` | `ArtReference`(PickaxeSamples 4종, StyleSamples LowPoly/Cartoon/Mixed)만 있음 | 건드리지 않는다. 에셋 템플릿은 `ServerStorage.Assets` 새 폴더 |
| 아트 레퍼런스 구조 | 곡괭이 샘플: `Model`, `PrimaryPart=Handle`, 전부 `Anchored`, **용접 없음**, 크기 2배(Handle 5.00×0.45×0.45). 스타일 샘플 `OreRock`: 14개 Part(Rock 5 + Crystal 4 + CrystalTip 4 + `ToonOutline` Highlight), `PrimaryPart=nil`, 전부 `CanCollide=false`, 경계 상자 5.13×4.53×4.53 | 노드·곡괭이 템플릿 계약(6.2·8.3절)이 이 모양에서 출발한다. `Highlight`는 동시 렌더 수 제한이 있다(공식 문서 기준 31개 안팎, 실측 필요) → 노드 템플릿에는 넣지 않는다 |
| `Players` | `MaxPlayers`=60(기획안은 서버당 8명), `RespawnTime`=3, `CharacterAutoLoads`=true | 8명으로 낮추는 일은 게임 설정(2.6절 체크리스트). 서버는 부팅 때 경고만 낸다 |
| `StarterPlayer` | `CharacterWalkSpeed`=16, `CharacterJumpHeight`=7.2, `CameraMode`=Classic, `AutoJumpEnabled`=true | 서버가 스폰마다 WalkSpeed를 덮어쓴다 |
| `Workspace` | `StreamingEnabled`=true(MinRadius 64, TargetRadius 1024), `Gravity`=196.2, `FallenPartsDestroyHeight`=-500 | 스트리밍 전제 설계: 노드는 `Atomic`, 상인·원점·스폰은 `Persistent`, 튜토리얼 화살표 좌표는 서버가 계산 |
| `HttpService` | `HttpEnabled`=false | 외부 전송 없음. 디버그 JSON은 `JSONEncode`만 사용 |
| 채팅 | `TextChatService`(`ChatVersion=TextChatService`) | CEO의 `RebirthChatTag` 초안과 호환 |
| 라이팅 | Sky, SunRays, Atmosphere, Bloom, DepthOfField 효과가 있음 | 모바일 부하 요인(디자인팀이 판단) |
| **DataStore 접근** | Edit 모드에서 `GetAsync` → `502: API Services rejected request with error. Error code: 0 Reason: Access forbidden.` | **이 Studio는 API 접근이 꺼져 있거나 막혀 있다.** 저장 테스트는 Mock 또는 설정 변경 후 `_Dev` 스토어로(3.5절) |
| `loadstring` | Edit 컨텍스트에서 동작(컴파일만, 실행 안 함) | 이 문서의 lua 코드 블록 31개를 전부 컴파일해 구문 오류가 없음을 확인했다. 시그니처 목록(`text` 블록)은 코드가 아니라 검사 대상이 아니다 |
| **Config 수치 검증** | 광석 24종·곡괭이 16단계·가방 14단계·포탈 비용을 `sim/balance.py` 공식(`sig2`, `round_nice`, 성장 배율)으로 Studio에서 재계산해 11.3절 표와 비교: **불일치 0건**. WalkSpeed 골든 값(12.6절)과 존 1 타수·시간(돌 2/1타, 석탄 7/4타, 구리 20/10타)도 일치 | 11.3절 표를 그대로 옮겨 쓰면 된다. `ConfigSuite`가 같은 검사를 자동화한다 |
| **Studio 연결 불안정** | 이 조사 중 `studio_id`가 두 번 바뀌었고 한 번은 `Place is not open`이었다(PlaceVersion 4 → 14) | 모든 에이전트는 호출 전에 `list_roblox_studios`로 id를 다시 확인한다. 오래된 id 재사용 금지(CLAUDE.md와 같은 규칙) |

---

## 1. 설계 원칙과 신뢰 경계

### 1.1 원칙 10개

1. **P1 서버 권위**: 클라이언트는 의도(ID, 열거형 문자열)만 보낸다. 피해량·코인·무게·시간 같은 숫자는 받지 않는다. 클라이언트가 보낸 값으로 서버 상태를 직접 바꾸는 코드는 금지다.
2. **P2 단일 진실 원본**: `profile.Data`. 플레이어 속성, leaderstats, Tool, UI는 거기서 만든 뷰다. 서버는 뷰를 읽어 판단하지 않는다.
3. **P3 한 길로만 받는다**: 모든 C2S 메시지는 `Net` 파이프라인(전역 레이트 → 개별 레이트 → 스키마 → 데이터 준비 → pcall 핸들러)을 지난다. 핸들러가 던진 오류는 그 요청만 실패시키고 서버를 멈추지 않는다.
4. **P4 트랜잭션은 무양보**: 검사와 변경이 한 번의 양보 없는 구간에서 끝난다(`task.wait`, `*Async`, `RemoteFunction` 호출 금지). 양보가 없으면 경합이 없다. 저장 요청은 `DataService.requestSave`(비동기, 양보 없음)로만 한다.
5. **P5 숫자의 두 집**: 게임플레이 숫자는 `Shared.Config`, 서버 전용 제재 정책(감점·킥·전역 상한)은 `SecurityConfig`. 코드에 숫자 리터럴을 쓰지 않는다(0, 1, 2 제외).
6. **P6 서비스 경계**: 서비스는 자기 데이터 서브트리만 쓴다(2.4절 표). 다른 서비스의 상태는 공개 API로만 만진다. 서비스 간 순환 `require`는 없다(레지스트리 주입, 2.5절).
7. **P7 실패는 닫는다**: 데이터 로드 실패는 킥, 검증 실패는 거부, 세션 종료는 상태 정리. '일단 진행'은 없다.
8. **P8 정직한 플레이어를 벌하지 않는다**: 오탐 가능성이 있는 검사는 '감점 + 되돌리기'가 먼저고, 킥은 높은 임계값에서만 켠다(D16).
9. **P9 훅은 모양만 먼저**: 후속 단계가 쓸 등록점·저장 칸·이벤트 이름을 지금 만들고 동작은 비워 둔다(no-op, 항등 함수).
10. **P10 관측 가능**: 거부·감점·경제 변동·서버 오류는 구조화 로그로 남긴다(10.2절). 로그 없는 보안 검사는 검사가 아니다.

### 1.2 신뢰 경계

```
┌─────────── 클라이언트 (신뢰 안 함) ───────────┐
│ 입력(홀드, 터치 버튼, R2) · 타깃 선택 · 연출     │
│ 보내는 것: 노드 ID, 구매 항목(열거형+단계), 오류 문자열 │
└───────────────┬──────────────────────────────┘
                │ C2S (RemoteEvent / RemoteFunction)
   ┌────────────▼────────────┐
   │ Net 파이프라인 (서버)     │  전역 레이트 → 개별 레이트 → 스키마 → 데이터 준비 → pcall
   └────────────┬────────────┘
                │
   ┌────────────▼──────────────────────────────────────────┐
   │ 서비스 (서버, 권위)                                        │
   │ Mining · Node · Bag · Economy · Sell · Shop · Tool · Move │
   │ Tutorial · Zone · Stats        (공개 API로만 서로 호출)      │
   └────────────┬──────────────────────────────────────────┘
                │ 쓰기: profile.Data (DataService가 세션·저장 담당)
   ┌────────────▼────────────┐
   │ ProfileStore (세션 잠금)   │ ──► DataStore (Live) / 메모리 (Mock)
   └─────────────────────────┘
                │ 읽기 전용 뷰로 내려보냄 (S2C)
┌───────────────▼──────────────────────────────┐
│ 플레이어 속성 · leaderstats · 노드 속성(Hp) · 스냅샷/델타 · 이벤트 │
└──────────────────────────────────────────────┘
```

### 1.3 위협 모델 (익스플로이터를 첫날부터 가정)

| # | 공격 | 방어(어디서) | 로그·감점 |
|---|---|---|---|
| T1 | 리모트 홍수(초당 수천 회) | 전역 토큰 버킷 + 리모트별 토큰 버킷(4.4절). 초과분은 즉시 버리고 핸들러를 부르지 않는다 | `RateLimited` 감점 1 |
| T2 | 잘못된 인자(NaN, ∞, 음수, 거대 문자열, 테이블, 추가 인자) | `Schema` 검사. 인자 개수가 정의보다 많아도 거부 | `BadArgs` 감점 2 |
| T3 | 먼 노드 채광(노드 ID 순회) | 서버가 HRP~노드 경계 상자 거리를 `REACH+SLACK`으로 검사. 스윙마다 재검사 | `MineFar` 감점 2 |
| T4 | 스윙 속도 우회(start/stop 스팸, 다중 세션) | 서버 루프가 스윙을 만든다. 플레이어당 세션 1개, 전역 `lastSwingAt` | 감점 없음(우회가 불가능) |
| T5 | 이동 속도 조작(WalkSpeed 변조, CFrame 이동) | 서버 소유 WalkSpeed + 1초 검사(+3초 창) + 되돌리기 | `Speed` 3 / `Teleport` 5 |
| T6 | 공중 부양·무한 낙하 회피 | `MAX_AIR_SECONDS` 초과 시 마지막 지상 위치로 되돌림 | `Air` 2 |
| T7 | 판매·구매 중복 요청, 경합 | 무양보 트랜잭션 + `TxGuard` + 구매 순서 규칙(다음 단계만 구매 가능) | `Busy`는 감점 없음 |
| T8 | 데이터 복사(두 서버 동시 접속) | ProfileStore 세션 잠금. 세션 종료 시 킥 | 로그 |
| T9 | 데이터 손실(급작스러운 종료·크래시) | 60초 자동 저장, 중요 시점 `Save`, `PlayerRemoving`에서 `EndSession`, ProfileStore 내장 `BindToClose` | 로그 |
| T10 | 클라이언트가 속성·UI 값을 조작 | 클라이언트 변경은 서버로 복제되지 않는다. 서버는 속성을 읽지 않는다(P2) | — |
| T11 | Tool 복사·드롭·삭제 | `CanBeDropped=false`, Tool은 파생물이라 없으면 서버가 다시 준다, `Workspace`에 떨어진 곡괭이 Tool은 즉시 파괴 | `ToolStray` 1 |
| T12 | 노드 ID 추측·재사용 | ID는 노드 인스턴스마다 증가(재사용 없음). 모르는 ID는 거부 | `NoNode` 0.2(정직한 경합 가능) |
| T13 | 관리자 기능 악용 | 라이브에는 디버그 모듈을 로드하지 않는다(`IsStudio` 검사). 리모트로 노출하지 않는다 | — |
| T14 | 클라이언트 오류 보고로 로그 오염 | `ReportClientError`는 문자열 200자, 0.2회/초 | 초과 시 무시 |
| T15 | 서버 → 클라이언트용 리모트에 `FireServer` | S2C 리모트에는 `OnServerEvent`를 연결하지 않는다 | — |
| T16 | `RemoteFunction`으로 서버 스레드 정지 | 서버는 `InvokeClient`를 절대 쓰지 않는다. 서버 핸들러는 유한 시간 안에 반환한다 | — |
| T17 | Config 읽기(공개) | 감수한다. 확률표도 기획안상 공개 의무가 있다. 제재 정책(감점·킥 기준)은 비공개 `SecurityConfig`에 | — |
| T18 | 튜토리얼 보상 반복 수령 | `Tutorial.Rewarded[stepId]`를 프로필에 기록(1회 지급) | 로그 |

### 1.4 경계 상황 처리표 (견고성)

| 상황 | 처리 |
|---|---|
| 채광 중 노드가 다른 플레이어에게 깨짐 | 다음 스윙에서 `NodeGone`으로 세션 종료. 클라이언트는 자동 재타깃(`AUTO_RETARGET`) |
| 두 플레이어가 같은 프레임에 같은 노드를 침 | 서버가 순차 처리. 먼저 처리된 쪽이 깨면 뒤쪽은 `NodeGone`. 마지막 타격자가 광석을 받는다 |
| 채광 중 사망·리셋·Tool 해제 | 세션 종료(`Dead`/`NotEquipped`). 가방은 프로필에 있으므로 그대로(사망 페널티 없음, `DEATH_DROPS_BAG=false`) |
| 채광 중 퇴장 | `OnPlayerLeaving`에서 세션 제거 → 프로필 `EndSession` |
| 판매 중 프로필 세션 종료(다른 서버가 가져감) | `getData`가 nil을 돌려주므로 거래 거부. `OnSessionEnd`에서 킥 |
| 서버 종료 중 스윙 | `Main`이 `shuttingDown`을 세우고 채광 루프·`Net`이 새 요청을 받지 않는다 |
| 가방 용량이 설정 변경으로 현재 적재량보다 작아짐 | 삭제하지 않는다. `BagFull`로 취급, 판매는 가능 |
| `profile.Data`에 알 수 없는 광석 ID | 검증기가 `Data.Quarantine`으로 옮기고 경고(삭제하지 않음) |
| 코인이 NaN/음수/∞ | 검증기가 0으로 보정하고 경고. 이후 모든 쓰기는 `EconomyService`만 한다 |
| 프레임 지연(서버 히치) | 스윙 따라잡기는 한 스텝에 `MAX_SWINGS_PER_STEP`회까지. 더 밀린 스윙은 버린다 |
| 리스폰 위치에 플레이어가 서 있음 | 노드 리스폰을 1초씩 미룬다(최대 `RESPAWN_MAX_DEFER`) |
| 맵에 필요한 태그/템플릿이 없음 | `BootCheck`가 표로 보고. 라이브는 해당 기능만 비활성, Studio는 오류로 크게 알림 |

---

## 2. Studio 계층, 소유 영역, 서비스 계약

### 2.1 전체 계층 (구조만. 역할은 2.3절 표)

표기: `[A#]`는 소유 영역(2.2절), `(Class)`는 인스턴스 종류. 이 트리가 곧 Phase 0 스캐폴드(13.1절)의 명세다.

```
game
├─ Workspace
│  ├─ Map (Folder)                                   [A9]
│  │  ├─ Zone1 (Folder)                               [A9]  초원 채석장
│  │  │  ├─ Static (Folder)                           [A9]  지형·소품(전부 Anchored)
│  │  │  ├─ Entrance (Folder)                         [A9]
│  │  │  │  ├─ ZoneOrigin (Part)                      tag ZoneOrigin · Zone=1
│  │  │  │  ├─ Merchant (Model)                       tag Merchant · Zone=1 · Persistent
│  │  │  │  ├─ PlayerSpawns (Folder)                  SpawnLocation × n · tag PlayerSpawn
│  │  │  │  └─ ShopStation (Model)                    tag ShopStation (선택)
│  │  │  ├─ OreSpawns (Folder)                        Part × N · tag OreSpawn · Zone · Band [· Grade]
│  │  │  └─ TutorialTargets (Folder)                  Part × n · tag TutorialTarget · Key
│  │  └─ Hub (Folder)                                 [A9]  광장, PortalStub
│  ├─ Nodes (Folder)                                  [A4]  런타임(NodeService가 생성·소유)
│  │  └─ Zone1 (Folder)                               Node_<id> (Model) …
│  └─ Terrain · Camera · Baseplate · SpawnLocation    기존. SpawnLocation은 A9가 Map으로 이관
│
├─ ReplicatedFirst
│  └─ LoadingScreen (LocalScript)                     [A8]
│
├─ ReplicatedStorage
│  ├─ Shared (Folder)
│  │  ├─ Config (ModuleScript)                        [A3]  집계 모듈
│  │  │  ├─ Game · Names · Zones · Ores · Bands · Pickaxes · Bags · Stats · Economy · Data · Analytics · Assets   [A3]
│  │  │  ├─ Mining · Nodes                            [A4]
│  │  │  ├─ Movement · BagRules                       [A5]
│  │  │  ├─ Sell · Shop                               [A6]
│  │  │  ├─ Tutorial                                  [A7]
│  │  │  └─ Ui                                        [A8]
│  │  ├─ Formulas (ModuleScript)                      [A3]
│  │  ├─ Types (ModuleScript)                         [A1]
│  │  ├─ Util (Folder)                                [A1]  Table · Math · Format · Signal · Janitor · Validate · Result
│  │  ├─ Strings (ModuleScript)                       [A1]  엔진
│  │  │  ├─ ko (ModuleScript) ─ System[A1] · Items[A3] · Ui[A8] · Tutorial[A7]
│  │  │  └─ en (ModuleScript) ─ System[A1] · Items[A3] · Ui[A8] · Tutorial[A7]
│  │  └─ Net (Folder)                                 [A1]
│  │     ├─ Remotes (ModuleScript)
│  │     ├─ Schema (ModuleScript)
│  │     └─ Defs (Folder)                             CoreDefs[A2] · MiningDefs[A4] · ShopDefs[A6] · TutorialDefs[A7]
│  ├─ Assets (Folder)                                 [A9]
│  │  ├─ OreNodes (Folder)                            <OreId> (Model)
│  │  ├─ Fx (Folder)                                  HitSpark · BreakDebris · OneHitBurst · Sounds (Folder)
│  │  └─ Ui (Folder)                                  [A8]  NodeHpBar · DamageNumber · ArrowMarker
│  └─ Remotes (Folder)                                서버가 부팅 때 생성. Edit 상태에서는 비어 있다
│
├─ ServerScriptService
│  ├─ Server (Folder)
│  │  ├─ Main (Script)                                [A1]
│  │  ├─ Core (Folder)                                [A1]  Services · Log · Net · RateLimiter · Security · TxGuard · Analytics · BootCheck (SecurityConfig는 ServerScriptService.Server.Security 폴더, 계획 2장)
│  │  ├─ Data (Folder)                                [A2]  ProfileTemplate · Migrations · DataValidator
│  │  ├─ Vendor (Folder)                              [A2]  ProfileStore (ModuleScript, 원문 그대로)
│  │  ├─ Services (Folder)
│  │  │  ├─ DataService · PlayerService · StateService                    [A2]
│  │  │  ├─ EconomyService · BagService · MovementService · StatsService  [A5]
│  │  │  ├─ NodeService · MiningService · ZoneService                     [A4]
│  │  │  ├─ SellService · ShopService · ToolService                       [A6]
│  │  │  └─ TutorialService                                               [A7]
│  │  └─ Debug (Folder)                               [A10] Studio 전용
│  │     ├─ DebugBridge (Script) · DebugApi (ModuleScript) · Suites (Folder, ModuleScript × n)
│  └─ RebirthStars (Script)                           [2단계] CEO 초안, 이번 주 미배치
│
├─ ServerStorage
│  ├─ Assets (Folder)                                 [A9]
│  │  └─ Pickaxes (Folder)                            Pickaxe_01 … Pickaxe_16 (Model, 이번 주는 01·02)
│  ├─ ArtReference (Folder)                           기존. 건드리지 않는다
│  └─ DebugBridge (BindableFunction)                  Studio에서만 DebugBridge 스크립트가 생성
│
├─ StarterPlayer
│  ├─ StarterPlayerScripts
│  │  ├─ Client (Folder)
│  │  │  ├─ Main (LocalScript)                        [A1]
│  │  │  ├─ Core (Folder)                             NetClient[A1] · ErrorReporter[A1] · Platform[A1] · ClientState[A2] · NodeRegistry[A4]
│  │  │  └─ Controllers (Folder)
│  │  │     ├─ MiningInput · TargetSelector · MiningController · MiningFeedback · NodeUi   [A4]
│  │  │     ├─ HudController                                                                [A5]
│  │  │     ├─ ShopController · PromptLocalizer                                             [A6]
│  │  │     ├─ TutorialController · ArrowController · ToastController                       [A7]
│  │  │     └─ DebugOverlay                                                                 [A10]
│  │  └─ RebirthChatTag (LocalScript)                 [2단계] CEO 초안, 이번 주 미배치
│  └─ StarterCharacterScripts                         비워 둔다
│
└─ StarterGui                                         [A8]
   ├─ Hud (ScreenGui)           ResetOnSpawn=false
   ├─ ShopUi (ScreenGui)        Enabled=false
   └─ ToastUi (ScreenGui)
```

### 2.2 소유 영역 (한 스크립트 = 한 영역)

병렬 구현자가 같은 스크립트를 동시에 고치지 않도록 모든 인스턴스를 정확히 한 영역에 배정했다. 다른 영역 파일은 읽기만 한다. 필요한 변경은 소유자에게 요청한다(`departments/dev/docs/change-requests.md`에 한 줄 추가).

| 영역 | 이름 | 권장 담당 | 소유 경로 | 읽기 전용 의존 |
|---|---|---|---|---|
| **A1** | 플랫폼 | 개발 에이전트 1 | `Shared.Types`, `Shared.Util.*`, `Shared.Strings`(엔진)·`Strings.*.System`, `Shared.Net.{Remotes,Schema}`, `Server.Main`, `Server.Core.*`, `Client.Main`, `Client.Core.{NetClient,ErrorReporter,Platform}` | — |
| **A2** | 데이터 | 개발 에이전트 1 | `Server.Vendor.ProfileStore`, `Server.Data.*`, `Services.{DataService,PlayerService,StateService}`, `Client.Core.ClientState`, `Net.Defs.CoreDefs` | A1, A3 |
| **A3** | 설정·공식 | 개발 에이전트 2 | `Shared.Config`(집계)와 자식 `Game·Names·Zones·Ores·Bands·Pickaxes·Bags·Stats·Economy·Data·Analytics·Assets`, `Shared.Formulas`, `Strings.*.Items` | 기획안 |
| **A4** | 채광 | 개발 에이전트 3 | `Services.{NodeService,MiningService,ZoneService}`, `Config.{Mining,Nodes}`, `Net.Defs.MiningDefs`, `Client.Core.NodeRegistry`, `Controllers.{MiningInput,TargetSelector,MiningController,MiningFeedback,NodeUi}`, `Workspace.Nodes` | A1~A3, A5, A6 API |
| **A5** | 경제·가방·이동 | 개발 에이전트 4 | `Services.{EconomyService,BagService,MovementService,StatsService}`, `Config.{Movement,BagRules}`, `Controllers.HudController` | A1~A3 |
| **A6** | 판매·상점·도구 | 개발 에이전트 4 | `Services.{SellService,ShopService,ToolService}`, `Config.{Sell,Shop}`, `Net.Defs.ShopDefs`, `Controllers.{ShopController,PromptLocalizer}` | A1~A3, A5 API |
| **A7** | 튜토리얼 | 개발 에이전트 5 | `Services.TutorialService`, `Config.Tutorial`, `Net.Defs.TutorialDefs`, `Strings.*.Tutorial`, `Controllers.{TutorialController,ArrowController,ToastController}` | A1~A6 API |
| **A8** | UI | 디자인팀(UI) | `StarterGui.*`, `ReplicatedFirst.LoadingScreen`, `ReplicatedStorage.Assets.Ui`, `Config.Ui`, `Strings.*.Ui` | 8.4절 UI 계약 |
| **A9** | 월드·에셋 | 디자인팀(맵·에셋) | `Workspace.Map.*`, `ReplicatedStorage.Assets.{OreNodes,Fx}`, `ServerStorage.Assets.*` | 6.1·6.2·8.3절 계약 |
| **A10** | QA·디버그 | QA 에이전트 | `Server.Debug.*`, `Controllers.DebugOverlay` | 전부(읽기) |

규칙:
1. **계약 동결**: 이 문서의 이름·시그니처·페이로드·속성·태그는 Phase 0 종료 시점에 동결한다. 바꾸려면 PM 승인 + 이 문서 수정이 먼저다.
2. **Config 자식 모듈은 소유 영역만 고친다.** 새 키를 추가하는 것은 자유, 이름 변경·삭제는 사용하는 영역에 알린 뒤에만.
3. **공유 목록 파일이 없다.** 서비스·컨트롤러·리모트 정의·문자열 모듈은 폴더 자동 발견이라 새 항목을 더해도 남의 파일을 고치지 않는다. 예외는 `Config`(집계 모듈)와 `Strings`(엔진)의 자식 목록뿐이며 이 목록은 이 문서가 고정한다.
4. **Studio 하나를 여럿이 쓴다**: `multi_edit`는 자기 경로에만, `execute_luau`로 인스턴스를 만들 때도 자기 영역 아래에만 만든다. 플레이테스트는 PM이 락을 주는 한 명만 한다(CLAUDE.md). 플레이테스트 중에는 남의 Edit 작업을 하지 않는다.
5. 매 호출 전에 `list_roblox_studios`로 `studio_id`를 다시 얻는다(0.3절 관측).

### 2.3 모듈별 역할·우선순위

우선순위: **P0** 15분 테스트에 필수 · **P1** 출시 빌드 전까지 · **P2** 있으면 좋음. 경로는 `ServerScriptService.Server` → `SSS.Server`, `ReplicatedStorage.Shared` → `RS.Shared`, `StarterPlayer.StarterPlayerScripts.Client` → `SPS.Client`로 줄여 쓴다.

**공용(`RS.Shared`)**

| 경로 | 종류 | 역할 | 영역 | P |
|---|---|---|---|---|
| `RS.Shared.Config` | ModuleScript | 자식 모듈을 읽어 deep-freeze한 단일 표로 돌려준다. 서버 `Config.validate()`(합계·연속성 검사) 제공 | A3 | P0 |
| `Config.Game` | ModuleScript | 버전, 환경(ENV), 기능 스위치, 서버 크기(8), 로그 수준, Studio 동작 스위치 | A3 | P0 |
| `Config.Names` | ModuleScript | 태그·속성·리모트·폴더 이름 상수(오타 방지) | A3 | P0 |
| `Config.Zones` | ModuleScript | 존 8개 정의(이름 키, 포탈 비용, 필요 총 Lv, 활성 여부). 이번 주는 존 1만 활성 | A3 | P0 |
| `Config.Ores` | ModuleScript | 광석 24종(존·등급·가치·HP·무게·이름 키) + 인덱스 `byId`, `byZoneGrade` | A3 | P0 |
| `Config.Bands` | ModuleScript | 입구·중층·심층의 거리와 등급 구성비 | A3 | P0 |
| `Config.Pickaxes` | ModuleScript | 곡괭이 16단계(데미지, 스윙 간격, 가격, 해금 존, 템플릿 이름) | A3 | P0 |
| `Config.Bags` | ModuleScript | 가방 14단계(용량 kg, 가격, 해금 존) | A3 | P0 |
| `Config.Stats` | ModuleScript | 근력·스피드 공식 상수(이번 주 레벨 0 고정) | A3 | P0 |
| `Config.Economy` | ModuleScript | 시작 코인, 상한, 반올림 규칙 | A3 | P0 |
| `Config.Data` | ModuleScript | 스토어 이름·환경·자동 저장 주기·로드 제한 시간·스키마 버전·환생 초기화 경로 | A3 | P0 |
| `Config.Analytics` | ModuleScript | 분석 스위치와 이벤트 이름 | A3 | P1 |
| `Config.Assets` | ModuleScript | 사운드·이미지 에셋 ID 자리(디자인이 채움) | A3 | P1 |
| `Config.Mining` | ModuleScript | 사거리, 여유, 킵얼라이브, 타깃 선택 상수 | A4 | P0 |
| `Config.Nodes` | ModuleScript | 리스폰 틱, 리스폰 보류, 스폰 배치 크기, 노드 상한 | A4 | P0 |
| `Config.Movement` | ModuleScript | WalkSpeed 공식 상수, 속도 검사 상수 | A5 | P0 |
| `Config.BagRules` | ModuleScript | 가득 참 판정, 용량 반올림, 사망 시 처리 | A5 | P0 |
| `Config.Sell` | ModuleScript | 판매 거리·쿨다운·프롬프트 설정 | A6 | P0 |
| `Config.Shop` | ModuleScript | 상점 접근 규칙, 구매 쿨다운 | A6 | P0 |
| `Config.Tutorial` | ModuleScript | 단계표(조건·보상·목표), 화살표 갱신 주기 | A7 | P0 |
| `Config.Ui` | ModuleScript | UI 크기·색 토큰·저사양 설정 | A8 | P1 |
| `RS.Shared.Formulas` | ModuleScript | 순수 함수: `walkSpeed`, `hitsToBreak`, `distanceToBox`, `sellBase`, `capacityKg`, `nextOffer` | A3 | P0 |
| `RS.Shared.Types` | ModuleScript | `export type` 모음(`Result`, `OreDef`, `PickaxeDef`, `Snapshot` 등) | A1 | P0 |
| `Util.Table` | ModuleScript | `deepCopy`, `deepFreeze`, `getPath`, `setPath`, `count` | A1 | P0 |
| `Util.Math` | ModuleScript | `clamp`, `round`, `isFinite`, `approxEq` | A1 | P0 |
| `Util.Format` | ModuleScript | 숫자 약어(K/M/B/T), kg 표기, 시간 표기 | A1 | P0 |
| `Util.Signal` | ModuleScript | 경량 시그널(`Connect`, `Fire`, `Once`, `Destroy`) | A1 | P0 |
| `Util.Janitor` | ModuleScript | 연결·인스턴스 정리 묶음(`Add`, `Cleanup`) | A1 | P0 |
| `Util.Validate` | ModuleScript | `uint`, `int`, `finite`, `str`, `enum` 단일 검사 함수(스키마·서비스 공용) | A1 | P0 |
| `Util.Result` | ModuleScript | `ok(data)`, `fail(code, data)` 생성자와 코드 상수 | A1 | P0 |
| `RS.Shared.Strings` | ModuleScript | `get(key, args?, lang?)`, `resolveLang(localeId)`, 누락 키 경고 | A1 | P0 |
| `Strings.ko` / `Strings.en` | ModuleScript | 네임스페이스 모듈을 병합해 돌려줌 | A1 | P0 |
| `Strings.<lang>.System` | ModuleScript | 오류 코드·킥·시스템 토스트 문자열 | A1 | P0 |
| `Strings.<lang>.Items` | ModuleScript | 곡괭이·가방·광석·등급 이름 | A3 | P0 |
| `Strings.<lang>.Ui` | ModuleScript | HUD·상점·프롬프트 문자열 | A8 | P0 |
| `Strings.<lang>.Tutorial` | ModuleScript | 튜토리얼 문구 | A7 | P0 |
| `Net.Remotes` | ModuleScript | `Remotes.get(name)`/`wait(name)`: 이름 → 인스턴스(서버는 생성 후, 클라는 대기) | A1 | P0 |
| `Net.Schema` | ModuleScript | 인자 검증 문법(`uint`, `enum:A,B`, `str:N` …) 구현 | A1 | P0 |
| `Net.Defs.CoreDefs` | ModuleScript | `StateRequest`, `StateDelta`, `Toast`, `Telemetry`, `ReportClientError` 정의 | A2 | P0 |
| `Net.Defs.MiningDefs` | ModuleScript | `MineStart`, `MineStop`, `MineState`, `OreGained`, `NodeHit`, `NodeBroken` 정의 | A4 | P0 |
| `Net.Defs.ShopDefs` | ModuleScript | `ShopBuy`, `Sold` 정의 | A6 | P0 |
| `Net.Defs.TutorialDefs` | ModuleScript | `TutorialState` 정의 | A7 | P0 |
| `RS.Assets.OreNodes.<OreId>` | Model | 광석 노드 템플릿(6.2절 계약) | A9 | P0 |
| `RS.Assets.Fx.*` | Folder | 타격·파괴·한 방 효과 템플릿과 효과음 | A9 | P1 |
| `RS.Assets.Ui.*` | Folder | HP 바, 데미지 숫자, 화살표 마커 | A8 | P0 |
| `RS.Remotes` | Folder | 런타임에 `Net`이 만드는 리모트 보관 폴더 | A1 | P0 |

**서버(`SSS.Server`)**

| 경로 | 종류 | 역할 | 영역 | P |
|---|---|---|---|---|
| `Main` | Script | 서버 진입점: 서비스 발견 → `Config.validate` → `BootCheck` → `Net.init` → `initAll` → `startAll`. `BindToClose`. Studio일 때만 `Debug` 로드 | A1 | P0 |
| `Core.Services` | ModuleScript | 서비스 레지스트리(`discover`, `get`, `initAll`, `startAll`, 훅 호출 순서) | A1 | P0 |
| `Core.Log` | ModuleScript | 구조화 로그(10.2절) | A1 | P0 |
| `Core.Net` | ModuleScript | 서버 리모트 파이프라인(4.3절): `init`, `onEvent`, `onInvoke`, `fire`, `fireNear`, `fireAll`, `simulate` | A1 | P0 |
| `Core.RateLimiter` | ModuleScript | 플레이어·키별 토큰 버킷 | A1 | P0 |
| `Core.Security` | ModuleScript | 감점(`strike`), 감쇠, 킥 정책, 보안 로그 | A1 | P0 |
| `Security.SecurityConfig` | ModuleScript | 서버 전용 제재 정책(전역 레이트 상한, 감점 가중치, 킥 임계·스위치) | A1 | P0 |
| `Core.TxGuard` | ModuleScript | 플레이어·키 단위 재진입 방지(`run`) | A1 | P0 |
| `Core.Analytics` | ModuleScript | AnalyticsService 이벤트 이름의 no-op 스텁(10.1절) | A1 | P1 |
| `Core.BootCheck` | ModuleScript | 맵 태그·템플릿·Config 정합성 점검과 표 출력 | A1 | P0 |
| `Data.ProfileTemplate` | ModuleScript | 프로필 템플릿과 `resetPaths`(3.3절) | A2 | P0 |
| `Data.Migrations` | ModuleScript | `SchemaVersion` 단계별 이전 함수 | A2 | P0 |
| `Data.DataValidator` | ModuleScript | 로드 직후 값 보정(NaN, 음수, 알 수 없는 ID) | A2 | P0 |
| `Vendor.ProfileStore` | ModuleScript | MadStudioRoblox/ProfileStore 원문(Apache-2.0, 수정 금지) | A2 | P0 |
| `Services.DataService` | ModuleScript | 프로필 세션 수명주기, `getData`, 저장 요청, Live/Mock 선택 | A2 | P0 |
| `Services.PlayerService` | ModuleScript | 접속·캐릭터·퇴장 수명주기 훅 호출, 충돌 그룹, 앵커 게이팅, 킥 | A2 | P0 |
| `Services.StateService` | ModuleScript | 플레이어 속성·leaderstats·스냅샷/델타 발행 | A2 | P0 |
| `Services.EconomyService` | ModuleScript | 코인 적립·차감(원자적), 누적 코인, 경제 로그 | A5 | P0 |
| `Services.BagService` | ModuleScript | 가방 내용·용량·적재량, 용량 보너스 훅 | A5 | P0 |
| `Services.MovementService` | ModuleScript | 서버 WalkSpeed, 속도 검사, 텔레포트 API | A5 | P0 |
| `Services.StatsService` | ModuleScript | 근력·스피드 레벨·데미지 배율 스텁(이번 주 0) | A5 | P0 |
| `Services.NodeService` | ModuleScript | 노드 스폰·HP·리스폰·조회 | A4 | P0 |
| `Services.MiningService` | ModuleScript | 채광 세션, 스윙 루프, 피해·드롭 계산과 수정자 훅 | A4 | P0 |
| `Services.ZoneService` | ModuleScript | 존 정보·해금 판정·원점·상인 위치·밴드 판정 | A4 | P0 |
| `Services.SellService` | ModuleScript | 상인 프롬프트, 판매 거래, 배율 파이프라인 | A6 | P0 |
| `Services.ShopService` | ModuleScript | 곡괭이·가방 구매(순서·해금·코인 검사) | A6 | P0 |
| `Services.ToolService` | ModuleScript | 곡괭이 Tool 제작·지급·장착·정리 | A6 | P0 |
| `Services.TutorialService` | ModuleScript | 단계 진행, 보상, 화살표 목표 계산, 분석 훅 | A7 | P0 |
| `Debug.DebugBridge` | Script | Studio 전용 `BindableFunction` 명령 입구 | A10 | P0 |
| `Debug.DebugApi` | ModuleScript | 디버그 명령 구현(12.5절) | A10 | P0 |
| `Debug.Suites.*` | ModuleScript | 자체 점검 묶음(12장) | A10 | P0 |

**클라이언트(`SPS.Client`)와 UI**

| 경로 | 종류 | 역할 | 영역 | P |
|---|---|---|---|---|
| `Main` | LocalScript | 클라이언트 진입점: 서버 준비(`DataReady`) 대기 → 컨트롤러 발견·`Init`·`Start`. `Backpack` 코어 GUI 끄기 | A1 | P0 |
| `Core.NetClient` | ModuleScript | `fire`, `invoke`, `on`, `waitReady`(리모트 대기, 로컬 레이트 가드) | A1 | P0 |
| `Core.ErrorReporter` | ModuleScript | `ScriptContext.Error` → `ReportClientError`(스위치로 켬) | A1 | P1 |
| `Core.Platform` | ModuleScript | 입력 종류(마우스/터치/패드) 감지, 저사양 효과 스위치 | A1 | P0 |
| `Core.ClientState` | ModuleScript | 스냅샷·델타 미러 + 속성 접근자 + 변경 시그널 | A2 | P0 |
| `Core.NodeRegistry` | ModuleScript | `OreNode` 태그 노드 추적(추가·제거 시그널, 근접 조회) | A4 | P0 |
| `Controllers.MiningInput` | ModuleScript | 홀드 소스(마우스·터치 버튼·R2)를 하나의 '채광 의도'로 합침 | A4 | P0 |
| `Controllers.TargetSelector` | ModuleScript | 타깃 노드 선택·유지(5.2절) | A4 | P0 |
| `Controllers.MiningController` | ModuleScript | `MineStart`/`MineStop`/킵얼라이브 송신, 서버 상태 반영, 스윙 애니메이션 | A4 | P0 |
| `Controllers.MiningFeedback` | ModuleScript | 타격 불꽃·소리·숫자, 파괴·한 방 연출 | A4 | P0 |
| `Controllers.NodeUi` | ModuleScript | 노드 HP 바, 타깃 강조(단일 Highlight) | A4 | P0 |
| `Controllers.HudController` | ModuleScript | `Hud` 바인딩(코인, 가방 막대, 곡괭이 이름, 채광·상점 버튼) | A5 | P0 |
| `Controllers.ShopController` | ModuleScript | `ShopUi` 바인딩, `ShopBuy` 호출, 결과 표시 | A6 | P0 |
| `Controllers.PromptLocalizer` | ModuleScript | ProximityPrompt 문구를 현재 언어로 바꿈 | A6 | P1 |
| `Controllers.TutorialController` | ModuleScript | 목표 패널·진행 막대, `TutorialState` 반영 | A7 | P0 |
| `Controllers.ArrowController` | ModuleScript | 월드 화살표·화면 가장자리 화살표(가방 가득 화살표 포함) | A7 | P0 |
| `Controllers.ToastController` | ModuleScript | `Toast` 표시 큐 | A7 | P0 |
| `Controllers.DebugOverlay` | ModuleScript | Studio 전용: 데이터 모드, 핑, 속성 덤프 | A10 | P2 |
| `StarterGui.Hud` / `ShopUi` / `ToastUi` | ScreenGui | UI 계약(8.4절 표)을 따르는 화면 | A8 | P0 |
| `ReplicatedFirst.LoadingScreen` | LocalScript | 로딩 화면 | A8 | P1 |

**월드·서버 에셋(`Workspace`, `ServerStorage`)** — `ReplicatedStorage.Assets.*`는 위 공용 표에 있다.

| 경로 | 종류 | 역할 | 영역 | P |
|---|---|---|---|---|
| `Workspace.Map` | Folder | 정적 맵 루트. 서버는 폴더 구조가 아니라 **태그·속성**만 읽는다 | A9 | P0 |
| `Map.Zone1` | Folder | 존 1 '초원 채석장' | A9 | P0 |
| `Zone1.Static` | Folder | 지형·소품(전부 `Anchored`) | A9 | P0 |
| `Zone1.Entrance` | Folder | 입구 시설 묶음 | A9 | P0 |
| `Entrance.ZoneOrigin` | Part | 밴드 거리의 기준점(태그 `ZoneOrigin`) | A9 | P0 |
| `Entrance.Merchant` | Model | 판매 상인(태그 `Merchant`, `Persistent`) | A9 | P0 |
| `Entrance.PlayerSpawns` | Folder | `SpawnLocation` 8개 이상(태그 `PlayerSpawn`) | A9 | P0 |
| `Entrance.ShopStation` | Model | 선택: 상점 근접 규칙용(태그 `ShopStation`) | A9 | P2 |
| `Zone1.OreSpawns` | Folder | 노드 스폰 Part N개(태그 `OreSpawn`, 속성 `Zone`·`Band`) | A9 | P0 |
| `Zone1.TutorialTargets` | Folder | 튜토리얼 목표 지점(태그 `TutorialTarget`, 속성 `Key`) | A9 | P0 |
| `Map.Hub` | Folder | 광장, 존 2 '준비 중' 표지(`PortalStub`) | A9 | P1 |
| `Workspace.Nodes`(+ `Zone1`) | Folder | 런타임 노드 컨테이너. `NodeService`가 만들고 소유한다(수동 편집·커밋 금지) | A4 | P0 |
| `ServerStorage.Assets` | Folder | 서버 전용 에셋 루트 | A9 | P0 |
| `ServerStorage.Assets.Pickaxes.Pickaxe_NN` | Model | 곡괭이 템플릿(8.3절 계약, 이번 주 `01`·`02`) | A9 | P0 |
| `ServerStorage.ArtReference` | Folder | 기존 아트 레퍼런스. 변경 금지 | 디자인 | — |
| `ServerStorage.DebugBridge` | BindableFunction | Studio에서만 `DebugBridge` 스크립트가 만드는 디버그 입구(12.5절) | A10 | P0 |
| `StarterPlayer.StarterCharacterScripts` | Folder | 비워 둔다(캐릭터 스크립트를 쓰지 않는다) | — | — |

### 2.4 데이터 쓰기 소유 표 (P6)

`profile.Data`의 각 서브트리는 아래 서비스만 쓴다. 다른 서비스는 해당 서비스의 공개 API를 부른다. 코드 리뷰와 `Suites.OwnershipSuite`(정적 검색)로 점검한다.

| `Data` 경로 | 쓰는 서비스 | 비고 |
|---|---|---|
| `Coins`, `LifetimeCoins` | EconomyService | 모든 코인 변동은 `add`/`spend`만 |
| `Bag.Ore` | BagService | `addOre`, `takeAll` |
| `Gear.PickaxeTier`, `Gear.BagTier` | ShopService | 구매 성공 시에만 |
| `Zones.MaxUnlocked` | ZoneService | 이번 주는 읽기만 |
| `Stats.*` | MiningService(채광 통계), SellService(판매 통계) | 서로 다른 키만 쓴다 |
| `Tutorial.*` | TutorialService | |
| `Session.*`, `Settings.*`, `Flags.*` | DataService / PlayerService | |
| `Machines`, `StatXp`, `HouseLevel`, `Pets`, `StepUp`, `Rebirth`, `Abyss`, `Season`, `Purchases`, `Codex`, `Retention` | (2단계) 해당 서비스 | 이번 주에는 아무도 쓰지 않는다 |

### 2.5 서비스 수명주기와 공개 API 계약

#### 2.5.1 모듈 틀과 훅

모든 서비스는 아래 틀을 따른다. 필요 없는 훅은 생략한다.

```lua
--!strict
-- SSS.Server.Services.ExampleService  [영역 A?]  (파일 머리말에 영역·의존·공개 API를 적는다)
local ExampleService = {}
ExampleService.Name = "ExampleService"
ExampleService.Order = 40 -- 낮을수록 먼저 Init/Start/OnPlayerReady, 늦게 OnPlayerLeaving

local S: any -- 서비스 레지스트리. 최상위에서 다른 서비스를 require하지 않는다(순환 방지)

function ExampleService.Init(registry: any)
	S = registry -- 저장만 한다. 다른 서비스를 호출하지 않는다
end

function ExampleService.Start()
	-- 모든 Init이 끝난 뒤. 다른 서비스 호출·시그널 연결 가능
end

function ExampleService.OnPlayerReady(player: Player, data: any) end        -- 프로필 로드 직후 1회
function ExampleService.OnCharacterReady(player: Player, character: Model, humanoid: Humanoid) end
function ExampleService.OnCharacterRemoving(player: Player, character: Model) end
function ExampleService.OnPlayerLeaving(player: Player) end                 -- 프로필 해제 직전
function ExampleService.OnShutdown() end                                    -- BindToClose

return ExampleService
```

- 훅 호출 순서: `OnPlayerReady`·`OnCharacterReady`는 `Order` 오름차순, `OnCharacterRemoving`·`OnPlayerLeaving`·`OnShutdown`은 내림차순. 호출은 훅마다 `pcall`로 격리하고, 실패하면 `Log.error` 후 다음 서비스로 넘어간다.
- 플레이어별 런타임 상태는 모듈 안의 `local states: {[Player]: State} = setmetatable({}, {__mode = "k"})`에 두고 `OnPlayerLeaving`에서 지운다(약한 키는 정리 누락 시의 방어선).
- 호출 순서(`Order`): DataService 10 · StateService 20 · EconomyService 30 · StatsService 35 · BagService 40 · ZoneService 45 · MovementService 50 · ToolService 60 · NodeService 65 · MiningService 70 · SellService 75 · ShopService 80 · TutorialService 90. PlayerService는 훅을 호출하는 쪽이라 `Order` 값이 의미 없다(5로 둔다).
- 서비스 간 호출은 `S.EconomyService.add(...)`처럼 레지스트리로만 한다. 호출 대상의 존재 여부는 `Services.initAll` 시점에 `Services.get`이 검증한다.

#### 2.5.2 공통 타입 (`RS.Shared.Types`, 요약)

```lua
--!strict
export type ZoneId = number
export type GradeId = number                    -- 1 일반, 2 고급, 3 희귀
export type BandId = "Entrance" | "Mid" | "Deep"
export type OreId = string                      -- "Stone", "Coal", "Copper" …
export type Category = "Pickaxe" | "Bag"

export type ResultCode =
	"Ok" | "BadArgs" | "RateLimited" | "NotLoaded" | "Busy" | "NotAlive"
	| "NoNode" | "TooFar" | "BagFull" | "NotEquipped" | "ZoneLocked"
	| "NotEnoughCoins" | "WrongOrder" | "MaxTier" | "Disabled" | "NothingToSell" | "ServerError"

export type Result = { ok: boolean, code: ResultCode, data: { [string]: any }? }

export type OreDef = { Id: OreId, Zone: ZoneId, Grade: GradeId, Value: number, Hp: number, WeightKg: number, NameKey: string }
export type PickaxeDef = { Tier: number, NameKey: string, Damage: number, SwingInterval: number, Price: number, UnlockZone: ZoneId, Template: string }
export type BagDef = { Tier: number, NameKey: string, CapacityKg: number, Price: number, UnlockZone: ZoneId }
export type BandDef = { Id: BandId, Distance: number, Shares: { number } }   -- Shares[grade], 합 1
export type DamageSource = { Kind: "Player" | "Camp", Player: Player?, OwnerUserId: number? }
```

#### 2.5.3 서비스 공개 API (계약)

아래 시그니처는 동결 대상이다. 구현은 자유지만 이름·인자·반환은 그대로 지킨다. `Result`를 반환하는 함수는 `Result.ok(data)`/`Result.fail(code, data)`를 쓴다.

```text
-- ===== A2 DataService =====
type ProfileData = ProfileTemplate.Data
DataService.getData(player: Player): ProfileData?            -- nil: 로드 전·해제됨·세션 종료. 모든 서비스는 먼저 이것으로 확인
DataService.isReady(player: Player): boolean
DataService.waitForReady(player: Player, timeoutSec: number): ProfileData?   -- 양보함
DataService.requestSave(player: Player, reason: string): ()  -- 비동기, 플레이어당 SAVE_MIN_INTERVAL 초에 1회로 합침, 양보 없음
DataService.getMode(): "Live" | "Mock"
-- PlayerService
type Parts = { character: Model, humanoid: Humanoid, root: BasePart }
PlayerService.isAlive(player: Player): boolean                           -- Parts가 있고 Health > 0
PlayerService.getParts(player: Player): Parts?                           -- 없으면 nil
PlayerService.kick(player: Player, messageKey: string): ()               -- 문자열 키를 플레이어 언어로 번역해 Kick
-- StateService
StateService.setAttr(player: Player, name: string, value: any): ()       -- name은 Config.Names.Attr.* 만
StateService.pushDelta(player: Player, delta: { [string]: any }): ()     -- 같은 프레임 안에서 묶고 rev 증가
StateService.buildSnapshot(player: Player): Types.Snapshot
StateService.refreshLeaderstats(player: Player): ()

-- ===== A5 EconomyService =====
EconomyService.getCoins(player: Player): number
EconomyService.canAfford(player: Player, amount: number): boolean
EconomyService.add(player: Player, amount: number, source: string, meta: { [string]: any }?): Result    -- data.balance
EconomyService.spend(player: Player, amount: number, sink: string, meta: { [string]: any }?): Result      -- 잔액 부족: NotEnoughCoins

-- ===== A5 BagService =====
BagService.getCapacityKg(player: Player): number
BagService.getLoadKg(player: Player): number
BagService.getFreeKg(player: Player): number
BagService.canFit(player: Player, weightKg: number): boolean
BagService.isFull(player: Player, zone: ZoneId): boolean                  -- 남은 용량 < 그 존의 가장 가벼운 광석
BagService.addOre(player: Player, oreId: OreId, count: number): boolean   -- 전부 들어가면 true, 아니면 아무것도 바꾸지 않고 false
BagService.takeAll(player: Player): { [OreId]: number }                   -- 비우고 내용 반환(원자적)
BagService.peek(player: Player): { [OreId]: number }                      -- 복사본
BagService.registerCapacityBonus(name: string, fn: (player: Player) -> number): ()   -- 가산 비율(0.5 = +50%)
BagService.refresh(player: Player): ()                                    -- 티어·보너스 변경 시 속성·WalkSpeed 재계산

-- ===== A5 MovementService / StatsService =====
MovementService.refresh(player: Player): ()
MovementService.getWalkSpeed(player: Player): number
MovementService.teleport(player: Player, target: CFrame): ()   -- 서버의 유일한 합법 텔레포트(검사 유예 포함)
MovementService.grantGrace(player: Player, seconds: number): ()
StatsService.getStrLevel(player: Player): number               -- 이번 주 0
StatsService.getSpdLevel(player: Player): number               -- 이번 주 0
StatsService.getDamageMultiplier(player: Player): number       -- 1 + STR_DAMAGE_PER_LEVEL × STR

-- ===== A4 ZoneService / NodeService / MiningService =====
ZoneService.isEnabled(zone: ZoneId): boolean
ZoneService.isUnlocked(player: Player, zone: ZoneId): boolean
ZoneService.getOrigin(zone: ZoneId): Vector3?
ZoneService.getMerchantPosition(zone: ZoneId): Vector3?
ZoneService.getBand(zone: ZoneId, position: Vector3): BandId?   -- 분석·튜토리얼용(원점 거리로 판정)

type NodeRecord = {
	id: number, slot: number, zone: ZoneId, band: BandId, grade: GradeId, oreId: OreId,
	hp: number, maxHp: number, alive: boolean, cframe: CFrame, halfSize: Vector3,
	instance: Model?, respawnAt: number?, contributions: { [number]: number },   -- userId → 누적 피해
}
type DamageResult = { applied: number, hpBefore: number, hpAfter: number, broke: boolean, oneHit: boolean }
NodeService.getNode(nodeId: number): NodeRecord?
NodeService.distanceTo(node: NodeRecord, position: Vector3): number      -- 경계 상자까지의 최단 거리
NodeService.damageNode(nodeId: number, amount: number, source: DamageSource): DamageResult?  -- 죽었거나 없으면 nil
NodeService.findNearest(position: Vector3, filter: { zone: ZoneId?, band: BandId?, oreId: OreId?, aliveOnly: boolean? }): NodeRecord?
NodeService.onBroken: Signal<(node: NodeRecord, source: DamageSource, oneHit: boolean)>
NodeService.debugRespawnAll(): ()                                         -- Studio 전용

type MineSession = { player: Player, nodeId: number, startedAt: number, lastKeepAlive: number, nextSwingAt: number, swings: number }
MiningService.startMining(player: Player, nodeId: number): Result         -- Net 핸들러가 부른다
MiningService.stopMining(player: Player, reason: string?): ()
MiningService.getSession(player: Player): MineSession?
MiningService.computeDamage(player: Player): number                       -- 곡괭이 피해 × 등록된 수정자들
MiningService.computeDrops(player: Player, node: NodeRecord): { [OreId]: number }   -- 이번 주 { [node.oreId] = 1 }
MiningService.registerDamageModifier(name: string, fn: (player: Player, damage: number) -> number): ()
MiningService.registerDropModifier(name: string, fn: (player: Player, node: NodeRecord, drops: { [OreId]: number }) -> { [OreId]: number }): ()

-- ===== A6 SellService / ShopService / ToolService =====
SellService.sell(player: Player, merchant: Instance): Result              -- data: { total, multiplier, lines }
SellService.registerMultiplier(name: string, order: number, fn: (player: Player, ctx: SellContext) -> number): ()
SellService.preview(player: Player): { base: number, multiplier: number, total: number }
ShopService.buy(player: Player, category: Category, tier: number): Result -- data: { tier, coins }
ShopService.getNextOffer(player: Player, category: Category): { tier: number, price: number, locked: boolean, reason: string? }?
ToolService.rebuildPickaxe(player: Player): Tool?                         -- 현재 단계로 새로 만들어 Backpack에
ToolService.getPickaxeTool(player: Player): Tool?
ToolService.isPickaxeEquipped(player: Player): boolean
ToolService.ensurePickaxeEquipped(player: Player): boolean                -- 없으면 만들고 장착, 실패 시 false

-- ===== A7 TutorialService =====
TutorialService.notify(player: Player, event: string, payload: { [string]: any }?): ()   -- 다른 서비스가 사건을 알림
TutorialService.getState(player: Player): { stepIndex: number, stepId: string, progress: number, goal: number, completed: boolean }
```

(`SellContext`는 `{ zone: ZoneId, merchant: Instance, baseTotal: number }`.)

### 2.6 Studio·플레이스 설정 체크리스트 (CEO·PM 작업, 코드가 대신하지 못함)

| 항목 | 현재 | 목표 | 이유 |
|---|---|---|---|
| 게임 설정 > 플레이어 > 최대 인원 | 60 | **8** | 기획안 서버당 8명. 서버는 부팅 때 불일치를 경고만 한다 |
| 게임 설정 > 보안 > Studio에서 API 서비스 접근 허용 | 꺼짐(추정) | 저장 테스트 때만 켬 | 3.5절 `_Dev` 스토어 테스트 |
| 아바타 유형 | 확인 필요 | R15 권장 | 도구 슬래시 애니메이션·용접 곡괭이 호환 |
| `Workspace.StreamingEnabled` | 켜짐(Min 64, Target 1024) | 유지, Target 512 권장 | 모바일 메모리. 존 8개로 늘어날 때 효과가 크다 |
| 게시 | 사용자가 Studio에서 저장·게시해야 남는다 | 15분 테스트 전 게시 + 비공개 접근 권한 | 테스터는 게시본을 한다 |
| `Players.RespawnTime` | 3 | 유지 | 사망 페널티 없음 |

### 2.7 레포 미러 규칙 (`departments/dev/src/`)

- Studio 경로와 같은 폴더 구조로 미러한다. 확장자: Script `.server.luau`, LocalScript `.client.luau`, ModuleScript `.luau`(README 규칙).
- **자식이 있는 ModuleScript**(`Config`, `Strings`, `Strings.ko` …)는 Rojo 관례대로 `이름/init.luau` + 자식 파일로 미러한다. 나중에 Rojo를 도입해도 구조가 그대로 맞는다.
- `Vendor.ProfileStore`는 `departments/dev/vendor/ProfileStore/{ProfileStore.luau, LICENSE}`에 원본을 두고, Studio 복사본 머리말에 출처 URL·고정 버전(3.1절)·Apache-2.0 표기를 남긴다. 미러 폴더 `src/…/Vendor`에는 중복 저장하지 않는다.
- CEO 초안 `scripts/RebirthStars.server.lua`, `scripts/RebirthChatTag.client.lua`는 2단계에서 위 계층의 표시 위치(`SSS.RebirthStars`, `SPS.RebirthChatTag`)로 옮긴다. 두 초안은 플레이어 속성 `Rebirths`를 읽으므로, StateService가 이번 주부터 `Rebirths`(=`data.Rebirth.Stars`, 현재 0)를 발행해 둔다.

---

## 3. 데이터

### 3.1 ProfileStore 도입 (공급망·라이선스 포함)

| 항목 | 값 |
|---|---|
| 사용 라이브러리 | **MadStudioRoblox/ProfileStore** (Apache-2.0). 기획안 링크(ISFOR1/ProfileStore)는 포크라 쓰지 않는다 |
| 고정 버전 | 2026-11-09 시점 `main`의 `ProfileStore.luau` — git blob SHA `5b196af86a1eafa2ad5e94ef9398c483e87704ed`, 64,654 bytes. `LICENSE` — blob SHA `261eeb9e9f8b2b4b0d119366dda99c6fd7d35c64`, 11,357 bytes |
| 설치 위치 | Studio `SSS.Server.Vendor.ProfileStore`(ModuleScript). 레포 `departments/dev/vendor/ProfileStore/{ProfileStore.luau, LICENSE, README.md(출처·SHA·설치 일자)}` |
| 수정 | **금지.** Studio 복사본은 원문과 바이트 동일해야 한다. 설정은 코드 수정이 아니라 `ProfileStore.SetConstant`로만 한다 |

설치 절차(A2 담당):
1. 원문을 `gh api`/raw로 **바이트 그대로** 받는다(줄바꿈 변환 금지). `git hash-object ProfileStore.luau`가 위 SHA와 같은지 확인한다. 다르면 설치하지 않고 PM에게 보고한다.
2. 공급망 점검: 원문에서 `require(` 뒤 숫자(에셋 ID), `loadstring`, `getfenv`, `setfenv`, `getmetatable(game`, 그리고 `HttpService`의 **네트워크 호출**(`RequestAsync`/`GetAsync`/`PostAsync`)을 검색한다. 하나라도 있으면 설치하지 않고 PM에게 보고한다(`GenerateGUID`·`JSONEncode` 같은 로컬 함수는 무방). 점검은 설치자가 원문을 직접 읽고 한다. 이 문서의 작성자는 원문을 요약 도구로만 확인했다.
3. Studio에는 `multi_edit` 또는 `Instance.new("ModuleScript").Source`로 넣는다. 원문에 `]]`가 있을 수 있으니 `[==[ … ]==]` 긴 문자열로 감싼다.
4. `LICENSE`와 출처를 레포 `vendor/ProfileStore`에 남긴다(Apache-2.0은 사본 동봉을 요구한다).

사용하는 API(공식 문서 확인분): `ProfileStore.New(storeName, template)`, `store.Mock`, `store:StartSessionAsync(key, { Cancel = fn })`, `store:RemoveAsync(key)`, `store:GetAsync(key)`(읽기 전용), `profile.Data`, `profile:Reconcile()`, `profile:AddUserId(id)`, `profile:Save()`, `profile:EndSession()`, `profile:IsActive()`, `profile.OnSessionEnd`, `profile.OnLastSave`, `ProfileStore.IsClosing`, `ProfileStore.IsCriticalState`, `ProfileStore.DataStoreState`, `ProfileStore.OnError`, `ProfileStore.OnCriticalToggle`, `ProfileStore.SetConstant(name, value)`.

ProfileStore 상수(소스 기본값 → 우리 값):

| 상수 | 기본 | 우리 | 이유 |
|---|---|---|---|
| `AUTO_SAVE_PERIOD` | 300초 | **60초** | 서버 크래시 시 손실을 1분 이내로. 8명 × 1회/분 = 분당 8회로 DataStore 예산(60 + 인원×10)에 한참 못 미친다 |
| `START_SESSION_TIMEOUT` | 120초 | (기본 유지) | `Cancel`을 넘기면 이 기본 제한 시간이 꺼진다. 대신 우리 `LOAD_TIMEOUT_SECONDS`(45초)를 `Cancel` 안에서 건다 |
| 나머지 | — | 기본 | `SESSION_STEAL` 40, `ASSUME_DEAD` 630 등은 건드리지 않는다 |

### 3.2 스토어 이름·키·환경

```lua
-- Config.Data (A3) 발췌
return {
	STORE_BASE = "SMT_Profiles",
	ENV = "Test", -- 15분 테스트 빌드 "Test", 공개 출시 직전에 "Prod"로 바꾼다 (바꾸면 빈 DB = 의도된 초기화)
	KEY_PREFIX = "Player_",
}
```

| 실행 환경 | 스토어 이름 | 비고 |
|---|---|---|
| Studio | `SMT_Profiles_Dev` | 항상 Dev. 실서비스·테스트 데이터를 건드리지 않는다 |
| 게시본, `ENV="Test"` | `SMT_Profiles_Test` | 15분 테스트 데이터. 끝나면 버리고 `Prod`로 시작한다 |
| 게시본, `ENV="Prod"` | `SMT_Profiles_Prod` | 출시 후 **절대 바꾸지 않는다** |

- 키: `Player_<UserId>`(예: `Player_<uid>`). 플레이어당 프로필 1개(기획안).
- **파괴적 변경 금지 목록**: 스토어 이름의 `STORE_BASE`, `KEY_PREFIX`, 프로필 최상위 필드 이름. 바꾸려면 마이그레이션과 PM 승인.
- GDPR 삭제 요청 대비로 `profile:AddUserId(player.UserId)`를 항상 부른다.

### 3.3 프로필 템플릿 (기획안 '기술 구조 > 저장' 전부 포함)

후속 단계의 필드를 **이번 주에 미리 만든다**. 새 필드는 `profile:Reconcile()`이 채워 주므로 데이터 이전이 필요 없다. 이름 변경·구조 변경만 마이그레이션이다.

```lua
--!strict
-- SSS.Server.Data.ProfileTemplate  [A2]
-- 규칙: number · string · boolean · 배열 · 문자열 키 딕셔너리만 쓴다.
--       Vector3 · CFrame · Instance · NaN · ∞ 금지. 정수 키 희소 배열 금지(DataStore가 거부한다).
local Config = require(game:GetService("ReplicatedStorage").Shared.Config)

local Template = {
	SchemaVersion = 1,

	-- [재화] 코인
	Coins = Config.Economy.START_COINS,
	LifetimeCoins = 0, -- 누적 획득('누적 채굴 코인' 순위표)

	-- [장비] 단계는 1부터. '곡괭이·가방 단계'
	Gear = {
		PickaxeTier = 1, -- 낡은 곡괭이
		BagTier = 1, -- 작은 주머니
		PickaxeSkinId = "", -- (2단계) 가챠 곡괭이 외형. 빈 문자열 = 없음
		PickaxeEnhance = 0, -- (2단계) 심연 곡괭이 강화 +N
		SkinEnhance = {}, -- (2단계) { [skinId] = 중복 강화 횟수(최대 5) }
	},

	-- [성장] (2단계) 집·기구 레벨, 스탯 XP
	HouseLevel = 1,
	Machines = { StrLevel = 1, SpdLevel = 1 },
	StatXp = { Str = 0, Spd = 0 },

	-- [진행] 해금 존(순차 해금이라 최고 존 하나로 충분)
	Zones = { MaxUnlocked = 1 },

	-- [가방] 광석 ID → 개수(정수). 무게·가치는 Config에서 계산한다(저장하지 않는다)
	Bag = { Ore = {} },

	-- [펫] (2단계) 목록. Owned 원소: { Uid, Rarity(1~7), OriginZone, Premium }
	Pets = { Owned = {}, EquippedUids = {}, CampUids = {}, NextUid = 1, Hatched = 0, CartCoins = 0, CartUpdatedAt = 0 },

	-- [가챠] (2단계) 스텝업 단계·천장 카운트(신화 이상 천장 50회, 단계와 무관하게 누적)
	StepUp = {
		PetEgg = { Step = 1, MythicPity = 0, Cycles = 0 },
		PickCrate = { Step = 1, MythicPity = 0, Cycles = 0 },
	},

	-- [환생] (2단계) ★·환생 토큰 트리
	Rebirth = {
		Stars = 0,
		Tokens = 0,
		Tree = { Haggle = 0, BigPouch = 0, HeadStart = 0, SteadyTraining = 0, CampExpansion = 0, LuckyEgg = 0 },
	},

	-- [심연] (2단계) 최고 층
	Abyss = { BestFloor = 0, Crystals = 0, WeekId = 0, WeekBestFloor = 0 },

	-- [시즌] (2단계) 진행도
	Season = { SeasonId = 0, Xp = 0, PremiumOwned = false, ClaimedFree = {}, ClaimedPremium = {} },

	-- [결제] (2단계) 처리한 영수증 ID, 영구 상품 상태, 시한 부스트
	Purchases = { MachineSpeedTier = 0, ProcessedReceipts = {}, CoinBoostUntil = 0, TrainTurboUntil = 0 },

	-- [외형] (2~3단계) 환생해도 유지되는 외형 해금
	Cosmetics = { HouseSkins = {}, Titles = {}, Auras = {}, PetSkins = {} },

	-- [도감·리텐션] (2~3단계). 도감 진행은 Stats.OreCounts에서 계산한다
	Codex = { ClaimedZones = {}, TitleClaimed = false },
	Retention = {
		Attendance = { Streak = 0, LastClaimDay = 0 },
		Playtime = { DayStamp = 0, TodaySeconds = 0, Claimed = {} },
		Quests = { DayStamp = 0, Daily = {}, WeekStamp = 0, Weekly = {} },
		RedeemedCodes = {},
		GroupRewardClaimed = false,
		LikeRewardClaimed = false,
	},

	-- [튜토리얼] 이번 주
	Tutorial = { StepIndex = 1, Completed = false, Rewarded = {} },

	-- [통계] 이번 주: 튜토리얼 조건·도감·분석
	Stats = { TotalOres = 0, OreCounts = {}, SalesCount = 0, OneHits = 0, Deaths = 0, Swings = 0 },

	-- [설정]
	Settings = { LowFx = false, Language = "auto" },

	-- [세션] 마지막 접속 시각(오프라인 수레 계산에 쓴다)
	Session = { FirstLogin = 0, LastLogin = 0, PlaySeconds = 0, LoginCount = 0 },

	-- [표식] 1회성 지급·마이그레이션 완료 표시
	Flags = {},

	-- 검증기가 알 수 없는 값을 보관하는 곳(삭제하지 않는다)
	Quarantine = {},
}

local ProfileTemplate = {}

function ProfileTemplate.get(): any
	return Template -- ProfileStore.New가 깊은 복사본을 쓴다
end

-- 환생 등에서 쓰는 경로 초기화. paths는 Config.Data.REBIRTH_RESET_PATHS 형식("Gear.PickaxeTier")
function ProfileTemplate.resetPaths(data: any, paths: { string })
	for _, path in paths do
		local fresh: any = Template
		local target: any = data
		local keys = string.split(path, ".")
		for i = 1, #keys - 1 do
			fresh = fresh[keys[i]]
			target = target[keys[i]]
		end
		local last = keys[#keys]
		local value = fresh[last]
		target[last] = if type(value) == "table" then table.clone(value) else value -- 얕은 복사로 충분한 경로만 쓴다(깊으면 Util.Table.deepCopy)
	end
end

return ProfileTemplate
```

- `Config.Data.REBIRTH_RESET_PATHS`(2단계 사용): `{"Coins","Bag","Gear.PickaxeTier","Gear.BagTier","Zones","HouseLevel","Machines","StatXp"}`. 기획안의 '초기화/유지' 목록에서 가져왔다. 펫·가챠 곡괭이·로벅스 상품 효과·환생 트리·도감(`Stats.OreCounts`)·심연 최고 층·집 외형은 목록에 없으므로 유지된다.
- 동적 맵의 타입은 `export type Data`에 명시한다(`Bag: { Ore: { [string]: number } }` 등). `typeof(Template)`는 빈 테이블을 `{}`로 추론해 쓰기가 막히므로 쓰지 않는다.
- 문자열 키만 쓴다: 광석 ID, 영수증 ID, 퀘스트 ID는 모두 문자열이다. 배열은 연속이어야 한다.

**마이그레이션** (`Data.Migrations`)

```lua
--!strict
local Migrations = {}

-- Steps[v]: v → v+1. 순수 함수(입력을 바꾸지 않고 새 테이블을 돌려준다). 이번 주는 비어 있다.
Migrations.Steps = {} :: { [number]: (data: any) -> any }

-- 실패하면 (false, 오류 문자열). 호출자는 원본 profile.Data를 바꾸지 않은 채로 세션을 끝내고 킥한다.
function Migrations.run(data: any, target: number): (boolean, any)
	local working = table.clone(data) -- 최상위만 복사. 각 Step이 필요한 하위 테이블을 복사해 쓴다
	local version: number = working.SchemaVersion or 1
	while version < target do
		local step = Migrations.Steps[version]
		if not step then
			return false, string.format("마이그레이션 단계 없음: v%d -> v%d", version, version + 1)
		end
		local ok, result = pcall(step, working)
		if not ok then
			return false, tostring(result)
		end
		working = result
		version += 1
		working.SchemaVersion = version
	end
	return true, working
end

return Migrations
```

원칙: **마이그레이션이 실패하면 저장하지 않는다.** `profile.Data`는 성공했을 때만 `profile.Data = migrated`로 교체하므로, 실패한 채 `EndSession()`을 불러도 원본 그대로 저장된다.

**검증기** (`Data.DataValidator.sanitize(data): { string }`): 로드 직후(Reconcile·마이그레이션 뒤) 한 번 돌고 보정 내용을 문자열 목록으로 돌려준다. 보정은 `Log.warn`으로 남긴다.

| 검사 | 보정 |
|---|---|
| `Coins`, `LifetimeCoins`가 유한수·0 이상·`MAX_COINS` 이하 | 위반 시 0 / 상한으로 |
| `Gear.PickaxeTier`·`BagTier`가 정수이고 `1..#Config.Pickaxes/Bags` | 범위로 자름 |
| `Zones.MaxUnlocked`가 정수이고 `1..#Config.Zones` | 범위로 자름 |
| `Bag.Ore`의 키가 `Config.Ores.byId`에 있고 값이 `0..MAX_ORE_COUNT` 정수 | 알 수 없는 키는 `Quarantine.Bag[키]`로 옮김(삭제 금지), 값은 자름 |
| `Tutorial.StepIndex`가 `1..#단계표+1` | 자름 |
| `Session.*`가 유한수 | 0으로 |

### 3.4 세션 수명주기 (로드·자동 저장·해제·종료)

```
PlayerAdded(player)
 1. PlayerService   속성 DataReady=false. 캐릭터가 생기면 HumanoidRootPart.Anchored = true(게이팅)
 2. DataService.load(player)
      key = KEY_PREFIX .. UserId ; t0 = os.clock()
      profile = store:StartSessionAsync(key, { Cancel = function() return player.Parent ~= Players or os.clock() - t0 > LOAD_TIMEOUT_SECONDS end })
      nil  → 킥(kick.data_load_failed). 빈 프로필로 진행하지 않는다(P7)
      profile:AddUserId(UserId) ; profile:Reconcile()
      ok, migrated = Migrations.run(profile.Data, SCHEMA_VERSION) ; 실패 → EndSession + 킥(kick.data_migration_failed)
      profile.Data = migrated ; DataValidator.sanitize(profile.Data)
      profile.OnSessionEnd:Connect(→ 킥(kick.session_ended) ; 서비스 상태 정리)
      플레이어가 이미 나갔으면 profile:EndSession() 하고 종료
      profiles[player] = profile ; Session.LastLogin/FirstLogin/LoginCount 갱신
 3. PlayerService   훅 OnPlayerReady(player, data) — Order 오름차순. StateService가 속성·leaderstats 발행
                    DataReady=true → 앵커 해제 → 훅 OnCharacterReady(...)
 4. (플레이 중)      profile.Data가 상태. ProfileStore가 60초마다 자동 저장. 중요 시점에 requestSave
PlayerRemoving(player)
 1. PlayerService   훅 OnPlayerLeaving — Order 내림차순(채광 세션·Tool 정리)
 2. DataService.release(player)   profile:EndSession() — 최종 저장 후 세션 잠금 해제. profiles[player] = nil
BindToClose (Main)
 1. shuttingDown = true ; 훅 OnShutdown(내림차순) ; Net·MiningService가 새 요청을 받지 않는다
 2. ProfileStore 내장 BindToClose가 활성 프로필을 사유 "Shutdown"으로 저장·해제한다 → 우리는 EndSession을 중복 호출하지 않는다
 3. Main의 핸들러는 DataService.pendingCount() == 0 이 되거나 SHUTDOWN_WAIT_SECONDS(25초)가 될 때까지 기다리고 반환한다
```

로드 코드 발췌(구문 점검 완료, 요지):

```lua
--!strict
-- DataService.load — 핵심 부분만
local function load(player: Player): boolean
	local key = Config.Data.KEY_PREFIX .. tostring(player.UserId)
	local startedAt = os.clock()
	local profile = activeStore:StartSessionAsync(key, {
		Cancel = function()
			return player.Parent ~= Players or os.clock() - startedAt > Config.Data.LOAD_TIMEOUT_SECONDS
		end,
	})
	if profile == nil then
		PlayerService.kick(player, "kick.data_load_failed")
		return false
	end
	profile:AddUserId(player.UserId)
	profile:Reconcile()
	local ok, migrated = Migrations.run(profile.Data, Config.Data.SCHEMA_VERSION)
	if not ok then
		Log.error("Data", "마이그레이션 실패", { userId = player.UserId, err = migrated })
		profile:EndSession() -- profile.Data를 바꾸지 않았으므로 원본이 그대로 저장된다
		PlayerService.kick(player, "kick.data_migration_failed")
		return false
	end
	profile.Data = migrated
	for _, issue in DataValidator.sanitize(profile.Data) do
		Log.warn("Data", "값 보정", { userId = player.UserId, issue = issue })
	end
	profile.OnSessionEnd:Connect(function()
		profiles[player] = nil
		PlayerService.kick(player, "kick.session_ended")
	end)
	if player.Parent ~= Players then
		profile:EndSession()
		return false
	end
	profiles[player] = profile
	return true
end
```

- `getData(player)`는 `profile:IsActive()`가 참일 때만 `profile.Data`를 돌려준다. 세션이 끝난 프로필의 데이터는 저장되지 않으므로 서비스가 쓰지 못하게 막는 것이다(P7).
- `requestSave(player, reason)`: 플레이어당 `SAVE_MIN_INTERVAL_SECONDS`(15초)에 한 번으로 합친다. 실제 `profile:Save()`는 양보하므로 `task.spawn`에서 부른다. `ProfileStore.IsClosing`이면 아무것도 하지 않는다. 부르는 시점: 상점 구매 성공, 튜토리얼 완료, 환생·결제(2단계). 판매는 부르지 않는다(자동 저장이 60초 이내에 따라온다).
- **치명 상태**: `ProfileStore.OnCriticalToggle(true)`이면 `ReplicatedStorage` 속성 `DataCritical=true`를 켜고 모든 클라이언트에 토스트(`toast.data_critical`)를 보낸다. 이번 주에는 거래를 막지 않는다(코인 거래만 있음). 2단계에서 결제 영수증 처리는 이 상태에서 `NotProcessedYet`를 돌려준다.
- `ProfileStore.OnError`는 `Log.warn("Data", …)`로 남긴다.

### 3.5 Studio에 API 접근이 없을 때: Mock 모드

**관측**: 이 Studio(2026-11-09)에서 Edit 컨텍스트의 `DataStore:GetAsync`는 `502: API Services rejected request with error. Error code: 0 Reason: Access forbidden.`를 돌려줬다.

**함정**: ProfileStore는 Studio에서 테스트 키(`____PS`)에 써 보고 오류 문자열에 `ConnectFail`, `403`, `must publish`가 있을 때만 `NoInternet`/`NoAccess`로 판단하며 나머지 오류는 `Access`로 본다. 이번 같은 `502 ... Access forbidden`은 그 어디에도 안 걸려 **'저장 가능'으로 오판할 수 있다.** 그러면 모든 `StartSessionAsync`가 실패하고 로딩이 길어진다. 그래서 감지를 ProfileStore에 맡기지 않는다.

**결정(D6)**: Studio에서는 **기본으로 Mock**이다.

```lua
-- DataService.Init 발췌
local isStudio = RunService:IsStudio()
local env = if isStudio then "Dev" else Config.Data.ENV
local store = ProfileStore.New(Config.Data.STORE_BASE .. "_" .. env, ProfileTemplate.get())

local mode: "Live" | "Mock" = "Live"
local reason = ""
if isStudio then
	if not Config.Game.STUDIO_USE_LIVE_STORE then
		mode, reason = "Mock", "Studio 기본값 (Config.Game.STUDIO_USE_LIVE_STORE=false)"
	else
		-- 명시적으로 켠 경우에만 실제 접근을 시험한다. 읽기 전용 프로브. 어떤 오류든 Mock으로 떨어진다
		local ok, err = pcall(function()
			game:GetService("DataStoreService"):GetDataStore(Config.Data.PROBE_STORE):GetAsync("probe")
		end)
		if not ok then
			mode, reason = "Mock", "API 접근 실패: " .. tostring(err)
		end
	end
end
activeStore = if mode == "Mock" then store.Mock else store
```

- 모드 배너(한 번): `Log.warn("Data", "MOCK 모드 — 데이터가 저장되지 않습니다", { reason = reason })`. 라이브면 `Log.info("Data", "LIVE 모드", { store = name })`.
- `ReplicatedStorage` 속성 `DataMode`("Live"/"Mock")를 발행한다. 클라이언트 `DebugOverlay`(Studio)와 `HudController`(Mock일 때만)가 작은 표식 'DATA: MOCK'을 띄운다. 테스터가 저장이 안 되는 빌드인지 즉시 안다.
- Mock에서는 `profile`의 모든 API가 똑같이 돌아가고(세션 잠금·`OnSessionEnd` 포함) 서버가 끝나면 데이터가 사라진다.
- ProfileStore 자체도 같은 판단을 하므로 `ProfileStore.DataStoreState ~= "Access"`일 때는 내부적으로 Mock으로 가는데, 우리는 그것과 무관하게 위 결정을 따른다.

| 환경 | 결과 |
|---|---|
| Studio, 기본 | Mock (`_Dev`는 건드리지 않음) |
| Studio, `STUDIO_USE_LIVE_STORE=true`, API 꺼짐 | 프로브 실패 → Mock + 경고 |
| Studio, `STUDIO_USE_LIVE_STORE=true`, API 켜짐, 게시된 플레이스 | Live `SMT_Profiles_Dev` |
| 게시본 서버 | Live `SMT_Profiles_<ENV>` |

### 3.6 상태가 클라이언트에 닿는 길

원칙: **스칼라는 속성, 구조체는 스냅샷·델타, 순간 사건은 이벤트.** 서버가 속성을 읽어 판단하는 일은 없다(P2).

**(1) 플레이어 속성** — `Config.Names.Attr`의 이름만 쓰고, 쓰는 쪽은 `StateService.setAttr`(각 서비스가 부른다)뿐이다. 모든 클라이언트에 복제되므로 비밀이 아닌 값만 둔다.

| 속성 | 타입 | 쓰는 서비스 | 내용 |
|---|---|---|---|
| `DataReady` | boolean | PlayerService | 프로필 로드·훅 완료. 클라이언트는 이 값이 true가 되면 컨트롤러를 시작한다 |
| `Coins` | number | EconomyService | 현재 코인 |
| `BagLoad` | number | BagService | 적재량 kg(소수 둘째 자리 반올림) |
| `BagCapacity` | number | BagService | 실제 용량 kg |
| `BagFull` | boolean | BagService | `isFull`(현재 존 기준) |
| `PickaxeTier` | number | ShopService | 곡괭이 단계 |
| `BagTier` | number | ShopService | 가방 단계 |
| `MaxZone` | number | ZoneService | 해금한 최고 존 |
| `Rebirths` | number | StateService | `data.Rebirth.Stars`(이번 주 0). CEO 초안이 읽는다 |

**(2) leaderstats** — StateService가 `leaderstats` 폴더에 `IntValue` `코인`을 만든다(값 = `floor(Coins)`을 `IntValue` 안전 범위로 자른 값). `환생` 칸은 CEO 초안(`RebirthStars`)이 2단계에 같은 폴더에 더한다. 폴더는 `FindFirstChild`로 확인해 만들기 때문에 순서가 상관없다.

**(3) 노드 속성** — 6.5절. `Hp`, `MaxHp` 등.

**(4) 스냅샷·델타(비공개, 소유자에게만)** — 속성에 두기 어려운 구조체. 이번 주 내용은 가방 내용, 튜토리얼 상태, 설정이다.

```lua
export type Snapshot = {
	rev: number,                               -- 플레이어별 단조 증가
	serverTime: number,                        -- workspace:GetServerTimeNow()
	dataMode: "Live" | "Mock",
	bag: { ore: { [string]: number } },
	tutorial: { stepIndex: number, stepId: string, progress: number, goal: number, completed: boolean },
	settings: { lowFx: boolean, language: string },
}
-- 델타: StateDelta(rev, { ["bag.ore"] = {...}, ["tutorial"] = {...} })
--   키는 점 경로, 값은 그 경로의 새 값 전체(교체). 이번 주는 교체만 지원한다(삭제 없음)
```

- 클라이언트는 시작할 때 `StateRequest`(RemoteFunction)를 **당겨서** 스냅샷을 받는다. 서버가 먼저 보내면 클라이언트 리스너가 연결되기 전에 유실될 수 있기 때문이다. 서버 핸들러는 `waitForReady`로 프로필 로드를 기다린 뒤 돌려준다(최대 `LOAD_TIMEOUT_SECONDS`).
- 이후 변경은 `StateDelta`로 온다. `ClientState`는 `rev`가 현재보다 작거나 같은 델타를 버리고, 스냅샷이 도착하기 전에 온 델타는 버퍼에 두었다가 `rev`가 더 큰 것만 적용한다.
- `StateService.pushDelta`는 같은 프레임(Heartbeat 한 번) 안의 변경을 묶어 한 번에 보낸다(초당 10회 상한).
- 클라이언트 `ClientState`는 스칼라를 속성에서, 구조체를 스냅샷에서 읽는다. 같은 값을 두 곳에 저장하지 않는다.

**(5) 전역 속성** — `ReplicatedStorage`에 `DataMode`("Live"/"Mock"), `DataCritical`(boolean).

---

## 4. 리모트

### 4.1 전체 목록 (이번 주 14개)

모든 리모트는 서버 `Net.init()`이 정의 모듈(`Shared.Net.Defs.*`)에서 만들어 `ReplicatedStorage.Remotes`에 둔다. 손으로 만들지 않는다. **S2C 리모트에는 `OnServerEvent`를 연결하지 않는다**(T15). 서버는 `InvokeClient`를 쓰지 않는다(T16).

**클라이언트 → 서버 (C2S, 6개)**

| 이름 | 종류 | 페이로드 | 반환 | 레이트(버스트 / 초당 보충) | 정의 |
|---|---|---|---|---|---|
| `StateRequest` | RemoteFunction | `()` | `{ ok, code, snapshot? }` | 3 / 0.5 | A2 `CoreDefs` |
| `MineStart` | RemoteEvent | `(nodeId: uint)` | — | 10 / 6 | A4 `MiningDefs` |
| `MineStop` | RemoteEvent | `()` | — | 10 / 8 | A4 `MiningDefs` |
| `ShopBuy` | RemoteFunction | `(category: enum:Pickaxe,Bag, tier: uint)` | `{ ok, code, data? }` — `data = { tier, coins }` | 5 / 2 | A6 `ShopDefs` |
| `Telemetry` | RemoteEvent | `(event: enum:ShopOpened,ShopClosed,ShopViewItem)` | — | 6 / 2 | A2 `CoreDefs` |
| `ReportClientError` | RemoteEvent | `(message: str:200)` | — | 3 / 0.2 | A2 `CoreDefs` |

**C2S 서버 검증 요약** (공통 앞단: 전역 레이트 → 개별 레이트 → 스키마 → 프로필 준비. 이후 의미 검증은 아래)

| 이름 | 스키마 | 의미 검증(담당 서비스) | 실패 처리 |
|---|---|---|---|
| `StateRequest` | 인자 없음. `RequiresData=false` | `DataService.waitForReady(LOAD_TIMEOUT_SECONDS)` 뒤 `StateService.buildSnapshot` | 시간 초과 `{ ok=false, code="NotLoaded" }`. 클라이언트가 재시도 |
| `MineStart` | `uint` | 5.5절 표: 생존 → 노드 존재·생존 → 존 해금 → 거리(10+3) → 가방 여유 → 곡괭이 장착. 같은 노드면 킵얼라이브 | `Result` 코드(`NotAlive`/`NoNode`/`ZoneLocked`/`TooFar`/`BagFull`/`NotEquipped`). `NoNode` 감점 0.2, `TooFar` 감점 2 |
| `MineStop` | 인자 없음 | 세션이 없으면 무시 | 없음 |
| `ShopBuy` | `enum:Pickaxe,Bag`, `uint` | 8.2절 표 8단계: 재진입 → 범위 → 보유·순서 → 존 활성·해금 → 코인 | `Result` 코드. 범위 밖 감점 2, 건너뛰기 감점 0.5 |
| `Telemetry` | `enum:ShopOpened,ShopClosed,ShopViewItem` | 상점 퍼널 상태 확인(`ShopOpened` 없이 온 `ShopViewItem`은 무시). 데이터는 바꾸지 않는다 | 무시 |
| `ReportClientError` | `str:200` | `CLIENT_ERROR_REPORTING`이 꺼져 있으면 무시, 제어 문자·개행을 공백으로, 같은 문구는 로그 스로틀 | 무시 |

**서버 → 클라이언트 (S2C, 8개)**

| 이름 | 종류 | 페이로드 | 수신자 | 비고 | 정의 |
|---|---|---|---|---|---|
| `StateDelta` | RemoteEvent | `(rev: number, changes: {[string]: any})` | 소유자 | 같은 프레임 묶음, 초당 10회 상한 | A2 |
| `Toast` | RemoteEvent | `(kind: "info"\|"warn"\|"error"\|"reward", key: string, args: {[string]: string\|number}?)` | 소유자 | 서버는 **문자열 키**만 보낸다. 번역은 클라이언트(`Strings`) | A2 |
| `MineState` | RemoteEvent | `(state: "Mining"\|"Idle", nodeId: number, reason: string)` | 소유자 | `Idle`일 때 `nodeId=0`, `reason`은 5.6절 사유 | A4 |
| `OreGained` | RemoteEvent | `(oreId: string, count: number, bagLoad: number, bagCapacity: number)` | 소유자 | '+1 돌' 팝업용 | A4 |
| `NodeHit` | UnreliableRemoteEvent | `(nodeId: number, damage: number, hpAfter: number)` | 노드 근처(`HIT_BROADCAST_RADIUS`) | 유실돼도 무방한 연출용 | A4 |
| `NodeBroken` | RemoteEvent | `(nodeId: number, position: Vector3, oreId: string, grade: number, oneHit: boolean, byUserId: number)` | 노드 근처 | 파괴·한 방 연출. 유실되면 안 되므로 Reliable | A4 |
| `Sold` | RemoteEvent | `(total: number, multiplier: number, lines: {{OreId: string, Count: number, Value: number}})` | 소유자 | 코인 연출·판매 요약 | A6 |
| `TutorialState` | RemoteEvent | `(stepIndex: number, stepId: string, progress: number, goal: number, target: Vector3?, completed: boolean)` | 소유자 | 목표 패널·화살표 좌표(서버가 계산) | A7 |

**예약 이름(2단계, 지금은 만들지 않는다)**: `ShopEquip`, `PetAction`, `Hatch`, `PortalEnter`, `RebirthDo`, `SettingsSet`, `PurchasePrompt`, `GachaBuy`. 이름만 점유한다.

**리모트가 아닌 것**: 판매는 서버가 소유한 `ProximityPrompt.Triggered`(서버 이벤트)로 받는다. 상점 UI에 보이는 가격·용량·이름은 `Shared.Config`를 클라이언트가 직접 읽는다(공개 데이터).

### 4.2 정의 모듈 문법

```lua
--!strict
-- RS.Shared.Net.Defs.MiningDefs  [A4]  (Shared.Net.Defs 안의 모든 모듈을 서버가 병합. 이름 중복은 부팅 오류)
return {
	MineStart = {
		Kind = "Event", -- "Event" | "Function" | "Unreliable"
		Dir = "C2S", -- "C2S" | "S2C"
		Args = { "uint" }, -- C2S만. 아래 스키마 문법
		Rate = { Burst = 10, PerSecond = 6 }, -- C2S만. 리모트별 레이트는 공개돼도 무해하므로 여기에 둔다
		RequiresData = true, -- 기본 true. false면 프로필 준비 전에도 처리(StateRequest만)
	},
	MineStop = { Kind = "Event", Dir = "C2S", Args = {}, Rate = { Burst = 10, PerSecond = 8 } },
	MineState = { Kind = "Event", Dir = "S2C" },
	OreGained = { Kind = "Event", Dir = "S2C" },
	NodeHit = { Kind = "Unreliable", Dir = "S2C" },
	NodeBroken = { Kind = "Event", Dir = "S2C" },
}
```

**인자 스키마 문법** (`Shared.Net.Schema`, 서비스도 `Util.Validate`로 같은 검사를 쓴다)

| 토큰 | 의미 | 통과 조건 |
|---|---|---|
| `uint` | 0 이상 정수 | `type == "number"`, `v == v`, `v % 1 == 0`, `0 <= v <= 2147483647` |
| `int` | 정수 | 위와 같되 하한 `-2147483648` |
| `num` | 유한 실수 | `v == v`, `math.abs(v) <= 1e9` |
| `bool` | 불리언 | `type == "boolean"` |
| `str:N` | 문자열 | `type == "string"`, `utf8.len(v)`가 숫자이고 `<= N`, 바이트 길이 `<= N*4` |
| `enum:A,B,C` | 허용 문자열 | `str:32`을 통과하고 목록에 포함 |
| `vec3` | Vector3 | `typeof == "Vector3"`, 모든 성분 유한, `Magnitude <= 100000` |

- 인자 개수가 정의와 다르면(`select("#", ...) ~= #Args`) 거부한다(`BadArgs`). 꼬리표 인자도 거부한다.
- 테이블·Instance·함수는 C2S로 받지 않는다. 필요해지면 새 토큰을 이 문서에 추가한다.
- `NaN`은 `v == v`가 거짓이라 걸러지고, `±∞`는 `math.abs(v) <= 1e9`에서 걸러진다.

### 4.3 서버 파이프라인 (`Server.Core.Net`)

순서: **셧다운 확인 → 전역 레이트 → 개별 레이트 → 스키마 → 데이터 준비 → xpcall 핸들러**. 앞 단계에서 걸러지면 핸들러는 호출되지 않는다.

```lua
--!strict
-- SSS.Server.Core.Net (발췌)
local function wrapEvent(name: string, def: any, handler: (Player, ...any) -> ())
	return function(player: Player, ...: any)
		if Services.isShuttingDown() then
			return
		end
		if not RateLimiter.consume(player, "_global") then
			Security.strike(player, "GlobalRate")
			return
		end
		if not RateLimiter.consume(player, name) then
			Security.strike(player, "Rate:" .. name)
			return
		end
		if not Schema.check(def.Args, select("#", ...), ...) then
			Security.strike(player, "BadArgs:" .. name)
			return
		end
		if def.RequiresData ~= false and not DataService.isReady(player) then
			return
		end
		local ok, err = xpcall(handler, debug.traceback, player, ...)
		if not ok then
			Log.error("Net", "핸들러 오류", { remote = name, userId = player.UserId, err = err })
		end
	end
end
```

`RemoteFunction` 핸들러는 같은 순서를 거치되 실패 시 `Result.fail(code)`를 반환하고(`RateLimited`, `BadArgs`, `NotLoaded`), 핸들러 오류는 `Result.fail("ServerError")`로 바꿔 돌려준다. 클라이언트는 반환이 오지 않아도 `NetClient.invoke`의 10초 제한으로 풀린다.

**서버 API**

```text
Net.init(): ()                                                      -- 정의 병합, 폴더·인스턴스 생성, 중복 이름 오류
Net.onEvent(name: string, handler: (player: Player, ...any) -> ()): ()
Net.onInvoke(name: string, handler: (player: Player, ...any) -> any): ()
Net.fire(player: Player, name: string, ...: any): ()                -- S2C 한 명
Net.fireNear(position: Vector3, radius: number, name: string, ...: any): ()   -- 반경 안 플레이어에게(HRP 기준)
Net.fireAll(name: string, ...: any): ()
Net.simulate(player: Player, name: string, ...: any): any           -- Studio 전용. 리모트 없이 같은 파이프라인을 통과시킨다(12장 테스트)
```

- `Net.onEvent`/`onInvoke`는 정의의 `Kind`·`Dir`이 맞는지 `assert`한다. `Services.startAll` 끝에서 `BootCheck`가 모든 C2S 정의에 핸들러가 등록됐는지 확인한다(없으면 경고).
- `fireNear`는 서버 8명 가정이라 단순 순회다. 서버 인원이 늘면 공간 해시로 바꾼다(14장).
- `Toast`와 `StateDelta`는 서버 쪽 송신 상한이 있다(`Toast` 초당 5회/플레이어, 초과분은 버림).

### 4.4 레이트 리밋과 감점

**토큰 버킷** (`Core.RateLimiter.consume(player, key, cost?): boolean`): `tokens = min(Burst, tokens + (now - last) × PerSecond)` 후 `cost`(기본 1) 이상이면 차감하고 통과. 키는 리모트 이름이거나 `_global`. 버킷은 `PlayerRemoving`에서 지운다. 시간은 `os.clock()`.

**전역 상한(`SecurityConfig.GLOBAL_RATE`)**: 버스트 40 / 초당 30. 정직한 클라이언트는 이보다 훨씬 적게 보낸다.

**감점(`Core.Security.strike(player, reason, weight?)`)**

```lua
--!strict
-- SSS.Server.Security.SecurityConfig [A1]  (서버 전용 제재 정책. 클라이언트에 복제되지 않는다)
return {
	KICK_ENABLED = false,       -- 15분 테스트 빌드는 false(로그 전용 + 되돌리기). 출시 빌드 전에 true
	WARN_AT = 10,
	KICK_AT = 30,
	DECAY_PER_SECOND = 0.1,     -- 10초에 1점 회복
	LOG_THROTTLE_SECONDS = 5,   -- (플레이어, 사유)당 로그 간격. 사이에는 횟수만 센다
	GLOBAL_RATE = { Burst = 40, PerSecond = 30 },
	WEIGHTS = {                 -- 사유 접두사 → 감점
		GlobalRate = 1, Rate = 1, BadArgs = 2,
		MineFar = 2, NoNode = 0.2, ShopOrder = 0.5, ShopBadTier = 2,
		Speed = 3, Teleport = 5, Air = 2, ToolStray = 1, ClientErrorSpam = 0.5,
	},
}
```

- 점수는 `DECAY_PER_SECOND`로 감쇠한다. 정직한 플레이어의 우발적 거부(예: 노드가 방금 깨짐 `NoNode`)는 0.2점이라 쌓이지 않는다.
- `WARN_AT` 도달: `[SEC]` 경고 로그. `KICK_AT` 도달: `KICK_ENABLED`이면 `player:Kick(Strings.get("kick.security", nil, lang))`, 아니면 `[SEC] would-kick` 로그만.
- 되돌리기·거부 같은 **즉시 방어는 점수와 무관하게 항상 동작한다.** 점수는 반복 위반자를 걸러내는 장치다.
- 모든 감점은 로그: `[SMT][Sec][W] strike user=1234 reason=MineFar weight=2 total=4.2`(10.2절 형식).

### 4.5 클라이언트 `NetClient`

```text
NetClient.waitReady(): ()                                      -- ReplicatedStorage.Remotes 와 정의 폴더 대기
NetClient.fire(name: string, ...: any): ()                     -- C2S 이벤트. 정의에 없는 이름이면 오류(개발 중 오타 방지)
NetClient.invoke(name: string, ...: any): { ok: boolean, code: string, data: any? }   -- RemoteFunction. pcall + INVOKE_TIMEOUT(10초)
NetClient.on(name: string, fn: (...any) -> ()): RBXScriptConnection
```

- `fire`는 로컬 가드(정의의 `Rate`를 그대로 적용한 토큰 버킷)를 거친다. 서버 한도에 닿기 전에 스스로 줄이는 것이 목적이고, 진짜 방어는 서버다.
- 클라이언트는 서버가 정의한 리모트를 **기다린다**(`WaitForChild` + 제한 시간). 못 찾으면 한 번만 경고하고 해당 기능을 끈다.

---

## 5. 채광

기획안: 마우스 왼쪽 버튼·터치·게임패드 R2를 **누르고 있는 동안** 곡괭이가 자기 스윙 간격대로 휘두른다. 클라이언트는 '시작(노드 ID)/중지'만 보내고, 서버가 거리(10스터드)·스윙 간격·노드 HP를 계산해 가방에 넣는다.

### 5.1 입력: 홀드 소스 세 가지를 하나의 '채광 의도'로

`Controllers.MiningInput`이 소스별 눌림을 모아 `isHeld(): boolean`과 `Changed(isHeld)` 시그널을 낸다. 판정 로직은 이 모듈 밖(MiningController)에 있다.

| 소스 | 바인딩 | 시작 | 끝 |
|---|---|---|---|
| 마우스 | `UserInputService.InputBegan`, `MouseButton1` | `gameProcessed == false`일 때만(UI 위 클릭 제외) | `InputEnded`(처리 여부와 무관) |
| 터치 | `Hud.MineButton`의 `InputBegan`/`InputEnded`(`Touch`·`MouseButton1`) | 버튼 위에서 시작한 입력 객체를 **기억**한다 | **같은 입력 객체**가 끝날 때만(멀티터치에서 이동 손가락이 끝나도 유지) |
| 게임패드 | `ContextActionService:BindAction("SMT_Mine", fn, false, Enum.KeyCode.ButtonR2)` | `Begin` | `End`/`Cancel` |

- **터치는 화면(월드) 직접 홀드를 쓰지 않는다.** 모바일에서 화면 드래그는 카메라 회전과 충돌하므로 엄지가 닿는 자리(우하단)의 `MineButton`을 누르고 있는 방식으로 한다(기획안 '엄지가 닿는 곳에 채광·상점 버튼'). 키보드 홀드는 쓰지 않는다(기획안).
- **전체 해제 조건**: `WindowFocusReleased`, 캐릭터 사망·제거, `DataReady`가 false, 상점 UI 열림(`MiningInput.setSuppressed("ShopUi", true)`), 서버 `MineState`가 `Idle`+`BagFull`/`NotEquipped`/`Dead`(해제 후 다시 눌러야 재개, 5.3절).
- 입력 종류는 `Platform.getInputMode()`(`"MouseKeyboard" | "Touch" | "Gamepad"`)로 구분하고 마지막으로 사용한 입력 종류를 따른다.

### 5.2 타깃 선택과 유지 (클라이언트 `TargetSelector`)

선택은 **연출·편의**일 뿐이다. 서버는 어떤 ID가 와도 자기 기준으로 다시 검사한다(5.5절). 클라이언트는 그래서 서버가 거부할 후보를 처음부터 고르지 않는 것에 집중한다.

**노드 추적** — `Core.NodeRegistry`가 `CollectionService`의 `OreNode` 태그(`GetInstanceAddedSignal`/`GetInstanceRemovedSignal`)로 노드를 추적한다. 추가될 때 `Model:GetBoundingBox()`로 `cframe`·`halfSize`를 한 번 계산해 캐시한다(노드는 앵커라 움직이지 않는다). 스트리밍으로 나간 노드는 제거 시그널이 오므로 목록에서 빠진다.

**선택 규칙** (`TargetSelector.pick`) — 우선순위:

1. **도달 가능 후보**: HP 속성이 0보다 크고, 캐릭터(HRP)에서 노드 경계 상자까지 거리가 `REACH_STUDS`(10) 이하.
2. **포인터가 있는 입력(마우스)**: 포인터 광선(`camera:ViewportPointToRay(GetMouseLocation())`)에 가장 가까운 후보를 고른다. 광선에서 노드 반경을 뺀 간격이 `AIM_FORGIVENESS_STUDS`(3) 이하여야 한다. (`GetMouseLocation`과 `ViewportPointToRay`는 둘 다 GUI 인셋을 계산에 넣지 않으므로 짝으로 쓴다.)
3. **유지**: 이미 잡은 타깃이 아직 살아 있고 `REACH_STUDS + TARGET_HYSTERESIS_STUDS`(12) 이내면 그대로 둔다. 포인터가 다른 후보를 `SWITCH_DEBOUNCE_SECONDS`(0.15) 이상 계속 가리킬 때만 바꾼다(경계에서 깜빡임 방지).
4. **자동 조준(터치·패드, 설정에 따라 마우스)**: 카메라 시선을 수평으로 눌러 그 앞쪽 `ASSIST_HALF_ANGLE_DEG`(75°) 안에서 `거리 + 각도 × ASSIST_ANGLE_WEIGHT` 점수가 가장 낮은 후보.
5. 없으면 nil → 클라이언트는 아무것도 보내지 않고 처음 한 번 '가까이 가세요'(`toast.too_far`)를 3초에 한 번 띄운다.

```lua
--!strict
-- Controllers.TargetSelector (핵심 부분)
local TargetSelector = {}

type Node = { id: number, model: Model, cframe: CFrame, halfSize: Vector3 }
export type PickContext = {
	rootPosition: Vector3,
	look: Vector3, -- 카메라 시선
	pointer: Vector2?, -- 마우스일 때만
	current: number?, -- 지금 잡고 있는 노드 ID
}

local function distanceToRay(point: Vector3, origin: Vector3, direction: Vector3): number
	local unit = direction.Unit
	local along = math.max(0, (point - origin):Dot(unit))
	return (point - (origin + unit * along)).Magnitude
end

local function alive(node: Node): boolean
	return (node.model:GetAttribute(Names.Attr.Hp) or 0) > 0
end

function TargetSelector.pick(ctx: PickContext, nodes: { [number]: Node }, camera: Camera): number?
	local cfg = Config.Mining
	local reachable: { [number]: number } = {} -- id → 캐릭터와의 거리
	for id, node in nodes do
		if alive(node) then
			local d = Formulas.distanceToBox(ctx.rootPosition, node.cframe, node.halfSize)
			if d <= cfg.REACH_STUDS then
				reachable[id] = d
			end
		end
	end

	if ctx.pointer then -- 1) 포인터 광선
		local ray = camera:ViewportPointToRay(ctx.pointer.X, ctx.pointer.Y)
		local best: number?
		local bestGap = cfg.AIM_FORGIVENESS_STUDS
		for id in reachable do
			local node = nodes[id]
			local radius = math.max(node.halfSize.X, node.halfSize.Z)
			local gap = distanceToRay(node.cframe.Position, ray.Origin, ray.Direction) - radius
			if gap <= bestGap then
				best, bestGap = id, gap
			end
		end
		if best then
			return best
		end
	end

	if ctx.current then -- 2) 유지(히스테리시스)
		local node = nodes[ctx.current]
		if node and alive(node) then
			local d = Formulas.distanceToBox(ctx.rootPosition, node.cframe, node.halfSize)
			if d <= cfg.REACH_STUDS + cfg.TARGET_HYSTERESIS_STUDS then
				return ctx.current
			end
		end
	end

	if ctx.pointer == nil or cfg.ASSIST_FOR_MOUSE then -- 3) 자동 조준
		local flatLook = Vector3.new(ctx.look.X, 0, ctx.look.Z)
		if flatLook.Magnitude > cfg.LOOK_EPSILON then
			flatLook = flatLook.Unit
			local bestId: number?
			local bestScore = math.huge
			for id, d in reachable do
				local to = nodes[id].cframe.Position - ctx.rootPosition
				local flatTo = Vector3.new(to.X, 0, to.Z)
				local angle = 0
				if flatTo.Magnitude > cfg.LOOK_EPSILON then
					angle = math.deg(math.acos(math.clamp(flatLook:Dot(flatTo.Unit), -1, 1)))
				end
				if angle <= cfg.ASSIST_HALF_ANGLE_DEG then
					local score = d + angle * cfg.ASSIST_ANGLE_WEIGHT
					if score < bestScore then
						bestId, bestScore = id, score
					end
				end
			end
			return bestId
		end
	end
	return nil
end

return TargetSelector
```

**타깃 강조**: 클라이언트 `NodeUi`가 **단일** `Highlight` 인스턴스를 현재 타깃 노드에 붙인다(외곽선 흰색, 채움 투명). `Highlight`는 동시에 그려지는 수에 제한이 있으므로(공식 문서 기준 31개 안팎) 모든 노드에 상시 붙이지 않는다.

### 5.3 클라이언트 송신·상태 (`MiningController`)

```
                 눌림 && 타깃 있음
   Idle ───────────────────────────► Pending ──(MineState Mining)──► Mining
    ▲  ▲                               │ ACK_TIMEOUT(1초) 초과 → 최대 3회 재시도 후 '해제 후 재누름' 차단
    │  │ 뗌                             │
    │  └────────────── MineStop ◄───────┴──────── 뗌
    │
    └── MineState Idle: 사유별 처리 ◄─────────────── Mining
```

| 서버 `MineState` 사유 | 클라이언트 동작 |
|---|---|
| `NodeBroken`, `NodeGone` | 눌림이 유지되고 `AUTO_RETARGET`이면 `RETARGET_DELAY`(0.2초) 뒤 새 타깃을 골라 `MineStart`. 아니면 Idle |
| `OutOfRange` | 눌림 유지 중이면 `RETARGET_DELAY` 뒤 새 타깃 탐색(없으면 Idle) |
| `BagFull` | 토스트 `toast.bag_full` + 가방 가득 화살표(속성 `BagFull`로 `ArrowController`가 처리). **해제 후 다시 누르고, 속성 `BagFull`이 false일 때만** 재개 |
| `NotEquipped` | 서버가 곡괭이 해제를 감지한 경우. 한 번 `MineStart`를 다시 보내면 서버가 자동 장착을 시도한다. 그래도 `NotEquipped`가 오면 해제 후 재누름 |
| `Dead` | 눌림 상태 전체 해제(리스폰 후 새로 누름) |
| `Timeout`, `Error`, `Shutdown` | Idle. `Timeout`은 연결 불안정 신호이므로 로그만 |

- **킵얼라이브**: `Mining` 동안 `KEEPALIVE_INTERVAL`(2초)마다 같은 `MineStart(nodeId)`를 다시 보낸다. 서버는 같은 노드면 시계만 갱신한다. 서버는 `KEEPALIVE_TIMEOUT`(5초) 동안 아무 신호도 없으면 세션을 끝낸다(D4).
- **재평가**: 눌려 있는 동안 `TARGET_HZ`(8회/초)로 `TargetSelector.pick`을 돌려 타깃이 바뀌면 `MineStart(newId)`(서버가 세션을 교체). 클라이언트 로컬 가드가 `MineStart` 간격을 `MIN_RESEND_SECONDS`(0.15) 이상으로 유지한다.
- **스윙 애니메이션(로컬, 순수 연출)**: `Mining` 동안 곡괭이 스윙 간격(`Config.Pickaxes.Tiers[속성 PickaxeTier].SwingInterval`)마다 `MiningFeedback.swing()` — 기본 도구 슬래시 재생(Tool에 `toolanim` StringValue "Slash"를 만들어 기본 Animate 스크립트가 재생), 스윙 소리. 서버 응답을 기다리지 않는 낙관적 연출이며 서버 판정과 무관하다. 타이머는 `MineState Mining`을 받을 때 위상을 맞춘다.
- 눌림이 끝나면 `MineStop`을 보낸다. 서버는 `Released`로 세션을 끝내며 따로 알림을 보내지 않는다.

### 5.4 서버 채광 루프 (`MiningService`)

**원칙**
- 스윙은 **서버의 단일 `Heartbeat` 연결**이 발생시킨다(플레이어마다 `task.wait(간격)` 스레드를 두지 않는다). 위상 유지: `nextSwingAt += interval`(`now + interval`이 아님)이라 드리프트가 없다.
- 플레이어당 세션 1개(`sessions[player]`). 새 `MineStart`는 노드가 같으면 킵얼라이브, 다르면 세션 교체.
- **전역 스윙 시계 `lastSwingAt[player]`**(세션 밖): 새 세션의 첫 스윙은 `max(now + FIRST_SWING_DELAY, lastSwingAt + interval)`. `MineStart`/`MineStop`을 번갈아 보내 간격을 우회할 수 없다(D3).
- 데미지 = 곡괭이 1회 데미지 × 수정자들. 수정자는 STR 보너스(이번 주 ×1) 등 등록형 훅이다.
- 한 스텝에 최대 `MAX_SWINGS_PER_STEP`(2)번 따라잡고, 그보다 밀린 스윙은 버린다.

```lua
--!strict
-- SSS.Server.Services.MiningService [A4]  (핵심 루프. 구현 시 이 구조와 사유 문자열을 유지한다)
local RunService = game:GetService("RunService")

local MiningService = {}
MiningService.Name = "MiningService"
MiningService.Order = 70

type MineSession = {
	player: Player,
	nodeId: number,
	startedAt: number,
	lastKeepAlive: number,
	nextSwingAt: number,
	swings: number,
}

local S: any
local sessions: { [Player]: MineSession } = {}
local lastSwingAt: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local damageModifiers: { { name: string, fn: (Player, number) -> number } } = {}
local dropModifiers: { { name: string, fn: (Player, any, { [string]: number }) -> { [string]: number } } } = {}

local function interval(data: any): number
	return Config.Pickaxes.Tiers[data.Gear.PickaxeTier].SwingInterval
end

local function stop(player: Player, reason: string)
	if sessions[player] == nil then
		return
	end
	sessions[player] = nil
	if reason ~= "Released" and reason ~= "Leaving" then
		Net.fire(player, "MineState", "Idle", 0, reason)
	end
end

function MiningService.computeDamage(player: Player): number
	local data = S.DataService.getData(player)
	if data == nil then
		return 0
	end
	local damage: number = Config.Pickaxes.Tiers[data.Gear.PickaxeTier].Damage
	damage *= S.StatsService.getDamageMultiplier(player) -- STR 보너스 훅(이번 주 1)
	for _, modifier in damageModifiers do
		damage = modifier.fn(player, damage) -- 2단계: 가챠 곡괭이 배율, 심연 강화 …
	end
	return damage
end

function MiningService.computeDrops(player: Player, node: any): { [string]: number }
	local drops: { [string]: number } = { [node.oreId] = 1 }
	for _, modifier in dropModifiers do
		drops = modifier.fn(player, node, drops) -- 2단계: 더블 드롭
	end
	return drops
end

local function awardBreak(player: Player, node: any, oneHit: boolean)
	local data = S.DataService.getData(player)
	if data == nil then
		return
	end
	for oreId, count in MiningService.computeDrops(player, node) do
		if S.BagService.addOre(player, oreId, count) then -- 같은 스텝 안에서 canFit이 보장됨(단일 스레드)
			data.Stats.TotalOres += count
			data.Stats.OreCounts[oreId] = (data.Stats.OreCounts[oreId] or 0) + count
			Net.fire(player, "OreGained", oreId, count, S.BagService.getLoadKg(player), S.BagService.getCapacityKg(player))
			S.TutorialService.notify(player, "OreMined", { oreId = oreId, grade = node.grade, band = node.band, count = count })
		end
	end
	if oneHit then
		data.Stats.OneHits += 1
	end
end

-- 반환: nil이면 계속, 문자열이면 세션 종료 사유
local function doSwing(player: Player, session: MineSession, now: number): string?
	local data = S.DataService.getData(player)
	local parts = S.PlayerService.getParts(player)
	if data == nil or parts == nil or parts.humanoid.Health <= 0 then
		return "Dead"
	end
	local node = S.NodeService.getNode(session.nodeId)
	if node == nil or not node.alive then
		return "NodeGone"
	end
	if S.NodeService.distanceTo(node, parts.root.Position) > Config.Mining.REACH_STUDS + Config.Mining.REACH_SLACK_STUDS then
		return "OutOfRange"
	end
	if not S.ToolService.isPickaxeEquipped(player) then
		return "NotEquipped"
	end
	if not S.BagService.canFit(player, Config.Ores.byId[node.oreId].WeightKg) then
		return "BagFull"
	end

	lastSwingAt[player] = now
	session.nextSwingAt += interval(data)
	session.swings += 1
	data.Stats.Swings += 1

	local damage = MiningService.computeDamage(player)
	local result = S.NodeService.damageNode(node.id, damage, { Kind = "Player", Player = player })
	if result == nil then
		return "NodeGone"
	end
	Net.fireNear(node.cframe.Position, Config.Mining.HIT_BROADCAST_RADIUS, "NodeHit", node.id, damage, result.hpAfter)
	if result.broke then
		awardBreak(player, node, result.oneHit)
		return "NodeBroken" -- 다음 타깃은 클라이언트가 고른다(AUTO_RETARGET)
	end
	return nil
end

local function step(player: Player, session: MineSession, now: number)
	if now - session.lastKeepAlive > Config.Mining.KEEPALIVE_TIMEOUT then
		return stop(player, "Timeout")
	end
	local swings = 0
	while now >= session.nextSwingAt and swings < Config.Mining.MAX_SWINGS_PER_STEP do
		local reason = doSwing(player, session, now)
		if reason ~= nil then
			return stop(player, reason)
		end
		swings += 1
	end
	if now >= session.nextSwingAt then -- 밀린 스윙은 버린다
		local data = S.DataService.getData(player)
		if data == nil then
			return stop(player, "Dead")
		end
		session.nextSwingAt = now + interval(data)
	end
end

function MiningService.startMining(player: Player, nodeId: number): any
	local data = S.DataService.getData(player)
	local parts = S.PlayerService.getParts(player)
	if data == nil or parts == nil or parts.humanoid.Health <= 0 then
		return Result.fail("NotAlive")
	end
	local node = S.NodeService.getNode(nodeId)
	if node == nil or not node.alive then
		Security.strike(player, "NoNode")
		return Result.fail("NoNode")
	end
	if not S.ZoneService.isUnlocked(player, node.zone) then
		return Result.fail("ZoneLocked")
	end
	if S.NodeService.distanceTo(node, parts.root.Position) > Config.Mining.REACH_STUDS + Config.Mining.REACH_SLACK_STUDS then
		Security.strike(player, "MineFar")
		return Result.fail("TooFar")
	end
	if not S.BagService.canFit(player, Config.Ores.byId[node.oreId].WeightKg) then
		Net.fire(player, "MineState", "Idle", 0, "BagFull")
		return Result.fail("BagFull")
	end
	if not S.ToolService.ensurePickaxeEquipped(player) then
		return Result.fail("NotEquipped")
	end

	local now = os.clock()
	local session = sessions[player]
	if session ~= nil and session.nodeId == nodeId then
		session.lastKeepAlive = now -- 킵얼라이브
		return Result.ok()
	end
	local first = math.max(now + Config.Mining.FIRST_SWING_DELAY, (lastSwingAt[player] or 0) + interval(data))
	sessions[player] = { player = player, nodeId = nodeId, startedAt = now, lastKeepAlive = now, nextSwingAt = first, swings = 0 }
	Net.fire(player, "MineState", "Mining", nodeId, "")
	return Result.ok()
end

function MiningService.stopMining(player: Player, reason: string?)
	stop(player, reason or "Released")
end

function MiningService.registerDamageModifier(name: string, fn: (Player, number) -> number)
	table.insert(damageModifiers, { name = name, fn = fn })
end

function MiningService.registerDropModifier(name: string, fn: (Player, any, { [string]: number }) -> { [string]: number })
	table.insert(dropModifiers, { name = name, fn = fn })
end

function MiningService.Init(registry: any)
	S = registry
end

function MiningService.Start()
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for player, session in sessions do
			local ok, err = pcall(step, player, session, now)
			if not ok then
				Log.error("Mining", "스텝 오류", { userId = player.UserId, err = tostring(err) })
				stop(player, "Error")
			end
		end
	end)
	Net.onEvent("MineStart", function(player: Player, nodeId: number)
		MiningService.startMining(player, nodeId)
	end)
	Net.onEvent("MineStop", function(player: Player)
		MiningService.stopMining(player, "Released")
	end)
end

function MiningService.OnCharacterRemoving(player: Player, _character: Model)
	stop(player, "Dead")
end

function MiningService.OnPlayerLeaving(player: Player)
	stop(player, "Leaving")
	lastSwingAt[player] = nil
end

function MiningService.OnShutdown()
	for player in sessions do
		stop(player, "Shutdown")
	end
end

return MiningService
```

(`Names.Attr.Hp`, `Net`, `Result`, `Security`, `Log`, `Config`는 파일 위쪽에서 `require`한다. 발췌에서는 생략했다.)

**보상 정책**: `Config.Mining.REWARD_MODE = "LastHit"`. 마지막 타격자(=노드를 깨는 스윙의 주인)가 광석을 받는다. `NodeRecord.contributions`에 플레이어별 누적 피해를 항상 기록하므로 `"Proportional"`(기여도 분배) 등으로 바꿀 때 데이터 수집이 이미 끝나 있다(열린 질문 Q2).

### 5.5 서버 검사표 (스윙 직전, 그리고 `MineStart`)

| 검사 | 시점 | 기준 | 실패 시 |
|---|---|---|---|
| 스키마 | Net | `uint`, 인자 1개 | `BadArgs` 감점 2 |
| 레이트 | Net | 10 / 6 | 버림 + 감점 1 |
| 프로필 준비 | Net/서비스 | `getData ~= nil` | 무시 |
| 생존 | 시작·스윙 | 캐릭터·HRP 존재, `Health > 0` | `NotAlive` / 세션 `Dead` |
| 노드 존재·생존 | 시작·스윙 | `getNode(id)`, `alive` | `NoNode`(감점 0.2) / `NodeGone` |
| 존 해금·활성 | 시작 | `ZoneService.isUnlocked` | `ZoneLocked` |
| **거리** | 시작·**스윙마다** | HRP → 노드 경계 상자 최단 거리 ≤ `REACH_STUDS`(10) + `REACH_SLACK_STUDS`(3) | 시작은 `TooFar`(감점 2), 스윙은 `OutOfRange`(감점 없음, 정직한 이탈) |
| **스윙 간격** | 루프 | 서버가 발생시킴 + 전역 `lastSwingAt` | 우회 불가(검사 불필요) |
| 가방 여유 | 시작·스윙 | `canFit(노드 광석 무게)` | `BagFull` |
| 곡괭이 장착 | 시작·스윙 | `ToolService.isPickaxeEquipped`(시작 때는 자동 장착 시도) | `NotEquipped` |
| 킵얼라이브 | 매 스텝 | 마지막 신호로부터 ≤ `KEEPALIVE_TIMEOUT` | `Timeout` |

- **슬랙의 이유**: 서버 판정이 정확히 10스터드면 걸어서 멀어지는 정직한 플레이어(초당 16스터드 × 지연)가 경계에서 거부된다. 클라이언트는 10까지만 고르고 서버는 13까지 용인한다. 15분 테스트에서 체감을 보고 `REACH_SLACK_STUDS`만 조정한다(기획안의 10스터드는 클라이언트 선택 기준이자 서버 기본 기준이다).
- **거리 함수** (`Shared.Formulas`, 서버·클라이언트 공용):

```lua
--!strict
function Formulas.distanceToBox(point: Vector3, boxCFrame: CFrame, halfSize: Vector3): number
	local rel = boxCFrame:PointToObjectSpace(point)
	local clamped = Vector3.new(
		math.clamp(rel.X, -halfSize.X, halfSize.X),
		math.clamp(rel.Y, -halfSize.Y, halfSize.Y),
		math.clamp(rel.Z, -halfSize.Z, halfSize.Z)
	)
	return (rel - clamped).Magnitude
end
```

### 5.6 종료 사유와 경계 동작

세션이 끝나는 사유는 아래 문자열로 고정한다(`MineState`의 `reason`, 로그, 테스트가 같은 값을 쓴다).

| 사유 | 발생 | `MineState` 전송 | 비고 |
|---|---|---|---|
| `Released` | 클라이언트 `MineStop` | 안 보냄 | |
| `NodeBroken` | 내 스윙으로 노드 파괴 | 보냄 | 보상은 이미 지급됨 |
| `NodeGone` | 다른 사람이 깨뜨림/리스폰 전환 | 보냄 | |
| `OutOfRange` | 걸어서 벗어남 | 보냄 | |
| `BagFull` | 다음 광석이 안 들어감 | 보냄 | 시작 시점에 이미 가득이어도 같은 사유 |
| `NotEquipped` | 곡괭이 해제·삭제 | 보냄 | 시작 때는 서버가 자동 장착을 먼저 시도 |
| `Dead` | 사망·리셋·캐릭터 제거 | 보냄 | 가방은 프로필에 있어 유지(사망 페널티 없음) |
| `Timeout` | 킵얼라이브 5초 없음 | 보냄 | |
| `Error` | 스텝 중 예외 | 보냄 | 로그 `[ERR]` |
| `Leaving` | 퇴장 | 안 보냄 | `OnPlayerLeaving` |
| `Shutdown` | 서버 종료 | 보냄 | |

- **사망**: `OnCharacterRemoving` → `Dead`. 리스폰 후 새 캐릭터에서 `ToolService`가 곡괭이를 다시 만들고 장착한다. 세션은 이어지지 않는다(클라이언트가 눌림을 해제하고 다시 누른다).
- **Tool 해제(Unequip)**: `ToolService`가 `Tool.Unequipped`를 연결해 `MiningService.stopMining(player, "NotEquipped")`를 부른다. 클라이언트가 다시 `MineStart`를 보내면 서버가 자동 장착한다(핫바는 숨기므로 대부분 발생하지 않는다).
- **퇴장**: `OnPlayerLeaving`이 세션과 시계를 지운다. 노드는 채광자를 기억하지 않으므로(기여도는 `userId` 키) 남는 참조가 없다.
- **서버 종료**: `OnShutdown`이 모든 세션을 끝낸다. 이후 `Net`이 새 요청을 받지 않는다.

### 5.7 연출 (클라이언트 `MiningFeedback`, `NodeUi`)

| 사건 | 근거 | 연출 |
|---|---|---|
| 스윙 | 로컬 타이머 | 도구 슬래시 애니메이션 + 스윙 소리 |
| 타격 | `NodeHit`(근처 모든 플레이어에게) | 노드의 `HitPoint`(없으면 중심)에 불꽃, 타격음, 데미지 숫자(내 것은 크게, 남의 것은 작고 흐리게). 숫자는 이벤트의 `damage`(속성 변경은 한 프레임에 합쳐질 수 있어 쓰지 않는다) |
| HP 표시 | 노드 속성 `Hp`/`MaxHp` | `NodeUi`가 HP가 닳은 노드와 현재 타깃에 `Assets.Ui.NodeHpBar`를 붙이고 `GetAttributeChangedSignal`로 갱신. 가득 차면 숨김 |
| 파괴 | `NodeBroken` | 파편 파티클(`BreakDebris`, 등급에 따라 색·양), 파괴음 |
| **한 방(`oneHit=true`)** | `NodeBroken.oneHit` — 서버가 `hpBefore == maxHp`이고 `damage >= maxHp`일 때만 true | 기획안이 강조하라고 한 순간: 큰 파편 + `OneHitBurst` + 전용 효과음 + 큰 글씨 '한 방!'(`fx.one_hit`) + 약한 카메라 임펄스. 첫 한 방은 튜토리얼 보조 메시지로도 쓸 수 있다 |
| 광석 획득 | `OreGained` | 가방 아이콘 옆 '+1 돌 (1.0kg)' 팝업 |
| 가방 가득 | `MineState`(`BagFull`) | 토스트 + 가방 가득 화살표(속성 `BagFull`이 true인 동안 `ArrowController`가 상인 방향을 가리킴) |

- **저사양(`Settings.LowFx` 또는 `Platform.lowFx`)**: 파티클 `Rate`를 `LOW_FX_PARTICLE_SCALE`(0.3)배, 카메라 임펄스 없음, 남의 데미지 숫자 숨김. '한 방!' 글씨와 효과음은 유지한다(핵심 손맛).
- 연출 객체는 풀링한다(`NodeHpBar`, `DamageNumber`, 파티클 `Attachment`). 프레임마다 인스턴스를 만들고 지우지 않는다.

---

## 6. 광석 노드와 맵 계약

### 6.1 맵이 서버에 주는 것 (A9 → A4, CollectionService 태그 + 속성)

서버는 **태그와 속성만** 믿고 맵 구조(폴더 이름·깊이)에는 의존하지 않는다. 디자인팀은 빌드 스크립트(재실행 가능)에서 아래 계약을 지킨다. 이름은 `Config.Names.Tag`·`Attr` 상수와 같다.

| 인스턴스(권장 위치) | 클래스 | 태그 | 속성 | 규칙 |
|---|---|---|---|---|
| `Map.Zone1.Entrance.ZoneOrigin` | Part | `ZoneOrigin` | `Zone`=1 | 입구 중앙. **밴드 거리(입구 50 / 중층 130 / 심층 240)의 기준점.** 존당 정확히 1개. 서버가 부팅 때 `Transparency=1`, 충돌·쿼리·터치 끔 |
| `Map.Zone1.Entrance.Merchant` | Model | `Merchant` | `Zone`=1 | `PrimaryPart` 지정, `ModelStreamingMode=Persistent`. 카툰 상인. `ProximityPrompt`는 두지 않아도 된다(서버가 `SellPrompt`를 만든다. 디자인이 미리 두었으면 그것을 쓴다) |
| `Map.Zone1.Entrance.PlayerSpawns.*` | SpawnLocation | `PlayerSpawn` | `Zone`=1 | `Neutral=true`, `Duration=0`. 상인에서 12~20스터드 이내. **8개 이상**(서버 8명) 서로 겹치지 않게 |
| `Map.Zone1.OreSpawns.*` | Part | `OreSpawn` | `Zone`(number), `Band`(`"Entrance"`/`"Mid"`/`"Deep"`), 선택 `Grade`(1~3 강제), 선택 `Variant`(string) | **노드가 놓일 바닥 위치와 방향**(CFrame). 서버가 부팅 때 `Transparency=1`, 충돌·쿼리·터치 끔. 노드 사이 최소 5스터드 |
| `Map.Zone1.TutorialTargets.*` | Part | `TutorialTarget` | `Key`(string): `"DeepBand"` | 튜토리얼 화살표 목표. 서버가 위치를 읽어 클라이언트에 좌표로 보낸다 |
| `Map.Hub.PortalStub_Zone2` | Part/Model | `PortalStub` | `Zone`=2 | 'Zone 2 사막 협곡 — 400코인(준비 중)' 표지. 이번 주 P1. 코인의 다음 목표를 보여 주는 용도 |
| `Map.Zone1.Entrance.ShopStation` | Model | `ShopStation` | `Zone`=1 | 선택. `Config.Shop.REQUIRE_NEARBY=true`일 때만 서버가 거리를 요구한다 |

**권장 슬롯 수(시작값)**: 입구 60 / 중층 50 / 심층 60. 근거: 필요한 슬롯 ≈ 동시 채광 인원 × 초당 채굴 노드 수 × 리스폰 초. 곡괭이 2단계로 돌을 1초에 하나씩 캐는 8명이 약 35% 시간만 채광한다고 보면 일반 노드가 약 42개 이상 필요하다(15초 리스폰). 희귀(60초 리스폰)는 훨씬 많은 슬롯이 필요하다. 15분 테스트에서 '노드가 없어 기다린 시간'을 재고 조정한다(맵 작업, A9). 서버 상한은 `Config.Nodes.MAX_NODES`(400).

**검증(`BootCheck`)**: 존당 `ZoneOrigin` 1개, `Merchant` ≥ 1, `PlayerSpawn` ≥ 8, 밴드별 `OreSpawn` ≥ 1, 속성 타입·허용 값 위반, 스폰 간 최소 간격 위반, 밴드 거리 편차(입구 50±20, 중층 130±30, 심층 240±40는 **경고**)를 표로 출력한다. 위반 슬롯은 건너뛰고 나머지는 계속한다.

### 6.2 노드 템플릿 계약 (A9 → A4)

위치: `ReplicatedStorage.Assets.OreNodes.<OreId>`(이번 주 `Stone`, `Coal`, `Copper`). 변형은 `<OreId>_2`, `<OreId>_3`처럼 뒤에 `_숫자`를 붙인다(서버가 `^<OreId>(_%d+)?$`로 모아 슬롯 시드로 고른다).

| 항목 | 규칙 |
|---|---|
| 종류 | `Model` |
| `PrimaryPart` | 이름 `Core`인 Part. 충돌·광선의 대리 몸체: `Anchored=true`, `CanCollide=true`, `CanQuery=true`, `CanTouch=false` |
| 그 외 모든 BasePart | `Anchored=true`, `CanCollide=false`, `CanTouch=false`, `CanQuery=true`. 용접 불필요 |
| 피벗 | **바닥 중심**(Y = 바닥). 스폰 Part의 CFrame에 그대로 `PivotTo`한다 |
| 스트리밍 | `ModelStreamingMode=Atomic` |
| 크기 | 경계 상자 한 변 ≤ 8, 높이 ≤ 6 스터드(10스터드 사거리 안에서 둘러싸기 쉽게). 부품 수 ≤ 16 권장 |
| 금지 | `Script`/`LocalScript`/`ModuleScript`, `Sound`, `Highlight`, `ForceField`, `Humanoid`. 효과는 `Assets.Fx`가 맡는다. (`Highlight`는 동시 렌더 수 제한이 있어 노드 수십 개에 쓸 수 없다) |
| 선택 | `Attachment` `HitPoint`(타격 효과 위치, `Core` 아래) |
| 시각 속성(선택) | `Radius`(number). **서버 판정에는 쓰지 않는다**(서버는 경계 상자를 쓴다) |

서버가 스폰할 때 더하는 것: 이름 `Node_<id>`, 태그 `OreNode`, 속성(6.5절). 템플릿 자체에는 태그·속성을 넣지 않는다(`ReplicatedStorage`의 원본이 클라이언트 쿼리에 섞이지 않게).

### 6.3 밴드 구성과 슬롯 배정 (기획안 '깊이 선택')

`Config.Bands`(A3):

| 밴드 | 원점에서 거리 | 일반 | 고급 | 희귀 |
|---|---|---|---|---|
| `Entrance`(입구) | 50 | 100% | 0% | 0% |
| `Mid`(중층) | 130 | 60% | 40% | 0% |
| `Deep`(심층) | 240 | 40% | 35% | 25% |

- 존 1의 등급별 광석: 일반=`Stone`(돌), 고급=`Coal`(석탄), 희귀=`Copper`(구리). `Config.Ores.byZoneGrade[zone][grade]`로 찾는다.
- **슬롯 배정은 부팅 때 한 번**, 서버 수명 동안 고정한다(리스폰 후에도 같은 등급). 비율을 확률이 아니라 **개수**로 보장하기 위해 최대 잔여법을 쓴다.

```lua
--!strict
-- NodeService: (존, 밴드) 안의 n개 슬롯에 등급을 배정한다. forced[슬롯 번호] = 등급(맵이 Grade 속성으로 강제한 슬롯)
local function allocateGrades(n: number, shares: { number }, forced: { [number]: number }, rng: Random): { number }
	local counts: { number } = {}
	local fractions: { { grade: number, frac: number } } = {}
	local assigned = 0
	for grade, share in shares do
		local exact = n * share
		counts[grade] = math.floor(exact + Config.Nodes.SHARE_EPSILON)
		assigned += counts[grade]
		table.insert(fractions, { grade = grade, frac = exact - counts[grade] })
	end
	table.sort(fractions, function(a, b)
		return a.frac > b.frac
	end)
	for _, entry in fractions do
		if assigned >= n then
			break
		end
		if shares[entry.grade] > 0 then -- 비율 0인 등급에는 나머지를 주지 않는다
			counts[entry.grade] += 1
			assigned += 1
		end
	end
	for _, grade in forced do -- 강제 슬롯은 해당 등급 개수에서 먼저 차감
		counts[grade] = math.max(0, (counts[grade] or 0) - 1)
	end
	local pool: { number } = {}
	for grade, count in counts do
		for _ = 1, count do
			table.insert(pool, grade)
		end
	end
	for i = #pool, 2, -1 do -- 피셔-예이츠 셔플(시드 고정 가능)
		local j = rng:NextInteger(1, i)
		pool[i], pool[j] = pool[j], pool[i]
	end
	local result: { number } = {}
	local cursor = 0
	for slot = 1, n do
		if forced[slot] then
			result[slot] = forced[slot]
		else
			cursor += 1
			result[slot] = pool[cursor] or 1
		end
	end
	return result
end
```

- RNG 시드: Studio는 `Config.Nodes.LAYOUT_SEED_STUDIO`(고정, 재현 가능), 라이브는 `os.time()`(서버마다 배치가 다르다).
- 등급 정의 `Config.Ores.Grades`(기획안): 일반(가치 ×1, HP ×1, 무게 ×1, 리스폰 15초), 고급(×3, ×3.5, ×1.2, 30초), 희귀(×8, ×10, ×1.5, 60초). 광석 표는 이 배율과 일치해야 하며 `Suites.ConfigSuite`가 `balance.py`의 `ore()` 공식과 대조한다.

### 6.4 스폰·리스폰 (`NodeService`)

**부팅(`Start`)**
1. 컨테이너 `Workspace.Nodes`(+ 존별 `Zone<N>` 폴더)를 만든다.
2. `CollectionService:GetTagged("OreSpawn")`를 읽어 속성을 검증한다(잘못된 것은 `BootCheck` 표에 기록하고 건너뜀). 스폰 Part는 서버가 숨긴다.
3. (존, 밴드)별로 6.3절 규칙으로 등급을 배정하고 `Config.Ores.byZoneGrade`로 광석 ID를 정한다 → 슬롯 목록 확정.
4. 프레임당 `SPAWN_BATCH`(20)개씩 스폰한다(`task.wait()`로 양보, 서버 시작 시 스파이크 방지).

**스폰(슬롯 → 인스턴스)**: 템플릿(변형 포함) `Clone` → `PivotTo(spawn.CFrame)` → `GetBoundingBox`로 `cframe`·`halfSize` 계산 → 속성 설정(`NodeId`=증가 ID, `OreId`, `Grade`, `Zone`, `Band`, `Hp`=`MaxHp`=광석 HP) → 태그 `OreNode` → 이름 `Node_<id>` → **마지막에** 부모를 `Workspace.Nodes.Zone<N>`으로(복제가 속성·태그와 함께 원자적으로 나가도록).

**피해(`damageNode(nodeId, amount, source)`)**
```
hpBefore = node.hp
applied  = min(amount, hpBefore) ; hpAfter = max(0, hpBefore - amount)
contributions[userId] += applied
node.hp = hpAfter ; instance:SetAttribute("Hp", hpAfter)
broke    = (hpAfter <= 0)
oneHit   = broke and hpBefore == node.maxHp and amount >= node.maxHp    -- 한 방: 건드리지 않은 노드를 한 번에
```
**파괴 시**: `alive=false` → `Net.fireNear(position, HIT_BROADCAST_RADIUS, "NodeBroken", id, position, oreId, grade, oneHit, byUserId)` → `instance:Destroy()` → `respawnAt = os.clock() + Grades[grade].RespawnSeconds`(**일반 15 / 고급 30 / 희귀 60초**) → `onBroken:Fire(node, source, oneHit)`. 같은 ID로 오는 늦은 `MineStart`가 빨리 거부되도록 파괴된 기록은 리스폰까지 `nodesById`에 남기되 `alive=false`다.

**리스폰**: `Heartbeat`에서 `RESPAWN_TICK`(0.25초)마다 대기 목록을 검사한다. 시간이 됐으면: 노드 위치 반경(`halfSize` 크기 + `RESPAWN_BLOCK_RADIUS` 3스터드) 안에 플레이어가 있으면 `RESPAWN_RETRY`(1초) 뒤로 미룬다(최대 `RESPAWN_MAX_DEFER`(10초) 누적, 이후엔 스폰). 스폰은 새 `NodeId`를 받는다(ID 재사용 없음, T12).

**조회 API**: `getNode(id)`, `distanceTo(node, position)`(`Formulas.distanceToBox`), `findNearest(position, filter)`(튜토리얼용, 선형 탐색), `debugRespawnAll()`(Studio 전용).

### 6.5 클라이언트가 보는 노드 (복제)

노드 `Model` 속성(서버만 쓴다):

| 속성 | 타입 | 내용 |
|---|---|---|
| `NodeId` | number | 서버 증가 ID. `MineStart`의 인자 |
| `OreId` | string | `"Stone"` 등 |
| `Grade` | number | 1~3 |
| `Zone` | number | 존 번호 |
| `Band` | string | 밴드 ID |
| `Hp` / `MaxHp` | number | 현재·최대 HP. 클라이언트 HP 바의 원천 |

- 속성은 **늦게 들어온 클라이언트도 현재값을 읽고**, 스트리밍으로 노드가 들어올 때 최신 값이 함께 온다. 그래서 HP는 이벤트가 아니라 속성이다(D7).
- 한 프레임의 여러 변경은 마지막 값으로 합쳐질 수 있다. 정확한 타격 숫자는 `NodeHit`로 받는다.
- 노드가 깨지면 인스턴스가 제거되므로 클라이언트는 `NodeRegistry`의 제거 시그널로 정리한다.

---

## 7. 가방과 이동

### 7.1 가방 (`BagService`)

- **내용**: `data.Bag.Ore[oreId] = 정수 개수`. 무게·가치는 저장하지 않고 `Config.Ores`로 계산한다(설정이 바뀌면 자동으로 따라간다).
- **용량(kg)** = `Config.Bags.Tiers[tier].CapacityKg × (1 + Σ 보너스)`, `CAPACITY_DECIMALS`(1) 자리 반올림. 보너스는 `registerCapacityBonus(name, fn)`로 등록한 값의 **합**이다(기획안: '가방 용량 × (1 + 장착 펫 보너스 합 + 가방 패스 50%)'). 이번 주 등록자 없음. 후속 단계 등록 예정: `Pets`, `BagPass`, `RebirthBigPouch`, `Codex`.
- **적재량(kg)** = Σ 개수 × `WeightKg`. 비교는 `EPSILON`(1e-6) 여유로 한다(부동소수 오차).
- `canFit(w)`: `load + w <= capacity + EPSILON`. 채광은 **다음 광석이 들어가지 않으면** 멈춘다(`BagFull`): 가방이 가득 찬 상태는 무게가 정확히 용량일 때만이 아니라 '남은 용량 < 그 노드 광석 무게'다. 예: 13kg 가방에서 석탄(1.2kg) 10개 = 12kg이면 석탄 노드는 막히고 돌(1.0kg) 노드는 계속 캘 수 있다. 시뮬레이터(`n = floor(cap/w)`)와 같은 규칙이다.
- `isFull(player, zone)`: 남은 용량이 **그 존에서 가장 가벼운 광석**보다 작으면 참(존 1 = 돌 1.0kg). 속성 `BagFull`과 가득 참 화살표·알림의 근거다.
- `addOre`: 오래된 광석 ID·0 이하 개수·정수 아님은 거부(false). 부분 추가 없음(전부 또는 아무것도).
- `takeAll`: 복사본을 돌려주고 가방을 비운다. 판매에서 한 번에 호출(양보 없음).
- `refresh(player)`: 용량·적재량을 다시 계산해 `BagLoad`·`BagCapacity`·`BagFull` 속성, `StateDelta`(`bag.ore`), `MovementService.refresh`를 일으킨다. 변경이 있는 모든 함수가 끝에서 호출한다.
- **사망**: `Config.BagRules.DEATH_DROPS_BAG=false`(가방 유지). 규칙 변경 훅만 둔다.
- 용량이 설정 변경으로 현재 적재량보다 작아져도 광석을 지우지 않는다(`BagFull`일 뿐, 판매는 가능).

### 7.2 이동: 서버 소유 WalkSpeed와 1초 속도 검사 (`MovementService`)

**WalkSpeed 공식(기획안 그대로, 서버에서만 적용)**

```
WalkSpeed = (16 + 28 · SPD/(SPD+100)) · (1 − P · load/capacity),   P = 0.5 · 50/(50 + STR)
```

```lua
--!strict
-- RS.Shared.Formulas.walkSpeed — 서버(적용)와 클라이언트(HUD 미리보기)가 같은 함수를 쓴다
function Formulas.walkSpeed(str: number, spd: number, load: number, capacity: number): number
	local M = Config.Movement
	local base = M.BASE_WALKSPEED + M.SPD_BONUS_MAX * spd / (spd + M.SPD_HALF)
	local penalty = M.LOAD_PENALTY_MAX * M.STR_HALF / (M.STR_HALF + str)
	local ratio = if capacity > 0 then math.clamp(load / capacity, 0, 1) else 0
	return base * (1 - penalty * ratio)
end
```

- **이번 주 STR = SPD = 0**(`StatsService`가 `Config.Stats.WEEK1_STR_LEVEL`, `WEEK1_SPD_LEVEL`=0을 돌려준다). 빈 가방 16, 가득 찬 가방 8(−50%). 기획안 표의 '근력 Lv 1 → 49%'는 레벨 1부터 시작하는 시뮬레이터 기준이고, 이번 주는 지시대로 0이다(열린 질문 Q1).
- **적용 시점**: `OnCharacterReady`, `BagService.refresh`, 스탯 변경(2단계). 서버가 `humanoid.WalkSpeed = Formulas.walkSpeed(...)`를 쓴다. `StarterPlayer.CharacterWalkSpeed`(16)는 서버가 덮어쓴다.
- **소유권 가드**: `Humanoid:GetPropertyChangedSignal("WalkSpeed")`에서 서버가 정한 값과 다르면 되돌리고 경고한다(다른 서버 스크립트가 건드리는 사고 방지. 클라이언트 변경은 서버로 복제되지 않으므로 이 가드의 대상이 아니다).

**1초 속도 검사** — 목적: 클라이언트가 자기 WalkSpeed를 올리거나 무게 감속을 무시하거나 CFrame을 옮기는 것을 막는다. 클라이언트의 변조는 서버 속성에 안 나타나므로 **위치 변화**로 잡는다.

| 상수(`Config.Movement`) | 값 | 의미 |
|---|---|---|
| `CHECK_INTERVAL` | 1.0 | 검사 주기(초). 기획안 '1초마다' |
| `TOLERANCE_RATIO` | 1.2 | 허용 속도 비율. 기획안 '120%' |
| `WINDOW_SAMPLES` | 3 | 누적 창 길이(표본 간격 수) = 3초 |
| `SLACK_STUDS` | 1.5 | 위치 복제 오차 여유 |
| `TELEPORT_RATIO` | 3 | 1초 창 한도의 3배를 넘으면 순간이동으로 즉시 판정 |
| `AIRBORNE_RATIO` | 2.0 | 공중일 때 한도 배율(낙하·점프 관성) |
| `MAX_AIR_SECONDS` | 8 | 연속 공중 시간 상한(부양 방지) |
| `RESPAWN_GRACE_SECONDS` | 3 | 스폰 직후 유예 |
| `TELEPORT_GRACE_SECONDS` | 2 | 서버 텔레포트 직후 유예 |
| `REVERT_GRACE_SECONDS` | 1 | 되돌린 직후 유예 |
| `MIN_DT` | 0.2 | 표본 간격이 이보다 짧으면 건너뜀 |

알고리즘(플레이어별, 서버 단일 `Heartbeat` 누적기가 `CHECK_INTERVAL`마다 호출, 플레이어마다 `pcall`):
1. 캐릭터 없음·`Health <= 0`이면 표본을 비우고 건너뛴다.
2. 유예 중(`now < graceUntil`)이면 표본을 현재 위치로 다시 시작하고 건너뛴다.
3. **수평 거리만** 쓴다(Y 무시 → 낙하가 오탐을 내지 않는다). 표본에는 그 간격 동안 서버가 부여한 **최대 허용 속도**(`peakAllowed`)를 기록한다(판매로 속도가 오르는 순간 오탐 방지).
4. 1초 창: `limit1 = peak × TOLERANCE_RATIO × (공중이면 AIRBORNE_RATIO) × dt + SLACK`. 누적 창(최근 `WINDOW_SAMPLES` 간격): `limitN`을 같은 방식으로.
5. **위반 = (flat1 > limit1 AND flatN > limitN) OR flat1 > limit1 × TELEPORT_RATIO.** 지연 스파이크로 한 번 몰려 도착한 이동은 누적 창에서 평균이 정상이라 통과한다. 순간이동 급 점프는 즉시 걸린다.
6. 위반: `HumanoidRootPart.CFrame = lastGood`, 속도 0, 표본 초기화, `REVERT_GRACE` 부여, `Security.strike("Speed"|"Teleport")`. 위반이 아니고 지상이면 `lastGood`를 갱신한다.
7. 공중 시간: `Humanoid.FloorMaterial == Air`가 `MAX_AIR_SECONDS`를 넘으면 `lastGood`로 되돌리고 `Security.strike("Air")`.

```lua
--!strict
-- MovementService: 검사 한 번 (핵심 부분)
type Sample = { t: number, pos: Vector3, allowed: number }
type State = { samples: { Sample }, peakAllowed: number, currentAllowed: number, graceUntil: number, lastGood: CFrame?, airSince: number? }

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function check(player: Player, st: State, now: number)
	local parts = S.PlayerService.getParts(player)
	if parts == nil or parts.humanoid.Health <= 0 then
		st.samples = {}
		return
	end
	local cfg = Config.Movement
	local pos = parts.root.Position
	local airborne = parts.humanoid.FloorMaterial == Enum.Material.Air
	local sample: Sample = { t = now, pos = pos, allowed = st.peakAllowed }
	st.peakAllowed = st.currentAllowed -- 다음 간격의 최대치를 새로 센다

	if now < st.graceUntil then
		st.samples = { sample }
		st.lastGood = parts.root.CFrame
		return
	end
	table.insert(st.samples, sample)
	while #st.samples > cfg.WINDOW_SAMPLES + 1 do
		table.remove(st.samples, 1)
	end

	local violation: string? = nil
	local count = #st.samples
	if count >= 2 then
		local previous = st.samples[count - 1]
		local oldest = st.samples[1]
		local dt1 = now - previous.t
		if dt1 >= cfg.MIN_DT then
			local ratio = cfg.TOLERANCE_RATIO * (if airborne then cfg.AIRBORNE_RATIO else 1)
			local peakWindow = 0
			for _, s in st.samples do
				peakWindow = math.max(peakWindow, s.allowed)
			end
			local flat1 = flatDistance(pos, previous.pos)
			local flatN = flatDistance(pos, oldest.pos)
			local limit1 = sample.allowed * ratio * dt1 + cfg.SLACK_STUDS
			local limitN = peakWindow * ratio * (now - oldest.t) + cfg.SLACK_STUDS
			if flat1 > limit1 * cfg.TELEPORT_RATIO then
				violation = "Teleport"
			elseif flat1 > limit1 and flatN > limitN then
				violation = "Speed"
			end
		end
	end

	if airborne then
		st.airSince = st.airSince or now
		if now - st.airSince > cfg.MAX_AIR_SECONDS then
			violation = violation or "Air"
		end
	else
		st.airSince = nil
	end

	if violation ~= nil then
		if st.lastGood then
			parts.root.CFrame = st.lastGood
			parts.root.AssemblyLinearVelocity = Vector3.zero
		end
		st.samples = {}
		st.airSince = nil
		st.graceUntil = now + cfg.REVERT_GRACE_SECONDS
		Security.strike(player, violation)
	elseif not airborne then
		st.lastGood = parts.root.CFrame
	end
end
```

- **서버 텔레포트는 반드시 `MovementService.teleport(player, cf)`** — CFrame 설정, 표본 초기화, `TELEPORT_GRACE_SECONDS` 유예, `lastGood` 갱신을 한 번에 한다. 다른 서비스가 `PivotTo`/`CFrame`을 직접 쓰는 것은 금지다(코드 리뷰 항목, `Suites.OwnershipSuite`가 `PivotTo(`·`.CFrame =`을 검색해 경고).
- 리스폰: `OnCharacterReady`가 `RESPAWN_GRACE_SECONDS` 유예를 준다. 접속 직후 첫 표본은 기준점만 만든다.
- 오탐 완화 요약: ① 수평만, ② 최대 허용 속도, ③ 3초 누적 창 AND, ④ 공중 배율, ⑤ 유예 3종, ⑥ 점수 감쇠, ⑦ 15분 테스트는 킥 없음(D16).
- **무게 감속 우회 방지**: 클라이언트가 가득 찬 가방(허용 8)에서 16으로 달리면 `limit1 = 8×1.2 + 1.5 = 11.1` 대비 16이라 3초 누적에서 걸린다.

---

## 8. 판매, 상점, 곡괭이 Tool, UI 계약

### 8.1 판매 (`SellService`) — 입구 상인 `ProximityPrompt`

**프롬프트**: `Start`에서 `Merchant` 태그 인스턴스(및 `GetInstanceAddedSignal`)마다 `SellPrompt`를 찾고 없으면 `PrimaryPart` 아래에 만든다. 판매는 리모트가 아니라 **서버가 소유한 `ProximityPrompt.Triggered`**로 받는다.

| 속성 | 값(`Config.Sell`) |
|---|---|
| `HoldDuration` | `HOLD_SECONDS` = 0(즉시) |
| `MaxActivationDistance` | `PROMPT_DISTANCE` = 10 |
| `RequiresLineOfSight` | false |
| `Exclusivity` | `OnePerButton` |
| `KeyboardKeyCode` / `GamepadKeyCode` | `E` / `ButtonX`. 터치는 탭 |
| 속성 `ActionKey`·`ObjectKey` | `prompt.sell.action`·`prompt.sell.object` — 클라이언트 `PromptLocalizer`가 `ProximityPromptService.PromptShown`에서 로컬 텍스트를 언어에 맞게 바꾼다(서버 텍스트는 한국어 기본값) |

**서버 판정(`SellService.sell(player, merchant)`)** — 한 번의 무양보 구간:

1. `TxGuard.run(player, "sell", …)` — 재진입 거부(`Busy`). 쿨다운 `COOLDOWN_SECONDS`(0.4).
2. 프로필 준비·생존. `merchant`가 `Merchant` 태그를 가졌고 Workspace 안에 있는지.
3. **거리**: HRP ~ 상인 `PrimaryPart` 경계 상자 ≤ `MAX_DISTANCE_STUDS`(14 = 프롬프트 10 + 슬랙 4). 프롬프트가 이미 거리를 보지만 서버가 한 번 더 본다.
4. 존: 상인의 `Zone` 속성 → `ZoneService.isUnlocked`.
5. 내용: `BagService.peek` → 비었으면 토스트 `toast.nothing_to_sell`, `NothingToSell`.
6. 계산: `base = Σ 개수 × Config.Ores.byId[oreId].Value`(`Formulas.sellBase`). `multiplier`는 아래 파이프라인. `total = round(base × multiplier)`(`Config.Economy.SALE_ROUNDING`).
7. 변경: `BagService.takeAll` → `EconomyService.add(player, total, "Sell", …)` → `Stats.SalesCount += 1`. **이 사이에 양보가 없다.**
8. 알림: `Sold` 이벤트(요약), `Toast`, `TutorialService.notify("Sold")`. 저장은 자동 저장에 맡긴다.

**배율 파이프라인 — 후속 단계가 끼우는 자리**

기획안·시뮬레이터(`sim/balance.py`)의 합성 규칙: 판매 배율 = 제공자 인자들의 **곱**이고, 한 제공자 안의 '더하기'는 그 제공자가 스스로 계산한다(집은 `1 + 보너스`, 환생은 `1 + 0.3★ + 0.02 × 상인 흥정 레벨`).

```lua
--!strict
-- SellService (배율 파이프라인)
type SellContext = { zone: number, merchant: Instance, baseTotal: number }
local multipliers: { { name: string, order: number, fn: (Player, SellContext) -> number } } = {}

function SellService.registerMultiplier(name: string, order: number, fn: (Player, SellContext) -> number)
	table.insert(multipliers, { name = name, order = order, fn = fn })
	table.sort(multipliers, function(a, b)
		return a.order < b.order
	end)
end

local function computeMultiplier(player: Player, ctx: SellContext): (number, { [string]: number })
	local total = 1
	local breakdown: { [string]: number } = {}
	for _, provider in multipliers do
		local ok, factor = pcall(provider.fn, player, ctx)
		if ok and type(factor) == "number" and factor == factor and factor >= 0 and factor <= Config.Sell.MAX_FACTOR then
			total *= factor
			breakdown[provider.name] = factor
		else
			Log.error("Sell", "배율 제공자 오류 — 무시", { name = provider.name }) -- 한 제공자의 오류가 판매를 막지 않는다
		end
	end
	return math.min(total, Config.Sell.MAX_TOTAL_MULTIPLIER), breakdown
end
```

이번 주 등록자는 없다(배율 1). **예약된 제공자**(이름과 순서를 미리 정해 둔다):

| 이름 | 순서 | 계산 | 근거(기획안) | 단계 |
|---|---|---|---|---|
| `House` | 10 | `1 + 집 판매 보너스(0~0.40)` | 집 표 '판매 보너스' | 2 |
| `Vip` | 20 | VIP 패스 보유 시 `1.2` | 'VIP: 판매 +20%' | 2 |
| `Pass2x` | 30 | 2배 코인 패스 보유 시 `2` | '2배 코인: 판매 코인 ×2' | 2 |
| `Rebirth` | 40 | `1 + 0.3 × ★ + 0.02 × 상인 흥정 레벨` | '배율은 1 + 0.3 × ★' + 토큰 노드 | 2 |
| `Boost` | 50 | 코인 부스트 활성 시 `2` | '코인 부스트: 30분간 코인 ×2' | 2 |
| `Group` | 60 | 그룹·좋아요 보상 수령 시 `1.05` | '판매 +5% 영구' | 3 |

패스 보유 여부는 접속 시 `MarketplaceService:UserOwnsGamePassAsync`를 한 번 호출해 세션 캐시에 두고(2단계 `PurchaseService`), 제공자 함수는 캐시만 읽는다. 제공자 함수 안에서 양보하는 호출을 하지 않는다(P4).

### 8.2 상점 (`ShopService`) — 곡괭이·가방 구매

- **접근**: HUD `ShopButton`으로 어디서나 연다(`Config.Shop.REQUIRE_NEARBY=false`). 집이 생기면 `true`로 바꾸고 `ShopStation` 태그 근처 검사가 켜진다(서버가 같은 함수를 이미 갖고 있다). 서버 판정은 위치와 무관하게 코인·순서·해금만 본다.
- **리모트**: `ShopBuy(category, tier)` RemoteFunction.
- **규칙**(검사 순서 = 코드 순서):

| # | 검사 | 실패 | 감점 |
|---|---|---|---|
| 1 | `TxGuard` 재진입 | `Busy` | 0 |
| 2 | `tier`가 정의 범위 `1..#Tiers` | `BadArgs` | `ShopBadTier` 2 |
| 3 | `tier <= 현재 단계`(이미 보유) | `WrongOrder` | 0(오래된 UI 상태일 수 있다) |
| 4 | `tier ~= 현재 + 1`(건너뛰기) | `WrongOrder` | `ShopOrder` 0.5 |
| 5 | 존 활성(`ZoneService.isEnabled(def.UnlockZone)`) | `Disabled`('준비 중') | 0 |
| 6 | 존 해금(`isUnlocked`) | `ZoneLocked` | 0 |
| 7 | `REQUIRE_NEARBY`이면 `ShopStation` 거리 | `TooFar` | 0 |
| 8 | `EconomyService.spend(price)` 원자적 | `NotEnoughCoins` | 0 |

- **적용**(검사 8 이후 양보 없음): `Gear.PickaxeTier`/`Gear.BagTier = tier` → 곡괭이면 `ToolService.rebuildPickaxe`, 가방이면 `BagService.refresh`(용량·WalkSpeed) → 속성 `PickaxeTier`/`BagTier` → `TutorialService.notify("Purchased", {category, tier})` → `DataService.requestSave(player, "Shop")` → 분석 퍼널(`purchase_success`) → `Result.ok({ tier = tier, coins = 잔액 })`.
- **장착 규칙**: 이번 주 곡괭이는 `Gear.PickaxeTier`가 곧 장착 단계다(구매 = 자동 장착). 2단계에서 가챠 곡괭이는 외형+배율이므로 `Gear.PickaxeSkinId`를 따로 장착한다(`ShopEquip`/`PickaxeEquip` 리모트 예약). 상점 단계는 그대로 데미지의 바탕이다.
- **시작 상태**(새 프로필): `Gear.PickaxeTier = 1`(낡은 곡괭이: 데미지 4, 스윙 0.50초), `Gear.BagTier = 1`(작은 주머니 10kg), `Coins = Config.Economy.START_COINS`(0), 가방 비어 있음, 튜토리얼 1단계. 첫 스폰에서 `ToolService`가 곡괭이 Tool을 만들어 지급·자동 장착한다. 펫은 이번 주에 없다(기획안의 '튜토리얼 펫 1마리'는 2단계, 열린 질문 Q17).
- **이번 주 구매 가능**: 곡괭이 2단계(25코인), 가방 2단계(15)·3단계(80). 곡괭이 3단계부터는 해금 존 2 → `Disabled`로 'Zone 2 해금 후' 표시.
- **UI 데이터**: `ShopController`는 `Config`와 속성(`PickaxeTier`, `BagTier`, `Coins`, `MaxZone`)만으로 목록과 버튼 상태(구매 가능/코인 부족/잠김/보유 중)를 그린다. 서버 호출은 구매 버튼뿐이다. `Telemetry`로 상점 열림·닫힘·항목 조회를 알려 퍼널(10.1절)을 만든다.

```lua
--!strict
-- ShopService.buy (핵심)
function ShopService.buy(player: Player, category: string, tier: number): any
	return TxGuard.run(player, "shop", function()
		local data = S.DataService.getData(player)
		if data == nil then
			return Result.fail("NotLoaded")
		end
		local isPickaxe = category == "Pickaxe"
		local tiers = if isPickaxe then Config.Pickaxes.Tiers else Config.Bags.Tiers
		local key = if isPickaxe then "PickaxeTier" else "BagTier"
		local current: number = data.Gear[key]
		local def = tiers[tier]
		if def == nil then
			Security.strike(player, "ShopBadTier")
			return Result.fail("BadArgs")
		end
		if tier <= current then
			return Result.fail("WrongOrder")
		end
		if tier ~= current + 1 then
			Security.strike(player, "ShopOrder")
			return Result.fail("WrongOrder")
		end
		if not S.ZoneService.isEnabled(def.UnlockZone) then
			return Result.fail("Disabled")
		end
		if not S.ZoneService.isUnlocked(player, def.UnlockZone) then
			return Result.fail("ZoneLocked")
		end
		local paid = S.EconomyService.spend(player, def.Price, "Shop", { category = category, tier = tier })
		if not paid.ok then
			return paid
		end
		data.Gear[key] = tier -- 여기부터 끝까지 양보 없음
		if isPickaxe then
			S.ToolService.rebuildPickaxe(player)
			S.StateService.setAttr(player, Names.Attr.PickaxeTier, tier)
		else
			S.BagService.refresh(player)
			S.StateService.setAttr(player, Names.Attr.BagTier, tier)
		end
		S.TutorialService.notify(player, "Purchased", { category = category, tier = tier })
		S.DataService.requestSave(player, "Shop")
		return Result.ok({ tier = tier, coins = S.EconomyService.getCoins(player) })
	end)
end
```

### 8.3 곡괭이 Tool (`ToolService`)과 템플릿 계약

**템플릿 계약(A9 → A6)**: `ServerStorage.Assets.Pickaxes.Pickaxe_<NN>`(NN = 두 자리 단계, 이번 주 `01`, `02`).

| 항목 | 규칙 |
|---|---|
| 종류 | `Model`, `PrimaryPart = Handle`(손잡이 Part, 이름 `Handle`) |
| 파트 상태 | 빌드 상태 그대로 `Anchored=true`여도 된다(**용접은 ToolService가 한다**. 아트 레퍼런스 곡괭이가 용접 없이 앵커라는 것을 확인했다). 부품 수 ≤ 40 |
| 크기 | 속성 `DisplayScale`(number, 기본 1). 아트 레퍼런스처럼 진열용 2배면 `2` → ToolService가 `1/DisplayScale`로 `ScaleTo`해 손에 들 크기로 만든다 |
| 쥐는 자세 | 속성 `GripCFrame`(CFrame) → `Tool.Grip`. 없으면 `Config.Shop.DEFAULT_GRIP`(임시값, 디자인이 Studio에서 확정) |
| 효과 | 고단계 곡괭이의 파티클은 `Handle` 아래 `Attachment` + `ParticleEmitter`(≤ 2개). 모바일 성능에 맞춘 감량은 클라이언트가 `LowFx`로 처리 |
| 금지 | `Script`/`LocalScript`, `Sound`, `Highlight`(수 제한), `Humanoid` |

**제작 절차**(`buildTool(player, tier)`):
1. `ServerStorage.Assets.Pickaxes[def.Template]`를 `Clone`. 없으면 `Log.error`하고 `nil`(구매는 이미 끝났으므로 다음 스폰에 재시도, 상태는 데이터에 있다).
2. `DisplayScale`이 1이 아니면 `Model:ScaleTo(1 / DisplayScale)`.
3. `Instance.new("Tool")`: `Name = "Pickaxe"`, `RequiresHandle = true`, `CanBeDropped = false`, `Grip = GripCFrame`. 속성 `PickaxeTier = tier`, `OwnerUserId`.
4. `Handle`을 Tool의 직접 자식으로 옮기고, 나머지 모든 BasePart는 `Anchored=false`, `CanCollide=false`, `CanQuery=false`, `CanTouch=false`, `Massless=true`로 바꾼 뒤 **`Weld`로 `Handle`에 묶는다**: `Part0 = Handle`, `Part1 = part`, `C0 = Handle.CFrame:Inverse() * part.CFrame`, `C1 = CFrame.identity`. (`WeldConstraint`의 상대 오프셋은 Workspace 밖에서 불확실할 수 있어 명시적 `Weld`를 쓴다.) 비BasePart 자식(`Attachment`, `ParticleEmitter`)은 부모 파트와 함께 옮긴다.
5. `Tool.Parent = player.Backpack`.

**수명주기**
- `OnCharacterReady`: 기존 곡괭이 Tool(Backpack·Character)을 지우고 `rebuildPickaxe` → `Humanoid:EquipTool`. (리스폰 때 Backpack이 새로 만들어지므로 매 스폰마다 지급한다.)
- `Tool.Unequipped`: `MiningService.stopMining(player, "NotEquipped")`.
- `ensurePickaxeEquipped`: Tool이 없으면 만들고, 장착되지 않았으면 `EquipTool`. 결과는 `tool.Parent == character`.
- 방어: `Workspace.ChildAdded`로 속성 `PickaxeTier`를 가진 Tool이 월드에 떨어지면 파괴하고 `Security.strike("ToolStray")`. Tool은 파생물이라 지워져도 데이터는 안전하고 다음 `MineStart`에서 다시 만들어진다.
- 클라이언트 `Main`이 `StarterGui:SetCoreGuiEnabled(Backpack, false)`로 핫바를 끈다(`pcall` 재시도). 모바일에서 곡괭이를 따로 꺼내는 일이 없어야 한다.

### 8.4 UI 계약 (A8 ↔ A5·A6·A7)

컨트롤러는 아래 **이름**으로 `FindFirstChild(이름, true)`해 바인딩한다. 없으면 한 번만 경고하고 그 요소를 건너뛴다(UI 일부가 비어도 게임은 돈다). 레이아웃·색·글꼴은 디자인팀이 정한다. 모바일: `ScreenGui.ScreenInsets = DeviceSafeInsets`, 주요 버튼은 최소 88×88 픽셀.

| ScreenGui | 필수 요소(이름 : 종류) | 용도 |
|---|---|---|
| `Hud` (ResetOnSpawn=false) | `CoinsLabel`:TextLabel, `BagBar`:Frame(자식 `Fill`:Frame), `BagLabel`:TextLabel, `FullBadge`:GuiObject, `PickaxeLabel`:TextLabel, `MineButton`:GuiButton, `ShopButton`:GuiButton, `ObjectivePanel`:Frame(자식 `Title`·`Body`:TextLabel, `ProgressBar`:Frame(자식 `Fill`), `ProgressLabel`:TextLabel), `DataModeBadge`:GuiObject(Mock일 때만 보임), `ArrowLayer`:Frame(전체 화면, `Active=false`, 자식 `EdgeArrow`:GuiObject) | HUD·채광·튜토리얼·화살표 |
| `ShopUi` (Enabled=false) | `Window`:Frame(자식 `Title`:TextLabel, `CloseButton`:GuiButton, `TabPickaxe`·`TabBag`:GuiButton, `List`:ScrollingFrame, `Template`:Frame(Visible=false; 자식 `NameLabel`·`StatLabel`·`PriceLabel`·`StateLabel`:TextLabel, `BuyButton`:GuiButton)) | 상점 목록 |
| `ToastUi` | `Holder`:Frame(`UIListLayout`), `Template`:Frame(Visible=false; 자식 `Text`:TextLabel) | 토스트 |

월드 템플릿(`RS.Assets.Ui`, A8): `NodeHpBar`:BillboardGui(자식 `Back`:Frame→`Fill`:Frame, `Label`:TextLabel), `DamageNumber`:BillboardGui(자식 `Text`:TextLabel), `ArrowMarker`:Model(`PrimaryPart` = `Base`).

---

## 9. 첫 15분: 목표 퀘스트와 화살표

기획안 '첫 15분 흐름' 중 **이번 주에 존재하는** 단계만 만든다(훈련 기구, 펫, 포탈 2는 제외). 튜토리얼 보상은 합계 **약 100코인**(기획안)이고, 가격표 사이의 구멍(천 가방 15 → 돌 곡괭이 25 → 가죽 가방 80)을 메워 중간 구매를 받쳐 준다.

### 9.1 단계표 (`Config.Tutorial.Steps`, A7)

| # | `Id` | 완료 조건(`Check`: 프로필 경로 ≥ 값) | 화살표·목표 | 보상 | 기획안 시점 | 분석 단계 |
|---|---|---|---|---|---|---|
| — | (스폰) | — | — | — | 0분 | 1 `FirstSpawn` |
| 1 | `MineFirstRock` | `Stats.TotalOres` ≥ 1 | 가장 가까운 **입구 밴드 돌 노드**(서버가 좌표 계산) | **5** | 0분 '화살표가 입구의 돌을 가리킨다' | 2 |
| 2 | `SellFirst` | `Stats.SalesCount` ≥ 1 | 가방이 가득 차기 전: 가까운 돌 노드, **가득 차면 상인**(`SwitchToMerchantWhenFull`) | **15** | 1분 '첫 판매' | 3 |
| 3 | `BuyClothBag` | `Gear.BagTier` ≥ 2 | HUD `ShopButton` 강조(`UiKey`) | **20** | 1분 '천 가방(15코인)' | 4 |
| 4 | `BuyStonePickaxe` | `Gear.PickaxeTier` ≥ 2 | HUD `ShopButton` 강조 | **25** | 2분 '돌 곡괭이(25코인), 한 방' | 5 |
| 5 | `BuyLeatherBag` | `Gear.BagTier` ≥ 3 | HUD `ShopButton` 강조 | **15** | 8분 '가죽 가방(80코인)' | 6 |
| 6 | `MineDeepCopper` | `Stats.OreCounts.Copper` ≥ 1 | `TutorialTarget` `Key="DeepBand"` 지점 | **20** | 8분 '심층 구리 채광 퀘스트' | 7 |
| 7 | `SavePortalCoins` | (완료 없음, **안내 전용**) | 상인·HUD. 진행 `min(코인, 400)/400` | 0 | 15분 '포탈 2 해금(400코인)' | (존 2 구현 후 8) |

- 보상 합 = 5 + 15 + 20 + 25 + 15 + 20 = **100**. (`Config.validate()`가 `TOTAL_REWARD_TARGET`(100)과 같은지 검사한다.) 배분은 가격 흐름(첫 판매 약 10코인 → 천 가방 15)을 메우는 **제안값**이며 밸런스 담당이 15분 테스트로 확정한다.
- 7단계는 존 2가 없는 이번 주 빌드에서 코인이 의미를 잃지 않게 하는 '다음 목표' 표시다. 존 2 포탈이 구현되면 완료 조건이 `Zones.MaxUnlocked >= 2`로 바뀐다.
- 건너뛰기: 플레이어가 순서를 앞질러도(예: 가죽 가방을 먼저 삼) 각 단계는 활성화될 때 `Check`를 먼저 평가해 이미 만족이면 **즉시 완료하고 보상은 그대로 준다**(합계가 일정하다). 연쇄 완료는 한 번의 평가 루프에서 처리한다.

### 9.2 서버 흐름 (`TutorialService`)

- **상태**: `data.Tutorial = { StepIndex, Completed, Rewarded }`(3.3절). `Rewarded[stepId]=true`가 이중 지급을 막는다(T18).
- **사건 입력**: 다른 서비스가 `TutorialService.notify(player, event, payload)`를 부른다. 이번 주 사건: `OreMined`(MiningService), `Sold`(SellService), `Purchased`(ShopService), `CoinsChanged`(EconomyService, 안내 단계 진행 갱신용). 알림은 **재평가 신호일 뿐**이고, 판정은 항상 프로필(`Check`)로 한다(사건 payload를 믿지 않는다).
- **평가 루프**:

```lua
--!strict
-- TutorialService (핵심)
local function evaluate(player: Player, data: any)
	local state = data.Tutorial
	local steps = Config.Tutorial.Steps
	while state.StepIndex <= #steps do
		local step = steps[state.StepIndex]
		if step.Teaser then
			break -- 안내 전용 단계는 완료하지 않는다
		end
		local value = Util.Table.getPath(data, step.Check.Path) or 0
		if value < step.Check.AtLeast then
			break
		end
		if not state.Rewarded[step.Id] then
			state.Rewarded[step.Id] = true
			S.EconomyService.add(player, step.RewardCoins, "TutorialReward", { step = step.Id })
			Net.fire(player, "Toast", "reward", "toast.tutorial_reward", { coins = step.RewardCoins })
		end
		Analytics.LogOnboardingFunnelStepEvent(player, step.AnalyticsStep, step.Id, nil)
		state.StepIndex += 1
		if steps[state.StepIndex] == nil or steps[state.StepIndex].Teaser then
			state.Completed = true
			S.DataService.requestSave(player, "TutorialDone")
		end
	end
	publish(player, data) -- TutorialState 전송 + StateDelta
end
```

- **화살표 좌표는 서버가 계산한다**(스트리밍 때문에 클라이언트가 먼 노드를 못 볼 수 있다):

| `Target.Kind` | 서버 계산 |
|---|---|
| `NearestNode` | `NodeService.findNearest(HRP 위치, {zone, band, oreId, aliveOnly=true})`의 `cframe.Position` |
| `Merchant` | `ZoneService.getMerchantPosition(zone)` |
| `Point` | `TutorialTarget` 태그 Part 중 `Key`가 같은 것의 위치(부팅 때 캐시) |
| `UiHint` | 좌표 없음(`target=nil`). 클라이언트가 `Config.Tutorial.Steps[i].UiKey`의 HUD 버튼을 강조 |

- **갱신**: 목표가 월드 좌표인 단계에서 `ARROW_REFRESH_SECONDS`(2초)마다 다시 계산해, 단계가 바뀌었거나 좌표가 `ARROW_MOVE_EPSILON`(3스터드) 이상 움직였을 때만 `TutorialState`를 보낸다. `NodeService.onBroken`으로 목표 노드가 깨지면 즉시 다시 계산한다.
- **재접속**: `StepIndex`가 프로필에 있으므로 이어서 한다. 첫 스폰 때만 분석 1단계 `FirstSpawn`을 기록한다(`Flags.FirstSpawnLogged`).

### 9.3 클라이언트 (`TutorialController`, `ArrowController`)

- `TutorialController`: `TutorialState`로 `ObjectivePanel`(제목=단계 문구 키, 본문 힌트, 진행 막대)을 갱신하고 `UiHint` 단계에서는 해당 버튼을 부드럽게 맥동시킨다. 완료 시 보상 토스트를 `ToastController`가 처리한다.
- `ArrowController` — 우선순위: **① 가방 가득 화살표(속성 `BagFull`=true → 상인 위치)** > ② 튜토리얼 목표 화살표.
  - **월드 화살표**: `Assets.Ui.ArrowMarker`를 클라이언트에서만 복제해(`Workspace.CurrentCamera` 아래) 캐릭터 앞 `ARROW_DISTANCE`(7)스터드, 머리 위 `ARROW_HEIGHT`(4)스터드에 띄우고 목표를 향해 회전시킨다. 위아래로 살짝 흔들린다(저사양에서는 정지).
  - **목표 근처**(`ARRIVE_RADIUS` 8스터드 이내): 화살표를 숨기고 목표 위치에 빌보드 표식을 띄운다.
  - **화면 밖**: `Hud.ArrowLayer.EdgeArrow`가 목표 방향의 화면 가장자리에 붙는다(월드→화면 투영, 뒤쪽이면 반대 가장자리).
  - 상인 위치는 `Merchant` 태그 인스턴스(Persistent라 항상 존재)에서 읽고, 못 찾으면 서버가 보낸 좌표를 쓴다.
- **문구**는 키(`tut.*`)이고 `Strings`가 언어에 맞게 바꾼다. 가격 숫자는 `{coins}` 같은 인자로 채워 Config와 어긋나지 않게 한다.

---

## 10. 분석 훅과 로깅

### 10.1 분석 훅: AnalyticsService 이벤트 이름의 no-op 스텁

기획안: 첫 15분 단계는 `LogOnboardingFunnelStepEvent`, 코인 획득·소비는 `LogEconomyEvent`, 상점 진입부터 구매까지는 `LogFunnelStepEvent`. **이번 주는 호출 위치와 이름만 만들고 본문은 비운다**(`Config.Analytics.ENABLED=false`). 출시 점검 때 본문만 채운다.

```lua
--!strict
-- SSS.Server.Core.Analytics [A1]  — 이름은 AnalyticsService의 이벤트 이름과 같다. 이번 주는 no-op(+디버그 로그)
local Analytics = {}

local function enabled(): boolean
	return Config.Analytics.ENABLED
end

-- 첫 15분 퍼널: step은 1부터 연속. 단계 이름은 Config.Tutorial.Steps[i].Id
function Analytics.LogOnboardingFunnelStepEvent(player: Player, step: number, stepName: string, customFields: { [string]: string }?)
	Log.get("Analytics"):debug("onboarding", { user = player.UserId, step = step, name = stepName })
	if not enabled() then
		return
	end
	-- 출시 점검: AnalyticsService:LogOnboardingFunnelStepEvent(player, step, stepName, customFields)
end

-- 코인 경제: flow = "Source"(획득) | "Sink"(소비)
function Analytics.LogEconomyEvent(
	player: Player,
	flow: string,
	currency: string,
	amount: number,
	endingBalance: number,
	transactionType: string,
	itemSku: string?,
	customFields: { [string]: string }?
)
	Log.get("Analytics"):debug("economy", { user = player.UserId, flow = flow, amount = amount, balance = endingBalance, type = transactionType, sku = itemSku })
	if not enabled() then
		return
	end
	-- 출시 점검: AnalyticsService:LogEconomyEvent(...). flow는 Enum.AnalyticsEconomyFlowType, 거래 종류는 해당 열거형으로 변환
	-- (정확한 시그니처는 그때 공식 문서로 재확인한다)
end

-- 상점 퍼널: funnelName="ShopPurchase", 단계 1 ShopOpened → 2 ShopViewItem → 3 PurchaseAttempt → 4 PurchaseSuccess
function Analytics.LogFunnelStepEvent(player: Player, funnelName: string, funnelSessionId: string, step: number, stepName: string, customFields: { [string]: string }?)
	Log.get("Analytics"):debug("funnel", { user = player.UserId, funnel = funnelName, session = funnelSessionId, step = step, name = stepName })
	if not enabled() then
		return
	end
	-- 출시 점검: AnalyticsService:LogFunnelStepEvent(player, funnelName, funnelSessionId, step, stepName, customFields)
end

return Analytics
```

**호출 위치(이번 주에 심어 두는 곳)**

| 이벤트 | 호출 위치 | 내용 |
|---|---|---|
| `LogOnboardingFunnelStepEvent` | `PlayerService`(첫 스폰, 1단계 `FirstSpawn`), `TutorialService.evaluate`(단계 완료) | 9.1절 분석 단계 번호 |
| `LogEconomyEvent` | `EconomyService.add`(Source: `Sell`, `TutorialReward`), `spend`(Sink: `Shop`) | `currency="Coins"`, `transactionType`은 `Gameplay`(판매)·`Onboarding`(튜토리얼 보상)·`Shop`(구매) |
| `LogFunnelStepEvent` | `Telemetry` 핸들러(`ShopOpened`=1, `ShopViewItem`=2), `ShopService.buy`(시도=3, 성공=4) | 상점 세션 ID는 서버가 `Telemetry(ShopOpened)`마다 새로 만든다 |

### 10.2 로깅 규약 (`Core.Log`)

- **`print`/`warn`/`error`를 직접 쓰지 않는다.** `Log.get("범주")`로 로거를 얻는다. 범주는 `Net`, `Data`, `Mining`, `Node`, `Bag`, `Move`, `Sell`, `Shop`, `Tool`, `Tutorial`, `Sec`, `Eco`, `Analytics`, `Boot`, `Client`.
- **형식**(한 줄, 키=값, 키는 알파벳순): `[SMT][범주][수준] 메시지 key=value key=value`. 수준 `D`/`I`/`W`/`E`. 예:
  - `[SMT][Mining][I] node broken node=412 ore=Stone oneHit=true user=<uid>`
  - `[SMT][Sec][W] strike reason=MineFar total=4.2 user=<uid> weight=2`
  - `[SMT][Eco][I] add amount=10 balance=25 source=Sell user=<uid>`
  - `[SMT][Data][W] MOCK 모드 — 데이터가 저장되지 않습니다 reason=Studio 기본값`
- **수준**: Studio는 `D`부터, 라이브는 `I`부터(`Config.Game.LOG_LEVEL`). `W`/`E`는 항상 출력.
- **보안·경제 로그**: 전용 헬퍼 `Log.sec(player, reason, fields)`, `Log.eco(player, fields)`. 사용자는 `UserId`만 남긴다(이름·표시 이름 금지).
- **스팸 방지**: 같은 (범주, 메시지)는 `LOG_THROTTLE_SECONDS`(5초)에 한 번만 출력하고 억제된 횟수를 `suppressed=N`으로 다음 줄에 붙인다. 익스플로이터가 로그를 범람시킬 수 없다.
- **오류 처리**: 예상된 실패는 `Result`로 다룬다. 예상 밖 예외는 `xpcall(..., debug.traceback)`로 잡아 `Log.error`로 남긴다. 서버는 죽지 않고 요청 하나만 실패한다.
- **클라이언트 오류**: `ErrorReporter`가 `ScriptContext.Error`를 모아 `ReportClientError`로 보낸다(`Config.Game.CLIENT_ERROR_REPORTING`, 15분 테스트 동안 켬). 서버가 `[SMT][Client][W] err=… user=…`로 남긴다. 테스터가 폰으로 접속해도 개발자는 서버 로그(개발자 콘솔 서버 탭)에서 오류를 본다.

---

## 11. 코드 규약, Config, Strings

### 11.1 Luau 규약

| 항목 | 규칙 |
|---|---|
| 타입 검사 | `--!strict`가 기본이다. `Shared`·`Core`·`Data`·서비스·Config는 전부 strict. UI 바인딩이 많은 컨트롤러와 `Debug`만 `--!nonstrict` 허용. `--!nocheck` 금지 |
| 타입 표기 | 공개 함수는 인자·반환 타입 필수. `export type`은 `Shared.Types` 또는 모듈 맨 위. `any`는 **경계에만**(서비스 레지스트리 `S`, 리모트 인자, 프로필의 동적 맵) |
| 모듈 패턴 | ① 서비스(싱글턴 테이블 + `Init/Start/On*` 훅, 2.5절) ② 클래스(필요할 때만 `Class.new` + 메타테이블) ③ 순수 유틸(함수 테이블). `return`은 파일 끝 한 번. **최상위에서 부수효과 금지**(연결·스폰·`require` 순환 유발 호출은 `Init/Start`에서) |
| 이름 | 모듈·타입·서비스·태그·속성·리모트 `PascalCase`. 함수·지역 변수 `camelCase`. 상수·Config 상수 키 `UPPER_SNAKE`. Config 섹션(표) 이름은 `PascalCase`. 비공개 필드 `_이름`. 불리언은 `is/has/can`. 시그널 `onX` |
| 시간 | 경과 `os.clock()`, 저장·달력 `os.time()`, 서버-클라이언트 공통 시각 `workspace:GetServerTimeNow()`. `wait`/`spawn`/`delay` 금지 → `task.*` |
| 반복 | 서비스당 `RunService.Heartbeat` 연결 하나와 누적기. `while true do task.wait() end` 금지(종료·테스트 불가) |
| 양보 금지 구간 | 거래·상태 변경 구간에는 `task.wait`, `*Async`, `Invoke*`를 넣지 않는다(P4). 저장은 `requestSave`(비동기) |
| 오류 | 예상되는 실패는 `Result`, 프로그래머 오류는 `assert`/`error`. 라이브에서는 `Log.error` 후 복구 |
| **매직 넘버 금지** | `0`, `1`, `2`, `-1`, 배열 인덱스, 수학 상수 외의 숫자·문자열 키는 `Config`에서 온다. 예외는 같은 줄에 `-- allow-literal: 사유`. `Suites.LiteralSuite`가 서비스·컨트롤러 소스를 검색해 경고한다 |
| 이름 상수 | 태그·속성·리모트·폴더 이름은 `Config.Names`만 쓴다(문자열 리터럴 금지) |
| 정리 | 연결·인스턴스는 `Janitor`에 담는다. 플레이어 단위는 `OnPlayerLeaving`에서 `Cleanup` |
| 네트워크 | 서버는 `Net`, 클라이언트는 `NetClient`만 쓴다. `FireServer`/`OnServerEvent`를 직접 쓰지 않는다 |
| 주석 | 한국어. '무엇'이 아니라 '왜'를 적는다. 모듈 머리말에 영역·의존·공개 API |
| 서식 | 탭 들여쓰기, 120열. 레포에 `stylua.toml`(`column_width = 120`, `indent_type = "Tabs"`)을 둔다(문서 예시는 가독성을 위해 같은 서식) |
| 클라이언트 | 입력은 `UserInputService`/`ContextActionService`, `RenderStepped`는 카메라·UI 위치처럼 프레임 동기가 필요한 것만, 그 외는 `Heartbeat` |

### 11.2 이름 상수 (`Config.Names`, A3)

```lua
--!strict
-- RS.Shared.Config.Names — 태그·속성·리모트·폴더 이름. 문자열 리터럴 대신 이것만 쓴다
return {
	Tag = {
		OreSpawn = "OreSpawn",
		OreNode = "OreNode",
		Merchant = "Merchant",
		ZoneOrigin = "ZoneOrigin",
		PlayerSpawn = "PlayerSpawn",
		ShopStation = "ShopStation",
		TutorialTarget = "TutorialTarget",
		PortalStub = "PortalStub",
	},
	Attr = {
		-- 플레이어
		DataReady = "DataReady",
		Coins = "Coins",
		BagLoad = "BagLoad",
		BagCapacity = "BagCapacity",
		BagFull = "BagFull",
		PickaxeTier = "PickaxeTier",
		BagTier = "BagTier",
		MaxZone = "MaxZone",
		Rebirths = "Rebirths",
		-- 노드
		NodeId = "NodeId",
		OreId = "OreId",
		Grade = "Grade",
		Zone = "Zone",
		Band = "Band",
		Hp = "Hp",
		MaxHp = "MaxHp",
		-- 맵 요소·Tool·전역
		Key = "Key",
		OwnerUserId = "OwnerUserId",
		DisplayScale = "DisplayScale",
		GripCFrame = "GripCFrame",
		DataMode = "DataMode",
		DataCritical = "DataCritical",
	},
	Folder = {
		Remotes = "Remotes",
		Nodes = "Nodes",
		Leaderstats = "leaderstats",
	},
	Leaderstat = {
		Coins = "코인",
	},
}
```

(리모트 이름은 정의 모듈의 키가 곧 이름이다. 코드에서 `Net.fire(player, "Toast", …)`처럼 문자열로 쓰되, 오타는 `Net`이 정의에 없는 이름이면 즉시 `assert`로 잡는다.)

### 11.3 Config 구조와 이번 주 값

**집계 모듈** (`RS.Shared.Config`, A3) — 자식 목록은 이 문서가 고정한다.

```lua
--!strict
local function child(name: string): any
	return require(script:WaitForChild(name) :: ModuleScript)
end

local Config = {
	Game = child("Game"), Names = child("Names"), Zones = child("Zones"), Ores = child("Ores"),
	Bands = child("Bands"), Pickaxes = child("Pickaxes"), Bags = child("Bags"), Stats = child("Stats"),
	Economy = child("Economy"), Data = child("Data"), Analytics = child("Analytics"), Assets = child("Assets"),
	Mining = child("Mining"), Nodes = child("Nodes"), Movement = child("Movement"), BagRules = child("BagRules"),
	Sell = child("Sell"), Shop = child("Shop"), Tutorial = child("Tutorial"), Ui = child("Ui"),
}

-- 서버 부팅 때 한 번. 위반 목록을 돌려준다(빈 목록 = 통과): 등급 비율 합 = 1, 곡괭이·가방 단계 연속·가격 비감소,
-- 광석이 활성 존의 등급마다 존재, 튜토리얼 보상 합 = TOTAL_REWARD_TARGET, 경로 오타 없음 등 (12.1절 ConfigSuite와 같은 검사)
function Config.validate(): { string }
	local problems: { string } = {}
	-- (구현은 A3)
	return problems
end

local Util = require(script.Parent.Util.Table :: ModuleScript) :: any
Util.deepFreeze(Config)
return Config
```

아래는 **이번 주 값**이다. 기획안 표가 원본이므로 불일치하면 기획안이 맞다.

**`Config.Game`** (A3)

```lua
--!strict
return {
	VERSION = "0.1.0-proto1",
	SERVER_SIZE = 8,                 -- 기획안 서버당 8명. 부팅 때 Players.MaxPlayers와 다르면 경고
	ENABLED_MAX_ZONE = 1,            -- 이번 빌드에서 열린 최고 존(포탈 2~8은 구현 전)
	LOG_LEVEL = "Info",              -- Studio는 "Debug". 라이브 기본 "Info"
	STUDIO_USE_LIVE_STORE = false,   -- true여도 API 접근이 실패하면 Mock(3.5절)
	CLIENT_ERROR_REPORTING = true,   -- 15분 테스트 동안 켬
	NET_INVOKE_TIMEOUT = 10,         -- 클라이언트 RemoteFunction 대기 한도(초)
	FEATURES = { Mining = true, Sell = true, Shop = true, Tutorial = true, Anchoring = true },
	DEBUG_BRIDGE = true,             -- Studio에서만 의미가 있다(라이브는 Debug 폴더를 로드하지 않는다)
}
```

**`Config.Zones`** — 존 8개의 정의를 지금 채운다(이번 주는 1만 `Enabled`). `PortalCost`·`RequiredTotalLevel`·`RecommendedPickaxe`는 기획안 '월드·포탈 구조' 표.

```lua
--!strict
return {
	Count = 8,
	Zones = {
		{ Id = 1, NameKey = "zone.1", Enabled = true,  PortalCost = 0,              RequiredTotalLevel = 0,   RecommendedPickaxe = 1 },
		{ Id = 2, NameKey = "zone.2", Enabled = false, PortalCost = 400,            RequiredTotalLevel = 10,  RecommendedPickaxe = 3 },
		{ Id = 3, NameKey = "zone.3", Enabled = false, PortalCost = 7_000,          RequiredTotalLevel = 25,  RecommendedPickaxe = 5 },
		{ Id = 4, NameKey = "zone.4", Enabled = false, PortalCost = 120_000,        RequiredTotalLevel = 50,  RecommendedPickaxe = 7 },
		{ Id = 5, NameKey = "zone.5", Enabled = false, PortalCost = 2_100_000,      RequiredTotalLevel = 80,  RecommendedPickaxe = 9 },
		{ Id = 6, NameKey = "zone.6", Enabled = false, PortalCost = 38_000_000,     RequiredTotalLevel = 105, RecommendedPickaxe = 11 },
		{ Id = 7, NameKey = "zone.7", Enabled = false, PortalCost = 660_000_000,    RequiredTotalLevel = 135, RecommendedPickaxe = 13 },
		{ Id = 8, NameKey = "zone.8", Enabled = false, PortalCost = 11_000_000_000, RequiredTotalLevel = 160, RecommendedPickaxe = 15 },
	},
}
```

**`Config.Ores`** — 광석 24종. **영문 ID는 저장 데이터의 키이므로 지금 확정하고 이후 바꾸지 않는다.** 행 = `{ Id, Zone, Grade, Value, Hp, WeightKg }`(기획안 '광물 가치표'). 파생 인덱스 `byId`, `byZoneGrade[zone][grade]`, `minWeightByZone[zone]`는 모듈이 만든다.

```lua
--!strict
local rows: { { any } } = {
	{ "Stone", 1, 1, 1, 8, 1.0 },                   { "Coal", 1, 2, 3, 28, 1.2 },                  { "Copper", 1, 3, 8, 80, 1.5 },
	{ "Sandstone", 2, 1, 8, 32, 1.2 },              { "Iron", 2, 2, 24, 110, 1.5 },                { "Topaz", 2, 3, 64, 320, 1.9 },
	{ "IceStone", 3, 1, 64, 130, 1.6 },             { "Silver", 3, 2, 190, 450, 1.9 },             { "Sapphire", 3, 3, 510, 1_300, 2.3 },
	{ "MossStone", 4, 1, 510, 510, 2.0 },           { "Gold", 4, 2, 1_500, 1_800, 2.3 },           { "Emerald", 4, 3, 4_100, 5_100, 2.9 },
	{ "Basalt", 5, 1, 4_100, 2_000, 2.4 },          { "Obsidian", 5, 2, 12_000, 7_200, 2.9 },      { "Ruby", 5, 3, 33_000, 20_000, 3.7 },
	{ "Quartz", 6, 1, 33_000, 8_200, 3.1 },         { "Amethyst", 6, 2, 98_000, 29_000, 3.7 },     { "Diamond", 6, 3, 260_000, 82_000, 4.6 },
	{ "CloudStone", 7, 1, 260_000, 33_000, 3.8 },   { "Mithril", 7, 2, 790_000, 110_000, 4.6 },    { "Orichalcum", 7, 3, 2_100_000, 330_000, 5.7 },
	{ "Meteorite", 8, 1, 2_100_000, 130_000, 4.8 }, { "StarShard", 8, 2, 6_300_000, 460_000, 5.7 }, { "CosmicCore", 8, 3, 17_000_000, 1_300_000, 7.2 },
}

local Ores: any = {
	Grades = { -- 기획안: 고급 가치 ×3·HP ×3.5·무게 ×1.2, 희귀 가치 ×8·HP ×10·무게 ×1.5. 리스폰 15/30/60초
		{ Id = 1, NameKey = "grade.1", ValueMult = 1, HpMult = 1, WeightMult = 1, RespawnSeconds = 15 },
		{ Id = 2, NameKey = "grade.2", ValueMult = 3, HpMult = 3.5, WeightMult = 1.2, RespawnSeconds = 30 },
		{ Id = 3, NameKey = "grade.3", ValueMult = 8, HpMult = 10, WeightMult = 1.5, RespawnSeconds = 60 },
	},
	byId = {},
	byZoneGrade = {},
	minWeightByZone = {},
}
for _, row in rows do
	local id, zone, grade = row[1], row[2], row[3]
	local def = { Id = id, Zone = zone, Grade = grade, Value = row[4], Hp = row[5], WeightKg = row[6], NameKey = "ore." .. id }
	Ores.byId[id] = def
	Ores.byZoneGrade[zone] = Ores.byZoneGrade[zone] or {}
	Ores.byZoneGrade[zone][grade] = id
	Ores.minWeightByZone[zone] = math.min(Ores.minWeightByZone[zone] or math.huge, def.WeightKg)
end
return Ores
```

**`Config.Bands`** (A3) — 6.3절 표 그대로: `Entrance = { Id="Entrance", Distance=50, Shares={1.00, 0.00, 0.00} }`, `Mid = { Distance=130, Shares={0.60, 0.40, 0.00} }`, `Deep = { Distance=240, Shares={0.40, 0.35, 0.25} }`, 그리고 `Order = {"Entrance","Mid","Deep"}`.

**`Config.Pickaxes`** — 곡괭이 16단계(기획안 '곡괭이' 표). `Damage`=1회 데미지, `SwingInterval`=스윙 간격(초). 초당 데미지는 파생값(`Damage / SwingInterval`)이라 저장하지 않는다.

```lua
--!strict
local rows: { { number } } = {
	-- { 단계, 데미지, 스윙 간격, 가격, 해금 존 }
	{ 1, 4, 0.50, 0, 1 },          { 2, 8, 0.48, 25, 1 },
	{ 3, 15, 0.47, 110, 2 },       { 4, 29, 0.45, 460, 2 },
	{ 5, 55, 0.43, 2_000, 3 },     { 6, 110, 0.42, 8_500, 3 },
	{ 7, 200, 0.40, 36_000, 4 },   { 8, 390, 0.38, 160_000, 4 },
	{ 9, 760, 0.37, 670_000, 5 },  { 10, 1_400, 0.35, 2_900_000, 5 },
	{ 11, 2_700, 0.33, 12_000_000, 6 },      { 12, 5_200, 0.32, 53_000_000, 6 },
	{ 13, 9_800, 0.30, 230_000_000, 7 },     { 14, 18_000, 0.28, 980_000_000, 7 },
	{ 15, 35_000, 0.27, 4_200_000_000, 8 },  { 16, 66_000, 0.25, 18_000_000_000, 8 },
}
local Tiers: { any } = {}
for _, r in rows do
	Tiers[r[1]] = {
		Tier = r[1], NameKey = string.format("pickaxe.%d", r[1]), Damage = r[2], SwingInterval = r[3],
		Price = r[4], UnlockZone = r[5], Template = string.format("Pickaxe_%02d", r[1]),
	}
end
return { Count = #Tiers, Tiers = Tiers }
```

**`Config.Bags`** — 가방 14단계(기획안 '가방과 무게' 표).

```lua
--!strict
local rows: { { number } } = {
	-- { 단계, 용량(kg), 가격, 해금 존 }
	{ 1, 10, 0, 1 },  { 2, 13, 15, 1 },  { 3, 16, 80, 1 },
	{ 4, 21, 410, 2 }, { 5, 27, 2_100, 2 },
	{ 6, 34, 11_000, 3 },
	{ 7, 44, 58_000, 4 }, { 8, 56, 300_000, 4 },
	{ 9, 72, 1_600_000, 5 }, { 10, 92, 8_200_000, 5 },
	{ 11, 120, 43_000_000, 6 },
	{ 12, 150, 220_000_000, 7 }, { 13, 190, 1_200_000_000, 7 },
	{ 14, 250, 6_100_000_000, 8 },
}
local Tiers: { any } = {}
for _, r in rows do
	Tiers[r[1]] = { Tier = r[1], NameKey = string.format("bag.%d", r[1]), CapacityKg = r[2], Price = r[3], UnlockZone = r[4] }
end
return { Count = #Tiers, Tiers = Tiers }
```

**`Config.Stats`** — `WEEK1_STR_LEVEL = 0`, `WEEK1_SPD_LEVEL = 0`, `STR_DAMAGE_PER_LEVEL = 0.01`(기획안 '채광 데미지 +1%/Lv').
**`Config.Economy`** — `START_COINS = 0`, `MAX_COINS = 9_000_000_000_000_000`(2^53 아래), `SALE_ROUNDING = "Round"`(`math.floor(x + 0.5)`).
**`Config.Data`** — 3.2·3.4절: `STORE_BASE`, `ENV="Test"`, `KEY_PREFIX`, `PROBE_STORE="SMT_Probe"`, `AUTO_SAVE_SECONDS=60`, `LOAD_TIMEOUT_SECONDS=45`, `SAVE_MIN_INTERVAL_SECONDS=15`, `SHUTDOWN_WAIT_SECONDS=25`, `SCHEMA_VERSION=1`, `MAX_ORE_COUNT=1_000_000`, `REBIRTH_RESET_PATHS={...}`.
**`Config.Analytics`** — `ENABLED=false`, 퍼널 이름 `SHOP_FUNNEL="ShopPurchase"`.
**`Config.Assets`** — 사운드·이미지 ID 자리(`Sounds = { Hit = 0, Break = 0, OneHit = 0, Sell = 0, Buy = 0, Error = 0, Swing = 0 }`, 디자인이 채운다. 0이면 재생 안 함).

**`Config.Mining`** (A4)

```lua
--!strict
return {
	REACH_STUDS = 10,                -- 기획안: 10스터드 이내. 클라이언트 선택 기준
	REACH_SLACK_STUDS = 3,           -- 서버 여유(지연·이동 중 오차). 서버 한도 = 10 + 3
	FIRST_SWING_DELAY = 0.15,        -- 시작 뒤 첫 스윙(스윙 모션의 타격 순간에 맞춤)
	MAX_SWINGS_PER_STEP = 2,         -- 한 스텝 따라잡기 상한
	KEEPALIVE_INTERVAL = 2.0,        -- 클라이언트 재전송 주기
	KEEPALIVE_TIMEOUT = 5.0,         -- 서버 세션 종료 한도
	HIT_BROADCAST_RADIUS = 120,      -- NodeHit·NodeBroken 수신 반경
	TARGET_HZ = 8,                   -- 타깃 재평가 빈도
	TARGET_HYSTERESIS_STUDS = 2,
	AIM_FORGIVENESS_STUDS = 3,
	ASSIST_HALF_ANGLE_DEG = 75,
	ASSIST_ANGLE_WEIGHT = 0.1,       -- 1도당 거리 환산(스터드)
	ASSIST_FOR_MOUSE = true,
	SWITCH_DEBOUNCE_SECONDS = 0.15,
	AUTO_RETARGET = true,
	RETARGET_DELAY = 0.2,
	MIN_RESEND_SECONDS = 0.15,
	ACK_TIMEOUT = 1.0,
	ACK_RETRIES = 3,
	LOOK_EPSILON = 0.001,
	TOO_FAR_TOAST_INTERVAL = 3,
	LOW_FX_PARTICLE_SCALE = 0.3,
	REWARD_MODE = "LastHit",         -- "LastHit" | (예약) "Proportional"
}
```

**`Config.Nodes`** (A4): `CONTAINER_NAME="Nodes"`, `RESPAWN_TICK=0.25`, `RESPAWN_BLOCK_RADIUS=3`, `RESPAWN_RETRY=1`, `RESPAWN_MAX_DEFER=10`, `SPAWN_BATCH=20`, `MAX_NODES=400`, `SHARE_EPSILON=1e-9`, `LAYOUT_SEED_STUDIO=20261109`, `MIN_SPACING_STUDS=5`.

**`Config.Movement`** (A5): `BASE_WALKSPEED=16`, `SPD_BONUS_MAX=28`, `SPD_HALF=100`, `LOAD_PENALTY_MAX=0.5`, `STR_HALF=50`, 그리고 7.2절 표의 검사 상수(`CHECK_INTERVAL=1.0`, `TOLERANCE_RATIO=1.2`, `WINDOW_SAMPLES=3`, `SLACK_STUDS=1.5`, `TELEPORT_RATIO=3`, `AIRBORNE_RATIO=2.0`, `MAX_AIR_SECONDS=8`, `RESPAWN_GRACE_SECONDS=3`, `TELEPORT_GRACE_SECONDS=2`, `REVERT_GRACE_SECONDS=1`, `MIN_DT=0.2`).
**`Config.BagRules`** (A5): `CAPACITY_DECIMALS=1`, `LOAD_DECIMALS=2`, `EPSILON=1e-6`, `DEATH_DROPS_BAG=false`.
**`Config.Sell`** (A6): `HOLD_SECONDS=0`, `PROMPT_DISTANCE=10`, `MAX_DISTANCE_STUDS=14`, `COOLDOWN_SECONDS=0.4`, `MAX_FACTOR=100`, `MAX_TOTAL_MULTIPLIER=1000`.
**`Config.Shop`** (A6): `REQUIRE_NEARBY=false`, `NEARBY_STUDS=14`, `TOOL_NAME="Pickaxe"`, `DEFAULT_GRIP=CFrame.new()`(임시).
**`Config.Ui`** (A8): `TOUCH_BUTTON_MIN_PX=88`, `TOAST_SECONDS=3`, `TOAST_MAX=4`, `LOW_FX_DEFAULT=false`.

**`Config.Tutorial`** (A7) — 9.1절 표의 코드 형태:

```lua
--!strict
return {
	TOTAL_REWARD_TARGET = 100,       -- validate()가 단계 보상 합과 비교
	ARROW_REFRESH_SECONDS = 2,
	ARROW_MOVE_EPSILON = 3,
	ARROW_DISTANCE = 7,
	ARROW_HEIGHT = 4,
	ARRIVE_RADIUS = 8,
	Steps = {
		{ Id = "MineFirstRock", TextKey = "tut.mine_first", AnalyticsStep = 2, RewardCoins = 5,
			Check = { Path = "Stats.TotalOres", AtLeast = 1 },
			Target = { Kind = "NearestNode", Zone = 1, Band = "Entrance", OreId = "Stone" } },
		{ Id = "SellFirst", TextKey = "tut.sell_first", AnalyticsStep = 3, RewardCoins = 15,
			Check = { Path = "Stats.SalesCount", AtLeast = 1 },
			Target = { Kind = "NearestNode", Zone = 1, Band = "Entrance", OreId = "Stone", SwitchToMerchantWhenFull = true } },
		{ Id = "BuyClothBag", TextKey = "tut.buy_cloth_bag", AnalyticsStep = 4, RewardCoins = 20,
			Check = { Path = "Gear.BagTier", AtLeast = 2 }, Target = { Kind = "UiHint", UiKey = "ShopButton" } },
		{ Id = "BuyStonePickaxe", TextKey = "tut.buy_stone_pick", AnalyticsStep = 5, RewardCoins = 25,
			Check = { Path = "Gear.PickaxeTier", AtLeast = 2 }, Target = { Kind = "UiHint", UiKey = "ShopButton" } },
		{ Id = "BuyLeatherBag", TextKey = "tut.buy_leather_bag", AnalyticsStep = 6, RewardCoins = 15,
			Check = { Path = "Gear.BagTier", AtLeast = 3 }, Target = { Kind = "UiHint", UiKey = "ShopButton" } },
		{ Id = "MineDeepCopper", TextKey = "tut.mine_copper", AnalyticsStep = 7, RewardCoins = 20,
			Check = { Path = "Stats.OreCounts.Copper", AtLeast = 1 }, Target = { Kind = "Point", Key = "DeepBand" } },
		{ Id = "SavePortalCoins", TextKey = "tut.save_portal", Teaser = true, RewardCoins = 0,
			Target = { Kind = "Merchant", Zone = 1 }, ProgressFromCoins = true, GoalZone = 2 }, -- 목표 = Zones[2].PortalCost
	},
}
```

**`Config.validate()`가 막는 것**: `Bands`의 `Shares` 합 ≠ 1(오차 1e-9), 곡괭이·가방 `Tier`가 1부터 연속이 아님, 가격이 줄어듦, 활성 존에 일반·고급·희귀 광석이 없음, `Check.Path`가 프로필 템플릿에 없는 경로, 튜토리얼 보상 합 ≠ `TOTAL_REWARD_TARGET`, `Names`의 중복 값, 리모트 정의 이름 중복. 기획안의 '확률표 합 100% 검사' 습관을 지금부터 만든다.

### 11.4 문자열 (`Shared.Strings`)

- 서버는 사용자에게 보이는 문장을 **만들지 않는다.** 항상 문자열 키를 보내고(`Toast`, `Result.code`, 킥 사유) 번역은 클라이언트 `Strings.get`이 한다. 서버가 킥 메시지처럼 직접 문장이 필요하면 `Strings.get(key, args, lang)`에 플레이어 언어(`player.LocaleId` → `Strings.resolveLang`)를 명시한다.
- API: `Strings.get(key: string, args: { [string]: string | number }?, lang: string?): string`(`{name}` 치환), `Strings.resolveLang(localeId: string?, override: string?): "ko" | "en"`(`ko`로 시작하면 한국어, 그 외 영어, `Settings.Language`가 `"auto"`가 아니면 그 값). 누락 키는 `⟨key⟩`를 돌려주고 한 번만 경고한다(Studio는 `warn`+목록).
- 키 이름: `영역.대상.세부`(소문자·점·밑줄). 네임스페이스: `err.*`, `kick.*`, `toast.*`, `ui.*`, `prompt.*`, `tut.*`, `fx.*`, `zone.<번호>`, `grade.<번호>`, `band.<ID>`, `pickaxe.<단계>`, `bag.<단계>`, `ore.<OreId>`.
- 한국어가 원본이고 영어는 같은 키로 동시에 만든다(기획안 '한국어·영어 동시 출시'). 영어 번역은 CEO 검수 대상이다(열린 질문 Q10).
- 소유: `System`(A1), `Items`(A3), `Ui`(A8), `Tutorial`(A7). 한 네임스페이스는 한 영역만 고친다.

**이번 주 필수 키(초기 값)**

| 키 | 한국어 | English |
|---|---|---|
| `err.BadArgs` | 잘못된 요청이에요 | Invalid request |
| `err.RateLimited` | 너무 빨라요. 잠시 뒤에 다시 해 주세요 | Too fast. Please try again in a moment |
| `err.NotLoaded` | 데이터를 불러오는 중이에요 | Loading your data |
| `err.Busy` | 처리 중이에요 | Busy, please wait |
| `err.NotAlive` | 지금은 할 수 없어요 | Not available right now |
| `err.NoNode` | 이미 사라진 광석이에요 | That ore is already gone |
| `err.TooFar` | 너무 멀어요 | Too far away |
| `err.BagFull` | 가방이 가득 찼어요 | Your bag is full |
| `err.NotEquipped` | 곡괭이를 장착해 주세요 | Equip your pickaxe |
| `err.ZoneLocked` | 아직 열리지 않은 존이에요 | This zone is still locked |
| `err.NotEnoughCoins` | 코인이 부족해요 | Not enough coins |
| `err.WrongOrder` | 순서대로 구매해 주세요 | Please buy in order |
| `err.Disabled` | 준비 중이에요 | Coming soon |
| `err.NothingToSell` | 팔 광석이 없어요 | Nothing to sell |
| `err.ServerError` | 잠시 문제가 생겼어요. 다시 시도해 주세요 | Something went wrong. Please try again |
| `kick.data_load_failed` | 데이터를 불러오지 못했어요. 잠시 뒤 다시 접속해 주세요 | Couldn't load your data. Please rejoin in a moment |
| `kick.data_migration_failed` | 데이터를 확인하는 중 문제가 생겼어요. 다시 접속해 주세요 | There was a problem checking your data. Please rejoin |
| `kick.session_ended` | 다른 곳에서 접속해 이 접속이 종료됐어요 | You were disconnected because your account joined another server |
| `kick.security` | 비정상적인 동작이 감지돼 접속을 종료했어요 | You were removed because of unusual activity |
| `toast.data_critical` | 저장 서버가 느려요. 진행이 늦게 저장될 수 있어요 | Saving is slow right now. Progress may be saved late |
| `toast.bag_full` | 가방이 가득 찼어요! 상인에게 가서 팔아요 | Your bag is full! Sell to the merchant |
| `toast.sold` | {coins} 코인을 벌었어요! | You earned {coins} coins! |
| `toast.nothing_to_sell` | 팔 광석이 없어요 | Nothing to sell |
| `toast.too_far` | 광석 가까이 가서 캐 보세요 | Get closer to an ore to mine it |
| `toast.bought` | {name} 구매 완료! | {name} purchased! |
| `toast.not_enough_coins` | 코인이 부족해요 ({need} 필요) | Not enough coins ({need} needed) |
| `toast.tutorial_reward` | 보상 +{coins} 코인 | Reward +{coins} coins |
| `fx.one_hit` | 한 방! | One hit! |
| `ui.hud.shop` / `ui.hud.mine` / `ui.hud.bag_full` / `ui.hud.data_mock` | 상점 / 채광 / 가방 가득! / 저장 안 됨(테스트) | Shop / Mine / Bag full! / Not saved (test) |
| `ui.shop.title` / `ui.shop.tab.pickaxe` / `ui.shop.tab.bag` | 상점 / 곡괭이 / 가방 | Shop / Pickaxes / Bags |
| `ui.shop.buy` / `ui.shop.owned` / `ui.shop.locked_zone` / `ui.shop.coming_soon` | 구매 / 보유 중 / 존 {zone} 해금 필요 / 준비 중 | Buy / Owned / Unlock zone {zone} / Coming soon |
| `ui.shop.stat.damage` / `ui.shop.stat.capacity` / `ui.shop.price` | 초당 피해 {dps} / 용량 {kg}kg / {price} 코인 | {dps} damage/sec / {kg}kg capacity / {price} coins |
| `prompt.sell.action` / `prompt.sell.object` | 판매 / 광석 상인 | Sell / Ore Merchant |
| `tut.mine_first` | 화살표를 따라가 돌을 캐 보세요! (마우스 왼쪽 버튼 또는 채광 버튼을 꾹 누르세요) | Follow the arrow and mine a rock! (Hold the left mouse button or the Mine button) |
| `tut.sell_first` | 가방이 차면 입구 상인에게 팔아요 | When your bag is full, sell to the merchant |
| `tut.buy_cloth_bag` | 상점에서 천 가방을 사요 ({price}코인) | Buy a Cloth Bag in the shop ({price} coins) |
| `tut.buy_stone_pick` | 돌 곡괭이를 사요 ({price}코인). 돌이 한 방에 깨져요! | Buy the Stone Pickaxe ({price} coins). Rocks break in one hit! |
| `tut.buy_leather_bag` | 가죽 가방을 사요 ({price}코인) | Buy the Leather Bag ({price} coins) |
| `tut.mine_copper` | 깊은 곳에서 구리를 캐 보세요 | Mine copper deep in the quarry |
| `tut.save_portal` | 다음 존 '사막 협곡' 포탈: {coins} / {need} 코인 (준비 중) | Next zone 'Desert Canyon' portal: {coins} / {need} coins (coming soon) |

이름(`Items`) 영어: 곡괭이 `Worn / Stone / Copper / Iron / Steel / Silver / Gold / Emerald / Obsidian / Ruby / Diamond / Crystal / Mithril / Orichalcum / Starlight / Cosmic Pickaxe`, 가방 `Small Pouch / Cloth Bag / Leather Bag / Miner's Backpack / Reinforced Backpack / Large Backpack / Explorer's Backpack / Steel Container / Jungle Backpack / Volcano Backpack / Crystal Container / Sky Backpack / Dimensional Backpack / Cosmic Backpack`, 광석 `Stone, Coal, Copper, Sandstone, Iron, Topaz, Ice Stone, Silver, Sapphire, Moss Stone, Gold, Emerald, Basalt, Obsidian, Ruby, Quartz, Amethyst, Diamond, Cloud Stone, Mithril, Orichalcum, Meteorite, Star Shard, Cosmic Core`, 존 `Meadow Quarry, Desert Canyon, Ice Cave, Jungle Ruins, Volcanic Depths, Crystal Abyss, Sky Island, Meteor Crater`, 등급 `Common, Fine, Rare`, 밴드 `Entrance, Mid-layer, Deep`. 한국어는 기획안 표의 이름 그대로.

---

## 12. 테스트 계획 (QA 에이전트용)

QA는 `Server.Debug`(A10)를 소유하고 나머지는 읽기만 한다. 플레이테스트는 PM이 락을 준 한 에이전트만 한다(CLAUDE.md). 도구: `start_stop_play`, `execute_luau`(Edit/Server/Client), `get_console_output`, `screen_capture`, `character_navigation`, `user_mouse_input`, `user_keyboard_input`.

### 12.1 자체 점검 스위트 (`Server.Debug.Suites.*`)

`DebugBridge("runSelfTests", {suite = "이름" | "all"})`가 `{ name, passed, failed, details[] }`를 돌려준다. **정적 스위트는 Edit 모드**에서(플러그인 권한으로 `Script.Source` 읽기), **나머지는 Play 중 Server**에서 돈다.

| 스위트 | 검증 내용 | 모드 |
|---|---|---|
| `ConfigSuite` | `Config.validate()`가 빈 목록. 광석 24종이 `balance.py` 공식(`value = sig2(8^(z-1) × 등급배율)`, `hp = sig2(8 × 배율 × 4^(z-1))`, `무게 = round(배율 × 1.25^(z-1), 1)`, `sig2` = 유효숫자 2자리 반올림)과 **정확히** 일치(불일치는 오류가 아니라 보고 항목이다. 원본은 기획안 표). 곡괭이 16단계 데미지·간격·가격, 가방 14단계 용량·가격이 표와 같음. 가격 비감소, 튜토리얼 보상 합 100, 밴드 비율 합 1 | Server |
| `FormulaSuite` | 12.6절 골든 값(WalkSpeed, 타수·채광 시간, 판매가, 용량). `distanceToBox`(내부/표면/모서리 바깥) | Server |
| `DataSuite` | 템플릿 `Reconcile`, 마이그레이션 성공·실패(원본 불변), `DataValidator` 사례(NaN 코인, 알 수 없는 광석, 범위 밖 단계), Mock 왕복 저장(`saveRoundTrip`), `requestSave` 합치기, 세션 종료 뒤 `getData`가 nil | Server |
| `NetSuite` | 스키마 표(NaN, ∞, -1, 2^31, 1.5, 빈/긴 문자열, 테이블, 추가·모자란 인자, 허용 외 열거형)가 거부·통과 규칙대로. 토큰 버킷 수학(가짜 시계). 핸들러가 던져도 서버가 살아 있고 `[ERR]`만 남음. 정의에 없는 리모트 이름은 `assert` | Server |
| `MiningSuite` | 12.2절 M-시리즈를 코드로: 사거리 거부, 모르는 노드 거부, 가방 가득 거부, 스윙 횟수(3초 ≈ 6±1), start/stop 스팸 우회 불가, 킵얼라이브 만료(5±0.5초), 한 방 판정, 마지막 타격자 보상, 사망·퇴장 정리 | Server |
| `NodeSuite` | 밴드별 등급 개수가 비율과 정확히 일치(60/50/60 슬롯 기준), 리스폰 15/30/60초(±1초, `debugAdvanceTime`), ID 비재사용, 속성 복제값 | Server |
| `BagSuite` | 용량·적재량·`canFit`·`isFull`, `addOre` 전부/전무, `takeAll`, 용량 보너스 등록, 설정 변경 후 용량 < 적재량 | Server |
| `MovementSuite` | 적재량별 WalkSpeed가 공식과 일치, 텔레포트 API 유예(오탐 없음), CFrame 직접 이동 → 되돌림, 접속·리스폰 유예 | Server |
| `SellSuite` | 12.6절 판매 사례, 쿨다운, 비어 있는 가방, 배율 제공자 등록·오류 격리·상한 | Server |
| `ShopSuite` | 순서·건너뛰기·보유·존 비활성·코인 부족·재진입 사례, 구매 뒤 Tool 교체·속성·저장 요청 | Server |
| `TutorialSuite` | 단계 진행, 보상 1회, 앞질러 구매 시 연쇄 완료, 재접속 이어하기, 보상 합 100 | Server |
| `SecuritySuite` | 감점 감쇠, `KICK_ENABLED=false`에서 킥 없음, 로그 스로틀 | Server |
| `OwnershipSuite` | 정적: 각 `Data` 서브트리를 정해진 서비스만 쓰는지, `PivotTo(`·`.CFrame =`이 `MovementService` 밖에 없는지, `FireServer`/`OnServerEvent` 직접 사용이 `Net`/`NetClient` 밖에 없는지 | Edit |
| `LiteralSuite` | 정적: 서비스·컨트롤러 소스에서 `0, 1, 2, -1` 외 숫자 리터럴(`allow-literal` 주석 제외)을 찾아 목록화(경고) | Edit |
| `BootSuite` | `BootCheck` 표가 전부 통과(맵 태그·템플릿·Remotes 개수 14·서비스 등록) | Server |

### 12.2 수동 플레이테스트 시나리오

각 항목은 한 명이 `start_stop_play`로 실행하고 `get_console_output`으로 오류·`[SEC]`·`[ERR]` 로그를 함께 확인한다.

| ID | 절차 | 기대 결과 |
|---|---|---|
| B-00 | `DebugBridge` 확인(12.5절의 `ping`·`state`) | `ping`이 서버 시각·데이터 모드를, `state`가 게임 안 서비스의 실제 코인·가방을 돌려준다(모듈 캐시 분리 가정 검증). 실패하면 속성 우편함 폴백으로 전환하고 이 문서를 고친다 |
| B-01 | Play 시작 | 오류 0. 콘솔에 `[SMT][Boot]` 서비스 14개 Init/Start, 데이터 모드(Studio=MOCK) 배너, 리모트 14개, 노드 스폰 수 = 스폰 Part 수 |
| B-02 | 스폰 | 캐릭터가 로드 전 앵커→로드 후 해제. `DataReady=true`. 곡괭이 Tool 자동 장착, 핫바 없음. HUD에 코인 0, 가방 0/10kg |
| M-01 | 돌 노드 앞에서 마우스 왼쪽을 누르고 유지 | 서버 스윙 0.5초 간격(곡괭이 1). 2타에 파괴. 가방 +1.0kg, `OreGained` 팝업, 돌 모델 사라짐 |
| M-02 | 누른 채 인접 노드로 시선 이동 | 타깃 전환(디바운스 0.15초 이후), `MineStart` 재전송, 끊김 없이 계속 |
| M-03 | 떼기 | `MineStop`. 스윙 중단. 다음 누름에서 간격 우회 없음 |
| M-04 | 노드에서 12스터드 이상 걸어가며 계속 누름 | `OutOfRange`로 세션 종료, 가까운 노드가 있으면 자동 재타깃 |
| M-05 | 가방 10kg 채우기 | 10번째 돌 직후 `BagFull`: 채광 멈춤, 토스트, 상인 방향 화살표 |
| M-06 | 석탄(1.2kg) 노드에서 남은 용량 1.0kg | 석탄 `BagFull`, 돌 노드는 계속 캘 수 있음 |
| M-07 | 노드가 깨진 직후(0.1초 이내) 같은 노드에 `MineStart` | `NoNode`(감점 0.2), 오류 없음 |
| M-08 | 노드 리스폰 | 돌 15초, 석탄 30초, 구리 60초(±1초). 리스폰 위치에 서 있으면 지연 |
| M-09 | 곡괭이 2단계로 돌 채광 | **한 방**: 큰 파편·효과음·'한 방!'·카메라 임펄스, `oneHit=true` 로그 |
| M-10 | 채광 중 사망(`DebugBridge killPlayer`) | 세션 `Dead`. 리스폰 후 Tool 재지급, 가방 유지 |
| M-11 | Tool을 해제(`DebugBridge unequip`) | `NotEquipped`. 다시 누르면 자동 장착 후 재개 |
| M-12 | 터치 에뮬레이터: `MineButton` 길게 누름, 다른 손가락으로 이동 | 이동 손가락이 끝나도 채광 유지. 버튼을 떼면 중단. 자동 조준으로 가장 가까운 앞쪽 노드 |
| M-13 | 게임패드 R2 | 홀드 채광 동작(패드 에뮬레이션 또는 실기기) |
| M-14 | 두 클라이언트(Test 탭 2인)가 같은 노드 타격 | HP 공유 감소, 마지막 타격자만 광석 획득, 나머지는 `NodeGone` |
| M-15 | 창 포커스 이탈 중 눌림 | 클라이언트가 해제, 서버는 5초 안에 `Timeout`이어도 무해 |
| S-01 | 상인 앞 프롬프트 → 판매 | 코인 증가(= 개수×가치), 가방 0, WalkSpeed 복구, `Sold` 요약, 쿨다운 안의 두 번째 호출은 무시 |
| S-02 | 빈 가방으로 판매 | `toast.nothing_to_sell`, 코인 불변 |
| S-03 | 상점: 천 가방(15코인) | 코인 15 차감, 용량 13kg, 속성 갱신, 저장 요청 로그 |
| S-04 | 상점: 곡괭이 3단계 | 'Zone 2 해금 필요/준비 중'. 서버도 `Disabled` |
| S-05 | 코인 부족 구매 | `NotEnoughCoins`, 코인 불변 |
| W-01 | 무게별 이동속도 측정(빈/반/가득) | 약 16 / 12 / 8 (오차 5% 이내) |
| T-01 | 새 프로필로 15분 시나리오 진행 | 1~6단계가 차례로 완료, 보상 합 100, 화살표가 각 목표를 가리킴, 가방 가득 화살표 우선 |
| T-02 | 재접속(Live 모드) | `StepIndex` 유지, 보상 중복 없음 |
| D-01 | 12.4절 저장 절차 | 아래 참고 |
| U-01 | 모바일 해상도(에뮬레이터) 레이아웃 | 주요 버튼 ≥ 88px, 안전 영역 침범 없음, 채광·상점 버튼이 엄지 영역 |
| P-01 | 7명 추가 접속(Test 탭 8인) 동시 채광 | 서버 Heartbeat 시간 합(`MiningStep`+`MoveCheck`) ≤ 1ms, 메모리 안정 |
| P-02 | 30분 연속 | 서버 메모리 증가 없음(세션·상태 정리), 로그 스팸 없음 |

### 12.3 익스플로잇 시뮬레이션 (X 시리즈)

서버 쪽은 `Net.simulate(player, 리모트, ...)`(Studio 전용)로 파이프라인을 그대로 통과시키고, 클라이언트 변조는 `execute_luau`(datamodel `Client`)로 한다.

| ID | 공격 | 방법 | 기대 |
|---|---|---|---|
| X-01 | 리모트 홍수 | `MineStart`를 1초에 200번 | 버스트 10 이후 버려짐, `[SEC] strike reason=Rate:MineStart`, 서버 프레임 영향 없음 |
| X-02 | 잘못된 인자 | `MineStart(-1)`, `(NaN)`, `(1e308)`, `("1")`, `({})`, `(1, 2)`, `()` | 전부 `BadArgs`, 오류 로그 없음 |
| X-03 | 먼 노드 | 사거리 밖 노드 ID로 `MineStart` | `TooFar`, 감점 2, 세션 없음 |
| X-04 | 스윙 우회 | 곡괭이 1단계로 `MineStart`/`MineStop`을 20쌍/초 | 1초 안 스윙 ≤ 3(정상 2 + 첫 스윙 지연 여유), 클라이언트의 정직한 홀드와 같은 속도 |
| X-05 | 속도 변조 | Client에서 `Humanoid.WalkSpeed = 100` 후 `character_navigation` | 3초 안에 되돌림, `[SEC] strike reason=Speed` |
| X-06 | 텔레포트 | Client에서 `HumanoidRootPart.CFrame` +100스터드 | 1초 검사에서 즉시 되돌림(`Teleport`) |
| X-07 | 무게 감속 우회 | 가득 찬 가방에서 `WalkSpeed = 16` | 허용 8 기준으로 걸림 |
| X-08 | 공중 부양 | Client에서 위로 이동·`PlatformStand` 유지 8초+ | `Air` 감점, 지상 위치로 복귀 |
| X-09 | 구매 변조 | `ShopBuy("Pickaxe", 5)`, `(…, 0)`, `(…, 1.5)`, `("Foo", 2)`, 같은 요청 20회 동시 | 건너뛰기=`WrongOrder`(감점 0.5), 범위 밖=`BadArgs`(2), 중복은 첫 번째만 성공 |
| X-10 | 속성 조작 | Client에서 `Coins`/`BagLoad` 속성 변경 | 서버 상태 불변(로컬 HUD에만 보임). 서버는 속성을 읽지 않는다 |
| X-11 | Tool 삭제·드롭 | Client에서 `Tool:Destroy()`, `Parent = workspace` | 월드로 떨어진 건 서버가 파괴(`ToolStray`), 다음 `MineStart`에서 재지급 |
| X-12 | S2C 리모트 악용 | Client에서 `NodeBroken:FireServer(...)` 등 | 효과 없음(리스너 없음) |
| X-13 | 오류 보고 스팸 | `ReportClientError` 100회/초, 거대 문자열 | 0.2회/초 한도, 문자열 거부, 로그 스로틀 |
| X-14 | 판매 연타 | `DebugBridge("triggerSell", {times = 20})` | 첫 번째만 지급(쿨다운·`TxGuard`) |
| X-15 | 이중 접속(게시본) | 같은 계정을 PC·모바일에서 | 먼저 있던 세션이 `kick.session_ended`, 데이터 복사 없음 |

### 12.4 Studio에서 저장 테스트하는 법

**A. Mock(기본, API 접근 꺼짐 상태)**
1. Play → 콘솔에 `MOCK 모드 — 데이터가 저장되지 않습니다` 배너와 HUD `DATA: MOCK` 표식 확인.
2. 코인·가방·곡괭이 단계를 바꾼다(플레이 또는 `DebugBridge grantCoins`, `setTier`, `fillBag`).
3. `DebugBridge("saveRoundTrip", {userId})` → `EndSession` 후 같은 키로 `StartSessionAsync`를 다시 하고 `profile.Data`가 이전과 깊은 비교로 같은지 보고(`ok=true`). 세션 잠금(`OnSessionEnd`)·`Reconcile`·마이그레이션 경로가 모두 지난다.
4. Stop → Play: **새 프로필**로 시작해야 한다(Mock은 서버 종료 시 사라지는 것이 정상).

**B. 실제 DataStore (`_Dev`) — CEO/PM이 설정을 켠 뒤**
1. 게임 설정 > 보안에서 'Studio에서 API 서비스 접근 허용'을 켠다. `Config.Game.STUDIO_USE_LIVE_STORE = true`.
2. Play → `LIVE 모드 store=SMT_Profiles_Dev` 배너(프로브가 통과해야 한다. 실패하면 Mock 경고가 뜨므로 설정을 다시 확인).
3. 코인·단계를 바꾸고 60초 이상 기다려 자동 저장 로그를 확인한다. Stop(BindToClose 저장) → 다시 Play → 값이 복원되는지 확인.
4. 이탈 시험: Test 탭 '로컬 서버 + 2 클라이언트'에서 한 클라이언트가 나가도 서버가 남아 있게 하고(퇴장 시 `EndSession`), `DebugBridge("readStored", {userId})`로 저장된 값을 읽어 확인한다.
5. 정리: `DebugBridge("resetProfile", {userId})`(`RemoveAsync`), `STUDIO_USE_LIVE_STORE = false`, 필요하면 API 접근을 다시 끈다.

**C. 게시본(실서버)**
- 같은 계정 이중 접속 → 먼저 있던 세션 종료·킥, 데이터 복사 없음.
- 개발자 대시보드의 'Shut down servers'로 종료 → 접속 중이던 플레이어의 진행이 보존되는지(BindToClose).
- 15분 테스트 데이터는 `ENV="Test"` 스토어에 쌓이고 출시 전 `ENV="Prod"` 전환으로 버려진다(3.2절).

### 12.5 디버그·자체 점검 진입점 (`DebugBridge`)

**구조**: `Server.Debug.DebugBridge`(Script, **Studio에서만 로드**)가 `ServerStorage.DebugBridge`(BindableFunction)를 만들고 `OnInvoke`에서 `DebugApi` 함수를 호출한다. 라이브 서버에서는 `Main`이 `Debug` 폴더를 아예 로드하지 않으며 리모트는 없다(T13).

**왜 BindableFunction인가**: `execute_luau`는 플러그인 권한 컨텍스트이고, 플러그인에서 `require`한 `ModuleScript`는 실행 중인 게임과 **모듈 캐시를 공유하지 않을 수 있다**(별도 인스턴스가 만들어져 엉뚱한 상태를 건드린다). 게임 안에서 돌고 있는 서비스를 정확히 건드리려면 게임 쪽 스크립트가 받는 입구가 필요하다. **이 가정은 아직 검증하지 못했다**(Play 모드를 열지 않았다). 첫 플레이테스트의 B-00에서 아래 순서로 확인하고 결과를 이 문서에 적는다.

```lua
-- execute_luau (datamodel_type = "Server", Play 중)
local bridge = game:GetService("ServerStorage"):WaitForChild("DebugBridge", 5)
assert(bridge, "DebugBridge 없음 — Studio가 아니거나 Debug 폴더 미배치")
local ok, res = pcall(function()
	return bridge:Invoke("ping", {})
end)
print(game:GetService("HttpService"):JSONEncode({ ok = ok, res = res })) -- JSONEncode는 HttpEnabled와 무관
```

- B-00 확인: ① `ping`이 서버의 `os.clock()`과 `DataMode`를 돌려주는가 ② `bridge:Invoke("state", {userId})`가 **게임 안 서비스의 실제 값**(코인, 가방)을 돌려주는가. 둘 다 예면 BindableFunction이 동작한다.
- **폴백**: Invoke가 막히면 `ServerStorage` 안 `StringValue`/속성 우편함(`DebugCommand` 속성에 JSON을 쓰면 `DebugBridge`가 `GetAttributeChangedSignal`로 실행하고 결과를 `DebugResult` 속성에 쓴다)을 쓴다. 속성은 DataModel 상태라 VM과 무관하다.

**명령 목록**(모든 명령은 Studio 전용, `userId` 생략 시 첫 플레이어)

| 명령 | 인자 | 기능 |
|---|---|---|
| `ping` | — | `{ time, dataMode, services }` |
| `state` | `userId?` | 코인·가방(내용·적재·용량)·단계·존·튜토리얼·세션·감점 점수 덤프 |
| `grantCoins` | `userId?, amount` | `EconomyService.add(..., "Debug")` |
| `setTier` | `userId?, category, tier` | 곡괭이·가방 단계 강제(Tool 재제작·속성 갱신) |
| `fillBag` | `userId?, oreId?, kgFraction?` | 가방 채우기(기본 돌, 가득) |
| `clearBag` | `userId?` | 가방 비우기 |
| `teleportToBand` | `userId?, band` | `MovementService.teleport`로 밴드 중앙 근처 이동 |
| `nodeStats` | — | 밴드·등급별 노드 수(생존/대기), 다음 리스폰까지 시간 |
| `forceRespawn` | — | 모든 노드 즉시 리스폰 |
| `advanceTime` | `seconds` | 노드 리스폰 시계를 앞당김(리스폰 시험용) |
| `simulateRemote` | `userId?, remote, args[]` | `Net.simulate`로 파이프라인 시험 |
| `setStrikes` | `userId?, points` | 감점 설정 |
| `killPlayer` / `unequip` | `userId?` | 사망·Tool 해제 |
| `triggerSell` | `userId?, times?` | 상인 프롬프트의 `Triggered`를 대신 호출(연타·쿨다운 시험, 거리 검사는 유지) |
| `tutorialSet` | `userId?, stepIndex` | 튜토리얼 단계 지정(QA 전용) |
| `saveRoundTrip` | `userId?` | 3.5절 Mock/Live 왕복 비교 |
| `readStored` | `userId` | Live 모드에서 `ProfileStore:GetAsync`로 저장본 읽기 |
| `resetProfile` | `userId` | 프로필 초기화(`RemoveAsync` 또는 Mock 초기화) |
| `runSelfTests` | `suite` | 12.1절 스위트 실행 |

### 12.6 골든 값 (자동·수동 검증의 기준)

**WalkSpeed**(`Formulas.walkSpeed`)

| STR | SPD | 적재/용량 | 값 |
|---|---|---|---|
| 0 | 0 | 0 | 16.0 |
| 0 | 0 | 0.5 | 12.0 |
| 0 | 0 | 1 | 8.0 |
| 1 | 0 | 1 | 8.157 |
| 50 | 0 | 1 | 12.0 (최대 감속 25%) |
| 100 | 0 | 1 | 13.333 (17%) |
| 0 | 25 | 0 | 21.6 |
| 0 | 50 | 0 | 25.333 |
| 0 | 100 | 0 | 30.0 |

**타수·채광 시간**(연속 채광 시 노드당 시간 = 타수 × 스윙 간격 ± 1프레임·지연)

| 광석(HP) | 곡괭이 1(피해 4, 0.50초) | 곡괭이 2(피해 8, 0.48초) |
|---|---|---|
| 돌 (8) | 2타, 1.00초 | **1타, 0.48초(한 방)** |
| 석탄 (28) | 7타, 3.50초 | 4타, 1.92초 |
| 구리 (80) | 20타, 10.00초 | 10타, 4.80초 |

**가방·판매·상점**: 작은 주머니 10kg(돌 10개 = 10코인), 천 가방 13kg(돌 13개 = 13코인), 가죽 가방 16kg(구리 10개 = 15kg, 80코인), 13kg에서 석탄 10개 = 12kg(1.0kg 남음 → 석탄 막힘·돌 가능). `+50%` 가방 패스 → 15kg. 펫 +35%와 패스 +50%는 `10 × (1 + 0.35 + 0.5) = 18.5kg`. 상점: 가방 1→2 = 15, 2→3 = 80, 곡괭이 1→2 = 25, 곡괭이 2→3 = `Disabled`.

**튜토리얼 코인 흐름 예**: 0 → 첫 돌 +5 → 판매 +10(돌 10개) → `SellFirst` +15 → 30 → 천 가방 −15 → 15 → `BuyClothBag` +20 → 35 → 돌 곡괭이 −25 → 10 → `BuyStonePickaxe` +25 → 35. 이후 가죽 가방(80)까지 돌 13개짜리 트립을 몇 번 돈다.

### 12.7 15분 테스트 준비 완료 기준 (QA 합격선)

1. P0 스위트 전부 통과, 12.2절 B·M·S·W·T·D 시나리오 전부 통과.
2. 15분 연속(사람 또는 `character_navigation` 반복) 서버 `[ERR]` 0, 정직한 플레이에서 `[SEC] strike` 합 ≤ `WARN_AT`의 절반.
3. X-01~X-14 전부 기대 결과. 킥 정책은 `KICK_ENABLED=false`(로그 전용)로 확인.
4. 게시본(`ENV="Test"`)에서 이중 접속·종료 시 저장 보존(12.4 C).
5. 모바일 에뮬레이터(세로·가로)에서 UI 계약(8.4절)과 홀드 버튼이 동작. 실기기 1대 확인 권장.
6. 서버 Heartbeat 합 ≤ 1ms(8명), 30분 메모리 평탄.

---

## 13. 구현 순서와 병렬화 계획

### 13.1 Phase 0 — 스캐폴드와 계약 동결 (1명, 약 0.5일)

모든 병렬 작업의 전제다. **스캐폴드 스크립트는 재실행 가능**해야 한다: 없는 인스턴스만 만들고, 이미 있는 스크립트의 `Source`는 절대 덮어쓰지 않는다(다른 에이전트의 작업을 지우지 않기 위해).

1. 2.1절 트리 전체를 `execute_luau`(Edit)로 만든다. 폴더·스크립트·모듈 이름과 클래스는 그대로.
2. 모든 모듈에 머리말 주석(영역, 역할, 의존, 공개 API)을 넣는다. 서비스는 2.5.1 틀 + 2.5.3 시그니처의 스텁(기본값 반환 또는 `Result.fail("Disabled")`)을 넣는다.
3. 완성해서 넣는 것: `Shared.Types`, `Config`(11.3절 값 전부 + `Names`), `Net.Defs.*`(리모트 14개 정의), `Util.*`, `Core.Services`, `Core.Log`, `Core.Net` 골격, `Main` 서버·클라이언트 부트.
4. `departments/dev/src/`에 미러하고 PM이 커밋한다(2.7절 규칙).
5. **완료 기준**: Studio 트리 = 2.1절 트리. Play 시작 시 `[Boot]` 표가 나오고 오류 0, `ReplicatedStorage.Remotes`에 14개, `Config.validate()`가 빈 목록, 서비스 14개가 Init/Start. 이 시점부터 계약(이름·시그니처·페이로드·속성·태그)은 **동결**한다.

### 13.2 단계별 작업

| 단계 | 기간(제안) | 영역 | 산출물 | 완료 기준 |
|---|---|---|---|---|
| Phase 1 | 1~2일 | A1 | `Net`(파이프라인·스키마·레이트), `Security`, `RateLimiter`, `TxGuard`, `Log`, `BootCheck`, 클라이언트 `NetClient`·`Main`·`Platform` | `NetSuite`·`BootSuite` 통과 |
| | | A2 | ProfileStore 설치(3.1), `DataService`(Live/Mock), `PlayerService`(훅·앵커·킥), `StateService`, `ProfileTemplate`·`Migrations`·`DataValidator`, `ClientState` | `DataSuite` 통과, Mock 왕복 성공, 속성·leaderstats·스냅샷 수신 |
| | | A3 | Config 12개 자식 + `Formulas` + `Strings.*.Items` | `ConfigSuite`·`FormulaSuite` 통과 |
| | | A9 | 그레이박스 맵(`ZoneOrigin`, `Merchant`, 스폰 8+, `OreSpawn` 다수, `TutorialTargets`) + 노드·곡괭이 **임시 템플릿**(단색 블록) | `BootCheck`의 맵 항목 통과. 아트는 이후 교체 |
| | | A8 | `Hud`/`ShopUi`/`ToastUi` 골격(8.4절 이름 준수), 로딩 화면 | 이름 계약 점검 통과 |
| Phase 2 | 2~3일 | A5 | `EconomyService`, `BagService`, `MovementService`(+속도 검사), `StatsService` 스텁, `HudController` | `BagSuite`·`MovementSuite` 통과, 무게별 속도 측정 일치 |
| | | A4 | `NodeService`, `MiningService`, `ZoneService`, 클라이언트 채광 컨트롤러군·`NodeUi`·연출 | `NodeSuite`·`MiningSuite` 통과, M-시리즈 시나리오 |
| | | A6 | `SellService`, `ShopService`, `ToolService`, `ShopController`, `PromptLocalizer` | `SellSuite`·`ShopSuite` 통과, S-시리즈 |
| | | A7 | `TutorialService`, `TutorialController`, `ArrowController`, `ToastController`, `Strings.*.Tutorial` | `TutorialSuite` 통과, T-01 |
| Phase 3 | 1일 | A10 | 스위트 전체, `DebugBridge`, 시나리오 실행, 익스플로잇 시뮬레이션 | 12.7절 합격선 |
| 게시 | 0.5일 | PM·CEO | `ENV="Test"`, 최대 인원 8, 게시, 테스터 접근 권한 | 12.4 C 항목 |

**의존 순서(크리티컬 패스)**: A1·A3 → A2 → A5 → A4·A6 → A7 → A10. 병렬로 시작할 수 있는 이유는 Phase 0의 스텁·계약이 모든 영역의 호출 대상을 이미 만들어 두기 때문이다(구현이 비어 있어도 호출은 성립한다). 계약 테스트는 구현 전에는 실패하는 것이 정상이다.

**절단선(일정이 밀릴 때)**: 아래 P1·P2를 미뤄도 15분 테스트는 가능하다.
- P1: `Analytics` 본문(스텁은 남김), `ErrorReporter`·`Telemetry`, `PromptLocalizer`, `LoadingScreen`, `PortalStub`, `Config.Assets`·`Fx` 풍부화, `Strings` 영어 검수.
- P2: `DebugOverlay`, `ShopStation`, 정적 스위트(`OwnershipSuite`, `LiteralSuite`).
- **미루면 안 되는 것**: `Net` 파이프라인·스키마·레이트 리밋(D1), 서버 스윙 루프·전역 스윙 시계(D2, D3), `profile.Data` 단일 원본과 Mock 기본(D5, D6), 서버 소유 WalkSpeed와 속도 검사(D8), 트랜잭션 무양보 규칙.

### 13.3 병렬 작업 규칙 (Studio 한 개)

- `multi_edit`/`execute_luau`는 자기 영역 경로에만. 남의 영역 변경은 `change-requests.md`로 요청한다.
- 플레이테스트는 PM이 락을 준 한 명만. 플레이테스트 중 다른 에이전트는 Edit 변경을 하지 않는다.
- 스크립트를 고치면 같은 경로로 `departments/dev/src/`에 미러한다. 큰 단위를 마치면 사용자에게 Studio 저장(Ctrl+S)·게시를 안내한다(CLAUDE.md).
- 호출 전 `list_roblox_studios`로 `studio_id`를 확인한다(0.3절 관측: 이 조사 중에 id가 두 번 바뀌었다).
- **외부로 내보낼 데이터**(테스트 결과 시트, 작업 보드, 결정 로그, 이 문서의 요약)는 PM이 노션 'SimpleMinerTycoon 본사' 아래에 올린다. 이 문서와 코드는 레포가 원본이다.

---

## 14. 후속 단계 연결 지점 (플러그인 방식으로 끼운다)

이번 주에 만들어 둔 훅·저장 칸에 아래처럼 붙는다. **기존 서비스 본문 수정이 필요 없도록** 설계했다.

| 기능(단계) | 붙는 자리 | 이번 주에 이미 있는 것 | 나중에 하는 일 |
|---|---|---|---|
| 훈련 기구·STR/SPD(2) | `StatsService` 레벨 반환, `MovementService.refresh`, `MiningService.computeDamage`가 `getDamageMultiplier` 호출 | `Machines`, `StatXp` 필드, WalkSpeed 공식(STR/SPD 입력), 데미지 보너스 호출 | `MachineService`(접속 중 자동 XP 틱, 직접 훈련 3배), `StatsService` 레벨 계산, 기구 UI |
| 집(2) | `SellService.registerMultiplier("House")`, `ShopService` `REQUIRE_NEARBY`, `HouseLevel` | 배율 파이프라인, 상점 근접 검사, 필드 | 집 서비스·외형, 장착 슬롯 |
| 펫·캠프(2) | `BagService.registerCapacityBonus("Pets")`, `NodeService.damageNode`의 `DamageSource.Kind="Camp"` | `Pets` 필드(`CartCoins`, `CartUpdatedAt`), 용량 보너스 등록점, 피해 출처 타입 | `PetService`, `CampService`(캠프 피해→즉시 코인 환산→수레), 오프라인 수레(`Session.LastLogin`) |
| 포탈 2~8(2) | `Config.Zones.Enabled`, `ZoneService`, `MovementService.teleport` | 존 8개 정의, 해금 판정, 순간이동 API(유예 포함), `Zones.MaxUnlocked` | 포탈·존 맵, `Player:RequestStreamAroundAsync`(텔레포트 전 스트리밍), 존별 상인·알. 상점·채광의 존 해금 검사는 이미 동작한다 |
| 환생(2) | `ProfileTemplate.resetPaths`, `Config.Data.REBIRTH_RESET_PATHS`, 속성 `Rebirths`, leaderstats | 초기화/유지 경로, `Rebirth` 필드, CEO 초안이 읽는 속성 | `RebirthService`, `SellService.registerMultiplier("Rebirth")`, 토큰 트리 UI, CEO 초안 배치 |
| 가챠·가챠 곡괭이(2) | `MiningService.registerDamageModifier/registerDropModifier`, `Gear.PickaxeSkinId`, `StepUp` | 수정자 등록점, 저장 칸 | `Config.Gacha`(확률표 단일 모듈 + `validate()`가 합 100% 검사), `GachaService`, 천장 카운트, `PolicyService` 캐시 → 확정 구매 탭 |
| 결제(2) | `Purchases.ProcessedReceipts`, `PurchaseService`(2단계 신설) | 영수증 저장 칸, 치명 상태 플래그(`DataCritical`) | `MarketplaceService.ProcessReceipt`는 **한 곳**(`PurchaseService`)만 설정하고 `registerProduct(productId, handler)`로 위임. 영수증 ID를 기록하고 `Profile:Save()` 한 뒤에만 `PurchaseGranted`(기획안). 치명 상태에서는 `NotProcessedYet` |
| 분석(1~2) | `Core.Analytics` 3개 함수 | 호출 위치 전부 | 본문을 `AnalyticsService`로 연결, `Config.Analytics.ENABLED=true` |
| 순위표(3) | leaderstats, `Stats`, `Abyss` | `코인` 칸, 누적 통계 | `OrderedDataStore` 서비스(서버 한정 + 전체) |
| 끝없는 심연(4) | `Config.Ores` 층 배율, `Abyss` | 광석·노드 데이터 주도 구조, 노드 속성 | 층 생성기(가치 ×2.2, HP ×2, 무게 +3%), 곡괭이 강화 |
| 리텐션(3) | `Retention`, `Codex`, `Season` | 저장 칸 | 출석·플레이타임·퀘스트·코드·도감·시즌 서비스 |
| 서버 인원 증가 | `Net.fireNear` | 단순 순회(8명 가정) | 공간 해시, 노드 알림 반경 조정 |

---

## 15. 리스크, 이 안의 비용, 열린 질문

### 15.1 리스크

| # | 리스크 | 영향 | 대응 |
|---|---|---|---|
| R1 | `execute_luau`의 모듈 캐시가 게임과 분리돼 디버그 호출이 엉뚱한 인스턴스를 만진다 | 테스트 자동화 불가 | `DebugBridge`(BindableFunction), 폴백은 속성 우편함. QA B-00에서 첫 검증 |
| R2 | Studio API 접근이 꺼져 있어 실제 저장을 시험하지 못한다 | 저장 버그를 늦게 발견 | Mock 왕복 시험 + CEO가 설정을 켠 `_Dev` 시험(12.4 B) + 게시본 `ENV="Test"` 시험(12.4 C) |
| R3 | ProfileStore 원문을 직접 확인하지 못하고 요약 도구로만 봤다 | 공급망 | 설치자가 SHA와 원문을 직접 확인(3.1절) |
| R4 | 모바일 홀드 입력: `MineButton` 위치·다중 터치 | 모바일 이탈(15분 테스트 직격) | 입력 객체 추적, 에뮬레이터·실기기 시험(U-01, M-12) |
| R5 | 스트리밍 때문에 먼 노드·상인 프롬프트가 안 보임 | 튜토리얼·가방 가득 화살표 오작동 | 상인·원점·스폰 `Persistent`, 노드 `Atomic`, 화살표 좌표는 서버 계산 |
| R6 | 8명이 공유하는 노드가 고갈됨(특히 희귀 60초 리스폰) | 이탈 | 슬롯 수 권장(60/50/60), `nodeStats`로 15분 테스트에서 측정, 맵 조정 |
| R7 | 지연이 큰 모바일에서 속도 검사 오탐 | 정직한 플레이어 되돌림 | 3초 누적 창, 최대 허용 속도, 유예, 15분 테스트는 킥 없음 |
| R8 | 아트 레퍼런스의 `ToonOutline`(Highlight)이 노드에 쓰이면 동시 렌더 상한을 넘음 | 외곽선 누락·성능 | 노드 템플릿 금지(6.2절). 대체 외곽선 기법은 디자인팀이 정한다(열린 질문 Q15) |
| R9 | 곡괭이 슬래시 애니메이션이 기본 Animate 스크립트에 의존(R15·R6 차이) | 연출 품질 | R15 권장(2.6절). 커스텀 애니메이션은 에셋 ID가 생기면 `Config.Assets`로 |
| R10 | Studio 연결이 중간에 끊기고 `studio_id`가 바뀜(관측됨) | 에이전트 작업 실패 | 호출 전 `list_roblox_studios`, 실패 시 재확인 |
| R11 | 여러 에이전트의 동시 편집 | 덮어쓰기·충돌 | 소유 영역, 비파괴 스캐폴드, 플레이테스트 락 |
| R12 | ProfileStore의 Studio 감지가 이번 같은 `502` 오류를 놓침 | 로딩 지연·킥 | Studio 기본 Mock, 명시 옵션에서만 Live(D6) |
| R13 | 공개 Config로 밸런스가 노출됨 | 낮음 | 감수. 제재 정책(감점·킥)은 비공개 `SecurityConfig` |
| R14 | 튜토리얼 보상 배분이 실제 가격 흐름과 어긋남 | 중간 구매 막힘 | 제안값, 15분 테스트로 확정. `Config`만 바꾸면 된다 |

### 15.2 PM이 다른 안과 비교·통합할 때

**이 안이 비용을 내는 곳**: ① `Net` 파이프라인·스키마·레이트 리미터·`Security`·`BootCheck`·`DebugBridge`로 **초기 구현량이 늘어난다**(추정 1.5~2일). ② 계약 동결과 영역 분할로 Phase 0에 조율 시간이 든다. ③ 15분 테스트에 직접 필요 없는 항목(분석 본문, 오류 보고, 텔레메트리)이 P1/P2로 분리돼 있어 일정 압박 때 자를 수 있다.

**통합 시 반드시 지킬 핵심 5가지**: ① 서버가 스윙을 발생시키고 전역 스윙 시계를 둔다(D2·D3) ② 모든 C2S가 단일 `Net` 파이프라인을 지난다(D1) ③ `profile.Data`가 단일 원본이고 Studio는 기본 Mock이다(D5·D6) ④ WalkSpeed 서버 소유 + 위치 기반 속도 검사 + 텔레포트 API 단일화(D8) ⑤ 후속 단계가 끼울 등록 훅과 저장 칸을 지금 모양만 만든다(D11·D12).

### 15.3 열린 질문 (기본값으로 진행하되 확정이 필요한 것)

| # | 질문 | 이 문서의 기본값 | 누가 |
|---|---|---|---|
| Q1 | 시작 근력·스피드 레벨을 0으로 둘지 1로 둘지. 기획안 표('근력 Lv 1 → 49%')와 시뮬레이터는 1부터, 이번 주 지시는 0 | **0**(가득 차면 정확히 −50%). `Config.Stats.WEEK1_*`로 바꾼다 | CEO |
| Q2 | 8명이 HP를 공유하는 노드의 광석은 누가 받나(마지막 타격자 / 기여도 분배 / 선점) | **마지막 타격자**. 기여도는 이미 기록 | CEO/PM |
| Q3 | 눌러 둔 채 다음 노드로 자동 이어지는 '자동 재타깃'을 허용할지(AFK 채광 우려) | **허용**(모바일 홀드 UX). 서버 측은 영향 없음(`AUTO_RETARGET` 한 줄) | CEO |
| Q4 | 서버 채광 사거리: 클라이언트 10, 서버 10+3(지연 여유) | **13** | PM |
| Q5 | 상점을 HUD 버튼으로 어디서나 열지, 상인 옆 `ShopStation`에서만 열지 | **어디서나**(집이 생기면 전환) | CEO |
| Q6 | 게임 설정: 최대 인원 60 → 8, 'Studio에서 API 서비스 접근 허용'(저장 시험) | CEO가 설정(2.6절) | CEO |
| Q7 | 15분 테스트의 보안 정책: 킥을 끄고 로그만 | **킥 off** | PM |
| Q8 | 사망 시 가방을 잃는지 | **유지**(페널티 없음) | CEO |
| Q9 | 튜토리얼 보상 배분(5/15/20/25/15/20 = 100)과 7단계 '존 2 티저'(코인 목표 표시) | 제안값 | PM/밸런스 |
| Q10 | 영어 문구 검수(11.4절 표) | 초안 | CEO |
| Q11 | 노드 슬롯 수와 배치(입구 60 / 중층 50 / 심층 60 시작값) | 시작값 | 디자인 |
| Q12 | 스폰 위치: 허브 vs 존 1 입구 | **존 1 입구**(기존 `SpawnLocation`은 A9가 이관) | 디자인/PM |
| Q13 | leaderstats 이름을 한국어('코인')로 둘지 | **한국어**(CEO의 '환생' 초안과 통일) | CEO |
| Q14 | ProfileStore 고정 버전과 환경 운영(`Test`→`Prod`는 빈 DB로 시작) | 3.1·3.2절 | PM |
| Q15 | 아트의 `ToonOutline`(Highlight) 정책: 노드에는 쓰지 못함, 대체 외곽선 기법 | 노드 금지 | 디자인 |
| Q16 | 핫바를 숨기고 곡괭이를 항상 장착하는 방식 | **숨김**(모바일 단순화) | PM |
| Q17 | 첫 15분 흐름 0분의 '튜토리얼 펫 1마리'는 펫이 없는 이번 주에 제외 | **제외** | CEO |

---

## 부록. 문서 이력과 검증

| 일자 | 내용 |
|---|---|
| 2026-11-09 | 제안 A 초안(개발팀 리드 아키텍트). Studio 읽기 전용 조사, ProfileStore 공식 문서·소스 요약 확인, 코드 조각 31개 컴파일 확인, Config 수치 재계산 검증 |

**이 문서를 고칠 때의 규칙**: 이름·시그니처·페이로드·속성·태그(계약)를 바꾸면 이 문서를 먼저 고치고 PM 승인을 받는다. 값(숫자)만 바꾸는 것은 해당 `Config` 자식 모듈의 소유 영역이 하고, 기획안과 달라지면 기획안(원본)을 먼저 고친다.
