# Match Center — league

## Luồng sử dụng

- BTC: Chi tiết giải → Lịch & kết quả → **Match Center** tại một trận → chọn trọng tài → **Phân công**. Android cũng mở được từ chi tiết trận hoặc màn nhập kết quả cũ.
- Trọng tài đăng nhập → Tài khoản → **Trận được phân công** → chọn trận. Chọn danh sách thi đấu từ cầu thủ đã duyệt; thêm sự kiện, phút, người liên quan → **Lưu nháp** hoặc **Gửi biên bản**. Có thể tải lại phân công và mở nháp để tiếp tục.
- BTC mở cùng trận, xem danh sách và sự kiện đã gửi → nhập lý do và **Trả lại**, hoặc **Xác nhận**. Trả lại về Nháp; trọng tài sửa và gửi lại. Biên bản đã xác nhận chỉ đọc trong đợt này.
- Khán giả tải lại giải/trận đã công bố để đọc kết quả chính thức. API công khai không trả biên bản nháp, đội hình hoặc lịch sử nội bộ.

Đã hỗ trợ bàn thắng, phản lưới, kiến tạo, vàng/đỏ và thay người. Phản lưới cộng bàn cho đối thủ và ghi riêng `ownGoals`, không cộng `goals` cá nhân. Kiến tạo liên kết một bàn thắng thường cùng đội/cùng phút, khác người ghi; mỗi bàn tối đa một kiến tạo. Thay người tham chiếu hai người khác nhau cùng danh sách thi đấu của đội.

Danh sách thi đấu hiện là danh sách cầu thủ được chọn cho trận, gồm cả người có thể vào sân; chưa tách đội hình xuất phát/dự bị hoặc kiểm tra số người đang trên sân theo diễn tiến. Khi gửi cần có cầu thủ của cả hai đội; chưa áp hạn mức đá chính/số lần thay người. Phút nhập 0–180, tối đa 1.000 sự kiện. Chưa hỗ trợ đổi trọng tài sau phân công, sửa biên bản đã xác nhận, Match Center cho cúp, realtime hoặc CP-SAT.

## Dữ liệu và tính nhất quán

Migration `20261202061001_MatchCenter` bổ sung:

| Bảng | Vai trò |
| --- | --- |
| `referee_assignments` | Một phân công/mã trận; trọng tài, BTC và thời điểm giao |
| `match_reports` | Một biên bản/mã trận, JSON đội hình/sự kiện, trạng thái, phiên bản, tỷ số tính từ sự kiện và các mốc người/thời gian |
| `match_report_actions` | Nhật ký phân công/lưu/gửi/trả lại/xác nhận, lý do, snapshot; xác nhận lưu cả kết quả chính thức trước đó nếu có |
| `match_player_statistics` | Thống kê đã xác nhận; khóa chính `(fixture_id, player_id)` với `player_id` là mã cầu thủ đăng ký trong giải |

Mọi ghi kiểm tra lại quyền ở backend. Người được giao trận phải còn quyền `REFEREE` của đúng giải và tài khoản hoạt động. BTC cần `ORGANIZER` đúng giải. HLV/trọng tài chưa được giao không được ghi. Vai trò không lấy từ Flutter/web gửi lên.

Các ghi khóa hàng `fixtures` trong transaction. Phiên bản ngăn yêu cầu lưu cũ ghi đè hoặc sửa nội dung đã gửi (409). Gửi lặp cùng nội dung chờ duyệt trả lại cùng snapshot. Xác nhận khóa cùng mã trận, ghi kết quả/thống kê/trạng thái/nhật ký trong một transaction; xác nhận lặp giữ nguyên phiên bản, người, thời điểm và số liệu. Bảng điểm hiện có tiếp tục tính từ `fixture_results`.

Khi đã giao trọng tài, backend chặn POST tỷ số cũ, kể cả nếu giao diện đang giữ trạng thái cũ. Kết quả lịch sử không bị xóa; trước duyệt vẫn giữ kết quả cũ, sau duyệt thay bản chính thức của cùng mã trận nên không cộng thêm trận. Không có ảnh hưởng tới bảng/nhánh cúp hiện có.

## API

Các API sau cần JWT:

| API | Quyền |
| --- | --- |
| `GET /me/matches` | Trận được phân công của tài khoản hiện tại |
| `GET /competitions/{id}/referees` | BTC, chỉ trọng tài hoạt động của giải |
| `POST /competitions/{id}/schedule/{fixture}/referee` | BTC; `{refereeId}` |
| `GET .../schedule/{fixture}/center` | BTC hoặc trọng tài được giao |
| `POST .../center/draft`, `.../submit` | Trọng tài được giao; `{version,document}` |
| `POST .../center/return` | BTC; `{version,reason}` |
| `POST .../center/confirm` | BTC; `{version}` |
| `GET /competitions/{id}/match-statistics` | BTC/HLV có quyền xem giải |

`document` gồm `homeLineup`, `awayLineup` (mã `competition_team_players`) và `events`: `{id,type,minute,playerId,relatedPlayerId?,goalEventId?}`. `type`: `GOAL`, `OWN_GOAL`, `ASSIST`, `YELLOW`, `RED`, `SUBSTITUTION`. API tự tính tỷ số, không nhận tỷ số chốt từ client. Lỗi nghiệp vụ dùng `errors.report`; quyền 401/403; phiên bản/trạng thái xung đột 409.

## Chạy trên Windows và tài khoản trọng tài

Dùng cấu hình PostgreSQL/`ConnectionStrings__Postgres` trong README chính. Tại thư mục repo, dừng API debug trước khi build trên Windows:

```powershell
dotnet build backend/FootLeague.sln
dotnet tool restore
dotnet tool run dotnet-ef database update --project backend/src/FootLeague.Infrastructure --startup-project backend/src/FootLeague.Api
```

