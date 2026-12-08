<?php
declare(strict_types=1);

function assert_source_contains(string $path, string $needle): void
{
    $source = file_get_contents($path);
    if ($source === false || !str_contains($source, $needle)) {
        fwrite(STDERR, "Performance regression check failed: expected source pattern was not found.\n");
        exit(1);
    }
}

$root = dirname(__DIR__);
assert_source_contains($root . '/vercel.json', '"sin1"');
assert_source_contains($root . '/vercel.json', '"maxDuration": 60');
assert_source_contains($root . '/config/database.php', 'final class ApplicationPostgresConnection');
assert_source_contains($root . '/config/database.php', 'register_shutdown_function');
assert_source_contains($root . '/config/database.php', 'pg_connection_status');
assert_source_contains($root . '/config/session.php', 'postgres_connect($error, true)');
assert_source_contains($root . '/config/postgres.php', 'Performance PostgreSQL slow query');
assert_source_contains($root . '/app/controllers/ProductController.php', 'getVariantsByProductIds');

echo "Performance guard static regression check passed.\n";
