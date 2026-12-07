# Only needed when an extension has dependencies beyond repo-mcp (compose: dockerfile: ../Dockerfile).
# Same as upstream deployment/Dockerfile plus <extension-deps> (pin versions, e.g. from uv.lock);
# re-check against upstream when bumping REPO_MCP_REF. Build context: ./src (the pinned repo-mcp
# checkout). The extension file itself is bind-mounted, not baked in.
FROM python:3.13-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    REPO_MCP_CONFIG=/config/repo-mcp.yaml

RUN apt-get update && apt-get install -y --no-install-recommends git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY pyproject.toml README.md LICENSE ./
COPY src ./src
RUN pip install . <extension-deps> && rm -rf /src

RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin repo-mcp
USER 10001
WORKDIR /tmp

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=3)"]
ENTRYPOINT ["repo-mcp"]
CMD ["serve"]
