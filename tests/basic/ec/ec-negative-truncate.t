#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# Negative truncate/ftruncate lengths through GFAPI must fail with EINVAL
# and leave the file size and contents unchanged.

cleanup

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 disperse 3 redundancy 1 $H0:$B0/${V0}{0..2}
EXPECT 'Created' volinfo_field $V0 'Status'
TEST $CLI volume set $V0 performance.write-behind off
TEST $CLI volume set $V0 performance.quick-read off
TEST $CLI volume set $V0 performance.io-cache off
TEST $CLI volume set $V0 performance.stat-prefetch off
TEST $CLI volume start $V0
EXPECT_WITHIN $PROCESS_UP_TIMEOUT 'Started' volinfo_field $V0 'Status'

TEST $GFS --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "3" ec_child_up_count $V0 0

logdir=$(gluster --print-logdir)
TEST build_tester $(dirname $0)/ec-negative-truncate.c -lgfapi
TEST ./$(dirname $0)/ec-negative-truncate $H0 $V0 \
    $logdir/ec-negative-truncate.log
cleanup_tester $(dirname $0)/ec-negative-truncate

cleanup
