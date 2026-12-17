# FootLeague

Hệ thống tổ chức và quản lý giải bóng đá phong trào, chạy trên Web và Android. Bản đang chạy: https://footleague.id.vn

## Chức năng chính

- Ba thể thức: vòng tròn, loại trực tiếp, vòng bảng kết hợp loại trực tiếp
- Đăng ký đội, danh sách cầu thủ, bốc thăm chia cặp
- Xếp lịch tự động có kiểm tra trùng sân, đội và trọng tài
- Ghi diễn biến trận, duyệt kết quả, bảng xếp hạng và thống kê cập nhật trực tiếp
- Đặt sân, thông báo, trợ lý tra cứu

## Cấu trúc

| Thư mục | Nội dung |
|---|---|
| `apps/client` | Ứng dụng Flutter, dùng chung cho Web và Android |
| `apps/api` | Máy chủ NestJS và cơ sở dữ liệu PostgreSQL |
| `workers/scheduler` | Tiến trình xếp lịch Python, OR-Tools |
| `workers/predictor` | Mã thử nghiệm dự đoán kết quả, mặc định tắt |
| `packages/contracts` | Mô tả API (OpenAPI) |

## Chạy trên máy

Cần Flutter 3.35.4, Node 24.15.0, Python 3.10 và Docker.

```powershell
python scripts/init_env.py        # tạo .env với mật khẩu ngẫu nhiên
npm ci
cd apps/client
flutter pub get --enforce-lockfile
flutter build web
cd ../..
docker compose up -d --build --wait
npm run db:migrate --workspace @footleague/api
```

- Web: http://localhost:18080
- Tài liệu API: http://localhost:18080/api/docs
- Hộp thư thử (nhận liên kết xác thực tài khoản): http://localhost:8025

Chạy app Android trên máy ảo, tại `apps/client`:

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3001/api/v1/
```

## Kiểm thử

```powershell
npm run lint
npm test                          # cần Docker đang chạy
cd apps/client
flutter analyze
flutter test
```

## Nguồn tài sản

- Phông chữ Be Vietnam Pro: SIL Open Font License 1.1. Phông DejaVu: giấy phép kèm trong `apps/api/assets/fonts`.
- Biểu tượng Material: Apache-2.0.
- Danh sách tỉnh, thành và phường, xã: rút gọn từ [vietnamese-provinces-database](https://github.com/thanglequoc/vietnamese-provinces-database), giấy phép MIT.
- Biểu trưng các câu lạc bộ và chữ G của Google là nhãn hiệu của chủ sở hữu tương ứng, chỉ dùng để minh họa, không thuộc giấy phép mở.

Đồ án học tập, phi thương mại. Dữ liệu giải đấu trong bản demo là dữ liệu mô phỏng.
