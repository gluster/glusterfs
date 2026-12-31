#!/bin/bash

# Verify that lock revocation only clears the granted inode locks that
# conflict with the request triggering the revocation.
#
# A write on a replica 2 volume takes a range inodelk on the file. With
# monkey-unlocking enabled, the unlock of one of those writes is dropped
# on brick0, leaving a granted lock behind. Keep only brick0 up so that
# all locks land on it. Use two non-overlapping ranges: a stale lock on
# range A and another granted lock on range B. A new write to range A
# revokes the stale lock. Before the fix it also cleared the unrelated
# lock on range B; with the fix range B must stay granted.

. $(dirname $0)/../include.rc
. $(dirname $0)/../volume.rc

cleanup

logdir=$(gluster --print-logdir)
brick0_log="$logdir/bricks/d-backends-brick0.log"

function monkey_count
{
    local count

    count=$(grep -c "MONKEY LOCKING" "$brick0_log" 2>/dev/null)
    echo "${count:-0}"
}

function active_inodelk_count
{
    local start=$1
    local len=$2
    local statedump
    local count

    statedump=$(generate_brick_statedump $V0 $H0 $B0/brick0)
    count=$(grep -E "inodelk\[[0-9]+\]\(ACTIVE\)=.*start=${start}, len=${len}," \
        "$statedump" | wc -l)
    rm -f "$statedump"
    echo "$count"
}

function has_active_inodelk
{
    if [ "$(active_inodelk_count "$1" "$2")" -gt 0 ]; then
        echo 1
    else
        echo 0
    fi
}

function revocation_after
{
    local before=$1
    local now

    now=$(grep -c "Lock revocation" "$brick0_log" 2>/dev/null)
    now=${now:-0}
    if [ "$now" -gt "$before" ]; then
        echo 1
    else
        echo 0
    fi
}

# Write to one range until brick0 drops an unlock for it and the granted
# inodelk for that range stays behind.
function seed_stuck_inodelk
{
    local mnt=$1
    local offset=$2
    local len=$3
    local base
    local count
    local i

    base=$(monkey_count)
    for i in $(seq 1 500); do
        timeout 5 dd if=/dev/zero of=$mnt/testfile bs=$len count=1 \
            seek=$((offset / len)) conv=notrunc status=none
        count=$(monkey_count)
        if [ "$count" -gt "$base" ]; then
            if [ "$(active_inodelk_count "$offset" "$len")" -gt 0 ]; then
                echo SUCCESS
                return 0
            fi
            base=$count
        fi
    done
    echo FAILED
    return 0
}

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 replica 2 $H0:$B0/brick{0,1}
TEST $CLI volume set $V0 self-heal-daemon off
TEST $CLI volume set $V0 cluster.eager-lock off
TEST $CLI volume set $V0 cluster.full-lock off
TEST $CLI volume set $V0 features.locks-revocation-secs 3
TEST $CLI volume start $V0

TEST $GFS --volfile-id=$V0 -s $H0 $M0
TEST $GFS --volfile-id=$V0 -s $H0 $M1
TEST $GFS --volfile-id=$V0 -s $H0 $M2

TEST touch $M0/testfile
TEST ls $M1/testfile
TEST ls $M2/testfile

TEST $CLI volume set $V0 features.locks-monkey-unlocking on
sleep 1
TEST kill_brick $V0 $H0 $B0/brick1

# Leave a granted inode lock on range A (0..4095).
EXPECT_WITHIN 60 "SUCCESS" seed_stuck_inodelk $M0 0 4096

# Let that lock exceed the revocation threshold.
sleep 4

# Leave a granted inode lock on non-overlapping range B (8192..12287).
EXPECT_WITHIN 60 "SUCCESS" seed_stuck_inodelk $M1 8192 4096

# A new request on range A triggers revocation of the stale lock.
rev_before=$(grep -c "Lock revocation" "$brick0_log")
TEST dd if=/dev/zero of=$M2/testfile bs=4096 count=1 seek=0 \
    conv=notrunc status=none
EXPECT_WITHIN 10 "1" revocation_after $rev_before

# The unrelated granted lock on range B must still be present.
EXPECT "1" has_active_inodelk 8192 4096

cleanup
