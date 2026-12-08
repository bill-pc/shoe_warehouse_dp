<?php
declare(strict_types=1);

function load_env_file(?string $path = null): void {
    static $loaded = false;
    if ($loaded) return;
    $loaded = true;
    $path ??= __DIR__ . '/../.env';
    if (!is_file($path)) return;
    foreach (file($path, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $line) {
        $line = trim($line);
        if ($line === '' || $line[0] === '#' || !str_contains($line, '=')) continue;
        [$key, $value] = explode('=', $line, 2);
        $key = trim($key);
        if ($key !== '' && getenv($key) === false) putenv($key . '=' . trim($value, " \t\n\r\0\x0B\"'"));
    }
}

function env(string $key, mixed $default = null): mixed {
    load_env_file();
    $value = getenv($key);
    return ($value === false || $value === '') ? $default : $value;
}

function env_bool(string $key, bool $default = false): bool {
    $value = env($key, null);
    return $value === null ? $default : filter_var($value, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE) ?? $default;
}

function env_required(string $key): string {
    $value = env($key);
    if ($value === null) throw new RuntimeException("Missing required environment variable: {$key}");
    return (string) $value;
}
