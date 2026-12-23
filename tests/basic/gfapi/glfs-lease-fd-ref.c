/*
 * glfs-lease-fd-ref.c -- glfs_lease() must not keep a reference on the fd.
 *
 * glfs_lease() took a reference on the fd through glfs_resolve_fd() and
 * never dropped it. After glfs_close() the fd was never released to the
 * brick, so the brick kept the file open until the client disconnected; a
 * file unlinked after a lease stayed in .glusterfs/unlink and kept its space.
 *
 * Usage: glfs-lease-fd-ref <host> <volume> <logfile> <brick-path>
 * Exit status 0 iff the unlinked file leaves <brick>/.glusterfs/unlink
 * while the client is still connected.
 */

#include <glusterfs/api/glfs.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define FILENAME "/glfs-lease-fd-ref"

static char lease_id[GLFS_LEASE_ID_SIZE] = "lease-fd-ref";

static int
take_lease(glfs_fd_t *fd, int cmd, const char *what)
{
    struct glfs_lease lease;
    int ret;

    memset(&lease, 0, sizeof(lease));
    lease.cmd = cmd;
    lease.lease_type = GLFS_RW_LEASE;
    memcpy(lease.lease_id, lease_id, GLFS_LEASE_ID_SIZE);
    ret = glfs_lease(fd, &lease, NULL, NULL);
    if (ret != 0)
        fprintf(stderr, "%s failed: %s\n", what, strerror(errno));
    return ret;
}

/* Number of entries in <brick>/.glusterfs/unlink, or -1 on error */
static int
unlinked_count(const char *brick)
{
    char path[4096];
    struct dirent *entry;
    DIR *dir;
    int count = 0;

    snprintf(path, sizeof(path), "%s/.glusterfs/unlink", brick);
    dir = opendir(path);
    if (!dir) {
        /* The directory is created on the first unlink of an open file */
        return errno == ENOENT ? 0 : -1;
    }
    while ((entry = readdir(dir)) != NULL) {
        if (strcmp(entry->d_name, ".") && strcmp(entry->d_name, ".."))
            count++;
    }
    closedir(dir);
    return count;
}

int
main(int argc, char **argv)
{
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    int count = -1;
    int i;

    if (argc != 5) {
        fprintf(stderr, "usage: %s <host> <volume> <logfile> <brick-path>\n",
                argv[0]);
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
    if (glfs_write(fd, "data", 4, 0) != 4) {
        fprintf(stderr, "write failed: %s\n", strerror(errno));
        return 1;
    }
    glfs_close(fd);

    fd = glfs_open(fs, FILENAME, O_RDWR);
    if (!fd) {
        fprintf(stderr, "open failed: %s\n", strerror(errno));
        return 1;
    }
    if (take_lease(fd, GLFS_SET_LEASE, "set lease"))
        return 1;
    if (take_lease(fd, GLFS_UNLK_LEASE, "unlock lease"))
        return 1;
    glfs_close(fd);

    if (glfs_unlink(fs, FILENAME)) {
        fprintf(stderr, "unlink failed: %s\n", strerror(errno));
        return 1;
    }

    /* The release of the fd reaches the brick asynchronously */
    for (i = 0; i < 20; i++) {
        count = unlinked_count(argv[4]);
        if (count == 0)
            break;
        sleep(1);
    }
    if (count != 0) {
        fprintf(stderr,
                "%d file(s) still in .glusterfs/unlink: the brick still has "
                "the file open\n",
                count);
        glfs_fini(fs);
        return 1;
    }
    printf("the brick released the unlinked file\n");

    glfs_fini(fs);
    return 0;
}
