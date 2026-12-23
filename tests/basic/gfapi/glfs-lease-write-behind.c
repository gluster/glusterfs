/*
 * glfs-lease-write-behind.c -- writes that write-behind holds and sends
 * later must keep the writer's lease id.
 *
 * write-behind sent the writes it had held back without the lease id they
 * were made with. The leases xlator on the brick then took them for writes
 * from another client, recalled the writer's own lease, and held the
 * writes until the recall timed out.
 *
 * Usage: glfs-lease-write-behind <host> <volume> <logfile>
 * Exit status 0 iff the writes finish quickly and the lease is still held.
 */

#include <glusterfs/api/glfs.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define FILENAME "/glfs-lease-write-behind"

static char lease_id[GLFS_LEASE_ID_SIZE] = "lease-wb";

static int
lease_op(glfs_fd_t *fd, int cmd, int type, struct glfs_lease *lease)
{
    memset(lease, 0, sizeof(*lease));
    lease->cmd = cmd;
    lease->lease_type = type;
    memcpy(lease->lease_id, lease_id, GLFS_LEASE_ID_SIZE);
    return glfs_lease(fd, lease, NULL, NULL);
}

int
main(int argc, char **argv)
{
    struct glfs_lease lease;
    struct timespec start, end;
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    double elapsed;
    int i;

    if (argc != 4) {
        fprintf(stderr, "usage: %s <host> <volume> <logfile>\n", argv[0]);
        return 1;
    }

    fs = glfs_new(argv[2]);
    if (!fs)
        return 1;
    if (glfs_set_volfile_server(fs, "tcp", argv[1], 24007))
        return 1;
    if (glfs_set_logging(fs, argv[3], 7))
        return 1;
    if (glfs_init(fs)) {
        fprintf(stderr, "glfs_init failed: %s\n", strerror(errno));
        return 1;
    }
    if (glfs_setfsleaseid(lease_id))
        return 1;

    fd = glfs_creat(fs, FILENAME, O_RDWR, 0644);
    if (!fd) {
        fprintf(stderr, "creat failed: %s\n", strerror(errno));
        return 1;
    }
    glfs_close(fd);

    fd = glfs_open(fs, FILENAME, O_RDWR);
    if (!fd) {
        fprintf(stderr, "open failed: %s\n", strerror(errno));
        return 1;
    }
    if (lease_op(fd, GLFS_SET_LEASE, GLFS_RW_LEASE, &lease)) {
        fprintf(stderr, "set lease failed: %s\n", strerror(errno));
        return 1;
    }

    clock_gettime(CLOCK_MONOTONIC, &start);

    /* Small writes that write-behind holds and sends together */
    for (i = 0; i < 4; i++) {
        if (glfs_pwrite(fd, "data", 4, i * 4, 0, NULL, NULL) != 4) {
            fprintf(stderr, "write failed: %s\n", strerror(errno));
            return 1;
        }
    }
    if (glfs_fsync(fd, NULL, NULL)) {
        fprintf(stderr, "fsync failed: %s\n", strerror(errno));
        return 1;
    }

    clock_gettime(CLOCK_MONOTONIC, &end);
    elapsed = (end.tv_sec - start.tv_sec) + (end.tv_nsec - start.tv_nsec) / 1e9;

    if (lease_op(fd, GLFS_GET_LEASE, GLFS_RW_LEASE, &lease)) {
        fprintf(stderr, "get lease failed: %s\n", strerror(errno));
        return 1;
    }

    printf("writes took %.1f seconds, lease type %d\n", elapsed,
           lease.lease_type);

    if (elapsed > 5) {
        fprintf(stderr, "the writes waited for a lease recall\n");
        return 1;
    }
    if (lease.lease_type != GLFS_RW_LEASE) {
        fprintf(stderr, "the writer's own lease was recalled\n");
        return 1;
    }

    lease_op(fd, GLFS_UNLK_LEASE, GLFS_RW_LEASE, &lease);
    glfs_close(fd);
    glfs_unlink(fs, FILENAME);
    glfs_fini(fs);
    return 0;
}
