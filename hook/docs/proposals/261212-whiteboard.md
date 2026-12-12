> **검토할 것:** hook만 Whiteboard로 바꾸는 데서 그치지 말고, visual-explainer(VE)를 아예 버리고 Whiteboard로 옮기는 안도 함께 따져 본다.

# 제3자 모델이 별도로 Whiteboard를 작성하는 방법 — ve-hook 방식 검토

**결론:**
- **Upstream(devdotfast/whiteboard)에 턴 종료 자동 작성, hook 작성, 백그라운드 작성 기능은 없습니다.** 배치(batch) 작성은 제거됐고 서버는 대화형 작성만 합니다. 가장 가까운 기능은 사용자가 앱 안에서 질문하는 **Ask**뿐입니다.
- **CLI만으로 작성은 가능합니다.** `whiteboard api <tool> '<json>'`은 서버가 광고하는 도구 카탈로그의 어떤 도구든 호출하는 범용 클라이언트이며, `session_create`·`session_edit`도 포함됩니다. MCP가 없어도 됩니다.
- **ve-hook 방식은 그대로 만들 수 있습니다.** Claude Code Stop hook이 턴마다 싼 모델을 따로 실행해 보드를 작성하게 하는 구조는, 기존 `hook/explain.sh`의 골격을 재사용하고 "페이지 쓰기 도구"만 Whiteboard 도구(MCP 또는 CLI api)로 바꾸면 됩니다. 최소 구성은 기존 pi 러너를 유지하는 안입니다.

이 문서는 읽기 전용 조사입니다. 설치·설정 변경·보드 생성·hook 등록은 하지 않았습니다. `whiteboard connect --detect`와 `whiteboard api tools` 목록 조회만 실행했습니다(둘 다 읽기 전용임을 코드로 먼저 확인). 사실마다 출처를 달았고, 못 확인한 것은 **미확인**입니다.

## 1. Upstream에 이미 있는 기능

| 기능 | 유무 | 근거 |
|---|---|---|
| 턴 종료 시 자동 작성 | 없음 | 코드 검색에서 자동 작성 패턴 0건. 배치 작성은 제거됨: "`--authoring-mode` was removed with batch authoring; the server always authors interactively" [출처: `packages/review/src/cli-runner.ts`, `server/headless-host.test.ts`] |
| 그리기용 hook | 없음 | 문서(`docs/*.md`)에서 hook 언급 0건. 있는 hook은 trace 수집용뿐입니다(아래) |
| 백그라운드 작성 | 없음 | headless 서버(`whiteboard server start`)는 작성 주체가 아니라 서버만 띄웁니다. 작성은 세션마다 에이전트가 대화형으로 합니다 |
| trace hook | 있음 (작성 아님) | `installHarnessHooks`가 에이전트에 세션 기록 hook을 설치하는데, 목적은 "이 코드가 왜 있는지" 추적(trace-archaeology) 자료 수집이지 보드 작성이 아닙니다 [출처: `packages/trace-core/src/agent-trace-hooks.ts`, `packages/review/src/cli-install.ts`] |
| Ask | 있음 | 앱 안에서 리뷰를 질문하면 설치된 에이전트 CLI를 대신 실행해 답합니다 [출처: `docs/connect-your-agent.md`의 Ask 절] |
| `whiteboard connect` | 있음 | 대상 7개: claude, codex, cursor, opencode, pi, omp, copilot [출처: `packages/review/src/install.ts`의 `ALL_INSTALL_TARGETS`, connect-your-agent.md] |

### Ask가 도는 방식

| 항목 | 내용 | 출처 |
|---|---|---|
| 대상 에이전트 | Claude Code, Codex, Cursor(`cursor-agent`), OpenCode, Pi | connect-your-agent.md Ask 절; `packages/review/src/ask/agents.ts` |
| 실행 방식 | Whiteboard 서버가 각 에이전트 CLI를 ACP(Agent Client Protocol) 서브프로세스로 띄우고, 세션에 MCP 서버를 주입하거나, 못하면 에이전트 셸에서 `whiteboard api` CLI를 쓰게 합니다 | `ask/agents.ts`의 `spawn`, `ask/threads.ts`의 `reach()` (kind가 `"mcp"` 또는 `"cli"`) |
| 로그인 | 각 CLI의 기존 로그인 사용 (`claude auth login`, `codex login`, `cursor-agent login`, `opencode auth login`, pi) | `ask/agents.ts`의 `signIn` 필드 |
| 모델 선택 | 에이전트가 ACP config option으로 모델 목록을 제공할 때만 선택 가능하고, 질문마다 모델·노력을 바꿀 수도 있습니다. 제공하지 않으면 그 에이전트의 기본 모델을 씁니다 | `ask/thread.ts` ("The model and effort to answer with, when the agent offers them", 모델을 먼저 고르는 로직), `ask/threads.ts` (주어진 모델이 목록에 있을 때만 적용) |
| 성격 | 자동이 아닙니다. 사용자가 앱에서 질문을 입력해야 도고, 답변이 목적입니다. 턴 종료마다 자동으로 보드를 그리지는 않습니다 | connect-your-agent.md Ask 절 |

