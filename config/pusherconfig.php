<?php
require_once __DIR__ . '/env.php';
$key = (string) env('PUSHER_KEY', '');
$appId = (string) env('PUSHER_APP_ID', '');
$secret = (string) env('PUSHER_SECRET', '');
return ['enabled' => $key !== '' && $appId !== '' && $secret !== '', 'key' => $key, 'cluster' => (string) env('PUSHER_CLUSTER', 'ap1'), 'app_id' => $appId, 'secret' => $secret];
