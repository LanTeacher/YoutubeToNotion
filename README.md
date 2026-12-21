# YoutubeToNotion

YouTube 영상을 받아 **기기 안에서** 전사하고, 결과를 Notion 데이터베이스에 정리해 넣는 macOS 앱입니다.

음성 인식은 CoreML로 기기 안에서 돌아갑니다 (CPU·GPU·Neural Engine을 상황에 따라 나눠 씀). 영상 내용이 외부 전사 서비스로 나가지 않고, API 사용료도 없습니다. 네트워크로 나가는 것은 YouTube 다운로드와 Notion 업로드뿐입니다.

<p align="center">
  <img src="docs/screenshot-transcribe.png" width="380" alt="전사 화면 — YouTube URL 입력">
  &nbsp;
  <img src="docs/screenshot-settings.png" width="380" alt="설정 화면 — Notion 연결 및 전사 옵션">
</p>

## 무엇을 하나요

URL을 붙여넣으면 나머지는 알아서 진행됩니다.

1. **메타데이터 조회** — 제목, 업로드 날짜, 자막 유무
2. **중복 확인** — 같은 영상이 이미 DB에 있으면 알려줍니다
3. **자막 우선 사용** — 크리에이터가 직접 올린 자막(자동 생성 자막 제외)이 해당 언어로 있으면, 전사 대신 그걸 쓸지 물어봅니다 (설정에서 선호 언어를 등록하면 묻지 않고 자동으로 사용합니다)
4. **오디오 다운로드 → 전사** — Cohere Transcribe 2 모델로 로컬 처리 (한국어·영어·일본어·중국어 등 14개 주요 언어 지원)
5. **Notion 업로드** — 영상 임베드 + 전사문, 진행 상태를 속성에 기록

여러 URL을 한 줄에 하나씩 붙여넣으면 큐에 쌓여 순서대로 처리됩니다. 전사가 진행되는 동안 연결된 Notion DB의 `상태` 속성이 `대기 → 다운로드 → 전사 → 완료`(실패 시 `실패`) 순으로 자동으로 바뀝니다.

### 그 외

- **화자 분리** — 인터뷰·대담 영상에서 NVIDIA Nemotron 3 Diarization(최대 8명)으로 `화자 1:`, `화자 2:` 라벨을 붙입니다 (설정에서 끌 수 있음)
- **전사 모드 정돈** — `기본` 모드에서는 추임새와 반복을 자동으로 정돈하고, `품질 우선` 모드에서는 원문 그대로 전사합니다
- **모델 자동 선택** — 기기 RAM에 맞춰 8GB Mac에는 Nano(약 0.6GB), 16GB+ Mac에는 고품질 2B(약 4.5GB) 구성을 자동으로 내려받습니다
- **yt-dlp 자동 업데이트** — YouTube 변경으로 다운로드가 깨지지 않도록 하루 한 번 갱신합니다
- **오류 확인 및 재시도** — 큐 처리 중 실패한 항목의 원인을 모아 보고 바로 다시 시도할 수 있습니다

## 요구 사항

- **Apple Silicon Mac (M1 이상).** Intel Mac은 지원하지 않습니다
- macOS 14 (Sonoma) 이상
- 첫 실행 시 AI 모델 다운로드 약 0.6GB-4.5GB (8GB RAM은 Cohere Transcribe 2 Nano, 16GB+ RAM은 Cohere Transcribe 2 + Nemotron 3 Diarization 자동 적용)
- 한국어·영어·일본어·중국어·베트남어·아랍어 및 주요 유럽어(스페인어·프랑스어·독일어·이탈리아어·포르투갈어·네덜란드어·폴란드어·그리스어) 등 14개 언어 음성 전사 지원 (그 외 언어 영상은 크리에이터 자막 추출로 처리 가능)
- Notion 계정 (무료 요금제로도 충분합니다)

## 설치

[Releases](../../releases)에서 `YoutubeToNotion.dmg`를 받아 여세요. 마운트된 창에서 `YoutubeToNotion.app`을 옆에 있는 `Applications` 아이콘으로 드래그하면 설치됩니다.

