# GitHub Release 发布流程

本文面向接手发布任务的 Agent。按顺序执行；任何一步失败，先停下报告失败命令和输出，不要跳步发布。

## 0. 发布边界

- GitHub Release 版本号来自 `apps/cli/package.json` 的 `version`，tag 固定为 `v<version>`。
- **版本号递增权限（强制）**：在 SemVer（`MAJOR.MINOR.PATCH`）中，Agent 默认最多只能自行递增最后一位（`PATCH`）；凡涉及前两位（`MAJOR` 或 `MINOR`）的递增，**必须先向用户确认**目标版本号，未经明确同意不得自行修改前两位。
- Release notes 固定读取 `releases/RELEASE_v<version>.md`。
- 桌面产物固定输出到 `dist/desktop-mac/`。
- CLI npm 包用仓库发布脚本发布，不要在 `apps/cli` 里直接执行 `npm publish`。

## 1. 发布前检查

```bash
git status --short
git branch --show-current
gh auth status
npm whoami
```

要求：

- 工作树只包含本次发布相关改动。
- 当前分支是准备发布的分支，且最终发布 commit 会先 push 到 GitHub。
- `gh` 已登录并有 `VintLin/skill-flow` Release 权限。
- 需要发布 CLI 到 npm 时，`npm whoami` 必须成功。

## 2. 同步版本号

先按第 0 节规则确认目标版本号（默认仅递增 `PATCH` 位；如需递增 `MAJOR` 或 `MINOR` 位，必须先获得用户明确确认），再同步修改这些文件里的版本号：

- `apps/cli/package.json`
- `packages/*/package.json`
- `apps/cli/package.json` 内部 `@skill-flow/*` 依赖版本
- `package-lock.json`
- `apps/cli/src/tests/release-metadata.test.ts` 中的目标版本和 release note 路径

验证：

```bash
rg -n '"version": "|"@skill-flow/' apps packages package-lock.json
```

要求：本次发布相关的 `skill-flow` 和 `@skill-flow/*` 版本都指向同一个目标版本。

## 3. 写发布记录

更新：

- `CHANGELOG.md`
- `releases/RELEASE_v<version>.md`

Release note 至少包含：

- `Summary`
- `Highlights`
- `User-visible changes`
- `Release Artifacts`
- `Verification`

桌面 GitHub Release 资产列表固定为：

```text
Skill-Flow-arm64.dmg
Skill-Flow-arm64.zip
Skill-Flow-x86_64.dmg
Skill-Flow-x86_64.zip
Skill-Flow-universal.dmg
Skill-Flow-universal.zip
sha256.txt
```

## 4. 验证源码

最小完整发布检查：

```bash
npm run build
npm test
npm run verify:invariants
npm run test:desktop
bash scripts/testing/smoke-desktop-updater.sh
```

说明：

- `npm run test:desktop` 会以 `-Xswiftc -warnings-as-errors` 执行 `apps/desktop-mac` 的 `swift test`，与 GitHub CI 保持一致。
- 也可以用 `npm run check` 串行执行前四条，但真正发布前以上五项都必须通过。
- 如需快速本地排查桌面 bridge 协议（注意 `protocolVersion` 必须为 `"1.0"`），可执行：

```bash
node apps/cli/dist/desktop-bridge.js --json --request '{"protocolVersion":"1.0","requestId":"diag-1","command":"list","payload":{}}'
```

## 5. 提交并推送发布 commit

```bash
git status --short
git diff --stat
git add <本次发布相关文件>
git diff --cached --stat
git commit -m "chore: release v<version>"
git push origin HEAD
```

提交前确认 `git diff --cached` 没有无关文件，尤其不要把 `dist/`、本地缓存、临时打包目录加进去。

推送后先确认该发布 commit 的 GitHub Actions CI 状态为绿色再继续打 tag / 发布 Release：

```bash
gh run list --commit "$(git rev-parse HEAD)" --workflow ci.yml --limit 1
```

## 6. 签名、公证与生成桌面产物

正式发布使用 Developer ID Application。三种安装包分别保留 `com.skillflow.desktop.arm64`、`com.skillflow.desktop.x86_64`、`com.skillflow.desktop.universal`。更新器优先按安装包 ID 选择同架构 ZIP 和 DMG，Universal 安装在 Apple Silicon 上仍使用 Universal。

### 6.1 本地配置

在钥匙串访问中安装 Developer ID Application 证书及对应私钥。将以下占位符替换为自己的签名身份和团队 ID。首次运行 `store-credentials` 时按提示输入 Apple 账号的 App 专用密码。凭据只存钥匙串，禁止写入仓库或发布日志。

```bash
security find-identity -v -p codesigning
export SKILLFLOW_SIGNING_IDENTITY='Developer ID Application: <组织名称> (<Team ID>)'
export SKILLFLOW_TEAM_ID='<Team ID>'
export SKILLFLOW_NOTARY_PROFILE='skillflow-release'
xcrun notarytool store-credentials "$SKILLFLOW_NOTARY_PROFILE" \
  --apple-id '<Apple ID>' --team-id "$SKILLFLOW_TEAM_ID"
```

后续只需设置上述环境变量。使用自定义钥匙串时，给 `store-credentials` 追加 `--keychain <路径>` 并设置 `SKILLFLOW_NOTARY_KEYCHAIN` 为相同路径。构建机需要能执行两种架构的 Node，Apple Silicon 上需具备 Rosetta。

