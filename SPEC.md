# vismon: a process monitor that accounts for all memory, disk and network use

The name is short for viscera monitor, as in internal organs.

## Problem

Existing monitors rank processes by RSS. On this laptop that hid the largest consumer: about 10 GB of GPU buffers, which an integrated GPU keeps in system RAM. RSS also double-counts shared pages, ignores swap, and shows reclaimable file cache as if an app were using it.

The monitors are expensive too. GNOME Resources, measured on 2026-12-22, used 245 MB PSS, 260 MB of GPU buffers and 11% of a core averaged over 32 minutes.

## Goals

1. Show each process's RAM, GPU memory and swap, scaled against total system RAM.
2. Group processes by the app they belong to, with a setting to roll descendants up into the parent or not.
3. Click a process to see its CPU, RAM, GPU and swap over time.
4. Quit or kill it from there.
5. Do the same for disk and network traffic: say which process it belongs to, what couldn't be traced, and why something is slow.
6. Stay small enough that it never matters on its own list.

## Non-goals for v1

- Renicing processes
- UDP traffic per app, drive health and lookups of host names (see Not measured)
- History that survives a restart, or background recording while the app is closed
- Leak warnings. The history will hold the data if they are wanted later
- Remote machines, containers as first-class objects, non-Linux systems

## Definitions

Use these terms in the UI and the code.

| Term | Meaning | Source |
|---|---|---|
| **RAM** | Proportional set size (PSS): private pages plus a fair share of shared ones, less Released | `Pss − LazyFree` in `/proc/PID/smaps_rollup` |
| **Released** | Memory a program gave up with `MADV_FREE`, which it can take back until the kernel reclaims it | `LazyFree` in `smaps_rollup` |
| **GPU** | GPU buffers resident in system RAM, attributed to one owner | `drm-resident-*` in `/proc/PID/fdinfo/FD` |
| **Swap** | Proportional swapped-out memory, at uncompressed size | `SwapPss` in `smaps_rollup` |
| **Zswap** | RAM holding the compressed part of that swap. Estimated per process | cgroup `memory.stat`, shared out by Swap |
| **In RAM** | RAM + GPU + Zswap. The headline number and default sort | derived |
| **Self** | One process only | |
| **Total** | A process plus all its living descendants | |
| **App** | A process connected to the display server, plus its descendants down to the next app | see App detection |
| **CPU** | Percent of one core, so 8 cores can reach 800% | `utime + stime` in `/proc/PID/stat` |
| **Read, Write** | Bytes a process caused to be read from drives, or changed in files on them | `read_bytes`, and `write_bytes` less `cancelled_write_bytes`, in `/proc/PID/io` |
| **Disk** | Read + Write | derived |
| **Faults** | Times a second a process stopped to wait for memory to come from a drive or zswap | `majflt` in `/proc/PID/stat` |
| **External, Local** | Traffic that leaves the machine, other devices on the same network included; traffic that stays on it | see Network |
| **Down, Up** | Bytes received and sent, in the traffic being shown (see Traffic shown) | TCP counters, or a container's interfaces |
| **Network** | Down + Up | derived |
| **Latency** | Round-trip time | `rtt` in the connection's `tcp_info` |
| **Resent** | Share of sent bytes that had to be sent again | `bytes_retrans ÷ bytes_sent` |
| **Untraced** | Traffic the machine saw that no process or container can be charged with | derived |

Swap itself is never added to In RAM, only the RAM its compressed copy takes. See Zswap attribution.

## Interface

One window with three pages, Memory, Disk and Network. Each has a system bar on top, the process table below, and the detail pane under it when a row is selected. Clicking a row selects it, and clicking its triangle expands it. A status line at the bottom describes whatever the pointer is over, in place of tooltips.

```
┌──────────────────────────────────────────────────────────────────────┐
│ [Memory 21.3 / 30.9 GB] [Disk R 15 W 17 M/s] [Network ↓ 1.3 ↑ 0.1 M/s]│
├──────────────────────────────────────────────────────────────────────┤
│ RAM  21.3 / 30.9 GB                   9.8 available   CPU  26%       │
│ [apps ▒▒▒▒|GPU ███████|kernel ▒|zswap ▒▒|cache ░░|free] ┌──────────┐ │
│ Swap 10.1 G, 0 on disk   Compression 2.6:1   [█████  ]  └▁▂▁▃▂▅▃▂▁▂┘ │
├──────────────────────────────────────────────────────────────────────┤
│ [filter…]     Group: App ▾       [x] Roll up children    ⚙          │
│                                           ─── Swap ───               │
│ Name              CPU  In RAM   RAM   GPU  Full  Zswap  Share of RAM │
│ ▾ ◆ ardia    24   12%   7.1 G 1.9 G 4.8 G 0.9 G ~0.4 G  [███▌▒    ]  │
│     ◆ ardia (gpu)  3%   4.5 G 0.1 G 4.4 G 0.1 G  ~40 M  [██▎      ]  │
│ ▸ ◆ t3code   31    8%   3.1 G 2.3 G 0.3 G 1.0 G ~0.5 G  [█▌▒      ]  │
├──────────────────────────────────────────────────────────────────────┤
│ ◆ ardia (gpu)  pid 1830679 [Self|Total]          [1m] [10m] [6h]     │
│ Memory (stacked RAM, GPU, Zswap; swap line)    CPU                   │
└──────────────────────────────────────────────────────────────────────┘
```

### Pages

