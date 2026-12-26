#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

#This tests that glusterd can restore thin-arbiter volumes with more than one
#replica subvolume, and that the restored volume is the same as the created one.
#https://github.com/gluster/glusterfs/issues/4886

function volfiles_cksum {
        (cd $GLUSTERD_WORKDIR_PATH &&
         find vols glustershd -name '*.vol' -type f | sort | xargs md5sum |
         md5sum | cut -d' ' -f1)
}

#The checksum which peers compare. Options may be written to the info file in a
#different order after a restart, but the checksum is taken of its sorted lines.
function volume_cksum {
        cat $GLUSTERD_WORKDIR_PATH/vols/$1/cksum
}

function ta_brick_lines {
        grep -c '^ta-brick-' $GLUSTERD_WORKDIR_PATH/vols/$1/info
}

function glusterd_count {
        pidof glusterd | wc -w
}

#Volfiles are not necessarily rewritten when glusterd starts. Setting an option
#makes glusterd generate them again from the volume it holds in memory.
function regenerate_volfiles {
        $CLI volume set $V0 performance.write-behind off &&
        $CLI volume set $V1 performance.write-behind off
}

function stop_glusterd {
        killall -15 glusterd
}

cleanup;

TEST glusterd
TEST pidof glusterd
GLUSTERD_WORKDIR_PATH=$($CLI system:: getwd)

#V0 has three replica subvolumes, V1 has a single one.
TEST $CLI volume create $V0 replica 2 thin-arbiter 1 $H0:$B0/b{1..6} $H0:$B0/ta0
TEST $CLI volume create $V1 replica 2 thin-arbiter 1 $H0:$B0/c{1..2} $H0:$B0/ta1
TEST $CLI volume start $V0
TEST $CLI volume start $V1
EXPECT "3 x 2 = 6" volinfo_field $V0 "Number of Bricks"
EXPECT "1 x 2 = 2" volinfo_field $V1 "Number of Bricks"
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "8" online_brick_count

TEST regenerate_volfiles
volfiles_before=$(volfiles_cksum)
cksum_before=$(volume_cksum $V0)
EXPECT "1" ta_brick_lines $V0

TEST stop_glusterd
EXPECT_WITHIN $PROCESS_DOWN_TIMEOUT "0" glusterd_count
TEST glusterd
TEST pidof glusterd

EXPECT_WITHIN $PROCESS_UP_TIMEOUT "Started" volinfo_field $V0 "Status"
EXPECT "3 x 2 = 6" volinfo_field $V0 "Number of Bricks"
EXPECT "$H0:$B0/ta0" volinfo_field $V0 "Thin-arbiter-path"
EXPECT "1 x 2 = 2" volinfo_field $V1 "Number of Bricks"
EXPECT "$H0:$B0/ta1" volinfo_field $V1 "Thin-arbiter-path"
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "8" online_brick_count

EXPECT "$cksum_before" volume_cksum $V0
EXPECT "$volfiles_before" volfiles_cksum
TEST regenerate_volfiles
EXPECT "$volfiles_before" volfiles_cksum

#An info file in which the ta-brick-0 line was duplicated by hand, to work
#around the failure, has to keep working.
TEST stop_glusterd
EXPECT_WITHIN $PROCESS_DOWN_TIMEOUT "0" glusterd_count
TEST sed -i '/^ta-brick-0=/p' $GLUSTERD_WORKDIR_PATH/vols/$V0/info
EXPECT "2" ta_brick_lines $V0
TEST glusterd
TEST pidof glusterd
EXPECT_WITHIN $PROCESS_UP_TIMEOUT "3 x 2 = 6" volinfo_field $V0 "Number of Bricks"
EXPECT "$volfiles_before" volfiles_cksum
TEST regenerate_volfiles
EXPECT "$volfiles_before" volfiles_cksum
#Storing the volume again drops the extra line.
EXPECT "1" ta_brick_lines $V0

#Without any ta-brick line glusterd has to refuse to start.
TEST stop_glusterd
EXPECT_WITHIN $PROCESS_DOWN_TIMEOUT "0" glusterd_count
TEST cp $GLUSTERD_WORKDIR_PATH/vols/$V0/info $B0/info.bak
TEST sed -i '/^ta-brick-0=/d' $GLUSTERD_WORKDIR_PATH/vols/$V0/info
TEST ! glusterd
TEST grep -q "Unable.to.get.ta-brick-0.from.the.store.of.volume.$V0" $(gluster --print-logdir)/glusterd.log
TEST cp $B0/info.bak $GLUSTERD_WORKDIR_PATH/vols/$V0/info
TEST glusterd
TEST pidof glusterd

cleanup;
