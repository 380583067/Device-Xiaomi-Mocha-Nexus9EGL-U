#!/usr/bin/env bash
# Apply the patch series after a repo sync.
#
# The series is preflighted with check.sh first; if anything conflicts nothing
# is installed. Patches are applied in sorted path order so a dependent patch
# sees the changes it builds on. If one fails mid-way, only the patches applied
# by this run are reversed, so pre-existing local work is preserved.
# Use --category display --dry-run to preview the A16 display patch selection.
# Source-project history alone must not suppress reinstalling an undone patch;
# pl_is_applied checks forward applicability before its historical fallbacks.

set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/patchlib.sh
. "$SCRIPT_DIR/lib/patchlib.sh"

pl_init
pl_parse_args "$@"
pl_collect

if (( PL_LIST )); then
    pl_list
    exit 0
fi

preflight_args=()
[[ -n "$PL_ONLY" ]] && preflight_args+=(--only "$PL_ONLY")
[[ -n "$PL_CATEGORY" ]] && preflight_args+=(--category "$PL_CATEGORY")

if ! "$SCRIPT_DIR/check.sh" "${preflight_args[@]}"; then
    echo "ERROR: patch preflight failed; no patches were installed." >&2
    exit 1
fi

if (( PL_DRY_RUN )); then
    pending=0
    for patch in "${PL_PATCHES[@]}"; do
        pl_is_applied "$patch" && continue
        printf 'WOULD APPLY %s\n' "$(pl_display "$patch")"
        pending=$((pending + 1))
    done
    printf '\nDry run: %d of %d patch(es) would be applied. Nothing was changed.\n' \
        "$pending" "${#PL_PATCHES[@]}"
    exit 0
fi

applied=()
install_failed=0

for patch in "${PL_PATCHES[@]}"; do
    relative_patch="$(pl_display "$patch")"

    if ! pl_verify_repo "$patch"; then
        install_failed=1
        break
    fi

    if pl_is_applied "$patch"; then
        printf 'SKIP     %s (already applied)\n' "$relative_patch"
        continue
    fi

    apply_args=()
    if ! pl_applies "$patch"; then
        if (( PL_3WAY && PL_DRY_RUN == 0 )); then
            apply_args=(--3way)
        else
            printf 'ERROR: patch no longer applies: %s\n' "$relative_patch" >&2
            printf '       a repo sync probably moved the surrounding code; retry with --3way\n' >&2
            install_failed=1
            break
        fi
    fi

    if git -C "$(pl_repo_path "$patch")" apply "${apply_args[@]}" "$patch"; then
        printf 'APPLIED  %s\n' "$relative_patch"
        applied+=("$patch")
        # Only call an installation complete if this invocation can undo it.
        # Put it in the rollback list before checking so a failed verification
        # restores every source edit made by this invocation, including this one.
        if ! git -C "$(pl_repo_path "$patch")" apply --reverse --check "$patch"; then
            printf 'ERROR: installed patch is not reversibly applied: %s\n' "$relative_patch" >&2
            install_failed=1
            break
        fi
    else
        printf 'ERROR: failed to apply: %s\n' "$relative_patch" >&2
        install_failed=1
        break
    fi
done

if (( install_failed != 0 )); then
    # Roll back only what this invocation installed, in reverse order. This
    # preserves all pre-existing edits in the source repositories.
    for ((i=${#applied[@]} - 1; i >= 0; i--)); do
        patch="${applied[$i]}"
        if ! git -C "$(pl_repo_path "$patch")" apply --reverse "$patch"; then
            printf 'ERROR: rollback failed for %s; inspect that repository before continuing.\n' \
                "$(pl_display "$patch")" >&2
        fi
    done
    exit 1
fi

printf '\nPatch installation complete: %d applied, %d already present.\n' \
    "${#applied[@]}" "$(( ${#PL_PATCHES[@]} - ${#applied[@]} ))"
pl_rebuild_hint