Cấp tài khoản trọng tài bằng CLI Development; có thể dùng tài khoản có sẵn, hoặc tạo mới với mật khẩu ít nhất 12 ký tự:

```powershell
$env:ASPNETCORE_ENVIRONMENT = 'Development'
$env:FOOTLEAGUE_LEAGUE_ID = '<ma-giai-league>'
$env:FOOTLEAGUE_REFEREE_EMAIL = 'trongtai@footleague.test'
$secret = Read-Host 'Mat khau demo' -AsSecureString
$env:FOOTLEAGUE_DEMO_PASSWORD = ([pscredential]::new('demo', $secret)).GetNetworkCredential().Password
dotnet run --no-build --project backend/src/FootLeague.Api -- --grant-referee
Remove-Item Env:FOOTLEAGUE_DEMO_PASSWORD
dotnet run --no-build --project backend/src/FootLeague.Api
```

Không có nút chọn vai trò giả. Sau cấp quyền, đăng nhập tài khoản vừa tạo; BTC chọn tài khoản đó khi phân công.

## Kiểm thử và demo riêng

Theo yêu cầu công cụ trong [hướng dẫn test platform](../backend/tests/README-platform.md): Docker PostgreSQL đang chạy, .NET/Node, `npm ci`, build web, Playwright browser. Tại repo:

```powershell
dotnet test backend/FootLeague.sln
node backend/tests/match-center.mjs
node backend/tests/match-center-browser.cjs
```

Trình duyệt có thể dùng `$env:PLAYWRIGHT_CHANNEL='chrome'` để tái sử dụng Chrome. Test API tạo database `footleague_smoke_*` riêng, thử migration lên dữ liệu lịch sử và không thay dữ liệu demo chính. Test web tự tạo giải mới và đi toàn luồng bằng API thật. Tài khoản/ID/cổng/PID nằm ở `backend/tests/.artifacts/match-center-fixture.json`, được Git bỏ qua; không commit file này.

Muốn thao tác thủ công bằng bộ dữ liệu mới:

```powershell
node backend/tests/prepare-match-center-demo.mjs
```

File fixture có `webUI` (giải chưa phân công) và `androidUI` (biên bản đã trả lại, sẵn 3 sự kiện cho tỷ số 2–1). Dùng các tài khoản `credentials.btc`/`credentials.ref` và mật khẩu sinh riêng. Web trỏ `FOOTLEAGUE_API_URL` vào `url` của fixture; Flutter dùng `http://10.0.2.2:<apiPort>`:

```powershell
$f = Get-Content backend/tests/.artifacts/match-center-fixture.json -Raw | ConvertFrom-Json
Set-Location apps/mobile-app
flutter run -d emulator-5554 "--dart-define=API_BASE_URL=http://10.0.2.2:$($f.apiPort)"
```

Demo 3–5 phút: BTC phân công trận trong `webUI` → trọng tài chọn đội hình, nhập 3 sự kiện (A ghi, B phản lưới, B ghi) → gửi → BTC trả lại với lý do → trọng tài sửa phút/gửi lại → BTC xác nhận → khách tải lại trận và bảng điểm. Trước duyệt là 0 trận; sau duyệt 1 trận mỗi đội, 3/0 điểm, hiệu số +1/−1. Với Android có thể tiếp tục từ biên bản đã trả lại trong `androidUI` để rút ngắn nhập liệu.

## Kết quả thực chạy

- Backend build sạch; 17 test đạt, gồm tính phản lưới/kiến tạo/thẻ/thay người và trường hợp dữ liệu không hợp lệ.
- API/PostgreSQL thật: migration trên schema trước có kết quả cũ, nháp/mở lại, kiểm tra quyền, trả lại/sửa phút, xác nhận đồng thời không trùng, chặn tỷ số cũ, sửa/gửi cạnh tranh, thống kê và kết quả công khai. Cả trường hợp thay kết quả lịch sử vẫn chỉ tính một trận và giữ snapshot kết quả trước đó đã đạt.
- Web lint/build và Astryx doctor đạt; Playwright dùng API thật đi trọn phân công → lưu/mở lại → gửi → trả lại → sửa → xác nhận → khách xem.
- Flutter analyze sạch; lượt đầy đủ 42 test đạt, 1 health integration test bỏ qua. Các widget test mới dùng API mô phỏng, kiểm tra giữ phút đang nhập khi lưu lỗi, mở lại nháp và quyền/nút trả lại.
- Android `emulator-5554`: dữ liệu/tài khoản/phân công/biên bản trả lại được chuẩn bị qua API; trực tiếp trên app đăng nhập trọng tài, mở đúng trận được giao, đọc lý do, sửa phút 12, lưu/gửi; đổi sang BTC, mở cùng trận từ chi tiết trận và xác nhận. GET mới xác nhận 2–1, một trận mỗi đội, 3/0 điểm và phản lưới không cộng bàn cá nhân. Không tính phân công/trả lại do API chuẩn bị là thao tác Android.
- Migration đã áp dụng vào database chính `footleague`; số giải/kết quả/cầu thủ vẫn `9 / 5 / 386` trước và sau. API chính cổng 5080 đã được chạy lại.

Minh chứng: [API](evidence/match-center/match-center-api.json), [web](evidence/match-center/match-center-browser.json), [nháp web](evidence/match-center/mc-ref-draft.png), [web xác nhận](evidence/match-center/mc-confirmed.png), [Android gửi](evidence/match-center/android-ref-submitted.png), [Android xác nhận](evidence/match-center/android-btc-confirmed.png), [đối chiếu Android](evidence/match-center/android-verification.json), [migration chính](evidence/match-center/main-migration.json).
