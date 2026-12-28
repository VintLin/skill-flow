import { execFile } from "node:child_process";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import type { LeafRecord, LockFile, ManifestFile, SourceManifestRecord } from "@skill-flow/domain/types";
import { pathExists } from "@skill-flow/integration/utils/fs";
import {
  detectGitRepoRootProvenance,
  readAgentsSkillLock,
  type AgentsSkillLockData,
} from "./workspace-bootstrap-service.js";
import { parseSkillFrontmatter } from "./skill-frontmatter.js";

const execFileAsync = promisify(execFile);

export type LocalGitAssociationSignalKind =
  | "agents-skill-lock"
  | "git-remote"
  | "installed-git-match"
  | "skill-doc-url";

export type LocalGitAssociationConfidence = "high" | "medium";

export type LocalGitAssociationMember = {
  sourceId: string;
  displayName: string;
  localPath: string;
  skillNames: string[];
  signalKind: LocalGitAssociationSignalKind;
  signalDetail: string;
  contentHash?: string;
  localDiffersFromInstalled?: boolean;
};

export type LocalGitAssociationGroup = {
  id: string;
  canonicalRepo: string;
  gitLocator: string;
  owner: string;
  repo: string;
  existingGitSourceId?: string;
  existingGitDisplayName?: string;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
  members: LocalGitAssociationMember[];
};

export type NormalizedGitRepoIdentity = {
  canonicalRepo: string;
  gitLocator: string;
  owner: string;
  repo: string;
  host: string;
  requestedPath?: string;
};

export type DetectLocalGitAssociationsOptions = {
  homeDir?: string;
  sourceIds?: string[];
  agentsSkillLock?: AgentsSkillLockData | null;
};

const RESERVED_GITHUB_OWNERS = new Set([
  "features",
  "topics",
  "marketplace",
  "explore",
  "settings",
  "notifications",
  "issues",
  "pulls",
  "sponsors",
  "about",
  "pricing",
  "login",
  "join",
  "search",
  "orgs",
  "users",
  "collections",
  "events",
]);

const RESERVED_REPO_SEGMENTS = new Set([
  "issues",
  "pull",
  "pulls",
  "wiki",
  "releases",
  "actions",
  "settings",
  "projects",
  "discussions",
]);

