<img src="assets/icon/256.png" width="128" alt="">

# Viscera monitor AKA "Vismon"

A tool to get a proper look at the guts of your linux system, written in the Blood programming language.

Vismon accounts for all memory: RAM, GPU buffers and swap, and compressed zswap, per process and grouped by app.

We aim to provide a much clearer view of the memory your applications are using, including: Normal ram, Disk swap, compressed ram swap from zswap and unified memory that has been taken by the gpu (Modern integrated graphics share system memory with the gpu memory and most system monitors don't make this usage clear at all)

Separate pages show what each app reads and writes on your drives, and what it downloads and uploads, down to its single connections.

[SPEC.md](SPEC.md) explains what is measured and how. If another monitor shows a different number for the same app, see [why they differ](docs/differences-from-other-apps.md).

![The vismon window: a bar of what fills RAM, a table of apps, and graphs for the selected one](docs/screenshot.png)

*Shown with example data.*

A lot of care has been taken to ensure that the ram and cpu usage of the application is extremely low, having the system monitor use a lot of system resources is both extremely stupid, and somehow also the norm.

It needs x86-64, a Wayland or X11 session, and a Vulkan driver.

## Install

**With Nix**, at a release:

```sh
nix run github:faldor20/vismon/v0.2.0
```

Nix asks whether to trust the binary cache. Accept to download the build instead of compiling it. Only users in `trusted-users` can accept; others can add the cache to their system's settings:

```nix
nix.settings = {
  substituters = [ "https://faldor20.cachix.org" ];
  trusted-public-keys = [ "faldor20.cachix.org-1:QoPMPoOLOz3R6XI06HpVmgGnKulciorVLrBHMFt9OXM=" ];
};
```

As a flake input:

```nix
inputs.vismon.url = "github:faldor20/vismon/v0.2.0";
# then use inputs.vismon.packages.x86_64-linux.default
```

Don't make its `nixpkgs` follow yours: that changes the build, so the cache no longer has it.

**Without Nix**, download `vismon-x86_64-linux.tar.gz` from [Releases](https://github.com/faldor20/vismon/releases). It needs glibc 2.38 (Ubuntu 24.04, Debian 13, Fedora 39) or later, and `libwayland-client`, `libxcb` and `libxcb-randr`, which desktops have. Everything else is linked in. NixOS can't run this one.

## Develop

```sh
nix develop        # needs Blood in ~/.blood; package.blood pins the version
blood test
nix build          # needs only Nix
nix build .#portable
```

| Folder | Holds |
|---|---|
| `src/collect` | Reading `/proc`, the display's clients, and the background sampler |
| `src/model` | Grouping, history and number formats, with no I/O |
| `src/ui` | The window, detail pane and icons |
| `assets/icon` | The app's icon, one file per size |
| `nix` | The Blood toolchain, system libraries and package |

To release, set the version in `package.blood`, commit, and push a tag such as `v0.1.0`. CI builds it, fills the cache and publishes the binary.
