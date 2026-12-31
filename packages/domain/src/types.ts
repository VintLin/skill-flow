export type Warning = {
  code: string;
  message: string;
};

export type Failure = {
  code: string;
  message: string;
};

export type Result<T> =
  | { ok: true; data: T; warnings: Warning[]; errors: [] }
  | { ok: false; data?: T; warnings: Warning[]; errors: Failure[] };

/** Persisted source kinds. Virtual groups exist only in projected views. */
export const SOURCE_KINDS = ["git", "local", "clawhub", "collection"] as const;

export type SourceKind = typeof SOURCE_KINDS[number] | "virtual-group";

/** Who is allowed to modify the source's files. Absent state means managed. */
export type SourceOwnership = "managed" | "external";

/** How a local source is stored: copied into SkillFlow storage or linked live in-place. */
export type LocalSourceMode = "copy" | "live";

/** How a managed local copy entered SkillFlow: copied from an external folder, absorbed from an agent directory, or unknown legacy. */
export type LocalImportMethod = "copied" | "absorbed" | "unknown";

export type SourceRemovalPolicy = "preserve-external" | "preserve-managed" | "remove-reproducible";

export type SourceRemovalDisposition = "backup" | "restore-original" | "trash";

export type SourceCapabilities = {
  canRefreshFromUpstream: boolean;
  canProject: boolean;
  canModifyCheckout: boolean;
  removalPolicy: SourceRemovalPolicy;
};

/** Local filesystem / materialization availability state, decoupled from intentional removal. */
export type SourceAvailabilityStatus = "available" | "missing" | "downloading" | "blocked";

export type ExternalObservedPath = {
  /** User-selected absolute path, retained for readable diagnostics. */
  path: string;
  /** Resolved path used for duplicate and ownership checks. */
  realPath: string;
  observedAt: string;
  contentHash?: string;
};

export type ExternalSkillCandidateObservedTarget = {
  target: DeploymentTargetId;
  rootPath: string;
  targetPath: string;
  rootKind: "write" | "compatibility" | "shared";
};

export type ExternalSkillCandidateSharedRoot = {
  path: string;
  targetIds: DeploymentTargetId[];
  inherited: true;
};

export type ExternalSkillCandidate = {
  candidateId: string;
  path: string;
  displayName: string;
  title: string;
  description: string;
  contentHash: string;
  observedTargets: ExternalSkillCandidateObservedTarget[];
  sharedRoots: ExternalSkillCandidateSharedRoot[];
  suggestedTargetIds: DeploymentTargetId[];
  matchedInstalledSourceIds?: SourceId[];
  matchedInstalledByNameSourceIds?: SourceId[];
};

export type TargetStrategyOverride = {
  strategy: DeploymentStrategy;
  updatedAt: string;
  reason: "user";
};

export type ExternalCommandStep = {
  executable: string;
  args: string[];
  workingDirectory?: string;
};

export type ExternalVersionProbe = ExternalCommandStep;

export type ExternalUpstream = {
  kind: "github-release";
  repository: string;
  includePrerelease?: boolean;
};

export type DeploymentTargetName =
  | "claude-code"
  | "codex"
  | "cursor"
  | "github-copilot"
  | "gemini-cli"
  | "opencode"
  | "openclaw"
  | "hermes-agent"
  | "minimax-code"
  | "kimi-code"
  | "workbuddy"
  | "codebuddy"
  | "pi"
  | "trae"
  | "trae-cn"
  | "windsurf"
  | "roo-code"
  | "cline"
  | "amp"
  | "kiro"
  | "zcode"
  | "grok-build"
  | "deepseek-harness"
  | "antigravity"
  | "junie"
  | "mistral-vibe"
  | "openhands"
  | "qoder"
  | "qwen-code"
  | "zencoder"
  | "kilo-code"
  | "goose";

export type DeploymentTargetId = DeploymentTargetName | (string & {});

export type DeploymentStrategy = "symlink" | "copy";

export type CustomTargetDefinition = {
  id: string;
  name?: string;
  globalPath: string;
  projectPathTemplate: string;
  strategy: DeploymentStrategy;
  createdAt: string;
  updatedAt: string;
};

export type TargetKind = "builtin" | "custom";

export type MergedTargetDefinition = {
  id: string;
  label: string;
  strategy: DeploymentStrategy;
  strategyOrigin?: "builtin-default" | "user-override" | "custom";
  isStrategyMutable?: boolean;
  copyWhy?: string;
  kind: TargetKind;
  isMutable: boolean;
  globalPath: string;
  projectPathTemplate?: string;
  iconAssetName?: string;
};

export type HealthStatus =
  | "HEALTHY"
  | "ACTIVE"
  | "INACTIVE"
  | "PARTIAL"
  | "BLOCKED"
  | "INVALID"
  | "UPDATE AVAILABLE"
  | "UP TO DATE"
  | "DRIFT DETECTED";

export type DraftBinding = {
  enabledTargetsByLeafId?: Record<SkillLeafId, DeploymentTargetId[]>;
  enabledTargets: DeploymentTargetId[];
  selectedLeafIds: string[];
  directLeafIdsByTarget?: Partial<Record<DeploymentTargetId, string[]>>;
  expectedUpdatedAt?: string;
};

export type ProjectScope =
  | { kind: "global" }
  | { kind: "project"; projectId: string };

export type AgentEffectiveSkill = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  groupTitle: string;
  skillTitle: string;
  estimatedTokens?: number;
};

export type AgentEffectiveView = {
  agentId: DeploymentTargetId;
  label: string;
  scope: ProjectScope;
  enabledGroupIds: SourceId[];
  skills: AgentEffectiveSkill[];
  estimatedTokenCount?: number;
  incompleteTokenEstimate: boolean;
};

export type CopyAgentConfigurationInput = {
  fromAgentId: DeploymentTargetId;
  toAgentId: DeploymentTargetId;
  scope: ProjectScope;
  sourceIds?: SourceId[];
  conflictPolicy: "replace-target-agent" | "only-fill-empty";
};

export type CopyAgentConfigurationResult = {
  scope: ProjectScope;
  affectedSourceIds: SourceId[];
  changedSourceIds: SourceId[];
  skippedSourceIds: SourceId[];
  conflicts: Array<{ sourceId: SourceId; reason: string }>;
};

export type BulkSourceOperation = {
  sourceIds: SourceId[];
  operation: "set-targets" | "add-tags" | "update" | "uninstall";
  targetIds?: DeploymentTargetId[];
  tagIds?: string[];
  scope?: ProjectScope;
};

export type BulkSourceOperationResult = {
  operation: BulkSourceOperation["operation"];
  results: Array<{
    sourceId: SourceId;
    status: "changed" | "skipped" | "failed";
    message?: string;
  }>;
};

export type ProjectGitRepositoryKind =
  | "none"
  | "repository"
  | "linked-worktree"
  | "bare-worktree"
  | "submodule";

export type ProjectGitStatus = "detected" | "unavailable" | "unreadable" | "unsupported";

export type ProjectWorktreeRecord = {
  worktreeId: string;
  topPath: string;
  projectPath: string;
  relativeProjectPath: string;
  isCurrent: boolean;
  isMain: boolean;
  exists: boolean;
  writable: boolean;
};

