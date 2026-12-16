# syntax=docker/dockerfile:1
#
# Multi-stage build: `docker compose up -d --build` (or `docker build .`) produces
# the complete image from source. No prebuilt binary in the build context is needed,
# so a fresh `git clone` builds — dist/ is git-ignored and is no longer required.
#
#   frontend (web) -> Go binary with embedded UI (build) -> runtime image
#
# The Go binary is produced by build.sh with the same flags the release workflow's
# binaries job uses, so the image binary and the published release binary come from
# one source.

# ---------------------------------------------------------------- frontend ---
# Pinned to the Node 22 line the CI/release workflows use. On the build platform
# only; the frontend static export is architecture-independent.
FROM --platform=$BUILDPLATFORM node:26-bookworm-slim@sha256:c54438ba7af5c051f986abcbd084d07111a0c442343f3c27941806a4dddcb57c AS web
ENV NEXT_TELEMETRY_DISABLED=1
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci --ignore-scripts
COPY web/ ./
RUN npm run build:static

# ------------------------------------------------------------- Go binary ---
# Pinned to the exact Go release go.mod requires. The official image sets
# GOTOOLCHAIN=local, so a floating 1.26 tag that lags go.mod fails the build;
# bump this together with the go line in go.mod. The binary is CGO-free, so this
# stage runs on the build platform and cross-compiles to $TARGETARCH without QEMU.
FROM --platform=$BUILDPLATFORM golang:1.27.4-bookworm@sha256:ce59b41415e2524ae99926fe1f37ce48ba8c194dcbd2a56a65436cdcefa2bd34 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/root/go/pkg/mod go mod download
COPY . .
# Reuse the frontend built above; build.sh skips its own frontend step.
COPY --from=web /src/web/out ./server/webui/dist
ARG ARTEX_VERSION=dev
ARG TARGETOS
ARG TARGETARCH
# Same flags as the release binaries job (ARTEX_COMPRESS=0, -trimpath,
# -X main.version), driven through build.sh so there is one build path.
RUN --mount=type=cache,target=/root/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    ARTEX_SKIP_FRONTEND=1 \
    ARTEX_SKIP_NPM_CI=1 \
    ARTEX_COMPRESS=0 \
    ARTEX_OUTPUT=/out/artex \
    ARTEX_BUILD_VERSION="${ARTEX_VERSION}" \
    bash ./build.sh --target "${TARGETOS:-linux}/${TARGETARCH:-amd64}"

