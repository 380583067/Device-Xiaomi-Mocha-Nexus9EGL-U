#!/usr/bin/env bash
# Shared helpers for check.sh, install.sh and uninstall.sh.
#
# Sourced, never executed. It owns everything the three entry points used to
# duplicate: locating the Android tree, argument parsing, discovering the patch
# series in apply order, resolving the source project of a patch, and the
# category grouping from patches/categories.

pl_die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 2
}

pl_init() {
    export LC_ALL=C
    PL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
    PL_TOP="$(cd -- "$PL_ROOT/../../../.." && pwd)"

    if [[ ! -f "$PL_TOP/build/envsetup.sh" || ! -d "$PL_TOP/.repo" ]]; then
        pl_die "cannot locate the Android source root from $PL_ROOT"
    fi

    PL_CATEGORIES="$PL_ROOT/categories"
    PL_ONLY=""
    PL_CATEGORY=""
    PL_LIST=0
    PL_DRY_RUN=0
    PL_3WAY=0
}

pl_usage() {
    cat <<EOF
usage: $(basename "$0") [--only <repo path>] [--category <name>] [--list] [--dry-run]
                       [--3way]

  --only <repo path>  restrict the run to one source project,
                      e.g. --only frameworks/av
  --category <name>   restrict the run to one category from patches/categories,
                      e.g. --category display  (see --list for all of them)
  --list              print the series grouped by category, then exit
  --dry-run           report what would happen and change nothing
                      (check.sh is always dry; install/uninstall honour this)
  --3way              install/uninstall only: use git apply --3way so a patch
                      still applies after upstream moved the surrounding code
                      (merge conflicts are left in the worktree for inspection)
EOF
}

pl_parse_args() {
    while (( $# )); do
        case "$1" in
            --only)
                [[ -n "${2:-}" ]] || pl_die "--only needs a project path, e.g. --only frameworks/av"
                PL_ONLY="${2%/}"
                shift 2
                ;;
            --category)
                [[ -n "${2:-}" ]] || pl_die "--category needs a name, e.g. --category kernel"
                PL_CATEGORY="$2"
                shift 2
                ;;
            --list)
                PL_LIST=1
                shift
                ;;
            --dry-run)
                PL_DRY_RUN=1
                shift
                ;;
            --3way)
                PL_3WAY=1
                shift
                ;;
            -h|--help)
                pl_usage
                exit 0
                ;;
            *)
                pl_die "unknown argument: $1"
                ;;
        esac
    done
}

