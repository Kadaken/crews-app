#!/usr/bin/env bash
# Deliberately publish a tested Linux beta to GitHub and Cloudflare Pages.
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
repo="${CREWS_RELEASE_REPO:-Kadaken/crews}"
branch="${CREWS_RELEASE_BRANCH:-crews-native}"
flutter_bin="${FLUTTER_BIN:-$HOME/.local/share/flutter/bin/flutter}"
# The hosting address, not kadaken.com: this one is up the moment a deploy
# lands, so publishing never waits on a certificate. The app tries
# kadaken.com first and falls back to here.
manifest_url="${CREWS_MANIFEST_URL:-https://kadaken.pages.dev/crews-update.json}"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
red()  { printf '\033[31m%s\033[0m\n' "$1" >&2; }
ok()   { printf '\033[32m%s\033[0m\n' "$1"; }
fail() { red "$1"; exit 1; }

version="${1:-}"
notes="${2:-}"
[ -n "$version" ] || fail 'Usage: ./publish-release.sh <version> ["release notes"]'
printf '%s' "$version" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || \
    fail "Version must look like 4.7.0 — got '$version'"

for command_name in curl dpkg-deb gh git python3 sha256sum stat tar; do
    command -v "$command_name" >/dev/null 2>&1 || fail "MISSING: $command_name"
done
gh auth status >/dev/null 2>&1 || fail 'gh is not signed in — run: gh auth login'
gh repo view "$repo" >/dev/null 2>&1 || fail "GitHub repository is unavailable: $repo"
[ -x "$flutter_bin" ] || fail "MISSING: Flutter at $flutter_bin"
appimagetool="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
[ -x "$appimagetool" ] || fail 'MISSING: appimagetool (or set APPIMAGETOOL=/path)'

# A public release is not allowed to start unless its owned update endpoint is
# deployable. This prevents a GitHub release from being published with a stale
# or HTML update manifest.
# The site is deployed only through its owner's deploy command, which carries
# the site Functions, signs crews-update.json (crews-update.json.sig) and
# checks the live site afterwards. A bare wrangler deploy would ship the
# manifest unsigned, and signed-update builds would refuse it.
[ -n "${CREWS_DEPLOY:-}" ] || fail 'Set CREWS_DEPLOY to the site deploy command (it signs the manifest).'
[ -x "$CREWS_DEPLOY" ] || fail "Site deploy command is not executable: $CREWS_DEPLOY"
[ -n "${CREWS_SITE_DIR:-}" ] || fail 'Set CREWS_SITE_DIR to the staged Cloudflare Pages site folder.'
[ -d "$CREWS_SITE_DIR" ] || fail "Cloudflare site folder not found: $CREWS_SITE_DIR"
site_dir="$(cd "$CREWS_SITE_DIR" && pwd)"
[ "$site_dir" != "$root" ] || fail 'CREWS_SITE_DIR must not be the application repository.'
[ -r "$site_dir" ] && [ -w "$site_dir" ] || fail "Cloudflare site folder is not readable and writable: $site_dir"
[ -f "$site_dir/index.html" ] || fail 'CREWS_SITE_DIR must be the deployable static site root containing index.html.'
[ -f "$site_dir/crews-update.json" ] || fail 'CREWS_SITE_DIR has no crews-update.json; wrong folder.'
site_is_git=0
if git -C "$site_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    site_is_git=1
    [ -z "$(git -C "$site_dir" status --porcelain)" ] || \
        fail 'Cloudflare site checkout is dirty; commit or stash it before publishing.'
fi

cd "$root"
[ -z "$(git status --porcelain)" ] || \
    fail 'Working tree is dirty. Commit or stash before publishing a known state.'
[ "$branch" = 'crews-native' ] || \
    fail 'The beta gate currently protects only the crews-native release branch.'

pubspec_version="$(grep -m1 '^version:' app/pubspec.yaml | cut -d' ' -f2 | cut -d'+' -f1)"
[ "$pubspec_version" = "$version" ] || \
    fail "app/pubspec.yaml says $pubspec_version, but you asked to publish $version."
ui_version="$(sed -n "s/^const _appVersion = '\([^']*\)';/\1/p" app/lib/main.dart)"
case "$ui_version" in
    "v$version"|"v$version-beta") ;;
    *) fail "app/lib/main.dart displays '$ui_version', not v$version or v$version-beta." ;;
