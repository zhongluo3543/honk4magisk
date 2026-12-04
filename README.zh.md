# honk4magisk

在 Android 上以 **eBPF / TC** 透明代理手机移动数据 TCP/UDP 流量的 Magisk /
KernelSU / APatch 模块。核心是 [honk](https://github.com/daeuniverse/honk)，
控制面板是 [doona](https://github.com/Zakkaus/doona)。

> **设备目标：** OnePlus PLZ110、Android 17、arm64、Linux 6.12.69、KernelSU。
> 核心从官方 `daeuniverse/honk` 最新审阅提交 `40b1fad4` 源码构建，使用上游 Alpine 3.24 musl 构建流程和官方 eBPF 工具链；不使用旧 beta.7 核心包。
> 真机 eBPF attach、SELinux 和 cgroup hook 仍需设备日志验证。

## 上游同步内容

本次同步到上游 `main`（提交 `40b1fad4`，较 beta.7 多 17 个提交），包含 VMess UDP-over-TCP v2、IPv6 WebSocket 修复、ECH 校验与发现加固、Hysteria2 UDP 热路径优化、QUIC GSO 开关、DNS bootstrap/cache 加固、REALITY 客户端版本兼容，以及 TLS 连接池 CLOSE-WAIT 修复。模块在 Android 默认关闭 QUIC UDP GSO，其他核心功能保持上游实现。

## 功能

- **仅蜂窝数据**：仅当 Android 当前默认出口为 `rmnet_dataN` 时启动代理；`wlan0` 和其他网络直连。切换到 Wi-Fi 立即停止数据面，切回蜂窝后自动恢复。
- **eBPF 数据面**：TC redirect + `dae0`/`daens` + `sk_lookup`/TPROXY，不依赖
  iptables TPROXY 规则。
- **doona 控制面板**：honk 内置 doona，浏览器打开 `http://127.0.0.1:9527/ui/`。
- **DNS 接管**：透明拦截 53/TCP+UDP；不修改 Android Private DNS，保持用户设置。
- **IPv4 + IPv6**：同一 WAN 接口上的 IPv6 流量一并代理。
- **VPN 共存**：检测到 tun/ppp/wg 默认路由时自动暂停，VPN 关闭后恢复。
- **诊断**：`honk-ctl diag` 一键收集内核、BPF、cgroup、路由、iptables、日志。

## 要求

| 项目 | 要求 |
| :--- | :--- |
| 架构 | arm64（aarch64），4 KiB 页 |
| Android | 17（目标设备），KernelSU / Magisk / APatch |
| 内核 | Linux 6.12+（本设备 6.12.69） |
| 内核选项 | `CONFIG_BPF_SYSCALL`、`CONFIG_NET_CLS_BPF`、`CONFIG_NET_SCH_INGRESS`、`CONFIG_NET_CLS_ACT`、`CONFIG_VETH`、`CONFIG_DEBUG_INFO_BTF`、`CONFIG_NET_NS` |
| SELinux | KernelSU 的 `su` 域需允许 bpf/tc/netns/mount；本设备保持 SELinux Enforcing，必须检查 su 域权限 |
| 网络 | 需要 IPv4 默认路由（IPv6-only 网络需显式设置 `wan_interface`） |

GKI 不启用 nftables，因此模块固定 `nfqueue_enable: false`；WAN 本地流量走
TPROXY 路径，不依赖 NFQUEUE。

## 安装

1. 使用 GitHub Actions `build-module` 的 artifact（`honk4magisk`）或 Release
   里的 zip；zip 内置从上游指定提交编译的 aarch64 musl `honk-core`（Clash API、Native API、内嵌 doona UI，stock allocator）。
   如果拿到的是 source-only zip，请把二进制放到
   `/data/adb/honk/bin/honk-core`（0755），或设置 `HONK_BIN_URL` 后执行
   `honk-ctl fetch-binary`。
2. 在 KernelSU / Magisk / APatch 管理器中安装 zip，重启。
3. 首次启动后执行：

```sh
su -c 'honk-ctl start'
su -c 'honk-ctl status'
```

4. 浏览器打开 `http://127.0.0.1:9527/ui/`，首次进入创建管理员账户。
5. 在 doona 中添加节点/订阅；所有配置（node/group/dns/route/api）都在
   主文件 `config.dae` 里，doona 直接读写它。
6. 如果管理器 WebUI 打不开明文 HTTP，用 Chrome 打开上面的地址，或
   `su -c 'honk-ctl ui'`。

## 配置

持久化目录：`/data/adb/honk`。

```text
/data/adb/honk/
├── config.dae              # 唯一配置：global/node/group/dns/route/api
├── honk.conf               # 模块运行参数（Private DNS、VPN、cgroup 等）
├── bin/honk-core
├── run/                    # 日志、pid、diag.txt
└── state/                  # doona 管理员与 SQLite 状态
```

v0.2.0 起不再使用 `config.d/`：node、group、dns、route、api 全部在
`config.dae` 中，doona 直接编辑这个文件。模块包不带任何预置节点；
安装后在 doona 里添加节点即可。`honk.conf` 默认 `HONK_SELF_TEST=0`，
这样没有节点时引擎也能启动并让 doona 可访问；加好节点后可改回 1。

`honk.conf` 关键项：

| 变量 | 默认 | 说明 |
| :--- | :--- | :--- |
| `HONK_ALLOW_LEGACY_KERNEL` | `0` | 使用上游 Linux 6.12 最低版本要求 |
| `HONK_MANAGE_PRIVATE_DNS` | `0` | 不触碰 Android Private DNS |
| `HONK_QUIC_GSO` | `0` | Android 默认关闭 QUIC UDP GSO，先保证蜂窝驱动兼容；验证后可改为 1 |
| `HONK_SET_PERMISSIVE` | `0` | 最后手段：运行时 `setenforce 0`，停止时恢复；优先修 su 域策略 |
| `HONK_PAUSE_ON_VPN` | `1` | 检测到 VPN 默认路由时暂停 |
| `HONK_SELF_TEST` | `0` | 启动后 HTTP 自检；包内无预置节点，默认关闭以便先打开 doona；加节点后可改 1 |
| `HONK_SELF_TEST_URLS` | 百度/腾讯 | 自检 URL，空格分隔 |
| `HONK_FLUSH_OEM_FW` | `0` | 清理 OnePlus 等 OEM 的 `fw_*` 过滤链 |
| `HONK_WAN_AUTO` | `1` | 用 `ip route get` 解析真正默认网络，写回 `config.dae` 的 `wan_interface`；网络切换时重启 |
| `HONK_GEO_BASE` | Loyalsoldier/jsDelivr | `fetch-geo` 下载 geosite.dat/geoip.dat 的镜像 |
| `HONK_BIN_URL` | 空 | 无内置二进制时的下载地址 |

## 命令

```sh
su -c 'honk-ctl start'       # 校验并启动，等待 API
su -c 'honk-ctl stop'        # 停止并恢复 Private DNS
su -c 'honk-ctl restart'
su -c 'honk-ctl reload'      # SIGHUP，重新应用配置
su -c 'honk-ctl status'
su -c 'honk-ctl diag'        # /data/adb/honk/run/diag.txt
su -c 'honk-ctl log 200'
su -c 'honk-ctl ui'
su -c 'honk-ctl repair'      # 清理残留 dae0/lock，恢复 DNS
su -c 'honk-ctl fetch-geo'   # 下载 geosite.dat/geoip.dat（约 28 MB）
```

如果安装器没能把 `honk-ctl` 放进 KernelSU/Magisk 的 PATH，使用完整路径：
`su -c '/data/adb/honk/scripts/honk-ctl status'`。

KernelSU 的模块 Action 按钮执行 `honk-ctl restart` 并显示状态。WebUI 里的
“启动/停止/下载 geo”按钮使用 `/data/adb/honk/scripts/honk-ctl` 绝对路径，
并在命令内显式设置 `PATH`；这样不依赖管理器是否把 `/data/adb/ksu/bin`
放进环境。

## 限制

- **Android 17 首次验证**：本设备满足上游 Linux 6.12 基线，但 eBPF verifier、TCX attach、必需的 cgroup socket-identity hooks 和 SELinux 权限仍须通过真机日志确认；失败时先停止模块并收集 `honk-ctl diag`。
- **cgroup 限制**：当前上游核心需要附加 socket-identity cgroup hooks；若 Android netd 或 SELinux 拒绝 attach，核心会启动失败，当前模块不伪装提供跳过模式。
- **NFQUEUE 关闭**：Android 无 nftables；ambiguous LAN UDP 不在 v1 范围。
- **热点/共享未代理**：只代理手机自身；需要 LAN hooks 是后续工作。
- **IPv6-only 网络**：默认接口检测先试 IPv4，再回退到 IPv6；仍可显式
  `wan_interface` 覆盖。
- **DoH/Private DNS**：硬编码 DoH 的 App 会绕过 honk 的 DNS 策略。
- **OEM 兼容**：部分 ROM 的 DNS 重定向/过滤链会干扰；可用
  `HONK_FLUSH_OEM_FW=1`，但请先看 `honk-ctl diag`。

## 故障排查

- `honk-ctl start` 成功但随后自动停止：看 `run/service.log` 里的
  `post-start connectivity self-test failed`。默认会用百度/腾讯 HTTP 做
  自检，全部失败就回滚，避免数据面把手机网络打黑。如果你的分流故意阻断
  这些域名，设 `HONK_SELF_TEST=0`。
- `SELinux is Enforcing` / `unshare -n test failed`：优先给 KernelSU 的
  `su` 域补 bpf/tc/netns 权限；最后手段才是 `HONK_SET_PERMISSIVE=1`。
- `wan: none` / `wan` 不对：Android 主表可能没有默认路由，用
  `ip route get 223.5.5.5` 看真实出口；`HONK_WAN_AUTO=1` 会自动写回
  `wan_interface`，`0` 则完全由你管理。
- `No CA certificates were loaded from the system`：旧版本问题；新版本会
  生成 `/data/adb/honk/ca-certificates.crt` 并回退到内置 webpki roots。
- `required geo asset not found ... geosite.dat/geoip.dat`：运行
  `honk-ctl fetch-geo`（会自动重启）；也可以先在 doona 里点 geodata 更新。
- 切换 Wi-Fi/移动网络后 `wan` 仍是旧接口：新版本 watcher 每 10 秒检测
  `ip route get`，稳定 30 秒才重启并改写 `wan_interface`；手动 `reload`
  在接口变化时立即重启。
- `honk-ctl stop` 后又被拉起：旧版多个 watcher 没有统一停止。v0.2.0 的
  `stop` 会写 `run/stopped`、用 `pgrep` 杀掉所有 watcher 和所有 honk-core
  实例，watcher 看到标记会退出；`start` 会清除标记。重启后 service 会清除
  标记并正常自启。
- DNS 指向 `223.5.5.5` 在某些移动网络会超时；v0.2.0 的默认 `cn` 上游改为
  `119.29.29.29`，备用 health DNS 用 `223.6.6.6`。已有配置不会被覆盖，
  可手动把 `config.dae` 里 `dns` 块的 `cn` 改成可达 DNS。
- 开启后活动连接飙升、CPU 高、honk 重启：如果换节点仍然无限重定向，不是
  单个节点问题。v0.1.7 及更早把 socket 绕过放在未调用的
  `is_control_plane`，代理出站（尤其 QUIC）仍会被自己的 TPROXY 劫持，
  所有节点都会循环。v0.2.0 把检查移到 `do_tproxy_wan_egress` 的 TCP/UDP
  分发点；真机 fallback proxy 下 `baidu=200`、`qq=302`，`ss` 约 60 个
  TCP 而非几万。同时保留 watcher 防嵌套、接口 60 秒去抖、连续 3 次启动
  失败停止。
- 启动失败但 `honk.log` 为空：看 `service.log`、`dmesg | grep -i bpf`、
  `logcat | grep -i avc`；把 `honk-ctl diag` 的结果一起发回。

## 构建

推荐直接使用 GitHub Actions；它在原生 ARM64 runner 上调用上游官方构建脚本。若本地构建，必须有 Docker/Podman、上游指定的 Rust stable/nightly、bpf-linker 0.11.0、clang/libclang 和 cmake。仓库自带 GitHub Actions：

```text
Actions -> build-module -> Run workflow
```

它会检出指定的官方 `daeuniverse/honk` 提交，按上游流程先构建带 BTF 的 eBPF 对象，再在 ARM64 runner 上通过 Alpine 3.24 构建静态 musl 核心，嵌入官方固定版本 doona，最后打包 KernelSU/Magisk ZIP，并附带完全匹配的 Honk/doona 源码。

Linux/WSL 本地构建只支持当前主机架构；x86_64 WSL 会生成 x86_64 测试核心，不能刷入 ARM64 手机。要生成 PLZ110 模块请用上面的 ARM64 Actions：

```sh
./scripts/build-wsl.sh /mnt/d/code/honk4magisk
```

仅打包已有二进制：

```sh
python3 scripts/package.py --binary /path/to/honk-core
```



本地验证脚本（root）：

```sh
scripts/test-honk-ctl-fake.sh /mnt/d/code/honk4magisk
scripts/test-honk-ctl-real.sh /path/to/x86_64/honk-core /mnt/d/code/honk4magisk
scripts/run-real-ebpf-host-test.sh /path/to/x86_64/honk-core /mnt/d/code/honk4magisk
scripts/run-e2e-direct-test.sh /path/to/x86_64/honk-core /mnt/d/code/honk4magisk
scripts/run-e2e-udp-test.sh /path/to/x86_64/honk-core /mnt/d/code/honk4magisk
CRASH_TEST=1 scripts/run-e2e-direct-test.sh /path/to/x86_64/honk-core /mnt/d/code/honk4magisk
scripts/test-fwmark.sh /mnt/d/code/honk4magisk
```

前两个验证控制流/真实 eBPF 加载，中间两个验证 TCP 与 UDP 透明转发，
第五个在 `SIGKILL` 后验证 TCX 自动脱钩、直连恢复，最后一个用 Android
形状的 `fwmark 0x0/0xffff` 规则验证 `0x200000` 可路由、`0x100` 会
`ENETUNREACH`。

## 卸载

管理器卸载模块会停止 honk 并保留 `/data/adb/honk`（配置、日志、管理员）。
彻底清理：

```sh
su -c 'honk-ctl stop'
su -c 'rm -rf /data/adb/honk'
```

## 许可

模块脚本：GPL-3.0-only。honk 与 doona 均为 GPL-3.0-only；二进制和
对应源码的发布方式见 [SOURCE.md](SOURCE.md)。模块 ZIP 会分别附带 doona 与 doona-lite 的 LICENSE、LICENSES、NOTICE 和第三方声明；Honk 的第三方组件声明见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
