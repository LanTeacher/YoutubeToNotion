# YoutubeToNotion

YouTube 영상을 받아 **기기 안에서** 전사하고, 결과를 Notion 데이터베이스에 정리해 넣는 macOS 앱입니다.

음성 인식과 화자 분리는 [FluidAudio](https://github.com/FluidInference/FluidAudio) 기반 CoreML로 기기 안에서 처리됩니다. 영상 오디오나 전사문이 외부 전사 서버로 전송되지 않으며 API 사용료도 없습니다. 네트워크 통신은 YouTube 다운로드, 초기 AI 모델 다운로드, yt-dlp 업데이트, Notion 업로드에만 사용됩니다.

## 주요 기능

URL을 붙여넣고 **전사 시작**을 누르면 다음 순서로 자동 진행됩니다.

1. **메타데이터 조회** — 제목, 영상 길이, 업로드 날짜, 크리에이터 자막 목록 확인
2. **중복 확인** — YouTube 영상 ID(`youtu.be`, `watch`, `embed`, `shorts`) 기준으로 Notion DB에 이미 등록된 영상인지 확인
3. **자막 우선 사용** — 크리에이터가 직접 등록한 자막(자동 생성 자막 제외)이 있으면 AI 전사 대신 자막을 내려받아 사용 가능 (다운로드 실패 시 자동으로 AI 전사로 전환)
4. **오디오 다운로드 → 로컬 전사** — `yt-dlp`로 오디오를 받아 **Cohere Transcribe 2**로 온디바이스 전사 및 반복 문구 후처리 정리
5. **화자 분리 (선택)** — 2명 이상의 화자가 감지되면 **NVIDIA Nemotron 3 Diarization**으로 `화자 1:`, `화자 2:` 라벨 부여
6. **Notion 업로드** — 영상 임베드, 구분선, 전사문 본문(화자 라벨 볼드 처리, 2,000자 단위 자동 분할)을 업로드하고 DB 속성에 진행 상태와 처리 요약 기록

전사가 진행되는 동안 Notion DB의 `상태` 속성이 `대기 → 다운로드 → 전사 → 완료`(실패 시 `실패`) 순으로 자동 갱신되며, 완료 시 `결과` 속성에 영상 길이와 처리 시간이 기록됩니다.

### 세부 기능

- **기기 RAM 기반 AI 모델 자동 선택** — 첫 실행 시 시스템 메모리(`hw.memsize`)를 감지해 최적 구성을 자동으로 내려받습니다. 기존 구버전(WhisperKit) 모델이 남아 있으면 시작 시 자동 정리합니다.

  | 기기 메모리 | 음성 전사 모델 | 화자 분리 모델 | 총 다운로드 용량 |
  |---|---|---|---|
  | 16GB 미만 (8GB Mac) | Cohere Transcribe 2 Nano (INT8, 약 0.5GB) | Nemotron 3 `c128-split-w8a8` (약 95MB) | 약 0.6GB |
  | 16GB 이상 | Cohere Transcribe 2 (약 4.3GB) | Nemotron 3 `fast128` (약 190MB) | 약 4.5GB |

- **전사 모드 선택**
  - `기본` (`.clean`): 빠른 전사, 추임새·반복 자동 정돈
  - `품질 우선` (`.verbatim`): 원문 그대로 충실하게 전사
- **화자 분리 (최대 8명)** — NVIDIA Nemotron 3 Diarization으로 단어별 타임스탬프와 화자 확률을 정렬해 등장 순서대로 `화자 1:`, `화자 2:` 라벨을 붙입니다. 1-2단어짜리 짧은 오인식 턴은 앞뒤 화자로 병합하며, 단독 화자이거나 화자 분리에 실패하면 일반 전사문으로 자연스럽게 폴백합니다 (설정에서 끌 수 있음).
- **자막 자동 다운로드** — 설정의 **YouTube 자막 → 자막 자동 다운로드**를 켜두고 자막 선택 창에서 언어를 한 번 고르면, 해당 언어 코드가 우선순위 순으로 기억됩니다. 이후 같은 언어의 크리에이터 자막이 있는 영상은 묻지 않고 자동으로 내려받습니다 (설정에서 기억된 언어 개별 삭제·초기화 가능).
- **여러 URL 일괄 처리 (2단계 무중단 큐)** — URL을 한 줄에 하나씩 여러 개 입력(또는 클립보드 **붙여넣기** 버튼으로 추가)하면 큐로 처리합니다.
  - **1단계**: 중복 확인, 자동 기억 언어가 없는 자막 선택, 오류가 발생한 항목은 잠시 보류해 두고 나머지 영상을 멈춤 없이 먼저 완료합니다.
  - **2단계**: 1단계가 끝나면 보류된 항목만 순서대로 모아 띄워 중복 재전사 여부, 자막 언어 선택, 오류 원인 확인 및 즉시 재시도를 한 번에 처리할 수 있습니다.
- **yt-dlp 자동 업데이트** — 앱 번들 내부 바이너리를 건드리면 코드 서명이 깨지므로, 첫 실행 시 `Application Support`로 작업 복사본을 만든 뒤 백그라운드에서 하루 1회(`24시간` 간격) `yt-dlp -U`로 자동 갱신합니다. 업데이트 후 실행 검증에 실패하면 번들 원본으로 자동 복구합니다.
- **반복 문구 후처리** — 전사 결과에서 동일 단어 3회 이상 반복, `and` 연결 반복 구문, 연속 중복 문장을 4단계 정규식 필터로 정리합니다.
- **macOS Liquid Glass 대응** — macOS 26 이상에서는 Liquid Glass 버튼·플로팅 토스트·통합 툴바로 렌더링되며, macOS 14-15에서도 네이티브 스타일로 자연스럽게 동작합니다.

## 요구 사항

- **Apple Silicon Mac (M1 이상)** — Intel Mac은 지원하지 않습니다.
- **macOS 14 (Sonoma) 이상**
- **초기 AI 모델 다운로드 공간**: 약 0.6GB (8GB RAM) 또는 약 4.5GB (16GB+ RAM)
- **음성 전사 지원 언어 (14개)**: 한국어·영어·일본어·중국어·베트남어·아랍어·스페인어·프랑스어·독일어·이탈리아어·포르투갈어·네덜란드어·폴란드어·그리스어 (그 외 언어 영상은 크리에이터 자막 추출로 처리 가능)
- **Notion 계정** (무료 요금제로 전체 기능 사용 가능)

## 설치

[Releases](../../releases)에서 최신 `YoutubeToNotion.dmg`를 받아 여세요. 마운트된 창에서 `YoutubeToNotion.app`을 옆에 있는 `Applications` 아이콘으로 드래그하면 설치됩니다.

### 첫 실행 시 보안 경고가 뜹니다

이 앱은 **Apple 공증(notarization)을 받지 않았습니다.** 그래서 처음 열 때 "확인되지 않은 개발자" 또는 "Apple이 악성 소프트웨어를 검사할 수 없습니다" 경고가 표시됩니다.

여는 방법:

1. 앱을 한 번 실행해 경고가 뜨면 닫습니다.
2. **시스템 설정 → 개인정보 보호 및 보안**으로 이동해 아래로 스크롤합니다.
3. `"YoutubeToNotion을(를) 차단했습니다"` 옆의 **[확인 없이 열기]**를 클릭합니다.
4. 다시 실행하고 **[열기]**를 누르면 이후로는 바로 열립니다.

macOS 14에서는 앱 우클릭 → **[열기]** → **[열기]**로도 열 수 있습니다. 그래도 `"손상되었기 때문에 열 수 없습니다"`가 뜨면 터미널에서 아래 명령을 실행하세요.

```bash
xattr -cr /Applications/YoutubeToNotion.app
```

경고가 염려된다면 [소스에서 직접 빌드](#소스에서-빌드)할 수 있습니다.

## Notion 설정

앱을 처음 실행하고 AI 모델 준비가 끝나면 Notion 설정이 완료될 때까지 자동으로 **설정** 탭이 열립니다. (설정 화면 안에도 **Notion 연동 설정 방법** 접이식 가이드가 포함되어 있습니다.)

### 1. 통합(Integration) 만들기

[notion.so/profile/integrations/internal](https://www.notion.so/profile/integrations/internal)로 이동해 **+ 신규 연결**을 누르세요.

<img src="docs/notion-1-new-integration.png" width="700" alt="Notion 개발자 페이지에서 신규 연결 버튼 위치">

연결 이름을 정하고 **설치 가능 워크스페이스**를 지정한 뒤 **연결 생성하기**를 누릅니다. 지정한 워크스페이스에서만 사용할 수 있으니 데이터베이스를 둘 워크스페이스를 선택하세요.

<img src="docs/notion-2-workspace.png" width="480" alt="신규 연결 생성 — 이름과 워크스페이스 지정">

생성 후 나오는 상세 화면은 닫지 마세요. 4단계에서 **액세스 토큰**을 복사할 때 사용합니다.

### 2. 데이터베이스 만들기

**템플릿을 복제하는 방법을 권장합니다.** 필요한 속성이 이미 맞춰져 있습니다.

> ### → [Youtube to Notion 템플릿 복제하기](https://lanteacher.notion.site/0233a18820b44f5dabd0bd7b6aacd556)
>
> 링크를 열고 우측 상단 **복제(Duplicate)** 를 눌러 1단계에서 지정한 워크스페이스에 넣으세요.

<details>
<summary>직접 만들고 싶다면 (펼치기)</summary>

새 데이터베이스를 만들고 **속성 이름과 타입을 아래와 정확히** 맞춰주세요. 띄어쓰기까지 일치해야 합니다.

| 속성 이름 | 타입 | 비고 |
|---|---|---|
| `이름` | 제목 (Title) | 영상 제목 |
| `URL` | URL | YouTube 영상 링크 (중복 검사 기준) |
| `업로드 날짜` | 날짜 (Date) | YouTube 게시일 |
| `상태` | 선택 (Select) | `대기`, `다운로드`, `전사`, `완료`, `실패` (앱이 자동 생성) |
| `결과` | 텍스트 (Text) | 완료 요약 또는 오류 메시지 |

**`상태`는 반드시 "선택(Select)" 타입이어야 합니다.** Notion 기본 템플릿의 "상태(Status)" 타입은 API로 값을 쓸 수 없습니다.

</details>

설정을 저장할 때 API 키, 연결 권한, 데이터베이스 속성을 함께 검사하며, 누락되거나 이름·타입이 다른 속성이 있으면 어떤 속성을 어떻게 고쳐야 하는지 바로 알려줍니다.

### 3. 통합을 데이터베이스에 연결

DB 페이지 우측 상단 **··· → 연결**에서 1단계에서 만든 통합을 선택하세요.

<img src="docs/notion-4-connect-db.png" width="700" alt="데이터베이스 ··· 메뉴에서 연결 추가">

**이 단계를 빠뜨리면 Notion이 "데이터베이스를 찾을 수 없음(404)"으로 응답합니다. 가장 흔한 설정 실수입니다.**

### 4. 앱에 입력

1단계에서 열어둔 통합 상세 화면에서 **액세스 토큰**(`ntn_...`)을 복사하세요.

<img src="docs/notion-3-token.png" width="700" alt="통합 상세 화면에서 액세스 토큰 복사">

데이터베이스 주소는 DB 페이지의 **··· → 링크 복사**로 얻습니다. URL 전체를 붙여넣으면 32자리 데이터베이스 ID를 자동으로 추출합니다.

API 키와 데이터베이스 URL을 입력하고 **저장**을 누르면 연결과 속성을 검증한 뒤 로컬에만 저장합니다.

## 소스에서 빌드

**Swift 6.2 이상**이 필요합니다.

```bash
git clone https://github.com/LanTeacher/YoutubeToNotion.git
cd YoutubeToNotion
./build.sh
```

`build.sh`는 다음 과정을 한 번에 수행합니다.
1. `arm64` Release 빌드 (`swift build -c release --product YoutubeToNotion --arch arm64`)
2. `.app` 번들 생성 및 `vtool`로 `LC_BUILD_VERSION` SDK 메타데이터 보정 (macOS 26+ Liquid Glass 렌더링 유지)
3. `yt-dlp` 리소스 복사 및 `AppIcon.svg` → `AppIcon.icns` 변환
4. `yt-dlp` 및 `.app` ad-hoc 코드 서명 + 무결성 검증
5. `YoutubeToNotion.dmg` 생성 (`먼저 읽어주세요.txt` 및 `Applications` 링크 포함)

### 개발 실행 및 검증용 CLI 타겟

```bash
# 앱 바로 실행
swift run YoutubeToNotion

# 전사 모드(standard vs quality) 속도·출력 벤치마크
swift run BenchTool "<YouTube URL>"

# 네트워크 없이 로컬 디스크에서 Cohere + Nemotron 3 로드·추론 검증
swift run OfflineProbe "<로컬 오디오 파일 경로>"
```

## 동작 방식

```
YouTube URL
   │
   ├─ yt-dlp ──────────────────── 메타데이터 / 크리에이터 자막 / 오디오 다운로드
   │                               (임시 파일은 처리 완료 후 자동 삭제, 일시 오류 최대 3회 재시도)
   │
   ├─ Cohere Transcribe 2 ─────── CoreML 로컬 전사 (FluidAudio · CPU / Neural Engine)
   │   ├─ RepetitionRemover ───── 반복 단어·문장 4단계 후처리 정리
   │   └─ Nemotron 3 Diarization ── 화자 분리 (선택, CoreML · 최대 8명)
   │
   └─ Notion API ──────────────── 페이지 생성 + 임베드·전사문 업로드 + 상태/결과 갱신
```

### 로컬 파일 저장 위치

| 구성 | 위치 |
|---|---|
| 설정 파일 | `~/Library/Application Support/YoutubeToNotion/config.json` |
| AI 모델 (Cohere / Nemotron 3) | `~/Library/Application Support/YoutubeToNotion/models/` |
| yt-dlp 작업 복사본 (자동 업데이트 대상) | `~/Library/Application Support/YoutubeToNotion/bin/yt-dlp` |
| 임시 오디오·자막 작업 폴더 | `~/Library/Application Support/YoutubeToNotion/temp/` |

앱을 완전히 제거하려면 `/Applications/YoutubeToNotion.app`과 `~/Library/Application Support/YoutubeToNotion/` 폴더를 삭제하면 됩니다.

### 개인정보

- 오디오와 전사문은 기기를 벗어나지 않으며 전사·화자 분리는 전부 로컬 CoreML로 처리됩니다.
- 임시로 다운로드된 오디오·자막 파일은 처리가 끝나면 즉시 삭제됩니다.
- Notion 통합 시크릿과 DB 정보는 **오직 위 `config.json`에만, 로컬에만** 저장되며 다른 서버로 전송되지 않습니다.
  - 다만 macOS Keychain이 아닌 **평문 JSON**으로 저장되므로 `config.json` 파일이나 해당 파일이 포함된 백업(Time Machine 등)을 타인과 공유하지 마세요.
- 앱이 외부와 통신하는 대상은 YouTube(`yt-dlp`), Hugging Face(초기 모델 다운로드), GitHub(`yt-dlp` 자동 업데이트), Notion API뿐이며 분석·텔레메트리는 수집하지 않습니다.

## 알려진 한계

- 로그인이 필요한 영상(비공개·연령 제한·멤버십)과 아직 공개되지 않은 최초 공개/라이브 예정 영상은 처리할 수 없습니다.
- Intel Mac은 지원하지 않습니다 (Apple Silicon 전용).
- Apple 공증을 받지 않아 첫 실행 시 수동 보안 승인이 필요합니다.
- Notion 데이터베이스 속성 이름이 한국어(`이름`, `URL`, `업로드 날짜`, `상태`, `결과`)로 고정되어 있습니다.

## 포함된 소프트웨어

| 프로젝트 | 라이선스 | 용도 |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Unlicense | YouTube 메타데이터·자막·오디오 다운로드 (바이너리 번들 포함) |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | MIT | CoreML 로컬 전사 및 화자 분리 SDK |
| [Cohere Transcribe 2 / 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) (CoreML 변환본) | Apache 2.0 | 온디바이스 음성 인식 모델 |
| [NVIDIA Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) (CoreML 변환본) | OpenMDW-1.1 | 온디바이스 화자 분리 모델 |

`YoutubeToNotion/Resources/Binaries/yt-dlp`는 [yt-dlp 공식 릴리스](https://github.com/yt-dlp/yt-dlp/releases)의 `yt-dlp_macos` 바이너리입니다. 앱은 이 번들본을 `Application Support`로 복사한 뒤 복사본만 하루 1회 자동 업데이트합니다(번들 내부 파일을 직접 수정하면 앱 코드 서명이 깨지기 때문입니다).

## 라이선스

[MIT](LICENSE)
