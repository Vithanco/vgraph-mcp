#!/usr/bin/env bash
# Publishing is three outward steps (tag, npm, the MCP Registry), any of which
# can fail half-way, so a re-run has to pick up where the last one stopped. An
# npm version cannot be taken twice, so what can be checked first is checked first.
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(mktemp -d) || exit 1
trap 'rm -rf "$ROOT"' EXIT
FAILED=0
fail() { echo "FAIL: $*" >&2; FAILED=1; }

mkdir "$ROOT/bin"
cat > "$ROOT/bin/npm" <<'STUB'
#!/usr/bin/env bash
echo "npm $*" >> "$CALLS"
[ "$1" = view ] && [ -n "${NPM_HAS:-}" ] && echo "$NPM_HAS"
exit 0
STUB
chmod +x "$ROOT/bin/npm"
export PATH="$ROOT/bin:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

given_release_commit() { # a fresh clone whose origin holds the release commit at 1.1.0
    WORK=$(mktemp -d "$ROOT/work.XXXXXX") || exit 1
    export CALLS="$WORK/calls"
    : > "$CALLS"
    unset NPM_HAS
    git init -q --bare -b main "$WORK/origin.git"
    git init -q -b main "$WORK/clone"
    git -C "$WORK/clone" remote add origin "$WORK/origin.git"
    mkdir "$WORK/clone/scripts"
    cp "$REPO_ROOT/scripts/publish.sh" "$WORK/clone/scripts/"
    printf '#!/usr/bin/env bash\necho "registry $*" >> "$CALLS"\n' > "$WORK/clone/scripts/mcp-registry.sh"
    chmod +x "$WORK/clone/scripts/mcp-registry.sh"
    echo '{ "name": "@vithanco/vgraph-mcp", "version": "1.1.0", "mcpName": "com.vithanco/vgraph-mcp" }' > "$WORK/clone/package.json"
    echo '{ "name": "com.vithanco/vgraph-mcp", "version": "1.1.0", "packages": [ { "version": "1.1.0" } ] }' > "$WORK/clone/server.json"
    echo '[ { "name": "vgraph" } ]' > "$WORK/clone/tools.json"
    git -C "$WORK/clone" add -A
    git -C "$WORK/clone" commit -q -m "chore: release 1.1.0"
    git -C "$WORK/clone" push -q origin main
}
publish() { (cd "$WORK/clone" && ./scripts/publish.sh) >"$WORK/log" 2>&1; }
on_origin() { git -C "$WORK/clone" ls-remote --exit-code --tags origin refs/tags/1.1.0 >/dev/null 2>&1; }
called() { grep -q "$1" "$CALLS"; }

# Given nothing published yet, when published, then the tag reaches origin, npm
# publishes, and the registry is asked to list it.
given_release_commit
publish || fail "a first publish failed: $(cat "$WORK/log")"
on_origin || fail "the tag did not reach origin"
called "npm publish" || fail "npm did not publish: $(cat "$CALLS")"
called "^registry" || fail "the registry was not asked: $(cat "$CALLS")"

# Given server.json names another version, when published, then nothing is made:
# the registry would refuse it only after npm had taken the version.
given_release_commit
sed -i.bak 's/"version": "1.1.0", "packages"/"version": "1.0.9", "packages"/' "$WORK/clone/server.json"
git -C "$WORK/clone" commit -q -am "drift"
git -C "$WORK/clone" push -q origin main
publish && fail "published while server.json says 1.0.9"
on_origin && fail "tagged while server.json says 1.0.9"
called "npm publish" && fail "npm published while server.json says 1.0.9"

# Given origin cannot be reached, when published, then nothing is made.
given_release_commit
git -C "$WORK/clone" remote set-url origin "$WORK/nowhere.git"
publish && fail "published while origin was unreachable"
git -C "$WORK/clone" rev-parse -q --verify refs/tags/1.1.0 >/dev/null && fail "made a local tag while origin was unreachable"
called "npm publish" && fail "published to npm while origin was unreachable"

# Given a local tag on another commit, when published, then it is refused rather than pushed.
given_release_commit
git -C "$WORK/clone" tag -a 1.1.0 -m "1.1.0" HEAD
git -C "$WORK/clone" commit -q --allow-empty -m "later"
git -C "$WORK/clone" push -q origin main
publish && fail "pushed a tag that names another commit"
grep -q "another commit" "$WORK/log" || fail "refused without saying the tag names another commit: $(cat "$WORK/log")"

# Given npm already has the version, when re-run, then npm is skipped and the
# registry, which the last run may not have reached, is still asked.
given_release_commit
publish >/dev/null
: > "$CALLS"
export NPM_HAS=1.1.0
publish || fail "a re-run after npm failed: $(cat "$WORK/log")"
called "npm publish" && fail "published to npm twice"
called "^registry" || fail "the re-run did not reach the registry"

[ "$FAILED" -eq 0 ] && echo "✓ publish"
exit "$FAILED"
