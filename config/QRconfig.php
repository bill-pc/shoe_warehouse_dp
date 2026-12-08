<?php
require_once __DIR__ . '/env.php';
return ['BASE_URL' => rtrim((string) env('QR_BASE_URL', env('APP_URL', '')), '/') . '/'];
