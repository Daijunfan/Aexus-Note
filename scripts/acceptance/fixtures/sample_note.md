# 分布式知识系统架构笔记 · Distributed Knowledge Architecture

> Cross-studio synthesis linking [[Target Architecture]], [[Note B]], and [[Service Auth]].

Tags: #architecture #project/alpha #中文标签

## 核心目标 (Core Objectives)

- [ ] 统一顶部 `⌘K` OmniSearch 入口并支持 `>` 命令模式
- [x] 实现 `AEXUS_DB_PATH` 与 `AEXUS_ATTACHMENTS_DIR` 隔离及 WAL 跨进程同步
- [ ] 完成 `AexusCanvasDSL` 双向解析、格式化与 SVG 渲染验证

## 性能与数学估算 (MathNotes & LaTeX)

Inline physics/scaling check: $E = mc^2$ and latency budget $T_{99} \le 16.6\text{ ms}$.

x = 12
x * 3 =

## 接口契约对比表

| 组件 | 协议 | 目标延迟 |
| --- | --- | --- |
| AexusCore WAL | SQLite + DistributedNotification | < 200ms |
| MindMap Canvas | Viewport Culling + Leaf Hover | 120 FPS |
| aexus CLI | Strict JSON Envelope | < 50ms |

```swift
struct SyncSignal: Codable {
    let dbPath: String
    let entity: String
    let dataVersion: Int
}
```
