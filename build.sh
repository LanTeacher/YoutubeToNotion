#!/bin/bash
set -e

APP_NAME="YoutubeToNotion"
BUILD_DIR=".build/release"
APP_PATH="./${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
TEMP_DMG="temp_${DMG_NAME}"
DMG_SIZE="2g"

# ── 1. Release 빌드 ─────────────────────────────────────────────────────────
echo "==> Release 빌드 중..."
swift build -c release
echo "    빌드 완료"

# ── 2. .app 번들 생성 ───────────────────────────────────────────────────────
echo "==> .app 번들 생성 중..."
rm -rf "${APP_PATH}"

mkdir -p "${APP_PATH}/Contents/MacOS"
mkdir -p "${APP_PATH}/Contents/Resources"

# 바이너리 복사
cp "${BUILD_DIR}/${APP_NAME}" "${APP_PATH}/Contents/MacOS/${APP_NAME}"

# 리소스 번들 복사 (yt-dlp 등)
BUNDLE_SRC="${BUILD_DIR}/${APP_NAME}_${APP_NAME}.bundle"
if [ -d "${BUNDLE_SRC}" ]; then
    cp -r "${BUNDLE_SRC}" "${APP_PATH}/Contents/Resources/"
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

# ── 3. DMG 생성 ─────────────────────────────────────────────────────────────
echo "==> DMG 생성 중..."
rm -f "${DMG_NAME}" "${TEMP_DMG}"
MOUNT_DIR="/Volumes/${APP_NAME}"

# 혹시 이미 마운트되어 있으면 해제
if [ -d "${MOUNT_DIR}" ]; then
    hdiutil detach "${MOUNT_DIR}" 2>/dev/null || true
fi

hdiutil create -size ${DMG_SIZE} -fs HFS+ -volname "${APP_NAME}" "${TEMP_DMG}"
hdiutil attach "${TEMP_DMG}"

cp -r "${APP_PATH}" "${MOUNT_DIR}/"
ln -s /Applications "${MOUNT_DIR}/Applications"
hdiutil detach "${MOUNT_DIR}"

hdiutil convert "${TEMP_DMG}" -format UDZO -o "${DMG_NAME}"
rm -f "${TEMP_DMG}"

echo ""
echo "==> 완료!"
ls -lh "${APP_PATH}" "${DMG_NAME}"
