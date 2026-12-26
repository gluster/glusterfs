#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glusterfs/api/glfs.h>
#include <glusterfs/api/glfs-handles.h>

static int
init_glfs(const char *hostname, const char *volname, const char *logfile,
          glfs_t **fs_out)
{
    glfs_t *fs = NULL;

    fs = glfs_new(volname);
    if (!fs) {
        fprintf(stderr, "glfs_new failed\n");
        return -1;
    }
    if (glfs_set_volfile_server(fs, "tcp", hostname, 24007) != 0) {
        fprintf(stderr, "glfs_set_volfile_server failed\n");
        return -1;
    }
    if (glfs_set_logging(fs, logfile, 7) != 0) {
        fprintf(stderr, "glfs_set_logging failed\n");
        return -1;
    }
    if (glfs_init(fs) != 0) {
        fprintf(stderr, "glfs_init failed\n");
        return -1;
    }
    *fs_out = fs;
    return 0;
}

static int
expect_fsetxattr(glfs_fd_t *fd, const char *name, const void *value,
                 size_t size, int expected_ret, int expected_errno,
                 const char *desc)
{
    int ret = 0;
    int saved_errno = 0;

    errno = 0;
    ret = glfs_fsetxattr(fd, name, value, size, 0);
    saved_errno = errno;
    printf("%s: ret=%d errno=%d\n", desc, ret, saved_errno);
    if (ret != expected_ret) {
        fprintf(stderr, "%s: expected ret=%d, got %d\n", desc, expected_ret,
                ret);
        return 1;
    }
    if ((expected_ret < 0) && (saved_errno != expected_errno)) {
        fprintf(stderr, "%s: expected errno=%d, got %d\n", desc, expected_errno,
                saved_errno);
        return 1;
    }
    return 0;
}

int
main(int argc, char **argv)
{
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    struct stat st = {0};
    char *buf = NULL;
    ssize_t nread = 0;
    int failures = 0;

    if (argc != 5) {
        fprintf(stderr, "usage: %s <host> <vol> <logfile> <file>\n", argv[0]);
        return 2;
    }

    if (init_glfs(argv[1], argv[2], argv[3], &fs) != 0)
        return 2;

    fd = glfs_open(fs, argv[4], O_RDONLY);
    if (!fd) {
        fprintf(stderr, "glfs_open failed: %s\n", strerror(errno));
        return 2;
    }

    failures += expect_fsetxattr(fd, "glusterfs.ec.readmask", "999:1", 6, -1,
                                 EINVAL, "invalid readmask");
    failures += expect_fsetxattr(fd, "glusterfs.ec.readmask", ":", 2, 0, 0,
                                 "default readmask");
    failures += expect_fsetxattr(fd, "user.test", "v", 1, 0, 0,
                                 "non-readmask xattr");
    failures += expect_fsetxattr(fd, "glusterfs.ec.readmask", "0:1:2:3", 8, 0,
                                 0, "valid readmask");

    if (glfs_fstat(fd, &st) != 0) {
        fprintf(stderr, "glfs_fstat failed: %s\n", strerror(errno));
        failures++;
    } else if (st.st_size <= 0) {
        fprintf(stderr, "unexpected file size: %lld\n", (long long)st.st_size);
        failures++;
    } else {
        buf = calloc(1, st.st_size);
        if (!buf) {
            fprintf(stderr, "calloc failed\n");
            failures++;
        } else {
            nread = glfs_pread(fd, buf, st.st_size, 0, 0, NULL);
            printf("glfs_pread: ret=%zd expected=%lld\n", nread,
                   (long long)st.st_size);
            if (nread != st.st_size) {
                fprintf(stderr, "glfs_pread failed: %s\n", strerror(errno));
                failures++;
            }
            free(buf);
        }
    }

    glfs_close(fd);
    fflush(stdout);
    return (failures == 0) ? 0 : 1;
}
