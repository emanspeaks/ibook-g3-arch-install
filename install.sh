#!/bin/bash
# Stop at the first failed step instead of carrying on to "Install complete!".
set -euo pipefail
trap 'echo "Install failed at line $LINENO." >&2' ERR

echo "Script version: 1.0.1"

# No nap in the idle loop while installing either: it is suspected of the G3's lockups and
# idle-task panics.
sysctl -q kernel.powersave-nap=0 || true

read -p "Enter hostname: " NEW_HOSTNAME
echo
read -sp "Enter root password: " ROOT_PASSWORD
echo

# block size is 512 bytes, total blocks is 78140160
# start block for root partition is block 57408 = 64 + 28*1024*2
# start block for swap partition is block 71360576 = 57408 + 71303168
# swap size is 6779584 [blocks] = 78140160 - 71360576
umount /dev/sda2 || true
umount /dev/sda3 || true
swapoff -a
# Clear any old partition map so mac-fdisk asks the same questions on every
# disk: its "i" asks to confirm only when a map exists.
dd if=/dev/zero of=/dev/sda bs=512 count=64 conv=fsync
mac-fdisk /dev/sda <<EOF
i

C
64
28M
bootstrap
Apple_Bootstrap
c
57408
34G
root
c
71360576
6779584
swap
w
y
p
q
EOF
hformat /dev/sda2
mkfs.ext4 -F /dev/sda3
mkswap /dev/sda4
swapon /dev/sda4
sync
sync
sync
echo
echo "Disk setup complete. Continuing with installation in 10 seconds..."
sleep 10  # to ensure i can see any errors in disk setup before proceeding

timedatectl
mount /dev/sda3 /mnt

mkdir -p /mnt/usr/local/share/kbd/keymaps
cat > /mnt/usr/local/share/kbd/keymaps/ibook.map <<EOF
include "/usr/share/kbd/keymaps/i386/qwerty/us.map.gz"

alt keycode 65 = Console_1
control alt keycode 65 = Console_1
alt keycode 66 = Console_2
control alt keycode 66 = Console_2
alt keycode 67 = Console_3
control alt keycode 67 = Console_3
EOF
mkdir -p /usr/local/share/kbd/keymaps
cp /mnt/usr/local/share/kbd/keymaps/ibook.map /usr/local/share/kbd/keymaps/ibook.map
echo "KEYMAP=/usr/local/share/kbd/keymaps/ibook.map" > /etc/vconsole.conf
# Before pacstrap: mkinitcpio's keymap hook reads it when the kernel is installed.
mkdir -p /mnt/etc
echo "KEYMAP=/usr/local/share/kbd/keymaps/ibook.map" > /mnt/etc/vconsole.conf

# remove these from the list of packages to install for now
#   linux-firmware \
#   vulkan-radeon \
#   wpa_supplicant \
pacstrap /mnt/ \
  base \
  linux \
  vim \
  grub \
  hfsutils \
  linux-firmware-amdgpu \
  linux-firmware-radeon \
  linux-headers \
  mesa \
  xf86-video-amdgpu \
  openssh \
  git \
  man-db \
  man-pages \
  texinfo \
  btop \
  hyfetch \
  tmux \
  clang \
  cmake \
  llvm \
  lld \
  make \
  which \
  gcc \
  zram-generator

mkdir -p /mnt/boot/grub
mount -w /dev/sda2 /mnt/boot/grub
genfstab -U /mnt > /mnt/etc/fstab
# The swap partition after zram (priority 100), as set by hand on the first install.
sed -i -E 's/^(UUID=\S+\s+none\s+swap\s+)defaults(\s)/\1defaults,pri=5\2/' /mnt/etc/fstab

# Boot messages on screen: no "quiet" (the old default line stays, commented out).
sed -i -E 's/^(GRUB_CMDLINE_LINUX_DEFAULT=.*)$/#\1\nGRUB_CMDLINE_LINUX_DEFAULT=""/' /mnt/etc/default/grub

