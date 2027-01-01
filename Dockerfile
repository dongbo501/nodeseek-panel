# 默认保留容器浏览器。只用手动凭证时可传 --build-arg VARIANT=slim。
ARG VARIANT=latest

FROM python:3.12-alpine3.25 AS base-slim
RUN apk add --no-cache tini tzdata ca-certificates \
    && ln -s /sbin/tini /usr/bin/tini \
    && addgroup -g 10001 app && adduser -D -u 10001 -G app app

FROM python:3.12-slim-trixie AS base-latest
# 面板自己代理 WebSocket，只提取 noVNC 的前端，避免安装 Node.js、websockify 和第二套 Python。
# Xvfb 使用二维软件渲染，不需要 Mesa 3D 驱动、LLVM 或 Vulkan。
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        chromium xvfb x11vnc fonts-wqy-microhei tzdata tini ca-certificates; \
    cd /tmp; \
    apt-get download novnc; \
    dpkg-deb -x novnc_*.deb novnc; \
    mkdir /usr/share/novnc; \
    mv novnc/usr/share/novnc/core novnc/usr/share/novnc/vendor /usr/share/novnc/; \
    mv novnc/usr/share/doc/novnc /usr/share/doc/; \
    test -s /usr/share/novnc/core/rfb.js; \
    rm -rf novnc novnc_*.deb /var/lib/apt/lists/* \
        /usr/lib/*/dri /usr/lib/*/libgallium-*.so /usr/lib/*/libLLVM*.so* /usr/lib/*/libz3.so* \
        /usr/lib/chromium/libVk* /usr/lib/chromium/libvk* /usr/lib/chromium/vk_swiftshader_icd.json; \
    groupadd --gid 10001 app; \
    useradd --uid 10001 --gid app --create-home app

FROM base-${VARIANT} AS panel
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 TZ=Asia/Shanghai DATA_DIR=/data HOME=/home/app
WORKDIR /app
COPY requirements.txt ./
RUN mkdir /data && chown app:app /data \
    && pip install --no-cache-dir --no-compile -r requirements.txt
COPY --chown=app:app nodeseek_signin.py ./
COPY --chown=app:app panel ./panel
ARG SOURCE_URL=https://github.com/dongbo501/nodeseek-panel
ARG REVISION=unknown
LABEL org.opencontainers.image.title="NodeSeek Panel" \
      org.opencontainers.image.description="NodeSeek / String 签到管理面板" \
      org.opencontainers.image.source=$SOURCE_URL \
      org.opencontainers.image.revision=$REVISION
USER 10001:10001
VOLUME ["/data"]
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/healthz',timeout=3)"
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["python", "-m", "panel"]
