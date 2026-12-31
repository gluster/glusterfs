#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# This test checks that listing a directory returns the current size of a file
# that is being modified, even if the size on the bricks is not updated yet
# because the eager lock is still held.

cleanup

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 disperse 3 redundancy 1 $H0:$B0/${V0}{0..2}
TEST $CLI volume set $V0 disperse.eager-lock-timeout 60
# write-behind drops the attributes of files that have writes in progress.
TEST $CLI volume set $V0 performance.write-behind off
TEST $CLI volume start $V0

# $GFS disables attribute caching, which hides the sizes returned by readdirp.
TEST glusterfs --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "3" ec_child_up_count $V0 0

TEST mkdir $M0/d
TEST build_tester $(dirname $0)/ec-readdirp-size.c
TEST ./$(dirname $0)/ec-readdirp-size $M0/d
cleanup_tester $(dirname $0)/ec-readdirp-size

EXPECT "100" stat -c %s $M0/d/file

cleanup
