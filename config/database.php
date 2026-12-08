<?php
// config/database.php

function getConnection() {
    $envFile = __DIR__ . '/../.env';
    if (is_file($envFile)) {
        $lines = file($envFile, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
        foreach ($lines as $line) {
            $line = trim($line);
            if ($line === '' || $line[0] === '#' || strpos($line, '=') === false) {
                continue;
            }

            [$name, $value] = explode('=', $line, 2);
            $name = trim($name);
            $value = trim($value, " \t\n\r\0\x0B\"'");
            if (getenv($name) === false) {
                putenv("{$name}={$value}");
            }
        }
    }

    $required = ['DB_HOST', 'DB_PORT', 'DB_NAME', 'DB_USER', 'DB_PASSWORD'];
    $values = [];
    foreach ($required as $name) {
        $value = getenv($name);
        if ($value === false || $value === '') {
            throw new RuntimeException("Missing required environment variable: {$name}");
        }
        $values[$name] = $value;
    }

    $conn_string = sprintf(
        'host=%s port=%s dbname=%s user=%s password=%s',
        $values['DB_HOST'],
        $values['DB_PORT'],
        $values['DB_NAME'],
        $values['DB_USER'],
        $values['DB_PASSWORD']
    );

    $connection = pg_connect($conn_string);

    if (!$connection) {
        die("❌ Kết nối PostgreSQL thất bại!");
    }

    // --- PHẦN BỔ SUNG CHO AUDIT LOG ---
    // 1. Đảm bảo Session đã được khởi tạo để lấy user_id
    if (session_status() === PHP_SESSION_NONE) {
        session_start();
    }

    // 2. Nếu đã đăng nhập, truyền user_id vào session của PostgreSQL
    if (isset($_SESSION['user_id'])) {
        $userId = $_SESSION['user_id'];
        
        // Sử dụng pg_query để thiết lập biến tạm 'audit.user_id' trong PostgreSQL
        // Biến này sẽ tồn tại trong suốt phiên kết nối này
        pg_query($connection, "SET audit.user_id = '$userId'");
    } else {
        // Nếu chưa đăng nhập (ví dụ: khách xem), có thể set về 0 hoặc NULL
        pg_query($connection, "SET audit.user_id = '0'");
    }
    // --- KẾT THÚC PHẦN BỔ SUNG ---

    return $connection;
}

function closeConnection($connection) {
    if ($connection) {
        pg_close($connection);
    }
}
?>
