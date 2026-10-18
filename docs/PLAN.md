# 实现计划与 go/no-go

目标设备：Android 15、内核 `6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k`、
arm64、KernelSU。上游 honk 的编译路由基线是 Linux 6.12；本项目用补丁降到
6.6，第一个真机启动是**实验性 go/no-go 点**。

## Phase 0 — 模块骨架（已完成）

- Magisk/KernelSU 模块目录、安装/卸载/service/action。
- `/data/adb/honk` 持久化配置、`honk-ctl`、preflight、`diag`。
- WAN-only 配置模板、DNS、Private DNS 管理、VPN 暂停、KernelSU/MMRL 启动页。
- 6.6 补丁脚本、打包脚本、GitHub Actions 构建。

## Phase 1 — 构建与首次启动（本地构建已通过，真机待测）

本地已在 WSL 的 6.6.87 内核上用真实 eBPF 验证：打过
`patch-honk.py` + `patch-ebpf-stack.py` 的 x86_64 构建能加载并挂载
`wan_egress`、`lan_ingress` 路由目标、`dae0`/`dae0peer` 和
`tproxy_sk_lookup`，native API 正常。aarch64 二进制也已产出；qemu-user
不实现 `bpf()` 建图，所以 aarch64 的真实数据面必须在手机上验证。

**首次真机运行（6.6.118 / KernelSU）**已经到达 preflight 和二进制启动，
发现并修复了两个启动前问题：

1. Linux-musl 构建的 `rustls-platform-verifier` 在 Android 上找不到系统
   CA，`subscription network startup failed`；新增系统 CA bundle +
   `SSL_CERT_FILE`，并在二进制里回退到内置 webpki roots。
2. `wan_interface: auto` 解析成 `rmnet_data2`，而 Android 实际默认网络是
   `wlan0`；`honk-ctl` 改用 `ip route get` 并把真实接口写回配置，网络切换
   时由 watcher 重启。

**第二次真机运行（v0.1.1）已经到 eBPF 成功加载**：`eBPF loaded and
attached`、`dae0`/`dae0peer`、`tproxy_sk_lookup`、`Router ready` 都出现。
同时发现三个数据面问题：

1. `bpf_redirect_peer` 被错误禁用：`/proc/version` 的
   `6.6.118-android15-...` 后缀让原版解析器把 patch 当成 0，日志显示
   `Kernel 6.6.0 does not support`。已改为只取前导数字，6.6.118 应启用
   回移的 redirect_peer。
2. `geosite.dat`/`geoip.dat` 缺失，doona 的 geo 规则不生效；新增
   `honk-ctl fetch-geo`（默认 Loyalsoldier/jsDelivr，约 28 MB）和
   `config.d/geodata.dae`。
3. 网络切换：watcher 已正确从 `wlan0` 切到 `rmnet_data5` 并重启；手动
   `reload` 现在也会在接口变化时改为重启，且 `start` 会自动拉起 watcher。

**v0.1.3 真机日志（adb）又发现启动/停止的根因**：`start_engine` 自己拉
watcher，service 又拉一次，网络抖动时多个 watcher 并发执行 start；日志里
同一秒出现三份 preflight/start，CA bundle 共用 `.tmp` 导致
`mv: bad ...tmp`，并且并发启动触发
`BPF_OBJ_PIN failed: Operation not permitted`。同时移动网络在
`rmnet_data1 -> rmnet_data2 -> rmnet_data4` 间快速抖动，watcher 连续重启。

v0.2.0 增加：

- `start.lock` 串行化所有 start；
- `watch.lock` 保证单 watcher；
- 默认接口需稳定 6 个 10 秒周期（60 秒）才重启；
- CA bundle 使用 PID 唯一临时文件；
- `service.sh` 用 `ip route get` 而不是等待不存在的 main default 路由。

**v0.1.6 开启后 6k+ 连接/高 CPU/重启** 的 adb 分析：

- 旧 watcher 与新 watcher 嵌套（`11753 -> 31673 -> 32289`），重复 start；
- `rmnet_data5 -> rmnet_data3` 接口抖动，watcher 每 30 秒重启数据面；
- `quinn_udp` 反复向 `177.0.142.229:65535` 发送 `NetworkUnreachable`，
  同时 `DrainTracker: waiting for 15428/22007 connections`。

删除该节点后换成另一个节点仍然无限重定向，说明不是单个节点问题。
根因是 v0.1.7 的 socket 绕过写在了 **未被 egress 调用的**
`is_control_plane` 中；实际 `do_tproxy_wan_egress` 只检查
`skb->mark`。Android 不把 `SO_MARK` 镜像到 `skb->mark`，所有代理出站
（尤其 QUIC）都被自己的 TPROXY 再次捕获，所有节点都会循环。

v0.2.0 把 `bpf_sk_fullsock(sk)->mark` 检查移到
`do_tproxy_wan_egress` 的 TCP/UDP 分发点。真机 fallback proxy 下
`baidu=200`、`qq=302`，`ss` 约 60 个 TCP，不再堆积。同时保留 watcher
防嵌套、接口 60 秒去抖、连续 3 次启动失败停止 watcher。

下一次要验证的是真实 App 流量、DNS、UDP 和 IPv6，而不只是加载。

1. 如果重新构建：`./scripts/build-wsl.sh /mnt/d/...`（或运行 CI）。
2. 刷入 GitHub Actions artifact / Release 里的 `honk4magisk-v0.2.1.zip`，重启，执行
   `su -c 'honk-ctl start'`。
3. 回传 `su -c 'honk-ctl diag'` 生成的 `diag.txt`。

**成功标准**：进程存活、`/api` 可访问、`dae0`/`daens` 建立、日志出现
`eBPF loaded and attached`、`wan_interface` 解析到物理接口。

**失败即停**：保留日志，不再叠加节点配置。若失败点是 6.6 内核语义
（verifier/UAF/attach），进入 fallback，而不是继续调配置。

## Phase 2 — direct 数据面

保持 `fallback: direct`，验证浏览器、普通 App、DNS、IPv6 都可用；确认没有
回环/黑洞。成功后再加节点。

## Phase 3 — 代理与 UI

加一个节点/组，改 `fallback`，验证 TCP、UDP、DNS、IPv6、doona 配置写入与
reload；检查 Private DNS 关闭/恢复、VPN 暂停/恢复。

## Phase 4 — 收敛

OEM 过滤链、SELinux 策略、异常网络切换、日志/诊断、文档与 release。

## Fallback（若 6.6 数据面不可用）

1. 先判断是 gate、cgroup、fwmark、SELinux、TC 还是 verifier；每类都有独立
   的日志证据。
2. verifier/attach 失败：尝试保留旧 routing generation 的 map（不释放）或
   回退到 517fe04b 之前的解释器路由（大改，需另立计划）。
3. 仍不可行：明确只支持 6.12+ 设备，或改用其他数据面；不在 6.6 上伪装成功。
