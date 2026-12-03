#!/bin/bash

# A layout fix of a directory that already has a hash range on every brick
# must leave each range on the brick that holds it.
#
# With two bricks the two ranges together are the whole 32-bit hash space, so
# the ranges on disk overlap the newly computed ranges, or their swap, by 2^32.
# dht_selfheal_layout_maximize_overlap() has to count that overlap as 2^32,
# not as 0, to see that the layout on disk is the one to keep. The function is
# called when all bricks have the same size, as the bricks of this test do.
#
# A layout fix is carried out on such a directory when the layout the client
# holds carries another commit hash than the bricks. Here that client is a
# mount that looked the directories up after the first rebalance and does not
# look them up again: a second rebalance gives the bricks a new commit hash.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

cleanup;

# The hash range (start and stop) of each directory on one brick
function ranges_on_brick {
        local d
        local ranges=""
        for d in $1/dir{1..8}; do
                ranges="$ranges$(dht_get_layout $d | cut -c19-34),"
        done
        echo $ranges
}

# The commit hash of each directory on one brick
function hashes_on_brick {
        local d
        local hashes=""
        for d in $1/dir{1..8}; do
                hashes="$hashes$(dht_get_layout $d | cut -c3-10),"
        done
        echo $hashes
}

# What a rebalance process sends for each directory
function fix_layout_of_dirs {
        local d
        for d in $1/dir{1..8}; do
                setfattr -n distribute.fix.layout -v "yes" $d || return 1
        done
}

TEST glusterd
TEST pidof glusterd

TEST $CLI volume create $V0 $H0:$B0/${V0}1
TEST $CLI volume start $V0

TEST glusterfs -s $H0 --volfile-id=$V0 $M0
TEST mkdir $M0/dir{1..8}
EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0

TEST $CLI volume add-brick $V0 $H0:$B0/${V0}2
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "2" online_brick_count

#The first rebalance gives every directory a range on each brick
TEST $CLI volume rebalance $V0 start
EXPECT_WITHIN $REBALANCE_TIMEOUT "completed" rebalance_status_field $V0

#This mount looks each directory up once and keeps the layout it was given
TEST glusterfs --entry-timeout=3600 --attribute-timeout=3600 -s $H0 --volfile-id=$V0 $M1
TEST stat $M1/dir{1..8}

brick1_ranges=$(ranges_on_brick $B0/${V0}1)
brick2_ranges=$(ranges_on_brick $B0/${V0}2)
brick1_hashes=$(hashes_on_brick $B0/${V0}1)
TEST [ "$brick1_ranges" != "$brick2_ranges" ]

#The second rebalance moves no range and gives the bricks a new commit hash
TEST $CLI volume rebalance $V0 start
EXPECT_WITHIN $REBALANCE_TIMEOUT "completed" rebalance_status_field $V0
EXPECT_NOT "$brick1_hashes" hashes_on_brick $B0/${V0}1

#The layouts of the mount are older than the bricks' now: its fix is let through
TEST fix_layout_of_dirs $M1

EXPECT "$brick1_ranges" ranges_on_brick $B0/${V0}1
EXPECT "$brick2_ranges" ranges_on_brick $B0/${V0}2

cleanup