- The tabs show each resource's current figure on every page, so a glance at one covers all three. `1`, `2` and `3` switch while no text field has focus.
- Grouping, rollup, filter, expanded rows and the selected process are shared. Sort order and visible columns belong to a page.
- The Disk and Network columns, header and graphs are below. Everything else about the table and pane works as it does for memory. Rolled-up rates and totals add up.
- Rates in the table and header are averages over the last 10 seconds, or since the reading before that if readings are further apart. Shorter ones make the sort order jump. Graphs show every sample.
- A blank cell means unknown and `0` means none, as with GPU.

### System bar

On the Memory page, segments come from `/proc/meminfo` and must add up to `MemTotal`:

| Segment | Fields |
|---|---|
| Apps | `AnonPages + Shmem`, less Released |
| GPU | `GPUActive + GPUReclaim` |
| Kernel | `Slab + PageTables + KernelStack` |
| Zswap | `Zswap` |
| Cache | `Cached + Buffers − Shmem`, styled as reclaimable |
| Released | `LazyFree`, summed over processes |
| Free | `MemFree` |
| Other | the remainder |

On the reference machine these fields left 0.6 GB in Other. The table's RAM column will not sum to Apps, because PSS includes mapped file pages. Hovering a segment's legend entry explains it in the status line.

**Released** is separate because it is neither in use nor cache: the program has thrown the contents away, but the pages aren't free until the kernel reclaims them. Every kernel figure counts them as something else. They stay in RSS, PSS and `AnonPages`, and move to `Inactive(file)`, where they remain even after the program takes them back. That is why Cache isn't read from the file lists, here or for a unit. The segment is left out of the legend while it is too small to draw.

Known limits: what other users' processes have released counts as Apps, as the kernel has no total and `status` doesn't say. Releasing memory and taking it back don't change RSS, so a row can lag behind by as long as a PSS reading lasts.

Used swap is not the same as disk use. The kernel gives every swapped page a slot, including pages that zswap holds in RAM, pages since read back, and all-zero pages that are stored nowhere. On the reference machine 10 GB of swap was in use and nothing had ever been written to disk: 7.7 GB was compressed into 2.9 GB of RAM. The swap line therefore also shows how much can be on disk: used swap less `Zswapped` and `SwapCached`, and never more than `pswpout` in `/proc/vmstat`. Swap on zram devices, listed in `/proc/swaps`, isn't counted as on disk either.

Everything about zswap is hidden on machines that don't use it: the segment, the column with its setting and the heading it shares with Swap, the pane's reading and the explanations. A machine uses zswap if `/sys/module/zswap/parameters/enabled` is `Y` or its pool isn't empty yet.

Known limit: zram isn't accounted for beyond that. The RAM it takes is in Other, and it has no compression ratio.

**Compression** is `Zswapped ÷ Zswap`: how many times smaller zswap makes the pages it holds. It is left out while zswap is empty.

**CPU** is how busy all cores are together, from `/proc/stat`, as a figure and a graph of the last 5 minutes. Here 100% is the whole machine, while the table's CPU column counts each core as 100%. The status line says so. Time waiting for I/O counts as idle.

If the kernel lacks `GPUActive`, use the sum of attributed GPU memory and label the segment "GPU (estimated)".

### Disk header

One line per physical drive: name, read and write rate, latency of each, queue length, and a graph of the last 5 minutes. Below them, two bars of equal width show what the last minute's reads and writes were made of:

| Segment | Meaning |
|---|---|
| Apps | cgroups under `user.slice` |
| Services | every other top-level cgroup |
| Kernel | the rest: filesystem bookkeeping and other work the kernel charges to nobody |

They come from cgroups, not from the table, because only cgroups are counted where the drive is. Over 90 s on the reference machine the drive wrote 1,500 MB: 373 MB for apps, 490 MB for services, 637 MB for neither. Showing that last part is the point of the bar.

A last line has **Swap**, what was read and written (hidden when all swap is on zram), and **Re-read**, file data read again after RAM ran short and dropped it. Re-read is measured in RAM, before the filesystem's compression, and can exceed what the drive read: 950 MB against 385 MB in one minute here. Never show it as a share of reads.

Latency is the average time per request, blank when there were none. Explain in the status line that drives acknowledge writes in batches, so write latency is normally the higher one.

### Network header

One line per physical interface that is up: name, down and up rate, a graph of the last 5 minutes, and its errors and drops if it has had any since vismon started. Then two bars, down and up, for the last minute:

| Segment | Meaning |
|---|---|
| Apps | TCP connections that leave the machine and could be charged to a process or unit, system services included |
| Containers | traffic of other network namespaces, at most what the first segment leaves. An estimate, `~`, because it includes traffic between containers |
| Untraced | the rest: UDP, including HTTP/3 in browsers, packet headers, connections too short to be seen or whose owner wasn't found within 10 s, and what a container carried between its last reading and its exit |

A last line has the machine's latency and resent share, over external connections. The header and the Network tab's figure are always external, whatever the table shows, because they describe the interfaces.

Only interfaces with hardware behind them count. Loopback, bridges, `veth` pairs and tunnels carry bytes that a physical interface also carries, or that never leave.

### Traffic shown

A control on the Network page, next to Group: **External**, **Local** or **All**. External is the default, as local traffic is mostly programs talking to their own helpers. The choice is saved, and applies to the table and the pane:

