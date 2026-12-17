# workers/predictor — EX-08 (dự đoán W/D/L bằng học máy, P2 có điều kiện)

Pipeline ngoại tuyến, tái lập (seed cố định, không mạng, không dữ liệu cá nhân). Không phải service chạy nền: API tự tính xác suất bằng TypeScript từ hệ số Logistic đã đăng ký.

```
node scripts/p19-export-dataset.cjs            # (cần `npm run build` trong apps/api) xuất các trận CHÍNH THỨC -> evidence/P19/real_matches.json
python run_pipeline.py                         # audit -> từ chối nếu thiếu dữ liệu -> chạy mô phỏng có nhãn SIMULATED -> evidence/P19/prediction_report.json
python -m unittest                             # 18 test: rò rỉ, chia thời gian, tổng xác suất, từ chối thiếu dữ liệu, tất định, parity fixture
python make_parity_fixture.py                  # chỉ khi cố ý đổi feature_spec.json (rồi cập nhật apps/api/src/prediction/features.ts)
```

Python 3.10, numpy 1.26.4, scikit-learn 1.7.2 (`requirements.lock`). Chi tiết thiết kế, kết quả và giới hạn: `docs/P19-prediction.md`.
