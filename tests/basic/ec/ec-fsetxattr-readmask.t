#!/bin/bash

. $(dirname $0)/../../include.rc
. $(dirname $0)/../../volume.rc

# Verify that glfs_fsetxattr() handles glusterfs.ec.readmask on an fd just
# like glfs_setxattr() handles it on a path, and that the mask is applied to
# the following read.

get_brick_reads() {
    local xml_file="$1"
    local -n result_array=$2
    local index=0
    local brick_reads=0
    local inside_fop=0
    local read_hits=0
    local brick_found=0

    while IFS= read -r line; do
        if [[ $line =~ "<brickName>" ]]; then
            if ((brick_found)); then
                result_array[index]=$brick_reads
                ((index++))
            fi
            brick_found=1
            brick_reads=0
        fi
        if [[ $line =~ "<fop>" ]]; then
            inside_fop=1
            read_hits=0
        fi
        if [[ $inside_fop -eq 1 && $line =~ "<name>READ</name>" ]]; then
            read_hits=1
        fi
        if [[ $inside_fop -eq 1 && $line =~ "<hits>" ]]; then
            if ((read_hits)); then
                brick_reads=$(echo "$line" |
                    sed -E 's/.*<hits>([0-9]+)<\/hits>.*/\1/')
            fi
        fi
        if [[ $line =~ "</fop>" ]]; then
            inside_fop=0
        fi
    done < "$xml_file"

    if ((brick_found)); then
        result_array[index]=$brick_reads
    fi
}

check_only_bricks() {
    local xml_file="$1"
    shift
    local -a expected=("$@")
    local -a brick_reads_array=()
    local i=0

    get_brick_reads "$xml_file" brick_reads_array
    echo "Brick reads: ${brick_reads_array[@]}"
    if ((${#brick_reads_array[@]} != 6)); then
        echo "Unexpected brick count: ${#brick_reads_array[@]}"
        return 1
    fi
    for ((i = 0; i < 6; i++)); do
        if [[ " ${expected[*]} " =~ " $i " ]]; then
            if ((brick_reads_array[i] == 0)); then
                echo "Expected reads on brick $i"
                return 1
            fi
        elif ((brick_reads_array[i] != 0)); then
            echo "Unexpected reads on brick $i: ${brick_reads_array[i]}"
            return 1
        fi
    done
    return 0
}

cleanup

TEST glusterd
TEST pidof glusterd
TEST $CLI volume create $V0 disperse 6 redundancy 2 $H0:$B0/${V0}{0..5}
TEST $CLI volume set $V0 performance.quick-read off
TEST $CLI volume set $V0 performance.write-behind off
TEST $CLI volume set $V0 performance.io-cache off
TEST $CLI volume set $V0 performance.stat-prefetch off
TEST $CLI volume set $V0 performance.client-io-threads off
TEST $CLI volume start $V0

TEST $GFS --volfile-id=/$V0 --volfile-server=$H0 $M0
EXPECT_WITHIN $CHILD_UP_TIMEOUT "6" ec_child_up_count $V0 0

TEST dd if=/dev/urandom of=$M0/newfile bs=4M count=1
TEST sync

TEST $CLI volume profile $V0 start
TEST $CLI volume profile $V0 info clear

tmpdir=$(mktemp -d -t ${0##*/}.XXXXXX)
logdir=$(gluster --print-logdir)
TEST build_tester $(dirname $0)/ec-fsetxattr-readmask.c -lgfapi
TEST ./$(dirname $0)/ec-fsetxattr-readmask $H0 $V0 \
    $logdir/ec-fsetxattr-readmask.log /newfile
cleanup_tester $(dirname $0)/ec-fsetxattr-readmask
sleep 1

$CLI volume profile $V0 info incremental --xml > "$tmpdir/after_mask.xml"
EXPECT "0" check_only_bricks "$tmpdir/after_mask.xml" 0 1 2 3

rm -rf "$tmpdir"
cleanup
