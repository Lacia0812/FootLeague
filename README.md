# FootLeague

FootLeague is a modular monolith for organizing multi-format football leagues.

## Match Center cho league

Đã nối PostgreSQL → .NET → web/Flutter: BTC phân công trọng tài, trọng tài lập/lưu/gửi biên bản từ cầu thủ đã duyệt và sự kiện, BTC trả lại hoặc xác nhận. Chỉ khi xác nhận mới ghi kết quả/thống kê; xác nhận lặp không tăng số trận. Trận đã giao trọng tài bị chặn nhập tỷ số qua đường cũ. Các sửa lỗi giải cúp đang dở vẫn được giữ nguyên.

[Thiết kế, API, cấp tài khoản trọng tài, cách demo và kết quả kiểm thử](docs/match-center.md). Match Center cho cúp, realtime và CP-SAT chưa triển khai trong đợt này.

## Hồi quy bốn lỗi giải cúp

- API cúp chỉ trả đội đã duyệt hoặc nằm trong danh sách thi đấu; hồ sơ nháp riêng vẫn đọc qua API hồ sơ có quyền.
- `TournamentEngine.Table` cung cấp thứ hạng chính thức cho quản lý, công khai và chọn đội đi tiếp; trước phân xử giữ đồng hạng, sau phân xử dùng thứ tự BTC lưu. Kiểm tra quyết định dựa trên bảng điểm gốc.
- Web/Flutter cộng bàn hiệp phụ vào tỷ số trận, giữ tỷ số 90 phút và luân lưu riêng. API công khai bổ sung `aggregate` theo mã đội để phân biệt từng lượt và tổng hai lượt.
- Sửa lượt đi làm tổng hết hòa sẽ bỏ hiệp phụ/luân lưu không còn hợp lệ ở lượt về. Nếu đổi đội ở trận sau đã có tỷ số, toàn bộ thay đổi bị từ chối.

Đã chạy: backend build và 14 test đạt; API/PostgreSQL trên database `footleague_smoke_*` riêng; web lint/build, Astryx doctor (0 lỗi) và Playwright với API thật đạt; Flutter analyze sạch, 11 test liên quan đạt. Android `emulator-5554` mở thẻ và chi tiết cùng trận hiệp phụ đã kiểm tra trên web: **2–1 sau hiệp phụ**, **90 phút: 1–1**, **hiệp phụ: 1–0**. Không chạy lại toàn bộ thao tác nhập kết quả/luân lưu trên Android; các ca đó được kiểm tra qua API, browser và widget test.

[Chạy test từ bản clone mới](backend/tests/README-platform.md). Hai script không phụ thuộc `%TEMP%`, đường dẫn máy, tài khoản cũ hay ID giải cố định; Playwright được khai báo trong `apps/web-admin/package.json`. Credentials sinh riêng nằm trong `.artifacts/` được Git bỏ qua.

Minh chứng: [API/PostgreSQL](docs/evidence/four-fixes/api-verification.json), [browser](docs/evidence/four-fixes/browser-verification.json), [web hiệp phụ](docs/evidence/four-fixes/web-extra-time-mobile.png), [Android hiệp phụ](docs/evidence/four-fixes/android-extra-time.png).
Giai đoạn 6.1 hỗ trợ BTC đăng nhập, tạo giải league hai lượt, xem danh sách và chi tiết trên Android. Dữ liệu lưu trong PostgreSQL.

## Nền tảng FootLeague — Trang chủ, trang giải và quản lý

Trang đầu hiện là **Trang chủ**, không phải màn kiểm tra kết nối. Điều hướng điện thoại: **Trang chủ · Giải đấu · Trận đấu · Tài khoản**; desktop dùng thanh ngang. Ô tìm giải, giải đang diễn ra, trận sắp đá và kết quả gần nhất đều lấy từ API. Trận sắp đá chỉ gồm trận chưa có tỷ số với giờ bắt đầu trong tương lai. League sắp kết thúc/kết thúc hiển thị đúng theo ngày Việt Nam; kết quả league sắp theo thời điểm lưu mới nhất. Không tạo số liệu quảng cáo giả.

Trang riêng: `/giai/{id}` có tên, trạng thái, thể thức, ngày, số đội; các mục Tổng quan, Lịch & kết quả, Đội tham dự và bảng/nhánh theo thể thức. Chạm trận mở `/tran/{id}`. BTC có **Quản lý giải**, HLV có **Đội của tôi**. Web quản lý đã nối API cho tạo giải, hồ sơ đội/cầu thủ, gửi/duyệt/từ chối, sinh lịch, sân/giờ, tỷ số và vận hành cúp. Android dùng lại các màn quản lý đã có. Thông tin kết nối chuyển vào **Tài khoản → Kỹ thuật**. Chưa có dữ liệu logo/ảnh bìa trong DB hiện tại; dùng chữ viết tắt/biểu tượng thay thế, không dùng thương hiệu/hình của trang tham khảo.

