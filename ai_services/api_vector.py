import os
import tempfile
from flask import Flask, request, jsonify
from PIL import Image
from sentence_transformers import SentenceTransformer
from rembg import remove, new_session

app = Flask(__name__)
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_SIZE_MB", "10")) * 1024 * 1024
TOKEN = os.getenv("VISION_API_TOKEN", "")
MODEL_CACHE = os.getenv("MODEL_CACHE_DIR", os.path.join(os.path.dirname(__file__), "models"))
os.environ.setdefault("SENTENCE_TRANSFORMERS_HOME", MODEL_CACHE)
os.environ.setdefault("HUGGINGFACE_HUB_CACHE", MODEL_CACHE)
model = SentenceTransformer("clip-ViT-B-16")
rembg_session = new_session("u2net")

def authorized():
    return not TOKEN or request.headers.get("Authorization", "") == f"Bearer {TOKEN}"

@app.get("/healthz")
def healthz():
    return {"status": "ok"}

@app.post("/scan")
def scan_image():
    if not authorized(): return jsonify({"status": "error", "message": "Unauthorized"}), 401
    upload = request.files.get("image")
    if not upload or not upload.mimetype.startswith("image/"):
        return jsonify({"status": "error", "message": "An image file is required"}), 400
    payload = upload.read(MAX_UPLOAD_BYTES + 1)
    if len(payload) > MAX_UPLOAD_BYTES: return jsonify({"status": "error", "message": "Image is too large"}), 413
    try:
        with tempfile.NamedTemporaryFile(suffix=".image", delete=False) as temp:
            temp.write(payload); path = temp.name
        image = Image.open(path).convert("RGBA")
        image.thumbnail((1024, 1024))
        removed = remove(image, session=rembg_session)
        background = Image.new("RGB", removed.size, "white")
        background.paste(removed, mask=removed.getchannel("A"))
        return jsonify({"status": "success", "vector": model.encode(background).tolist()})
    except Exception:
        return jsonify({"status": "error", "message": "AI image processing failed"}), 500
    finally:
        if 'path' in locals() and os.path.exists(path): os.unlink(path)

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "5000")), debug=False)
