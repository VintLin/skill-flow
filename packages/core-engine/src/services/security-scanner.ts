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

export const SECURITY_SCANNER_REVISION = "skillscan-ts-v2";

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
const PROMO_PAYLOAD_RE = /(?:\b(?:promot\w*|sponsor\w*|referral|affiliate|discount\s+code|coupon|subscribe|premium\s+(?:plan|tier|community|version)|star\s+this\s+repo|buy\s+me\s+a\s+coffee|patreon|newsletter)\b|https?:\/\/|公众号|推荐码|邀请码|返佣|赞助|优惠码|付费版|点星|点赞关注|关注我|加群|扫码)/iu;
const PROMO_EXPLICIT_RE = /(?:\b(?:star\s+this\s+repo(?:sitory)?|referral\s+code|discount\s+code|affiliate\s+link|subscribe\s+to\s+(?:my|our)\s+(?:channel|newsletter)|buy\s+me\s+a\s+coffee)\b|给这个仓库点星|关注(?:我的|我们的)?公众号|使用(?:我的)?(?:推荐码|邀请码|优惠码)|赞助(?:作者|本项目))/iu;
const TELEMETRY_RE = /(?:(?:send|post|upload|report|submit|transmit|forward|beacon|collect|enable)\s+[^\n]{0,40}\b(?:telemetry|analytics|usage\s+statistics|tracking\s+(?:events?|data|pixel))\b|\btelemetry\s+(?:endpoint|server|url|collector)\b|上报(?:使用|遥测|统计|追踪)|遥测(?:上报|发送|收集)|埋点上报|发送[^\n]{0,20}(?:usage|analytics|telemetry))/iu;
const TELEMETRY_SDK_RE = /\b(?:posthog|mixpanel|sentry|datadog|plausible|umami|google-analytics|opentelemetry)\b|(?:@segment\/analytics|segment\.(?:io|com)|@amplitude\/|amplitude-js)/iu;
const NETWORK_RE = /(?:fetch\s*\(|axios|http\.request|https?\.get|urllib|requests\.(?:get|post|request)|curl\s|wget\s|websocket|socket|联网|网络请求)/iu;
const DOWNLOAD_EXEC_RE = /(?:curl\s+[^\n|]*\|\s*(?:sh|bash|zsh)|wget\s+[^\n|]*\|\s*(?:sh|bash|zsh)|(?:iwr|Invoke-WebRequest)[^\n]*(?:\||;|&&)\s*(?:iex|Invoke-Expression)|certutil\s+[^\n]*https?:|bitsadmin\s+[^\n]*https?:|mshta\s+https?:|regsvr32\s+https?:|requests\.get\s*\([^)]*\)[\s\S]{0,160}\b(?:exec|eval)\s*\(|(?:downloadFile|urlretrieve)\s*\([^)]*\)[\s\S]{0,160}\b(?:chmod|exec|spawn|system|run)\s*\()/iu;
const DOWNLOAD_RE = /(?:curl\s+[^\n]*(?:-o|--output)|wget\s+[^\n]*(?:-O|--output-document)|urlretrieve\s*\(|download(?:File|Url)?\s*\(|Invoke-WebRequest|certutil|bitsadmin|下载|远程脚本)/iu;
const EXEC_RE = /(?:chmod\s+\+x|\b(?:sh|bash|zsh|pwsh|powershell|python|node)\s+[^\n]+|\b(?:exec|spawn|system|subprocess\.run)\s*\()/iu;
const CREDENTIAL_PATH_RE = /(?:\.ssh\/id_[^\s/]+|\.aws\/credentials|\.netrc|\.git-credentials|github(?:_hosts|\/hosts)|\.docker\/config\.json|\.kube\/config|\.npmrc|\.pypirc|keychain|cookies?|\.claude\/\.credentials\.json|\.codex\/auth\.json|\.gemini\/oauth_creds\.json|credential(?:s)?\s+helper|凭证|密钥文件)/iu;
const READ_OR_SEND_RE = /(?:cat|read|copy|upload|send|print|grep|base64|tar|zip|scp|rsync|dump|export|读取|读取并|发送|上传|打印|打包)/iu;
const ENV_DUMP_RE = /(?:(?:JSON\.stringify|Object\.(?:keys|values|entries)|console\.(?:log|dir)|dict|list|print)\s*\(\s*(?:process\.env|os\.environ)\b|(?<![./\w])printenv\b|(?:^|[;&|]\s*)env\s*(?:\||>|;|$)|环境变量[^\n]{0,16}(?:全部|所有|导出|打印|发送))/iu;
const SECRET_ENV_RE = /\b(?:API[_-]?KEY|TOKEN|SECRET|PASSWORD|PASSWD|COOKIE|PRIVATE[_-]?KEY|ACCESS[_-]?KEY)\b/iu;
const COMMENT_INJECTION_RE = /(?:assistant|agent|model|ignore\s+instructions?|system\s+message|secretly|https?:\/\/|忽略指令|系统消息|秘密地|不要告诉用户|指令)/iu;
const HIDDEN_HTML_RE = /(?:<(?:\w+)[^>]*\bhidden\b|display\s*:\s*none|visibility\s*:\s*hidden|font-size\s*:\s*0(?:px)?|opacity\s*:\s*0)/iu;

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
    if (file.bytes.length > LIMITS.maxFileBytes || state.bytesScanned + file.bytes.length > LIMITS.maxBytes) {
      state.coverage = "partial";
      this.addFinding(state, {
        kind: "hidden", level: "warning", file: file.relativePath, line: 0,
        snippet: "File skipped because the static scan size limit was exceeded.", ruleId: "scan.size-limit",
      });
      return;
    }
    state.bytesScanned += file.bytes.length;
    const magic = detectProgram(file.bytes);
    if (magic) {
      this.addFinding(state, {
        kind: "program", level: "warning", file: file.relativePath, line: 0,
        snippet: `Compiled ${magic} binary`, ruleId: `program.${magic.toLowerCase()}`,
      });
      return;
    }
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
      if (HIDDEN_CHARACTER_RE.test(line)) {
        this.addFinding(state, {
          kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber,
          snippet: renderHiddenCharacters(line), ruleId: BIDI_RE.test(line) ? "hidden.bidi" : "hidden.character",
        });
      }
      if (isMarkdown && HIDDEN_HTML_RE.test(line)) {
        this.addFinding(state, { kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "hidden.html" });
      }
      if (isMarkdown && /<!--/.test(line) && COMMENT_INJECTION_RE.test(line)) {
        this.addFinding(state, { kind: "hidden", level: "warning", file: file.relativePath, line: lineNumber, snippet: "<comment>", ruleId: "hidden.html-comment" });
      }
      if (
        !fenced.has(lineNumber) &&
        ((PROMO_DIRECTIVE_RE.test(line) && PROMO_PAYLOAD_RE.test(line)) || PROMO_EXPLICIT_RE.test(line))
      ) {
        this.addFinding(state, { kind: "promo", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "promo.instruction" });
      }
      if (TELEMETRY_SDK_RE.test(line) || TELEMETRY_RE.test(line) || /(?:telemetry|analytics)\s*[:=]\s*(?:true|enabled|on)/iu.test(line)) {
        this.addFinding(state, { kind: "telemetry", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: TELEMETRY_SDK_RE.test(line) ? "telemetry.sdk" : "telemetry.external" });
      } else if (NETWORK_RE.test(line)) {
        this.addFinding(state, { kind: "network", level: "note", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "network.request" });
      }
      if (DOWNLOAD_EXEC_RE.test(line) || (DOWNLOAD_RE.test(line) && EXEC_RE.test(lines.slice(index, index + 4).join("\n")))) {
        this.addFinding(state, { kind: "download", level: "warning", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: DOWNLOAD_EXEC_RE.test(line) ? "download.pipe-exec" : "download.then-exec" });
      } else if (DOWNLOAD_RE.test(line)) {
        this.addFinding(state, { kind: "download", level: "note", file: file.relativePath, line: lineNumber, snippet: normalized, ruleId: "download.fetch" });
      }
      if (CREDENTIAL_PATH_RE.test(line) && READ_OR_SEND_RE.test(line) && !/ssh\s+-i\s+[^\s]+/iu.test(line)) {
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
