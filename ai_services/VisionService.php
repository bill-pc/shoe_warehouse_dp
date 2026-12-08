<?php
require_once __DIR__ . '/../config/env.php';

class VisionService
{
    public function isEnabled(): bool { return env_bool('AI_ENABLED', false) && (string) env('VISION_API_URL', '') !== ''; }
    public function generateVector(string $imagePath): array
    {
        if (!$this->isEnabled()) return ['status' => 'disabled', 'message' => 'AI is not configured for this environment.'];
        $file = realpath($imagePath);
        if ($file === false || !is_file($file)) return ['status' => 'error', 'message' => 'Image file was not found.'];
        $mime = mime_content_type($file) ?: '';
        if (!str_starts_with($mime, 'image/')) return ['status' => 'error', 'message' => 'Unsupported image type.'];
        $ch = curl_init(rtrim((string) env('VISION_API_URL'), '/') . '/scan');
        $headers = [];
        $token = (string) env('VISION_API_TOKEN', '');
        if ($token !== '') $headers[] = 'Authorization: Bearer ' . $token;
        curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_POSTFIELDS => ['image' => new CURLFile($file, $mime, basename($file))], CURLOPT_HTTPHEADER => $headers, CURLOPT_TIMEOUT => max(1, (int) env('VISION_API_TIMEOUT', '60'))]);
        $result = curl_exec($ch);
        $code = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        if ($result === false || $code < 200 || $code >= 300) return ['status' => 'error', 'message' => 'AI service is unavailable.'];
        $decoded = json_decode($result, true);
        return is_array($decoded) ? $decoded : ['status' => 'error', 'message' => 'AI returned an invalid response.'];
    }
}
