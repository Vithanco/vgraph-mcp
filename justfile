# vgraph-mcp task runner. It builds on its own: the Swift servers pin VGraph by
# URL and the npm host depends on @vithanco/vgraph, at one engine release
# (test/engine.test.mjs).
#
#   build    → both Swift servers, {{config}} config
#   test     → build + lint + swift test + npm tests + shell tests + generated files
#   release  → the next version on main, pushed for CI to check
#   publish  → once CI has passed: tag, npm, MCP Registry, Cloud Run
#   Both refuse without VITHANCO_MAINTAINER=1.

set positional-arguments

config        := "debug"
# Cloud Run image / region / service (used by the cloud recipes).
cloud_image   := env_var_or_default("VGRAPH_CLOUD_IMAGE", "europe-west1-docker.pkg.dev/vgraph-mcp/cloud-run-source-deploy/vgraph-mcp-http")
cloud_region  := env_var_or_default("VGRAPH_CLOUD_REGION", "europe-west1")
cloud_service := env_var_or_default("VGRAPH_CLOUD_SERVICE", "vgraph-mcp")

default:
    @just --list

# Build both MCP servers (stdio and HTTP) in {{config}} config.
[group('build')]
build:
    swift build -c {{config}}

# Regenerate every tracked file the build generates (today tools.json). CI fails while one is stale.
[group('build')]
regen: build
    ./scripts/check-generated.sh --write

# build + lint + swift test + npm tests + shell tests + generated files are current.
[group('test')]
test: build lint
    swift test --skip 'DockerIntegrationTests/test(DockerBuildSucceeds|NonRootUserExecution)'
    [ -d node_modules ] || npm ci --no-audit --no-fund
    npm test
    ./scripts/publish.test.sh
    ./scripts/check-generated.test.sh
    ./scripts/mcp-registry.test.sh
    ./scripts/cloud-image.test.sh
    ./scripts/justfile-hygiene.test.sh
    ./scripts/swift-version.test.sh
    ./scripts/check-generated.sh

# Fail on any formatting deviation (VGraph's .swift-format rules).
[group('test')]
lint:
    swift format lint -r --strict --configuration .swift-format Sources Tests

# Format all Swift sources in place — what to run when `just lint` goes red.
[group('test')]
format:
    swift-format -r -i --configuration .swift-format Sources Tests

# Run the stdio server.
[group('run')]
run:
    VGRAPH_LOG_LEVEL=debug swift run vgraph-mcp

# Run the npm host (stdio; Ctrl-C to stop).
[group('run')]
node-run:
    [ -d node_modules ] || npm ci --no-audit --no-fund; node src/server.mjs

# Build the LOCAL release stdio binary for Claude Desktop (distinct from the cloud image).
[group('run')]
local-server:
    #!/usr/bin/env bash
    set -euo pipefail
    just format
    swift test --filter VGraphMCPTests
    swift build --product vgraph-mcp -c release
    echo ""
    echo "✓ Binary: .build/release/vgraph-mcp"
    ls -lh .build/release/vgraph-mcp | awk '{print "  " $5 " - " $9}'
    echo "  Quit & relaunch Claude Desktop to reload the server."

# ═══════════════════════════════════════════════════════════════════════════
# Publish (outward-facing — the only irreversible recipes)
# ═══════════════════════════════════════════════════════════════════════════

# Put the next version on main and push it, so CI checks the release commit. BUMP: patch|minor|major or X.Y.Z.
[group('publish')]
release bump='patch': _require-maintainer _require-main
    #!/usr/bin/env bash
    set -euo pipefail
    npm version --no-git-tag-version "{{bump}}" >/dev/null
    V=$(node -p "require('./package.json').version")
    # The registry reads the version twice from server.json.
    node -e '
        const fs = require("fs"), v = process.argv[1], s = JSON.parse(fs.readFileSync("server.json", "utf8"));
        s.version = v; s.packages[0].version = v;
        fs.writeFileSync("server.json", JSON.stringify(s, null, 2) + "\n");' "$V"
    git commit -q -m "chore: release $V" package.json package-lock.json server.json
    git push -q origin main
    echo "✓ main carries $V. Next, once CI has passed on it:  just publish"

# Tag the release on main, publish npm and the MCP Registry, then Cloud Run. Each step skips once done, so a rerun finishes a half-done publish.
[group('publish')]
publish: _require-maintainer _require-main test
    ./scripts/publish.sh
    just publish-cloud-run

# Build the linux/amd64 image on Cloud Build + push it, unless one was built from these sources already.
[group('publish')]
build-cloud-image: _require-maintainer _require-gcloud _image-context
    CLOUD_IMAGE="{{cloud_image}}" ./scripts/cloud-image.sh build .build/image-context

