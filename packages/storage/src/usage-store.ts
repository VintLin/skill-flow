import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import type {
  UsageAgent,
  UsageAgentCoverage,
  UsageConfidence,
  UsageDiagnostic,
  UsageObservationV1,
  UsageRangePreset,
  UsageSourceKind,
  UsageSnapshot,
  UsageSnapshotFilters,
} from "@skill-flow/domain/types";
import { getStateRoot } from "@skill-flow/integration/utils/constants";
import {
  ensureDir,
  readJsonFile,
  withFileLock,
  writeJsonFile,
} from "@skill-flow/integration/utils/fs";

export type UsageWriteResult = {
  accepted: number;
  duplicateSkipped: number;
  droppedInvalid: number;
  removedStale: number;
  acceptedObservations: UsageObservationV1[];
};

export type UsageObservationReplacementScope = {
  agent: UsageAgent;
  sourceKind: UsageSourceKind;
  parserRevision: string;
};

export type UsageCoverageState = {
  schemaVersion: 1;
  updatedAt: string | null;
  coverage: UsageAgentCoverage[];
  diagnostics: UsageDiagnostic[];
};

const USAGE_SCHEMA_VERSION = 1 as const;
const DEFAULT_PROJECT_LABEL = "Unknown project";
const USAGE_OBSERVATION_RETENTION_DAYS = 365;

export class UsageStore {
  constructor(private readonly stateRoot = getStateRoot()) {}

  get rootPath(): string {
    return path.join(this.stateRoot, "usage", "v1");
  }

  get observationsRoot(): string {
    return path.join(this.rootPath, "observations");
  }

  get coveragePath(): string {
    return path.join(this.rootPath, "coverage.json");
  }

  get lockPath(): string {
    return path.join(this.rootPath, ".lock");
  }

  async init(): Promise<void> {
    await ensureDir(this.observationsRoot);
  }

  async appendObservations(batch: UsageObservationV1[]): Promise<UsageWriteResult> {
    return this.withUsageLock(async () => {
      await this.init();
      const existingIds = new Set((await this.readAllObservationsUnlocked()).map((item) => item.observationId));
      const accepted: UsageObservationV1[] = [];
      let duplicateSkipped = 0;
      let droppedInvalid = 0;

      for (const observation of batch) {
        if (!isValidObservation(observation)) {
          droppedInvalid += 1;
          continue;
        }
        if (existingIds.has(observation.observationId)) {
          duplicateSkipped += 1;
          continue;
        }
        existingIds.add(observation.observationId);
        accepted.push(observation);
      }

      const byDate = new Map<string, UsageObservationV1[]>();
      for (const observation of accepted) {
        const date = observation.observedAt.slice(0, 10);
        pushToBucket(byDate, date, observation);
      }

      await Promise.all(
        [...byDate.entries()].map(async ([date, observations]) => {
          const filePath = this.observationPath(date);
          await ensureDir(path.dirname(filePath));
          const lines = observations.map((observation) => JSON.stringify(observation)).join("\n");
          await fs.appendFile(filePath, `${lines}\n`, "utf8");
        }),
      );

      return {
        accepted: accepted.length,
        duplicateSkipped,
        droppedInvalid,
        removedStale: 0,
        acceptedObservations: accepted,
      };
    });
  }

  async replaceObservationsForScopes(
    scopes: UsageObservationReplacementScope[],
    batch: UsageObservationV1[],
  ): Promise<UsageWriteResult> {
    return this.withUsageLock(async () => {
      await this.init();
      const scopeKeys = new Set(scopes.map(observationScopeKey));
      const existing = await this.readAllObservationsUnlocked();
      const retainedExisting = existing.filter((observation) => !scopeKeys.has(observationScopeKey(observation)));
      const removedStale = existing.length - retainedExisting.length;
      const existingIds = new Set(retainedExisting.map((item) => item.observationId));
      const accepted: UsageObservationV1[] = [];
      let duplicateSkipped = 0;
      let droppedInvalid = 0;

      for (const observation of batch) {
        if (!isValidObservation(observation)) {
          droppedInvalid += 1;
          continue;
        }
        if (existingIds.has(observation.observationId)) {
          duplicateSkipped += 1;
          continue;
        }
        existingIds.add(observation.observationId);
        accepted.push(observation);
      }

      await this.replaceAllObservationsUnlocked([...retainedExisting, ...accepted]);

      return {
        accepted: accepted.length,
        duplicateSkipped,
        droppedInvalid,
        removedStale,
        acceptedObservations: accepted,
      };
    });
  }

  async readObservations(): Promise<UsageObservationV1[]> {
    await this.init();
    return this.readAllObservationsUnlocked();
  }

  async writeCoverageState(state: UsageCoverageState): Promise<void> {
    await this.withUsageLock(async () => {
      await this.init();
      await writeJsonFile(this.coveragePath, state);
    });
  }

