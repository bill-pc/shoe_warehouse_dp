<?php
declare(strict_types=1);

function assert_source_contains(string $path, string $needle): void
{
    $source = file_get_contents($path);
    if ($source === false || !str_contains($source, $needle)) {
        fwrite(STDERR, "Regression check failed: expected source pattern was not found.\n");
        exit(1);
    }
}

$root = dirname(__DIR__);
assert_source_contains($root . '/config/postgres.php', 'PGSQL_CONNECT_FORCE_NEW');
assert_source_contains($root . '/config/session.php', 'postgres_connect($error, true)');
assert_source_contains($root . '/config/session.php', 'pg_connection_status($this->connection)');
assert_source_contains($root . '/config/session.php', '$this->resetConnection();');
assert_source_contains($root . '/config/database.php', 'postgres_connect($error, true)');
assert_source_contains($root . '/app/controllers/AuthController.php', 'session_regenerate_id(true);');

echo "Session connection lifecycle static regression check passed.\n";
