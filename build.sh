#!/bin/bash
set -e

APP_NAME="YoutubeToNotion"
APP_PATH="./${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
TEMP_DMG="temp_${DMG_NAME}"
DMG_SIZE="2g"

# 이 앱은 Apple Silicon 전용입니다 (FluidAudio / Cohere Transcribe 2 / Nemotron 3 Diarization이
# CoreML·Neural Engine을 전제로 동작하며, Intel Mac에서의 실행은 검증된 적이 없습니다). arm64 단일 빌드만 만듭니다.
SCRATCH_ARM64=".build-arm64"

# ── 1. Release 빌드 ─────────────────────────────────────────────────────────
echo "==> Release 빌드 중 (arm64)..."
swift build -c release --product "${APP_NAME}" --arch arm64 --scratch-path "${SCRATCH_ARM64}"
BIN_ARM64=$(swift build -c release --product "${APP_NAME}" --arch arm64 --scratch-path "${SCRATCH_ARM64}" --show-bin-path)

echo "    빌드 완료"

# ── 2. .app 번들 생성 ───────────────────────────────────────────────────────
echo "==> .app 번들 생성 중..."
rm -rf "${APP_PATH}"

mkdir -p "${APP_PATH}/Contents/MacOS"
mkdir -p "${APP_PATH}/Contents/Resources"

cp "${BIN_ARM64}/${APP_NAME}" "${APP_PATH}/Contents/MacOS/${APP_NAME}"
echo "    아키텍처: $(lipo -archs "${APP_PATH}/Contents/MacOS/${APP_NAME}")"

# Swift 6.4+의 기본 swiftbuild 엔진은 LC_BUILD_VERSION의 sdk 필드를 minos(14.0)로
# 기록하는 버그가 있다(swift-build#1887). sdk < 26.0이면 macOS 26+에서
# Liquid Glass 대신 구버전 호환 타이틀바/툴바로 렌더링되어 상단 디자인이 깨지므로,
# 실제 빌드 SDK 버전으로 보정한 뒤 코드 서명한다.
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
vtool -set-build-version macos 14.0 "${SDK_VERSION}" -replace \
    -output "${APP_PATH}/Contents/MacOS/${APP_NAME}.tmp" \
    "${APP_PATH}/Contents/MacOS/${APP_NAME}"
mv "${APP_PATH}/Contents/MacOS/${APP_NAME}.tmp" "${APP_PATH}/Contents/MacOS/${APP_NAME}"
chmod 755 "${APP_PATH}/Contents/MacOS/${APP_NAME}"
echo "    SDK 메타데이터 보정: minos 14.0 / sdk ${SDK_VERSION}"

# 리소스 복사 (yt-dlp 등)
# SPM 리소스 번들을 통째로 넣으면 안 된다. SwiftPM이 만들어 주는 Bundle.module
# 접근자는 .app 루트 옆(Contents/Resources가 아니라)에서 번들을 찾고, 못 찾으면
# 빌드한 사람 맥의 절대 경로로 폴백한 뒤 fatalError를 낸다. 다른 사람 맥에서
# 실행 즉시 크래시하는 원인이었다. 그래서 내용물만 Contents/Resources 아래로
# 펼쳐 두고, 앱은 Bundle.main 경로로 직접 찾는다.
BUNDLE_SRC="${BIN_ARM64}/${APP_NAME}_${APP_NAME}.bundle"
if [ -d "${BUNDLE_SRC}/Contents/Resources/Binaries" ]; then
    cp -r "${BUNDLE_SRC}/Contents/Resources/Binaries" "${APP_PATH}/Contents/Resources/"
    chmod 755 "${APP_PATH}/Contents/Resources/Binaries/yt-dlp"
elif [ -d "${BUNDLE_SRC}/Binaries" ]; then
    cp -r "${BUNDLE_SRC}/Binaries" "${APP_PATH}/Contents/Resources/"
    chmod 755 "${APP_PATH}/Contents/Resources/Binaries/yt-dlp"
else
    echo "    !! yt-dlp 리소스를 찾을 수 없습니다: ${BUNDLE_SRC}" >&2
    exit 1
fi

# Info.plist
cat > "${APP_PATH}/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>YoutubeToNotion</string>
    <key>CFBundleIdentifier</key>
    <string>com.larry.YoutubeToNotion</string>
    <key>CFBundleName</key>
    <string>YoutubeToNotion</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

# 아이콘 (SVG → icns 변환)
if [ -f "AppIcon.svg" ]; then
    echo "    아이콘 변환 중..."
    ICONSET_DIR=$(mktemp -d)/AppIcon.iconset
    mkdir -p "${ICONSET_DIR}"

    for SIZE in 16 32 128 256 512; do
        sips -s format png -z ${SIZE} ${SIZE} AppIcon.svg --out "${ICONSET_DIR}/icon_${SIZE}x${SIZE}.png" 2>/dev/null || true
        DOUBLE=$((SIZE * 2))
        sips -s format png -z ${DOUBLE} ${DOUBLE} AppIcon.svg --out "${ICONSET_DIR}/icon_${SIZE}x${SIZE}@2x.png" 2>/dev/null || true
    done

    iconutil -c icns "${ICONSET_DIR}" -o "${APP_PATH}/Contents/Resources/AppIcon.icns" 2>/dev/null && \
        echo "    아이콘 생성 완료" || \
        echo "    아이콘 변환 실패 (기본 아이콘 사용)"

    # Info.plist에 아이콘 키 추가
    if [ -f "${APP_PATH}/Contents/Resources/AppIcon.icns" ]; then
        /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "${APP_PATH}/Contents/Info.plist"
    fi

    rm -rf "$(dirname "${ICONSET_DIR}")"
