#!/bin/bash
#
# A file that held a lease must be released on the brick once the client
# closes it. Regression guard for the fd reference glfs_lease() leaked, which
# kept the file open on the brick, and an unlinked file's space in use, until
# the client disconnected.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

cleanup;

TEST glusterd

TEST $CLI volume create $V0 $H0:$B0/brick1;
EXPECT 'Created' volinfo_field $V0 'Status';

TEST $CLI volume set $V0 leases on
TEST $CLI volume start $V0;
EXPECT 'Started' volinfo_field $V0 'Status';

logdir=`gluster --print-logdir`

TEST build_tester $(dirname $0)/glfs-lease-fd-ref.c -lgfapi
TEST ./$(dirname $0)/glfs-lease-fd-ref $H0 $V0 $logdir/glfs-lease-fd-ref.log $B0/brick1

cleanup_tester $(dirname $0)/glfs-lease-fd-ref

TEST $CLI volume stop $V0
TEST $CLI volume delete $V0

cleanup;
