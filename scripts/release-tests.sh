#!/usr/bin/env bash
# Tests of the release workflow, all local:
# - the guard scripts/release-ref.sh over the tag names the release must take
#   or refuse;
# - the workflows, read from the files: the release workflow starts only on
#   the agreed tag filter, CI's push starts only on branches, so no tag starts
#   it, upload waits for CI, source and both Mac jobs and is the only writer,
#   and dry runs share one concurrency group; the Cargo.lock release-please
#   rule covers all workspace packages;
# - the Mac credential step with each secret empty and with and without a
#   Developer ID Application identity, and the Mac build and
#   verification scripts with stub Apple tools: accepted tag and dry runs,
#   ad-hoc signing, Developer ID re-signing of nested code before the app,
#   another team's signature, rejected notarization, missing slices or
#   hardened runtime, and unexpected entitlements;
# - scripts/release-upload.sh against a stub gh that keeps its releases in a
#   temporary directory and records its calls;
# - scripts/release-source.sh on a mixed fixture git repository, with a stub
#   cargo for lock pruning, vendoring and isolated offline resolution;
# - scripts/release-appimage-assets.sh on a small fixture handoff, and the
#   upload job's own two steps, read from release.yml, run on that fixture
#   and a fixture source tarball against the stub gh.
# Needs Python 3.11+ with PyYAML, git and xz.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
failures=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

accepted=(v0.2.0 v0.1.1 v1.0.0 v10.20.300)
refused=(indexes-v3 v0.2.0-rc1 v1.2 xv0.2.0 '' v0.2.0x 'v0.2.0 ' 'v0.2.0
x' v.2.0 V0.2.0 refs/tags/v0.2.0)

for name in "${accepted[@]}"; do
    if "$root/scripts/release-ref.sh" "$name" 2>/dev/null; then
        pass "the guard accepts $(printf '%q' "$name")"
    else
        fail "the guard refuses $(printf '%q' "$name")"
    fi
done
for name in "${refused[@]}"; do
    if "$root/scripts/release-ref.sh" "$name" 2>/dev/null; then
        fail "the guard accepts $(printf '%q' "$name")"
    else
        pass "the guard refuses $(printf '%q' "$name")"
    fi
done

# Each line the Python check prints is PASS or FAIL with its case.
while IFS= read -r line; do
    case $line in
        PASS:*) pass "${line#PASS: }" ;;
        *) fail "${line#FAIL: }" ;;
    esac
done < <(python3 - "$root" <<'PY' || echo "FAIL: the workflow check stopped"
import json, pathlib, re, sys, tomllib
import yaml

root = pathlib.Path(sys.argv[1])
workflows = root / ".github/workflows"

def triggers(doc):
    # YAML 1.1 reads the key `on` as true.
    return doc.get("on", doc.get(True)) or {}

def check(ok, case):
    print(("PASS: " if ok else "FAIL: ") + case)

config = json.loads((root / "release-please-config.json").read_text())
package = config["packages"]["."]
check(package.get("draft", config.get("draft")) is True,
      "release-please creates drafts so assets can be uploaded before publication")
check(package.get("force-tag-creation", config.get("force-tag-creation")) is True,
      "release-please creates tags for drafts to trigger the release workflow")
members = tomllib.loads((root / "Cargo.toml").read_text())["workspace"]["members"]
workspace_names = {
    tomllib.loads((root / member / "Cargo.toml").read_text())["package"]["name"]
    for member in members
}
lock_paths = [file["jsonpath"] for file in package["extra-files"] if file["path"] == "Cargo.lock"]
lock_names = set(re.findall(r"@\.name\.value\s*==\s*'([^']+)'", " ".join(lock_paths)))
check(workspace_names == lock_names,
      "release-please's Cargo.lock rule covers the workspace packages "
      "(missing %r, extra %r)" % (sorted(workspace_names - lock_names), sorted(lock_names - workspace_names)))

doc = yaml.safe_load((workflows / "release.yml").read_text())
release = triggers(doc)
push = release.get("push") or {}
check(push == {"tags": ["v[0-9]+.[0-9]+.[0-9]+"]},
      "release.yml's push has only the tag filter v[0-9]+.[0-9]+.[0-9]+ (found %r)" % (push,))
check(set(release) == {"push", "workflow_dispatch"},
      "release.yml starts only on push and workflow_dispatch (found %r)" % (sorted(release),))

ci_doc = yaml.safe_load((workflows / "ci.yml").read_text())
ci = triggers(ci_doc)
ci_push = ci.get("push") or {}
check(bool(ci_push.get("branches")) and not ({"tags", "tags-ignore"} & set(ci_push)),
      "ci.yml's push has a branch filter and no tag filter (found %r)" % (ci_push,))
check("workflow_call" in ci, "ci.yml can be called by the release workflow")
macos_guard = ci_doc["jobs"].get("macos", {}).get("if")
check(macos_guard == "github.workflow != 'Release'",
      "ci.yml's macos job skips Release (found %r)" % (macos_guard,))

jobs = doc.get("jobs") or {}
upload = jobs.get("upload") or {}
needs = upload.get("needs") or []
needs = [needs] if isinstance(needs, str) else needs
check({"guard", "ci", "source", "mac-app", "mac-gatekeeper"} <= set(needs),
      "the upload job needs guard, ci, source, mac-app and mac-gatekeeper (found %r)" % (needs,))
for name in ("mac-app", "mac-gatekeeper"):
    permissions = jobs.get(name, {}).get("permissions")
    check(permissions == {"contents": "read"},
          "%s has only contents: read (found %r)" % (name, permissions))
check(jobs.get("mac-app", {}).get("needs") in ("guard", ["guard"]),
      "the mac-app job needs the guard")
check(jobs.get("mac-gatekeeper", {}).get("needs") in (["guard", "mac-app"], ["mac-app", "guard"]),
      "the mac-gatekeeper job needs the guard and mac-app")
mac_steps = {step.get("name"): (index, step)
             for index, step in enumerate(jobs.get("mac-app", {}).get("steps", []))}
credentials_index, credentials = mac_steps["Prepare Developer ID signing and notarization credentials"]
build_index, build = mac_steps["Build, sign and notarize the universal app"]
artifact_index, artifact = mac_steps["Retain the stapled Mac app"]
check(credentials_index == 0 and credentials_index < build_index < artifact_index
      and all("if" not in step and not step.get("continue-on-error")
              for step in (credentials, build, artifact)),
      "mac-app checks credentials first and retains artifacts only after a successful build")

unexpected_secrets = []
for path in sorted(workflows.iterdir()):
    if path.suffix not in {".yml", ".yaml"} or path.name == "release-please.yml":
        continue
    workflow = yaml.safe_load(path.read_text())
    if path.name == "release.yml":
        workflow["jobs"].pop("mac-app", None)
    if re.search(r"\bsecrets\s*\.", repr(workflow)):
        unexpected_secrets.append(path.name)
check(not unexpected_secrets,
      "secrets. references are confined to mac-app and release-please.yml "
      "(unexpected references in %r)" % (unexpected_secrets,))
source = jobs.get("source") or {}
check(source.get("needs") in ("guard", ["guard"]),
      "the source job needs the guard (found %r)" % (source.get("needs"),))
check(source.get("permissions") == {"contents": "read"},
      "the source job has contents: read and nothing else (found %r)" % (source.get("permissions"),))
check("if" not in source,
      "the source job has no if:, so a failed guard skips it")
check("if" not in upload,
      "the upload job has no if:, so a failed or skipped need skips it")
def writes(perms):
    if isinstance(perms, str):
        return perms == "write-all"
    return (perms or {}).get("contents") == "write"
writers = sorted(name for name, job in jobs.items() if writes(job.get("permissions")))
check(writers == ["upload"],
      "only the upload job has contents: write (found %r)" % (writers,))
check(not writes(doc.get("permissions")),
      "the workflow's default permissions do not write")
group = (doc.get("concurrency") or {}).get("group")
check(group == "release-${{ github.event_name == 'push' && github.ref || 'dry-run' }}",
      "a tag run's concurrency group is its ref, every dry run's is one group (found %r)" % (group,))
PY
)

