# Triển khai Preview an toàn

Kiến trúc khuyến nghị: Vercel chạy PHP web, Neon chạy PostgreSQL, Cloudinary/R2/S3 lưu upload và Render/Railway/Cloud Run chạy AI Flask. Vercel đang dùng community runtime `vercel-php` nên Preview là bước xác nhận trước production.

## Local

Chạy `composer install`, sao chép `.env.example` thành `.env`, điền PostgreSQL local và đặt `APP_ENV=development`, `UPLOADS_ENABLED=true`, `UPLOAD_STORAGE=local`. Trỏ XAMPP DocumentRoot vào `public/`.

## Neon và Vercel

Tạo Neon database, chạy schema/migration theo [csdl/README.md](csdl/README.md), rồi import repository vào Vercel với Root Directory là repository root. Cấu hình `APP_*`, `DB_*`, `SESSION_*`, `PUSHER_*`, `AI_*` và `UPLOAD_*` từ `.env.example`.

Để chạy Preview an toàn, đặt `AI_ENABLED=false` và `UPLOADS_ENABLED=false`. Khi có AI host, đặt `VISION_API_URL`, `VISION_API_TOKEN` và bật AI. Session file không phù hợp Vercel production; cần Redis hoặc PostgreSQL session handler trước khi mở nhiều người dùng.

## Smoke test và rollback

Kiểm tra login, logout, dashboard, một API đọc dữ liệu, static assets và QR trong Preview. Rollback bằng redeploy commit trước đó trong Vercel; không rollback bằng migration phá hủy.
