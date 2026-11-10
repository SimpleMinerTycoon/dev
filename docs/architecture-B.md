> **이 계획(`docs/plans/phase1-plan.md`)으로 대체됨.** 구현 기준은 그 문서의 4장(인터페이스 계약)과 부록 A다. 이 문서는 설계 기록으로만 남긴다. (2026-11-10)

# SimpleMinerTycoon · 1주 차 프로토타입 기술 아키텍처 (안 B: 린·패스트)

| 항목 | 내용 |
|---|---|
| 작성 | 개발팀 리드 아키텍트 (안 B) |
| 작성일 | 2026-11-09 |
| 기준 문서 | `docs/SimpleMinerTycoon_기획안.md` v0.1(2026-11-08), `docs/GAME_DESIGN.md`, `sim/balance.py`·`rebirth.py`·`stepup.py`, CEO 초안 `scripts/RebirthStars.server.lua`·`RebirthChatTag.client.lua` |
| 상태 | 설계안. Studio는 읽기 전용으로만 점검했고 변경하지 않았다. 커밋 없음 |
| 읽는 사람 | PM(총괄), 개발팀 구현 에이전트, QA 에이전트, 디자인팀(맵·에셋 계약) |
| 단계 | 로드맵 1번 상자(1주 차 프로토타입) → 게이트 '15분 테스트'(5명 중 이탈 0) |

목차: 0 한눈에 보기 · 1 범위 · 2 Studio 계층과 소유 영역 · 3 데이터 · 4 리모트 · 5 채광 · 6 광석 노드 · 7 가방과 이동 · 8 판매 · 9 상점·Tool · 10 첫 15분 · 11 분석·로깅 · 12 규약 · 13 모듈 계약 · 14 테스트 계획 · 15 2단계 훅 지도 · 16 위험·함정 · 17 열린 질문 · 부록 A 스켈레톤 · 부록 B Config 데이터

---

## 0. 한눈에 보기

**한 문장 요약.** 서버가 모든 판정을 하고, 클라이언트는 의도 두 가지(`MineTarget`, `ShopBuy`)만 보내며, 상태는 속성(Attribute)으로 복제하고, 서버 시작은 `Main` 한 곳에서 순서대로 한다. 스크립트 41개(그중 10개는 숫자·문구만 담은 데이터 모듈)를 8개 영역으로 나눠 서로 같은 파일을 건드리지 않고 병렬로 구현한다.

### 0.1 요청 항목별 결정

| # | 항목 | 결정 | 장 |
|---|---|---|---|
| 1 | Studio 계층 | 서버 Script 2 + ServerStorage 모듈(서비스 14, 벤더 1, 테스트 2) + `ReplicatedStorage.Shared` 공용 모듈 16 + 클라이언트 LocalScript 6. 영역 A·B·C·D·E·U·Q(코드)와 M(맵·에셋) | 2 |
| 2 | 데이터 | ProfileStore(공식 MadStudioRoblox). 키 `Player_<UserId>`. 스키마는 `ProfileTemplate` 한 파일에 기획안 '저장' 항목 전부 + 예약 필드. 프로필이 로드된 뒤에만 캐릭터를 스폰(`CharacterAutoLoads=false`). 상태는 Player·노드 속성으로 복제(스냅샷 RPC 없음, leaderstats는 2단계) | 3 |
| 3 | 리모트 | 4개: `MineTarget`, `ShopBuy`(클라→서버), `MineFeedback`, `Notify`(서버→클라). RemoteEvent 3, RemoteFunction 1, UnreliableRemoteEvent 0. 토큰 버킷 레이트 리밋 | 4 |
| 4 | 채광 | 클라이언트는 홀드 입력과 타깃 선택만. 서버 Heartbeat 루프가 곡괭이 간격마다 타격 | 5 |
| 5 | 광석 노드 | 맵의 `OreSpawn` 태그 + `Band` 속성 → 서버가 템플릿을 Clone. HP·상태는 노드 속성으로 복제 | 6 |
| 6 | 가방·이동 | 가방은 kg 합계로 저장. WalkSpeed는 서버만 정하고 1초 검사(120%)로 감시 | 7 |
| 7 | 판매 | ProximityPrompt, 서버가 yield 없이 한 번에 정산. 배율은 `Modifiers` 한 곳 | 8 |
| 8 | 상점·곡괭이 Tool | 순서 구매(다음 단계만), 존 해금 검사, 템플릿 Model로 Tool 생성 | 9 |
| 9 | 첫 15분 | 데이터 주도 6단계 + 3D 화살표. 보상 합계 100코인 | 10 |
| 10 | 분석·로깅 | AnalyticsService 이름 그대로의 no-op 스텁, `[SMT][태그]` 로그 | 11 |
| 11 | 규약 | `--!strict`, 부작용 없는 모듈 + `init()`, Config·Strings는 영역별 자식 모듈 | 12 |
| 12 | QA | `SelfTest`(Edit 모드), `DevCall`(서버 개발 브리지), 체크리스트 T-xx | 14 |

### 0.2 설계 원칙 (안 B)

1. **서버가 정한다.** 클라이언트가 보내는 것은 노드 ID와 상점 항목뿐이다. 금액·무게·피해·시간은 받지 않는다.
2. **리모트는 4개.** 나머지는 속성으로 복제한다. 리모트가 늘 때만 이 문서(§4)와 `Config.Core.Remotes`를 고친다.
3. **상태 복제는 속성으로.** HUD 값은 Player 속성, HP는 노드 속성. 별도 스토어·스냅샷·리듀서 없음.
4. **초기화는 `Main` 한 곳.** 서비스는 서로 직접 `require`하되 방향이 한쪽이다(§2.5). 이벤트 버스 없이 직접 호출과 콜백 2종(`onLoaded`, `onChanged`)만 쓴다.
5. **스키마는 한 파일, 추가만 한다.** 이름·의미를 바꾸는 변경만 `Version` 올림 + `migrate`가 필요하다.
6. **훅은 한 곳(`Modifiers`).** 1주 차에는 항등값. 2단계 이후는 이 파일과 해당 기능 서비스만 확장한다.
7. **숫자는 Config, 문구는 Strings.** 서버는 사용자에게 보이는 문장을 만들지 않고 코드·키만 보낸다.
8. **기능 단위로 소유한다.** 한 영역이 서버·클라이언트·Config 자식·Strings 자식을 모두 갖는다.
9. **계약 먼저.** Step 0에서 모든 스크립트를 시그니처 스텁으로 만들어 처음부터 끝까지 돌게 한 뒤 채운다.
10. **재실행 가능.** 코드는 미러 repo, 맵·에셋은 디자인팀 빌드 스크립트가 원본이다.

### 0.3 일부러 만들지 않는 것 (1주 차에 필요 없음)

| 만들지 않는 것 | 대신 |
|---|---|
| 서비스 프레임워크(Knit, Flamework, Matter 등) | `Main`의 init 순서 + 직접 `require` |
| 이벤트 버스·시그널 라이브러리 | 직접 함수 호출, 콜백 2종 |
| 상태 스토어(Rodux), UI 프레임워크(Roact, Fusion) | 속성 + `UiKit.create` 한 함수 |
| 클라이언트 예측·되감기 | 서버 루프 + 속성 복제 (지연 100ms 안쪽은 체감 차이 없음) |
| 노드 풀링·청크 스트리밍 | 노드 150개 이하, 리스폰 때 Clone/Destroy |
| 범용 인벤토리·아이템 DB | 곡괭이·가방 단계 정수 + 가방 안 광석 개수 딕셔너리 |
| 자체 리모트 코드 생성 | `Net` 한 모듈(공용) |
| Rojo·Wally 등 로컬 동기화 | 사용 안 함(미러만) |
| StarterPack·StarterCharacterScripts·ReplicatedFirst·로딩 화면 | 사용 안 함. Tool은 서버가 지급, 클라이언트 스크립트는 StarterPlayerScripts, 로드 중에는 HUD를 숨기고(`DataLoaded` 전) 기본 로딩만 쓴다(로딩 화면은 2단계) |

---

## 1. 범위와 기획안 대응

### 1.1 기획안 조항 → 1주 차 구현 위치

| 기획안 | 1주 차 | 위치 |
|---|---|---|
| 채광 조작: 마우스 왼쪽·터치·게임패드 R2 홀드 | 구현 | `MiningInput`(C2) |
| 채광 판정: 거리 10스터드, 스윙 간격, 노드 HP | 구현 | `MiningService`·`NodeService`(C1) |
| 광석 노드 서버 공유, 리스폰 15/30/60초 | 구현 | `NodeService`, `Config.World` |
| 존 1 광석 3종(돌·석탄·구리), 입구·중층·심층 구성 | 구현 | `Config.World` |
| 가방 kg, 가득 차면 채광 정지, WalkSpeed 공식 | 구현(STR=SPD=0 고정) | `BagService`, `MovementService`, `Formulas` |
| 1초 속도 검사 120% | 구현 | `MovementService` |
| 판매(존 입구 상인) | 구현 | `SellService` |
| 곡괭이 1~2단계, 가방 1~3단계 구매 | 구현(표는 16·14단계 전부 입력, 존 1 해금분만 구매 가능) | `ShopService`, `Config.Items` |
| 저장(ProfileStore) | 구현 | `DataService`, `ProfileTemplate` |
| 첫 15분 중 1·2·3번과 5번의 가방+구리 | 구현 | `TutorialService`, `ObjectiveGui` |
| 튜토리얼 펫, 기구 안내(4번), 포탈 2 해금(6번) | 제외(2단계) | 훅 §15 |
| 집·훈련 기구·근력/스피드 스탯·펫·캠프·포탈 2~8·환생·가챠·패스·분석·리더보드 | 제외 | 훅 §15, 스키마 필드는 이미 있음 |
| 분석 이벤트 | 스텁 | `Analytics` |
| 한국어·영어, 모바일 우선 UI | 구현 | `Strings`, `UiKit`, 각 GUI |
| 저사양 이펙트 축소 옵션 | 훅만(`Settings.LowFx`) | `NodeFx`가 단일 함수로 판정 |

### 1.2 Studio 현재 상태 (2026-11-09, 읽기 전용 점검)

- `Workspace`: `Terrain`, `Baseplate`(2048×16×2048, 윗면 y=0), `SpawnLocation`(0, 0.5, 0, 12×1×12, Neutral).
- `ServerStorage.ArtReference`(곡괭이 샘플 4종, 스타일 샘플 3종)만 존재한다. `ServerScriptService`, `ReplicatedStorage`, `StarterGui`는 비어 있다. 스크립트 0개.
- 설정값: `Workspace.StreamingEnabled = true`, `Players.CharacterAutoLoads = true`, `Players.RespawnTime = 3`, `Players.MaxPlayers = 60`, `StarterPlayer.CharacterWalkSpeed = 16`, `StarterGui.ScreenOrientation = Sensor`, `DevTouchMovementMode = UserChoice`.
- `GAME_DESIGN.md`는 서버 인원 설정이 50이라고 적었지만 실제 값은 60이다. 기획안의 목표는 8명이다(§2.8, §17).
- PlaceId 95514498463321, UniverseId(GameId) 10775352099.

---

## 2. Studio 계층과 소유 영역

### 2.1 영역(소유권) 요약

| 영역 | 이름 | 소유하는 것 | 규모 |
|---|---|---|---|
| **A** | 코어·데이터 | `Main`, `DataService`, `ProfileTemplate`, `CharacterService`, `Modifiers`, `Analytics`, `Net`, `Log`, `Config`·`Strings` 집계 모듈, `Config.Core`, 벤더 `ProfileStore`, 스켈레톤 빌더 | M |
| **B** | 플레이어(경제·가방·이동·판매) | `EconomyService`, `BagService`, `MovementService`, `SellService`, `Formulas`, `Config.Player` | M |
| **C1** | 채광 서버 | `NodeService`, `MiningService`, `Config.World`, `Strings.World` | L |
| **C2** | 채광 클라이언트 | `MiningInput`, `NodeFx` | L |
| **D** | 상점·곡괭이 | `PickaxeService`, `ShopService`, `ShopGui`, `Config.Items`, `Strings.Items` | M |
| **E** | 튜토리얼 | `TutorialService`, `ObjectiveGui`, `Config.Tutorial`, `Strings.Tutorial` | M |
| **U** | HUD·공통 UI | `HudGui`, `ToastGui`, `UiKit`, `Config.Ui`, `Strings.Hud` | M |
| **Q** | QA·테스트 | `DevTools`, `Tests.SelfTest`, `Tests.DevCommands` | M |
| **M** | 맵·에셋(디자인팀) | `Workspace.Map`, `ReplicatedStorage.Assets.*` | L |

크기 표시(S/M/L)는 상대 비교다. C1·C2는 같은 기능의 서버/클라이언트라서 에이전트 둘이 동시에 일할 수 있다(계약은 §5, §13).

### 2.2 서버 (ServerScriptService, ServerStorage)

| 경로 | 종류 | 역할 | 영역 |
|---|---|---|---|
| `ServerScriptService.Main` | Script | 서버 부팅. 서비스 `init` 순서와 콜백 배선(§13.1) | A |
| `ServerScriptService.DevTools` | Script | Studio 전용. `ServerStorage.DevCall`(BindableFunction)을 만들고 `DevCommands`로 연결. 라이브 서버에서는 바로 `return` | Q |
| `ServerStorage.ArtReference` | Folder | 기존 아트 레퍼런스. 건드리지 않는다 | — |
| `ServerStorage.Vendor.ProfileStore` | ModuleScript | MadStudioRoblox/ProfileStore 원본(Apache-2.0). 수정 금지, 상수는 `SetConstant`로 | A |
| `ServerStorage.Services.ProfileTemplate` | ModuleScript | 저장 스키마의 유일한 원본(타입 + 기본값 + `migrate`) | A |
| `ServerStorage.Services.DataService` | ModuleScript | 프로필 세션(로드·접근·해제), 모드(Live/Mock) | A |
| `ServerStorage.Services.CharacterService` | ModuleScript | 로드 완료 후 스폰, 사망 후 재스폰, 캐릭터 생성 때 서비스 호출 순서 고정 | A |
| `ServerStorage.Services.Modifiers` | ModuleScript | **훅 모음**: 피해·용량·판매 배율·스탯 레벨. 1주 차는 항등값 | A |
| `ServerStorage.Services.Analytics` | ModuleScript | AnalyticsService no-op 스텁 3종 | A |
| `ServerStorage.Services.EconomyService` | ModuleScript | 코인 증감의 유일한 통로 | B |
| `ServerStorage.Services.BagService` | ModuleScript | 가방 단계·용량·내용물·가득 상태, 속성 발행 | B |
| `ServerStorage.Services.MovementService` | ModuleScript | WalkSpeed 계산·적용, 1초 속도 검사, 텔레포트 | B |
| `ServerStorage.Services.SellService` | ModuleScript | 상인 ProximityPrompt 연결, 판매 정산 | B |
| `ServerStorage.Services.NodeService` | ModuleScript | 노드 스폰·HP·파괴·리스폰, ID 조회 | C1 |
| `ServerStorage.Services.MiningService` | ModuleScript | `MineTarget` 처리, 채광 세션, 타격 루프, 파괴 보상 | C1 |
| `ServerStorage.Services.PickaxeService` | ModuleScript | 곡괭이 단계·능력치, Tool 생성·지급·교체 | D |
| `ServerStorage.Services.ShopService` | ModuleScript | `ShopBuy` 처리, 구매 규칙 | D |
| `ServerStorage.Services.TutorialService` | ModuleScript | 단계 진행·보상·속성 발행 | E |
| `ServerStorage.Tests.SelfTest` | ModuleScript | Edit 모드에서도 도는 순수 점검(공식·Config·맵·템플릿) | Q |
| `ServerStorage.Tests.DevCommands` | ModuleScript | `DevCall` 명령 구현(§14.3) | Q |
| `ServerStorage.DevCall` | BindableFunction | 런타임에 `DevTools`가 생성(Studio 전용) | Q |

### 2.3 공용 (ReplicatedStorage)

| 경로 | 종류 | 역할 | 영역 |
|---|---|---|---|
| `ReplicatedStorage.Shared.Config` | ModuleScript(집계) | 자식 6개를 `{ Core, Player, World, Items, Tutorial, Ui }`로 묶어 반환. 이 파일만 A가 관리 | A |
| `…Config.Core` | ModuleScript | 리모트 표, 속성·태그 이름, 로그 레벨, 저장 설정 | A |
| `…Config.Player` | ModuleScript | 시작 상태, 이동 공식 상수, 가방, 판매, 속도 검사 | B |
| `…Config.World` | ModuleScript | 채광 상수, 등급, 밴드, 존, 광석, 노드 | C1 |
| `…Config.Items` | ModuleScript | 곡괭이 16단계, 가방 14단계 | D |
| `…Config.Tutorial` | ModuleScript | 튜토리얼 단계 | E |
| `…Config.Ui` | ModuleScript | 색·크기·사운드 ID 등 디자인 토큰 | U |
| `ReplicatedStorage.Shared.Strings` | ModuleScript(집계) | 자식 4개 병합, `Strings.get`, `Strings.locale` | A |
| `…Strings.Hud` | ModuleScript | HUD·토스트·오류·입력 안내 | U |
| `…Strings.World` | ModuleScript | 존·광석 이름, 채광 피드백 | C1 |
| `…Strings.Items` | ModuleScript | 곡괭이·가방 이름, 상점 문구 | D |
| `…Strings.Tutorial` | ModuleScript | 목표 문구 | E |
| `ReplicatedStorage.Shared.Formulas` | ModuleScript | 순수 공식(이동 속도, 타수, 판매액) | B |
| `ReplicatedStorage.Shared.Net` | ModuleScript | 리모트 생성·접속·레이트 리밋(서버/클라이언트 겸용) | A |
| `ReplicatedStorage.Shared.Log` | ModuleScript | 로거 | A |
| `ReplicatedStorage.Shared.UiKit` | ModuleScript | 테마 + `create` + 숫자 서식 | U |
| `ReplicatedStorage.Assets.Nodes` | Folder | 광석 노드 템플릿 Model(`Stone`, `Coal`, `Copper`) | M |
| `ReplicatedStorage.Assets.Pickaxes` | Folder | 손에 드는 곡괭이 템플릿 Model(`Pickaxe_1`…) | M |
| `ReplicatedStorage.Assets.Fx` | Folder | (선택) 파편·사운드 템플릿 | M, C2 |
| `ReplicatedStorage.Remotes` | Folder | `Net.init()`이 부팅 때 생성(정적 인스턴스 없음) | A |

### 2.4 클라이언트와 Workspace

| 경로 | 종류 | 역할 | 영역 |
|---|---|---|---|
| `StarterPlayer.StarterPlayerScripts.MiningInput` | LocalScript | 홀드 입력, 타깃 선택·유지, `MineTarget` 전송, 자동 장착, 스윙 연출 | C2 |
| `StarterPlayer.StarterPlayerScripts.NodeFx` | LocalScript | 노드 HP 바, 타격·파괴 연출, `MineFeedback` 처리, 사운드 | C2 |
| `StarterGui.HudGui` (ScreenGui, `ResetOnSpawn=false`) + `Main`(LocalScript) | ScreenGui | 코인, 가방 막대, 상점 버튼, 가득 배너, 개발 모드 배지, 기본 백팩 UI 끄기 | U |
| `StarterGui.ToastGui` + `Main` | ScreenGui | `Notify` 토스트 | U |
| `StarterGui.ShopGui` + `Main` | ScreenGui | 상점 패널, `ShopBuy` 호출 | D |
| `StarterGui.ObjectiveGui` + `Main` | ScreenGui | 목표 패널, 3D 화살표, 가방 가득 시 입구 화살표 | E |
| `Workspace.Map.Zone1` | Folder | 초원 채석장(`Zone` 속성 = 1). 하위 구성은 §2.6 | M |
| `Workspace.Nodes` | Folder | `NodeService`가 부팅 때 만드는 라이브 노드 모음 | C1 |

클라이언트 스크립트는 서로 `require`하지 않는다. 각자 `Net`·`Config`·`Strings`와 속성만 본다(그래서 클라이언트에는 부팅 모듈이 없다).

### 2.5 의존 방향 (순환 금지)

번호가 큰 쪽이 작은 쪽만 `require`한다. 위로 알려야 할 때는 `Main`이 등록한 콜백을 쓴다.

```
L0  Config, Strings, Log, Net, Formulas                      (공용. Net은 Config·Log만 쓴다)
L1  ProfileTemplate, Analytics, DataService
L2  Modifiers, EconomyService, NodeService
L3  BagService, PickaxeService, TutorialService
L4  MovementService, MiningService, SellService, ShopService
L5  CharacterService
```

- `BagService`가 바뀌면 `MovementService.refresh`를 알려야 한다. `BagService`는 `MovementService`를 모르고 `Bag.onChanged(fn)`만 제공한다. 배선은 `Main`이 한다.
- 프로필 **읽기**는 누구나 `DataService.get(player)`로 할 수 있다. **쓰기**는 §3.6의 소유 서비스만 한다.

### 2.6 맵 계약 (디자인팀이 만들고 개발팀이 읽는다)

```
Workspace
└─ Map (Folder)
   └─ Zone1 (Folder, 속성 Zone = 1)
      ├─ OreSpawns (Folder)          Part × N   ← 태그 OreSpawn, 속성 Band = "Entrance"/"Mid"/"Deep"
      ├─ Markers   (Model, ModelStreamingMode = Persistent)
      │     └─ Part × 3              ← 태그 BandMarker, 속성 Band (각 밴드의 중심점. 화살표 대체 목표·QA 거리 검증)
      ├─ Merchant  (Model, 태그 Merchant, Persistent)
      │     ├─ Body (PrimaryPart)
      │     └─ SellPrompt (ProximityPrompt, 태그 SellPrompt)
      └─ Spawns    (Folder)          SpawnLocation × N (Neutral = true). 기존 Workspace.SpawnLocation은 여기로 옮긴다
```

