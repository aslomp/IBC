# syntax=docker/dockerfile:1
# Build from the repository root, with the Kesor patch already committed.
ARG BUILD_IMAGE=eclipse-temurin:25-jdk-noble
ARG RUNTIME_IMAGE=ubuntu:resolute-20260108

FROM ${BUILD_IMAGE} AS builder

RUN apt-get update && apt-get install -y --no-install-recommends \
        adduser ant ca-certificates curl unzip \
    && rm -rf /var/lib/apt/lists/*

RUN addgroup --system --gid 500 appgroup \
    && adduser --system --uid 500 --ingroup appgroup --home /home/appuser appuser

ENV HOME=/home/appuser \
    GATEWAY_HOME=/home/appuser/Jts/ibgateway/1019
USER appuser
WORKDIR /tmp

# Keep the existing installation path for compatibility with run.sh.
# Pass a new cache key whenever the current Stable release must be fetched.
ARG IB_GATEWAY_CACHE_BUST=0
RUN set -eu; \
    echo "IB Gateway Stable cache key: ${IB_GATEWAY_CACHE_BUST}"; \
    curl -fsSL --retry 3 \
        https://download2.interactivebrokers.com/installers/ibgateway/stable-standalone/ibgateway-stable-standalone-linux-x64.sh \
        -o /tmp/ibgateway-installer.sh; \
    chmod +x /tmp/ibgateway-installer.sh; \
    /tmp/ibgateway-installer.sh -q -dir "$GATEWAY_HOME"; \
    rm /tmp/ibgateway-installer.sh; \
    test -d "$GATEWAY_HOME/jars"; \
    test -f "$GATEWAY_HOME/.install4j/i4jruntime.jar"

USER root
WORKDIR /build/IBC

# GoogleAuth and the dependency used for decoding the TOTP secret.
# The IB Gateway jars take precedence in IBC's runtime classpath.
RUN set -eu; \
    mkdir -p lib; \
    curl -fsSL --retry 3 \
        https://repo.maven.apache.org/maven2/com/warrenstrange/googleauth/1.5.0/googleauth-1.5.0.jar \
        -o lib/googleauth-1.5.0.jar; \
    curl -fsSL --retry 3 \
        https://repo.maven.apache.org/maven2/commons-codec/commons-codec/1.17.1/commons-codec-1.17.1.jar \
        -o lib/commons-codec-1.17.1.jar; \
    jar tf lib/googleauth-1.5.0.jar >/dev/null; \
    jar tf lib/commons-codec-1.17.1.jar >/dev/null

# Copy only the upstream build inputs. Keep secrets outside resources/.
COPY build.xml LICENSE.txt ./
COPY src/ ./src/
COPY resources/ ./resources/

ENV IBC_BIN=${GATEWAY_HOME}

# Use the existing upstream Ant build. No patching of Java source in Docker.
RUN set -eu; \
    grep -q 'googleauth-1.5.0.jar' resources/scripts/ibcstart.sh; \
    rm -f resources/IBC.jar; \
    ant clean dist; \
    test -s target/IBCLinux/IBC.jar; \
    mkdir -p /opt/ibc; \
    cp -a target/IBCLinux/. /opt/ibc/; \
    mkdir -p /opt/ibc/lib; \
    cp lib/*.jar /opt/ibc/lib/; \
    sed -i 's|/lib/googleauth-1\.5\.0\.jar|/lib/*|g' /opt/ibc/scripts/ibcstart.sh; \
    find /opt/ibc -type f -name '*.sh' -exec chmod 0755 {} +; \
    test -s /opt/ibc/lib/googleauth-1.5.0.jar; \
    javap -p -classpath /opt/ibc/IBC.jar ibcalpha.ibc.SecondFactorAuthenticationDialogHandler | grep -q 'handleTotpEntry'; \
    cat /opt/ibc/version

FROM ${RUNTIME_IMAGE} AS runtime

RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends \
        adduser bash ca-certificates openssl xvfb xauth x11-utils x11vnc socat xterm \
        fontconfig fonts-dejavu-core libx11-6 libxext6 libxi6 libxrender1 \
        libxtst6 libfreetype6 libasound2t64 libgl1 \
    && rm -rf /var/lib/apt/lists/* \
    && addgroup --system --gid 500 appgroup \
    && adduser --system --uid 500 --ingroup appgroup --home /home/appuser appuser \
    && mkdir -p /tmp/.X11-unix \
    && chmod 1777 /tmp/.X11-unix

ENV HOME=/home/appuser
COPY --from=builder --chown=500:500 /home/appuser/ /home/appuser/
COPY --from=builder --chown=500:500 /opt/ibc/ /opt/ibc/
COPY --chmod=0755 run.sh /run.sh

WORKDIR /opt/ibc
USER 500:500
EXPOSE 4002 5900
CMD ["/run.sh"]