export function normalizeGitRepoIdentity(raw: string | undefined): NormalizedGitRepoIdentity | undefined {
  const trimmed = raw?.trim();
  if (!trimmed) return undefined;

  // Reject local filesystem paths
  if (
    trimmed.startsWith("/")
    || trimmed.startsWith("./")
    || trimmed.startsWith("../")
    || trimmed.startsWith("~")
    || /^[A-Za-z]:[\\/]/.test(trimmed)
  ) {
    return undefined;
  }

  // Reject credential-bearing HTTP(S) URLs
  if (/^https?:\/\/[^/@\s]+@/i.test(trimmed)) {
    return undefined;
  }

  // SSH URL: git@github.com:owner/repo(.git)
  const sshMatch = /^git@(github\.com|gitlab\.com|bitbucket\.org):([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+?)(?:\.git)?\/?$/i.exec(
    trimmed,
  );
  if (sshMatch?.[1] && sshMatch[2] && sshMatch[3]) {
    const host = sshMatch[1].toLowerCase();
    const owner = sshMatch[2];
    const repo = stripGitSuffix(sshMatch[3]);
    return buildIdentity(host, owner, repo);
  }

  // HTTPS / HTTP URL: https://github.com/owner/repo(/tree/<branch>/<subpath>...)
  const httpMatch = /^https?:\/\/(?:www\.)?(github\.com|gitlab\.com|bitbucket\.org)\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)(?:[/?#].*)?$/i.exec(
    trimmed,
  );
  if (httpMatch?.[1] && httpMatch[2] && httpMatch[3]) {
    const host = httpMatch[1].toLowerCase();
    const owner = httpMatch[2];
    const repo = stripGitSuffix(httpMatch[3]);
    const requestedPath = extractTreeSubpath(trimmed, host);
    return buildIdentity(host, owner, repo, requestedPath);
  }

  // GitHub shorthand: github:owner/repo or owner/repo
  const withoutPrefix = trimmed.replace(/^github:/i, "");
  const shorthandMatch = /^([A-Za-z0-9][A-Za-z0-9_.-]*)\/([A-Za-z0-9][A-Za-z0-9_.-]*?)(?:\.git)?$/.exec(
    withoutPrefix,
  );
  if (shorthandMatch?.[1] && shorthandMatch[2]) {
    const owner = shorthandMatch[1];
    const repo = stripGitSuffix(shorthandMatch[2]);
    return buildIdentity("github.com", owner, repo);
  }

  return undefined;
}

function stripGitSuffix(value: string): string {
  return value.replace(/\.git$/i, "");
}

function extractTreeSubpath(rawUrl: string, host: string): string | undefined {
  try {
    const url = new URL(rawUrl);
    const parts = url.pathname.split("/").filter(Boolean);
    if (host === "github.com" && parts.length >= 5 && parts[2] === "tree") {
      const sub = parts.slice(4).join("/").replace(/^\/+|\/+$/g, "");
      return sub || undefined;
    }
    if (host === "gitlab.com") {
      const marker = parts.findIndex((seg, idx) => seg === "-" && parts[idx + 1] === "tree");
      if (marker >= 2 && parts.length >= marker + 4) {
        const sub = parts.slice(marker + 3).join("/").replace(/^\/+|\/+$/g, "");
        return sub || undefined;
      }
    }
  } catch {
    return undefined;
  }
  return undefined;
}

function buildIdentity(
  host: string,
  owner: string,
  repo: string,
  requestedPath?: string,
): NormalizedGitRepoIdentity | undefined {
  const cleanOwner = owner.trim();
  const cleanRepo = repo.trim();
  if (!cleanOwner || !cleanRepo) return undefined;
  if (cleanOwner.startsWith(".") || cleanRepo.startsWith(".")) return undefined;
  if (host === "github.com" && RESERVED_GITHUB_OWNERS.has(cleanOwner.toLowerCase())) {
    return undefined;
  }
  if (RESERVED_REPO_SEGMENTS.has(cleanRepo.toLowerCase())) {
    return undefined;
  }
  const canonicalRepo = host === "github.com"
    ? `${cleanOwner}/${cleanRepo}`
    : `${host}/${cleanOwner}/${cleanRepo}`;
  const gitLocator = requestedPath && host === "github.com"
    ? `https://github.com/${cleanOwner}/${cleanRepo}/tree/main/${requestedPath}`
    : `https://${host}/${cleanOwner}/${cleanRepo}.git`;
  return {
    canonicalRepo,
    gitLocator,
    owner: cleanOwner,
    repo: cleanRepo,
    host,
    ...(requestedPath ? { requestedPath } : {}),
  };
}

function normalizeMatchToken(value: string | undefined): string {
  return (value ?? "").trim().toLowerCase();
}

function normalizeAuthorToken(value: string | undefined): string {
  return (value ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
}

export async function detectLocalGitAssociations(
  manifest: ManifestFile,
  lockFile: LockFile,
  options: DetectLocalGitAssociationsOptions = {},
): Promise<LocalGitAssociationGroup[]> {
  const homeDir = path.resolve(options.homeDir ?? process.env.HOME ?? os.homedir());
  const sourceFilter = options.sourceIds && options.sourceIds.length > 0
    ? new Set(options.sourceIds)
    : undefined;

  const agentsSkillLock = options.agentsSkillLock !== undefined
    ? options.agentsSkillLock ?? undefined
    : await readAgentsSkillLock(homeDir);

  // Index existing installed Git sources by canonical repo, leaf hash, and leaf skill name.
  const installedGitByCanonicalRepo = new Map<string, {
    source: SourceManifestRecord;
    identity: NormalizedGitRepoIdentity;
    leafs: LeafRecord[];
  }>();
  const installedGitByLeafHash = new Map<string, Set<string>>();
  const installedGitBySkillName = new Map<string, Set<string>>();

  for (const source of manifest.sources) {
    if (source.kind !== "git" || source.ownership === "external") continue;
    const lock = lockFile.sources[source.id];
    if (lock?.ownership === "external") continue;

    const identity = normalizeGitRepoIdentity(source.locator)
      ?? normalizeGitRepoIdentity(source.canonicalLocator);
    if (!identity) continue;

    const leafs = (lockFile.leafInventory ?? []).filter(
      (leaf) => leaf.sourceId === source.id && leaf.valid,
    );
    const repoKey = identity.canonicalRepo.toLowerCase();
    if (!installedGitByCanonicalRepo.has(repoKey)) {
      installedGitByCanonicalRepo.set(repoKey, { source, identity, leafs });
    }

    if (lock?.contentHash) {
      addToSetMap(installedGitByLeafHash, lock.contentHash, source.id);
    }
    for (const leaf of leafs) {
      if (leaf.contentHash) {
        addToSetMap(installedGitByLeafHash, leaf.contentHash, source.id);
      }
      for (const candidateName of [leaf.linkName, leaf.name, leaf.title]) {
        const token = normalizeMatchToken(candidateName);
        if (token) addToSetMap(installedGitBySkillName, token, source.id);
      }
    }
  }

  const installedGitById = new Map(
    [...installedGitByCanonicalRepo.values()].map((entry) => [entry.source.id, entry]),
  );

  type RawMatch = {
    identity: NormalizedGitRepoIdentity;
    signalKind: LocalGitAssociationSignalKind;
    confidence: LocalGitAssociationConfidence;
    signalDetail: string;
    member: LocalGitAssociationMember;
  };

  const rawMatches: RawMatch[] = [];

  for (const source of manifest.sources) {
    if (source.kind !== "local" || source.ownership === "external") continue;
    if (sourceFilter && !sourceFilter.has(source.id)) continue;

    const lock = lockFile.sources[source.id];
    if (lock?.ownership === "external") continue;

    const localLeafs = (lockFile.leafInventory ?? []).filter(
      (leaf) => leaf.sourceId === source.id && leaf.valid,
    );
    const primaryLocalPath = await resolveReadableDirectory([
      lock?.localPath,
      source.locator,
    ]);
    if (!primaryLocalPath) continue;

    const skillNames = collectLocalSkillNames(source, primaryLocalPath, localLeafs);
    const contentHash = localLeafs.length === 1
      ? localLeafs[0]?.contentHash ?? lock?.contentHash
      : lock?.contentHash;

    // Signal 1: ~/.agents/.skill-lock.json
    let matched = matchFromAgentsSkillLock(source, primaryLocalPath, skillNames, agentsSkillLock);

    // Signal 2: Local .git remote.origin.url (check both managed copy and original locator)
    if (!matched) {
      matched = await matchFromGitRemote([primaryLocalPath, source.locator], homeDir);
    }

    // Signal 3: Already-installed Git source match (exact hash, or skill-name + author corroboration)
    if (!matched) {
      matched = await matchFromInstalledGitSources({
        source,
        localPath: primaryLocalPath,
        localLeafs,
        contentHash,
        skillNames,
        installedGitByLeafHash,
        installedGitBySkillName,
        installedGitById,
      });
    }

    // Signal 4: SKILL.md frontmatter homepage/repository URL or README.md upstream repo link
    if (!matched) {
      matched = await matchFromSkillDocs(primaryLocalPath, skillNames);
    }

    if (!matched) continue;

    const existingGit = installedGitByCanonicalRepo.get(matched.identity.canonicalRepo.toLowerCase());
    let localDiffersFromInstalled: boolean | undefined;
    if (existingGit && contentHash) {
      const matchingInstalledLeaf = findMatchingLeaf(existingGit.leafs, contentHash, skillNames);
      if (matchingInstalledLeaf?.contentHash) {
        localDiffersFromInstalled = matchingInstalledLeaf.contentHash !== contentHash;
      }
    }

    rawMatches.push({
      identity: matched.identity,
      signalKind: matched.signalKind,
      confidence: matched.confidence,
      signalDetail: matched.signalDetail,
      member: {
        sourceId: source.id,
        displayName: source.displayName || source.id,
        localPath: primaryLocalPath,
        skillNames,
        signalKind: matched.signalKind,
        signalDetail: matched.signalDetail,
        ...(contentHash ? { contentHash } : {}),
        ...(localDiffersFromInstalled !== undefined ? { localDiffersFromInstalled } : {}),
      },
    });
  }

  // Group all matched local sources by target canonical Git repository
  const groupsByRepo = new Map<string, LocalGitAssociationGroup>();
  for (const item of rawMatches) {
    const repoKey = item.identity.canonicalRepo.toLowerCase();
    const existing = groupsByRepo.get(repoKey);
    if (existing) {
      existing.members.push(item.member);
      if (confidenceRank(item.confidence) < confidenceRank(existing.confidence)) {
        existing.confidence = item.confidence;
        existing.signalKind = item.signalKind;
        existing.signalDetail = item.signalDetail;
      }
      continue;
    }

    const installed = installedGitByCanonicalRepo.get(repoKey);
    groupsByRepo.set(repoKey, {
      id: `git-assoc:${repoKey}`,
      canonicalRepo: item.identity.canonicalRepo,
      gitLocator: installed?.source.locator || item.identity.gitLocator,
      owner: item.identity.owner,
      repo: item.identity.repo,
      ...(installed ? {
        existingGitSourceId: installed.source.id,
        existingGitDisplayName: installed.source.displayName || installed.source.id,
      } : {}),
      signalKind: item.signalKind,
      confidence: item.confidence,
      signalDetail: item.signalDetail,
      members: [item.member],
    });
  }

  return [...groupsByRepo.values()]
    .map((group) => ({
      ...group,
      members: [...group.members].sort((a, b) => a.displayName.localeCompare(b.displayName)),
    }))
    .sort((left, right) => {
      const confDiff = confidenceRank(left.confidence) - confidenceRank(right.confidence);
      if (confDiff !== 0) return confDiff;
      const installedDiff = Number(Boolean(right.existingGitSourceId)) - Number(Boolean(left.existingGitSourceId));
      if (installedDiff !== 0) return installedDiff;
      if (right.members.length !== left.members.length) {
        return right.members.length - left.members.length;
      }
      return left.canonicalRepo.localeCompare(right.canonicalRepo);
    });
}

function confidenceRank(confidence: LocalGitAssociationConfidence): number {
  return confidence === "high" ? 0 : 1;
}

function addToSetMap(map: Map<string, Set<string>>, key: string, value: string) {
  const existing = map.get(key) ?? new Set<string>();
  existing.add(value);
  map.set(key, existing);
}

async function resolveReadableDirectory(candidates: Array<string | undefined>): Promise<string | undefined> {
  for (const candidate of candidates) {
    if (!candidate?.trim()) continue;
    const resolved = path.resolve(candidate);
    try {
      const stats = await fs.stat(resolved);
      if (stats.isDirectory()) {
        return resolved;
      }
    } catch {
      // skip missing or broken symlink
    }
  }
  return undefined;
}

function collectLocalSkillNames(
  source: SourceManifestRecord,
  localPath: string,
  localLeafs: LeafRecord[],
): string[] {
  const names: string[] = [];
  const seen = new Set<string>();
  const push = (raw: string | undefined) => {
    const trimmed = raw?.trim();
    if (!trimmed) return;
    const key = trimmed.toLowerCase();
    if (seen.has(key)) return;
    seen.add(key);
    names.push(trimmed);
  };

  for (const leaf of localLeafs) {
    push(leaf.linkName);
    push(leaf.name);
    push(leaf.title);
  }
  if (names.length === 0) {
    push(source.displayName);
    push(source.id);
    push(path.basename(localPath));
  }
  return names;
}

function matchFromAgentsSkillLock(
  source: SourceManifestRecord,
  localPath: string,
  skillNames: string[],
  agentsSkillLock?: AgentsSkillLockData,
): {
  identity: NormalizedGitRepoIdentity;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
} | undefined {
  if (!agentsSkillLock) return undefined;

  const lookupKeys = [
    ...skillNames,
    source.id,
    source.displayName,
    path.basename(source.locator),
    path.basename(localPath),
  ].filter((value): value is string => Boolean(value?.trim()));

  const lockEntriesByLower = new Map(
    Object.entries(agentsSkillLock.skills).map(([key, entry]) => [key.toLowerCase(), entry]),
  );

  for (const key of lookupKeys) {
    const entry = agentsSkillLock.skills[key] ?? lockEntriesByLower.get(key.toLowerCase());
    if (!entry) continue;
    if (entry.sourceType?.toLowerCase() === "local") continue;
    const identity = normalizeGitRepoIdentity(entry.sourceUrl)
      ?? normalizeGitRepoIdentity(entry.source);
    if (!identity) continue;
    return {
      identity,
      signalKind: "agents-skill-lock",
      confidence: "high",
      signalDetail: `~/.agents/.skill-lock.json (${identity.canonicalRepo})`,
    };
  }
  return undefined;
}

async function matchFromGitRemote(
  candidatePaths: string[],
  homeDir: string,
): Promise<{
  identity: NormalizedGitRepoIdentity;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
} | undefined> {
  const seen = new Set<string>();
  for (const candidate of candidatePaths) {
    if (!candidate?.trim()) continue;
    const resolved = path.resolve(candidate);
    if (seen.has(resolved)) continue;
    seen.add(resolved);
    if (!(await pathExists(resolved))) continue;

    const provenance = await detectGitRepoRootProvenance(resolved, { homeDir });
    if (!provenance?.remoteUrl) continue;
    const identity = normalizeGitRepoIdentity(provenance.remoteUrl);
    if (!identity) continue;
    return {
      identity,
      signalKind: "git-remote",
      confidence: "high",
      signalDetail: `.git remote origin (${identity.canonicalRepo})`,
    };
  }
  return undefined;
}

async function matchFromInstalledGitSources(params: {
  source: SourceManifestRecord;
  localPath: string;
  localLeafs: LeafRecord[];
  contentHash: string | undefined;
  skillNames: string[];
  installedGitByLeafHash: Map<string, Set<string>>;
  installedGitBySkillName: Map<string, Set<string>>;
  installedGitById: Map<string, { source: SourceManifestRecord; identity: NormalizedGitRepoIdentity; leafs: LeafRecord[] }>;
}): Promise<{
  identity: NormalizedGitRepoIdentity;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
} | undefined> {
  const {
    localPath,
    localLeafs,
    contentHash,
    skillNames,
    installedGitByLeafHash,
    installedGitBySkillName,
    installedGitById,
  } = params;

  // 3a. Exact content hash match against an installed Git source
  const hashMatches = new Set<string>();
  const hashesToCheck = new Set<string>();
  if (contentHash) hashesToCheck.add(contentHash);
  for (const leaf of localLeafs) {
    if (leaf.contentHash) hashesToCheck.add(leaf.contentHash);
  }
  for (const hash of hashesToCheck) {
    for (const gitSourceId of installedGitByLeafHash.get(hash) ?? []) {
      hashMatches.add(gitSourceId);
    }
  }
  if (hashMatches.size === 1) {
    const matchedId = [...hashMatches][0]!;
    const installed = installedGitById.get(matchedId);
    if (installed) {
      return {
        identity: installed.identity,
        signalKind: "installed-git-match",
        confidence: "high",
        signalDetail: `Exact content match with ${installed.identity.canonicalRepo}`,
      };
    }
  }

  // 3b. Skill name match corroborated by local author evidence (git log author / frontmatter author / LICENSE copyright)
  const nameMatches = new Set<string>();
  for (const name of skillNames) {
    for (const gitSourceId of installedGitBySkillName.get(normalizeMatchToken(name)) ?? []) {
      nameMatches.add(gitSourceId);
    }
  }
  if (nameMatches.size === 0) return undefined;

  const localAuthorClues = await collectLocalAuthorClues(localPath);
  if (localAuthorClues.length === 0) return undefined;

  const corroborated: Array<{ source: SourceManifestRecord; identity: NormalizedGitRepoIdentity; clue: string }> = [];
  for (const gitSourceId of nameMatches) {
    const installed = installedGitById.get(gitSourceId);
    if (!installed) continue;
    const ownerToken = normalizeAuthorToken(installed.identity.owner);
    if (ownerToken.length < 3) continue;
    const matchingClue = localAuthorClues.find((clue) => {
      const clueToken = normalizeAuthorToken(clue);
      return clueToken.length >= 3 && (clueToken === ownerToken || clueToken.includes(ownerToken));
    });
    if (matchingClue) {
      corroborated.push({
        source: installed.source,
        identity: installed.identity,
        clue: matchingClue,
      });
    }
  }

  if (corroborated.length === 1) {
    const hit = corroborated[0]!;
    return {
      identity: hit.identity,
      signalKind: "installed-git-match",
      confidence: "high",
      signalDetail: `Matches ${hit.identity.canonicalRepo} (${hit.clue})`,
    };
  }
  return undefined;
}

async function collectLocalAuthorClues(localPath: string): Promise<string[]> {
  const clues: string[] = [];

  // 1. SKILL.md frontmatter author
  const skillMdPath = path.join(localPath, "SKILL.md");
  const skillMd = await fs.readFile(skillMdPath, "utf8").catch(() => "");
  if (skillMd) {
    const fm = parseSkillFrontmatter(skillMd);
    if (fm?.data.author?.trim()) {
      clues.push(fm.data.author.trim());
    }
    const fmBlockMatch = /^---\r?\n([\s\S]*?)\r?\n---/.exec(skillMd);
    if (fmBlockMatch?.[1]) {
      const nestedAuthor = /^\s*author:\s*["']?([^"'\r\n#]+?)["']?\s*$/im.exec(fmBlockMatch[1]);
      if (nestedAuthor?.[1]?.trim()) {
        clues.push(nestedAuthor[1].trim());
      }
    }
  }

  // 2. Local .git commit author (if this local directory is itself a git repo)
  if (await pathExists(path.join(localPath, ".git"))) {
    try {
      const { stdout } = await execFileAsync(
        "git",
        ["-C", localPath, "log", "-1", "--format=%an %ae"],
        { timeout: 2_000 },
      );
      if (stdout.trim()) {
        clues.push(stdout.trim());
      }
    } catch {
      // ignore unreadable/empty git repo
    }
  }

  // 3. LICENSE / LICENSE.txt / NOTICE.txt copyright line (excluding placeholder templates)
  for (const filename of ["LICENSE", "LICENSE.txt", "LICENSE.md", "NOTICE", "NOTICE.txt"]) {
    const text = await fs.readFile(path.join(localPath, filename), "utf8").catch(() => "");
    if (!text) continue;
    const match = /Copyright(?:\s*\(c\)|\s*©)?\s*(?:\d{4}(?:\s*[-–,]\s*\d{4})?\s*)?([^\r\n]{2,80})/i.exec(text);
    const holder = match?.[1]?.trim();
    if (
      holder
      && !holder.includes("[")
      && !holder.toLowerCase().includes("name of copyright owner")
      && !holder.toLowerCase().includes("license")
    ) {
      clues.push(holder);
    }
  }

  return [...new Set(clues)];
}

export async function detectSkillDocGitIdentity(
  localPath: string,
  skillNames: string[],
): Promise<{
  identity: NormalizedGitRepoIdentity;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
} | undefined> {
  return matchFromSkillDocs(localPath, skillNames);
}

async function matchFromSkillDocs(
  localPath: string,
  skillNames: string[],
): Promise<{
  identity: NormalizedGitRepoIdentity;
  signalKind: LocalGitAssociationSignalKind;
  confidence: LocalGitAssociationConfidence;
  signalDetail: string;
} | undefined> {
  const normalizedSkills = skillNames.map((n) => n.toLowerCase()).filter((n) => n.length >= 3);

  // 4a. SKILL.md frontmatter repository / source / homepage links
  const skillMd = await fs.readFile(path.join(localPath, "SKILL.md"), "utf8").catch(() => "");
  if (skillMd) {
    const fmBlockMatch = /^---\r?\n([\s\S]*?)\r?\n---/.exec(skillMd);
    if (fmBlockMatch?.[1]) {
      const fmUrlRegex = /^\s*(?:repository|repo|source|homepage|url)\s*:\s*["']?(https?:\/\/[^\s"'#]+)["']?/gim;
      for (const match of fmBlockMatch[1].matchAll(fmUrlRegex)) {
        const url = match[1];
        const identity = normalizeGitRepoIdentity(url);
        if (identity) {
          return {
            identity,
            signalKind: "skill-doc-url",
            confidence: "medium",
            signalDetail: `SKILL.md frontmatter (${identity.canonicalRepo})`,
          };
        }
      }
    }
  }

  // 4b. README.md top lines referencing an upstream GitHub/GitLab repo whose URL/repo mentions the skill
  for (const readmeName of ["README.md", "readme.md", "README.MD"]) {
    const readme = await fs.readFile(path.join(localPath, readmeName), "utf8").catch(() => "");
    if (!readme) continue;
    const head = readme.split(/\r?\n/).slice(0, 120).join("\n");
    const urlMatches = [...head.matchAll(/https?:\/\/(?:www\.)?(?:github\.com|gitlab\.com|bitbucket\.org)\/[^\s"'`)>]+/gi)];
    for (const match of urlMatches) {
      const rawUrl = match[0].replace(/[.,;:!?]+$/, "");
      const identity = normalizeGitRepoIdentity(rawUrl);
      if (!identity) continue;
      const lowerUrl = rawUrl.toLowerCase();
      const mentionsSkill = normalizedSkills.some(
        (skill) => lowerUrl.includes(skill) || identity.repo.toLowerCase() === skill,
      );
      if (mentionsSkill) {
        return {
          identity,
          signalKind: "skill-doc-url",
          confidence: "medium",
          signalDetail: `${readmeName} (${identity.canonicalRepo})`,
        };
      }
    }
  }

  return undefined;
}

export function findMatchingLeaf(
  targetLeafs: LeafRecord[],
  contentHash: string | undefined,
  candidateNames: string[],
): LeafRecord | undefined {
  if (contentHash) {
    const exact = targetLeafs.find((leaf) => leaf.valid && leaf.contentHash === contentHash);
    if (exact) return exact;
  }

  const normalizedNames = new Set(
    candidateNames.map((name) => normalizeMatchToken(name)).filter(Boolean),
  );
  if (normalizedNames.size === 0) return undefined;

  return targetLeafs.find((leaf) => {
    if (!leaf.valid) return false;
    return [leaf.linkName, leaf.name, leaf.title].some((value) =>
      normalizedNames.has(normalizeMatchToken(value)),
    );
  });
}

const DEEP_SCAN_IGNORED_DIRS = new Set([
  ".git",
  "node_modules",
  "target",
  "dist",
  "build",
  ".build",
  ".next",
  "__pycache__",
  ".venv",
  "venv",
  "vendor",
]);

/**
 * Fallback monorepo scan: when a repository has top-level `skills/` (causing default
 * inventory discovery to return early) while the target skill actually lives in a
 * nested package path (e.g. `libs/cua-driver/rust/Skills/cua-driver/SKILL.md`), locate
 * the matching skill directory relative path(s) inside the cloned checkout.
 */
export async function findMatchingSkillSubpathInCheckout(
  checkoutPath: string,
  candidateNamesByLocalId: Map<string, string[]>,
  maxDepth = 7,
): Promise<string | undefined> {
  const discoveredSkills: Array<{ relativeDir: string; tokens: Set<string> }> = [];

  async function walk(currentDir: string, depth: number) {
    if (depth > maxDepth) return;
    let entries;
    try {
      entries = await fs.readdir(currentDir, { withFileTypes: true });
    } catch {
      return;
    }

    const hasSkillMd = entries.some((entry) => entry.isFile() && entry.name === "SKILL.md");
    if (hasSkillMd && currentDir !== checkoutPath) {
      const relativeDir = path.relative(checkoutPath, currentDir).replaceAll("\\", "/");
      const tokens = new Set<string>([path.basename(currentDir).toLowerCase()]);
      const raw = await fs.readFile(path.join(currentDir, "SKILL.md"), "utf8").catch(() => "");
      const fm = raw ? parseSkillFrontmatter(raw) : undefined;
      if (fm?.data.name?.trim()) {
        tokens.add(fm.data.name.trim().toLowerCase());
      }
      discoveredSkills.push({ relativeDir, tokens });
    }

    for (const entry of entries) {
      if (!entry.isDirectory() || entry.isSymbolicLink()) continue;
      if (DEEP_SCAN_IGNORED_DIRS.has(entry.name)) continue;
      if (entry.name.startsWith(".") && depth > 0) continue;
      await walk(path.join(currentDir, entry.name), depth + 1);
    }
  }

  await walk(checkoutPath, 0);
  if (discoveredSkills.length === 0) return undefined;

  const matchedDirs: string[] = [];
  for (const candidateNames of candidateNamesByLocalId.values()) {
    const wanted = new Set(candidateNames.map((n) => normalizeMatchToken(n)).filter(Boolean));
    const matches = discoveredSkills.filter((skill) =>
      [...wanted].some((token) => skill.tokens.has(token)),
    );
    if (matches.length === 0) {
      return undefined;
    }
    // Prefer non-hidden paths (e.g. `libs/...` over `.cursor/...`)
    const preferred = matches.find((m) => !m.relativeDir.startsWith(".")) ?? matches[0]!;
    matchedDirs.push(preferred.relativeDir);
  }

  if (matchedDirs.length === 1) {
    return matchedDirs[0];
  }

  // Compute deepest common ancestor directory for multiple skills in the same monorepo
  const splitParts = matchedDirs.map((dir) => dir.split("/"));
  const minLen = Math.min(...splitParts.map((parts) => parts.length));
  const common: string[] = [];
  for (let i = 0; i < minLen; i += 1) {
    const seg = splitParts[0]![i]!;
    if (splitParts.every((parts) => parts[i] === seg)) {
      common.push(seg);
    } else {
      break;
    }
  }
  return common.length > 0 ? common.join("/") : undefined;
}
