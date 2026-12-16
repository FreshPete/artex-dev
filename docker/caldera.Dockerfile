# MITRE/Apache Caldera adversary emulation platform (caldera-adversary-emulation skill).
#
# Build context is this ARTEX repo (compose builds it with `context: .`, `dockerfile:
# docker/caldera.Dockerfile`), but nothing else from this repo is used — every file that ends
# up in the image comes from a pinned clone of apache/caldera. The repo moved from
# `mitre/caldera` to `apache/caldera` (now an Apache Software Foundation project).
#
# Pinned to release tag 5.3.0, but a git tag name is not what's actually verified below: 5.3.0
# is an *annotated* tag object (dd22d543a519afe63ca35c454bf1add5d75c45dc), a separate thing from
# the commit it points to. What's checked out and verified here is that commit.
ARG CALDERA_COMMIT=b24f6e7a99cab19cbf417009bda9b9c6c81abc31

# ------------------------------------------------------------------- src ---
# Pinned, commit-verified clone with all 17 submodule plugins (sandcat, stockpile, ssl,
# caltack, compass, access, atomic, response, gameboard, manx, training, builder, human,
# fieldmanual, debrief, emu, magma) — same digest already pinned for the `tools` stage in the
# main Dockerfile, reused here for layer-cache locality.
FROM debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc AS src
ARG CALDERA_COMMIT
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates git \
    && rm -rf /var/lib/apt/lists/*
RUN set -eux; \
    git clone --recursive --quiet https://github.com/apache/caldera /opt/caldera; \
    git -C /opt/caldera checkout --quiet --recurse-submodules "$CALDERA_COMMIT"; \
    commit="$(git -C /opt/caldera rev-parse HEAD)"; \
    if [ "$commit" != "$CALDERA_COMMIT" ]; then echo "caldera commit mismatch: want $CALDERA_COMMIT got $commit" >&2; exit 1; fi; \
    find /opt/caldera -name .git -type d -prune -exec rm -rf {} +

# ------------------------------------------------------------ magma (web UI) ---
# Mirrors Caldera's own root Dockerfile's UI-build stage at the pinned commit. Left on the
# floating `node:23` tag rather than a digest ARTEX pins itself — this stage is a faithful
# replica of a specific third-party project's own tested build, not new ARTEX-authored
# infrastructure; deviating from what upstream actually builds against trades one kind of
# drift (their tag moving) for another (compiling against a Node they never tested this
# commit with).
FROM node:23 AS ui-build
COPY --from=src /opt/caldera /usr/src/app
WORKDIR /usr/src/app/plugins/magma
RUN npm install && npm run build

# --------------------------------------------------------------- runtime ---
FROM debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc
WORKDIR /usr/src/app
COPY --from=src /opt/caldera ./
COPY --from=ui-build /usr/src/app/plugins/magma/dist ./plugins/magma/dist
ENV TZ=UTC
# full: bundles the atomic-red-team + adversary_emulation_library technique data at build time
# so an operation needs no further egress mid-engagement, at the cost of a larger image; slim
# drops the `atomic` plugin entry from conf/default.yml instead. Matches upstream's own
# VARIANT build-arg exactly.
ARG VARIANT=full
RUN apt-get update && apt-get install -y --no-install-recommends \
      git curl unzip python3-dev python3-pip golang-go mingw-w64 zlib1g gcc ca-certificates \
    && rm -rf /var/lib/apt/lists/*
RUN sed -i 's/\r$//' plugins/sandcat/update-agents.sh
RUN pip3 install --break-system-packages --no-cache-dir -r requirements.txt
RUN set -eux; \
    if [ "$VARIANT" = "full" ]; then \
      git clone --depth 1 https://github.com/redcanaryco/atomic-red-team plugins/atomic/data/atomic-red-team; \
      git clone --depth 1 https://github.com/center-for-threat-informed-defense/adversary_emulation_library plugins/atomic/data/adversary_emulation_library; \
    else \
      sed -i '/atomic/d' conf/default.yml; \
    fi
RUN bash plugins/emu/download_payloads.sh
RUN find . -name .git -type d -prune -exec rm -rf {} +
RUN cd plugins/sandcat/gocat && go mod tidy && go mod download
RUN bash plugins/sandcat/update-agents.sh
RUN pip3 install --break-system-packages --no-cache-dir -r plugins/emu/requirements.txt
# 8888 HTTP UI/beacon contact (what the artex service reaches over the compose network);
# 8443 HTTPS; 7010/7011(udp)/7012 and 8853 (DNS)/8022 (SSH)/2222 (FTP) are optional
# additional C2 contact channels, not all of which will actually bind without further config.
EXPOSE 8888 8443 7010 7011/udp 7012 8853 8022 2222
STOPSIGNAL SIGINT
ENTRYPOINT ["python3", "server.py"]
# --insecure: use conf/default.yml's placeholder secrets (ADMIN123 etc.) instead of expecting
# a hand-authored conf/local.yml — required for a from-scratch container, not a TLS toggle.
# Default login is red/admin from that same file — rotate before any real use. No --build:
# that flag only matters when live source is bind-mounted over /usr/src/app (upstream's own
# dev-mode docker-compose.yml does this); this image's plugins/magma/dist is already built.
CMD ["--insecure"]