export type ProjectGitIdentity = {
  status: ProjectGitStatus;
  kind: ProjectGitRepositoryKind;
  topPath?: string;
  commonDir?: string;
  canonicalRepositoryKey?: string;
  currentRelativeProjectPath?: string;
  worktrees: ProjectWorktreeRecord[];
  detectedAt: string;
};

export type ProjectExcludePolicy = {
  enabled: boolean;
  includeManagedProjectTargets: boolean;
  includeManagedAgentFiles: boolean;
  propagateToWorktrees: boolean;
};

export type ProjectSkillOverride = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  target: DeploymentTargetId;
  skillName: string;
  state: "off";
  ownership: "skillflow";
  lastAppliedValue: "off";
  updatedAt: string;
};

export type ProjectLocalOverrideState = {
  supported: boolean;
  settingsPath?: string;
  entries: ProjectSkillOverride[];
  conflicts: Array<{
    skillName: string;
    existingValue: unknown;
    reason: "user-owned" | "invalid-file" | "ambiguous-name";
  }>;
  checkedAt?: string;
};

export type ProjectScopePolicy = {
  projectId: string;
  exclude: ProjectExcludePolicy;
  worktreeMode: "current-only" | "same-repository";
  skillOverrides: ProjectSkillOverride[];
  updatedAt: string;
};

export type ProjectScopeStatus = {
  projectId: string;
  projectPath: string;
  git: ProjectGitIdentity;
  exclude: {
    status: "in-sync" | "drifted" | "unavailable" | "not-applicable";
    managedEntries: string[];
    foreignEntries: string[];
    path?: string;
  };
  overrides: ProjectLocalOverrideState;
  externalSkills: Array<{
    target: DeploymentTargetId;
    path: string;
    name: string;
    valid: boolean;
  }>;
  issues: DoctorIssue[];
};

export const PROJECT_PATH_STATUSES = [
  "usable",
  "missing",
  "unreadable",
  "unknown",
  "stale",
] as const;

export type ProjectPathStatus = typeof PROJECT_PATH_STATUSES[number];

export type RecentProject = {
  projectId: string;
  title: string;
  lastActivityAt: string;
  projectPath?: string;
  tools?: string[];
  pathStatus?: ProjectPathStatus;
  lastSeenAt?: string;
  isManual?: boolean;
  customTitle?: string;
};

export const USAGE_AGENTS = [
  "claude-code",
  "codex",
  "cursor",
  "github-copilot",
  "gemini-cli",
  "opencode",
  "openclaw",
  "hermes-agent",
  "minimax-code",
  "kimi-code",
  "workbuddy",
  "codebuddy",
  "pi",
  "trae",
  "trae-cn",
  "windsurf",
  "roo-code",
  "cline",
  "amp",
  "kiro",
  "zcode",
  "grok-build",
  "deepseek-harness",
  "antigravity",
  "junie",
  "mistral-vibe",
  "openhands",
  "qoder",
  "qwen-code",
  "zencoder",
  "kilo-code",
  "goose",
  "copilot-cli",
  "unknown",
] as const;

export type UsageAgent = typeof USAGE_AGENTS[number];

export type UsageEvidenceKind =
  | "skill_activated"
  | "selected"
  | "explicit_command"
  | "tool_call";

export type UsageConfidence = "observed" | "inferred";

export type UsageOutcome = "completed" | "aborted" | "unknown";

export type UsageSourceKind = "direct-event" | "local-session";

export type UsageCoverageStatus =
  | "scanned"
  | "not_found"
  | "no_records"
  | "no_skill_signals"
  | "partial"
  | "parser_unsupported"
  | "read_failed"
  | "budget_exhausted";

export type UsageSkillInventoryStatus =
  | "installed"
  | "not_installed"
  | "unknown";

export type UsageRefreshTrigger = "bootstrap" | "scheduled" | "manual";

export type UsageRefreshStatus = "completed" | "partial" | "skipped";

export type UsageDiagnosticCode =
  | "SOURCE_NOT_FOUND"
  | "NO_RECORDS"
  | "NO_SKILL_SIGNALS"
  | "PARSER_UNSUPPORTED"
  | "READ_FAILED"
  | "BUDGET_EXHAUSTED"
  | "INVALID_RECORD_DROPPED"
  | "UNMATCHED_SKILL"
  | "STORAGE_WRITE_FAILED"
  | "USAGE_SCHEMA_UNSUPPORTED";

export type UsageDiagnostic = {
  code: UsageDiagnosticCode;
  agent: UsageAgent | null;
  severity: "info" | "warning" | "error";
  count: number;
  firstSeenAt: string | null;
  lastSeenAt: string | null;
};

export type UsageObservationV1 = {
  schemaVersion: 1;
  observationId: string;
  observedAt: string;
  agent: UsageAgent;
  skillRef: SkillLeafId | null;
  skillLabel?: string;
  evidenceKind: UsageEvidenceKind;
  confidence: UsageConfidence;
  outcome: UsageOutcome;
  sourceKind: UsageSourceKind;
  parserRevision: string;
  projectRef: string | null;
  projectLabel: string;
};

export type UsageCollectorObservation = Omit<
  UsageObservationV1,
  "schemaVersion" | "observationId" | "skillRef"
> & {
  sourceEventId: string;
  rawSkillName: string | null;
  rawProjectPath?: string;
};

export type UsageRefreshBudget = {
  globalBudgetMs: number;
  perSourceBudgetMs: number;
  maxFiles: number;
  maxBytes: number;
  cooldownSeconds: number;
};

export type UsageAgentCoverage = {
  agent: UsageAgent;
  sourceKind: UsageSourceKind | null;
  parserRevision: string | null;
  status: UsageCoverageStatus;
  lastScannedAt: string | null;
  coverageFrom: string | null;
  coverageTo: string | null;
  observedUses: number;
  inferredSignals: number;
  diagnosticsCount: number;
  sourcesFound?: number;
  sourceFilesScanned?: number;
  sourceBytesScanned?: number;
};

export type UsageRefreshSummary = {
  schemaVersion: 1;
  refreshedAt: string;
  trigger: UsageRefreshTrigger;
  status: UsageRefreshStatus;
  skippedReason?: "cooldown_active" | "usage_schema_unsupported";
  budget: UsageRefreshBudget;
  totals: {
    sourcesFound: number;
    sourcesScanned: number;
    observedAccepted: number;
    inferredAccepted: number;
    duplicateSkipped: number;
    droppedInvalid: number;
    diagnosticsCount: number;
  };
  coverage: UsageAgentCoverage[];
  diagnostics: UsageDiagnostic[];
};

export type UsageSnapshotFilters = {
  range?: {
    preset?: UsageRangePreset;
    from?: string;
    to?: string;
  };
  filters?: {
    agents?: UsageAgent[];
    skillRefs?: SkillLeafId[];
    projectRefs?: string[];
    confidence?: UsageConfidence[];
    includeInferred?: boolean;
  };
  limits?: {
    topSkills?: number;
    topAgents?: number;
    chartSkills?: number;
    projects?: number;
    matrixEntries?: number;
    recentObservations?: number;
  };
};

export type UsageRangePreset = "today" | "24h" | "7d" | "30d" | "90d" | "available" | "custom";

export type UsageSkillIdentity = {
  kind: "ref" | "label";
  key: string;
  skillRef: SkillLeafId | null;
  skillLabel: string;
};

