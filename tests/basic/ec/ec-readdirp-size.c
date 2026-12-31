#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static char buf[8192];

/* List the directory and check the size of the file, which is open as fd. */
static int
check_size(const char *dir, const char *name, int fd, off_t expected)
{
    DIR *d = NULL;
    struct dirent *entry = NULL;
    struct stat st = {
        .st_size = -1,
    };
    ssize_t len = 0;

    d = opendir(dir);
    if (d == NULL) {
        perror("opendir");
        return -1;
    }
    while ((entry = readdir(d)) != NULL) {
        if (strcmp(entry->d_name, name) == 0 &&
            fstatat(dirfd(d), name, &st, 0) != 0) {
            perror("fstatat");
        }
    }
    closedir(d);

    len = pread(fd, buf, sizeof(buf), 0);
    if (st.st_size != expected || len != expected) {
        fprintf(stderr, "expected size %ld, got %ld, read %zd bytes\n",
                (long)expected, (long)st.st_size, len);
        return -1;
    }

    return 0;
}

int
main(int argc, char *argv[])
{
    const char *name = "file";
    int dfd = -1;
    int fd = -1;

    if (argc != 2) {
        fprintf(stderr, "Usage: %s <directory>\n", argv[0]);
        return 1;
    }

    dfd = open(argv[1], O_RDONLY | O_DIRECTORY);
    if (dfd < 0) {
        perror("open directory");
        return 1;
    }
    fd = openat(dfd, name, O_RDWR | O_CREAT | O_EXCL, 0644);
    if (fd < 0) {
        perror("open file");
        return 1;
    }

    /* The file is kept open because closing it updates the bricks. */
    memset(buf, 'x', sizeof(buf));
    if (write(fd, buf, 5000) != 5000) {
        perror("write");
        return 1;
    }
    if (check_size(argv[1], name, fd, 5000) != 0) {
        return 1;
    }

    if (ftruncate(fd, 100) != 0) {
        perror("ftruncate");
        return 1;
    }
    if (check_size(argv[1], name, fd, 100) != 0) {
        return 1;
    }

    return 0;
}
