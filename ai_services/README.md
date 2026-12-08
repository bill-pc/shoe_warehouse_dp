# AI service

Deploy this Flask service separately from Vercel. Set `VISION_API_TOKEN` in both the AI host and Vercel, then set `AI_ENABLED=true` and `VISION_API_URL` on Vercel. The service accepts multipart field `image` at `POST /scan`; `GET /healthz` is unauthenticated for health checks. Models are downloaded at runtime and must not be committed.
