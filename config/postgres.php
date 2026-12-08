<?php
declare(strict_types=1);

require_once __DIR__ . '/env.php';

function perf_log_enabled(): bool
{
    return env_bool('PERF_LOG_ENABLED', false);
}

function perf_start_request(): void
{
    static $started = false;
    if ($started || !perf_log_enabled()) return;
    $started = true;
    $requestStartedAt = microtime(true);

    register_shutdown_function(static function () use ($requestStartedAt): void {
        $durationMs = (microtime(true) - $requestStartedAt) * 1000;
        if (!headers_sent()) header('Server-Timing: app;dur=' . (int) round($durationMs));
        error_log('Performance request completed: duration_ms=' . (int) round($durationMs));
    });
}

function perf_log_connection(float $startedAt): void
{
    if (!perf_log_enabled()) return;
    error_log('Performance PostgreSQL connection: duration_ms=' . (int) round((microtime(true) - $startedAt) * 1000));
}

function perf_log_query(string $query, float $startedAt): void
{
    if (!perf_log_enabled()) return;
    $durationMs = (microtime(true) - $startedAt) * 1000;
    if ($durationMs < 200) return;
    preg_match('/^\s*([A-Za-z]+)/', $query, $matches);
    error_log('Performance PostgreSQL slow query: duration_ms=' . (int) round($durationMs) . ' operation=' . strtoupper($matches[1] ?? 'UNKNOWN'));
}

function postgres_query($connection, string $query)
{
    $startedAt = microtime(true);
    try {
        return pg_query($connection, $query);
    } finally {
        perf_log_query($query, $startedAt);
    }
}

function postgres_query_params($connection, string $query, array $params)
{
    $startedAt = microtime(true);
    try {
        return pg_query_params($connection, $query, $params);
    } finally {
        perf_log_query($query, $startedAt);
    }
}

/** @return array<string, string> */
function postgres_connection_options(): array
{
    $defaultSslmode = (string) env('DB_SSLMODE', env('APP_ENV', 'development') === 'production' ? 'require' : 'prefer');
    $databaseUrl = env('DATABASE_URL');

    if (is_string($databaseUrl) && $databaseUrl !== '') {
        $parts = parse_url($databaseUrl);
        if ($parts === false || !isset($parts['scheme'], $parts['host']) || !in_array(strtolower($parts['scheme']), ['postgres', 'postgresql'], true)) {
            throw new RuntimeException('DATABASE_URL must be a valid PostgreSQL URL.');
        }

        $query = [];
        foreach (explode('&', (string) ($parts['query'] ?? '')) as $pair) {
            if ($pair === '') {
                continue;
            }
            [$key, $value] = array_pad(explode('=', $pair, 2), 2, '');
            $query[strtolower(rawurldecode($key))] = rawurldecode($value);
        }

        return [
            'host' => (string) $parts['host'],
            'port' => (string) ($parts['port'] ?? '5432'),
            'dbname' => rawurldecode(ltrim((string) ($parts['path'] ?? ''), '/')),
            'user' => rawurldecode((string) ($parts['user'] ?? '')),
            'password' => rawurldecode((string) ($parts['pass'] ?? '')),
            'sslmode' => $query['sslmode'] ?? $defaultSslmode,
        ];
    }

    return [
        'host' => env_required('DB_HOST'),
        'port' => (string) env('DB_PORT', '5432'),
        'dbname' => env_required('DB_NAME'),
        'user' => env_required('DB_USER'),
        'password' => env_required('DB_PASSWORD'),
        'sslmode' => $defaultSslmode,
    ];
}

function postgres_conninfo_value(string $value): string
{
    return "'" . str_replace(['\\', "'"], ['\\\\', "\\'"], $value) . "'";
}

function postgres_connection_string(): string
{
    $options = postgres_connection_options();
    foreach (['host', 'port', 'dbname', 'user', 'password', 'sslmode'] as $key) {
        if (!isset($options[$key]) || $options[$key] === '') {
            throw new RuntimeException("PostgreSQL connection option {$key} is required.");
        }
    }

    $parts = [];
    foreach (['host', 'port', 'dbname', 'user', 'password', 'sslmode'] as $key) {
        $parts[] = $key . '=' . postgres_conninfo_value($options[$key]);
    }
    $parts[] = 'connect_timeout=10';

    return implode(' ', $parts);
}

function postgres_sanitize_error(string $message): string
{
    $message = preg_replace('#postgres(?:ql)?://[^\s\'\"]+#i', '[redacted PostgreSQL URL]', $message) ?? $message;
    $message = preg_replace('/\b(host|hostaddr|port|dbname|user|password)\s*=\s*(?:\'[^\']*\'|\S+)/i', '$1=[redacted]', $message) ?? $message;
    $message = preg_replace('/\b(connection to server at|database|user)\s+"[^"]*"/i', '$1 [redacted]', $message) ?? $message;
    $message = preg_replace('/[\r\n\t]+/', ' ', $message) ?? $message;

    return substr(trim($message), 0, 1000);
}

function postgres_log_connection_failure(string $context, string $error): void
{
    $details = [
        'php' => PHP_VERSION,
        'pgsql' => extension_loaded('pgsql') ? 'true' : 'false',
        'db_host_set' => env('DB_HOST') !== null ? 'true' : 'false',
        'db_port' => (string) env('DB_PORT', '5432'),
        'db_name_set' => env('DB_NAME') !== null ? 'true' : 'false',
        'db_user_set' => env('DB_USER') !== null ? 'true' : 'false',
        'db_password_set' => env('DB_PASSWORD') !== null ? 'true' : 'false',
        'db_sslmode' => (string) env('DB_SSLMODE', env('APP_ENV', 'development') === 'production' ? 'require' : 'prefer'),
        'error' => postgres_sanitize_error($error),
    ];

    error_log('PostgreSQL connection failed [' . $context . ']: ' . http_build_query($details, '', ' '));
}

function postgres_connect(?string &$error = null, bool $forceNew = false)
{
    perf_start_request();
    $error = '';
    if (!extension_loaded('pgsql')) {
        $error = 'The pgsql PHP extension is not loaded.';
        return false;
    }

    try {
        $connectionString = postgres_connection_string();
    } catch (Throwable $exception) {
        $error = postgres_sanitize_error($exception->getMessage());
        return false;
    }

    $warning = '';
    $startedAt = microtime(true);
    set_error_handler(static function (int $severity, string $message) use (&$warning): bool {
        $warning = $message;
        return true;
    });
    try {
        $connection = $forceNew
            ? pg_connect($connectionString, PGSQL_CONNECT_FORCE_NEW)
            : pg_connect($connectionString);
    } catch (Throwable $exception) {
        $connection = false;
        $warning = $exception->getMessage();
    } finally {
        restore_error_handler();
        perf_log_connection($startedAt);
    }

    if ($connection === false) {
        $error = postgres_sanitize_error($warning !== '' ? $warning : 'pg_connect returned false.');
    }

    return $connection;
}