# ------------------------------------------------------- third-party tools ---
# Web-recon toolbox (drost-community take 1, #100): pinned release binaries, staged
# on the build platform and copied into /usr/local/bin of the runtime image so hunt
# workers can run them directly through their Bash tool. Versions pinned per tool;
# upgrade deliberately.
#
# Every archive is verified against a SHA-256 written down here, per asset and per
# architecture, not against the *_checksums.txt of its own GitHub release. Checking
# against that file catches a corrupted or swapped download and a moved tag, but the
# digest and the artifact it describes come from the same publisher and the same
# release: a replacement asset and a replacement checksums file agree with each
# other and the build passes. Pinning the digest here moves that decision out of the
# build, so a swapped asset fails unless the diff that swaps it also changes the
# digest a reviewer reads.
#
# Cost: a version bump is now three edits (the version ARG and the two digests), and
# a publisher re-uploading an asset under the same tag breaks the build until the
# digest is bumped on purpose. That is the trade: the build stops trusting the
# channel it downloads from.
#
# sqlmap has no release binaries: it is a shallow clone of a pinned tag, checked
# against the expected commit, which is the same idea.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS tools
ARG TARGETARCH
ARG NUCLEI_VERSION=v3.11.1
ARG NUCLEI_SHA256_AMD64=ea63d4ae232808cd7c6bc00d0142428e231fab59dae01042246097d195835ab6
ARG NUCLEI_SHA256_ARM64=8044e3d9768ba0a744b2872c1a87e813006f013da97ca9f50f7661a4203bec07
ARG HTTPX_VERSION=v1.12.0
ARG HTTPX_SHA256_AMD64=9d8439e8b6c9aa7d1e2314817a392e00d5178da3af5652f7475f88868f418f76
ARG HTTPX_SHA256_ARM64=fd7b123c1dfbc3d69f19f524e4eebcd6ec06b9a6cbd56813c76f11645197331e
ARG SUBFINDER_VERSION=v2.17.0
ARG SUBFINDER_SHA256_AMD64=a39c3e5c7a26ef3c430915c4d6cbf7716a00f26769a75e9405aba796142eba37
ARG SUBFINDER_SHA256_ARM64=24913d49dddc1d3a5e99a4a7580da5be980959b9415b96f52c4f7f4124392190
ARG KATANA_VERSION=v1.8.0
ARG KATANA_SHA256_AMD64=cb027ae99d0757061b70c07a15c7a80f62c5a535ab52c4a329f80c4b0a7309d2
ARG KATANA_SHA256_ARM64=80e269210727a855511ffac8dfb01297b2344742acec71a35e8ba4a67a90f0f2
ARG FFUF_VERSION=v2.3.0
ARG FFUF_SHA256_AMD64=b2a3c725fcb9da175159682f54d6e9149f2905b00d84d155e7efc5d599975ceb
ARG FFUF_SHA256_ARM64=e2d712615d53da797ee929006e41f2df5a7960a5353133db9c150ddaa22ae4e8
ARG DALFOX_VERSION=v3.2.4
ARG DALFOX_SHA256_AMD64=c11cfd2f8261973f0a2a2a1eba5a147ce77712a29acfa6343f9847fb8bb7eca2
ARG DALFOX_SHA256_ARM64=fd56b0b7da2d06868cd73b504f41d21314629feffcd5bdc97718db1c9dd2fa70
ARG SQLMAP_VERSION=1.9.9
ARG SQLMAP_COMMIT=cceda39208b5aad478de2c3f731df4239d9881f6
# The ARGs below back the newer AD/OSINT/web/tunneling skill set, staged here the
# same way as everything above: a pinned release + a digest/commit a reviewer can
# read, verified against the actual downloaded bytes by this stage's own RUN step
# (never against a project's self-published checksums file — see the block
# comment above this stage for why that distinction matters).
ARG KERBRUTE_VERSION=v1.0.3
ARG KERBRUTE_SHA256_AMD64=710a9d2653c8bd3689e451778dab9daec0de4c4c75f900788ccf23ef254b122a
ARG GOSHS_VERSION=v2.1.9
ARG GOSHS_SHA256_AMD64=cc079001b3570552fc672d9c65f84e12492359cf5e6442f9ea4f0cb3ffd6a9c2
ARG GOSHS_SHA256_ARM64=e0911d00687d1d5338271e1e7d3e19a2eea24679601c8f5052323fc7b8a4569d
ARG RCLONE_VERSION=v1.76.1
ARG RCLONE_SHA256_AMD64=76e009a1d5d9325eeec3f9e0f6140c48f7b06a8cc66cec4d8ce8f1024ffa6c31
ARG RCLONE_SHA256_ARM64=3eef4b7ed3f71f9d8c37ab63939caafb35f61441819bb91c53b4ce5c1181c698
ARG AMASS_VERSION=v5.1.3
ARG AMASS_SHA256_AMD64=4c12b725e4ce4981ece93a5e1566bd7391be1f349468856a79d31a43012ae201
ARG AMASS_SHA256_ARM64=02316f4e5703420cd86890c3c61f6d56ed10277d2bfea076d4e5cfd1a6b6099a
ARG GOBUSTER_VERSION=v3.8.2
ARG GOBUSTER_SHA256_AMD64=c8a8c6a966eeb011d682a0ef2305a3e3a86b8b3fabe744350c00a766cc0f8021
ARG GOBUSTER_SHA256_ARM64=84b175ae5ae770efddb3e675b0e24e56ef0f484a0d751beff0b0629e52c7f4da
ARG TRUFFLEHOG_VERSION=v3.100.1
ARG TRUFFLEHOG_SHA256_AMD64=b2460688116f29ce33f1afe16d14fef3fa3db928e74ba55a6c9fed392c60ad69
ARG TRUFFLEHOG_SHA256_ARM64=017b4f2124199c164579caff85c07839be1c79f6e5908b0f1dd3bccc775c6452
ARG GITLEAKS_VERSION=v8.30.1
ARG GITLEAKS_SHA256_AMD64=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
ARG GITLEAKS_SHA256_ARM64=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080
ARG NOSEYPARKER_VERSION=v0.24.0
ARG NOSEYPARKER_SHA256_AMD64=1bd04ea06ce886a7cd1995a814c5570be01b019adacf27fd158cbdfb01da1f3c
ARG NOSEYPARKER_SHA256_ARM64=9b7e0294c7a0a49942b459bcfa46d57e7f4a01a675e20c51ab8069ef30088edf
ARG GH_VERSION=v2.107.0
ARG GH_SHA256_AMD64=3ff57ee1d323cf8ccb836f8fa4e59b9490aec0ebf596478e90f2ddd796bbb270
ARG GH_SHA256_ARM64=2aa49071b5cc4665ae6f3af7d513f874fa9a648daf0aa4107f0630444ffbca1f
ARG FEROXBUSTER_VERSION=v2.14.0
ARG FEROXBUSTER_SHA256_AMD64=3ab2cefdb03af090bcf11c4b82bd85a7e8a2b4439237ac06993568eade28ee96
ARG FEROXBUSTER_SHA256_ARM64=8b3c30a2baf249963331ac1f9417e44eeadc00774b127e2452786a4f32a9a7ea
ARG CHISEL_VERSION=v1.12.0
ARG CHISEL_SHA256_AMD64=f3f180f1d93aa72cce4e6386f98cc06569a0146fbd65eb4423cf83e6434bcfe6
ARG CHISEL_SHA256_ARM64=2ec6152cd2c74fe0146d4d79e4e7aa174521368c56e433d55e023a92ea404ec3
ARG LIGOLO_NG_VERSION=0.9.3
ARG LIGOLO_NG_SHA256_AMD64=751ba2694dc001ad4c3ea5fba8445cb5c5cc54638f592cf7d073d6aefa8a2a9a
ARG LIGOLO_NG_SHA256_ARM64=01a5971507d78072b3b1a204bdd80218e547a75e3d5372d1f23bbd12e9e0f6c8
ARG FRP_VERSION=v0.72.1
ARG FRP_SHA256_AMD64=2cd1ea94ad059d457d52a74a5346fa7807ed196187405e834f5547df20ee4394
ARG FRP_SHA256_ARM64=3e871c34999cc25a20078fe3ccd3e58c6bdd339abe7a07320c5431cb08f0ce2d
ARG CLOUDFLARED_VERSION=2026.12.0
ARG CLOUDFLARED_SHA256_AMD64=55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef
ARG CLOUDFLARED_SHA256_ARM64=113022beb797eb4bb1fa4a32f451aac7ea013dbfad1a55ee22b59c424bf2d373
ARG PHONEINFOGA_VERSION=v2.11.0
ARG PHONEINFOGA_SHA256_AMD64=6173dfc4ec009a6fe688068bac5a250646f5a8f56409098f5edcc7e404b12a52
ARG PHONEINFOGA_SHA256_ARM64=bc8ed51e3e20fe4b82999aac16a7925f783562346563ba4b26e33c90434cd58b
ARG RUSTSCAN_VERSION=2.4.1
ARG RUSTSCAN_SHA256_AMD64=f3a4365d939e3b81f25ba8c37852ce9ac9e938c3cc882c5b3e6fff6152c740be
ARG RUSTSCAN_SHA256_ARM64=4f49103e2dfc9e9709a36da2cd61f1f81613f8d0a203307f750439fc3ce39eae
# nikto (git source, staged here like sqlmap — perl runtime added in the final stage)
ARG NIKTO_VERSION=2.6.1
ARG NIKTO_COMMIT=d201dac320fc5187eac75e723dd07a716196ec5a
# radare2 is not an apt package in bookworm (confirmed live, see the runtime
# stage's apt comment) — staged here as its own published .deb, installed with
# dpkg in the runtime stage where its shared-library dependencies actually exist.
ARG RADARE2_VERSION=6.2.6
ARG RADARE2_SHA256_AMD64=0dddf90e217e38a6a658881b9ec7e217198487c75b7f82a332b3cbd30834636f
ARG RADARE2_SHA256_ARM64=527a8c8a970d5d5013d46ba20d50ef884e33650285c9b3ced64f225b87b7573d
# CredKing/YouMayPasser/MicroBurst: real tools, staged for transfer to a reached
# AWS-Lambda/Windows host — none of the three can run inside this Linux container
# itself (CredKing needs AWS credentials + Lambda, YouMayPasser needs MSVC,
# MicroBurst needs PowerShell on a Windows box). Pinned to an exact commit rather
# than a tag: none of the three publish tagged releases.
ARG CREDKING_COMMIT=88174d1ba0a00a7f12736fd50ad5c84163fa3884
ARG YOUMAYPASSER_COMMIT=f0af25dfcdeaf500897e907e7cb5d8c2c721c18f
ARG MICROBURST_COMMIT=90f1356e5ba27dc8e7396e1a8225d2b8b36e7912
# PayloadsAllTheThings baked at build time (Phase E) for the same reason as
# nuclei-templates below: a runtime git clone depends on egress mid-engagement.
ARG PAYLOADSALLTHETHINGS_COMMIT=52cd6805c4ef96153588cf17686bf2a2f10fff31
# PEASS-ng (linpeas.sh/winPEAS): these are staging-only payloads for a *reached*
# target, not binaries this container runs itself — fetched as individual pinned
# release assets (not a repo clone: the compiled winPEAS .exe files are release
# artifacts, not checked into the source tree) into /opt/peass-ng, same rationale
# as CredKing/YouMayPasser above.
ARG PEASSNG_VERSION=20261215-121e17a7
ARG LINPEAS_SH_SHA256=2688b9d3feebfe34a30a08c97b0090a2582b6d9a75164d55cbcb162be048cfa5
ARG WINPEAS_X64_SHA256=37ac653fbce4420db7f17e8a0deb3f369345365a11a298d05829ecdbcc5ba8fb
ARG WINPEAS_ANY_SHA256=ca8e9ebf85b029ac397887ef333abf44538bf3084128b8563b95c5ab8ceb4504
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
      amd64) PD_ARCH=amd64; FFUF_ARCH=amd64; DALFOX_ARCH=x86_64; GOSHS_ARCH=x86_64; \
             GOBUSTER_ARCH=x86_64; GITLEAKS_ARCH=x64; FEROXBUSTER_ARCH=x86_64; \
             PHONEINFOGA_ARCH=x86_64; NOSEYPARKER_ARCH=x86_64-unknown-linux-gnu; \
             NUCLEI_SUM="$NUCLEI_SHA256_AMD64"; HTTPX_SUM="$HTTPX_SHA256_AMD64"; \
             SUBFINDER_SUM="$SUBFINDER_SHA256_AMD64"; KATANA_SUM="$KATANA_SHA256_AMD64"; \
             FFUF_SUM="$FFUF_SHA256_AMD64"; DALFOX_SUM="$DALFOX_SHA256_AMD64"; \
             GOSHS_SUM="$GOSHS_SHA256_AMD64"; RCLONE_SUM="$RCLONE_SHA256_AMD64"; \
             AMASS_SUM="$AMASS_SHA256_AMD64"; GOBUSTER_SUM="$GOBUSTER_SHA256_AMD64"; \
             TRUFFLEHOG_SUM="$TRUFFLEHOG_SHA256_AMD64"; GITLEAKS_SUM="$GITLEAKS_SHA256_AMD64"; \
             NOSEYPARKER_SUM="$NOSEYPARKER_SHA256_AMD64"; GH_SUM="$GH_SHA256_AMD64"; \
             FEROXBUSTER_SUM="$FEROXBUSTER_SHA256_AMD64"; CHISEL_SUM="$CHISEL_SHA256_AMD64"; \
             LIGOLO_NG_SUM="$LIGOLO_NG_SHA256_AMD64"; FRP_SUM="$FRP_SHA256_AMD64"; \
             CLOUDFLARED_SUM="$CLOUDFLARED_SHA256_AMD64"; PHONEINFOGA_SUM="$PHONEINFOGA_SHA256_AMD64" ;; \
      arm64) PD_ARCH=arm64; FFUF_ARCH=arm64; DALFOX_ARCH=aarch64; GOSHS_ARCH=arm64; \
             GOBUSTER_ARCH=arm64; GITLEAKS_ARCH=arm64; FEROXBUSTER_ARCH=aarch64; \
             PHONEINFOGA_ARCH=arm64; NOSEYPARKER_ARCH=aarch64-unknown-linux-gnu; \
             NUCLEI_SUM="$NUCLEI_SHA256_ARM64"; HTTPX_SUM="$HTTPX_SHA256_ARM64"; \
             SUBFINDER_SUM="$SUBFINDER_SHA256_ARM64"; KATANA_SUM="$KATANA_SHA256_ARM64"; \
             FFUF_SUM="$FFUF_SHA256_ARM64"; DALFOX_SUM="$DALFOX_SHA256_ARM64"; \
             GOSHS_SUM="$GOSHS_SHA256_ARM64"; RCLONE_SUM="$RCLONE_SHA256_ARM64"; \
             AMASS_SUM="$AMASS_SHA256_ARM64"; GOBUSTER_SUM="$GOBUSTER_SHA256_ARM64"; \
             TRUFFLEHOG_SUM="$TRUFFLEHOG_SHA256_ARM64"; GITLEAKS_SUM="$GITLEAKS_SHA256_ARM64"; \
             NOSEYPARKER_SUM="$NOSEYPARKER_SHA256_ARM64"; GH_SUM="$GH_SHA256_ARM64"; \
             FEROXBUSTER_SUM="$FEROXBUSTER_SHA256_ARM64"; CHISEL_SUM="$CHISEL_SHA256_ARM64"; \
             LIGOLO_NG_SUM="$LIGOLO_NG_SHA256_ARM64"; FRP_SUM="$FRP_SHA256_ARM64"; \
             CLOUDFLARED_SUM="$CLOUDFLARED_SHA256_ARM64"; PHONEINFOGA_SUM="$PHONEINFOGA_SHA256_ARM64" ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    mkdir -p /out; \
    fetch() { base="$1"; asset="$2"; want="$3"; name="$4"; \
      rm -rf /tmp/t; mkdir -p /tmp/t/x; \
      curl -fsSL "$base/$asset" -o "/tmp/t/$asset"; \
      if [ -z "$want" ]; then echo "no pinned digest for $asset" >&2; exit 1; fi; \
      got="$(sha256sum "/tmp/t/$asset" | cut -d' ' -f1)"; \
      if [ "$want" != "$got" ]; then echo "checksum mismatch for $asset: want $want got $got" >&2; exit 1; fi; \
      case "$asset" in \
        *.zip) unzip -q "/tmp/t/$asset" -d /tmp/t/x ;; \
        *.tar.gz|*.tgz) tar -xzf "/tmp/t/$asset" -C /tmp/t/x ;; \
        *.gz) gunzip -c "/tmp/t/$asset" > "/tmp/t/x/$name" ;; \
        *) cp "/tmp/t/$asset" "/tmp/t/x/$name" ;; \
      esac; \
      find /tmp/t/x -type f -name "$name" -exec install -m 0755 {} /out/ \; ; \
      [ -x "/out/$name" ] || { echo "$name not found in $asset" >&2; exit 1; }; \
      rm -rf /tmp/t; }; \
    gh="https://github.com"; \
    fetch "$gh/projectdiscovery/nuclei/releases/download/$NUCLEI_VERSION" \
      "nuclei_${NUCLEI_VERSION#v}_linux_${PD_ARCH}.zip" "$NUCLEI_SUM" nuclei; \
    fetch "$gh/projectdiscovery/httpx/releases/download/$HTTPX_VERSION" \
      "httpx_${HTTPX_VERSION#v}_linux_${PD_ARCH}.zip" "$HTTPX_SUM" httpx; \
    fetch "$gh/projectdiscovery/subfinder/releases/download/$SUBFINDER_VERSION" \
      "subfinder_${SUBFINDER_VERSION#v}_linux_${PD_ARCH}.zip" "$SUBFINDER_SUM" subfinder; \
    fetch "$gh/projectdiscovery/katana/releases/download/$KATANA_VERSION" \
      "katana_${KATANA_VERSION#v}_linux_${PD_ARCH}.zip" "$KATANA_SUM" katana; \
    fetch "$gh/ffuf/ffuf/releases/download/$FFUF_VERSION" \
      "ffuf_${FFUF_VERSION#v}_linux_${FFUF_ARCH}.tar.gz" "$FFUF_SUM" ffuf; \
    fetch "$gh/hahwul/dalfox/releases/download/$DALFOX_VERSION" \
      "dalfox-${DALFOX_VERSION}-linux-${DALFOX_ARCH}-musl.tar.gz" "$DALFOX_SUM" dalfox; \
    if [ "${TARGETARCH:-amd64}" = "amd64" ]; then \
      fetch "$gh/ropnop/kerbrute/releases/download/$KERBRUTE_VERSION" \
        "kerbrute_linux_amd64" "$KERBRUTE_SHA256_AMD64" kerbrute; \
    else \
      echo "kerbrute: no arm64 release published upstream, skipping on this arch" >&2; \
    fi; \
    fetch "$gh/goshs-labs/goshs/releases/download/$GOSHS_VERSION" \
      "goshs_${GOSHS_VERSION}_linux_${GOSHS_ARCH}.tar.gz" "$GOSHS_SUM" goshs; \
    fetch "$gh/rclone/rclone/releases/download/$RCLONE_VERSION" \
      "rclone-${RCLONE_VERSION}-linux-${PD_ARCH}.zip" "$RCLONE_SUM" rclone; \
    fetch "$gh/owasp-amass/amass/releases/download/$AMASS_VERSION" \
      "amass_linux_${PD_ARCH}.tar.gz" "$AMASS_SUM" amass; \
    fetch "$gh/OJ/gobuster/releases/download/$GOBUSTER_VERSION" \
      "gobuster_Linux_${GOBUSTER_ARCH}.tar.gz" "$GOBUSTER_SUM" gobuster; \
    fetch "$gh/trufflesecurity/trufflehog/releases/download/$TRUFFLEHOG_VERSION" \
      "trufflehog_${TRUFFLEHOG_VERSION#v}_linux_${PD_ARCH}.tar.gz" "$TRUFFLEHOG_SUM" trufflehog; \
    fetch "$gh/gitleaks/gitleaks/releases/download/$GITLEAKS_VERSION" \
      "gitleaks_${GITLEAKS_VERSION#v}_linux_${GITLEAKS_ARCH}.tar.gz" "$GITLEAKS_SUM" gitleaks; \
    fetch "$gh/praetorian-inc/noseyparker/releases/download/$NOSEYPARKER_VERSION" \
      "noseyparker-${NOSEYPARKER_VERSION}-${NOSEYPARKER_ARCH}.tar.gz" "$NOSEYPARKER_SUM" noseyparker; \
    fetch "$gh/cli/cli/releases/download/$GH_VERSION" \
      "gh_${GH_VERSION#v}_linux_${PD_ARCH}.tar.gz" "$GH_SUM" gh; \
    fetch "$gh/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION" \
      "cloudflared-linux-${PD_ARCH}" "$CLOUDFLARED_SUM" cloudflared; \
    fetch "$gh/sundowndev/phoneinfoga/releases/download/$PHONEINFOGA_VERSION" \
      "phoneinfoga_Linux_${PHONEINFOGA_ARCH}.tar.gz" "$PHONEINFOGA_SUM" phoneinfoga; \
    fetch "$gh/fatedier/frp/releases/download/$FRP_VERSION" \
      "frp_${FRP_VERSION#v}_linux_${PD_ARCH}.tar.gz" "$FRP_SUM" frpc; \
    case "${TARGETARCH:-amd64}" in \
      amd64) FEROXBUSTER_ASSET="x86_64-linux-feroxbuster.tar.gz" ;; \
      arm64) FEROXBUSTER_ASSET="aarch64-linux-feroxbuster.zip" ;; \
    esac; \
    fetch "$gh/epi052/feroxbuster/releases/download/$FEROXBUSTER_VERSION" \
      "$FEROXBUSTER_ASSET" "$FEROXBUSTER_SUM" feroxbuster; \
    fetch "$gh/jpillora/chisel/releases/download/$CHISEL_VERSION" \
      "chisel_${CHISEL_VERSION#v}_linux_${PD_ARCH}.gz" "$CHISEL_SUM" chisel; \
    fetch "$gh/nicocha30/ligolo-ng/releases/download/v$LIGOLO_NG_VERSION" \
      "ligolo-ng_proxy_${LIGOLO_NG_VERSION}_linux_${PD_ARCH}.tar.gz" "$LIGOLO_NG_SUM" proxy; \
    mv /out/proxy /out/ligolo-ng-proxy; \
    case "${TARGETARCH:-amd64}" in \
      amd64) RS_ASSET="x86_64-linux-rustscan.tar.gz.zip"; RS_SUM="$RUSTSCAN_SHA256_AMD64" ;; \
      arm64) RS_ASSET="aarch64-linux-rustscan.zip"; RS_SUM="$RUSTSCAN_SHA256_ARM64" ;; \
    esac; \
    rm -rf /tmp/rs; mkdir -p /tmp/rs; \
    curl -fsSL "$gh/bee-san/RustScan/releases/download/$RUSTSCAN_VERSION/$RS_ASSET" -o /tmp/rs/rs.zip; \
    rs_got="$(sha256sum /tmp/rs/rs.zip | cut -d' ' -f1)"; \
    if [ "$rs_got" != "$RS_SUM" ]; then echo "checksum mismatch for rustscan ($RS_ASSET): want $RS_SUM got $rs_got" >&2; exit 1; fi; \
    unzip -q /tmp/rs/rs.zip -d /tmp/rs/x; \
    inner="$(find /tmp/rs/x -name '*.tar.gz')"; \
    if [ -n "$inner" ]; then tar -xzf "$inner" -C /tmp/rs/x; fi; \
    find /tmp/rs/x -type f -name rustscan -exec install -m 0755 {} /out/ \; ; \
    rm -rf /tmp/rs; \
    mkdir -p /opt/radare2; \
    radare2_deb() { arch="$1"; sum="$2"; \
      curl -fsSL "$gh/radareorg/radare2/releases/download/$RADARE2_VERSION/radare2_${RADARE2_VERSION}_${arch}.deb" \
        -o "/opt/radare2/radare2.deb"; \
      got="$(sha256sum "/opt/radare2/radare2.deb" | cut -d' ' -f1)"; \
      if [ "$got" != "$sum" ]; then echo "checksum mismatch for radare2 .deb ($arch): want $sum got $got" >&2; exit 1; fi; }; \
    case "${TARGETARCH:-amd64}" in \
      amd64) radare2_deb amd64 "$RADARE2_SHA256_AMD64" ;; \
      arm64) radare2_deb arm64 "$RADARE2_SHA256_ARM64" ;; \
    esac; \
    git clone --quiet --depth 1 --branch "$SQLMAP_VERSION" https://github.com/sqlmapproject/sqlmap /opt/sqlmap; \
    commit="$(git -C /opt/sqlmap rev-parse HEAD)"; \
    if [ "$commit" != "$SQLMAP_COMMIT" ]; then echo "sqlmap commit mismatch: want $SQLMAP_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/sqlmap/.git; \
    git clone --quiet https://github.com/sullo/nikto /opt/nikto; \
    git -C /opt/nikto checkout --quiet "$NIKTO_COMMIT"; \
    commit="$(git -C /opt/nikto rev-parse HEAD)"; \
    if [ "$commit" != "$NIKTO_COMMIT" ]; then echo "nikto commit mismatch: want $NIKTO_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/nikto/.git; \
    git clone --quiet https://github.com/Und3rf10w/CredKing /opt/credking; \
    git -C /opt/credking checkout --quiet "$CREDKING_COMMIT"; \
    commit="$(git -C /opt/credking rev-parse HEAD)"; \
    if [ "$commit" != "$CREDKING_COMMIT" ]; then echo "CredKing commit mismatch: want $CREDKING_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/credking/.git; \
    git clone --quiet https://github.com/Und3rf10w/YouMayPasser /opt/youmaypasser; \
    git -C /opt/youmaypasser checkout --quiet "$YOUMAYPASSER_COMMIT"; \
    commit="$(git -C /opt/youmaypasser rev-parse HEAD)"; \
    if [ "$commit" != "$YOUMAYPASSER_COMMIT" ]; then echo "YouMayPasser commit mismatch: want $YOUMAYPASSER_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/youmaypasser/.git; \
    git clone --quiet https://github.com/NetSPI/MicroBurst /opt/microburst; \
    git -C /opt/microburst checkout --quiet "$MICROBURST_COMMIT"; \
    commit="$(git -C /opt/microburst rev-parse HEAD)"; \
    if [ "$commit" != "$MICROBURST_COMMIT" ]; then echo "MicroBurst commit mismatch: want $MICROBURST_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/microburst/.git; \
    git clone --quiet https://github.com/swisskyrepo/PayloadsAllTheThings /opt/payloadsallthethings; \
    git -C /opt/payloadsallthethings checkout --quiet "$PAYLOADSALLTHETHINGS_COMMIT"; \
    commit="$(git -C /opt/payloadsallthethings rev-parse HEAD)"; \
    if [ "$commit" != "$PAYLOADSALLTHETHINGS_COMMIT" ]; then echo "PayloadsAllTheThings commit mismatch: want $PAYLOADSALLTHETHINGS_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/payloadsallthethings/.git; \
    mkdir -p /opt/peass-ng; \
    peass_url="$gh/peass-ng/PEASS-ng/releases/download/$PEASSNG_VERSION"; \
    curl -fsSL "$peass_url/linpeas.sh" -o /opt/peass-ng/linpeas.sh; \
    got="$(sha256sum /opt/peass-ng/linpeas.sh | cut -d' ' -f1)"; \
    if [ "$got" != "$LINPEAS_SH_SHA256" ]; then echo "checksum mismatch for linpeas.sh: want $LINPEAS_SH_SHA256 got $got" >&2; exit 1; fi; \
    chmod 0755 /opt/peass-ng/linpeas.sh; \
    curl -fsSL "$peass_url/winPEASx64.exe" -o /opt/peass-ng/winPEASx64.exe; \
    got="$(sha256sum /opt/peass-ng/winPEASx64.exe | cut -d' ' -f1)"; \
    if [ "$got" != "$WINPEAS_X64_SHA256" ]; then echo "checksum mismatch for winPEASx64.exe: want $WINPEAS_X64_SHA256 got $got" >&2; exit 1; fi; \
    curl -fsSL "$peass_url/winPEASany.exe" -o /opt/peass-ng/winPEASany.exe; \
    got="$(sha256sum /opt/peass-ng/winPEASany.exe | cut -d' ' -f1)"; \
    if [ "$got" != "$WINPEAS_ANY_SHA256" ]; then echo "checksum mismatch for winPEASany.exe: want $WINPEAS_ANY_SHA256 got $got" >&2; exit 1; fi

