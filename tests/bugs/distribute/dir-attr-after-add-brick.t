#!/bin/bash

# A directory made while the volume has a single brick carries no
# trusted.glusterfs.dht.mds xattr. After an add-brick, a client's first lookup
# of the directory heals it onto the new brick. The same client's next lookup
# must leave the mode and the owner of the directory alone on every brick.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

cleanup;

function get_mode_and_owner {
        stat -c "%a:%u:%g" $1
}

# Look the directory up until the heal has made it on the new brick.
function lookup_heals_dir_on_new_brick {
        stat $M0/dir > /dev/null 2>&1
        if [ -d $B0/${V0}2/dir ]; then
                echo "Y"
        else
                echo "N"
        fi
}

TEST glusterd;
TEST pidof glusterd;

TEST $CLI volume create $V0 $H0:$B0/${V0}1;
TEST $CLI volume start $V0;
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "1" online_brick_count
## Every lookup has to reach dht
TEST $CLI volume set $V0 performance.stat-prefetch off
TEST glusterfs --attribute-timeout=0 --entry-timeout=0 -s $H0 --volfile-id=$V0 $M0

TEST mkdir $M0/dir
TEST chown 2001:2001 $M0/dir
TEST chmod 0750 $M0/dir
EXPECT "750:2001:2001" get_mode_and_owner $M0/dir
EXPECT "750:2001:2001" get_mode_and_owner $B0/${V0}1/dir

TEST $CLI volume add-brick $V0 $H0:$B0/${V0}2
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "2" online_brick_count

#First lookup on the new graph: the directory is healed onto the new brick
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Y" lookup_heals_dir_on_new_brick
#Second lookup by the same client
TEST stat $M0/dir

EXPECT "750:2001:2001" get_mode_and_owner $B0/${V0}1/dir
EXPECT "750:2001:2001" get_mode_and_owner $B0/${V0}2/dir
EXPECT "750:2001:2001" get_mode_and_owner $M0/dir

cleanup
