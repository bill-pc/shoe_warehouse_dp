<?php
require_once __DIR__ . '/postgres.php';

function getConnection() {
    $error = '';
    $connection = postgres_connect($error, true);
    if (!$connection) {
        postgres_log_connection_failure('application database connection', $error);
        throw new RuntimeException('Database connection failed. Check environment configuration and network access.');
    }
    $userId = isset($_SESSION['user_id']) ? (int) $_SESSION['user_id'] : 0;
    pg_query_params($connection, 'SELECT set_config($1, $2, false)', ['audit.user_id', (string) $userId]);
    return $connection;
}

function closeConnection($connection): void {
    if (!$connection) return;
    try {
        pg_close($connection);
    } catch (Throwable $exception) {
        error_log('PostgreSQL application connection close failed: ' . postgres_sanitize_error($exception->getMessage()));
    }
}