  async readCoverageState(): Promise<UsageCoverageState> {
    await this.init();
    return normalizeCoverageState(await readJsonFile<unknown>(this.coveragePath, undefined));
  }

  async readSnapshot(filters: UsageSnapshotFilters = {}): Promise<UsageSnapshot> {
    await this.init();
    const dateEntries = await this.listObservationDateFiles();
    const boundedWindow = computeBoundedDateFileWindow(filters.range);
    const [observations, coverageState, coverageDatesFromFiles] = await Promise.all([
      this.readObservationsFromEntries(
        boundedWindow
          ? dateEntries.filter(
            (entry) => entry.date >= boundedWindow.minDate && entry.date <= boundedWindow.maxDate,
          )
          : dateEntries,
      ),
      this.readCoverageState(),
      boundedWindow ? this.resolveCoverageDateBounds(dateEntries) : Promise.resolve(undefined),
    ]);
    return buildUsageSnapshot({
      observations,
      coverage: coverageState.coverage,
      diagnostics: coverageState.diagnostics,
      filters,
      coverageDatesFromFiles,
    });
  }

  async pruneIfDue(now = new Date()): Promise<{ removedFiles: number }> {
    await this.init();
    const cutoff = new Date(now);
    cutoff.setUTCDate(cutoff.getUTCDate() - USAGE_OBSERVATION_RETENTION_DAYS);
    const cutoffDate = cutoff.toISOString().slice(0, 10);
    let removedFiles = 0;

    for (const entry of await this.safeReadDir(this.observationsRoot)) {
      if (!entry.endsWith(".jsonl")) {
        continue;
      }
      const date = entry.slice(0, -".jsonl".length);
      if (date < cutoffDate) {
        await fs.rm(path.join(this.observationsRoot, entry), { force: true });
        removedFiles += 1;
      }
    }

    return { removedFiles };
  }

  private async withUsageLock<T>(task: () => Promise<T>): Promise<T> {
    await ensureDir(this.rootPath);
    return withFileLock(this.lockPath, task, {
      metadata: { command: "usage-store" },
    });
  }

  private observationPath(date: string): string {
    if (!ISO_DATE_ONLY_RE.test(date)) {
      throw new Error(`Invalid observation date partition: ${date}`);
    }
    return path.join(this.observationsRoot, `${date}.jsonl`);
  }

  private async listObservationDateFiles(): Promise<Array<{ entry: string; date: string }>> {
    const entries = await this.safeReadDir(this.observationsRoot);
    const parsed: Array<{ entry: string; date: string }> = [];
    for (const entry of entries) {
      if (!entry.endsWith(".jsonl")) continue;
      const date = entry.slice(0, -".jsonl".length);
      if (ISO_DATE_ONLY_RE.test(date)) {
        parsed.push({ entry, date });
      }
    }
    parsed.sort((left, right) => (left.date < right.date ? -1 : left.date > right.date ? 1 : 0));
    return parsed;
  }

  private async resolveCoverageDateBounds(
    dateEntries: Array<{ entry: string; date: string }>,
  ): Promise<{ from: string; to: string } | undefined> {
    let from: string | undefined;
    for (let i = 0; i < dateEntries.length; i += 1) {
      if ((await this.readObservationsFromEntries([dateEntries[i]!])).length > 0) {
        from = dateEntries[i]!.date;
        break;
      }
    }
    if (!from) return undefined;
    let to = from;
    for (let i = dateEntries.length - 1; i >= 0; i -= 1) {
      if (dateEntries[i]!.date === from) break;
      if ((await this.readObservationsFromEntries([dateEntries[i]!])).length > 0) {
        to = dateEntries[i]!.date;
        break;
      }
    }
    return { from, to };
  }

  private async readAllObservationsUnlocked(): Promise<UsageObservationV1[]> {
    const dateEntries = await this.listObservationDateFiles();
    return this.readObservationsFromEntries(dateEntries);
  }

  private async readObservationsFromEntries(
    dateEntries: Array<{ entry: string; date: string }>,
  ): Promise<UsageObservationV1[]> {
    const perFile = await Promise.all(
      dateEntries.map(async ({ entry }) => {
        const raw = await fs.readFile(path.join(this.observationsRoot, entry), "utf8").catch(() => "");
        if (!raw) return [];
        const fileObs: UsageObservationV1[] = [];
        let start = 0;
        while (start < raw.length) {
          let end = raw.indexOf("\n", start);
          if (end === -1) end = raw.length;
          const line = raw.slice(start, end).trim();
          start = end + 1;
          if (!line || line.length > 1024) continue;
          try {
            const parsed = JSON.parse(line) as unknown;
            if (isValidObservationShape(parsed)) {
              fileObs.push(parsed);
            }
          } catch {
            // Corrupt historical lines are ignored by snapshot reads; collectors record diagnostics separately.
          }
        }
        return fileObs;
      }),
    );
    const observations: UsageObservationV1[] = [];
    for (const chunk of perFile) {
      for (const item of chunk) observations.push(item);
    }
    observations.sort((left, right) => (left.observedAt < right.observedAt ? -1 : left.observedAt > right.observedAt ? 1 : 0));
    return observations;
  }

