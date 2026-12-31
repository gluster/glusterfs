#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

cleanup;

CGROUP_DIR=""

function setup_pids_cgroup()
{
        local shd_pid=$1
        local rel=""
        local parent=""
        local candidate=""

        if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
                rel=$(awk -F: '$1 == "0" {print $3}' /proc/$shd_pid/cgroup 2>/dev/null)
                parent="/sys/fs/cgroup${rel}"
                # Sibling avoids cgroup v2's no-internal-processes rule for leaf cgroups.
                for candidate in "$(dirname "$parent")" "/sys/fs/cgroup"; do
                        [ -d "$candidate" ] || continue
                        if grep -qw pids "$candidate/cgroup.subtree_control" 2>/dev/null; then
                                CGROUP_DIR="$candidate/gluster-shd-pids-test-$$"
                                if mkdir -p "$CGROUP_DIR" 2>/dev/null &&
                                   [ -w "$CGROUP_DIR/pids.max" ] &&
                                   [ -r "$CGROUP_DIR/pids.events" ]; then
                                        return 0
                                fi
                                rmdir "$CGROUP_DIR" 2>/dev/null
                                CGROUP_DIR=""
                        fi
                done
        fi

        if [ -d /sys/fs/cgroup/pids ]; then
                CGROUP_DIR="/sys/fs/cgroup/pids/gluster-shd-pids-test-$$"
                if mkdir -p "$CGROUP_DIR" 2>/dev/null &&
                   [ -w "$CGROUP_DIR/pids.max" ] &&
                   [ -r "$CGROUP_DIR/pids.events" ]; then
                        return 0
                fi
                rmdir "$CGROUP_DIR" 2>/dev/null
                CGROUP_DIR=""
        fi

        return 1
}

function cgroup_write()
{
        echo "$1" > "$2"
}

function get_full_crawl_count()
{
        $CLI volume heal $V0 statistics | grep -c "Type of crawl: FULL"
}

function cleanup_cgroup()
{
        if [ -n "$CGROUP_DIR" ] && [ -d "$CGROUP_DIR" ]; then
                echo max > "$CGROUP_DIR/pids.max" 2>/dev/null
                rmdir "$CGROUP_DIR" 2>/dev/null
        fi
}

trap cleanup_cgroup EXIT

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 replica 3 $H0:$B0/${V0}{0,1,2}
TEST $CLI volume start $V0

EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" glustershd_up_status
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" afr_child_up_status_in_shd $V0 0
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" afr_child_up_status_in_shd $V0 1
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" afr_child_up_status_in_shd $V0 2

SHD_PID=$(get_shd_process_pid $V0)
TEST [ -n "$SHD_PID" ]

if ! setup_pids_cgroup "$SHD_PID"; then
        cleanup
        SKIP_TESTS
        exit 0
fi

TEST cgroup_write "$SHD_PID" "$CGROUP_DIR/cgroup.procs"

# Cap pids.max below current thread count to force EAGAIN in gf_thread_create().
TEST cgroup_write 1 "$CGROUP_DIR/pids.max"

# afr_shd_do_full_heal() still returns 0 on spawn failure.
TEST $CLI volume heal $V0 full

pids_rejected=$(awk '$1 == "max" {print $2}' "$CGROUP_DIR/pids.events")
TEST [ "${pids_rejected:-0}" -ge 3 ]
EXPECT "0" get_full_crawl_count

TEST cgroup_write max "$CGROUP_DIR/pids.max"

# Without the fix, glustershd hangs in pthread_join() on the stale pthread_t.
TEST $CLI volume heal $V0 full
EXPECT_WITHIN $HEAL_TIMEOUT "3" get_full_crawl_count

TEST $CLI volume stop $V0
TEST $CLI volume delete $V0

cleanup;
cleanup_cgroup
