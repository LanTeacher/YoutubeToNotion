#!/bin/bash
set -e

APP_NAME="YoutubeToNotion"
APP_PATH="./${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
TEMP_DMG="temp_${DMG_NAME}"
DMG_SIZE="2g"

# arch별로 scratch 디렉터리를 분리해서 빌드한 뒤 lipo로 합친다.
# (`swift build --arch arm64 --arch x86_64` 동시 지정은 SwiftPM 버그로 실패함:
#  "error: duplicate key found: ID(moduleName: ArgmaxCLI ...)")
SCRATCH_ARM64=".build-arm64"
SCRATCH_X86=".build-x86_64"

# ── 1. 유니버설 Release 빌드 ────────────────────────────────────────────────
echo "==> Release 빌드 중 (arm64)..."
swift build -c release --product "${APP_NAME}" --arch arm64 --scratch-path "${SCRATCH_ARM64}"
BIN_ARM64=$(swift build -c release --product "${APP_NAME}" --arch arm64 --scratch-path "${SCRATCH_ARM64}" --show-bin-path)

echo "==> Release 빌드 중 (x86_64)..."
swift build -c release --product "${APP_NAME}" --arch x86_64 --scratch-path "${SCRATCH_X86}"
BIN_X86=$(swift build -c release --product "${APP_NAME}" --arch x86_64 --scratch-path "${SCRATCH_X86}" --show-bin-path)

echo "    빌드 완료"

# ── 2. .app 번들 생성 ───────────────────────────────────────────────────────
echo "==> .app 번들 생성 중..."
rm -rf "${APP_PATH}"

mkdir -p "${APP_PATH}/Contents/MacOS"
mkdir -p "${APP_PATH}/Contents/Resources"

# 두 아키텍처를 하나의 유니버설 바이너리로 결합 (Apple Silicon + 인텔 맥 모두 지원)
lipo -create \
    "${BIN_ARM64}/${APP_NAME}" \
    "${BIN_X86}/${APP_NAME}" \
    -output "${APP_PATH}/Contents/MacOS/${APP_NAME}"
echo "    유니버설 바이너리: $(lipo -archs "${APP_PATH}/Contents/MacOS/${APP_NAME}")"

# 리소스 번들 복사 (yt-dlp 등) — arch 무관하므로 arm64 빌드 것을 사용
BUNDLE_SRC="${BIN_ARM64}/${APP_NAME}_${APP_NAME}.bundle"
if [ -d "${BUNDLE_SRC}" ]; then
    cp -r "${BUNDLE_SRC}" "${APP_PATH}/Contents/Resources/"
    chmod 755 "${APP_PATH}/Contents/Resources/${APP_NAME}_${APP_NAME}.bundle/Binaries/yt-dlp"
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
# SPM 리소스 번들 자체는 Info.plist가 없어 번들로는 서명할 수 없고,
# .app 서명이 일반 리소스로 봉인하므로 그대로 두면 된다.
YTDLP="${APP_PATH}/Contents/Resources/${APP_NAME}_${APP_NAME}.bundle/Binaries/yt-dlp"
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

4. 첫 실행 시 음성 인식 모델(약 600MB~1GB)을 자동으로 내려받습니다.
   와이파이 환경에서 완료될 때까지 기다려 주세요.

요구 사항: macOS 14 이상 (Apple Silicon / 인텔 맥 모두 지원)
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