# scripts/release-upload.sh with a stub gh. The stub keeps each release as
# a directory, $GH_STUB/releases/<name>, with a file `draft` (true or false)
# and its assets in `assets/`, and appends each call to $GH_STUB/calls. A file
# $GH_STUB/view-error or $GH_STUB/upload-error makes `release view` or
# `release upload` fail with its content.
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$GH_STUB/calls"
[[ ${1:-} == release ]] || { echo "stub gh: unexpected call: $*" >&2; exit 99; }
command=$2 name=$3
dir=$GH_STUB/releases/$name
shift 3
case $command in
    view)
        if [[ -f $GH_STUB/view-error ]]; then cat "$GH_STUB/view-error" >&2; exit 1; fi
        [[ -d $dir ]] || { echo "release not found" >&2; exit 1; }
        case "$*" in
            '--json isDraft --jq .isDraft') cat "$dir/draft" ;;
            "--json assets --jq .assets[].name") ls -1 "$dir/assets" ;;
            *) echo "stub gh: unexpected view: $*" >&2; exit 99 ;;
        esac ;;
    create)
        [[ ! -d $dir ]] || { echo "stub gh: $name exists" >&2; exit 1; }
        mkdir -p "$dir/assets"
        if [[ " $* " == *" --draft "* ]]; then echo true > "$dir/draft"; else echo false > "$dir/draft"; fi ;;
    edit)
        [[ -d $dir ]] || { echo "release not found" >&2; exit 1; }
        if [[ " $* " == *" --draft=false "* ]]; then
            if [[ -f $GH_STUB/publish-error ]]; then cat "$GH_STUB/publish-error" >&2; exit 1; fi
            echo false > "$dir/draft"
        fi ;;
    delete-asset)
        [[ -f $dir/assets/$1 ]] || { echo "asset not found" >&2; exit 1; }
        rm -- "$dir/assets/$1" ;;
    upload)
        if [[ -f $GH_STUB/upload-error ]]; then cat "$GH_STUB/upload-error" >&2; exit 1; fi
        [[ -d $dir ]] || { echo "release not found" >&2; exit 1; }
        [[ $(<"$dir/draft") == true ]] || { echo "HTTP 422: Cannot upload assets to an immutable release." >&2; exit 1; }
        if [[ -f $GH_STUB/fail-asset && $(basename -- "${@: -1}") == $(<"$GH_STUB/fail-asset") ]]; then
            echo "HTTP 502: Bad Gateway" >&2; exit 1
        fi
        clobber=false files=()
        for arg in "$@"; do
            if [[ $arg == --clobber ]]; then clobber=true; else files+=("$arg"); fi
        done
        for file in "${files[@]}"; do
            asset=$dir/assets/$(basename -- "$file")
            if [[ -e $asset && $clobber != true ]]; then echo "asset exists" >&2; exit 1; fi
            cp -- "$file" "$asset"
        done ;;
    *) echo "stub gh: unexpected call: release $command $*" >&2; exit 99 ;;
esac
STUB
chmod +x "$tmp/bin/gh"

mkdir "$tmp/new"
bundle=$tmp/new/Addict-0.2.0-x86_64.flatpak
checksum=$bundle.sha256
echo "new bundle" > "$bundle"
(cd "$tmp/new" && sha256sum -- "$(basename -- "$bundle")" > "$checksum")

# A fresh stub state; each argument NAME:DRAFT[:ASSET...] is a release.
stub() {
    export GH_STUB=$tmp/stub-$((++stubs))
    mkdir -p "$GH_STUB/releases"
    : > "$GH_STUB/calls"
    local spec name draft rest asset assets
    for spec in "$@"; do
        IFS=: read -r name draft rest <<< "$spec"
        mkdir -p "$GH_STUB/releases/$name/assets"
        echo "$draft" > "$GH_STUB/releases/$name/draft"
        IFS=: read -ra assets <<< "${rest:-}"
        for asset in "${assets[@]}"; do
            echo old > "$GH_STUB/releases/$name/assets/$asset"
        done
    done
}
stubs=0

# Runs the upload; its status in $code, its output in $out.
upload() {
    code=0
    out=$(PATH="$tmp/bin:$PATH" GITHUB_SHA=0123abc GITHUB_REF_NAME=topic \
        "$root/scripts/release-upload.sh" "$1" "$bundle" "$checksum" 2>&1) || code=$?
}
assets_of() { LC_ALL=C ls -1 "$GH_STUB/releases/$1/assets" | tr '\n' ' '; }
called() { grep -qE -- "$1" "$GH_STUB/calls"; }
expect() { if eval "$2"; then pass "$1"; else fail "$1"; echo "  output: $out"; echo "  calls:"; sed 's/^/    /' "$GH_STUB/calls"; fi; }
new_assets="Addict-0.2.0-x86_64.flatpak Addict-0.2.0-x86_64.flatpak.sha256 "
same() { cmp -s "$bundle" "$GH_STUB/releases/$1/assets/$(basename -- "$bundle")" && cmp -s "$checksum" "$GH_STUB/releases/$1/assets/$(basename -- "$checksum")"; }

# Real release: the tag's Release exists.
stub v0.2.0:true indexes-v3:false:manifest.json
upload v0.2.0
expect "real release: exit 0" '[[ $code == 0 ]]'
expect "real release: both assets on the tag's Release" '[[ $(assets_of v0.2.0) == "$new_assets" ]] && same v0.2.0'
expect "real release: the upload uses --clobber" 'called "^release upload v0\.2\.0 --clobber "'
expect "real release: published only after both uploads" '[[ $(tail -1 "$GH_STUB/calls") == "release edit v0.2.0 --draft=false" ]] && [[ $(<"$GH_STUB/releases/v0.2.0/draft") == false ]] && ! called "^release (create|delete-asset)"'
expect "real release: indexes-v3 is untouched" '[[ $(assets_of indexes-v3) == "manifest.json " ]] && ! called " indexes-v3"'

# Retry an interrupted upload: assets are already on a draft.
stub v0.2.0:true:Addict-0.2.0-x86_64.flatpak:Addict-0.2.0-x86_64.flatpak.sha256
upload v0.2.0
expect "second run: exit 0" '[[ $code == 0 ]]'
expect "second run: the assets are replaced" '[[ $(assets_of v0.2.0) == "$new_assets" ]] && same v0.2.0'

# A failure on the final upload leaves a draft, and a retry publishes it.
stub v0.2.0:true
echo "$(basename -- "$checksum")" > "$GH_STUB/fail-asset"
upload v0.2.0
expect "final upload fails: draft retained, no publication" '[[ $code != 0 ]] && [[ $(<"$GH_STUB/releases/v0.2.0/draft") == true ]] && ! called "^release edit" && [[ $(assets_of v0.2.0) == "$(basename -- "$bundle") " ]]'
rm "$GH_STUB/fail-asset"
upload v0.2.0
expect "retry after final upload fails: complete release published" '[[ $code == 0 ]] && same v0.2.0 && [[ $(<"$GH_STUB/releases/v0.2.0/draft") == false ]]'

stub v0.2.0:true
echo "HTTP 502: Bad Gateway" > "$GH_STUB/publish-error"
upload v0.2.0
expect "publication fails: assets retained on draft" '[[ $code != 0 ]] && same v0.2.0 && [[ $(<"$GH_STUB/releases/v0.2.0/draft") == true ]]'
rm "$GH_STUB/publish-error"
upload v0.2.0
expect "retry after publication fails: published" '[[ $code == 0 ]] && [[ $(<"$GH_STUB/releases/v0.2.0/draft") == false ]]'

stub v0.2.0:false:existing.txt
upload v0.2.0
expect "published version: refused before mutation with recovery hint" '[[ $code != 0 ]] && [[ $out == *"v0.2.0 is published"*"use a new version"* ]] && ! called "^release (upload|edit|create|delete-asset)" && [[ $(assets_of v0.2.0) == "existing.txt " ]]'

# Dry run with no draft yet.
stub v0.2.0:true:Addict-0.2.0-x86_64.flatpak indexes-v3:false:manifest.json
upload dry-run
expect "dry run, no draft: exit 0" '[[ $code == 0 ]]'
expect "dry run, no draft: a draft is created" 'called "^release create dry-run --draft " && [[ $(<"$GH_STUB/releases/dry-run/draft") == true ]]'
expect "dry run, no draft: the assets are on the draft" '[[ $(assets_of dry-run) == "$new_assets" ]] && same dry-run'
expect "dry run, no draft: no other release is touched" '! grep -v "^release [a-z-]* dry-run " "$GH_STUB/calls" | grep -q . && [[ $(<"$GH_STUB/releases/v0.2.0/assets/Addict-0.2.0-x86_64.flatpak") == old ]]'