- Down, Up, Network, both totals and Connections cover only the traffic shown. So do sorting, rollup, the pane's graphs and its list of connections. Changing it shows past data at once, as both kinds are always recorded.
- Latency and Resent cover the connections shown. With All they leave out local ones, whose near-zero latency would hide the real one.
- Share of network is measured against what the interfaces carried for External, all traced local traffic for Local, and the two together for All.
- Local traffic between two processes counts for both, as one's Up and the other's Down. A row that holds both ends shows both.
- A container's figure is external, since its interfaces don't tell the two apart. With Local it is blank.
- If the selected process has connections that aren't shown, the list's title says how many: "6 connections, 3 local hidden".
- An unknown value in the settings file counts as External, and leaves the other settings alone.

### Process table

- **Share of RAM** draws RAM, GPU and Zswap as adjacent solid segments, with full width equal to `MemTotal`. A striped segment follows for Swap less Zswap: the further RAM the process would need if all its swap came back. The status line gives the row's PID, percentage of RAM and command, and what started an app.
- **Swap** and **Zswap** describe the same memory: what was swapped out at its full size, and the RAM its compressed copy still takes. They are two normal columns, titled Full size and Zswap, under one Swap heading. Pointing at either title, the heading or a row's figures says in the status line that they are the same memory and only Zswap counts towards In RAM. A row's two figures also share a background. Each sorts and hides on its own. With one hidden, the other is a plain column under its own name.
- The columns per page are below. The bold one is the default sort, descending. The last draws two adjacent segments, with full width equal to the machine's own traffic over the same time (for Network, see Traffic shown), cut off there if the row has more.

| Page | Columns |
|---|---|
| Memory | Name, CPU, **In RAM**, RAM, GPU, Swap (Full size, Zswap), Share of RAM |
| Disk | Name, **Disk**, Read, Write, Total read, Total written, Faults, Share of disk |
| Network | Name, **Network**, Down, Up, Total down, Total up, Connections, Latency, Resent, Share of network |

- Total read and written count from when a process started, and include children that have exited. Total down and up count from when vismon started. The status line says so.
- Latency is averaged over a row's connections, weighted by their traffic. Resent covers the last minute and is blank if nothing was sent.
- Columns are sortable, and sorting applies among siblings. The order must not change while the pointer is over a row, unless the user changes the sort or rollup.
- The filter matches name, command line and PID. It keeps ancestors of matches visible, dimmed.
- Names use the executable, with a role where one is known, such as `--type=gpu-process` → "gpu". Nix wrapper names (`.foo-wrapped`) and `/nix/store/HASH-` prefixes are stripped.
- Programs with a desktop entry show its icon, and so does the detail pane (see Icons). The others leave its place empty, so names stay aligned.
- Values from an incomplete source carry a `~` (see Permissions). On the Memory page only if they can be off by more than 2%, so that one small unread process doesn't mark a whole app. RAM can be off by the unread processes' RSS less `RssAnon`, the pages others may share, and Swap by all of their swap. Zswap is always an estimate.
- Keyboard: up and down move between rows, and an open detail pane follows. Right expands a row or enters it, left collapses it or goes to its parent. `/` filters, `Enter` opens detail, `Esc` clears the filter while typing in it and otherwise closes detail.

### Grouping

| Mode | Hierarchy |
|---|---|
| **App** (default) | `ppid` tree, with every app as a top-level row |
| **Parent** | `ppid` tree as it is |
| **None** | flat list |

In App and Parent modes, PID 1, the user's `systemd` manager, the compositor and the compositor's ancestors are boundaries: their children become top-level rows. Otherwise the login manager's row would contain the whole session.

App mode exists because a program started from a terminal is that terminal's descendant. On the reference machine ghostty's row was 6.6 GB, of which 2.5 GB was T3 Code and 2.1 GB a slicer. As apps they get their own rows, and ghostty's falls to 1.6 GB. Shells, builds and other command-line programs stay with the terminal, and an app's own headless children stay with the app.

- A process that is connected to the display server becomes a top-level row, whether a terminal or another app started it.
- It stays under its parent if both run the same executable, so a browser's helpers don't split off.
- Once an app, a process stays one until it exits or runs another program, so rows don't jump. A child caught between fork and exec still holds its parent's connection, which is why running another program resets it.
- The status line and the detail pane say what started it, such as "from ghostty › fish".

Known limits: clipboard tools such as `wl-copy` get a row while they run, and so may a terminal editor that uses the X11 clipboard. An app whose helpers connect to the display through a different executable shows as two rows. Flatpak apps, which may use a socket of their own, and Steam games are untested.

cgroups are not used for grouping. T3 Code moves only some of its processes to its own scope, so half of its memory stayed in ghostty's, and it gives each agent another scope. The unit is shown as a fact instead, which still identifies a process whose parent has exited: an `opencode serve` left behind by a finished agent had PPID 1, and only its cgroup tied it to that agent.

Kernel threads are hidden. They were 413 of 686 processes on the reference machine and own no user memory.

### Roll up children

A persistent toggle that applies in App and Parent modes.

| | On (default) | Off |
|---|---|---|
| Parent row shows | Total | Self |
| Sort uses | Total | Self |
| Expanded parent | Total, with a "self" row as its first child | Self |
| Collapsed parent | Total | Self, plus a muted "+N hidden, X GB", or their rate on the other pages |
| Detail pane opens on | Total | Self |

With rollup on, a parent and its children overlap by design. Any footer sum therefore counts top-level rows only.

### Detail pane