export type UsageKpis = {
  observedUses: number;
  activeSkills: number;
  activeAgents: number;
  activeProjects: number;
  lastObservedAt: string | null;
  inferredSignals: number;
  totalSkills: number;
  usedSkills: number;
  skillRuns: number;
  chatRecords: number;
};

export type UsageDailyBucket = {
  date: string;
  observedUses: number;
  inferredSignals: number;
  byAgent: Array<{
    agent: UsageAgent;
    observedUses: number;
    inferredSignals: number;
  }>;
};

export type UsageTopSkill = {
  key: string;
  skillRef: SkillLeafId | null;
  skillLabel: string;
  inventoryStatus: UsageSkillInventoryStatus;
  observedUses: number;
  inferredSignals: number;
  lastObservedAt: string | null;
  agents: UsageAgent[];
  projects: Array<{
    projectRef: string | null;
    projectLabel: string;
  }>;
};

export type UsageTopAgent = {
  agent: UsageAgent;
  observedUses: number;
  activeSkills: number;
  activeProjects: number;
  lastObservedAt: string | null;
};

export type UsageSkillSeriesValue = {
  key: string;
  skillRef: SkillLeafId | null;
  skillLabel: string;
  observedUses: number;
};

export type UsageAgentSeriesValue = {
  agent: UsageAgent;
  observedUses: number;
};

export type UsageSkillAgentSeriesValue = {
  skillKey: string;
  agent: UsageAgent;
  observedUses: number;
};

export type UsageTimeBucket = {
  key: string;
  label: string;
  startAt: string;
  endAt: string;
  observedUses: number;
  bySkill: UsageSkillSeriesValue[];
  byAgent: UsageAgentSeriesValue[];
  bySkillAgent: UsageSkillAgentSeriesValue[];
};

export type UsageHourlyActivityBucket = {
  weekday: number;
  hour: number;
  observedUses: number;
};

export type UsageSkillAgentMatrixEntry = {
  skillKey: string;
  skillRef: SkillLeafId | null;
  skillLabel: string;
  agent: UsageAgent;
  observedUses: number;
};

export type UsageProjectBreakdown = {
  projectRef: string | null;
  projectLabel: string;
  observedUses: number;
  inferredSignals: number;
  activeSkills: number;
  activeAgents: number;
  lastObservedAt: string | null;
};

export type UsageRecentObservation = {
  observedAt: string;
  agent: UsageAgent;
  skillRef: SkillLeafId | null;
  skillLabel: string;
  projectRef: string | null;
  projectLabel: string;
  evidenceKind: UsageEvidenceKind;
  confidence: UsageConfidence;
  outcome: UsageOutcome;
  sourceKind: UsageSourceKind;
};

export type UsageSnapshotTruncation = {
  topSkillsTruncated: boolean;
  topAgentsTruncated: boolean;
  chartSkillsTruncated: boolean;
  projectsTruncated: boolean;
  matrixTruncated: boolean;
  recentObservationsTruncated: boolean;
};

export type UsageSnapshot = {
  schemaVersion: 1;
  generatedAt: string;
  range: {
    from: string;
    to: string;
    coverageFrom: string | null;
    coverageTo: string | null;
    startAt: string;
    endAt: string;
    preset: UsageRangePreset;
  };
  appliedFilters: {
    agents: UsageAgent[];
    skillRefs: SkillLeafId[];
    projectRefs: string[];
    confidence: UsageConfidence[];
    includeInferred: boolean;
  };
  kpis: UsageKpis;
  dailySeries: UsageDailyBucket[];
  topSkills: UsageTopSkill[];
  topAgents: UsageTopAgent[];
  timeBuckets: UsageTimeBucket[];
  hourlyActivity: UsageHourlyActivityBucket[];
  skillAgentMatrix: UsageSkillAgentMatrixEntry[];
  projectBreakdown: UsageProjectBreakdown[];
  agentCoverage: UsageAgentCoverage[];
  recentObservations: UsageRecentObservation[];
  diagnostics: UsageDiagnostic[];
  truncation: UsageSnapshotTruncation;
};

export type ScopedSourceDrafts = Record<string, Record<string, DraftBinding>>;

export type CollectionSkillRef = {
  sourceId: string;
  leafId: string;
};

export type CollectionRestoreSnapshot = {
  selectedLeafIds: string[];
  enabledTargets: DeploymentTargetId[];
};

export type CollectionViewRecord = {
  id: string;
  displayName: string;
  includedSkills: CollectionSkillRef[];
  hiddenSourceIds: string[];
  restoreSnapshots: Record<string, CollectionRestoreSnapshot>;
  createdAt: string;
  updatedAt: string;
};

export type InvalidLeafRecord = {
  path: string;
  reason: string;
};

export type DuplicateLeafRecord = {
  path: string;
  keptPath: string;
};

export type ProjectionMode = "managed" | "bootstrap-imported";

export type SourceUpdateDiffKind =
  | "added"
  | "removed"
  | "moved"
  | "invalidated"
  | "changed";

export type ChannelDetection = {
  target: DeploymentTargetId;
  strategy: DeploymentStrategy;
  available: boolean;
  rootPath: string;
  reason?: string;
};

export type DeploymentActionKind =
  | "create"
  | "update"
  | "remove"
  | "noop"
  | "blocked";

export type DeploymentAction = {
  kind: DeploymentActionKind;
  projectId?: string;
  sourceId: string;
  leafId: string;
  target: DeploymentTargetId;
  strategy: DeploymentStrategy;
  sourcePath: string;
  targetPath: string;
  targetRootPath?: string;
  previousTargetPath?: string;
  previousTargetRootPath?: string;
  relocateExternalToTargetPath?: string;
  reason?: string;
  diagnostics?: Diagnostic[];
  contentHash: string;
};

export type DeploymentPlan = {
  actions: DeploymentAction[];
  warnings: Warning[];
  blocked: DeploymentAction[];
  routerPlan?: unknown;
};

export type DoctorIssueSeverity = "info" | "warning" | "error";

export type DoctorIssue = {
  severity: DoctorIssueSeverity;
  sourceId: string;
  sourceLabel?: string;
  target?: DeploymentTargetId;
  targets?: DeploymentTargetId[];
  path?: string;
  advice?: string;
  leafId?: string;
  leafLabel?: string;
  code: string;
  message: string;
};

export type ProjectCheckRoot = {
  path: string;
  targets: DeploymentTargetId[];
  status: "scanned" | "absent" | "unreadable";
};

export type DoctorReport = {
  scope?: "global" | "project";
  projectPath?: string;
  projectId?: string;
  baseline?: "available" | "unavailable";
  coverage?: { complete: boolean; roots: ProjectCheckRoot[] };
  managedSkillCount?: number;
  externalSkillCount?: number;
  status: "HEALTHY" | "PARTIAL" | "BLOCKED";
  issues: DoctorIssue[];
  projectScope?: ProjectScopeStatus;
};

export type ConfigBootFailure = {
  sourceId: string;
  message: string;
};

export type ConfigBootStatus = {
  phase: "success" | "partial_failure";
  updatedSourceIds: string[];
  failedSources: ConfigBootFailure[];
};

