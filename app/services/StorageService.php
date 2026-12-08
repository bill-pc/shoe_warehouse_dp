<?php
require_once __DIR__ . '/../../config/env.php';

class StorageService
{
    public function uploadsEnabled(): bool { return env_bool('UPLOADS_ENABLED', false) && env('UPLOAD_STORAGE', 'disabled') === 'local'; }
    public function storeUploadedFile(array $file, string $relativeDirectory, array $allowedExtensions): array
    {
        if (!$this->uploadsEnabled()) return ['error' => 'Upload is not configured in this environment.'];
        if (($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) return ['error' => 'Upload failed.'];
        $maxBytes = max(1, (int) env('MAX_UPLOAD_SIZE_MB', '10')) * 1024 * 1024;
        if (($file['size'] ?? 0) > $maxBytes) return ['error' => 'File exceeds upload size limit.'];
        $extension = strtolower(pathinfo((string) ($file['name'] ?? ''), PATHINFO_EXTENSION));
        if (!in_array($extension, $allowedExtensions, true)) return ['error' => 'Unsupported file type.'];
        $targetDir = __DIR__ . '/../../public/' . trim($relativeDirectory, '/') . '/';
        if (!is_dir($targetDir) && !mkdir($targetDir, 0775, true) && !is_dir($targetDir)) return ['error' => 'Storage directory is unavailable.'];
        $name = bin2hex(random_bytes(16)) . '.' . $extension;
        if (!move_uploaded_file($file['tmp_name'], $targetDir . $name)) return ['error' => 'Could not store uploaded file.'];
        return ['path' => trim($relativeDirectory, '/') . '/' . $name, 'name' => $name];
    }
}