# Second dry run, with a draft that holds an older bundle.
stub dry-run:true:Addict-0.1.1-x86_64.flatpak:Addict-0.1.1-x86_64.flatpak.sha256
upload dry-run
expect "dry run, older draft: exit 0" '[[ $code == 0 ]]'
expect "dry run, older draft: no second draft is created" '! called "^release create"'
expect "dry run, older draft: the older assets are deleted" 'called "^release delete-asset dry-run Addict-0\.1\.1-x86_64\.flatpak --yes" && called "^release delete-asset dry-run Addict-0\.1\.1-x86_64\.flatpak\.sha256 --yes"'
expect "dry run, older draft: only the new assets are on the draft" '[[ $(assets_of dry-run) == "$new_assets" ]] && same dry-run && [[ $(<"$GH_STUB/releases/dry-run/draft") == true ]]'

# A failed upload on a dry run leaves the draft as it was.
stub dry-run:true:Addict-0.1.1-x86_64.flatpak:Addict-0.1.1-x86_64.flatpak.sha256
echo "HTTP 502: Bad Gateway" > "$GH_STUB/upload-error"
upload dry-run
expect "dry run, failed upload: non-zero exit" '[[ $code != 0 ]]'
expect "dry run, failed upload: nothing deleted or edited" '! called "^release (delete-asset|edit)" && [[ $(assets_of dry-run) == "Addict-0.1.1-x86_64.flatpak Addict-0.1.1-x86_64.flatpak.sha256 " ]]'

# Release missing: a tag with no Release.
stub indexes-v3:false
upload v0.2.0
expect "release missing: non-zero exit" '[[ $code != 0 ]]'
expect "release missing: the message names the tag" '[[ $out == *"no GitHub Release for the tag v0.2.0"* ]]'
expect "release missing: no create or upload call" '! called "^release (create|upload|edit|delete-asset)"'

# A published dry-run release is refused.
stub dry-run:false:other.txt
upload dry-run
expect "published dry-run: non-zero exit and no upload" '[[ $code != 0 ]] && [[ $out == *"dry-run is published"* ]] && ! called "^release (create|upload|edit|delete-asset)"'

# An unexpected view error stops the script.
stub v0.2.0:true
echo "HTTP 502: Bad Gateway" > "$GH_STUB/view-error"
upload v0.2.0
expect "view error: non-zero exit, the error shown, no upload" '[[ $code != 0 ]] && [[ $out == *"HTTP 502"* ]] && ! called "^release (create|upload|edit|delete-asset)"'

# A name that is neither a tag nor dry-run calls no gh at all.
stub indexes-v3:false
upload indexes-v3
expect "other name: refused before any gh call" '[[ $code != 0 ]] && [[ ! -s $GH_STUB/calls ]]'

# Many files: one upload call per file, in the order given; a dry run keeps
# exactly the given names.
mkdir "$tmp/many"
many=()
for f in c.txt a.txt b.txt; do echo "$f" > "$tmp/many/$f"; many+=("$tmp/many/$f"); done
stub dry-run:true:old.txt:a.txt
code=0
out=$(PATH="$tmp/bin:$PATH" GITHUB_SHA=0123abc "$root/scripts/release-upload.sh" dry-run "${many[@]}" 2>&1) || code=$?
expect "many files: exit 0" '[[ $code == 0 ]]'
expect "many files: one upload call per file, in the order given" '[[ $(grep "^release upload" "$GH_STUB/calls" | sed "s|.*/||" | tr "\n" " ") == "c.txt a.txt b.txt " ]]'
expect "many files: the draft holds exactly the given names" '[[ $(assets_of dry-run) == "a.txt b.txt c.txt " ]] && [[ $(<"$GH_STUB/releases/dry-run/assets/a.txt") == a.txt ]]'
stub dry-run:true
code=0
out=$(PATH="$tmp/bin:$PATH" GITHUB_SHA=0123abc "$root/scripts/release-upload.sh" dry-run "$tmp/many/a.txt" "$tmp/many/a.txt" 2>&1) || code=$?
expect "many files: two files of one name are refused before any gh call" '[[ $code != 0 ]] && [[ $out == *"Two files named a.txt"* ]] && [[ ! -s $GH_STUB/calls ]]'

# scripts/release-source.sh on a mixed fixture git repository. The Linux
# binary depends on one crates.io crate, and the stub `vendor` writes that
# crate into vendor/ and prints a configuration with an absolute path, as
# cargo does; `metadata` records its working directory, its CARGO_HOME and
# what that holds in $CARGO_STUB/metadata, and fails with the content of
# $CARGO_STUB/metadata-error if it exists, or when the crate is missing.
cat > "$tmp/bin/cargo" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$CARGO_STUB/calls"
case ${1:-} in
    update)
        [[ "$*" == 'update --workspace --quiet' && -f Cargo.lock && ! -e macos && ! -e crates/addict-ffi ]] || exit 99
        sed -i '/^# macOS packages/,$d' Cargo.lock ;;
    vendor)
        [[ "$*" == "vendor --locked --quiet vendor" ]] || { echo "stub cargo: unexpected call: $*" >&2; exit 99; }
        [[ -f Cargo.lock ]] || { echo "stub cargo: no Cargo.lock" >&2; exit 99; }
        mkdir -p vendor/fake-1.0.0/src
        printf '[package]\nname = "fake"\nversion = "1.0.0"\n' > vendor/fake-1.0.0/Cargo.toml
        echo 'pub fn fake() {}' > vendor/fake-1.0.0/src/lib.rs
        printf '{"files":{},"package":"%064d"}\n' 0 > vendor/fake-1.0.0/.cargo-checksum.json
        if [[ -f $CARGO_STUB/vendor-bridge ]]; then
            cp -r vendor/fake-1.0.0 vendor/uniffi-0.32.2
            sed -i 's/fake/uniffi/; s/1.0.0/0.32.2/' vendor/uniffi-0.32.2/Cargo.toml
        fi
        printf '[source.crates-io]\nreplace-with = "vendored-sources"\n\n[source.vendored-sources]\ndirectory = "%s/vendor"\n' "$PWD" ;;
    metadata)
        { echo "cwd=$PWD"; echo "home=${CARGO_HOME:-}"; echo "home_entries=$(ls -A -- "${CARGO_HOME:-/nonexistent}" 2>/dev/null | wc -l)"
          echo "args=$*"; } > "$CARGO_STUB/metadata"
        if [[ -f $CARGO_STUB/metadata-error ]]; then cat "$CARGO_STUB/metadata-error" >&2; exit 101; fi
        [[ -f vendor/fake-1.0.0/Cargo.toml && -f .cargo/config.toml ]] \
            || { echo "error: no matching package named \`fake\` found" >&2; exit 101; }
        echo '{}' ;;
    *) echo "stub cargo: unexpected call: $*" >&2; exit 99 ;;
esac
STUB
chmod +x "$tmp/bin/cargo"

# Git with no user or system configuration, so no signing or hook applies.
fixture_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git "$@"; }
commit_time=1767225600 # 2026-01-01T00:00:00Z