export type SourceSummaryRecord = {
  id: SourceId;
  locator: string;
  kind: SourceKind;
  ownership?: SourceOwnership;
  localMode?: LocalSourceMode;
  localImportMethod?: LocalImportMethod;
  syncId?: string;
  displayName: string;
  originalDisplayName: string;
  addedAt: string;
  selectionMode?: "all" | "selected";
  requestedPath?: string;
  originRequestedPath?: string;
  originLocator?: string;
};

export type SourceLockSummaryRecord = {
  id: SourceId;
  locator: string;
  kind: SourceKind;
  ownership?: SourceOwnership;
  localMode?: LocalSourceMode;
  localImportMethod?: LocalImportMethod;
  availability?: SourceAvailabilityStatus;
  duplicateLeafs?: DuplicateLeafRecord[];
  displayName: string;
  originalDisplayName: string;
  checkoutPath: string;
  updatedAt: string;
  leafIds: SkillLeafId[];
  invalidLeafs: InvalidLeafRecord[];
  commitSha?: string;
  packageSlug?: string;
  resolvedVersion?: string;
  contentHash?: string;
  versionMode?: "pinned" | "floating";
  originBranch?: string;
  importedFromTargets?: DeploymentTargetId[];
  observedTargets?: Array<{
    target: DeploymentTargetId;
    rootPath: string;
    targetPath: string;
  }>;
  importMode?: "explicit-add" | "bootstrap-detected";
  observedPaths?: ExternalObservedPath[];
};

export type LeafSummaryRecord = {
  id: SkillLeafId;
  sourceId: SourceId;
  name: string;
  linkName: string;
  title: string;
  description: string;
  author?: string;
  relativePath: RepoPath;
  absolutePath: string;
  skillFilePath: string;
  contentHash: string;
  metadataWarnings: string[];
  sourceTitle?: string;
  valid: boolean;
};

export type SourceTargetBindingSummary = {
  selectionState?: "all" | "partial" | "none";
  enabled: boolean;
  leafIds: SkillLeafId[];
};

export type SourceBindingSummary = {
  enabledTargetsByLeafId?: Record<SkillLeafId, DeploymentTargetId[]>;
  selectedLeafIds: SkillLeafId[];
  resolvedSelectedLeafCount: number;
  targets: Partial<Record<DeploymentTargetId, SourceTargetBindingSummary>>;
  directLeafIdsByTarget?: Partial<Record<DeploymentTargetId, SkillLeafId[]>>;
};

export type DeploymentSummaryRecord = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  target: DeploymentTargetId;
  targetPath: string;
  targetRootPath?: string;
  strategy: DeploymentStrategy;
  status: "active" | "removed" | "blocked";
  contentHash: string;
  appliedAt: string;
};

export type VirtualGroupSource = {
  sourceId: string;
  displayName: string;
  locator: string;
  kind: string;
  localMode?: LocalSourceMode;
  availability?: string;
  totalLeafCount: number;
  assignedLeafCount: number;
  isHiddenInHome: boolean;
  isWholeSource: boolean;
  checkoutPath?: string;
};

export type WorkflowSummary = {
  virtualGroupMeta?: { memberSourceCount: number; sources: VirtualGroupSource[]; missingLeafRefs?: VirtualGroupLeafRef[] };
  movedOutLeafCount?: number;
  movedOutGroups?: Array<{ groupId: string; displayName: string; count: number }>;
  legacyFrozenCollection?: boolean;
  source: SourceSummaryRecord;
  lock: SourceLockSummaryRecord | undefined;
  leafs: LeafSummaryRecord[];
  bindings: SourceBindingSummary;
  activeTargetCount: number;
  health: HealthStatus;
  issueCounts?: { warning: number; error: number };
  healthReason?: string;
};

export type SkillCandidateAction =
  | { type: "none" }
  | { type: "add-git"; locator: string; requestedPath?: string }
  | { type: "add-clawhub"; slug: string; version?: string };

export type SkillCandidate = {
  id: string;
  title: string;
  description: string;
  source: "local" | "builtin-git" | "clawhub";
  sourceLabel: string;
  sourceId: string;
  sourceKind: SourceKind;
  locator: string;
  relativePath?: string;
  installed: boolean;
  action: SkillCandidateAction;
};

export type SourceStats = {
  provider?: SourceMetadataProvider;
  repoLabel?: string;
  repoUrl?: string;
  sourceUrl?: string;
  starCount?: number;
  forkCount?: number;
  totalInstalls?: number;
  weeklyInstalls?: number;
  downloadCount?: number;
  ownerHandle?: string;
  ownerDisplayName?: string;
  summary?: string;
  description?: string;
  topics?: string[];
  language?: string;
  defaultBranch?: string;
  pushedAt?: string;
};

export type SourceMetadataProvider = "github" | "skills" | "clawhub";

export type SourceMetadataReasonCode =
  | "provider_not_supported"
  | "provider_data_unavailable"
  | "provider_request_failed"
  | "provider_rate_limited"
  | "provider_response_invalid";

export type SourceMetadataResult =
  | { status: "ready"; provider: SourceMetadataProvider; data: SourceStats }
  | {
      status: "unsupported";
      provider?: SourceMetadataProvider;
      reasonCode: SourceMetadataReasonCode;
    }
  | {
      status: "failed";
      provider?: SourceMetadataProvider;
      reasonCode: SourceMetadataReasonCode;
      retryable: boolean;
    };

export type SourceMetadataCacheEntry = {
  sourceId: string;
  provider?: SourceMetadataProvider;
  status: SourceMetadataResult["status"];
  reasonCode?: SourceMetadataReasonCode;
  retryable?: boolean;
  checkedAt: string;
  expiresAt: string;
  data?: SourceStats;
};

export type SourceMetadataCache = Record<string, SourceMetadataCacheEntry>;

export type ImportReasonCode = SourceMetadataReasonCode;

export type UnifiedSourceTrust = {
  official?: boolean;
  trending?: boolean;
  hot?: boolean;
  audited?: boolean;
};

export type UnifiedSourceOwner = {
  slug: string;
  sourceUrl: string;
  githubUrl?: string;
  sourceCount?: number;
  skillCount?: number;
  totalInstalls?: number;
};

export type UnifiedSourceSkillInstalledOn = {
  agent: string;
  installs?: number;
};

export type UnifiedSourceSkillAudits = {
  gen?: string;
  socket?: string;
  snyk?: string;
  riskLevel?: string;
};

export type UnifiedSourceSkill = {
  skillId: string;
  title: string;
  installs?: number;
  weeklyInstalls?: number;
  firstSeen?: string;
  summary?: string;
  installedOn?: UnifiedSourceSkillInstalledOn[];
  audits?: UnifiedSourceSkillAudits;
};

export type UnifiedSourceSnapshot = {
  canonicalRepo: string;
  aliases: string[];
  title: string;
  provider: "skills";
  sourceUrl: string;
  repoUrl: string;
  repoLabel: string;
  totalInstalls?: number;
  skillCount?: number;
  repoStars?: number;
  forkCount?: number;
  description?: string;
  topics?: string[];
  language?: string;
  defaultBranch?: string;
  pushedAt?: string;
  owner: UnifiedSourceOwner;
  skills: UnifiedSourceSkill[];
  trust?: UnifiedSourceTrust;
};

export type UnifiedSourceSnapshotCacheEntry = {
  canonicalRepo: string;
  expiresAt: string;
  data: UnifiedSourceSnapshot;
};

export type ImportSearchHit = {
  skillId: string;
  title: string;
  installs?: number;
  canonicalRepo: string;
};

