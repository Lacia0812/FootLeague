# FootLeague mobile app

App mở vào **Trang chủ → Chi tiết giải → Lịch & kết quả → Bảng xếp hạng / Nhánh đấu**.
Bố cục tham khảo [bản mô phỏng Sân cỏ TDMU](https://footleague-san-co-tdmu.simpleoleander32.chatgpt.site):
đầu trang xanh đậm, điểm nhấn xanh chanh, giải nổi bật, lịch dạng hàng gọn và bảng điểm.
Dữ liệu là API/PostgreSQL thật, không dùng dữ liệu hay vai trò giả của bản mô phỏng.

Trang chủ ưu tiên các giải từ API được cấp quyền của phiên đăng nhập, sau đó là
các giải công khai. Giải chưa công bố chỉ xuất hiện với người có quyền và dẫn vào
luồng quản lý hiện có. BTC có **Quản lý giải**, HLV có **Đội của tôi** ngay tại trang giải.
Đăng nhập/đổi tài khoản và kiểm tra kết nối ở **Tài khoản → Kỹ thuật**.
Tài khoản demo theo [hướng dẫn chung](../../README.md). Chưa thêm bắt đối hoặc đặt sân.

Bộ giao diện chung: `lib/ui/footleague_ui.dart` (theme, banner, trạng thái),
`lib/ui/sports_widgets.dart` (tiêu đề mục, thẻ trận, bảng điểm).
Màn xếp hạng quản lý dùng cùng bảng điểm gọn trên điện thoại; desktop giữ thống kê đầy đủ.

| Màn | API đang dùng |
| --- | --- |
| Trang chủ | `GET /public/competitions`; phiên đăng nhập bổ sung `GET /competitions` để ưu tiên giải được cấp quyền |
| Chi tiết giải, lịch, bảng điểm/bảng/nhánh công khai | `GET /public/competitions/{id}` |
| Chi tiết trận | `GET /public/matches/{id}` |
| Nút BTC/HLV theo đúng giải | `GET /me`; các API quản lý tiếp tục kiểm tra JWT và quyền tại backend |

Giải/lịch/bảng rỗng có hướng dẫn; lỗi mạng có **Thử lại**. Phiên hết hạn trở về dữ liệu
công khai, không tiếp tục hiển thị giải riêng. Đổi tài khoản rồi về Trang chủ sẽ đọc lại
danh sách được cấp quyền. Màu/typography và thanh điều hướng dùng theme chung.

The API base URL is a compile-time environment value:

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:5080
```

Use:

- Android Emulator: `http://10.0.2.2:5080`
- Physical phone on Wi-Fi: `http://<laptop-ip>:5080`
- Physical phone with `adb reverse`: `http://127.0.0.1:5080`

HTTP is enabled only for Android debug builds. Production builds must use
HTTPS.

Validate from this directory:

```powershell
flutter analyze
flutter test
flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:5080
```

## Kiểm tra bố cục trên Android

Đã khởi động AVD `FootLeague_API_34`, cài APK debug mới trên `emulator-5554` và
đi **Trang chủ → Chi tiết giải → Lịch & kết quả → Bảng xếp hạng** bằng API thật
`http://10.0.2.2:5080`. Giải **FootLeague - Cúp Kết Nối 2026** có 4 đội, 12 trận;
đối chiếu tỷ số 4–2, 0–0 và điểm 3/1/1/0 với GET mới. BTC đăng nhập mở được
**Quản lý giải**; HLV mở được **Đội của tôi**, thấy bốn hồ sơ đã duyệt, mỗi hồ sơ
11 cầu thủ và không có nút quản lý BTC. Không nhập/sửa lại nghiệp vụ trong lượt UI này.
App giữ ở **Trang chủ**, phiên HLV.

Ảnh thật: [Trang chủ](docs/evidence/reference-layout/home.png) ·
[Chi tiết giải](docs/evidence/reference-layout/league.png) ·
[Lịch đấu](docs/evidence/reference-layout/schedule.png) ·
[Bảng xếp hạng](docs/evidence/reference-layout/standings.png).
[Đối chiếu Android](docs/evidence/reference-layout/verification.json),
[API công khai](docs/evidence/reference-layout/api-check.json).

`flutter analyze` sạch. Lượt hồi quy: 36 test đạt, 1 health integration test bỏ qua
vì chưa cấu hình biến môi trường; sau chỉnh ưu tiên giải được cấp quyền và bổ sung ca
lịch/bảng trống, đã chạy lại 6 test `platform_test.dart`, tất cả đạt (API mô phỏng).