  private async replaceAllObservationsUnlocked(observations: UsageObservationV1[]): Promise<void> {
    await ensureDir(this.observationsRoot);
    const sorted = [...observations].sort((left, right) =>
      left.observedAt < right.observedAt ? -1 : left.observedAt > right.observedAt ? 1 : 0,
    );
    const byDate = new Map<string, UsageObservationV1[]>();
    for (const observation of sorted) {
      const date = observation.observedAt.slice(0, 10);
      pushToBucket(byDate, date, observation);
    }

    const existingEntries = await this.safeReadDir(this.observationsRoot);
    const nextFileNames = new Set<string>();
    await Promise.all(
      [...byDate.entries()].map(async ([date, dateObservations]) => {
        const filePath = this.observationPath(date);
        nextFileNames.add(`${date}.jsonl`);
        const lines = dateObservations.map((observation) => JSON.stringify(observation)).join("\n");
        const tempPath = `${filePath}.${process.pid}.${randomUUID()}.tmp`;
        await fs.writeFile(tempPath, `${lines}\n`, "utf8");
        await fs.rename(tempPath, filePath);
      }),
    );

    await Promise.all(
      existingEntries
        .filter((entry) => entry.endsWith(".jsonl") && !nextFileNames.has(entry))
        .map((entry) => fs.rm(path.join(this.observationsRoot, entry), { force: true })),
    );
  }

  private async safeReadDir(directory: string): Promise<string[]> {
    try {
      return await fs.readdir(directory);
    } catch {
      return [];
    }
  }
}

function observationScopeKey(scope: UsageObservationReplacementScope): string;
function observationScopeKey(observation: UsageObservationV1): string;
function observationScopeKey(value: UsageObservationReplacementScope | UsageObservationV1): string {
  return `${value.agent}:${value.sourceKind}:${value.parserRevision}`;
}

