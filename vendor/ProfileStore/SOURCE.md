# ProfileStore 반입 기록

플레이어 데이터 저장에 쓰는 외부 라이브러리다. 원본을 고치지 않고 그대로 둔다.

| 항목 | 값 |
|---|---|
| 원본 | https://github.com/MadStudioRoblox/ProfileStore (공식, 작성자 loleris / MAD STUDIO) |
| 커밋 | `45c9847cbcf1fc260369c50eb335aba7c35aecdd` (2025-07-31, main 브랜치 최신) |
| 라이선스 | Apache-2.0 (`LICENSE` 원문 동봉) |
| 받은 날 | 2026-11-09, CEO 승인 후 `gh api`로 받음 |

## 파일과 무결성

| 파일 | 크기(바이트) | git blob SHA (GitHub 트리와 일치 확인) | SHA-256 |
|---|---|---|---|
| `ProfileStore.luau` | 64,654 | `5b196af86a1eafa2ad5e94ef9398c483e87704ed` | `ad43737203688b8e88cab34ebe8c483000c157e53bfb41e35f1b49ee89d0c95f` |
| `LICENSE` | 11,357 | `261eeb9e9f8b2b4b0d119366dda99c6fd7d35c64` | `c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4` |

해시는 받은 그대로(LF 줄바꿈)의 값이다. 이 레포의 `.gitattributes`가 LF를 유지한다.

## 왜 이 원본인가

기획안의 링크(ISFOR1/ProfileStore)는 포크다. 회사 결정(2026-11-09)으로 원본인 MadStudioRoblox/ProfileStore를 쓴다.

## 반입 때 점검한 것 (PM, 2026-11-09)

- 쓰는 서비스: DataStoreService, MessagingService(세션 잠금 알림), RunService, HttpService(`GenerateGUID`만 쓰고 외부 요청은 하지 않는다)
- `require(`는 주석 한 곳뿐이다. `loadstring`, `getfenv`/`setfenv`, `InsertService`, 에셋 로드, 텔레포트, 결제 API는 없다.
- 정보보안팀의 공급망 점검(경제·공급망 무결성)은 구현 1단계 보안 검토에서 이어서 한다.

## Studio에 넣는 법

`ProfileStore.luau` 내용을 그대로 ModuleScript `ProfileStore`의 Source로 넣는다. 위치는 1주 차 구현 계획(`hq` 레포 `docs/plans/phase1-plan.md`)이 정한다. 서버 전용 위치여야 한다(ServerScriptService 또는 ServerStorage 아래).

## Apache-2.0 의무

- `LICENSE` 원문을 함께 둔다(이 폴더).
- 원본을 고치면 고친 파일에 변경 사실을 적는다. 지금은 고치지 않았다.
- 원본 레포에는 NOTICE 파일이 없다.

## 업데이트

새 커밋으로 올릴 때는 같은 방식으로 받아서 위 표의 커밋·크기·해시를 바꾸고, 바뀐 내용을 정보보안팀이 다시 점검한다.