# -------------------------------------------------------- nuclei templates ---
# nuclei ships no templates in the binary: on first run it clones
# projectdiscovery/nuclei-templates into $HOME/nuclei-templates. Where the process
# cannot reach github.com that install fails softly — it logs "nuclei-templates are
# not installed, installing...", then "no templates found in path", and exits 0, so a
# scan starts with an empty template set and looks like a broken tool. That is the
# normal case behind an egress allowlist, and the case for every agent-run scan: the
# executor's HOME is /app/data/exec-home, not the root-owned home the image is
# built with. Bake the set at a fixed path instead, and point nuclei at it with
# NUCLEI_TEMPLATES_DIR in the runtime stage, so the lookup does not depend on HOME or
# on which user the process runs as. Tag and commit are both pinned and asserted: a
# moved tag fails the build rather than silently changing the template set.
ARG NUCLEI_TEMPLATES_VERSION=v10.5.1
ARG NUCLEI_TEMPLATES_COMMIT=79fb682760ab3d5b0e22afbb44709353cbebf023
RUN set -eux; \
    git clone --quiet --depth 1 --branch "$NUCLEI_TEMPLATES_VERSION" \
      https://github.com/projectdiscovery/nuclei-templates /opt/nuclei-templates; \
    commit="$(git -C /opt/nuclei-templates rev-parse HEAD)"; \
    if [ "$commit" != "$NUCLEI_TEMPLATES_COMMIT" ]; then echo "nuclei-templates commit mismatch: want $NUCLEI_TEMPLATES_COMMIT got $commit" >&2; exit 1; fi; \
    rm -rf /opt/nuclei-templates/.git; \
    count="$(find /opt/nuclei-templates -name '*.yaml' | wc -l)"; \
    echo "baked nuclei templates: $count"; \
    test "$count" -gt 10000

