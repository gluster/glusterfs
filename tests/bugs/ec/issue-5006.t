#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# Shrinking an EC file and extending it again must read back zeros.

function path_truncate {
    python3 -c 'import os,sys; os.truncate(sys.argv[1], int(sys.argv[2]))' $1 $2
}

function fd_truncate {
    python3 -c 'import os,sys; fd = os.open(sys.argv[1], os.O_WRONLY); os.ftruncate(fd, int(sys.argv[2]))' $1 $2
}

# usage: stale_bytes <file> <shrunk size>
function stale_bytes {
    tail -c +$(($2 + 1)) $1 | tr -d '\0' | wc -c
}

#Tests run by the loops below, on top of the textual count
TESTS_EXPECTED_IN_LOOP=125

cleanup

TEST glusterd
TEST pidof glusterd

# <bricks> <redundancy>
for layout in "3 1" "6 2"; do
    set -- $layout
    bricks=$1
    redundancy=$2
    stripe=$((512 * (bricks - redundancy)))

    TEST $CLI volume create $V0 disperse $bricks redundancy $redundancy $(eval echo $H0:$B0/${V0}-$bricks-{1..$bricks})
    TEST $CLI volume start $V0
    TEST $GFS --volfile-id=$V0 --volfile-server=$H0 $M0
    EXPECT_WITHIN $CHILD_UP_TIMEOUT "$bricks" ec_child_up_count $V0 0

    for size in 1 511 512 513 $stripe $((stripe + 512)); do
        for how in path_truncate fd_truncate; do
            f=$M0/$how-$size
            TEST eval "head -c $((2 * stripe)) /dev/zero | tr '\0' A > $f"
            TEST $how $f $size
            TEST $how $f $((2 * stripe))
        done
    done

    # Remount so reads are not served from the client's page cache.
    EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0
    TEST $GFS --volfile-id=$V0 --volfile-server=$H0 $M0
    EXPECT_WITHIN $CHILD_UP_TIMEOUT "$bricks" ec_child_up_count $V0 0

    for size in 1 511 512 513 $stripe $((stripe + 512)); do
        for how in path_truncate fd_truncate; do
            EXPECT "^$((2 * stripe))$" stat -c %s $M0/$how-$size
            EXPECT "^0$" stale_bytes $M0/$how-$size $size
        done
    done

    EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0
    TEST $CLI volume stop $V0
    TEST $CLI volume delete $V0
done

cleanup