function buildUsageSnapshot(input: {
  observations: UsageObservationV1[];
  coverage: UsageAgentCoverage[];
  diagnostics: UsageDiagnostic[];
  filters: UsageSnapshotFilters;
  coverageDatesFromFiles?: { from: string; to: string } | undefined;
}): UsageSnapshot {
  const generatedAt = new Date().toISOString();
  const limits = normalizeLimits(input.filters.limits);
  const range = normalizeRange(input.filters.range, input.observations);
  const confidence = input.filters.filters?.confidence ?? ["observed"];
  const includeInferred = input.filters.filters?.includeInferred ?? confidence.includes("inferred");
  const agents = input.filters.filters?.agents ?? [];
  const skillRefs = input.filters.filters?.skillRefs ?? [];
  const projectRefs = input.filters.filters?.projectRefs ?? [];

  const confidenceSet = new Set(confidence);
  const agentSet = agents.length > 0 ? new Set(agents) : null;
  const skillRefSet = skillRefs.length > 0 ? new Set(skillRefs) : null;
  const projectRefSet = projectRefs.length > 0 ? new Set(projectRefs) : null;
  const startMs = Date.parse(range.startAt);
  const endMs = range.filterEndMs;

  const observed: UsageObservationV1[] = [];
  const observedTimestamps: number[] = [];
  let inferredCount = 0;
  let coverageFrom = input.coverageDatesFromFiles?.from ?? null;
  let coverageTo = input.coverageDatesFromFiles?.to ?? null;

  for (const observation of input.observations) {
    if (!input.coverageDatesFromFiles) {
      const date = observation.observedAt.slice(0, 10);
      if (coverageFrom === null || date < coverageFrom) coverageFrom = date;
      if (coverageTo === null || date > coverageTo) coverageTo = date;
    }
    const timestamp = Date.parse(observation.observedAt);
    if (!Number.isFinite(timestamp) || timestamp < startMs || timestamp > endMs) {
      continue;
    }
    if (!confidenceSet.has(observation.confidence)) continue;
    if (observation.confidence === "inferred" && !includeInferred) continue;
    if (agentSet && !agentSet.has(observation.agent)) continue;
    if (skillRefSet && (!observation.skillRef || !skillRefSet.has(observation.skillRef))) continue;
    if (projectRefSet && (!observation.projectRef || !projectRefSet.has(observation.projectRef))) continue;
    if (observation.confidence === "observed") {
      observed.push(observation);
      observedTimestamps.push(timestamp);
    } else {
      inferredCount += 1;
    }
  }

  const allTopSkills = buildTopSkills(observed);
  const allTopAgents = buildTopAgents(observed);
  const allProjects = buildProjectBreakdown(observed);
  const matrix = prioritizeMatrixEntries(buildSkillAgentMatrix(observed), allTopSkills, allTopAgents, limits);
  const chartSkillKeys = new Set(allTopSkills.slice(0, limits.chartSkills).map((item) => item.key));

  const activeSkills = new Set<string>();
  const activeAgents = new Set<string>();
  const activeProjects = new Set<string>();
  for (const item of observed) {
    const key = skillGroupKey(item);
    if (key !== "__unmatched__") activeSkills.add(key);
    activeAgents.add(item.agent);
    if (item.projectRef) activeProjects.add(item.projectRef);
  }

  const recentLimit = limits.recentObservations;
  const recentObservations = [...observed]
    .sort((left, right) => (right.observedAt < left.observedAt ? -1 : right.observedAt > left.observedAt ? 1 : 0))
    .slice(0, recentLimit)
    .map((observation) => ({
      observedAt: observation.observedAt,
      agent: observation.agent,
      skillRef: observation.skillRef,
      skillLabel: observation.skillLabel ?? observation.skillRef ?? "Unmatched skill",
      projectRef: observation.projectRef,
      projectLabel: observation.projectLabel || DEFAULT_PROJECT_LABEL,
      evidenceKind: observation.evidenceKind,
      confidence: observation.confidence,
      outcome: observation.outcome,
      sourceKind: observation.sourceKind,
    }));

  return {
    schemaVersion: USAGE_SCHEMA_VERSION,
    generatedAt,
    range: {
      from: range.from,
      to: range.to,
      coverageFrom,
      coverageTo,
      startAt: range.startAt,
      endAt: range.endAt,
      preset: range.preset,
    },
    appliedFilters: {
      agents,
      skillRefs,
      projectRefs,
      confidence,
      includeInferred,
    },
    kpis: {
      observedUses: observed.length,
      activeSkills: activeSkills.size,
      activeAgents: activeAgents.size,
      activeProjects: activeProjects.size,
      lastObservedAt: observed.at(-1)?.observedAt ?? null,
      inferredSignals: inferredCount,
      totalSkills: 0,
      usedSkills: activeSkills.size,
      skillRuns: observed.length,
      chatRecords: observed.length,
    },
    dailySeries: buildDailySeries(observed),
    topSkills: allTopSkills.slice(0, limits.topSkills),
    topAgents: allTopAgents.slice(0, limits.topAgents),
    timeBuckets: buildTimeBuckets(observed, observedTimestamps, range, chartSkillKeys),
    hourlyActivity: buildHourlyActivity(observed, observedTimestamps),
    skillAgentMatrix: matrix.slice(0, limits.matrixEntries),
    projectBreakdown: allProjects.slice(0, limits.projects),
    agentCoverage: input.coverage,
    recentObservations,
    diagnostics: input.diagnostics,
    truncation: {
      topSkillsTruncated: allTopSkills.length > limits.topSkills,
      topAgentsTruncated: allTopAgents.length > limits.topAgents,
      chartSkillsTruncated: allTopSkills.length > limits.chartSkills,
      projectsTruncated: allProjects.length > limits.projects,
      matrixTruncated: matrix.length > limits.matrixEntries,
      recentObservationsTruncated: observed.length > limits.recentObservations,
    },
  };
}

function pushToBucket<K, V>(map: Map<K, V[]>, key: K, value: V): void {
  let bucket = map.get(key);
  if (!bucket) {
    bucket = [];
    map.set(key, bucket);
  }
  bucket.push(value);
}

function buildDailySeries(observations: UsageObservationV1[]): UsageSnapshot["dailySeries"] {
  const buckets = new Map<
    string,
    {
      observedUses: number;
      inferredSignals: number;
      byAgent: Map<string, { observedUses: number; inferredSignals: number }>;
    }
  >();
  for (const observation of observations) {
    const date = observation.observedAt.slice(0, 10);
    let bucket = buckets.get(date);
    if (!bucket) {
      bucket = { observedUses: 0, inferredSignals: 0, byAgent: new Map() };
      buckets.set(date, bucket);
    }
    let agentBucket = bucket.byAgent.get(observation.agent);
    if (!agentBucket) {
      agentBucket = { observedUses: 0, inferredSignals: 0 };
      bucket.byAgent.set(observation.agent, agentBucket);
    }
    if (observation.confidence === "observed") {
      bucket.observedUses += 1;
      agentBucket.observedUses += 1;
    } else {
      bucket.inferredSignals += 1;
      agentBucket.inferredSignals += 1;
    }
  }

  return [...buckets.entries()]
    .sort(([left], [right]) => (left < right ? -1 : left > right ? 1 : 0))
    .map(([date, bucket]) => ({
      date,
      observedUses: bucket.observedUses,
      inferredSignals: bucket.inferredSignals,
      byAgent: [...bucket.byAgent.entries()].map(([agent, counts]) => ({
        agent: agent as UsageSnapshot["dailySeries"][number]["byAgent"][number]["agent"],
        observedUses: counts.observedUses,
        inferredSignals: counts.inferredSignals,
      })),
    }));
}

