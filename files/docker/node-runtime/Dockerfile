# Smart-Net Node runtime image for the Clientron E832 (32-bit x86).
# Build explicitly with: smartnet-node build
FROM --platform=linux/386 alpine:3.23

ARG NODEJS_PKG_VERSION=24.22.3-r0
ARG NPM_PKG_VERSION=11.11.0-r0

RUN apk add --no-cache \
      "nodejs=\${NODEJS_PKG_VERSION}" \
      "npm=\${NPM_PKG_VERSION}" \
    && addgroup -S -g 10001 node \
    && adduser -S -D -H -u 10001 -G node node \
    && mkdir -p /app/data /app/db /app/logs /app/node_modules /tmp \
    && chown -R 10001:10001 /app /tmp \
    && test "$(node -p 'process.arch')" = "ia32" \
    && node --version \
    && npm --version

ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=3000 \
    HOME=/tmp \
    TMPDIR=/tmp

WORKDIR /app
USER 10001:10001
EXPOSE 3000
CMD ["node", "server.js"]
