# Dockerfile for PMS Releaser Tool
# Based on alpine/curl with additional tools for release upload

FROM alpine/curl:latest

# Metadata
LABEL maintainer="CICD Team"
LABEL description="PMS Releaser CI/CD Tool for uploading release artifacts and notes"
LABEL version="0.0.9"

# Install required packages
RUN apk add --no-cache \
    bash \
    jq \
    ca-certificates \
    tzdata

# Set timezone (optional, can be overridden)
ENV TZ=Asia/Shanghai

# Create working directory
WORKDIR /workspace

# Install the publisher and compatibility entrypoint as siblings.
COPY scripts/ /usr/local/bin/
RUN chmod +x /usr/local/bin/pms-releaser.sh /usr/local/bin/pms-publish.sh && \
    ln -s /usr/local/bin/pms-releaser.sh /usr/local/bin/pms-releaser && \
    ln -s /usr/local/bin/pms-publish.sh /usr/local/bin/pms-publish

# Set default environment variables
ENV ACCESS_TOKEN=""
ENV RELEASE_URL=""
ENV GITHUB_REF=""
ENV GITHUB_REF_NAME=""
ENV GITHUB_SHA=""

# Docker Actions use root to access runner-owned artifacts and notes.
USER root

# Override alpine/curl's ENTRYPOINT so args are passed to pms-releaser
ENTRYPOINT ["pms-releaser"]

# Health check (optional)
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD which pms-releaser && which curl && which jq || exit 1
