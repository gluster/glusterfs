#!/bin/bash
# Usage: .github/ci/lint.sh <base-commit>
set -euo pipefail

base=$(git merge-base "$1" HEAD)
status=0

# One commit with a reference is enough for the whole PR.
ref='^\s*(fixes|updates)(:\s*|\s+)(gluster/glusterfs)?#[0-9]+'
if ! git log --no-merges --format=%B "$base..HEAD" | grep -iE "$ref" >/dev/null
then
    echo "error: no commit refers to an issue. Add a line with" \
        "'Fixes: #NNNN' or 'Updates: #NNNN' to the commit message."
    status=1
fi

# git-clang-format exits with 1 on differences as well as on failures.
rc=0
diff=$(git clang-format --diff "$base" HEAD -- '*.c' '*.h' ':!contrib') || rc=$?
if [[ $diff == "diff "* ]]; then
    echo "$diff"
    echo "error: code is not formatted. To fix, run:" \
        "git clang-format <base-commit>"
    status=1
elif [ $rc -ne 0 ]; then
    echo "error: git clang-format failed"
    status=1
fi

exit $status