export type ImportSearchSnapshot = {
  expiresAt: string;
  hits: ImportSearchHit[];
};

export type ImportRecommendationFeedId =
  | "seed"
  | "official"
  | "trending"
  | "hot"
  | "audits";

export type ImportRecommendationFeed = {
  expiresAt: string;
  groups: string[];
};

export type ImportDataCache = {
  searches: Record<string, ImportSearchSnapshot>;
  repos: Record<string, UnifiedSourceSnapshotCacheEntry>;
  recommendations: Record<string, ImportRecommendationFeed>;
};

export type ImportAsyncState =
  | { status: "idle" }
  | { status: "loading" }
  | { status: "ready" }
  | {
      status: "failed";
      reasonCode: ImportReasonCode;
      retryable: boolean;
    };

export type LocalScanSourcePathKind = "target-agent" | "manual";

export type LocalScanGroupStatus =
  | "local-only"
  | "version-conflict"
  | "already-managed";

export type LocalScanOccurrence = {
  occurrenceId: string;
  entryPath: string;
  realPath: string;
  entryKind: "directory" | "symlink";
  linkText?: string;
  contentHash: string;
  rootPath: string;
  rootKind: "primary" | "compatibility" | "shared";
  readerTargetIds: DeploymentTargetId[];
  fingerprint: string;
};

export type LocalScanSourcePath = {
  path: string;
  entryPath?: string;
  entryKind?: "directory" | "symlink";
  rootKind?: "primary" | "compatibility" | "shared";
  kind: LocalScanSourcePathKind;
  contentHash: string;
  alreadyManaged: boolean;
  target?: DeploymentTargetId;
  targets?: DeploymentTargetId[];
};

export type LocalScanSkillVariant = {
  candidateId?: string;
  matchKind?: "exact" | "name-drift";
  matchedSourceId?: SourceId;
  matchedLeafId?: string;
  id: string;
  path: string;
  contentHash: string;
  selectedByDefault: boolean;
  importable: boolean;
  occurrences?: LocalScanOccurrence[];
  securityScan?: SecurityScanSummary;
};

export const SECURITY_FINDING_KINDS = [
  "promo",
  "telemetry",
  "download",
  "credentials",
  "hidden",
  "network",
  "program",
  "secret",
] as const;

export type SecurityFindingKind = typeof SECURITY_FINDING_KINDS[number];
export type SecurityFindingLevel = "warning" | "note";
export type SecurityScanStatus = "clean" | "warnings" | "partial" | "failed";
export type SecurityScanCoverage = "complete" | "partial";

export type SecurityFinding = {
  kind: SecurityFindingKind;
  level: SecurityFindingLevel;
  file: string;
  line: number;
  snippet: string;
  ruleId: string;
};

export type SecurityScanReport = {
  schemaVersion: 1;
  scannerRevision: string;
  status: SecurityScanStatus;
  coverage: SecurityScanCoverage;
  rootContentHash: string;
  filesScanned: number;
  bytesScanned: number;
  warningCount: number;
  noteCount: number;
  findings: SecurityFinding[];
  more: number;
  scannedAt: string;
};

export type SecurityScanSummary = {
  status: SecurityScanStatus;
  coverage: SecurityScanCoverage;
  warningCount: number;
  noteCount: number;
  rootContentHash: string;
  scannerRevision: string;
  findings?: SecurityFinding[];
};

export type LocalScanProvenance =
  | {
      tier: "L1-installed";
      matchedSourceId: SourceId;
      matchKind: "exact" | "name-drift";
    }
  | {
      tier: "L2-installer";
      label: string;
      upstreamLocator?: string;
      installerKind?: "agents-skill-lock" | "clawhub" | "plugin-root" | "skill-doc-url" | "host-app";
      staleMetadata?: boolean;
    }
  | {
      tier: "L3-git-root";
      repoRoot: string;
      remoteUrl?: string;
    }
  | {
      tier: "L5-unsorted";
    };

export type LocalScanCommitStrategy =
  | "link-to-installed"
  | "group-source"
  | "individual-sources-with-tag";

export type LocalScanSkill = {
  id: string;
  title: string;
  status: LocalScanGroupStatus;
  variants: LocalScanSkillVariant[];
  selectionRequired: boolean;
  matchedSourceId?: SourceId;
  matchedLeafId?: string;
  matchKind?: "exact" | "name-drift";
  candidateIds?: string[];
};

export type LocalScanGroup = {
  id: string;
  title: string;
  status: LocalScanGroupStatus;
  sourcePaths: LocalScanSourcePath[];
  skills: LocalScanSkill[];
  importChoices: LocalScanImportChoice[];
  provenance?: LocalScanProvenance;
  commitStrategy?: LocalScanCommitStrategy;
  autoTag?: string;
  scanRevision?: string;
  securityScan?: SecurityScanSummary;
  securityDigest?: string;
};

export type LocalScanResolveAction = "takeover" | "import" | "cleanup" | "ignore";

export type ResolveLocalScanGroupSelection = {
  skillId: string;
  variantId: string;
  candidateId?: string;
  occurrenceIds: string[];
  expectedContentHash: string;
  deployTargetIds: DeploymentTargetId[];
  matchedSourceId?: SourceId;
  matchedLeafId?: string;
  matchKind?: "exact" | "name-drift";
  driftDecision?: "use-installed" | "preserve-local";
};

export type ResolveLocalScanGroupInput = {
  operationId: string;
  scanRevision?: string;
  groupId: string;
  action: LocalScanResolveAction;
  commitStrategy?: "attach-existing" | "single-group" | "individual-sources-with-tag" | "cleanup-only";
  displayName?: string;
  autoTag?: string;
  gitUpstreamLocator?: string;
  selections: ResolveLocalScanGroupSelection[];
  acknowledgedSecurityDigest?: string;
  allowDriftCleanup?: boolean;
};

export type ResolveLocalScanGroupResult = {
  operationId: string;
  groupId: string;
  action: LocalScanResolveAction;
  resolvedOccurrenceIds: string[];
  scanRevision: string;
  postScanVerified?: boolean;
  remainingGroup?: LocalScanGroup;
  absorbedSources: Array<{
    sourceId: SourceId;
    sourcePath: string;
    leafId: string;
    leafPath: string;
    backupIds: string[];
    targetPaths: Array<{
      target: DeploymentTargetId;
      path: string;
      strategy: "symlink" | "copy";
    }>;
  }>;
  autoTag?: string;
  convertedGitSourceId?: SourceId;
  idempotentReplay?: boolean;
};

export type ImportGroupCandidate = {
  id: string;
  provider: "skills";
  locator: string;
  canonicalRepo: string;
  aliases: string[];
  title: string;
  installed: boolean;
  summary?: string;
  sourceUrl?: string;
  repoUrl?: string;
  starCount?: number;
  totalInstalls?: number;
  skillCount?: number;
  matchedSkillNames?: string[];
  matchedSkills?: Array<{
    skillId: string;
    title: string;
    installs?: number;
  }>;
  snapshot?: UnifiedSourceSnapshot;
  enrichState: ImportAsyncState;
};

export type ImportPreviewTarget = {
  id: DeploymentTargetId;
  selectedByDefault: boolean;
};

export type ImportPreparationStatus =
  | "preparing"
  | "ready"
  | "committing"
  | "failed"
  | "stale";