function buildTopSkills(observations: UsageObservationV1[]): UsageSnapshot["topSkills"] {
  const buckets = new Map<
    string,
    {
      first: UsageObservationV1;
      observedUses: number;
      inferredSignals: number;
      lastObservedAt: string | null;
      agents: Set<UsageObservationV1["agent"]>;
      projects: Map<string, { projectRef: string | null; projectLabel: string }>;
    }
  >();
  for (const observation of observations) {
    const key = skillGroupKey(observation);
    let bucket = buckets.get(key);
    if (!bucket) {
      bucket = {
        first: observation,
        observedUses: 0,
        inferredSignals: 0,
        lastObservedAt: null,
        agents: new Set(),
        projects: new Map(),
      };
      buckets.set(key, bucket);
    }
    if (observation.confidence === "observed") {
      bucket.observedUses += 1;
      bucket.lastObservedAt = observation.observedAt;
    } else {
      bucket.inferredSignals += 1;
    }
    bucket.agents.add(observation.agent);
    const projectKey = observation.projectRef ?? "__unknown__";
    if (!bucket.projects.has(projectKey)) {
      bucket.projects.set(projectKey, {
        projectRef: observation.projectRef,
        projectLabel: observation.projectLabel || DEFAULT_PROJECT_LABEL,
      });
    }
  }
  return [...buckets.entries()]
    .map(([key, bucket]) => ({
      key,
      skillRef: bucket.first.skillRef ?? null,
      skillLabel: skillGroupLabel(bucket.first),
      inventoryStatus: bucket.first.skillRef ? "installed" as const : "unknown" as const,
      observedUses: bucket.observedUses,
      inferredSignals: bucket.inferredSignals,
      lastObservedAt: bucket.lastObservedAt,
      agents: [...bucket.agents],
      projects: [...bucket.projects.values()],
    }))
    .sort((left, right) => right.observedUses - left.observedUses || right.inferredSignals - left.inferredSignals);
}

function buildTopAgents(observations: UsageObservationV1[]): UsageSnapshot["topAgents"] {
  const buckets = new Map<
    string,
    {
      observedUses: number;
      activeSkills: Set<string>;
      activeProjects: Set<string>;
      lastObservedAt: string | null;
    }
  >();
  for (const observation of observations) {
    let bucket = buckets.get(observation.agent);
    if (!bucket) {
      bucket = {
        observedUses: 0,
        activeSkills: new Set(),
        activeProjects: new Set(),
        lastObservedAt: null,
      };
      buckets.set(observation.agent, bucket);
    }
    bucket.observedUses += 1;
    const skillKey = skillGroupKey(observation);
    if (skillKey !== "__unmatched__") bucket.activeSkills.add(skillKey);
    if (observation.projectRef) bucket.activeProjects.add(observation.projectRef);
    bucket.lastObservedAt = observation.observedAt;
  }
  return [...buckets.entries()]
    .map(([agent, bucket]) => ({
      agent: agent as UsageSnapshot["topAgents"][number]["agent"],
      observedUses: bucket.observedUses,
      activeSkills: bucket.activeSkills.size,
      activeProjects: bucket.activeProjects.size,
      lastObservedAt: bucket.lastObservedAt,
    }))
    .sort((left, right) => right.observedUses - left.observedUses || left.agent.localeCompare(right.agent));
}

function buildSkillAgentMatrix(observations: UsageObservationV1[]): UsageSnapshot["skillAgentMatrix"] {
  const buckets = new Map<
    string,
    {
      skillKey: string;
      skillRef: string | null;
      skillLabel: string;
      agent: UsageObservationV1["agent"];
      observedUses: number;
    }
  >();
  for (const observation of observations) {
    const sKey = skillGroupKey(observation);
    const key = `${sKey}:${observation.agent}`;
    let bucket = buckets.get(key);
    if (!bucket) {
      bucket = {
        skillKey: sKey,
        skillRef: observation.skillRef ?? null,
        skillLabel: skillGroupLabel(observation),
        agent: observation.agent,
        observedUses: 0,
      };
      buckets.set(key, bucket);
    }
    bucket.observedUses += 1;
  }
  return [...buckets.entries()]
    .sort(([leftKey, left], [rightKey, right]) =>
      right.observedUses - left.observedUses || leftKey.localeCompare(rightKey),
    )
    .map(([, entry]) => entry);
}

function prioritizeMatrixEntries(
  entries: UsageSnapshot["skillAgentMatrix"],
  skills: UsageSnapshot["topSkills"],
  agents: UsageSnapshot["topAgents"],
  limits: ReturnType<typeof normalizeLimits>,
): UsageSnapshot["skillAgentMatrix"] {
  const skillKeys = new Set(skills.slice(0, limits.topSkills).map((item) => item.key));
  const agentKeys = new Set(agents.slice(0, limits.topAgents).map((item) => item.agent));
  return [...entries].sort((left, right) => {
    const leftPriority = skillKeys.has(left.skillKey) || agentKeys.has(left.agent) ? 0 : 1;
    const rightPriority = skillKeys.has(right.skillKey) || agentKeys.has(right.agent) ? 0 : 1;
    return (
      leftPriority - rightPriority ||
      right.observedUses - left.observedUses ||
      left.skillKey.localeCompare(right.skillKey) ||
      left.agent.localeCompare(right.agent)
    );
  });
}

