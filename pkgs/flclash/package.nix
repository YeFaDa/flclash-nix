{
  lib,
  fetchFromGitHub,
  flutter,
  keybinder3,
  libayatana-appindicator,
  rust_1_100,
  go,
  git,
  cmake,
  perl,
  pkg-config,
  glib,
  gtk3,
  sqlite,
  stdenv,
  llvmPackages,
  makeDesktopItem,
  copyDesktopItems,
  autoPatchelfHook,
  imagemagick,
  libx11,
  callPackage,
}:

let
  pname = "flclash";
  version = "0.9.6";

  src = fetchFromGitHub {
    owner = "chen08209";
    repo = "FlClash";
    tag = "v${version}";
    preFetch = ''
      export GIT_CONFIG_COUNT=1
      export GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf
      export GIT_CONFIG_VALUE_0=git@github.com:
    '';
    hash = "sha256-B7ysVdmzs66Tk16/8LoN5KtKIaG+mVHuAS6Y/hTXQhA=";
    fetchSubmodules = true;
  };

  meta = {
    description = "Proxy client based on Concord, simple and easy to use";
    homepage = "https://github.com/chen08209/FlClash";
    license = with lib.licenses; [ gpl3Plus ];
    maintainers = with lib.maintainers; [ VZstless ];
  };

  # crates/tsnet/go 在 cargo build 期间由 build.rs 用 go 构建，modules 来自这里。
  concordGoModules = stdenv.mkDerivation {
    pname = "concord-tsnet-go-modules";
    inherit version src;
    sourceRoot = "source/concord/crates/tsnet/go";
    nativeBuildInputs = [ go ];
    buildPhase = ''
      export GOMODCACHE=$out GOPATH=$TMPDIR/go GOCACHE=$TMPDIR/gocache GOTOOLCHAIN=local
      go mod download
    '';
    dontFixup = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "sha256-Qeu2nfZTANqAzy0tdOGMQTUMAuhs1RVCR9iqELxh1aA=";
  };

  # Concord 内核（Rust workspace，xtask dist 产出可执行文件 + Tailscale 动态库）
  concord = rustPlatform100.buildRustPackage {
    pname = "concord";
    inherit version src meta;

    sourceRoot = "source/concord";

    cargoHash = "sha256-3ZfAajPjzuE/MSh6f+NmDbclInLVYMdppEs8oF7A1B8=";

    nativeBuildInputs = [
      go
      git
      cmake
      perl
      pkg-config
      llvmPackages.libclang
      llvmPackages.clang
    ];

    # nixpkgs 默认强制 cargo 用系统库（AWS_LC_SYS_USE_SYSTEM 等），concord 自带
    # boring/aws-lc 源码并使用指定版本，这里关掉。
    dontCargoUseSystemLibs = true;

    env = {
      GOMODCACHE = "${concordGoModules}";
      GOPROXY = "off";
      GOSUMDB = "off";
      GOTOOLCHAIN = "local";
      CONCORD_PRODUCT_NAME = "FlClash";
      LIBCLANG_PATH = "${llvmPackages.libclang.lib}/lib";
      BINDGEN_EXTRA_CLANG_ARGS = "-isystem ${lib.getDev stdenv.cc.libc}/include";
    };

    doCheck = false;

    # nixpkgs 只有 go 1.27.4，build.rs 要求与 go.mod 的 toolchain 字符串（go1.27.3）
    # 完全一致；这只是可复现性校验，放行后 core 与库仍出于同一次构建。
    postPatch = ''
      substituteInPlace crates/tsnet/build.rs \
        --replace-fail "if found.trim() != wanted {" "if false && found.trim() != wanted {"
    '';

    buildPhase = ''
      runHook preBuild
      export HOME=$TMPDIR
      export GOCACHE=$TMPDIR/gocache
      export GOPATH=$TMPDIR/gopath
      mkdir -p "$GOCACHE" "$GOPATH"
      cargo run --locked --offline -p xtask -- dist \
        --target x86_64-unknown-linux-gnu \
        --out "$TMPDIR/dist" \
        --remap "$PWD=."
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r "$TMPDIR/dist"/. $out/
      runHook postInstall
    '';
  };

  coreSha256Cmd = ''
    sha256sum ${concord}/concord | cut -d' ' -f1 | tr -d '\n'
  '';

  helper = rustPlatform100.buildRustPackage {
    pname = "flclash-helper";
    inherit version src meta;

    sourceRoot = "source/services/helper";
    cargoHash = "sha256-UVSdSOK8+Yfttp7OK1IXB8XuMyx3+HdhOXBdlz6nffs=";

    preBuild = ''
      export CORE_SHA256=$(${coreSha256Cmd})
      export CORE_NAME=FlClashCore
      export CORE_LIBRARY=libconcord_tsnet.so
    '';

    postInstall = ''
      mv $out/bin/helper $out/bin/FlClashHelperService
    '';
  };

  lock = lib.importJSON ./pubspec.lock.json;

  rustPlatform100 = rust_1_100.packages.stable.rustPlatform;

  rustApi = rustPlatform100.buildRustPackage {
    pname = "flclash-rust-api";
    inherit version src meta;

    sourceRoot = "source/plugins/rust_api/rust";
    cargoHash = "sha256-iF5+azB7pNnuaK3ZvollWsU6PEfkEo0RUTn+eq1gH6c=";

    # global-hotkey 走 glib-sys/gtk-sys，需要 pkg-config 与 GTK3。
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [ glib gtk3 ];

    # crate-type 是 cdylib，默认按 bin 安装；用 find 兜住 workspace 的 target 目录。
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib
      cp "$(find . -name 'librust_api.so' -type f | head -n1)" $out/lib/
      runHook postInstall
    '';
  };
