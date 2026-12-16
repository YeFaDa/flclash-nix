{
  lib,
  stdenvNoCC,
  fetchurl,
  appimageTools,
  makeWrapper,
  keybinder3,
  libayatana-appindicator,
  makeDesktopItem,
  copyDesktopItems,
}:

let
  pname = "flclash-bin";
  version = "0.9.6";

  sources = {
    x86_64-linux = {
      arch = "amd64";
      hash = "sha256-svTmGrYOeidCbeOgEOrZjl1bqy9hGV4dmhCD9P1lEME=";
    };
    aarch64-linux = {
      arch = "arm64";
      hash = "sha256-JRH1lyKAbKDi2qdqTQCSS3UQx+rvQp8PLcsNTYr/n6Q=";
    };
  };
  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "FlClash: unsupported system ${stdenvNoCC.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/chen08209/FlClash/releases/download/v${version}/FlClash-${version}-linux-${source.arch}.AppImage";
    inherit (source) hash;
  };

  # AppImage 只打包 Flutter 自身的东西，GTK 等系统库由 FHS 提供。
  appimage = appimageTools.extract {
    inherit pname version src;
  };

  fhs = appimageTools.wrapType2 {
    inherit pname version src;
    # 上游 UI 里的托盘、全局快捷键插件。
    extraPkgs = pkgs: [
      pkgs.libepoxy
      libayatana-appindicator
      keybinder3
    ];
  };
in
stdenvNoCC.mkDerivation {
  inherit pname version;

  dontUnpack = true;

  nativeBuildInputs = [
    makeWrapper
    copyDesktopItems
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
        "Concord"
        "Proxy"
      ];
      startupWMClass = "com.follow.clash";
      startupNotify = true;
    })
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    makeWrapper ${fhs}/bin/${pname} $out/bin/FlClash

    # helper 复用 GUI 的 FHS 环境，靠 appimage-exec 的 APPIMAGE_DEBUG_EXEC 钩子执行。
    makeWrapper ${fhs}/bin/${pname} $out/bin/FlClashHelperService \
      --set-default APPIMAGE_DEBUG_EXEC ${appimage}/FlClashHelperService

    install -Dm644 ${appimage}/FlClash.png $out/share/icons/hicolor/1024x1024/apps/flclash.png

    runHook postInstall
  '';

  meta = {
    description = "Proxy client based on Concord, simple and easy to use";
    homepage = "https://github.com/chen08209/FlClash";
    license = with lib.licenses; [ gpl3Plus ];
    mainProgram = "FlClash";
    maintainers = with lib.maintainers; [ VZstless ];
    platforms = builtins.attrNames sources;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
