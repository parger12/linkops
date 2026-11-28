# syntax=docker/dockerfile:1.7
ARG PYTHON_VERSION=3.12

FROM python:${PYTHON_VERSION}-slim AS build
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build
RUN python -m venv /venv
ENV PATH=/venv/bin:$PATH
COPY requirements.txt .
RUN pip install -r requirements.txt

FROM build AS test
WORKDIR /src
COPY requirements*.txt ./
RUN pip install -r requirements-dev.txt
COPY . .
RUN ruff check . && pytest -q

FROM python:${PYTHON_VERSION}-slim AS runtime
LABEL org.opencontainers.image.source="https://github.com/parger12/linkops" \
      org.opencontainers.image.description="linkops click-aggregation worker"
ENV PATH=/venv/bin:$PATH PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
RUN useradd --uid 10001 --no-create-home app
COPY --from=build /venv /venv
WORKDIR /app
COPY worker ./worker
USER 10001
EXPOSE 9100
CMD ["python", "-m", "worker.main"]
