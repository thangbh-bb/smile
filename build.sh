#!/bin/sh
# Build Smile thành ứng dụng macOS: NhacCuoi/build/Smile.app
set -e
cd "$(dirname "$0")"
. ./version.conf
. ./update.conf
PUBKEY="$(cat update/public_key.txt 2>/dev/null || true)"
APP="build/Smile.app"
rm -rf "build/Thở và Cười.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp CHANGELOG.md "$APP/Contents/Resources/CHANGELOG.md" # "Có gì mới" trong menu
cp sound/bell.wav "$APP/Contents/Resources/bell.wav" # tiếng chuông chùa khi bắt đầu thở (tạo bằng sound/make-bell.py)
# Build cho cả Mac chip Apple (arm64) và Mac Intel (x86_64), rồi gộp lại
TMP="$(mktemp -d)"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o "$TMP/arm64" main.swift
swiftc -O -swift-version 5 -target x86_64-apple-macos14.0 -o "$TMP/x86_64" main.swift
lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$APP/Contents/MacOS/Smile"
rm -rf "$TMP"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Smile</string>
  <key>CFBundleDisplayName</key><string>Smile</string>
  <key>CFBundleIdentifier</key><string>app.thovacuoi</string>
  <key>CFBundleExecutable</key><string>Smile</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>TVCUpdateURL</key><string>$UPDATE_URL</string>
  <key>TVCUpdatePublicKey</key><string>$PUBKEY</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key>
  <string>Smile xem nét mặt bạn ngay trên máy để nhắc bạn mỉm cười. Hình ảnh không được lưu hay gửi đi đâu.</string>
</dict>
</plist>
EOF
# Ký ứng dụng.
# - Mặc định: ký tạm (ad-hoc), máy khác sẽ phải bấm "Vẫn mở" lần đầu.
# - Phát hành cho công ty: đặt SIGN_ID là chứng chỉ "Developer ID Application" của công ty, ví dụ
#     SIGN_ID="Developer ID Application: Ten Cong Ty (TEAMID)" ./make-dmg.sh
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements entitlements.plist --sign "$SIGN_ID" "$APP"
else
  # Ghi rõ "định danh" của app theo bundle id, để macOS nhớ quyền camera qua các lần cập nhật
  # (nếu không, mỗi bản build mới sẽ bị coi là app khác và hỏi lại quyền).
  codesign --force --entitlements entitlements.plist --sign - \
    --requirements '=designated => identifier "app.thovacuoi"' "$APP"
fi
echo "Đã build bản $VERSION ($BUILD): $(pwd)/$APP"
