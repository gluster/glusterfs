/*
 * glfs-lease-setattr.c -- setattr calls must send the caller's lease id.
 *
 * glfs_fsetattr(), glfs_setattr() and glfs_h_setattrs() sent setattr
 * without the lease id. The leases xlator on the brick then took a lease
 * holder's own setattr for one from another client, recalled the lease,
 * and held the setattr until the recall timed out.
 *
 * Usage: glfs-lease-setattr <host> <volume> <logfile>
 * Exit status 0 iff every setattr finishes quickly and the lease is still
 * held.
 */

#include <glusterfs/api/glfs.h>
#include <glusterfs/api/glfs-handles.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#define FILENAME "/glfs-lease-setattr"

static char lease_id[GLFS_LEASE_ID_SIZE] = "lease-setattr";

static int
lease_op(glfs_fd_t *fd, int cmd, struct glfs_lease *lease)
{
    memset(lease, 0, sizeof(*lease));
    lease->cmd = cmd;
    lease->lease_type = GLFS_RW_LEASE;
    memcpy(lease->lease_id, lease_id, GLFS_LEASE_ID_SIZE);
    return glfs_lease(fd, lease, NULL, NULL);
}

static double
now(void)
{
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

/* Check that a setattr was quick and left the lease in place */
static int
check(glfs_fd_t *fd, const char *what, int ret, double start)
{
    struct glfs_lease lease;
    double elapsed = now() - start;

    if (ret) {
        fprintf(stderr, "%s failed: %s\n", what, strerror(errno));
        return 1;
    }
    if (lease_op(fd, GLFS_GET_LEASE, &lease)) {
        fprintf(stderr, "get lease failed: %s\n", strerror(errno));
        return 1;
    }

    printf("%s took %.1f seconds, lease type %d\n", what, elapsed,
           lease.lease_type);

    if (elapsed > 5) {
        fprintf(stderr, "%s waited for a lease recall\n", what);
        return 1;
    }
    if (lease.lease_type != GLFS_RW_LEASE) {
        fprintf(stderr, "%s recalled the caller's own lease\n", what);
        return 1;
    }
    return 0;
}

int
main(int argc, char **argv)
{
    struct glfs_lease lease;
    struct stat st;
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    struct glfs_object *obj = NULL;
    double start;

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
    if (lease_op(fd, GLFS_SET_LEASE, &lease)) {
        fprintf(stderr, "set lease failed: %s\n", strerror(errno));
        return 1;
    }

    start = now();
    if (check(fd, "glfs_fchmod", glfs_fchmod(fd, 0600), start))
        return 1;

    start = now();
    if (check(fd, "glfs_chmod", glfs_chmod(fs, FILENAME, 0640), start))
        return 1;

    obj = glfs_h_lookupat(fs, NULL, FILENAME, &st, 0);
    if (!obj) {
        fprintf(stderr, "lookup failed: %s\n", strerror(errno));
        return 1;
    }
    st.st_mode = 0644;
    start = now();
    if (check(fd, "glfs_h_setattrs",
              glfs_h_setattrs(fs, obj, &st, GFAPI_SET_ATTR_MODE), start))
        return 1;
    glfs_h_close(obj);

    lease_op(fd, GLFS_UNLK_LEASE, &lease);
    glfs_close(fd);
    glfs_unlink(fs, FILENAME);
    glfs_fini(fs);
    return 0;
}
