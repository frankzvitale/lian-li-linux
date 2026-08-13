{
  lib,
  stdenv,
  rustPlatform,
  buildNpmPackage,
  cmake,
  coreutils,
  fetchurl,
  makeWrapper,
  nasm,
  pkg-config,
  wrapGAppsHook3,
  ffmpeg,
  fontconfig,
  gtk3,
  libayatana-appindicator,
  libjpeg_turbo,
  libusb1,
  linuxPackages,
  nodejs_22,
  npm-lockfile-fix,
  patchelf,
  pciutils,
  removeReferencesTo,
  runCommand,
  udev,
  webkitgtk_4_1,
  src,
  hdiffpatch,
  rustBuildToolchain,
  tinyuz,
}:

let
  version = (builtins.fromTOML (builtins.readFile ../Cargo.toml)).workspace.package.version;

  # Upstream removed this still-current lockfile in v0.8.6 to accommodate its
  # COPR builder. Restore it so the Vue frontend remains reproducible in Nix.
  packageLockRaw = fetchurl {
    url = "https://raw.githubusercontent.com/sgtaziz/lian-li-linux/0f1bf17da59de6c04840b55960e72fd54203c846/crates/lianli-gui/package-lock.json";
    hash = "sha256-LNO9zHOKV5z8+xw8LvYsqTVu4AUCxn8evCMacQ6RFxs=";
  };

  packageLock =
    runCommand "lian-li-linux-package-lock.json"
      {
        nativeBuildInputs = [ npm-lockfile-fix ];
        outputHashMode = "flat";
        outputHashAlgo = "sha256";
        outputHash = "sha256-6R70ifj8v+rxHVowzuRC6mb/YBiSY2lYcdZM/2D2T8U=";
      }
      ''
        cp ${packageLockRaw} package-lock.json
        chmod u+w package-lock.json
        npm-lockfile-fix package-lock.json
        cp package-lock.json $out
      '';

  frontend = buildNpmPackage {
    pname = "lian-li-linux-frontend";
    inherit version src;

    sourceRoot = "source/crates/lianli-gui";
    postPatch = ''
      cp ${packageLock} package-lock.json
    '';

    nodejs = nodejs_22;
    npmDepsHash = "sha256-gDfltvOwP5h9mflPnulcH5u8RDGpmQS4rVmEtyPQPUg=";

    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r dist $out/
      runHook postInstall
    '';
  };
in
rustPlatform.buildRustPackage {
  pname = "lian-li-linux";
  inherit version src;

  postPatch = ''
    rm -rf vendor/HDiffPatch vendor/tinyuz
    cp -r ${hdiffpatch} vendor/HDiffPatch
    cp -r ${tinyuz} vendor/tinyuz
    chmod -R u+w vendor/HDiffPatch vendor/tinyuz
  '';

  cargoHash = "sha256-oUV9TXvjwhlL9YA3X23HVcUeZFK/p1W9lrlOvL/sjD8=";

  nativeBuildInputs = [
    cmake
    makeWrapper
    nasm
    patchelf
    pkg-config
    removeReferencesTo
    rustPlatform.bindgenHook
    wrapGAppsHook3
  ];

  nativeCheckInputs = [ (lib.getBin ffmpeg) ];

  buildInputs = [
    ffmpeg
    fontconfig
    gtk3
    libayatana-appindicator
    libjpeg_turbo
    libusb1
    linuxPackages.evdi
    udev
    webkitgtk_4_1
  ];

  preBuild = ''
    rm -rf crates/lianli-gui/dist
    cp -r ${frontend}/dist crates/lianli-gui/
  '';

  cargoBuildFlags = [
    "--package"
    "lianli-daemon"
    "--package"
    "lianli-gui"
  ];

  cargoTestFlags = [
    "--package"
    "lianli-shared"
    "--package"
    "lianli-transport"
    "--package"
    "lianli-devices"
    "--package"
    "lianli-evdi"
    "--package"
    "lianli-media"
    "--package"
    "lianli-daemon"
  ];

  # cargoInstallHook also installs the GUI crate's unused cdylib/staticlib.
  # Those artifacts retain references to the build toolchain and would pull
  # Rust into every runtime closure. Install only the two executable products.
  installPhase = ''
    runHook preInstall

    install -Dm755 \
      target/${stdenv.hostPlatform.rust.rustcTarget}/release/lianli-daemon \
      $out/bin/lianli-daemon
    install -Dm755 \
      target/${stdenv.hostPlatform.rust.rustcTarget}/release/lianli-gui \
      $out/bin/lianli-gui

    # nixpkgs' evdi output omits the SONAME symlink declared by libevdi.so.
    # Supply it here until that package installs libevdi.so.1 itself.
    mkdir -p $out/lib
    ln -s ${linuxPackages.evdi}/lib/libevdi.so $out/lib/libevdi.so.1
    patchelf --add-rpath $out/lib $out/bin/lianli-daemon

    install -Dm644 packaging/udev/60-lianli.rules \
      $out/lib/udev/rules.d/60-lianli.rules
    substituteInPlace $out/lib/udev/rules.d/60-lianli.rules \
      --replace-fail /bin/chmod ${coreutils}/bin/chmod
    install -Dm644 packaging/desktop/com.sgtaziz.lianlilinux.desktop \
      $out/share/applications/com.sgtaziz.lianlilinux.desktop
    install -Dm644 crates/lianli-gui/src-tauri/icons/32x32.png \
      $out/share/icons/hicolor/32x32/apps/com.sgtaziz.lianlilinux.png
    install -Dm644 crates/lianli-gui/src-tauri/icons/128x128.png \
      $out/share/icons/hicolor/128x128/apps/com.sgtaziz.lianlilinux.png
    install -Dm644 crates/lianli-gui/src-tauri/icons/128x128@2x.png \
      $out/share/icons/hicolor/256x256/apps/com.sgtaziz.lianlilinux.png

    runHook postInstall
  '';

  postFixup = ''
    wrapProgram $out/bin/lianli-daemon \
      --prefix PATH : ${
        lib.makeBinPath [
          ffmpeg
          fontconfig
          pciutils
        ]
      }

    # Rust embeds standard-library source paths for panic diagnostics. They are
    # never read at runtime, but their store hash would retain the full compiler
    # and documentation toolchain in every system closure.
    find $out/bin -type f -exec remove-references-to -t ${rustBuildToolchain} {} +
  '';

  disallowedReferences = [ rustBuildToolchain ];

  meta = {
    description = "Linux control suite for Lian Li fans, RGB, and LCD devices";
    homepage = "https://github.com/sgtaziz/lian-li-linux";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "lianli-gui";
  };
}
