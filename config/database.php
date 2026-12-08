<?php
require_once __DIR__ . '/env.php';

function getConnection() {
    $sslmode = (string) env('DB_SSLMODE', env('APP_ENV', 'development') === 'production' ? 'require' : 'prefer');
    $databaseUrl = env('DATABASE_URL');
    if ($databaseUrl !== null) {
        $connString = $databaseUrl . (str_contains($databaseUrl, 'sslmode=') ? '' : (str_contains($databaseUrl, '?') ? '&' : '?') . 'sslmode=' . rawurlencode($sslmode));
    } else {
        $connString = sprintf('host=%s port=%s dbname=%s user=%s password=%s sslmode=%s', env_required('DB_HOST'), env('DB_PORT', '5432'), env_required('DB_NAME'), env_required('DB_USER'), env_required('DB_PASSWORD'), $sslmode);
    }
    $connection = @pg_connect($connString);
    if (!$connection) throw new RuntimeException('Database connection failed. Check environment configuration and network access.');
    require_once __DIR__ . '/session.php';
    app_start_session();
    $userId = isset($_SESSION['user_id']) ? (int) $_SESSION['user_id'] : 0;
    pg_query_params($connection, 'SELECT set_config($1, $2, false)', ['audit.user_id', (string) $userId]);
    return $connection;
}

function closeConnection($connection) { if ($connection) pg_close($connection); }
