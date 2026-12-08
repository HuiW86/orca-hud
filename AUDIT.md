# AUDIT.md · orca-hud 健康审计

- 审计日期：2026-12-08
- 性质：macOS 菜单栏应用（Swift Package：`OrcaHUD`、`OrcaHUDCore`）
- 范围与方法：人工阅读 `OrcaCLIClient`（子进程执行）、`HUDStore`、`HotKeyManager` 中的并发、超时与资源释放
- 基线：审计环境为 Linux，无 Swift 工具链，**未能运行** `swift build` / `swift test`（`Tests/OrcaHUDTests`）

## 高危

无。

## 中危

无。

## 低危

| ID | 位置 | 问题 | 状态 |
| --- | --- | --- | --- |
| L1 | `Sources/OrcaHUD/App/HUDStore.swift:126` | 通知授权回调忽略结果与错误，用户拒绝后仍会调用 `add(req)`（系统静默丢弃） | 记录 |

`OrcaCLIClient.run` 实现良好：先并发读 stdout/stderr 防 64 KB 管道死锁，超时 `terminate` 后再 `SIGKILL`，支持任务取消。

## 阶段 3：代码减负

未发现死代码；`Package.swift` 无外部依赖。

### 待人工确认

- 无。

## 阶段 4：文档对齐

`README.md` 的构建方式（`scripts/build-app.sh`）与仓库一致，未修改。

## 验证

```bash
swift test          # 需在 macOS 上运行
```
