#!/bin/bash

# discard, zerofill and fallocate modify an object just like writev does, so
# bit-rot-stub has to version them. Otherwise the scrubber takes the signature
# of the old contents as current and marks a healthy object as bad.
# https://github.com/gluster/glusterfs/issues/4852

. $(dirname $0)/../include.rc
. $(dirname $0)/../volume.rc

SCRIPT_TIMEOUT=600
TESTS_EXPECTED_IN_LOOP=72

# The signer is rate limited to 128KB/s, hence the small files and the time
# allowed for signing.
SIGN_TIMEOUT=120

FOPS_SOURCE=$(dirname $0)/br-stub-discard.c
FOPS_EXEC=$(dirname $0)/br-stub-discard

function signature_of {
        getfattr -n trusted.bit-rot.signature -e hex $1 2>/dev/null |
                sed -n 's/^trusted.bit-rot.signature=//p'
}

# The signature ends with the SHA256 of the signed contents.
function signature_matches {
        local sig=$(signature_of $1)
        local sum=$(sha256sum $1 | awk '{print $1}')

        [ -n "$sig" ] && [ "${sig: -64}" = "$sum" ] && echo "Y" || echo "N"
}

# $2 is the signature the object had before it was modified
function resigned {
        [ "$(signature_of $1)" != "$2" ] && signature_matches $1 || echo "N"
}

function is_bad {
        getfattr -n trusted.bit-rot.bad-file $1 >/dev/null 2>&1 &&
                echo "Y" || echo "N"
}

# Logged once a scrub is over and the scrubber accepts the next one. The time
# in "scrub status" cannot be used: it changes while the scrub is still running.
function scrubs_completed {
        grep -c "br_fsscan_activate.*Scrubbing is rescheduled" \
                $(gluster --print-logdir)/scrub.log 2>/dev/null
}

function scrubbed_since {
        [ "$(scrubs_completed)" != "$1" ] && echo "Y" || echo "N"
}

function scrub_and_wait {
        local before=$(scrubs_completed)

        TEST_IN_LOOP $CLI volume bitrot $V0 scrub ondemand
        EXPECT_WITHIN_TEST_IN_LOOP $PROCESS_UP_TIMEOUT "Y" scrubbed_since $before
}

# Files must be written after the initial crawl of bitd, so that they are signed
# on release, as in a running system, and not picked up by the crawler.
function crawls_completed {
        grep -c "br_oneshot_signer.*Completed crawling" \
                $(gluster --print-logdir)/bitd.log 2>/dev/null
}

function crawled_since {
        [ "$(crawls_completed)" != "$1" ] && echo "Y" || echo "N"
}

function fops {
        $FOPS_EXEC $H0 $V0 $(gluster --print-logdir)/br-stub-discard.log "$@"
}

cleanup;

TEST glusterd
TEST pidof glusterd

TEST $CLI volume create $V0 $H0:$B0/${V0}0
# have an open() on the mount or through gfapi reach the brick right away
TEST $CLI volume set $V0 performance.open-behind off
TEST $CLI volume start $V0

crawls=$(crawls_completed)
TEST $CLI volume bitrot $V0 enable
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" get_bitd_count
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" crawled_since "$crawls"
TEST $CLI volume bitrot $V0 signing-time 3
TEST $CLI volume bitrot $V0 scrub-throttle aggressive

TEST $GFS --volfile-server=$H0 --volfile-id=$V0 $M0

TEST build_tester $FOPS_SOURCE -lgfapi

brick=$B0/${V0}0
files="punched extended keepsize zerorange zerofilled gfalloc"

for f in $files corrupted; do
        TEST_IN_LOOP dd if=/dev/urandom of=$M0/$f bs=64k count=4 conv=fsync
done

declare -A old
for f in $files corrupted; do
        EXPECT_WITHIN_TEST_IN_LOOP $SIGN_TIMEOUT "Y" signature_matches $brick/$f
        old[$f]=$(signature_of $brick/$f)