type NormalizedUsageRange = {
  from: string;
  to: string;
  startAt: string;
  endAt: string;
  filterEndMs: number;
  preset: UsageRangePreset;
  unit: "hour" | "day";
};

function buildTimeBuckets(
  observations: UsageObservationV1[],
  timestamps: number[],
  range: NormalizedUsageRange,
  chartSkillKeys: Set<string>,
): UsageSnapshot["timeBuckets"] {
  const starts = bucketStarts(range, observations);
  const identities = new Map<string, { skillRef: string | null; skillLabel: string }>();
  for (const observation of observations) {
    const key = skillGroupKey(observation);
    if (!identities.has(key)) {
      identities.set(key, {
        skillRef: observation.skillRef,
        skillLabel: skillGroupLabel(observation),
      });
    }
  }

  const endLimitMs = range.filterEndMs + 1;
  let cursor = 0;
  return starts.map((start, index) => {
    const startMs = start.getTime();
    const nextStartMs = starts[index + 1]?.getTime() ?? endLimitMs;
    const bucketEndMs = Math.min(nextStartMs, endLimitMs);

    while (cursor < timestamps.length && timestamps[cursor]! < startMs) {
      cursor += 1;
    }
    const bySkill = new Map<string, number>();
    const byAgent = new Map<UsageObservationV1["agent"], number>();
    const bySkillAgent = new Map<string, number>();
    let count = 0;
    while (cursor < timestamps.length && timestamps[cursor]! < bucketEndMs) {
      const item = observations[cursor]!;
      const sKey = skillGroupKey(item);
      if (chartSkillKeys.has(sKey)) {
        bySkill.set(sKey, (bySkill.get(sKey) ?? 0) + 1);
      }
      byAgent.set(item.agent, (byAgent.get(item.agent) ?? 0) + 1);
      const saKey = `${sKey}:${item.agent}`;
      bySkillAgent.set(saKey, (bySkillAgent.get(saKey) ?? 0) + 1);
      count += 1;
      cursor += 1;
    }
    return {
      key: bucketKey(start, range.unit),
      label: formatBucketLabel(start, range.unit),
      startAt: start.toISOString(),
      endAt: new Date(bucketEndMs).toISOString(),
      observedUses: count,
      bySkill: [...bySkill.entries()]
        .map(([key, c]) => ({
          key,
          skillRef: identities.get(key)?.skillRef ?? null,
          skillLabel: identities.get(key)?.skillLabel ?? "Unmatched skill",
          observedUses: c,
        }))
        .sort((left, right) => right.observedUses - left.observedUses || left.key.localeCompare(right.key)),
      byAgent: [...byAgent.entries()]
        .map(([agent, c]) => ({ agent, observedUses: c }))
        .sort((left, right) => right.observedUses - left.observedUses || left.agent.localeCompare(right.agent)),
      bySkillAgent: [...bySkillAgent.entries()]
        .map(([key, c]) => {
          const separator = key.lastIndexOf(":");
          return {
            skillKey: key.slice(0, separator),
            agent: key.slice(separator + 1) as UsageSnapshot["topAgents"][number]["agent"],
            observedUses: c,
          };
        })
        .sort((left, right) => right.observedUses - left.observedUses || left.skillKey.localeCompare(right.skillKey)),
    };
  });
}

function buildHourlyActivity(
  observations: UsageObservationV1[],
  timestamps: number[],
): UsageSnapshot["hourlyActivity"] {
  const counts = new Int32Array(7 * 24);
  for (let i = 0; i < observations.length; i++) {
    const date = new Date(timestamps[i]!);
    counts[date.getDay() * 24 + date.getHours()]! += 1;
  }
  return Array.from({ length: 7 * 24 }, (_, index) => ({
    weekday: Math.floor(index / 24),
    hour: index % 24,
    observedUses: counts[index] ?? 0,
  }));
}

function bucketStarts(range: NormalizedUsageRange, observations: UsageObservationV1[]): Date[] {
  if (range.preset === "available") {
    const keys = [...new Set(observations.map((item) => localDateKey(new Date(item.observedAt))))].sort();
    return (keys.length > 0 ? keys : [range.from]).map(localDateStart);
  }
  const starts: Date[] = [];
  const start = new Date(range.startAt);
  const end = new Date(range.endAt);
  for (let cursor = start; cursor <= end && starts.length < 3660; cursor = nextBucket(cursor, range.unit)) {
    starts.push(new Date(cursor));
  }
  return starts;
}

