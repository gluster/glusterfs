#!/bin/bash
set -euo pipefail

cd "$GITHUB_WORKSPACE"

tests=$(./run-tests.sh -l | awk -v n="$SHARDS" -v i="$SHARD" 'NR % n == i')
[ -n "$tests" ] || exit 0

status=0
./run-tests.sh -c -h $tests 2>&1 | tee regression.log || status=$?

declare -A seen
for core in /*.core; do
    [ -e "$core" ] || continue
    program=$(gdb -batch -ex 'info proc' -c "$core" 2>/dev/null | sed -n "s/^exe = '\(.*\)'$/\1/p") || true
    if [ -z "$program" ] || [ ! -f "$program" ]; then
        exe=${core##*/}
        exe=${exe%-*.core}
        exe=${exe//!//}
        if [ -f "$exe" ]; then
            program=$exe
        fi
    fi
    key=${program:-$core}
    [ -z "${seen[$key]:-}" ] || continue
    seen[$key]=1
    echo "=== $core ($key)"
    if [ -n "$program" ] && [ -f "$program" ]; then
        gdb -batch -ex 'thread apply all bt' "$program" "$core" || true
    else
        gdb -batch -ex 'thread apply all bt' -c "$core" || true
    fi
done 2>&1 | tee -a regression.log

if compgen -G "/*.core" > /dev/null; then status=1; fi

exit $status