# source_repo DIR [MUTATION]: a fresh mixed repository in DIR with one commit;
# MUTATION, a shell command run in DIR before the commit, changes it. An
# untracked file is left beside the commit.
source_repo() {
    local dir=$1
    mkdir -p "$dir/crates/"{addict-app,addict-ffi,uniffi-bindgen}/src "$dir/macos" "$dir/scripts"
    cp "$root/scripts/linux-workspace.py" "$dir/scripts/"
    cat > "$dir/Cargo.toml" <<'TOML'
[workspace]
members = [
    "crates/addict-app",
    "crates/addict-ffi",
    "crates/uniffi-bindgen",
]
TOML
    printf '[package]\nname = "addict-app"\nversion = "0.2.0"\nedition = "2021"\n\n[dependencies]\nfake = "1"\n' > "$dir/crates/addict-app/Cargo.toml"
    printf '[package]\nname = "addict-ffi"\nversion = "0.2.0"\nedition = "2021"\n\n[dependencies]\nuniffi = "0.32"\n' > "$dir/crates/addict-ffi/Cargo.toml"
    printf '[package]\nname = "uniffi-bindgen"\nversion = "0.2.0"\nedition = "2021"\n\n[dependencies]\nuniffi = "0.32"\n' > "$dir/crates/uniffi-bindgen/Cargo.toml"
    cat > "$dir/Cargo.lock" <<'LOCK'
version = 4

[[package]]
name = "addict-app"
version = "0.2.0"
dependencies = [
 "fake",
]

[[package]]
name = "fake"
version = "1.0.0"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "0000000000000000000000000000000000000000000000000000000000000000"

# macOS packages
[[package]]
name = "addict-ffi"
version = "0.2.0"
dependencies = ["uniffi"]

[[package]]
name = "uniffi-bindgen"
version = "0.2.0"
dependencies = ["uniffi"]

[[package]]
name = "uniffi"
version = "0.32.2"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "1111111111111111111111111111111111111111111111111111111111111111"
LOCK
    echo 'pub fn app() {}' > "$dir/crates/addict-app/src/lib.rs"
    echo 'pub fn ffi() {}' > "$dir/crates/addict-ffi/src/lib.rs"
    echo 'fn main() {}' > "$dir/crates/uniffi-bindgen/src/main.rs"
    echo 'import AppKit' > "$dir/macos/Addict.swift"
    printf '#!/bin/sh\necho tool\n' > "$dir/scripts/tool.sh"
    chmod +x "$dir/scripts/tool.sh"
    if [[ -n ${2:-} ]]; then (cd "$dir" && eval "$2"); fi
    (cd "$dir" && fixture_git init -q && fixture_git add -A \
        && GIT_AUTHOR_DATE="@$commit_time +0000" GIT_COMMITTER_DATE="@$commit_time +0000" \
           fixture_git -c user.name=Test -c user.email=test@example.org commit -q -m fixture)
    echo untracked > "$dir/untracked.txt"
}

# make_source REPO OUT: runs the script in REPO; status in $code, output in
# $out, a fresh stub state in $CARGO_STUB.
make_source() {
    export CARGO_STUB
    CARGO_STUB=$(mktemp -d "$tmp/cargo-stub.XXXXXX")
    if [[ ${3:-} == vendor-bridge ]]; then touch "$CARGO_STUB/vendor-bridge"; fi
    code=0
    out=$( (cd "$1" && PATH="$tmp/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
        CARGO_HOME=$tmp/user-cargo-home "$root/scripts/release-source.sh" 0.2.0 "$2") 2>&1) || code=$?
}
source_name=addict-0.2.0-vendored.tar.xz
written() { [[ -e $1 && -n $(ls -A -- "$1") ]]; }
expect_source() { if eval "$2"; then pass "$1"; else fail "$1"; echo "  output: $out"; echo "  cargo calls:"; sed 's/^/    /' "$CARGO_STUB/calls" 2>/dev/null || true; fi; }

# Tagged tree.
source_repo "$tmp/repo"
echo 'uncommitted edit' > "$tmp/repo/crates/addict-app/src/lib.rs"
mkdir "$tmp/user-cargo-home"; echo full > "$tmp/user-cargo-home/config.toml"
make_source "$tmp/repo" "$tmp/source-out"
expect_source "source tarball: exit 0" '[[ $code == 0 ]]'
expect_source "source tarball: the tarball and its .sha256, nothing else" '[[ $(ls -1 "$tmp/source-out" | tr "\n" " ") == "$source_name $source_name.sha256 " ]]'
expect_source "source tarball: the checksum passes" '(cd "$tmp/source-out" && sha256sum --check --strict --quiet "$source_name.sha256")'
python3 - "$tmp/source-out/$source_name" "$commit_time" > "$tmp/source-listing" <<'PY2'
import sys, tarfile
with tarfile.open(sys.argv[1], 'r:xz') as t:
    members = t.getmembers()
    print('tops=' + ' '.join(sorted({m.name.split('/')[0] for m in members})))
    print('owners=' + ' '.join(sorted({'%d:%d' % (m.uid, m.gid) for m in members})))
    print('mtimes=' + ' '.join(sorted({str(int(m.mtime)) for m in members})))
    for m in members:
        print('member=%s %o' % (m.name, m.mode))
    for relative in ('Cargo.toml', 'Cargo.lock', 'crates/addict-app/src/lib.rs'):
        print(relative + '=' + t.extractfile('addict-0.2.0/' + relative).read().decode().replace('\n', '|'))
    print('config=' + t.extractfile('addict-0.2.0/.cargo/config.toml').read().decode().replace('\n', '|'))
PY2
listing() { grep -q -- "$1" "${2:-$tmp/source-listing}"; }
# Plain grep reads | literally, so each bridge name is its own check.
no_bridge() { ! listing addict-ffi "$1" && ! listing uniffi "$1" && ! listing addict-0.2.0/macos "$1"; }
expect_source "source tarball: one top directory addict-0.2.0" 'listing "^tops=addict-0.2.0$"'
expect_source "source tarball: owner 0 and the commit time on every member" 'listing "^owners=0:0$" && listing "^mtimes=$commit_time$"'
expect_source "source tarball: tracked Linux source content and executable modes" 'listing "^member=addict-0.2.0/Cargo.lock 644$" && listing "^crates/addict-app/src/lib.rs=pub fn app() {}" && listing "^member=addict-0.2.0/scripts/tool.sh 755$"'
expect_source "source tarball: no untracked file" '! listing "untracked.txt"'
expect_source "source tarball: no bridge workspace members, sources or lock entries" 'no_bridge "$tmp/source-listing"'
for leak in 'member=addict-0.2.0/crates/addict-ffi/Cargo.toml 644' 'Cargo.lock=name = "uniffi"' 'member=addict-0.2.0/macos/Addict.swift 644'; do
    printf '%s\n' "$leak" > "$tmp/bridge-listing"
    expect_source "source tarball: the bridge check refuses $leak" '! no_bridge "$tmp/bridge-listing"'
done
expect_source "source tarball: the crate in vendor/" 'listing "^member=addict-0.2.0/vendor/fake-1.0.0/Cargo.toml " && listing "^member=addict-0.2.0/vendor/fake-1.0.0/.cargo-checksum.json "'
expect_source "source tarball: .cargo/config.toml replaces crates-io with the relative directory vendor" 'listing "^config=.*\[source.crates-io\]|replace-with = \"vendored-sources\"|.*\[source.vendored-sources\]|directory = \"vendor\"|$" && ! listing "^config=.*$tmp"'
expect_source "source tarball: the offline check ran in the unpacked tarball, not the checkout" 'grep -q "^cwd=.*/addict-0.2.0$" "$CARGO_STUB/metadata" && ! grep -q "^cwd=$tmp/repo" "$CARGO_STUB/metadata"'
expect_source "source tarball: the offline check ran with an empty CARGO_HOME of its own" 'grep -q "^home_entries=0$" "$CARGO_STUB/metadata" && ! grep -q "^home=$tmp/user-cargo-home$" "$CARGO_STUB/metadata" && ! grep -q "^home=$" "$CARGO_STUB/metadata"'
expect_source "source tarball: the offline check is cargo metadata --offline --locked" 'grep -q "^args=metadata --offline --locked" "$CARGO_STUB/metadata"'

# Same commit twice, the second time with another umask: the same bytes.
(umask 077 && make_source "$tmp/repo" "$tmp/source-out-2"; echo "$code" > "$tmp/source-code-2")
expect_source "same commit twice: identical bytes" '[[ $(<"$tmp/source-code-2") == 0 ]] && cmp -s "$tmp/source-out/$source_name" "$tmp/source-out-2/$source_name" && cmp -s "$tmp/source-out/$source_name.sha256" "$tmp/source-out-2/$source_name.sha256"'

