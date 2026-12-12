#!/bin/bash
#
# Writes that write-behind holds back and sends later must carry the lease id
# they were made with. Without it, the leases xlator recalls the writer's own
# lease and holds the writes until the recall times out.

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

cleanup;

TEST glusterd

TEST $CLI volume create $V0 $H0:$B0/brick1;
EXPECT 'Created' volinfo_field $V0 'Status';

TEST $CLI volume set $V0 leases on
TEST $CLI volume set $V0 write-behind on
TEST $CLI volume set $V0 lease-lock-recall-timeout 10
TEST $CLI volume start $V0;
EXPECT 'Started' volinfo_field $V0 'Status';

logdir=`gluster --print-logdir`

TEST build_tester $(dirname $0)/glfs-lease-write-behind.c -lgfapi
TEST ./$(dirname $0)/glfs-lease-write-behind $H0 $V0 $logdir/glfs-lease-write-behind.log

cleanup_tester $(dirname $0)/glfs-lease-write-behind

TEST $CLI volume stop $V0
TEST $CLI volume delete $V0

cleanup;
