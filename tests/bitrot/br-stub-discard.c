/*
 * Run discard, zerofill or fallocate on a file through gfapi.
 *
 * With <gate> given, the file is opened first, "<gate>.ready" is created and
 * the fop is sent only once <gate> exists. This allows the object to be marked
 * bad while an fd is already open.
 *
 * Exit status is 0 on success, the errno of a failed fop, or 255 if the fop
 * could not be attempted.
 */

#include <fcntl.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>
#include <glusterfs/api/glfs.h>

#define SETUP_FAILED 255

int
main(int argc, char *argv[])
{
    glfs_t *fs = NULL;
    glfs_fd_t *fd = NULL;
    char ready[PATH_MAX] = {
        0,
    };
    off_t offset = 0;
    size_t len = 0;
    int ret = SETUP_FAILED;
    int ready_fd = -1;
    int i = 0;

    if (argc < 8) {
        fprintf(stderr,
                "usage: %s <host> <volume> <logfile> <path> "
                "<discard|zerofill|fallocate> <offset> <len> [gate]\n",
                argv[0]);
        return SETUP_FAILED;
    }

    offset = strtoll(argv[6], NULL, 0);
    len = strtoull(argv[7], NULL, 0);

    fs = glfs_new(argv[2]);
    if (!fs)
        return SETUP_FAILED;

    if (glfs_set_volfile_server(fs, "tcp", argv[1], 24007) ||
        glfs_set_logging(fs, argv[3], 7) || glfs_init(fs)) {
        perror("glfs_init");
        goto out;
    }

    fd = glfs_open(fs, argv[4], O_RDWR);
    if (!fd) {
        perror("glfs_open");
        goto out;
    }

    if (argc > 8) {
        snprintf(ready, sizeof(ready), "%s.ready", argv[8]);
        ready_fd = open(ready, O_CREAT | O_WRONLY, 0600);
        if (ready_fd < 0) {
            perror("open");
            goto out;
        }
        close(ready_fd);

        for (i = 0; access(argv[8], F_OK) != 0; i++) {
            if (i == 18000) {
                fprintf(stderr, "gate never appeared\n");
                goto out;
            }
            usleep(100000);
        }
    }

    if (strcmp(argv[5], "discard") == 0) {
        ret = glfs_discard(fd, offset, len);
    } else if (strcmp(argv[5], "zerofill") == 0) {
        ret = glfs_zerofill(fd, offset, len);
    } else if (strcmp(argv[5], "fallocate") == 0) {
        ret = glfs_fallocate(fd, 0, offset, len);
    } else {
        fprintf(stderr, "unknown fop %s\n", argv[5]);
        ret = SETUP_FAILED;
        goto out;
    }

    if (ret < 0) {
        ret = errno;
        perror(argv[5]);
    }

out:
    if (fd)
        glfs_close(fd);
    /* No glfs_fini(): it can crash, which would replace the exit status that
     * the test checks. */
    return ret;
}