# The refusals: each writes nothing.
refuse_source() {
    expect_source "$1: non-zero exit" '[[ $code != 0 ]]'
    needle=$2 dest=$3
    expect_source "$1: the message names $2" '[[ $out == *"$needle"* ]]'
    expect_source "$1: nothing written" '! written "$dest"'
}
git_lock='printf "\n[[package]]\nname = \"dep\"\nversion = \"0.1.0\"\nsource = \"git+https://example.org/dep.git#0123abc\"\n" >> Cargo.lock'
source_repo "$tmp/repo-git" "$git_lock"
make_source "$tmp/repo-git" "$tmp/source-out-git"
refuse_source "git source" "git+https://example.org/dep.git#0123abc" "$tmp/source-out-git"
expect_source "git source: no cargo vendor" '! grep -q "^vendor" "$CARGO_STUB/calls" 2>/dev/null'
source_repo "$tmp/repo-config" 'mkdir .cargo && echo "[net]" > .cargo/config.toml'
make_source "$tmp/repo-config" "$tmp/source-out-config"
refuse_source "config in tree" "the tree already has .cargo/config.toml" "$tmp/source-out-config"
source_repo "$tmp/repo-vendor" 'mkdir vendor && echo x > vendor/x'
make_source "$tmp/repo-vendor" "$tmp/source-out-vendor"
refuse_source "vendor/ in tree" "the tree already has vendor" "$tmp/source-out-vendor"
make_source "$tmp/repo" "$tmp/source-out-bridge" vendor-bridge
refuse_source "vendored bridge dependency" "unexpected vendored crate: uniffi-0.32.2" "$tmp/source-out-bridge"
source_repo "$tmp/repo-old-config" 'mkdir .cargo && echo "[net]" > .cargo/config'
make_source "$tmp/repo-old-config" "$tmp/source-out-old-config"
refuse_source "old config name in tree" "the tree already has .cargo/config:" "$tmp/source-out-old-config"
# The sparse crates.io index is crates.io too.
source_repo "$tmp/repo-sparse" 'sed -i "s|registry+https://github.com/rust-lang/crates.io-index|sparse+https://index.crates.io/|" Cargo.lock'
make_source "$tmp/repo-sparse" "$tmp/source-out-sparse"
expect_source "sparse crates.io source: exit 0, the tarball written" '[[ $code == 0 ]] && grep -q "^source = \"sparse+https://index.crates.io/\"$" "$tmp/repo-sparse/Cargo.lock" && (cd "$tmp/source-out-sparse" && sha256sum --check --strict --quiet "$source_name.sha256")'
# The offline check fails: an existing, empty OUT_DIR stays empty.
mkdir "$tmp/source-out-offline"
CARGO_STUB_ERROR="error: no matching package named \`fake\` found"
make_source_failing() {
    export CARGO_STUB
    CARGO_STUB=$(mktemp -d "$tmp/cargo-stub.XXXXXX")
    echo "$CARGO_STUB_ERROR" > "$CARGO_STUB/metadata-error"
    code=0
    out=$( (cd "$1" && PATH="$tmp/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
        "$root/scripts/release-source.sh" 0.2.0 "$2") 2>&1) || code=$?
}
make_source_failing "$tmp/repo" "$tmp/source-out-offline"
refuse_source "offline check fails" "$CARGO_STUB_ERROR" "$tmp/source-out-offline"
expect_source "offline check fails: the empty OUT_DIR is kept" '[[ -d $tmp/source-out-offline ]]'

# scripts/release-appimage-assets.sh on a fixture handoff: the layout of
# scripts/archive-appimage.sh, with a tiny image, three sources and an
# inventory in which two components share one source.
version=0.2.0
image=Addict-$version-x86_64.AppImage
handoff_tar=Addict-$version-x86_64-handoff.tar
metadata=(build.txt inputs.lock.json rpms.txt layout.txt notices.json components.sha256)

# fixture DIR [MUTATION]: builds the handoff in DIR; MUTATION, a shell
# command run in the unpacked tree before the tar is made, changes it.
fixture() {
    local dir=$1 mutation=${2:-} tree
    tree=$(mktemp -d "$tmp/tree.XXXXXX")
    mkdir -p "$dir" "$tree/$image.sources"
    printf '#!/bin/sh\necho image\n' > "$tree/$image"
    chmod +x "$tree/$image"
    (cd "$tree" && sha256sum -- "$image" > "$image.sha256")
    local m
    for m in "${metadata[@]}"; do echo "$m of $image" > "$tree/$image.$m"; done
    echo "source a" > "$tree/$image.sources/a-1.0.src.rpm"
    echo "source b" > "$tree/$image.sources/b-2.0.tar.gz"
    echo "source c" > "$tree/$image.sources/c-3.0.src.rpm"
    (cd "$tree/$image.sources" && sha256sum -- * > SHA256SUMS)
    python3 - "$tree/$image.sources" "$tree/$image.notices.json" <<'PY2'
import hashlib, json, pathlib, sys
d = pathlib.Path(sys.argv[1])
item = lambda n: {'file': n, 'sha256': hashlib.sha256((d / n).read_bytes()).hexdigest(), 'url': 'https://example.org/' + n}
inventory = {'schema': 1, 'files': {}, 'components': {
    'a': {'source': {'files': [item('a-1.0.src.rpm')]}},
    'a-libs': {'source': {'files': [item('a-1.0.src.rpm')]}},
    'b': {'source': {'files': [item('b-2.0.tar.gz'), item('c-3.0.src.rpm')]}},
    'own': {'source': {}},
}}
pathlib.Path(sys.argv[2]).write_text(json.dumps(inventory, indent=1))
PY2
    if [[ -n $mutation ]]; then (cd "$tree" && eval "$mutation"); fi
    (cd "$tree" && tar -cf "$dir/$handoff_tar" -- *)
    (cd "$dir" && sha256sum -- "$handoff_tar" > "$handoff_tar.sha256")
    rm -rf -- "$tree"
}

# The upload job's steps, from release.yml, so the test runs the job's own
# order of assets.
python3 - "$root/.github/workflows/release.yml" "$tmp" <<'PY2'
import pathlib, sys, yaml
steps = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text())['jobs']['upload']['steps']
named = {s.get('name'): s.get('run') for s in steps}
pathlib.Path(sys.argv[2], 'assets-step.sh').write_text(named['Check the handoff and write the AppImage assets'])
pathlib.Path(sys.argv[2], 'upload-step.sh').write_text(named['Upload to the release'])
PY2
mkdir "$tmp/bundle"
cp -- "$bundle" "$checksum" "$tmp/bundle/"

# publish RELEASE [MUTATION [TAR_MUTATION [SOURCE_MUTATION]]]: the bundle,
# the fixture source tarball and a fresh fixture handoff, then the two steps
# of the upload job as Actions runs them, from the checkout, with
# RUNNER_TEMP. TAR_MUTATION, a shell command run in the handoff directory,
# changes the built tar or its checksum; SOURCE_MUTATION, run in the source
# directory, changes the source tarball or its checksum.
# Status in $code, output in $out.
publish() {
    runner=$(mktemp -d "$tmp/runner.XXXXXX")
    cp -r -- "$tmp/bundle" "$runner/bundle"
    cp -r -- "$tmp/source-out" "$runner/source"
    fixture "$runner/handoff" "${2:-}"
    if [[ -n ${3:-} ]]; then (cd "$runner/handoff" && eval "$3"); fi
    if [[ -n ${4:-} ]]; then (cd "$runner/source" && eval "$4"); fi
    code=0
    out=$( (cd "$root" && export PATH="$tmp/bin:$PATH" RUNNER_TEMP=$runner RELEASE=$1 \
        BUNDLE=$(basename -- "$bundle") IMAGE=$image SOURCE=$source_name GITHUB_SHA=0123abc ${PUBLISH_ENV:-} \
        && bash --noprofile --norc -eo pipefail "$tmp/assets-step.sh" \
        && bash --noprofile --norc -eo pipefail "$tmp/upload-step.sh") 2>&1) || code=$?
}
no_upload() { ! called "^release upload"; }

all_assets="Addict-0.2.0-x86_64.AppImage Addict-0.2.0-x86_64.AppImage.build.txt Addict-0.2.0-x86_64.AppImage.components.sha256 Addict-0.2.0-x86_64.AppImage.inputs.lock.json Addict-0.2.0-x86_64.AppImage.layout.txt Addict-0.2.0-x86_64.AppImage.notices.json Addict-0.2.0-x86_64.AppImage.rpms.txt Addict-0.2.0-x86_64.AppImage.sha256 Addict-0.2.0-x86_64.AppImage.sources.tar.00 Addict-0.2.0-x86_64.AppImage.sources.tar.01 Addict-0.2.0-x86_64.AppImage.sources.tar.02 Addict-0.2.0-x86_64.AppImage.sources.tar.sha256 Addict-0.2.0-x86_64.flatpak Addict-0.2.0-x86_64.flatpak.sha256 $source_name $source_name.sha256 "

