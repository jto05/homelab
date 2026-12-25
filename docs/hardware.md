# Hardware

## pve1: Minisforum MS-A2

The main workhorse.

| Component | Detail |
|---|---|
| CPU | AMD Ryzen 9 7945HX, 16 cores / 32 threads |
| RAM | 32 GB (29 GiB usable) |
| Boot / VM storage | Kingston OM8TAP4 1 TB NVMe (PCIe 4) |
| GPU | NVIDIA RTX A1000 (used by Jellyfin for NVENC), AMD Radeon iGPU |
| Networking | 2 × 10GbE SFP+ (Intel X710), 2.5GbE (Realtek RTL8125), 2.5GbE (Intel I226-V), Wi-Fi 6E |
| In use | One NIC bridged as `vmbr0` |

## pve2: AZW Mini S

Low-power, always-on box for network services.

| Component | Detail |
|---|---|
| CPU | Intel N150, 4 cores / 4 threads |
| RAM | 16 GB (15 GiB usable) |
| Boot / VM storage | 512 GB NVMe |
| Networking | 1GbE (Realtek RTL8111), Wi-Fi |

## Drive enclosure

A USB enclosure attached to pve1. All four drives are passed through to the OpenMediaVault VM (details in [storage.md](storage.md)).

| Drive | Capacity | Pool | Notes |
|---|---|---|---|
| Seagate Exos 7E8 (ST6000NM0115) | 6 TB | media | Enterprise 7200 rpm |
| Seagate Exos 7E8 (ST6000NM0115) | 6 TB | media | Enterprise 7200 rpm |
| Seagate BarraCuda (ST1000DM010) | 1 TB | data | Desktop drive |
| WD RE2-GP (WD1000FYPS) | 1 TB | data | Oldest drive (~57,000 power-on hours), first to be replaced |

All four pass SMART with zero reallocated or pending sectors.

## Room for growth

- **10GbE:** the MS-A2's SFP+ ports are unused. A 10GbE link to a switch would matter once storage moves off USB.
- **Drive bays:** the enclosure is the main limitation. Moving the disks to SATA or SAS on a dedicated storage box would give OMV direct access to SMART data and remove USB as a failure point.
