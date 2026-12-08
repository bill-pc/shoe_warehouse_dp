<?php
declare(strict_types=1);

require_once __DIR__ . '/../config/postgres.php';

$error = '';
$connection = postgres_connect($error);
if (!$connection) {
    postgres_log_connection_failure('CLI database check', $error);
    fwrite(STDERR, "Database connection check failed. See the sanitized error log.\n");
    exit(1);
}

$result = pg_query($connection, 'SELECT current_database() AS database_name, current_user AS database_user');
if (!$result || !($row = pg_fetch_assoc($result))) {
    $queryError = postgres_sanitize_error((string) pg_last_error($connection));
    error_log('PostgreSQL CLI check query failed: ' . $queryError);
    fwrite(STDERR, "Database connection check failed. See the sanitized error log.\n");
    pg_close($connection);
    exit(1);
}

echo "Database connection check succeeded for " . (string) $row['database_name'] . " as " . (string) $row['database_user'] . PHP_EOL;
pg_close($connection);
