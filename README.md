# Smile

Ứng dụng nhỏ cho macOS nhắc bạn **mỉm cười** và **hít thở**, để mỗi ngày sống vui hơn.

## Tải về

👉 **[Tải Smile (.dmg)](https://github.com/thangbh-bb/smile/releases/latest/download/Smile.dmg)**

Yêu cầu macOS 14 (Sonoma) trở lên, chạy được trên cả Mac chip Apple và Mac Intel.

## Cài đặt

1. Mở file `Smile.dmg`, kéo **Smile** vào thư mục Applications.
2. Lần đầu mở: vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật**, bấm **Vẫn mở**.
3. Khi được hỏi, bấm **Cho phép** để ứng dụng dùng camera.
4. Khi bạn bật camera (gọi video, Zoom, Google Meet…), ô nhắc nhỏ tự hiện cạnh camera.
   Muốn ô nhắc luôn hiện, chọn **Luôn bật** ở biểu tượng trên thanh menu.

Ứng dụng tự cập nhật lên bản mới, không cần cài lại. Xem [mỗi bản có gì mới](CHANGELOG.md), hoặc trong app: biểu tượng trên thanh menu → **Có gì mới…**

## Riêng tư

Hình ảnh từ camera chỉ được xử lý ngay trên máy, không lưu và không gửi đi đâu.

---

## Tự chỉnh Smile theo ý mình

Smile được viết bằng Swift, gói gọn trong một file [`main.swift`](main.swift). Không cần Xcode đầy đủ,
chỉ cần công cụ dòng lệnh của Apple. Bạn có thể nhờ một trợ lý AI (Claude, ChatGPT…) đọc file này và
sửa theo ý mình, rồi build lại như dưới đây.

### 1. Lấy mã nguồn về máy

Bấm **Fork** ở góc trên trang này để có bản của riêng bạn, rồi:

```sh
xcode-select --install          # chỉ cần làm một lần nếu máy chưa có
git clone https://github.com/<tên-bạn>/smile.git
cd smile
```

### 2. Build và chạy thử

```sh
./build.sh                       # tạo build/Smile.app
open build/Smile.app
```

Lần đầu chạy, macOS sẽ hỏi quyền camera. Nếu đang dùng bản Smile chính thức, hãy thoát nó trước
(biểu tượng trên thanh menu → Thoát) để hai ô nhắc không chạy cùng lúc.

### 3. Những chỗ hay chỉnh

| Muốn đổi | Tìm trong `main.swift` |
|---|---|
| Câu nhắc cười, câu hướng dẫn thở | `showMessage(` |
| Nhịp thở (mặc định hít 4 giây, thở 6 giây) | `enum Breath` |
| Màu vạch từ xanh sang đỏ | `enum Thermo` |
| Thời gian nhắc, độ nhạy, các mục trong menu | `func menuNeedsUpdate` |
| Kích thước, vị trí ô nhắc | `compact`, `defaultAnchor` |

5 tiếng chuông khi bắt đầu thở được tạo bằng [`sound/make-bells.py`](sound/make-bells.py)
(sửa hoặc thêm tiếng chuông trong file đó, chạy `python3 sound/make-bells.py sound`, rồi thêm tên vào `enum Bells` trong `main.swift`).
Biểu tượng app được vẽ bằng [`icon/make-icon.swift`](icon/make-icon.swift).

### 4. Gửi bản của bạn cho người khác

```sh
./make-dmg.sh                    # tạo dist/Smile.dmg
```

Người nhận cài như hướng dẫn ở trên (bước "Vẫn mở" là do app chưa được ký bằng tài khoản Apple Developer).

Muốn bản của bạn **tự cập nhật** cho mọi người như bản gốc:

```sh
swift tools/update-keys.swift    # tạo khóa ký riêng (một lần), ghi đè update/public_key.txt
./release.sh 1.0 "Ghi chú"       # build, ký và đăng GitHub Release lên repo fork của bạn
```

Cần cài [GitHub CLI](https://cli.github.com) và chạy `gh auth login` trước. App tự lấy địa chỉ cập nhật
theo repo GitHub của thư mục đang build (xem [`update.conf`](update.conf)), nên bản fork chỉ nhận cập nhật
từ chính repo fork, không bị bản gốc ghi đè. Khóa bí mật nằm ở `~/.thovacuoi/update_private_key`:
giữ kín, sao lưu cẩn thận, không đưa lên GitHub.

Nếu muốn bản của bạn cài song song với bản gốc như hai app khác nhau, đổi `CFBundleIdentifier`
(hiện là `app.thovacuoi`) trong [`build.sh`](build.sh) ở cả dòng Info.plist lẫn dòng `codesign`.

### Các file trong repo

| File | Việc |
|---|---|
| `main.swift` | Toàn bộ ứng dụng: đọc nét mặt, ô nhắc, nhắc thở, menu, tự cập nhật |
| `build.sh` | Build ra `build/Smile.app` (chạy cho cả Mac chip Apple và Intel) |
| `make-dmg.sh` | Đóng gói `dist/Smile.dmg` để gửi đi |
| `release.sh` | Phát hành bản mới lên GitHub Releases |
| `version.conf`, `update.conf` | Số phiên bản, nơi đặt bản cập nhật |
| `tools/` | Tạo khóa và ký bản cập nhật |
| `icon/`, `sound/` | Biểu tượng app, tiếng chuông |
| `video/` | Dựng video giới thiệu |
| `Hướng dẫn cài.txt` | Hướng dẫn đi kèm trong file .dmg |

## Giấy phép

Mã nguồn phát hành theo [giấy phép MIT](LICENSE): ai cũng được dùng, sửa và chia sẻ lại, chỉ cần giữ dòng ghi tác giả.
