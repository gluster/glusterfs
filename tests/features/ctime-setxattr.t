#!/bin/bash
#
# Setting an xattr must update the file's ctime when the ctime feature is on,
# as removing one does.

. $(dirname $0)/../include.rc
. $(dirname $0)/../volume.rc

cleanup;

TEST glusterd
TEST pidof glusterd

TEST $CLI volume create $V0 $H0:$B0/${V0}0
TEST $CLI volume set $V0 ctime on
TEST $CLI volume start $V0

TEST glusterfs --volfile-id=$V0 --volfile-server=$H0 $M0

TEST touch $M0/file
ctime1=$(stat -c %Z $M0/file)

sleep 2
TEST setfattr -n user.test -v value $M0/file

# Read the ctime through a second mount, so no cached value is used
TEST glusterfs --volfile-id=$V0 --volfile-server=$H0 $M1
ctime2=$(stat -c %Z $M1/file)
TEST [ $ctime2 -gt $ctime1 ]

sleep 2
TEST setfattr -x user.test $M0/file
TEST umount $M1
TEST glusterfs --volfile-id=$V0 --volfile-server=$H0 $M1
ctime3=$(stat -c %Z $M1/file)
TEST [ $ctime3 -gt $ctime2 ]

cleanup;