즉 Ask는 "앱에서 질문하면 내 에이전트 CLI가 답한다"이고, ve-hook 방식의 "메인 에이전트 턴이 끝날 때마다 싼 모델이 알아서 보드를 그린다"는 공백은 upstream에 없습니다.

## 2. 이 기계의 다른 에이전트로 그리는 방법

현재 상태: Windows 데스크톱 앱 + Remote Hosts로 WSL에 리뷰 서버가 돌고 있고(버전 0.5.2, `~/.dev` state), Claude Code는 MCP plugin으로 연결돼 있습니다. `whiteboard connect --detect` 실행 결과(읽기 전용 확인 후 실행): Claude Code connected, Codex/OpenCode/Pi/Copilot CLI는 found이나 not connected, omp는 찾지 못함. [출처: 이 기계에서 `whiteboard connect --detect` 출력] muse와 agy는 공식 대상 목록에 없어 detect 결과에 나오지 않습니다.

| 에이전트 | 연결 방법 | 이 기계 상태 | 출처 |
|---|---|---|---|
| pi 1.10.0 | `pi mcp add whiteboard -- sh -c 'exec "$HOME/.local/bin/whiteboard" mcp'` (공식 connect 단계가 만드는 명령 형태) | found, not connected | `pi mcp --help` (add 문법, `~/.pi/agent/mcp.json`), `connect-prompts.ts`의 pi 분기 (args: `mcp add whiteboard -- <launch>`) |
| opencode v2.5.1 | `opencode mcp add whiteboard --global -- sh -c 'exec "$HOME/.local/bin/whiteboard" mcp'` | found, not connected | `opencode mcp add --help` (`--global` 플래그), connect-your-agent.md의 OpenCode v2 절과 동일 문법 |
| muse | `muse mcp add whiteboard --user -- "$HOME/.local/bin/whiteboard" mcp` (stdio 서버 추가 문법) | `muse mcp list` → "no MCP servers" | `muse mcp --help` (add 문법: `muse mcp add <name> [--user\|--project] -- <command> [args]...`, 서버는 settings.json의 `mcpServers`에 저장) |
| agy | `agy mcp add whiteboard "$HOME/.local/bin/whiteboard" mcp` (stdio 기본값) | MCP 관리 명령 있음 | `agy mcp add --help` (Usage: `agy mcp add [flags] <name> <commandOrUrl> [args...]`, 플래그는 이름 앞) |
| Codex / Copilot CLI / omp | 공식 plugin·파일 병합 (Codex `codex plugin add whiteboard@devfast`, Copilot `copilot plugin install whiteboard@devfast`, omp는 `~/.omp/agent/mcp.json` 병합) | found, not connected (omp는 미발견) | connect-your-agent.md, `--detect` 출력 |

`muse exec`로 머리스(headless) 실행할 때 위 MCP 서버가 자동으로 로드되는지는 **미확인**입니다. `muse exec --help`에 MCP 관련 플래그는 없었고, 로드 여부는 실행으로 검증하지 않았습니다(설정이 필요하므로 범위 밖). 다만 아래 CLI 경로가 있어 MCP 로드 여부에 의존하지 않는 설계가 가능합니다.

### MCP 없이 `whiteboard api` CLI만으로 그리는가 — 가능합니다

