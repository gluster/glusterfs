#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <glusterfs/api/glfs.h>

#define DATA_SIZE 4096

static int
write_file(glfs_t *fs, const char *path, glfs_fd_t **fdp)
{
    unsigned char data[DATA_SIZE];
    glfs_fd_t *fd = NULL;
    size_t i;

    for (i = 0; i < sizeof(data); i++)
        data[i] = (unsigned char)((i * 5 + 1) & 0xff);

    glfs_unlink(fs, path);
    fd = glfs_creat(fs, path, O_RDWR, 0644);
    if (fd == NULL) {
        fprintf(stderr, "glfs_creat(%s) failed: %s\n", path, strerror(errno));
        return -1;
    }
    if (glfs_pwrite(fd, data, sizeof(data), 0, 0, NULL, NULL) !=
        (ssize_t)sizeof(data)) {
        fprintf(stderr, "glfs_pwrite(%s) failed: %s\n", path, strerror(errno));
        glfs_close(fd);
        return -1;
    }
    if (glfs_fsync(fd, NULL, NULL) != 0) {
        fprintf(stderr, "glfs_fsync(%s) failed: %s\n", path, strerror(errno));
        glfs_close(fd);
        return -1;
    }

    *fdp = fd;
    return 0;
}

static int
check_file_unchanged(const char *path, glfs_fd_t *fd)
{
    unsigned char expected[DATA_SIZE];
    unsigned char buf[DATA_SIZE];
    struct stat st = {0};
    size_t i;
    ssize_t n;

    for (i = 0; i < sizeof(expected); i++)
        expected[i] = (unsigned char)((i * 5 + 1) & 0xff);

    if (glfs_fstat(fd, &st) != 0) {
        fprintf(stderr, "glfs_fstat(%s) failed: %s\n", path, strerror(errno));
        return -1;
    }
    if (st.st_size != DATA_SIZE) {
        fprintf(stderr, "%s: expected size %d, got %lld\n", path, DATA_SIZE,
                (long long)st.st_size);
        return -1;
    }
    errno = 0;
    n = glfs_pread(fd, buf, sizeof(buf), 0, 0, NULL);
    if (n != (ssize_t)sizeof(buf)) {
        fprintf(stderr, "%s: expected read of %d bytes, got %zd: %s\n", path,
                DATA_SIZE, n, strerror(errno));
        return -1;
    }
    if (memcmp(expected, buf, sizeof(expected)) != 0) {
        fprintf(stderr, "%s: file data changed\n", path);
        return -1;
    }
    return 0;
}

static int
check_ftruncate(glfs_t *fs)
{
    const char *path = "/negative-ftruncate";
    glfs_fd_t *fd = NULL;
    ssize_t ret;
    int rc = -1;

    if (write_file(fs, path, &fd) != 0)
        return -1;

    errno = 0;
    ret = glfs_ftruncate(fd, -1, NULL, NULL);
    if (ret != -1 || errno != EINVAL) {
        fprintf(stderr, "glfs_ftruncate(-1) returned %zd, errno %d (%s)\n", ret,
                errno, strerror(errno));
        goto out;
    }
    if (check_file_unchanged(path, fd) != 0)
        goto out;

    rc = 0;
out:
    glfs_close(fd);
    return rc;
}

static int
check_truncate(glfs_t *fs)
{
    const char *path = "/negative-truncate";
    glfs_fd_t *fd = NULL;
    glfs_fd_t *check_fd = NULL;
    int ret;
    int rc = -1;

    if (write_file(fs, path, &fd) != 0)
        return -1;

    errno = 0;
    ret = glfs_truncate(fs, path, -1);
    if (ret != -1 || errno != EINVAL) {
        fprintf(stderr, "glfs_truncate(-1) returned %d, errno %d (%s)\n", ret,
                errno, strerror(errno));
        goto out;
    }

    check_fd = glfs_open(fs, path, O_RDWR);
    if (check_fd == NULL) {
        fprintf(stderr, "glfs_open(%s) failed: %s\n", path, strerror(errno));
        goto out;
    }
    if (check_file_unchanged(path, check_fd) != 0)
        goto out;

    rc = 0;
out:
    if (check_fd != NULL)
        glfs_close(check_fd);
    if (fd != NULL)
        glfs_close(fd);
    return rc;
}

int
main(int argc, char *argv[])
{
    glfs_t *fs = NULL;
    int rc = 1;

    if (argc != 4) {
        fprintf(stderr, "Usage: %s <host> <volname> <logfile>\n", argv[0]);
        return 1;
    }

    fs = glfs_new(argv[2]);
    if (fs == NULL) {
        fprintf(stderr, "glfs_new failed: %s\n", strerror(errno));
        return 1;
    }
    if (glfs_set_volfile_server(fs, "tcp", argv[1], 24007) != 0) {
        fprintf(stderr, "glfs_set_volfile_server failed: %s\n",
                strerror(errno));
        goto out;
    }
    if (glfs_set_logging(fs, argv[3], 7) != 0) {
        fprintf(stderr, "glfs_set_logging failed: %s\n", strerror(errno));
        goto out;
    }
    if (glfs_init(fs) != 0) {
        fprintf(stderr, "glfs_init failed: %s\n", strerror(errno));
        goto out;
    }

    if (check_ftruncate(fs) != 0)
        goto out;
    if (check_truncate(fs) != 0)
        goto out;

    rc = 0;
out:
    if (fs != NULL)
        glfs_fini(fs);
    return rc;
}