| 요구 | 값 |
|---|---|
| `OreSpawn` 파트 | `Anchored`, `CanCollide=false`, `CanQuery=false`, `Transparency=1`. 윗면이 지면. 회전은 무시하고 서버가 무작위 Yaw를 준다 |
| `OreSpawn` 속성 | `Band`(필수, 문자열). `Zone`(선택, 없으면 상위 `Zone` 속성, 없으면 1). 누락 시 `NodeService`가 경고 후 건너뛴다 |
| 밴드 거리 | 입구 평균 50, 중층 130, 심층 240스터드(상인 기준, 기획안 표). `SelfTest.map()`이 평균을 계산해 ±25%를 넘으면 경고한다 |
| 스폰 포인트 수(시작 권장) | 입구 60 이상, 중층 30 이상, 심층 24 이상. 15초 리스폰에서 플레이어 8명이 입구에서 캐도 노드가 마르지 않게 하는 수치(근거: 트립당 광석 약 10~13개, 트립 약 25초, 플레이어당 초당 0.4개). `DevCall("nodes")`의 생존율로 조정한다 |
| `ProximityPrompt` | `HoldDuration=0`, `MaxActivationDistance=10`, `RequiresLineOfSight=false`. 문구는 클라이언트(`HudGui`)가 `Strings`로 덮어쓴다 |
| 스트리밍 | 1주 차는 `StreamingEnabled=false`(§2.8). 켜게 되면 `Merchant`·`Markers`는 이미 `Persistent`라 화살표가 깨지지 않는다 |

### 2.7 에셋 템플릿 계약

**광석 노드** `ReplicatedStorage.Assets.Nodes.<OreId>` (`Stone`, `Coal`, `Copper`)

- `Model`, `PrimaryPart = Body`. 피벗은 바닥 중앙(스폰 위치에 `PivotTo`로 놓는다).
- 모든 파트 `Anchored=true`, `CanTouch=false`. 충돌은 `CanCollide=true`(작은 바위 반경 3스터드 이하 권장), `CanQuery=true`.
- 스크립트·태그·속성 없음(서버가 붙인다). 광석 색은 `Config.World.Ores.<OreId>.Color`가 원본이고 템플릿은 그 색을 쓴다.
- 템플릿이 없으면 `NodeService`는 경고를 남기고 단색 블록으로 대체해 진행을 막지 않는다(그레이박스 먼저).

**곡괭이** `ReplicatedStorage.Assets.Pickaxes.Pickaxe_<단계>` (1주 차 `Pickaxe_1`, `Pickaxe_2`)

- `Model`, `PrimaryPart = Handle`(손잡이 파트). 다른 파트는 모두 `Handle`에 `WeldConstraint`로 붙인다.
- 모든 파트 `Anchored=false`, `CanCollide=false`, `CanTouch=false`, `CanQuery=false`, `Massless=true`.
- 크기는 **손에 드는 실제 크기**다. `ArtReference.PickaxeSamples`는 2배 진열용이라 0.5배로 줄여서 만든다.
- Model 속성 `Grip`(CFrame)이 `Tool.Grip`이 된다. 없으면 `CFrame.new()`.
- `ShopGui`가 `ViewportFrame`에 복제해 미리보기로 쓰므로 템플릿은 ReplicatedStorage에 둔다.
- 템플릿이 없으면 `PickaxeService`가 경고 후 `Pickaxe_1`, 그것도 없으면 갈색 막대 블록으로 대체한다.

### 2.8 플레이스 설정 (Step 0 체크리스트)

| 설정 | 현재 | 목표 | 담당 |
|---|---|---|---|
| `Players.CharacterAutoLoads` | true | **false**(로드 후 스폰, §3.4). Studio 속성으로 저장하고, `Main`이 부팅 때 true이면 경고 후 false로 바꾼다 | A(스켈레톤) |
| `Workspace.StreamingEnabled` | true | **false**(1주 차). 코드는 켜도 깨지지 않게 태그·시그널로만 작성 | A(스켈레톤) |
| 서버당 최대 인원 | 60 | **8**(Game Settings > Places) | CEO/PM |
| `StarterGui.ScreenOrientation` | Sensor | `LandscapeSensor` 권장(홀드 버튼과 엄지 위치) | PM 결정 |
| Studio API 서비스 접근 | 미확인 | 저장 테스트 때 켠다(Game Settings > Security의 'Enable Studio Access to API Services'에 해당하는 항목. 한국어 UI 표기는 Studio 버전에 따라 다를 수 있다) | CEO |

### 2.9 파일 미러 규칙 (`departments/dev/src/`)

Studio 경로와 같은 폴더 구조로 미러한다. 종류별 확장자는 README 규칙을 따른다.

| Studio | 미러 파일 |
|---|---|
| Script | `이름.server.luau` |
| LocalScript | `이름.client.luau` |
| ModuleScript | `이름.luau` |
| **자식이 있는** ModuleScript(`Config`, `Strings`) | `Config/init.luau` + `Config/Core.luau` … (README에 이 규칙 추가를 제안) |
| ScreenGui 안의 LocalScript | `StarterGui/HudGui/Main.client.luau` (ScreenGui 속성은 스켈레톤 빌더가 원본) |
| 외부 라이브러리 | `vendor/ProfileStore.luau` 한 벌 + `vendor/LICENSE-ProfileStore.txt` + `vendor/VERSION.txt`(고정한 릴리스 태그·커밋 해시). `src/`에는 두지 않는다 |

### 2.10 작업 순서

| 단계 | 누가 | 내용 | 끝났다고 보는 기준 |
|---|---|---|---|
| **Step 0 골격** | A(리드) 1명 | ① §2.8 설정 적용 ② 부록 A 트리를 `BuildSkeleton`(멱등)으로 생성 ③ 프로브 3종(아래) ④ `Config` 6개·`Strings` 4개를 기획안 숫자로 채움(부록 B) ⑤ `Net`·`Log`·`Formulas`·`Main` 구현, 나머지 서비스는 §13 시그니처 스텁 | `SelfTest.pure()` 통과, 플레이 1회 Output 에러 0, `[SMT][Main] 부팅 완료` 로그 |
| **Step 1 병렬** | 영역별 에이전트 | A, B, C1, C2, D, E, U, M, Q가 자기 파일만 채움 | 영역별 완료 기준(아래) |
| **Step 2 통합** | PM + Q | 의존 순서대로 합치고 Q가 플레이 슬롯에서 §14 체크리스트 실행 | T-xx 필수 항목 통과 |
| **Step 3 15분 테스트 준비** | PM + Q + M | 튜닝(Config만 수정), 모바일 에뮬레이션, 저장 테스트, 테스터 5명 | 게이트 통과 |

병렬 작업 팁

- **M은 그레이박스를 먼저 넘긴다**(하루 안에): 상자 모양 상인, 스폰 포인트 114개(60/30/24), 단색 노드 템플릿 3종, 막대 곡괭이 템플릿 2종. 이름·태그·속성 계약(§2.6, §2.7)만 지키면 아트 패스가 코드 변경 없이 교체된다. 코드가 먼저 끝나도 M을 기다리지 않도록 `NodeService`·`PickaxeService`에 단색 대체 템플릿이 있다.
- **통합 권장 순서**: A(데이터·스폰) → B(경제·가방·이동) → C1+M(노드·채광) → D(상점·Tool) → E(튜토리얼) → C2·U(클라이언트 연출·HUD) → Q(전체 점검). 모든 모듈이 스텁으로 먼저 존재하므로 어느 순서로 합쳐도 서버는 돈다.
- 클라이언트(C2, U, D의 GUI, E의 GUI)는 서버가 스텁이어도 속성만 보고 개발할 수 있다. 필요하면 `DevCall`(`coins`, `give`, `fill`, `tutorial`)로 속성 값을 바꿔 화면을 확인한다.

**Step 0 프로브 3종** (실패하면 대안으로 바꾼다)

1. `DevTools`가 만든 `BindableFunction`을 `execute_luau`(Server)에서 `:Invoke`해 값이 돌아오는지. 안 되면 `StringValue` 우편함(`DevCmdIn`/`DevCmdOut`)을 4Hz로 폴링하는 방식으로 대체.
2. `multi_edit`가 존재하지 않는 경로에 만드는 스크립트의 기본 클래스. Script/LocalScript는 반드시 `execute_luau`로 `Instance.new`해서 만든다(스켈레톤이 이미 만든다).
3. Studio의 ProfileStore 상태(`DataStoreState`)가 `Access`/`NoAccess` 중 무엇인지(§3.5 배너로 확인).

**영역별 완료 기준(DoD)**: 자기 파일이 `--!strict`에서 경고 없이 열린다, Edit 모드 `require`가 에러 없이 끝난다, `SelfTest`의 자기 영역 항목 통과, Output에 `[SMT]` 에러·경고 0, 미러 파일 갱신, §13 계약과 시그니처 일치.

**병렬 작업 규칙**

- R1. 스크립트마다 소유 영역이 하나다. 남의 파일은 고치지 않고, 필요하면 소유자에게 요청한다(PM 경유).
- R2. 다른 영역은 §13 시그니처만 호출한다. 계약을 바꾸려면 A가 §13과 스텁을 먼저 고치고 알린다.
- R3. 프로필 필드는 §3.6의 소유 서비스만 쓴다. 읽기는 누구나.
- R4. 플레이테스트(`start_stop_play`)는 한 번에 한 에이전트다(Q 슬롯, PM 배정). 구현자는 Edit 모드(`SelfTest`, `require`, 맵 린트)로 점검한다.
- R5. 모듈 최상위는 정의만 한다. 연결·루프·인스턴스 생성은 `init()` 안에서만. 그래서 Edit 모드 `require`가 안전한 문법·타입 점검이 된다.
- R6. 스크립트를 고치면 §2.9 규칙으로 미러한다. 커밋은 PM 지시에 따른다.
- R7. `Workspace.Map`과 `ReplicatedStorage.Assets`는 디자인팀 빌드 스크립트가 원본이다. 개발팀은 수정하지 않고 §2.6·§2.7 계약만 요구한다.
- R8. Studio 작업물은 사용자가 저장(Ctrl+S)해야 남는다. 단계 종료 때 PM이 저장을 안내한다.

---

## 3. 데이터

### 3.1 ProfileStore 도입