done

# Modify the signed files, without any write
TEST fallocate -p -o 64K -l 64K $M0/punched
TEST fallocate -o 256K -l 64K $M0/extended
# keep_size: the contents stay the same, but the object is signed again
TEST fallocate -n -o 64K -l 64K $M0/keepsize
# FUSE sends this as a plain fallocate
TEST fallocate -z -o 64K -l 64K $M0/zerorange
TEST fops /zerofilled zerofill 65536 65536
TEST fops /gfalloc fallocate 262144 65536

# Real corruption, behind the back of the stub
echo "corrupted" >>$brick/corrupted

# Open the file to be quarantined while that is still possible
gates=""
declare -A pid
for fop in discard zerofill fallocate; do
        gate=$B0/gate-$fop
        rm -f $gate $gate.ready
        fops /corrupted $fop 65536 65536 $gate &
        pid[$fop]=$!
        EXPECT_WITHIN_TEST_IN_LOOP $PROCESS_UP_TIMEOUT "Y" path_exists $gate.ready
done

scrub_and_wait
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" is_bad $brick/corrupted
for f in $files; do
        EXPECT_WITHIN_TEST_IN_LOOP 1 "N" is_bad $brick/$f
done

for f in $files; do
        EXPECT_WITHIN_TEST_IN_LOOP $SIGN_TIMEOUT "Y" resigned $brick/$f "${old[$f]}"
done
scrub_and_wait
for f in $files; do
        EXPECT_WITHIN_TEST_IN_LOOP 1 "N" is_bad $brick/$f
done

# A quarantined object must not be modified
sum=$(sha256sum $brick/corrupted | awk '{print $1}')
EIO=5
for fop in discard zerofill fallocate; do
        touch $B0/gate-$fop
        wait ${pid[$fop]}
        EXPECT_WITHIN_TEST_IN_LOOP $PROCESS_UP_TIMEOUT "$EIO" echo $?
done
EXPECT "$sum" echo $(sha256sum $brick/corrupted | awk '{print $1}')

# Sharded file: the shards are modified through anonymous fds
TEST $CLI volume set $V0 features.shard on
TEST $CLI volume set $V0 features.shard-block-size 4MB
EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0
TEST $GFS --volfile-server=$H0 --volfile-id=$V0 $M0

# Sparse files with 64KB of data at the start of every 4MB shard
declare -A shards
for f in shardpunch shardzero; do
        for block in 0 64 128; do
                TEST_IN_LOOP dd if=/dev/urandom of=$M0/$f bs=64k count=1 \
                        seek=$block conv=notrunc,fsync
        done
        gfid=$(get_gfid_string $M0/$f)
        shards[$f]="$brick/$f $brick/.shard/$gfid.1"
done
shards[shardpunch]+=" $brick/.shard/$(get_gfid_string $M0/shardpunch).2"

for path in ${shards[shardpunch]} ${shards[shardzero]}; do
        EXPECT_WITHIN_TEST_IN_LOOP $SIGN_TIMEOUT "Y" signature_matches $path
        old[$path]=$(signature_of $path)
done

# The first range touches three shards, the second one two
TEST fallocate -p -o 32K -l 8M $M0/shardpunch
TEST fops /shardzero zerofill 32768 4194304

scrub_and_wait
for path in ${shards[shardpunch]} ${shards[shardzero]}; do
        EXPECT_WITHIN_TEST_IN_LOOP 1 "N" is_bad $path
done

for path in ${shards[shardpunch]} ${shards[shardzero]}; do
        EXPECT_WITHIN_TEST_IN_LOOP $SIGN_TIMEOUT "Y" resigned $path "${old[$path]}"
done
scrub_and_wait
for path in ${shards[shardpunch]} ${shards[shardzero]}; do
        EXPECT_WITHIN_TEST_IN_LOOP 1 "N" is_bad $path
done

rm -f $FOPS_EXEC $B0/gate-*

cleanup;
