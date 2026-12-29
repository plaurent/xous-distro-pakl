#!/usr/bin/env bash
#
# sync.sh - vendor the apps described by image.toml into a xous-core checkout.
#
# Usage:
#   ./sync.sh /path/to/xous-core            # check out/update every enabled app
#   ./sync.sh /path/to/xous-core --clean    # also remove apps not in image.toml
#   ./sync.sh /path/to/xous-core --dry-run  # show what would happen
#   ./sync.sh --apps-only                   # print the enabled app names, one per line
#
# Idempotent: re-running only fetches and checks out what is missing or at the
# wrong revision.
#
# Requirements: git, python3 and jq. jq and python3 are used to lift an app's
# menu entry out of xous-core's shared apps/manifest.json for in-tree apps.
#
# `--apps-only` needs no arguments and does not touch the filesystem. It exists so
# that the image.toml app list can be handed to xtask, which takes apps as
# POSITIONAL arguments and otherwise builds an image with no apps in it:
#
#     cargo xtask app-image $(./sync.sh --apps-only)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_TOML="${SCRIPT_DIR}/image.toml"

die() { echo "sync: error: $*" >&2; exit 1; }
note() { echo "sync: $*"; }

APPS_ONLY=0
XOUS_DIR=""
CLEAN=0
DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
        --clean)     CLEAN=1 ;;
        --dry-run)   DRY_RUN=1 ;;
        --apps-only) APPS_ONLY=1 ;;
        -*)          die "unknown flag: $arg" ;;
        *)
            [[ -z "$XOUS_DIR" ]] || die "unexpected extra argument: $arg"
            XOUS_DIR="$arg"
            ;;
    esac
done

[[ -f "$IMAGE_TOML" ]] || die "missing $IMAGE_TOML"

# Hard requirements. jq/python3 read xous-core's shared apps/manifest.json so
# that in-tree apps get their menu entry straight from the tree at the pinned
# revision, instead of from a hand-copied snapshot that can fall behind.
for tool in git python3 jq; do
    command -v "$tool" >/dev/null 2>&1 || \
        die "required tool not found: $tool (install it, or use a machine that has it)"
done

if [[ $APPS_ONLY -eq 0 ]]; then
    if [[ -z "$XOUS_DIR" ]]; then
        echo "sync: usage: $0 /path/to/xous-core [--clean] [--dry-run]" >&2
        echo "sync:        $0 --apps-only" >&2
        exit 1
    fi
    [[ -d "$XOUS_DIR" ]] || die "not a directory: $XOUS_DIR"
    [[ -f "$XOUS_DIR/xtask/src/app_manifest.rs" ]] || \
        die "$XOUS_DIR does not look like a xous-core checkout (no xtask/src/app_manifest.rs)"
else
    [[ $CLEAN -eq 0 ]] || die "--apps-only does not combine with --clean"
    [[ $DRY_RUN -eq 0 ]] || die "--apps-only does not combine with --dry-run"
fi

