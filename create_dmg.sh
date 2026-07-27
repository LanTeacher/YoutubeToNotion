#!/bin/bash

APP_NAME="YoutubeToNotion"
APP_PATH="./${APP_NAME}.app"
DMG_NAME="${APP_NAME}.dmg"
TEMP_DMG="temp_${DMG_NAME}"
VOLUME_NAME="${APP_NAME}"
DMG_SIZE="2g"

# 기존 DMG 제거
rm -f "${DMG_NAME}" "${TEMP_DMG}"

echo "임시 읽기/쓰기 DMG 생성 중..."
hdiutil create -size ${DMG_SIZE} -fs HFS+ -volname "${VOLUME_NAME}" "${TEMP_DMG}"

echo "DMG 마운트 중..."
MOUNT_DIR=$(hdiutil attach "${TEMP_DMG}" | grep -E '/Volumes/' | awk '{print $NF}')
echo "마운트 경로: ${MOUNT_DIR}"

echo "앱 복사 중..."
# ditto는 cp -r과 달리 코드 서명 메타데이터를 보존한다 (cp -r로 복사하면
# 서명이 깨져서 다른 맥에서 "앱이 손상되었습니다" 에러가 난다)
ditto "${APP_PATH}" "${MOUNT_DIR}/${APP_NAME}.app"

echo "Applications 심볼릭 링크 생성 중..."
ln -s /Applications "${MOUNT_DIR}/Applications"

echo "DMG 언마운트 중..."
hdiutil detach "${MOUNT_DIR}"

echo "압축된 읽기 전용 DMG로 변환 중..."
hdiutil convert "${TEMP_DMG}" -format UDZO -o "${DMG_NAME}"

echo "임시 DMG 제거..."
rm -f "${TEMP_DMG}"

echo "완료: ${DMG_NAME}"
ls -lh "${DMG_NAME}"