fi

echo "    .app 번들 생성 완료"

# ── 3. 코드 서명 (ad-hoc) ───────────────────────────────────────────────────
# 서명이 없으면 다운로드한 사용자에게 "앱이 손상되었기 때문에 열 수 없습니다"가 뜬다.
# Developer ID가 없으므로 ad-hoc(`-s -`)으로 서명한다. 그러면 "확인되지 않은 개발자"
# 경고로 낮아져서 시스템 설정에서 사용자가 직접 허용할 수 있다.
echo "==> 코드 서명 중 (ad-hoc)..."

# 서명 전에 확장 속성 제거 (남아 있으면 서명이 깨진다)
xattr -cr "${APP_PATH}"

# 중첩된 실행 파일(yt-dlp)을 먼저 서명한 뒤 마지막에 .app 전체를 서명한다.
YTDLP="${APP_PATH}/Contents/Resources/Binaries/yt-dlp"
if [ -f "${YTDLP}" ]; then
    codesign --force --sign - --timestamp=none "${YTDLP}"
fi
codesign --force --sign - --timestamp=none "${APP_PATH}"

# 서명 검증 — 실패하면 배포해도 "손상됨" 에러가 나므로 여기서 중단
codesign --verify --deep --strict --verbose=2 "${APP_PATH}"
echo "    서명 및 검증 완료"

# ── 4. 설치 안내문 ──────────────────────────────────────────────────────────
READ_ME="$(mktemp -d)/먼저 읽어주세요.txt"
cat > "${READ_ME}" << 'TXT'
YoutubeToNotion 설치 방법
================================

1. YoutubeToNotion.app 을 오른쪽의 Applications 폴더로 끌어다 놓으세요.

2. 처음 실행할 때 "확인되지 않은 개발자" 또는 "Apple이 악성 소프트웨어를
   검사할 수 없기 때문에 열 수 없습니다" 경고가 뜹니다.
   (Apple 개발자 계정으로 공증받지 않은 앱이라 나오는 정상적인 경고입니다.)

   해결 방법:
   - 앱을 한 번 실행해서 경고가 뜨면 닫습니다.
   - 시스템 설정 → 개인정보 보호 및 보안 → 아래로 스크롤
     → "YoutubeToNotion을(를) 차단했습니다" 옆의 [확인 없이 열기] 클릭
   - 다시 실행하고 [열기]를 누르면 이후로는 그냥 실행됩니다.

   (macOS 14 이하에서는 앱을 우클릭 → [열기] → [열기] 로도 됩니다.)

3. 그래도 "손상되었기 때문에 열 수 없습니다"가 뜨면 터미널에서:
   xattr -cr /Applications/YoutubeToNotion.app

4. 첫 실행 시 음성 인식·화자 분리 모델(약 0.6GB-4.5GB, 기기 RAM에 따라 자동 선택)을 내려받습니다.
   와이파이 환경에서 완료될 때까지 기다려 주세요.

요구 사항: Apple Silicon Mac (M1 이상), macOS 14 이상
TXT

# ── 5. DMG 생성 ─────────────────────────────────────────────────────────────
echo "==> DMG 생성 중..."
rm -f "${DMG_NAME}" "${TEMP_DMG}"
MOUNT_DIR="/Volumes/${APP_NAME}"

# 혹시 이미 마운트되어 있으면 해제
if [ -d "${MOUNT_DIR}" ]; then
    hdiutil detach "${MOUNT_DIR}" 2>/dev/null || true
fi

hdiutil create -size ${DMG_SIZE} -fs HFS+ -volname "${APP_NAME}" "${TEMP_DMG}"
hdiutil attach "${TEMP_DMG}"

# ditto는 cp -r과 달리 서명 메타데이터를 그대로 보존한다
ditto "${APP_PATH}" "${MOUNT_DIR}/${APP_NAME}.app"
cp "${READ_ME}" "${MOUNT_DIR}/"
ln -s /Applications "${MOUNT_DIR}/Applications"

# DMG 안의 앱 서명이 복사 과정에서 깨지지 않았는지 최종 확인
codesign --verify --deep --strict "${MOUNT_DIR}/${APP_NAME}.app"

hdiutil detach "${MOUNT_DIR}"

hdiutil convert "${TEMP_DMG}" -format UDZO -o "${DMG_NAME}"
rm -f "${TEMP_DMG}"
rm -rf "$(dirname "${READ_ME}")"

echo ""
echo "==> 완료!"
ls -lh "${DMG_NAME}"
du -sh "${APP_PATH}"
