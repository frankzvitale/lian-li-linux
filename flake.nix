{
  description = "Development environment for Lian Li Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      rust-overlay,
      ...
    }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      rustChannel = (builtins.fromTOML (builtins.readFile ./rust-toolchain.toml)).toolchain.channel;
    in
    {
      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ rust-overlay.overlays.default ];
          };

          matchingRustVersions = builtins.filter (version: pkgs.lib.hasPrefix "${rustChannel}." version) (
            builtins.attrNames pkgs.rust-bin.stable
          );
          rustVersion =
            if builtins.hasAttr rustChannel pkgs.rust-bin.stable then
              rustChannel
            else if matchingRustVersions == [ ] then
              throw "rust-overlay does not provide Rust ${rustChannel}"
            else
              pkgs.lib.last (builtins.sort pkgs.lib.versionOlder matchingRustVersions);

          rustToolchain = pkgs.rust-bin.stable.${rustVersion}.default.override {
            extensions = [
              "clippy"
              "rust-analyzer"
              "rust-src"
              "rustfmt"
            ];
          };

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