### 6.2 生成与回验

```bash
scripts/release/release-github.sh all
dir=dist/desktop-mac/universal
scripts/release/validate-mac-artifacts.sh "$dir/Skill Flow.app" arm64,x86_64 \
  --require-signed --zip "$dir/Skill-Flow-universal.zip" --dmg "$dir/Skill-Flow-universal.dmg"
cat dist/desktop-mac/sha256.txt
```

- 三个构建入口 `package-desktop-mac.sh`、`build-desktop-mac.sh`、`release-github.sh` 均接受 `--sign-identity <身份>` 和 `--notary-profile <配置名>`，优先于环境变量。后两个脚本将选项放在架构和可选输出目录之后。
- 脚本清理扩展属性，先重签内嵌 Mach-O，再签外层 App，启用 Hardened Runtime 与时间戳。Node 只允许 JIT 和未签名可执行内存。App 不启用沙盒，两者均禁止调试权限。签名后逐架构验证并运行 Node、npm、npx 和 desktop-bridge 探针。
- App 通过临时 ZIP 提交公证。仅在 Apple 返回 `Accepted` 后装订票据并验证 Gatekeeper。最终 ZIP 与 DMG 都取自已装订的 App。DMG 单独签名、公证和装订。解压 ZIP、只读挂载 DMG 后核对内含 App 与原构建一致，最后生成校验和。
- 验证脚本默认 `--mode auto`，也支持 `--mode adhoc` 和 `--mode signed`。`--require-signed` 强制使用签名模式。显式设置 `SKILLFLOW_TEAM_ID` 可锁定预期团队。

### 6.3 无证书开发与诊断

```bash
scripts/release/release-github.sh all --adhoc
bash scripts/release/test-mac-packaging.sh
```

无身份时默认 ad hoc。`--dev` 默认忽略环境中的签名身份，`--adhoc` 明确禁用 Developer ID 和公证。ad hoc 保留稳定的 designated requirement，适用于开发与 PR 验证，首次安装仍可能需要手动确认。提供身份但未配置公证或传入 `--skip-notarize` 时仅签名，可用 `--mode signed --skip-notary-check` 本地排查。上述产物无法通过正式发布门禁。

## 7. 发布 GitHub Release

### 7.1 GitHub Actions

在 `macos-release` 环境配置下列 Secrets，并限制可部署的受信任引用和审批人。签名前确认 tag 指向已通过 CI 的发布提交。

| Secret | 内容 |
| --- | --- |
| `MAC_CERTIFICATE_BASE64` | Developer ID Application 身份导出的加密 .p12 的 Base64 |
| `MAC_CERTIFICATE_PASSWORD` | .p12 导出密码 |
| `SKILLFLOW_SIGNING_IDENTITY` | 签名身份全名或证书指纹 |
| `APPLE_TEAM_ID` | 预期签名团队 ID |
| `APPLE_ID` | 公证账号 |
| `APPLE_APP_SPECIFIC_PASSWORD` | 公证账号的 App 专用密码 |

推送 `v*` tag 会触发 `.github/workflows/release-desktop-mac.yml`。手动运行时填写已存在的 tag，工作流会检出该 tag 并核对版本和发布记录。macOS 15 runner 临时导入身份并配置公证，构建完成或失败都会清理钥匙串。发布前再次检查全部产物。PR 的 `ci.yml` 不使用这些凭据。自动发布成功后无需再执行本地发布。

### 7.2 本地发布

已完成第 6 步时复用产物，否则省略 `--skip-build` 并设置好签名与公证环境变量。

```bash
scripts/release/publish-github-release.sh --skip-build
```

无论是否跳过构建，脚本都会在调用 GitHub 前检查三种生产 Bundle ID、版本、团队、签名、公证、ZIP、DMG 和总校验清单。保留各架构的原始 App 供回验。只有明确传入 `--allow-adhoc` 才允许发布 ad hoc 测试包，此选项会实际上传，正式发布禁用。

脚本使用 CLI 版本和对应发布记录。如 Release 已存在会更新说明并覆盖资产，否则以当前 `HEAD` 创建 Release。

发布后验证：

```bash
gh release view v<version> --repo VintLin/skill-flow --json tagName,name,url,isDraft,isPrerelease,assets
```

要求：

- `tagName` 是 `v<version>`。
- `isDraft` 和 `isPrerelease` 符合本次发布要求。
- 7 个资产都存在：三份 `.dmg`、三份 `.zip`、一份 `sha256.txt`。

## 8. 发布 CLI npm 包

仅当本次版本需要同步 npm 时执行：

```bash
npm run -w skill-flow publish:release -- --access public
```

验证：

```bash
npm view skill-flow@<version> version
npm view skill-flow@<version> dist.tarball
```

不要使用：

```bash
cd apps/cli && npm publish
```

该路径会被仓库 guard 拒绝，因为发布前需要生成只包含外部依赖的 staged package。

## 9. 最终检查

```bash
git status --short
gh release view v<version> --repo VintLin/skill-flow --json url,assets
npm view skill-flow@<version> version
```

最终回复必须包含：

- 发布版本和 GitHub Release URL。
- 已上传资产数量。
- npm 是否发布；如果未发布，说明原因。
- 实际执行过的验证命令。
- 任何失败、重试或保留的本地未提交文件。
