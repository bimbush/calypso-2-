#!/usr/bin/env bash
# ============================================================================
#   Calypso Linux - ISO build script
#   Arch-based | KDE Plasma | AUR ready | Calamares + calypsoinstall (TUI)
#
#   Run on an Arch Linux machine (or Arch VM/container) as a NORMAL user
#   with sudo access:
#
#       chmod +x calypso-build.sh
#       ./calypso-build.sh
#
#   Options:
#       --profile-only   only generate the archiso profile (no AUR, no ISO)
#       --skip-aur       reuse packages already in ./calypso-work/localrepo
#       -h, --help
# ============================================================================
set -euo pipefail

WORK="${WORK:-$PWD/calypso-work}"
OUT="${OUT:-$PWD/out}"
PROFILE="$WORK/profile"
LOCALREPO="$WORK/localrepo"
RELENG="${RELENG:-/usr/share/archiso/configs/releng}"
AUR_PKGS=(yay-bin calamares)

PROFILE_ONLY=0
SKIP_AUR=0
for arg in "$@"; do
  case "$arg" in
    --profile-only) PROFILE_ONLY=1 ;;
    --skip-aur)     SKIP_AUR=1 ;;
    -h|--help)      sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

c_cyan=$'\e[36m'; c_blue=$'\e[34m'; c_off=$'\e[0m'
say() { echo "${c_cyan}==>${c_off} $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[[ $EUID -ne 0 ]] || die "Run as a normal user, not root (makepkg refuses to run as root)."

# ----------------------------------------------------------------------------
check_deps() {
  local missing=()
  for bin in mkarchiso makepkg git repo-add sudo; do
    command -v "$bin" >/dev/null || missing+=("$bin")
  done
  if ((${#missing[@]})); then
    die "Missing: ${missing[*]}  ->  sudo pacman -S --needed archiso base-devel git"
  fi
}

# ----------------------------------------------------------------------------
build_aur() {
  say "Building AUR packages into a local repo (${AUR_PKGS[*]})"
  mkdir -p "$LOCALREPO" "$WORK/aur"
  for pkg in "${AUR_PKGS[@]}"; do
    rm -rf "$WORK/aur/$pkg"
    git clone --depth 1 "https://aur.archlinux.org/$pkg.git" "$WORK/aur/$pkg"
    ( cd "$WORK/aur/$pkg" && makepkg -sf --noconfirm --needed )
    cp -f "$WORK/aur/$pkg"/*.pkg.tar.zst "$LOCALREPO/"
  done
  rm -f "$LOCALREPO"/calypso-local.db* "$LOCALREPO"/calypso-local.files*
  repo-add "$LOCALREPO/calypso-local.db.tar.gz" "$LOCALREPO"/*.pkg.tar.zst
}

# ----------------------------------------------------------------------------
make_profile() {
  say "Generating archiso profile"
  [[ -d "$RELENG" ]] || die "releng profile not found at $RELENG (install the archiso package)"
  rm -rf "$PROFILE"
  mkdir -p "$WORK"
  cp -r "$RELENG" "$PROFILE"
  local A="$PROFILE/airootfs"
  mkdir -p "$A"

  # ---- remove releng bits that conflict with a desktop distro ---------------
  find "$A/etc/systemd/system" \( -name 'iwd.service' -o -name 'systemd-networkd.service' \
       -o -name 'systemd-networkd-wait-online.service' -o -name 'sshd.service' \) -delete 2>/dev/null || true
  rm -f "$A/etc/ssh/sshd_config.d/10-archiso.conf"
  rm -rf "$A/etc/systemd/network" 2>/dev/null || true

  # ---- profiledef -----------------------------------------------------------
  sed -i 's|^iso_name=.*|iso_name="calypso"|;
          s|^iso_label=.*|iso_label="CALYPSO_$(date +%Y%m)"|;
          s|^iso_publisher=.*|iso_publisher="Calypso Linux"|;
          s|^iso_application=.*|iso_application="Calypso Live/Install Medium"|' "$PROFILE/profiledef.sh"
  sed -i '/^airootfs_image_type=/d;/^airootfs_image_tool_options=/d' "$PROFILE/profiledef.sh"
  cat >> "$PROFILE/profiledef.sh" <<'CALYPSO_EOF'

# --- Calypso additions ---
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')
file_permissions+=(
  ["/home/liveuser"]="1000:1000:750"
  ["/home/liveuser/Desktop/install-calypso.desktop"]="1000:1000:755"
  ["/etc/sudoers.d/10-liveuser"]="0:0:440"
  ["/etc/sudoers.d/10-wheel"]="0:0:440"
  ["/usr/local/bin/calypso-install"]="0:0:755"
  ["/usr/local/bin/calypsoinstall"]="0:0:755"
  ["/home/liveuser/Desktop/install-calypso-terminal.desktop"]="1000:1000:755"
  ["/usr/local/bin/calypso-pre-initcpio"]="0:0:755"
  ["/usr/local/bin/calypso-post-install"]="0:0:755"
  ["/usr/local/bin/calypso-firstboot"]="0:0:755"
)
CALYPSO_EOF

  # ---- rebrand boot menus ---------------------------------------------------
  for d in syslinux efiboot grub; do
    [[ -d "$PROFILE/$d" ]] && grep -rl "Arch Linux" "$PROFILE/$d" 2>/dev/null | xargs -r sed -i 's/Arch Linux/Calypso/g'
  done

  # ---- packages -------------------------------------------------------------
  cat > "$PROFILE/packages.x86_64" <<'CALYPSO_EOF'
# ---- base system ----
base
linux
linux-headers
linux-firmware
sof-firmware
intel-ucode
amd-ucode
mkinitcpio
mkinitcpio-archiso
sudo
base-devel
git
nano
vim
bash-completion
man-db
man-pages
less
wget
curl
rsync
unzip
zip
p7zip
unrar
htop
btop
fastfetch
openssh
usbutils
pciutils
lshw
reflector
pacman-contrib
arch-install-scripts
terminus-font
dialog

# ---- boot / live ----
syslinux
memtest86+
memtest86+-efi
edk2-shell
grub
efibootmgr
os-prober

# ---- filesystems / disks ----
dosfstools
e2fsprogs
btrfs-progs
xfsprogs
ntfs-3g
exfatprogs
mtools
parted
gptfdisk
cryptsetup
lvm2

# ---- network / security / hardware ----
networkmanager
networkmanager-openvpn
wireless_tools
wpa_supplicant
modemmanager
ufw
bluez
bluez-utils
power-profiles-daemon
fwupd
zram-generator
cups
cups-filters
ghostscript
system-config-printer
xdg-user-dirs
xdg-utils

# ---- audio ----
pipewire
pipewire-alsa
pipewire-pulse
pipewire-jack
wireplumber
gst-plugin-pipewire
alsa-utils

# ---- graphics ----
mesa
vulkan-icd-loader
vulkan-radeon
vulkan-intel
intel-media-driver
xorg-server
xorg-xwayland

# ---- desktop: KDE Plasma ----
plasma-meta
sddm
sddm-kcm
plasma-systemmonitor
kde-gtk-config
breeze-gtk
xdg-desktop-portal-kde
xdg-desktop-portal-gtk
bluedevil
print-manager
konsole
dolphin
kate
ark
gwenview
okular
spectacle
kcalc
partitionmanager
kdeconnect
ffmpegthumbs
kdegraphics-thumbnailers
packagekit-qt6
flatpak

# ---- apps ----
firefox
vlc
libreoffice-fresh

# ---- codecs ----
ffmpeg
gst-plugins-base
gst-plugins-good
gst-plugins-bad
gst-plugins-ugly
gst-libav

# ---- fonts ----
noto-fonts
noto-fonts-emoji
noto-fonts-cjk
ttf-liberation
ttf-dejavu
ttf-jetbrains-mono-nerd

# ---- from the local AUR repo (built by this script) ----
yay-bin
calamares
CALYPSO_EOF

  # ---- pacman.conf used to BUILD the ISO (has the local AUR repo) -----------
  cat > "$PROFILE/pacman.conf" <<CALYPSO_EOF
[options]
HoldPkg           = pacman glibc
Architecture      = auto
ParallelDownloads = 5
SigLevel          = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist

[calypso-local]
SigLevel = Optional TrustAll
Server = file://$LOCALREPO
CALYPSO_EOF

  # ---- pacman.conf the INSTALLED system ships with --------------------------
  mkdir -p "$A/etc"
  cat > "$A/etc/pacman.conf" <<'CALYPSO_EOF'
[options]
HoldPkg           = pacman glibc
Architecture      = auto
CheckSpace
Color
ILoveCandy
VerbosePkgLists
ParallelDownloads = 10
SigLevel          = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
CALYPSO_EOF

  # ---- identity / branding --------------------------------------------------
  cat > "$A/etc/os-release" <<'CALYPSO_EOF'
NAME="Calypso"
PRETTY_NAME="Calypso Linux"
ID=calypso
ID_LIKE=arch
BUILD_ID=rolling
ANSI_COLOR="38;2;0;200;220"
HOME_URL="https://github.com/calypso-linux"
LOGO=calypso
CALYPSO_EOF
  printf 'Calypso Linux \\r (\\l)\n\n' > "$A/etc/issue"
  echo "calypso" > "$A/etc/hostname"

  mkdir -p "$A/usr/share/calypso" "$A/etc/fastfetch"

  # ASCII wordmark (shown at TTY login via /etc/motd)
  cat > "$A/usr/share/calypso/banner.txt" <<'CALYPSO_EOF'

  ____         _
 / ___|  __ _ | | _   _  _ __   ___   ___
| |     / _` || || | | || '_ \ / __| / _ \
| |___ | (_| || || |_| || |_) |\__ \| (_) |
 \____| \__,_||_| \__, || .__/ |___/ \___/
                  |___/ |_|
        ~ smooth sailing on Arch ~

CALYPSO_EOF
  cp "$A/usr/share/calypso/banner.txt" "$A/etc/motd"
  cat >> "$A/etc/motd" <<'CALYPSO_EOF'
  Install Calypso:  calypsoinstall  (terminal)   |   calypso-install  (graphical)

CALYPSO_EOF

  # ASCII logo mark for fastfetch ($1 = cyan, $2 = blue)
  cat > "$A/usr/share/calypso/logo.txt" <<'CALYPSO_EOF'
$2               .-=====-.
$2            .-===========-.
$2           (===============)
$2            '-===========-'
$2               '-=====-'

$1  ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
$1    ~~~~~~   ~~~~~~~~~   ~~~~~~
$1  .-~~-.__.-~~-.__.-~~-.__.-~~-.__
$1       '-~~-'   '-~~-'   '-~~-'
CALYPSO_EOF

  cat > "$A/etc/fastfetch/config.jsonc" <<'CALYPSO_EOF'
{
  "$schema": "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json",
  "logo": {
    "type": "file",
    "source": "/usr/share/calypso/logo.txt",
    "color": { "1": "cyan", "2": "blue" },
    "padding": { "top": 1, "right": 3 }
  },
  "modules": [
    "title", "separator", "os", "host", "kernel", "uptime", "packages",
    "shell", "de", "wm", "terminal", "cpu", "gpu", "memory", "disk",
    "break", "colors"
  ]
}
CALYPSO_EOF

  # ---- system tuning --------------------------------------------------------
  mkdir -p "$A/etc/systemd"
  cat > "$A/etc/systemd/zram-generator.conf" <<'CALYPSO_EOF'
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
CALYPSO_EOF

  mkdir -p "$A/etc/sysctl.d"
  cat > "$A/etc/sysctl.d/99-calypso.conf" <<'CALYPSO_EOF'
vm.swappiness = 100
vm.page-cluster = 0
CALYPSO_EOF

  mkdir -p "$A/etc/xdg/reflector"
  cat > "$A/etc/xdg/reflector/reflector.conf" <<'CALYPSO_EOF'
--save /etc/pacman.d/mirrorlist
--protocol https
--country Worldwide
--latest 20
--sort rate
CALYPSO_EOF

  mkdir -p "$A/etc/ufw"
  cat > "$A/etc/ufw/ufw.conf" <<'CALYPSO_EOF'
ENABLED=yes
LOGLEVEL=low
CALYPSO_EOF

  mkdir -p "$A/etc/default"
  cat > "$A/etc/default/grub" <<'CALYPSO_EOF'
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR="Calypso"
GRUB_CMDLINE_LINUX_DEFAULT="quiet loglevel=3"
GRUB_CMDLINE_LINUX=""
GRUB_PRELOAD_MODULES="part_gpt part_msdos"
GRUB_TIMEOUT_STYLE=menu
GRUB_TERMINAL_INPUT=console
GRUB_GFXMODE=auto
GRUB_GFXPAYLOAD_LINUX=keep
GRUB_DISABLE_OS_PROBER=false
CALYPSO_EOF

  # ---- sudo -----------------------------------------------------------------
  mkdir -p "$A/etc/sudoers.d"
  echo '%wheel ALL=(ALL:ALL) ALL'      > "$A/etc/sudoers.d/10-wheel"
  echo 'liveuser ALL=(ALL) NOPASSWD: ALL' > "$A/etc/sudoers.d/10-liveuser"

  # ---- live user ------------------------------------------------------------
  echo 'liveuser:x:1000:1000:Live User:/home/liveuser:/bin/bash' >> "$A/etc/passwd"
  echo 'liveuser:x:1000:'                                        >> "$A/etc/group"
  echo 'liveuser:!::'                                            >> "$A/etc/gshadow"
  echo 'liveuser::14871::::::'                                   >> "$A/etc/shadow"
  sed -i 's/^root:[^:]*:/root:!*:/' "$A/etc/shadow"   # root locked, use sudo

  mkdir -p "$A/etc/sddm.conf.d"
  cat > "$A/etc/sddm.conf.d/autologin.conf" <<'CALYPSO_EOF'
[Autologin]
User=liveuser
Session=plasma
Relogin=false
CALYPSO_EOF

  # ---- services enabled in the live ISO (installer enables them on target) --
  local S="$A/etc/systemd/system"
  mkdir -p "$S/multi-user.target.wants" "$S/bluetooth.target.wants"
  ln -sf /usr/lib/systemd/system/graphical.target     "$S/default.target"
  ln -sf /usr/lib/systemd/system/sddm.service         "$S/display-manager.service"
  ln -sf /usr/lib/systemd/system/NetworkManager.service "$S/multi-user.target.wants/NetworkManager.service"
  ln -sf /usr/lib/systemd/system/bluetooth.service    "$S/bluetooth.target.wants/bluetooth.service"

  cat > "$S/calypso-firstboot.service" <<'CALYPSO_EOF'
[Unit]
Description=Calypso first boot setup (Flathub etc.)
After=network-online.target
Wants=network-online.target
ConditionPathExists=!/var/lib/calypso-firstboot.done

[Service]
Type=oneshot
ExecStart=/usr/local/bin/calypso-firstboot

[Install]
WantedBy=multi-user.target
CALYPSO_EOF

  mkdir -p "$A/usr/local/bin"
  cat > "$A/usr/local/bin/calypso-firstboot" <<'CALYPSO_EOF'
#!/bin/bash
# Runs once, with network, on the first boot of an installed Calypso system.
flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo || exit 0
systemctl enable --now reflector.timer 2>/dev/null || true
touch /var/lib/calypso-firstboot.done
CALYPSO_EOF

  cat > "$A/usr/local/bin/calypso-install" <<'CALYPSO_EOF'
#!/bin/bash
exec sudo -E calamares "$@"
CALYPSO_EOF

  # ---- calypsoinstall: terminal installer (like archinstall) -----------------
  cat > "$A/usr/local/bin/calypsoinstall" <<'CALYPSO_INSTALLER_EOF'
#!/usr/bin/env bash
# =============================================================================
#  calypsoinstall - Calypso Linux terminal installer
#
#  Installs the running live system onto a disk. No internet connection needed:
#  the installed system is a copy of the ISO's own root filesystem.
# =============================================================================
set -uo pipefail

VERSION="1.0"
MNT="/mnt"
SFS="/run/archiso/bootmnt/arch/x86_64/airootfs.sfs"
ISO_KERNEL="/run/archiso/bootmnt/arch/boot/x86_64/vmlinuz-linux"
SFSMNT="/run/calypso-sfs"
LOG="/tmp/calypsoinstall.log"
BACKTITLE="Calypso Linux installer"

c_cyan=$'\e[36m'; c_red=$'\e[31m'; c_off=$'\e[0m'

usage() {
  cat <<'EOF'
calypsoinstall - Calypso Linux terminal installer

Usage:  calypsoinstall [-h|--help] [-v|--version]

Run it from the Calypso live ISO. It asks for a disk, filesystem, hostname,
user, timezone, locale and keyboard layout, then installs Calypso to disk.
Choose Cancel in any step to go back to the previous one.
EOF
}

case "${1:-}" in
  -h|--help)    usage; exit 0 ;;
  -v|--version) echo "calypsoinstall $VERSION"; exit 0 ;;
  "")           ;;
  *)            echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
esac

[[ $EUID -eq 0 ]] || exec sudo -E "$0" "$@"

die() { echo "${c_red}ERROR:${c_off} $*" >&2; echo "Log: $LOG" >&2; exit 1; }

[[ -r $SFS ]] || die "This installer must be run from the Calypso live ISO ($SFS not found)."
command -v dialog >/dev/null || die "'dialog' is missing from the live system."
[[ -t 0 && -t 1 ]] || die "Run calypsoinstall from a terminal."

if [[ -d /sys/firmware/efi/efivars ]]; then BOOTMODE=uefi; else BOOTMODE=bios; fi

# ---- globals filled in by the wizard ----------------------------------------
DISK=""; PARTMODE="auto"; ROOT_PART=""; ESP=""; ESP_FORMAT=1
FS="ext4"; NEWHOST="calypso"; NEWUSER=""; NEWPASS=""
TIMEZONE="UTC"; NEWLOCALE="en_US.UTF-8"; KEYMAP="us"
INSTALL_STARTED=0

# ---- dialog theme -----------------------------------------------------------
DIALOGRC="$(mktemp)"; export DIALOGRC
cat > "$DIALOGRC" <<'RC'
use_shadow = OFF
use_colors = ON
screen_color = (CYAN,BLACK,ON)
dialog_color = (WHITE,BLACK,OFF)
title_color = (CYAN,BLACK,ON)
border_color = (CYAN,BLACK,ON)
border2_color = (CYAN,BLACK,ON)
button_active_color = (BLACK,CYAN,ON)
button_inactive_color = (WHITE,BLACK,OFF)
button_key_active_color = (BLACK,CYAN,ON)
button_label_active_color = (BLACK,CYAN,ON)
item_selected_color = (BLACK,CYAN,ON)
tag_selected_color = (BLACK,CYAN,ON)
tag_color = (CYAN,BLACK,ON)
tag_key_color = (CYAN,BLACK,ON)
tag_key_selected_color = (BLACK,CYAN,ON)
check_selected_color = (BLACK,CYAN,ON)
inputbox_color = (WHITE,BLACK,OFF)
inputbox_border_color = (CYAN,BLACK,ON)
menubox_color = (WHITE,BLACK,OFF)
menubox_border_color = (CYAN,BLACK,ON)
position_indicator_color = (CYAN,BLACK,ON)
RC

# dialog draws on the tty and prints the user's answer on our stdout
dlg() { dialog --backtitle "$BACKTITLE" "$@" 2>&1 >/dev/tty; }
msg() { dlg --title "${2:-Calypso}" --msgbox "$1" 9 64; }

cleanup() {
  rm -f "$DIALOGRC"
  if (( INSTALL_STARTED )); then
    umount -R "$MNT" 2>/dev/null
    mountpoint -q "$SFSMNT" 2>/dev/null && umount "$SFSMNT" 2>/dev/null
  fi
}
trap cleanup EXIT

# =============================================================================
#  Wizard steps. Each returns 0 to continue, 1 to go back.
# =============================================================================
step_welcome() {
  dlg --title "Welcome to Calypso" --yes-label "Start" --no-label "Quit" --yesno \
"Welcome to the Calypso Linux installer.

Boot mode: ${BOOTMODE^^}

Calypso will be installed straight from this ISO, so no internet connection is needed. Choose Cancel / Back in any step to return to the previous one." 14 66
}

step_disk() {
  local bootdev bootdisk="" items=() name size model opts=()
  bootdev=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
  if [[ -n $bootdev ]]; then
    bootdisk=$(lsblk -no PKNAME "$bootdev" 2>/dev/null | head -n1)
    [[ -n $bootdisk ]] || bootdisk=${bootdev##*/}
  fi
  while read -r name size; do
    [[ ${name##*/} == "$bootdisk" ]] && continue
    model=$(lsblk -dno MODEL "$name" 2>/dev/null | sed 's/ *$//')
    items+=("$name" "$size  ${model:-disk}")
  done < <(lsblk -dpnr -o NAME,SIZE,TYPE | awk '$3=="disk" && $1 !~ /zram|\/loop|\/sr[0-9]/ && $2 != "0B" {print $1, $2}')

  if ((${#items[@]} == 0)); then
    msg "No installable disks were found." "No disks"
    return 1
  fi
  [[ -n $DISK ]] && opts=(--default-item "$DISK")
  DISK=$(dlg --title "Select disk" "${opts[@]}" --menu \
    "Choose the disk to install Calypso on:" 18 70 8 "${items[@]}") || return 1
}

step_partmode() {
  local pm
  pm=$(dlg --title "Partitioning" --default-item "$PARTMODE" --menu \
    "How should $DISK be partitioned?" 13 76 2 \
    auto   "Erase the whole disk and partition it automatically" \
    manual "Partition it myself (cfdisk), then pick the partitions") || return 1
  PARTMODE=$pm
  [[ $PARTMODE == manual ]] || return 0

  dlg --title "Manual partitioning" --msgbox \
"cfdisk will open now. Create at least a root partition.
$( [[ $BOOTMODE == uefi ]] && echo "UEFI: also create (or reuse) an EFI System partition (FAT32, ~512M)." \
                           || echo "BIOS + GPT: also create a 1M partition of type 'BIOS boot'." )

Write your changes and quit cfdisk when you are done." 13 70
  cfdisk "$DISK" </dev/tty >/dev/tty 2>/dev/tty
  udevadm settle; partprobe "$DISK" 2>/dev/null; sleep 1

  local items=() name size fstype
  while read -r name size fstype; do
    items+=("$name" "$size  ${fstype:-unformatted}")
  done < <(lsblk -lpn -o NAME,SIZE,TYPE,FSTYPE "$DISK" | awk '$3=="part"{print $1, $2, $4}')
  if ((${#items[@]} == 0)); then
    msg "No partitions found on $DISK." "Manual partitioning"
    return 1
  fi

  ROOT_PART=$(dlg --title "Root partition" --menu \
    "Choose the partition for Calypso's root filesystem (it will be FORMATTED):" 18 70 8 "${items[@]}") || return 1

  if [[ $BOOTMODE == uefi ]]; then
    ESP=$(dlg --title "EFI partition" --menu \
      "Choose the EFI System Partition:" 18 70 8 "${items[@]}") || return 1
    if [[ $ESP == "$ROOT_PART" ]]; then
      msg "The EFI and root partitions must be different." "Error"; return 1
    fi
    if [[ $(lsblk -dno FSTYPE "$ESP") != vfat ]]; then
      ESP_FORMAT=1
    elif dlg --title "EFI partition" --defaultno --yesno \
      "Format the EFI partition?\n\nChoose No to keep it as is (needed if other operating systems boot from it)." 10 64; then
      ESP_FORMAT=1
    else
      ESP_FORMAT=0
    fi
  else
    if [[ $(lsblk -dno PTTYPE "$DISK") == gpt ]] && \
       ! lsblk -lno PARTTYPE "$DISK" | grep -qi '21686148-6449-6e6f-744e-656564454649'; then
      msg "BIOS boot on a GPT disk needs a 1M partition of type 'BIOS boot'. Go back and add one." "Missing BIOS boot partition"
      return 1
    fi
  fi
}

step_fs() {
  local f
  f=$(dlg --title "Filesystem" --default-item "$FS" --menu \
    "Filesystem for the root partition:" 13 70 3 \
    ext4  "Reliable and simple (recommended)" \
    btrfs "Snapshots-ready, zstd compression, @ and @home subvolumes" \
    xfs   "High-performance journaling filesystem") || return 1
  FS=$f
}

step_host() {
  local h
  while true; do
    h=$(dlg --title "Hostname" --inputbox "Computer name (hostname):" 9 60 "$NEWHOST") || return 1
    [[ $h =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,62})$ ]] && break
    msg "Use only letters, digits and '-', and start with a letter or digit." "Invalid hostname"
  done
  NEWHOST=$h
}

step_user() {
  local u p1 p2
  while true; do
    u=$(dlg --title "User account" --inputbox \
      "Username (lowercase letters, digits, '-' and '_'):" 9 60 "$NEWUSER") || return 1
    if [[ $u == root ]]; then msg "Pick a different name; root stays locked and you use sudo." "Invalid username"; continue; fi
    [[ $u =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && break
    msg "Invalid username." "User account"
  done
  while true; do
    p1=$(dlg --insecure --title "Password for $u" --passwordbox \
      "Password (also used for sudo):" 9 60) || return 1
    p2=$(dlg --insecure --title "Password for $u" --passwordbox \
      "Repeat the password:" 9 60) || return 1
    if [[ -z $p1 ]]; then msg "The password cannot be empty." "Password"; continue; fi
    [[ $p1 == "$p2" ]] && break
    msg "The passwords do not match. Try again." "Password"
  done
  NEWUSER=$u; NEWPASS=$p1
}

step_tz() {
  local tab=/usr/share/zoneinfo/zone.tab region zone regions=() zones=() r z
  [[ -r $tab ]] || { TIMEZONE=UTC; return 0; }
  while read -r r; do regions+=("$r" "$r"); done < <(awk '!/^#/{split($3,a,"/"); print a[1]}' "$tab" | sort -u)
  while true; do
    region=$(dlg --title "Timezone" --menu "Choose your region:" 20 50 12 \
      UTC "UTC (no region)" "${regions[@]}") || return 1
    if [[ $region == UTC ]]; then TIMEZONE=UTC; return 0; fi
    zones=()
    while read -r z; do zones+=("$z" ""); done < <(awk -v r="$region" '!/^#/ && index($3, r "/")==1 {print $3}' "$tab" | sort)
    if zone=$(dlg --title "Timezone ($region)" --menu "Choose your city:" 20 56 12 "${zones[@]}"); then
      TIMEZONE=$zone; return 0
    fi
  done
}

step_locale() {
  local items=() l
  while read -r l; do items+=("$l" ""); done < <(grep -oE '^#?[a-z]{2,3}_[A-Z]{2}\.UTF-8' /etc/locale.gen | sed 's/^#//' | sort -u)
  ((${#items[@]})) || items=("en_US.UTF-8" "")
  NEWLOCALE=$(dlg --title "Locale" --default-item "$NEWLOCALE" --menu \
    "System language / locale:" 20 50 12 "${items[@]}") || return 1
}

step_keymap() {
  local items=() k
  while read -r k; do items+=("$k" ""); done < <(find /usr/share/kbd/keymaps -type f -name '*.map.gz' -printf '%f\n' 2>/dev/null | sed 's/\.map\.gz$//' | sort -u)
  ((${#items[@]})) || items=("us" "")
  KEYMAP=$(dlg --title "Keyboard layout" --default-item "$KEYMAP" --menu \
    "Keyboard layout:" 20 50 12 "${items[@]}") || return 1
  loadkeys "$KEYMAP" 2>/dev/null || true
}

step_confirm() {
  local target
  if [[ $PARTMODE == auto ]]; then
    target="ALL DATA ON $DISK WILL BE ERASED."
  else
    target="$ROOT_PART will be FORMATTED$( [[ $BOOTMODE == uefi && $ESP_FORMAT == 1 ]] && echo " (and $ESP)" )."
  fi
  dlg --title "Ready to install" --defaultno --yes-label "Install" --no-label "Back" --yesno \
"Disk:        $DISK  ($PARTMODE partitioning)
Boot mode:   ${BOOTMODE^^}
Filesystem:  $FS
Hostname:    $NEWHOST
User:        $NEWUSER  (administrator via sudo)
Timezone:    $TIMEZONE
Locale:      $NEWLOCALE
Keyboard:    $KEYMAP

$target
This cannot be undone." 18 68
}

# =============================================================================
#  Installation
# =============================================================================
step() { echo; echo "${c_cyan}==>${c_off} $*"; }
run()  { printf '+ %s\n' "$*" >>"$LOG"; "$@" >>"$LOG" 2>&1 || die "Command failed: $*"; }
chr()  { run arch-chroot "$MNT" "$@"; }

partname() { case "$DISK" in *[0-9]) echo "${DISK}p$1" ;; *) echo "${DISK}$1" ;; esac; }
wait_for() { local i; for i in {1..30}; do [[ -b $1 ]] && return 0; sleep 0.5; done; return 1; }

free_disk() {
  local p
  while read -r p; do umount "$p" 2>/dev/null; swapoff "$p" 2>/dev/null; done < <(lsblk -lnpo NAME "$DISK" | tac)
}

do_partition() {
  step "Partitioning $DISK"
  free_disk
  if [[ $PARTMODE == auto ]]; then
    run wipefs -af "$DISK"
    run sgdisk --zap-all "$DISK"
    if [[ $BOOTMODE == uefi ]]; then
      run sgdisk -n 1:0:+512M -t 1:ef00 -c 1:EFI -n 2:0:0 -t 2:8300 -c 2:Calypso "$DISK"
      ESP=$(partname 1); ROOT_PART=$(partname 2); ESP_FORMAT=1
    else
      run sgdisk -n 1:0:+1M -t 1:ef02 -c 1:BIOSboot -n 2:0:0 -t 2:8300 -c 2:Calypso "$DISK"
      ROOT_PART=$(partname 2)
    fi
    partprobe "$DISK" 2>/dev/null; udevadm settle
    wait_for "$ROOT_PART" || die "Partition $ROOT_PART did not appear."
  else
    umount "$ROOT_PART" 2>/dev/null; [[ -n $ESP ]] && umount "$ESP" 2>/dev/null
  fi
}

do_format_mount() {
  step "Formatting and mounting ($FS)"
  case "$FS" in
    ext4) run mkfs.ext4 -F -L Calypso "$ROOT_PART"; run mount "$ROOT_PART" "$MNT" ;;
    xfs)  run mkfs.xfs -f -L Calypso "$ROOT_PART";  run mount "$ROOT_PART" "$MNT" ;;
    btrfs)
      run mkfs.btrfs -f -L Calypso "$ROOT_PART"
      run mount "$ROOT_PART" "$MNT"
      run btrfs subvolume create "$MNT/@"
      run btrfs subvolume create "$MNT/@home"
      run umount "$MNT"
      run mount -o subvol=@,compress=zstd,noatime "$ROOT_PART" "$MNT"
      run mkdir -p "$MNT/home"
      run mount -o subvol=@home,compress=zstd,noatime "$ROOT_PART" "$MNT/home"
      ;;
  esac
  if [[ $BOOTMODE == uefi ]]; then
    (( ESP_FORMAT )) && run mkfs.fat -F32 -n EFI "$ESP"
    run mkdir -p "$MNT/boot/efi"
    run mount "$ESP" "$MNT/boot/efi"
  fi
}

do_copy_system() {
  step "Copying Calypso to disk (this takes a few minutes)"
  run mkdir -p "$SFSMNT"
  run mount -t squashfs -o ro,loop "$SFS" "$SFSMNT"
  rsync -aHAXx --numeric-ids --info=progress2,stats0 "$SFSMNT"/ "$MNT"/ 2>>"$LOG" \
    || die "Copying the system failed."
  run umount "$SFSMNT"

  [[ -f $MNT/boot/vmlinuz-linux ]] || run cp "$ISO_KERNEL" "$MNT/boot/vmlinuz-linux"
  genfstab -U "$MNT" > "$MNT/etc/fstab" 2>>"$LOG" || die "genfstab failed."
  rm -f "$MNT/etc/machine-id" "$MNT/var/lib/dbus/machine-id"
  systemd-machine-id-setup --root="$MNT" >>"$LOG" 2>&1 || : > "$MNT/etc/machine-id"
}

do_configure() {
  step "Configuring the system"

  # remove live-session leftovers first so the new user gets UID 1000
  chr /usr/local/bin/calypso-pre-initcpio
  chr /usr/local/bin/calypso-post-install

  echo "$NEWHOST" > "$MNT/etc/hostname"
  printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s\n' "$NEWHOST" > "$MNT/etc/hosts"

  ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$MNT/etc/localtime"
  arch-chroot "$MNT" hwclock --systohc >>"$LOG" 2>&1 || true

  sed -i "s/^#\(${NEWLOCALE} UTF-8\)/\1/;s/^#\(en_US\.UTF-8 UTF-8\)/\1/" "$MNT/etc/locale.gen"
  chr locale-gen
  echo "LANG=$NEWLOCALE" > "$MNT/etc/locale.conf"

  echo "KEYMAP=$KEYMAP" > "$MNT/etc/vconsole.conf"
  local xl=${KEYMAP%%[-_.]*}
  [[ $xl == uk ]] && xl=gb
  if [[ -e /usr/share/X11/xkb/symbols/$xl ]]; then
    mkdir -p "$MNT/etc/X11/xorg.conf.d"
    cat > "$MNT/etc/X11/xorg.conf.d/00-keyboard.conf" <<EOF
Section "InputClass"
        Identifier "system-keyboard"
        MatchIsKeyboard "on"
        Option "XkbLayout" "$xl"
EndSection
EOF
  fi

  step "Creating user $NEWUSER"
  local g groups=""
  for g in wheel users audio video network storage lp optical scanner; do
    grep -q "^$g:" "$MNT/etc/group" && groups+="$g,"
  done
  chr useradd -m -G "${groups%,}" -s /bin/bash "$NEWUSER"
  printf '%s:%s\n' "$NEWUSER" "$NEWPASS" | arch-chroot "$MNT" chpasswd >>"$LOG" 2>&1 \
    || die "Could not set the password."

  step "Enabling services"
  local u
  for u in NetworkManager.service sddm.service; do
    chr systemctl enable "$u"
  done
  for u in bluetooth.service cups.socket ufw.service power-profiles-daemon.service \
           systemd-timesyncd.service fstrim.timer reflector.timer calypso-firstboot.service; do
    arch-chroot "$MNT" systemctl enable "$u" >>"$LOG" 2>&1 || echo "  (skipped $u)"
  done
}

do_bootloader() {
  step "Building initramfs"
  chr mkinitcpio -P

  step "Installing the GRUB bootloader"
  if [[ $BOOTMODE == uefi ]]; then
    arch-chroot "$MNT" grub-install --target=x86_64-efi --efi-directory=/boot/efi \
      --bootloader-id=Calypso --recheck >>"$LOG" 2>&1 || echo "  (NVRAM entry could not be written; using the fallback path)"
    chr grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --recheck
  else
    chr grub-install --target=i386-pc --recheck "$DISK"
  fi
  chr grub-mkconfig -o /boot/grub/grub.cfg
}

do_install() {
  INSTALL_STARTED=1
  : > "$LOG"
  clear
  echo "${c_cyan}Calypso Linux installer${c_off}  -  log: $LOG"
  umount -R "$MNT" 2>/dev/null
  do_partition
  do_format_mount
  do_copy_system
  do_configure
  do_bootloader

  step "Finishing up"
  sync
  umount -R "$MNT" || die "Could not unmount $MNT."
  INSTALL_STARTED=0
  echo
  echo "${c_cyan}Calypso is installed.${c_off}"
  if dlg --title "Done" --yes-label "Reboot" --no-label "Stay" --yesno \
     "Calypso was installed successfully.\n\nRemove the installation medium, then reboot into your new system." 10 62; then
    reboot
  fi
  clear
  echo "Installation finished. Run 'reboot' when you are ready."
}

# =============================================================================
#  Main: run the wizard (Cancel = one step back), then install
# =============================================================================
STEPS=(step_welcome step_disk step_partmode step_fs step_host step_user
       step_tz step_locale step_keymap step_confirm)
i=0
while (( i < ${#STEPS[@]} )); do
  if "${STEPS[i]}"; then
    i=$((i + 1))
  elif (( i == 0 )); then
    clear; echo "Installation cancelled."; exit 0
  else
    i=$((i - 1))
  fi
done

do_install
CALYPSO_INSTALLER_EOF

  # ---- home skeleton (also used for the live user) -------------------------
  local SK="$A/etc/skel"
  mkdir -p "$SK/.config"
  cat > "$SK/.bashrc" <<'CALYPSO_EOF'
[[ $- != *i* ]] && return

alias ls='ls --color=auto'
alias ll='ls -lah --color=auto'
alias grep='grep --color=auto'
alias update='yay -Syu'
alias install='yay -S'
alias search='yay -Ss'

PS1='\[\e[36m\]\u@\h\[\e[0m\] \[\e[34m\]\w\[\e[0m\] \$ '

command -v fastfetch >/dev/null && fastfetch
CALYPSO_EOF
  cat > "$SK/.config/kdeglobals" <<'CALYPSO_EOF'
[KDE]
LookAndFeelPackage=org.kde.breezedark.desktop
CALYPSO_EOF

  mkdir -p "$A/home/liveuser/Desktop"
  cp -a "$SK/." "$A/home/liveuser/"
  cat > "$A/home/liveuser/Desktop/install-calypso.desktop" <<'CALYPSO_EOF'
[Desktop Entry]
Type=Application
Name=Install Calypso
Comment=Install Calypso to your computer
Exec=calypso-install
Icon=system-software-install
Terminal=false
Categories=System;
CALYPSO_EOF
  cat > "$A/home/liveuser/Desktop/install-calypso-terminal.desktop" <<'CALYPSO_EOF'
[Desktop Entry]
Type=Application
Name=Install Calypso (Terminal)
Comment=Run the calypsoinstall terminal installer
Exec=konsole -e sudo calypsoinstall
Icon=utilities-terminal
Terminal=false
Categories=System;
CALYPSO_EOF

  # ==========================================================================
  #   Calamares (graphical installer) configuration
  # ==========================================================================
  local C="$A/etc/calamares"
  local B="$A/usr/share/calamares/branding/calypso"
  mkdir -p "$C/modules" "$B"

  cat > "$C/settings.conf" <<'CALYPSO_EOF'
---
modules-search: [ local ]

instances:
  - id: prep
    module: shellprocess
    config: shellprocess_prep.conf
  - id: post
    module: shellprocess
    config: shellprocess_post.conf

sequence:
  - show:
      - welcome
      - locale
      - keyboard
      - partition
      - users
      - summary
  - exec:
      - partition
      - mount
      - unpackfs
      - machineid
      - fstab
      - locale
      - keyboard
      - localecfg
      - users
      - displaymanager
      - networkcfg
      - hwclock
      - services-systemd
      - shellprocess@prep
      - initcpiocfg
      - initcpio
      - grubcfg
      - bootloader
      - shellprocess@post
      - umount
  - show:
      - finished

branding: calypso
prompt-install: false
dont-chroot: false
oem-setup: false
disable-cancel: false
disable-cancel-during-exec: true
hide-back-and-next-during-exec: true
quit-at-end: false
CALYPSO_EOF

  cat > "$C/modules/welcome.conf" <<'CALYPSO_EOF'
---
showSupportUrl: false
showKnownIssuesUrl: false
showReleaseNotesUrl: false
requirements:
  requiredStorage: 20
  requiredRam: 2.0
  internetCheckUrl: https://archlinux.org
  check:
    - storage
    - ram
    - power
    - root
  required:
    - storage
    - ram
    - root
CALYPSO_EOF

  cat > "$C/modules/unpackfs.conf" <<'CALYPSO_EOF'
---
unpack:
  - source: "/run/archiso/bootmnt/arch/x86_64/airootfs.sfs"
    sourcefs: "squashfs"
    destination: ""
CALYPSO_EOF

  cat > "$C/modules/partition.conf" <<'CALYPSO_EOF'
---
efiSystemPartition: "/boot/efi"
efiSystemPartitionSize: 512M
userSwapChoices:
  - none
  - small
  - suspend
  - file
initialSwapChoice: small
initialPartitioningChoice: erase
allowManualPartitioning: true
alwaysShowPartitionLabels: true
defaultFileSystemType: "ext4"
availableFileSystemTypes: ["ext4", "btrfs", "xfs"]
CALYPSO_EOF

  cat > "$C/modules/users.conf" <<'CALYPSO_EOF'
---
defaultGroups:
  - users
  - wheel
  - audio
  - video
  - network
  - storage
  - lp
  - optical
  - scanner
sudoersGroup: wheel
setRootPassword: false
doAutologin: false
doReusePassword: true
userShell: /bin/bash
CALYPSO_EOF

  cat > "$C/modules/displaymanager.conf" <<'CALYPSO_EOF'
---
displaymanagers:
  - sddm
basicSetup: false
defaultDesktopEnvironment:
  executable: "startplasma-wayland"
  desktopFile: "plasma"
CALYPSO_EOF

  cat > "$C/modules/bootloader.conf" <<'CALYPSO_EOF'
---
efiBootLoader: "grub"
kernel: "/vmlinuz-linux"
img: "/initramfs-linux.img"
fallback: "/initramfs-linux-fallback.img"
timeout: 5
bootloaderEntryName: "Calypso"
grubInstall: "grub-install"
grubMkconfig: "grub-mkconfig"
grubCfg: "/boot/grub/grub.cfg"
grubProbe: "grub-probe"
efiBootloaderId: "Calypso"
installEFIFallback: true
CALYPSO_EOF

  cat > "$C/modules/services-systemd.conf" <<'CALYPSO_EOF'
---
units:
  - name: "NetworkManager.service"
    action: "enable"
    mandatory: true
  - name: "sddm.service"
    action: "enable"
    mandatory: true
  - name: "bluetooth.service"
    action: "enable"
    mandatory: false
  - name: "cups.socket"
    action: "enable"
    mandatory: false
  - name: "ufw.service"
    action: "enable"
    mandatory: false
  - name: "power-profiles-daemon.service"
    action: "enable"
    mandatory: false
  - name: "systemd-timesyncd.service"
    action: "enable"
    mandatory: false
  - name: "fstrim.timer"
    action: "enable"
    mandatory: false
  - name: "reflector.timer"
    action: "enable"
    mandatory: false
  - name: "calypso-firstboot.service"
    action: "enable"
    mandatory: false
CALYPSO_EOF

  cat > "$C/modules/shellprocess_prep.conf" <<'CALYPSO_EOF'
---
dontChroot: false
timeout: 120
script:
  - "/usr/local/bin/calypso-pre-initcpio"
CALYPSO_EOF

  cat > "$C/modules/shellprocess_post.conf" <<'CALYPSO_EOF'
---
dontChroot: false
timeout: 300
script:
  - "/usr/local/bin/calypso-post-install"
CALYPSO_EOF

  # Scripts that run inside the target system -------------------------------
  cat > "$A/usr/local/bin/calypso-pre-initcpio" <<'CALYPSO_EOF'
#!/bin/bash
# The live ISO uses archiso initramfs hooks. Put the standard ones back
# before Calamares builds the real initramfs.
rm -f /etc/mkinitcpio.conf.d/archiso.conf
cat > /etc/mkinitcpio.d/linux.preset <<'EOF'
# mkinitcpio preset file for the 'linux' package
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default' 'fallback')
default_image="/boot/initramfs-linux.img"
fallback_image="/boot/initramfs-linux-fallback.img"
fallback_options="-S autodetect"
EOF
exit 0
CALYPSO_EOF

  cat > "$A/usr/local/bin/calypso-post-install" <<'CALYPSO_EOF'
#!/bin/bash
# Strip live-session leftovers from the freshly installed system.
systemctl disable pacman-init.service choose-mirror.service 2>/dev/null
rm -f /etc/systemd/system/pacman-init.service /etc/systemd/system/choose-mirror.service
rm -rf /etc/systemd/system/getty@tty1.service.d
rm -f  /etc/sddm.conf.d/autologin.conf
rm -f  /etc/sudoers.d/10-liveuser
rm -f  /root/.automated_script.sh /root/.zlogin
rm -f  /usr/local/bin/calypso-install /usr/local/bin/calypsoinstall
sed -i '/calypsoinstall/d' /etc/motd 2>/dev/null
rm -f  /etc/calamares/settings.conf
userdel -rf liveuser 2>/dev/null
sed -i '/^liveuser/d' /etc/group /etc/gshadow 2>/dev/null
systemctl set-default graphical.target
# fresh pacman keyring for the installed system
pacman-key --init
pacman-key --populate archlinux
exit 0
CALYPSO_EOF

  # Calamares branding ------------------------------------------------------
  cat > "$B/logo.svg" <<'CALYPSO_EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#00E5FF"/>
      <stop offset="1" stop-color="#2962FF"/>
    </linearGradient>
  </defs>
  <circle cx="128" cy="128" r="120" fill="#0B1E2D"/>
  <circle cx="170" cy="82" r="26" fill="url(#g)"/>
  <path d="M40 150 Q68 120 96 150 T152 150 T208 150" fill="none" stroke="url(#g)" stroke-width="14" stroke-linecap="round"/>
  <path d="M40 184 Q68 154 96 184 T152 184 T208 184" fill="none" stroke="url(#g)" stroke-width="14" stroke-linecap="round" opacity=".6"/>
</svg>
CALYPSO_EOF
  cp "$B/logo.svg" "$B/welcome.svg"

  cat > "$B/branding.desc" <<'CALYPSO_EOF'
---
componentName: calypso
welcomeStyleCalamares: true
welcomeExpandingLogo: true
windowExpanding: normal
windowSize: 900px,600px
windowPlacement: center

strings:
  productName:         Calypso
  shortProductName:    Calypso
  version:             rolling
  shortVersion:        rolling
  versionedName:       Calypso Linux
  shortVersionedName:  Calypso
  bootloaderEntryName: Calypso
  productUrl:          https://github.com/calypso-linux
  supportUrl:          https://github.com/calypso-linux
  knownIssuesUrl:      https://github.com/calypso-linux
  releaseNotesUrl:     https://github.com/calypso-linux

images:
  productLogo:    "logo.svg"
  productIcon:    "logo.svg"
  productWelcome: "welcome.svg"

style:
  sidebarBackground:    "#0B1E2D"
  sidebarText:          "#E6F7FA"
  sidebarTextSelect:    "#00C8DC"
  sidebarTextHighlight: "#0E3A52"

slideshow:    "show.qml"
slideshowAPI: 2
CALYPSO_EOF

  cat > "$B/show.qml" <<'CALYPSO_EOF'
import QtQuick 2.0;
import calamares.slideshow 1.0;

Presentation {
    id: presentation

    Slide {
        Text {
            anchors.centerIn: parent
            text: "Welcome to Calypso\nSmooth sailing on Arch."
            horizontalAlignment: Text.AlignHCenter
            color: "#00C8DC"
            font.pixelSize: 28
        }
    }
    Slide {
        Text {
            anchors.centerIn: parent
            text: "Full AUR access out of the box.\nTry:  yay -S <package>"
            horizontalAlignment: Text.AlignHCenter
            color: "#2962FF"
            font.pixelSize: 24
        }
    }
}
CALYPSO_EOF

  say "Profile ready at $PROFILE"
}

# ----------------------------------------------------------------------------
build_iso() {
  say "Building ISO (this takes a while)"
  mkdir -p "$OUT"
  sudo mkarchiso -v -w "$WORK/tmp" -o "$OUT" "$PROFILE"
  echo
  echo "${c_blue}Done!${c_off} ISO is in: $OUT"
  ls -lh "$OUT"/*.iso
  echo "Boot it, open a terminal (or tty1) and run:  calypsoinstall"
  echo "Test it:  qemu-system-x86_64 -enable-kvm -m 4G -cdrom $OUT/calypso-*.iso -boot d"
  echo "Flash it: sudo dd if=$OUT/calypso-*.iso of=/dev/sdX bs=4M status=progress oflag=sync"
}

# ----------------------------------------------------------------------------
if (( PROFILE_ONLY )); then
  make_profile
  exit 0
fi

check_deps
(( SKIP_AUR )) || build_aur
make_profile
build_iso
