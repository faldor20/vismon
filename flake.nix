{
  description = "vismon: a process monitor that accounts for all memory";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  # The oldest system libraries the portable binary supports.
  inputs.baseline.url = "github:NixOS/nixpkgs/nixos-23.11";

  # Filled by CI. See .github/workflows/build.yml.
  nixConfig = {
    extra-substituters = [ "https://faldor20.cachix.org" ];
    extra-trusted-public-keys = [ "faldor20.cachix.org-1:QoPMPoOLOz3R6XI06HpVmgGnKulciorVLrBHMFt9OXM=" ];
  };

  outputs = { nixpkgs, baseline, ... }:
    let
      # package.blood is the one place the version is written.
      version = builtins.head (builtins.match ".*version: \"([^\"]+)\".*" (builtins.readFile ./package.blood));

      parts = system: rec {
        pkgs = nixpkgs.legacyPackages.${system};
        systemLibs = import ./nix/system-libs.nix { inherit pkgs; baseline = baseline.legacyPackages.${system}; };
        blood = import ./nix/blood.nix { inherit pkgs; inherit (systemLibs.dynamic) libs; };
        vismon = libs: import ./nix/package.nix { inherit pkgs blood version; system = libs; };
      };
      x86 = parts "x86_64-linux";
    in
    {
      packages.x86_64-linux = {
        default = x86.vismon x86.systemLibs.dynamic;
        # For distributions without Nix. NixOS can't run it, having no loader at the usual path.
        portable = (x86.vismon x86.systemLibs.portable).overrideAttrs (old: {
          pname = "vismon-portable";
          nativeBuildInputs = old.nativeBuildInputs ++ [ x86.pkgs.nukeReferences ];
          # The store paths left are fallbacks for files that systems keep elsewhere.
          postFixup = ''
            patchelf --set-interpreter /lib64/ld-linux-x86-64.so.2 --remove-rpath $out/bin/vismon
            nuke-refs $out/bin/vismon
          '';
          allowedReferences = [ ];
        });
      };

      checks.x86_64-linux.tests = (x86.vismon x86.systemLibs.dynamic).overrideAttrs { doCheck = true; };

      devShells = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (system:
        let inherit (parts system) pkgs blood systemLibs; in {
          default = pkgs.mkShell {
            buildInputs = systemLibs.dynamic.libs;

            BLOOD_CC = "${blood.cc { inherit (systemLibs.dynamic) clang; }}/bin/clang";
            # Blood 0.0.24 runs `clang -v` to look for configuration files, and recompiles everything on every
            # build if that fails. Here it does, as NIX_LDFLAGS makes it link. This says there are none.
            CLANG_NO_DEFAULT_CONFIG = "1";

            # The shell uses the toolchain in ~/.blood, which can update itself.
            shellHook = ''
              export PATH="$HOME/.blood/bin:$PATH"
              export NIX_LDFLAGS="$NIX_LDFLAGS ${systemLibs.dynamic.flags}"
            '';
          };
        });
    };
}
