#!/usr/bin/env bash
# =============================================================================
# homelab-collect.sh — READ-ONLY inventory of a Proxmox VE cluster + guests
# =============================================================================
#
# Run as root on ANY Proxmox node:
#
#   bash homelab-collect.sh              # everything: cluster config, this node,
#                                        # the other node(s) over the cluster's
#                                        # root SSH, and inside every running
#                                        # LXC / VM (VMs need the QEMU guest agent)
#   bash homelab-collect.sh --no-ssh     # only this node (run it on the other one too)
#   bash homelab-collect.sh --no-guests  # Proxmox-level info only, don't look inside guests
#   bash homelab-collect.sh --out DIR    # choose the output directory
#
# Inside a single guest (e.g. the OMV VM if it has no QEMU guest agent):
#
#   sudo bash homelab-collect.sh --guest > omv-inside.txt
#
# Output: /root/homelab-inventory-<timestamp>/ and a matching .tar.gz
#
# What it changes: nothing on the system. It temporarily copies a collector
# script to /tmp inside each running LXC (and to /tmp on the other node), runs
# it, and deletes it again. SMART queries use "-n standby" so sleeping disks
# are not spun up. Lines that look like passwords / keys / tokens are replaced
# with <REDACTED> — still skim the output before you share it.
# =============================================================================

set -u
umask 077
VERSION=1.0
SELF=$(readlink -f "$0")

MODE=cluster
OUT=""
DO_SSH=1
DO_GUESTS=1
GUEST_TIMEOUT=${GUEST_TIMEOUT:-600}   # seconds per guest; override: GUEST_TIMEOUT=1200 bash homelab-collect.sh
WARNFILE=""
NODE=""
OUTBASE=""

usage() { sed -n '/^# Run as root/,/^# Output:/p' "$SELF" | sed 's/^# \{0,1\}//'; }

# ----------------------------------------------------------------------------
# Generic helpers (host side, bash)
# ----------------------------------------------------------------------------
log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }
sec()  { printf '\n\n########## %s ##########\n' "$1"; }
# c 'command string' — prints the command, then runs it (120 s timeout)
c()    { printf '\n$ %s\n' "$1"; timeout 120 bash -c "$1" 2>&1; }
warn() {
  log "WARN: $*"
  if [[ -n $WARNFILE ]]; then printf -- '- %s\n' "$*" >> "$WARNFILE"; fi
}

redact() {
  awk '{
    l = tolower($0)
    if (match(l, /passw|passphrase|secret|token|private[ _-]?key|preshared[ _-]?key|api[ _-]?key|pwhash|credential|auth[_-]?key|bearer|vpn[_-]?user|(^|[^a-z])(pass|pwd)([^a-z]|$)/)) {
      s = RSTART
      while (substr(l, s, 1) !~ /[a-z]/) s++
      e = s
      while (e <= length($0) && substr($0, e, 1) ~ /[A-Za-z0-9_.-]/) e++
      print substr($0, 1, e - 1) " <REDACTED>"
      next
    }
    print
  }'
}

showfile() {
  local f
  for f in "$@"; do
    [[ -f $f ]] || continue
    printf '\n--- file: %s ---\n' "$f"
    redact < "$f"
  done
}