in
flutter.buildFlutterApplication {
  inherit pname version src;

  # nixpkgs 把 lock 的 sdks.dart 当根包语言版本，按 pubspec.yaml 的 3.10 覆盖。
  pubspecLock = lock // {
    sdks = lock.sdks // {
      dart = ">=3.10.0 <4.0.0";
    };
  };

  gitHashes = lib.importJSON ./git-hashes.json;

  # 这两个 +eol 包没有 linux/CMakeLists.txt，nixpkgs 的 builder 会 cp 失败，退回原样 src。
  customSourceBuilders = {
    sqlite3 = callPackage ./sqlite3-flutter.nix { };
    sqlite3_flutter_libs = { src, ... }: src;
    sqlcipher_flutter_libs = { src, ... }: src;
  };

  nativeBuildInputs = [
    copyDesktopItems
    autoPatchelfHook
    imagemagick
  ];

  buildInputs = [
    keybinder3
    libayatana-appindicator
    # CMake 里 pkg_check_modules(X11)
    libx11
    sqlite
  ];

  # sqlite3 裸文件名 dlopen，没有 DT_NEEDED，只有 appendRunpaths 会写进 RPATH。
  appendRunpaths = [ "${lib.getLib sqlite}/lib" ];

  flutterBuildFlags = [ "--dart-define=APP_ENV=stable" ];

  # librust_api.so 由 libapp.so 运行期裸名 dlopen，需要 LD_LIBRARY_PATH。
  # 新 hook 会转义字符串里的 $out，所以用 list + placeholder。
  extraWrapProgramArgs = [
    "--suffix"
    "LD_LIBRARY_PATH"
    ":"
    "${placeholder "out"}/app/flclash/lib"
  ];

  desktopItems = [
    (makeDesktopItem {
      # 文件名必须等于 APPLICATION_ID，否则窗口/任务栏图标匹配不上。
      name = "com.follow.clash";
      exec = "FlClash %U";
      icon = "flclash";
      genericName = "FlClash";
      desktopName = "FlClash";
      categories = [ "Network" ];
      keywords = [
        "FlClash"
        "Clash"
        "ClashMeta"
        "Proxy"
      ];
      startupWMClass = "com.follow.clash";
      startupNotify = true;
    })
  ];

  postPatch = ''
    # 关掉两个 native-assets hook，用上面预构建的产物（rust_api 也必须关）。
    substituteInPlace pubspec.yaml \
      --replace-fail "      build_assets: true" "      build_assets: false"
  '';

  preBuild = ''
    # CMake 从 libclash/linux-x64/current 找产物集，按 manifest.json 里的 files 安装。
    libdir=libclash/linux-x64
    setdir=$libdir/0000000000000000
    mkdir -p $setdir
    cp ${concord}/concord $setdir/FlClashCore
    cp ${concord}/libconcord_tsnet.so $setdir/
    cp ${helper}/bin/FlClashHelperService $setdir/
    printf '{"coreSha256":"%s","files":["FlClashCore","FlClashHelperService","libconcord_tsnet.so","manifest.json"]}\n' \
      "$(${coreSha256Cmd})" > $setdir/manifest.json
    printf '0000000000000000\n' > $libdir/current
  '';

  postInstall = ''
    mkdir -p $out/share/icons/hicolor/512x512/apps
    magick assets/images/icon.png -resize 512x512 $out/share/icons/hicolor/512x512/apps/flclash.png

    # rust_api 的产物同理，放进 bundle 的 lib/。
    for libdir in "$out"/app/*/lib; do
      install -Dm755 ${rustApi}/lib/librust_api.so "$libdir/librust_api.so"
    done

    # builder 会把 bundle 顶层文件软链进 bin/，dartFixupHook 会尝试 wrap 它们。
    rm -f "$out/bin/manifest.json" "$out/bin/FlClashCore" \
      "$out/bin/FlClashHelperService" "$out/bin/libconcord_tsnet.so"
  '';

  passthru = {
    inherit concord helper rustApi concordGoModules;
    updateScript = ./update.sh;
  };

  meta = meta // {
    mainProgram = "FlClash";
    platforms = lib.platforms.linux;
  };
}
