#!/usr/bin/env sh
set -eu

schema="${1:-csdl/schema.sql}"
test -f "$schema"

for table in users categories products product_variants shelves tickets ticket_details transactions system_audit_logs ticket_import_temp; do
  grep -Eq "CREATE TABLE public\.${table} " "$schema"
done

grep -Eq 'CREATE EXTENSION IF NOT EXISTS vector' "$schema"
! grep -Eq '^(INSERT INTO|COPY )' "$schema"
! grep -Eqi 'password=[^[:space:]]|postgres(ql)?://|[A-Z]:\\' "$schema"

echo "Schema validation passed: $schema"
