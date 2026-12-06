# credo remote bridge mailbox: Python (stdlib only) plus jq for the shared redact filter.
# The credo scripts are mounted read-only at /opt/credo (compose.yaml), not baked in.
# Pin the base image (version and digest) before you rely on it.
FROM python:3.12-alpine
RUN apk add --no-cache jq
USER 10001:10001
