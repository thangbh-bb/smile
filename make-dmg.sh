#!/bin/sh
# Đóng gói Smile thành file .dmg để gửi cho người khác: dist/Smile.dmg
set -e
cd "$(dirname "$0")"
./build.sh
STAGE="$(mktemp -d)/Smile"
mkdir -p "$STAGE"
cp -R "build/Smile.app" "$STAGE/"
cp "Hướng dẫn cài.txt" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f dist/Smile.dmg
hdiutil create -volname "Smile" -srcfolder "$STAGE" -format UDZO -ov dist/Smile.dmg
rm -rf "$(dirname "$STAGE")"

# Phát hành cho công ty: ký file .dmg và gửi Apple notarize để máy nhân viên mở được ngay,
# không phải bấm "Vẫn mở". Cần SIGN_ID (xem build.sh) và một hồ sơ notarytool đã lưu, tạo một lần bằng:
#   xcrun notarytool store-credentials smile --apple-id <apple-id> --team-id <TEAMID>
# rồi chạy: SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=smile ./make-dmg.sh
if [ -n "$SIGN_ID" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" dist/Smile.dmg
  if [ -n "$NOTARY_PROFILE" ]; then
    xcrun notarytool submit dist/Smile.dmg --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple dist/Smile.dmg
  fi
fi
echo "Đã đóng gói: $(pwd)/dist/Smile.dmg"