- Memory graph: RAM, GPU and Zswap stacked, swap as a separate line. The axis fits the data, or a toggle makes it total system RAM.
- CPU graph on the same time axis. One crosshair reads both; without it the readings are the latest.
- On the Disk page the two graphs are Read and Write, and on the Network page Down and Up. The same process stays selected when the page changes.
- Disk facts add writes cancelled because the file was deleted first, and the unit's own Read, Write and Re-read.
- On the Network page the two graphs are smaller and above each other, to make room for a list of connections beside them (see Connections).
- Ranges: 1 minute, 10 minutes, 6 hours. The 6-hour graphs show averages, with peaks behind them.
- Values are drawn as steps, each as wide as the time it covers, so slower sampling is visible.
- A process that has never had children has no Self/Total switch.
- Self/Total switch, independent of the table setting.
- Facts: command line, PID, parent, what started it, unit, time since it started, thread count, memory released, GPU buffers marked purgeable. Also the unit's file cache (`file − shmem` in `memory.stat`, as tmpfs can't be given up), labelled reclaimable and never added to In RAM.
- When a process exits, its graph stays open and is marked "exited".

### Connections

The selected process's TCP connections, or with Total its descendants' too: the busiest 50 over the last 10 seconds, and how many more there are. Each shows the remote address and port, down and up rates, current and best latency, resent share, and what is holding it back:

| Shown | When, over the last interval |
|---|---|
| this app, reading slowly | received data is waiting to be read (`idiag_rqueue`) in two samples in a row |
| the other end | over half the time spent sending was limited by its receive window (`rwnd_limited`) |
| this app's buffer | over half was limited by the send buffer (`sndbuf_limited`) |
| the network | sending for over half the interval (`busy_time`) and none of the above |
| nothing | otherwise, which includes a download that its sender or the network limits: that can only be seen at the other end |

With All, local connections are marked local. Addresses are shown as they are, because looking up their names would create traffic and tell a name server what is being watched. For containers and for services whose connections can't be read, the pane says so instead of showing an empty list.

### Quit and kill

Two buttons in the detail pane. The table has none, so a stray click can't end anything.

- **Quit** sends `SIGTERM` to the selected process only, so an app can save and close its own helpers.
- **Kill** sends `SIGKILL` to the process and everything in its row. It asks first, saying how many processes will end and that unsaved work is lost. Apps with their own row are not included, though closing a terminal can still end apps started from it.
- Signals go through a pidfd, opened and then checked against the process's start time, so a reused PID is never hit.
- For processes of other users, the pane says why they can't be ended instead of showing the buttons. For the compositor and the session's other boundaries, Quit asks too, because it ends the session.
- If a signal fails, the pane shows the kernel's reason.

### Settings

Stored in `$XDG_CONFIG_HOME/vismon/config.json`, since Blood's standard library reads JSON and not TOML: page, grouping, rollup, refresh interval while focused (1, 2, 5 or 10 s; default 2), each page's sort column and visible columns, traffic shown, theme (system, light, dark), compositor override. A file from before there were pages keeps its sort and columns, for Memory. The settings panel holds the interval, the current page's columns and the theme. The compositor override, a process name for sessions where none is found, is only in the file.

The system theme comes from the desktop portal, once at startup. `ui` reports no changes to it.

## Data collection

### GPU attribution

1. Find descriptors that point at `/dev/dri/*` and read their `fdinfo`.
2. Deduplicate by `(drm-pdev, drm-client-id)`. Duplicated descriptors report the same client.
3. Sum `drm-resident-*` over regions in system RAM (`system`, `gtt`, `stolen`). Regions named `vram*` belong to a discrete card and go in a separate "VRAM" value that is excluded from In RAM.
4. For the compositor only, subtract `drm-shared-*`. Its shared buffers are windows owned by other apps.

Step 4 prevents gross double-counting: on the reference machine the raw sum was 13.8 GB, against 10.2 GB in `GPUActive`. After subtracting Hyprland's 3.7 GB of shared buffers it was 10.1 GB.

Identify the compositor with `SO_PEERCRED` on the Wayland socket, falling back to the config override. Show any remaining gap to `GPUActive` as "unattributed" in the GPU segment's explanation; do not scale values to hide it.

Matching buffers by dma-buf inode was tested and rejected. Processes close those descriptors after import, so it found 1.0 GB of Ardia's 2.4 GB of shared buffers.

### App detection

1. Ask the kernel for every Unix socket with its name and peer (`NETLINK_SOCK_DIAG`, `UDIAG_SHOW_NAME | UDIAG_SHOW_PEER`).
2. A connected socket named `wayland-N` or `.X11-unix/XN` is the display server's end. Its peer inode is the app's end.
3. A process holding a descriptor for one of those inodes is an app. The descriptor scan for DRM clients already reads every link, so it records socket inodes too.

This takes 0.6 ms for 1,400 sockets, needs no privileges, and works with any compositor. It runs with the 10 s descriptor scan, so an app can sit under its launcher for up to 10 s after it starts. If the kernel refuses, App mode shows the same rows as Parent mode.

Rejected signals: a controlling terminal, which apps started from a shell have too; GPU use, which some apps lack and many helpers have; and the compositor's window list, which has no portable interface and misses apps with no window open.

### Icons

