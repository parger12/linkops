# syntax=docker/dockerfile:1.7
ARG PYTHON_VERSION=3.12

# ---- build: install deps into an isolated venv ----
FROM python:${PYTHON_VERSION}-slim AS build
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build
RUN python -m venv /venv
ENV PATH=/venv/bin:$PATH
COPY requirements.txt .
RUN pip install -r requirements.txt

# ---- test: lint + unit tests (used by CI: docker build --target test) ----
FROM build AS test
WORKDIR /src
COPY requirements*.txt ./
RUN pip install -r requirements-dev.txt
COPY . .
RUN ruff check . && pytest -q

# ---- runtime: minimal image, non-root ----
FROM python:${PYTHON_VERSION}-slim AS runtime
LABEL org.opencontainers.image.source="https://github.com/parger12/linkops" \
      org.opencontainers.image.description="linkops API"
ENV PATH=/venv/bin:$PATH PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
RUN useradd --uid 10001 --no-create-home app
COPY --from=build /venv /venv
WORKDIR /app
COPY app ./app
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=3s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz')"]
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
