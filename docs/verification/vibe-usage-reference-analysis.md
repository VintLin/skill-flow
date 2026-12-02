# Vibe Usage 代码参考分析

## 研究版本

本报告基于 `vibe-cafe/vibe-usage` 主分支提交 `561d25f4d8f035396cc40d8aae16babd1274ed91`，提交时间为 2026-11-30。[参考仓库](https://github.com/vibe-cafe/vibe-usage/tree/561d25f4d8f035396cc40d8aae16babd1274ed91)

## Agent 预设路径

参考项目在 `src/tools.js` 注册每个 Agent 的默认数据路径、发现函数和 parser。主要路径如下。

| Agent | 默认数据路径 | 项目字段 |
| --- | --- | --- |
| Claude Code | `~/.claude/projects`、`~/.claude/transcripts` | session 初始 `cwd` |
| Codex CLI | `~/.codex/sessions`、`~/.codex/archived_sessions` | `git.repository_url` 优先，其次 `cwd` |
| Gemini CLI | `~/.gemini/tmp` | session `directories[0]` |
| OpenCode | `~/.local/share/opencode` | SQLite session/workspace |
| Pi | `~/.pi/agent/sessions` | session cwd |
| Oh My Pi | `~/.omp/agent/sessions` | session cwd |
| Qwen Code | `~/.qwen/tmp` | cwd/session metadata |
| Kimi Code | `~/.kimi-code/sessions` | session index/cwd |
| WorkBuddy | `~/.workbuddy-ai/projects`、`~/.workbuddy/projects` | project metadata |
| CodeBuddy | 配置根下的 `projects` | record cwd，目录名回退 |
| DeepSeek Harness | `~/.dsh/sessions` | cwd |
| Droid | `~/.factory/sessions` | working directory |
| Amp | `~/.local/share/amp/threads` | thread project/cwd |
| Qoder | `~/.qoder/projects` 和应用数据库 | workspace/project 字段 |
| Kilo | XDG data root 下的 SQLite | session workspace |
| MiniMax Code | `~/.minimax/v2/sqlite/runtime-state.sqlite` | `project_workspace_dir`、`workspace_dir` |
| Devin | XDG data root 下的 SQLite | `working_directory` |
| Cline/Roo | VS Code fork 的 extension storage | task workspace/cwd |
| Trae CLI | 平台 cache 下的 sessions | metadata cwd |
| Hermes | Hermes home 下的 SQLite | profile/session metadata |

[工具注册表](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/tools.js)

## 项目路径识别

参考项目把项目显示名和稳定身份分开处理。

- 路径末尾的 `/` 或 `\\` 会被清理。
- Unix 和 Windows 分隔符都支持。
- 显示名通常取最后一级目录。
- 缺失路径使用 `unknown`。
- Codex 优先用 Git URL 推导 `owner/repository`。
- Claude 使用 session 开始时的 cwd。中途 `cd` 不会把同一个 session 拆成多个项目。
- Gemini 从 session 的 `directories` 读取项目目录。

[路径归一化](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/fs-utils.js) [Claude parser](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/claude-code.js) [Codex parser](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/codex.js) [Gemini parser](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/gemini-cli.js)

## Session parser 分层

参考项目不是用一个通用扫描器猜所有 Agent 的格式，而是分成四层。

1. Root discovery 负责默认路径、环境变量、额外路径和 profile。
2. Session enumeration 递归读取 JSONL、SQLite 或工具专用 index。
3. Event extraction 只取时间、model、cwd/project、session id 和 token 等白名单字段。
4. Aggregation 将平面事件聚合为 bucket 和 session summary。

统一 parser contract 包含 `buckets`、`sessions`、`warnings`、`skipped` 和可选 `indexing`。[Parser contract](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/contract.js)

## 增量缓存和去重

参考项目使用两层状态。

- parser cache 保存文件或数据库条目的派生结果。
- `state.json` 保存已经处理过的 bucket/session hash。

parser cache 使用 SQLite，核心表是 `source_snapshots` 和 `file_entries`。文件 signature 包含 size、mtime 和 inode。parser 版本也进入 cache version，因此 parser 修复后不会错误复用旧结果。[Parser cache](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/parsers/parser-cache.js)

稳定 key 的结构是：

```text
bucket = source | model | project | hostname | bucketStart
session = source | sessionHash
```

SkillFlow 当前的 `observationId` 已能做最终去重，但 collector 仍会重复扫描完整文件。可借鉴的最小方案是为每个 Agent 保存 file signature、parser revision、读取 offset 和派生 observation ids。[State key 实现](https://github.com/vibe-cafe/vibe-usage/blob/561d25f4d8f035396cc40d8aae16babd1274ed91/src/state.js)

## 失败保护

参考项目只在 parser 完整成功时 prune 旧 key。如果 parser 读取失败、超时或仍处于 indexing，旧结果会被保留。

SkillFlow 已有 coverage、diagnostics 和 budget，但 `replaceObservationsForScopes` 需要调用方自行保证只有完整扫描才执行。建议把 `canReplace` 或等价状态放进 collector result，避免 partial/read failure 清空历史 Skill usage。

## 对 SkillFlow 的映射

### 已具备

- `ProjectObservation` 有 tool、projectId、title、observedAt、projectPath。
- 最近项目服务会验证路径是否仍然可用。
- project identity 支持 repository identity 和规范化路径合并。
- usage observation 有稳定 observationId。
- collector 有 root discovery、预算、coverage 和 diagnostics。
- 已补充 Codex live/archive、Claude projects/transcripts、Gemini tmp chat。

### 当前缺口

1. Agent 路径没有统一 registry。
2. OpenCode 缺少 SQLite project session parser。
3. Pi、Qwen、Kimi、WorkBuddy 缺少 project observation parser。
4. project observation parser 没有复用对应 usage parser 的 session state。
5. 没有 parser cache，每次会重新读取全部文件。
6. partial/read failure 的 prune 保护依赖调用方约定。

## 建议实施顺序

### P0

- 新增 `AgentSessionSource` registry。
- 把默认路径、环境变量、递归规则和 parser 名称放入 registry。
- 统一 `projectFromCwd`、`projectFromRepositoryUrl` 和 `normalizeProjectPath`。
- Claude、Codex、Gemini 使用独立 parser。
- parser 返回 `complete`、`partial`、`readFailed`。
- 只有 complete 扫描允许替换旧 project observations。

### P1

先使用 JSON cache，不立即引入 SQLite：

```text
~/.skillflow/usage/v1/cache/
  claude-code.json
  codex.json
  gemini-cli.json
```

每条缓存保存 filePath、size、mtimeMs、inode、parserRevision、projectPath 和 observationIds。文件追加时从 offset 继续，截断或 parser revision 变化时全量读取。cache 写入使用临时文件加 rename。

### P2

为 OpenCode、Kilo、MiniMax Code 和 Devin 分别实现 SQLite parser，只查询明确的 project/session 字段，不用 JSONL 通用扫描器猜测数据库内容。

## 不建议直接引入

Vibe Usage 的远端上传、账户绑定、token bucket、hostname identity、quota API、daemon 和安装流程属于它的 Token Usage 产品边界，不属于 SkillFlow 当前的 Skill invocation usage 和最近项目发现契约。

## 结论

对 SkillFlow 最有价值的是它的边界设计，而不是复制 Token Usage 数据模型：每个 Agent 独立 root resolver，每种 session 独立 parser，项目显示名和稳定身份分离，live/archive/current/legacy 全部发现，使用 stable key 和 parser revision，增量 cache，并在 parser 失败时保护旧状态。
