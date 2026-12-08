# Database setup

Create a Neon PostgreSQL database, run `schema.sql`, then review and apply the existing `migration_*.sql` files in feature order. Several historical migrations contain destructive statements: never run them on production without a verified backup and Preview test. Use `pg_dump --schema-only --no-owner --no-privileges` locally to regenerate a complete data-free schema. Never commit a database backup with real data.