# Complete handoff. A part size of 4 KiB makes the fixture's source tar
# (10 KiB) three parts.
stub v0.2.0:true
PUBLISH_ENV="PART_SIZE=4096" publish v0.2.0
expect "complete handoff: exit 0" '[[ $code == 0 ]]'
expect "complete handoff: every asset on the Release" '[[ $(assets_of v0.2.0) == "$all_assets" ]]'
expect "complete handoff: the image and its checksum are uploaded last" '[[ $(grep "^release upload" "$GH_STUB/calls" | tail -2 | sed "s|.*/||" | tr "\n" " ") == "$image $image.sha256 " ]]'
expect "complete handoff: the Flatpak, the source tarball and the sources come before the image" '[[ $(grep "^release upload" "$GH_STUB/calls" | head -8 | sed "s|.*/||" | tr "\n" " ") == "Addict-0.2.0-x86_64.flatpak Addict-0.2.0-x86_64.flatpak.sha256 $source_name $source_name.sha256 $image.sources.tar.00 $image.sources.tar.01 $image.sources.tar.02 $image.sources.tar.sha256 " ]]'
expect "complete handoff: the source tarball on the Release is the one handed off, and passes its .sha256" 'cmp -s "$tmp/source-out/$source_name" "$GH_STUB/releases/v0.2.0/assets/$source_name" && (cd "$GH_STUB/releases/v0.2.0/assets" && sha256sum --check --strict --quiet "$source_name.sha256")'
expect "complete handoff: every asset name is only A-Za-z0-9._- and under 2 GiB" '! ls -1 "$GH_STUB/releases/v0.2.0/assets" | grep -qv "^[A-Za-z0-9._-]*$" && [[ -z $(find "$GH_STUB/releases/v0.2.0/assets" -type f -size +2097151k) ]]'
reassembled=$tmp/reassembled
rm -rf -- "$reassembled"; mkdir "$reassembled"
expect "complete handoff: the parts pass their .sha256, and the image its own" '(cd "$GH_STUB/releases/v0.2.0/assets" && sha256sum --check --strict --quiet "$image.sources.tar.sha256" && sha256sum --check --strict --quiet "$image.sha256")'
expect "complete handoff: the reassembled source set passes SHA256SUMS with 3 files" '(cd "$GH_STUB/releases/v0.2.0/assets" && cat "$image".sources.tar.[0-9][0-9] | tar -x -C "$reassembled") && (cd "$reassembled/$image.sources" && sha256sum --check --strict --quiet SHA256SUMS && [[ $(ls | wc -l) == 4 ]])'
expect "complete handoff: the handoff tar and the extracted tree are removed" '[[ ! -e $runner/handoff/$handoff_tar ]] && [[ -z $(find "$runner" -maxdepth 1 -name ".appimage-assets.*") ]]'

expect "complete handoff: publication follows the last checksum upload" '[[ $(tail -2 "$GH_STUB/calls" | head -1) == "release upload v0.2.0 --clobber "*"/$image.sha256" ]] && [[ $(tail -1 "$GH_STUB/calls") == "release edit v0.2.0 --draft=false" ]]'

# Second run after publication refuses to mutate the immutable release.
: > "$GH_STUB/calls"
PUBLISH_ENV="PART_SIZE=4096" publish v0.2.0
expect "second run with the AppImage: refused, assets untouched" '[[ $code != 0 ]] && no_upload && [[ $(assets_of v0.2.0) == "$all_assets" ]]'

# Dry run after one of another version: only this run's assets remain.
stub "dry-run:true:Addict-0.1.1-x86_64.AppImage:Addict-0.1.1-x86_64.AppImage.sources.tar.00:Addict-0.1.1-x86_64.flatpak"
PUBLISH_ENV="PART_SIZE=4096" publish dry-run
expect "dry run after an older one: only this run's assets remain" '[[ $code == 0 ]] && [[ $(assets_of dry-run) == "$all_assets" ]]'
PUBLISH_ENV="PART_SIZE=4096" publish dry-run
expect "second dry run: the same asset names once each, still a draft" '[[ $code == 0 ]] && [[ $(assets_of dry-run) == "$all_assets" ]] && [[ $(<"$GH_STUB/releases/dry-run/draft") == true ]] && ! called "--draft=false"'

# The refusals: each uploads nothing, and the asset directory is removed.
refuse() {
    expect "$1: non-zero exit" '[[ $code != 0 ]]'
    needle=$2
    expect "$1: the message names $2" '[[ $out == *"$needle"* ]]'
    expect "$1: the stub gh records no upload" 'no_upload'
    expect "$1: no asset directory is left" '[[ ! -e $runner/appimage ]]'
}
stub v0.2.0:true
publish v0.2.0 'rm "$image.sources/b-2.0.tar.gz"'
refuse "source removed" "missing corresponding source: b-2.0.tar.gz"
stub v0.2.0:true
publish v0.2.0 'rm "$image.sources/b-2.0.tar.gz"; sed -i "/b-2.0.tar.gz/d" "$image.sources/SHA256SUMS"'
refuse "source and its line removed" "differs from the inventory in $image.notices.json: missing b-2.0.tar.gz"
stub v0.2.0:true
publish v0.2.0 'echo extra > "$image.sources/d-4.0.src.rpm"; (cd "$image.sources" && sha256sum -- * | grep -v SHA256SUMS > SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS)'
refuse "source not in the inventory" "not in the inventory: d-4.0.src.rpm"
stub v0.2.0:true
publish v0.2.0 'printf X | dd of="$image.sources/c-3.0.src.rpm" bs=1 seek=2 conv=notrunc status=none'
refuse "corrupt source" "corrupt corresponding source: c-3.0.src.rpm"
stub v0.2.0:true
publish v0.2.0 'printf X | dd of="$image" bs=1 seek=3 conv=notrunc status=none'
refuse "corrupt image" "the image does not match its checksum: $image"
stub v0.2.0:true
publish v0.2.0 'rm "$image.layout.txt"'
refuse "metadata file missing" "missing from the handoff: $image.layout.txt"
stub v0.2.0:true
publish v0.2.0 '' 'printf X | dd of="$handoff_tar" bs=1 seek=600 conv=notrunc status=none'
refuse "corrupt handoff tar" "$handoff_tar does not match $handoff_tar.sha256"
expect "corrupt handoff tar: the tar is kept" '[[ -f $runner/handoff/$handoff_tar ]]'
stub v0.2.0:true
publish v0.2.0 '' '' 'printf X | dd of="$source_name" bs=1 seek=600 conv=notrunc status=none'
expect "corrupt source tarball: non-zero exit" '[[ $code != 0 ]]'
expect "corrupt source tarball: the checksum failure is shown" '[[ $out == *"$source_name: FAILED"* ]]'
expect "corrupt source tarball: the stub gh records no upload" 'no_upload'
# Asset too large, with the limit lowered below the image's size (the parts
# are 4 KiB, under it).
stub v0.2.0:true
PUBLISH_ENV="ASSET_LIMIT=4097 PART_SIZE=4096" publish v0.2.0 'head -c 5000 /dev/zero >> "$image"; sha256sum -- "$image" > "$image.sha256"'
refuse "asset too large" "not under 4097: $image"
stub v0.2.0:true
PUBLISH_ENV="ASSET_LIMIT=4097 PART_SIZE=4096" publish v0.2.0 'head -c 4096 /dev/zero > "$image"; sha256sum -- "$image" > "$image.sha256"'
expect "asset just under the limit: exit 0" '[[ $code == 0 ]]'

# Run the workflow's own shell steps and copies of the Mac release scripts.
# Replace the XCFramework build in the copy so no Rust build is needed.
mac_fixture=$tmp/mac-fixture
mkdir -p "$mac_fixture/scripts" "$mac_fixture/bin"
cp -- "$root/scripts/"{release-macos,check-macos-app}.sh "$mac_fixture/scripts/"
cat > "$mac_fixture/scripts/build-xcframework.sh" <<'STUB'
#!/usr/bin/env bash
echo build-xcframework >> "$MAC_CALLS"
STUB
chmod +x "$mac_fixture/scripts/build-xcframework.sh"

python3 - "$root/.github/workflows/release.yml" "$mac_fixture" <<'PY'
import pathlib, sys, yaml

jobs = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text())["jobs"]
fixture = pathlib.Path(sys.argv[2])
for job, name, script in (
    ("guard", "Check the ref", "guard"),
    ("mac-app", "Prepare Developer ID signing and notarization credentials", "credentials"),
    ("mac-app", "Build, sign and notarize the universal app", "build"),
    ("mac-gatekeeper", "Check the quarantined Mac app", "gatekeeper"),
):
    step = next(step for step in jobs[job]["steps"] if step.get("name") == name)
    (fixture / f"{script}.sh").write_text(step["run"])
PY