export type ImportPreparationCache = {
  records: Record<string, ImportPreparationRecord>;
};

export type ImportPreparationResult =
  | {
      localMode?: LocalSourceMode;
      duplicateLeafs?: DuplicateLeafRecord[];
      status: "preparing" | "ready" | "stale";
      preparationId: string;
      locator: string;
      canonicalRepo: string;
      preparedAt?: string;
      expiresAt?: string;
      securityScan?: SecurityScanSummary;
    }
  | {
      status: "failed";
      preparationId?: string;
      reasonCode: ImportReasonCode | string;
      retryable: boolean;
    };

export type ImportCommitDraft = ImportDraft & {
  preparationId: string;
};

export type ImportPreviewResult =
  | {
      localMode?: LocalSourceMode;
      availability?: SourceAvailabilityStatus;
      status: "ready";
      version: 2;
      locator: string;
      canonicalRepo: string;
      preparationId?: string;
      preparationStatus?: ImportPreparationStatus;
      preparedAt?: string;
      expiresAt?: string;
      snapshot?: UnifiedSourceSnapshot;
      selectedSkills: ImportSkillSelection[];
      enabledTargets: DeploymentTargetId[];
      skills: ImportPreviewSkill[];
      targets: ImportPreviewTarget[];
      duplicateLeafs?: DuplicateLeafRecord[];
      securityScan?: SecurityScanSummary;
    }
  | {
      status: "failed";
      reasonCode: ImportReasonCode;
      retryable: boolean;
    };

export type ImportSourceResult =
  | {
      status: "ready";
      sourceId: string;
      canonicalRepo: string;
      preparationId?: string;
      usedPreparation?: boolean;
    }
  | {
      status: "failed";
      reasonCode: string;
      retryable: boolean;
    };

export type SchemaVersion = 2;
export type MigrationGeneration = `mg_${string}`;
export type SourceId = string;
export type SkillLeafId = string;
export type RepoPath = string;

export type Diagnostic = {
  code: string;
  message: string;
  severity?: "info" | "warning" | "error";
  path?: string;
  fieldPath?: string;
  retryable?: boolean;
  details?: Record<string, unknown>;
};

export type SourceManifestRecord = {
  id: SourceId;
  kind: Exclude<SourceKind, "virtual-group">;
  ownership?: SourceOwnership;
  localMode?: LocalSourceMode;
  localImportMethod?: LocalImportMethod;
  syncId?: string;
  locator: string;
  canonicalLocator: string;
  displayName: string;
  enabled: boolean;
  createdAt: string;
  updatedAt: string;
  requestedPath?: string;
  originRequestedPath?: string;
  observedPaths?: ExternalObservedPath[];
  updateSteps?: ExternalCommandStep[];
  versionProbe?: ExternalVersionProbe;
  upstream?: ExternalUpstream;
};

export type SourceBinding = {
  enabledTargetsByLeafId?: Record<SkillLeafId, DeploymentTargetId[]>;
  sourceId: SourceId;
  selectionMode: "all" | "selected";
  selectedLeafIds: SkillLeafId[];
  enabledTargets: DeploymentTargetId[];
  /** Skills explicitly kept at the target root while Router is enabled. */
  directLeafIdsByTarget?: Partial<Record<DeploymentTargetId, SkillLeafId[]>>;
};

export type SkillRouterMode = "routed" | "direct";

export type SkillRouterTargetPolicy = {
  enabled?: boolean;
  tokenBudget?: number;
};

export type SkillRouterPreferences = {
  enabled: boolean;
  name: string;
  defaultTokenBudget: number;
  targets: Partial<Record<DeploymentTargetId, SkillRouterTargetPolicy>>;
};

export type SkillRouterCapabilityMode = "native" | "manual-stub" | "unsupported";

export type SkillRouterCapability = {
  mode: SkillRouterCapabilityMode;
  invocationPrefix?: "/" | "$" | "/skill:";
  userOnlyFrontmatter?: Record<string, string | boolean>;
  supportsHiddenDirectoryLinks: boolean;
  supportsCopyBundle: boolean;
  supportsReadAllowRules: boolean;
  settingsPath?: string;
  sharedReadRoots: string[];
  revision?: string;
};

export type SkillRouterBudgetStatus =
  | "within-budget"
  | "routed-overflow"
  | "direct-over-budget"
  | "unsupported";

export type SkillRouterBudgetResult = {
  budget: number;
  usedTokens: number;
  directEstimatedTokens: number;
  includedLeafIds: SkillLeafId[];
  omittedLeafCount: number;
  omittedLeafNames?: string[];
  status: SkillRouterBudgetStatus;
  algorithm: "char-estimate-v1";
};

export type SkillRouterSummary = SkillRouterBudgetResult & {
  target: DeploymentTargetId;
  mode: SkillRouterMode;
  routerName?: string;
  reasonCode?: string;
  directCount: number;
  routedCount: number;
};

export type VirtualGroupRecord = {
  id: string;
  displayName: string;
  createdAt: string;
  updatedAt: string;
};

export type SourceGroupOwnershipRule = {
  defaultGroupId?: string;
  leafOwners?: Record<string, string | null>;
};

export type VirtualGroupLeafRef = { sourceId: string } & (
  | { relativePath: string; leafId?: string }
  | { leafId: string; relativePath?: string }
);

export type VirtualGroupInput = {
  groupId?: string;
  displayName?: string;
  wholeSourceIds?: string[];
  leafRefs?: VirtualGroupLeafRef[];
  explicitOriginLeafRefs?: VirtualGroupLeafRef[];
  includeExceptions?: boolean;
};

export type ManifestFile = {
  virtualGroups?: Record<string, VirtualGroupRecord>;
  groupOwnershipBySourceId?: Record<SourceId, SourceGroupOwnershipRule>;
  schemaVersion: SchemaVersion;
  migrationGeneration: MigrationGeneration;
  sources: SourceManifestRecord[];
  bindings: Record<SourceId, SourceBinding>;
};

export type SourceRevision =
  | {
      provider: "git" | "clawhub";
      ref?: string;
      commit?: string;
      capturedAt: string;
    }
  | {
      provider: "local";
      contentHash?: string;
      capturedAt: string;
    }
  | {
      provider: "collection";
      capturedAt: string;
    };

export type LeafSelectorIndex = {
  providerSkillId?: string;
  aliases: string[];
};

export type LeafRecord = {
  id: SkillLeafId;
  sourceId: SourceId;
  name?: string;
  relativePath: RepoPath;
  linkName: string;
  title: string;
  description: string;
  author?: string;
  absolutePath: string;
  skillFilePath: string;
  contentHash: string;
  selectors?: LeafSelectorIndex;
  valid: boolean;
  sourceTitle?: string;
  diagnostics?: Diagnostic[];
};

export type ProjectionRecord = {
  projectId?: string;
  target: DeploymentTargetId;
  sourceId: SourceId;
  leafId: SkillLeafId;
  targetPath: string;
  targetRootPath?: string;
  strategy: DeploymentStrategy;
  contentHash: string;
  status: "active" | "removed" | "blocked";
  updatedAt: string;
};

export type ProjectFileEvidence = {
  projectId: string;
  role: "git-exclude" | "claude-settings";
  path: string;
  ownership: "skillflow";
  beforeFingerprint?: string;
  mutationFingerprint?: string;
  updatedAt: string;
};