| 근거 | 내용 | 출처 |
|---|---|---|
| 범용 디스패치 | `whiteboard api <tool-name> '<json>'`은 서버의 `/authoring` 카탈로그에서 도구 이름으로 찾아 그대로 호출합니다. 모르는 이름이면 "Unknown review tool: …. Use whiteboard api tools." 오류입니다 | `packages/review/src/review-api/agent-cli.ts` (도구 조회와 `callPublicTool` 호출) |
| 도구 목록의 동일성 | CLI 도움말이 "`whiteboard mcp` (stdio MCP adapter; Desktop or whiteboard server start must be running)"와 api 형태를 나란히 안내하고, `cli.ts` 주석도 "api and mcp are thin HTTP clients whose tool catalog comes from the server"라고 합니다 | `agent-cli.ts` 도움말 문자열, `packages/review/src/cli.ts` |
| Upstream의 CLI 폴백 | Ask는 모델이 MCP를 못 받는 에이전트에게 셸에서 CLI를 쓰게 합니다 ("else the CLI from its shell") | `ask/threads.ts`의 `reach()` |
| 실측 (읽기 전용) | 이 기계에서 `whiteboard api tools`가 `session_create`, `session_edit`를 포함한 카탈로그를 반환했고, `session_create`의 스키마(대상 종류 project/worktree/commits/pullRequest)까지 조회됐습니다. 보드는 생성하지 않았습니다 | 이 기계 실행 출력 (2026-12-12) |

작성 순서(두 경로 공통): `session_get_instructions`로 지침을 받고 → 필요하면 `session_capabilities` 확인 → `session_create`로 보드 생성 → `session_activity_begin` → `session_edit` 반복 → `session_get` 되읽기 → `session_activity_end`. [출처: 기존 조사 skill-detail.md 3절, `packages/review/instructions/authoring.md`] CLI 경로에서는 각 도구 호출을 `whiteboard api <tool> '<json>'` 셸 명령으로 바꿉니다. 서버가 꺼져 있으면 CLI는 "Whiteboard server is not ready… Run whiteboard server start…" 오류를 냅니다. [출처: `server-discovery.ts`의 `serverNotReady`]

주의: 서버가 내려주는 지침 본문은 MCP 도구 이름을 전제로 쓰입니다. CLI만 쓰는 실행자에게는 "도구 호출 = 해당 이름의 `whiteboard api` 호출"이라는 대응표를 러너의 contract에 명시해야 합니다. 이 대응이 지침 본문에 적혀 있는지는 **미확인**입니다(`packages/review/instructions/`에서 `whiteboard api` 문자열 검색 0건).

## 3. ve-hook 방식 설계안

### 현재 ve-hook의 구조 (재사용 기준점)

Claude Code의 Stop hook(`hook/explain.sh`)이 턴 종료 JSON(`last_assistant_message`, `transcript_path`, `cwd`, `session_id`)을 받아 저장하고 백그라운드로 분리(detach)한 뒤, transcript에서 마지막 실제 사용자 프롬프트를 뽑고, 무료 필터(5자 미만·슬래시 명령)를 거쳐, 비밀값 마스킹 후 세션별 append-only 로그에 flock으로 붙입니다. 그다음 `models` 파일의 각 줄(태그·모델·선택 러너)을 병렬로 실행하는데, 기본 러너는 pi(전용 프로필 `--agent-dir pi-agent`, `--no-extensions`, 도구 `write`만)이고 `hook/agy.sh` 같은 러너 어댑터로 다른 CLI를 끼울 수 있습니다. 모델은 페이지를 쓰거나 `SKIP`으로 답하고, 스크립트가 렌더링·시각 검사를 하고 1회 수리 라운드를 거칩니다. 메인 에이전트는 토큰을 쓰지 않습니다. [출처: `hook/README.md`, `hook/explain.sh`, 라이브 설정 `~/.claude/settings.json`의 `hooks.Stop`, 데이터 디렉터리의 `models` 파일]

라이브 모델 줄은 `ember-m`(meta/muse-ember-1.1:medium, pi 경유), `ds4.1f-off`(DeepSeek thinking off), `m4-l`(MiniMax-M4:low)입니다. [출처: `~/.local/state/visual-explainer-hook/models`]
### 재사용할 부분과 바꿀 부분

