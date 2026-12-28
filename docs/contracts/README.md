# Contracts

本目录索引外部契约的事实源位置。不要在这里复制 TypeScript 类型正文；契约正文以源码和测试为准。

## Bridge Protocol

| 项 | 位置 |
| --- | --- |
| Protocol version | `packages/shared-types/src/protocol.ts` |
| Request / response types | `packages/shared-types/src/protocol.ts` |
| Protocol parser tests | `packages/shared-types/src/tests/protocol.test.ts` |
| CLI bridge entry | `apps/cli/src/cli.tsx` |
| CLI bridge handlers | `apps/cli/src/bridge-command.ts` |
| Desktop bridge models | `apps/desktop-mac/Sources/DesktopApp/Runtime/Models/BridgeProtocol.swift` |
| Desktop bridge client | `apps/desktop-mac/Sources/DesktopApp/Runtime/Bridge/BridgeClient.swift` |
| Cross-language command fixture | `packages/shared-types/src/fixtures/bridge-command-catalog.json` |
| Desktop catalog tests | `apps/desktop-mac/Tests/SkillFlowDesktopTests/BridgeProtocolCatalogTests.swift` |

Current protocol version: `1.0`.

命令名称唯一来自 `BRIDGE_COMMAND_NAMES` 和跨语言 golden fixture；本文件不复制命令清单。

Bridge changes are external changes. Update parser tests, CLI bridge behavior, desktop bridge models, and release/user docs when changing this surface.

`bootstrap` 返回桌面首屏所需的读取模型：工作流摘要、草稿、项目范围、设置与缓存的卡片补充数据。权威状态 `manifest`、`lockFile` 和诊断报告不进入首屏响应，避免随技能清单规模放大启动负载；需要权威状态或诊断时应使用对应的查询或命令。

`update`、`import-source` 与 `commit-import-source` 成功时会在原有 mutation data 中附带 `workspace`，其结构与 `bootstrap` data 一致。Desktop 应优先应用该快照；仅当旧 helper 或异常响应未返回 `workspace` 时，才回退到独立的 `list` / `doctor` 恢复链路。

`update` 可在 payload 中传入 `reportProgress: true` 并提供非空 `requestId`，选择接收逐 group 进度。helper 在运行期间向 stderr 输出以 `SKILL_FLOW_UPDATE_PROGRESS ` 开头的 JSON 行；stdout 仍然只输出原有的最终 `BridgeResponse`。未选择进度的 bridge 请求及 CLI/TUI 输出不变，protocol version 仍为 `1.0`。

每个进度对象包含 `protocolVersion: "1.0"`、原请求的 `requestId`、`command: "update"`、`sourceId` 和 `phase`。`phase` 为 `checking`、`queued`、`updating`、`completed`、`unchanged` 或 `failed`。`unchanged` 在该 group 的远端及必要完整性检查确认无需更新后发出；`completed` 在该 group 的保护事务完成后发出；`failed` 在该 group 的现有失败/恢复处理返回后发出。通知仅驱动现有卡片状态，不新增 UI 或改变整批操作的去重和提交顺序。

Desktop 按完整行解析 stderr，并校验协议、命令和请求身份；忽略无效或其他请求的消息，同一 group 的终态不会被后续非终态消息覆盖。每次操作独立监听；最终响应、超时或中断沿用现有收尾与恢复路径，清除本次操作遗留的 loading。进度不是新的持久化状态，最终结果仍由原有响应及恢复结果决定。

`scan-local-import-groups` 成功响应只返回 `localScanGroups`。每个 group 的状态为 `local-only`、`version-conflict` 或 `already-managed`，`importChoices` 使用 `sourceChoiceId` 与 `sourcePath` 表示最终本地导入来源；调用方不得回退解析旧 `groups` 卡片或 legacy Agents origin metadata。

Desktop helper execution is always time-bounded. Ordinary commands use 60
seconds, import/add commands use 5 minutes, and managed update scales by the
number of explicitly selected sources at 5 minutes each with a 15-minute
ceiling. Update-all uses the 15-minute ceiling. These budgets are desktop
process behavior and do not change the protocol payload shape.

When adding, removing, or renaming a bridge command:

1. Update `BRIDGE_COMMAND_NAMES` in `packages/shared-types/src/protocol.ts`.
2. Update the golden fixture in `packages/shared-types/src/fixtures/bridge-command-catalog.json`.
3. Update the CLI handler table in `apps/cli/src/bridge-command.ts`.
4. Update `BridgeCommand` in `apps/desktop-mac/Sources/DesktopApp/Runtime/Models/BridgeProtocol.swift`.
5. Update `BridgeCommand.usesExtendedNetworkTimeout` when the command should use the extended desktop helper timeout.
6. Run the TypeScript protocol tests, CLI bridge tests, and Swift bridge catalog tests.

### Model Provider & AI Workflows Bridge Surface

Bridge 1.0 includes the `ai-*` command group (authoritative command names live in `BRIDGE_COMMAND_NAMES` and `bridge-command-catalog.json`) covering Model Provider CRUD, preset/region selection, API key lifecycle (`set`, `clear`, and explicit-only `reveal`), model discovery and selection, connection/model diagnostics, AI feature settings, Private Note drafting (`draft-skill-note`, `draft-group-note`, `fill-missing-group-notes`), Document Translation, and Tag Suggestion.