function nextBucket(value: Date, unit: "hour" | "day"): Date {
  const next = new Date(value);
  if (unit === "hour") next.setHours(next.getHours() + 1);
  else next.setDate(next.getDate() + 1);
  return next;
}

function bucketKey(value: Date, unit: "hour" | "day"): string {
  return unit === "hour" ? `${localDateKey(value)}T${String(value.getHours()).padStart(2, "0")}:00` : localDateKey(value);
}

function formatBucketLabel(value: Date, unit: "hour" | "day"): string {
  if (unit === "hour") return `${String(value.getHours()).padStart(2, "0")}:00`;
  return `${value.getMonth() + 1}/${value.getDate()}`;
}

function buildProjectBreakdown(observations: UsageObservationV1[]): UsageSnapshot["projectBreakdown"] {
  const buckets = new Map<
    string,
    {
      projectLabel: string;
      observedUses: number;
      inferredSignals: number;
      activeSkills: Set<string>;
      activeAgents: Set<string>;
      lastObservedAt: string | null;
    }
  >();
  for (const observation of observations) {
    const key = observation.projectRef ?? "__unknown__";
    let bucket = buckets.get(key);
    if (!bucket) {
      bucket = {
        projectLabel: observation.projectLabel || DEFAULT_PROJECT_LABEL,
        observedUses: 0,
        inferredSignals: 0,
        activeSkills: new Set(),
        activeAgents: new Set(),
        lastObservedAt: null,
      };
      buckets.set(key, bucket);
    }
    if (observation.confidence === "observed") {
      bucket.observedUses += 1;
      const skillKey = skillGroupKey(observation);
      if (skillKey !== "__unmatched__") bucket.activeSkills.add(skillKey);
      bucket.activeAgents.add(observation.agent);
      bucket.lastObservedAt = observation.observedAt;
    } else {
      bucket.inferredSignals += 1;
    }
  }
  return [...buckets.entries()]
    .map(([key, bucket]) => ({
      projectRef: key === "__unknown__" ? null : key,
      projectLabel: bucket.projectLabel,
      observedUses: bucket.observedUses,
      inferredSignals: bucket.inferredSignals,
      activeSkills: bucket.activeSkills.size,
      activeAgents: bucket.activeAgents.size,
      lastObservedAt: bucket.lastObservedAt,
    }))
    .sort((left, right) => right.observedUses - left.observedUses || right.inferredSignals - left.inferredSignals);
}

function skillGroupKey(observation: UsageObservationV1): string {
  if (observation.skillRef) {
    return `ref:${observation.skillRef}`;
  }
  const label = observation.skillLabel?.trim();
  return label ? `label:${label.toLowerCase()}` : "__unmatched__";
}

function skillGroupLabel(observation: UsageObservationV1 | undefined): string {
  if (!observation) {
    return "Unmatched skill";
  }
  return observation.skillLabel ?? observation.skillRef ?? "Unmatched skill";
}

function uniqueProjects(observations: UsageObservationV1[]) {
  const projects = new Map<string, { projectRef: string | null; projectLabel: string }>();
  for (const observation of observations) {
    const key = observation.projectRef ?? "__unknown__";
    if (!projects.has(key)) {
      projects.set(key, {
        projectRef: observation.projectRef,
        projectLabel: observation.projectLabel || DEFAULT_PROJECT_LABEL,
      });
    }
  }
  return [...projects.values()];
}

function computeBoundedDateFileWindow(
  range: UsageSnapshotFilters["range"],
): { minDate: string; maxDate: string } | null {
  if (range?.preset === "available") {
    return null;
  }
  const normalized = normalizeRange(range, []);
  const start = new Date(Date.parse(normalized.startAt) - 24 * 60 * 60 * 1000);
  const end = new Date(normalized.filterEndMs + 24 * 60 * 60 * 1000);
  return {
    minDate: start.toISOString().slice(0, 10),
    maxDate: end.toISOString().slice(0, 10),
  };
}

