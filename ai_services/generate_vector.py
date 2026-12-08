"""Local helper for generating a CLIP vector from an image path."""
import json
import os
import sys
from PIL import Image
from sentence_transformers import SentenceTransformer

if len(sys.argv) != 2:
    raise SystemExit("Usage: python generate_vector.py <image-path>")

cache_dir = os.getenv("MODEL_CACHE_DIR", os.path.join(os.path.dirname(__file__), "models"))
os.environ.setdefault("SENTENCE_TRANSFORMERS_HOME", cache_dir)
os.environ.setdefault("HUGGINGFACE_HUB_CACHE", cache_dir)
image = Image.open(sys.argv[1]).convert("RGB")
model = SentenceTransformer("clip-ViT-B-16")
print(json.dumps({"status": "success", "vector": model.encode(image).tolist()}))
