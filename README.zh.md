# honk4magisk

在 Android 上以 **eBPF / TC** 透明代理手机自身全部 TCP/UDP 流量的 Magisk /
KernelSU / APatch 模块。核心是 [honk](https://github.com/daeuniverse/honk)，
控制面板是 [doona](https://github.com/Zakkaus/doona)。

> **状态：实验性。** 当前目标设备是 Android 15、内核 `6.6.118-android15-...-4k`
> 的 arm64 手机。上游 honk 要求 Linux 6.12+；本项目通过补丁把编译路由降到
> 6.6，并跳过 Android 上会与 netd 冲突的 cgroup 采集。**不保证所有 6.6 设备
> 都能工作**，第一个版本需要真机日志迭代。

## 功能

- **WAN-only 全流量**：拦截手机自身发起的 TCP/UDP（不做热点/共享客户端的 LAN 转发）。
- **eBPF 数据面**：TC redirect + `dae0`/`daens` + `sk_lookup`/TPROXY，不依赖
  iptables TPROXY 规则。
- **doona 控制面板**：honk 内置 doona，浏览器打开 `http://127.0.0.1:9527/ui/`。
- **DNS 接管**：透明拦截 53/TCP+UDP；运行时关闭 Private DNS，停止时恢复。
- **IPv4 + IPv6**：同一 WAN 接口上的 IPv6 流量一并代理。
- **VPN 共存**：检测到 tun/ppp/wg 默认路由时自动暂停，VPN 关闭后恢复。
- **诊断**：`honk-ctl diag` 一键收集内核、BPF、cgroup、路由、iptables、日志。

## 要求

| 项目 | 要求 |
| :--- | :--- |
| 架构 | arm64（aarch64），4 KiB 页 |
| Android | 15/16，KernelSU / Magisk / APatch |
| 内核 | 6.6.118+（实验，需 `HONK_ALLOW_LEGACY_KERNEL=1`）或 6.12+（上游基线） |
| 内核选项 | `CONFIG_BPF_SYSCALL`、`CONFIG_NET_CLS_BPF`、`CONFIG_NET_SCH_INGRESS`、`CONFIG_NET_CLS_ACT`、`CONFIG_VETH`、`CONFIG_DEBUG_INFO_BTF`、`CONFIG_NET_NS` |
| SELinux | KernelSU 的 `su` 域需允许 bpf/tc/netns/mount；多数内核为 permissive |
| 网络 | 需要 IPv4 默认路由（IPv6-only 网络需显式设置 `wan_interface`） |

GKI 不启用 nftables，因此模块固定 `nfqueue_enable: false`；WAN 本地流量走
TPROXY 路径，不依赖 NFQUEUE。

## 安装

1. 使用 GitHub Actions `build-module` 的 artifact（`honk4magisk`）或 Release
   里的 zip；zip 内置已打补丁的 aarch64 `honk-core` 和 doona。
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
| `HONK_ALLOW_LEGACY_KERNEL` | `1` | 允许 6.6+；设为 0 恢复上游 6.12 检查 |
| `HONK_SKIP_CGROUP` | `1` | 跳过 cgroup cookie 采集，避免与 netd 冲突；`pname()` 不可用 |
| `HONK_MANAGE_PRIVATE_DNS` | `1` | 运行时关闭 Private DNS，停止时恢复 |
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

- **6.6 是实验性的**：上游把 6.12 作为编译路由基线；本模块依赖 6.6.118
  的 map-in-map RCU/延迟释放回移。若 eBPF 校验失败或出现异常，请停止并回传日志。
- **cgroup 跳过**：`pname(...)` 不可用；控制面仍靠 socket mark 识别。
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

需要 Linux + Rust stable/nightly + `bpf-linker` + zig 0.14.1 + cmake/libclang。
仓库自带 GitHub Actions：

```text
Actions -> build-module -> Run workflow
```

它会下载 `Glassyiris/honk` 的 `debug.2026.10.15.native-api.1`，应用
[`scripts/patch-honk.py`](scripts/patch-honk.py) 和
[`scripts/patch-ebpf-stack.py`](scripts/patch-ebpf-stack.py)，构建 aarch64
musl-stock `honk-core`，打包模块 zip 和对应源码。

Linux/WSL 本地构建（已在 6.6.87 上验证真实 eBPF 加载）：

```sh
./scripts/build-wsl.sh /mnt/d/code/honk4magisk
```

仅打包已有二进制：

```sh
python3 scripts/package.py --binary /path/to/honk-core
```

> 6.6 的 eBPF 栈问题：6.6 verifier 把每个子程序帧向上取整到 32 字节，
> 6.12 对 JIT 程序取整到 16；原版对象在 6.6 上会报
> `combined stack size of 3 calls is 544`。补丁把 `ConnState` 移到 per-CPU
> scratch，并内联 LAN ingress 辅助函数。详细见 [ANDROID.md](docs/ANDROID.md)。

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

模块脚本与补丁：GPL-3.0-only。honk 与 doona 均为 GPL-3.0-only；二进制和
对应源码的发布方式见 [SOURCE.md](SOURCE.md)。doona 自己的 GPL 副本已合并
到根目录 [LICENSE](LICENSE)，第三方组件声明集中在
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