# ---------------------------------------------------------------- runtime ---
FROM python:3.12-slim-bookworm@sha256:935c3c5b12357a7e10caa9c1e6ca5692344d97cf229832ef584be2cec9fc03df
ARG TARGETARCH
# Common tools: ripgrep / curl / vim, plus a set of recon staples (add/remove as needed).
# Second line here backs the newer AD/privesc/exploit-dev skill set: traceroute
# (active-recon); medusa/crunch/fcrackzip/kpcli (brute-force, alongside
# hydra/hashcat/john/ncrack below); masscan/zmap (nmap-scanning);
# socat (tunneling-port-forwarding); binwalk/flashrom (hardware-exploitation's
# software-only slice — physical JTAG/UART/Proxmark3/ChipWhisperer work stays
# reference-only, this container has no hardware passthrough); smbclient/nbtscan
# (network-services-pentesting); gdb/clang (exploit-development/zero-day-research);
# gnupg (needed to verify Metasploit's apt repo further down this stage).
# nikto and radare2 are NOT apt packages in bookworm (confirmed live: apt-get
# reports "Unable to locate package nikto" / "no installation candidate" for
# radare2) — both are installed below from their own pinned upstream releases
# instead, same trust model as everything fetched in the `tools` stage.
# python3-impacket/python3-paramiko/python3-scapy are deliberately NOT apt
# packages here either (confirmed live, not assumed): this base image already
# ships its own from-source Python at /usr/local/bin/python3 ahead on PATH,
# while Debian's apt packages install against the *system* python3 package's
# dist-packages tree — invisible to the interpreter actually invoked by
# `python3`. python3-impacket additionally ships only broken wrapper scripts,
# not the actual example tools (secretsdump.py etc. aren't installed by it at
# all). Impacket/paramiko/scapy are pip-installed into /opt/venv-ad below
# instead, same pattern as every other themed venv in this stage.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates ripgrep curl wget vim git jq unzip xz-utils \
      dnsutils iputils-ping netcat-openbsd inetutils-telnet whois nmap \
      arp-scan arping fping iproute2 netdiscover net-tools nfs-common \
      rpcbind sqlite3 xxd \
      hashcat hydra john ncrack openssh-client ssh-audit sshpass \
      traceroute medusa crunch fcrackzip kpcli masscan zmap socat \
      binwalk flashrom smbclient nbtscan gdb clang gnupg \
      perl libnet-ssleay-perl libxml-writer-perl