| 항목 | 결정 |
|---|---|
| 라이브러리 | 공식 [MadStudioRoblox/ProfileStore](https://github.com/MadStudioRoblox/ProfileStore) 의 `ProfileStore.luau` (Apache-2.0). 기획안 링크의 ISFOR1 포크는 쓰지 않는다 |
| 위치 | Studio `ServerStorage.Vendor.ProfileStore`, 미러 `vendor/ProfileStore.luau` 한 벌 + 라이선스 + `VERSION.txt` |
| 가져오기 | 구현자가 최신 릴리스 태그를 고정해 가져온다. 외부 파일 내려받기이므로 PM이 CEO 승인을 받고 진행한다(§17) |
| 수정 | 원본은 고치지 않는다. 상수는 `ProfileStore.SetConstant`로만 바꾼다 |
| 쓰는 API | `ProfileStore.New(name, template)`, `.Mock`, `.DataStoreState`, `.SetConstant`, `.OnError`, `.OnCriticalToggle`, `.IsClosing`, `store:StartSessionAsync(key, {Cancel})`, `store:GetAsync(key)`(점검용), `profile.Data`, `profile:Reconcile()`, `profile:AddUserId()`, `profile:EndSession()`, `profile:Save()`, `profile:IsActive()`, `profile.OnSessionEnd`, `profile.OnAfterSave` |
| 쓰지 않는 API | `Steal`(디버그 전용이라 금지), `MessageAsync`, `VersionQuery`, `SetAsync` |

2026-11-09에 공식 문서로 확인한 동작(구현 때 버전이 바뀌면 다시 확인)

- 자동 저장 기본 300초. 세션 충돌 시 해제 요청 후 5초·10초 간격으로 재시도하고 약 35~45초 뒤 인계, 마지막 갱신이 630초 넘은 세션은 죽은 것으로 보고 즉시 인계.
- `Reconcile()`은 재귀(깊은) 보충이다. 문자열 키만 다루고 기존 값은 덮어쓰지 않는다.
- `StartSessionAsync`가 `nil`을 주는 경우: 서버 종료 중, 같은 키가 새 호출로 대체됨, 오류가 120초 지속(Cancel을 주면 이 타임아웃은 꺼짐), `Cancel`이 true. 같은 키를 이미 로드한 상태에서 또 부르면 **에러를 던진다**.
- 라이브 모드에서는 ProfileStore가 `game:BindToClose`를 스스로 등록해 모든 활성 프로필을 'Shutdown' 사유로 저장·해제하고 끝날 때까지 기다린다. Mock 모드에서는 저장 없이 짧게 기다리고 끝난다.
- Studio에서는 시작 때 `____PS` 키를 써 보고 `DataStoreState`를 `NoInternet`/`NoAccess`/`Access`로 정한다. `Access`가 아니면 모든 읽기·쓰기가 메모리 MockStore로 간다.

### 3.2 저장소 이름·키·모드

| 항목 | 값 |
|---|---|
| 저장소 이름(라이브 서버) | `PlayerData` |
| 저장소 이름(Studio, API 접근 켜짐) | `PlayerData_Studio` — 같은 유니버스의 라이브 데이터를 건드리지 않는다 |
| Studio, API 접근 꺼짐 | ProfileStore가 자동으로 메모리 Mock으로 동작(저장 안 됨). 코드 분기 없음 |
| 강제 Mock | `Config.Core.Data.StudioForceMock = true` 또는 `ServerScriptService` 속성 `SMT_DataMode = "Mock"`. QA가 매번 새 프로필로 시작할 때 쓴다 |
| 프로필 키 | `Player_<UserId>` (`Config.Core.Data.KeyPrefix .. player.UserId`) |
| 자동 저장 | 60초(`SetConstant("AUTO_SAVE_PERIOD", 60)`). 8명 서버에서 분당 저장 8회 정도라 예산에 여유가 있다 |
| 중요한 순간 저장 | 1주 차 없음. 3단계 결제 처리에서 `profile:Save()`를 쓴다 |
| 개인정보 | `profile:AddUserId(player.UserId)` |
| 모드 이름 | `Live`(라이브 서버), `StudioLive`(Studio + 실제 저장), `Mock`(메모리). `Workspace` 속성 `DataMode`로 공개 |

### 3.3 프로필 템플릿 (`ServerStorage.Services.ProfileTemplate`)

기획안 '기술 구조 > 저장'의 모든 항목과 1주 차 진행 상태, 앞으로 쓸 예약 필드를 처음부터 담는다. 새 필드는 `Reconcile()`이 채워 주므로 나중에 **추가만** 하면 마이그레이션이 필요 없다.

```lua
--!strict
-- ServerStorage.Services.ProfileTemplate  [영역 A]
-- 저장 스키마의 유일한 원본. 필드는 추가만 한다. 이름·형태·의미를 바꾸면 Version을 올리고 migrate에 변환을 쓴다.
local Config = require(game:GetService("ReplicatedStorage").Shared.Config)

export type ProfileData = {
	Version: number,
	-- 경제·성장 (환생 때 초기화되는 묶음)
	Coins: number,                                   -- [1주] 코인
	PickaxeTier: number,                             -- [1주] 상점 곡괭이 단계 1~16
	BagTier: number,                                 -- [1주] 가방 단계 1~14
	HouseLevel: number,                              -- [예약] 집 1~8
	MachineLevels: { Str: number, Spd: number },     -- [예약] 기구 레벨(벤치프레스=Str, 러닝머신=Spd)
	StatXp: { Str: number, Spd: number },            -- [예약] 근력·스피드 누적 XP(레벨은 XP에서 계산)
	ZoneMax: number,                                 -- [1주: 항상 1] 해금한 최고 존
	Bag: { Ores: { [string]: number }, Load: number, Value: number },  -- [1주] 개수·총 kg·총 기본가
	-- 유지되는 묶음 (환생해도 유지)
	Pets: { List: { any }, Equipped: { string }, Camp: { string }, NextUid: number },   -- [예약]
	PickSkins: { Owned: { [string]: number }, Equipped: string },   -- [예약] 가챠 곡괭이(외형+배율), 값 = 강화 횟수
	StepUp: { Pet: { Step: number, Pity: number }, Pick: { Step: number, Pity: number } },  -- [예약] 단계·천장 카운트
	Rebirths: number,                                -- [예약] ★. CEO 초안 스크립트가 읽는 속성 이름과 같다
	RebirthTree: { Tokens: number, Nodes: { [string]: number } },   -- [예약] 환생 토큰 트리
	AbyssBest: number,                               -- [예약] 심연 최고 층
	Season: { Id: number, Xp: number, Premium: boolean, Claimed: { [string]: boolean } },  -- [예약] 시즌 진행도
	Codex: { [string]: number },                     -- [1주 기록] 광물 도감: oreId → 누적 채굴 수
	Purchases: { TrainTier: number, CoinBoostUntil: number, TrainTurboUntil: number },     -- [예약] 기구 속도 배율 단계 등
	Receipts: { [string]: number },                  -- [예약] 처리한 영수증 ID → 처리 시각
	-- 진행·메타
	Tutorial: { Step: number, Progress: number },    -- [1주] 0 = 완료
	Settings: { LowFx: boolean },                    -- [예약]
	Stats: { PlaySeconds: number, OresMined: number, CoinsEarned: number, Sessions: number },  -- [1주 기록] 분석·리텐션
	FirstJoin: number,                               -- os.time()
	LastLogin: number,                               -- [1주] 마지막 접속 시각 os.time()
}

local Template: ProfileData = {
	Version = Config.Core.Data.SchemaVersion,
	Coins = Config.Player.Start.Coins,
	PickaxeTier = Config.Player.Start.PickaxeTier,
	BagTier = Config.Player.Start.BagTier,
	HouseLevel = 1,
	MachineLevels = { Str = 1, Spd = 1 },
	StatXp = { Str = 0, Spd = 0 },
	ZoneMax = Config.Player.Start.ZoneMax,
	Bag = { Ores = {}, Load = 0, Value = 0 },
	Pets = { List = {}, Equipped = {}, Camp = {}, NextUid = 1 },
	PickSkins = { Owned = {}, Equipped = "" },
	StepUp = { Pet = { Step = 1, Pity = 0 }, Pick = { Step = 1, Pity = 0 } },
	Rebirths = 0,
	RebirthTree = { Tokens = 0, Nodes = {} },
	AbyssBest = 0,
	Season = { Id = 0, Xp = 0, Premium = false, Claimed = {} },
	Codex = {},
	Purchases = { TrainTier = 0, CoinBoostUntil = 0, TrainTurboUntil = 0 },
	Receipts = {},
	Tutorial = { Step = 1, Progress = 0 },
	Settings = { LowFx = false },
	Stats = { PlaySeconds = 0, OresMined = 0, CoinsEarned = 0, Sessions = 0 },
	FirstJoin = 0,
	LastLogin = 0,
}

local M = {}
M.Template = Template

-- Reconcile 뒤에 호출. 기존 필드의 의미·형태가 바뀔 때만 단계를 추가한다(1주 차에는 비어 있음).
function M.migrate(data: ProfileData)
	-- if data.Version < 2 then ...변환...; data.Version = 2 end
end

return M
```

**기획안 '저장' 항목 대응**

| 기획안 | 필드 |
|---|---|
| 코인 | `Coins` |
| 곡괭이·가방·집·기구 레벨 | `PickaxeTier`, `BagTier`, `HouseLevel`, `MachineLevels` |
| 스탯 XP | `StatXp` |
| 해금 존 | `ZoneMax` |
| 펫 목록 | `Pets` |
| 스텝업 단계·천장 카운트 | `StepUp` |
| ★·환생 토큰 트리 | `Rebirths`, `RebirthTree` |
| 심연 최고 층 | `AbyssBest` |
| 시즌 진행도 | `Season` |
| 처리한 영수증 ID | `Receipts` |
| 마지막 접속 시각 | `LastLogin` |
| (기획안 다른 절에서 필요) 가챠 곡괭이, 광물 도감, 기구 속도 배율·부스트 | `PickSkins`, `Codex`, `Purchases` |
| (1주 차 추가) 가방 내용물, 튜토리얼, 설정, 통계 | `Bag`, `Tutorial`, `Settings`, `Stats`, `FirstJoin`, `Version` |

환생이 초기화하는 항목(코인, 곡괭이·가방 단계, 해금 존, 집 레벨, 기구 레벨, 근력·스피드)은 모두 템플릿의 최상위 키이므로 `Data[key] = deepCopy(Template[key])`만으로 초기화할 수 있다. 유지 항목(펫, 가챠 곡괭이, 로벅스 상품 효과, 토큰 트리, 도감, 심연 기록, 외형)은 건드리지 않는다.

### 3.4 세션 흐름 (로드 → 사용 → 해제)

```lua
-- DataService (요약. 에러 처리·로그 생략)
local store = ProfileStore.New(storeName, ProfileTemplate.Template)   -- 강제 Mock이면 store = store.Mock
local profiles: { [Player]: Profile } = {}
local loading: { [Player]: boolean } = {}
local loadedCallbacks, leavingCallbacks = {}, {}       -- 등록 순서 = Main의 init 순서

local function onPlayerAdded(player: Player)
	if profiles[player] or loading[player] then return end        -- 같은 키 이중 시작은 ProfileStore가 에러를 던진다
	loading[player] = true
	local profile = store:StartSessionAsync(KEY_PREFIX .. player.UserId, {
		Cancel = function() return player.Parent ~= Players end,
	})
	loading[player] = nil
	if profile == nil then
		if player.Parent == Players then player:Kick(Strings.get("kick_load_fail", nil, player.LocaleId)) end
		return
	end
	if player.Parent ~= Players then profile:EndSession() return end   -- 로드 중 퇴장
	profile:AddUserId(player.UserId)
	profile:Reconcile()
	ProfileTemplate.migrate(profile.Data)
	profile.OnSessionEnd:Connect(function()                          -- 해제·인계·종료
		profiles[player] = nil
		if player.Parent == Players then player:Kick(Strings.get("kick_session_end", nil, player.LocaleId)) end
	end)
	profiles[player] = profile
	-- 접속 기록
	local d = profile.Data
	d.Stats.Sessions += 1; d.LastLogin = os.time()
	if d.FirstJoin == 0 then d.FirstJoin = d.LastLogin end
	publishMirrors(player, d)       -- ZoneMax, Rebirths 속성
	fire(loadedCallbacks, player, d)   -- 콜백마다 pcall. 하나가 실패해도 나머지는 계속, 실패는 Log.error
end

Players.PlayerRemoving:Connect(function(player)
	fire(leavingCallbacks, player, nil)                              -- 서비스의 플레이어별 런타임 상태 정리
	local profile = profiles[player]
	if profile then profile:EndSession() end                         -- 비동기 최종 저장. OnSessionEnd에서 profiles 비움
end)
```

규칙

- `StartSessionAsync`는 몇 초 걸릴 수 있으므로 플레이어마다 별도 스레드(`task.spawn`)에서 부른다.
- `DataService.get(player)`는 항상 `profile.Data`를 돌려준다. 다른 서비스는 테이블 참조를 yield 너머로 보관하지 않는다(리셋·리로드 대비). 리셋 명령은 `profile.Data`를 교체하지 않고 제자리에서 비우고 채운다.
- 데이터 변경과 속성 발행은 같은 함수 안에서 yield 없이 끝낸다.
- `Data.start()`는 `Main`이 마지막에 부른다. 이 시점에 `PlayerAdded`를 연결하고 이미 접속한 플레이어도 처리한다. 모든 서비스가 `onLoaded`를 등록한 뒤라서 놓치는 콜백이 없다.
- **스폰은 로드 뒤에만.** `CharacterService`가 가장 마지막에 `onLoaded`를 등록하므로, 앞선 서비스가 속성을 모두 발행한 다음 `DataLoaded=true`를 켜고 `LoadCharacter()`를 호출한다. 어느 서비스도 "캐릭터는 있는데 데이터는 아직"인 경우를 다루지 않아도 된다.
- 종료: ProfileStore가 `BindToClose`로 저장·해제를 맡는다. `DataService`는 `BindToClose`를 하나 더 등록해 **로그만** 남긴다(활성 프로필 수, 해제 완료까지 최대 `ShutdownWait` 25초 대기, 라이브 모드에서만). 저장 로직을 중복하지 않는다.
- 로그: `OnAfterSave`마다 `[SMT][Data] 저장 userId=… ` 한 줄(Debug). `ProfileStore.OnError`와 `OnCriticalToggle`은 `Log.error`/`Log.warn`.

### 3.5 Studio API 접근이 꺼져 있을 때 (Mock 모드)

`DataService.init()`은 Studio에서 `ProfileStore.DataStoreState`가 `NotReady`를 벗어날 때까지(최대 `ModeProbeTimeout` 15초) 기다린 뒤 모드를 정하고 **부팅 로그에 한 줄**로 남긴다.

| 상황 | 모드 | 부팅 로그(Output) |
|---|---|---|
| 라이브 서버 | `Live` | `[SMT][Data] 저장소 준비 mode=Live store=PlayerData autosave=60s` |
| Studio, `Access` | `StudioLive` | `[SMT][Data] 저장소 준비 mode=StudioLive store=PlayerData_Studio state=Access (라이브 데이터와 분리)` |
| Studio, `NoAccess` | `Mock` | 경고 `[SMT][Data] MOCK 모드 state=NoAccess — Studio API 접근이 꺼져 있어 저장되지 않습니다. 게임 설정 > 보안에서 Studio API 서비스 접근을 켜면 저장을 테스트할 수 있습니다` |
| Studio, `NoInternet` | `Mock` | 경고 `[SMT][Data] MOCK 모드 state=NoInternet — 네트워크를 확인하세요. 저장되지 않습니다` |
| 강제 Mock | `Mock` | 정보 `[SMT][Data] MOCK 모드(강제) — 실행마다 새 프로필로 시작합니다` |
| 15초가 지나도 `NotReady` | `Mock` | 경고 `[SMT][Data] 저장소 상태 확인 시간 초과 — MOCK으로 진행합니다` |

동작 규칙

- 게임 로직은 모드를 모른다. 모든 서비스가 똑같이 동작하고 `DataService`만 `mode()`를 안다. 예외는 `saveNow`·`peek`이 Mock에서 `false`와 경고를 돌려주는 것뿐이다.
- Mock에서도 세션 잠금·`Reconcile`·종료 흐름은 그대로 돈다. 같은 서버 세션 안에서 나갔다 다시 들어오면 메모리에 남은 프로필이 돌아오지만, 플레이 중지 후 다시 시작하면 새 프로필이다.
- `Workspace` 속성 `DataMode`를 켜고, Studio일 때 `HudGui`가 `Mock`/`StudioLive`를 작은 배지로 보여 준다(스크린샷에서 모드가 보이게).
- Studio 비정상 종료 직후 같은 계정으로 다시 들어가면 `StudioLive`에서 세션 잠금 때문에 최대 40초쯤 로딩이 길어질 수 있다. 정상 동작이다.

### 3.6 프로필 필드 쓰기 소유권

| 필드 | 쓰는 서비스 | 비고 |
|---|---|---|
| `Coins`, `Stats.CoinsEarned` | `EconomyService` | 다른 서비스는 `addCoins`/`trySpend`만 호출 |
| `BagTier`, `Bag.*` | `BagService` | 구매는 `ShopService`가 `Bag.setTier` 호출 |
| `PickaxeTier` | `PickaxeService` | 구매는 `ShopService`가 `Pickaxe.setTier` 호출 |
| `Codex`, `Stats.OresMined` | `MiningService` | |
| `Tutorial` | `TutorialService` | |
| `ZoneMax` | `DataService`(1주 차 상수 1) | 2단계 `PortalService`가 넘겨받음 |
| `Stats.Sessions`, `Stats.PlaySeconds`, `FirstJoin`, `LastLogin`, `Version` | `DataService` | `PlaySeconds`는 퇴장 때 세션 길이를 더함 |
| 나머지 예약 필드 | 2단계 이후 해당 서비스 | 1주 차에는 쓰는 곳 없음 |

### 3.7 라이브 상태가 클라이언트에 닿는 길

원칙: **속성이 진실, 이벤트는 연출.** 서버만 쓰고, 값이 바뀔 때만 `SetAttribute`한다. 클라이언트는 `DataLoaded`를 기다린 뒤 읽는다. 서버는 모든 `onLoaded` 콜백이 끝난 **뒤** `DataLoaded=true`를 켜므로 부분 상태가 보이지 않는다. 속성과 리모트 이벤트의 도착 순서는 보장되지 않는다.

**Player 속성** (이름은 `Config.Core.Attr`)

| 속성 | 타입 | 쓰는 곳 | 읽는 곳 | 설명 |
|---|---|---|---|---|
| `DataLoaded` | boolean | `CharacterService` | 모든 클라이언트 스크립트 | 프로필 로드·속성 발행 완료 |
| `Coins` | number | `EconomyService` | HudGui, ShopGui, ObjectiveGui | |
| `BagTier` | number | `BagService` | ShopGui, ObjectiveGui | |
| `BagCapacity` | number | `BagService` | HudGui, MiningInput | kg, 보너스 반영 |
| `BagLoad` | number | `BagService` | HudGui, MiningInput | kg |
| `BagValue` | number | `BagService` | HudGui | 배율 적용 전 기본가 합 |
| `BagFull` | boolean | `BagService` | HudGui, ObjectiveGui, MiningInput | 가장 가벼운 광석이 안 들어가면 true |
| `SellMult` | number | `SellService` | HudGui | `Modifiers.sellMultiplier`(1주 차 1.0). 판매 예상액 표시용 |
| `PickaxeTier` | number | `PickaxeService` | MiningInput, ShopGui, HudGui | |
| `ZoneMax` | number | `DataService` | ShopGui | |
| `Rebirths` | number | `DataService` | CEO 초안 스크립트(2단계) | |
| `TutorialStep` | number | `TutorialService` | ObjectiveGui, HudGui | 0 = 완료 |
| `TutorialProgress` | number | `TutorialService` | ObjectiveGui | |
| `SpeedFlags` | number | `MovementService` | QA | 속도 검사 위반 횟수 |

**노드 Model 속성** (§6): `NodeId`, `OreId`, `Grade`, `Zone`, `Band`, `Hp`, `MaxHp`, `State`(`Alive`/`Broken`), `Radius`, `BrokenOneHit`. **Workspace 속성**: `DataMode`.

**leaderstats는 1주 차에 만들지 않는다.** 기본 리더보드는 숫자를 K/M/B로 줄여 보여 주지 못해 코인과 맞지 않고, 기획안의 리더보드(근력 순위, 누적 채굴 코인, 환생 칸)는 2단계다. CEO 초안 `RebirthStars`는 `Rebirths` 속성을 읽어 `leaderstats.환생`을 만들기 때문에, `DataService`가 `Rebirths` 속성을 이미 발행해 두면 수정 없이 붙는다.

**스냅샷 RPC는 두지 않는다.** 1주 차 UI가 쓰는 값은 전부 위 속성에 있다. 펫 목록처럼 구조적이고 큰 상태가 생기면 `GetSnapshot` RemoteFunction(예약 이름)을 추가한다(§15).

---

## 4. 리모트

### 4.1 목록 (전부 `ReplicatedStorage.Remotes`, `Net.init()`이 부팅 때 생성)

| 이름 | 종류 | 방향 | 페이로드 | 서버 검증 | 레이트 리밋 |
|---|---|---|---|---|---|
| `MineTarget` | RemoteEvent | 클라→서버 | `nodeId: number?` (`nil` = 채광 중지) | `nil`이 아니면 `Net.isInt(v, 1, 1e9)`. 로드 완료 여부. 노드 존재·생존·거리·장비·적재는 `MiningService.canMine`(§5.4)이 한다 | 초당 12, 버스트 12. `nil`(중지)은 토큰을 쓰지 않는다(중지는 항상 받는다) |
| `ShopBuy` | RemoteFunction | 클라→서버 | `(kind: string, tier: number)` → `{ ok: boolean, reason: string? }` | `kind`는 `Pickaxe`/`Bag` 집합, `tier`는 정수·범위, 이후 `ShopService.buy`(§9.2) | 초당 4, 버스트 6. 초과 시 `{ ok=false, reason="RateLimited" }` |
| `MineFeedback` | RemoteEvent | 서버→클라(채굴자 본인) | `{ Kind: string, NodeId: number?, OreId: string?, Kg: number?, Value: number?, OneHit: boolean?, Reason: string? }` | 서버가 보냄. `Kind`는 `Ore`/`Full`/`Deny`. `Deny`는 플레이어별 `DenyNoticeCooldown` 1초(`Full` 제외) | — |
| `Notify` | RemoteEvent | 서버→클라(대상 본인) | `(code: string, data: { [string]: number 또는 string }?)` | 서버가 보냄. 코드는 `Sold`, `TutorialReward`, `Msg` | — |

- **UnreliableRemoteEvent는 1주 차에 쓰지 않는다.** 타격 연출은 `Hp` 속성 변화로 충분하고, 위치처럼 일부 유실돼도 되는 고빈도 연출(펫 따라오기 등)은 2단계에서 도입한다.
- **`MineStart`/`MineStop`을 나누지 않고 `MineTarget` 하나로 합쳤다.** 한 리모트 안에서는 도착 순서가 보장돼 "시작 → 중지"가 뒤집히지 않는다.
- **판매·튜토리얼·보상은 리모트가 없다.** 판매는 `ProximityPrompt.Triggered`(서버 이벤트), 튜토리얼은 서버가 채광·판매·구매에서 직접 감지한다.
- 상점 열기(`ShopOpened`) 같은 분석용 리모트는 3단계다.

### 4.2 공통 검증 규칙

1. 핸들러 맨 앞에서 `typeof`·범위를 검사하고, 실패하면 조용히 `return`한다(로그는 `Net`이 10초에 한 번만 남김).
2. 정수 인자는 `Net.isInt(v, min, max)`로 검사한다(NaN, ±inf, 소수, 범위 밖 거부). 문자열 인자는 허용 집합과 **일치**해야 한다.
3. 프로필이 로드되지 않은 플레이어의 요청은 무시한다.
4. 핸들러는 yield하지 않는다. `RemoteFunction`의 `OnServerInvoke`는 항상 즉시 값을 돌려준다.
5. `InvokeClient`·`OnClientInvoke`는 쓰지 않는다(클라이언트가 서버를 멈출 수 있다).
6. 서버→클라이언트 페이로드는 평범한 값 테이블만 보낸다(인스턴스·함수 금지). 사용자에게 보이는 문장은 보내지 않고 코드·키·숫자만 보낸다.
7. 레이트 리밋은 토큰 버킷이다. 토큰 = `min(Burst, 토큰 + 경과초 × PerSecond)`, 호출마다 1개 소비. 부족하면 드롭하고 `(플레이어, 리모트)`별 드롭 수를 센다. 10초 안에 드롭이 100 이상이면 `[SMT][Security]` 경고 한 줄(자동 밴 없음, 로그 기반으로 사람이 판단한다).

### 4.3 `Net` 모듈 (`ReplicatedStorage.Shared.Net`, 서버·클라이언트 겸용)

```lua
-- 서버 전용 (클라이언트에서 부르면 error)
Net.init(): ()                                                        -- Config.Core.Remotes로 인스턴스 생성
Net.onEvent(name: string, handler: (player: Player, ...any) -> (), exempt: ((...any) -> boolean)?): ()
Net.onInvoke(name: string, handler: (player: Player, ...any) -> any): ()
Net.send(player: Player, name: string, ...any): ()                    -- FireClient
Net.broadcast(name: string, ...any): ()                               -- FireAllClients (1주 차 미사용)
-- 클라이언트 전용
Net.fire(name: string, ...any): ()                                    -- FireServer (Remotes:WaitForChild)
Net.invoke(name: string, ...any): (boolean, any)                      -- pcall(InvokeServer) → (성공 여부, 결과)
Net.listen(name: string, handler: (...any) -> ()): RBXScriptConnection
Net.waitLoaded(): ()                                                  -- 로컬 플레이어의 DataLoaded 속성이 true가 될 때까지
-- 공용
Net.isInt(v: any, min: number, max: number): boolean
Net.isOneOf(v: any, allowed: { [string]: boolean }): boolean
```

`exempt`는 레이트 리밋 토큰을 쓰지 않을 호출을 가려낸다(예: `MineTarget`의 `nil`). 플레이어별 버킷은 `PlayerRemoving`에서 지운다.

---

## 5. 채광

### 5.1 흐름

```
[클라] 홀드 시작 ─ 타깃 선택 ─ MineTarget(nodeId) ──────────▶ [서버] 검증(canMine) → 세션 등록
                                                              [서버] Heartbeat: now ≥ nextHitAt
                                                                      → 재검증 → 피해 = 곡괭이 피해 × Modifiers.damageMultiplier
                                                                      → NodeService.damage → Hp 속성 갱신(전원에게 복제)
                                                                      → 파괴? ─예→ BagService.addOre ─ Tutorial ─ MineFeedback(Ore) ──▶ [클라]
[클라] Hp 속성 변화 → HP 바·피해 숫자·타격음           State=Broken → 파편·한 방 연출, 다음 타깃 재선택 → MineTarget(다음)
```

타격 시각의 원본은 서버 타이머 하나다. 클라이언트의 스윙 연출은 같은 간격으로 예측해서 돌리고, 숫자와 HP는 서버 속성이 확정한다.

### 5.2 클라이언트: 입력과 타깃 (`StarterPlayerScripts.MiningInput`, 영역 C2)

**입력.** `ContextActionService:BindActionAtPriority("SMT_Mine", onMine, true, Enum.ContextActionPriority.High.Value, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)` 하나로 세 입력을 처리한다.

| 입력 | 처리 |
|---|---|
| 마우스 왼쪽 | `Begin`~`End` 동안 홀드. GUI 버튼 위 클릭은 엔진이 GUI로 먼저 처리하므로 채광이 시작되지 않는 것이 정상이다(구현 때 T-UI1로 확인, §16) |
| 터치 | `createTouchButton=true`로 생긴 **채광 버튼**을 누르고 있는 동안 홀드. 우하단 엄지 위치로 옮기고 크기는 `Config.Ui.MineButtonSize`(100px 이상), 제목은 `Strings.get("hud_mine")`. 화면 아무 곳이나 홀드하는 방식은 카메라 드래그와 충돌해 쓰지 않는다 |
| 게임패드 | R2 홀드 |

`onMine`은 `Begin` → `holding = true`, `End`/`Cancel` → `holding = false`를 하고 `Enum.ContextActionResult.Sink`를 돌려준다.

**상태.** `holding`, `target: Model?`, `lastSentId: number?`, 마지막 스윙 시각.

**타깃 선택·유지.** `holding`인 동안 `Config.World.Mining.RetargetHz`(8Hz)로 반복하고, 눌렀을 때와 타깃이 파괴됐을 때는 즉시 한 번 더 돈다.

1. **후보**: `CollectionService:GetTagged("OreNode")` 중 `State == "Alive"` 이고, `표면 거리 = (HRP 위치 − 노드 피벗).Magnitude − Radius ≤ Range`(10), 가방에 들어갈 광석(`BagLoad + 광석 kg ≤ BagCapacity`), 정면 방향과의 내적 `≥ FacingMinDot`(0.2, 뒤쪽 노드 제외).
2. **점수**: `표면 거리 + FacingWeight(6) × (1 − 내적)`이 가장 작은 노드. 마우스는 누른 순간 커서 아래 노드(`Mouse.Target`의 조상 Model)가 후보이면 그것을 먼저 고른다.
3. **유지**: 현재 타깃이 살아 있고 `표면 거리 ≤ Range + Hysteresis`(2)이면 바꾸지 않는다(좌우로 움직여도 안 튄다). 잃으면 1번으로 다시 고른다. 가방이 남는 한 타깃이 파괴돼도 홀드를 놓지 않으면 다음 노드로 자동으로 이어진다.
4. **전송**: 타깃 ID가 바뀔 때만 `Net.fire("MineTarget", id)`. 후보가 없거나 `BagFull`이면 `nil`을 한 번 보내고 조용히 기다린다. 홀드를 놓으면 `nil`.
5. **자동 장착**: 눌렀을 때 캐릭터 안에 `Pickaxe` Tool이 없으면 `Humanoid:EquipTool(Backpack.Pickaxe)`를 먼저 한다. 그래서 기본 백팩 UI(`HudGui`가 끔)와 단축키가 없어도 된다.
6. **스윙 연출**: 타깃이 있는 동안 `Config.Items.Pickaxes[PickaxeTier].Interval`마다 Tool 안에 `StringValue "toolanim" = "Slash"`를 만들어 기본 `Animate`의 휘두르기를 재생한다(구현 때 현재 Animate에서 동작하는지 확인하고, 안 되면 Grip 트윈으로 대체). 타깃 노드에는 로컬 `Highlight`를 하나만 둔다.
7. **정리**: 캐릭터 사망·제거 시 홀드 해제 + `MineTarget(nil)`.
8. **개발용**: `Config.Core.EnableDev`일 때 `LocalPlayer.PlayerScripts.DevMineInput`(BindableFunction)을 만들어 `Invoke("press")`/`Invoke("release")`가 `onMine`과 같은 경로를 타게 한다. QA가 `execute_luau`(Client)로 홀드를 자동화하는 데 쓴다.

선택 사항(C2 재량): 타깃이 정해지면 캐릭터가 노드를 향해 부드럽게 회전(모바일에서 조준이 필요 없게).

### 5.3 서버: 세션과 타격 루프 (`MiningService`, 영역 C1)

```lua
-- MiningService (요약)
type Session = { nodeId: number, nextHitAt: number }
local sessions: { [Player]: Session } = {}
local lastHitAt: { [Player]: number } = {}      -- 시작·중지 반복으로 간격을 줄이지 못하게 플레이어별로 유지

function M.init()
	Net.onEvent("MineTarget", onTarget, function(nodeId) return nodeId == nil end)   -- nil(중지)은 레이트 리밋 제외
	RunService.Heartbeat:Connect(step)
end

local function onTarget(player: Player, nodeId: any)
	if nodeId == nil then sessions[player] = nil return end
	if not Net.isInt(nodeId, 1, 1e9) or not Data.isLoaded(player) then return end
	local ok, reason = canMine(player, nodeId :: number)
	if not ok then sessions[player] = nil; deny(player, reason :: string) return end
	local interval = Pickaxe.getStats(player).interval
	local now = os.clock()
	local first = math.max(now + World.Mining.FirstHitDelay, (lastHitAt[player] or 0) + interval)
	local s = sessions[player]
	if s and s.nodeId == nodeId then return end                       -- 같은 노드 재전송은 무시(타이머 유지)
	sessions[player] = { nodeId = nodeId :: number, nextHitAt = if s then math.max(s.nextHitAt, first) else first }
end

local function step()
	local now = os.clock()
	for player, s in sessions do                                       -- 순회 중 nil 대입은 허용된다
		if now >= s.nextHitAt then hit(player, s, now) end
	end
end

local function hit(player: Player, s: Session, now: number)
	local ok, reason = canMine(player, s.nodeId)                       -- 매 타격마다 재검증
	if not ok then sessions[player] = nil; deny(player, reason :: string) return end
	local stats = Pickaxe.getStats(player)                             -- { damage = Config 피해 × Modifiers.damageMultiplier, interval, tier }
	local node = Node.get(s.nodeId) :: NodeRecord
	local broke = Node.damage(node, stats.damage)
	lastHitAt[player] = now
	local nxt = s.nextHitAt + stats.interval                          -- 위상 유지
	if nxt <= now then nxt = now + stats.interval end                 -- 지연됐으면 따라잡지 않는다(연타 방지)
	s.nextHitAt = nxt
	if broke then reward(player, node); sessions[player] = nil end    -- 다음 노드는 클라이언트가 새로 보낸다
end
```

### 5.4 검증 (거리·간격·상태)

`canMine(player, nodeId) -> (boolean, string?)`는 시작할 때와 **매 타격**마다 돈다. 실패 이유는 문자열 코드다.

| 순서 | 검사 | 실패 코드 |
|---|---|---|
| 1 | 프로필 로드됨 | `NotReady` |
| 2 | 캐릭터·Humanoid·HumanoidRootPart 있고 `Health > 0` | `Dead` |
| 3 | 캐릭터가 `Pickaxe` Tool을 들고 있음(`Pickaxe.getEquipped`) | `NoPickaxe` |
| 4 | 노드가 존재하고 `State == Alive` | `NodeGone`(알림 없이 조용히) |
| 5 | `HRP와 노드 피벗 거리 − Radius ≤ Range(10) + RangeSlack(2.5)` | `OutOfRange` |
| 6 | `BagService.isFull(player)` 아님 | `Full` |
| 7 | `BagService.canFit(player, node.weight)` | `TooHeavy`(가득은 아니지만 이 광석은 안 들어감) |

- **거리**: 기획안의 10스터드가 기준이고, 서버에서만 지연 허용치 2.5스터드(`RangeSlack`)를 더한다. 클라이언트는 10안에서만 타깃을 고른다.
- **간격**: 타격은 서버 타이머가 만든다. `MineTarget`을 아무리 많이 보내도 타격 수는 늘지 않는다. 시작·중지를 반복해도 `lastHitAt + interval` 이전에는 타격이 없다(QA T-M13).
- `Deny`·`Full`은 `MineFeedback`으로 알린다. `Deny`는 플레이어별 1초 쿨다운이고 `NodeGone`은 알리지 않는다.

### 5.5 파괴와 보상

```lua
local function reward(player: Player, node: NodeRecord)
	local count = 1
	if math.random() < Modifiers.doubleDropChance(player) and Bag.canFit(player, node.weight * 2) then count = 2 end  -- 훅(1주 차 0)
	Bag.addOre(player, node.oreId, count, node.weight * count, node.value * count)
	local d = Data.require(player)
	d.Codex[node.oreId] = (d.Codex[node.oreId] or 0) + count
	d.Stats.OresMined += count
	Tutorial.onEvent(player, "OreBroken", { oreId = node.oreId })
	Net.send(player, "MineFeedback", { Kind = "Ore", NodeId = node.id, OreId = node.oreId, Kg = node.weight * count, Value = node.value * count, OneHit = node.oneHit })
	if Bag.isFull(player) then Net.send(player, "MineFeedback", { Kind = "Full" }) end
end
```

- 보상은 **마지막 타격자**에게 간다(노드 HP는 서버 공유). 기여도 분배는 열린 질문(§17).
- 가방이 가득 차면 즉시 `Full`을 보내고 세션을 지운다. 이후 클라이언트는 `BagFull` 속성으로 입구 화살표를 켠다(§10.3).
- 광석 가치는 가방에 **배율 전 기본가**로 쌓이고, 배율은 판매 때 곱한다(§8).

### 5.6 한 방 연출 (기획안: 효과음과 파편으로 강조)

- `NodeService.damage`가 첫 타격으로 만 HP에서 곧바로 파괴되면 노드에 `BrokenOneHit = true`를 켜고 `State = "Broken"`으로 바꾼다. 같은 값이 `MineFeedback.OneHit`으로 채굴자에게도 간다.
- `NodeFx`는 `State`가 `Broken`이 되는 순간 모든 클라이언트에서 파편(노드 색 8개, 한 방이면 16개)·효과음을 낸다. `BrokenOneHit`이면 별도 사운드·약한 카메라 흔들림·찌그러짐을 더한다.
- 서버는 `Broken` 상태로 `BrokenLinger`(0.4초)를 둔 뒤 노드 Model을 파괴한다. 그 사이 클라이언트가 모델 위치·색을 읽어 연출하고, 서버는 `Broken`을 타격 대상에서 제외한다.
- 1주 차 한 방은 돌 곡괭이(피해 8)와 돌(HP 8)에서 처음 온다. `T-M2`가 이 순간을 확인한다.

### 5.7 사망·장비 해제·퇴장

| 사건 | 서버 처리 | 클라이언트 처리 |
|---|---|---|
| 사망(`Humanoid.Died`) | `CharacterService`가 `Mining.stop(player, "Died")`. 가방은 유지(패널티 없음). `Players.RespawnTime`(3초) 뒤 `LoadCharacter()` → `onCharacter`에서 Tool 재지급·WalkSpeed 재계산 | 홀드 해제, `MineTarget(nil)` |
| Tool 해제(`Unequipped`, 해킹 등) | 다음 타격의 `canMine`이 `NoPickaxe`로 세션을 끊는다 | 다음 홀드 때 자동 장착 |
| 퇴장(`PlayerRemoving`) | `Data.onLeaving` 콜백으로 `sessions`·`lastHitAt` 정리 후 `EndSession()` | — |
| 노드를 다른 사람이 먼저 파괴 | 다음 타격에서 `NodeGone` → 세션 삭제(알림 없음) | `State` 변화를 보고 이미 다음 타깃으로 이동 |
| 가방 업그레이드·곡괭이 교체 | 다음 타격부터 새 수치(타이머 유지) | — |

### 5.8 수치 예 (QA 기준값, Config에서 계산)

| 상황 | 값 |
|---|---|
| 돌 HP 8, 낡은 곡괭이(피해 4, 0.50초) | 2타. 시작 후 파괴까지 `0.2 + 0.5 = 0.70초` |
| 돌, 돌 곡괭이(피해 8, 0.48초) | **1타(한 방)**. 시작 후 `0.2초` |
| 석탄 HP 28 | 낡은 곡괭이 7타(3.2초), 돌 곡괭이 4타(1.64초) |
| 구리 HP 80 | 낡은 곡괭이 20타(9.7초), 돌 곡괭이 10타(4.52초) |
| 가방 10kg | 돌 10개(10코인)에서 가득. 석탄(1.2kg)은 8개(9.6kg, 남은 0.4kg < 1.0이라 가득). 구리(1.5kg)는 6개(9kg, 남은 1.0kg이라 **가득은 아니지만** 7번째 구리는 `TooHeavy`, 돌은 가능) |
| 시작 후 첫 타격 | `FirstHitDelay` 0.2초. 이후 곡괭이 간격마다 |

---

## 6. 광석 노드 (`NodeService`, 영역 C1)

### 6.1 구성

- **스폰 포인트**: 맵이 제공한다(§2.6). `init()`이 `CollectionService:GetTagged("OreSpawn")`로 모으고 `Band`·`Zone`을 읽어 `spawns`에 보관한다. `Band`가 없거나 `Config.World.Bands`에 없는 값이면 경고 후 제외한다. 부팅 로그에 밴드별 개수를 남긴다(`[SMT][Node] 스폰 포인트 입구=60 중층=30 심층=24`).
- **밴드 구성**: `Config.World.Bands`의 비율(기획안 표). 스폰할 때마다 등급을 한 번 굴리고, 굴린 등급에 대응하는 광석 ID(`Config.World.Zones[zone].Ores`)를 고른다. 리스폰 때도 다시 굴린다(스폰 포인트가 고정 광맥이 되지 않고, 시간이 지나도 비율이 유지된다).

| 밴드 | 일반 | 고급 | 희귀 |
|---|---|---|---|
| 입구 | 100% | 0% | 0% |
| 중층 | 60% | 40% | 0% |
| 심층 | 40% | 35% | 25% |

- **템플릿**: `ReplicatedStorage.Assets.Nodes.<OreId>`(§2.7). 서버가 `Clone`해서 `Workspace.Nodes`에 둔다.
- **리스폰**: 파괴 시각부터 등급별 15/30/60초(`Config.World.Grades.<등급>.Respawn`). `task.delay`로 예약하고 폴링하지 않는다.
- **초기 스폰**: 부팅 때 모든 스폰 포인트를 채우되 프레임당 `Config.World.Nodes.SpawnPerFrame`(6)개씩 나눠 해서 시작 끊김을 피한다.

### 6.2 노드 레코드와 속성

```lua
export type NodeRecord = {
	id: number,            -- 노드 인스턴스마다 단조 증가(같은 스폰 포인트의 새 노드는 새 ID → 오래된 ID가 새 노드를 가리킬 수 없다)
	model: Model, spawn: BasePart,
	zone: number, band: string, oreId: string, grade: string,
	hp: number, maxHp: number,
	weight: number, value: number,   -- 스폰 때 Config에서 읽어 고정한다(2단계 심연 층 보정은 여기서 곱한다)
	radius: number, state: string, oneHit: boolean,
}
```

노드 Model에는 **속성과 태그를 부모 지정 전에** 붙인다(클라이언트에 한 번에 도착).

| 속성 | 값 | 변하는가 |
|---|---|---|
| `NodeId` | 레코드 `id` | 고정 |
| `OreId`, `Grade`, `Zone`, `Band` | 광석·등급·존·밴드 | 고정 |
| `MaxHp` | `Config` 광석 HP(2단계 보정은 여기서) | 고정. **클라이언트는 `MaxHp`만 읽고 직접 계산하지 않는다** |
| `Hp` | 현재 HP | 타격마다(전원에게 복제) |
| `State` | `Alive` → `Broken` | 파괴 때 한 번 |
| `Radius` | `max(Size.X, Size.Z)/2` (`GetExtentsSize`) | 고정 |
| `BrokenOneHit` | 만 HP에서 한 방에 파괴됐는가 | 파괴 때 |

태그 `OreNode`. 클라이언트는 `CollectionService:GetTagged`와 `GetInstanceAddedSignal("OreNode")`만 쓴다(스트리밍을 켜도 깨지지 않는다).

### 6.3 스폰과 파괴 (요약)

```lua
local function spawnAt(sp: SpawnPoint)
	local oreId = rollOre(sp.zone, sp.band)                           -- Bands[band] 비율로 등급 → Zones[zone].Ores[등급]
	local def = Config.World.Ores[oreId]
	local model = (Assets.Nodes:FindFirstChild(oreId) or fallbackTemplate(oreId)):Clone()
	local id = nextId; nextId += 1
	local p = sp.part
	model:PivotTo(CFrame.new(p.Position.X, p.Position.Y + p.Size.Y / 2, p.Position.Z) * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0))
	local size = model:GetExtentsSize()
	setAttrs(model, { NodeId = id, OreId = oreId, Grade = def.Grade, Zone = sp.zone, Band = sp.band,
		MaxHp = def.Hp, Hp = def.Hp, State = "Alive", Radius = math.max(size.X, size.Z) / 2 })
	CollectionService:AddTag(model, Config.Core.Tag.OreNode)
	model.Parent = nodesFolder
	byId[id] = { id = id, model = model, spawn = p, zone = sp.zone, band = sp.band, oreId = oreId, grade = def.Grade,
		hp = def.Hp, maxHp = def.Hp, weight = def.Weight, value = def.Value, radius = ..., state = "Alive", oneHit = false }
end

function M.damage(node: NodeRecord, amount: number): boolean          -- 파괴되면 true
	if node.state ~= "Alive" then return false end
	local before = node.hp
	node.hp = math.max(0, node.hp - amount)
	node.model:SetAttribute("Hp", node.hp)
	if node.hp > Config.World.Nodes.Epsilon then return false end
	node.state = "Broken"
	node.oneHit = before >= node.maxHp - Config.World.Nodes.Epsilon
	node.model:SetAttribute("BrokenOneHit", node.oneHit)
	node.model:SetAttribute("State", "Broken")
	task.delay(Config.World.Mining.BrokenLinger, function() byId[node.id] = nil; node.model:Destroy() end)
	task.delay(Config.World.Grades[node.grade].Respawn, function() spawnAt(spawnRecordOf(node)) end)
	return true
end
```

(요약이다. 속성 이름은 실제로는 `Config.Core.Attr`의 상수를 쓴다.)

### 6.4 노드 수와 운영 지표

- 시작 권장치: 입구 60, 중층 30, 심층 24개 이상(§2.6 근거). 플레이어 8명이 입구 한 곳에서만 캐면 15초 리스폰이 모자랄 수 있으므로 `DevCall("nodes")`의 **생존율**(밴드별 `alive/total`)을 본다. 테스트 중 입구 생존율이 70% 아래로 오래 떨어지면 노드를 늘린다(Config가 아니라 맵 작업이다).
- 노드가 모자라면 증상은 "캘 게 없다"이고 원인은 스폰 포인트 수다. 리스폰 시간(Config)을 줄이기 전에 스폰 포인트 수를 먼저 확인한다.

---

## 7. 가방과 이동 (`BagService`, `MovementService`, 영역 B)

### 7.1 용량·적재

- **용량(kg)** = `Config.Items.Bags[BagTier].Capacity × (1 + Modifiers.capacityBonus(player))`. 기획안의 '가방 용량 × (1 + 장착 펫 보너스 합 + 가방 패스 50%)'와 같은 꼴이라 `capacityBonus`는 보너스의 **합**을 돌려준다(1주 차 0). 환생 '큰 주머니'도 같은 합에 들어간다.
- **적재**는 `Bag = { Ores = {oreId→개수}, Load = 총 kg, Value = 총 기본가 }`로 저장한다. `Load`·`Value`가 원본이고 `Ores`는 도감·튜토리얼·판매 내역용이다. 광석 무게·가치는 **노드 레코드**가 정해서(`Config` × 훅) `addOre`에 넘기므로 가방은 2단계 심연 보정과 무관하게 합만 쌓는다.
- `canFit(player, kg)`: `Load + kg ≤ 용량 + Epsilon`.
- `isFull(player)`: `용량 − Load < Config.Player.Bag.MinFreeKg − Epsilon`(`MinFreeKg` 1.0은 존 1에서 가장 가벼운 돌의 무게). 가장 가벼운 광석이 안 들어가면 가득이다. `SelfTest.config()`가 `MinFreeKg`가 구현된 존의 최소 광석 무게와 같은지 검사한다.
- 가득이어도 `Load`가 용량을 넘을 수 있는 경우(펫 해제로 용량이 줄 때)가 2단계에 생긴다. `Formulas.walkSpeed`는 `load/capacity`를 0~1로 자른다.
- 변경될 때마다 `BagTier`, `BagCapacity`, `BagLoad`, `BagValue`, `BagFull` 속성을 한 번에 발행하고(값이 바뀐 것만), 등록된 `onChanged` 콜백(→ `MovementService.refresh`)을 부른다.

### 7.2 이동 속도

기획안의 공식을 그대로 쓴다(`Formulas.walkSpeed(spd, str, load, capacity)`).

```
WalkSpeed = (16 + 28 · SPD / (SPD + 100)) · (1 − P · load / capacity),   P = 0.5 · 50 / (50 + STR)
```

| 상수 | 값 | Config |
|---|---|---|
| 기본 이동 속도 | 16 | `Player.Movement.BaseWalkSpeed` |
| 스피드 최대 가산 | 28, 반감 100 | `SpeedBonusMax`, `SpeedHalf` |
| 최대 감속 | 0.5, 반감 50 | `MaxSlowdown`, `StrHalf` |
| 1주 차 STR·SPD | **0·0 고정** | `Player.Movement.Week1Stats` → `Modifiers.strLevel/spdLevel` |

- STR=SPD=0이면 가득 찬 가방은 정확히 8.0(−50%)이고 비어 있으면 16이다. 기획안 표의 "근력 Lv 1에서 49%"는 Lv 1(STR=1)에서 `P=0.4902`, 가득 8.157이다. 1주 차에는 요청대로 0으로 고정하고 훈련 기구가 들어올 때 Lv 1 기준으로 맞출지 정한다(§17).
- `Formulas`는 순수 함수라 클라이언트가 속도 표시·예측에도 쓴다. 단위 점검 벡터는 §14.2.

### 7.3 WalkSpeed는 서버만 정한다

- `MovementService.refresh(player)`가 `Humanoid.WalkSpeed`를 계산해 대입한다. 호출 시점: 캐릭터 생성(`onCharacter`), `Bag.onChanged`, (2단계) 스탯·모디파이어 변경.
- 클라이언트가 자기 `WalkSpeed`를 바꿔도 서버 값은 그대로이고 위치만 빨라져 복제된다. 그래서 위치 검사(§7.4)가 필요하다.
- 검사 루프가 1초마다 서버 `WalkSpeed`가 기대값과 다르면 다시 대입한다(다른 서버 코드가 건드렸을 때의 안전망).

### 7.4 1초 속도 검사 (120%)

```lua
-- MovementService (요약)
type Sample = { pos: Vector3, t: number, ws: number, good: CFrame }
local samples: { [Player]: Sample } = {}
local graceUntil: { [Player]: number } = {}

local function check(player: Player, now: number)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (hum and root) or hum.Health <= 0 then samples[player] = nil return end
	local want = expectedWalkSpeed(player)
	if hum.WalkSpeed ~= want then hum.WalkSpeed = want end              -- 서버 소유 재확인
	local s = samples[player]
	local cfg = Config.Player.AntiSpeed
	if s == nil or now < (graceUntil[player] or 0) or now - s.t > cfg.MaxSampleGap or hum.SeatPart ~= nil then
		samples[player] = { pos = root.Position, t = now, ws = want, good = root.CFrame }   -- 기준점 재설정, 검사 건너뜀
		return
	end
	local dx, dz = root.Position.X - s.pos.X, root.Position.Z - s.pos.Z    -- 수평 거리만(낙하는 수직이라 제외)
	local dist = math.sqrt(dx * dx + dz * dz)
	local allowed = math.max(s.ws, want) * cfg.Tolerance * (now - s.t) + cfg.SlackStuds
	if dist > allowed then
		flags[player] = (flags[player] or 0) + 1
		player:SetAttribute("SpeedFlags", flags[player])
		Log.new("Security"):warn("speed", { player = player.Name, userId = player.UserId, dist = dist, allowed = allowed, ws = want })
		char:PivotTo(s.good)                                                  -- 마지막 정상 위치로 되돌림
		samples[player] = { pos = s.good.Position, t = now, ws = want, good = s.good }
	else
		samples[player] = { pos = root.Position, t = now, ws = want, good = root.CFrame }
	end
end
-- 루프: task.spawn(function() while true do task.wait(cfg.CheckSeconds) ... for each player: check(player, os.clock()) end end)
```

| 항목 | 값 |
|---|---|
| 주기 | 1초(`CheckSeconds`) |
| 허용 | `WalkSpeed × 1.2 × 경과초 + 3스터드`. 1.2는 기획안의 120%, 3스터드(`SlackStuds`)는 네트워크 지터 허용치 |
| 조치 | 마지막 정상 위치로 `PivotTo` + `SpeedFlags` 속성 +1 + `[SMT][Security]` 경고. **자동 킥·밴 없음**(기획안: 로그 기반 밴) |

오탐 방지 설계

| 상황 | 처리 |
|---|---|
| 낙하 | 수평 거리만 재므로 영향 없음 |
| 리스폰 | `onCharacter`가 기준점을 지우고 `GraceSeconds`(3초) 동안 검사를 건너뜀 |
| 서버가 옮긴 텔레포트 | **플레이어를 옮기는 서버 코드는 반드시 `MovementService.teleport(player, cframe)`를 쓴다.** 기준점을 지우고 `TeleportGrace`(1.5초)를 줌. `PivotTo`를 직접 부르지 않는다(2단계 포탈에서도 같은 규칙) |
| 서버 프레임 지연·랙 | 표본 간격이 `MaxSampleGap`(2.5초)을 넘으면 기준점만 갱신 |
| 가방을 비워 속도가 오름·내림 | 허용치에 구간 안 최대 WalkSpeed를 쓴다 |
| 앉기·사망 | `SeatPart` 있으면 건너뜀, 사망이면 표본 삭제 |

---

## 8. 판매 (`SellService`, 영역 B)

### 8.1 연결

- 상인의 `ProximityPrompt`(태그 `SellPrompt`)를 `CollectionService:GetTagged`와 `GetInstanceAddedSignal`로 연결하고 `Triggered`에서 `sell(player, prompt)`를 부른다. 상인은 맵이 만든다(§2.6).
- 프롬프트 문구(`ActionText`, `ObjectText`)는 `HudGui`가 클라이언트에서 `Strings`로 덮어쓴다(서버는 문장을 만들지 않는다).

### 8.2 정산 (yield 없이 한 번에)

```lua
function M.sell(player: Player, prompt: ProximityPrompt?): (boolean, number | string)
	local data = Data.get(player); if not data then return false, "NotReady" end
	if prompt then                                                       -- 서버에서도 거리 확인
		local part = promptPart(prompt)
		local root = rootOf(player)
		if not root or (root.Position - part.Position).Magnitude > Config.Player.Sell.MaxDistance then return false, "TooFar" end
	end
	if data.Bag.Value <= 0 then Net.send(player, "Notify", "Msg", { Key = "notify_bag_empty" }) return false, "Empty" end
	local taken = Bag.takeAll(player)                                    -- { ores, load, value } 반환 + 비움 + 속성·WalkSpeed 갱신
	local mult = Modifiers.sellMultiplier(player)                        -- 1주 차 1.0
	local coins = Formulas.sellValue(taken.value, mult)                  -- math.floor(value × mult + 0.5)
	Economy.addCoins(player, coins, "Sell")
	Tutorial.onEvent(player, "Sold", { coins = coins })
	Net.send(player, "Notify", "Sold", { Coins = coins, Kg = taken.load, Mult = mult })
	return true, coins
end
```

- 가방 비우기와 코인 지급 사이에 yield가 없으므로 `Triggered`가 연달아 와도 두 번 지급되지 않는다(QA T-S4).
- 거리는 프롬프트 부모 파트 기준 `Config.Player.Sell.MaxDistance`(16). 엔진의 활성화 거리 검사에만 의존하지 않는다.

### 8.3 판매 배율 훅

`Modifiers.sellMultiplier(player)`는 독립 배율들의 **곱**을 돌려준다(시뮬레이터 `sell_mult = coin_mult × (1 + 집 보너스)`, 환생 `1 + 0.3★ + 토큰`과 같은 곱셈 합성). 1주 차는 인자 없는 항등 1.0이고, 2단계 이후 같은 함수 안에 항목만 추가한다.

| 출처 | 형태 | 단계 |
|---|---|---|
| 집 판매 보너스(+5%~+40%) | `1 + h` | 2 |
| VIP(+20%) | `1.2` | 3 |
| 2배 코인 패스 | `2` | 3 |
| 환생 배율 | `1 + 0.3★ + 0.02 × 토큰` | 2 |
| 코인 부스트 | `2`(만료 시각 `Purchases.CoinBoostUntil`) | 3 |
| 그룹·좋아요 보상(+5%) | `1.05` | 3 |

`SellService`는 `SellMult` 속성을 로드 때 한 번 발행하고(배율이 바뀌는 시점에 `SellService.refresh(player)`로 갱신) HUD가 '예상 판매액 = `BagValue × SellMult`'를 보여 준다.

---

## 9. 상점·곡괭이 Tool·시작 상태 (영역 D)

### 9.1 시작 상태

신규 프로필(`ProfileTemplate` 기본값): **낡은 곡괭이(`PickaxeTier=1`), 작은 주머니 10kg(`BagTier=1`), 코인 0**(`Config.Player.Start`, 시뮬레이터 `coins = 0`), 튜토리얼 1단계. 튜토리얼 펫은 2단계다.

### 9.2 구매 규칙 (`ShopService.buy`)

```lua
function M.buy(player: Player, kind: any, tier: any): (boolean, string?)
	local data = Data.get(player); if not data then return false, "NotReady" end
	local list = if kind == "Pickaxe" then Config.Items.Pickaxes elseif kind == "Bag" then Config.Items.Bags else nil
	if list == nil or not Net.isInt(tier, 1, #list) then return false, "Invalid" end
	local current = if kind == "Pickaxe" then data.PickaxeTier else data.BagTier
	if tier <= current then return false, "Owned" end
	if tier ~= current + 1 then return false, "Order" end                 -- 다음 단계만 살 수 있다
	local def = list[tier]
	if def.Zone > data.ZoneMax then return false, "Locked" end            -- 존 해금 검사
	if not Economy.trySpend(player, def.Price, "ShopBuy", kind .. "_" .. tier) then return false, "NoCoins" end
	if kind == "Pickaxe" then Pickaxe.setTier(player, tier) else Bag.setTier(player, tier) end   -- 소유 서비스가 쓴다
	Tutorial.onEvent(player, "TierChanged", nil)
	Analytics.LogFunnelStepEvent(player, "Shop", shopSessionId(player), 3, "Buy", { Kind = kind, Tier = tostring(tier) })
	return true, nil
end
```

| `reason` | 뜻 | UI |
|---|---|---|
| `NotReady`, `Invalid`, `RateLimited` | 내부·비정상 | 일반 오류 |
| `Owned` | 이미 가진 단계(재구매 불가) | 체크 표시 |
| `Order` | 다음 단계가 아님 | 비활성 + 먼저 살 항목 안내 |
| `Locked` | 해금하지 않은 존의 단계 | '사막 협곡 해금 필요' |
| `NoCoins` | 코인 부족 | 부족분 표시 |

- 구매는 클라이언트의 `ShopBuy`(`Net.invoke`) → `onInvoke("ShopBuy")` → `ShopService.buy` 한 길이다. 위치 제한은 없다(HUD 버튼에서 연다, §17).
- `trySpend`와 `setTier`는 yield 없이 연달아 실행돼 "돈만 빠지고 단계 미적용"이 생기지 않는다.
- 상점이 보여 줄 목록: `Zone ≤ ZoneMax`인 단계 전부 + 바로 다음 잠긴 단계 하나(맛보기). 1주 차는 곡괭이 1~2, 가방 1~3이 구매 대상이고 나머지는 숨김/잠금이다.

### 9.3 장착 규칙

- 1주 차에는 **가장 높은 단계 하나**만 존재한다. 사용자가 단계를 고르지 않는다(`PickaxeTier`가 곧 장착 단계). 단계가 오르면 이전 Tool을 파괴하고 새 Tool을 지급해 장착한다. 캐릭터 안팎(Backpack·Character)을 합쳐 이름이 `Pickaxe`인 Tool은 항상 1개다.
- 2단계 가챠 곡괭이는 `PickSkins.Equipped`가 외형을, `Modifiers.damageMultiplier`가 배율을 정한다. `PickaxeService.build(tier, skin)`이 이미 `skin` 인자를 받으므로 상점 규칙은 바뀌지 않는다.
- 기본 백팩 UI는 `HudGui`가 끈다. 사용자는 장착·해제를 하지 않고 채광 버튼이 자동 장착한다(§5.2). 해제된 상태도 서버가 처리한다(§5.7).

### 9.4 Tool 생성 (`PickaxeService.build`)

```lua
local function build(tier: number, skin: string?): Tool
	local template = Assets.Pickaxes:FindFirstChild(skin or ("Pickaxe_" .. tier))
		or Assets.Pickaxes:FindFirstChild("Pickaxe_1") or fallbackPickaxe()
	local tool = Instance.new("Tool")
	tool.Name = "Pickaxe"                 -- 고정 이름. 클라이언트·서버가 이름으로 찾는다
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool.Grip = template:GetAttribute("Grip") or CFrame.new()
	tool:SetAttribute("PickaxeTier", tier)
	local clone = template:Clone()        -- **모델 통째로** 복제해야 WeldConstraint 참조가 복제본끼리 다시 연결된다
	for _, child in clone:GetChildren() do child.Parent = tool end
	clone:Destroy()
	return tool
end

function M.give(player: Player): Tool?    -- CharacterService.onCharacter가 부른다
	-- 기존 'Pickaxe' 제거(Backpack·Character), 새로 build → Backpack에 넣고 Humanoid:EquipTool(tool)
end
```

- Tool은 서버가 만들어 지급한다(StarterPack 사용 안 함). 리스폰마다 Backpack이 초기화되므로 `onCharacter`에서 매번 `give`한다.
- 전투용 `Activated`는 쓰지 않는다. 채광은 `MiningInput`이 보낸 `MineTarget`과 서버 루프로 돌아간다.
- `getStats(player)` = `{ tier, damage = Config.Items.Pickaxes[tier].Damage × Modifiers.damageMultiplier(player), interval = Config 간격 }`. 채광 서버가 매 타격마다 부른다.

### 9.5 ShopGui 계약 (영역 D)

- 두 GUI는 서로 호출하지 않는다. `HudGui`의 상점 버튼과 `ShopGui`의 닫기 버튼이 **로컬 플레이어 속성 `ShopOpen`**(클라이언트에서만 쓰는 속성, 서버에 복제되지 않음)을 토글하고, `ShopGui`가 그 값에 맞춰 패널을 보이거나 숨긴다.
- 목록: 탭 곡괭이·가방. 행: 미리보기(`ViewportFrame`에 `Assets.Pickaxes` 템플릿 복제, 가방은 아이콘 글자), 이름(`Strings`), 능력치 요약(곡괭이: 피해·간격, 가방: 용량), 가격(`UiKit.formatNumber`), 상태(소유/구매 가능/순서 대기/잠김), 구매 버튼.
- 버튼은 눌렀을 때 `Net.invoke("ShopBuy", kind, tier)`를 부르고 `{ok, reason}`로 토스트 키(`shop_err_<reason>`)를 정한다. 성공 시 `PickaxeTier`/`BagTier` 속성이 바뀌어 목록이 스스로 갱신된다.
- 모바일: 터치 목표 44px 이상, 스크롤 목록, 닫기 버튼은 우상단.

---

## 10. 첫 15분 (`TutorialService`, `ObjectiveGui`, 영역 E)

### 10.1 단계 (1주 차에 존재하는 것만)

기획안 '첫 15분 흐름' 중 1·2·3번과 5번(가죽 가방 + 심층 구리)을 구현한다. 보상은 합계 **100코인**이다(`Config.Tutorial.Steps`, 부록 B).

| # | Id | 완료 조건(서버가 감지) | 보상 | 안내 |
|---|---|---|---|---|
| 1 | `MineFirst` | 광석 1개 파괴(`OreBroken`) | 5 | 입구 밴드의 가장 가까운 살아 있는 노드로 3D 화살표, 입력 안내 문구(기기별) |
| 2 | `SellFirst` | 판매 1회(`Sold`) | 10 | 상인(`Merchant`)으로 화살표 |
| 3 | `BuyBag2` | `BagTier ≥ 2`(천 가방 15코인) | 10 | HUD 상점 버튼 펄스 |
| 4 | `BuyPick2` | `PickaxeTier ≥ 2`(돌 곡괭이 25코인) | 15 | 상점 버튼 펄스. 첫 한 방 파괴 때 "한 방에 깨졌어요!" 토스트(`BrokenOneHit`) |
| 5 | `BuyBag3` | `BagTier ≥ 3`(가죽 가방 80코인) | 25 | 상점 버튼 펄스 + 가진 코인/가격 진행 표시 |
| 6 | `MineCopper` | 구리 광석 1개 파괴 | 35 | 살아 있는 `Copper` 노드로 화살표, 없으면 심층 `BandMarker`로 |
| 7(끔) | `SaveForPortal2` | 코인 ≥ 400 | 0 | 포탈 2 '400코인' 목표만 보여 줌. 기본 비활성(§17) |

완료 후 `TutorialStep = 0`. 패널에는 `obj_next_soon`("다음 포탈은 곧 열려요") 문구가 남는다.

### 10.2 서버 로직

- 단계는 **데이터 주도**다. `Kind = "Count"`(이벤트 + 필터 + 필요 개수)와 `Kind = "Tier"`(`BagTier`/`PickaxeTier`가 필요 단계 이상)와 `Kind = "Coins"` 세 가지.
- `Tutorial.onEvent(player, event, payload)`는 `MiningService`(`OreBroken`), `SellService`(`Sold`), `ShopService`(`TierChanged`)가 직접 부른다. 현재 단계와 맞으면 `TutorialProgress`를 올린다.
- 단계가 **시작될 때** `Tier`·`Coins` 단계는 이미 충족됐는지 즉시 확인한다. 그래서 단계를 건너뛰어 구매한 플레이어도 막히지 않는다(보상은 그대로 지급, 합계 100 유지).
- 완료 시: `Economy.addCoins(player, 보상, "TutorialReward")`, `Tutorial.Step`/`Progress` 갱신과 `TutorialStep`/`TutorialProgress` 속성 발행, `Net.send(player, "Notify", "TutorialReward", { Coins = 보상, Step = Id })`, `Analytics.LogOnboardingFunnelStepEvent(player, 단계번호, Id)`.
- 신규 프로필 로드 시 `Analytics.LogOnboardingFunnelStepEvent(player, 1, "Joined")`. 단계 완료는 `인덱스 + 1`번째 퍼널 단계다.
- 보상은 서버가 **감지한 사건**으로만 지급된다. 클라이언트가 보내는 신호는 없다.

### 10.3 화살표 (`ObjectiveGui`)

- 3D 화살표: 클라이언트 로컬 파트를 캐릭터 앞 3스터드·높이 2스터드에 띄워 목표를 가리키게 하고 거리 라벨(BillboardGui)을 붙인다. 목표가 없으면 숨긴다. `RenderStepped`는 화살표가 보일 때만 연결한다.
- 목표 결정(우선순위): ① `BagFull`이면 `Merchant`("가방 가득 → 입구로"). ② 현재 단계의 `Arrow`(태그 + 속성 필터 + `Fallback`). 둘 다 없으면 숨김.
- `Arrow = { Tag, Where, Fallback }`는 **가장 가까운** 태그 인스턴스 중 `Where`의 속성과 일치하고(`State=Alive` 포함) 있는 것을 고른다. 노드가 아직 스트리밍되지 않았다면 `Fallback`(`BandMarker`)을 쓴다.
- 패널: 목표 문장(`Strings`), 진행(`0/1`, 코인/가격), 단계 번호. `HudHint = "ShopButton"`인 단계는 `HudGui`가 상점 버튼을 펄스시킨다(같은 `TutorialStep` 속성과 `Config.Tutorial`을 보고 각자 판단, 스크립트 간 호출 없음).
- 입력 안내 문구는 `UserInputService:GetLastInputType()`에 따라 마우스·터치·게임패드용 키(`input_mouse`, `input_touch`, `input_pad`)로 바꾼다.

### 10.4 예상 시간표와 주의

| 지점 | 기획안 | 이 설계에서 추정 |
|---|---|---|
| 첫 광석 | 0분 | 약 0:10 |
| 첫 판매 + 천 가방 | 1분 | 약 0:35~0:45 |
| 돌 곡괭이 | 2분 | 약 1:10 |
| 가죽 가방(80코인) | 8분 | **약 3~3:30**(튜토리얼 보상 40코인이 앞서 들어가고 훈련 기구가 없어 코인을 다른 데 쓸 곳이 없음) |
| 심층 구리 | 8분 | 약 4~6분 |

추정 근거: 입구 거리 50스터드, 낡은 곡괭이로 돌 한 개 1.5초(타수 2 × 0.5초 + 0.5초), 가득 찬 가방은 8의 속도로 복귀, 트립당 약 25초에 돌 10~13코인.

**콘텐츠 절벽**: 구매 가능한 것(천 가방, 돌 곡괭이, 가죽 가방)을 모두 사는 시점이 3~4분이라, 15분 테스트의 나머지 10분 이상은 살 것이 없다. 기구(4번)와 포탈 2(6번)가 2단계라 생기는 공백이다. 해결 방향은 PM·CEO 결정이다(§17): ① 포탈 2 '400코인' 잠금 목표 표시(`SaveForPortal2`, 코드 변경 없음, Config 한 줄) ② 튜토리얼 보상 분배·광석 수입 조정(Config만) ③ 기구 안내 스텁.

### 10.5 분석 연결

단계 진행은 `Analytics.LogOnboardingFunnelStepEvent`(Debug 로그로 남아 QA가 시간표를 확인)이고, 15분 테스트 판정은 각 단계의 서버 시각을 `[SMT][Tutorial] step=… sec=…`로 남긴 로그로 한다.

---

## 11. 분석 훅과 로깅

### 11.1 `Analytics` (no-op 스텁, `ServerStorage.Services.Analytics`, 영역 A)

AnalyticsService의 메서드 이름과 인자 순서를 **그대로** 따라(함수 이름은 PascalCase, 규약의 유일한 예외) 나중에 본문만 `pcall(AnalyticsService.X, AnalyticsService, …)`로 바꾸면 된다. 시그니처는 2026-11-09 공식 문서 기준이며 구현 때 다시 확인한다.

```lua
-- AnalyticsService:LogOnboardingFunnelStepEvent(player, step: number, stepName: string, customFields)
Analytics.LogOnboardingFunnelStepEvent(player: Player, step: number, stepName: string, customFields: { [string]: string }?): ()
-- AnalyticsService:LogEconomyEvent(player, flowType: Enum.AnalyticsEconomyFlowType, currencyType: string, amount: number, endingBalance: number, transactionType: string, itemSku: string, customFields)
Analytics.LogEconomyEvent(player: Player, flow: string, currency: string, amount: number, endingBalance: number, transactionType: string, itemSku: string?, customFields: { [string]: string }?): ()
-- AnalyticsService:LogFunnelStepEvent(player, funnelName: string, funnelSessionId: string, step: number, stepName: string, customFields)
Analytics.LogFunnelStepEvent(player: Player, funnelName: string, funnelSessionId: string, step: number, stepName: string, customFields: { [string]: string }?): ()
```

1주 차 본문은 `Log.debug("Analytics", 이름, 인자)`뿐이다(Studio Output에서 `[SMT][Analytics]`로 확인). `flow`는 `"Source"`/`"Sink"` 문자열이고 실제 열거형(`Enum.AnalyticsEconomyFlowType`)의 값 이름은 구현 때 확인한다.

| 호출 위치 | 이벤트 |
|---|---|
| `TutorialService` | `LogOnboardingFunnelStepEvent`: `Joined`(신규 프로필 로드), 단계 완료(`인덱스+1`, `Id`) |
| `EconomyService` | `LogEconomyEvent`: `addCoins` → `Source`, `trySpend` → `Sink`(통화 `Coins`, `transactionType` = `Sell`/`TutorialReward`/`ShopBuy`/…, `itemSku` = 항목) |
| `ShopService` | `LogFunnelStepEvent`("Shop", 구매 단계). 상점 열기 단계는 클라이언트 리모트가 필요해 3단계 |

### 11.2 로깅 규약 (`Shared.Log`)

```lua
local log = Log.new("Mining")                    -- 태그 = 모듈 이름
log:debug("hit", { player = player.Name, node = id, dmg = 4 })   -- [SMT][Mining] hit player=Ann node=12 dmg=4
log:info(...); log:warn(...); log:error(...)
```

| 규칙 | 내용 |
|---|---|
| 형식 | `[SMT][태그] 메시지 key=value key=value`. 키는 알파벳순, 문자열 값에 공백이 있으면 따옴표 |
| 수준 | `Debug` < `Info` < `Warn` < `Error`. Studio 기본 `Debug`, 라이브 기본 `Warn`(`Config.Core.LogLevel`). `Warn`·`Error`는 `warn()`, 나머지는 `print()`. `error()`는 던지지 않는다(로그가 흐름을 끊으면 안 된다) |
| 보안 로그 | 태그 `Security`(속도 검사, 레이트 리밋 폭주, 이상 페이로드)는 항상 출력하고 `userId`를 포함한다. 밴 판단용 |
| 반복 억제 | `Log.once(key, ...)`와 `Net`의 10초 집계로 폭주를 막는다 |
| 계측 | 튜토리얼 단계는 `[SMT][Tutorial] step=Id sec=서버 경과초`를 Info로 남긴다(15분 테스트 판정) |
| 부팅 | `[SMT][Main] 부팅 완료 mode=Mock` 한 줄. QA의 첫 점검 |
| 보는 곳 | Studio Output(`get_console_output`), 라이브 개발자 콘솔 서버 로그 |

---

## 12. 규약

### 12.1 언어·타입

- 모든 ModuleScript는 `--!strict`. Script/LocalScript도 새 코드는 `--!strict`를 기본으로 하고, 엔진 API 반환이 `any`라 불가능한 곳만 좁은 범위로 `:: 타입` 캐스트를 쓴다.
- 공개 함수는 인자·반환 타입을 쓴다. Config 행은 `export type`으로 선언해 쓴다(`PickaxeDef`, `BagDef`, `OreDef`, `TutorialStep`).
- 속성 읽기는 `(inst:GetAttribute(Attr.Coins) :: number?) or 0`처럼 기본값을 준다.
- 주석은 한국어, 식별자는 영어. 파일 첫 줄에 `-- 경로  [영역 X] 한 줄 설명`.

### 12.2 모듈 패턴

```lua
--!strict
-- ServerStorage.Services.BagService  [영역 B] 가방 단계·용량·내용물
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Log = require(Shared.Log).new("Bag")
local Data = require(script.Parent.DataService)

export type ChangedCallback = (player: Player) -> ()

local M = {}
local changed: { ChangedCallback } = {}             -- 모듈 상태는 파일 위쪽에 모은다

local function publish(player: Player) ... end       -- 비공개 함수는 local

function M.init()                                    -- 연결·루프·인스턴스 생성은 init 안에서만(최상위는 정의만)
	Data.onLoaded(function(player, data) publish(player) end)
	Data.onLeaving(function(player) ... end)         -- 플레이어별 런타임 테이블 정리
end

return M
```

- 최상위에 부작용이 없다 → Edit 모드에서 `require`로 문법·타입 오류를 바로 점검할 수 있다.
- 서비스끼리 `init`을 부르지 않는다(`Main`만). 같은 서비스의 상태 테이블은 `Player`를 키로 쓰고 `Data.onLeaving`에서 지운다.
- 상위 계층에 알릴 때는 콜백 등록 함수(`onChanged`)를 노출하고 `Main`이 배선한다(§2.5).
- 데이터 쓰기는 소유 서비스에서만(§3.6). 다른 서비스의 내부 테이블을 직접 만지지 않는다.

### 12.3 이름

| 대상 | 규칙 | 예 |
|---|---|---|
| 모듈·서비스·GUI | PascalCase. 서비스는 `…Service`(`Modifiers`, `Analytics`, `Net`, `Log` 등은 예외) | `BagService`, `HudGui` |
| 함수·지역 변수 | camelCase | `canFit`, `nextHitAt` |
| 타입·Config 키·속성·태그·리모트·상태값 | PascalCase | `NodeRecord`, `BagLoad`, `OreNode`, `MineTarget`, `Alive` |
| 광석·곡괭이 ID | 영어 PascalCase, 번호는 정수 | `Stone`, `Pickaxe_2`, `PickaxeTier = 2` |
| Strings 키 | snake_case, 접두어로 영역 구분 | `hud_mine`, `shop_err_Order`, `obj_mine_first`, `ore_Stone`, `pickaxe_1`, `notify_Sold` |
| 개발 전용 | 접두어 `Dev` | `DevTools`, `DevCall`, `DevMineInput` |
| 예외 | `Analytics.Log…Event`는 AnalyticsService 이름 그대로 PascalCase | |

### 12.4 매직 넘버·문자열 금지

- 게임 수치(거리, 시간, 비율, 가격, 용량, 보상, 레이트 리밋, 허용 오차)는 전부 `Config`에서 읽는다. 코드에 남겨도 되는 리터럴은 `0`, `1`, `2`, 절반(`0.5`) 같은 산술 상수뿐이다.
- 속성·태그·리모트 이름 문자열은 `Config.Core.Attr`/`Tag`/`Remotes` 상수로 쓴다(`--!strict`가 오타를 잡아 준다).
- 사운드·이미지 에셋 ID는 `Config.Ui`/`Config.World`에 둔다(로직 안에 쓰지 않는다).
- 새 상수가 필요하면 그 영역의 Config 자식에 추가한다. 기획안 숫자가 바뀌면 Config만 고치고 `SelfTest.config()`를 돌린다.

### 12.5 Config와 Strings

- `Config`와 `Strings`는 **집계 모듈 + 영역별 자식 모듈**이다. 집계 파일은 A만 고치고 자식은 각 영역이 고친다(같은 파일 동시 수정 방지).
- Config는 **데이터만** 담는다(함수 없음). `Color3`·`Vector2` 같은 값 타입은 허용. 큰 수는 `36_000`처럼 구분자를 쓴다. 기획안의 'K/M/B'는 숫자로 풀어 쓴다.
- `Strings.get(key, args?, locale?)`: `locale` 생략 시 로컬 플레이어의 로케일. 조회 순서 `요청 언어 → ko → 키 그대로`(+ 클라이언트에서 한 번만 경고). 자리표시자는 `{이름}`.
- `Strings`의 각 자식은 `{ ko = { 키 = "문장" }, en = { … } }`를 반환한다. **1주 차에 사용자 눈에 보이는 문구는 `ko`와 `en`을 둘 다 채운다**(한국어·영어 동시 출시). 2단계 이후 항목(8존, 16단계 이름 등)은 `ko`만 먼저 둬도 된다.
- **서버는 사용자에게 보이는 문장을 만들지 않는다.** 코드·키·숫자만 보낸다(예외: 킥 메시지는 `Strings.get(key, nil, player.LocaleId)`).
- 영어 병기 규칙: 광석·곡괭이·가방 이름은 `NameKey`로만 참조한다(Config에 한국어 이름을 직접 쓰지 않는다).

### 12.6 금지·주의 API

| 하지 않는 것 | 대신 |
|---|---|
| `wait()`, `spawn()`, `delay()` | `task.wait`, `task.spawn`, `task.delay` |
| `Instance.new(class, parent)` | 속성을 모두 설정한 뒤 `.Parent`를 마지막에 대입 |
| `InvokeClient`, `OnClientInvoke` | 서버→클라이언트는 `FireClient`(응답이 필요 없는 알림만) |
| 클라이언트가 보낸 금액·무게·피해·시간·위치 신뢰 | 서버가 계산 |
| 서버 루프 안의 yield(DataStore, `WaitForChild`, `task.wait`) | 루프 밖에서 준비하고 안에서는 즉시 계산 |
| `os.time()`으로 간격 측정 | `os.clock()`(서버 내부 간격), `os.time()`은 저장용 시각만 |
| 맵·템플릿 경로를 문자열로 곳곳에 흩뿌림 | 각 서비스 파일 위쪽에 한 번만 조회 |
| 외부 서비스 호출 무방비 | `pcall`로 감싸고 `Log.error`(DataStore는 ProfileStore가, Analytics·Marketplace는 우리가) |

### 12.7 에러 처리

- 서비스는 **잘못된 클라이언트 입력으로 에러를 던지지 않는다.** 검사 후 `return`하거나 `(false, 코드)`를 돌려준다.
- `onLoaded`·`onLeaving`·`PromptTriggered` 등 콜백은 `pcall`로 감싸 하나가 실패해도 나머지가 돈다(`Log.error`로 기록).
- 개발자 실수(계약 위반, 로드 전 `Data.require`)는 `error`로 즉시 드러낸다.

---

## 13. 모듈 인터페이스 계약 (병렬 구현의 기준)

이 장의 시그니처가 영역 사이의 계약이다. Step 0에서 모든 모듈을 이 시그니처의 스텁(안전한 기본값 반환)으로 만들어 서버가 처음부터 끝까지 돌게 한다.

### 13.1 `Main` (영역 A)

```lua
--!strict
-- ServerScriptService.Main  [영역 A] 서버 부팅. 초기화 순서가 곧 의존 순서다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Shared, Services = ReplicatedStorage:WaitForChild("Shared"), ServerStorage:WaitForChild("Services")
local Net, Log = require(Shared.Net), require(Shared.Log).new("Main")
local Data, Economy, Bag, Pickaxe = require(Services.DataService), require(Services.EconomyService), require(Services.BagService), require(Services.PickaxeService)
local Movement, Tutorial, Node, Mining = require(Services.MovementService), require(Services.TutorialService), require(Services.NodeService), require(Services.MiningService)
local Sell, Shop, Character = require(Services.SellService), require(Services.ShopService), require(Services.CharacterService)

local Players = game:GetService("Players")
if Players.CharacterAutoLoads then                      -- 스폰은 CharacterService가 로드 뒤에 한다(§3.4)
	Log:warn("Players.CharacterAutoLoads가 true였다 — Studio 속성을 false로 저장하세요(§2.8)")
	Players.CharacterAutoLoads = false
end
Net.init()                         -- 1. 리모트 인스턴스 생성
Data.init()                        -- 2. 저장소 준비·모드 확정(플레이어는 아직 처리하지 않음)
Economy.init(); Bag.init(); Pickaxe.init(); Tutorial.init()          -- 3. 데이터 소유 서비스(onLoaded 등록 순서 = 이 순서)
Movement.init(); Node.init(); Mining.init(); Sell.init(); Shop.init()
Bag.onChanged(Movement.refresh)    -- 4. 상향 알림 배선
Character.init()                   -- 5. onLoaded를 가장 마지막에 등록 → 속성 발행 뒤 DataLoaded=true, 스폰
Data.start()                       -- 6. 이제부터 PlayerAdded 처리(이미 접속한 플레이어 포함)
Log:info("부팅 완료", { mode = Data.mode() })
```

`CharacterService.onCharacter(player, character)`의 호출 순서도 한 곳에서 고정한다: `Pickaxe.give` → `Movement.onCharacter` → `Humanoid.Died` 연결(→ `Mining.stop`, 재스폰 예약). 스폰 위치는 맵의 `SpawnLocation`을 엔진이 고른다.

### 13.2 공용 모듈

```lua
-- Shared.Config            (읽기 전용 집계)    Config.Core / Player / World / Items / Tutorial / Ui
-- Shared.Strings
Strings.get(key: string, args: { [string]: string | number }?, locale: string?): string
Strings.locale(localeId: string?): string                 -- "ko" 또는 "en"
-- Shared.Formulas                                       (순수 함수. 상태·Config 읽기만)
Formulas.walkSpeed(spd: number, str: number, load: number, capacity: number): number
Formulas.baseSpeed(spd: number): number                   -- 16 + 28·spd/(spd+100)
Formulas.maxSlowdown(str: number): number                 -- P = 0.5·50/(50+str)
Formulas.strDamageMultiplier(str: number): number         -- 1 + 0.01·str
Formulas.hitsToBreak(hp: number, damage: number): number  -- math.ceil(hp/damage − 1e-9)
Formulas.sellValue(baseValue: number, multiplier: number): number   -- math.floor(x + 0.5)
-- Shared.Log
Log.new(tag: string): Logger                              -- :debug/:info/:warn/:error(msg: string, fields: { [string]: any }?), Log.once(key, ...)
-- Shared.UiKit
UiKit.create(className: string, props: { [string]: any }, children: { Instance }?): Instance
UiKit.formatNumber(n: number): string                     -- 10,000 미만 쉼표 정수, 이상 K/M/B/T 유효숫자 3자리
UiKit.formatKg(n: number): string                         -- "7.5 kg"
UiKit.theme: { [string]: any }                            -- Config.Ui에서 만든 색·글꼴·반경
```

### 13.3 서버 서비스

```lua
-- DataService [A] (§3)
Data.init(): ()                                           Data.start(): ()
Data.get(player): ProfileData?                            Data.require(player): ProfileData       -- 로드 전이면 error
Data.isLoaded(player): boolean
Data.onLoaded(fn: (player: Player, data: ProfileData) -> ()): ()   -- 등록 순서대로 실행, pcall
Data.onLeaving(fn: (player: Player) -> ()): ()
Data.mode(): string                                       -- "Live" / "StudioLive" / "Mock"
Data.saveNow(player): boolean                             Data.peek(userId: number): ProfileData?   -- Studio·QA 전용
Data.reset(player): ()                                    -- Studio·QA 전용, 제자리 초기화

-- Modifiers [A] 훅(1주 차 항등값)
Modifiers.damageMultiplier(player): number                -- 곡괭이 피해에 곱함. 2단계: (1+0.01×STR) × 희귀 곡괭이 배율 × 곡괭이 강화
Modifiers.capacityBonus(player): number                   -- 용량 가산 합. 2단계: 펫 합 + 가방 패스 0.5 + 큰 주머니
Modifiers.sellMultiplier(player): number                  -- 판매 배율(곱). §8.3
Modifiers.strLevel(player): number                        Modifiers.spdLevel(player): number        -- 1주 차 Week1Stats(0, 0)
Modifiers.doubleDropChance(player): number                -- 0
Modifiers.toolSkin(player): string?                       -- nil
Modifiers.debugSet(name: string, value: number?): ()      -- Studio 전용. name = damage/sell/capacity/str/spd/double, nil = 해제

-- EconomyService [B]
Economy.getCoins(player): number
Economy.addCoins(player, amount: number, reason: string, sku: string?): ()
Economy.trySpend(player, amount: number, reason: string, sku: string?): boolean

-- BagService [B] (§7)
Bag.getTier(player): number                               Bag.setTier(player, tier: number): ()
Bag.getCapacity(player): number                           Bag.getLoad(player): number               Bag.getValue(player): number
Bag.canFit(player, kg: number): boolean                   Bag.isFull(player): boolean
Bag.addOre(player, oreId: string, count: number, totalKg: number, totalValue: number): boolean
Bag.takeAll(player): { ores: { [string]: number }, load: number, value: number }
Bag.refresh(player): ()                                   Bag.onChanged(fn: (player: Player) -> ()): ()

-- MovementService [B]
Movement.refresh(player): ()                              Movement.expectedWalkSpeed(player): number
Movement.onCharacter(player, character: Model): ()
Movement.teleport(player, cframe: CFrame): ()             Movement.grantGrace(player, seconds: number): ()

-- SellService [B]
Sell.sell(player, prompt: ProximityPrompt?): (boolean, number | string)    Sell.refresh(player): ()

-- NodeService [C1] (§6)
Node.get(nodeId: number): NodeRecord?
Node.damage(node: NodeRecord, amount: number): boolean    -- 파괴되면 true
Node.stats(): { [string]: { alive: number, dead: number, total: number } }
Node.breakNode(nodeId: number): boolean                   Node.respawnAll(): ()                      -- 개발용

-- MiningService [C1] (§5)
Mining.canMine(player, nodeId: number): (boolean, string?)
Mining.stop(player, reason: string): ()                   Mining.isMining(player): boolean
Mining.startForTest(player, nodeId: number): ()           -- 개발용. 클라이언트 없이 서버 경로를 태운다

-- PickaxeService [D] (§9)
Pickaxe.getTier(player): number                           Pickaxe.setTier(player, tier: number): ()
Pickaxe.getStats(player): { tier: number, damage: number, interval: number }
Pickaxe.give(player): Tool?                               Pickaxe.getEquipped(player): (Tool?, number?)
Pickaxe.build(tier: number, skin: string?): Tool

-- ShopService [D]
Shop.buy(player, kind: any, tier: any): (boolean, string?)

-- TutorialService [E] (§10)
Tutorial.onEvent(player, event: string, payload: { [string]: any }?): ()    -- "OreBroken" / "Sold" / "TierChanged"
Tutorial.getStep(player): number                          Tutorial.setStep(player, step: number): ()  -- 개발용

-- CharacterService [A]
Character.respawn(player): ()                             -- 개발용

-- Analytics [A] (§11.1)
Analytics.LogOnboardingFunnelStepEvent / LogEconomyEvent / LogFunnelStepEvent
```

모든 `init()`은 `(): ()`이고 `Main`만 부른다. `NodeRecord`는 §6.2.

### 13.4 클라이언트 스크립트(서로 호출하지 않는다)

| 스크립트 | 읽는 것 | 보내는 것 | 요구 사항 |
|---|---|---|---|
| `MiningInput`(C2) | `OreNode` 태그 노드와 속성(`State`, `Radius`, `OreId`), `BagLoad`, `BagCapacity`, `BagFull`, `PickaxeTier`, `Config.World/Items` | `MineTarget` | §5.2 |
| `NodeFx`(C2) | 노드 속성(`Hp`, `MaxHp`, `State`, `BrokenOneHit`), `MineFeedback`, `Config.World`(색·FX) | — | HP 바, 피해 숫자, 파편·한 방 연출, 사운드. 동시 파편 `MaxLiveShards` 상한, 저사양 옵션 판정은 한 함수 |
| `HudGui`(U) | `Coins`, `BagLoad`, `BagCapacity`, `BagValue`, `SellMult`, `BagFull`, `TutorialStep`, `Workspace.DataMode` | 로컬 속성 `ShopOpen` 토글 | 코인, 가방 막대(kg), 상점 버튼, 가득 배너, 개발 배지, 기본 백팩 UI 끄기(`StarterGui:SetCoreGuiEnabled`, pcall 재시도), 프롬프트 문구 덮어쓰기 |
| `ToastGui`(U) | `Notify` | — | 코드 → `Strings` 키 `notify_<code>`(`Msg`는 데이터의 `Key`를 그대로 키로 사용) |
| `ShopGui`(D) | `Coins`, `BagTier`, `PickaxeTier`, `ZoneMax`, `ShopOpen`, `Config.Items`, `Assets.Pickaxes` | `ShopBuy`(invoke) | §9.5 |
| `ObjectiveGui`(E) | `TutorialStep`, `TutorialProgress`, `Coins`, `BagFull`, 태그 인스턴스(`Merchant`, `BandMarker`, `OreNode`), `Config.Tutorial` | — | §10.3 |

모든 클라이언트 스크립트는 시작할 때 `Net.waitLoaded()`로 `DataLoaded`를 기다린다. `ShopOpen`은 클라이언트에서만 쓰는 속성이라 서버에 복제되지 않는다.

---

## 14. 테스트 계획 (QA)

### 14.1 도구와 기본 순서

| 단계 | 도구 | 내용 |
|---|---|---|
| ① 점검(Edit 모드) | `execute_luau`(Edit) | `require(ServerStorage.Tests.SelfTest).pure()`, `.config()`, `.map()`, `.templates()` 모두 PASS여야 플레이로 간다 |
| ② 부팅 | `start_stop_play` → `get_console_output` | `[SMT][Main] 부팅 완료`가 있고 빨간 에러·`[SMT]` 경고가 없다. `[SMT][Data]` 모드 줄 확인 |
| ③ 상태·조작 | `execute_luau`(Server) | `game.ServerStorage.DevCall:Invoke("state")` 등 §14.3 |
| ④ 입력 | `execute_luau`(Client), `character_navigation`, `user_mouse_input` | `LocalPlayer.PlayerScripts.DevMineInput:Invoke("press"/"release")`로 실제 입력 경로 사용 |
| ⑤ 화면 | `screen_capture` | HUD·파편·화살표 육안 확인(창이 최소화되면 흰 화면이므로 사용자에게 요청) |
| ⑥ 종료 | `start_stop_play` | 중지 후 `get_console_output`으로 종료 로그·에러 확인 |

플레이 슬롯은 한 번에 한 에이전트다(R4). `Test > Clients and Servers`(2명 이상) 시나리오는 수동이다(T-M10, T-M7 실전). 모든 MCP 호출은 `list_roblox_studios`로 얻은 `studio_id`가 필요하고, Studio를 다시 열거나 저장하면 값이 바뀌므로 작업 시작마다 다시 조회한다.

### 14.2 Edit 모드 점검 `SelfTest` (영역 Q)

`require`만 되면 실행되는 순수 점검이라 플레이 없이 구현자도 쓴다.

**`SelfTest.pure()` — 공식 벡터**

| 호출 | 기대 |
|---|---|
| `walkSpeed(0, 0, 0, 10)` / `(0,0,5,10)` / `(0,0,10,10)` | 16 / 12 / 8 |
| `walkSpeed(0, 0, 10, 13)` | 9.846 (±0.001) |
| `walkSpeed(0, 0, 20, 10)` (적재 초과) | 8 (비율을 1로 자름) |
| `walkSpeed(0, 1, 10, 10)` | 8.157 (±0.001, 기획안 '49%') |
| `walkSpeed(0, 50, 10, 10)` / `(0, 100, 10, 10)` | 12 / 13.333 (기획안 25% / 17%) |
| `walkSpeed(25, 0, 0, 10)` / `(50, …)` / `(100, …)` | 21.6 / 25.333 / 30 |
| `maxSlowdown(25)` | 0.3333 (기획안 33%) |
| `strDamageMultiplier(25)` / `(50)` / `(100)` | 1.25 / 1.5 / 2 |
| `hitsToBreak(8,4)`, `(8,8)`, `(28,4)`, `(28,8)`, `(80,4)`, `(80,8)` | 2, 1, 7, 4, 20, 10 |
| `sellValue(10, 1)`, `(10, 1.05)`, `(3, 1.2)` | 10, 11, 4 |

**`SelfTest.config()` — Config 무결성**

1. 밴드별 비율 합 = 1(±1e-9), 비율에 쓰인 등급이 `Zones[존].Ores`에 모두 있음.
2. 구현된 존의 광석 `Value/Hp/Weight`가 기획안 표(테스트에 내장한 리터럴)와 일치(존 1: 돌 1/8/1.0, 석탄 3/28/1.2, 구리 8/80/1.5). 등급 비율(가치 ×3·×8, HP ×3.5·×10, 무게 ×1.2·×1.5)도 확인.
3. `Items.Pickaxes` 16행·`Bags` 14행이 기획안 표와 일치(리터럴 내장), 단계가 1부터 연속, 가격·피해 비감소, 간격 비증가, `Zone`이 1~8.
4. `Player.Bag.MinFreeKg`가 구현된 존의 가장 가벼운 광석 무게와 같음.
5. `Tutorial` 보상 합 = 100(다르면 경고), 단계가 참조한 광석·태그·단계 번호가 존재.
6. `Core.Attr/Tag/Remotes` 이름 중복 없음. `Strings`의 `ko`·`en` 키가 같은 집합(1주 차 가시 문구).
7. `Core.Remotes` 이름과 실제 `ReplicatedStorage.Remotes` 자식 일치(플레이 중에만).

**`SelfTest.map()` — 맵 린트(Edit 모드)**

`Workspace.Map.Zone1`의 존재, `OreSpawn` 태그 개수(밴드별 최소 60/30/24), 모든 스폰의 `Band` 유효성, 밴드별 상인과의 평균 거리가 50/130/240의 ±25% 안, `Merchant`(태그·`PrimaryPart`·`SellPrompt` 태그·`Persistent`), `BandMarker` 3종, `SpawnLocation` 1개 이상.

**`SelfTest.templates()` — 에셋 린트**

노드 템플릿(`Stone`/`Coal`/`Copper`): `PrimaryPart=Body`, 모든 파트 `Anchored`. 곡괭이 템플릿(`Pickaxe_1`/`_2`): `PrimaryPart=Handle`, 모든 파트 `Massless`·`CanCollide=false`·`CanTouch=false`, 용접 연결(분리된 파트 없음).

### 14.3 `DevCall` — 서버 개발 브리지

`DevTools`(Script)가 Studio에서만 `ServerStorage.DevCall`(BindableFunction)을 만든다. `Config.Core.EnableDev`가 false(라이브)이면 아무것도 만들지 않는다. 명령은 `DevCommands.run(cmd, ...)`이 처리하고 문자열(JSON 또는 사람이 읽는 줄)을 돌려준다. 대상 플레이어는 첫 번째 플레이어다.

```lua
local dev = game.ServerStorage.DevCall
print(dev:Invoke("state"))              -- 상태 JSON
print(dev:Invoke("tier", "Pickaxe", 2)) -- 곡괭이 2단계(구매 규칙 우회)
```

| 명령 | 인자 | 설명 |
|---|---|---|
| `help` | | 명령 목록 |
| `state` | | 코인, 곡괭이·가방 단계, 가방(적재·용량·기본가·광석별 개수), WalkSpeed 기대값/실제, 튜토리얼 단계·진행, `SpeedFlags`, 채광 중 여부, 모드 |
| `coins` | `n` | 코인을 n으로 |
| `give` | `oreId n` | 가방에 광석 추가(노드 규칙: 무게·가치 Config) |
| `fill`, `empty` | | 가방 가득 채움 / 비움 |
| `tier` | `kind n` | 단계 강제 설정(Tool 교체 포함, 구매 규칙 우회) |
| `tutorial` | `n` | 튜토리얼 단계 설정(0 = 완료) |
| `tpnode` | `OreId 또는 Band` | 해당 노드 옆으로 `Movement.teleport` |
| `nodes` | | 밴드별 `alive/dead/total`, 생존율 |
| `node` | `id?` | 노드 레코드 덤프(없으면 가장 가까운 것) |
| `mine` | `id` | `Mining.startForTest`(클라이언트 없이 서버 경로) |
| `hitnode` | `id dmg` | 다른 플레이어의 타격을 흉내(HP 직접 감소, 파괴돼도 보상 없음) |
| `breaknode`, `respawnall` | `id` | 즉시 파괴 / 전부 복구 |
| `sell` | `force?` | 판매(기본: 거리 검사 포함, `force`: 우회) |
| `buy` | `kind tier` | `Shop.buy` 호출(규칙 그대로) |
| `hook` | `name value` | `Modifiers.debugSet`. 훅이 실제 배선됐는지 확인(`damage`/`sell`/`capacity`/`str`/`spd`/`double`), `nil`이면 해제 |
| `speed` | | 기대 WalkSpeed vs 실제, 플래그 |
| `kill`, `respawn` | | 사망 / 즉시 재스폰 |
| `save`, `peek` | `userId` | 즉시 저장 / 저장된 프로필 읽기(세션 없이) |
| `reset` | | 프로필 초기화 + 재스폰(새 플레이어 흐름 반복) |
| `selftest` | | 서버 통합 시나리오: 초기화 → 돌 채굴(서버 경로) → 가방 채움 → 판매 → 구매(천 가방) → 튜토리얼 보상 합계 → PASS/FAIL 목록 |

`BindableFunction`이 `execute_luau`에서 호출되지 않으면(Step 0 프로브 1) `StringValue` 우편함(`DevCmdIn`/`DevCmdOut`)으로 바꾼다.

### 14.4 플레이 체크리스트 (필수 = ★)

자동화: **A** = `execute_luau`·`DevCall`·MCP로 가능, **M** = 사람이 눈이나 기기로 확인. 튜토리얼 보상이 코인 검사에 섞이지 않도록 T-U 계열을 뺀 시나리오는 `tutorial 0`으로 시작한다.

**데이터**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-D1 ★ | 새 프로필로 입장(`reset`) 후 `state` | 코인 0, 곡괭이 1, 가방 1(용량 10), 적재 0, 튜토리얼 1, `DataLoaded=true`, 캐릭터는 로드 **뒤에** 생김 | A |
| T-D2 ★ | `StudioLive`: 코인·광석·가방 단계 변경 → 중지 → 재시작 | 값 복원, `peek`와 일치 | A |
| T-D3 ★ | API 접근 꺼짐 | Mock 배너 경고, 게임 정상 동작, 재시작하면 새 프로필 | A |
| T-D4 | `ProfileTemplate`에 임시 필드 추가 후 재입장 | 새 필드 채워짐, 기존 값 유지(`Reconcile`) | A |
| T-D5 | 변경 직후 바로 중지(자동 저장 전) | 다음 실행에서 값 복원(BindToClose) | A |
| T-D6 | 70초 이상 플레이 | `[SMT][Data] 저장` 로그(자동 저장 60초) | A |

**채광**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-M1 ★ | 돌 앞에서 홀드(낡은 곡괭이) | `Hp` 8→4→0, 시작 후 0.70초(±0.15)에 파괴, 적재 1.0, `Codex.Stone=1` | A |
| T-M2 ★ | `tier Pickaxe 2` 후 돌 | 1타 파괴, `BrokenOneHit=true`, 파편·효과음·찌그러짐(스크린샷) | A+M |
| T-M3 ★ | 군집 앞에서 10초 홀드 | 노드를 연달아 캠, 타격 간격 ≥ 곡괭이 간격(±1프레임), 파괴 뒤 자동으로 다음 타깃 | A |
| T-M4 ★ | 가방 10kg로 돌 10개 | 10번째에서 `BagFull=true`, `MineFeedback Full` 1회, 이후 타격 0, 노드 HP 불변, 입구 화살표 | A+M |
| T-M5 ★ | 클라이언트에서 13스터드 밖 노드로 `MineTarget` | `OutOfRange`, HP 불변. 11~12스터드는 허용(지연 허용 구간) | A |
| T-M6 ★ | 노드 파괴 후 시간 측정 | 돌 15, 석탄 30, 구리 60초(±1)에 같은 스폰에 새 노드(새 `NodeId`) | A |
| T-M7 | `hitnode id 4` 후 본인 1타 | 마지막 타격자 보상, 노드 HP 공유. 2명 접속 실전은 수동 | A+M |
| T-M8 ★ | 채광 중 `kill` | 타격 즉시 중단, 가방 유지, 3초 뒤 재스폰, Tool 1개, WalkSpeed 정상 | A |
| T-M9 | 클라이언트 `UnequipTools()` | `NoPickaxe`로 중단, 다시 홀드하면 자동 장착 후 재개 | A |
| T-M10 | 2명 접속 중 한 명이 채광 중 퇴장 | 서버 에러 없음, `state`의 채광 중 목록에서 사라짐 | M |
| T-M11 ★ | 클라이언트에서 `MineTarget`을 1초에 300회 | 서버 안정, `[SMT][Net]` 집계 경고 10초에 1줄, 직후 정상 시작·중지 가능 | A |
| T-M12 ★ | `MineTarget`에 `"x"`, `-1`, `0`, `1.5`, `0/0`, `math.huge`, `{}`, `true`, `1e10` | 에러·상태 변화 없음 | A |
| T-M13 | 시작·중지를 초당 20번 5초간 | 타격 수 ≤ `ceil(5 / 간격) + 1` | A |

**가방·이동**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-B1 ★ | 적재 0/5/10kg(용량 10) | WalkSpeed 16/12/8 | A |
| T-B2 | 천 가방(13kg)에 10kg | 9.846, 구매 직후 즉시 재계산 | A |
| T-B3 ★ | 걷기·점프·`tpnode` 후 높은 곳에서 낙하·리스폰·`Movement.teleport` | `SpeedFlags` 0 | A |
| T-B4 ★ | 클라이언트에서 `WalkSpeed=50`으로 3초 이동 | `SpeedFlags` ≥ 1, `[SMT][Security] speed` 로그, 되돌림, 서버 `WalkSpeed` 불변 | A |
| T-B5 | `give Stone 11` | 10개까지만 들어감 | A |

**판매·상점**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-S1 ★ | `reset` → 돌 1개 채굴 → `give Stone 9` → 판매 | +10코인, 적재 0, WalkSpeed 16, `Sold` 알림, 튜토리얼 2단계 보상(+10)이 추가로 들어옴 | A |
| T-S2 | 상인에서 먼 곳에서 `sell` | `TooFar` | A |
| T-S3 | 빈 가방 `sell` | 코인 불변, `bag_empty` 알림 | A |
| T-S4 ★ | 같은 프레임에 `sell` 2회 | 지급 1회 | A |
| T-S5 ★ | `hook sell 2` 후 돌 10개 판매 | +20코인, 해제 후 원복 | A |
| T-P1 ★ | 코인 14로 `buy Bag 2` / 15로 | `NoCoins` / 성공(−15, 용량 13). `buy Bag 3`을 2 이전에 → `Order` | A |
| T-P2 ★ | `buy Pickaxe 2`(25코인) / `buy Pickaxe 3` | 성공(Tool 교체·장착, 단계 2) / `Locked` | A |
| T-P3 ★ | 업그레이드·리스폰 반복 | 캐릭터+Backpack에 `Pickaxe` Tool이 정확히 1개 | A |
| T-P4 | `ShopBuy`에 `("Hax",2)`, `("Pickaxe",2.5)`, `("Pickaxe",99)`, `(nil)` | `{ok=false, reason="Invalid"}`, 에러 없음 | A |
| T-P5 | `hook damage 2` 후 돌 곡괭이로 석탄(HP 28) | 피해 16 → 2타 | A |

**튜토리얼·UI**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-U1 ★ | 새 프로필로 끝까지 진행(`DevCall`로 단축 가능) | 보상 합계 정확히 100, 완료 시 `TutorialStep=0`, 단계마다 퍼널 로그 | A |
| T-U2 | `tier Bag 3` 후 3단계 도달 | 즉시 완료(보상은 지급) | A |
| T-U3 ★ | 1단계·가득·6단계 | 화살표: 입구 노드 / 상인 / 구리 또는 심층 마커 | M |
| T-U4 | `StudioLive`로 단계 중간에 재입장 | 단계·진행 유지 | A |
| T-UI1 ★ | Studio 기기 에뮬레이터(폰 가로·세로) | 채광 버튼이 엄지 위치에 있고 썸스틱·HUD와 겹치지 않음, 글자 크기·터치 목표(44px) 확인 | M |
| T-UI2 | `ko`/`en` 로케일 전환 | 가시 문구 모두 번역됨, 키가 그대로 보이는 곳 없음 | M |
| T-UI3 | 게임패드 | R2로 채광, 상점은 방향키 탐색(2단계에서 정리) | M |

**견고성·성능**

| ID | 방법 | 기대 | |
|---|---|---|---|
| T-X1 ★ | 모든 리모트에 쓰레기 페이로드(타입·크기·빈도) | 서버 에러 0, 상태 불변 | A |
| T-X2 ★ | 10분 소크(자동 채굴 `mine`+`sell` 반복) | Output 에러·경고 0, 메모리 증가 없음(`state`의 세션·버킷 수 일정) | A |
| T-X3 | 라이브 설정(`EnableDev=false` 가정) | `DevCall`·`DevMineInput` 생성 안 됨(코드 리뷰) | M |
| T-PF1 | 노드 114개 + 8명 | 서버 Heartbeat 처리 1ms 이하, 클라이언트 에뮬레이터 FPS 안정 | M |

### 14.5 저장 테스트 절차 (Studio)

사전: CEO가 Studio API 접근을 켠다(§2.8). 플레이스는 이미 게시돼 있다(PlaceId 95514498463321).

| 절차 | 내용 |
|---|---|
| **P-SAVE-1 유지** | 플레이 → 로그에 `mode=StudioLive store=PlayerData_Studio` → `coins 123`, `give Stone 3`, `tier Bag 2` → `state` 확인 → 중지(BindToClose 저장) → 5초 대기 → 다시 플레이 → `state`가 같은 값, `peek <userId>` 일치 |
| **P-SAVE-2 자동 저장** | 60초 넘게 유지 → `[SMT][Data] 저장` 로그 |
| **P-SAVE-3 Mock** | API 접근을 끄고 플레이 → Mock 경고 배너 → 게임 정상, 재시작 시 새 프로필 (또는 `SMT_DataMode="Mock"`로 강제) |
| **P-SAVE-4 스키마 추가** | `ProfileTemplate`에 임시 필드 추가 → 재입장 → `state`/`peek`에 필드 존재 → 원복 |
| **P-SAVE-5 초기화** | `reset` → 템플릿 기본값으로 돌아가고 재스폰, 튜토리얼 1단계 |
| **참고** | Studio 비정상 종료 직후 재접속은 세션 잠금으로 최대 약 40초 지연될 수 있다(정상) |

### 14.6 15분 테스트 준비 (사람 5명)

- 로그 수집: `[SMT][Tutorial] step=… sec=…` 줄로 단계별 시각을 모은다. 이탈 지점은 마지막 단계와 시각으로 본다.
- 관찰 항목: 첫 광석까지 걸린 시간(목표 30초 이내), 홀드 방법을 이해했는지(모바일 버튼 포함), 가방 가득 때 상인 방향을 찾았는지, 한 방 연출을 알아챘는지, 가죽 가방 이후 무엇을 할지 안 막혔는지(콘텐츠 절벽, §10.4).
- 서버 인원 8명 설정과 맵 노드 수 확인, 저장 모드(`StudioLive`/`Live`)와 최신 저장 확인 후 시작한다.

### 14.7 합격 기준

- ★ 항목 전부 통과, Output에 `[SMT]` 에러 0, 경고는 의도된 것만(Mock 배너 등).
- `SelfTest` 4종과 `DevCall("selftest")` PASS.
- 모바일 에뮬레이터에서 첫 15분을 끝까지 플레이할 수 있다.

---

## 15. 2단계 이후 훅 지도

모두 **필드 추가·함수 본문 교체·새 서비스 추가**로 붙는다. 1주 차 코드를 고쳐 쓰거나 저장 데이터를 변환할 일이 없게 하는 것이 목표다.

| 시스템 | 이미 있는 훅·필드 | 새로 만드는 것 | 마이그레이션 |
|---|---|---|---|
| 집(하우스) | `HouseLevel`, `Modifiers.sellMultiplier`(집 보너스), `ShopOpen`(집 상점 프롬프트도 같은 패널을 연다), 상점의 `ZoneMax` 검사 | `HouseService`, 맵 집 부지 | 없음 |
| 훈련 기구·근력/스피드 | `StatXp`, `MachineLevels`, `Purchases.TrainTier`, `Modifiers.strLevel/spdLevel/damageMultiplier`(본문 교체), `Movement.refresh` | `TrainingService`(접속 중 자동 XP), `Formulas.levelFromXp`, 기구 맵 오브젝트 | 없음 |
| 펫·캠프 | `Pets`, `Modifiers.capacityBonus`(장착 합), `Bag.refresh`, `Economy.addCoins(…, "Camp")` | `PetService`, `CampService`(자동 채광·수레), 코인 알 상점 | 없음(`Pets.List` 항목 형식은 `PetService` 첫 작업에서 확정) |
| 포탈 2~8 | `ZoneMax`, `Config.World.Zones/Ores`(행 추가), 노드 템플릿(`Assets.Nodes.<OreId>`), `OreSpawn`의 `Zone` 속성, `Movement.teleport`, 상점 `Zone` 검사 | `PortalService`, 존별 맵·`MinFreeKg`를 존별 최소 무게로 확장 | 없음 |
| 환생 | `Rebirths`(속성 이미 발행), `RebirthTree`, 초기화 대상이 전부 템플릿 최상위 키 | `RebirthService`(`Data[key] = deepCopy(Template[key])`), `Modifiers`의 환생 배율·용량·훈련 항목 | 없음 |
| 가챠·패스·개발자 상품 | `StepUp`, `PickSkins`, `Purchases`, `Receipts`, `Pickaxe.build(tier, skin)`, `Modifiers.toolSkin` | `PurchaseService`(`ProcessReceipt`는 **한 곳**, 영수증 ID 기록 뒤 `profile:Save()`), `PolicyService` 캐시, 확률표 모듈(합 100% 검사) | 없음 |
| 분석 | `Analytics` 스텁 3종 | 본문을 `AnalyticsService` 호출로 교체 | — |
| 리더보드·이름표·채팅 태그 | `Rebirths` 속성, `Stats.CoinsEarned` | `LeaderboardService`. CEO 초안은 `RebirthStars`(Script)를 `ServerScriptService`에, `RebirthChatTag`(LocalScript)를 `StarterPlayerScripts`에 **수정 없이** 설치 | 없음 |
| 시즌·퀘스트·출석·도감 | `Season`, `Codex`, `Stats`, `Config.Tutorial` 단계 형식(일일·주간 퀘스트에 재사용) | `QuestService`, `SeasonService`. 출석·플레이타임·코드 필드는 템플릿에 **추가만** | 없음(추가만) |
| 끝없는 심연 | `AbyssBest`, 노드 레코드의 `maxHp`·`weight`·`value`(스폰 때 보정) | `NodeService.spawnAt`에서 층 배율을 곱하는 한 곳, 층 팔레트 | 없음 |
| 저사양 옵션 | `Settings.LowFx`, `NodeFx`의 단일 판정 함수 | `SettingsGui`, `SetSetting` 리모트 | 없음 |
| 대용량 상태 UI | (예약 이름 `GetSnapshot` RemoteFunction) | 펫 보관함 등이 필요할 때 추가 | 없음 |

**리팩터가 필요한 변경은 의도적으로 피했다**: 가방은 합(`Load`/`Value`)을 저장해 심연 보정에 영향받지 않고, `MineTarget`은 노드 하나만 받아 펫 자동 채광은 서버 쪽 로직으로만 추가되며, 모든 플레이어 이동이 `Movement.teleport` 하나를 거쳐 포탈이 속도 검사와 싸우지 않는다.

---

## 16. 위험과 함정

| 항목 | 증상 | 대응 |
|---|---|---|
| WeldConstraint 복제 | 곡괭이 파트가 흩어짐 | 템플릿을 **Model 통째로** `Clone`한 뒤 자식을 Tool로 옮긴다(§9.4) |
| 리스폰 때 Tool 소멸 | 사망 후 곡괭이 없음 | `CharacterService.onCharacter`가 매번 `Pickaxe.give`(StarterPack 안 씀) |
| 속성에 테이블 불가 | `SetAttribute` 에러 | 속성은 숫자·문자열·불리언만. 구조 데이터는 2단계 `GetSnapshot` |
| `CharacterAutoLoads=false` | 사망 후 자동 부활 안 함 | `CharacterService`가 `Died` 뒤 `Players.RespawnTime`(3초)에 `LoadCharacter()` |
| ProfileStore 이중 시작 | 같은 키로 `StartSessionAsync`를 또 부르면 에러 | `loading`/`profiles` 가드(§3.4) |
| `StartSessionAsync` 대기 | 로드 중 퇴장 | `Cancel`과 `PlayerRemoving`이 처리, 로드 뒤 플레이어가 없으면 `EndSession()` |
| 속성·이벤트 도착 순서 | 연출과 숫자가 어긋남 | 속성이 진실, 이벤트는 연출(§3.7) |
| 속성 불필요 갱신 | 네트워크 낭비 | 값이 바뀔 때만 `SetAttribute` |
| CAS와 GUI 클릭 | 상점 버튼 클릭이 채광을 시작 | 엔진이 GUI를 먼저 처리해야 정상이다. 구현 때 T-UI1로 확인하고 `Sink` 우선순위를 조정 |
| `toolanim` 연출 | 기본 `Animate`에서 안 돌 수 있음 | 구현 때 확인, 안 되면 Grip 트윈으로 대체(§5.2) |
| `DevCall` 호출 | `execute_luau`가 BindableFunction을 못 부름 | Step 0 프로브 1, 우편함 방식으로 대체 |
| 서버 루프 안 yield | 타격 지연·멈춤 | 루프 안은 즉시 계산만(§12.6) |
| 스트리밍(3단계에 켤 때) | 화살표 대상이 클라이언트에 없음 | `Merchant`·`Markers`는 이미 `Persistent`, 노드 템플릿은 `ModelStreamingMode=Atomic` |
| 노드 부족 | 입구에서 캘 게 없음 | 스폰 포인트 수 먼저 확인(§6.4) |
| 속도 오탐 | 저사양 폰 랙에서 되돌림 | `SlackStuds`·`MaxSampleGap`을 Config에서 조정, `SpeedFlags` 로그로 판단 |
| 콘텐츠 절벽 | 3~4분 이후 살 게 없음 | §10.4, §17-3 |
| 플레이 슬롯 충돌 | 두 에이전트가 동시에 플레이 | R4: Q 슬롯, PM이 배정 |
| 저장 누락 | Studio 작업물 사라짐 | 단계 종료마다 CEO가 Ctrl+S(R8) |
| 외부 파일 | ProfileStore는 내려받아야 함 | CEO 승인 후 가져오고 `VERSION.txt`에 고정(§3.1) |

---

## 17. 열린 질문 (결정이 필요한 것)

각 항목에 **제안 기본값**을 적었다. 결정이 없으면 기본값으로 진행한다.

| # | 질문 | 제안 기본값 | 결정 |
|---|---|---|---|
| 1 | 상점을 HUD 버튼(어디서나)으로 열까, 존 입구 NPC로 둘까? 기획안은 집 안 상점이고 1주 차엔 집이 없다 | HUD 버튼. 구매는 위치 제한 없음 | PM·CEO |
| 2 | 1주 차 STR·SPD를 0으로 둘까, 기획안의 시작 Lv 1로 둘까? 가득 찬 가방 속도 8.0 대 8.157 | 요청대로 0. 기구 도입 때 Lv 1 기준으로 맞춤 | PM |
| 3 | **콘텐츠 절벽**: 구매 가능한 것을 3~4분에 다 사면 15분 테스트의 나머지가 비는데 어떻게 할까? | `SaveForPortal2`(포탈 2 400코인 잠금 목표)를 켜고, 필요하면 보상 분배·수입을 Config로 조정 | PM·CEO |
| 4 | 튜토리얼 보상 분배(5/10/10/15/25/35 = 100)가 맞는가? 기획안 시간표(가죽 가방 8분)보다 빨라진다 | 합계 100 유지, 분배는 재무 검토 후 Config 수정 | PM·재무 |
| 5 | 노드 파괴 보상은 마지막 타격자에게만 줄까, 기여도로 나눌까? | 마지막 타격자 | PM |
| 6 | `StreamingEnabled`(현재 true)를 1주 차에 끌까? | 끔(코드는 켜도 깨지지 않게 작성) | PM |
| 7 | 서버당 인원은 8명으로 바꾼다(현재 `Players.MaxPlayers`는 60, 문서의 50과도 다름) | Game Settings > Places에서 8 | CEO |
| 8 | 자동 저장 주기를 ProfileStore 기본 300초가 아니라 60초로 바꿔도 되는가? | 60초 | PM |
| 9 | Studio 저장 테스트용으로 CEO가 Studio API 접근을 켜고, Studio 저장소 이름을 `PlayerData_Studio`로 분리해도 되는가? | 승인 | CEO |
| 10 | 모바일 '터치' 입력을 화면 전체 홀드가 아니라 **채광 버튼 홀드**로 정의해도 되는가? (카메라 드래그 충돌) | 채광 버튼 | PM·CEO |
| 11 | ProfileStore 원본을 GitHub에서 내려받아 `vendor/`에 고정해도 되는가? | 승인, 릴리스 태그 고정 | CEO |
| 12 | 가방 '가득' 기준을 '가장 가벼운 돌(1.0kg)이 안 들어갈 때'로 하고, 그보다 무거운 광석은 `TooHeavy`로 안내해도 되는가? | 그대로 | PM |
| 13 | 스윙 연출·효과음 에셋: 내장 `toolanim`·`rbxasset://sounds`로 시작하고 디자인팀이 교체해도 되는가? | 그대로 | 디자인팀 |
| 14 | 사망 시 가방을 유지(패널티 없음)해도 되는가? | 유지 | PM |
| 15 | `ScreenOrientation`을 `LandscapeSensor`로 바꿀까(현재 `Sensor`)? | 가로 권장 | PM |
| 16 | 존 1 스폰 포인트 수(입구 60, 중층 30, 심층 24 이상)를 디자인팀이 맞춰 줄 수 있는가? | 시작 권장치 | 디자인팀 |
| 17 | CEO 초안(★ 이름표·채팅 태그)은 환생이 들어오는 2단계에 설치한다 | 2단계 | CEO |

---

## 부록 A. 스켈레톤 목록 (Step 0 `BuildSkeleton`, 멱등)

`departments/dev/build/BuildSkeleton.luau`(README에 `build/` 폴더 추가 제안)로 `execute_luau`(Edit)에서 한 번 실행한다. 이미 있으면 건너뛰므로 다시 실행해도 안전하다. Script·LocalScript·ModuleScript는 §13 시그니처 스텁(안전한 기본값)과 첫 줄 주석(`-- 경로 [영역] 설명`)으로 만든다.

```lua
-- { 부모 경로, 이름, 클래스 }  (부모는 위쪽 줄에서 먼저 만들어진다)
local SKELETON = {
	-- 서버
	{ "ServerScriptService", "Main", "Script" },
	{ "ServerScriptService", "DevTools", "Script" },
	{ "ServerStorage", "Vendor", "Folder" },
	{ "ServerStorage.Vendor", "ProfileStore", "ModuleScript" },
	{ "ServerStorage", "Services", "Folder" },
	{ "ServerStorage.Services", "ProfileTemplate", "ModuleScript" },
	{ "ServerStorage.Services", "DataService", "ModuleScript" },
	{ "ServerStorage.Services", "CharacterService", "ModuleScript" },
	{ "ServerStorage.Services", "Modifiers", "ModuleScript" },
	{ "ServerStorage.Services", "Analytics", "ModuleScript" },
	{ "ServerStorage.Services", "EconomyService", "ModuleScript" },
	{ "ServerStorage.Services", "BagService", "ModuleScript" },
	{ "ServerStorage.Services", "MovementService", "ModuleScript" },
	{ "ServerStorage.Services", "SellService", "ModuleScript" },
	{ "ServerStorage.Services", "NodeService", "ModuleScript" },
	{ "ServerStorage.Services", "MiningService", "ModuleScript" },
	{ "ServerStorage.Services", "PickaxeService", "ModuleScript" },
	{ "ServerStorage.Services", "ShopService", "ModuleScript" },
	{ "ServerStorage.Services", "TutorialService", "ModuleScript" },
	{ "ServerStorage", "Tests", "Folder" },
	{ "ServerStorage.Tests", "SelfTest", "ModuleScript" },
	{ "ServerStorage.Tests", "DevCommands", "ModuleScript" },
	-- 공용
	{ "ReplicatedStorage", "Shared", "Folder" },
	{ "ReplicatedStorage.Shared", "Config", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "Core", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "Player", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "World", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "Items", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "Tutorial", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Config", "Ui", "ModuleScript" },
	{ "ReplicatedStorage.Shared", "Strings", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Strings", "Hud", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Strings", "World", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Strings", "Items", "ModuleScript" },
	{ "ReplicatedStorage.Shared.Strings", "Tutorial", "ModuleScript" },
	{ "ReplicatedStorage.Shared", "Formulas", "ModuleScript" },
	{ "ReplicatedStorage.Shared", "Net", "ModuleScript" },
	{ "ReplicatedStorage.Shared", "Log", "ModuleScript" },
	{ "ReplicatedStorage.Shared", "UiKit", "ModuleScript" },
	{ "ReplicatedStorage", "Assets", "Folder" },
	{ "ReplicatedStorage.Assets", "Nodes", "Folder" },
	{ "ReplicatedStorage.Assets", "Pickaxes", "Folder" },
	{ "ReplicatedStorage.Assets", "Fx", "Folder" },
	-- 클라이언트
	{ "StarterPlayer.StarterPlayerScripts", "MiningInput", "LocalScript" },
	{ "StarterPlayer.StarterPlayerScripts", "NodeFx", "LocalScript" },
	{ "StarterGui", "HudGui", "ScreenGui" },       { "StarterGui.HudGui", "Main", "LocalScript" },
	{ "StarterGui", "ToastGui", "ScreenGui" },     { "StarterGui.ToastGui", "Main", "LocalScript" },
	{ "StarterGui", "ShopGui", "ScreenGui" },      { "StarterGui.ShopGui", "Main", "LocalScript" },
	{ "StarterGui", "ObjectiveGui", "ScreenGui" }, { "StarterGui.ObjectiveGui", "Main", "LocalScript" },
	-- 맵 계약 폴더(내용은 디자인팀)
	{ "Workspace", "Map", "Folder" },
	{ "Workspace.Map", "Zone1", "Folder" },
}
-- 빌더 개요
-- 1) for 각 행: 부모를 game부터 FindFirstChild로 찾는다. 없으면 error(경로).
-- 2) 이미 같은 이름이 있으면 건너뛴다(멱등).
-- 3) Instance.new(클래스), Name 지정, LuaSourceContainer면 Source에 헤더 주석, ScreenGui면 ResetOnSpawn = false, 마지막에 Parent.
-- 4) Workspace.Map.Zone1에 속성 Zone = 1.
-- 5) 설정: Players.CharacterAutoLoads = false, Workspace.StreamingEnabled = false (§2.8)
-- 6) 끝에 생성/건너뜀 개수를 print.
```

---

## 부록 B. Config 핵심 데이터 (Step 0에서 채울 값)

기획안 v0.1 숫자 그대로다. 곡괭이 16단계·가방 14단계 표는 전부 입력하고, 1주 차 구매 가능 범위는 `Zone ≤ ZoneMax`가 자동으로 정한다.

### B.1 `Config.Core` (영역 A)

```lua
--!strict
local RunService = game:GetService("RunService")
local Core = {}

Core.EnableDev = RunService:IsStudio()                     -- DevTools·DevMineInput 등 개발 전용 기능 스위치(라이브에서는 false)
Core.LogLevel = if RunService:IsStudio() then "Debug" else "Warn"
Core.LogPrefix = "[SMT]"

Core.RemotesFolder = "Remotes"
Core.Remotes = {   -- Type: Event/Function/Unreliable, Dir: C2S/S2C, 토큰 버킷(초당 PerSecond, 최대 Burst). S2C는 제한 없음
	MineTarget   = { Type = "Event",    Dir = "C2S", PerSecond = 12, Burst = 12 },
	ShopBuy      = { Type = "Function", Dir = "C2S", PerSecond = 4,  Burst = 6 },
	MineFeedback = { Type = "Event",    Dir = "S2C" },
	Notify       = { Type = "Event",    Dir = "S2C" },
}
Core.NetLog = { AggregateSeconds = 10, SecurityDropThreshold = 100 }

Core.Attr = {
	-- Player 속성 (서버만 씀)
	DataLoaded = "DataLoaded", Coins = "Coins", BagTier = "BagTier", BagCapacity = "BagCapacity", BagLoad = "BagLoad",
	BagValue = "BagValue", BagFull = "BagFull", SellMult = "SellMult", PickaxeTier = "PickaxeTier", ZoneMax = "ZoneMax",
	Rebirths = "Rebirths", TutorialStep = "TutorialStep", TutorialProgress = "TutorialProgress", SpeedFlags = "SpeedFlags",
	-- 클라이언트 로컬 속성 (서버에 복제되지 않음)
	ShopOpen = "ShopOpen",
	-- 노드 Model 속성
	NodeId = "NodeId", OreId = "OreId", Grade = "Grade", Zone = "Zone", Band = "Band", Hp = "Hp", MaxHp = "MaxHp",
	State = "State", Radius = "Radius", BrokenOneHit = "BrokenOneHit",
	-- Workspace 속성
	DataMode = "DataMode",
}
Core.Tag = { OreSpawn = "OreSpawn", OreNode = "OreNode", Merchant = "Merchant", SellPrompt = "SellPrompt", BandMarker = "BandMarker" }
Core.NodeState = { Alive = "Alive", Broken = "Broken" }
Core.ToolName = "Pickaxe"

Core.Data = {
	StoreName = "PlayerData", StudioStoreSuffix = "_Studio", KeyPrefix = "Player_",
	SchemaVersion = 1, AutoSaveSeconds = 60,
	StudioForceMock = false, ModeOverrideAttr = "SMT_DataMode",       -- ServerScriptService 속성 "Mock"이면 강제 Mock(QA)
	ModeProbeTimeout = 15, ShutdownWait = 25,
}
return Core
```

### B.2 `Config.Player` (영역 B)

```lua
local Player = {}
Player.Start = { Coins = 0, PickaxeTier = 1, BagTier = 1, ZoneMax = 1 }
Player.Movement = {
	BaseWalkSpeed = 16, SpeedBonusMax = 28, SpeedHalf = 100,      -- 16 + 28·SPD/(SPD+100)
	MaxSlowdown = 0.5, StrHalf = 50,                              -- P = 0.5·50/(50+STR)
	Week1Stats = { Str = 0, Spd = 0 },                            -- 1주 차 고정(§7.2, §17-2)
}
Player.Bag = { MinFreeKg = 1.0, Epsilon = 1e-6 }                  -- 가장 가벼운 광석(돌 1.0kg)이 안 들어가면 가득
Player.Sell = { MaxDistance = 16 }
Player.AntiSpeed = { CheckSeconds = 1, Tolerance = 1.2, SlackStuds = 3, GraceSeconds = 3, TeleportGrace = 1.5, MaxSampleGap = 2.5 }
return Player
```

### B.3 `Config.World` (영역 C1)

```lua
local World = {}
World.ImplementedZones = 1
World.Mining = {
	Range = 10, RangeSlack = 2.5, Hysteresis = 2, RetargetHz = 8,
	FirstHitDelay = 0.2, BrokenLinger = 0.4,
	FacingMinDot = 0.2, FacingWeight = 6, DenyNoticeCooldown = 1,
}
World.Grades = { Common = { Respawn = 15 }, Uncommon = { Respawn = 30 }, Rare = { Respawn = 60 } }
World.GradeOrder = { "Common", "Uncommon", "Rare" }
World.Bands = {   -- Distance = 상인에서 평균 거리(스터드, 맵 린트용), Shares = 등급 비율(합 1)
	Entrance = { Distance = 50,  Shares = { Common = 1.00 } },
	Mid      = { Distance = 130, Shares = { Common = 0.60, Uncommon = 0.40 } },
	Deep     = { Distance = 240, Shares = { Common = 0.40, Uncommon = 0.35, Rare = 0.25 } },
}
World.BandOrder = { "Entrance", "Mid", "Deep" }
World.Zones = { [1] = { NameKey = "zone_1", Ores = { Common = "Stone", Uncommon = "Coal", Rare = "Copper" } } }
World.Ores = {    -- 가치(코인) / HP / 무게(kg). 색은 임시이며 디자인팀이 존 팔레트로 확정
	Stone  = { NameKey = "ore_Stone",  Zone = 1, Grade = "Common",   Value = 1, Hp = 8,  Weight = 1.0, Color = Color3.fromRGB(150, 156, 168) },
	Coal   = { NameKey = "ore_Coal",   Zone = 1, Grade = "Uncommon", Value = 3, Hp = 28, Weight = 1.2, Color = Color3.fromRGB(45, 48, 60) },
	Copper = { NameKey = "ore_Copper", Zone = 1, Grade = "Rare",     Value = 8, Hp = 80, Weight = 1.5, Color = Color3.fromRGB(224, 124, 60) },
}
World.Nodes = { FolderName = "Nodes", SpawnPerFrame = 6, Epsilon = 1e-6, MinSpawns = { Entrance = 60, Mid = 30, Deep = 24 } }
World.Fx = { Shards = 8, ShardsOneHit = 16, MaxLiveShards = 60, HpBarHideSeconds = 3 }
return World
```

### B.4 `Config.Items` (영역 D)

```lua
local Items = {}
Items.Pickaxes = {   -- Damage = 1회 데미지, Interval = 스윙 간격(초), Zone = 해금 존
	{ Tier = 1,  NameKey = "pickaxe_1",  Damage = 4,      Interval = 0.50, Price = 0,              Zone = 1 },
	{ Tier = 2,  NameKey = "pickaxe_2",  Damage = 8,      Interval = 0.48, Price = 25,             Zone = 1 },
	{ Tier = 3,  NameKey = "pickaxe_3",  Damage = 15,     Interval = 0.47, Price = 110,            Zone = 2 },
	{ Tier = 4,  NameKey = "pickaxe_4",  Damage = 29,     Interval = 0.45, Price = 460,            Zone = 2 },
	{ Tier = 5,  NameKey = "pickaxe_5",  Damage = 55,     Interval = 0.43, Price = 2_000,          Zone = 3 },
	{ Tier = 6,  NameKey = "pickaxe_6",  Damage = 110,    Interval = 0.42, Price = 8_500,          Zone = 3 },
	{ Tier = 7,  NameKey = "pickaxe_7",  Damage = 200,    Interval = 0.40, Price = 36_000,         Zone = 4 },
	{ Tier = 8,  NameKey = "pickaxe_8",  Damage = 390,    Interval = 0.38, Price = 160_000,        Zone = 4 },
	{ Tier = 9,  NameKey = "pickaxe_9",  Damage = 760,    Interval = 0.37, Price = 670_000,        Zone = 5 },
	{ Tier = 10, NameKey = "pickaxe_10", Damage = 1_400,  Interval = 0.35, Price = 2_900_000,      Zone = 5 },
	{ Tier = 11, NameKey = "pickaxe_11", Damage = 2_700,  Interval = 0.33, Price = 12_000_000,     Zone = 6 },
	{ Tier = 12, NameKey = "pickaxe_12", Damage = 5_200,  Interval = 0.32, Price = 53_000_000,     Zone = 6 },
	{ Tier = 13, NameKey = "pickaxe_13", Damage = 9_800,  Interval = 0.30, Price = 230_000_000,    Zone = 7 },
	{ Tier = 14, NameKey = "pickaxe_14", Damage = 18_000, Interval = 0.28, Price = 980_000_000,    Zone = 7 },
	{ Tier = 15, NameKey = "pickaxe_15", Damage = 35_000, Interval = 0.27, Price = 4_200_000_000,  Zone = 8 },
	{ Tier = 16, NameKey = "pickaxe_16", Damage = 66_000, Interval = 0.25, Price = 18_000_000_000, Zone = 8 },
}
Items.Bags = {       -- Capacity = kg
	{ Tier = 1,  NameKey = "bag_1",  Capacity = 10,  Price = 0,             Zone = 1 },
	{ Tier = 2,  NameKey = "bag_2",  Capacity = 13,  Price = 15,            Zone = 1 },
	{ Tier = 3,  NameKey = "bag_3",  Capacity = 16,  Price = 80,            Zone = 1 },
	{ Tier = 4,  NameKey = "bag_4",  Capacity = 21,  Price = 410,           Zone = 2 },
	{ Tier = 5,  NameKey = "bag_5",  Capacity = 27,  Price = 2_100,         Zone = 2 },
	{ Tier = 6,  NameKey = "bag_6",  Capacity = 34,  Price = 11_000,        Zone = 3 },
	{ Tier = 7,  NameKey = "bag_7",  Capacity = 44,  Price = 58_000,        Zone = 4 },
	{ Tier = 8,  NameKey = "bag_8",  Capacity = 56,  Price = 300_000,       Zone = 4 },
	{ Tier = 9,  NameKey = "bag_9",  Capacity = 72,  Price = 1_600_000,     Zone = 5 },
	{ Tier = 10, NameKey = "bag_10", Capacity = 92,  Price = 8_200_000,     Zone = 5 },
	{ Tier = 11, NameKey = "bag_11", Capacity = 120, Price = 43_000_000,    Zone = 6 },
	{ Tier = 12, NameKey = "bag_12", Capacity = 150, Price = 220_000_000,   Zone = 7 },
	{ Tier = 13, NameKey = "bag_13", Capacity = 190, Price = 1_200_000_000, Zone = 7 },
	{ Tier = 14, NameKey = "bag_14", Capacity = 250, Price = 6_100_000_000, Zone = 8 },
}
return Items
```

### B.5 `Config.Tutorial` (영역 E)

```lua
local Tutorial = {}
Tutorial.RewardTotal = 100                                         -- SelfTest가 활성 단계의 보상 합과 비교
Tutorial.Steps = {
	{ Id = "MineFirst", Kind = "Count", Event = "OreBroken", Need = 1, Reward = 5, TextKey = "obj_mine_first",
	  Arrow = { Tag = "OreNode", Where = { Band = "Entrance", State = "Alive" } } },
	{ Id = "SellFirst", Kind = "Count", Event = "Sold", Need = 1, Reward = 10, TextKey = "obj_sell_first",
	  Arrow = { Tag = "Merchant" } },
	{ Id = "BuyBag2", Kind = "Tier", Track = "BagTier", Need = 2, Reward = 10, TextKey = "obj_buy_bag2", HudHint = "ShopButton" },
	{ Id = "BuyPick2", Kind = "Tier", Track = "PickaxeTier", Need = 2, Reward = 15, TextKey = "obj_buy_pick2", HudHint = "ShopButton" },
	{ Id = "BuyBag3", Kind = "Tier", Track = "BagTier", Need = 3, Reward = 25, TextKey = "obj_buy_bag3", HudHint = "ShopButton" },
	{ Id = "MineCopper", Kind = "Count", Event = "OreBroken", Filter = { OreId = "Copper" }, Need = 1, Reward = 35, TextKey = "obj_mine_copper",
	  Arrow = { Tag = "OreNode", Where = { OreId = "Copper", State = "Alive" }, Fallback = { Tag = "BandMarker", Where = { Band = "Deep" } } } },
	{ Id = "SaveForPortal2", Kind = "Coins", Need = 400, Reward = 0, TextKey = "obj_save_portal2", Enabled = false },   -- §17-3
}
return Tutorial
```

### B.6 `Config.Ui` (영역 U) — 키만 고정, 값은 U가 채운다

```lua
local Ui = {}
Ui.MineButtonSize = UDim2.fromOffset(100, 100)    -- 모바일 엄지용 (최소 100px)
Ui.MinTouch = 44                                  -- 모든 터치 목표 최소 크기(px)
Ui.Colors = { --[[ 배경, 패널, 강조, 경고, 코인, 가방 막대 등 — 디자인 토큰 ]] }
Ui.Fonts = { --[[ 제목, 본문, 숫자 ]] }
Ui.Sounds = { Hit = "", Break = "", BreakOneHit = "", Full = "", Sell = "", Buy = "", Reward = "" }   -- 빈 문자열은 재생 안 함. 디자인팀이 ID를 채운다(임시로 rbxasset://sounds 내장음 사용 가능)
return Ui
```

### B.7 Strings 시드 (1주 차 가시 문구의 키·한/영)

각 영역이 자기 자식에 추가한다. 키 이름은 아래를 기준으로 맞춘다(다른 영역이 참조하기 때문).

| 키 | ko | en | 영역 |
|---|---|---|---|
| `hud_mine` | 채광 | Mine | U |
| `hud_shop` | 상점 | Shop | U |
| `hud_bag_full` | 가방 가득! 상인에게 가요 | Bag full! Go sell | U |
| `hud_dev_mock` | 개발: 저장 안 됨 | DEV: not saved | U |
| `prompt_sell` / `merchant_name` | 판매 / 상인 | Sell / Merchant | U |
| `notify_Sold` | +{Coins} 코인! ({Kg}kg 판매) | +{Coins} coins! (sold {Kg}kg) | U |
| `notify_TutorialReward` | 목표 달성! +{Coins} 코인 | Goal complete! +{Coins} coins | U |
| `notify_bag_empty` | 가방이 비어 있어요 | Your bag is empty | U |
| `kick_load_fail` / `kick_session_end` | 데이터를 불러오지 못했어요. 다시 접속해 주세요 / 저장 세션이 끝났어요. 다시 접속해 주세요 | Couldn't load your data. Please rejoin / Your save session ended. Please rejoin | U(A가 요청) |
| `zone_1` | 초원 채석장 | Meadow Quarry | C1 |
| `ore_Stone` / `ore_Coal` / `ore_Copper` | 돌 / 석탄 / 구리 | Stone / Coal / Copper | C1 |
| `mine_deny_TooHeavy` | 이 광석은 가방에 안 들어가요 | This ore won't fit in your bag | C1 |
| `mine_deny_OutOfRange` | 너무 멀어요 | Too far away | C1 |
| `mine_onehit` | 한 방에 깨졌어요! | One hit! | C1 |
| `pickaxe_1` / `pickaxe_2` | 낡은 곡괭이 / 돌 곡괭이 | Worn Pickaxe / Stone Pickaxe | D |
| `bag_1` / `bag_2` / `bag_3` | 작은 주머니 / 천 가방 / 가죽 가방 | Small Pouch / Cloth Bag / Leather Bag | D |
| `shop_title`, `shop_tab_pickaxe`, `shop_tab_bag`, `shop_buy`, `shop_owned` | 상점, 곡괭이, 가방, 구매, 보유 중 | Shop, Pickaxes, Bags, Buy, Owned | D |
| `shop_locked_zone` | {zone} 해금 필요 | Unlock {zone} first | D |
| `shop_err_NoCoins` / `_Order` / `_Locked` / `_Owned` / `_Invalid` | 코인이 부족해요 / 이전 단계를 먼저 사세요 / 아직 열리지 않은 존의 장비예요 / 이미 가지고 있어요 / 지금은 살 수 없어요 | Not enough coins / Buy the previous tier first / Locked until you unlock the zone / Already owned / Can't buy that right now | D |
| `input_mouse` / `input_touch` / `input_pad` | 마우스 왼쪽 버튼을 꾹 눌러 / 채광 버튼을 꾹 눌러 / R2를 꾹 눌러 | Hold the left mouse button to / Hold the Mine button to / Hold R2 to | E |
| `obj_mine_first` | {input} 돌을 캐 보세요 | {input} mine a rock | E |
| `obj_sell_first` | 상인에게 가서 광석을 팔아요 | Take your ore to the merchant | E |
| `obj_buy_bag2` / `obj_buy_pick2` / `obj_buy_bag3` | 천 가방을 사요 ({price}코인) / 돌 곡괭이를 사요 / 가죽 가방을 사요 | Buy the Cloth Bag / Stone Pickaxe / Leather Bag | E |
| `obj_mine_copper` | 깊은 곳에서 구리를 캐 보세요 | Mine copper in the deep area | E |
| `obj_next_soon` | 다음 포탈은 곧 열려요 | The next portal opens soon | E |
| `obj_save_portal2` | 포탈 2를 열려면 {need}코인을 모아요 ({coins}/{need}) | Save {need} coins to open Portal 2 ({coins}/{need}) | E |

---

## 문서 이력

- 2026-11-09 초안(안 B): 12개 요청 항목 전부, 기획안 v0.1 기준. ProfileStore 동작과 AnalyticsService 시그니처는 공식 문서로 확인했다. Studio는 읽기 전용으로만 점검했다.