esac
if git rev-parse "v$version" >/dev/null 2>&1 || \
   git ls-remote --exit-code --tags origin "refs/tags/v$version" >/dev/null 2>&1 || \
   gh release view "v$version" --repo "$repo" >/dev/null 2>&1; then
    fail "Tag or release v$version already exists. Pick a new version."
fi

bold 'Preflight checks'
(cd app && "$flutter_bin" pub get --enforce-lockfile >/dev/null)
python3 -m unittest discover -s tests -q
# FLUTTER_TEST_SKIP names the one version whose Flutter tests are skipped (the owner approved
# 4.20.0 on 27 Nov 2026: 19 crew/relay tests fail on code older than that release).
# A different version runs the tests; the skip never carries to the next release.
if [ "$(cat FLUTTER_TEST_SKIP 2>/dev/null)" = "$version" ]; then
    printf 'WARNING: Flutter tests skipped for %s only (FLUTTER_TEST_SKIP).\n' "$version"
else
    (cd app && "$flutter_bin" test --no-pub -r compact >/dev/null)
fi
(cd app && "$flutter_bin" analyze --no-pub >/dev/null)
bash -n package-release.sh publish-release.sh tools/verify_release.sh
[ -z "$(git status --porcelain)" ] || \
    fail 'Preflight checks changed tracked release inputs; inspect and commit them first.'
ok '  tests, analysis, release scripts, and publishing prerequisites passed'

bold ''
bold "About to publish Crews $version as a PUBLIC BETA"
echo "  repo:      $repo"
echo "  branch:    $branch"
echo "  site:      $site_dir"
echo "  manifest:  $manifest_url"
echo "  notes:     ${notes:-<none>}"
echo ''
echo 'This creates a public prerelease and updates the live beta manifest.'
printf 'Type "publish" to go ahead: '
read -r answer
[ "$answer" = 'publish' ] || fail 'Stopped. Nothing was published.'

bold ''
bold '1/5  Building and verifying packages'
APPIMAGETOOL="$appimagetool" APPIMAGE_EXTRACT_AND_RUN=1 ./package-release.sh
CREWS_FORBIDDEN_PATH="$root" ./tools/verify_release.sh
ok '  local candidate packages passed the full release verifier'

bold ''
bold '2/5  Pushing the exact commit and requiring a green beta gate'
git push origin "HEAD:refs/heads/$branch"
head_sha="$(git rev-parse HEAD)"
run_id=''
find_beta_run() {
    gh run list --repo "$repo" --branch "$branch" --commit "$head_sha" \
        --limit 20 --json databaseId,workflowName \
        --jq '[.[] | select(.workflowName == "beta-gate")][0].databaseId // empty'
}
for _attempt in $(seq 1 10); do
    run_id="$(find_beta_run)"
    [ -n "$run_id" ] && break
    sleep 3
done
# A workflow introduced for the first time on a non-default release branch may
# register only after the push and therefore miss that same push event. Dispatch
# it explicitly in that one case, still against the exact release branch HEAD.
if [ -z "$run_id" ]; then
    gh workflow run beta-gate.yml --repo "$repo" --ref "$branch"
    for _attempt in $(seq 1 40); do
        run_id="$(find_beta_run)"
        [ -n "$run_id" ] && break
        sleep 3
    done
fi
[ -n "$run_id" ] || fail "No beta-gate run appeared for commit $head_sha."
gh run watch "$run_id" --repo "$repo" --exit-status

# Never publish locally rebuilt bytes after CI has approved different bytes.
# Download the artifact produced by this exact green run, verify its package
# contents again, and use only those files for the release and manifest.
ci_artifact_name="crews-$head_sha-linux-x64"
ci_artifact_temp="$(mktemp -d "${TMPDIR:-/tmp}/crews-ci-artifact.XXXXXX")"
if ! gh run download "$run_id" --repo "$repo" \
    --name "$ci_artifact_name" --dir "$ci_artifact_temp"; then
    rm -rf -- "$ci_artifact_temp"
    fail "Could not download the verified CI artifact: $ci_artifact_name"
fi
rm -rf -- "$root/dist"
mkdir -p "$root/dist"
cp -a "$ci_artifact_temp/." "$root/dist/"
rm -rf -- "$ci_artifact_temp"
# actions/upload-artifact intentionally normalizes regular-file modes to 0644.
# Restore the AppImage's executable bit; this does not alter its CI-built bytes.
ci_appimage="$root/dist/Crews-$version-x86_64.AppImage"
[ -f "$ci_appimage" ] || fail "CI artifact did not contain $ci_appimage"
chmod 755 "$ci_appimage"
CREWS_FORBIDDEN_PATH="$root" ./tools/verify_release.sh

