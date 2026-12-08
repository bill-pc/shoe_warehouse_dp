<?php
require_once __DIR__ . '/postgres.php';

final class PostgresSessionHandler implements SessionHandlerInterface
{
    private $connection = null;
    private bool $connectionAttempted = false;

    private function connection() {
        if ($this->connection !== null || $this->connectionAttempted) return $this->connection;
        $this->connectionAttempted = true;
        $error = '';
        $this->connection = postgres_connect($error);
        if (!$this->connection) postgres_log_connection_failure('session handler', $error);
        return $this->connection;
    }

    private function logQueryFailure($connection): void {
        error_log('PostgreSQL session query failed: ' . postgres_sanitize_error((string) pg_last_error($connection)));
    }

    public function open($path, $name): bool { return (bool) $this->connection(); }
    public function close(): bool { if ($this->connection) pg_close($this->connection); return true; }
    public function read($id): string { $connection = $this->connection(); if (!$connection) return ''; $r = pg_query_params($connection, 'SELECT payload FROM sessions WHERE session_id = $1 AND expires_at > NOW()', [$id]); if (!$r) { $this->logQueryFailure($connection); return ''; } return ($row = pg_fetch_assoc($r)) ? (string) $row['payload'] : ''; }
    public function write($id, $data): bool { $connection = $this->connection(); if (!$connection) return false; $r = pg_query_params($connection, 'INSERT INTO sessions (session_id, payload, expires_at) VALUES ($1, $2, NOW() + INTERVAL \'24 hours\') ON CONFLICT (session_id) DO UPDATE SET payload = EXCLUDED.payload, expires_at = EXCLUDED.expires_at', [$id, $data]); if (!$r) $this->logQueryFailure($connection); return (bool) $r; }
    public function destroy($id): bool { $connection = $this->connection(); if (!$connection) return false; $r = pg_query_params($connection, 'DELETE FROM sessions WHERE session_id = $1', [$id]); if (!$r) $this->logQueryFailure($connection); return (bool) $r; }
    public function gc($maxLifetime): int|false { $connection = $this->connection(); if (!$connection) return false; $r = pg_query($connection, 'DELETE FROM sessions WHERE expires_at <= NOW()'); if (!$r) { $this->logQueryFailure($connection); return false; } return pg_affected_rows($r); }
}

function app_start_session(): void {
    if (session_status() === PHP_SESSION_ACTIVE) return;
    ini_set('session.use_strict_mode', '1'); ini_set('session.cookie_httponly', '1'); ini_set('session.cookie_samesite', 'Lax');
    if (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') ini_set('session.cookie_secure', '1');
    $driver = strtolower((string) env('SESSION_DRIVER', 'file'));
    if ($driver === 'database') session_set_save_handler(new PostgresSessionHandler(), true);
    if ($driver === 'file' && strtolower((string) env('APP_ENV', 'development')) === 'production') throw new RuntimeException('Production requires a persistent session driver.');
    session_start();
}
