<?php
require_once __DIR__ . '/postgres.php';

final class ApplicationPostgresConnection
{
    private static $connection = null;
    private static bool $shutdownRegistered = false;

    public static function get()
    {
        if (self::$connection !== null && self::isUsable(self::$connection)) return self::$connection;
        self::$connection = null;

        $error = '';
        $connection = postgres_connect($error, true);
        if (!$connection) {
            postgres_log_connection_failure('application database connection', $error);
            throw new RuntimeException('Database connection failed. Check environment configuration and network access.');
        }
        self::$connection = $connection;
        $userId = isset($_SESSION['user_id']) ? (int) $_SESSION['user_id'] : 0;
        postgres_query_params(self::$connection, 'SELECT set_config($1, $2, false)', ['audit.user_id', (string) $userId]);
        if (!self::$shutdownRegistered) {
            self::$shutdownRegistered = true;
            register_shutdown_function(static function (): void {
                closeConnection(ApplicationPostgresConnection::release());
            });
        }

        return self::$connection;
    }

    public static function release()
    {
        $connection = self::$connection;
        self::$connection = null;
        return $connection;
    }

    private static function isUsable($connection): bool
    {
        try {
            return pg_connection_status($connection) === PGSQL_CONNECTION_OK;
        } catch (Throwable) {
            return false;
        }
    }
}

function getConnection() {
    return ApplicationPostgresConnection::get();
}

function closeConnection($connection): void {
    if (!$connection) return;
    try {
        pg_close($connection);
    } catch (Throwable $exception) {
        error_log('PostgreSQL application connection close failed: ' . postgres_sanitize_error($exception->getMessage()));
    }
}
