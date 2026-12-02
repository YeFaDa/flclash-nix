{
  lib,
  fetchFromGitHub,
  flutter,
  keybinder3,
  libayatana-appindicator,
  buildGo127Module,
  rustPlatform,
  makeDesktopItem,
  copyDesktopItems,
  autoPatchelfHook,
  imagemagick,
  libx11,
  pkg-config,
  glib,
  gtk3,
  sqlite,
}:

let
  pname = "flclash";
  version = "0.9.5";

  src = fetchFromGitHub {
    owner = "chen08209";
    repo = "FlClash";
    tag = "v${version}";
    preFetch = ''
      export GIT_CONFIG_COUNT=1
      export GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf
      export GIT_CONFIG_VALUE_0=git@github.com:
    '';
    hash = "sha256-+EBrNQnR4o6LShhN/g3fUQT8Ef6FFJjnuFLwFMGexH0=";
    fetchSubmodules = true;
  };

  meta = {
    description = "Proxy client based on ClashMeta, simple and easy to use";
    homepage = "https://github.com/chen08209/FlClash";
    license = with lib.licenses; [ gpl3Plus ];
    maintainers = with lib.maintainers; [ VZstless ];
  };

  # 上游用 Dart native-assets hook 现编 core/helper/rust_api，沙箱无网，改为独立预构建。

  core = buildGo127Module {
    pname = "core";
    inherit version src meta;

    modRoot = "core";

    # go.mod 要求 go >= 1.27；传 go = go_1_27 不生效，必须用 buildGo127Module。

    vendorHash = "sha256-UqV876KJcvr4xCdo2SktvGdNaj0v9YgADPWV6Pu22aQ=";

    env.CGO_ENABLED = 0;

    buildPhase = ''
      runHook preBuild

      mkdir -p $out/bin
      # 主包在 ./cmd/core；版本号取自 build_config.yaml（上游 hook 同样用 -X 注入）。
      coreVersion=$(sed -n 's/^core_version: *//p' ../build_config.yaml | head -n1)
      go build \
        -ldflags="-w -s -X github.com/metacubex/mihomo/constant.Version=$coreVersion" \
        -tags=with_gvisor \
        -o $out/bin/FlClashCore \
        ./cmd/core

      runHook postBuild
    '';
  };

  # helper 内嵌和 manifest.json 都用这个值，现算避免 IFD。
  coreSha256Cmd = ''
    sha256sum ${core}/bin/FlClashCore | cut -d' ' -f1 | tr -d '\n'
  '';

  helper = rustPlatform.buildRustPackage {
    pname = "flclash-helper";
    inherit version src meta;

    sourceRoot = "source/services/helper";

    cargoHash = "sha256-M7m+rs96S4CkQK/mnJ+5IcHXQKMl3Yp2bovdpwc+Nn4=";

    preBuild = ''
      export CORE_SHA256=$(${coreSha256Cmd})
      export CORE_NAME=FlClashCore
    '';

    postInstall = ''
      mv $out/bin/helper $out/bin/FlClashHelperService
    '';
  };

  lock = lib.importJSON ./pubspec.lock.json;

  rustApi = rustPlatform.buildRustPackage {
    pname = "flclash-rust-api";
    inherit version src meta;

    sourceRoot = "source/plugins/rust_api/rust";

    cargoHash = "sha256-PbZtKbvjgfQSbIuPO43SBsD7BeLWa2dlB4DdDaz6G7I=";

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
    # 补上被关掉的 hook 本该产出的文件。
    mkdir -p libclash/linux
    cp ${core}/bin/FlClashCore libclash/linux/FlClashCore
    cp ${helper}/bin/FlClashHelperService libclash/linux/FlClashHelperService
    printf '{"coreSha256":"%s"}\n' "$(${coreSha256Cmd})" > libclash/linux/manifest.json
  '';

  postInstall = ''
    mkdir -p $out/share/icons/hicolor/512x512/apps
    magick assets/images/icon.png -resize 512x512 $out/share/icons/hicolor/512x512/apps/flclash.png

    # rust_api 的产物同理，放进 bundle 的 lib/。
    for libdir in "$out"/app/*/lib; do
      install -Dm755 ${rustApi}/lib/librust_api.so "$libdir/librust_api.so"
    done

    # builder 会把顶层文件软链进 bin/，dartFixupHook 试图 wrap manifest.json 会失败。
    rm -f "$out/bin/manifest.json"
  '';

  passthru = {
    inherit core helper rustApi;
    updateScript = ./update.sh;
  };

  meta = meta // {
    mainProgram = "FlClash";
    platforms = lib.platforms.linux;
  };
}
