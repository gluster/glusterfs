/*
   Copyright (c) 2020 Red Hat, Inc. <http://www.redhat.com>
   This file is part of GlusterFS.

   This file is licensed to you under your choice of the GNU Lesser
   General Public License, version 3 or any later version (LGPLv3 or
   later), or the GNU General Public License, version 2 (GPLv2), in all
   cases as published by the Free Software Foundation.
*/
#ifndef _POSIX_IO_URING_H
#define _POSIX_IO_URING_H

#define POSIX_URING_MAX_ENTRIES 512
int
posix_io_uring_on(xlator_t *this);

int
posix_io_uring_off(xlator_t *this);

#endif /* _POSIX_IO_URING_H */