A program is matched to a desktop entry by its executable's name, first in the Nix package it runs from and then in the `applications` folders of `XDG_DATA_HOME` and `XDG_DATA_DIRS`. The entry's ID counts most, then the ID's last part (`Evince` in `org.gnome.Evince`), its command, and its `StartupWMClass`. A command with arguments of its own is ignored, because it can be a shortcut to one page or game. If nothing matches and all entries of the program's Nix package share an icon, that is used: Google Chrome's entry starts a script, not `chrome`.

The icon comes from the desktop's icon theme, as the settings portal names it at startup, then the themes it inherits from, then `hicolor`. PNG and SVG files are drawn at the window's exact pixel size, on a thread of their own. A program is looked up once, when it first has a row. Its icon is redrawn if the window's scale changes.

Known limits: Flatpak apps, and programs run by an interpreter such as Python, show no icon. `ui` holds at most 256 images. Radial gradients in SVG files are drawn slightly differently from other apps.

### Zswap attribution

The kernel reports compressed swap per cgroup, not per process. For each cgroup with processes in it:

1. Read `zswap` (compressed) and `zswapped` (original size) from `memory.stat`. If the cgroup has no memory accounting, use the nearest one around it that does.
2. Subtract the figures of cgroups inside it that have processes, because the kernel's are cumulative.
3. Give each process `zswap × its Swap ÷ max(zswapped, all its processes' Swap)`.

Dividing by `zswapped` when it is larger leaves out swapped tmpfs files, which belong to no process. The result is exact per cgroup and an estimate per process, because some memory compresses better, so the column carries `~`. Show the remainder in the Zswap segment's explanation.

Checked by pushing 450 MB of a known process out of RAM: it was charged 228 MB, the figure its cgroup reported. About 93% of the pool was traced on the reference machine.

### Disk

**Machine.** `/proc/diskstats` for drives with a `/sys/block/NAME/device`, which leaves out partitions, `loop`, `zram`, `dm` and `md` layers that would count the same bytes again. Latency is time spent ÷ requests completed, and queue length is weighted time ÷ elapsed time. `workingset_refault_file` in `/proc/vmstat` gives Re-read, and `pswpin` and `pswpout` Swap; zswap's traffic isn't in those two. `io.stat` of the root and top-level cgroups gives the bars, counting only the same drives.

**Processes.** `/proc/PID/io`, readable for the user's own processes. `rchar` and `wchar` in it are not used: they count pipes and sockets as well.

When a process reaps a child, the kernel adds the child's whole counters to the parent's. A child that wrote 52 MB was seen to add 52 MB to its parent at that moment, not before. So:

1. When a process disappears, note its last counters as owed by its parent.
2. Take what is owed off the parent's next increases, for rates. Drop a debt that is still open after 60 s, because a parent that ignores its children never gets their counters.
3. What a child did after its last reading, or without ever being seen, stays with the parent. A build's many short processes therefore still count.
4. A row's total is the kernel's figure, plus those of its living descendants. The debt keeps nothing out of it, since an exited child is no longer added separately.

A process whose parent isn't the one that reaps it (reparented to PID 1 or a subreaper) is owed by that one.

**Services and containers.** Processes of other users refuse `io`. If no process of a cgroup can be read, charge the cgroup's own `io.stat`, less that of cgroups inside it that have processes, to its first process: the one whose parent is outside it, or the oldest if there are several. Mark it `~`. This is the **unit rule**, used for network too.

### Network

**Machine.** `/proc/net/dev` for interfaces with a `/sys/class/net/NAME/device`.

**Connections.** Ask `NETLINK_SOCK_DIAG` for TCP sockets, IPv4 and IPv6, with `INET_DIAG_INFO`, in every state but `LISTEN`, `TIME_WAIT` and `NEW_SYN_RECV`. It needs no privileges and answers for all users. Key connections by the socket's cookie: `tcp_info` has cumulative `bytes_received`, `bytes_sent`, `bytes_retrans`, and the times the pane needs. The first list is a baseline; a connection first seen later counts from zero.

Closing connections would lose their last bytes, so also join the `SKNLGRP_INET_TCP_DESTROY` and `SKNLGRP_INET6_TCP_DESTROY` groups, and drain them without blocking on each tick. An event has the cookie and final counters but no inode or cgroup, so it can only finish a connection that is already known. If the socket's buffer overflows, carry on. Connections that open and close between two lists stay untraced: in 90 s they were 90% of all connections and 3% of the bytes.

**Owner.** The descriptor scan already records socket inodes. Rescan sooner when a list has an inode without an owner, but only processes in that socket's cgroup (`INET_DIAG_CGROUP_ID`, the inode of the cgroup's directory) whose descriptor count has changed, once per tick. If that doesn't find it, look once more in all of that cgroup's processes, as one that closes a descriptor and opens another keeps its count. Then don't look for the same inode again until the next full rescan. A connection's bytes wait up to 10 s for its owner, and are Untraced after that. If several processes hold a socket, it belongs to the oldest. An owner keeps its connection for as long as it holds it, and after closing it, because the kernel then gives inode 0 while the rest is still being sent. A connection no readable process holds falls to the unit rule.

**Local.** A connection is local if its remote address is one of this machine's, or is reached through loopback or a bridge with no physical interface in it. Use `/proc/net/fib_trie`, `if_inet6`, `route` and `ipv6_route`, reread every 10 s. Mind IPv4 addresses mapped into IPv6. A connection through a VPN tunnel is not local.

