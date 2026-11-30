#!/bin/sh
# Phát hành bản mới của Smile.
#   ./release.sh 1.1 "Ghi chú thay đổi"
# - Tăng số build, build + ký app, đóng gói .dmg và file cập nhật .zip (có chữ ký Ed25519).
# - Nếu đã đặt GITHUB_REPO (update.conf) và có lệnh gh: tự tạo GitHub Release v<phiên bản> kèm
#   appcast.json, file .zip và Smile.dmg. Máy mọi người tự nhận bản mới trong vòng vài giờ.
# - Link cài cho người mới luôn là: https://github.com/<repo>/releases/latest/download/Smile.dmg
set -e
cd "$(dirname "$0")"
NEW_VERSION="${1:?Cách dùng: ./release.sh <phiên bản, ví dụ 1.1> [ghi chú]}"
NOTES="${2:-Bản $NEW_VERSION}"
. ./update.conf
[ -n "$UPDATE_URL" ] || { echo "Chưa đặt GITHUB_REPO hoặc UPDATE_URL trong update.conf"; exit 1; }
[ -f "$HOME/.thovacuoi/update_private_key" ] || { echo "Không thấy khóa ký ~/.thovacuoi/update_private_key"; exit 1; }
if [ -n "$GITHUB_REPO" ]; then
  command -v gh >/dev/null || { echo "Cần cài GitHub CLI (gh): https://cli.github.com rồi chạy: gh auth login"; exit 1; }
  gh auth status >/dev/null 2>&1 || { echo "Chưa đăng nhập GitHub. Chạy: gh auth login"; exit 1; }
  if gh release view "v$NEW_VERSION" --repo "$GITHUB_REPO" >/dev/null 2>&1; then
    echo "Đã có release v$NEW_VERSION trên $GITHUB_REPO. Hãy dùng số phiên bản mới."; exit 1
  fi
fi

. ./version.conf
BUILD=$((BUILD + 1))
printf '# Phiên bản hiện tại. release.sh tự tăng BUILD mỗi lần phát hành.\nVERSION=%s\nBUILD=%s\n' "$NEW_VERSION" "$BUILD" > version.conf
# Ghi bản mới vào CHANGELOG.md (mỗi ý trong ghi chú cách nhau bằng dấu "; " thành một dòng)
python3 - "$NEW_VERSION" "$NOTES" <<'PY'
import sys, datetime
v, notes = sys.argv[1], sys.argv[2]
mark = "<!-- release.sh tự thêm bản mới vào ngay dưới dòng này -->"
s = open("CHANGELOG.md", encoding="utf-8").read()
if f"## {v} " not in s:
    items = "\n".join(f"- {x.strip()}" for x in notes.split("; ") if x.strip())
    entry = f"{mark}\n\n## {v} · {datetime.date.today():%d/%m/%Y}\n{items}"
    s = s.replace(mark, entry, 1)
    open("CHANGELOG.md", "w", encoding="utf-8").write(s)
PY
./make-dmg.sh

OUT=dist/update
rm -rf "$OUT"; mkdir -p "$OUT"
ZIP="Smile-$NEW_VERSION.zip"
ditto -c -k --keepParent "build/Smile.app" "$OUT/$ZIP"
SIG="$(swift tools/sign-update.swift "$OUT/$ZIP")"
if [ -n "$GITHUB_REPO" ]; then
  ZIP_URL="https://github.com/$GITHUB_REPO/releases/download/v$NEW_VERSION/$ZIP"
else
  ZIP_URL="${UPDATE_URL%/*}/$ZIP"
fi
python3 -c 'import json,sys; v,b,u,s,n=sys.argv[1:]; print(json.dumps({"version":v,"build":int(b),"url":u,"signature":s,"notes":n}, ensure_ascii=False, indent=2))' \
  "$NEW_VERSION" "$BUILD" "$ZIP_URL" "$SIG" "$NOTES" > "$OUT/appcast.json"
cp dist/Smile.dmg "$OUT/Smile.dmg"
# Giữ thêm tên cũ để link tải cũ (Tho-va-Cuoi.dmg) vẫn chạy
cp dist/Smile.dmg "$OUT/Tho-va-Cuoi.dmg"

if [ -n "$GITHUB_REPO" ]; then
  gh release create "v$NEW_VERSION" "$OUT/appcast.json" "$OUT/$ZIP" "$OUT/Smile.dmg" "$OUT/Tho-va-Cuoi.dmg" \
    --repo "$GITHUB_REPO" --title "Smile $NEW_VERSION" --notes "$NOTES" --latest
  echo ""
  echo "Đã phát hành v$NEW_VERSION (build $BUILD) lên GitHub."
  echo "Link cài cho người mới: https://github.com/$GITHUB_REPO/releases/latest/download/Smile.dmg"
else
  echo ""
  echo "Đã chuẩn bị bản $NEW_VERSION (build $BUILD). Tải các file trong $(pwd)/$OUT/ lên: ${UPDATE_URL%/*}/"
fi
