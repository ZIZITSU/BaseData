# Development image for the API. docker-compose mounts ./backend at /app and
# runs uvicorn with --reload, so code changes apply without a rebuild.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

# ffmpeg/ffprobe: measure video and voice length, remove their metadata.
# postgresql-client: `make test-api` creates and migrates the test database.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg postgresql-client \
 && rm -rf /var/lib/apt/lists/*

# Uploaded files (a named volume in docker-compose). Writable by the host
# user the container runs as.
RUN mkdir -p /data/uploads && chmod 1777 /data/uploads

WORKDIR /app
COPY requirements.txt requirements-dev.txt ./
RUN pip install -r requirements-dev.txt
COPY . .

EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
