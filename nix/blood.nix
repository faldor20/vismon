# The Blood compiler, the C compiler it needs, and the Blood packages vismon uses.
# `libs` are the libraries whose headers C code in those packages includes.
{ pkgs, libs }:
rec {
  # Blood has no Nix package, so this is the release its installer downloads.
  toolchain = pkgs.stdenv.mkDerivation rec {
    pname = "blood";
    version = "0.0.20";
    src = pkgs.fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
      hash = "sha256-hMVuuvkEPev7NG7LHhRjv+WPla1TOITysmuJDX19kcc=";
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

  # Blood only lets an external package's C code read headers from its own folder,
  # /usr/include, or the C compiler's own prefix. Nix scatters headers across the
  # store, so gather them into one prefix, as real files since symlinks are resolved
  # before the check.
  #
  # The `compat` flag works around https://github.com/anomalyco/blood/issues/229: `ui`
  # names its libraries with inline assembly, which Blood disables for fetched packages.
  # Undefining __ELF__ picks the header's assembly-free branch, and the linker flags in
  # system-libs.nix name them instead. Drop both once that is fixed.
  cc = { clang }:
    let
      headers = map pkgs.lib.getDev (libs ++ [ pkgs.stdenv.cc.libc ]);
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

  # Everything package.lock names. Only this step may use the network, so its result is pinned.
  packages = pkgs.stdenvNoCC.mkDerivation {
    name = "vismon-blood-packages";
    src = pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [ ../package.blood ../package.lock ../src/main.blood ];
    };
    nativeBuildInputs = [ toolchain pkgs.git pkgs.cacert ];
    buildPhase = "HOME=$TMPDIR blood pkg fetch";
    # The user's cache holds the packages and a record of where each came from, which a build
    # insists on. The git clone in it isn't reproducible or needed.
    installPhase = "rm -rf $TMPDIR/.cache/blood/pkgs/git; cp -r $TMPDIR/.cache/blood/pkgs $out";
    dontFixup = true;
    outputHashMode = "recursive";
    outputHash = "sha256-LVmKQ6hF3KSXu6Hn/ahMtAggWtORCDNQ43QLnlMEvbY=";
  };
}
