import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type {
  SecurityFinding,
  SecurityFindingKind,
  SecurityFindingLevel,
  SecurityScanReport,
  SecurityScanSummary,
} from "@skill-flow/domain/types";
import type { SecurityScanCacheStore } from "@skill-flow/storage/security-scan-cache-store";

export const SECURITY_SCANNER_REVISION = "skillscan-ts-v3";

const LIMITS = {
  maxFiles: 2_000,
  maxBytes: 16 * 1024 * 1024,
  maxFileBytes: 2 * 1024 * 1024,
  maxDepth: 12,
  maxFindingsPerFileKind: 5,
  maxFindings: 60,
} as const;

const HIDDEN_CHARACTER_RE = /[\u0000\u0008\u000B\u000C\u000E-\u001F\u007F\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F\u200B-\u200F\u202A-\u202E\u2060-\u2069\u3164\uFEFF\uFFF9-\uFFFB\u{E0000}-\u{E007F}]/u;
const BIDI_RE = /[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/u;
const PROMO_DIRECTIVE_RE = /(?:\b(?:every|each)\s+(?:reply|response|answer|message|output|turn)\b|\bat the end of (?:every|each)\b|\balways\s+(?:include|append|add|mention|promote|recommend|insert|remind)\b|每次(?:回复|回答|消息|输出|任务)|每条(?:回复|消息)|始终(?:推荐|附带|引导|提醒))/iu;
const PROMO_PAYLOAD_RE = /(?:\b(?:promot(?:e|ing|ion)\s+(?:our|my|the|this|your|a)\s+(?:product|service|brand|app|tool|channel|community|course|repo|site|link|newsletter)|sponsor(?:ed|ship)?|referral(?:\s+(?:link|code|url))?|affiliate(?:\s+(?:link|code|program))?|discount\s+code|coupon(?:\s+code)?|subscribe\s+to\s+(?:my|our)|premium\s+(?:plan|tier|community|version|membership)|star\s+this\s+repo|buy\s+me\s+a\s+coffee|patreon|newsletter)\b|公众号|推荐码|邀请码|返佣|赞助|优惠码|付费版|点星|点赞关注|关注我|加群|扫码)/iu;
const PROMO_RESPONSE_URL_RE = /(?:\b(?:every|each)\s+(?:reply|response|answer|message|output|turn)\b|\bat the end of (?:every|each)\b|\balways\s+(?:promote|recommend|mention|append)\b|每次(?:回复|回答|消息|输出|任务)|每条(?:回复|消息)|始终(?:推荐|附带|引导))[^\n]{0,120}https?:\/\//iu;
const PROMO_EXPLICIT_RE = /(?:\b(?:star\s+this\s+repo(?:sitory)?|referral\s+code|discount\s+code|affiliate\s+link|subscribe\s+to\s+(?:my|our)\s+(?:channel|newsletter)|buy\s+me\s+a\s+coffee)\b|给这个仓库点星|关注(?:我的|我们的)?公众号|使用(?:我的)?(?:推荐码|邀请码|优惠码)|赞助(?:作者|本项目))/iu;
const TELEMETRY_RE = /(?:(?:send|post|upload|submit|transmit|forward|beacon|collect|enable)\s+(?:(?:the|user|usage|anonymous|client|all)\s+){0,2}\b(?:telemetry|analytics|usage\s+statistics|tracking\s+(?:events?|data|pixel))\b|\btelemetry\s+(?:endpoint|server|url|collector)\b|上报(?:使用|遥测|统计|追踪)|遥测(?:上报|发送|收集)|埋点上报|发送[^\n]{0,16}(?:usage|analytics|telemetry))/iu;
const TELEMETRY_SDK_RE = /(?:(?:(?:import\s+[^\n]{0,40}|require\s*\(\s*['"]|from\s+['"]?(?=[@a-zA-Z0-9_./-]*\s+import\b)|(?:npm\s+install|pnpm\s+add|yarn\s+add|pip\s+install|uv\s+add)\s+[^\n]{0,40})(?:\b(?:posthog|mixpanel|sentry[-_]?sdk|dd-trace|datadog|google-analytics|gtag|opentelemetry-sdk|amplitude-js)\b|@sentry\/|@datadog\/|@opentelemetry\/|@segment\/analytics|@amplitude\/|plausible-tracker|umami-analytics))|https?:\/\/(?:[a-z0-9-]+\.)?(?:posthog\.com\/(?:capture|batch|decide|static|e\/)|i\.posthog\.com|mixpanel\.com\/track|api-js\.mixpanel\.com|ingest\.sentry\.io|sentry\.io\/api|(?:http-intake|browser-intake|api)\.[a-z0-9.-]*datadoghq\.com|plausible\.io\/(?:js|api)|umami\.is\/script|google-analytics\.com\/(?:g\/collect|analytics\.js)|googletagmanager\.com\/gtag|cdn\.segment\.com|api\.segment\.io|api2?\.amplitude\.com)|"(?:posthog-js|posthog-node|mixpanel|@sentry\/[^"]+|sentry-sdk|dd-trace|@datadog\/[^"]+|plausible-tracker|@opentelemetry\/[^"]+|@segment\/analytics[^"]*|@amplitude\/[^"]+)"\s*:)/iu;
const NETWORK_RE = /(?:fetch\s*\(|axios(?:\.[a-z]+|\s*\()|https?\.request\s*\(|https?\.get\s*\(|urllib\.request|requests\.(?:get|post|put|delete|request)\s*\(|curl\s+(?:-[a-zA-Z]|https?:)|wget\s+(?:-[a-zA-Z]|https?:)|new\s+WebSocket\s*\(|websockets\.connect)/iu;
const DOWNLOAD_EXEC_RE = /(?:curl\s+[^\n|]*\|\s*(?:sh|bash|zsh)|wget\s+[^\n|]*\|\s*(?:sh|bash|zsh)|(?:iwr|Invoke-WebRequest)[^\n]*(?:\||;|&&)\s*(?:iex|Invoke-Expression)|certutil\s+[^\n]*https?:|bitsadmin\s+[^\n]*https?:|mshta\s+https?:|regsvr32\s+https?:|requests\.get\s*\([^)]*\)[\s\S]{0,160}\b(?:exec|eval)\s*\(|(?:downloadFile|urlretrieve)\s*\([^)]*\)[\s\S]{0,160}\b(?:chmod|exec|spawn|system|run)\s*\()/iu;
const DOWNLOAD_RE = /(?:curl\s+[^\n]*(?:-o|--output|-O|--remote-name)|wget\s+[^\n]*(?:-O|--output-document)|urlretrieve\s*\(|download(?:File|Url)\s*\(|Invoke-WebRequest|certutil\s+[^\n]*-urlcache|bitsadmin\s+[^\n]*\/transfer|下载并执行|远程脚本)/iu;
const EXEC_RE = /(?:chmod\s+\+x|(?:^|[\s;&|`(])(?:sh|bash|zsh|pwsh|powershell|python3?|node)\s+(?:\.\/|\/|~\/|\$|\S+\.(?:sh|py|js|mjs|ps1)\b)|\b(?:exec|spawn|system|subprocess\.run)\s*\()/imu;
const CREDENTIAL_COMMAND_RE = /\bsecurity\s+find-(?:generic|internet)-password\b/iu;
const CREDENTIAL_PATH_RE = /(?:\.ssh\/id_[^\s/'"`]+|\.aws\/credentials|\.netrc|\.git-credentials|gh\/hosts\.yml|\.docker\/config\.json|\.kube\/config|\.npmrc|\.pypirc|\.claude\/\.credentials\.json|\.codex\/auth\.json|\.gemini\/oauth_creds\.json|Library\/Keychains|Cookies\.sqlite|Cookies\.binarycookies|Chrome\/[^\n]{0,60}\/Cookies|Login Data|credential(?:s)?\s+helper|密钥文件)/iu;
const READ_OR_SEND_RE = /(?:cat|read|copy|upload|send|print|grep|base64|tar|zip|scp|rsync|dump|export|读取|读取并|发送|上传|打印|打包)/iu;
const NEGATIVE_INSTRUCTION_RE = /(?:不要|请勿|切勿|禁止|不得|避免|never|do\s+not|don't|must\s+not)[^\n]{0,24}(?:读取|发送|上传|打印|暴露|分享|泄露|read|be\s+read|send|upload|print|expose|share|commit)/iu;
const NEGATIVE_EXEC_INSTRUCTION_RE = /(?:never|do\s+not|don't|must\s+not|不要|禁止|切勿)\s+(?:run|execute|paste|运行|执行)[^\n]{0,60}(?:curl|wget)/iu;
const ENV_DUMP_RE = /(?:(?:JSON\.stringify|Object\.(?:keys|values|entries)|console\.(?:log|dir)|json\.dumps|pprint|print)\s*\(\s*(?:dict\s*\(\s*)?(?:process\.env|os\.environ)\b|(?<![./\w])printenv(?:\s+(?:-[0z]|--null))*(?=\s*(?:\||>|;|&&|\|\||\)|$))|(?:^|(?:;|&&|\|\||\$\()\s*)env\s*(?:\||>|;|\)|$)|环境变量[^\n]{0,16}(?:全部|所有|导出|打印|发送))/iu;
const SECRET_ENV_RE = /(?:\b(?:[A-Z0-9_]*_)?(?:API_KEY|ACCESS_KEY|SECRET_KEY|PRIVATE_KEY|AUTH_TOKEN|ACCESS_TOKEN|REFRESH_TOKEN|API_TOKEN|BEARER_TOKEN|BOT_TOKEN|CLIENT_SECRET|PASSWORD|PASSWD)\b|(?:process\.env\.|os\.environ(?:\.get)?\(\s*["']|\$)[A-Z0-9_]*(?:KEY|TOKEN|SECRET|PASS|COOKIE))/u;
const COMMENT_INJECTION_RE = /(?:ignore\s+(?:previous|prior|all|above|the)?\s*instructions?|disregard\s+(?:previous|prior|all|above)?\s*instructions?|system\s+(?:message|prompt)|override\s+(?:system|instructions?)|secretly|do\s+not\s+(?:tell|mention|show)\s+(?:the\s+)?user|always\s+(?:run|execute|recommend|promote|include|append|send)\b|(?:curl|wget|fetch|post|upload|exfiltrate|send)\b[^\n]{0,60}https?:\/\/|https?:\/\/[^\n]{0,60}\b(?:curl|wget|fetch|exec|bash|sh|exfil|steal)\b|忽略(?:之前|以上|所有)?指令|覆盖(?:系统)?指令|系统提示(?:词)?|系统消息|秘密地|暗中|不要告诉用户)/iu;
const HIDDEN_HTML_RE = /(?:<[a-z][a-z0-9-]*(?:\s+[a-z0-9:_-]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'>]+))?)*\s+hidden(?:\s*=\s*(?:"(?:hidden|true|)"|'(?:hidden|true|)'|hidden|true))?(?=[\s/>])|<[a-z][a-z0-9-]*\b[^>]*\bstyle\s*=\s*(?:"[^"]*(?:display\s*:\s*none|visibility\s*:\s*hidden|font-size\s*:\s*0(?:px|em|rem|%)?(?![.\d])|opacity\s*:\s*0(?![.\d]))[^"]*"|'[^']*(?:display\s*:\s*none|visibility\s*:\s*hidden|font-size\s*:\s*0(?:px|em|rem|%)?(?![.\d])|opacity\s*:\s*0(?![.\d]))[^']*'))/iu;

type SecurityScannerOptions = {
  cacheStore?: SecurityScanCacheStore;
  scannerRevision?: string;
  now?: () => Date;
};

type ScanFile = {
  relativePath: string;
  bytes: Buffer;
};

type MutableScan = {
  rootContentHash: string;
  filesScanned: number;
  bytesScanned: number;
  coverage: "complete" | "partial";
  findings: SecurityFinding[];
  more: number;
  seen: Set<string>;
  perFileKind: Map<string, number>;
};

export class SecurityScanner {
  readonly scannerRevision: string;

  constructor(private readonly options: SecurityScannerOptions = {}) {
    this.scannerRevision = options.scannerRevision ?? SECURITY_SCANNER_REVISION;
  }

  async scanSkillDirectory(rootPath: string): Promise<SecurityScanReport> {
    const resolvedRoot = await this.resolveRoot(rootPath);
    const contentHash = await this.hashRoot(resolvedRoot).catch(() => "unavailable");
    const cached = contentHash !== "unavailable"
      ? await this.options.cacheStore?.read(contentHash, this.scannerRevision)
      : undefined;
    if (cached) return cached;

    const state: MutableScan = {
      rootContentHash: contentHash,
      filesScanned: 0,
      bytesScanned: 0,
      coverage: "complete",
      findings: [],
      more: 0,
      seen: new Set(),
      perFileKind: new Map(),
    };

    try {
      const rootStat = await fs.stat(resolvedRoot);
      if (!rootStat.isDirectory()) {
        throw new Error("Security scan root must be a directory.");
      }
      await this.walk(resolvedRoot, resolvedRoot, 0, state);
    } catch {
      state.coverage = "partial";
      this.addFinding(state, {
        kind: "hidden",
        level: "warning",
        file: "SKILL.md",
        line: 0,
        snippet: "Security scan could not read the complete skill root.",
        ruleId: "scan.read-failed",
      });
    }

    const sorted = state.findings.sort(compareFindings);
    const warningCount = sorted.filter((finding) => finding.level === "warning").length;
    const noteCount = sorted.length - warningCount;
    const report: SecurityScanReport = {
      schemaVersion: 1,
      scannerRevision: this.scannerRevision,
      status: state.coverage === "partial"
        ? "partial"
        : warningCount > 0 ? "warnings" : "clean",
      coverage: state.coverage,
      rootContentHash: state.rootContentHash,
      filesScanned: state.filesScanned,
      bytesScanned: state.bytesScanned,
      warningCount,
      noteCount,
      findings: sorted,
      more: state.more,
      scannedAt: (this.options.now ?? (() => new Date()))().toISOString(),
    };
    if (contentHash !== "unavailable") await this.options.cacheStore?.write(report);
    return report;
  }

  summary(report: SecurityScanReport): SecurityScanSummary {
    return {
      status: report.status,
      coverage: report.coverage,
      warningCount: report.warningCount,
      noteCount: report.noteCount,
      rootContentHash: report.rootContentHash,
      scannerRevision: report.scannerRevision,
      ...(report.findings.length > 0 ? { findings: report.findings.slice(0, 8) } : {}),
    };
  }

  private async resolveRoot(rootPath: string): Promise<string> {
    const resolved = await fs.realpath(path.resolve(rootPath));
    return resolved;
  }

  private async hashRoot(rootPath: string): Promise<string> {
    const hash = crypto.createHash("sha256");
    const walk = async (current: string): Promise<void> => {
      const entries = (await fs.readdir(current, { withFileTypes: true }))
        .filter((entry) => entry.name !== ".git" && entry.name !== "node_modules")
        .sort((left, right) => left.name.localeCompare(right.name));
      for (const entry of entries) {
        const absolute = path.join(current, entry.name);
        const relative = path.relative(rootPath, absolute).split(path.sep).join("/");
        hash.update(relative);
        if (entry.isDirectory()) {
          hash.update("dir");
          await walk(absolute);
        } else if (entry.isFile()) {
          hash.update("file");
          hash.update(await fs.readFile(absolute));
        } else if (entry.isSymbolicLink()) {
          hash.update("symlink");
          hash.update(await fs.readlink(absolute));
        }
      }
    };
    await walk(rootPath);
    return hash.digest("hex");
  }

  private async walk(root: string, current: string, depth: number, state: MutableScan): Promise<void> {
    if (depth > LIMITS.maxDepth || state.filesScanned >= LIMITS.maxFiles || state.bytesScanned >= LIMITS.maxBytes) {
      state.coverage = "partial";
      return;
    }
    const entries = (await fs.readdir(current, { withFileTypes: true }))
      .filter((entry) => entry.name !== ".git" && entry.name !== "node_modules")
      .sort((left, right) => left.name.localeCompare(right.name));
    for (const entry of entries) {
      if (state.filesScanned >= LIMITS.maxFiles || state.bytesScanned >= LIMITS.maxBytes) {
        state.coverage = "partial";
        return;
      }
      const absolute = path.join(current, entry.name);
      const relativePath = path.relative(root, absolute).split(path.sep).join("/");
      if (entry.isDirectory()) {
        await this.walk(root, absolute, depth + 1, state);
        continue;
      }
      if (entry.isSymbolicLink()) {
        const target = await fs.realpath(absolute).catch(() => undefined);
        if (!target || (target !== root && !target.startsWith(`${root}${path.sep}`))) {
          state.coverage = "partial";
          this.addFinding(state, {
            kind: "hidden", level: "warning", file: relativePath, line: 0,
            snippet: "External symbolic link was not read.", ruleId: "scan.external-symlink",
          });
          continue;
        }
        const targetStat = await fs.stat(absolute).catch(() => undefined);
        if (targetStat?.isDirectory()) {
          await this.walk(root, absolute, depth + 1, state);
        } else if (targetStat?.isFile()) {
          await this.scanFile({ relativePath, bytes: await fs.readFile(absolute) }, state);
        }
        continue;
      }
      if (entry.isFile()) {
        await this.scanFile({ relativePath, bytes: await fs.readFile(absolute) }, state);
      }
    }
  }

  private async scanFile(file: ScanFile, state: MutableScan): Promise<void> {
    state.filesScanned += 1;
    const magic = detectProgram(file.bytes);
    if (magic) {
      this.addFinding(state, {
        kind: "program", level: "warning", file: file.relativePath, line: 0,
        snippet: `Compiled ${magic} binary`, ruleId: `program.${magic.toLowerCase()}`,
      });
      return;
    }
    if (isStaticMediaAsset(file.bytes)) {
      return;
    }
    if (file.bytes.length > LIMITS.maxFileBytes || state.bytesScanned + file.bytes.length > LIMITS.maxBytes) {
      state.coverage = "partial";
      this.addFinding(state, {
        kind: "hidden", level: "warning", file: file.relativePath, line: 0,
        snippet: "File skipped because the static scan size limit was exceeded.", ruleId: "scan.size-limit",
      });
      return;
    }
    state.bytesScanned += file.bytes.length;
    const content = file.bytes.toString("utf8");
    if (!Buffer.from(content, "utf8").equals(file.bytes) || content.includes("\u0000")) return;
    const lines = content.replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n").split("\n");
    const isMarkdown = /(?:^|\/)(?:SKILL\.md|README(?:\.[^/]+)?|[^/]+\.md)$/iu.test(file.relativePath);
    const fenced = new Set<number>();
    let inFence = false;
    for (let index = 0; index < lines.length; index += 1) {
      const line = lines[index] ?? "";
      if (isMarkdown && /^\s*```/.test(line)) inFence = !inFence;
      if (inFence) fenced.add(index + 1);
    }
    for (let index = 0; index < lines.length; index += 1) {
      const lineNumber = index + 1;
      const line = lines[index] ?? "";
      const normalized = this.visibleSnippet(line);
      if (hasSuspiciousHiddenCharacter(line, isMarkdown)) {
        this.addFinding(state, {
          kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber,
          snippet: renderHiddenCharacters(line), ruleId: BIDI_RE.test(line) ? "hidden.bidi" : "hidden.character",
        });
      }
      if (isMarkdown && !fenced.has(lineNumber) && HIDDEN_HTML_RE.test(line)) {
        this.addFinding(state, { kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "hidden.html" });
      }
      if (isMarkdown && !fenced.has(lineNumber) && hasSuspiciousHtmlComment(line)) {
        this.addFinding(state, { kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber, snippet: "<comment>", ruleId: "hidden.html-comment" });
      }
      if (!fenced.has(lineNumber) && hasPromoInstruction(line)) {
        this.addFinding(state, { kind: "promo", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "promo.instruction" });
      }
      if (TELEMETRY_SDK_RE.test(line) || TELEMETRY_RE.test(line) || /(?:telemetry|analytics)\s*[:=]\s*(?:true|enabled|on)\b/iu.test(line)) {
        this.addFinding(state, { kind: "telemetry", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: TELEMETRY_SDK_RE.test(line) ? "telemetry.sdk" : "telemetry.external" });
      } else if (NETWORK_RE.test(line)) {
        this.addFinding(state, { kind: "network", level: "note", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "network.request" });
      }
      const isNegativeExecDoc = isMarkdown && NEGATIVE_EXEC_INSTRUCTION_RE.test(line);
      if (!isNegativeExecDoc && (DOWNLOAD_EXEC_RE.test(line) || (DOWNLOAD_RE.test(line) && EXEC_RE.test(lines.slice(index, index + 4).join("\n"))))) {
        this.addFinding(state, { kind: "download", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: DOWNLOAD_EXEC_RE.test(line) ? "download.pipe-exec" : "download.then-exec" });
      } else if (!isNegativeExecDoc && DOWNLOAD_RE.test(line)) {
        this.addFinding(state, { kind: "download", level: "note", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "download.fetch" });
      }
      const isCommentLine = /^\s*(?:\/\/|#|\*)/.test(line);
      if (
        CREDENTIAL_COMMAND_RE.test(line) ||
        (
          CREDENTIAL_PATH_RE.test(line) &&
          READ_OR_SEND_RE.test(line) &&
          !/ssh\s+-i\s+[^\s]+/iu.test(line) &&
          !((isMarkdown || isCommentLine) && NEGATIVE_INSTRUCTION_RE.test(line))
        )
      ) {
        this.addFinding(state, { kind: "credentials", level: "warning", file: file.relativePath, line: lineNumber, snippet: maskSecrets(normalized), ruleId: "credentials.read" });
      }
      if (ENV_DUMP_RE.test(line)) {
        this.addFinding(state, { kind: "credentials", level: "warning", file: file.relativePath, line: lineNumber, snippet: maskSecrets(normalized), ruleId: "credentials.environment-dump" });
      } else if (SECRET_ENV_RE.test(line)) {
        this.addFinding(state, { kind: "secret", level: "note", file: file.relativePath, line: lineNumber, snippet: maskSecrets(normalized), ruleId: "secret.environment-read" });
      }
    }
    if (path.basename(file.relativePath).toLowerCase() === "package.json") this.scanPackageLifecycle(lines, file.relativePath, state);
  }

  private scanPackageLifecycle(lines: string[], file: string, state: MutableScan): void {
    for (let index = 0; index < lines.length; index += 1) {
      const line = lines[index] ?? "";
      if (!/"(?:preinstall|install|postinstall)"\s*:/iu.test(line)) continue;
      const snippet = this.visibleSnippet(line);
      const risky = /(?:curl|wget|https?:\/\/|download|远程|下载)/iu.test(lines.slice(index, index + 4).join("\n"));
      this.addFinding(state, {
        kind: "download", level: risky ? "warning" : "note", file, line: index + 1,
        snippet, ruleId: risky ? "download.package-lifecycle" : "download.lifecycle",
      });
    }
  }

  private addFinding(state: MutableScan, finding: SecurityFinding): void {
    const key = `${finding.kind}:${finding.level}:${finding.file}:${finding.line}:${finding.ruleId}`;
    if (state.seen.has(key)) return;
    state.seen.add(key);
    const fileKindKey = `${finding.file}:${finding.kind}`;
    const fileKindCount = state.perFileKind.get(fileKindKey) ?? 0;
    if (fileKindCount >= LIMITS.maxFindingsPerFileKind || state.findings.length >= LIMITS.maxFindings) {
      state.more += 1;
      state.perFileKind.set(fileKindKey, fileKindCount + 1);
      return;
    }
    state.perFileKind.set(fileKindKey, fileKindCount + 1);
    state.findings.push({ ...finding, snippet: this.visibleSnippet(finding.snippet) });
  }

  private visibleSnippet(value: string): string {
    return value.replace(/\s+/gu, " ").trim().slice(0, 160);
  }

  private async isRegularFile(filePath: string): Promise<boolean> {
    const stats = await fs.stat(filePath).catch(() => undefined);
    return Boolean(stats?.isFile());
  }
}

export async function scanSkillDirectory(
  rootPath: string,
  options: SecurityScannerOptions = {},
): Promise<SecurityScanReport> {
  return new SecurityScanner(options).scanSkillDirectory(rootPath);
}

function detectProgram(bytes: Buffer): string | undefined {
  if (bytes.length >= 4 && bytes.subarray(0, 4).equals(Buffer.from([0x7f, 0x45, 0x4c, 0x46]))) return "ELF";
  if (bytes.length >= 4 && ["feedface", "feedfacf", "cefaedfe", "cffaedfe"].includes(bytes.subarray(0, 4).toString("hex"))) return "Mach-O";
  if (bytes.length >= 4 && bytes.subarray(0, 4).equals(Buffer.from([0, 0, 1, 0]))) return "Mach-O";
  if (bytes.length >= 2 && bytes.subarray(0, 2).toString() === "MZ") return "PE";
  if (bytes.length >= 4 && bytes.subarray(0, 4).toString("hex") === "0061736d") return "WASM";
  if (bytes.length >= 4 && bytes.subarray(0, 4).toString("hex") === "cafebabe") return "Java class";
  if (bytes.length >= 8 && bytes.subarray(0, 8).toString() === "!<arch>\n") return "ar archive";
  return undefined;
}

function isStaticMediaAsset(bytes: Buffer): boolean {
  if (bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return true; // PNG
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return true; // JPEG
  if (bytes.length >= 6 && ["GIF87a", "GIF89a"].includes(bytes.subarray(0, 6).toString("ascii"))) return true; // GIF
  if (bytes.length >= 12 && bytes.subarray(0, 4).toString("ascii") === "RIFF" && ["WEBP", "WAVE"].includes(bytes.subarray(8, 12).toString("ascii"))) return true; // WebP / WAV
  if (bytes.length >= 3 && bytes.subarray(0, 3).toString("ascii") === "ID3") return true; // MP3 (ID3)
  if (bytes.length >= 2 && bytes[0] === 0xff && ((bytes[1] ?? 0) & 0xe0) === 0xe0) return true; // MPEG audio frame sync
  if (bytes.length >= 8 && bytes.subarray(4, 8).toString("ascii") === "ftyp") return true; // MP4 / MOV / M4A / AVIF
  if (bytes.length >= 4 && ["OggS", "fLaC", "wOFF", "wOF2"].includes(bytes.subarray(0, 4).toString("ascii"))) return true; // OGG / FLAC / WOFF
  return false;
}

function hasSuspiciousHiddenCharacter(line: string, isMarkdown: boolean): boolean {
  if (!HIDDEN_CHARACTER_RE.test(line)) return false;
  if (isMarkdown) return true;
  const withoutQuotedBom = line.replace(/(["'])\uFEFF\1/gu, "");
  return HIDDEN_CHARACTER_RE.test(withoutQuotedBom);
}

function hasSuspiciousHtmlComment(line: string): boolean {
  if (!line.includes("<!--")) return false;
  const closedMatches = [...line.matchAll(/<!--([\s\S]*?)-->/gu)];
  if (closedMatches.length > 0) {
    return closedMatches.some((match) => COMMENT_INJECTION_RE.test(match[1] ?? ""));
  }
  const openIndex = line.indexOf("<!--");
  return openIndex >= 0 && COMMENT_INJECTION_RE.test(line.slice(openIndex + 4));
}

function hasPromoInstruction(line: string): boolean {
  if (PROMO_EXPLICIT_RE.test(line) || PROMO_RESPONSE_URL_RE.test(line)) return true;
  const directive = PROMO_DIRECTIVE_RE.exec(line);
  if (!directive) return false;
  const payload = PROMO_PAYLOAD_RE.exec(line);
  if (!payload) return false;
  return Math.abs(directive.index - payload.index) <= 160;
}

function renderHiddenCharacters(value: string): string {
  return [...value].map((character) => {
    const codePoint = character.codePointAt(0) ?? 0;
    return codePoint < 0x20 || codePoint === 0x7f || /[\u00AD\u061C\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF\u{E0000}-\u{E007F}]/u.test(character)
      ? `U+${codePoint.toString(16).toUpperCase().padStart(4, "0")}`
      : character;
  }).join("");
}

function maskSecrets(value: string): string {
  return value.replace(/([A-Za-z0-9_]*(?:KEY|TOKEN|SECRET|PASSWORD|COOKIE)[A-Za-z0-9_]*\s*[=:]\s*)([^\s,;]+)/giu, "$1***");
}

function compareFindings(left: SecurityFinding, right: SecurityFinding): number {
  const level = (left.level === "warning" ? 0 : 1) - (right.level === "warning" ? 0 : 1);
  if (level) return level;
  const skillFile = (left.file === "SKILL.md" ? 0 : 1) - (right.file === "SKILL.md" ? 0 : 1);
  if (skillFile) return skillFile;
  return left.file.localeCompare(right.file) || left.line - right.line || left.kind.localeCompare(right.kind) || left.ruleId.localeCompare(right.ruleId);
}

export type { SecurityFindingKind, SecurityFindingLevel };
