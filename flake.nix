{
  description = "memscope: a process monitor that accounts for all memory";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (s: f nixpkgs.legacyPackages.${s});

      # wgpu-native always asks for wgpu's "performance" allocator, which grabs GPU memory
      # in 128 MB+ blocks. This app is judged on its own footprint, so ask for small ones.
      leanWgpu = pkgs: pkgs.wgpu-native.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/conv.rs --replace-fail \
            "memory_hints: Default::default()" "memory_hints: wgt::MemoryHints::MemoryUsage"
        '';
        # wgpu opens the Vulkan loader by name at runtime, and NixOS has no global library
        # path to find it in. It has to be this library's rpath: the app's isn't searched.
        postFixup = (old.postFixup or "") + ''
          patchelf --add-rpath ${pkgs.lib.makeLibraryPath [ pkgs.vulkan-loader ]} \
            $out/lib/libwgpu_native.so
        '';
      });

      # What Blood's `ui` package compiles and links against on Linux.
      uiLibs = pkgs: with pkgs; [
        (leanWgpu pkgs)
        wayland
        libxkbcommon
        libxcb
        freetype
        harfbuzz
        fontconfig
        dbus
      ];

      # Blood only lets an external package's C code read headers from its own folder,
      # /usr/include, or the C compiler's own prefix. Nix scatters headers across the
      # store, so gather them into one prefix, as real files since symlinks are resolved
      # before the check.
      #
      # The `compat` flag works around https://github.com/anomalyco/blood/issues/229: `ui`
      # names its libraries with inline assembly, which Blood disables for fetched packages.
      # Undefining __ELF__ picks the header's assembly-free branch, and NIX_LDFLAGS below
      # names them instead. Drop both once that is fixed.
      bloodCC = pkgs:
        let
          clang = pkgs.llvmPackages.clang; # `ui` needs 19+ for C23 #embed
          headers = map pkgs.lib.getDev (uiLibs pkgs ++ [ pkgs.stdenv.cc.libc ]);
        in
        pkgs.runCommand "blood-cc" { } ''
          mkdir -p $out/bin $out/include $out/lib/clang
          for dev in ${toString headers}; do
            cp -rL --no-preserve=mode $dev/include/. $out/include/
          done
          cp -rL --no-preserve=mode ${pkgs.lib.getLib pkgs.dbus}/lib/dbus-1.0/include/. $out/include/dbus-1.0/
          cp -rL --no-preserve=mode ${clang}/resource-root/include $out/lib/clang/include

          cat > $out/bin/clang <<EOS
          #!${pkgs.runtimeShell}
          compat=()
          case "\$*" in *_linux.c*) compat=(-U__ELF__) ;; esac

          exec ${clang}/bin/clang "\''${compat[@]}" -nostdinc \
            -isystem $out/lib/clang/include \
            -isystem $out/include \
            -isystem $out/include/freetype2 \
            -isystem $out/include/harfbuzz \
            -isystem $out/include/dbus-1.0 \
            "\$@"
          EOS
          chmod +x $out/bin/clang
        '';

      # Blood has no Nix package, so this is the release its installer downloads.
      blood = pkgs: pkgs.stdenv.mkDerivation rec {
        pname = "blood";
        version = "0.0.19";
        src = pkgs.fetchurl {
          url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
          hash = "sha256-HtnBoi8mpd4EkBoM0qxOXchvx03BFRIx0wzAH4ihucg=";
        };
        sourceRoot = ".";
        # The compiler refuses its own standard library if the binary has been changed in any
        # way, so it can't be patched to find its loader. It gets one at the usual path instead.
        dontFixup = true;
        installPhase = ''
          mkdir -p $out/toolchain $out/bin
          cp -r "$(dirname "$(find . -name blood -type f | head -1)")"/. $out/toolchain/
          cat > $out/bin/blood <<EOS
          #!${pkgs.runtimeShell}
          roots=()
          for d in /*; do [ "\$d" = /lib64 ] || roots+=(--dev-bind "\$d" "\$d"); done
          exec ${pkgs.bubblewrap}/bin/bwrap "\''${roots[@]}" \
            --symlink ${pkgs.glibc}/lib /lib64 $out/toolchain/blood "\$@"
          EOS
          chmod +x $out/bin/blood
        '';
      };

      # Everything package.lock names. Only this step may use the network, so its result is pinned.
      bloodPackages = pkgs: pkgs.stdenvNoCC.mkDerivation {
        name = "memscope-blood-packages";
        src = pkgs.lib.fileset.toSource {
          root = ./.;
          fileset = pkgs.lib.fileset.unions [ ./package.blood ./package.lock ./main.blood ];
        };
        nativeBuildInputs = [ (blood pkgs) pkgs.git pkgs.cacert ];
        buildPhase = "HOME=$TMPDIR blood pkg fetch";
        # The user's cache holds the packages and a record of where each came from, which a build
        # insists on. The git clone in it isn't reproducible or needed.
        installPhase = "rm -rf $TMPDIR/.cache/blood/pkgs/git; cp -r $TMPDIR/.cache/blood/pkgs $out";
        dontFixup = true;
        outputHashMode = "recursive";
        outputHash = "sha256-ktvRHfSEugpydJ4ExyYzQTW6J7tAsom6QHfVx0oV8mc=";
      };

      linkFlags = "--as-needed -lwgpu_native -lwayland-client -lxkbcommon -lxcb -lxcb-randr -lharfbuzz -lfontconfig -lfreetype";
    in
    {
      packages.x86_64-linux.default =
        let pkgs = nixpkgs.legacyPackages.x86_64-linux; in
        pkgs.stdenv.mkDerivation {
          pname = "memscope";
          version = "0.1.0";
          src = pkgs.lib.fileset.toSource {
            root = ./.;
            fileset = pkgs.lib.fileset.unions [ ./package.lock (pkgs.lib.fileset.fileFilter (f: f.hasExt "blood") ./.) ];
          };
          nativeBuildInputs = [ (blood pkgs) pkgs.copyDesktopItems ];
          buildInputs = uiLibs pkgs;
          BLOOD_CC = "${bloodCC pkgs}/bin/clang";
          buildPhase = ''
            export HOME=$TMPDIR NIX_LDFLAGS="$NIX_LDFLAGS ${linkFlags}"
            mkdir -p $HOME/.cache/blood
            cp -r ${bloodPackages pkgs} $HOME/.cache/blood/pkgs
            chmod -R u+w $HOME/.cache/blood/pkgs
            blood build -o memscope
          '';
          installPhase = ''
            runHook preInstall
            install -D memscope $out/bin/memscope
            runHook postInstall
          '';
          desktopItems = [ (pkgs.makeDesktopItem {
            name = "memscope";
            desktopName = "memscope";
            comment = "See what is using memory";
            exec = "memscope";
            icon = "utilities-system-monitor";
            categories = [ "System" "Monitor" ];
          }) ];
          meta.mainProgram = "memscope";
        };

      devShells = forAll (pkgs: {
        default = pkgs.mkShell {
          buildInputs = uiLibs pkgs;

          BLOOD_CC = "${bloodCC pkgs}/bin/clang";

          # Blood has no Nix package; the toolchain lives in ~/.blood.
          shellHook = ''
            export PATH="$HOME/.blood/bin:$PATH"
            export NIX_LDFLAGS="$NIX_LDFLAGS ${linkFlags}"
          '';
        };
      });
    };
}
