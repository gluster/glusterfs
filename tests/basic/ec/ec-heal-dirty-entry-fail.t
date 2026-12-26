#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# A directory name heal must not erase trusted.ec.dirty when scanning a brick
# fails, otherwise the missing entries are never retried.

TESTS_EXPECTED_IN_LOOP=6

cleanup

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 disperse 3 redundancy 1 $H0:$B0/${V0}{0,1,2}
TEST $CLI volume heal $V0 disable
TEST $CLI volume start $V0

TEST $GFS --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "3" ec_child_up_count $V0 0
TEST mkdir $M0/d
TEST touch $M0/d/a
EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0

TEST $CLI volume stop $V0
for i in 0 1 2; do
    TEST_IN_LOOP setfattr -n trusted.ec.dirty \
        -v 0x00000000000000010000000000000001 $B0/${V0}$i/d
done

# Fail readdir on the bricks so syncop_dir_scan() fails in ec_heal_names().
TEST $CLI volume set $V0 debug.error-gen posix
TEST $CLI volume set $V0 debug.error-fops readdir
TEST $CLI volume set $V0 debug.error-number EIO
TEST $CLI volume set $V0 debug.error-failure 100
TEST $CLI volume start $V0

TEST $GFS --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "3" ec_child_up_count $V0 0

TEST ! getfattr -n trusted.ec.heal $M0/d

# The data dirty word must remain set so a later heal retries the entries
# (the metadata dirty word is handled by the separate metadata heal).
for i in 0 1 2; do
    dirty=$(get_hex_xattr trusted.ec.dirty $B0/${V0}$i/d)
    EXPECT_WITHIN_TEST_IN_LOOP $HEAL_TIMEOUT "^0000000000000001" echo "$dirty"
done

cleanup
