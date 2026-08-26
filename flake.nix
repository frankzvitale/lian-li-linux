{
  description = "Development environment for Lian Li Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    hdiffpatch = {
      url = "github:sisong/HDiffPatch/3b9dca715ca492873bf2c49e22e5d5b7d2a78620";
      flake = false;
    };

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tinyuz = {
      url = "github:sisong/tinyuz/1d74ffa4d453796df352df470733f45dfa099bb1";
      flake = false;
    };
  };

  outputs =
    {
      self,
      hdiffpatch,
      nixpkgs,
      rust-overlay,
      tinyuz,
      ...
    }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      rustChannel = (builtins.fromTOML (builtins.readFile ./rust-toolchain.toml)).toolchain.channel;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ rust-overlay.overlays.default ];
        };

      rustVersionFor =
        pkgs:
        let
          matchingVersions = builtins.filter (version: pkgs.lib.hasPrefix "${rustChannel}." version) (
            builtins.attrNames pkgs.rust-bin.stable
          );
        in
        if builtins.hasAttr rustChannel pkgs.rust-bin.stable then
          rustChannel
        else if matchingVersions == [ ] then
          throw "rust-overlay does not provide Rust ${rustChannel}"
        else
          pkgs.lib.last (builtins.sort pkgs.lib.versionOlder matchingVersions);

      rustToolchainFor =
        pkgs:
        pkgs.rust-bin.stable.${rustVersionFor pkgs}.default.override {
          extensions = [
            "clippy"
            "rust-analyzer"
            "rust-src"
            "rustfmt"
          ];
        };

      rustBuildToolchainFor = pkgs: pkgs.rust-bin.stable.${rustVersionFor pkgs}.minimal;

      packageFor =
        system:
        let
          pkgs = pkgsFor system;
          rustBuildToolchain = rustBuildToolchainFor pkgs;
        in
        pkgs.callPackage ./nix/package.nix {
          src = self;
          inherit hdiffpatch rustBuildToolchain tinyuz;
          rustPlatform = pkgs.makeRustPlatform {
            cargo = rustBuildToolchain;
            rustc = rustBuildToolchain;
          };
        };
    in
    {
      packages = forAllSystems (system: rec {
        default = lian-li-linux;
        lian-li-linux = packageFor system;
      });

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          rustToolchain = rustToolchainFor pkgs;

          # nixpkgs' evdi output provides the link-time name but omits the
          # SONAME requested by built binaries. Supply both names so `cargo
          # run` works from the development shell as well as `cargo build`.
          evdiDev = pkgs.runCommand "evdi-dev" { } ''
            mkdir -p $out/lib
            ln -s ${pkgs.linuxPackages.evdi}/lib/libevdi.so $out/lib/libevdi.so
            ln -s ${pkgs.linuxPackages.evdi}/lib/libevdi.so $out/lib/libevdi.so.1
          '';

          nativeBuildInputs = with pkgs; [
            cargo-audit
            cargo-edit
            cargo-nextest
            cargo-watch
            clang
            cmake
            git
            jq
            llvmPackages.libclang
            nasm
            nixfmt
            nodejs_22
            pkg-config
            rustToolchain
          ];

          buildInputs = with pkgs; [
            ffmpeg
            fontconfig
            gtk3
            libayatana-appindicator
            libdrm
            libinput
            libjpeg_turbo
            librsvg
            libsoup_3
            libusb1
            libxkbcommon
            libx11
            mesa
            udev
            wayland
            webkitgtk_4_1
            evdiDev
          ];

          runtimeTools = with pkgs; [
            pciutils
            usbutils
          ];
        in
        {
          default = pkgs.mkShell {
            inherit buildInputs nativeBuildInputs;

            packages = runtimeTools;

            LIBCLANG_PATH = "${pkgs.lib.getLib pkgs.llvmPackages.libclang}/lib";
            LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath buildInputs;
            RUST_SRC_PATH = "${rustToolchain}/lib/rustlib/src/rust/library";
          };
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