# Node 22 from the official nodejs.org tarball: bookworm's apt nodejs is 18,
# Playwright requires >=20, and 20 is end-of-life. 22 matches the CI and release
# workflows. Verified against a digest pinned here rather than against the fetched
# SHASUMS256.txt, for the reason given at the tools stage.
ARG NODE_VERSION=22.23.4
ARG NODE_SHA256_AMD64=1805bcd35e6815559bd2eb97db438d3fdb0eb3a5e6a977b7c1badca76337e9ce
ARG NODE_SHA256_ARM64=6287aa46b6c375d816e63ae66d024fbbfd70404825aabdfdf898a970871d2f4b
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
      amd64) NODE_ARCH=x64; want="$NODE_SHA256_AMD64" ;; \
      arm64) NODE_ARCH=arm64; want="$NODE_SHA256_ARM64" ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    base="https://nodejs.org/dist/v${NODE_VERSION}"; \
    asset="node-v${NODE_VERSION}-linux-${NODE_ARCH}.tar.xz"; \
    curl -fsSL "$base/$asset" -o "/tmp/$asset"; \
    [ -n "$want" ] || { echo "no pinned digest for $asset" >&2; exit 1; }; \
    got="$(sha256sum "/tmp/$asset" | cut -d' ' -f1)"; \
    if [ "$want" != "$got" ]; then echo "checksum mismatch for $asset: want $want got $got" >&2; exit 1; fi; \
    tar -xJf "/tmp/$asset" -C /usr/local --strip-components=1 --no-same-owner; \
    rm -f "/tmp/$asset"; \
    node --version; npm --version