**Containers.** `/proc/PID/net/dev` is readable for every process and shows that process's network namespace. The file's inode number identifies the namespace, though `/proc/PID/ns/net` refuses. For each namespace but vismon's own, charge the sum of its interfaces except `lo` to its first process, as in the unit rule. Ignore namespaces with only `lo`, which are browsers' sandboxes. The container's Down is what it received. Look at the inode when a process is new, once more at the next rescan because a container's first process starts outside its namespace, and at each full rescan. Looking takes 3 to 4 µs per process, so not on every tick. On the reference machine 178 of the 182 MB downloaded in one minute were a container's.

### Not measured

- **I/O pressure** (`/proc/pressure/io`). It read 100% while the drive was busy 9% of the time, most likely because idle `io_uring` waits, common in Node programs, count as waiting for I/O.
- **Drive busy %.** Drives that serve many requests at once can be 100% busy with room to spare. Latency and queue length say more.
- **UDP per app.** Linux keeps no byte count for UDP sockets. An eBPF helper could, but needs root. Until then this traffic is Untraced.
- **Time processes wait for drives.** Needs `kernel.task_delayacct`, which is off by default.
- **Drive health.** Needs root.

Known limits, untested: rootless containers whose network runs through a helper such as `pasta` may count twice, once as the helper's connections.

### Sampling tiers

Cost of one sweep over 649 processes, using an unoptimized Python probe that predates the collector:

| Source | CPU time | Policy |
|---|---|---|
| `/proc/PID/stat` | 9 ms | every tick, including RSS to detect change |
| `fdinfo` of known DRM descriptors | 15 ms for 110 descriptors | when the machine's GPU total has moved by 64 MiB, and every 10 s; one descriptor per client |
| Descriptor scan for DRM clients | 24 ms | new processes; every 10 s where the descriptor count changed; everywhere every 5 minutes |
| Socket list, for app detection | 0.6 ms | every 10 s |
| cgroup `memory.stat` | 3 ms for 128 cgroups | when the machine's zswap pool has moved by 64 MiB, and every 10 s |
| `smaps_rollup` | **205 ms** for 171 readable processes | budgeted |

Disk and network, from a similar probe:

| Source | CPU time | On its page | Otherwise |
|---|---|---|---|
| `diskstats`, `net/dev`, `vmstat` | under 0.3 ms | every tick | every tick |
| `/proc/PID/io` | 1 ms for 91 processes | every tick | every 10 s |
| TCP sockets | 3.2 ms for 161 | every tick | every 10 s |
| cgroup `io.stat` | 6 ms for 117 | every tick for units charged by the unit rule, the rest every 10 s | every 10 s |
| Containers' `net/dev` | 0.01 ms a file | every tick | every 10 s |

All pages keep recording, so their graphs have a past when opened. The counters are cumulative, so slower sampling loses detail but no bytes, apart from short connections. Opening a page samples at once if its data is older than the interval. `majflt` comes with `stat`, on every tick.

Charged units' `io.stat` is read as often as `/proc/PID/io`, or services' rows would lag behind the rest of the table. Those are 38 files here and cost 0.15 ms.

Processes that come and go, and their parents, are followed on every tick, because by the next reading nothing would say whose child an exited process was.

`smaps_rollup` makes the kernel walk the page tables, so a faster language will not help much. One large process took 15 ms, and the walk can briefly contend with that process's own memory operations. Rules:

- Spend 5 ms per tick on average. A read always finishes once started, and later ticks repay any overspend. After launch, spend 60 ms on the first tick and 40 ms on the next ones, until every process has been read once.
- Priority: the selected process, then processes never read (visible ones first), then visible rows whose RSS changed by more than 2%, then the longest-unsampled. Never-read ones come before changed ones because a busy app's changes can use up every tick, and an estimate without any PSS is the furthest off.
- Between reads, estimate RAM as last PSS plus the RSS change since. A fall comes out of Released first, as the kernel reclaims that before other memory. The next read replaces the estimate.
- Refresh the selected process every 10 s, a process whose RSS has moved or that has released memory every 45 s, and one whose RSS is identical every 5 minutes. The queue can add to that.

Sample every 2 s while the window is focused, 5 s while it is visible but unfocused, and 10 s while it is hidden. Returning to a shorter interval samples at once if one is overdue. Graphs show the lower resolution rather than interpolating.

Wayland does not report that a window is hidden. The compositor stops taking its frames, so a frame `ui` could not hand over means hidden. A hidden window therefore samples at the unfocused rate once or twice before slowing down.

### Identity

Key processes by `(pid, starttime)`. PIDs are reused.

### Permissions

Run as the normal user. Other users' processes deny `smaps_rollup` and `fdinfo`; for those, and for a user's own processes that refuse, use `RssAnon + RssShmem` and `VmSwap` from `/proc/PID/status`, leave GPU blank, and mark values with `~` if they can be off by more than 2%.

Reading everything needs `CAP_SYS_PTRACE`. If this is added later, put it in a separate collector with no UI and no input beyond a fixed request, installed through NixOS `security.wrappers`. Never grant it to the GUI.

Being started inside a user namespace, such as an AppImage sandbox, also blocks these reads. Detect a high failure rate for the user's own processes and show a banner explaining it.

### History

In-memory ring buffers of 44-byte samples (CPU, RAM, GPU, zswap, swap, read, write, and down and up for external and local traffic, `u32` each). Rates are in units of 16 bytes per second, which reaches 68 GB/s:

- 10 minutes at the tick rate: 300 samples at 2 s
- 6 hours of 1-minute averages, weighted by time, with the peaks of CPU, In RAM, read, write, and down and up for external, local and all traffic. The last can't be worked out from the other two, whose peaks may be at different times

