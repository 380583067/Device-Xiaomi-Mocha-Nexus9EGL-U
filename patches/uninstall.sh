#!/usr/bin/env bash
# Reverse only this patch series, nothing else.
#
# Descending path order removes later patches first, so a patch that depends on
# an earlier one is undone before its base. It never runs git checkout or git
# clean, so local work outside the series is preserved.
# --category display --dry-run previews the A16 platform display selection.
# Device/kernel/vendor commits are outside this removable patch series.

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

undone=()
uninstall_failed=0
dry_count=0

for ((i=${#PL_PATCHES[@]} - 1; i >= 0; i--)); do
    patch="${PL_PATCHES[$i]}"
    relative_patch="$(pl_display "$patch")"

    if ! pl_verify_repo "$patch"; then
        uninstall_failed=1
        break
    fi

    # Dry run mirrors the real classification: only a change that lives in the
    # worktree can be reversed, one that is committed needs a git revert.
    if (( PL_DRY_RUN )); then
        if git -C "$(pl_repo_path "$patch")" apply --reverse --check "$patch" >/dev/null 2>&1; then
            printf 'WOULD REVERSE %s\n' "$relative_patch"
            dry_count=$((dry_count + 1))
        elif pl_is_applied "$patch"; then
            printf 'WOULD SKIP    %s (committed in project history)\n' "$relative_patch"
        elif pl_applies "$patch"; then
            printf 'WOULD SKIP    %s (not applied)\n' "$relative_patch"
        else
            # A conflict is not evidence that a patch is absent. Report the
            # same failure the real run would report, without editing files.
            printf 'CONFLICT      %s (cannot determine patch state)\n' "$relative_patch" >&2
            uninstall_failed=1
        fi
        continue
    fi

    if pl_is_applied "$patch"; then
        reverse_args=(--reverse)
        (( PL_3WAY )) && reverse_args+=(--3way)
        if git -C "$(pl_repo_path "$patch")" apply "${reverse_args[@]}" "$patch"; then
            printf 'REVERSED %s\n' "$relative_patch"
            undone+=("$patch")
        else
            # pl_is_applied matched the change by git patch-id: it lives in
            # the project history as a commit, which a worktree reverse-apply
            # cannot undo. Leave it alone instead of failing the whole run.
            printf 'SKIP     %s (committed in project history; revert the commit instead)\n' "$relative_patch"
        fi
    elif pl_applies "$patch"; then
        printf 'SKIP     %s (not applied)\n' "$relative_patch"
    else
        printf 'ERROR: cannot safely determine or reverse patch state: %s\n' "$relative_patch" >&2
        uninstall_failed=1
        break
    fi
done

if (( PL_DRY_RUN )); then
    printf '\nDry run: %d patch(es) would be reversed. Nothing was changed.\n' "$dry_count"
    exit "$uninstall_failed"
fi

if (( uninstall_failed != 0 )); then
    # Restore only what this invocation reversed, preserving unrelated staged
    # and unstaged work in every source repository.
    for ((i=${#undone[@]} - 1; i >= 0; i--)); do
        patch="${undone[$i]}"
        if ! git -C "$(pl_repo_path "$patch")" apply "$patch"; then
            printf 'ERROR: rollback failed for %s; inspect that repository before continuing.\n' \
                "$(pl_display "$patch")" >&2
        fi
    done
    exit 1
fi

printf '\nPatch removal complete. Unrelated source changes were left untouched.\n'
pl_rebuild_hint