# Fallback: build the image locally with Docker instead of on Cloud Build.
[group('publish')]
build-cloud-image-local: _image-context
    #!/usr/bin/env bash
    set -euo pipefail
    # Needs an amd64-capable builder. On Apple Silicon that means Rosetta — under
    # QEMU user-mode emulation the Swift compiler crashes partway through:
    #   softwareupdate --install-rosetta --agree-to-license
    #   colima stop && colima start --vm-type=vz --vz-rosetta --cpu 6 --memory 12
    # Checked up front: without it the failure is a bare 'docker: command not
    # found' from inside the recipe, which says nothing about what to install.
    if ! command -v docker >/dev/null 2>&1; then
        echo "ERROR: docker is not installed, and this recipe builds a linux/amd64 image." >&2
        echo "" >&2
        echo "       Any Docker-compatible runtime will do, e.g." >&2
        echo "         brew install --cask docker        # Docker Desktop" >&2
        echo "         brew install colima docker        # lighter CLI-only alternative" >&2
        echo "" >&2
        echo "       Cloud Run is the only thing that needs this — the npm host and" >&2
        echo "       the local stdio binary build without it." >&2
        exit 1
    fi
    if ! docker info >/dev/null 2>&1; then
        echo "ERROR: docker is installed but the daemon is not running." >&2
        echo "       Start Docker Desktop (or 'colima start'), then re-run." >&2
        exit 1
    fi
    IMAGE="{{cloud_image}}:$(./scripts/cloud-image.sh tag .build/image-context)"
    echo "=== Building $IMAGE for linux/amd64 ==="
    docker build --platform linux/amd64 -t "$IMAGE" .build/image-context
    echo "$IMAGE" > .build/cloud-image
    SIZE=$(docker image inspect "$IMAGE" --format='{{ "{{" }}.Size{{ "}}" }}')
    awk "BEGIN { printf \"  Image: $IMAGE\n  Size:  %.0f MB\n\", $SIZE/1024/1024 }"

# Stage the image's build context: this package's tracked sources. The image
# fetches the VGraph release Package.resolved pins.
_image-context:
    #!/usr/bin/env bash
    set -euo pipefail
    CTX=.build/image-context
    rm -rf "$CTX"
    mkdir -p "$CTX"
    git ls-files -z Package.swift Package.resolved Sources Tests Dockerfile \
        | tar --null -cf - -T - | tar -xf - -C "$CTX"

# Build + push the image + roll out a new Cloud Run revision + health check.
[group('publish')]
publish-cloud-run: _require-maintainer _require-main _require-gcloud build-cloud-image
    #!/usr/bin/env bash
    set -euo pipefail
    # build-cloud-image recorded the image it built or found. Built locally instead?
    # Run build-cloud-image-local and `docker push` the image it names first.
    IMAGE=$(cat .build/cloud-image)
    echo "=== Deploying $IMAGE to Cloud Run ==="
    # The service is open to anyone (VGraph's SECURITY.md), so these bound what it can cost.
    # They used to be set by hand with `gcloud run services update`; a fresh deploy
    # would have lost them.
    limits=(
        # --max-instances: one instance caps the bill. The exposure left is
        # availability, which the per-request limits in MCPLimits are for.
        --max-instances=1
        # --concurrency: each render holds a Graphviz layout and, for the PNG, an
        # rsvg-convert process and its bitmap in the instance's 1 GiB. Four in flight
        # peaked at about 440 MB; docs/mcp-hardening.md has the measurements.
        --concurrency=4
        # --timeout: longer than the 120 s request deadline in MCPLimits, so the
        # client gets our 504 and not Cloud Run's.
        --timeout=150
        # --cpu-throttling: CPU only while a request is in flight. Layout is the
        # only work, and idle time then costs nothing.
        --cpu-throttling
    )
    gcloud run deploy "{{cloud_service}}" --image "$IMAGE" --port 8080 --region "{{cloud_region}}" --memory 1Gi "${limits[@]}"
    echo ""
    echo "=== Verifying health check ==="
    curl -s https://mcp.vithanco.com/health
    echo ""
    echo "✓ Cloud Run deploy complete."

# Checked before build-cloud-image runs, so a missing gcloud costs a second
# rather than surfacing after a multi-minute image build.
_require-gcloud:
    #!/usr/bin/env bash
    if ! command -v gcloud >/dev/null 2>&1; then
        echo "ERROR: gcloud is not installed, and both remaining steps need it —" >&2
        echo "       'docker push' to Artifact Registry needs its credential helper," >&2
        echo "       and the deploy is 'gcloud run deploy'." >&2
        echo "" >&2
        echo "         brew install --cask google-cloud-sdk" >&2
        echo "         gcloud auth login && gcloud auth configure-docker" >&2
        exit 1
    fi

# Releasing tags and pushes whatever is checked out here, so it must be a clean main at origin/main.
_require-main:
    #!/usr/bin/env bash
    set -euo pipefail
    git fetch -q origin
    if [ "$(git branch --show-current)" != main ] || [ -n "$(git status --porcelain)" ] \
        || [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
        echo "Error: release from a clean main at origin/main — 'git switch main && git pull' first." >&2
        exit 1
    fi

_require-maintainer:
    #!/usr/bin/env bash
    if [ "${VITHANCO_MAINTAINER:-}" != "1" ]; then
        echo "This recipe publishes under the Vithanco accounts and is for the maintainer." >&2
        echo "If that is you: export VITHANCO_MAINTAINER=1 in the shell that publishes." >&2
        exit 1
    fi

# Check the tools the publish recipes need. Building needs only VGraph's toolchain.
doctor:
    #!/usr/bin/env bash
    want() { command -v "$1" >/dev/null 2>&1 && echo "  ✅ $1" || echo "  ·  $1 — $2"; }
    echo "Publishing:"
    want npm           "brew install node"
    want gcloud        "the Cloud Run deploy (brew install --cask google-cloud-sdk)"
    want mcp-publisher "the MCP Registry (brew install mcp-publisher)"
    want docker        "only for build-cloud-image-local (brew install colima docker)"