A reading of a process's disk or network use covers every tick since the last one, so its rate is written to all of those. A minute ends on a tick with a reading, and can take up to 10 s longer for it.

The machine's CPU, and the rates of each drive and interface, are kept at the tick rate too. Their graphs cover 5 minutes, which fits at every refresh setting.

That is about 43 KB per series, or 13 MB for 300 series. A process also records a Total series from when it first has a child. Reconstructing it later would lose children that have exited. A process's history goes when it exits, unless the detail pane is open on it, since nothing else can show it.

## Technology

**Blood, with its `ui` library.** This replaces the original choice of Rust with Slint's software renderer.

- **It is retained-mode and sleeps when idle.** Suits a table where a few numbers change every 2 s.
- **It only renders on the GPU.** On Linux `ui` draws through wgpu (Vulkan) and has no software path, so the tool adds GPU memory to what it measures. See the budget below.
- **Both are pre-alpha.** Blood is 0.0.25, pinned in `package.blood` and again in `nix/blood.nix`, with its hash. The flake builds wgpu-native with its low-memory allocator setting.

### Structure

The sources are in `src/`: `collect/` measures, `model/` shapes the results, and `ui/` shows them. Settings and signals sit beside `main.blood`. Tests are next to what they test. The Nix code is in `nix/`.

The main namespaces:

- **`collector`**: no UI dependency. Reads through Blood's `std.sys.Fs` service, so tests run on an in-memory `/proc`. `procfs` holds the pure parsers. Public surface: `Collector.tick(focus, budget) -> Snapshot`, where `Focus` names the selected and visible processes.
- **`disk`**: drives, `/proc/PID/io` and cgroup `io.stat`, with the debts of exited children. Called by `collector`.
- **`units`**: the unit rule, shared by `disk` and `network`. Pure, apart from finding the cgroups that keep an account.
- **`network`**: turns lists of connections and namespaces into traffic per process. Called by `collector`. `network.blood` measures the interfaces and `network_use.blood` finds whose traffic it is.
- **`sockets`**: asks the kernel for TCP connections, and hears which ones closed. A service, so tests supply their own. `netlink` is what it shares with `display`.
- **`address`**: IP addresses, and which of them are on this machine. Pure, apart from reading the routes.
- **`display`**: asks the kernel which sockets belong to the display server's clients. A service, so tests supply their own list.
- **`tree`**: groups a `Snapshot` into a `Forest` with totals, and turns that into rows by rollup, filter and sort. Pure.
- **`history`**: records each snapshot's forest, and returns the steps of a graph. Pure.
- **`sampler`**: runs the collector on one background thread. It takes a `Plan` (interval, visible rows) and returns finished snapshots.
- **`recent`**: turns readings of a counter into its change over the last few seconds. Pure.
- **`window`**: the `ui` views, and the choice of interval. `pages.blood` holds what differs between the pages, `pane.blood` the detail pane, and `connections.blood` its list of connections.
- **`icons`**: finds and draws programs' icons, on a second background thread. Uses Blood's `svg` and `image` packages.
- **`settings`**: the settings file, and the desktop's theme and icon theme.
- **`signal`**: sends Quit and Kill.

Package with a Nix flake: dev shell, tests, and two builds with a desktop entry. `default` is for Nix. `portable` is a download for other distributions, with most libraries linked in. glibc, libwayland-client and libxcb stay dynamic because graphics drivers load into the same process and use the system's copies, which also rules out musl. It is linked against glibc 2.38, the oldest it runs on.

## Resource budget

Release-blocking, measured on the reference laptop (8 cores, 2880×1800 at 1.5 scale, about 650 processes):

| Metric | Limit |
|---|---|
| PSS after 1 hour | 100 MB |
| GPU memory of its own at 1100×700 logical, window buffers included | 150 MB |
| CPU, visible, 2 s refresh | 3% of one core |
| CPU, hidden | 1% of one core |
| CPU added by disk and network, visible, on their pages | 0.75% of one core |
| Start to first full table | 500 ms |

The milestone 0 spike on fake data, in a headless sway at 1.5 scale, measured:

| Metric | Spike | Limit |
|---|---|---|
| PSS after a few seconds | 59–60 MB | 100 MB |
| GPU, 400×267 logical | 57 MiB | none set |
| GPU, 1100×700 logical | 77–97 MiB between runs | 150 MB |
| GPU, 1920×1200 logical | 173 MiB | none set |
| CPU, visible, 2 s refresh | 0.2–0.25% of one core | 3% |
| CPU, hidden | 0.1% of one core | 1% |

Window buffers are part of the GPU figures.

The app at milestone 2, on about 250 real user processes in the same headless setup at 1100×700:

| Metric | Measured | Limit |
|---|---|---|
| PSS after 7 minutes | 41 MB | 100 MB |
| GPU | 94 MiB | 150 MB |
| CPU, focused, 2 s | 0.97% of a core: collector 0.83%, UI 0.10% | 3% |
| CPU, focused, while the kernel is reclaiming 9,000 pages/s | 1.8–2.0%: collector 0.75%, UI 1.0–1.3% | 3% |
| CPU, unfocused, 5 s | 0.50% | none set |
| CPU, hidden, 10 s | 0.30–0.35% | 1% |
| Start to first full table | 160 ms (CPU column at 540 ms) | 500 ms |

