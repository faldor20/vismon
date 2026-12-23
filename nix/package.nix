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
    mkdir -p $HOME/.cache/blood
    cp -r ${blood.packages} $HOME/.cache/blood/pkgs
    chmod -R u+w $HOME/.cache/blood/pkgs
    blood build -o vismon
  '';
  checkPhase = "blood check && blood test";
  installPhase = ''
    runHook preInstall
    install -D vismon $out/bin/vismon
    runHook postInstall
  '';
  desktopItems = [ (pkgs.makeDesktopItem {
    name = "vismon";
    desktopName = "vismon";
    comment = "See what is using memory";
    exec = "vismon";
    icon = "utilities-system-monitor";
    categories = [ "System" "Monitor" ];
  }) ];
  meta.mainProgram = "vismon";
}