# Reboot 10 s after a kernel panic instead of halting.
mkdir -p /mnt/etc/default/grub.d
cat > /mnt/etc/default/grub.d/panic.cfg <<'EOF'
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT panic=10"
EOF

# No nap in the idle loop: suspected of the lockups and idle-task panics.
cat > /mnt/etc/sysctl.d/90-no-nap.conf <<'EOF'
kernel.powersave-nap = 0
EOF

IFACE=$(ip -o link show | awk -F': ' '$2 != "lo" {print $2; exit}')
MAC=$(cat /sys/class/net/$IFACE/address)
cat > /mnt/etc/systemd/network/10-${IFACE}.link <<EOF
[Match]
PermanentMACAddress=$MAC

[Link]
Name=eth0
EOF

mkdir -p /mnt/etc/ssh/sshd_config.d
cat > /mnt/etc/ssh/sshd_config.d/root.conf <<EOF
PermitRootLogin yes
PasswordAuthentication yes
EOF

mkdir -p /mnt/opt/zig
curl -fsSL https://raw.githubusercontent.com/emanspeaks/ibook-g3-arch-install/main/zig.sh -o /mnt/opt/zig/build.sh

arch-chroot /mnt <<EOF
set -e
grub-mkconfig -o /boot/grub/grub.cfg
# Extra grub-install arguments from the environment, for example --no-nvram in QEMU, whose
# Open Firmware NVRAM has no "common" partition for the boot device.
grub-install ${GRUB_INSTALL_ARGS:-}
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
hwclock --systohc
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "$NEW_HOSTNAME" > /etc/hostname
echo "$ROOT_PASSWORD" | passwd --stdin root
ln -s /usr/lib/systemd/network/80-wifi-station.network.example /etc/systemd/network/80-wifi-station.network
ln -s /usr/lib/systemd/network/89-ethernet.network.example /etc/systemd/network/89-ethernet.network
systemctl enable sshd
systemctl enable systemd-resolved
systemctl enable systemd-networkd
systemctl enable systemd-timesyncd
useradd -m --system --shell \$(which bash) btop-monitor
EOF

mkdir -p /mnt/root/.config
cat > /mnt/root/.config/hyfetch.json <<EOF
{
    "preset": "rainbow",
    "mode": "rgb",
    "auto_detect_light_dark": false,
    "light_dark": "dark",
    "lightness": 0.65,
    "color_align": {
        "mode": "horizontal"
    },
    "backend": "neofetch",
    "args": null,
    "distro": null,
    "pride_month_disable": false,
    "custom_ascii_path": null
}
EOF
# cp /mnt/root/.config/hyfetch.json /mnt/home/btop-monitor/.config/hyfetch.json
# chown -R btop-monitor:btop-monitor /mnt/home/btop-monitor/

echo "btop" > /mnt/home/btop-monitor/.bash_profile

mkdir -p /mnt/etc/systemd/system/getty@tty1.service.d
cat > /mnt/etc/systemd/system/getty@tty1.service.d/override.conf <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin btop-monitor --noclear %I \$TERM
EOF

# memory optimization stuff
cat > /mnt/etc/sysctl.d/99-low-ram-tuning.conf <<EOF
vm.watermark_scale_factor = 150
vm.vfs_cache_pressure = 150
vm.swappiness = 10
vm.min_free_kbytes = 8192
vm.page-cluster = 0
EOF
cat > /mnt/etc/systemd/zram-generator.conf <<EOF
[zram0]
zram-size = 128
compression-algorithm = lzo-rle
swap-priority = 100
fs-type = swap
EOF
# consider setting pri=5 in fstab for the swap partition to ensure the zram
# swap is preferred over the disk swap, but not sure if it's necessary with
# the low swappiness setting above
#UUID=your-uuid-here  none  swap  defaults,pri=5  0  0

sync
sync
sync
umount -R /mnt
hmount /dev/sda2
hattrib -t tbxi :grub
hattrib -b :
humount
echo "Install complete!"
# echo "Press any key to reboot..."
# read -srn 1
# reboot