| ve-hook 요소 | Whiteboard 판 대응 | 비고 |
|---|---|---|
| Stop hook 진입부 (stdin 저장, `setsid -f` 분리, exit 0) | 그대로 재사용 | 메인 에이전트는 기다리지 않음 |
| transcript 파싱 (마지막 프롬프트, compact 처리, queued_command) | 그대로 재사용 | 로그 문맥을 싼 모델이 읽는 구조 유지 |
| 무료 필터 + 마스킹 + 세션 로그 flock append | 그대로 재사용 | 로그는 싼 모델의 문맥 원본 |
| `models` 파일 줄 + 병렬 실행 + usage 기록 | 골격 재사용, 단 기본 1줄만 | 병렬 다모델은 보드 비교용이므로 기본 끔 (아래 위험 참조) |
| 러너 어댑터 패턴 (`agy.sh`가 pi 호출을 agy로 번역) | `muse.sh` 러너를 같은 패턴으로 작성 가능 (선택) | 이미 pi 러너가 있으니 필수는 아님 |
| contract.md (시스템 프롬프트 교체) | 새 contract 작성 필요 | Whiteboard 지침을 먼저 부르고, 그릴 가치가 없으면 도구 호출 없이 SKIP, 그리기 순서와 CLI 대응표 명시 |
| 도구 `write` (+수리 라운드 `edit`) | **교체 필요**: MCP `session_*` 도구 또는 bash의 `whiteboard api` | 이 설계의 핵심 분기 (아래 표) |
| 렌더링 + 시각 검사 + 수리 라운드 | 교체: `session_get` 되읽기로 검증 | 빈 보드·모순 확인 후 같은 세션에서 `session_edit` 수리 1회 |
| 페이지 열기 (`xdg-open`) | 불필요 | 보드는 생성 즉시 데스크톱 앱에 열림 |
| `→ page:` 마커 | `→ board: <id>` 마커로 교체 | 세션 로그가 보드 id를 기억해 다음 턴이 같은 보드를 갱신 |
| sandbox (bwrap, fail-closed) | 그대로 재사용 권장 | 단 MCP 경로는 loopback 접속이 필요해 네트워크 네임스페이스 차단은 불가 |

### 도구 채널 선택지

| | A안: MCP (pi 러너 유지) | B안: bash + `whiteboard api` |
|---|---|---|
| 구성 | explain.sh의 pi 호출은 그대로 두고, hook 전용 pi 프로필(`pi-agent/`)의 `mcp.json`에 whiteboard 서버 등록. 모델이 `session_*` 도구를 직접 호출 | 러너에 bash 도구를 열고, contract가 `whiteboard api <tool> '<json>'` 호출만 허용. `muse exec` 러너에도 그대로 적용 가능 |
| 장점 | 도구 이름이 지침 본문과 1:1. 파일 도구 전면 금지 유지. agy.sh 같은 어댑터 불필요 | upstream Ask가 이미 쓰는 폴백 방식과 동일하다는 검증된 형태. `muse exec`의 MCP 로드 여부와 무관 |
| 단점·미확인 | pi에서 `--tools write` 제한과 MCP 도구가 어떻게 공존하는지 **미확인**. 프로필에 MCP를 넣으면 이전 턴 세션에도 도구 목록이 매번 실릴 수 있음 | bash는 만능 도구라 로그 주입(프롬프트에 적힌 명령 실행) 위험이 커짐. bwrap 격리는 여전히 적용되지만 loopback 서버 호출은 열려 있어야 함 |

권장: A안으로 시작하되, pi의 MCP 도구 노출이 막혀 있으면 B안으로 전환. 둘 다 ve-hook의 로그·필터·분리 골격은 공통입니다.

### 보드 단위 설계 (권장: 세션당 보드 1개)

| 방안 | 내용 | 문제 |
|---|---|---|
| 세션당 보드 1개 (권장) | 첫 작성 턴에 `session_create` (대상이 필요하면 worktree 또는 project), 보드 id를 로그 마커에 기록. 이후 턴은 `session_activity_begin` → `session_edit` → `session_get` → `session_activity_end`로 같은 보드 갱신 | 한 세션의 작업이 보드 하나로 쌓임. 대상이 worktree이면 기준 브랜치 대비 전체 변경이 함께 보임 |
| 턴당 보드 1개 | VE 페이지처럼 매 턴 새로 생성 | 보드 난립. 같은 변경을 여러 보드가 겹쳐 보여 탐색 비용 증가 |

`session_create`가 같은 대상에 대해 기존 보드를 재사용하는지는 worktree 대상에서 **미확인**입니다(스키마 설명의 재사용 언급은 pullRequest 대상 기준). [출처: `whiteboard api tools session_create` 출력] 그래서 id를 로그에 명시 기록하는 쪽이 확실합니다.