# Prints: name<TAB>ip<TAB>online<TAB>local   for every cluster node
cluster_nodes() {
  pvesh get /cluster/status --output-format json 2>/dev/null | perl -MJSON::PP -e '
    local $/; my $d = eval { decode_json(<STDIN>) } || [];
    for my $n (@$d) {
      next unless ($n->{type} // "") eq "node";
      print join("\t", $n->{name}, $n->{ip} // "", $n->{online} // 0, $n->{local} // 0), "\n";
    }'
}

# node_guests lxc|qemu -> vmid<TAB>name<TAB>status  (guests on THIS node)
node_guests() {
  pvesh get "/nodes/$NODE/$1" --output-format json 2>/dev/null | perl -MJSON::PP -e '
    local $/; my $d = eval { decode_json(<STDIN>) } || [];
    for my $g (sort { $a->{vmid} <=> $b->{vmid} } @$d) {
      my $name = $g->{name} // "unnamed"; $name =~ s/[^A-Za-z0-9._-]/_/g;
      print join("\t", $g->{vmid}, $name, $g->{status} // "unknown"), "\n";
    }'
}

guest_table() {
  pvesh get /cluster/resources --type vm --output-format json 2>/dev/null | perl -MJSON::PP -e '
    local $/; my $d = eval { decode_json(<STDIN>) } || [];
    printf "%-6s %-5s %-22s %-8s %-8s %5s %8s %9s  %s\n", qw(VMID TYPE NAME NODE STATUS CPUS MEM_GiB DISK_GiB TAGS);
    for my $g (sort { $a->{vmid} <=> $b->{vmid} } @$d) {
      printf "%-6s %-5s %-22s %-8s %-8s %5s %8.1f %9.1f  %s\n",
        $g->{vmid}, $g->{type}, $g->{name} // "", $g->{node} // "", $g->{status} // "",
        $g->{maxcpu} // "", ($g->{maxmem} // 0) / 2**30, ($g->{maxdisk} // 0) / 2**30, $g->{tags} // "";
    }'
}

# ----------------------------------------------------------------------------
# Cluster-wide information (run once)
# ----------------------------------------------------------------------------
collect_cluster() {
  local d=$1 f node type
  mkdir -p "$d/guest-configs"
  log "Cluster-wide configuration"
  {
    sec "Cluster membership & quorum (2-node clusters: check Expected votes / QDevice)"
    c 'pvecm status'
    c 'pvecm nodes'
    showfile /etc/pve/corosync.conf
    sec "Versions"
    c 'pveversion'
  } > "$d/01-cluster-quorum.txt"

  {
    sec "All guests (cluster-wide)"
    guest_table
    sec "Storage definitions"
    showfile /etc/pve/storage.cfg
    c 'pvesh get /cluster/resources --type storage --output-format text'
  } > "$d/02-guests-and-storage.txt"
  pvesh get /cluster/resources --output-format json-pretty > "$d/resources.json" 2>/dev/null

  {
    sec "Datacenter options"
    showfile /etc/pve/datacenter.cfg
    sec "Backup & replication jobs"
    showfile /etc/pve/jobs.cfg /etc/pve/vzdump.cron /etc/pve/replication.cfg
    c 'pvesh get /cluster/backup --output-format text'
    sec "High availability"
    c 'ha-manager status'
    showfile /etc/pve/ha/resources.cfg /etc/pve/ha/groups.cfg
    sec "Resource pools"
    c 'pvesh get /pools --output-format text'
    sec "Users, groups, ACLs (no passwords are stored in this file)"
    showfile /etc/pve/user.cfg
    sec "Hardware mappings (PCI/USB)"
    showfile /etc/pve/mapping/pci.cfg /etc/pve/mapping/usb.cfg
    sec "Firewall"
    showfile /etc/pve/firewall/*.fw /etc/pve/nodes/*/host.fw
    sec "SDN"
    showfile /etc/pve/sdn/*.cfg
    sec "Notifications (secrets live in priv/ and are not read)"
    showfile /etc/pve/notifications.cfg
  } > "$d/03-datacenter-config.txt"

  # Raw guest config files for every node (includes snapshot sections)
  for f in /etc/pve/nodes/*/lxc/*.conf /etc/pve/nodes/*/qemu-server/*.conf; do
    [[ -f $f ]] || continue
    node=$(basename "$(dirname "$(dirname "$f")")")
    type=$(basename "$(dirname "$f")")
    redact < "$f" > "$d/guest-configs/${node}-${type}-$(basename "$f")"
  done
}

# ----------------------------------------------------------------------------
# Per-node host information
# ----------------------------------------------------------------------------
host_overview() {
  sec "Node $NODE"
  c 'hostname -f; uptime'
  c 'pveversion -v | grep -E "^(proxmox-ve|pve-manager|qemu-server|pve-container|lxc-pve|pve-qemu-kvm|zfsutils-linux):"'
  c 'for k in system-manufacturer system-product-name baseboard-manufacturer baseboard-product-name bios-version; do printf "%-24s %s\n" "$k" "$(dmidecode -s $k 2>/dev/null)"; done'
  c 'lscpu | grep -E "^(Model name|CPU\(s\)|Socket\(s\)|Core\(s\) per socket|Thread\(s\) per core|Virtualization)"'
  c 'free -h'
  c 'cat /proc/cmdline'
  c 'lspci -nn | grep -Ei "vga|3d|display|sata|sas|raid|nvme|non-volatile|ethernet|network|usb controller"'
  c 'ls -l /dev/dri 2>/dev/null || echo "no /dev/dri (no iGPU/GPU exposed)"'
  c 'dmesg 2>/dev/null | grep -iE "DMAR: IOMMU enabled|AMD-Vi|iommu: Default domain" | head -5'
  c 'sensors 2>/dev/null | head -40'
}

host_storage() {
  local d st
  sec "Block devices"
  c 'lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT,MODEL,SERIAL,ROTA,TRAN'
  c 'ls -l /dev/disk/by-id/ | grep -vE -- "-part[0-9]+|wwn-|nvme-eui|dm-|lvm-pv" | awk "NR>1 {print \$9, \$10, \$11}"'
  sec "SMART (drives in standby are NOT woken up)"
  for d in $(lsblk -dnpo NAME,TYPE | awk '$2=="disk"{print $1}' | grep -v zram); do
    c "smartctl -n standby -i -H -A $d"
  done
  sec "Proxmox storage status"
  c 'pvesm status'
  sec "LVM"
  c 'pvs'
  c 'vgs'
  c 'lvs -a -o lv_name,vg_name,lv_attr,lv_size,pool_lv,data_percent,metadata_percent'
  if have zpool; then
    sec "ZFS"
    c 'zpool list -v'
    c 'zpool status'
    c 'zfs list -o name,used,avail,refer,mountpoint,compression'
  fi
  sec "Mounts (incl. network mounts — e.g. NFS from OMV)"
  c 'df -hT -x tmpfs -x devtmpfs'
  showfile /etc/fstab
  c 'findmnt -t nfs,nfs4,cifs,smb3,fuse.sshfs,fuse.mergerfs'
  c 'systemctl list-units --type=mount --all --no-pager --no-legend | grep -E "mnt-|media-|srv-|data-"'
  c 'cat /proc/mdstat'
  sec "Backups found on storages visible to this node"
  for st in $(pvesm status --content backup 2>/dev/null | awk 'NR>1 {print $1}'); do
    c "pvesm list $st --content backup"
  done
}

disk_usage_map() {
  local -A PT=()
  local conf id line real pvlist zlist disk n vg mp uses size model serial kind
  for conf in /etc/pve/qemu-server/*.conf; do
    [[ -f $conf ]] || continue
    id=$(basename "$conf" .conf)
    while IFS= read -r line; do
      [[ $line == \[* ]] && break   # stop at snapshot sections
      if [[ $line =~ ^((scsi|sata|virtio|ide)[0-9]+):\ (/dev/[^,]+) ]]; then
        real=$(readlink -f "${BASH_REMATCH[3]}")
        PT[$real]="VM $id (${BASH_REMATCH[1]})"
      fi
    done < "$conf"
  done
  pvlist=$(pvs --noheadings -o pv_name,vg_name 2>/dev/null)
  zlist=$(zpool status -LP 2>/dev/null)

  sec "Physical disk usage map — $NODE"
  printf '%-14s %-8s %-5s %-30s %-24s %s\n' DEVICE SIZE KIND MODEL SERIAL "USED FOR"
  for disk in $(lsblk -dnpo NAME,TYPE | awk '$2=="disk"{print $1}' | grep -v zram); do
    size=$(lsblk -dno SIZE "$disk" | tr -s ' ')
    model=$(lsblk -dno MODEL "$disk" | tr -s ' ')
    serial=$(lsblk -dno SERIAL "$disk" | tr -s ' ')
    if [[ $(lsblk -dno TRAN "$disk" | tr -d ' ') == nvme ]]; then kind=NVMe
    elif [[ $(lsblk -dno ROTA "$disk" | tr -d ' ') == 1 ]]; then kind=HDD
    else kind=SSD; fi
    uses=""
    for n in $(lsblk -nrpo NAME "$disk"); do
      [[ -n ${PT[$n]:-} ]] && uses+="passthrough -> ${PT[$n]}; "
      vg=$(awk -v n="$n" '$1==n {print $2}' <<<"$pvlist")
      [[ -n $vg ]] && uses+="LVM PV in VG '$vg'; "
      grep -qw -- "$n" <<<"$zlist" && uses+="ZFS pool member ($n); "
      mp=$(lsblk -dnro MOUNTPOINT "$n" 2>/dev/null)
      [[ -n $mp ]] && uses+="mounted at $mp; "
    done
    [[ -z $uses ]] && uses="nothing on the host (unused, or reached another way)"
    printf '%-14s %-8s %-5s %-30s %-24s %s\n' "$disk" "$size" "$kind" "${model:--}" "${serial:--}" "$uses"
  done
  echo
  echo "PCI devices passed through to VMs on this node:"
  grep -H -E '^hostpci[0-9]+:' /etc/pve/qemu-server/*.conf 2>/dev/null | sed 's/^/  /' || true
  echo "  (disks behind a passed-through controller are invisible to the host and won't appear above)"
}

host_network() {
  sec "Network configuration"
  showfile /etc/network/interfaces /etc/network/interfaces.d/*
  c 'ip -br link'
  c 'ip -br addr'
  c 'ip route'
  c 'bridge vlan show 2>/dev/null | head -60'
  showfile /etc/hosts /etc/resolv.conf
  sec "Listening ports"
  c 'ss -tulpn'
}

host_misc() {
  sec "Failed units"
  c 'systemctl --failed --no-pager --no-legend'
  sec "Cron & timers"
  c 'crontab -l 2>/dev/null' | redact
  c 'ls -la /etc/cron.d'
  c 'systemctl list-timers --no-pager | head -30'
  sec "APT repositories"
  showfile /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources
  sec "Kernel modules / passthrough setup"
  showfile /etc/modules /etc/modprobe.d/*.conf /etc/kernel/cmdline /etc/default/grub
  c 'lsmod | grep -E "^(vfio|i915|xe|nvidia|amdgpu)"'
  sec "Custom scripts / files in /root and /usr/local/bin"
  c 'ls -la /usr/local/bin /root'
  sec "Proxmox web certificate"
  c 'openssl x509 -in /etc/pve/local/pve-ssl.pem -noout -subject -enddate'
}

# ----------------------------------------------------------------------------
# Guests
# ----------------------------------------------------------------------------
lxc_mounts() {
  local id=$1 line key val src target
  pct config "$id" 2>/dev/null | while IFS= read -r line; do
    key=${line%%:*}
    val=${line#*: }
    case $key in
      rootfs|mp[0-9]*)
        src=${val%%,*}
        target=/
        [[ $val =~ (^|,)mp=([^,]+) ]] && target=${BASH_REMATCH[2]}
        if [[ $src == /* ]]; then
          printf '%s: BIND MOUNT  host %s  ->  container %s\n' "$key" "$src" "$target"
          findmnt -T "$src" -no SOURCE,FSTYPE,TARGET 2>/dev/null | sed 's/^/      host path lives on: /'
        else
          printf '%s: VOLUME  %s  ->  container %s  (%s)\n' "$key" "$src" "$target" "$(pvesm path "$src" 2>/dev/null)"
        fi
        ;;
      lxc.mount.entry)
        printf '%s\n' "$line"
        src=${val%% *}
        findmnt -T "$src" -no SOURCE,FSTYPE,TARGET 2>/dev/null | sed 's/^/      host path lives on: /'
        ;;
      dev[0-9]*|lxc.cgroup2.devices.allow|lxc.idmap|unprivileged|features)
        printf '%s\n' "$line"
        ;;
    esac
  done
}

vm_disks() {
  local id=$1 line key val vol real disk addr
  qm config "$id" 2>/dev/null | while IFS= read -r line; do
    key=${line%%:*}
    val=${line#*: }
    case $key in
      scsi[0-9]*|sata[0-9]*|virtio[0-9]*|ide[0-9]*|efidisk0|tpmstate0|unused[0-9]*)
        vol=${val%%,*}
        if [[ $val == *media=cdrom* ]]; then
          printf '%-9s CD-ROM: %s\n' "$key" "$vol"
        elif [[ $vol == /dev/* ]]; then
          real=$(readlink -f "$vol")
          disk=$(lsblk -ndo PKNAME "$real" 2>/dev/null | tr -d ' ')
          disk=${disk:+/dev/$disk}
          disk=${disk:-$real}
          printf '%-9s PHYSICAL DISK PASSTHROUGH\n' "$key"
          printf '          host path : %s\n          resolves  : %s\n          disk      : %s\n          options   : %s\n' \
            "$vol" "$real" "$(lsblk -dno NAME,SIZE,TRAN,MODEL,SERIAL "$disk" 2>/dev/null | tr -s ' ')" "$val"
        else
          printf '%-9s virtual disk on storage "%s": %s\n          options   : %s\n' "$key" "${vol%%:*}" "$(pvesm path "$vol" 2>/dev/null)" "$val"
        fi
        ;;
      hostpci[0-9]*)
        printf '%-9s PCI PASSTHROUGH: %s\n' "$key" "$val"
        addr=${val%%,*}
        if [[ $addr == mapping=* ]]; then
          echo "          (uses a resource mapping, see cluster/03-datacenter-config.txt)"
        else
          for a in ${addr//;/ }; do lspci -nns "$a" 2>/dev/null | sed 's/^/          /'; done
        fi
        ;;
      usb[0-9]*)
        printf '%-9s USB PASSTHROUGH: %s\n' "$key" "$val"
        ;;
    esac
  done
}

collect_lxc() {
  local id=$1 name=$2 status=$3 gd tmp
  gd="$OUTBASE/guests/${id}-${name}"
  mkdir -p "$gd"
  log "[$NODE] LXC $id ($name) — $status"
  {
    sec "LXC $id ($name) on $NODE — status: $status"
    c "pct config $id" | redact
    sec "Mounts, devices & passthrough (resolved on the host)"
    lxc_mounts "$id"
    sec "Snapshots"
    c "pct listsnapshot $id"
  } > "$gd/proxmox-config.txt"

  if [[ $status != running ]]; then
    echo "Container not running — only the Proxmox-side config was collected." > "$gd/inside.txt"
    return
  fi
  (( DO_GUESTS )) || return
  tmp=$(mktemp)
  guest_script > "$tmp"
  if pct push "$id" "$tmp" /tmp/homelab-guest.sh --perms 0700 </dev/null >/dev/null 2>&1; then
    timeout "$GUEST_TIMEOUT" pct exec "$id" -- sh /tmp/homelab-guest.sh </dev/null > "$gd/inside.txt" 2>&1 \
      || warn "LXC $id ($name): in-guest collection did not finish cleanly (output may be partial)"
    pct exec "$id" -- rm -f /tmp/homelab-guest.sh </dev/null >/dev/null 2>&1
  else
    warn "LXC $id ($name): could not copy the collector into the container"
  fi
  rm -f "$tmp"
}

collect_vm() {
  local id=$1 name=$2 status=$3 gd raw
  gd="$OUTBASE/guests/${id}-${name}"
  mkdir -p "$gd"
  log "[$NODE] VM $id ($name) — $status"
  {
    sec "VM $id ($name) on $NODE — status: $status"
    c "qm config $id" | redact
    sec "Disks & passthrough (resolved on the host)"
    vm_disks "$id"
    sec "Snapshots"
    c "qm listsnapshot $id"
  } > "$gd/proxmox-config.txt"

  if [[ $status != running ]]; then
    echo "VM not running — only the Proxmox-side config was collected." > "$gd/inside.txt"
    return
  fi
  (( DO_GUESTS )) || return

  if ! timeout 15 qm guest cmd "$id" ping </dev/null >/dev/null 2>&1; then
    warn "VM $id ($name): QEMU guest agent not reachable — see guests/${id}-${name}/inside.txt for how to collect it manually"
    cat > "$gd/inside.txt" <<EOF
Could not reach the QEMU guest agent in VM $id ($name), so nothing was collected from inside it.

Option A — enable the agent (recommended, also gives Proxmox clean shutdowns and IP display):
  inside the VM:   apt install qemu-guest-agent && systemctl enable --now qemu-guest-agent
  in Proxmox:      VM $id > Options > QEMU Guest Agent > Enabled
                   (takes effect after a full shutdown + start of the VM, not a reboot)
  then re-run this script.

Option B — run the collector by hand inside the VM:
  copy homelab-collect.sh into the VM, then:
    sudo bash homelab-collect.sh --guest > ${id}-${name}-inside.txt
  and upload that file together with the tarball.
EOF
    return
  fi

  raw=$(mktemp)
  export GUEST_TIMEOUT
  guest_script | timeout $((GUEST_TIMEOUT + 30)) qm guest exec "$id" --timeout "$GUEST_TIMEOUT" --pass-stdin 1 -- sh -s > "$raw" 2>&1
  if ! perl -MJSON::PP -e '
      binmode STDOUT, ":encoding(UTF-8)";
      local $/; open(my $fh, "<", $ARGV[0]) or die; my $t = <$fh>;
      my $js = ($t =~ /(\{.*\})/s) ? $1 : $t;   # qm may print a notice before the JSON
      my $j = eval { decode_json($js) };
      if (!$j) { print $t; exit 1 }
      print $j->{"out-data"} // "";
      if (defined $j->{"err-data"} && length $j->{"err-data"}) { print "\n--- stderr ---\n", $j->{"err-data"} }
      print "\n(output truncated by the guest agent)\n" if $j->{"out-truncated"};
      if (!$j->{exited}) { print "\n(the collector did not finish inside the VM within $ENV{GUEST_TIMEOUT}s; re-run with e.g. GUEST_TIMEOUT=1200)\n"; exit 1 }
      exit 0;' "$raw" > "$gd/inside.txt"; then
    warn "VM $id ($name): guest-agent collection failed or was partial — see inside.txt"
  fi
  rm -f "$raw"
}

collect_node() {
  local base=$1 nd line id name status
  local -a lxcs vms
  nd="$base/nodes/$NODE"
  mkdir -p "$nd" "$base/guests"
  WARNFILE="$nd/warnings.txt"
  : > "$WARNFILE"

  log "[$NODE] host overview";  host_overview  > "$nd/01-overview.txt"
  log "[$NODE] disks/storage";  disk_usage_map > "$nd/00-disk-usage-map.txt"
                                host_storage   > "$nd/02-storage.txt"
  log "[$NODE] network";        host_network   > "$nd/03-network.txt"
  log "[$NODE] services/misc";  host_misc      > "$nd/04-services-cron-apt.txt"

  mapfile -t lxcs < <(node_guests lxc)
  mapfile -t vms  < <(node_guests qemu)
  for line in "${lxcs[@]}"; do
    [[ -n $line ]] || continue
    IFS=$'\t' read -r id name status <<<"$line"
    collect_lxc "$id" "$name" "$status"
  done
  for line in "${vms[@]}"; do
    [[ -n $line ]] || continue
    IFS=$'\t' read -r id name status <<<"$line"
    collect_vm "$id" "$name" "$status"
  done
}

collect_remote_node() {
  local name=$1 ip=$2 rdir rscript flags=""
  local -a base=(-o BatchMode=yes -o ConnectTimeout=10) sshopt=()
  rdir="/tmp/homelab-inventory-$name-$$"
  rscript="/tmp/homelab-collect-$$.sh"
  (( DO_GUESTS )) || flags="--no-guests"

  # Proxmox 8+ pins each node's host key in /etc/pve/nodes/<node>/ssh_known_hosts
  # (the same options Proxmox itself uses); older clusters use the shared file.
  if [[ -f /etc/pve/nodes/$name/ssh_known_hosts ]] &&
     ssh "${base[@]}" -o HostKeyAlias="$name" -o UserKnownHostsFile="/etc/pve/nodes/$name/ssh_known_hosts" \
         -o GlobalKnownHostsFile=none "root@$ip" true </dev/null >/dev/null 2>&1; then
    sshopt=("${base[@]}" -o HostKeyAlias="$name" -o UserKnownHostsFile="/etc/pve/nodes/$name/ssh_known_hosts" -o GlobalKnownHostsFile=none)
  elif ssh "${base[@]}" "root@$ip" true </dev/null >/dev/null 2>&1; then
    sshopt=("${base[@]}")
  elif ssh "${base[@]}" -o HostKeyAlias="$name" "root@$ip" true </dev/null >/dev/null 2>&1; then
    sshopt=("${base[@]}" -o HostKeyAlias="$name")
  else
    warn "node $name ($ip): root SSH failed — run 'bash homelab-collect.sh --no-ssh' on $name and upload both tarballs"
    return
  fi
  log "[$name] collecting over SSH ($ip)"
  if ! scp -q "${sshopt[@]}" "$SELF" "root@$ip:$rscript" </dev/null; then
    warn "node $name: could not copy the script over"
    return
  fi
  ssh "${sshopt[@]}" "root@$ip" "bash $rscript --node-local $rdir $flags" </dev/null
  ssh "${sshopt[@]}" "root@$ip" "tar czf - -C $rdir .; rc=\$?; rm -rf $rdir $rscript; exit \$rc" </dev/null | tar xzf - -C "$OUTBASE" \
    || warn "node $name: failed to fetch results"
}

write_readme() {
  {
    echo "Homelab inventory — collected $(date -Is) from $NODE by homelab-collect.sh v$VERSION"
    echo
    echo "LAYOUT"
    echo "  cluster/   quorum, storage.cfg, backup jobs, firewall, raw guest configs"
    echo "  nodes/     per node: 00-disk-usage-map (which physical disk is used for what), hardware, storage, network"
    echo "  guests/    per guest: proxmox-config.txt (host view, mounts, passthrough) + inside.txt (view from inside)"
    echo
    echo "GUESTS"
    guest_table
    echo
    echo "WARNINGS"
    cat "$OUTBASE"/cluster/warnings.txt "$OUTBASE"/nodes/*/warnings.txt 2>/dev/null | grep . || echo "  (none)"
    echo
    echo "FILES"
    (cd "$OUTBASE" && find . -type f | sort)
  } > "$OUTBASE/README.txt"
}

preflight() {
  if [[ $EUID -ne 0 ]]; then echo "Run this as root on a Proxmox node." >&2; exit 1; fi
  if ! have pvesh; then
    echo "pvesh not found — this isn't a Proxmox node. Inside a guest, use: bash $0 --guest" >&2
    exit 1
  fi
  perl -MJSON::PP -e 1 2>/dev/null || { echo "perl JSON::PP missing (should ship with Proxmox)" >&2; exit 1; }
  NODE=$(cluster_nodes | awk -F'\t' '$4==1 {print $1; exit}')
  [[ -n $NODE ]] || NODE=$(hostname -s)
}

main_cluster() {
  local ts n ip online islocal line
  local -a nodes
  preflight
  ts=$(date +%Y%m%d-%H%M)
  OUTBASE=${OUT:-/root/homelab-inventory-$ts}
  OUTBASE=${OUTBASE%/}
  mkdir -p "$OUTBASE"/cluster "$OUTBASE"/nodes "$OUTBASE"/guests
  WARNFILE="$OUTBASE/cluster/warnings.txt"
  : > "$WARNFILE"
  log "Writing to $OUTBASE"

  collect_cluster "$OUTBASE/cluster"
  collect_node "$OUTBASE"

  WARNFILE="$OUTBASE/cluster/warnings.txt"
  if (( DO_SSH )); then
    mapfile -t nodes < <(cluster_nodes)
    for line in "${nodes[@]}"; do
      [[ -n $line ]] || continue
      IFS=$'\t' read -r n ip online islocal <<<"$line"
      [[ $islocal == 1 ]] && continue
      if [[ $online != 1 ]]; then warn "node $n is offline — skipped"; continue; fi
      collect_remote_node "$n" "$ip"
    done
  fi

  write_readme
  tar czf "$OUTBASE.tar.gz" -C "$(dirname "$OUTBASE")" "$(basename "$OUTBASE")"
  log "Done."
  cat >&2 <<EOF

  Results:  $OUTBASE/
  Archive:  $OUTBASE.tar.gz  ($(du -h "$OUTBASE.tar.gz" | cut -f1))

  Before sharing, skim for anything the redaction missed:
    grep -rniE 'pass|secret|token|key' $OUTBASE | grep -v REDACTED | less

  Warnings:
$(sed 's/^/    /' "$OUTBASE"/cluster/warnings.txt "$OUTBASE"/nodes/*/warnings.txt 2>/dev/null | grep . || echo "    (none)")
EOF
}

main_node_local() {
  preflight
  OUTBASE=$OUT
  mkdir -p "$OUTBASE"/nodes "$OUTBASE"/guests
  collect_node "$OUTBASE"
}

# ----------------------------------------------------------------------------
# The in-guest collector. POSIX sh so it also works in Alpine/busybox LXCs.
# Everything runs inside main() with stdin from /dev/null, so it can be fed
# through stdin (qm guest exec --pass-stdin) without commands eating it.
# ----------------------------------------------------------------------------
guest_script() {
cat <<'GUEST_EOF'
#!/bin/sh
# homelab guest collector — read-only
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH
LC_ALL=C
export PATH LC_ALL

have() { command -v "$1" >/dev/null 2>&1; }
TMO=""
if have timeout; then TMO="timeout 90"; fi
sec() { printf '\n\n########## %s ##########\n' "$1"; }
h()   { printf '\n$ %s\n' "$1"; }
c()   { h "$1"; $TMO sh -c "$1" 2>&1; }

redact() {
  awk '{
    l = tolower($0)
    if (match(l, /passw|passphrase|secret|token|private[ _-]?key|preshared[ _-]?key|api[ _-]?key|pwhash|credential|auth[_-]?key|bearer|vpn[_-]?user|(^|[^a-z])(pass|pwd)([^a-z]|$)/)) {
      s = RSTART
      while (substr(l, s, 1) !~ /[a-z]/) s++
      e = s
      while (e <= length($0) && substr($0, e, 1) ~ /[A-Za-z0-9_.-]/) e++
      print substr($0, 1, e - 1) " <REDACTED>"
      next
    }
    print
  }'
}

showfile() {
  for _sf in "$@"; do
    [ -f "$_sf" ] || continue
    printf '\n--- file: %s ---\n' "$_sf"
    redact < "$_sf"
  done
}

# qfind MAXDEPTH ROOT... -- FIND-EXPRESSION
# Never descends into network/pooled filesystems (NFS, SMB, mergerfs) where the
# local find supports -fstype; roots that don't exist are skipped.
qfind() {
  _d=$1; shift
  _roots=""
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    [ -d "$1" ] && _roots="$_roots $1"
    shift
  done
  [ $# -gt 0 ] && shift
  [ -n "$_roots" ] || return 0
  if [ -n "$FPRUNE" ]; then
    # shellcheck disable=SC2086
    $TMO find $_roots -maxdepth "$_d" \( -fstype nfs -o -fstype nfs4 -o -fstype cifs -o -fstype smb3 -o -fstype fuse.mergerfs -o -fstype fuse.sshfs \) -prune -o \( "$@" \) -print 2>/dev/null
  else
    # shellcheck disable=SC2086
    $TMO find $_roots -maxdepth "$_d" \( "$@" \) -print 2>/dev/null
  fi
}

ghost() { hostname 2>/dev/null || cat /etc/hostname 2>/dev/null; }

# sqlq DB SQL — read-only query with whatever SQLite client exists
sqlq() {
  h "sqlite: $2   [$1]"
  if have sqlite3 && _out=$(sqlite3 -readonly -header -separator ' | ' "$1" "$2" 2>&1); then
    printf '%s\n' "$_out"
  elif have python3; then
    python3 - "$1" "$2" <<'PY' 2>&1
import sys, sqlite3
con = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
cur = con.execute(sys.argv[2])
print(" | ".join(d[0] for d in cur.description))
for r in cur:
    print(" | ".join("" if v is None else str(v) for v in r))
PY
  else
    echo "(no sqlite3 or python3 available to read this database)"
  fi
}

section_basics() {
  sec "Identity"
  c 'hostname 2>/dev/null || cat /etc/hostname; grep -E "^(PRETTY_NAME|VERSION_ID)=" /etc/os-release; uname -r; uptime'
  c 'echo "CPUs: $(grep -c ^processor /proc/cpuinfo)"; free -h 2>/dev/null || free'
  sec "Network"
  c 'ip -br addr 2>/dev/null || ip addr'
  c 'ip route'
  showfile /etc/resolv.conf /etc/hosts
  sec "Listening ports (what this guest serves)"
  c 'ss -tulpn 2>/dev/null || netstat -tulpn 2>/dev/null'
  sec "Services"
  if have systemctl; then
    c 'systemctl list-units --type=service --state=running --no-pager --no-legend'
    c 'systemctl list-unit-files --type=service --state=enabled --no-pager --no-legend'
    c 'systemctl --failed --no-pager --no-legend'
  elif have rc-status; then
    c 'rc-status -a'
  fi
  sec "Storage & mounts"
  c 'df -hT -x tmpfs -x devtmpfs -x overlay 2>/dev/null || df -h'
  c 'lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT,MODEL,SERIAL,HCTL 2>/dev/null'
  c 'findmnt -t nfs,nfs4,cifs,smb3,fuse.mergerfs,fuse.sshfs 2>/dev/null || grep -E " (nfs|nfs4|cifs) " /proc/mounts'
  showfile /etc/fstab
  sec "Scheduled jobs"
  c 'crontab -l 2>/dev/null' | redact
  c 'ls -la /etc/cron.d 2>/dev/null'
  c 'systemctl list-timers --no-pager 2>/dev/null | head -30'
}

section_docker() {
  have docker || return 0
  sec "Docker"
  c 'docker version --format "server {{.Server.Version}}"'
  c 'docker ps -a --format "table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}"'
  c 'docker compose ls -a 2>/dev/null || docker-compose ls 2>/dev/null'
  h 'docker inspect — restart policy, networks, volumes/bind mounts per container'
  ids=$(docker ps -aq 2>/dev/null)
  if [ -n "$ids" ]; then
    # shellcheck disable=SC2086
    docker inspect --format '{{.Name}}  restart={{.HostConfig.RestartPolicy.Name}}  network_mode={{.HostConfig.NetworkMode}}{{range $k, $v := .NetworkSettings.Networks}}{{println}}    net {{$k}} ip={{$v.IPAddress}}{{end}}{{range .Mounts}}{{println}}    {{.Type}} {{.Source}} -> {{.Destination}}{{if not .RW}} (ro){{end}}{{end}}{{println}}' $ids 2>&1
  fi

  compose_list=$(
    {
      docker ps -a --format '{{.Label "com.docker.compose.project.config_files"}}' 2>/dev/null | tr ',' '\n'
      qfind 3 /opt /root /home /docker /data -- -type f \
        \( -name 'docker-compose*.yml' -o -name 'docker-compose*.yaml' -o -name 'compose.yml' -o -name 'compose.yaml' \)
    } | grep -v '^$' | sort -u
  )
  if [ -n "$compose_list" ]; then
    sec "Compose files (secrets redacted)"
    echo "$compose_list" | while IFS= read -r f; do
      [ -f "$f" ] || continue
      showfile "$f"
      d=$(dirname "$f")
      showfile "$d/.env"
      h "ls -la $d"
      ls -la "$d" 2>&1
    done
  fi
}

section_arr() {
  dbs=$(qfind 6 /opt /root /home /data /config /var/lib/radarr /var/lib/sonarr /var/lib/prowlarr /var/lib/lidarr /var/lib/readarr /var/lib/docker/volumes -- \
    -type f \( -name radarr.db -o -name sonarr.db -o -name prowlarr.db -o -name lidarr.db -o -name readarr.db \))
  if [ -n "$dbs" ]; then
    sec "*arr apps (root folders, download clients, indexers — no credentials)"
    printf '%s\n' "$dbs" | while IFS= read -r db; do
      case "$db" in
        */prowlarr.db)
          sqlq "$db" 'select Name, Implementation, Enable from Indexers'
          sqlq "$db" 'select Name, Implementation from Applications' ;;
        *)
          sqlq "$db" 'select Path from RootFolders'
          sqlq "$db" 'select Name, Implementation, Enable from DownloadClients' ;;
      esac
      cfg="$(dirname "$db")/config.xml"
      if [ -f "$cfg" ]; then
        h "grep settings from $cfg"
        grep -E '<(Port|SslPort|UrlBase|BindAddress|AuthenticationMethod|Branch)>' "$cfg" | redact
      fi
    done
  fi
  qbt=$(qfind 7 /opt /root /home /data /config /var/lib/qbittorrent /var/lib/docker/volumes -- -type f -name qBittorrent.conf)
  if [ -n "$qbt" ]; then
    sec "qBittorrent settings"
    printf '%s\n' "$qbt" | while IFS= read -r f; do
      h "grep paths/ports from $f"
      grep -iE 'savepath|temppath|finishedtorrentexportdir|port=|interface|address=' "$f" | redact
    done
  fi
}

section_jellyfin() {
  [ -d /var/lib/jellyfin ] || [ -d /etc/jellyfin ] || return 0
  sec "Jellyfin"
  c 'dpkg-query -W -f="\${Package} \${Version}\n" "jellyfin*" 2>/dev/null'
  h 'libraries and their folders'
  for f in /var/lib/jellyfin/root/default/*/options.xml; do
    [ -f "$f" ] || continue
    printf '%s\n' "$(basename "$(dirname "$f")")"
    grep -o '<Path>[^<]*</Path>' "$f" | sed 's/<[^>]*>//g; s/^/    /'
  done
  c 'grep -E "<(HardwareAccelerationType|VaapiDevice|EnableHardwareEncoding|EnableTonemapping)>" /etc/jellyfin/encoding.xml'
  c 'grep -E "<(InternalHttpPort|PublicHttpPort|BaseUrl|EnableHttps|KnownProxies)>" /etc/jellyfin/network.xml'
  c 'ls -l /dev/dri 2>/dev/null || echo "no /dev/dri inside container (no hardware transcoding device)"'
}

section_pihole() {
  have pihole || [ -d /etc/pihole ] || return 0
  sec "Pi-hole"
  c 'pihole -v'
  c 'pihole status'
  if [ -f /etc/pihole/pihole.toml ]; then
    for k in dns.upstreams dns.hosts dns.cnameRecords dns.revServers dns.domain dns.listeningMode \
             dns.interface misc.dnsmasq_lines dhcp.active dhcp.start dhcp.end dhcp.router dhcp.hosts; do
      have pihole-FTL && c "pihole-FTL --config $k"
    done
  else
    showfile /etc/pihole/setupVars.conf /etc/pihole/custom.list
    for f in /etc/dnsmasq.d/*.conf; do showfile "$f"; done
  fi
  if have pihole-FTL; then c 'pihole-FTL sqlite3 /etc/pihole/gravity.db "select enabled, address from adlist"'; fi
  if [ -d /etc/unbound ]; then
    sec "Unbound"
    for f in /etc/unbound/unbound.conf /etc/unbound/unbound.conf.d/*.conf; do showfile "$f"; done
  fi
}

section_wireguard() {
  have wg || [ -d /etc/wireguard ] || return 0
  sec "WireGuard (private/preshared keys are never printed)"
  c 'wg show'
  for f in /etc/wireguard/*.conf; do showfile "$f"; done
  if have pivpn; then c 'pivpn -c'; fi
  c 'sysctl net.ipv4.ip_forward'
  c 'iptables-save -t nat 2>/dev/null'
  c 'nft list ruleset 2>/dev/null'
}

section_npm() {
  d=""
  for p in /data /opt/nginxproxymanager/data /opt/nginx-proxy-manager/data /opt/npm/data; do
    if [ -d "$p/nginx/proxy_host" ]; then d=$p; break; fi
  done
  if [ -z "$d" ]; then
    hit=$(qfind 6 /opt /root /home /docker /var/lib/docker/volumes -- -type d -path '*/nginx/proxy_host' | head -1)
    [ -n "$hit" ] && d=$(dirname "$(dirname "$hit")")
  fi
  [ -n "$d" ] || return 0
  sec "Nginx Proxy Manager (data dir $d)"
  npmdb="$d/database.sqlite"
  if [ -f "$npmdb" ]; then
    {
      sqlq "$npmdb" 'select id, domain_names, forward_scheme, forward_host, forward_port, certificate_id, ssl_forced, access_list_id, enabled from proxy_host where is_deleted=0'
      sqlq "$npmdb" 'select id, nice_name, provider, domain_names, expires_on from certificate where is_deleted=0'
      sqlq "$npmdb" 'select * from redirection_host where is_deleted=0'
      sqlq "$npmdb" 'select * from stream where is_deleted=0'
      sqlq "$npmdb" 'select id, name from access_list where is_deleted=0'
      sqlq "$npmdb" "select id, advanced_config from proxy_host where is_deleted=0 and advanced_config <> ''"
    } | redact
  else
    echo "(no database.sqlite — NPM probably uses MySQL/MariaDB; summarising the generated nginx files instead)"
  fi
  if [ -d "$d/nginx/proxy_host" ]; then
    h "proxy host files (summary)"
    for f in "$d"/nginx/proxy_host/*.conf; do
      [ -f "$f" ] || continue
      printf '%s\n' "$f"
      grep -E 'server_name|set \$forward_scheme|set \$server|set \$port|ssl_certificate |include conf.d/include/(force-ssl|block-exploits)' "$f" | sed 's/^ */    /'
    done
  fi
  h "TLS certificates"
  for f in /etc/letsencrypt/live/*/fullchain.pem "$(dirname "$d")"/letsencrypt/live/*/fullchain.pem; do
    [ -f "$f" ] || continue
    printf '%s\n' "$f"
    openssl x509 -in "$f" -noout -subject -enddate -ext subjectAltName 2>&1 | sed 's/^/    /'
  done
}

section_bind() {
  have named || [ -d /etc/bind ] || return 0
  sec "BIND9"
  c 'named -v'
  c 'named-checkconf -p' | redact
  c 'named-checkconf -z'
  dir=$(named-checkconf -p 2>/dev/null | awk '/^[[:space:]]*directory/ {gsub(/[";]/, "", $2); print $2; exit}')
  named-checkconf -p 2>/dev/null | awk '/^[[:space:]]*zone / {z=$2} /^[[:space:]]*file / {gsub(/[";]/, "", $2); print z, $2}' |
  while read -r z f; do
    case "$f" in /*) ;; *) f="${dir:-/var/cache/bind}/$f" ;; esac
    case "$f" in */db.local|*/db.127|*/db.0|*/db.255|*/db.empty|*/db.root|*/root.hints) continue ;; esac
    printf '\n(zone %s)' "$z"
    showfile "$f"
  done
}

section_suwayomi() {
  qfind 6 /root /opt /home /var/lib/suwayomi /var/lib/docker/volumes -- -type f -name server.conf | grep -iE 'tachidesk|suwayomi' |
  while IFS= read -r f; do
    sec "Suwayomi ($f)"
    grep -E '^[[:space:]]*server\.(ip|port|downloadsPath|localSourcePath|backupPath|extensionRepos|webUIFlavor|basicAuthEnabled|socksProxyEnabled|downloadAsCbz|autoDownloadNewChapters)' "$f" | redact
  done
}

omv_read() {
  t=$(mktemp 2>/dev/null || echo "/tmp/omv.$$")
  omv-confdbadm read "$1" > "$t" 2>&1
  if have python3 && python3 -m json.tool < "$t" > "$t.p" 2>/dev/null; then
    redact < "$t.p"
  else
    redact < "$t"
  fi
  rm -f "$t" "$t.p"
}

section_omv() {
  [ -f /etc/openmediavault/config.xml ] || have omv-confdbadm || return 0

  sec "OpenMediaVault — version & plugins"
  c 'dpkg-query -W -f="\${Package} \${Version}\n" "openmediavault*" 2>/dev/null'
  c 'grep PRETTY_NAME /etc/os-release'

  sec "OMV — SUMMARY: filesystems -> disks, shared folders -> SMB/NFS"
  if have python3; then
    python3 - <<'PY' 2>&1
import json, os, subprocess

def run(cmd):
    try:
        return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              universal_newlines=True, timeout=60).stdout
    except Exception:
        return ""

def read(model):
    out = run(["omv-confdbadm", "read", model]).strip()
    if not out:
        return []
    try:
        d = json.loads(out)
    except ValueError:
        return []
    return d if isinstance(d, list) else [d]

def disks_under(dev):
    found = []
    for l in run(["lsblk", "-s", "-nrpo", "NAME,TYPE", dev]).splitlines():
        p = l.split()
        if len(p) >= 2 and p[1] == "disk" and p[0] not in found:
            found.append(p[0])
    return found

def diskinfo(d):
    return " ".join(run(["lsblk", "-dno", "SIZE,MODEL,SERIAL,HCTL", d]).split())

mps = read("conf.system.filesystem.mountpoint")
by_uuid = {m.get("uuid"): m for m in mps}

print("FILESYSTEMS (what OMV mounts, and which disk each one lives on)")
if not mps:
    print("  (none found in the OMV database)")
for m in mps:
    src = m.get("fsname", "") or ""
    dev = ""
    if src.startswith("/dev/"):
        dev = os.path.realpath(src)
    elif src.startswith("UUID="):
        dev = os.path.realpath("/dev/disk/by-uuid/" + src[5:])
    elif src and os.path.exists("/dev/disk/by-uuid/" + src):
        dev = os.path.realpath("/dev/disk/by-uuid/" + src)
    print("\n  " + str(m.get("dir")))
    print("    type: %s   source: %s%s" % (m.get("type"), src, ("  ->  " + dev) if dev else ""))
    for d in (disks_under(dev) if dev else []):
        print("    on disk: %s   %s" % (d, diskinfo(d)))
    if m.get("opts"):
        print("    mount options: " + str(m.get("opts")))
    if m.get("comment"):
        print("    comment: " + str(m.get("comment")))

sfs = read("conf.system.sharedfolder")
smb = read("conf.service.smb.share")
nfs = read("conf.service.nfs.share")
print("\n\nSHARED FOLDERS (and how each one is shared)")
if not sfs:
    print("  (none found in the OMV database)")
for sf in sfs:
    mp = by_uuid.get(sf.get("mntentref"), {})
    base = mp.get("dir", "<unknown filesystem %s>" % sf.get("mntentref"))
    path = os.path.join(base, (sf.get("reldirpath") or "").lstrip("/"))
    print("\n  %s  ->  %s" % (sf.get("name"), path))
    if sf.get("comment"):
        print("    comment: " + str(sf.get("comment")))
    shared = False
    for s in smb:
        if s.get("sharedfolderref") == sf.get("uuid"):
            shared = True
            print("    SMB share : enabled=%s readonly=%s guest=%s browseable=%s" % (
                s.get("enable"), s.get("readonly"), s.get("guest"), s.get("browseable")))
    for n in nfs:
        if n.get("sharedfolderref") == sf.get("uuid"):
            shared = True
            print("    NFS export: client=%s options=%s extra=%s" % (
                n.get("client"), n.get("options"), n.get("extraoptions")))
    if not shared:
        print("    not shared over SMB or NFS (may be used locally, e.g. by Docker/compose or rsync)")
PY
  else
    echo "(python3 not available — see the raw sections below)"
  fi

  sec "OMV — disks, partitions, filesystems"
  c 'lsblk -o NAME,KNAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINT,MODEL,SERIAL,HCTL,ROTA,TRAN'
  c 'df -hT -x tmpfs -x devtmpfs -x overlay'
  c 'findmnt -l -o TARGET,SOURCE,FSTYPE,OPTIONS | grep -E "^/(srv|export|mnt|media)"'
  showfile /etc/fstab
  c 'systemctl list-units --type=mount --all --no-pager --no-legend | grep -E "srv-|export-"'
  for f in /etc/systemd/system/srv-*.mount /etc/systemd/system/export-*.mount; do showfile "$f"; done

  sec "OMV — RAID / LVM / ZFS / Btrfs / mergerfs / SnapRAID"
  c 'cat /proc/mdstat'
  if have mdadm; then c 'mdadm --detail --scan'; for m in /dev/md[0-9]* /dev/md/*; do [ -b "$m" ] && c "mdadm --detail $m"; done; fi
  if have pvs; then c 'pvs'; c 'vgs'; c 'lvs'; fi
  if have zpool; then c 'zpool status'; c 'zfs list'; fi
  if have btrfs; then c 'btrfs filesystem show'; fi
  c 'findmnt -t fuse.mergerfs -o TARGET,SOURCE,OPTIONS'
  showfile /etc/snapraid.conf
  for f in /etc/snapraid*.conf; do showfile "$f"; done

  sec "OMV — SMART (drives in standby are NOT woken up)"
  for d in $(lsblk -dnpo NAME,TYPE | awk '$2=="disk" {print $1}'); do
    c "smartctl -n standby -i -H -A $d"
  done

  sec "OMV — what is actually being served right now"
  showfile /etc/exports
  c 'exportfs -v'
  c 'testparm -s 2>/dev/null' | redact
  c 'pdbedit -L 2>/dev/null'
  h 'service states'
  for s in smbd nmbd nfs-server rpcbind docker; do printf '  %-12s %s\n' "$s" "$(systemctl is-active "$s" 2>/dev/null)"; done
  c 'ss -tn state established "( sport = :2049 or sport = :445 )"'
  echo '  ^ connected clients: :2049 = NFS, :445 = SMB'

  sec "OMV — users & groups"
  h 'local users (UID >= 1000)'
  getent passwd | awk -F: '$3 >= 1000 && $3 < 65534 {print "  " $1, "uid=" $3, $6}'
  c 'getent group users'

  sec "OMV — configuration database (raw)"
  ids=$(omv-confdbadm list-ids 2>/dev/null | grep -E 'filesystem|sharedfolder|smb|nfs|rsync|remotemount|mergerfs|snapraid|compose|ftp|webdav|usermanagement|usermngmnt|smartmontools|hdparm|powermgmt|zfs|lvm|mdadm|raid')
  [ -n "$ids" ] || ids="conf.system.filesystem.mountpoint conf.system.sharedfolder conf.service.smb conf.service.smb.share conf.service.nfs conf.service.nfs.share conf.service.rsync.job conf.service.rsyncd.module conf.service.smartmontools.device conf.system.storage.hdparm"
  for id in $ids; do
    h "omv-confdbadm read $id"
    omv_read "$id"
  done
}

main() {
  FPRUNE=""
  if find / -maxdepth 0 \( -fstype nfs -o -fstype nfs4 \) -prune -o -print >/dev/null 2>&1; then FPRUNE=1; fi
  printf 'Collected %s on %s as %s by homelab guest collector\n' "$(date)" "$(ghost)" "$(id -un 2>/dev/null)"
  if [ "$(id -u)" != 0 ]; then echo "WARNING: not running as root — some sections will be incomplete"; fi
  section_basics
  section_docker
  section_arr
  section_jellyfin
  section_pihole
  section_wireguard
  section_npm
  section_bind
  section_suwayomi
  section_omv
  printf '\n\n########## END ##########\n'
}

main </dev/null
exit 0
GUEST_EOF
}

# ----------------------------------------------------------------------------
# Entry point
# ----------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case $1 in
    --guest)      MODE=guest ;;
    --node-local) MODE=node; OUT=${2:?--node-local needs a directory}; shift ;;
    --no-ssh)     DO_SSH=0 ;;
    --no-guests)  DO_GUESTS=0 ;;
    --out)        OUT=${2:?--out needs a directory}; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)            echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

case $MODE in
  guest)   guest_script | sh ;;
  node)    main_node_local ;;
  cluster) main_cluster ;;
esac