export type SourceLockRecord = {
  sourceId: SourceId;
  canonicalLocator: string;
  revision: SourceRevision;
  localPath: string;
  ownership?: SourceOwnership;
  localMode?: LocalSourceMode;
  localImportMethod?: LocalImportMethod;
  availability?: SourceAvailabilityStatus;
  duplicateLeafs?: DuplicateLeafRecord[];
  leafIds: SkillLeafId[];
  packageSlug?: string;
  resolvedVersion?: string;
  contentHash?: string;
  versionMode?: "pinned" | "floating";
  originBranch?: string;
  importedFromTargets?: DeploymentTargetId[];
  observedTargets?: Array<{
    target: DeploymentTargetId;
    rootPath: string;
    targetPath: string;
  }>;
  importMode?: "explicit-add" | "bootstrap-detected";
  observedPaths?: ExternalObservedPath[];
  externalStatus?: "current" | "drifted" | "unknown" | "update-not-configured";
  externalVersionStatus?: "up-to-date" | "update-available" | "unavailable";
  installedVersion?: string;
  upstreamVersion?: string;
  externalVersionCheckedAt?: string;
  lastExternalUpdateAt?: string;
  lastExternalUpdateError?: {
    step: number;
    code: string;
    message: string;
    at: string;
  };
};

export type SkillDocumentRef = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  relativePath: RepoPath;
  openedContentHash: string;
};

export type SaveSkillDocumentInput = SkillDocumentRef & {
  content: string;
};

export type SaveSkillDocumentResult = SkillDocumentRef & {
  previousContentHash: string;
  contentHash: string;
  revision: SourceRevision;
  reconciledProjections: Array<{
    target: DeploymentTargetId;
    strategy: DeploymentStrategy;
    targetPath: string;
    status: "updated" | "unchanged" | "blocked";
  }>;
};

export interface LockFile {
  schemaVersion: SchemaVersion;
  migrationGeneration: MigrationGeneration;
  sources: Record<SourceId, SourceLockRecord>;
  leafInventory: LeafRecord[];
  projections: ProjectionRecord[];
  projectFileEvidence?: ProjectFileEvidence[];
  routerProjections?: RouterProjectionRecord[];
}

export type RouterLinkProjection = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  name: string;
  summary?: string;
  sourcePath: string;
  projectedPath: string;
  contentHash: string;
  strategy: DeploymentStrategy;
};

export type RouterPermissionProjection = {
  filePath: string;
  rule: string;
  ownedHash: string;
};

export type RouterProjectionRecord = {
  id: string;
  target: DeploymentTargetId;
  physicalRootKey: string;
  rootPath: string;
  routerName: string;
  routerPath: string;
  entryPath: string;
  contentHash: string;
  strategy: DeploymentStrategy;
  routedSkills: RouterLinkProjection[];
  stubPaths: string[];
  commandPaths: string[];
  readRules: RouterPermissionProjection[];
  status: "active" | "blocked";
  updatedAt: string;
  budgetResult: SkillRouterBudgetResult;
  reasonCode?: string;
};

export type ProjectSourceDraft = {
  enabledTargetsByLeafId?: Record<SkillLeafId, DeploymentTargetId[]>;
  sourceId: SourceId;
  selectedLeafIds: SkillLeafId[];
  enabledTargets: DeploymentTargetId[];
  directLeafIdsByTarget?: Partial<Record<DeploymentTargetId, SkillLeafId[]>>;
  updatedAt: string;
};

export type ImportSkillSelector = { kind: "repoPath"; path: RepoPath };

export type ImportSkillSelection = {
  uiId: string;
  selector: ImportSkillSelector;
};

export type LocalScanDetectedSkill = {
  leafId: SkillLeafId;
  existingSourceIdHint?: SourceId;
  sourcePath: string;
  skillFilePath: string;
  relativePath: RepoPath;
  displayName: string;
  contentHash: string;
  selector: ImportSkillSelector;
  diagnostics?: Diagnostic[];
};

export type LocalScanImportChoice = {
  contentHash?: string;
  scanId: string;
  sourceChoiceId: string;
  rootPath: string;
  sourcePath: string;
  variant: "single-source" | "multi-source" | "mixed";
  detectedSkills: LocalScanDetectedSkill[];
  selectedSkills: ImportSkillSelection[];
  enabledTargets: DeploymentTargetId[];
};

export type PreferencesFile = {
  schemaVersion: SchemaVersion;
  migrationGeneration: MigrationGeneration;
  pinnedSourceIds: SourceId[];
  selectedProjectScope: ProjectScope;
  recentProjects: RecentProject[];
  projectSourceDrafts: Record<string, Record<SourceId, ProjectSourceDraft>>;
  customTargets: CustomTargetDefinition[];
  agentDisplayOrder: DeploymentTargetId[];
  projectScopePolicies?: Record<string, ProjectScopePolicy>;
  skillUpdateAutomation?: SkillUpdateAutomationPolicy;
  skillRouter?: SkillRouterPreferences;
  targetStrategyOverrides?: Partial<Record<DeploymentTargetId, TargetStrategyOverride>>;
};

export type SkillCollectionMemberOrigin = {
  sourceId: SourceId;
  leafId: SkillLeafId;
  sourceLocator: string;
  canonicalLocator: string;
  repoPath: RepoPath;
  contentHashAtCapture: string;
  capturedAt: string;
};

export type MaterializedSkillSnapshot = {
  leafId: SkillLeafId;
  materializedPath: string;
  skillFilePath: string;
  relativePath: string;
  contentHash: string;
};

export type SkillCollectionMember = {
  id: string;
  origin: SkillCollectionMemberOrigin;
  snapshot: MaterializedSkillSnapshot;
  updatePolicy: "frozen";
};

export type SkillCollectionRestoreSelection = {
  sourceId: SourceId;
  selectedLeafIds: SkillLeafId[];
  enabledTargets: DeploymentTargetId[];
  bestEffort: boolean;
  diagnostics?: Diagnostic[];
};

export type SkillCollectionRecord = {
  id: SourceId;
  displayName: string;
  materializedSourceId: SourceId;
  members: SkillCollectionMember[];
  hiddenSourceIds: SourceId[];
  restoreSelections: Record<SourceId, SkillCollectionRestoreSelection>;
  createdAt: string;
  updatedAt: string;
};

export type CollectionsFile = {
  schemaVersion: SchemaVersion;
  migrationGeneration: MigrationGeneration;
  collections: Record<SourceId, SkillCollectionRecord>;
};

export type MigrationMarkerFile = {
  schemaVersion: SchemaVersion;
  version: string;
  migrationGeneration: MigrationGeneration;
  status: "running" | "failed";
  startedAt: string;
  stagingRoot: string;
  backupPath?: string;
  diagnostics?: Diagnostic[];
};

export type CollectionGenerationMarker = {
  schemaVersion: SchemaVersion;
  migrationGeneration: MigrationGeneration;
  collectionId: SourceId;
  createdAt: string;
  diagnostics?: Diagnostic[];
};

export type ImportPreviewSkill = {
  providerSkillId: string;
  uiId: string;
  title: string;
  contentHash?: string;
  selector: ImportSkillSelector;
  origin: {
    provider: "github" | "git" | "local" | "archive";
    providerSkillId?: string;
    providerPath?: string;
    archivePath?: string;
    repoPath?: RepoPath;
  };
  diagnostics?: Diagnostic[];
  selectorAliases: string[];
};

