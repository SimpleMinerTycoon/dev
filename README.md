# SimpleMinerTycoon · 개발팀 (dev)

Roblox 게임 코드(Luau) 레포. 코드는 Roblox Studio 안에서 작성하고, 바뀐 스크립트를 이 레포의 같은 경로로 미러한다. Rojo는 아직 쓰지 않는다.

## 역할

- 서버 판정(채광, 이동속도, 판매, 구매, 결제), 데이터 저장(ProfileStore), 클라이언트 입력과 연출 연결
- 숫자는 모두 `Config` 모듈에서 읽는다. 숫자의 원본은 본사 레포(`hq`)의 기획안이다.
- 바꾼 뒤에는 Studio 플레이테스트로 동작과 Output 오류를 확인한다.

## 폴더

| 폴더 | Studio 위치 |
|---|---|
| `src/ServerScriptService/` | ServerScriptService |
| `src/ServerStorage/` | ServerStorage (서버 전용 모듈) |
| `src/ReplicatedStorage/` | ReplicatedStorage (공용 모듈, Config, Remotes) |
| `src/StarterPlayer/StarterPlayerScripts/` | StarterPlayer.StarterPlayerScripts |
| `src/StarterGui/` | StarterGui (UI 스크립트) |
| `vendor/` | 외부 라이브러리 원본과 라이선스 (예: ProfileStore, Apache-2.0) |
| `docs/` | 기술 설계, 작업 계획, 테스트 기록 |
| `tools/` | 개발 도구(파이썬 `-I`). `config_chunk.py`: Config 분할·줄 대조·Studio 조각 출력(`docs/config-notes.md` 9절) |

파일 이름 규칙: `이름.server.luau`(Script), `이름.client.luau`(LocalScript), `이름.luau`(ModuleScript). 폴더 구조는 Studio 계층과 똑같이 맞춘다.

## 모델

개발 작업은 Sonnet 5.5 최대 추론으로 하고, 총괄 PM(Opus 5.5 최대 추론)이 작업을 나눠 주고 검수한다.