# Pinned, checksum-verified recon binaries and the sqlmap checkout from the tools stage,
# plus the baked nuclei template set (see the tools stage for why it is baked).
COPY --from=tools /out/ /usr/local/bin/
COPY --from=tools /opt/sqlmap /opt/sqlmap
COPY --from=tools /opt/nuclei-templates /opt/nuclei-templates
# nikto (Perl, runtime deps above) and radare2 (.deb, dpkg-installed below) — see
# the tools stage for why neither is an apt package here.
COPY --from=tools /opt/nikto /opt/nikto
COPY --from=tools /opt/radare2 /opt/radare2
# CredKing/YouMayPasser/MicroBurst/PayloadsAllTheThings/PEASS-ng: staging-only
# material for a reached target (or, for PayloadsAllTheThings, a baked reference
# corpus) — see the tools stage for why these can't run inside this container.
COPY --from=tools /opt/credking /opt/credking
COPY --from=tools /opt/youmaypasser /opt/youmaypasser
COPY --from=tools /opt/microburst /opt/microburst
COPY --from=tools /opt/payloadsallthethings /opt/payloadsallthethings
COPY --from=tools /opt/peass-ng /opt/peass-ng
# dpkg install for radare2 (not an apt package in bookworm — see above); apt-get -f
# resolves whatever shared-library deps the .deb itself doesn't bundle.
RUN dpkg -i /opt/radare2/radare2.deb || true; \
    apt-get update && apt-get install -y -f --no-install-recommends && rm -rf /var/lib/apt/lists/*; \
    rm -rf /opt/radare2; \
    radare2 -v >/dev/null
# Read by nuclei in preference to $HOME/nuclei-templates, so root and the executor
# resolve the same set. The directory stays root-owned and world-readable; scans
# never need to write to it. The second variable keeps the set frozen: without it a
# start with network access runs the routine template update against the public
# repository, which rewrites the baked tree (and, on a slow link, adds tens of MB to
# the writable layer for a result the bake already provides).
ENV NUCLEI_TEMPLATES_DIR=/opt/nuclei-templates \
    DISABLE_NUCLEI_TEMPLATES_PUBLIC_DOWNLOAD=true
# -duc is what keeps this a check rather than an update: `nuclei -tl` runs the
# automatic nuclei/templates update check first, so it could replace the pinned set
# with the latest release inside the layer we are about to inspect.
RUN set -eux; \
    ln -s /opt/sqlmap/sqlmap.py /usr/local/bin/sqlmap; \
    ln -s /opt/nikto/program/nikto.pl /usr/local/bin/nikto; \
    chmod +x /opt/nikto/program/nikto.pl; \
    nuclei -version >/dev/null; httpx -version; subfinder -version; katana -version; \
    ffuf -V >/dev/null; dalfox --version >/dev/null; sqlmap --version >/dev/null; \
    nikto -Version >/dev/null; \
    templates="$(nuclei -tl -silent -duc | wc -l)"; \
    echo "nuclei templates visible at build time: $templates"; \
    test "$templates" -gt 10000; \
    amass -version >/dev/null; gobuster -h >/dev/null; trufflehog --version >/dev/null; \
    gitleaks version >/dev/null; noseyparker --version >/dev/null; gh --version >/dev/null; \
    cloudflared --version >/dev/null; phoneinfoga version >/dev/null; \
    frpc --version >/dev/null; feroxbuster --version >/dev/null; chisel --version >/dev/null; \
    ligolo-ng-proxy -h >/dev/null 2>&1 || true; rustscan --version >/dev/null; \
    rclone version >/dev/null; goshs -v >/dev/null 2>&1 || true; \
    if [ -x /usr/local/bin/kerbrute ]; then kerbrute -h >/dev/null 2>&1 || true; fi

# bbot recursive recon orchestrator (#117): blacklanternsecurity/bbot, AGPL-3.0
# (same license as ARTEX; standalone CLI dependency, not linked code). Pinned
# version, own venv to isolate from the image python. Module dependencies are
# preinstalled (--install-all-deps) so scans never need pip at runtime, which
# would fail under a program's egress allowlist.
ARG BBOT_VERSION=3.0.2
# arm64: bbot's Chrome and retirejs's Node are x86-64; use native builds.
RUN --mount=type=cache,target=/root/.cache/pip \
    --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    python -m venv /opt/bbot; \
    /opt/bbot/bin/pip install "bbot==${BBOT_VERSION}"; \
    ln -s /opt/bbot/bin/bbot /usr/local/bin/bbot; \
    if [ "${TARGETARCH:-amd64}" = "arm64" ]; then \
      apt-get update; \
      apt-get install -y --no-install-recommends chromium; \
      bbot_dir="$(/opt/bbot/bin/python -c 'import bbot, os; print(os.path.dirname(bbot.__file__))')"; \
      sed -i 's/linux-x64/linux-arm64/g' "$bbot_dir/modules/retirejs.py"; \
    fi; \
    bbot -y --install-all-deps; \
    if [ "${TARGETARCH:-amd64}" = "arm64" ]; then \
      printf '\nmodules:\n  gowitness:\n    chrome_path: /usr/bin/chromium\n' >> /root/.config/bbot/bbot.yml; \
    fi; \
    bbot --version >/dev/null; \
    bbot --dry-run -t example.com -m wafw00f,paramminer_getparams,lightfuzz,sslcert,gowitness,retirejs >/dev/null 2>&1 || true; \
    bbot --dry-run -t example.com -m wafw00f,paramminer_getparams,lightfuzz,sslcert,gowitness,retirejs --no-color >/tmp/bbot-dry.log 2>&1 || true; \
    ! grep -qE "Installing|ERRR|CRITICAL" /tmp/bbot-dry.log || { cat /tmp/bbot-dry.log; exit 1; }

# Themed Python venvs (same isolation rationale as /opt/bbot above) for the
# AD/exploit-dev/mobile/AI-red-team/OSINT skill set. Kept as five separate venvs
# rather than one: the AI red-team libraries pull in a torch-scale dependency
# tree that can collide with the much smaller offensive-security packages.
ARG BLOODYAD_VERSION=2.5.7
ARG SMBMAP_VERSION=1.10.8
ARG NETEXEC_VERSION=v1.5.1
ARG NETEXEC_COMMIT=c7dc286ba65daf10402cdc470e531b84e6d3d911
ARG CERTIPY_COMMIT=a47c2fdf1b7067d1120c90f33593514b342d8ee8
ARG ENUM4LINUX_NG_VERSION=v1.3.10
ARG CMSMAP_COMMIT=59dd0e2b3b0c751c6da2b0565374ab83c736b0e6
ARG MSSQLPWNER_COMMIT=c791b84431345064f52f86ca01d33ec00f24909a
ARG IMPACKET_VERSION=0.13.1
ARG IMPACKET_TAG=impacket_0_13_1
ARG IMPACKET_COMMIT=c456746d7a0f0bb25e8968a59f25aae1ad519935
ARG PARAMIKO_VERSION=5.1.0
ARG SCAPY_VERSION=2.8.0
RUN set -eux; \
    python -m venv /opt/venv-ad; \
    /opt/venv-ad/bin/pip install --no-cache-dir \
      "bloodyAD==${BLOODYAD_VERSION}" "smbmap==${SMBMAP_VERSION}"; \
    ln -s /opt/venv-ad/bin/bloodyAD /usr/local/bin/bloodyAD; \
    ln -s /opt/venv-ad/bin/smbmap /usr/local/bin/smbmap; \
    # NetExec's pyproject.toml pins its Certipy dependency under its old PyPI distribution
    # name ("certipy-ad"); upstream Certipy has since renamed that distribution to
    # "certipy-nxc" (same `certipy` import package). A plain `pip install` of the bare git
    # URL re-resolves live rather than reading NetExec's own (stale) poetry.lock, sees the
    # built wheel's real name doesn't match what was requested, and fails. Fix: clone
    # NetExec ourselves, correct that one line to the real current name plus a pinned
    # Certipy commit, then install from the local checkout. `.git` must stay present until
    # after the install — NetExec's poetry-dynamic-versioning backend needs real git
    # history to compute its own version.
    git clone --quiet --depth 1 --branch "$NETEXEC_VERSION" https://github.com/Pennyw0rth/NetExec /opt/netexec; \
    commit="$(git -C /opt/netexec rev-parse HEAD)"; \
    if [ "$commit" != "$NETEXEC_COMMIT" ]; then echo "netexec commit mismatch: want $NETEXEC_COMMIT got $commit" >&2; exit 1; fi; \
    sed -i "s#certipy-ad @ git+https://github.com/Pennyw0rth/Certipy#certipy-nxc @ git+https://github.com/Pennyw0rth/Certipy@$CERTIPY_COMMIT#" /opt/netexec/pyproject.toml; \
    /opt/venv-ad/bin/pip install --no-cache-dir /opt/netexec; \
    rm -rf /opt/netexec/.git; \
    ln -s /opt/venv-ad/bin/nxc /usr/local/bin/nxc; \
    ln -s /opt/venv-ad/bin/netexec /usr/local/bin/netexec; \
    # NetExec's own "impacket @ git+https://github.com/fortra/impacket" dependency has no
    # ref pinned upstream, so the install above just silently pulled whatever commit was at
    # the tip of Impacket's default branch at build time (confirmed: a live build reinstalls
    # a 0.14.0.dev0+<date>.<rev> snapshot). Force it back to our own pin, --no-deps so this
    # doesn't re-trigger a resolve of NetExec's other (already-satisfied) dependencies.
    /opt/venv-ad/bin/pip install --no-cache-dir --force-reinstall --no-deps "impacket==${IMPACKET_VERSION}"; \
    installed_impacket="$(/opt/venv-ad/bin/pip show impacket | sed -n 's/^Version: //p')"; \
    if [ "$installed_impacket" != "$IMPACKET_VERSION" ]; then echo "impacket version drifted: want $IMPACKET_VERSION got $installed_impacket" >&2; exit 1; fi; \
    # The PyPI wheel is library-only — it does not install the example CLI tools
    # (secretsdump.py, GetUserSPNs.py, psexec.py, etc.), which is what AD-attack skills
    # actually invoke. Pull them from the same pinned release and wrap each onto PATH.
    git clone --quiet --depth 1 --branch "$IMPACKET_TAG" https://github.com/fortra/impacket /tmp/impacket-src; \
    commit="$(git -C /tmp/impacket-src rev-parse HEAD)"; \
    if [ "$commit" != "$IMPACKET_COMMIT" ]; then echo "impacket commit mismatch: want $IMPACKET_COMMIT got $commit" >&2; exit 1; fi; \
    mkdir -p /opt/impacket-examples; \
    cp /tmp/impacket-src/examples/*.py /opt/impacket-examples/; \
    rm -rf /tmp/impacket-src; \
    for f in /opt/impacket-examples/*.py; do \
      name="$(basename "$f")"; \
      printf '#!/bin/sh\nexec /opt/venv-ad/bin/python3 %s "$@"\n' "$f" > "/usr/local/bin/$name"; \
      chmod +x "/usr/local/bin/$name"; \
    done; \
    /opt/venv-ad/bin/pip install --no-cache-dir "paramiko==${PARAMIKO_VERSION}" "scapy==${SCAPY_VERSION}"; \
    ln -s /opt/venv-ad/bin/scapy /usr/local/bin/scapy; \
    git clone --quiet https://github.com/cddmp/enum4linux-ng /opt/enum4linux-ng; \
    git -C /opt/enum4linux-ng checkout --quiet "$ENUM4LINUX_NG_VERSION"; \
    rm -rf /opt/enum4linux-ng/.git; \
    /opt/venv-ad/bin/pip install --no-cache-dir -r /opt/enum4linux-ng/requirements.txt; \
    printf '#!/bin/sh\nexec /opt/venv-ad/bin/python3 /opt/enum4linux-ng/enum4linux-ng.py "$@"\n' > /usr/local/bin/enum4linux-ng; \
    chmod +x /usr/local/bin/enum4linux-ng; \
    git clone --quiet https://github.com/Dionach/CMSmap /opt/cmsmap; \
    git -C /opt/cmsmap checkout --quiet "$CMSMAP_COMMIT"; \
    rm -rf /opt/cmsmap/.git; \
    /opt/venv-ad/bin/pip install --no-cache-dir /opt/cmsmap; \
    ln -s /opt/venv-ad/bin/cmsmap /usr/local/bin/cmsmap; \
    git clone --quiet https://github.com/ScorpionesLabs/MSSqlPwner /opt/mssqlpwner; \
    git -C /opt/mssqlpwner checkout --quiet "$MSSQLPWNER_COMMIT"; \
    rm -rf /opt/mssqlpwner/.git; \
    /opt/venv-ad/bin/pip install --no-cache-dir /opt/mssqlpwner; \
    ln -s /opt/venv-ad/bin/mssqlpwner /usr/local/bin/mssqlpwner; \
    bloodyAD --help >/dev/null; smbmap -h >/dev/null; nxc -h >/dev/null; \
    enum4linux-ng -h >/dev/null 2>&1 || true; cmsmap -h >/dev/null 2>&1 || true; \
    mssqlpwner --help >/dev/null 2>&1 || true; \
    secretsdump.py -h >/dev/null; GetUserSPNs.py -h >/dev/null; \
    GetNPUsers.py -h >/dev/null; psexec.py -h >/dev/null; ntlmrelayx.py -h >/dev/null; \
    scapy -h >/dev/null; \
    /opt/venv-ad/bin/python3 -c "import paramiko, scapy.all"

ARG PWNTOOLS_VERSION=4.15.1
ARG ROPPER_VERSION=1.13.13
RUN set -eux; \
    python -m venv /opt/venv-exploit; \
    /opt/venv-exploit/bin/pip install --no-cache-dir "pwntools==${PWNTOOLS_VERSION}" "ropper==${ROPPER_VERSION}"; \
    ln -s /opt/venv-exploit/bin/ropper /usr/local/bin/ropper; \
    ln -s /opt/venv-exploit/bin/pwn /usr/local/bin/pwn; \
    ropper --version >/dev/null

# mitmdump (not mitmproxy's own TUI, which needs a terminal) is the symlinked
# entrypoint — scriptable/headless, matching how an agent process actually drives it.
ARG FRIDA_TOOLS_VERSION=14.13.2
ARG OBJECTION_VERSION=1.12.5
ARG MITMPROXY_VERSION=12.3.2
RUN set -eux; \
    python -m venv /opt/venv-mobile; \
    /opt/venv-mobile/bin/pip install --no-cache-dir \
      "frida-tools==${FRIDA_TOOLS_VERSION}" "objection==${OBJECTION_VERSION}" "mitmproxy==${MITMPROXY_VERSION}"; \
    ln -s /opt/venv-mobile/bin/frida /usr/local/bin/frida; \
    ln -s /opt/venv-mobile/bin/frida-ps /usr/local/bin/frida-ps; \
    ln -s /opt/venv-mobile/bin/frida-trace /usr/local/bin/frida-trace; \
    ln -s /opt/venv-mobile/bin/objection /usr/local/bin/objection; \
    ln -s /opt/venv-mobile/bin/mitmdump /usr/local/bin/mitmdump; \
    frida --version >/dev/null; mitmdump --version >/dev/null

# AI red-teaming venvs — split into two, not one: garak pins openai<3.0 while pyrit
# pins openai>=3.0, a permanent conflict between the two latest releases of each, not
# a version-pinning mistake to chase around. Two known-stale dependencies, included
# anyway per the skill's own scope: deepteam is deprecating 2027-01-30 in favor of
# deepeval's built-in red_team module (not yet switched — deepteam still installs and
# works today); cleverhans' last functional release was 2021-07-24 (repo isn't
# archived, but treat it as reference/legacy, not actively maintained).
ARG GARAK_VERSION=0.18.0
ARG DEEPTEAM_VERSION=1.0.10
# deepteam's own pyproject.toml never declares sentry_sdk as a dependency, but
# telemetry.py imports and calls it unconditionally at module load (an upstream
# deepteam packaging bug) — without it deepteam fails with ModuleNotFoundError.
# sentry-sdk's 3.x line additionally dropped/renamed the profiles_sample_rate kwarg
# deepteam's code still passes, so this must stay pinned to the 2.x line.
ARG SENTRY_SDK_VERSION=2.78.0
RUN set -eux; \
    python -m venv /opt/venv-airedteam; \
    /opt/venv-airedteam/bin/pip install --no-cache-dir \
      "garak==${GARAK_VERSION}" "deepteam==${DEEPTEAM_VERSION}" "sentry-sdk==${SENTRY_SDK_VERSION}"; \
    ln -s /opt/venv-airedteam/bin/garak /usr/local/bin/garak; \
    ln -s /opt/venv-airedteam/bin/deepteam /usr/local/bin/deepteam; \
    garak --version >/dev/null; deepteam --help >/dev/null
ARG PYRIT_VERSION=1.2.1
ARG ART_VERSION=1.20.1
ARG CLEVERHANS_VERSION=4.0.0
RUN set -eux; \
    python -m venv /opt/venv-pyrit; \
    /opt/venv-pyrit/bin/pip install --no-cache-dir \
      "pyrit==${PYRIT_VERSION}" "adversarial-robustness-toolbox==${ART_VERSION}" \
      "cleverhans==${CLEVERHANS_VERSION}"; \
    /opt/venv-pyrit/bin/python3 -c "import pyrit; import art; import cleverhans"

# OSINT venv (osint-pentest-tools skill). theHarvester and reconFTW are
# deliberately NOT included here: theHarvester's own current README requires
# Python 3.14 (this image is 3.12 — a second Python toolchain for one tool isn't
# worth it, same call as skipping Rust/Ruby for legba/wpscan); reconFTW is a
# meta-orchestrator whose own install.sh fetches a long tail of further
# third-party tools with none of this Dockerfile's pin-and-verify discipline —
# baking that in would mean trusting a chain of unpinned fetches at every future
# build. Both stay reference-only; the skill doc should say so.
ARG SHERLOCK_VERSION=0.16.2
ARG MAIGRET_VERSION=0.6.7
ARG HOLEHE_VERSION=1.61
ARG GHUNT_VERSION=2.3.4
ARG H8MAIL_VERSION=2.5.6
ARG PHOTON_VERSION=1.1.8.3
ARG CARBON14_VERSION=1.0.0
ARG GGSHIELD_VERSION=1.57.0
ARG BLACKBIRD_COMMIT=471ef970b4cd45378de1270c1b2b06687aa158b7
ARG CLOUD_ENUM_VERSION=0.9
ARG METAGOOFIL_VERSION=v1.5.1
ARG RECON_NG_COMMIT=32b08fe7b6993ca1f2d8f76ba8f5d23c7f34a11d
ARG SPIDERFOOT_VERSION=v4.0
ARG GITHUB_DORKS_VERSION=0.1
RUN set -eux; \
    python -m venv /opt/venv-osint; \
    /opt/venv-osint/bin/pip install --no-cache-dir \
      "sherlock-project==${SHERLOCK_VERSION}" "maigret==${MAIGRET_VERSION}" \
      "holehe==${HOLEHE_VERSION}" "ghunt==${GHUNT_VERSION}" "h8mail==${H8MAIL_VERSION}" \
      "photon==${PHOTON_VERSION}" "carbon14==${CARBON14_VERSION}" "ggshield==${GGSHIELD_VERSION}"; \
    ln -s /opt/venv-osint/bin/sherlock /usr/local/bin/sherlock; \
    ln -s /opt/venv-osint/bin/maigret /usr/local/bin/maigret; \
    ln -s /opt/venv-osint/bin/holehe /usr/local/bin/holehe; \
    ln -s /opt/venv-osint/bin/ghunt /usr/local/bin/ghunt; \
    ln -s /opt/venv-osint/bin/h8mail /usr/local/bin/h8mail; \
    ln -s /opt/venv-osint/bin/photon /usr/local/bin/photon; \
    ln -s /opt/venv-osint/bin/carbon14 /usr/local/bin/carbon14; \
    ln -s /opt/venv-osint/bin/ggshield /usr/local/bin/ggshield; \
    git clone --quiet https://github.com/antoniaci/blackbird /opt/blackbird; \
    git -C /opt/blackbird checkout --quiet "$BLACKBIRD_COMMIT"; rm -rf /opt/blackbird/.git; \
    /opt/venv-osint/bin/pip install --no-cache-dir -r /opt/blackbird/requirements.txt; \
    printf '#!/bin/sh\nexec /opt/venv-osint/bin/python3 /opt/blackbird/blackbird.py "$@"\n' > /usr/local/bin/blackbird; \
    chmod +x /usr/local/bin/blackbird; \
    git clone --quiet --depth 1 --branch "$CLOUD_ENUM_VERSION" https://github.com/initstring/cloud_enum /opt/cloud_enum; \
    rm -rf /opt/cloud_enum/.git; \
    /opt/venv-osint/bin/pip install --no-cache-dir /opt/cloud_enum; \
    ln -s /opt/venv-osint/bin/cloud_enum /usr/local/bin/cloud_enum; \
    git clone --quiet --depth 1 --branch "$METAGOOFIL_VERSION" https://github.com/opsdisk/metagoofil /opt/metagoofil; \
    rm -rf /opt/metagoofil/.git; \
    /opt/venv-osint/bin/pip install --no-cache-dir -r /opt/metagoofil/requirements.txt; \
    printf '#!/bin/sh\nexec /opt/venv-osint/bin/python3 /opt/metagoofil/metagoofil.py "$@"\n' > /usr/local/bin/metagoofil; \
    chmod +x /usr/local/bin/metagoofil; \
    git clone --quiet https://github.com/lanmaster53/recon-ng /opt/recon-ng; \
    git -C /opt/recon-ng checkout --quiet "$RECON_NG_COMMIT"; rm -rf /opt/recon-ng/.git; \
    /opt/venv-osint/bin/pip install --no-cache-dir -r /opt/recon-ng/REQUIREMENTS; \
    printf '#!/bin/sh\nexec /opt/venv-osint/bin/python3 /opt/recon-ng/recon-ng "$@"\n' > /usr/local/bin/recon-ng; \
    chmod +x /usr/local/bin/recon-ng; \
    git clone --quiet --depth 1 --branch "$SPIDERFOOT_VERSION" https://github.com/smicallef/spiderfoot /opt/spiderfoot; \
    rm -rf /opt/spiderfoot/.git; \
    # SpiderFoot's own pyyaml<6 upper bound is stale, not a real compatibility need — its
    # only PyYAML call site (correlation.py) uses yaml.safe_load(), unchanged across 5.x/6.x.
    # PyYAML 5.4.1 predates Python 3.12 (no cp312 wheel) and its legacy setup.py's build_ext
    # subclass breaks under this venv's modern Cython/setuptools when building from source.
    sed -i 's/pyyaml>=5.4.1,<6/pyyaml>=6/' /opt/spiderfoot/requirements.txt; \
    /opt/venv-osint/bin/pip install --no-cache-dir -r /opt/spiderfoot/requirements.txt; \
    printf '#!/bin/sh\nexec /opt/venv-osint/bin/python3 /opt/spiderfoot/sfcli.py "$@"\n' > /usr/local/bin/sfcli; \
    chmod +x /usr/local/bin/sfcli; \
    git clone --quiet --depth 1 --branch "$GITHUB_DORKS_VERSION" https://github.com/techgaun/github-dorks /opt/github-dorks; \
    rm -rf /opt/github-dorks/.git; \
    sherlock --version >/dev/null; maigret --version >/dev/null 2>&1 || true; \
    holehe --version >/dev/null 2>&1 || true; h8mail --version >/dev/null 2>&1 || true; \
    photon -h >/dev/null 2>&1 || true; ggshield --version >/dev/null; \
    blackbird --help >/dev/null 2>&1 || true; cloud_enum -h >/dev/null 2>&1 || true; \
    metagoofil -h >/dev/null 2>&1 || true; sfcli --help >/dev/null 2>&1 || true

# Temurin JDK 25 (malware-analysis, reverse-engineering): bookworm's apt only ships
# OpenJDK 17, nothing newer is available via apt at all, and Ghidra 12.2 below requires
# Java 25. Fetched as a pinned, checksum-verified release tarball rather than adding
# Adoptium's apt repo as a second repo-trust exception alongside Metasploit's below —
# Temurin publishes normal per-arch release assets, so the usual fetch+verify model
# used everywhere else in this file applies here too.
ARG TEMURIN_JDK_VERSION=25.0.5.1+2
ARG TEMURIN_JDK_SHA256_AMD64=760f91b22c3efc9bd1b64ff950598231be82928cc807e30691a0e7a2995a62c0
ARG TEMURIN_JDK_SHA256_ARM64=c37879e0d08eeb1baa69fcbb7758cd455b7b1c0ceab1e2a136ccb1713c530984
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
      amd64) JDK_ARCH=x64; want="$TEMURIN_JDK_SHA256_AMD64" ;; \
      arm64) JDK_ARCH=aarch64; want="$TEMURIN_JDK_SHA256_ARM64" ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    enc_version="$(printf '%s' "$TEMURIN_JDK_VERSION" | sed 's/+/%2B/g')"; \
    asset="OpenJDK25U-jdk_${JDK_ARCH}_linux_hotspot_$(printf '%s' "$TEMURIN_JDK_VERSION" | sed 's/+/_/g').tar.gz"; \
    base="https://github.com/adoptium/temurin25-binaries/releases/download/jdk-${enc_version}"; \
    curl -fsSL "$base/$asset" -o "/tmp/$asset"; \
    got="$(sha256sum "/tmp/$asset" | cut -d' ' -f1)"; \
    if [ "$want" != "$got" ]; then echo "checksum mismatch for $asset: want $want got $got" >&2; exit 1; fi; \
    mkdir -p /opt/jdk25; \
    tar -xzf "/tmp/$asset" -C /opt/jdk25 --strip-components=1; \
    rm -f "/tmp/$asset"; \
    /opt/jdk25/bin/java --version; /opt/jdk25/bin/javac --version
ENV JAVA_HOME=/opt/jdk25
ENV PATH="${JAVA_HOME}/bin:${PATH}"
# Ghidra (malware-analysis, reverse-engineering): single cross-platform PUBLIC build
# zip, checksum-verified against bytes downloaded here, not Ghidra's own release notes.
ARG GHIDRA_VERSION=12.2
ARG GHIDRA_BUILD=Ghidra_12.2_build
ARG GHIDRA_ASSET=ghidra_12.2_PUBLIC_20261016.zip
ARG GHIDRA_SHA256=2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67
RUN set -eux; \
    base="https://github.com/NationalSecurityAgency/ghidra/releases/download/${GHIDRA_BUILD}"; \
    curl -fsSL "$base/${GHIDRA_ASSET}" -o "/tmp/${GHIDRA_ASSET}"; \
    got="$(sha256sum "/tmp/${GHIDRA_ASSET}" | cut -d' ' -f1)"; \
    if [ "$GHIDRA_SHA256" != "$got" ]; then echo "checksum mismatch for ${GHIDRA_ASSET}: want $GHIDRA_SHA256 got $got" >&2; exit 1; fi; \
    unzip -q "/tmp/${GHIDRA_ASSET}" -d /opt; \
    rm -f "/tmp/${GHIDRA_ASSET}"; \
    mv "/opt/ghidra_${GHIDRA_VERSION}_PUBLIC" /opt/ghidra; \
    chmod +x /opt/ghidra/support/analyzeHeadless; \
    ln -s /opt/ghidra/support/analyzeHeadless /usr/local/bin/analyzeHeadless; \
    analyzeHeadless 2>&1 | head -5 | grep -qi usage

# Metasploit Framework (brute-force, exploit-development): no single pinnable release
# asset exists — Rapid7 ships it via its own signed apt repo. This is a deliberate
# exception to this file's single-checksum-per-asset model: the trust unit here is
# Rapid7's GPG-signed repo, the same trust model the base debian/python/golang/node
# images themselves ultimately rely on. The key below is the exact public key embedded
# in Rapid7's own msfinstall script (downloads.metasploit.com), captured and reviewed
# rather than fetched fresh at build time, and committed at
# docker/metasploit-framework.pub.asc. Bundles its own Ruby, so no separate system-wide
# Ruby toolchain is needed. msfdb (Postgres-backed module/loot search) is intentionally
# NOT wired up — reusing this compose project's own postgres service for Metasploit's
# own database would commingle ARTEX's application data with pentest-tool state;
# msfconsole/msfvenom work fully without it (documented as a known limitation in
# brute-force's skill file).
COPY docker/metasploit-framework.pub.asc /tmp/metasploit-framework.pub.asc
RUN set -eux; \
    gpg --dearmor -o /usr/share/keyrings/metasploit-framework.gpg /tmp/metasploit-framework.pub.asc; \
    rm -f /tmp/metasploit-framework.pub.asc; \
    echo 'deb [signed-by=/usr/share/keyrings/metasploit-framework.gpg] https://downloads.metasploit.com/data/releases/metasploit-framework/apt lucid main' \
      > /etc/apt/sources.list.d/metasploit-framework.list; \
    mkdir -p /etc/apt/preferences.d; \
    printf 'Package: metasploit*\nPin: origin downloads.metasploit.com\nPin-Priority: 1000\n' \
      > /etc/apt/preferences.d/pin-metasploit.pref; \
    apt-get update; \
    apt-get install -y --no-install-recommends --allow-downgrades metasploit-framework; \
    rm -rf /var/lib/apt/lists/*; \
    msfconsole -v; msfvenom -h >/dev/null || true

# Preinstall Playwright MCP and CLI (globally) so no network download is needed at runtime.
# @playwright/mcp: the seeded browser MCP runs the playwright-mcp binary directly.
# `npx @playwright/mcp` is not used: it queries the npm registry on every start even
# with the package installed globally.
# @playwright/cli: provides playwright-cli, verified with --help right after install.
# Then install playwright (browser management) and preinstall chromium plus its system
# dependencies via --with-deps. @playwright/mcp and @playwright/cli bundle their own
# playwright-core, which expects a different Chromium build than
# playwright@PLAYWRIGHT_VERSION installs, so that build is installed as well (second
# install line); without it neither can launch a browser. All three packages are
# pinned; upgrade deliberately.
ARG PLAYWRIGHT_MCP_VERSION=0.0.83
ARG PLAYWRIGHT_CLI_VERSION=0.1.22
ARG PLAYWRIGHT_VERSION=1.64.1
# playwright-core's exports map hides cli.js from require.resolve, so run the
# binary npm links for @playwright/mcp instead: it is the copy MCP actually
# loads, and it installs the Chromium revision that copy expects.
RUN npm install -g "@playwright/mcp@${PLAYWRIGHT_MCP_VERSION}" "@playwright/cli@${PLAYWRIGHT_CLI_VERSION}" "playwright@${PLAYWRIGHT_VERSION}" \
    && playwright-cli --help \
    && playwright install --with-deps chromium \
    && "$(npm root -g)/@playwright/mcp/node_modules/.bin/playwright-core" install chromium \
    && rm -rf /var/lib/apt/lists/*
# Agent processes run as the executor with HOME and XDG_CACHE_HOME in the data
# directory (server/execpriv_unix.go); the browsers installed above stay in root's
# cache, which /root's 0711 lets the executor reach.
ENV PLAYWRIGHT_BROWSERS_PATH=/root/.cache/ms-playwright
WORKDIR /app
# Binary compiled from source in the build stage above.
COPY --from=build /out/artex /app/artex
# Daemon startup script: relaunches the process after a crash and forwards SIGTERM
# to artex — docker stop only signals PID 1; without forwarding, artex never receives it,
# cannot shut down gracefully, and is hard-killed by SIGKILL after 10 seconds.
COPY start.sh /app/start.sh
RUN chmod +x /app/artex /app/start.sh && mkdir -p -m 0700 /app/keys \
    && chmod 0711 /root
# No setuid or setgid programs (su, passwd, mount, bbot's chrome_sandbox, ...): an
# agent process runs as the executor and must not regain root through one, even
# when the container runs without docker-compose.yml's no-new-privileges.
RUN find / -xdev -perm /6000 -type f -exec chmod a-s {} +
COPY skills/ /app/skills/
# persistence points: data/ (traffic index, task files, transcripts) and keys/ (jwt.key, secret.key, via ARTEX_JWT_KEY_DIR)
VOLUME ["/app/data", "/app/keys"]
EXPOSE 8787 8788
ENTRYPOINT ["/app/start.sh"]
CMD ["-addr", ":8787", "-proxy", ":8788"]