Non-secret snapshot responses expose only `apiKeyConfigured` and masked `apiKeyHint`; raw keys are never included in snapshots, errors, logs, or portable bundles and are returned only via explicit reveal. Private Note drafting passes the complete, untruncated `SKILL.md` to the active Model Provider and returns `needs-confirmation` instead of silently overwriting an existing non-empty note unless `force: true` is passed. Tag Suggestion returns candidate tags excluding tags already applied to the target Installed Group and never persists tags until explicit user confirmation.

### Portable sync and live local sources

Bridge 1.0 accepts optional `localMode` (`live` or `copy`) for preview, preparation, commit and direct import. Collection restore accepts optional boolean `force`. Relocation takes `sourceId` and `newPath` and returns the refreshed workspace. Reconciliation takes `remoteFiles` and optional boolean `dryRun`. Only a changed apply includes the workspace. Relocation and reconciliation use the extended helper timeout.

The export and reconcile maps contain UTF-8 JSON strings keyed by relative file names. The desktop coordinator owns iCloud Drive access. CLI exchange uses dedicated local directories. A preview performs no writes. An apply archives a local notice before an explicit tombstone removal, retains bindings for unavailable sources and agents, and advances the local baseline only after successful local writes. `preferences.json` carries portable `homeGroupingMode` (`"source"` or `"author"`) and non-secret `aiConfig` (Model Provider endpoints, enabled/custom models, feature model bindings, target language, and AI feature toggles) under strict field allowlists and endpoint URL safety validation. `secrets.json`, `cache/translations/`, `viewPreferences.collapsedAuthorKeys`, private notes, external sources, project state and checkout contents stay local.

## State Files

| 文件 | 用途 |
| --- | --- |
| `sync-state.json` | Device identity, enabled flag, local path overrides, source mappings and confirmed sync baseline. |
| `manifest.json` | User intent: sources, selected skills, enabled targets, display state. |
| `lock.json` | Resolved state: inventory snapshots, projections, source metadata. |
| `preferences.json` | Local preferences, target overrides, desktop-facing settings. |
| `desktop.json` | Local workspace organization: Agent visibility, Group Tags, view preferences (`homeLayout`, `homeGroupingMode`, machine-local `collapsedAuthorKeys`), external candidate dispositions, and private notes (`privateNotesByKey`, with per-note `source: "user" \| "ai"` provenance). |
| `ai.json` | Non-secret Model Provider definitions (strict `http:`/`https:` endpoints without embedded credentials or secret query params), model catalogs, global/per-feature model bindings, target language, and AI feature flags. Validated with strict field allowlists; forbidden secret keys (case-insensitive) are rejected fail-closed. |
| `secrets.json` | Local-only (`0o600`) provider API key storage under `.secrets.lock` using atomic `0o600` writes. Never synced across machines or returned in state snapshots. Malformed JSON or unsupported schema fails closed and backs up the corrupt file to `secrets.json.corrupt.<timestamp>.bak` (`0o600`). |
| `cache/translations/` | Local-only cached Document Translations keyed by SHA-256 content hash and normalized target language; automatically invalidated when source Markdown changes. |
| `recovery/active.json` | Internal compensation journal for one interrupted managed Update or final Import; not authority and never resumed as queued work. |

### Source Private Notes CLI Contract

- Commands: `skill-flow note get <sourceId>`, `skill-flow note set <sourceId> (--text <value> | --text-file <file|->)`, `skill-flow note clear <sourceId>` (all support `--json`; `set` and `clear` support `--dry-run` and `--expected-revision <revision>`).
- Machine-readable metadata: `skill-flow contract --command note --json` (source of truth: `apps/cli/src/command-manifest.ts`).
- Storage & privacy boundary: Private notes are stored locally in `desktop.json` under `privateNotesByKey["source:<sourceId>"]` (4,000 Unicode code point limit, trimmed, shared with macOS Desktop via `.desktop-workspace.lock`). Ordinary listing commands (`list`, `inspect`, `doctor`) omit private notes by default, and `note` operations never mutate `manifest.json`, `lock.json`, `preferences.json`, or target deployments.
- Concurrency protection: `note get` returns a deterministic `revision` (`absent` or `sha256:<hex>`). Passing `--expected-revision <revision>` performs an atomic check-and-set under `.desktop-workspace.lock` and rejects concurrent edits with `NOTE_CONFLICT`.

State compatibility is implemented in `packages/storage` and domain types live in `packages/domain`.

State shape changes are external changes. Add storage/domain tests and migration or normalizer coverage.

`preferences.json` 只持久化当前设置字段；历史 `localImportChoices` 与 `localScanImportChoices` 不属于权威状态，迁移或下一次设置写入时会被丢弃。

The recovery journal has structural and semantic validation and must be
recovered before bootstrap prunes missing checkouts. It records source kind,
checkout/source ownership, and target IDs. Recovery re-detects current target
roots and validates the entire authority snapshot and every path before any
fingerprint, cleanup, or restore. Invalid structure returns
`RECOVERY_JOURNAL_INVALID`; invalid path ownership returns
`RECOVERY_PATH_OWNERSHIP_INVALID`. Neither supplies filesystem paths to cleanup
logic. Migration under the schema-independent mutation lock recovers current
V2 state first, rejects V1 plus an active journal, and leaves dry-run read-only.

External sources use `ownership: "external"` in manifest/lock state. Their
paths are observation-only: they cannot receive target bindings, managed
updates, or repair operations. `external-update` requires
`confirmExternalUpdate: true` and runs only a locally configured executable
delegate.