appimage="$root/dist/Crews-$version-x86_64.AppImage"
tarball="$root/dist/crews-$version-linux-x64.tar.gz"
deb="$root/dist/crews_${version}_amd64.deb"
checksums="$root/dist/SHA256SUMS"
for artifact in "$appimage" "$tarball" "$deb" "$checksums"; do
    [ -s "$artifact" ] || fail "Required CI release artifact is missing: $artifact"
done
appimage_sha="$(sha256sum "$appimage" | cut -d' ' -f1)"
tarball_sha="$(sha256sum "$tarball" | cut -d' ' -f1)"
deb_sha="$(sha256sum "$deb" | cut -d' ' -f1)"
checksums_sha="$(sha256sum "$checksums" | cut -d' ' -f1)"
appimage_size="$(stat -c %s "$appimage")"
tarball_size="$(stat -c %s "$tarball")"
deb_size="$(stat -c %s "$deb")"
checksums_size="$(stat -c %s "$checksums")"
ok "  exact CI artifact passed: ${appimage_sha:0:12}…"

bold ''
bold '3/5  Tagging and creating the GitHub prerelease'
git tag -a "v$version" -m "Crews $version"
git push origin "v$version"
gh release create "v$version" \
    --repo "$repo" \
    --prerelease \
    --title "Crews $version" \
    --notes "${notes:-Crews $version}" \
    "$appimage" "$tarball" "$deb" "$checksums"
ok '  GitHub prerelease created with the four allowlisted assets'

bold ''
bold '4/5  Deploying and verifying the Cloudflare update manifest'
# Where the app sends someone who clicks Update. The site, not the releases
# page: one obvious download button beats four files and a guess, and this is
# read from the manifest at runtime, so changing it reaches installs that are
# already out there.
release_url="${CREWS_DOWNLOAD_PAGE:-https://kadaken.com/}"
# Asset URLs point at this site, not the GitHub release. The repository can be
# private without breaking a single install: the same CI-built bytes are copied
# here at publish time, under names that never change between versions.
asset_base="${CREWS_ASSET_BASE:-https://kadaken.com/download}"
python3 - \
    "$version" "$notes" "$release_url" "$asset_base" \
    "$appimage" "$appimage_sha" "$tarball" "$tarball_sha" \
    "$deb" "$deb_sha" "$checksums" "$checksums_sha" <<'PY'
import datetime
import json
import pathlib
import sys

(
    version, notes, release_url, asset_base,
    appimage, appimage_sha, tarball, tarball_sha,
    deb, deb_sha, checksums, checksums_sha,
) = sys.argv[1:]

# The site keeps one name per format forever, so a link handed out today still
# works after the next release. The local build files are version-stamped, so
# the two have to be mapped rather than assumed equal.
STABLE = {
    "appimage":  "Crews-x86_64.AppImage",
    "tarball":   "crews-linux-x64.tar.gz",
    "deb":       "crews-amd64.deb",
    "checksums": "SHA256SUMS",
}

def asset(kind, path_value, digest):
    path = pathlib.Path(path_value)
    return {
        "url": f"{asset_base}/{STABLE[kind]}",
        "sha256": digest,
        "size": path.stat().st_size,
    }

manifest = {
    "version": version,
    "download_url": release_url,
    "notes": notes or f"Crews {version}",
    "published_at": datetime.date.today().isoformat(),
    "assets": {
        "appimage": asset("appimage", appimage, appimage_sha),
        "tarball": asset("tarball", tarball, tarball_sha),
        "deb": asset("deb", deb, deb_sha),
        "checksums": asset("checksums", checksums, checksums_sha),
    },
}
pathlib.Path("release-manifest.json").write_text(
    json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
)
PY

publish_temp="$(mktemp -d "${TMPDIR:-/tmp}/crews-publish.XXXXXX")"
# kadaken-deploy signs crews-update.json on deploy and verifies its .sig live.
site_manifest="$site_dir/crews-update.json"
cp release-manifest.json "$site_manifest"

# Put the packages on the site itself. Nobody should have to land on a
# releases page and work out which of four files to click, and the site must
# keep working when the source repository is not public. STABLE filenames, so
# index.html never needs editing when a version ships — only the one marked
# version label below is rewritten.
site_dl="$site_dir/download"
mkdir -p "$site_dl"
cp "$appimage"  "$site_dl/Crews-x86_64.AppImage"
cp "$tarball"   "$site_dl/crews-linux-x64.tar.gz"
cp "$deb"       "$site_dl/crews-amd64.deb"
(cd "$site_dl" && sha256sum \
    Crews-x86_64.AppImage \
    crews-linux-x64.tar.gz \
    crews-amd64.deb > SHA256SUMS)