# The stubs record calls and keep signing and staple markers in the fixture
# bundle, so the checks after extraction see what was actually packaged.
cat > "$mac_fixture/bin/apple-tool" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
tool=${0##*/}
app=${@: -1}
if [[ $tool == shasum && $app == */tessdata/Latin.traineddata ]]; then
    echo "tessdata-shasum" >> "$MAC_CALLS"
else
    echo "$tool ${1:-} ${2:-}" >> "$MAC_CALLS"
fi
case $tool in
    xcodebuild)
        [[ " $* " == *" -configuration Release "* && " $* " == *" -arch arm64 -arch x86_64 "* ]]
        [[ " $* " == *" MACOSX_DEPLOYMENT_TARGET=15.2 ENABLE_HARDENED_RUNTIME=YES "* ]]
        [[ " $* " == *" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO CODE_SIGN_IDENTITY=- OTHER_CODE_SIGN_FLAGS=--timestamp=none "* ]]
        [[ " $* " != *" DEVELOPMENT_TEAM="* ]]
        while [[ $1 != -derivedDataPath ]]; do shift; done
        app=$2/Build/Products/Release/Addict.app
        mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks/AddictBridge.framework/Versions/A/Resources/Nested.bundle" \
            "$app/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle" "$app/Contents/Resources/tessdata"
        tessdata="$app/Contents/Resources/tessdata"
        case ${MAC_TESSDATA:-valid} in
            valid) printf 'fixture Latin data\n' > "$tessdata/Latin.traineddata" ;;
            missing) ;;
            extra)
                printf 'fixture Latin data\n' > "$tessdata/Latin.traineddata"
                touch "$tessdata/.unexpected"
                ;;
            corrupt) printf 'corrupt data\n' > "$tessdata/Latin.traineddata" ;;
        esac
        printf 'fixture executable\n' > "$app/Contents/MacOS/Addict"
        printf 'fixture library\n' > "$app/Contents/Frameworks/AddictBridge.framework/Versions/A/AddictBridge" ;;
    lipo)
        [[ $1 == -archs && -f $2 ]]
        echo "${MAC_SLICES:-arm64 x86_64}" ;;
    codesign)
        if [[ $1 == --force ]]; then
            [[ "${*:1:$#-1}" == "--force --options runtime --timestamp --keychain $MACOS_KEYCHAIN --sign $MACOS_SIGN_IDENTITY" ]]
            echo "codesign-sign ${app##*/}" >> "$MAC_CALLS"
            # Everything nested must already be signed.
            for inner in "$app"/*/*/*.bundle "$app"/*/*/*/*/*/*.bundle "$app"/*/*/*.framework; do
                [[ ! -d $inner || -f $inner/developer-id ]]
            done
            touch "$app/developer-id"
            exit 0
        fi
        [[ -f $app/Contents/MacOS/Addict ]]
        case "$1 $2 $3 ${4:-}" in
            '-d --verbose=4 '*)
                echo "TeamIdentifier=${MAC_TEAM:-$MACOS_TEAM_ID}" >&2 ;;
            '--verify --deep --strict '*) ;;
            '-d --arch '*' --verbose=4')
                if [[ $3 == "${MAC_NO_RUNTIME:-}" ]]; then
                    echo 'CodeDirectory v=20500 flags=0x0(none)' >&2
                else
                    echo 'CodeDirectory v=20500 flags=0x10000(runtime)' >&2
                fi
                if [[ -f $app/developer-id ]]; then
                    printf '%s\n' 'Authority=Developer ID Application: Fixture' 'Timestamp=Jan 1, 2026' >&2
                fi ;;
            '-d --arch '*' --entitlements')
                if [[ $3 == x86_64 && -n ${MAC_ENTITLEMENT:-} ]]; then
                    printf '<plist><dict><key>%s</key><true/></dict></plist>\n' "$MAC_ENTITLEMENT"
                fi ;;
            *) exit 99 ;;
        esac ;;
    ditto)
        case "$1 $2" in
            '-c -k')
                [[ $3 == --keepParent ]]
                (cd -- "$(dirname -- "$4")" && python3 -m zipfile -c "$5" "${4##*/}") ;;
            '-x -k') python3 -m zipfile -e "$3" "$4" ;;
            *) exit 99 ;;
        esac ;;
    xcrun)
        case "$1 $2" in
            'notarytool submit')
                [[ -f $3 && $4 == --key && -s $5 && $6 == --key-id && $7 == "$ASC_KEY_ID" ]]
                [[ $8 == --issuer && $9 == "$ASC_ISSUER_ID" && ${*:10} == '--wait --output-format plist' ]]
                python3 -c 'import plistlib, sys; plistlib.dump(dict(status=sys.argv[1], id="fixture-submission"), sys.stdout.buffer)' "${MAC_NOTARY_STATUS:-Accepted}" ;;
            'notarytool log')
                [[ $3 == fixture-submission ]]
                printf '{"message":"fixture notarization log"}\n' > "$app" ;;
            'stapler staple') [[ -f $app/developer-id ]] && touch "$app/stapled" ;;
            'stapler validate') [[ -f $app/stapled ]] && echo 'Fixture staple validated' ;;
            *) exit 99 ;;
        esac ;;
    plutil)
        [[ $1 == -extract && $3 == raw && $4 == -o && $5 == - ]]
        python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[2], "rb"))[sys.argv[1]])' "$2" "$6" ;;
    spctl)
        [[ $1 == --assess && $2 == --type && $3 == execute && $4 == --verbose=4 && -f $app/stapled ]]
        echo 'source=Notarized Developer ID' ;;
    xattr)
        [[ $1 == -w && $2 == com.apple.quarantine && $3 == '0081;'* && -f $app/stapled ]]
        touch "$app/quarantined" ;;
    openssl)
        [[ "$*" == 'rand -hex 32' ]] && echo fixture-password ;;
    base64)
        [[ $1 == -D ]] && cat ;;
    security)
        case $1 in
            create-keychain|set-keychain-settings|unlock-keychain|import|set-key-partition-list|list-keychains) ;;
            find-identity)
                [[ $2 == -p && $3 == codesigning ]]
                echo "  1) 0000 \"${MAC_IDENTITY:-Developer ID Application: Fixture (FIXTURE)}\""
                echo '     1 identities found' ;;
            *) exit 99 ;;
        esac ;;
    shasum)
        [[ $1 == -a && $2 == 256 ]]
        shift 2
        if [[ $app == */tessdata/Latin.traineddata && $(cat "$app") == 'fixture Latin data' ]]; then
            printf '6dbdaf8ecc6c40f025c2648bf3b3f3fbffe073e1fd2df2047fde2e2b2f020d53  %s\n' "$app"
        else
            sha256sum "$@"
        fi ;;
    *) echo "Unexpected call to $tool" >&2; exit 99 ;;
esac
STUB
chmod +x "$mac_fixture/bin/apple-tool"
for tool in xcodebuild lipo codesign ditto xcrun plutil spctl xattr shasum openssl base64 security; do
    ln -s apple-tool "$mac_fixture/bin/$tool"
done

mac_case() {
    mac_runner=$(mktemp -d "$tmp/mac-runner.XXXXXX")
    mac_calls=$mac_runner/calls
    : > "$mac_calls"
}
mac_run() {
    code=0
    out=$( (cd -- "$mac_fixture" && env -i PATH="$mac_fixture/bin:$PATH" \
        RUNNER_TEMP="$mac_runner" MAC_CALLS="$mac_calls" "$@") 2>&1) || code=$?
}
mac_expect() {
    if eval "$2"; then
        pass "$1"
    else
        fail "$1"
        echo "  output: $out"
        echo "  calls:"
        sed 's/^/    /' "$mac_calls"
    fi
}
mac_called() { grep -qE -- "$1" "$mac_calls"; }
mac_calls_match() {
    local pattern=$1
    shift
    [[ $(grep -E -- "$pattern" "$mac_calls") == "$(printf '%s\n' "$@")" ]]
}
mac_no_artifacts() {
    [[ ! -d $mac_runner/mac-app || -z $(ls -A -- "$mac_runner/mac-app") ]]
}

