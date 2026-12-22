#!/bin/bash
set -euo pipefail

export PATH=/build/install/sbin:$PATH
B=/build/export
M=/mnt/glusterfs
V=patchy
H=$(hostname)
POSIX=$GITHUB_WORKSPACE/acceptance-tests/tools/posix-compliance-latest

(cd "$POSIX" && autoreconf -ifs && ./configure --quiet && make pjdfstest)

mkdir -p "$B" "$M"
glusterd
gluster --mode=script volume create $V replica 3 "$H:$B/brick"{1..6} force
gluster --mode=script volume start $V
gluster --mode=script volume set $V performance.write-behind off
glusterfs -s "$H" --volfile-id $V "$M"
mountpoint "$M"

cd "$M"
dbench -s -t 60 10 > /tmp/dbench.log 2>&1 &
dbench_pid=$!
prove -q -r "$POSIX/tests" &
posix_pid=$!

status=0
wait $dbench_pid || { cat /tmp/dbench.log; status=1; }
wait $posix_pid || status=1
exit $status
