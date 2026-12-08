#!/usr/bin/env bash
# What a fresh public clone must be able to rely on in the task runner: a recipe
# that publishes under the maintainer's accounts refuses to start without the
# maintainer's say-so, and one that releases first checks it is on a clean main.
set -uo pipefail

cd "$(dirname "$0")/.."
FAILED=0
fail() { echo "FAIL: $*" >&2; FAILED=1; }

out=$(just --dump --dump-format json | python3 -c '
import json, sys
recipes = json.load(sys.stdin)["recipes"]
def deps(name): return [d["recipe"] for d in recipes[name].get("dependencies", [])]
for name, r in recipes.items():
    in_publish = any(a.get("group") == "publish" for a in r.get("attributes", []) if isinstance(a, dict))
    # build-cloud-image-local builds locally and pushes nothing under anyone.
    if in_publish and name != "build-cloud-image-local" and "_require-maintainer" not in deps(name):
        print(name + " does not require the maintainer")
for name in ("release", "publish", "publish-cloud-run"):
    if deps(name)[:2] != ["_require-maintainer", "_require-main"]:
        print(name + " does not check it releases a clean main first: " + " ".join(deps(name)))
# What CI checked is what ships: the tests run again before anything is published.
if "test" not in deps("publish"): print("publish does not run the tests first")
# The image is built from this repository alone; the engine comes from the pin.
if ".." in json.dumps(recipes["_image-context"]["body"]): print("_image-context reaches outside this repository")
# Cloud Build runs only for sources no image was built from, and the deploy
# rolls out the image that was built or found.
if "scripts/cloud-image.sh build" not in json.dumps(recipes["build-cloud-image"]["body"]): print("build-cloud-image does not skip an image that exists")
if ".build/cloud-image" not in json.dumps(recipes["publish-cloud-run"]["body"]): print("publish-cloud-run does not deploy the image that was built")
')
[ -z "$out" ] || fail "$out"

env -u VITHANCO_MAINTAINER just _require-maintainer >/dev/null 2>&1 \
    && fail "_require-maintainer passed without VITHANCO_MAINTAINER"
VITHANCO_MAINTAINER=1 just _require-maintainer >/dev/null 2>&1 \
    || fail "_require-maintainer failed with VITHANCO_MAINTAINER=1"

[ "$FAILED" -eq 0 ] && echo "✓ justfile hygiene"
exit "$FAILED"
