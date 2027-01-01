#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

function mtime {
    stat -c %Y $1
}

function atime {
    stat -c %X $1
}

function fsync {
    python3 -c "import os; os.fsync(os.open('$1', os.O_RDWR))"
}

cleanup

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 $H0:$B0/${V0}
TEST $CLI volume set $V0 features.shard on
TEST $CLI volume set $V0 features.shard-block-size 4MB
TEST $CLI volume start $V0
TEST $GFS --volfile-id=$V0 --volfile-server=$H0 $M0

TEST dd if=/dev/zero of=$M0/old bs=1M count=6
TEST touch -d @1000000000 $M0/old

# Both times can be moved back.
TEST dd if=/dev/zero of=$M0/file bs=1M count=6
TEST touch -d @1000000000 $M0/file
EXPECT 1000000000 mtime $M0/file
EXPECT 1000000000 atime $M0/file

# Changing one time or the mode doesn't change the rest.
TEST touch -a -d @900000000 $M0/file
EXPECT 1000000000 mtime $M0/file
EXPECT 900000000 atime $M0/file
TEST touch -m -d @950000000 $M0/file
EXPECT 950000000 mtime $M0/file
EXPECT 900000000 atime $M0/file
TEST chmod 600 $M0/file
EXPECT 950000000 mtime $M0/file

# A write to the second shard still updates mtime.
before=$(date +%s)
TEST dd if=/dev/zero of=$M0/file bs=1M count=1 seek=5 conv=notrunc
TEST [ $(mtime $M0/file) -ge $before ]

# fsync of the second shard doesn't bring its mtime back.
TEST touch -d @1000000000 $M0/file
TEST fsync $M0/file
EXPECT 1000000000 mtime $M0/file

# A new mount sees the same.
EXPECT_WITHIN $UMOUNT_TIMEOUT "Y" force_umount $M0
TEST $GFS --volfile-id=$V0 --volfile-server=$H0 $M0
EXPECT 1000000000 mtime $M0/file

# A file doesn't get the times of the file which it replaces.
EXPECT 1000000000 mtime $M0/old
TEST touch -d @1100000000 $M0/file
TEST mv -f $M0/old $M0/file
EXPECT 1000000000 mtime $M0/file

cleanup
