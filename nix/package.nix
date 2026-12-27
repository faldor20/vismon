# vismon itself. `system` is one of the sets in system-libs.nix.
{ pkgs, blood, system, version }:
pkgs.stdenv.mkDerivation {
  pname = "vismon";
  inherit version;
  src = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [ ../package.lock (pkgs.lib.fileset.fileFilter (f: f.hasExt "blood") ../.) ];
  };
  nativeBuildInputs = [ blood.toolchain pkgs.copyDesktopItems ];
  buildInputs = system.libs;
  BLOOD_CC = "${blood.cc { inherit (system) clang; }}/bin/clang";
  buildPhase = ''
    export HOME=$TMPDIR NIX_LDFLAGS="$NIX_LDFLAGS ${system.flags}"
    mkdir -p $HOME/.cache/blood/v1
    cp -r ${blood.packages} $HOME/.cache/blood/v1/pkgs
    chmod -R u+w $HOME/.cache/blood/v1/pkgs
    blood build -o vismon
  '';
  checkPhase = "blood check && blood test";
  installPhase = ''
    runHook preInstall
    install -D vismon $out/bin/vismon
    for icon in ${../assets/icon}/*.png; do
      size=$(basename $icon .png)
      install -Dm644 $icon $out/share/icons/hicolor/''${size}x$size/apps/vismon.png
    done
    runHook postInstall
  '';
  desktopItems = [ (pkgs.makeDesktopItem {
    name = "vismon";
    desktopName = "vismon";
    comment = "See what is using memory";
    exec = "vismon";
    icon = "vismon";
    categories = [ "System" "Monitor" ];
  }) ];
  meta.mainProgram = "vismon";
}
