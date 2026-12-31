# Product

Skill Flow 用来把分散在不同来源的 AI agent skills 管理成可检查、可选择、可部署、可更新的 workflow group。

## 定位

用户导入一个 source，Skill Flow 解析其中的 skills，记录用户想启用的内容，再把选中的 skills 投影到多个 agent target。

目标不是替代 agent 本身，也不是成为通用插件市场；目标是管理本地技能来源、选择状态、部署结果和漂移修复。

## 目标用户

- 同时使用多个 coding agent 的开发者。
- 维护多组技能仓库、团队 skill pack 或本地 skill 集合的人。
- 需要在 CLI、桌面端和自动化脚本中复用同一份 skill 状态的人。

## 核心场景

1. 从本地目录、GitHub/Git URL、GitHub tree URL 或 skills.sh 导入 source。
2. 查看 source 下解析出的 skill group 和 leaf。
3. 选择要启用的 skills 和 agent targets。
4. 将选择状态应用到 Claude Code、Codex、Cursor、Gemini CLI、Copilot 等 target。
5. 更新 source 后检查新增、删除、漂移和投影状态。
6. 通过 `doctor`、`repair-source`、`repair-state`、`repair-targets` 修复状态或部署输出。
7. 桌面端通过 bridge protocol 复用 CLI runtime。

## 当前能力边界

- Source 是权威输入，默认状态根是 `~/.skillflow/`。
- `manifest.json` 记录用户期望状态。
- `lock.json` 记录解析结果、source snapshot 和部署投影。
- Target 目录是生成输出，不是事实源。
- macOS 桌面端依赖 CLI bridge 协议，不另建第二套状态模型。
- Managed update 只读写 `~/.skillflow/source/<kind>/<sourceId>` 的规范 checkout；lock 路径不匹配或 checkout 路径链包含符号链接时拒绝更新。
- 桌面端更新始终有界：每个明确选择的 source 预算 5 分钟，总上限 15 分钟；全部更新使用 15 分钟。

## 缓存维护

- `doctor --cache` 仅预览，不运行全局 Doctor 的状态维护。`--readonly` 禁止确认，`--project` 不接受缓存操作。预览不联网、不初始化状态，也不创建工作目录。
- 桌面端「清理缓存」和 CLI 共用预览。Bridge 分别使用 `preview-cache` 和 `clear-cache`。旧版 helper 不支持时提示用户，不回退到普通 Doctor。
- 清理仅接受完整预览的摘要和类别。CLI 需要 `--confirm <digest> --yes`，可用 `--only metadata`、`--only results` 或 `--only work` 限定范围。执行前重验，计划变化时重新预览。
- 仅处理可重建的目录元数据、已失效的检查结果和确认过期且原进程已退出的专用工作区。保留正式来源、仍有引用的路径、Git 对象以及无法确认归属的历史目录。显示的字节数为估算值。
- 升级后首次成功加载工作区时，桌面端在后台检查旧目录。仅当有需要人工核对的历史目录时提示一次。关闭后仍可从设置查看。扫描失败不能视为没有残留。
- `update --dry-run` 使用系统临时目录，预览失败也不在正式来源下留下检查副本。

## 非目标

- 不从 agent target 目录反向重建完整权威状态。
- 不把 cache 当作不可丢失数据。
- 不为仓库内部调用保留兼容层；内部结构可以随版本直接演进。

## 发布面

以下变化属于外部可见变更，必须同步测试和必要文档：

- CLI 命令和输出语义。
- `manifest.json`、`lock.json`、`preferences.json` 格式。
- bridge protocol request/response。
- desktop bridge payload 或打包产物行为。
- README、release notes 中承诺的用户流程。
