# flclash-nix

*[English](README.md) | 简体中文*

[FlClash](https://github.com/chen08209/FlClash) 的 Nix flake 打包，附一个在 NixOS 上开箱可用的 TUN 模式模块。

*A Nix flake for FlClash with a working TUN mode on NixOS.*

上游 nixpkgs 已移除 `flclash`（removal reason: lack of maintenance）

## 特性

- 跟随上游稳定版源码构建
- `programs.flclash` 模块：声明 helper 的 systemd 服务
- 面向 Linux：`x86_64-linux`
## 安装

### NixOS（flake）

```nix
{
  inputs.flclash-nix.url = "github:YeFaDa/flclash-nix";

  outputs = { self, nixpkgs, flclash-nix, ... }: {
    nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
      modules = [
        flclash-nix.nixosModules.default
        {
          programs.flclash = {
            enable = true;
            tunMode = true;
            # owner = "your-user";  # 系统里只有一个 isNormalUser 时会自动推断
          };
        }
      ];
    };
  };
}
```


## 模块选项

| 选项 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `programs.flclash.enable` | bool | `false` | 启用 FlClash |
| `programs.flclash.package` | package | `pkgs.flclash` | 使用的包 |
| `programs.flclash.tunMode` | bool | `false` | 启用 TUN，同时启动 root 的 helper 服务 |
| `programs.flclash.trustedInterface` | bool | `true` | 把 TUN 网卡加进 `networking.firewall.trustedInterfaces`，仅在 `tunMode` 下生效 |
| `programs.flclash.owner` | null / str | 自动推断 | 运行图形界面的用户 |

`owner` 不是可选项：FlClash 的 helper 会校验内核 socket 的属主必须等于这个用户，
不匹配就拒绝启动内核。系统里恰好只有一个 `isNormalUser = true` 的账号时会自动取它，
否则必须显式指定。

## TUN 模式说明

- 模块提供 `flclash-helper.service`，以 root 常驻并监听 `/run/flclash/helper.sock`。
  它只负责在 GUI 请求时启动内核，**内核本身不会开机自启**

- 默认防火墙规则不会拦 TUN（回包都命中 `ESTABLISHED`，`checkReversePath` 默认 `loose`）。
  如果自定义了严格的 input 规则，`trustedInterface` 会把 `FlClash` 网卡加进
  `networking.firewall.trustedInterfaces`；也可以在 FlClash 设置里改过网卡名后关掉它自行添加。
- 模块会断言 `networking.firewall.checkReversePath` 不是 `true`/`"strict"`，
  否则反向路径过滤会丢掉 TUN 回包。

## 目录结构

```
flake.nix                 # packages / overlays / nixosModules
modules/flclash.nix       # programs.flclash 模块
pkgs/flclash/package.nix  # 打包：core、helper、rust_api 三个 derivation
pkgs/flclash/update.sh    # 版本升级脚本
```

## 相关链接

- 上游项目：<https://github.com/chen08209/FlClash>
- 问题反馈：<https://github.com/YeFaDa/flclash-nix/issues>