Tham khảo cấu trúc [Fagleague](https://fagleague.vn/) và [trang giải THF Cup](https://fagleague.vn/league/thf-cup-in-ha-noi--s15089), gồm các mục lịch/kết quả, đội và xếp hạng. FootLeague dùng tên, dữ liệu và theme xanh riêng.

### Chạy web local trên Windows

Backend/PostgreSQL chạy theo các mục Windows bên dưới; migration mới **`20261201075840_PublicCompetitions`** thêm `competitions.published_at` nullable, giữ các giải cũ riêng tư. Sau áp dụng migration và chạy API cổng 5080, mở PowerShell mới:

```powershell
cd C:\stadiumFB\apps\web-admin
npm ci
npm run build
npm run start -- --hostname 0.0.0.0 --port 3000
```

Web: **http://localhost:3000**. Trang giải demo: **http://localhost:3000/giai/bceac4f4-3dc9-4a25-b458-2533ce38b136**. Quản lý: thêm `/quan-ly` (cần đăng nhập). Có thể mở trực tiếp URL giải và tải lại trang. Next.js proxy `/api/*` gọi backend nội bộ `http://127.0.0.1:5080`; nếu đổi backend, đặt `$env:FOOTLEAGUE_API_URL` trước khi chạy web. JWT web giữ trong `sessionStorage`, xóa khi đổi tài khoản; không lưu mật khẩu vào mã nguồn.

Demo riêng **FootLeague - Cúp Kết Nối 2026**, 4 đội, 12 trận; lịch đã có sân/giờ Việt Nam. BTC `btc@footleague.test`, HLV `hlv.android63@footleague.test`, mật khẩu demo đã thiết lập. Hai giải Stage7 cúp 4 và vòng bảng 10 đội cũng đã được BTC công bố để thử nhánh/bảng công khai. Các giải nháp khác vẫn không xuất hiện.

### Quy tắc công khai và riêng tư

BTC dùng **Công bố giải / Ẩn giải công khai**. Với league, phải sinh lịch và xếp đủ sân/giờ trước khi công bố; cúp phải có bảng/nhánh đã tạo. Công bố ở cấp giải: các thay đổi lịch/kết quả được lưu sau đó có hiệu lực công khai ngay. Chưa có phiên bản lịch nháp độc lập sau công bố. Ẩn giải khiến URL công khai và các trận của giải trả 404.

API khách: `GET /public/competitions`, `GET /public/competitions/{id}`, `GET /public/matches/{id}`. DTO chỉ có dữ liệu thi đấu: đội, lịch, sân, tỷ số, bảng và nguồn suất nhánh. Không trả cầu thủ, mã định danh cá nhân, hồ sơ đăng ký, lý do từ chối, quyết định phân xử/lịch sử nội bộ, tài khoản hay hash mật khẩu. GET đọc nhất quán trong transaction và kiểm tra công bố ngay trong lần đọc. `/me` và toàn bộ API quản lý vẫn bắt buộc JWT/phân quyền backend. POST `/competitions/{id}/publication` chỉ BTC của đúng giải. API cúp công khai chiếu DTO riêng, không trả nguyên JSON document nội bộ.

### Kiểm tra và ảnh thật

**Flutter ưu tiên Android — bản trải nghiệm bóng đá phong trào:** Trang chủ dùng banner xanh FootLeague, tìm giải và các trận từ API thật; thanh dưới giữ bốn điểm vào. Trang giải có các mục Tổng quan, Lịch & kết quả, Đội tham dự và Bảng xếp hạng/Bảng đấu/Nhánh đấu hiển thị thành nhiều hàng trên màn hẹp. Lịch nhóm theo lượt/vòng; tên đội có chữ viết tắt và xuống dòng. Chi tiết trận đọc mới `GET /public/matches/{id}`, có nút đi thẳng sang bảng/nhánh hoặc lịch giải. Bảng xếp hạng gọn vừa màn hình; ngày giải và giờ trận hiển thị theo cách đọc Việt Nam. BTC/HLV dùng nút quản lý/đội ngay tại giải, giữ nguyên API và kiểm tra quyền backend. Theme chung áp dụng cho các form, đăng nhập và công cụ quản lý hiện có; không thêm dữ liệu minh họa giả vào app.

Đối chiếu trực tiếp bản này trên Android: tìm giải FootLeague → mở giải → trận → bảng xếp hạng; mở cúp Stage7 KNOCKOUT 4 xem nhánh và nhà vô địch; HLV mở hồ sơ của đúng giải; BTC mở Quản lý giải từ trang giải. [Minh chứng quản lý BTC](docs/evidence/flutter-platform/btc-manage.png), [biên bản kiểm tra](docs/evidence/flutter-platform/verification.json). Giữ app ở Trang chủ, tài khoản BTC, để bấm thử. Các màn/luồng ghi nghiệp vụ khác kế thừa kiểm thử hồi quy, không tuyên bố đã thao tác lại tất cả trên máy ảo trong lượt này.

Kiểm tra bản Flutter này: `flutter analyze` sạch, các test hồi quy không liên quan đạt; 3 widget test luồng công khai đã chạy lại và đạt sau chỉnh sửa (API mô phỏng), gồm tên đội dài ở màn 320/360, tìm giải → trận → bảng và nhánh/đúng nút HLV. Một health integration test vẫn bỏ qua do chưa đặt biến môi trường. APK debug mới đã cài trên `emulator-5554`, dùng API `http://10.0.2.2:5080`. Ảnh Android thật: [Trang chủ](docs/evidence/flutter-platform/home.png), [Trang giải](docs/evidence/flutter-platform/league.png), [Trận đấu](docs/evidence/flutter-platform/match.png), [Xếp hạng](docs/evidence/flutter-platform/standings.png), [Nhánh đấu](docs/evidence/flutter-platform/bracket.png), [Đội HLV](docs/evidence/flutter-platform/hlv-teams.png). Bản này chỉ thay Flutter, không sửa frontend web hoặc schema.

Bản nền tảng: backend build và 11 test đạt; Flutter analyze sạch, 31 test cũ và 2 test nền tảng mới đạt (1 health integration test bỏ qua do chưa đặt biến môi trường). Next.js build/lint và Astryx doctor đạt. API/PostgreSQL thật kiểm tra công bố, quyền, dữ liệu công khai và sửa tỷ số; trình duyệt thật kiểm tra khách tìm giải → lịch/bảng/nhánh, BTC sửa thành **4–2** → khách tải lại thấy đúng, HLV mở hồ sơ 11 cầu thủ. Các ảnh `mobile-*.png` là web ở viewport điện thoại, không phải Android.

Android `emulator-5554`: APK mới đã mở Trang chủ với API thật, vào Trang giải đọc đúng **4–2** và **0–0**; đăng nhập BTC mở Quản lý giải; đổi sang HLV mở **Đội của tôi** của giải Kết Nối, thấy bốn hồ sơ đã duyệt, mỗi hồ sơ 11 cầu thủ. Máy ảo từng báo không phản hồi khi tự động đọc giao diện; sau force-stop và mở lại đã thực hiện được các thao tác trên. Không tính ca sửa tỷ số xuyên suốt trên web là đã chạy lại trên Android. App được giữ ở Trang chủ. [Đối chiếu Android](docs/evidence/platform/android-verification.json), [Trang chủ Android](docs/evidence/platform/android-home.png), [Trang giải Android](docs/evidence/platform/android-league.png), [Quản lý Android](docs/evidence/platform/android-manage.png), [Đội của tôi Android](docs/evidence/platform/android-my-team.png).

[Ảnh tổng hợp từ sáu ảnh chụp web thật](docs/evidence/platform/overview.png). Web hiện là giao diện responsive; chưa xác minh cài đặt PWA/offline.

- API/PostgreSQL thật: `backend/tests/smoke-public-platform.ps1` đã kiểm tra nháp/ẩn trả 404, lịch chưa xếp đủ không công bố được, HLV/BTC khác giải 403, cập nhật tỷ số công khai, trận trực tiếp và loại trừ dữ liệu riêng tư cho league/cúp/vòng bảng. Script tạo demo riêng bằng API đăng ký/duyệt; dùng runner xác thực TEMP như các bước trước.
- Trình duyệt Chrome thật qua Playwright: khách tìm giải → lịch/bảng/nhánh; BTC đăng nhập → sửa tỷ số demo → khách tải lại thấy **4–2**; HLV mở Đội của tôi, đọc đúng 11 cầu thủ, không có nút duyệt. Desktop 1440 và mobile web 390px không tràn ngang toàn trang. Script `backend/tests/platform-browser.cjs`, Playwright cài trong `%TEMP%\FootLeague-browser`; mật khẩu chỉ truyền qua biến môi trường của tiến trình kiểm thử, không ghi log/repo.
- Web build/lint và Astryx doctor đã đạt. Backend build sạch, 11 test logic đã đạt. Flutter analyze sạch; 31 test cũ đạt, 1 integration health test bỏ qua vì chưa đặt biến URL; 2 test mới Trang chủ/tìm giải/trận công khai và lỗi/thử lại/danh sách trống đạt. APK debug đã build thành công. Đây là widget test API mô phỏng, khác kiểm thử trình duyệt/API thật ở trên.

Ảnh desktop: [Trang chủ](docs/evidence/platform/desktop-home.png), [Trang giải](docs/evidence/platform/desktop-league.png), [Quản lý giải](docs/evidence/platform/desktop-manage.png).

Ảnh mobile web: [Trang chủ](docs/evidence/platform/mobile-home.png), [Trang giải](docs/evidence/platform/mobile-league.png), [Quản lý giải](docs/evidence/platform/mobile-manage.png), [Đội của tôi](docs/evidence/platform/mobile-my-team.png). [Báo cáo API](docs/evidence/platform/api-verification.json), [báo cáo trình duyệt](docs/evidence/platform/browser-verification.json).

## Giai đoạn 7 — loại trực tiếp và vòng bảng → loại trực tiếp

**Giai đoạn 7 — chờ xác nhận.** Tạo giải chọn **Loại trực tiếp** hoặc **Vòng bảng + loại trực tiếp**; cấu hình một/hai lượt, chung kết một trận, có/không hiệp phụ trước luân lưu, số bảng và suất đi tiếp. Đăng ký/duyệt đội như 6.2, rồi mở **Chi tiết giải → Bảng đấu / Nhánh đấu**. BTC sắp thứ tự hạt giống bằng nút lên trước khi tạo. HLV cùng giải chỉ xem. Tối đa 128 đội; mỗi bảng cần ít nhất hai đội, số suất không vượt số đội của bảng nhỏ nhất.

- Nhánh dùng chung cho hai mẫu, seeding đối xứng (1 gặp hạt giống cuối); đội thiếu được miễn đấu. Vòng đầu của số đội không phải lũy thừa 2 hiển thị sơ loại/miễn đấu. Miễn đấu không có trận hoặc tỷ số giả. Mã trận nhánh giữ nguyên khi thay đội ở trận chưa đấu.
- Hai lượt đảo chủ/khách; cộng bàn theo mã đội, không tính bàn sân khách. Chỉ xác định đội thắng khi đủ lượt. Nếu tổng hòa, BTC nhập bàn hiệp phụ riêng (nếu điều lệ yêu cầu), rồi luân lưu riêng ở lượt cuối nếu vẫn hòa. Không nhập luân lưu khi tổng đã phân thắng thua; luân lưu phải khác nhau. Bàn hiệp phụ cộng vào tổng, luân lưu không cộng vào bàn trận.
- Vòng bảng dùng vòng tròn một lượt và cùng bộ tính xếp hạng/điểm/tiêu chí phụ đã lưu ở 6.1. Chia bảng theo thứ tự hạt giống kiểu zíc-zắc. Với 2 bảng, 2 suất: hạng 1 bảng 1 gặp hạng 2 bảng 2; hạng 2 bảng 1 gặp hạng 1 bảng 2. Màn hình ghi nguồn từng suất. Khi thứ hạng đi tiếp chưa tách được sau mọi tiêu chí, bấm chuyển đội sẽ báo chờ BTC phân xử; BTC sắp thứ tự đội đồng hạng và nhập lý do. Backend kiểm tra chỉ đổi trong nhóm đồng hạng; lưu thứ tự, lý do, người, thời điểm và lịch sử quyết định trước khi chuyển đội.
- Nhập lại cùng kết quả/gọi tạo lại không tạo nhánh hoặc chuyển đội trùng. Sửa kết quả cập nhật đội ở trận sau chưa đấu. Nếu trận phụ thuộc đã có tỷ số, trả lỗi xung đột và không lưu bất kỳ thay đổi nào. Nếu sửa vòng bảng tạo đồng hạng khi nhánh chưa đấu, tạm chờ phân xử rồi tiếp tục, giữ mã trận. Kết quả sai/thiếu quyền bị từ chối ở backend.

Lưu trữ: migration **`20261130092212_TournamentDocuments`** thêm `tournament_documents` (PK/FK `competition_id`, `state jsonb`). Document chứa cấu hình, các đội nguồn, bảng, trận có UUID, nhánh, tỷ số và quyết định. Mỗi thay đổi khóa hàng giải và thay document trong một transaction, nên không lưu nhánh dở dang. Đây là cách lưu gọn cho MVP; tham chiếu đội và tính nhất quán nhánh được backend kiểm tra, chưa chuẩn hóa từng trận cúp thành bảng SQL riêng. Các bảng `fixtures`/`fixture_results`/lịch league của Giai đoạn 6 giữ nguyên; không chuyển đổi dữ liệu cũ.

API (JWT, BTC đúng giải ghi; BTC/HLV đúng giải đọc): `GET /competitions/{id}/tournament`; `POST .../generate` với `seeds` là đủ mã đội đã duyệt theo thứ tự; `POST .../matches/{matchId}/result` với `{home,away,extraHome?,extraAway?,penaltyHome?,penaltyAway?}`; `POST .../decision` với `{group:0,order:[...],reason:"..."}`; `POST .../qualify`. `home/away` là bàn 90 phút; các trường phụ nhập cả cặp hoặc để null. Lỗi nghiệp vụ trả 400 `errors.tournament`; quyền 401/403. Kết quả cúp dùng endpoint này, không dùng endpoint tỷ số league.

### Kết quả kiểm thử 7

Codex tự triển khai. Backend build sạch; 11 test (gồm 4 test bộ nhánh) đã đạt; sau bổ sung trạng thái chờ phân xử đã chạy lại đúng 4 test nhánh và đạt. Flutter analyze sạch; 18 widget test không bị ảnh hưởng đạt ở lượt đầu; test league tạo giải được sửa cách cuộn sau khi thêm cấu hình, chạy lại 3 ca đạt. Hai widget test mới (HLV xem vô địch/luân lưu, tạo cúp từ form thực) đều đạt và được chạy lại sau thay đổi liên quan. APK debug build đạt. Không dùng thư viện xếp lịch/nhánh đấu ngoài dự án.

API/PostgreSQL thật, script `backend/tests/smoke-tournaments.ps1` dùng runner xác thực bên ngoài Git như Giai đoạn 6:

| Ca | Giải demo | Kết quả |
| --- | --- | --- |
| Cúp 5 đội, một trận | `896afd34-eb90-459b-aa96-92e7cd63de20` | 3 suất miễn không tạo trận, 4 trận thực đấu, 1 nhà vô địch. |
| Cúp 4 đội, bán kết 2 lượt, CK 1 trận | `57630af7-9050-4597-aabc-3c95c43286d1` | 5 trận; bán kết 1–0 và lượt về 1–0 hòa tổng, luân lưu 4–5 đúng đội lượt về; xác định nhà vô địch. |
| 10 đội, 2 bảng × 5, lấy 2 | `0e94b1aa-2cde-4124-b278-f6f311ba66ab` | 20 trận bảng; hòa mọi tiêu chí phải chờ; lưu phân xử cả hai bảng, đối chiếu đúng bốn đội và nguồn suất; 2 bán kết + 1 chung kết; đối chiếu nhà vô địch bằng mã đội. |

Đã kiểm tra qua API: tạo/nhập lại idempotent, đảo chủ/khách, chưa đủ lượt chưa có đội thắng, sửa đổi đội ở trận sau chưa đấu, từ chối sửa khi trận sau đã có kết quả và GET xác nhận toàn document giữ nguyên, HLV ghi 403/BTC khác giải đọc 403. Ca sửa vòng bảng đang hòa rồi phân xử lại cũng giữ UUID chung kết; xung đột sửa vòng bảng sau khi nhánh đã đấu bị chặn và GET giữ nguyên. Sau migration đọc lại giải league cũ vẫn có 12 trận và bảng 4 đội.

Minh chứng API: [tổng hợp](docs/evidence/7-android/verification.json), [cúp 5](docs/evidence/7-android/cup5.json), [cúp 4](docs/evidence/7-android/cup4.json), [vòng bảng 10 đội](docs/evidence/7-android/groups10.json), [sửa khi chờ phân xử](docs/evidence/7-android/pending-correction.json), [xung đột sau vòng bảng](docs/evidence/7-android/group-correction-conflict.json). Dữ liệu đội/cầu thủ demo được chuẩn bị qua API đăng ký/duyệt; không tính là thao tác UI Android.

Nền tảng: `apps/web-admin` có khung Next.js/Astryx với dữ liệu mẫu tĩnh; chưa có luồng vận hành giải thật/PWA (không thấy manifest/service worker). Giai đoạn 7 triển khai giao diện Flutter Android; không xác nhận web/PWA đã chạy.

Android thực tế: APK mới cài trên `emulator-5554`, BTC đăng nhập, mở **Stage7 KNOCKOUT 4 → Chi tiết giải → Bảng đấu / Nhánh đấu**. Đối chiếu đúng 5 trận, lượt đi/về đảo đội, bán kết tổng hòa có LL 4–5, chung kết 2–1 và vô địch **Doi 1 - Cup 4** với GET mới. [Ảnh nhánh đấu](docs/evidence/7-android/bracket.png), [đối chiếu Android/API](docs/evidence/7-android/android-verification.json). App giữ ở nhánh đấu. Ca vận hành trọn ba giải được chạy qua API/PostgreSQL thật; không tính là đã nhập mọi trận trên Android. Máy ảo cần khởi động lạnh do phản hồi chậm; không xóa dữ liệu. APK: `apps/mobile-app/build/app/outputs/flutter-apk/app-debug.apk`.

Demo nhanh: dùng BTC `btc@footleague.test` hoặc HLV `hlv.android63@footleague.test` (mật khẩu demo đã thiết lập, không lưu Git), chọn một trong ba giải Stage7 nêu trên. Các giải này đã có nhà vô địch để đối chiếu. Để vận hành từ đầu, tạo giải mới, chọn thể thức/điều lệ, cấp quyền HLV như 6.2, đăng ký/duyệt đội, sắp hạt giống rồi tạo bảng/nhánh. Chạm trận để nhập/sửa tỷ số; với vòng bảng, hoàn tất bảng, lưu phân xử khi cần và bấm chuyển đội. Không xóa kết quả demo để làm lại.

## Nghiệm thu tổng hợp Giai đoạn 6

**Giai đoạn 6 — chờ duyệt bản demo.** Codex tự thực hiện lần nghiệm thu này, không gọi Antigravity. Kế thừa kết quả 6.1–6.6 và ảnh đã ghi bên dưới; không chạy lại build/test khi không sửa mã.

| Phạm vi | Kết quả sử dụng |
| --- | --- |
| 6.1 tạo/đọc giải, quyền | Kế thừa API/PostgreSQL, Flutter và hồi quy 6.3 đã ghi; không tạo lại bộ test. |
| 6.2 hồ sơ/11–25 cầu thủ/duyệt | Kế thừa API và ca HLV đóng/mở lại hồ sơ bị từ chối đã nghiệm thu, đủ 11 mã cầu thủ. |
| 6.3 ghép cặp hai lượt | Kế thừa ca API 0/1/2/4/5 đội và Android 4 đội, 6 vòng/12 trận. |
| 6.4 sân/giờ | Đã có ảnh đổi 15:30 → 16:30, trùng sân, trùng đội và GET xác nhận toàn bộ lịch cũ giữ nguyên. Không chạy lại. |
| 6.5–6.6 tích hợp Android | Chạy mới ca BTC nhập 2–1 → HLV mở lại lịch và bảng trên giải riêng, đạt như mô tả dưới. |

Giải riêng **Demo nghiem thu Giai doan 6**, mã `311a814e-67a8-42bb-a03a-8689d671769c`, chuẩn bị qua API với 2 đội đã duyệt (mỗi đội 11 cầu thủ), 2 trận hai lượt; chưa gán sân/giờ. Không thay dữ liệu của các giải demo cũ.

**Thực hiện trực tiếp trên Android `emulator-5554`:** BTC mở lịch thấy 2 trận chưa nhập, mở bảng thấy hai đội đều 0 trận/0 điểm; nhập 2–1 cho trận lượt đi **Demo6 - Sao Vang → Demo6 - Sao Xanh**. Sau đó đổi sang HLV, mở lại lịch: lượt đi 2–1, lượt về vẫn chưa nhập, không có quyền sửa. Mở lại bảng: Sao Vàng 1 trận, 1 thắng, 2 bàn thắng/1 bàn thua, hiệu số +1, 3 điểm; Sao Xanh 1 trận, 1 thua, 1 bàn thắng/2 bàn thua, hiệu số −1, 0 điểm. Mỗi đội tăng đúng 1 trận; điểm theo điều lệ thắng 3/hòa 1/thua 0. GET mới bằng HLV xác nhận chỉ 1 trận có tỷ số và các chênh lệch khớp. App giữ ở bảng HLV.

Minh chứng mới: [lịch BTC trước](docs/evidence/stage6-android/btc-schedule-before.png), [bảng BTC trước](docs/evidence/stage6-android/btc-standings-before.png), [BTC nhập 2–1](docs/evidence/stage6-android/btc-score-input.png), [lịch HLV sau](docs/evidence/stage6-android/hlv-schedule-after.png), [bảng HLV sau đủ cột](docs/evidence/stage6-android/hlv-standings-after.png), [API trước](docs/evidence/stage6-android/before-api.json), [API sau và xác nhận chênh lệch](docs/evidence/stage6-android/after-api.json).

### Kịch bản trình diễn 3–5 phút

Chuẩn bị backend/PostgreSQL theo mục chạy Windows bên dưới, mở APK debug tại `apps/mobile-app/build/app/outputs/flutter-apk/app-debug.apk`. BTC dùng `btc@footleague.test`, HLV dùng `hlv.android63@footleague.test`, mật khẩu demo đã thiết lập trên laptop (không lưu trong Git).

1. **0:00–0:45:** Đăng nhập BTC → chọn **Demo nghiem thu Giai doan 6** → Hồ sơ đăng ký đội: chỉ ra hai hồ sơ đã duyệt, mỗi đội 11 cầu thủ. Nêu rõ hồ sơ của giải này được chuẩn bị qua API; minh chứng thao tác 6.2 nằm ở mục nghiệm thu riêng.
2. **0:45–1:30:** Mở Lịch thi đấu: hai vòng đảo chủ/khách. Lượt đi đã lưu 2–1 từ lần nghiệm thu; lượt về còn **Chưa có kết quả**. Mở Bảng xếp hạng, ghi nhận hiện tại mỗi đội 1 trận, điểm 3/0 và hiệu số +1/−1.
3. **1:30–2:30:** Quay về lịch → lượt về **Sao Xanh (chủ nhà) — Sao Vàng (khách)** → Nhập kết quả **2–1** → Lưu. Chỉ thực hiện nếu lượt về vẫn chưa nhập; không xóa kết quả để làm lại demo.
4. **2:30–3:30:** Đổi tài khoản HLV → cùng giải → Lịch thi đấu: cả hai tỷ số đọc lại đúng, chỉ có Xem kết quả. Mở bảng: mỗi đội tăng từ 1 lên 2 trận, mỗi đội 1 thắng/1 thua, 3 bàn thắng/3 bàn thua, hiệu số 0, 3 điểm; hai đội đồng hạng 1. Đây là dữ liệu mong đợi sau khi chạy thêm lượt về, khác ảnh nghiệm thu chỉ có lượt đi.
5. **3:30–4:30:** Mở ảnh 6.4 bên dưới để chỉ ra đổi giờ/trùng sân và lịch cũ giữ nguyên; nếu cần hồ sơ bị từ chối, chuyển giải **Demo Android 6.2 - Khoi dong lai** bằng HLV `hlv.android62@footleague.test` và chỉ ra lý do + 11 cầu thủ.

Không phát hiện lỗi mới trong ca tích hợp. Giới hạn: APK debug; bước này không bổ sung công bố lịch, trọng tài gửi/duyệt kết quả, khán giả công khai hoặc các thể thức khác. Các chức năng đó chưa thuộc phần 6.1–6.6 đã triển khai. Thông báo trùng đội từng bị cắt cuối đã được đặt `errorMaxLines` trong đợt UI trước; chưa có ảnh Android mới riêng cho phần xuống dòng này, không ảnh hưởng minh chứng chặn trùng và bảo toàn lịch cũ.

## Demo 6.2 trên Windows

1. Ở Terminal 1, thực hiện mục **Chạy demo 6.1 trên Windows** bên dưới. Lệnh `database update` áp dụng cả `InitialLeagues` và `TeamRegistrations`. Nếu API phiên bản trước đang chạy, dừng terminal API bằng Ctrl+C trước khi build. Đăng nhập `btc@footleague.test` trên app để chọn hoặc tạo một giải.
2. Ở PowerShell đã cấu hình `ConnectionStrings__Postgres`, cấp tài khoản HLV quyền đăng ký vào **đúng giải**. Nếu API đang chiếm terminal, dùng terminal mới và lặp lại khối cấu hình `$pg` bên dưới trước. Lệnh cấp quyền chỉ chạy trong Development.

```powershell
cd C:\stadiumFB
docker exec footleague-postgres psql -U footleague -d footleague -c "select id, name from competitions order by name"
$env:FOOTLEAGUE_LEAGUE_ID = Read-Host 'Dán id giải cần demo'
$env:FOOTLEAGUE_MANAGER_EMAIL = 'hlv@footleague.test'
$credential = Get-Credential -UserName $env:FOOTLEAGUE_MANAGER_EMAIL -Message 'Đặt mật khẩu HLV demo (ít nhất 12 ký tự)'
$env:FOOTLEAGUE_DEMO_PASSWORD = $credential.GetNetworkCredential().Password
dotnet run --no-build --project backend/src/FootLeague.Api -- --grant-manager
Remove-Item Env:\FOOTLEAGUE_DEMO_PASSWORD
```

3. Trên **Danh sách giải**, chọn biểu tượng **Đổi tài khoản** và đăng nhập bằng `hlv@footleague.test`. Chọn giải → **Hồ sơ đăng ký đội → Đăng ký đội**. Lưu tên đội rồi thêm cầu thủ, chẳng hạn SV01 đến SV11. Chạm vào một cầu thủ để sửa, hoặc dùng biểu tượng thùng rác để xóa. Thoát và mở lại hồ sơ để xem các lần lưu nháp.
4. Thử gửi ở 10 cầu thủ, đọc số còn thiếu, thêm người thứ 11 rồi **Gửi duyệt**. Khi trạng thái là **Chờ duyệt**, HLV thấy danh sách đã khóa. Mã được bỏ khoảng trắng hai đầu và chuẩn hóa sang chữ hoa. Một mã chỉ có một đăng ký trong toàn giải, kể cả hồ sơ nháp.
5. Đổi sang `btc@footleague.test`, mở cùng giải → **Hồ sơ đăng ký đội**, chọn đội, kiểm tra danh sách rồi bấm **Duyệt hồ sơ** hoặc **Từ chối hồ sơ** và nhập lý do. Đăng nhập lại bằng HLV để xem kết quả. Để demo cả hai kết quả, tạo hai hồ sơ riêng.

Để chạy kiểm thử PostgreSQL thật từ thư mục gốc, dùng `dotnet build backend/FootLeague.sln` rồi `node backend/tests/smoke-registration.mjs` (Node 22+). Script tạo giải khi database tạm còn ở schema 6.1, nâng cấp, kiểm tra các yêu cầu đồng thời và đọc lại hồ sơ qua API. Database tạm được xóa sau kiểm thử.

## Nghiệm thu Giai đoạn 6.2

**Giai đoạn 6.2 — đã nghiệm thu.** Ca Android còn mở đã đạt trên `emulator-5554`.

Hồ sơ demo được chuẩn bị **qua API 6.2**: HLV tạo hồ sơ, thêm và gửi 11 cầu thủ; BTC từ chối hồ sơ kèm lý do. Việc chuẩn bị và từ chối hồ sơ này không được tính là thao tác đã kiểm tra trên giao diện Android.

- Giải: `Demo Android 6.2 - Khoi dong lai` (`1d77abee-868e-41dd-a1a4-eb0c76769d5d`).
- Đội: `Android62 - Ho so tu choi`; mã hồ sơ: `4191c0de-b83c-46d8-a5ac-cc2bfc01566c`.
- HLV sở hữu hồ sơ: `hlv.android62@footleague.test`.

**Đã kiểm tra trực tiếp trên Android:** HLV đăng nhập và mở hồ sơ, đóng hẳn ứng dụng bằng lệnh dưới đây, xác nhận tiến trình đã dừng và giữ nguyên dữ liệu ứng dụng:

```powershell
adb -s emulator-5554 shell am force-stop vn.footleague.footleague_mobile
```

Sau đó chạm biểu tượng **FootLeague** trong danh sách ứng dụng Android để mở lại. Phiên HLV được giữ lại. Đi qua **Danh sách giải → Chi tiết giải → Hồ sơ đăng ký đội** và mở đúng hồ sơ demo. Kết quả đọc lại trên giao diện:

- Trạng thái **Đã từ chối**; số lượng **11/25 cầu thủ**.
- Lý do khớp nguyên văn: **ANDROID62: Hồ sơ thiếu xác nhận của nhà trường. Giữ nguyên danh sách 11 cầu thủ đã gửi.**
- Đã cuộn danh sách và đối chiếu đủ 11 mã: `A62-01`, `A62-02`, `A62-03`, `A62-04`, `A62-05`, `A62-06`, `A62-07`, `A62-08`, `A62-09`, `A62-10`, `A62-11`.
- Tên và mã cầu thủ khớp danh sách lúc gửi; yêu cầu GET mới qua API xác nhận trạng thái, lý do và danh sách lưu trong PostgreSQL vẫn khớp.

Minh chứng sau khi mở lại: [Đầu hồ sơ: trạng thái, lý do và danh sách](docs/evidence/6.2-android/after-reopen-top.png), [Cuối danh sách: các cầu thủ còn lại đến A62-11](docs/evidence/6.2-android/after-reopen-bottom.png).

## Giai đoạn 6.6 — bảng xếp hạng

**6.6 — chờ xác nhận.** Vào **Chi tiết giải → Bảng xếp hạng** (BTC/HLV có quyền xem giải). Kéo ngang để xem đủ các cột. API `GET /competitions/{id}/standings` tính từ các đội đã nằm trong lịch và kết quả mới nhất: chưa nhập không tính, 0–0 tính hòa. Đọc điểm thắng/hòa/thua và tiêu chí phụ theo `priority`/`direction` từ điều lệ PostgreSQL; đồng hạng 1, 2, 2, 4. Không tạo bảng tổng hợp hay migration mới.

Codex làm API/tính điểm, tích hợp và kiểm thử. Antigravity nhận việc thực tế, viết bản đầu `standings.dart` rồi bị quota `RESOURCE_EXHAUSTED (429)`; Codex hoàn thiện các bước còn lại. Backend build sạch, 7 test đạt; Flutter analyze sạch, 4 widget test liên quan đạt (API mô phỏng). API/PostgreSQL thật: dùng cặp Rồng Đỏ — Đại Bàng chưa nhập trong demo 6.3, kiểm tra chưa đá → 0–0 → sửa 2–1, mỗi đội đúng 1 trận và hiệu số +1/−1; kiểm tra bằng điểm qua hiệu số, bàn thắng và đồng hạng, BTC/HLV cùng dữ liệu, BTC khác giải 403 và chưa đăng nhập 401. Kết thúc demo hai trận đã nhập đều 2–1. [Minh chứng API](docs/evidence/6.6-android/api.json); script `backend/tests/smoke-standings.ps1` dùng runner xác thực TEMP giống 6.5, cần cặp chưa nhập để chạy ca đầu, không tự xóa kết quả hiện có.

Android `emulator-5554`: Codex cài APK mới, đăng nhập HLV, đi từ Chi tiết giải vào bảng, đối chiếu đủ 4 đội với API: Hổ Vàng/Rồng Đỏ đồng hạng 1, 3 điểm, hiệu số +1; Đại Bàng/Sư Tử đồng hạng 3, 0 điểm, hiệu số −1; mỗi đội 1 trận. [Ảnh đầy đủ cột](docs/evidence/6.6-android/standings-wide.png), [ảnh dọc](docs/evidence/6.6-android/standings.png). App giữ ở bảng xếp hạng ngang để xem đủ cột. Ca chuyển chưa đá/0–0/2–1 và tiêu chí phụ chạy qua API thật; Android kiểm tra bảng cuối cùng, không tính là đã nhập lại toàn bộ ca trên UI.

## Giai đoạn 6.5 — nhập kết quả trận đấu

**6.5 — chờ xác nhận.**

BTC mở **Chi tiết giải → Lịch thi đấu → Nhập kết quả / Sửa kết quả**. Hai ô tỷ số gắn với tên đội chủ nhà và đội khách. HLV dùng **Xem kết quả**, chỉ đọc. Chưa nhập hiển thị riêng với hòa 0–0; lưu lỗi giữ nội dung đang nhập.

API đọc/ghi: `GET/POST /competitions/{leagueId}/schedule/{fixtureId}/result`, dữ liệu ghi `{ "homeScore": 2, "awayScore": 1 }`. Cả hai là số nguyên từ 0 đến 2147483647. Chỉ BTC đúng giải được ghi; BTC/HLV có quyền trong giải được đọc. `result: null` nghĩa là chưa nhập. Kết quả lưu ở `fixture_results`, khóa chính `fixture_id`, có ràng buộc điểm không âm, người cập nhật và thời điểm. Đây là nhập trực tiếp bởi BTC; luồng trọng tài gửi/duyệt và bảng xếp hạng thuộc bước sau.

Migration mới: `20261126192456_FixtureResults`. Áp dụng bằng lệnh migration trong phần chạy backend bên dưới. Dùng lại tài khoản BTC/HLV và giải demo 6.3. Không cần tạo lại dữ liệu.

Kiểm tra 6.5: Codex build backend 0 lỗi/cảnh báo, 6 test backend đạt; hồi quy `smoke-schedule.mjs` qua PostgreSQL riêng đạt (database kiểm thử đã dọn). Antigravity chạy analyze sạch và 19 test Flutter dùng API mô phỏng đạt, gồm nhập/sửa, null/0–0, giữ form khi lỗi, chống gửi trùng, quyền HLV và tên đội dài. Codex đã kiểm tra riêng lớp gọi API/model.

Antigravity chạy API/PostgreSQL thật trên giải demo 6.3: chưa nhập → 0–0 → 2–1; từ chối số âm, thiếu tỷ số, số thập phân, vượt int32, HLV ghi, BTC giải khác ghi/đọc. GET sau từng yêu cầu từ chối vẫn 2–1, schedule GET cũng khớp. Codex đối chiếu trực tiếp PostgreSQL `2|1` và kiểm tra ghi chưa đăng nhập trả 401, dữ liệu giữ nguyên. [Minh chứng API](docs/evidence/6.5-android/api-smoke-evidence.json). Script `backend/tests/smoke-results.ps1` dùng runner xác thực bên ngoài Git qua tham số `-Runner`; mặc định nghiệm thu bắt đầu từ trận chưa có kết quả, không tự xóa kết quả đang có.

**Android thực tế (`emulator-5554`):** Antigravity build/cài APK debug, BTC mở trận Hổ Vàng — Sư Tử, lưu 2–1 trên UI, rồi đổi tài khoản HLV và mở lại cùng trận. Giao diện hiển thị đúng hai đội và 2–1, có nhãn chỉ xem, không có ô nhập/nút lưu. Codex đã xem ảnh và XML đối chiếu. [Ảnh HLV xem kết quả](docs/evidence/6.5-android/hlv-result.png). App được giữ ở màn kết quả của HLV. Các ca dữ liệu không hợp lệ/quyền bị từ chối được kiểm tra qua API và widget, không tính là thao tác Android. Lỗi công cụ đăng nhập UTF-8 thiếu BOM đã sửa trong script TEMP rồi chạy lại thành công; không thay mã ứng dụng vì lỗi này.

## Giai đoạn 6.4 — xếp sân và giờ thi đấu

**6.4 — chờ xác nhận.**

BTC vào **Chi tiết giải → Lịch thi đấu**, chạm một trận để nhập/sửa sân, ngày `YYYY-MM-DD` và giờ `HH:mm`, rồi **Lưu sân và giờ**. Trận chưa được xếp hiển thị **Chưa xếp sân/giờ**. HLV chỉ xem, có nút **Tải lại** để đọc lịch mới nhất.

Giờ nhập luôn là giờ Việt Nam (UTC+7), lưu `timestamptz` UTC và trả lại UTC+7, không phụ thuộc múi giờ điện thoại. Sân được nhập bằng tên; kiểm tra trùng có chuẩn hóa khoảng trắng và chữ hoa/thường. Trong cùng giải, hai trận không được cùng sân hoặc chung đội ở đúng một thời điểm bắt đầu. **Chỉ xét giờ bắt đầu**, chưa xét khoảng thời gian thi đấu. Chính trận đang sửa được loại khỏi kiểm tra. Lỗi giữ nguyên lịch đã lưu và nội dung đang nhập trên form.

Migration `20261126030728_ScheduleAssignments` thêm bảng `schedule_assignments`, liên kết với trận có sẵn; không thay mã trận, vòng hoặc cặp đội. `POST /competitions/{id}/schedule/{fixtureId}/assignment` kiểm tra quyền BTC theo giải, khóa hàng giải và lưu trong giao dịch. GET lịch trả thêm `assignment` (hoặc `null`) và `canAssign`.

Dùng các lệnh khởi động/migration/Flutter tại mục 6.3 bên dưới. Tái sử dụng giải **Demo Android 6.3 - 4 doi**, tài khoản BTC `btc@footleague.test` và HLV `hlv.android63@footleague.test`.

Kiểm thử API/PostgreSQL thật cho 6.4 đã được bổ sung vào `node backend/tests/smoke-schedule.mjs`, dùng database riêng. Widget test `assignment_test.dart` dùng API mô phỏng để kiểm tra giữ nội dung và hiển thị lỗi trường khi lưu thất bại; kiểm thử định dạng giờ không dựa vào múi giờ thiết bị.

Kết quả các lần chạy trong quá trình triển khai 6.4:

- **API/PostgreSQL thật:** lưu/GET, đổi giờ, lưu lại chính trận đang sửa, trùng sân (kể cả khác hoa/thường và khoảng trắng), trùng đội, HLV/BTC giải khác sửa và yêu cầu chưa đăng nhập đều cho kết quả đúng. GET xác nhận lỗi không đổi lịch cũ. Hai yêu cầu đồng thời chỉ một yêu cầu được lưu khi xung đột; giờ khác nhau được phép theo phạm vi 6.4. Đã kiểm tra chuyển UTC+7 qua ngày UTC trước đó. Bộ kiểm thử lịch 6.3 trong cùng script cũng đạt.
- **Migration:** `ScheduleAssignments` đã áp dụng trên database kiểm thử riêng `footleague_schedule_a717ae70dd6b44fc926f24b34badf306` (đã dọn sau kiểm thử) và database demo `footleague`. Đối chiếu demo xác nhận cả 12 mã trận, vòng và cặp đội giữ nguyên.
- **Build/test:** backend build 0 cảnh báo/lỗi, 6/6 test đạt; Flutter analyze không có vấn đề, 11 test đạt và 1 test tích hợp health ban đầu bỏ qua do chưa đặt URL. Test health này sau đó chạy riêng với backend/PostgreSQL thật và đạt. APK debug build thành công. Kiểm thử form lỗi dùng API mô phỏng, không tính là kiểm thử API/PostgreSQL thật.
- **Android `emulator-5554`:** BTC vào lịch giải demo, chọn trận Hổ Vàng — Sư Tử, vòng 1 (`83a5fcfb-171f-4f42-9294-d6a501ff81e4`), nhập và lưu **SanA-TDMU, 10/01/2027, 15:30 giờ Việt Nam**. Mở lại form thấy đúng sân/ngày/giờ. Đổi sang `hlv.android63@footleague.test`, mở lịch thấy cùng giá trị và không sửa được trận. GET mới khớp giao diện; PostgreSQL lưu `2027-01-10 08:30 UTC`.
- **Kiểm tra Android bổ sung:** BTC đổi trận Hổ Vàng — Sư Tử từ 15:30 sang **16:30**, cùng sân/ngày; GET mới khớp và sau khi khởi động lại vẫn hiển thị 16:30. PostgreSQL lưu `2027-01-10 09:30 UTC`. Trên form trận Rồng Đỏ — Đại Bàng, nhập SanA-TDMU cùng ngày/16:30 bị chặn do trùng sân. Trên form Đại Bàng — Hổ Vàng, nhập SanB-TDMU cùng ngày/16:30 bị chặn do trùng đội. Cả hai form giữ nguyên ba giá trị đã nhập; GET mới sau từng lần xác nhận toàn bộ 12 trận và lịch đã lưu không đổi. Hai trận thử xung đột vẫn chưa có sân/giờ.
- **Quan sát còn lại:** thông báo trùng đội trên Android bị rút gọn phần cuối bằng dấu `…` (XML có đủ nội dung). Đây là hạn chế hiển thị, không ảnh hưởng chặn lưu. Máy ảo từng không nhận chữ khi khôi phục phiên; khởi động lại Android rồi kiểm tra thành công. Không kiểm tra chồng lấn theo thời lượng vì ngoài phạm vi.

Minh chứng bổ sung: [đổi giờ](docs/evidence/6.4-android/btc-time-changed.png), [lỗi trùng sân](docs/evidence/6.4-android/btc-venue-conflict.png), [lỗi trùng đội](docs/evidence/6.4-android/btc-team-conflict.png), [GET sau trùng sân](docs/evidence/6.4-android/after-venue-conflict.json), [GET sau trùng đội](docs/evidence/6.4-android/after-team-conflict.json).

Minh chứng: [BTC nhập form](docs/evidence/6.4-android/btc-form.png), [BTC lưu thành công](docs/evidence/6.4-android/btc-saved.png), [mở lại form](docs/evidence/6.4-android/btc-reopened-form.png), [HLV xem lịch](docs/evidence/6.4-android/hlv-schedule.png), [kết quả đối chiếu](docs/evidence/6.4-android/verification.json). Ảnh `btc-validation-error.png` ghi nhận lần nhập thiếu ngày/giờ bị từ chối trước khi nhập lại thành công, không phải minh chứng lưu thành công.

## Giai đoạn 6.3 — lịch vòng tròn hai lượt

**Giai đoạn 6.3 — chờ xác nhận.** Đã triển khai và hoàn tất kiểm thử trong phạm vi ghép cặp, chia vòng và xem lịch.

Từ **Chi tiết giải → Lịch thi đấu**, BTC xem đội đã duyệt và bấm **Tạo lịch thi đấu**. Cần ít nhất 2 đội; hồ sơ nháp/chờ duyệt/từ chối không được tính. HLV có quyền theo giải xem cùng lịch và không có nút tạo. Các API `GET/POST /competitions/{id}/schedule` đều kiểm tra quyền ở backend.

Thuật toán C# do dự án tự viết sinh hai lượt đảo chủ nhà/đội khách, mỗi đội tối đa một trận/vòng. Số đội lẻ có đội nghỉ mỗi vòng. PostgreSQL lưu `fixture_schedules`, `fixture_rounds`, `fixtures` trong một giao dịch; khóa hàng giải và khóa chính theo giải ngăn tạo trùng khi bấm lại hoặc gửi đồng thời. GET đọc lịch đã lưu; đội duyệt thêm không tự thay đổi lịch. Mã trận `fixtures.id` giữ độc lập với sân/giờ sẽ bổ sung sau. Giai đoạn này chưa phân sân, ngày giờ, tỷ số hay bảng xếp hạng.

### Chạy demo 6.3 trên Windows

Mở Docker Desktop. Terminal 1 tại `C:\stadiumFB`, dùng container và dữ liệu demo hiện có:

```powershell
Set-Location C:\stadiumFB
docker start footleague-postgres
# Dừng API cũ bằng Ctrl+C tại terminal đang chạy API trước khi build.
dotnet build backend/FootLeague.sln
$pg = [System.Data.Common.DbConnectionStringBuilder]::new()
$pg['Host'] = '127.0.0.1'
$pg['Port'] = [string]((docker port footleague-postgres 5432/tcp | Select-Object -First 1) -split ':')[-1]
$pg['Database'] = [string](docker exec footleague-postgres printenv POSTGRES_DB)
$pg['Username'] = [string](docker exec footleague-postgres printenv POSTGRES_USER)
$pg['Password'] = [string](docker exec footleague-postgres printenv POSTGRES_PASSWORD)
$env:ConnectionStrings__Postgres = $pg.ConnectionString
dotnet tool restore
dotnet tool run dotnet-ef database update --project backend/src/FootLeague.Infrastructure --startup-project backend/src/FootLeague.Api
dotnet run --no-build --project backend/src/FootLeague.Api
```

Máy mới chưa có container thực hiện phần thiết lập Docker Compose bên dưới trước. Migration mới là `20261125000443_DoubleRoundRobinFixtures`.

Terminal 2:

```powershell
Set-Location C:\stadiumFB\apps\mobile-app
Invoke-RestMethod http://localhost:5080/health
# Bỏ qua lệnh launch nếu máy ảo đã mở.
flutter emulators --launch FootLeague_API_34
flutter devices
flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:5080
```

Giải demo **Demo Android 6.3 - 4 doi**, mã `ed78e78c-a0b4-4091-ab72-0796c8ca326c`, có Đại Bàng, Hổ Vàng, Sư Tử, Rồng Đỏ đã duyệt, mỗi đội 11 cầu thủ. Đăng nhập BTC `btc@footleague.test` để tạo/xem lịch; đổi tài khoản sang `hlv.android63@footleague.test` để xem lịch. Dùng mật khẩu demo đã thiết lập, không lưu mật khẩu trong Git. Hồ sơ bốn đội được chuẩn bị qua API, không tính là thao tác đăng ký đã kiểm tra trên Android.

Để chuẩn bị **giải demo mới chưa có lịch**, chạy từ thư mục gốc khi API đã mở (script chỉ tạo giải và duyệt đội; BTC sẽ bấm tạo lịch trên app):

```powershell
Set-Location C:\stadiumFB
$credential = Get-Credential -UserName 'btc@footleague.test' -Message 'Mật khẩu BTC demo'
$env:FOOTLEAGUE_DEMO_PASSWORD = $credential.GetNetworkCredential().Password
$env:FOOTLEAGUE_DEMO_OUTPUT = "$env:TEMP\footleague-android63-demo.json"
node backend/tests/smoke-schedule.mjs --demo
Remove-Item Env:\FOOTLEAGUE_DEMO_PASSWORD
```

Script dùng tài khoản HLV `hlv.android63@footleague.test`; khi tạo lần đầu dùng cùng mật khẩu demo được nhập. Nếu tài khoản HLV đã có, mật khẩu hiện tại được giữ nguyên.

### Kiểm thử 6.3

```powershell
Set-Location C:\stadiumFB
dotnet test backend/FootLeague.sln
node backend/tests/smoke-schedule.mjs
node backend/tests/smoke-registration.mjs
powershell -NoProfile -ExecutionPolicy Bypass -File backend/tests/smoke-league.ps1
Set-Location apps/mobile-app
flutter analyze
$env:FOOTLEAGUE_API_URL = 'http://localhost:5080'
flutter test
```

Script `smoke-schedule.mjs` mặc định tạo database riêng, bắt đầu từ schema 6.2 có giải và hồ sơ 11 cầu thủ đã duyệt, áp dụng migration rồi kiểm tra dữ liệu cũ qua API. Các ca 0/1/2/4/5 đội đều kèm một hồ sơ chờ duyệt. Kiểm tra từng cặp, lượt đảo chủ nhà/đội khách, số lần thi đấu/nghỉ mỗi vòng, tạo đồng thời, phân quyền và duyệt thêm đội. Database kiểm thử được xóa khi kết thúc; database demo được giữ nguyên.

### Kết quả đã kiểm tra và minh chứng 6.3

| Nhóm | Kết quả thực tế |
| --- | --- |
| Backend | `dotnet build` đạt, 0 cảnh báo/lỗi; `dotnet test` đạt 6/6, gồm kiểm tra thuật toán với 2/3/4/5/6 đội. |
| Migration PostgreSQL | Đã nâng schema 6.2 trong database riêng `footleague_schedule_1496d36e2f77467fa38a82b3d7b9f7a2`; GET sau migration giữ nguyên giải, hồ sơ đã duyệt và 11 cầu thủ. Database này đã được dọn sau kiểm thử. Migration cũng đã áp dụng vào database demo `footleague`. |
| API/PostgreSQL thật: 0 và 1 đội | POST trả 400, có thông báo số đội đã duyệt; mỗi giải vẫn 0 trận. Hồ sơ chờ duyệt không bị tính vào số đội. |
| API/PostgreSQL thật: 2/4/5 đội | Lần lượt 2 vòng/2 trận, 6 vòng/12 trận, 10 vòng/20 trận. Từng cặp gặp đủ hai lượt đảo chủ nhà–đội khách; không đội nào đá hai trận/vòng. Với 5 đội, mỗi vòng 2 trận và 1 đội nghỉ; mỗi đội nghỉ đúng một vòng/lượt. |
| Đồng thời và quyền | Bốn POST đồng thời và POST lặp trả cùng lịch, chỉ lưu một bộ trận. Duyệt thêm đội không đổi vòng, cặp hoặc mã trận đã lưu. Chưa đăng nhập bị 401; HLV tạo lịch và BTC giải khác tạo/xem bị 403; GET xác nhận dữ liệu giữ nguyên. |
| Hồi quy 6.1–6.2 | `smoke-league.ps1` và `smoke-registration.mjs` đều đạt qua API/PostgreSQL thật, gồm migration, quyền, các mốc 10/11/25/26 cầu thủ và cạnh tranh đăng ký/gửi hồ sơ. |
| Flutter | `flutter analyze`: không có vấn đề; `flutter test`: 10/10 đạt khi đặt `FOOTLEAGUE_API_URL`. Hai widget test mới dùng API mô phỏng để kiểm tra tạo lỗi/thử lại/GET sau lưu, hiển thị vòng và đội nghỉ, HLV xem lịch, tải lỗi/thử lại. Kiểm thử health với URL trên chạy tới backend/PostgreSQL thật. APK debug build thành công. |
| Android thật trên máy ảo | `FootLeague_API_34`, thiết bị `emulator-5554`, thực tế Android 16/API 36. BTC tạo lịch từ Chi tiết giải, thấy 6 vòng/12 trận. Đóng bằng `adb -s emulator-5554 shell am force-stop vn.footleague.footleague_mobile`, xác nhận tiến trình dừng, giữ dữ liệu; chạm biểu tượng FootLeague để mở lại và đọc đủ các cặp. Đăng nhập `hlv.android63@footleague.test`, mở cùng giải, thấy cùng 12 cặp và không có nút tạo. Nội dung cả 6 vòng được đối chiếu với GET mới; mã trận không đổi. |

Các ảnh được chụp trực tiếp từ máy ảo:

- [BTC: 4 đội trước khi tạo](docs/evidence/6.3-android/btc-before-create.png).
- [BTC: lịch vừa tạo, phần đầu](docs/evidence/6.3-android/btc-created-top.png) và [phần cuối](docs/evidence/6.3-android/btc-created-bottom.png).
- [BTC: sau force-stop và mở lại, phần đầu](docs/evidence/6.3-android/btc-reopened-top.png) và [phần cuối](docs/evidence/6.3-android/btc-reopened-bottom.png).
- [HLV: tài khoản đăng nhập, mật khẩu được che](docs/evidence/6.3-android/hlv-login.png), [lịch phần đầu](docs/evidence/6.3-android/hlv-top.png), [lịch phần cuối](docs/evidence/6.3-android/hlv-bottom.png).
- [Kết quả đối chiếu](docs/evidence/6.3-android/verification.json) và [lịch đọc lại từ API](docs/evidence/6.3-android/api-schedule.json). Các tệp XML cùng thư mục lưu nội dung giao diện dùng để đối chiếu từng vòng/cặp.

Không còn tiêu chí chưa xác minh trong luồng Android 4 đội được yêu cầu. Các mốc 0/1/2/5 đội được kiểm tra qua API/PostgreSQL; chưa chạy riêng từng mốc trên Android. Sân, ngày giờ, tỷ số và bảng xếp hạng nằm ngoài phạm vi 6.3.

## Chạy demo 6.1 trên Windows

**Terminal 1** — Mở Docker Desktop, rồi chạy trong PowerShell. Volume hiện có được dùng lại.

```powershell
cd C:\stadiumFB
if (!(Test-Path infra\.env)) { Copy-Item infra\.env.example infra\.env }
docker compose --env-file infra\.env -f infra\compose.yaml up -d --wait
dotnet tool restore
$pg = [System.Data.Common.DbConnectionStringBuilder]::new()
$pg['Host'] = '127.0.0.1'
$pg['Port'] = ((docker port footleague-postgres 5432/tcp | Select-Object -First 1) -split ':')[-1]
$pg['Database'] = docker exec footleague-postgres printenv POSTGRES_DB
$pg['Username'] = docker exec footleague-postgres printenv POSTGRES_USER
$pg['Password'] = docker exec footleague-postgres printenv POSTGRES_PASSWORD
$env:ConnectionStrings__Postgres = $pg.ConnectionString
dotnet tool run dotnet-ef database update --project backend/src/FootLeague.Infrastructure --startup-project backend/src/FootLeague.Api
```

Tạo tài khoản demo **một lần**. Tự chọn mật khẩu ít nhất 12 ký tự cho `btc@footleague.test`. Chạy seed lần nữa giữ mật khẩu hiện tại. Mật khẩu được lưu dưới dạng hash.

```powershell
$credential = Get-Credential -UserName 'btc@footleague.test' -Message 'Đặt mật khẩu BTC demo (ít nhất 12 ký tự)'
$env:FOOTLEAGUE_DEMO_PASSWORD = $credential.GetNetworkCredential().Password
dotnet run --no-build --project backend/src/FootLeague.Api -- --seed-demo
Remove-Item Env:\FOOTLEAGUE_DEMO_PASSWORD
dotnet run --no-build --project backend/src/FootLeague.Api
```

**Terminal 2** — Mở Android Emulator trong Android Studio rồi chạy:

```powershell
cd C:\stadiumFB\apps\mobile-app
Invoke-RestMethod http://localhost:5080/health
flutter devices
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:5080
```

Điện thoại thật qua USB hoặc Wi-Fi dùng địa chỉ ở mục 4 bên dưới. Dùng mạng riêng tin cậy cho bản debug HTTP. Trong app chọn **Danh sách giải → Đăng nhập → Tạo giải**. Nhập **Giải bóng đá sinh viên TDMU**, ngày bắt đầu `2027-01-10`, kết thúc `2027-03-14`, rồi chọn **Lưu giải**. Màn hình chi tiết tải thông tin vừa lưu. Mở lại ứng dụng và chọn **Danh sách giải** để đọc lại từ PostgreSQL. Phiên đăng nhập trên Android lưu trong kho bảo mật, có hiệu lực hai giờ. Khởi động lại API demo sẽ yêu cầu đăng nhập lại vì khóa ký JWT được sinh theo tiến trình.

Backend kiểm tra quyền tạo ở tài khoản và gán quyền BTC theo giải trong giao dịch tạo. Danh sách và chi tiết yêu cầu xác thực và trả các giải có phân quyền BTC hoặc HLV cho tài khoản. HLV chỉ mở được hồ sơ thuộc đội mình. Các API công khai cho khán giả sẽ đi cùng chức năng công bố ở giai đoạn sau.

**Kiểm thử dữ liệu riêng** — Chạy từ thư mục gốc. Script tạo database tạm trong container FootLeague, áp dụng migration hai lần, kiểm tra quyền, lỗi tên, lưu và đọc lại, sau đó xóa riêng database tạm vừa tạo. Script dùng cổng 15081.

```powershell
cd C:\stadiumFB
dotnet build backend/FootLeague.sln
powershell -NoProfile -ExecutionPolicy Bypass -File backend/tests/smoke-league.ps1
```

## Repository structure

```text
apps/
  mobile-app/   Flutter Android application
  web-admin/    Next.js, React, TypeScript, and Astryx setup
backend/
  src/          API, Application, Domain, and Infrastructure projects
  tests/        Backend tests
infra/          PostgreSQL Docker Compose configuration
docs/           Project documentation
```

## Prerequisites on Windows

- .NET SDK 10.0.404 or a compatible 10.0 patch.
- Flutter 3.35 or newer with Android Studio.
- Docker Desktop with the Linux engine running.
- An Android Emulator or a physical Android phone with USB debugging.

Verify the tools from `C:\stadiumFB`:

```powershell
dotnet --version
flutter doctor -v
docker version
docker compose version
```

If Flutter reports unaccepted Android licenses, run:

```powershell
flutter doctor --android-licenses
```

## 1. Configure and start PostgreSQL

Open PowerShell in `C:\stadiumFB`:

```powershell
if (!(Test-Path infra\.env)) { Copy-Item infra\.env.example infra\.env }
docker compose --env-file infra\.env -f infra\compose.yaml up -d
docker compose --env-file infra\.env -f infra\compose.yaml ps
```

`infra\.env` is ignored by Git. Change its password for any shared or deployed
environment. The default host port is `5433` because this machine already has a
local PostgreSQL service on `5432`.

## 2. Run the backend

Open a second PowerShell terminal in `C:\stadiumFB`:

```powershell
$env:ConnectionStrings__Postgres = "Host=localhost;Port=5433;Database=footleague;Username=footleague;Password=footleague_dev_password;Timeout=5;Command Timeout=5"
dotnet run --project backend\src\FootLeague.Api
```

The API listens on port `5080` and binds to all local interfaces for Android
development.

Check the complete API and database path from another terminal:

```powershell
Invoke-RestMethod http://localhost:5080/health | ConvertTo-Json -Depth 5
```

A healthy response has HTTP 200, overall status `Healthy`, and a
`postgresql` check with status `Healthy`. If PostgreSQL is unavailable, the
endpoint returns HTTP 503 and status `Unhealthy`.

## 3. Run Flutter on Android Emulator

Create or start an emulator from Android Studio Device Manager. Open PowerShell
in `C:\stadiumFB\apps\mobile-app`:

```powershell
flutter devices
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:5080
```

`10.0.2.2` is the Android Emulator address for the Windows host.

## 4. Run Flutter on a physical phone over Wi-Fi

Connect the laptop and phone to the same Wi-Fi. In PowerShell, run `ipconfig`
and find the laptop IPv4 address, for example `192.168.1.20`. Allow the .NET
process through Windows Firewall on Private networks when Windows asks.

Open PowerShell in `C:\stadiumFB\apps\mobile-app`:

```powershell
flutter devices
flutter run -d <device-id> --dart-define=API_BASE_URL=http://192.168.1.20:5080
```

Replace `<device-id>` and the IP address with the actual values. Do not use
`localhost` or `10.0.2.2` for a phone connected through Wi-Fi.

### Optional: physical phone over USB

USB reverse is more reliable when the demo Wi-Fi is unstable:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" reverse tcp:5080 tcp:5080
flutter run -d <device-id> --dart-define=API_BASE_URL=http://127.0.0.1:5080
```

## 5. Verify failure states

- Stop the backend with `Ctrl+C`, then tap **Thử lại**. The app must report
  that the backend cannot be reached.
- Keep the backend running and stop PostgreSQL:

```powershell
docker compose --env-file infra\.env -f infra\compose.yaml stop db
```

The API must return HTTP 503, and the app must report that the backend is
running but PostgreSQL is not ready. Restart it with:

```powershell
docker compose --env-file infra\.env -f infra\compose.yaml start db
```

## Validation commands

Run the backend commands from `C:\stadiumFB`, then enter the Flutter project
for the Flutter commands:

```powershell
dotnet format backend\FootLeague.sln --verify-no-changes
dotnet test backend\FootLeague.sln
Push-Location apps\mobile-app
flutter analyze
flutter test
flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:5080
Pop-Location
```

With the backend and database running, verify the mobile network layer against
the real `/health` endpoint:

```powershell
Push-Location apps\mobile-app
$env:FOOTLEAGUE_API_URL = "http://localhost:5080"
flutter test test\backend_integration_test.dart
Pop-Location
```

The debug APK is written under `apps\mobile-app\build\app\outputs\flutter-apk`.

## Stop local infrastructure

```powershell
docker compose --env-file infra\.env -f infra\compose.yaml down
```

This keeps the named PostgreSQL volume. Removing the volume deletes local
database data and should only be done intentionally.