Nearly all of it is kernel time. When free memory runs short, the kernel takes back 20 MB of the window's GPU buffers between frames, and restoring them makes a 2 ms refresh cost 10–75 ms. The app cannot prevent the reclaim, only draw less often or hold fewer buffers.

At milestone 3, on about 270 processes and with little reclaim, over 2 minutes each: 0.86% with the pane open, 1.07% with it closed, 0.33% hidden. The pane costs less than the variation between runs. PSS was 43 MB.

At milestone 4, with everything combined and on about 265 processes, over 2 minutes each: 1.00% with the pane open, 1.56% with it closed while the kernel was reclaiming 12,700 pages/s, 0.33% hidden. PSS was 54 MB after 7 minutes, and GPU 94 MiB.

With icons and the machine's CPU graph, on about 340 processes: 1.17% focused over 2 minutes, 0.38% hidden over 3 minutes. PSS was 47 MB after 7 minutes, and GPU 74–94 MiB.

Every readable process has a true PSS within 20 s of launch, on about 260 processes with the machine busy. Getting there takes about 0.2 s more CPU time than 5 ms per tick did, which left some without one after 4 minutes.

At milestone 8, on about 360 processes, the version from before pages and one instance per page ran side by side for 5 minutes, while the kernel was reclaiming about 9,000 pages/s:

| Shown | CPU, focused, 2 s | Added | CPU, hidden | PSS | GPU |
|---|---|---|---|---|---|
| Before pages | 1.09% | | 0.29% | 31 MB | 94 MiB |
| Before pages, pane open | 1.05% | | 0.33% | 40 MB | 94 MiB |
| Memory | 1.16% | 0.07% | 0.41% | 35 MB | 94 MiB |
| Disk | 1.38% | 0.29% | 0.42% | 44 MB | 94 MiB |
| Network | 1.46% | 0.37% | 0.47% | 36 MB | 94 MiB |
| Network, all traffic, pane open | 1.60% | 0.55% | 0.49% | 56 MB | 94 MiB |

The collector causes nearly all of what is added. In a shorter comparison without reclaim, the UI took 0.17% with and without the list of connections.

In a one-hour run on the Network page with the pane open, PSS was 38–43 MB at every 10-minute reading and 40 MB at the end, GPU 94 MiB, and CPU 1.3–1.7%. Hidden afterwards, it used 0.32%. PSS leaves out what was swapped, which wasn't recorded. The 6-hour buffers were a sixth full; the rest can add about 25 KB per series. Start time has not been measured since milestone 2.

## Milestones

0. **Renderer spike.** A 300-row `ui` table with bars and one live graph on fake data. Done, inside the budget.
1. **Collector.** All sources, tiers and GPU attribution, with a `--dump` command that prints one snapshot as JSON. Done.
2. **Table.** System bar, columns, sorting, filter, Parent grouping and rollup. Done.
2a. **App grouping.** App detection, and App mode as the table's grouping. Done.
3. **Detail pane.** History, graphs, Self/Total, Quit and Kill. Done.
4. **Finish.** Group control with Parent and None modes, settings, themes, keyboard, flake. Done.

5. **Pages.** Tabs, a page's own columns and sort, settings, and the machine-wide figures and graphs of drives and interfaces. Snapshot and `--dump` gain them. Done.
6. **Disk.** Per-process and per-unit disk use, the Disk table, bars and pane. Done.
7. **Network.** Connections, owners, containers, the Network table, bars and pane. Done.
8. **Connections.** The list in the pane, and the choice of traffic shown. Done.

## Acceptance checks

- System bar segments sum to `MemTotal` exactly, with Other under 1 GB on the reference machine.
- Attributed GPU memory is within 5% of `GPUActive` with a browser, terminal and slicer open.
- For any parent with rollup on, Total equals Self plus the sum of its children's Totals.
- A process that allocates 1 GB appears within two ticks, and moves from RAM to Swap when it is swapped out.
- Compressed swap traced to processes is over 90% of `Zswap`.
- A process that opens 500 MB of GPU buffers shows them under GPU, not RAM.
- A reused PID starts a new history.
- An app started from a terminal has its own row, and a build started from the same terminal does not.
- A browser's helper processes stay in the browser's row.
- A daemonized child becomes a top-level row, and its unit is still shown.
- Quit ends one process, Kill ends its whole row, and neither touches an app with its own row.
- A one-hour run stays inside the resource budget.
- A drive's rates match `/proc/diskstats`, and the read and write bars each add up to the root cgroup's `io.stat`.
- A process that writes 500 MB and syncs shows 500 MB written, within 1%. When a shell started it and reaps it, the shell's row with rollup on shows 500 MB once: no second burst in its rate, and 500 MB in its total.
- Stopping a service's writes leaves no rate on its first process after 10 s.
- `curl` downloading 100 MB over TCP to a slow sink shows 100 MB down within 5%, on its own row, and the same transfer from this machine's own address shows with Local chosen and not with External. With All, Down is the sum of the two.
- A download inside a Docker container appears on the container's row and in the Containers segment, and not in Untraced.
- Apps, Containers and Untraced add up to what the physical interfaces carried.
- A connection held by a parent and its child is counted once.
- vismon opens no network connection of its own.
- Switching pages keeps the selection, filter and expanded rows, and shows data at once.

The last nine, from the drive's rates on, passed on the reference machine during milestones 6 to 8. The sum shown with All was checked by unit test, from the external and local figures of one real process.
