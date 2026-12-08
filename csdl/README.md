# PostgreSQL schema và migration

`schema.sql` được xuất bằng `pg_dump --schema-only --no-owner --no-privileges` từ database local, nên chỉ có cấu trúc: extension, bảng, sequence, constraint, index, function và trigger; không có dữ liệu nghiệp vụ.

## Tạo Neon database

1. Tạo project/database PostgreSQL trên Neon.
2. Lấy thông tin kết nối rồi cấu hình `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` và `DB_SSLMODE=require` trong Vercel. Có thể dùng `DATABASE_URL` thay thế.
3. Không commit URL hoặc credential Neon.

## Thứ tự import

```bash
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f csdl/schema.sql
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f csdl/migrations/001_sessions.sql
```

`001_sessions.sql` dùng `CREATE TABLE IF NOT EXISTS`; bảng `sessions` không nằm trong schema export hiện tại, nên chạy schema rồi migration là an toàn.

Các file `migration_*.sql` ở thư mục gốc là migration lịch sử. Chỉ chạy chúng sau khi đối chiếu schema đích và nhu cầu tính năng. Đặc biệt `migration_cleanup_schema.sql` có `DROP TABLE`, `DROP SEQUENCE` và `DROP COLUMN`; tuyệt đối không chạy trên production chỉ để thiết lập database mới.

## Kiểm tra sau import

```sql
SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename;
SELECT extname FROM pg_extension WHERE extname = 'vector';
SELECT to_regclass('public.sessions');
```

Chạy `scripts/validate-schema.sh` trong môi trường có `grep` để kiểm tra file schema trước khi import. Không chạy `DROP`, `TRUNCATE` hay migration phá hủy trên production.