export type ImportDraft = {
  skillSelectionMode?: "all" | "selected";
  selectedSkills: ImportSkillSelection[];
  enabledTargets: DeploymentTargetId[];
  localMode?: LocalSourceMode;
};

export type ImportPreparationRecord = {
  localMode?: LocalSourceMode;
  duplicateLeafs?: DuplicateLeafRecord[];
  id: string;
  cacheKey?: string;
  locator: string;
  canonicalRepo: string;
  requestedPath?: string;
  sourceKind: SourceKind;
  checkoutPath: string;
  sourceId: string;
  displayName: string;
  status: ImportPreparationStatus;
  failure?: {
    reasonCode: string;
    retryable: boolean;
    message: string;
  };
  preparedAt: string;
  expiresAt: string;
  securityScan?: SecurityScanSummary;
};

export type SourceUpdateDiff = {
  kind: "moved" | "changed" | "added" | "removed" | "invalidated";
  sourceId: SourceId;
  leafId: SkillLeafId;
  relativePath?: string;
  contentHash?: string;
  requestedPath?: string;
  previousLeafId?: string;
  previousRelativePath?: string;
  previousContentHash?: string;
  previous?: Partial<LeafRecord>;
  current?: Partial<LeafRecord>;
  diagnostics?: Diagnostic[];
};

export type SourceRepairReason =
  | "missing-checkout"
  | "missing-skill-file"
  | "content-drift";

export type SourceUpdateResultItem = {
  sourceId: SourceId;
  changed: boolean;
  repaired?: boolean;
  repairReason?: SourceRepairReason;
  requestedPath?: string;
  selectionMode?: "all" | "selected";
  addedLeafIds: string[];
  removedLeafIds: string[];
  invalidatedLeafIds: string[];
  diffs: SourceUpdateDiff[];
};

export type SourceUpdateFailureItem = {
  sourceId: SourceId;
  code: string;
  message: string;
};

/** Session-only feedback; terminal phases follow the per-group commit/recovery boundary. */
export type SourceUpdateProgress = {
  sourceId: SourceId;
  phase: "checking" | "queued" | "updating" | "completed" | "unchanged" | "failed";
};

export type SourceUpdateResult = {
  sourceId?: SourceId;
  status?: "updated" | "unchanged" | "failed" | "partial";
  updated: SourceUpdateResultItem[];
  /** Groups that failed during a multi-source update; disk/lock were left unchanged for these. */
  failed?: SourceUpdateFailureItem[];
  /** Sources that used the full update path because remote HEAD preflight was unavailable. */
  precheckFallbackSourceIds?: SourceId[];
  diffs?: SourceUpdateDiff[];
  diagnostics?: Diagnostic[];
  decisionsRequired?: Array<{
    sourceId: SourceId;
    leafId: SkillLeafId;
    reason: "changed-here" | "upstream-removed" | "invalidated";
    path?: string;
  }>;
  backups?: BackupRecord[];
};

export const CACHE_GROUPS = ["metadata", "work", "results"] as const;
export type CacheGroup = typeof CACHE_GROUPS[number];

export type CacheEntry = {
  path: string;
  bytes: number;
  group: CacheGroup | "legacy" | "git-objects";
  disposition: "eligible" | "review" | "protected";
  reason: string;
  modifiedAt?: string;
  pid?: number;
  remote?: string;
  commit?: string;
  changes?: string;
};

export type CachePlan = {
  entries: CacheEntry[];
  digest: string;
  complete: boolean;
  eligibleBytes: number;
};

export type CacheReceipt = {
  removed: number;
  removedBytes: number;
  skipped: number;
  failed: number;
};

export type UpdateCheckChangeKind =
  | "none"
  | "content-changed"
  | "skill-added"
  | "skill-removed"
  | "skill-moved"
  | "skill-invalidated"
  | "changed-here"
  | "blocked"
  | "unknown";

export type LocalChangeEvidence = {
  scope: "global-target" | "project-target" | "source-checkout";
  path: string;
  baselineHash: string;
  currentHash?: string;
  sourceId: SourceId;
  leafId: SkillLeafId;
  target?: DeploymentTargetId;
  detectedAt: string;
};

export type UpdateCheckItem = {
  sourceId: SourceId;
  status:
    | "up-to-date"
    | "update-available"
    | "changed-here"
    | "upstream-removed"
    | "check-failed"
    | "unsupported";
  currentRevision?: SourceRevision;
  upstreamRevision?: SourceRevision;
  added: SourceUpdateDiff[];
  removed: SourceUpdateDiff[];
  changed: SourceUpdateDiff[];
  localChanges: LocalChangeEvidence[];
  affectedProjections: Array<{
    projectId?: string;
    target: DeploymentTargetId;
    targetPath: string;
    strategy: DeploymentStrategy;
  }>;
  preparationId?: string;
  checkedAt: string;
  diagnostics: Diagnostic[];
};

export type UpdateCheckResult = {
  checkedAt: string;
  status: "up-to-date" | "updates-available" | "partial" | "failed";
  items: UpdateCheckItem[];
  warnings: Warning[];
};

export type UpdateResolution =
  | { sourceId: SourceId; leafId: SkillLeafId; action: "use-upstream" }
  | { sourceId: SourceId; leafId: SkillLeafId; action: "keep-local" }
  | { sourceId: SourceId; leafId: SkillLeafId; action: "defer" };

export type BackupRecord = {
  backupId: string;
  sourceId: SourceId;
  leafId?: SkillLeafId;
  scope: "source-checkout" | "global-target" | "project-target";
  originalPath: string;
  backupPath: string;
  originalContentHash?: string;
  archivedAt: string;
  reason: "pre-update" | "pre-remove" | "upstream-removed" | "changed-here" | "recovery-retention";
  transactionId: string;
  manifestPath: string;
};

export type BackupManifest = {
  schemaVersion: 1;
  backupId: string;
  transactionId: string;
  sourceId: string;
  createdAt: string;
  records: BackupRecord[];
  retentionClass: "normal" | "pinned";
};

export type SkillUpdateAutomationPolicy = {
  enabled: boolean;
  mode: "check-only" | "safe-auto-update";
  intervalMinutes: number;
  updateRemovedSkills: boolean;
  updateChangedHere: boolean;
  lastScheduledCheckAt?: string;
};

export type RepairTargetsResult = {
  actions: Array<{
    kind: "relink" | "remove" | "block" | "noop";
    target: DeploymentTargetId;
    sourceId?: SourceId;
    leafId?: SkillLeafId;
    previous?: Partial<ProjectionRecord>;
    current?: Partial<ProjectionRecord>;
    diagnostics: Diagnostic[];
  }>;
  diagnostics: Diagnostic[];
};

export type ImportDiscoveryCandidate = {
  uiId: string;
  providerSkillId: string;
  title: string;
  selector: ImportSkillSelector;
  origin: ImportPreviewSkill["origin"];
  diagnostics: Diagnostic[];
};

export type ImportDiscoveryGroupCandidate = {
  groupId: string;
  canonicalLocator: string;
  title: string;
  candidates: ImportDiscoveryCandidate[];
  installed: boolean;
  diagnostics: Diagnostic[];
};
