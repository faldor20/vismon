# The system libraries vismon links against, for each kind of build: `libs`, the linker `flags` that
# name them, and the `clang` to link with.
{ pkgs, baseline }:
let
  # wgpu-native always asks for wgpu's "performance" allocator, which grabs GPU memory
  # in 128 MB+ blocks. This app is judged on its own footprint, so ask for small ones.
  leanWgpu = pkgs.wgpu-native.overrideAttrs (old: {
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
  dynamicLibs = with pkgs; [
    leanWgpu
    wayland
    libxkbcommon
    libxcb
    freetype
    harfbuzz
    fontconfig
    dbus
  ];

  # The same libraries for a binary that runs outside Nix, as archives to link in where possible.
  #
  # glibc, libwayland-client and libxcb stay dynamic. Graphics drivers are shared libraries
  # that need the system's glibc, so a fully static binary couldn't load one. They are also
  # handed this app's display connection, so both must use the same copy of its library.
  portableLibs =
    let
      static = pkg: args: (pkg.override (args // { stdenv = pkgs.stdenvAdapters.makeStaticLibraries pkgs.stdenv; }));
      zlib = pkgs.zlib.static;
      png = (static pkgs.libpng { }).overrideAttrs { doCheck = false; };
      expat = (static pkgs.expat { }).overrideAttrs { doCheck = false; };
      freetype = (static pkgs.freetype { libpng = png; }).overrideAttrs (old: {
        configureFlags = old.configureFlags ++ [ "--without-brotli" "--without-bzip2" "--without-harfbuzz" ];
        propagatedBuildInputs = [ pkgs.zlib png ];
      });
    in
    [
      zlib
      png
      expat
      freetype
      (leanWgpu.overrideAttrs (old: {
        postInstall = builtins.replaceStrings [ "rm $out/lib/libwgpu_native.a" ] [ "rm $out/lib/libwgpu_native.so" ] old.postInstall;
        postFixup = "";
      }))
      ((static pkgs.harfbuzz { inherit freetype; withGraphite2 = false; withIntrospection = false; }).overrideAttrs (old: {
        mesonFlags = old.mesonFlags ++ [ "-Dglib=disabled" "-Dgobject=disabled" "-Ddocs=disabled" "-Dtests=disabled" "-Dutilities=disabled" ];
        outputs = [ "out" "dev" ];
        doCheck = false;
      }))
      ((static pkgs.fontconfig { inherit freetype expat; }).overrideAttrs (old: {
        configureFlags = builtins.filter (f: !(pkgs.lib.hasPrefix "--with-default-fonts" f)) old.configureFlags
          ++ [ "--with-default-fonts=/usr/share/fonts" ];
        doCheck = false;
      }))
      ((static pkgs.libxkbcommon { withWaylandTools = false; }).overrideAttrs (old: {
        mesonFlags = [
          "-Ddefault_library=static"
          "-Dxkb-config-root=/usr/share/X11/xkb"
          "-Dx-locale-root=/usr/share/X11/locale"
          "-Denable-x11=false"
          "-Denable-wayland=false"
          "-Denable-xkbregistry=false"
          "-Denable-tools=false"
          "-Denable-docs=false"
        ];
        outputs = [ "out" "dev" ];
        doCheck = false;
      }))
      ((static pkgs.dbus { enableSystemd = false; x11Support = false; }).overrideAttrs { doCheck = false; })
      baseline.wayland
      baseline.xorg.libxcb
    ];

  clang = pkgs.llvmPackages.clang; # `ui` needs 19+ for C23 #embed

  # Linking against an old glibc is what lets the binary run on one. Code that needs anything
  # newer fails to link.
  oldGlibcClang =
    let libc = baseline.glibc; in
    clang.override { inherit libc; bintools = clang.bintools.override { inherit libc; }; };
in
{
  dynamic = {
    libs = dynamicLibs;
    flags = ""; # Blood names the ones `ui` uses.
    inherit clang;
  };
  portable = {
    libs = portableLibs;
    flags = "--as-needed -Bstatic -lwgpu_native -lxkbcommon -ldbus-1 -lharfbuzz -lfontconfig -lfreetype -lpng16 -lz -lexpat -lgcc_eh -Bdynamic -lwayland-client -lxcb -lxcb-randr";
    clang = oldGlibcClang;
  };
}
