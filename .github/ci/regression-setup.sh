#!/bin/bash
set -euo pipefail

sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    acl attr bc bind9-host gdb iproute2 libxml2-utils lvm2 net-tools nfs-common openssh-client \
    openssh-server procps psmisc python3-flask python3-prettytable \
    python3-requests python3-xattr rpcbind rsync thin-provisioning-tools \
    xfsprogs xxd xxhash yajl-tools

# The tests expect GNU coreutils, not the Rust one Ubuntu ships by default
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-remove-essential \
    coreutils-from-gnu coreutils-from-uutils-

# gluster-georep-sshkey and gluster-mountbroker import modules from the prefix
ls -d /build/install/lib/python3*/site-packages |
    sudo tee "$(python3 -c 'import site; print(site.getsitepackages()[0])')/glusterfs.pth"

sudo truncate -s 11G /var/data
sudo mkfs.xfs -q /var/data
sudo mkdir -p /d
sudo mount -o loop /var/data /d
sudo mkdir -p /d/backends

sudo sysctl -w kernel.core_pattern=/%E-%p.core
sudo systemctl stop nfs-server || true
sudo systemctl start rpcbind

# geo-replication tests run gluster commands as root over SSH
sudo mkdir -p /root/.ssh
sudo ssh-keygen -q -t rsa -N '' -f /root/.ssh/id_rsa
sudo cp /root/.ssh/id_rsa.pub /root/.ssh/authorized_keys
sudo sed -i 's|^PATH="\?|&/build/install/sbin:/build/install/bin:|' /etc/environment
# The non-root geo-replication test copies its key using a password for user nroot
sudo tee /etc/ssh/sshd_config.d/00-regression.conf << 'EOF'
PermitRootLogin prohibit-password
Match User nroot
    PasswordAuthentication yes
EOF
sudo systemctl restart ssh