### 위험과 제한

| 위험 | 내용 |
|---|---|
| 동시 작성 충돌 | 두 Claude 세션이 같은 저장소에서 돌면 세션별 보드는 분리되지만, 같은 worktree를 대상으로 하므로 보드들이 서로 겹칩니다. 한 세션 안에서도 병렬 모델 줄을 켜면 보드가 갈립니다(기본 1줄 권장 이유) |
| 비용 | 싼 모델이라도 매 턴 로그 전체(세션 시작 또는 마지막 compact부터)와 `session_get_instructions` 응답을 읽습니다. ve-hook 실측 로그 문맥은 약 43k 토큰 수준이었고 [출처: `hook/README.md` Mechanics], Whiteboard 지침 페이로드가 추가됩니다. SKIP 결정은 지침을 부르기 전에 contract에서 먼저 하도록 순서를 정해야 합니다 |
| 보드 난립 | 필터를 통과한 모든 턴이 그리면 세션마다 보드 1개로 억제해도, 짧은 세션이 많으면 홈 목록이 늘어납니다. 무료 필터 + 모델 SKIP에 더해 "파일 변경이 실제로 있었는가"를 hook이 transcript에서 판단하는 2차 필터를 권장합니다 |
| 서버 부재 | Remote Hosts 서버가 죽으면 도구 호출이 `serverNotReady`로 실패합니다. hook은 로그만 남기고 종료해야 메인 에이전트 흐름에 영향이 없습니다(기존 분리 구조가 이미 그렇게 동작) |
| 지침 신뢰 | 지침은 서버가 실시간으로 내려주며 앱 버전에 따라 바뀝니다. 싼 모델이 그대로 따르므로, 잘못된 지침이 오면 싼 모델이 오작동할 수 있습니다. 기존 스킬 조사와 같은 신뢰 경계입니다 |
| 품질 미확인 | 싼 모델이 Whiteboard 작성 지침을 어느 정도 따르는지는 시험 전 **미확인**입니다. VE 페이지는 검증된 사례(`models` 파일의 운용 기록)지만 보드 작성은 다릅니다 |
| 모델 공급 변동 | 공급자 요금제가 바뀌거나 끝나면 `models` 파일의 해당 줄만 교체하면 됩니다 |

### 최소 구성안 요약

1. `explain.sh` 골격 복사본(새 hook 스크립트): Stop hook → 분리 → transcript 파싱 → 무료 필터 → 마스킹 → 세션 로그 append. `models` 파일은 1줄(`ember-m` 상당의 싼 모델, pi 러너 기본값).
2. 새 `contract.md`: "로그 마지막 항목만 판단하라. 그릴 변경이 없으면 도구 없이 `SKIP`만 답하라. 그리려면 먼저 `session_get_instructions`를 부르고, 로그 마커에 적힌 보드 id가 있으면 그 보드를 갱신하고, 없으면 `session_create` 후 id를 기록하라. 마지막에 `session_get`으로 되읽고 `session_activity_end`로 끝내라." CLI 폴백 시 도구↔`whiteboard api` 대응표 포함.
3. 도구 채널: pi 전용 프로필에 whiteboard MCP 등록(A안)부터 시험. 안 되면 bash+api(B안).
4. 검증 라운드: VE의 렌더 검사 대신 `session_get` 되읽기 결과를 스크립트가 보고, 비어 있으면 1회 수리 프롬프트를 같은 세션에 보냅니다.
5. 등록: `~/.claude/settings.json`의 Stop hook에 한 줄 추가(사용자 승인 후). 끄는 방법은 기존 ve-hook과 같게 항목 제거입니다.

## 미확인

- `muse exec`가 사용자 MCP 서버를 자동으로 로드하는지, pi의 `--tools` 제한이 MCP 도구와 공존하는지.
- 싼 모델(ember medium 등)이 Whiteboard 작성 지침을 실제로 따라 보드를 완성하는지.
- `session_create`의 worktree 대상 재사용 여부(기존 보드 반환 여부).
- 서버 지침 본문에 CLI 대응표가 있는지(`whiteboard api` 문자열 검색 0건으로, 없음으로 보이나 지침은 서버가 조립하므로 렌더링 결과는 미확인).
- Ask에서 모델 선택 UI가 실제로 어떤 에이전트에서 동작하는지(코드상 ACP 제공 시에만 가능).