### 첫 실행 시 경고가 뜹니다

이 앱은 **Apple 공증(notarization)을 받지 않았습니다.** 그래서 처음 열 때 "확인되지 않은 개발자" 또는 "Apple이 악성 소프트웨어를 검사할 수 없습니다" 경고가 나옵니다.

여는 방법:

1. 앱을 한 번 실행해 경고가 뜨면 닫습니다
2. **시스템 설정 → 개인정보 보호 및 보안**으로 가서 아래로 스크롤
3. "YoutubeToNotion을(를) 차단했습니다" 옆의 **[확인 없이 열기]** 클릭
4. 다시 실행하고 [열기] — 이후로는 그냥 열립니다

macOS 14 이하에서는 앱 우클릭 → [열기] → [열기] 로도 됩니다.

경고가 찜찜하다면 [소스에서 직접 빌드](#소스에서-빌드)하셔도 됩니다.

## Notion 설정

### 1. 통합(Integration) 만들기

[notion.so/profile/integrations/internal](https://www.notion.so/profile/integrations/internal)로 이동해 **+ 신규 연결**을 누르세요.

<img src="docs/notion-1-new-integration.png" width="700" alt="Notion 개발자 페이지에서 신규 연결 버튼 위치">

연결 이름을 정하고 **설치 가능 워크스페이스**를 지정한 뒤 **연결 생성하기**를 누릅니다. 지정한 워크스페이스에서만 사용할 수 있으니, 데이터베이스를 둘 워크스페이스를 골라주세요.

<img src="docs/notion-2-workspace.png" width="480" alt="신규 연결 생성 — 이름과 워크스페이스 지정">

생성 후 나오는 상세 화면은 닫지 마세요. 4단계에서 **액세스 토큰**을 복사할 때 다시 씁니다.

### 2. 데이터베이스 만들기

**템플릿을 복제하는 방법을 권장합니다.** 속성이 이미 맞춰져 있어 실수할 여지가 없습니다.

> ### → [Youtube to Notion 템플릿 복제하기](https://lanteacher.notion.site/0233a18820b44f5dabd0bd7b6aacd556)
>
> 링크를 열고 우측 상단 **복제(Duplicate)** 를 눌러, 1단계에서 지정한 워크스페이스에 넣으세요.

<details>
<summary>직접 만들고 싶다면 (펼치기)</summary>

새 데이터베이스를 만들고 **속성 이름과 타입을 아래와 정확히** 맞춰주세요. 띄어쓰기까지 일치해야 합니다.

| 속성 이름 | 타입 |
|---|---|
| `이름` | 제목 (Title) |
| `URL` | URL |
| `업로드 날짜` | 날짜 (Date) |
| `상태` | 선택 (Select) |
| `결과` | 텍스트 (Text) |

**`상태`는 반드시 "선택(Select)" 타입이어야 합니다.** Notion 기본 템플릿이 쓰는 "상태(Status)" 타입은 API로 값을 쓸 수 없습니다. 선택 항목(`대기`, `다운로드`, `전사`, `완료`, `실패`)은 앱이 알아서 만들므로 미리 추가하지 않아도 됩니다.

</details>

속성이 맞지 않으면 앱 설정 화면에서 **어떤 속성이 왜 문제인지** 짚어줍니다.

### 3. 통합을 데이터베이스에 연결

DB 페이지 우측 상단 **··· → 연결**에서 1단계에서 만든 연결을 선택하세요.

<img src="docs/notion-4-connect-db.png" width="700" alt="데이터베이스 ··· 메뉴에서 연결 추가">

**이 단계를 빠뜨리면 Notion이 "데이터베이스를 찾을 수 없음(404)"으로 응답합니다. 가장 흔한 설정 실수입니다.**

### 4. 앱에 입력

1단계에서 열어둔 연결 상세 화면에서 **액세스 토큰**을 복사하세요. 눈 아이콘으로 값을 표시한 뒤 복사 버튼을 누릅니다.

<img src="docs/notion-3-token.png" width="700" alt="통합 상세 화면에서 액세스 토큰 복사">

DB 주소는 데이터베이스 페이지의 **··· → 링크 복사**로 얻습니다.

이 둘을 앱 설정 화면에 넣고 저장하면 연결과 속성을 함께 검사합니다. 최초 1회만 입력하면 되고, 값은 로컬에만 저장됩니다.

Notion 무료 요금제로도 전체 기능을 그대로 사용할 수 있습니다.

## 소스에서 빌드

```bash
git clone https://github.com/LanTeacher/YoutubeToNotion.git
cd YoutubeToNotion
./build.sh
```

`build.sh`는 arm64로 빌드해 `.app` 번들 생성 → ad-hoc 코드 서명 → DMG 생성까지 수행합니다.

개발 중에는 그냥:

```bash
swift run YoutubeToNotion
```

Swift 6.2 이상이 필요합니다.

## 동작 방식

```
YouTube URL
   │
   ├─ yt-dlp ──────────────────── 메타데이터 / 자막 / 오디오
   │
   ├─ Cohere Transcribe 2 ─────── CoreML 로컬 전사 (FluidAudio · CPU/GPU/Neural Engine)
   │   └─ Nemotron 3 Diarization ── 화자 분리 (선택, 최대 8명)
   │
   └─ Notion API ──────────────── 페이지 생성 + 전사문 업로드
```

| 구성 | 위치 |
|---|---|
| 설정 파일 | `~/Library/Application Support/YoutubeToNotion/config.json` |
| AI 모델 (Cohere / Nemotron 3) | `~/Library/Application Support/YoutubeToNotion/models/` |
| yt-dlp 작업 복사본 | `~/Library/Application Support/YoutubeToNotion/bin/yt-dlp` |

앱을 지우려면 `/Applications/YoutubeToNotion.app`과 위 폴더를 삭제하면 됩니다.

### 개인정보

- 오디오와 전사문은 기기를 벗어나지 않습니다. 전사는 전부 로컬 CoreML로 처리됩니다
- Notion 통합 시크릿과 DB 정보는 **오직 위 `config.json`에만, 오직 로컬에만** 저장됩니다. 이 앱이든 다른 어떤 서버로든 전송되지 않으며, 설정 화면에 입력하는 시점 딱 한 번만 저장됩니다
  - 다만 이 파일은 macOS Keychain이 아니라 **평문 텍스트**로 저장되므로, 이 파일 자체나 이 파일이 포함된 백업(Time Machine 등)을 다른 사람과 공유하지는 마세요
- 앱이 통신하는 곳: YouTube(yt-dlp), Hugging Face(모델 다운로드), GitHub(yt-dlp 업데이트), Notion API. 그 외 분석·telemetry 수집은 없습니다

## 알려진 한계

- 로그인이 필요한 영상(비공개·연령 제한·멤버십)은 처리할 수 없습니다
- Intel Mac은 지원하지 않습니다 (Apple Silicon 전용)
- 앱이 공증되지 않아 첫 실행에 수동 승인이 필요합니다
- Notion 속성 이름이 한국어로 고정되어 있습니다

## 포함된 소프트웨어

| 프로젝트 | 라이선스 | 용도 |
|---|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Unlicense | YouTube 다운로드 (바이너리 번들 포함) |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | MIT | CoreML 로컬 전사 및 화자 분리 SDK |
| [Cohere Transcribe 2 / 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) (CoreML 변환본) | Apache 2.0 | 음성 인식 모델 |
| [NVIDIA Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) (CoreML 변환본) | OpenMDW-1.1 | 화자 분리 모델 |

`YoutubeToNotion/Resources/Binaries/yt-dlp`는 [yt-dlp 공식 릴리스](https://github.com/yt-dlp/yt-dlp/releases)의 `yt-dlp_macos` 유니버설 빌드입니다. 앱은 이 번들본을 Application Support로 복사한 뒤 그 복사본만 자체 업데이트합니다 — 번들 안의 파일을 고치면 앱 코드 서명이 깨지기 때문입니다.

## 라이선스

[MIT](LICENSE)
