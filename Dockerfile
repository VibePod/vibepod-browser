FROM debian:trixie-slim

ARG BROWSEROS_RELEASE_TAG=browserclaw/v0.52.0
ARG BROWSEROS_VERSION=0.52.1.1
ARG BROWSEROS_SHA256=d5ebe332d863768afb3c63995b092f6cab0db59290ac5859cbcc47ae001e6ada

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl jq tini gosu \
        xvfb x11vnc novnc websockify nginx \
        fonts-liberation fonts-noto-color-emoji xdg-utils \
    && curl -fsSLo /tmp/browseros.deb \
        "https://github.com/browseros-ai/BrowserOS/releases/download/${BROWSEROS_RELEASE_TAG}/BrowserOS_neo_v${BROWSEROS_VERSION}_amd64.deb" \
    && echo "${BROWSEROS_SHA256}  /tmp/browseros.deb" | sha256sum -c - \
    && apt-get install -y --no-install-recommends /tmp/browseros.deb \
    && rm -rf /tmp/browseros.deb /var/lib/apt/lists/* \
    && mkdir -p /data /tmp/.X11-unix /etc/chromium/policies/managed \
    && chmod 1777 /tmp/.X11-unix \
    && printf '<!doctype html><meta http-equiv="refresh" content="0; url=vnc.html?autoconnect=1&resize=scale">\n' \
        > /usr/share/novnc/index.html

COPY policies/vibepod.json /etc/chromium/policies/managed/vibepod.json
COPY nginx/mcp.conf.template /etc/vibepod-browser/mcp.conf.template
COPY entrypoint.sh healthcheck.sh /usr/local/bin/

ENV DATA_DIR=/data \
    BROWSERCLAW_DIR=/data/browserclaw \
    CLAW_ANALYTICS_ENABLED=false \
    MCP_PORT=9201 \
    NOVNC_PORT=6080

LABEL org.opencontainers.image.title="vibepod-browser" \
      org.opencontainers.image.description="BrowserOS neo with MCP and noVNC, ready for any agent" \
      org.opencontainers.image.source="https://github.com/VibePod/vibepod-browser" \
      io.vibepod.browseros.version="${BROWSEROS_VERSION}"

VOLUME ["/data"]
EXPOSE 9201 6080

HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
    CMD ["/usr/local/bin/healthcheck.sh"]

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/entrypoint.sh"]
