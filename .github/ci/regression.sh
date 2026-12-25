#!/bin/bash
set -euo pipefail

cd "$GITHUB_WORKSPACE"

tests=$(./run-tests.sh -l | awk -v n="$SHARDS" -v i="$SHARD" 'NR % n == i')

status=0
./run-tests.sh -c -h $tests 2>&1 | tee regression.log || status=$?

declare -A seen
for core in /*.core; do
    [ -e "$core" ] || continue
    program=${core%-*.core}
    [ -z "${seen[$program]:-}" ] || continue
    seen[$program]=1
    echo "=== $core"
    gdb -batch -ex 'thread apply all bt' -c "$core"
done 2>&1 | tee -a regression.log

if compgen -G "/*.core" > /dev/null; then status=1; fi

exit $status
