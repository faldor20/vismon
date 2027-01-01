# Why vismon's numbers differ from other apps

vismon's headline figure, **In RAM**, is `RAM + GPU + Zswap`. Most monitors show something narrower, and call it memory. Neither figure is a mistake: they answer different questions. In RAM is meant to answer "how much of my RAM does this app take up?".

## An example

Ardia, a Chromium-based browser with 26 processes, on a laptop whose integrated GPU shares the system's RAM. Both columns were measured on 2026-12-26 within a few seconds of each other.

| | btop | vismon |
|---|---|---|
| Ordinary RAM | 2.9 G | 1.3 G |
| GPU buffers | not shown | 4.2 G |
| Compressed swap (zswap) | not shown | ~0.6 G |
| **Shown for the app** | **2.9 G** | **6.1 G** |
| Swapped out, at full size | not shown | 1.7 G, not added in |

btop is too high on the first line and leaves out the rest.

## Where the differences come from

**Shared memory.** Most monitors use the resident set size (RSS), which charges every process in full for pages it shares with others, such as program files and libraries. Adding up an app's processes then counts the same pages many times. vismon uses the proportional set size (PSS), which divides each shared page between the processes using it, so adding up is safe. This makes vismon's **RAM** column lower.

**Released memory.** An app can tell the kernel it no longer needs some memory but may reuse it (`MADV_FREE`). Until the kernel reclaims it, it stays in both RSS and PSS, so most monitors count it as used. vismon leaves it out of the app's figure and shows the total as **Released** in the bar at the top.

**GPU buffers.** An integrated GPU has no memory of its own, so its buffers sit in ordinary RAM, but they aren't part of RSS or PSS. vismon reads them from the graphics driver and counts them. For browsers and other graphical apps this is often the largest part.

**Swap and zswap.** Memory that is swapped out leaves RSS and PSS, so an app can seem to shrink when it is pushed out. With zswap, a compressed copy stays in RAM. vismon shows both figures side by side under **Swap**: **Full size** is what was swapped out, and **Zswap** is the RAM its compressed copy still takes. They measure the same memory, so don't add them up. Only Zswap is counted in In RAM. Any swap that has gone to disk is in Full size only.

**Grouping.** vismon gives each app its own row, even if another app started it. A program opened from a terminal isn't counted in the terminal. Monitors with a process tree count it there if they add up children.

**CPU.** In vismon's table 100% is one core, so a busy app can go above it. In btop 100% is the whole machine, unless `proc_per_core` is on.

## App by app

What each shows for a process by default, from its source code:

| App | Memory figure | Swap | GPU memory |
|---|---|---|---|
| btop 1.4.8 | RSS | not shown | not shown |
| htop 3.5.3 | RSS (`RES`, `MEM%`). `PSS` can be added | `SWAP` can be added | not shown, only GPU time |
| GNOME System Monitor 51.1 | RSS less all shared memory, so program files aren't charged to anyone | not shown | not shown |
| Resources 51.0 | RSS less shared memory segments. Program files still count in full for each process. PSS can be chosen | a column that is off by default | a column that is off by default, not added to memory |

## Comparing them yourself

Compare vismon's **RAM** column, not In RAM, with the other app's figure. It will still be lower than an RSS figure for an app with many processes. The kernel's own figures are in `/proc/PID/smaps_rollup`: `Rss` is what btop shows, `Pss` less `LazyFree` is vismon's RAM, and `SwapPss` is its Swap.

## Where vismon is less exact

- Zswap per process is an estimate, marked `~`. The kernel only reports it for groups of processes.
- Processes of other users can't be read in full. They are also marked `~` if they can be off by more than 2%, and their GPU memory is blank.
- Swap on zram also takes up RAM, but vismon doesn't yet count that for each app.

[SPEC.md](../SPEC.md) has the details of how everything is measured.