mac_secrets=(MACOS_DEVELOPER_ID_P12 MACOS_DEVELOPER_ID_P12_PASSWORD MACOS_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8)
for missing in "${mac_secrets[@]}"; do
    mac_case
    mac_env=()
    for secret in "${mac_secrets[@]}"; do
        value=
        if [[ $secret != "$missing" ]]; then value="fixture-value-$secret"; fi
        mac_env+=("$secret=$value")
    done
    mac_run "${mac_env[@]}" bash --noprofile --norc -eo pipefail credentials.sh
    mac_expect "Mac credentials: empty $missing fails before any signing setup" \
        '[[ $code == 1 && $out == "::error::Missing required secret $missing" && ! -s $mac_calls && $(ls -A -- "$mac_runner") == calls ]]'
done

mac_credentials() {
    mac_env=()
    for secret in "${mac_secrets[@]}"; do mac_env+=("$secret=fixture-value-$secret"); done
    mac_run "${mac_env[@]}" "$@" bash --noprofile --norc -eo pipefail credentials.sh
}
mac_case
mac_credentials
mac_expect "Mac credentials: a Developer ID Application identity is accepted" \
    '[[ $code == 0 && -s $mac_runner/addict-notary.p8 ]] && mac_called "^security find-identity"'
mac_case
mac_credentials "MAC_IDENTITY=Apple Development: Fixture (FIXTURE)"
mac_expect "Mac credentials: a .p12 without a Developer ID Application identity stops" \
    '[[ $code == 1 && $out == *"MACOS_DEVELOPER_ID_P12 has no Developer ID Application certificate"* && ! -e $mac_runner/addict-notary.p8 ]]'

mac_signed_build() {
    printf 'fixture signing file\n' > "$mac_runner/keychain"
    printf 'fixture API key\n' > "$mac_runner/notary.p8"
    mac_run "VERSION=$mac_version" MACOS_SIGN_IDENTITY='Developer ID Application' \
        MACOS_TEAM_ID=FIXTURE ASC_KEY_ID=fixture-key ASC_ISSUER_ID=fixture-issuer \
        "MACOS_KEYCHAIN=$mac_runner/keychain" "ASC_KEY_PATH=$mac_runner/notary.p8" \
        "$@" bash --noprofile --norc -eo pipefail build.sh
}

mac_version=$(python3 - "$root/Cargo.toml" <<'PY'
import sys, tomllib

with open(sys.argv[1], "rb") as manifest:
    print(tomllib.load(manifest)["workspace"]["package"]["version"])
PY
)
mac_zip=Addict-$mac_version-macos-universal.zip
for event in push workflow_dispatch; do
    mac_case
    ref_type=tag ref_name=v$mac_version destination=v$mac_version
    if [[ $event == workflow_dispatch ]]; then
        ref_type=branch ref_name=main destination=dry-run
    fi
    code=0
    out=$( (cd -- "$root" && EVENT="$event" REF_TYPE="$ref_type" REF_NAME="$ref_name" \
        GITHUB_OUTPUT="$mac_runner/guard-output" bash --noprofile --norc -eo pipefail "$mac_fixture/guard.sh") 2>&1) || code=$?
    mac_expect "$event guard: sends the expected version and release to downstream jobs" \
        '[[ $code == 0 && $(cat "$mac_runner/guard-output") == "$(printf "version=%s\nrelease=%s" "$mac_version" "$destination")" ]]'
    mac_signed_build
    mac_expect "$event Mac build: notarizes and staples before packaging the zip and checksum" \
        '[[ $code == 0 && $out == *"Notarization status: Accepted"* && -s $mac_runner/mac-app/$mac_zip && -s $mac_runner/mac-app/$mac_zip.sha256 ]] &&
         mac_calls_match "^(build-xcframework$|xcodebuild|ditto|xcrun|spctl|shasum|tessdata-shasum)" \
            "build-xcframework" "xcodebuild -project macos/Addict.xcodeproj" \
            "tessdata-shasum" \
            "ditto -c -k" "xcrun notarytool submit" "xcrun stapler staple" \
            "tessdata-shasum" "xcrun stapler validate" "spctl --assess --type" "ditto -c -k" "shasum -a 256" &&
         [[ $(grep "^codesign-sign" "$mac_calls" | sort | tr "\n" " ") == "codesign-sign Addict.app codesign-sign AddictBridge.framework codesign-sign KeyboardShortcuts_KeyboardShortcuts.bundle codesign-sign Nested.bundle " ]] &&
         [[ $(grep "^codesign-sign" "$mac_calls" | tail -1) == "codesign-sign Addict.app" ]]'
    : > "$mac_calls"
    mac_run "VERSION=$mac_version" bash --noprofile --norc -eo pipefail gatekeeper.sh
    mac_expect "$event Mac handoff: checksum, quarantine, staple and Gatekeeper checks pass" \
        '[[ $code == 0 && $out == *"$mac_zip: OK"*"Fixture staple validated"*"source=Notarized Developer ID"* &&
            -f $mac_runner/mac-app-unpacked/Addict.app/quarantined ]] &&
         mac_calls_match "^(shasum|ditto|xattr|xcrun|spctl|tessdata-shasum)" \
            "shasum -a 256" "ditto -x -k" "xattr -w com.apple.quarantine" \
            "tessdata-shasum" "xcrun stapler validate" "spctl --assess --type"'
done

mac_case
mac_run ADDICT_MAC_UNSIGNED=1 scripts/release-macos.sh "$mac_version" "$mac_runner/mac-app"
mac_expect "unsigned Mac build: verifies both slices and hardened runtime and packages with a valid checksum" \
    '[[ $code == 0 && $out == *"slices arm64 x86_64"*"(arm64): hardened runtime flag present"*"(x86_64): hardened runtime flag present"* ]] &&
     [[ -s $mac_runner/mac-app/$mac_zip ]] &&
     (cd -- "$mac_runner/mac-app" && sha256sum --check --strict "$mac_zip.sha256") >/dev/null &&
     ! mac_called "^(xcrun|spctl|codesign-sign)"'

for data in missing extra corrupt; do
    mac_case
    mac_signed_build "MAC_TESSDATA=$data"
    expected="expected only Latin.traineddata"
    if [[ $data == corrupt ]]; then expected="Latin.traineddata: SHA-256 mismatch"; fi
    mac_expect "Mac app with $data OCR data: stops before notarization" \
        '[[ $code == 1 && $out == *"$expected"* ]] && ! mac_called "^(ditto|xcrun)" && mac_no_artifacts'
done

mac_case
mac_signed_build MAC_TEAM=OTHER
mac_expect "Mac app signed by another team: stops before notarization" \
    '[[ $code == 1 && $out == *"is not signed by team MACOS_TEAM_ID."* ]] &&
     ! mac_called "^(ditto|xcrun)" && mac_no_artifacts'

mac_case
mac_signed_build MAC_NOTARY_STATUS=Invalid
mac_expect "rejected notarization: prints the submission log and stops before stapling or writing artifacts" \
    '[[ $code == 1 && $out == *"status: Invalid"*"{\"message\":\"fixture notarization log\"}"* ]] &&
     mac_called "^xcrun notarytool log$" && ! mac_called "^(xcrun stapler|spctl|shasum)" && mac_no_artifacts'

for arch in arm64 x86_64; do
    mac_case
    mac_signed_build "MAC_SLICES=$arch"
    mac_expect "Mac app containing only $arch: names the binary and expected slices and stops before notarization" \
        '[[ $code == 1 && $out == *"Addict.app/Contents/MacOS/Addict: expected arm64 and x86_64, found: $arch"* ]] &&
         ! mac_called "^(ditto|xcrun)" && mac_no_artifacts'
    mac_case
    mac_signed_build "MAC_NO_RUNTIME=$arch"
    mac_expect "Mac app missing hardened runtime on $arch: names the binary and slice and stops before notarization" \
        '[[ $code == 1 && $out == *"Addict.app/Contents/MacOS/Addict ($arch): missing hardened runtime flag"* ]] &&
         ! mac_called "^(ditto|xcrun)" && mac_no_artifacts'
done
for entitlement in get-task-allow com.apple.security.get-task-allow com.apple.security.app-sandbox; do
    mac_case
    mac_signed_build "MAC_ENTITLEMENT=$entitlement"
    mac_expect "Mac app with $entitlement: names the binary and entitlement and stops before notarization" \
        '[[ $code == 1 && $out == *"Addict.app/Contents/MacOS/Addict (x86_64): unexpected entitlement $entitlement"* ]] &&
         ! mac_called "^(ditto|xcrun)" && mac_no_artifacts'
done

if [[ $failures != 0 ]]; then
    echo "$failures release test(s) failed" >&2
    exit 1
fi
echo "All release tests passed."
