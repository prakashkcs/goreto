<?php
// Public on/off switches for the app (set in the admin panel).
//   GET app_flags.php  ->  {"status":true,"flags":{"kyc_open":false}}
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/app_flags_lib.php';

$flags = [];
foreach (array_keys(APP_FLAG_DEFAULTS) as $k) {
    $flags[$k] = app_flag_on($pdo, $k);
}
echo json_encode(['status' => true, 'flags' => $flags]);
