#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# An EC eager lock keeps the flushed fd alive until the idle timer expires.
# Closing an fd with OFD byte-range locks must release the brick locks
# promptly through the normal fd RELEASE path instead of after the timeout.

cleanup

TEST glusterd
TEST pidof glusterd

TEST $CLI volume create $V0 disperse 3 redundancy 1 $H0:$B0/${V0}{0..2}
TEST $CLI volume set $V0 performance.quick-read off
TEST $CLI volume set $V0 performance.write-behind off
TEST $CLI volume set $V0 performance.io-cache off
TEST $CLI volume set $V0 performance.stat-prefetch off
TEST $CLI volume set $V0 disperse.eager-lock on
TEST $CLI volume set $V0 disperse.eager-lock-timeout 5
TEST $CLI volume set $V0 disperse.other-eager-lock on
TEST $CLI volume set $V0 disperse.other-eager-lock-timeout 5
TEST $CLI volume start $V0

TEST $GFS --attribute-timeout=0 --entry-timeout=0 \
    --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "3" ec_child_up_count $V0 0

TEST touch $M0/simple
TEST touch $M0/dup
TEST build_tester $(dirname $0)/ec-eager-lock-flush.c -Wall -O2
TEST $(dirname $0)/ec-eager-lock-flush $M0/simple $M0/dup 2000 8000
cleanup_tester $(dirname $0)/ec-eager-lock-flush

cleanup
