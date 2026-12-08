-- Base schema entrypoint for a new Neon PostgreSQL database.
-- Generate the complete data-free schema with:
-- pg_dump --schema-only --no-owner --no-privileges "$DATABASE_URL" > csdl/schema.sql
CREATE EXTENSION IF NOT EXISTS vector;