function normalizeRange(
  range: UsageSnapshotFilters["range"],
  observations: UsageObservationV1[],
): NormalizedUsageRange {
  const now = new Date();
  const today = localDateKey(now);
  if (range?.from && range.to) {
    const start = localDateStart(range.from);
    const end = localDateEnd(range.to);
    return {
      from: localDateKey(start),
      to: localDateKey(end),
      startAt: start.toISOString(),
      endAt: end.toISOString(),
      filterEndMs: end.getTime(),
      preset: "custom",
      unit: "day",
    };
  }

  const preset = range?.preset ?? "30d";
  if (preset === "available") {
    let earliestMs = Number.POSITIVE_INFINITY;
    for (const item of observations) {
      const ms = Date.parse(item.observedAt);
      if (Number.isFinite(ms) && ms < earliestMs) {
        earliestMs = ms;
      }
    }
    const start = Number.isFinite(earliestMs)
      ? localDateStart(localDateKey(new Date(earliestMs)))
      : localDateStart(today);
    return {
      from: localDateKey(start),
      to: today,
      startAt: start.toISOString(),
      endAt: now.toISOString(),
      filterEndMs: now.getTime(),
      preset,
      unit: "day",
    };
  }

  if (preset === "24h") {
    const endHour = new Date(now);
    endHour.setMinutes(0, 0, 0);
    const startHour = new Date(endHour);
    startHour.setHours(startHour.getHours() - 23);
    return {
      from: localDateKey(startHour),
      to: today,
      startAt: startHour.toISOString(),
      endAt: endHour.toISOString(),
      filterEndMs: Math.max(endHour.getTime(), now.getTime()),
      preset,
      unit: "hour",
    };
  }

  const days = preset === "today" ? 1 : preset === "7d" ? 7 : preset === "90d" ? 90 : 30;
  const start = localDateStart(today);
  start.setDate(start.getDate() - (days - 1));
  return {
    from: localDateKey(start),
    to: today,
    startAt: start.toISOString(),
    endAt: now.toISOString(),
    filterEndMs: now.getTime(),
    preset,
    unit: "day",
  };
}

function normalizeLimits(limits: UsageSnapshotFilters["limits"]) {
  return {
    topSkills: clampLimit(limits?.topSkills, 20, 100),
    topAgents: clampLimit(limits?.topAgents, 20, 100),
    chartSkills: clampLimit(limits?.chartSkills, 100, 200),
    projects: clampLimit(limits?.projects, 20, 100),
    matrixEntries: clampLimit(limits?.matrixEntries, 5000, 5000),
    recentObservations: clampLimit(limits?.recentObservations, 50, 200),
  };
}

function localDateStart(value: string): Date {
  const parts = value.split("-").map(Number);
  const year = parts[0];
  const month = parts[1];
  const day = parts[2];
  if (year === undefined || month === undefined || day === undefined || ![year, month, day].every(Number.isFinite)) {
    const fallback = new Date();
    fallback.setHours(0, 0, 0, 0);
    return fallback;
  }
  return new Date(year, month - 1, day, 0, 0, 0, 0);
}

function localDateEnd(value: string): Date {
  const date = localDateStart(value);
  date.setDate(date.getDate() + 1);
  date.setMilliseconds(date.getMilliseconds() - 1);
  return date;
}

function localDateKey(value: Date): string {
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, "0")}-${String(value.getDate()).padStart(2, "0")}`;
}

function clampLimit(value: number | undefined, fallback: number, max: number): number {
  const safeValue = typeof value === "number" && Number.isSafeInteger(value) ? value : fallback;
  return Math.max(0, Math.min(max, safeValue));
}

function normalizeCoverageState(input: unknown): UsageCoverageState {
  if (
    typeof input === "object" &&
    input !== null &&
    "schemaVersion" in input &&
    input.schemaVersion === USAGE_SCHEMA_VERSION
  ) {
    const candidate = input as Partial<UsageCoverageState>;
    return {
      schemaVersion: USAGE_SCHEMA_VERSION,
      updatedAt: typeof candidate.updatedAt === "string" ? candidate.updatedAt : null,
      coverage: Array.isArray(candidate.coverage) ? candidate.coverage : [],
      diagnostics: Array.isArray(candidate.diagnostics) ? candidate.diagnostics : [],
    };
  }
  return {
    schemaVersion: USAGE_SCHEMA_VERSION,
    updatedAt: null,
    coverage: [],
    diagnostics: [],
  };
}

const ISO_DATE_ONLY_RE = /^\d{4}-\d{2}-\d{2}$/;
const ISO_DATE_PREFIX_RE = /^\d{4}-\d{2}-\d{2}(?:T|$)/;

function isValidObservationShape(value: unknown): value is UsageObservationV1 {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  const candidate = value as Partial<UsageObservationV1>;
  return candidate.schemaVersion === USAGE_SCHEMA_VERSION &&
    typeof candidate.observationId === "string" &&
    typeof candidate.observedAt === "string" &&
    ISO_DATE_PREFIX_RE.test(candidate.observedAt) &&
    Number.isFinite(Date.parse(candidate.observedAt)) &&
    typeof candidate.agent === "string" &&
    (typeof candidate.skillRef === "string" || candidate.skillRef === null) &&
    (candidate.skillLabel === undefined || typeof candidate.skillLabel === "string") &&
    typeof candidate.evidenceKind === "string" &&
    (candidate.confidence === "observed" || candidate.confidence === "inferred") &&
    typeof candidate.outcome === "string" &&
    typeof candidate.sourceKind === "string" &&
    typeof candidate.parserRevision === "string" &&
    (typeof candidate.projectRef === "string" || candidate.projectRef === null) &&
    typeof candidate.projectLabel === "string";
}

function isValidObservation(value: unknown): value is UsageObservationV1 {
  return isValidObservationShape(value) && JSON.stringify(value).length <= 1024;
}
