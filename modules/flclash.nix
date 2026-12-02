# 上游靠 root 的 helper 服务启动内核，GUI 用 readiness 判断提权是否可用。
# 上游由 GUI 用 pkexec 自装 unit，NixOS 的 /etc 只读，所以改由模块提供。
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.flclash;

  # 只有一个普通用户时才能自动推断 owner。
  normalUsers = lib.attrNames (
    lib.filterAttrs (_: user: user.isNormalUser or false) config.users.users
  );
  detectedOwner = if lib.length normalUsers == 1 then lib.head normalUsers else null;

  # owner 为 null 时给个占位，避免 escapeShellArg 先报错盖掉断言信息。
  ownerName = if cfg.owner == null then "root" else cfg.owner;

  # helper 只 chmod 0660 不 chown，socket 属组就是服务 gid，必须等于 GUI 用户主组，
  # 否则连不上会退回 directLauncher，TUN 起不来。
  # eval 期拿不到 gid，只能先给组名；用户没设 group 时主组是 users。
  ownerGroup =
    let
      configured = if cfg.owner == null then "" else config.users.users.${cfg.owner}.group;
    in
    if configured != "" then configured else "users";

  # 启动后按真实主组再 chgrp 一次兜底；上面推导正确时是空操作。
  fixSocketGroup = pkgs.writeShellScript "flclash-helper-chgrp" ''
    for _ in $(seq 1 50); do
      if [ -S /run/flclash/helper.sock ]; then
        ${pkgs.coreutils}/bin/chgrp "$(${pkgs.coreutils}/bin/id -gn ${lib.escapeShellArg ownerName})" \
          /run/flclash/helper.sock
        exit 0
      fi
      sleep 0.1
    done
    exit 0
  '';

  startScript = pkgs.writeShellScript "flclash-helper-start" ''
    # helper 拒绝 uid/gid 为 0，且 NixOS 里 uid 可能是 null，运行期解析。
    export FLCLASH_HELPER_OWNER_UID="$(id -u ${lib.escapeShellArg ownerName})"
    export FLCLASH_HELPER_OWNER_GID="$(id -g ${lib.escapeShellArg ownerName})"
    exec ${cfg.package}/bin/FlClashHelperService
  '';
in
{
  options.programs.flclash = {
    enable = lib.mkEnableOption "FlClash，一个基于 ClashMeta 的代理客户端";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.flclash;
      defaultText = lib.literalExpression "pkgs.flclash";
      description = "使用的 FlClash 包。";
    };

    tunMode = lib.mkOption {
      type = lib.types.bool;
      default = false;
      example = true;
      description = ''
        启用 TUN（虚拟网卡）模式。

        会以 root 运行 {command}`FlClashHelperService`，内核由它启动才有 CAP_NET_ADMIN。
      '';
    };

    trustedInterface = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        把 TUN 接口加入 {option}`networking.firewall.trustedInterfaces`，仅在 `tunMode` 时生效。

        网卡名默认是 `FlClash`；在 FlClash 设置里改过名字就关掉本项、自行添加。
      '';
    };

    owner = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = detectedOwner;
      defaultText = lib.literalExpression "系统里唯一的 isNormalUser 用户，没有或有多个时为 null";
      example = "alice";
      description = ''
        运行 FlClash 的用户名。

        helper 会校验内核 socket 属主，必须与实际登录账号一致。
        系统里只有一个 `isNormalUser` 账号时自动取，否则必须显式指定。
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];

    systemd.services.flclash-helper = lib.mkIf cfg.tunMode {
      description = "FlClash Helper 以 root 启动 FlClash 内核（TUN 模式需要）";

      # 依赖与重启策略照抄上游 unit
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "nftables.service"
        "iptables.service"
      ];
      startLimitIntervalSec = 60;
      startLimitBurst = 5;
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        ExecStart = toString startScript;
        ExecStartPost = toString fixSocketGroup;

        # 以 root 运行，内核才有 CAP_NET_ADMIN。
        RuntimeDirectory = "flclash";
        RuntimeDirectoryMode = "0755";

        # socket 属组，见 ownerGroup。
        Group = ownerGroup;

        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    # 默认本来就是 loose，这里表态；下面用断言挡住显式 strict。
    networking.firewall.checkReversePath = lib.mkIf cfg.tunMode (lib.mkDefault "loose");

    # listOf 合并是拼接，不会覆盖用户自己的条目。
    networking.firewall.trustedInterfaces =
      lib.mkIf (cfg.tunMode && cfg.trustedInterface) [ "FlClash" ];

    assertions = [
      {
        assertion =
          !cfg.tunMode
          || config.networking.firewall.checkReversePath != true
          && config.networking.firewall.checkReversePath != "strict";
        message = ''
          {option}`programs.flclash.tunMode` 需要
          {option}`networking.firewall.checkReversePath` 为 `false` 或 `"loose"`，
          否则反向路径过滤会把 TUN 回来的流量丢掉。
        '';
      }
      {
        assertion = !cfg.tunMode || cfg.owner != null;
        message = ''
          {option}`programs.flclash.tunMode` 需要知道是哪个用户在跑 FlClash，
          但没能自动推断出来。

          FlClash 的 helper 会校验内核 socket 的属主必须等于那个用户，
          而系统里有 ${toString (lib.length normalUsers)} 个
          {option}`users.users.<name>.isNormalUser` = true 的账号（只有恰好 1 个才能自动取）。

          请显式设置 {option}`programs.flclash.owner` = "<运行 FlClash 的用户名>"。
        '';
      }
      {
        assertion = cfg.owner == null || config.users.users ? ${cfg.owner};
        message = "programs.flclash.owner 指定的用户不存在。";
      }
    ];
  };
}