# ---------------------------------------------------------------------------
# Minimal TOML reader.
#
# We only need flat `key = "value"` pairs and `[[app]]` tables, so a full TOML
# parser would be overkill and a dependency we do not want in a bootstrap script.
# Emits tab-separated records on stdout.
# ---------------------------------------------------------------------------
parse_image_toml() {
    awk '
        function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
        function unquote(s) {
            sub(/^"/, "", s); sub(/"$/, "", s)
            return s
        }
        /^[ \t]*#/ { next }
        /^[ \t]*$/ { next }
        /^\[\[app\]\]/ { sect = "app"; next }
        /^\[distro\]/ { sect = "distro"; next }
        /^\[/ { sect = "other"; next }
        {
            if (sect == "other") next
            eq = index($0, "=")
            if (eq == 0) next
            k = trim(substr($0, 1, eq - 1))
            v = trim(substr($0, eq + 1))
            v = unquote(v)
            print sect "\t" k "\t" v
        }
    ' "$IMAGE_TOML"
}

PARSED="$(parse_image_toml)"

distro_rev=""
distro_target=""
mapfile_list() {
    # Portable "array from lines" without relying on bash4-only features being
    # present everywhere; the script already requires bash, so this is fine.
    "$@"
}

distro_rev=$(printf '%s\n' "$PARSED" | awk -F'\t' '$1=="distro" && $2=="xous-core-rev" {print $3; exit}')
distro_target=$(printf '%s\n' "$PARSED" | awk -F'\t' '$1=="distro" && $2=="target" {print $3; exit}')

[[ -n "$distro_rev" ]] || die "image.toml: [distro] xous-core-rev is required"

# ---------------------------------------------------------------------------
# App table, parsed once and reused by every mode.
#
# Emits one record per [[app]] block:
#   name|repo|rev|enabled|fragment|subdir|in-tree
#
# Pipe-separated, not TAB: TAB counts as IFS whitespace, so `read` collapses runs
# of it and empty fields (repo/rev on in-tree apps) would shift every later field
# left by one.
# ---------------------------------------------------------------------------
app_records() {
    printf '%s\n' "$PARSED" | awk -F'\t' '
        $1=="app" {
            if ($2=="name" && (name != "")) { flush(); }
            if ($2=="name") { name=$3; next }
            if ($2=="repo") { repo=$3; next }
            if ($2=="rev") { rev=$3; next }
            if ($2=="enabled") { enabled=$3; next }
            if ($2=="fragment") { fragment=$3; next }
            if ($2=="subdir") { subdir=$3; next }
            if ($2=="in-tree") { intree=$3; next }
        }
        END { flush() }
        function flush() {
            if (name == "") return
            printf "%s|%s|%s|%s|%s|%s|%s\n", name, repo, rev, (enabled==""?"true":enabled), (fragment==""?"manifest.json":fragment), subdir, (intree==""?"false":intree)
            name=""; repo=""; rev=""; enabled=""; fragment=""; subdir=""; intree=""
        }
    '
}

# Enabled app names, in image.toml order.
enabled_app_names() {
    app_records | awk -F'|' '$4=="true" { print $1 }'
}

if [[ $APPS_ONLY -eq 1 ]]; then
    # Nothing else is needed: no xous-core checkout, no filesystem changes.
    enabled_app_names
    exit 0
fi

# ---------------------------------------------------------------------------
# Warn (do not fail) if xous-core is at an unexpected revision.
# ---------------------------------------------------------------------------
if git -C "$XOUS_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    # Compare full SHAs: image.toml pins 40 hex chars, so resolving HEAD to a
    # short SHA here would never match and would always warn.
    have=$(git -C "$XOUS_DIR" rev-parse HEAD 2>/dev/null || echo "")
    # The pin may legitimately be a short SHA or a branch/tag name; resolve it
    # the same way so both sides are comparable.
    want=$(git -C "$XOUS_DIR" rev-parse --verify --quiet "${distro_rev}^{commit}" 2>/dev/null || echo "")
    if [[ -z "$want" ]]; then
        note "warning: image.toml pins '$distro_rev', which does not resolve in $XOUS_DIR"
        note "         (build anyway, but the patches may not apply)"
    elif [[ "$have" != "$want" ]]; then
        note "warning: xous-core is at ${have:0:9}, image.toml pins ${want:0:9}"
        note "         (build anyway, but mismatches usually fail to compile)"
    fi
else
    note "note: $XOUS_DIR is not a git checkout; skipping revision check"
fi

# ---------------------------------------------------------------------------
# Apply xous-core patches.
#
# Some apps need small changes to xous-core libraries (see patches/README.md).
# These are carried as git-format patches rather than as a fork, so that an
# unmodified upstream checkout can still be used. Each patch is applied only if
# it is not already present, which makes re-runs idempotent.
# ---------------------------------------------------------------------------
PATCH_DIR="$SCRIPT_DIR/patches"
if [[ -d "$PATCH_DIR" ]]; then
    for p in "$PATCH_DIR"/*.patch; do
        [[ -e "$p" ]] || continue
        base=$(basename "$p")
        # Already applied? `git apply --reverse --check` succeeds only if so.
        if git -C "$XOUS_DIR" apply --reverse --check "$p" >/dev/null 2>&1; then
            note "patch: $base (already applied)"
            continue
        fi
        if [[ $DRY_RUN -eq 1 ]]; then
            note "would apply patch: $base"
            continue
        fi
        if git -C "$XOUS_DIR" apply --check "$p" >/dev/null 2>&1; then
            git -C "$XOUS_DIR" apply "$p" || die "failed to apply $base"
            note "patch: $base (applied)"
        else
            # Either it conflicts with local edits, or the upstream code moved.
            die "cannot apply $base: it neither applies nor is already applied.\n       If xous-core changed upstream, rebase the patch (see patches/README.md)."
        fi
    done
fi


# ---------------------------------------------------------------------------
# Lift a single app's menu entry out of xous-core's shared apps/manifest.json.
#
# Usage: extract_shared_fragment <xous-core-dir> <app-name> <out-file>
#
# jq does the JSON work; python3 re-serialises so the output is stable
# (indent=4, no ASCII escaping, trailing newline) and therefore deterministic
# regardless of how upstream formats the file.
# ---------------------------------------------------------------------------
extract_shared_fragment() {
    local root="$1" name="$2" out="$3"
    local manifest="$root/apps/manifest.json"

    if [[ ! -f "$manifest" ]]; then
        die "no $manifest in the xous-core checkout (cannot build a fragment for '$name')"
    fi
    if ! jq -e --arg n "$name" 'has($n)' "$manifest" >/dev/null 2>&1; then
        die "'$name' has no entry in $manifest -- add it upstream, or pin a revision that has it"
    fi
    jq --arg n "$name" '{($n): .[$n]}' "$manifest" \
        | python3 -c 'import json,sys; d=json.load(sys.stdin); json.dump(d, sys.stdout, indent=4, ensure_ascii=False); sys.stdout.write("\n")' \
        > "$out" || die "failed to extract '$name' from $manifest"
}

# ---------------------------------------------------------------------------
# Vendor each app.
# ---------------------------------------------------------------------------
APPS_DIR="$XOUS_DIR/apps"
FRAG_DIR="$APPS_DIR/fragments"
mkdir -p "$FRAG_DIR"

enabled_names=()

# Parse the app table (see app_records above).
app_records > /tmp/.xous-sync-apps.$$ || die "failed to parse image.toml"

trap 'rm -f /tmp/.xous-sync-apps.$$' EXIT

while IFS='|' read -r name repo rev enabled fragment subdir intree; do
    [[ -n "$name" ]] || continue
    if [[ "$enabled" != "true" ]]; then
        note "skip: $name (disabled)"
        continue
    fi
    enabled_names+=("$name")

    # An `in-tree` app already ships inside the xous-core checkout (apps/<name>/),
    # so there is nothing to clone: it is a workspace member already, and its
    # source follows `xous-core-rev` like the rest of the tree. Cloning it would
    # be actively wrong -- the repo is xous-core itself, so `git clone` into
    # apps/<name>/ would nest a second workspace and cargo would abort with
    # "multiple workspace roots found in the same workspace".
    if [[ "$intree" == "true" ]]; then
        if [[ ! -f "$APPS_DIR/$name/Cargo.toml" ]]; then
            die "$name: in-tree app not found at apps/$name/ (check xous-core-rev)"
        fi
        note "in-tree: $name (from apps/$name/, follows xous-core-rev)"

        # Menu entry. Prefer a manifest in the app's own directory, else lift the
        # block out of xous-core's shared apps/manifest.json. There is no
        # hand-copied fallback: the shared manifest is always present at every
        # revision, so a local copy could only ever be a stale duplicate.
        frag_src="$APPS_DIR/$name/$fragment"
        if [[ -f "$frag_src" ]]; then
            if [[ $DRY_RUN -eq 1 ]]; then
                note "would install fragment: apps/$name/$fragment -> apps/fragments/$name.json"
            else
                cp "$frag_src" "$FRAG_DIR/$name.json"
                note "fragment: $name <- $fragment"
            fi
        else
            if [[ $DRY_RUN -eq 1 ]]; then
                note "would extract fragment for $name from apps/manifest.json"
            else
                extract_shared_fragment "$XOUS_DIR" "$name" "$FRAG_DIR/$name.json"
                note "fragment: $name <- apps/manifest.json"
            fi
        fi
        continue
    fi

    [[ -n "$repo" ]] || die "app '$name' has no repo"
    [[ -n "$rev" ]] || die "app '$name' has no rev"

    dest="$APPS_DIR/$name"
    if [[ ! -d "$dest/.git" ]]; then
        if [[ $DRY_RUN -eq 1 ]]; then
            note "would clone $name from $repo -> apps/$name"
            continue
        fi
        note "clone: $name <- $repo"
        rm -rf "$dest"
        git clone --quiet "$repo" "$dest" || die "clone failed for $name"
    fi

    if [[ $DRY_RUN -eq 0 ]]; then
        # Compare *resolved* commits, not names: `rev` may be a branch, tag or SHA,
        # and comparing "main" against a short SHA would always mismatch.
        git -C "$dest" fetch --quiet --all --tags || true
        want=$(git -C "$dest" rev-parse --verify --quiet "$rev^{commit}" 2>/dev/null || echo "")
        if [[ -z "$want" ]]; then
            die "$name: cannot resolve revision '$rev' after fetch (typo, or not fetched)"
        fi
        have=$(git -C "$dest" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null || echo "")
        if [[ "$have" != "$want" ]]; then
            note "checkout: $name -> $rev (${want:0:9})"
            if ! git -C "$dest" checkout --quiet --detach "$want" 2>/dev/null; then
                die "$name: cannot check out '$rev'"
            fi
        fi
    fi

    # Locate the manifest fragment, which may sit in a subdirectory.
    frag_src="$dest/$fragment"
    if [[ -n "$subdir" ]]; then
        frag_src="$dest/$subdir/$fragment"
    fi
    # Menu entry. Out-of-tree apps are expected to carry their own manifest; if
    # one is missing, say so plainly rather than papering over it with a local
    # copy -- a stale duplicate is harder to diagnose than an obvious warning.
    if [[ -f "$frag_src" ]]; then
        if [[ $DRY_RUN -eq 1 ]]; then
            note "would install fragment: apps/$name/$fragment -> apps/fragments/$name.json"
        else
            cp "$frag_src" "$FRAG_DIR/$name.json"
            note "fragment: $name <- $fragment"
        fi
    else
        note "warning: $name has no manifest.json in its repository; it will not appear in the app menu"
    fi
done < /tmp/.xous-sync-apps.$$

# ---------------------------------------------------------------------------
# Register the apps as workspace members.
#
# Cargo only builds crates that are members of the root workspace, so cloning an
# app into apps/<name>/ is not enough: it must also be listed in the `members`
# array of <xous-core>/Cargo.toml. We add a single line per app, marked with a
# trailing comment so it is obvious which entries this script owns, and so
# removing one again is safe.
#
# The edit is textual rather than a TOML round-trip: rewriting the file with a
# parser would reflow the entire manifest (comments, ordering, formatting) and
# produce a huge, unreviewable diff in a repository the user does not own.
# ---------------------------------------------------------------------------
CARGO_TOML="$XOUS_DIR/Cargo.toml"
MEMBER_MARK="# added by xous-distro-pakl"

# Is "apps/<name>" already a member (with or without our marker)?
has_member() {
    grep -qE "^[[:space:]]*\"apps/$1\"[[:space:]]*,[[:space:]]*($MEMBER_MARK)?[[:space:]]*$" "$CARGO_TOML"
}

add_member() {
    local name="$1"
    has_member "$name" && return 0
    # Insert after the "members = [" line so we never disturb the rest of the file.
    local tmp="$CARGO_TOML.sync.$$"
    awk -v entry="  \"apps/$name\", $MEMBER_MARK" '
        !done && /^members = \[/ { print; print entry; done=1; next }
        { print }
    ' "$CARGO_TOML" > "$tmp" || { rm -f "$tmp"; die "failed to edit $CARGO_TOML"; }
    mv "$tmp" "$CARGO_TOML"
}

remove_member() {
    local name="$1"
    has_member "$name" || return 0
    # Only remove entries this script added; a hand-written "apps/<name>," stays.
    local tmp="$CARGO_TOML.sync.$$"
    grep -vE "^[[:space:]]*\"apps/$name\"[[:space:]]*,[[:space:]]*$MEMBER_MARK[[:space:]]*$" "$CARGO_TOML" > "$tmp" \
        || { rm -f "$tmp"; die "failed to edit $CARGO_TOML"; }
    mv "$tmp" "$CARGO_TOML"
}

if [[ ! -f "$CARGO_TOML" ]]; then
    note "warning: no $CARGO_TOML; skipping workspace-member registration"
    note "         (apps will not build until they are listed in members)"
else
    [[ -f "$CARGO_TOML" ]] && grep -qE "^members = \[" "$CARGO_TOML" || \
        note "warning: $CARGO_TOML has no 'members = [' line; skipping registration"

    for name in "${enabled_names[@]:-}"; do
        [[ -n "$name" ]] || continue
        # Only register apps that are actually present and are a crate.
        if [[ ! -f "$APPS_DIR/$name/Cargo.toml" ]]; then
            note "warning: apps/$name has no Cargo.toml; not adding to workspace members"
            continue
        fi
        if has_member "$name"; then
            continue
        fi
        if [[ $DRY_RUN -eq 1 ]]; then
            note "would register workspace member: apps/$name"
        else
            add_member "$name"
            note "workspace member: apps/$name"
        fi
    done
fi

# ---------------------------------------------------------------------------
# Optional cleanup of vendored apps no longer in image.toml.
# ---------------------------------------------------------------------------
if [[ $CLEAN -eq 1 ]]; then
    shopt -s nullglob
    for d in "$APPS_DIR"/*/; do
        base=$(basename "$d")
        [[ "$base" == "fragments" ]] && continue
        [[ -d "$d/.git" ]] || continue
        keep=0
        for n in "${enabled_names[@]:-}"; do
            [[ "$n" == "$base" ]] && keep=1 && break
        done
        if [[ $keep -eq 0 ]]; then
            if [[ $DRY_RUN -eq 1 ]]; then
                note "would remove stale app: apps/$base"
            else
                note "remove stale app: apps/$base"
                rm -rf "$d"
                rm -f "$FRAG_DIR/$base.json"
                if [[ -f "$CARGO_TOML" ]] && has_member "$base"; then
                    remove_member "$base"
                    note "workspace member: apps/$base (removed)"
                fi
            fi
        fi
    done
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
if [[ $DRY_RUN -eq 1 ]]; then
    note "dry run complete"
else
    # Note: `distro_target` records the intended board but is NOT a command-line
    # argument -- `cargo xtask app-image` takes no target argument ("precursor" is
    # not one). Apps, however, ARE positional arguments, and omitting them builds
    # an image with no apps in it, so always pass the list from image.toml.
    note "done. build with:"
    [[ -n "$distro_target" ]] && note "target: $distro_target (from image.toml [distro])"
    note ""
    note "  cd $XOUS_DIR && cargo xtask app-image ${enabled_names[*]}"
    note ""
    note "(add -xip after 'app-image' for the XIP variant)"
fi
