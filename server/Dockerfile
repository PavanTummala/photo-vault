FROM python:3.12-slim
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates libglib2.0-0 && rm -rf /var/lib/apt/lists/*
COPY requirements.txt fetch-models.sh app.py ./
RUN pip install --no-cache-dir -r requirements.txt && sh fetch-models.sh
ENV PORT=10000 FACE_DB=/tmp/faces.db
CMD ["python","app.py"]
