#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifndef F_OFD_SETLK
#define F_OFD_SETLK 37
#define F_OFD_GETLK 36
#endif

static long long
now_ms(void)
{
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int
set_ofd_lock(int fd, short type, off_t start, off_t len)
{
    struct flock fl = {
        .l_type = type,
        .l_whence = SEEK_SET,
        .l_start = start,
        .l_len = len,
    };

    if (fcntl(fd, F_OFD_SETLK, &fl) == 0)
        return 0;
    fprintf(stderr, "F_OFD_SETLK type=%d failed: %s\n", type, strerror(errno));
    return -1;
}

static int
query_write_conflict(int fd, off_t start, off_t len, int *type)
{
    struct flock fl = {
        .l_type = F_WRLCK,
        .l_whence = SEEK_SET,
        .l_start = start,
        .l_len = len,
    };

    if (fcntl(fd, F_OFD_GETLK, &fl) != 0)
        return -errno;
    *type = fl.l_type;
    return 0;
}

static long long
wait_unlock(int fd, off_t start, off_t len, long long timeout_ms)
{
    long long begin = now_ms();
    int type;
    int ret;

    for (;;) {
        ret = query_write_conflict(fd, start, len, &type);
        if (ret == 0 && type == F_UNLCK)
            return now_ms() - begin;
        if (ret < 0 && ret != -EINTR && ret != -EIO)
            return -1;
        if (now_ms() - begin >= timeout_ms)
            return -1;
        usleep(10000);
    }
}

static int
scenario_simple(const char *path, off_t start, off_t len, long long timeout_ms,
                long long threshold_ms)
{
    int owner = -1;
    int observer = -1;
    int type;
    long long begin;
    long long elapsed;
    int rc = 0;

    owner = open(path, O_RDWR);
    if (owner < 0) {
        fprintf(stderr, "open owner failed: %s\n", strerror(errno));
        return 2;
    }
    if (set_ofd_lock(owner, F_RDLCK, start, len) != 0) {
        close(owner);
        return 2;
    }
    observer = open(path, O_RDWR);
    if (observer < 0) {
        fprintf(stderr, "open pre-close observer failed: %s\n",
                strerror(errno));
        close(owner);
        return 2;
    }
    if (query_write_conflict(observer, start, len, &type) != 0) {
        fprintf(stderr, "F_OFD_GETLK failed before close\n");
        close(observer);
        close(owner);
        return 2;
    }
    printf("simple: held_lock_type=%s\n",
           type == F_RDLCK ? "RDLCK" : (type == F_UNLCK ? "UNLCK" : "OTHER"));
    if (type != F_RDLCK) {
        close(observer);
        close(owner);
        return 2;
    }

    begin = now_ms();
    close(owner);
    owner = -1;
    elapsed = now_ms() - begin;
    {
        long long wait = wait_unlock(observer, start, len, timeout_ms);

        if (wait < 0) {
            elapsed = -1;
        } else {
            elapsed += wait;
        }
    }
    printf("simple: elapsed_ms=%lld threshold_ms=%lld\n", elapsed,
           threshold_ms);
    if (elapsed < 0 || elapsed > threshold_ms)
        rc = 1;
    close(observer);
    return rc;
}

static int
scenario_dup(const char *path, off_t start, off_t len, long long timeout_ms,
             long long threshold_ms)
{
    int owner = -1;
    int alias = -1;
    int observer = -1;
    int type;
    int ret;
    long long begin;
    long long elapsed;
    int rc = 0;

    owner = open(path, O_RDWR);
    if (owner < 0)
        return 2;
    alias = dup(owner);
    if (alias < 0) {
        close(owner);
        return 2;
    }
    if (set_ofd_lock(owner, F_RDLCK, start, len) != 0) {
        close(alias);
        close(owner);
        return 2;
    }
    close(owner);
    owner = -1;

    observer = open(path, O_RDWR);
    if (observer < 0) {
        close(alias);
        return 2;
    }
    usleep(200000);
    type = F_UNLCK;
    ret = query_write_conflict(observer, start, len, &type);
    if (ret != 0) {
        printf("dup: alias_lock_query_errno=%d\n", -ret);
        rc = 1;
    } else if (type != F_RDLCK) {
        printf("dup: alias_lock_type=WRONG\n");
        rc = 1;
    } else {
        printf("dup: alias_lock_type=RDLCK\n");
    }

    begin = now_ms();
    close(alias);
    alias = -1;
    elapsed = now_ms() - begin;
    {
        long long wait = wait_unlock(observer, start, len, timeout_ms);

        if (wait < 0) {
            elapsed = -1;
        } else {
            elapsed += wait;
        }
    }
    printf("dup: elapsed_ms=%lld threshold_ms=%lld\n", elapsed, threshold_ms);
    if (elapsed < 0 || elapsed > threshold_ms)
        rc = 1;
    close(observer);
    return rc;
}

int
main(int argc, char **argv)
{
    long long threshold_ms;
    long long timeout_ms;
    int rc = 0;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc < 4 || argc > 5) {
        fprintf(stderr,
                "usage: %s <simple-file> <dup-file> <threshold_ms> "
                "[<max_wait_ms>]\n",
                argv[0]);
        return 2;
    }
    threshold_ms = atoll(argv[3]);
    timeout_ms = argc == 5 ? atoll(argv[4]) : 8000;
    if (threshold_ms <= 0 || timeout_ms < threshold_ms)
        return 2;

    rc |= scenario_simple(argv[1], 201, 1, timeout_ms, threshold_ms);
    rc |= scenario_dup(argv[2], 201, 1, timeout_ms, threshold_ms);
    fflush(stdout);
    return rc;
}