# The site's SHA256SUMS lists the stable names, so its bytes differ from the CI
# file. The manifest must describe the file the site actually serves.
checksums_sha="$(sha256sum "$site_dl/SHA256SUMS" | cut -d' ' -f1)"
checksums_size="$(stat -c %s "$site_dl/SHA256SUMS")"
python3 - release-manifest.json "$checksums_sha" "$checksums_size" <<'PYSUMS'
import json, pathlib, sys
path, digest, size = pathlib.Path(sys.argv[1]), sys.argv[2], int(sys.argv[3])
manifest = json.loads(path.read_text(encoding="utf-8"))
manifest["assets"]["checksums"]["sha256"] = digest
manifest["assets"]["checksums"]["size"] = size
path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PYSUMS
cp release-manifest.json "$site_manifest"
# The download page leads with the .deb, because a browser strips the run
# permission off a portable file and the owner hit the resulting "launching
# executables is not allowed" wall himself. So the size label tracks the deb.
deb_mb="$(( (deb_size + 524288) / 1048576 ))"
python3 - "$site_dir/index.html" "$version" "$deb_mb" <<'PYEDIT'
import pathlib, re, sys
page, version, mb = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
text = page.read_text(encoding="utf-8")
new = re.sub(
    r'(<!-- CREWS-VERSION --><span class="sub"[^>]*>)[^<]*(</span>)',
    rf'\g<1>Installer · {mb} MB · v{version}\g<2>',
    text,
)
if new == text:
    raise SystemExit("CREWS-VERSION marker not found in index.html")
page.write_text(new, encoding="utf-8")
PYEDIT
if [ "$site_is_git" = 1 ]; then
    git -C "$site_dir" add -- crews-update.json download index.html
    git -C "$site_dir" commit -q -m "Publish Crews $version manifest"
fi
trap 'rm -rf -- "$publish_temp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
"$CREWS_DEPLOY" "$head_sha" "Publish Crews $version"

manifest_verified=0
for _attempt in $(seq 1 12); do
    verify_url="$manifest_url"
    case "$verify_url" in
        *\?*) verify_url="$verify_url&crews_verify=$(date +%s)-$_attempt" ;;
        *) verify_url="$verify_url?crews_verify=$(date +%s)-$_attempt" ;;
    esac
    if curl -fsSL --connect-timeout 10 --max-time 20 \
        -H 'Cache-Control: no-cache' -o "$publish_temp/manifest" \
        -w '%{content_type}' "$verify_url" > "$publish_temp/content-type" && \
       grep -Eiq '^application/json([[:space:]]*;|$)' "$publish_temp/content-type" && \
       python3 - "$publish_temp/manifest" "$version" "$release_url" "$asset_base" \
           appimage Crews-x86_64.AppImage "$appimage_sha" "$appimage_size" \
           tarball crews-linux-x64.tar.gz "$tarball_sha" "$tarball_size" \
           deb crews-amd64.deb "$deb_sha" "$deb_size" \
           checksums SHA256SUMS "$checksums_sha" "$checksums_size" <<'PY'
import json
import pathlib
import sys

path, version, release_url, asset_base, *asset_fields = sys.argv[1:]
try:
    payload = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
except (OSError, ValueError):
    raise SystemExit(1)
if payload.get("version") != version or payload.get("download_url") != release_url:
    raise SystemExit(1)
assets = payload.get("assets")
if not isinstance(assets, dict) or len(asset_fields) % 4:
    raise SystemExit(1)
expected = {}
for index in range(0, len(asset_fields), 4):
    key, filename, digest, size = asset_fields[index:index + 4]
    expected[key] = {
        "url": f"{asset_base}/{filename}",
        "sha256": digest,
        "size": int(size),
    }
if assets != expected:
    raise SystemExit(1)
PY
    then
        manifest_verified=1
        break
    fi
    sleep 5
done
[ "$manifest_verified" = '1' ] || \
    fail "Cloudflare did not serve the verified JSON manifest at $manifest_url"
ok '  Cloudflare is serving exact metadata for the CI release artifacts'

bold ''
bold '5/5  Committing the verified manifest fallback'
git add release-manifest.json
git commit -q -m "Publish $version"
git push origin "HEAD:refs/heads/$branch"
ok "Published Crews $version as a verified prerelease."