# Category of a patch. An entry naming the full patch path wins over a project
# prefix, so a single patch can be moved out of its project's default group.
pl_category_of() {
    local repo="$1" rel="${2:-}" category target

    if [[ -f "$PL_CATEGORIES" ]]; then
        # First pass: entries naming one exact patch file.
        while read -r category target; do
            [[ -z "$category" || "$category" == \#* ]] && continue
            [[ "$target" == *.patch ]] || continue
            if [[ -n "$rel" && "$rel" == "$target" ]]; then
                printf '%s\n' "$category"
                return
            fi
        done < "$PL_CATEGORIES"
        # Second pass: project path prefixes.
        while read -r category target; do
            [[ -z "$category" || "$category" == \#* ]] && continue
            [[ "$target" == *.patch ]] && continue
            if [[ "$repo" == "$target" || "$repo" == "$target"/* ]]; then
                printf '%s\n' "$category"
                return
            fi
        done < "$PL_CATEGORIES"
    fi
    printf 'other\n'
}

# Fill PL_PATCHES with the selected patches, sorted by path (apply order).
pl_collect() {
    local patch rel repo

    PL_PATCHES=()
    while IFS= read -r -d '' patch; do
        rel="${patch#"$PL_ROOT"/}"
        repo="${rel%/*}"
        if [[ -n "$PL_ONLY" && "$repo" != "$PL_ONLY" ]]; then
            continue
        fi
        if [[ -n "$PL_CATEGORY" && "$(pl_category_of "$repo" "$rel")" != "$PL_CATEGORY" ]]; then
            continue
        fi
        PL_PATCHES+=("$patch")
    done < <(find "$PL_ROOT" -type f -name '*.patch' -print0 | sort -z)

    if (( ${#PL_PATCHES[@]} == 0 )); then
        local scope=""
        [[ -n "$PL_ONLY" ]] && scope+=" for $PL_ONLY"
        [[ -n "$PL_CATEGORY" ]] && scope+=" in category $PL_CATEGORY"
        pl_die "no .patch files found under $PL_ROOT$scope"
    fi
}

pl_list() {
    local patch rel repo category current=""
    # Grouped by category so the output doubles as the series documentation;
    # inside a category the patches stay in apply order.
    local -A by_category=()
    for patch in "${PL_PATCHES[@]}"; do
        rel="${patch#"$PL_ROOT"/}"
        repo="${rel%/*}"
        category="$(pl_category_of "$repo" "$rel")"
        by_category[$category]+="$rel"$'\n'
    done
    for category in $(printf '%s\n' "${!by_category[@]}" | sort); do
        printf '%s:\n' "$category"
        printf '%s' "${by_category[$category]}" | sed 's/^/  /'
    done
}

# Relative path of a patch inside patches/, used in all status messages.
pl_display() {
    printf '%s\n' "${1#"$PL_ROOT"/}"
}

# Absolute path of the source project a patch applies to.
pl_repo_path() {
    local rel="${1#"$PL_ROOT"/}"
    printf '%s/%s\n' "$PL_TOP" "${rel%/*}"
}

# Validate that the patch really lives at the root of its own Git project.
pl_verify_repo() {
    local patch="$1" repo actual expected

    repo="$(pl_repo_path "$patch")"
    if [[ ! -d "$repo" ]]; then
        printf 'ERROR: missing Git project for %s (%s)\n' "$(pl_display "$patch")" "$repo" >&2
        return 1
    fi
    actual="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null || true)"
    expected="$(cd -- "$repo" && pwd -P)"
    if [[ -z "$actual" || "$actual" != "$expected" ]]; then
        printf 'ERROR: %s is not at a Git project root (%s)\n' "$(pl_display "$patch")" "$repo" >&2
        return 1
    fi
}

# True when the change is already in the worktree.
#
# Two cases:
#   1. uncommitted: the patch reverse-applies cleanly against the worktree;
#   2. committed: the change is in the project history (the scripts may be
#      run on a tree where the series was applied as commits, and later
#      commits touching the same regions break reverse context matching).
#      Fall back to a git patch-id match against recent commits, which is
#      insensitive to the surrounding context.
pl_is_applied() {
    local patch="$1" repo pid commit
    repo="$(pl_repo_path "$patch")"
    if git -C "$repo" apply --reverse --check "$patch" >/dev/null 2>&1; then
        return 0
    fi
    # Current file contents take precedence over historical patch-id matches.
    # A patch reversed by uninstall.sh may still exist as a commit in HEAD;
    # treating that history as installed would make install.sh skip it forever.
    if git -C "$repo" apply --check "$patch" >/dev/null 2>&1; then
        return 1
    fi
    # Same check with zero context: a later patch in the same series may have
    # rewritten the lines around the change without touching the change itself.
    if git -C "$repo" apply --reverse --check -C0 "$patch" >/dev/null 2>&1; then
        return 0
    fi
    # Fallback 1: every added line of the patch is already present in the
    # worktree. Reverse-apply cannot be used when a later patch in the same
    # series rewrote the surrounding lines, which is common for the display and
    # BPF series where several patches touch one function.
    if pl_added_lines_present "$patch"; then
        return 0
    fi
    pid="$(git patch-id --stable < "$patch" 2>/dev/null | cut -d' ' -f1)"
    [[ -n "$pid" ]] || return 1
    # 200 rather than 40: the device tree itself carries dozens of patch-archive
    # commits, and a project's own series can sit well below the tip.
    for commit in $(git -C "$repo" rev-list -200 HEAD 2>/dev/null); do
        if git -C "$repo" diff-tree -p "$commit" 2>/dev/null \
                | git patch-id --stable 2>/dev/null \
                | awk '{print $1}' | grep -qx "$pid"; then
            return 0
        fi
    done
    return 1
}

# True when every non-empty added line of a patch already appears in the file it
# targets. Used as a fallback for pl_is_applied when reverse-apply is defeated by
# a later patch that rewrote the same region.
pl_added_lines_present() {
    local patch="$1" repo file line missing=0 seen=0
    repo="$(pl_repo_path "$patch")"

    while IFS= read -r file; do
        local target="$repo/$file"
        [[ -f "$target" ]] || return 1
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            seen=$((seen + 1))
            grep -qF -- "$line" "$target" || { missing=$((missing + 1)); }
        done < <(awk -v want="$file" '
            /^\+\+\+ b\// { cur = substr($0, 7); next }
            cur == want && /^\+/ && !/^\+\+\+/ { print substr($0, 2) }
        ' "$patch")
    done < <(sed -n 's|^+++ b/||p' "$patch" | sort -u)

    # A removal-only patch adds nothing, so fall back to the removed lines: if
    # none of them is still in the file the change has been applied.
    if (( seen == 0 )); then
        local removed=0
        while IFS= read -r file; do
            local target="$repo/$file"
            [[ -f "$target" ]] || return 1
            while IFS= read -r line; do
                [[ -z "$line" ]] && continue
                removed=$((removed + 1))
                grep -qF -- "$line" "$target" && return 1
            done < <(awk -v want="$file" '
                /^\+\+\+ b\// { cur = substr($0, 7); next }
                cur == want && /^-/ && !/^---/ { print substr($0, 2) }
            ' "$patch")
        done < <(sed -n 's|^+++ b/||p' "$patch" | sort -u)
        (( removed > 0 )) && return 0
        return 1
    fi
    (( missing == 0 ))
}

# True when the change applies cleanly to the current worktree.
pl_applies() {
    git -C "$(pl_repo_path "$1")" apply --check "$1" >/dev/null 2>&1
}

# Per-category patch counts for the selection, one line each, stable order.
pl_category_summary() {
    local patch rel repo category
    local -A counts=()
    for patch in "${PL_PATCHES[@]}"; do
        rel="${patch#"$PL_ROOT"/}"
        repo="${rel%/*}"
        category="$(pl_category_of "$repo" "$rel")"
        counts[$category]=$(( ${counts[$category]:-0} + 1 ))
    done
    local category_name
    for category_name in $(printf '%s\n' "${!counts[@]}" | sort); do
        printf '  %-8s %d\n' "$category_name" "${counts[$category_name]}"
    done
}

# What has to be rebuilt after touching each category. Only the categories that
# are actually in the current selection are printed, so `--category kernel`
# does not tell the user to rebuild the whole tree.
pl_rebuild_hint() {
    local patch rel repo category
    # Keep the keys in sync with patches/categories; anything unknown falls back
    # to a full OTA build.
    local -A hints=(
        [av]="m -j16 libstagefright libcodec2_vndk   # or a full OTA for the APEX copy"
        [codec]="m -j16 libstagefright_soft_avcdec libcodec2_soft_avcdec"
        [display]="m -j16 surfaceflinger libui libEGL   # RenderEngine lives inside surfaceflinger"
        [wifi]="m -j16 libwifi-hal-bcm android.hardware.wifi-service"
        [bluetooth]="m -j16 libbluetooth"
        [bpf]="m -j16 netd libnetd_client   # plus a full OTA for the APEX modules"
        [fm]="m -j16 FMRadio"
        [usb]="m -j16 adbd   # adbd lives in system/apex/com.android.adbd.apex"
        [runtime]="m -j16 libcrypto   # art changes need a full OTA"
        [build]="m bacon -j11   # build-system edits only take effect on a full build"
        [memory]="m -j16 lmkd"
        [other]="m bacon -j11"
    )
    local -A wanted=()
    for patch in "${PL_PATCHES[@]}"; do
        rel="${patch#"$PL_ROOT"/}"
        repo="${rel%/*}"
        wanted["$(pl_category_of "$repo" "$rel")"]=1
    done

    local printed=0 category_name
    for category_name in $(printf '%s\n' "${!wanted[@]}" | sort); do
        if (( printed == 0 )); then
            printf '\nRebuild what these categories touch:\n'
            printed=1
        fi
        printf '  %-8s %s\n' "$category_name" "${hints[$category_name]:-${hints[other]}}"
    done
    (( printed )) && printf '\n'
}
