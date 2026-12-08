<?php
require_once __DIR__ . '/env.php';

final class PostgresSessionHandler implements SessionHandlerInterface
{
    private $connection;
    private function connection() {
        if ($this->connection) return $this->connection;
        $url = env('DATABASE_URL');
        $dsn = $url ?: sprintf('host=%s port=%s dbname=%s user=%s password=%s sslmode=%s', env_required('DB_HOST'), env('DB_PORT', '5432'), env_required('DB_NAME'), env_required('DB_USER'), env_required('DB_PASSWORD'), env('DB_SSLMODE', 'require'));
        $this->connection = @pg_connect($dsn);
        return $this->connection;
    }
    public function open($path, $name): bool { return (bool) $this->connection(); }
    public function close(): bool { if ($this->connection) pg_close($this->connection); return true; }
    public function read($id): string { $r = pg_query_params($this->connection(), 'SELECT payload FROM sessions WHERE session_id = $1 AND expires_at > NOW()', [$id]); return $r && ($row = pg_fetch_assoc($r)) ? (string) $row['payload'] : ''; }
    public function write($id, $data): bool { return (bool) pg_query_params($this->connection(), 'INSERT INTO sessions (session_id, payload, expires_at) VALUES ($1, $2, NOW() + INTERVAL \'24 hours\') ON CONFLICT (session_id) DO UPDATE SET payload = EXCLUDED.payload, expires_at = EXCLUDED.expires_at', [$id, $data]); }
    public function destroy($id): bool { return (bool) pg_query_params($this->connection(), 'DELETE FROM sessions WHERE session_id = $1', [$id]); }
    public function gc($maxLifetime): int|false { $r = pg_query($this->connection(), 'DELETE FROM sessions WHERE expires_at <= NOW()'); return $r ? pg_affected_rows($r) : false; }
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
