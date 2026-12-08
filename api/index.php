<?php

declare(strict_types=1);

// Vercel executes PHP from /api. Run the existing front controller as if the
// request had entered through /public, preserving the application's relative
// include paths and single-entry routing.
chdir(__DIR__ . '/../public');
require 'index.php';
