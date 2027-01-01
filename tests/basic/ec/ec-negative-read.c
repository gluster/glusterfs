#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <glusterfs/api/glfs.h>

#define DATA_SIZE 4096

int
main(int argc, char *argv[])
{
    unsigned char data[DATA_SIZE];
    unsigned char check[DATA_SIZE];
    unsigned char small[16];
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    struct stat st = {0};
    const char *path = "/negative-read";
    ssize_t ret;
    size_t i;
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

    for (i = 0; i < sizeof(data); i++)
        data[i] = (unsigned char)((i * 5 + 1) & 0xff);

    glfs_unlink(fs, path);
    fd = glfs_creat(fs, path, O_RDWR, 0644);
    if (fd == NULL) {
        fprintf(stderr, "glfs_creat(%s) failed: %s\n", path, strerror(errno));
        goto out;
    }
    if (glfs_pwrite(fd, data, sizeof(data), 0, 0, NULL, NULL) !=
        (ssize_t)sizeof(data)) {
        fprintf(stderr, "glfs_pwrite failed: %s\n", strerror(errno));
        goto out;
    }
    if (glfs_fsync(fd, NULL, NULL) != 0) {
        fprintf(stderr, "glfs_fsync failed: %s\n", strerror(errno));
        goto out;
    }

    errno = 0;
    ret = glfs_pread(fd, small, sizeof(small), -1, 0, NULL);
    if (ret != -1 || errno != EINVAL) {
        fprintf(stderr, "glfs_pread(offset=-1) returned %zd, errno %d (%s)\n",
                ret, errno, strerror(errno));
        goto out;
    }

    if (glfs_fstat(fd, &st) != 0) {
        fprintf(stderr, "glfs_fstat failed: %s\n", strerror(errno));
        goto out;
    }
    if (st.st_size != DATA_SIZE) {
        fprintf(stderr, "expected size %d, got %lld\n", DATA_SIZE,
                (long long)st.st_size);
        goto out;
    }
    errno = 0;
    ret = glfs_pread(fd, check, sizeof(check), 0, 0, NULL);
    if (ret != (ssize_t)sizeof(check)) {
        fprintf(stderr, "valid glfs_pread returned %zd: %s\n", ret,
                strerror(errno));
        goto out;
    }
    if (memcmp(data, check, sizeof(data)) != 0) {
        fprintf(stderr, "file data changed after negative-offset read\n");
        goto out;
    }

    rc = 0;
out:
    if (fd != NULL)
        glfs_close(fd);
    if (fs != NULL)
        glfs_fini(fs);
    return rc;
}
