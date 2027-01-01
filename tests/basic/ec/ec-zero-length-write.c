#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <glusterfs/api/glfs.h>

#define DATA_SIZE 4096

static int
check_empty_file(glfs_t *fs, const char *path)
{
    const off_t offsets[] = {1024, 500, 1500};
    glfs_fd_t *fd = NULL;
    struct stat st = {0};
    char byte = 'x';
    size_t i;
    int rc = -1;

    glfs_unlink(fs, path);
    fd = glfs_creat(fs, path, O_RDWR, 0644);
    if (fd == NULL) {
        fprintf(stderr, "glfs_creat(%s) failed: %s\n", path, strerror(errno));
        return -1;
    }

    for (i = 0; i < sizeof(offsets) / sizeof(offsets[0]); i++) {
        ssize_t ret;

        errno = 0;
        ret = glfs_pwrite(fd, &byte, 0, offsets[i], 0, NULL, NULL);
        if (ret != 0) {
            fprintf(stderr, "glfs_pwrite(len=0, off=%lld) returned %zd: %s\n",
                    (long long)offsets[i], ret, strerror(errno));
            goto out;
        }
        if (glfs_fsync(fd, NULL, NULL) != 0) {
            fprintf(stderr, "glfs_fsync failed: %s\n", strerror(errno));
            goto out;
        }
        if (glfs_fstat(fd, &st) != 0) {
            fprintf(stderr, "glfs_fstat failed: %s\n", strerror(errno));
            goto out;
        }
        if (st.st_size != 0) {
            fprintf(stderr,
                    "zero-length write at offset %lld extended file to %lld "
                    "bytes\n",
                    (long long)offsets[i], (long long)st.st_size);
            goto out;
        }
    }

    rc = 0;
out:
    glfs_close(fd);
    return rc;
}

static int
check_existing_file(glfs_t *fs, const char *path)
{
    unsigned char data[DATA_SIZE];
    unsigned char check[DATA_SIZE];
    glfs_fd_t *fd = NULL;
    struct stat st = {0};
    char byte = 'x';
    size_t i;
    int rc = -1;

    for (i = 0; i < sizeof(data); i++)
        data[i] = (unsigned char)(i & 0xff);

    glfs_unlink(fs, path);
    fd = glfs_creat(fs, path, O_RDWR, 0644);
    if (fd == NULL) {
        fprintf(stderr, "glfs_creat(%s) failed: %s\n", path, strerror(errno));
        return -1;
    }

    if (glfs_pwrite(fd, data, sizeof(data), 0, 0, NULL, NULL) !=
        (ssize_t)sizeof(data)) {
        fprintf(stderr, "initial glfs_pwrite failed: %s\n", strerror(errno));
        goto out;
    }
    if (glfs_fsync(fd, NULL, NULL) != 0) {
        fprintf(stderr, "initial glfs_fsync failed: %s\n", strerror(errno));
        goto out;
    }

    if (glfs_pwrite(fd, &byte, 0, 8192, 0, NULL, NULL) != 0) {
        fprintf(stderr, "zero-length glfs_pwrite failed: %s\n",
                strerror(errno));
        goto out;
    }
    if (glfs_fsync(fd, NULL, NULL) != 0) {
        fprintf(stderr, "glfs_fsync failed: %s\n", strerror(errno));
        goto out;
    }
    if (glfs_fstat(fd, &st) != 0) {
        fprintf(stderr, "glfs_fstat failed: %s\n", strerror(errno));
        goto out;
    }
    if (st.st_size != DATA_SIZE) {
        fprintf(stderr,
                "zero-length write at offset 8192 changed file size from %d "
                "to %lld\n",
                DATA_SIZE, (long long)st.st_size);
        goto out;
    }
    if (glfs_pread(fd, check, sizeof(check), 0, 0, NULL) !=
            (ssize_t)sizeof(check) ||
        memcmp(data, check, sizeof(data)) != 0) {
        fprintf(stderr, "existing file data changed after zero-length write\n");
        goto out;
    }

    rc = 0;
out:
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

    if (check_empty_file(fs, "/zero-length-write") != 0)
        goto out;
    if (check_existing_file(fs, "/zero-length-write-existing") != 0)
        goto out;

    rc = 0;
out:
    if (fs != NULL)
        glfs_fini(fs);
    return rc;
}
