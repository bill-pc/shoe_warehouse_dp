FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY api_vector.py .
ENV PORT=5000
CMD ["python", "api_vector.py"]
