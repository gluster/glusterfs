#!/bin/bash

# A directory marked dirty must stay dirty until it is recomputed, and it
# must be possible to recompute it any number of times.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc
. $(dirname $0)/../../fileio.rc

function quota_crawl_count {
    ps auxww | grep client_per_brick | grep -v grep | wc -l
}

function dirty_flag {
    get_hex_xattr trusted.glusterfs.quota.dirty $1
}

function size_hex {
    get_hex_xattr trusted.glusterfs.quota.size $1
}

# size in bytes is the first 64 bits of the size xattr
function size_at_least {
    local hex=$(size_hex $1)
    [ $((16#${hex:0:16})) -ge $2 ] && echo "Y" || echo "N"
}

function size_below {
    local hex=$(size_hex $1)
    [ $((16#${hex:0:16})) -lt $2 ] && echo "Y" || echo "N"
}

cleanup;

TESTS_EXPECTED_IN_LOOP=7

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 $H0:$B0/$V0
TEST $CLI volume start $V0
TEST $CLI volume quota $V0 enable

# the crawl started by "quota enable" must not look up our directories
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "0" quota_crawl_count

# Long timeouts: the writes and the unlink below must not send a lookup of
# the dirty directory to the brick, as that would recompute it.
TEST glusterfs --entry-timeout=600 --attribute-timeout=600 \
    --volfile-server=$H0 --volfile-id=$V0 $M0

TEST mkdir -p $M0/d1/d2
TEST dd if=/dev/zero of=$M0/d1/d2/f1 bs=1M count=1
TEST dd if=/dev/zero of=$M0/d1/d2/f2 bs=1M count=1
EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "Y" size_at_least $B0/$V0/d1 2097152
EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "3000" dirty_flag $B0/$V0/d1/d2

# A write under a dirty directory must leave it dirty. d1 is updated after
# d2, so once d1 has the new size the transaction is done with d2.
TEST fd=$(fd_available)
TEST fd_open $fd "rw" $M0/d1/d2/f1
TEST setfattr -n trusted.glusterfs.quota.dirty -v 0x3100 $B0/$V0/d1/d2
TEST "dd if=/dev/zero bs=1M count=3 >&$fd"
TEST fd_close $fd
EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "Y" size_at_least $B0/$V0/d1 4194304
EXPECT "3100" dirty_flag $B0/$V0/d1/d2

# Same for an unlink
TEST setfattr -n trusted.glusterfs.quota.dirty -v 0x3100 $B0/$V0/d1/d2
TEST rm -f $M0/d1/d2/f2
EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "Y" size_below $B0/$V0/d1 4194304
EXPECT "3100" dirty_flag $B0/$V0/d1/d2

# Repair the same directory twice without restarting the brick. The size is
# broken too, so that only a real recompute can restore it. Each lookup comes
# from a fresh mount, so that it reaches the brick.
good_size=$(size_hex $B0/$V0/d1/d2)
bad_size=0x000000000000000000000000000000010000000000000001

for i in 1 2; do
    TEST setfattr -n trusted.glusterfs.quota.dirty -v 0x3100 $B0/$V0/d1/d2
    TEST setfattr -n trusted.glusterfs.quota.size.1 -v $bad_size $B0/$V0/d1/d2
    TEST $GFS --volfile-server=$H0 --volfile-id=$V0 $M1
    TEST stat $M1/d1/d2
    EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "$good_size" size_hex $B0/$V0/d1/d2
    EXPECT_WITHIN $MARKER_UPDATE_TIMEOUT "3000" dirty_flag $B0/$V0/d1/d2
    EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M1
done

cleanup;
