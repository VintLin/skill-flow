import { previewUpgrade, upgradeCollection } from "./legacy-collection-upgrade.js";
import { commitGroupDeployment, type GroupBatch } from "./group-deployment.js";
import type { SkillRouterPlan } from "@skill-flow/core-engine/services/skill-router";
import type { VirtualGroupInput, VirtualGroupRecord, VirtualGroupSource } from "@skill-flow/domain/types";
import { buildVirtualGroupCatalog, projectWorkspaceGroups } from "@skill-flow/core-engine/services/group-projection-service";
import { bindingTargets, resolveDesiredLeafIdsForTarget } from "@skill-flow/core-engine/services/effective-binding-resolver";
import { dissolveGroup, editGroup, editProjectedDraft, manifestForScope, projectDraftsForCards, draftForGroup, copyGroupTarget } from "./virtual-groups.js";
import fs from "node:fs/promises";
import crypto from "node:crypto";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createChannelAdapters, type ChannelAdapter } from "@skill-flow/integration/adapters/channel-adapters";
import type {
  CacheGroup,
  CachePlan,
  CacheReceipt,
  CollectionsFile,
  DeploymentTargetId,
  AgentEffectiveView,
  CopyAgentConfigurationInput,
  CopyAgentConfigurationResult,
  BulkSourceOperation,
  BulkSourceOperationResult,
  Diagnostic,
  DraftBinding,
  DeploymentAction,
  DeploymentPlan,
  DeploymentTargetName,
  DuplicateLeafRecord,
  ExternalSkillCandidate,
  DeploymentSummaryRecord,
  DoctorIssue,
  DoctorReport,
  ImportDraft,
  ImportDataCache,
  ImportGroupCandidate,
  ImportRecommendationFeedId,
  ImportSearchHit,
  ImportPreviewResult,
  ImportPreparationResult,
  ImportReasonCode,
  ImportSourceResult,
  SecurityScanReport,
  SecurityScanSummary,
  LeafRecord,
  LocalScanCommitStrategy,
  LocalScanOccurrence,
  LocalScanProvenance,
  LocalSourceMode,
  LockFile,
  LocalScanGroup,
  LocalScanGroupStatus,
  LocalScanImportChoice,
  LocalScanSkill,
  LocalScanSkillVariant,
  LocalScanSourcePath,
  ResolveLocalScanGroupInput,
  ResolveLocalScanGroupResult,
  LeafSummaryRecord,
  ManifestFile,
  PreferencesFile,
  ProjectScope,
  ProjectScopePolicy,
  ProjectScopeStatus,
  ProjectSkillOverride,
  ProjectionRecord,
  RecentProject,
  Result,
  SaveSkillDocumentInput,
  SaveSkillDocumentResult,
  SourceAvailabilityStatus,
  SourceRevision,
  ScopedSourceDrafts,
  SkillCollectionRecord,
  SkillCandidate,
  SourceBindingSummary,
  SourceLockSummaryRecord,
  SourceManifestRecord,
  SourceMetadataResult,
  SourceSummaryRecord,
  SourceStats,
  SourceBinding,
  SourceUpdateResult,
  SourceUpdateProgress,
  UpdateCheckResult,
  UpdateResolution,
  SkillUpdateAutomationPolicy,
  SkillRouterSummary,
  SkillRouterPreferences,
  UnifiedSourceSnapshot,
  CollectionViewRecord,
  CollectionSkillRef,
  UsageRefreshSummary,
  UsageRefreshTrigger,
  UsageSnapshot,
  UsageSnapshotFilters,
  Warning,
  WorkflowSummary,
} from "@skill-flow/domain/types";
import {
  AiService,
  AiServiceError,
  type AiSourceContext,
  type DraftGroupNoteInput,
  type DraftSkillNoteInput,
  type FillMissingGroupNotesInput,
  type SuggestGroupTagsInput,
  type SuggestGroupTagsResult,
  type TranslateDocumentInput,
  type UpdateAiSettingsInput,
  type UpsertAiProviderInput,
} from "@skill-flow/core-engine/services/ai-service";
import type {
  AiConnectionTestResult,
  AiDocumentTranslationResult,
  AiDraftNoteResult,
  AiFillMissingNotesResult,
  AiProviderView,
  AiSettings,
  AiSnapshot,
} from "@skill-flow/domain/ai";
import type { OpenAiFetch } from "@skill-flow/integration/utils/openai-client";
import { AiConfigStore, AiConfigStoreError } from "@skill-flow/storage/ai-config-store";
import { SecretStore, SecretStoreError } from "@skill-flow/storage/secret-store";
import { TranslationCacheStore } from "@skill-flow/storage/translation-cache-store";
import { RuntimeStore } from "@skill-flow/storage/runtime-store";
import {
  buildSkillPrivateNoteKey,
  buildSourcePrivateNoteKey,
  countPrivateNoteCodePoints,
  DesktopWorkspaceNoteConflictError,
  DesktopWorkspaceStore,
  DesktopWorkspaceStoreError,
  normalizePrivateNoteText,
  PRIVATE_NOTE_MAX_CODE_POINTS,
  toPrivateNoteSnapshot,
  type CompareAndSetNoteAction,
  type PrivateNoteSnapshot,
} from "@skill-flow/storage/desktop-workspace-store";
import { PortableSyncRuntime } from "./portable-sync-runtime.js";
import { SyncStateStore } from "@skill-flow/storage/sync-state-store";
import { StateStore } from "@skill-flow/storage/state-store";
import { UsageStore } from "@skill-flow/storage/usage-store";
import { ImportPreparationCacheStore } from "@skill-flow/storage/import-preparation-cache-store";
import { SecurityScanCacheStore } from "@skill-flow/storage/security-scan-cache-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import {
  isImportDataCacheExpired,
} from "@skill-flow/storage/import-data-cache";
import {
  isSourceMetadataCacheExpired,
  sourceMetadataCacheEntryToResult,
  sourceMetadataResultToCacheEntry,
} from "@skill-flow/storage/source-metadata-cache";
import {
  copyDirectory,
  ensureDir,
  expandHomePath,
  createSymlink,
  hashDirectory,
  isPathInside,
  normalizePortableHomePath,
  pathExists,
  readJsonFile,
  removePath,
  withFileLock,
  writeJsonFile,
  slugify,
} from "@skill-flow/integration/utils/fs";
import { getBuiltinGitSources } from "@skill-flow/integration/utils/builtin-git-sources";
import { fetchGitHubSkillPaths } from "@skill-flow/integration/utils/github-catalog";
import {
  buildProjectedSkillNameCandidates,
  getHostedGitOwner,
  parseGitHubRepo,
  parseHostedGitRepo,
} from "@skill-flow/integration/utils/naming";
import {
  getTargetScanRoots,
  getMergedTargetDefinitions,
  resolveDocumentedProjectSkillPath,
  TARGET_DEFINITIONS,
  TARGET_ORDER,
} from "@skill-flow/integration/utils/constants";
import { fail, ok } from "@skill-flow/integration/utils/result";
import {
  DEFAULT_SKILL_ROUTER_NAME,
  DEFAULT_SKILL_ROUTER_TOKEN_BUDGET,
  estimateSkillTokens,
  normalizeSkillRouterName,
  normalizeTokenBudget,
} from "@skill-flow/domain/skill-router";
import { searchClawHubSkills } from "@skill-flow/integration/utils/clawhub";
import { deriveDisplayName, deriveSourceId } from "@skill-flow/integration/utils/source-id";
import {
  buildFailedSourceMetadataResult,
  buildSourceMetadataResult,
  fetchFreshSourceMetadata,
  inferSourceMetadataProvider,
  SOURCE_METADATA_CACHE_TTL_MS,
} from "@skill-flow/integration/utils/source-details";
import {
  buildImportGroupCandidate,
  fetchSkillsDirectoryFeedGroups,
  fetchSkillsDirectorySourceSnapshot,
  groupSkillsDirectorySearchHits,
  normalizeImportCanonicalRepo,
  normalizeImportRepoPathSelector,
  searchSkillsDirectory,
} from "@skill-flow/integration/utils/skills-directory";
import { buildInitialDrafts, ConfigCoordinator } from "./config-coordinator.js";
import { checkProjectHealth } from "./project-doctor.js";
import { clearCache, previewCache } from "@skill-flow/core-engine/services/cache-review-service";
import { DoctorService } from "@skill-flow/core-engine/services/doctor-service";
import { SecurityScanner } from "@skill-flow/core-engine/services/security-scanner";
import {
  ExternalSourceLifecycle,
  type AdoptExternalSourceOptions,
  type ConfigureExternalSourceOptions,
  type ExternalSourceSnapshot,
} from "@skill-flow/core-engine/services/external-source-lifecycle";
import { InventoryService } from "@skill-flow/core-engine/services/inventory-service";
import {
  OperationRecoveryService,
  type OperationRecoveryTransaction,
} from "@skill-flow/core-engine/services/operation-recovery-service";
import { ProtectedGroupOperationService } from "@skill-flow/core-engine/services/protected-group-operation-service";
import { ImportPreparationService } from "@skill-flow/core-engine/services/import-preparation-service";
import { ImportDiscovery } from "@skill-flow/core-engine/services/import-discovery";
import {
  ImportSourcePolicy,
  type GitHubImportLocator,
  type SelectableImportLeaf,
} from "@skill-flow/core-engine/services/import-source-policy";
import { RecentProjectService } from "@skill-flow/core-engine/services/recent-project-service";
import { SkillUsageService } from "@skill-flow/core-engine/services/skill-usage-service";
import {
  SourceAuthorityService,
  resolveSourceCapabilities,
} from "@skill-flow/core-engine/services/source-authority-service";
import {
  SourceCheckoutService,
  validateLiveLocalPath,
} from "@skill-flow/core-engine/services/source-checkout-service";
import { SourceUpdateCheckService, type SourceUpdateCheckOptions } from "@skill-flow/core-engine/services/source-update-check-service";
import { SkillRouterPlanner } from "@skill-flow/core-engine/services/skill-router";
import { BackupStore } from "@skill-flow/core-engine/services/backup-store";
import {
  StateMigrationService,
  StateMigrationError,
  type StateMigrationOptions,
  type StateMigrationResult,
} from "@skill-flow/core-engine/services/state-migration-service";
import { WorkflowService } from "./workflow-service.js";
import type { StateMigrationStatus } from "@skill-flow/storage/state-schema";
import type { StateStoreState } from "@skill-flow/storage/state-store";
import type {
  AddSourceOptions,
  SourcePreview,
} from "@skill-flow/core-engine/services/source-types";
import {
  WorkspaceBootstrapService,
  computeLocalScanOccurrenceFingerprint,
  computeLocalScanOccurrenceId,
  detectGitRepoRootProvenance,
  detectHostAppProvenance,
  detectPluginRootProvenance,
  readAgentsSkillLock,
  readClawHubOriginMetadata,
  type BootstrapEvent,
  type LocalSkillScanResult,
} from "@skill-flow/core-engine/services/workspace-bootstrap-service";
import {
  detectLocalGitAssociations as detectLocalGitAssociationsCore,
  detectSkillDocGitIdentity,
  findMatchingLeaf,
  findMatchingSkillSubpathInCheckout,
  normalizeGitRepoIdentity,
  type LocalGitAssociationGroup,
} from "@skill-flow/core-engine/services/local-git-association-service";
import { parseSkillFrontmatter } from "@skill-flow/core-engine/services/skill-frontmatter";
import { parseSkillFile } from "@skill-flow/core-engine/services/inventory-service";
import { DeploymentReconciler } from "./deployment-reconciler.js";
import {
  SourceLifecycle,
  type SourceRepairStateResult,
  type SourceUninstallOptions,
  type SourceUninstallResult,
} from "./source-lifecycle.js";
import { ProjectScopeRegistry } from "./project-scope-registry.js";
import { ProjectScopeSyncService } from "@skill-flow/core-engine/services/project-scope-sync-service";
import {
  SkillCollectionMemberOriginMissingError,
  materializeSkillCollectionMembers,
} from "@skill-flow/core-engine/services/skill-collection-materializer";
import {
  createDefaultSupportedUsageAgents,
  createDefaultUsageCollectors,
} from "@skill-flow/integration/utils/usage-collectors";

const EMPTY_DRAFT: DraftBinding = { enabledTargets: [], selectedLeafIds: [] };
const BUILT_IN_SKILL_SOURCES = [
  { id: "edit-skill", displayName: "edit-skill" },
  { id: "ask-skill", displayName: "ask-skill" },
] as const;

function hashText(content: string): string {
  return crypto.createHash("sha256").update(content, "utf8").digest("hex");
}

/**
 * Recommends whether a local directory should be imported as "copy" or "live".
 * Temporary, download, and external-volume paths default to "copy"; persistent
 * workspace paths default to "live".
 */
export function recommendLocalMode(
  localPath: string,
  homeDir = process.env.HOME ?? os.homedir(),
): LocalSourceMode {
  const resolvedHome = path.resolve(homeDir);
  const resolvedPath = path.resolve(expandHomePath(localPath.trim(), resolvedHome));
  const copyRoots = [
    path.join(resolvedHome, "Downloads"),
    "/tmp",
    "/private/tmp",
    "/var/folders",
    "/private/var/folders",
    "/Volumes",
  ];
  for (const root of copyRoots) {
    if (resolvedPath === root || isPathInside(root, resolvedPath)) {
      return "copy";
    }
  }
  return "live";
}

export type RelocateLocalSourceResult = {
  sourceId: string;
  locator: string;
  localPath: string;
  availability: SourceAvailabilityStatus;
  leafIds: string[];
  preservedSelectedLeafIds: string[];
  droppedSelectedLeafIds: string[];
};

export type AbsorbLocalScanSkillItem = {
  candidateId?: string;
  skillPath: string;
  expectedContentHash: string;
  displayName?: string;
  matchedLeafId?: string;
  targetIds?: DeploymentTargetId[];
  explicitRemovalOccurrences?: LocalScanOccurrence[];
  observedTargetPaths?: Array<{
    target: DeploymentTargetId;
    rootPath: string;
    targetPath: string;
  }>;
};

export type AbsorbLocalScanCandidateInput = {
  candidateId: string;
  expectedContentHash: string;
  targetIds: DeploymentTargetId[];
  commitStrategy?: "single-group" | "individual-sources-with-tag" | "attach-existing" | "cleanup-only";
  autoTag?: string;
  matchedSourceId?: string;
  matchKind?: "exact" | "name-drift";
  sourcePath?: string;
};

export type AbsorbLocalScanInput = {
  mode: "link-to-installed" | "cleanup-only" | "managed-source" | "individual-sources-with-tag";
  targetSourceId?: string;
  displayName?: string;
  autoTag?: string;
  skills: AbsorbLocalScanSkillItem[];
  targetIds: DeploymentTargetId[];
  strategyByTarget?: Partial<Record<DeploymentTargetId, "symlink" | "copy">>;
};

export type AbsorbLocalScanResult = {
  mode: AbsorbLocalScanInput["mode"];
  absorbedSources: Array<{
    sourceId: string;
    sourcePath: string;
    leafId: string;
    leafPath: string;
    backupIds: string[];
    targetPaths: Array<{ target: DeploymentTargetId; path: string; strategy: "symlink" | "copy" }>;
  }>;
  autoTag?: string;
};

export type SkillFlowAppOptions = {
  builtInSkillsRoot?: string;
  aiFetch?: OpenAiFetch;
};

type AddSourceDraftOptions = {
  draft?: DraftBinding;
  skillNames?: string[];
  agentTargets?: DeploymentTargetId[];
  skipTargetDetection?: boolean;
};
type AddSourcePreparation = {
  sourceId: string;
  availableTargets: DeploymentTargetId[];
  draft: DraftBinding;
  leafs: LeafSummaryRecord[];
};
type RuntimeSourceSnapshot = {
  manifest: RuntimeManifestSourceView;
  lock: SourceLockSummaryRecord;
  leafCount: number;
  invalidLeafCount: number;
};
export type RuntimeProgressReporter = (message: string) => void;

export type SourcePrivateNoteView = {
  sourceId: string;
  sourceName: string;
  exists: boolean;
  text: string | null;
  updatedAt: string | null;
  revision: string;
};

export type SourcePrivateNoteNextSnapshot =
  | PrivateNoteSnapshot
  | {
      exists: true;
      text: string;
      updatedAt: null;
      revision: null;
    };

export type SourcePrivateNoteMutationView = {
  sourceId: string;
  sourceName: string;
  action: CompareAndSetNoteAction;
  changed: boolean;
  previous: PrivateNoteSnapshot;
  next: SourcePrivateNoteNextSnapshot;
};
type SkillFlowAddOptions = AddSourceOptions &
  AddSourceDraftOptions & {
    project?: boolean;
    onProgress?: RuntimeProgressReporter;
  };

type AddSourceResult = RuntimeSourceSnapshot & AddSourcePreparation & { projected: boolean };
type RuntimeManifestSourceView = SourceSummaryRecord & {
  selectionMode?: "all" | "selected";
};
type RuntimeManifestView = {
  schemaVersion: ManifestFile["schemaVersion"];
  sources: RuntimeManifestSourceView[];
  bindings: Record<string, SourceBindingSummary>;
};
type RuntimeLockView = Omit<LockFile, "sources"> & {
  sources: Record<string, SourceLockSummaryRecord>;
  deployments: DeploymentSummaryRecord[];
};
type RenameSourceResult = {
  sourceId: string;
  displayName: string;
  originalDisplayName: string;
  isResetToOriginal: boolean;
};

export type CreateCollectionOptions = {
  displayName: string;
  skills: CollectionSkillRef[];
  enabledTargets?: DeploymentTargetId[];
};
export type CreateCollectionResult = {
  group: CollectionViewRecord;
  source: RuntimeManifestSourceView;
  binding: SourceBindingSummary;
};
export type MergeGroupsOptions = {
  displayName: string;
  sourceIds: string[];
  enabledTargets: DeploymentTargetId[];
};
export type RestoreMergedGroupsResult = {
  collectionId: string;
  restoredSourceIds: string[];
  skippedSourceIds: string[];
  missingOriginSourceIds?: string[];
  collectionKind?: "create" | "merge";
};
type TargetRootOverrides = Partial<Record<DeploymentTargetId, string>>;
type ApplyDraftResult = {
  actions: DeploymentAction[];
  draft: DraftBinding;
  summary?: WorkflowSummary;
  inspect?: {
    summary: WorkflowSummary;
    source: RuntimeManifestSourceView;
    binding: SourceBindingSummary;
    leafs: LeafSummaryRecord[];
    deployments: DeploymentSummaryRecord[];
  };
  recentProjects?: RecentProject[];
  selectedProjectScope?: ProjectScope;
  projectDrafts?: PreferencesFile["projectSourceDrafts"];
};
type SourceTargetUpdateResult = {
  enabledSourceIds: string[];
  disabledSourceIds: string[];
  actions: DeploymentAction[];
  backupPath?: string;
};
type SourceTargetUpdateOptions = {
  allSkills?: boolean;
};
type UpdateSourcesOptions = {
  /** Bridge Protocol 1.0 compatibility field; updateSources re-checks under the mutation lock. */
  checkToken?: string;
  resolutions?: UpdateResolution[];
  mode?: "apply" | "apply-safe";
  archive?: "required" | "best-effort";
};
export type MigrateExternalSkillInput = {
  candidateId: string;
  destination: "managed-source";
  targetIds: DeploymentTargetId[];
  strategyByTarget?: Partial<Record<DeploymentTargetId, "symlink" | "copy">>;
  expectedContentHash: string;
};
export type ImportManifestOptions = {
  sources: Array<{
    source: string;
    skills?: "all" | "none";
    targets?: DeploymentTargetId[];
  }>;
  dryRun?: boolean;
  apply?: boolean;
  skipExisting?: boolean;
  continueOnError?: boolean;
  skipLocalMissing?: boolean;
};
export type ImportManifestResult = {
  imported: number;
  skippedExisting: number;
  skippedLocalMissing: number;
  enabled: number;
  inactive: number;
  failed: number;
  timedOut: number;
  backupPath?: string;
};
type RuntimeAuthoritySnapshot = {
  manifest: ManifestFile;
  lockFile: LockFile;
  preferences: PreferencesFile;
  state: StateStoreState;
  collections: CollectionsFile;
};
type GroupCardEnrichmentSnapshot = {
  sourceMetadata?: SourceMetadataResult;
  sourceSnapshot?: UnifiedSourceSnapshot;
  groupPath?: string;
};
type RuntimeImportSkillSelection = NonNullable<ImportDraft["selectedSkills"]>[number];
type SelectableLeaf = SelectableImportLeaf;
type AuditMutationName =
  | "add-source"
  | "bootstrap"
  | "import-source"
  | "apply-draft"
  | "update-sources"
  | "adopt-external-source"
  | "refresh-external-source"
  | "doctor"
  | "uninstall"
  | "convert-local-sources-to-git";
type AuditEvent = {
  timestamp: string;
  mutation: AuditMutationName;
  caller: string;
  status: "ok" | "error" | "threw";
  details: Record<string, unknown>;
  warnings: Array<{ code: string; message: string }>;
  errors: Array<{ code: string; message: string }>;
};
type AuditedMutationResult<T> =
  | Result<T>
  | {
      result: Result<T>;
      auditDetails?: Record<string, unknown>;
    };

async function resolveUsableProjectPath(projectPath: string | undefined): Promise<string | null> {
  const trimmedPath = projectPath?.trim();
  if (!trimmedPath) {
    return null;
  }

  try {
    const resolvedPath = await fs.realpath(trimmedPath);
    const stat = await fs.stat(resolvedPath);
    return stat.isDirectory() ? resolvedPath : null;
  } catch {
    return null;
  }
}

function normalizePreferencesFile(preferences: PreferencesFile): PreferencesFile {
  const recentProjects = normalizeRecentProjects(preferences.recentProjects);
  return {
    schemaVersion: 2,
    migrationGeneration: preferences.migrationGeneration,
    pinnedSourceIds: uniqueNonEmptyStrings(preferences.pinnedSourceIds),
    selectedProjectScope: normalizeSelectedProjectScope(preferences.selectedProjectScope, recentProjects),
    recentProjects,
    projectSourceDrafts: normalizeProjectSourceDrafts(preferences.projectSourceDrafts),
    customTargets: preferences.customTargets.map((target) => ({ ...target })),
    agentDisplayOrder: [...preferences.agentDisplayOrder],
    ...(preferences.targetStrategyOverrides ? {
      targetStrategyOverrides: normalizeTargetStrategyOverrides(preferences.targetStrategyOverrides),
    } : {}),
    projectScopePolicies: normalizeProjectScopePolicies(preferences.projectScopePolicies),
    ...(preferences.skillUpdateAutomation ? {
      skillUpdateAutomation: normalizeSkillUpdateAutomation(preferences.skillUpdateAutomation),
    } : {}),
    skillRouter: {
      enabled: preferences.skillRouter?.enabled === true,
      name: normalizeSkillRouterName(preferences.skillRouter?.name ?? DEFAULT_SKILL_ROUTER_NAME),
      defaultTokenBudget: normalizeTokenBudget(preferences.skillRouter?.defaultTokenBudget ?? DEFAULT_SKILL_ROUTER_TOKEN_BUDGET),
      targets: preferences.skillRouter?.targets ?? {},
    },
  };
}

function normalizeTargetStrategyOverrides(
  overrides: PreferencesFile["targetStrategyOverrides"],
): NonNullable<PreferencesFile["targetStrategyOverrides"]> {
  const normalized: NonNullable<PreferencesFile["targetStrategyOverrides"]> = {};
  for (const [target, override] of Object.entries(overrides ?? {})) {
    if (!target || !override || (override.strategy !== "symlink" && override.strategy !== "copy")) continue;
    normalized[target] = {
      strategy: override.strategy,
      updatedAt: override.updatedAt || new Date(0).toISOString(),
      reason: "user",
    };
  }
  return normalized;
}

function effectiveSkillRouterPreferences(preferences: PreferencesFile): SkillRouterPreferences {
  return preferences.skillRouter ?? {
    enabled: false,
    name: DEFAULT_SKILL_ROUTER_NAME,
    defaultTokenBudget: DEFAULT_SKILL_ROUTER_TOKEN_BUDGET,
    targets: {},
  };
}

function normalizeSkillUpdateAutomation(
  policy: SkillUpdateAutomationPolicy,
): SkillUpdateAutomationPolicy {
  const intervalMinutes = [15, 30, 60, 180].includes(policy.intervalMinutes)
    ? policy.intervalMinutes
    : 60;
  return {
    enabled: policy.enabled === true,
    mode: policy.mode === "safe-auto-update" ? "safe-auto-update" : "check-only",
    intervalMinutes,
    updateRemovedSkills: policy.updateRemovedSkills === true,
    updateChangedHere: policy.updateChangedHere === true,
    ...(policy.lastScheduledCheckAt ? { lastScheduledCheckAt: policy.lastScheduledCheckAt } : {}),
  };
}

function normalizeProjectScopePolicies(
  policies: PreferencesFile["projectScopePolicies"],
): NonNullable<PreferencesFile["projectScopePolicies"]> {
  const normalized: NonNullable<PreferencesFile["projectScopePolicies"]> = {};
  for (const [projectId, policy] of Object.entries(policies ?? {})) {
    if (!projectId || !policy || policy.projectId !== projectId) continue;
    normalized[projectId] = {
      projectId,
      exclude: {
        enabled: policy.exclude?.enabled ?? true,
        includeManagedProjectTargets: policy.exclude?.includeManagedProjectTargets ?? true,
        includeManagedAgentFiles: policy.exclude?.includeManagedAgentFiles ?? true,
        propagateToWorktrees: policy.exclude?.propagateToWorktrees ?? false,
      },
      worktreeMode: policy.worktreeMode === "same-repository" ? "same-repository" : "current-only",
      skillOverrides: (policy.skillOverrides ?? []).filter((entry) => entry.target === "claude-code" && entry.state === "off").map((entry) => ({ ...entry })),
      updatedAt: policy.updatedAt || new Date(0).toISOString(),
    };
  }
  return normalized;
}

function normalizeRecentProjects(value: PreferencesFile["recentProjects"]): RecentProject[] {
  return value.flatMap((project) => {
    if (
      !project.projectId ||
      typeof project.title !== "string" ||
      typeof project.lastActivityAt !== "string"
    ) {
      return [];
    }
    return [{
      projectId: project.projectId,
      title: project.title,
      lastActivityAt: project.lastActivityAt,
      ...(project.projectPath ? { projectPath: project.projectPath } : {}),
      ...(project.tools ? { tools: uniqueNonEmptyStrings(project.tools) } : {}),
      ...(project.pathStatus ? { pathStatus: project.pathStatus } : {}),
      ...(project.lastSeenAt ? { lastSeenAt: project.lastSeenAt } : {}),
      ...(project.isManual === true ? { isManual: true } : {}),
      ...(typeof project.customTitle === "string" && project.customTitle.trim()
        ? { customTitle: project.customTitle.trim() } : {}),
    }];
  });
}

function normalizeSelectedProjectScope(
  scope: PreferencesFile["selectedProjectScope"],
  recentProjects: RecentProject[],
): ProjectScope {
  if (scope.kind === "project" && recentProjects.some((project) => project.projectId === scope.projectId)) {
    return { kind: "project", projectId: scope.projectId };
  }
  return { kind: "global" };
}

function normalizeProjectSourceDrafts(
  projectSourceDrafts: PreferencesFile["projectSourceDrafts"],
): PreferencesFile["projectSourceDrafts"] {
  const normalized: PreferencesFile["projectSourceDrafts"] = {};
  const now = new Date().toISOString();
  for (const [projectId, drafts] of Object.entries(projectSourceDrafts)) {
    if (!projectId) {
      continue;
    }
    const normalizedDrafts = Object.fromEntries(
      Object.entries(drafts).flatMap(([sourceId, draft]) => {
        if (!sourceId) {
          return [];
        }
        return [[sourceId, {
          ...draft,
          sourceId,
          enabledTargets: uniqueNonEmptyStrings(draft.enabledTargets),
          selectedLeafIds: uniqueNonEmptyStrings(draft.selectedLeafIds),
          updatedAt: draft.updatedAt || now,
        } satisfies PreferencesFile["projectSourceDrafts"][string][string]]];
      }),
    );
    if (Object.keys(normalizedDrafts).length > 0) {
      normalized[projectId] = normalizedDrafts;
    }
  }
  return normalized;
}

function uniqueNonEmptyStrings<T extends string>(values: readonly T[]): T[] {
  const seen = new Set<string>();
  const normalized: T[] = [];
  for (const value of values) {
    if (!value || seen.has(value)) {
      continue;
    }
    seen.add(value);
    normalized.push(value);
  }
  return normalized;
}

export class SkillFlowApp {
  private static readonly importGroupResolveConcurrency = 3;
  private static readonly importPreviewPrewarmLimit = 4;

  readonly store: RuntimeStore;
  private readonly stateStore: StateStore;
  private readonly syncStateStore: SyncStateStore;
  private readonly portableSync: PortableSyncRuntime;
  private readonly desktopWorkspaceStore: DesktopWorkspaceStore;
  readonly aiConfigStore: AiConfigStore;
  readonly secretStore: SecretStore;
  readonly translationCacheStore: TranslationCacheStore;
  readonly aiService: AiService;
  private readonly importPreparationCacheStore: ImportPreparationCacheStore;
  adapters: ChannelAdapter[];
  readonly inventoryService: InventoryService;
  readonly sourceCheckoutService: SourceCheckoutService;
  readonly sourceAuthorityService: SourceAuthorityService;
  readonly sourceUpdateCheckService: SourceUpdateCheckService;
  readonly backupStore: BackupStore;
  readonly externalSourceLifecycle: ExternalSourceLifecycle;
  readonly importPreparationService: ImportPreparationService;
  readonly securityScanner: SecurityScanner;
  readonly importDiscovery: ImportDiscovery;
  readonly importSourcePolicy: ImportSourcePolicy;
  readonly operationRecoveryService: OperationRecoveryService;
  readonly protectedGroupOperationService: ProtectedGroupOperationService;
  readonly doctorService: DoctorService;
  readonly workflowService: WorkflowService;
  readonly recentProjectService: RecentProjectService;
  readonly projectScopeRegistry: ProjectScopeRegistry;
  readonly projectScopeSyncService: ProjectScopeSyncService;
  readonly workspaceBootstrapService: WorkspaceBootstrapService;
  readonly configCoordinator: ConfigCoordinator;
  readonly usageService: SkillUsageService;
  private readonly deploymentReconciler: DeploymentReconciler;
  private readonly sourceLifecycle: SourceLifecycle;
  private readonly builtInSkillsRoot: string | undefined;
  private mutationQueue: Promise<void> = Promise.resolve();
  private metadataRefreshesBySourceId = new Map<string, Promise<void>>();
  private readonly resolvedLocalScanOperations = new Map<string, { requestDigest: string; result: ResolveLocalScanGroupResult }>();

  constructor(options: SkillFlowAppOptions = {}) {
    this.builtInSkillsRoot = options.builtInSkillsRoot;
    this.store = new RuntimeStore();
    this.stateStore = new StateStore(this.store.rootPath);
    this.desktopWorkspaceStore = new DesktopWorkspaceStore(this.store.rootPath);
    this.aiConfigStore = new AiConfigStore(this.store.rootPath);
    this.secretStore = new SecretStore(this.store.rootPath);
    this.translationCacheStore = new TranslationCacheStore(this.store.rootPath);
    this.aiService = new AiService({
      aiConfigStore: this.aiConfigStore,
      secretStore: this.secretStore,
      translationCacheStore: this.translationCacheStore,
      desktopWorkspaceStore: this.desktopWorkspaceStore,
      ...(options.aiFetch ? { fetch: options.aiFetch } : {}),
      readSourceContext: (sourceId) => this.readAiSourceContext(sourceId),
    });
    this.importPreparationCacheStore = new ImportPreparationCacheStore(this.store.rootPath);
    this.securityScanner = new SecurityScanner({
      cacheStore: new SecurityScanCacheStore(this.store.rootPath),
    });
    const adapters = createChannelAdapters();
    this.adapters = adapters;
    this.inventoryService = new InventoryService();
    this.sourceCheckoutService = new SourceCheckoutService({
      sourceRoot: path.join(this.stateStore.rootPath, "source"),
      targetRoots: async () => (await this.stateStore.readStateReadonly())?.preferences.customTargets.map(target => target.globalPath) ?? [],
      inventoryService: this.inventoryService,
    });
    this.sourceUpdateCheckService = new SourceUpdateCheckService({
      stateStore: this.stateStore,
      checkoutService: this.sourceCheckoutService,
      cacheStore: new UpdateCheckCacheStore(this.store.rootPath),
    });
    this.backupStore = new BackupStore({
      rootPath: path.join(this.stateStore.rootPath, "backups"),
    });
    this.sourceAuthorityService = new SourceAuthorityService({
      stateStore: this.stateStore,
      checkoutService: this.sourceCheckoutService,
      backupStore: this.backupStore,
    });
    this.externalSourceLifecycle = new ExternalSourceLifecycle({
      stateStore: this.stateStore,
      inventoryService: this.inventoryService,
    });
    this.importPreparationService = new ImportPreparationService({
      cacheStore: this.importPreparationCacheStore,
      sourceAuthority: this.sourceAuthorityService,
      checkoutService: this.sourceCheckoutService,
      securityScanner: this.securityScanner,
    });
    this.importDiscovery = new ImportDiscovery({
      store: this.store,
      provider: {
        fetchRecommendationGroups: fetchSkillsDirectoryFeedGroups,
        search: searchSkillsDirectory,
        fetchSource: fetchSkillsDirectorySourceSnapshot,
      },
    });
    this.importSourcePolicy = new ImportSourcePolicy();
    this.operationRecoveryService = new OperationRecoveryService({
      stateStore: this.stateStore,
      cacheStore: this.importPreparationCacheStore,
      resolveTargetRoots: async () => {
        const { preferences } = await this.stateStore.readState();
        const detected = await Promise.all(
          this.createAdaptersForPreferences(preferences).map(async (adapter) => {
            const target = await adapter.detect();
            return [adapter.target, target.rootPath] as const;
          }),
        );
        return new Map(detected);
      },
      resolveTargetScanRoots: async () => {
        const { preferences } = await this.stateStore.readState();
        const rootsByTarget = new Map<DeploymentTargetId, string[]>();
        const detected = await Promise.all(
          this.createAdaptersForPreferences(preferences).map(async (adapter) => {
            const target = await adapter.detect();
            return [adapter.target, path.resolve(target.rootPath)] as const;
          }),
        );
        for (const [target, rootPath] of detected) {
          const roots = new Set<string>([rootPath]);
          if ((TARGET_ORDER as readonly string[]).includes(target)) {
            for (const scanRoot of getTargetScanRoots(target as DeploymentTargetName)) {
              roots.add(path.resolve(scanRoot));
            }
          }
          rootsByTarget.set(target, [...roots]);
        }
        for (const custom of preferences.customTargets ?? []) {
          if (!custom.globalPath?.trim()) continue;
          const roots = new Set<string>(rootsByTarget.get(custom.id) ?? []);
          roots.add(path.resolve(expandHomePath(custom.globalPath)));
          rootsByTarget.set(custom.id, [...roots]);
        }
        return rootsByTarget;
      },
    });
    this.protectedGroupOperationService = new ProtectedGroupOperationService(this.operationRecoveryService);
    this.doctorService = new DoctorService();
    this.workflowService = new WorkflowService();
    this.recentProjectService = new RecentProjectService();
    this.projectScopeRegistry = new ProjectScopeRegistry();
    this.projectScopeSyncService = new ProjectScopeSyncService();
    this.workspaceBootstrapService = new WorkspaceBootstrapService({
      stateRoot: this.stateStore.rootPath,
    });
    this.usageService = new SkillUsageService({
      store: new UsageStore(this.store.rootPath),
      collectors: createDefaultUsageCollectors(),
      supportedAgents: createDefaultSupportedUsageAgents(),
      readLeafInventory: async () => (await this.stateStore.readState()).lockFile.leafInventory,
      localSalt: this.store.rootPath,
    });
    this.configCoordinator = new ConfigCoordinator({
      store: {
        readPreferences: async () => (await this.readRuntimeAuthorityView()).preferences,
        readCollections: () => this.readCollectionsForRuntime(),
      },
      doctorService: this.doctorService,
      workflowService: this.workflowService,
      getAvailableTargets: () => this.getAvailableTargets(),
      recoverInterruptedOperation: () => this.operationRecoveryService.recover(),
      pruneMissingCheckouts: () => this.pruneMissingCheckoutsImpl(),
      ensureBuiltInSources: () => this.ensureBuiltInSourcesImpl(),
      getConfigData: async () => {
        const result = await this.getConfigDataImpl();
        if (!result.ok) {
          return fail(result.errors, result.warnings);
        }
        return result;
      },
      scanExternalCandidates: async (manifest, lockFile) => {
        const scanned = await this.workspaceBootstrapService.scanUnmanagedLocalSkills(manifest, lockFile);
        return scanned.map((candidate) => ({
          candidateId: candidate.candidateId,
          path: candidate.path,
          displayName: candidate.displayName,
          title: candidate.title,
          description: candidate.description,
          contentHash: candidate.contentHash,
          observedTargets: candidate.observedTargets.map((observed) => ({ ...observed })),
          sharedRoots: candidate.sharedRoots.map((sharedRoot) => ({
            ...sharedRoot,
            targetIds: [...sharedRoot.targetIds],
          })),
          suggestedTargetIds: [...candidate.suggestedTargetIds],
          ...(candidate.matchedInstalledSourceIds ? { matchedInstalledSourceIds: [...candidate.matchedInstalledSourceIds] } : {}),
          ...(candidate.matchedInstalledByNameSourceIds ? { matchedInstalledByNameSourceIds: [...candidate.matchedInstalledByNameSourceIds] } : {}),
        }));
      },
    });
    this.deploymentReconciler = new DeploymentReconciler();
    this.sourceLifecycle = new SourceLifecycle({
      stateStore: this.stateStore,
      backupStore: this.backupStore,
      sourceAuthorityService: this.sourceAuthorityService,
      sourceCheckoutService: this.sourceCheckoutService,
      securityScanner: this.securityScanner,
      protectedGroupOperationService: this.protectedGroupOperationService,
      externalSourceLifecycle: this.externalSourceLifecycle,
      deploymentReconciler: this.deploymentReconciler,
      createAdaptersForPreferences: (preferences) => this.createAdaptersForPreferences(preferences),
      cloneAuthorityManifest: (manifest) => this.cloneAuthorityManifest(manifest),
      cloneLockFile: (lockFile) => this.cloneLockFile(lockFile),
      importPreparationCacheStore: this.importPreparationCacheStore,
      importPreparationService: this.importPreparationService,
      getAvailableTargets: () => this.getAvailableTargets(),
      readAuthorityLockFile: async () => (await this.readRuntimeAuthorityView()).lockFile,
      resolveImportDraftForPreparedSource: (sourceLeafs, availableTargets, canonicalRepo, draft) =>
        this.resolveImportDraftForPreparedSource(sourceLeafs, availableTargets, canonicalRepo, draft),
      applyDraft: (sourceId, draft, scope, transaction) => this.applyDraftImpl(sourceId, draft, scope, transaction),
      replaceLocalImportWithManagedSymlink: (localSkillPath, sourceId, transaction) =>
        this.replaceLocalImportWithManagedSymlink(localSkillPath, sourceId, transaction),
    });
    this.syncStateStore = new SyncStateStore(this.stateStore.rootPath);
    this.portableSync = new PortableSyncRuntime({
      state: this.stateStore, sync: this.syncStateStore, desktop: this.desktopWorkspaceStore,
      aiConfig: this.aiConfigStore,
      lifecycle: this.sourceLifecycle, deployments: this.deploymentReconciler,
      sourceCheckoutService: this.sourceCheckoutService, sourceAuthorityService: this.sourceAuthorityService,
      securityScanner: this.securityScanner, operationRecoveryService: this.operationRecoveryService,
      adapters: preferences => this.createAdaptersForPreferences(preferences),
      emptyPreferences: () => this.emptyPreferencesForScope(),
    });
  }

  private async ensureBuiltInSourcesImpl(): Promise<Result<{ sourceIds: string[] }>> {
    const sourceIds: string[] = [];
    const warnings = [];
    for (const source of BUILT_IN_SKILL_SOURCES) {
      const resolved = await this.resolveBuiltInSkillPath(source.id);
      if (!resolved.path) {
        if (resolved.explicit) {
          warnings.push({
            code: "BUILT_IN_SKILL_SOURCE_MISSING",
            message: `Unable to register the built-in ${source.id} skill because its resource was not found.`,
          });
        }
        continue;
      }

      const state = await this.stateStore.readState();
      const existingSource = state.manifest.sources.find((item) => item.id === source.id);
      if (existingSource) {
        const sourceLock = state.lockFile.sources[source.id];
        if (sourceLock && await pathExists(sourceLock.localPath)) {
          if (await this.builtInSourceNeedsRefresh(resolved.path, sourceLock.localPath)) {
            const refreshed = await this.sourceLifecycle.updateSources([source.id]);
            if (!refreshed.ok) {
              warnings.push(...refreshed.warnings, ...refreshed.errors.map((error) => ({
                code: "BUILT_IN_SKILL_SOURCE_UPDATE_FAILED",
                message: error.message,
              })));
            } else {
              warnings.push(...refreshed.warnings);
            }
          }
          continue;
        }
        warnings.push({
          code: "BUILT_IN_SKILL_SOURCE_CONFLICT",
          message: `The built-in ${source.id} skill is already registered but its checkout is incomplete.`,
        });
        continue;
      }

      const added = await this.sourceAuthorityService.addSource(resolved.path, {
        sourceIdOverride: source.id,
        displayNameOverride: source.displayName,
        originLocator: `builtin:${source.id}`,
        importMode: "bootstrap-detected",
      });
      if (!added.ok) {
        warnings.push(...added.warnings, ...added.errors.map((error) => ({
          code: "BUILT_IN_SKILL_SOURCE_REGISTER_FAILED",
          message: error.message,
        })));
        continue;
      }
      sourceIds.push(source.id);
      warnings.push(...added.warnings);
    }

    return ok({ sourceIds }, warnings);
  }

  private async builtInSourceNeedsRefresh(
    packagedPath: string,
    checkoutPath: string,
  ): Promise<boolean> {
    try {
      const [packagedHash, checkoutHash] = await Promise.all([
        hashDirectory(packagedPath, { symlinkPolicy: "preserve-safe" }),
        hashDirectory(checkoutPath, { symlinkPolicy: "preserve-safe" }),
      ]);
      return packagedHash !== checkoutHash;
    } catch {
      return true;
    }
  }

  private async resolveBuiltInSkillPath(sourceId: string): Promise<{ path?: string; explicit: boolean }> {
    const explicitRoot = this.builtInSkillsRoot ?? process.env.SKILL_FLOW_BUILTIN_SKILLS_ROOT;
    const runtimeDir = path.dirname(fileURLToPath(import.meta.url));
    const roots = [
      explicitRoot,
      path.resolve(runtimeDir, "..", "skills"),
    ].filter((value): value is string => Boolean(value));

    for (const root of roots) {
      const skillPath = path.join(root, sourceId);
      if (await pathExists(path.join(skillPath, "SKILL.md"))) {
        return { path: skillPath, explicit: root === explicitRoot };
      }
    }

    return { explicit: Boolean(explicitRoot) };
  }

  private readCollectionsForRuntime(): Promise<CollectionsFile> {
    return this.stateStore.readCollections();
  }

  private async readRuntimeAuthorityView(): Promise<RuntimeAuthoritySnapshot> {
    const state = await this.stateStore.readState();

    return {
      manifest: state.manifest,
      lockFile: state.lockFile,
      preferences: state.preferences,
      state,
      collections: state.collections,
    };
  }

  private async writePreferences(preferences: PreferencesFile): Promise<PreferencesFile> {
    const state = await this.stateStore.readState();
    const nextPreferences = normalizePreferencesFile({
      ...preferences,
      migrationGeneration: state.preferences.migrationGeneration,
    });
    await this.stateStore.writeState({
      ...state,
      preferences: nextPreferences,
    });
    return nextPreferences;
  }

  private async reconcileProjectScopePreferences(
    runtimeView: RuntimeAuthoritySnapshot,
  ): Promise<PreferencesFile> {
    const discovery = await this.recentProjectService.discoverRecentProjects(
      runtimeView.preferences.recentProjects,
    );
    const reconciled = await this.projectScopeRegistry.reconcile(
      runtimeView.preferences,
      discovery,
      new Set(runtimeView.manifest.sources.map((source) => source.id)),
    );
    const nextPreferences = normalizePreferencesFile({
      ...reconciled.preferences,
      pinnedSourceIds: reconciled.preferences.pinnedSourceIds.filter((sourceId) =>
        runtimeView.manifest.sources.some((source) => source.id === sourceId) || Boolean(runtimeView.manifest.virtualGroups?.[sourceId]),
      ),
    });
    if (JSON.stringify(nextPreferences) !== JSON.stringify(runtimeView.preferences)) {
      await this.stateStore.writeState({
        ...runtimeView.state,
        preferences: nextPreferences,
      });
    }
    return nextPreferences;
  }

  private manifestSourceToView(source: ManifestFile["sources"][number]): RuntimeManifestSourceView {
    return {
      id: source.id,
      locator: source.locator,
      kind: source.kind,
      ...(source.ownership ? { ownership: source.ownership } : {}),
      ...(source.localMode ? { localMode: source.localMode } : {}),
      ...(source.syncId ? { syncId: source.syncId } : {}),
      displayName: source.displayName,
      originalDisplayName: source.displayName,
      addedAt: source.createdAt,
      ...(source.requestedPath ? { requestedPath: source.requestedPath } : {}),
      ...(source.originRequestedPath ? { originRequestedPath: source.originRequestedPath } : {}),
      ...(source.canonicalLocator !== source.locator ? { originLocator: source.canonicalLocator } : {}),
    };
  }

  private lockSourceToView(
    source: LockFile["sources"][string],
    manifestSource: ManifestFile["sources"][number] | undefined,
    lockFile: LockFile,
  ): SourceLockSummaryRecord {
    const localMode = manifestSource?.localMode ?? source.localMode;
    return {
      id: source.sourceId,
      locator: source.canonicalLocator,
      kind: source.revision.provider,
      ...(source.ownership ? { ownership: source.ownership } : {}),
      ...(localMode ? { localMode } : {}),
      ...(source.availability ? { availability: source.availability } : {}),
      ...(source.duplicateLeafs && source.duplicateLeafs.length > 0
        ? { duplicateLeafs: source.duplicateLeafs.map((item) => ({ ...item })) }
        : {}),
      displayName: manifestSource?.displayName ?? source.sourceId,
      originalDisplayName: manifestSource?.displayName ?? source.sourceId,
      checkoutPath: source.localPath,
      updatedAt: source.revision.capturedAt,
      leafIds: [...source.leafIds],
      invalidLeafs: lockFile.leafInventory
        .filter((leaf) => leaf.sourceId === source.sourceId && !leaf.valid)
        .map((leaf) => ({
          path: leaf.relativePath,
          reason: (leaf.diagnostics ?? []).map((diagnostic) => diagnostic.message).join("; ") || "Leaf is invalid.",
        })),
      ...("commit" in source.revision && source.revision.commit ? { commitSha: source.revision.commit } : {}),
      ...(source.packageSlug ? { packageSlug: source.packageSlug } : {}),
      ...(source.resolvedVersion ? { resolvedVersion: source.resolvedVersion } : {}),
      ...(source.contentHash ? { contentHash: source.contentHash } : {}),
      ...(source.versionMode ? { versionMode: source.versionMode } : {}),
      ...(source.originBranch ? { originBranch: source.originBranch } : {}),
      ...(source.importedFromTargets ? { importedFromTargets: [...source.importedFromTargets] } : {}),
      ...(source.observedTargets ? { observedTargets: source.observedTargets.map((target) => ({ ...target })) } : {}),
      ...(source.importMode ? { importMode: source.importMode } : {}),
      ...(source.observedPaths ? { observedPaths: source.observedPaths.map((item) => ({ ...item })) } : {}),
    };
  }

  private bindingToSummary(
    binding: ManifestFile["bindings"][string] | undefined,
    leafIds: string[],
  ): SourceBindingSummary {
    if (!binding) {
      return { selectedLeafIds: [], resolvedSelectedLeafCount: 0, targets: {} };
    }
    const resolvedLeafIds = new Set(leafIds);
    const selectedLeafIds = binding.selectionMode === "all" ? [...leafIds] : [...binding.selectedLeafIds];
    const resolvedSelectedLeafIds = selectedLeafIds.filter((leafId) => resolvedLeafIds.has(leafId));
    return {
      selectedLeafIds: binding.selectionMode === "all" ? [] : selectedLeafIds,
      resolvedSelectedLeafCount: resolvedSelectedLeafIds.length,
      targets: Object.fromEntries(
        binding.enabledTargets.map((target) => [
          target,
          { enabled: true, leafIds: [...resolvedSelectedLeafIds] },
        ]),
      ),
      ...(binding.directLeafIdsByTarget ? {
        directLeafIdsByTarget: Object.fromEntries(
          Object.entries(binding.directLeafIdsByTarget).map(([target, ids]) => [
            target,
            (ids ?? []).filter((leafId) => resolvedLeafIds.has(leafId)),
          ]),
        ),
      } : {}),
    };
  }

  private leafToSummary(leaf: LeafRecord): LeafSummaryRecord {
    return {
      id: leaf.id,
      sourceId: leaf.sourceId,
      name: leaf.title ?? leaf.name ?? leaf.linkName,
      linkName: leaf.linkName,
      title: leaf.title,
      description: leaf.description,
      ...(leaf.author ? { author: leaf.author } : {}),
      relativePath: leaf.relativePath,
      absolutePath: leaf.absolutePath,
      skillFilePath: leaf.skillFilePath,
      contentHash: leaf.contentHash,
      metadataWarnings: (leaf.diagnostics ?? [])
        .filter((diagnostic) =>
          diagnostic.severity === undefined
          || diagnostic.severity === "warning"
          || diagnostic.severity === "error",
        )
        .map((diagnostic) => diagnostic.message),
      valid: true,
    };
  }

  private deploymentSummaryFromProjection(projection: LockFile["projections"][number]): DeploymentSummaryRecord {
    return {
      sourceId: projection.sourceId,
      leafId: projection.leafId,
      target: projection.target,
      targetPath: projection.targetPath,
      ...(projection.targetRootPath ? { targetRootPath: projection.targetRootPath } : {}),
      strategy: projection.strategy,
      status: projection.status,
      contentHash: projection.contentHash,
      appliedAt: projection.updatedAt,
    };
  }

  private createAdaptersForPreferences(
    preferences: Pick<PreferencesFile, "customTargets" | "agentDisplayOrder"> & {
      targetStrategyOverrides?: PreferencesFile["targetStrategyOverrides"];
    },
  ): ChannelAdapter[] {
    return createChannelAdapters(
      getMergedTargetDefinitions(
        preferences.customTargets,
        preferences.agentDisplayOrder,
        preferences.targetStrategyOverrides,
      ),
    );
  }

  private async refreshAdapters(): Promise<ChannelAdapter[]> {
    const { preferences } = await this.readRuntimeAuthorityView();
    this.adapters = this.createAdaptersForPreferences(preferences);
    return this.adapters;
  }

  async addSource(
    locator: string,
    options?: SkillFlowAddOptions,
  ): Promise<Result<AddSourceResult>> {
    return this.runAuditedMutation(
      "add-source",
      {
        locator,
        project: options?.project !== false,
        requestedPath: options?.path,
        localMode: options?.localMode,
        enabledTargets: options?.enabledTargets ?? [],
        sourceIdOverride: options?.sourceIdOverride,
      },
      () => this.addSourceImpl(locator, options),
    );
  }

  getPortableSyncStatus() {
    return this.portableSync.getStatus();
  }

  setPortableSyncEnabled(enabled: boolean) {
    return this.portableSync.setEnabled(enabled);
  }

  exportPortableSyncBundle() {
    return this.portableSync.exportBundle();
  }

  confirmPortableSyncCommit(input: { expectedDigest: string; revision: number }) {
    return this.portableSync.confirmCommit(input);
  }

  reconcilePortableSyncBundle(remoteFiles: Record<string, string>, options?: { dryRun?: boolean }) {
    return this.portableSync.reconcile(remoteFiles, options?.dryRun);
  }

  async relocateLocalSource(
    sourceId: string,
    newPath: string,
  ): Promise<Result<RelocateLocalSourceResult>> {
    return this.runSerializedMutation(async () => {
      const result = await this.relocateLocalSourceImpl(sourceId, newPath);
      if (result.ok) {
        const syncId = (await this.syncStateStore.readReadonly())?.syncIdBySourceId[sourceId];
        if (syncId) await this.syncStateStore.setLocalPathOverride(syncId, result.data.localPath);
      }
      return result;
    });
  }

  private async relocateLocalSourceImpl(
    sourceId: string,
    newPath: string,
  ): Promise<Result<RelocateLocalSourceResult>> {
    const state = await this.stateStore.readState();
    const source = state.manifest.sources.find((candidate) => candidate.id === sourceId);
    const sourceLock = state.lockFile.sources[sourceId];
    if (!source || !sourceLock) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }
    if (
      source.kind !== "local"
      || (source.localMode !== "live" && sourceLock.localMode !== "live")
    ) {
      return fail({
        code: "LIVE_SOURCE_RELOCATE_UNSUPPORTED",
        message: `Skills group '${sourceId}' is not a live local source and cannot be relocated.`,
      });
    }

    const customTargetRoots = state.preferences.customTargets.map((target) => target.globalPath);
    const validated = await validateLiveLocalPath(
      newPath,
      this.stateStore.rootPath,
      customTargetRoots,
    );
    if (!validated.ok) {
      return fail({ code: validated.code, message: validated.message });
    }

    const duplicateOwner = state.manifest.sources.find((candidate) => {
      if (candidate.id === sourceId || candidate.kind !== "local") return false;
      const candidateLock = state.lockFile.sources[candidate.id];
      const candidatePath = candidateLock?.localPath;
      return candidatePath !== undefined && path.resolve(candidatePath) === validated.realPath;
    });
    if (duplicateOwner) {
      return fail({
        code: "LIVE_LOCAL_PATH_DUPLICATE",
        message: `Directory '${validated.realPath}' is already linked by skills group '${duplicateOwner.displayName}'.`,
      });
    }

    const scanned = await this.inventoryService.scanSource(
      sourceId,
      validated.realPath,
      source.displayName,
      { scanMode: "local-workspace" },
    );
    if (scanned.leafs.length === 0) {
      return fail({
        code: "NO_VALID_SKILLS",
        message: `No valid skills were found in '${validated.realPath}'.`,
      });
    }

    const portableLocator = normalizePortableHomePath(validated.realPath);
    const contentHash = await hashDirectory(validated.realPath, { symlinkPolicy: "preserve-safe" });
    const now = new Date().toISOString();
    const validLeafIdSet = new Set(scanned.leafs.map((leaf) => leaf.id));
    const warnings: Warning[] = scanned.leafs.flatMap((leaf) =>
      (leaf.diagnostics ?? [])
        .filter((diagnostic) => diagnostic.severity !== "info")
        .map((diagnostic) => ({
          code: "SKILL_METADATA_WARNING",
          message: `${leaf.relativePath}: ${diagnostic.message}`,
        })),
    );

    return this.protectedGroupOperationService.execute<RelocateLocalSourceResult, void>(
      {
        kind: "update",
        sourceId,
        sourceKind: "local",
        checkoutOwnership: "live-readonly",
      },
      {
        promote: async () => ok(undefined),
        apply: async (_promoted, transaction) => {
          const freshState = await this.stateStore.readState();
          const nextManifest = this.cloneAuthorityManifest(freshState.manifest);
          const nextLockFile = this.cloneLockFile(freshState.lockFile);
          const nextSource = nextManifest.sources.find((candidate) => candidate.id === sourceId);
          const currentLock = nextLockFile.sources[sourceId];
          if (!nextSource || !currentLock) {
            return fail({
              code: "SOURCE_NOT_FOUND",
              message: `Skills group id '${sourceId}' is not registered.`,
            });
          }

          nextSource.locator = portableLocator;
          nextSource.canonicalLocator = portableLocator;
          nextSource.localMode = "live";
          nextSource.updatedAt = now;

          const { duplicateLeafs: _previousDuplicates, ...restLock } = currentLock;
          nextLockFile.sources[sourceId] = {
            ...restLock,
            canonicalLocator: portableLocator,
            localPath: validated.realPath,
            localMode: "live",
            availability: "available",
            revision: {
              provider: "local",
              contentHash,
              capturedAt: now,
            },
            contentHash,
            leafIds: scanned.leafs.map((leaf) => leaf.id),
            ...(scanned.duplicateLeafs.length > 0
              ? { duplicateLeafs: scanned.duplicateLeafs.map((item) => ({ ...item })) }
              : {}),
          };
          nextLockFile.leafInventory = [
            ...nextLockFile.leafInventory.filter((leaf) => leaf.sourceId !== sourceId),
            ...scanned.leafs,
          ];

          const existingBinding = nextManifest.bindings[sourceId];
          let preservedSelectedLeafIds: string[] = [];
          let droppedSelectedLeafIds: string[] = [];
          if (existingBinding) {
            if (existingBinding.selectionMode === "all") {
              preservedSelectedLeafIds = scanned.leafs.map((leaf) => leaf.id);
              existingBinding.selectedLeafIds = [];
            } else {
              preservedSelectedLeafIds = existingBinding.selectedLeafIds.filter((leafId) =>
                validLeafIdSet.has(leafId),
              );
              droppedSelectedLeafIds = existingBinding.selectedLeafIds.filter((leafId) =>
                !validLeafIdSet.has(leafId),
              );
              existingBinding.selectedLeafIds = preservedSelectedLeafIds;
            }
            if (existingBinding.directLeafIdsByTarget) {
              const filteredDirect: Partial<Record<DeploymentTargetId, string[]>> = {};
              for (const [target, leafIds] of Object.entries(existingBinding.directLeafIdsByTarget)) {
                const kept = (leafIds ?? []).filter((leafId) => validLeafIdSet.has(leafId));
                if (kept.length > 0) {
                  filteredDirect[target] = kept;
                }
              }
              if (Object.keys(filteredDirect).length > 0) {
                existingBinding.directLeafIdsByTarget = filteredDirect;
              } else {
                delete existingBinding.directLeafIdsByTarget;
              }
            }
          }

          const adapters = this.createAdaptersForPreferences(freshState.preferences);
          const planned = await this.deploymentReconciler.plan({
            manifest: nextManifest,
            lockFile: nextLockFile,
            sourceIds: [sourceId],
            adapters,
            preferences: freshState.preferences,
          });
          if (!planned.ok) {
            return fail(planned.errors, [...warnings, ...planned.warnings]);
          }
          await transaction.prepareTargetMutations(
            this.deduplicateActionsForRecovery(planned.data.actions),
          );
          const applied = await this.deploymentReconciler.apply({
            lockFile: nextLockFile,
            actions: planned.data.actions,
            adapters,
            ...(planned.data.routerPlan ? { routerPlan: planned.data.routerPlan as never } : {}),
          });
          if (!applied.ok) {
            return fail(applied.errors, [...warnings, ...planned.warnings, ...applied.warnings]);
          }

          await this.stateStore.writeState({
            ...freshState,
            manifest: nextManifest,
            lockFile: nextLockFile,
          });

          return ok({
            sourceId,
            locator: portableLocator,
            localPath: validated.realPath,
            availability: "available",
            leafIds: scanned.leafs.map((leaf) => leaf.id),
            preservedSelectedLeafIds,
            droppedSelectedLeafIds,
          }, [...warnings, ...planned.warnings, ...applied.warnings]);
        },
      },
    );
  }

  async saveSkillDocument(
    input: SaveSkillDocumentInput,
  ): Promise<Result<SaveSkillDocumentResult>> {
    return this.runSerializedMutation(() => this.saveSkillDocumentImpl(input));
  }

  private async saveSkillDocumentImpl(
    input: SaveSkillDocumentInput,
  ): Promise<Result<SaveSkillDocumentResult>> {
    const state = await this.stateStore.readState();
    const source = state.manifest.sources.find((candidate) => candidate.id === input.sourceId);
    const sourceLock = state.lockFile.sources[input.sourceId];
    if (!source || !sourceLock) {
      return fail({ code: "SOURCE_NOT_FOUND", message: `Skills group id '${input.sourceId}' is not registered.` });
    }
    if (source.ownership === "external" || sourceLock.ownership === "external") {
      return fail({
        code: "SOURCE_EXTERNAL_READ_ONLY",
        message: `Source '${input.sourceId}' is owned by an external installer and is read-only.`,
      });
    }
    if (source.localMode === "live" || sourceLock.localMode === "live") {
      return fail({
        code: "LIVE_SOURCE_READONLY",
        message: "Live local sources are edited directly in their workspace directory.",
      });
    }
    if (source.kind !== "local") {
      return fail({
        code: "SOURCE_KIND_READ_ONLY",
        message: `Only managed local sources can be edited in the desktop workspace.`,
      });
    }

    const leaf = state.lockFile.leafInventory.find(
      (candidate) => candidate.id === input.leafId && candidate.sourceId === input.sourceId,
    );
    if (!leaf || !sourceLock.leafIds.includes(input.leafId)) {
      return fail({ code: "SKILL_NOT_FOUND", message: `Skill '${input.leafId}' is not part of source '${input.sourceId}'.` });
    }

    const relativePath = input.relativePath.replaceAll("\\", "/").trim();
    const documentPath = path.resolve(sourceLock.localPath, relativePath);
    const expectedSkillPath = path.resolve(leaf.skillFilePath);
    if (
      !relativePath ||
      relativePath === "." ||
      path.isAbsolute(input.relativePath) ||
      !isPathInside(sourceLock.localPath, documentPath) ||
      documentPath !== expectedSkillPath ||
      path.basename(documentPath) !== "SKILL.md"
    ) {
      return fail({
        code: "DOCUMENT_PATH_INVALID",
        message: `Document path '${input.relativePath}' is outside the registered skill file.`,
      });
    }

    let currentContent: string;
    try {
      currentContent = await fs.readFile(documentPath, "utf8");
    } catch (error) {
      return fail({ code: "DOCUMENT_NOT_FOUND", message: `Unable to read ${relativePath}: ${String(error)}` });
    }
    const previousContentHash = hashText(currentContent);
    if (previousContentHash !== input.openedContentHash) {
      return fail({
        code: "DOCUMENT_CONFLICT",
        message: `The document changed on disk after it was opened.`,
      });
    }

    const parsed = parseSkillFile(input.content, path.basename(path.dirname(documentPath)));
    if (!parsed.valid) {
      return fail({
        code: "DOCUMENT_INVALID",
        message: parsed.reason,
      });
    }

    const tempPath = `${documentPath}.${process.pid}.${crypto.randomUUID()}.tmp`;
    const originalMode = await fs.stat(documentPath).then((stats) => stats.mode).catch(() => undefined);
    try {
      await fs.writeFile(tempPath, input.content, "utf8");
      if (originalMode !== undefined) await fs.chmod(tempPath, originalMode);
      await fs.rename(tempPath, documentPath);
    } catch (error) {
      await fs.rm(tempPath, { force: true }).catch(() => {});
      return fail({ code: "DOCUMENT_WRITE_FAILED", message: `Unable to save ${relativePath}: ${String(error)}` });
    }

    const scanned = await this.inventoryService.scanSource(
      input.sourceId, sourceLock.localPath, source.displayName,
      { scanMode: "local-workspace" },
    );
    const nextLeaf = scanned.leafs.find((candidate) => candidate.id === input.leafId);
    if (!nextLeaf || nextLeaf.skillFilePath !== expectedSkillPath) {
      await this.restoreSkillDocument(documentPath, currentContent);
      return fail({ code: "DOCUMENT_INVALID", message: "Saved content no longer matches the registered skill inventory." });
    }

    const nextManifest = this.cloneAuthorityManifest(state.manifest);
    const nextLockFile = this.cloneLockFile(state.lockFile);
    nextLockFile.leafInventory = [
      ...nextLockFile.leafInventory.filter((candidate) => candidate.sourceId !== input.sourceId),
      ...scanned.leafs,
    ];
    const contentHash = await hashDirectory(sourceLock.localPath);
    const revision: SourceRevision = {
      provider: "local",
      contentHash,
      capturedAt: new Date().toISOString(),
    };
    const nextSourceLock = {
      ...sourceLock,
      revision,
      contentHash,
      leafIds: scanned.leafs.map((candidate) => candidate.id),
    };
    nextLockFile.sources[input.sourceId] = nextSourceLock;
    const nextSource = nextManifest.sources.find((candidate) => candidate.id === input.sourceId);
    if (nextSource) nextSource.updatedAt = new Date().toISOString();

    const reconciled = await this.deploymentReconciler.reconcile({
      manifest: nextManifest,
      lockFile: nextLockFile,
      sourceIds: [input.sourceId],
      adapters: this.createAdaptersForPreferences(state.preferences),
      preferences: state.preferences,
    });
    if (!reconciled.ok) {
      await this.restoreSkillDocument(documentPath, currentContent);
      return fail(reconciled.errors, reconciled.warnings);
    }

    await this.stateStore.writeState({
      ...state,
      manifest: nextManifest,
      lockFile: nextLockFile,
    });

    const reconciledProjections = reconciled.data.actions.map((action) => ({
      target: action.target,
      strategy: action.strategy,
      targetPath: action.targetPath,
      status: action.kind === "blocked"
        ? "blocked" as const
        : action.kind === "noop"
          ? "unchanged" as const
          : "updated" as const,
    }));
    const resultRevision = nextSourceLock.revision;
    return ok({
      sourceId: input.sourceId,
      leafId: input.leafId,
      relativePath: input.relativePath,
      openedContentHash: input.openedContentHash,
      previousContentHash,
      contentHash: hashText(input.content),
      revision: resultRevision,
      reconciledProjections,
    }, reconciled.warnings);
  }

  private async restoreSkillDocument(documentPath: string, content: string): Promise<void> {
    const tempPath = `${documentPath}.${process.pid}.${crypto.randomUUID()}.restore`;
    await fs.writeFile(tempPath, content, "utf8");
    await fs.rename(tempPath, documentPath);
  }

  async prepareAddSource(
    locator: string,
    options?: SkillFlowAddOptions,
  ): Promise<Result<AddSourceResult>> {
    return this.runSerializedMutation(() => this.prepareAddSourceImpl(locator, options));
  }

  private async addSourceImpl(
    locator: string,
    options?: SkillFlowAddOptions,
  ): Promise<Result<AddSourceResult>> {
    return this.sourceLifecycle.addSource(
      options,
      () => this.prepareAddSourceImpl(locator, options),
      (sourceId, draft) => this.applyDraftImpl(sourceId, draft, { kind: "global" }),
    );
  }

  private async prepareAddSourceImpl(
    locator: string,
    options?: SkillFlowAddOptions,
  ): Promise<Result<AddSourceResult>> {
    const addOptions = options ?? {};
    addOptions.onProgress?.("Preparing source");
    const result = await this.sourceAuthorityService.addSource(locator, addOptions);
    if (!result.ok) {
      return fail(result.errors, result.warnings);
    }
    addOptions.onProgress?.("Source prepared");

    const state = await this.stateStore.readState();
    const { manifest, lockFile } = state;
    const source = manifest.sources.find((item) => item.id === result.data.manifest.id);
    if (!source) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${result.data.manifest.id}' is not registered.`,
      });
    }

    const requestedPath = this.importSourcePolicy.normalizeRequestedPath(addOptions.path);
    const sourceLeafs = lockFile.leafInventory.filter((leaf) => leaf.sourceId === source.id);
    const availableTargets = addOptions.skipTargetDetection
      ? []
      : await this.getAvailableTargets();
    const preparedDraft = this.buildAddDraft(
      sourceLeafs,
      requestedPath,
      availableTargets,
      addOptions,
    );
    if (!preparedDraft.ok) {
      await this.rollbackPreparedSourceInternal(source.id);
      return fail(preparedDraft.errors, [...result.warnings, ...preparedDraft.warnings]);
    }

    const warnings = [...result.warnings];
    if (
      requestedPath &&
      !addOptions.skillNames?.length &&
      !addOptions.draft &&
      preparedDraft.data.selectedLeafIds.length < sourceLeafs.length
    ) {
      warnings.push({
        code: "ADD_SELECTION_PRESELECTED",
        message:
          `Preselected ${preparedDraft.data.selectedLeafIds.length} of ${sourceLeafs.length} ` +
          `skill${sourceLeafs.length === 1 ? "" : "s"} under '${requestedPath}'; ` +
          "the full skills group was imported.",
      });
    }

    const lockSource = lockFile.sources[source.id];
    return ok(
      {
        manifest: this.manifestSourceToView(source),
        lock: lockSource
          ? this.lockSourceToView(lockSource, source, lockFile)
          : {
          id: source.id,
          locator: source.locator,
          kind: source.kind,
          displayName: source.displayName,
          originalDisplayName: source.displayName,
          checkoutPath: result.data.lock.localPath,
          updatedAt: new Date().toISOString(),
          leafIds: result.data.lock.leafIds,
          invalidLeafs: [],
          },
        leafCount: result.data.leafCount,
        invalidLeafCount: result.data.invalidLeafCount,
        sourceId: source.id,
        availableTargets,
        draft: preparedDraft.data,
        leafs: sourceLeafs.filter((leaf) => leaf.valid).map((leaf) => this.leafToSummary(leaf)),
        projected: false,
      },
      warnings,
    );
  }

  async rollbackPreparedSource(sourceId: string): Promise<Result<{ removed: string[] }>> {
    return this.runSerializedMutation(() => this.rollbackPreparedSourceInternal(sourceId));
  }

  async previewLegacyCollectionUpgrade(collectionId: string) {
    return previewUpgrade(await this.stateStore.readStateReadonly(), collectionId);
  }

  async upgradeLegacyCollection(collectionId: string) {
    return this.runSerializedMutation(() => upgradeCollection(
      this.stateStore, this.deploymentReconciler, collectionId, this.planGroupBatch.bind(this),
    ));
  }

  async listVirtualGroupCatalog(): Promise<Result<ReturnType<typeof buildVirtualGroupCatalog>>> {
    const state = await this.stateStore.readStateReadonly();
    return ok(state ? buildVirtualGroupCatalog(state.manifest, state.lockFile, state.collections)
      : { virtualGroups: [], sources: [], legacyCollections: [] });
  }

  async upsertVirtualGroup(input: VirtualGroupInput) {
    return this.saveVirtualGroup(input, false);
  }

  async assignToVirtualGroup(input: VirtualGroupInput & { groupId: string; sourceId?: string; leafId?: string; relativePath?: string }) {
    const { sourceId, leafId, relativePath } = input;
    return this.saveVirtualGroup({
      ...input,
      ...(sourceId && leafId ? { leafRefs: [{ sourceId, leafId }] }
        : sourceId && relativePath ? { leafRefs: [{ sourceId, relativePath }] }
        : sourceId ? { wholeSourceIds: [sourceId] } : {}),
    }, true);
  }

  private async saveVirtualGroup(input: VirtualGroupInput, append: boolean): Promise<Result<{ group: VirtualGroupRecord }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      const edited = editGroup(state, input, append);
      if (!edited.ok) return fail(edited.errors, edited.warnings);
      await this.stateStore.writeState(state);
      return ok({ group: edited.data }, edited.warnings);
    });
  }

  async dissolveVirtualGroup(groupId: string): Promise<Result<{ groupId: string }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      if (!state.manifest.virtualGroups?.[groupId]?.id) {
        return fail({ code: "VIRTUAL_GROUP_NOT_FOUND", message: `Unknown virtual group '${groupId}'.` });
      }
      dissolveGroup(state, groupId);
      await this.stateStore.writeState(state);
      return ok({ groupId });
    });
  }

  async createCollection(
    options: CreateCollectionOptions,
  ): Promise<Result<CreateCollectionResult>> {
    return this.runSerializedMutation(() => this.createCollectionImpl(options));
  }

  async mergeGroups(
    options: MergeGroupsOptions,
  ): Promise<Result<CreateCollectionResult>> {
    return this.runSerializedMutation(() => this.mergeGroupsImpl(options));
  }

  async restoreCollectionSources(
    collectionId: string,
    options?: { force?: boolean },
  ): Promise<Result<RestoreMergedGroupsResult>> {
    return this.runSerializedMutation(() => this.restoreCollectionSourcesImpl(collectionId, options));
  }

  private async createCollectionImpl(
    options: CreateCollectionOptions,
  ): Promise<Result<CreateCollectionResult>> {
    const displayName = options.displayName.trim();
    if (!displayName) {
      return fail({
        code: "COLLECTION_NAME_EMPTY",
        message: "Collection name cannot be empty.",
      });
    }
    if (options.skills.length === 0) {
      return fail({
        code: "COLLECTION_SKILLS_EMPTY",
        message: "Collection must include at least one skill.",
      });
    }

    const state = await this.stateStore.readState();
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const collections: CollectionsFile = {
      ...state.collections,
      collections: { ...state.collections.collections },
    };
    const includedSkills = this.validateCollectionSkillRefs(options.skills, manifest, lockFile);
    if (!includedSkills.ok) {
      return fail(includedSkills.errors, includedSkills.warnings);
    }
    if (includedSkills.data.length === 0) {
      return fail({
        code: "COLLECTION_SKILLS_EMPTY",
        message: "Collection must include at least one skill.",
      });
    }
    const conflict = this.findCollectionSkillNameConflict(includedSkills.data, lockFile);
    if (conflict) {
      return fail(conflict);
    }

    const id = this.uniqueCollectionSourceId(displayName, manifest, collections);
    const now = new Date().toISOString();
    const enabledTargets = [...new Set(options.enabledTargets ?? [])];
    const materialized = await this.materializeCollectionMembers(
      id,
      includedSkills.data,
      manifest,
      lockFile,
      state.manifest.migrationGeneration,
      now,
    );
    if (!materialized.ok) {
      return fail(materialized.errors, materialized.warnings);
    }
    const source: ManifestFile["sources"][number] = {
      id,
      kind: "collection",
      locator: `collection:${id}`,
      canonicalLocator: `collection:${id}`,
      displayName,
      enabled: true,
      createdAt: now,
      updatedAt: now,
    };
    const collection: SkillCollectionRecord = {
      id,
      displayName,
      materializedSourceId: id,
      members: materialized.data.members,
      hiddenSourceIds: [],
      restoreSelections: {},
      createdAt: now,
      updatedAt: now,
    };

    manifest.sources.push(source);
    manifest.bindings[id] = {
      sourceId: id,
      selectionMode: "all",
      selectedLeafIds: [],
      enabledTargets,
    };
    lockFile.sources[id] = {
      sourceId: id,
      canonicalLocator: `collection:${id}`,
      revision: {
        provider: "collection",
        capturedAt: now,
      },
      localPath: materialized.data.collectionRoot,
      leafIds: materialized.data.leafs.map((leaf) => leaf.id),
    };
    lockFile.leafInventory = [...lockFile.leafInventory, ...materialized.data.leafs];
    collections.collections[id] = collection;

    const preferences = state.preferences;
    const reconciled = await this.deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: [id],
      adapters: this.createAdaptersForPreferences(preferences),
      preferences,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, reconciled.warnings);
    }

    await this.stateStore.writeState({
      ...state,
      manifest,
      lockFile,
      collections,
    });

    const group: CollectionViewRecord = this.collectionToViewRecord(collection);
    const viewSource = manifest.sources.find((item) => item.id === id) ?? {
      id,
      locator: `collection:${id}`,
      kind: "collection" as const,
      displayName,
      canonicalLocator: `collection:${id}`,
      enabled: true,
      createdAt: now,
      updatedAt: now,
    };
    const binding = manifest.bindings[id] ?? {
      sourceId: id,
      selectionMode: "selected" as const,
      selectedLeafIds: [],
      enabledTargets: [],
    };

    return ok({
      group,
      source: this.manifestSourceToView(viewSource),
      binding: this.bindingToSummary(binding, lockFile.sources[id]?.leafIds ?? []),
    }, reconciled.warnings);
  }

  private async mergeGroupsImpl(
    options: MergeGroupsOptions,
  ): Promise<Result<CreateCollectionResult>> {
    const displayName = options.displayName.trim();
    if (!displayName) {
      return fail({
        code: "COLLECTION_NAME_EMPTY",
        message: "Collection name cannot be empty.",
      });
    }

    const sourceIds = [
      ...new Set(options.sourceIds.map((sourceId) => sourceId.trim()).filter(Boolean)),
    ];
    if (sourceIds.length < 2) {
      return fail({
        code: "MERGE_GROUPS_TOO_FEW",
        message: "Merge requires at least two source groups.",
      });
    }

    const state = await this.stateStore.readState();
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const collections: CollectionsFile = {
      ...state.collections,
      collections: { ...state.collections.collections },
    };
    const sources = sourceIds.map((sourceId) =>
      manifest.sources.find((source) => source.id === sourceId),
    );
    const missingSourceId = sourceIds.find((sourceId, index) =>
      !sources[index] || sources[index]?.kind === "collection",
    );
    if (missingSourceId) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${missingSourceId}' is not registered.`,
      });
    }

    const includedSkills = sourceIds.flatMap((sourceId) =>
      (lockFile.sources[sourceId]?.leafIds ?? []).map((leafId) => ({ sourceId, leafId })),
    );
    if (includedSkills.length === 0) {
      return fail({
        code: "COLLECTION_SKILLS_EMPTY",
        message: "Collection must include at least one skill.",
      });
    }
    const validSkills = this.validateCollectionSkillRefs(includedSkills, manifest, lockFile);
    if (!validSkills.ok) {
      return fail(validSkills.errors, validSkills.warnings);
    }
    const conflict = this.findCollectionSkillNameConflict(validSkills.data, lockFile);
    if (conflict) {
      return fail(conflict);
    }

    const id = this.uniqueCollectionSourceId(displayName, manifest, collections);
    const now = new Date().toISOString();
    const enabledTargets = [...new Set(options.enabledTargets)];
    const materialized = await this.materializeCollectionMembers(
      id,
      validSkills.data,
      manifest,
      lockFile,
      state.manifest.migrationGeneration,
      now,
    );
    if (!materialized.ok) {
      return fail(materialized.errors, materialized.warnings);
    }

    const source: ManifestFile["sources"][number] = {
      id,
      kind: "collection",
      locator: `collection:${id}`,
      canonicalLocator: `collection:${id}`,
      displayName,
      enabled: true,
      createdAt: now,
      updatedAt: now,
    };
    const restoreSelections: SkillCollectionRecord["restoreSelections"] = {};
    for (const sourceId of sourceIds) {
      const sourceLock = lockFile.sources[sourceId];
      const binding = manifest.bindings[sourceId];
      if (!sourceLock || !binding) {
        continue;
      }
      restoreSelections[sourceId] = {
        sourceId,
        selectedLeafIds: binding.selectionMode === "all"
          ? [...sourceLock.leafIds]
          : [...binding.selectedLeafIds],
        enabledTargets: [...binding.enabledTargets],
        bestEffort: false,
        diagnostics: [],
      };
    }

    const collection: SkillCollectionRecord = {
      id,
      displayName,
      materializedSourceId: id,
      members: materialized.data.members,
      hiddenSourceIds: sourceIds,
      restoreSelections,
      createdAt: now,
      updatedAt: now,
    };

    manifest.sources.push(source);
    manifest.bindings[id] = {
      sourceId: id,
      selectionMode: "all",
      selectedLeafIds: [],
      enabledTargets,
    };
    lockFile.sources[id] = {
      sourceId: id,
      canonicalLocator: `collection:${id}`,
      revision: {
        provider: "collection",
        capturedAt: now,
      },
      localPath: materialized.data.collectionRoot,
      leafIds: materialized.data.leafs.map((leaf) => leaf.id),
    };
    lockFile.leafInventory = [...lockFile.leafInventory, ...materialized.data.leafs];
    collections.collections[id] = collection;
    for (const sourceId of sourceIds) {
      manifest.bindings[sourceId] = {
        sourceId,
        selectionMode: "selected",
        selectedLeafIds: [],
        enabledTargets: [],
      };
    }
    const preferences = state.preferences;
    const reconciled = await this.deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: [id, ...sourceIds],
      adapters: this.createAdaptersForPreferences(preferences),
      preferences,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, reconciled.warnings);
    }

    await this.stateStore.writeState({
      ...state,
      manifest,
      lockFile,
      collections,
    });

    const group = this.collectionToViewRecord(collection);
    const viewSource = manifest.sources.find((item) => item.id === id) ?? {
      id,
      locator: `collection:${id}`,
      kind: "collection" as const,
      displayName,
      canonicalLocator: `collection:${id}`,
      enabled: true,
      createdAt: now,
      updatedAt: now,
    };
    const binding = manifest.bindings[id] ?? {
      sourceId: id,
      selectionMode: "selected" as const,
      selectedLeafIds: [],
      enabledTargets: [],
    };

    return ok({
      group,
      source: this.manifestSourceToView(viewSource),
      binding: this.bindingToSummary(binding, lockFile.sources[id]?.leafIds ?? []),
    }, reconciled.warnings);
  }

  private async restoreCollectionSourcesImpl(
    collectionId: string,
    options?: { force?: boolean },
  ): Promise<Result<RestoreMergedGroupsResult>> {
    const state = await this.stateStore.readState();
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const collections: CollectionsFile = {
      ...state.collections,
      collections: { ...state.collections.collections },
    };
    const collection = collections.collections[collectionId];
    if (!collection) {
      return fail({
        code: "COLLECTION_NOT_FOUND",
        message: `Collection id '${collectionId}' is not registered.`,
      });
    }
    if (collection.hiddenSourceIds.length === 0) {
      const missingMemberOriginIds = [...new Set(
        collection.members
          .map((member) => member.origin.sourceId)
          .filter((originId) =>
            !manifest.sources.some((item) => item.id === originId)
            || !lockFile.sources[originId],
          ),
      )];
      const warnings: Warning[] = [{
        code: "COLLECTION_CREATE_NO_HIDDEN_SOURCES",
        message: missingMemberOriginIds.length > 0
          ? `Collection '${collectionId}' is a created snapshot with no hidden source groups, and origin source(s) are missing: ${missingMemberOriginIds.join(", ")}. The frozen copy was preserved.`
          : `Collection '${collectionId}' is a created snapshot with no hidden source groups to restore; the frozen copy was preserved.`,
      }];
      return fail({
        code: "COLLECTION_RESTORE_UNAVAILABLE",
        message: `Collection '${collectionId}' does not have hidden source groups to restore.`,
      }, warnings);
    }

    const missingOriginSourceIds: string[] = [];
    for (const sourceId of collection.hiddenSourceIds) {
      const source = manifest.sources.find((item) => item.id === sourceId);
      const sourceLock = lockFile.sources[sourceId];
      const selection = collection.restoreSelections[sourceId];
      if (!source || !sourceLock || !selection || !(await pathExists(sourceLock.localPath))) {
        missingOriginSourceIds.push(sourceId);
      }
    }

    if (missingOriginSourceIds.length > 0 && options?.force !== true) {
      return fail({
        code: "COLLECTION_ORIGIN_MISSING",
        message: `Cannot restore collection '${collectionId}' because origin source(s) are missing: ${missingOriginSourceIds.join(", ")}. Confirm with force=true to unpack anyway and discard the frozen copy.`,
      }, [{
        code: "COLLECTION_ORIGIN_MISSING",
        message: `Missing origin sources for collection '${collectionId}': ${missingOriginSourceIds.join(", ")}.`,
      }]);
    }

    const missingSet = new Set(missingOriginSourceIds);
    const restoredSourceIds: string[] = [];
    const skippedSourceIds: string[] = [];
    for (const sourceId of collection.hiddenSourceIds) {
      const source = manifest.sources.find((item) => item.id === sourceId);
      const sourceLock = lockFile.sources[sourceId];
      const selection = collection.restoreSelections[sourceId];
      if (missingSet.has(sourceId) || !source || !sourceLock || !selection) {
        skippedSourceIds.push(sourceId);
        continue;
      }
      manifest.bindings[sourceId] = this.bindingFromRestoreSelection(selection, sourceLock.leafIds);
      restoredSourceIds.push(sourceId);
    }

    manifest.bindings[collectionId] = {
      sourceId: collectionId,
      selectionMode: "selected",
      selectedLeafIds: [],
      enabledTargets: [],
    };
    const preferences = state.preferences;
    const reconciled = await this.deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: [collectionId, ...restoredSourceIds],
      adapters: this.createAdaptersForPreferences(preferences),
      preferences,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, reconciled.warnings);
    }
    manifest.sources = manifest.sources.filter((source) => source.id !== collectionId);
    delete manifest.bindings[collectionId];
    const collectionSource = lockFile.sources[collectionId];
    delete lockFile.sources[collectionId];
    lockFile.leafInventory = lockFile.leafInventory.filter((leaf) => leaf.sourceId !== collectionId);
    lockFile.projections = lockFile.projections.filter((projection) => projection.sourceId !== collectionId);
    delete collections.collections[collectionId];

    await this.stateStore.writeState({
      ...state,
      manifest,
      lockFile,
      collections,
    });
    if (collectionSource) {
      await removePath(collectionSource.localPath);
    }

    const restoreWarnings: Warning[] = [
      ...reconciled.warnings,
      ...(missingOriginSourceIds.length > 0
        ? [{
            code: "COLLECTION_RESTORE_FORCED_WITH_MISSING_ORIGINS",
            message: `Restored collection '${collectionId}' with force=true while origin source(s) were missing: ${missingOriginSourceIds.join(", ")}.`,
          }]
        : []),
    ];

    return ok(
      {
        collectionId,
        restoredSourceIds,
        skippedSourceIds,
        ...(missingOriginSourceIds.length > 0 ? { missingOriginSourceIds } : {}),
      },
      restoreWarnings,
    );
  }

  async findSkills(query: string): Promise<Result<{ candidates: SkillCandidate[] }>> {
    const { manifest, lockFile } = await this.readStateConsistently();
    const normalizedQuery = this.normalizeSearchQuery(query);
    const warnings: Warning[] = [];
    const localKeys = new Set<string>();
    const candidates: SkillCandidate[] = [];
    let remoteSearchSucceeded = false;

    for (const candidate of this.buildLocalCandidates(normalizedQuery, manifest, lockFile)) {
      candidates.push(candidate);
      localKeys.add(this.getCandidateKey(candidate));
    }

    const builtinResults = await Promise.all(
      getBuiltinGitSources().map(async (builtin) => {
        try {
          const sourceId = deriveSourceId(builtin.locator);
          const displayName = deriveDisplayName(builtin.locator);
          const search = await this.searchBuiltinGitSource(
            builtin.locator,
            builtin.branch,
            sourceId,
            displayName,
            normalizedQuery,
            builtin.path,
          );
          return {
            ok: true as const,
            candidates: search.candidates,
            warnings: search.warnings,
          };
        } catch (error) {
          return {
            ok: false as const,
            warning: {
              code: "BUILTIN_SOURCE_UNAVAILABLE",
              message: `Unable to refresh built-in source '${builtin.locator}': ${String(error)}`,
            },
          };
        }
      }),
    );

    for (const result of builtinResults) {
      if (!result.ok) {
        warnings.push(result.warning);
        continue;
      }
      warnings.push(...result.warnings);
      remoteSearchSucceeded = true;
      for (const candidate of result.candidates) {
        if (localKeys.has(this.getCandidateKey(candidate))) {
          continue;
        }
        candidates.push(candidate);
      }
    }

    try {
      const results = await searchClawHubSkills(normalizedQuery, 8);
      remoteSearchSucceeded = true;
      for (const result of results) {
        candidates.push({
          id: `clawhub:${result.slug}`,
          title: result.title,
          description: result.title,
          source: "clawhub",
          sourceLabel: "ClawHub",
          sourceId: deriveSourceId(`clawhub:${result.slug}`),
          sourceKind: "clawhub",
          locator: `clawhub:${result.slug}`,
          installed: manifest.sources.some((source) => source.id === deriveSourceId(`clawhub:${result.slug}`)),
          action: {
            type: "add-clawhub",
            slug: result.slug,
          },
        });
      }
    } catch (error) {
      warnings.push({
        code: "CLAWHUB_SEARCH_FAILED",
        message: `Unable to search ClawHub: ${String(error)}`,
      });
    }

    if (candidates.length === 0 && !remoteSearchSucceeded) {
      return fail(
        {
          code: "FIND_UNAVAILABLE",
          message: "Unable to search built-in sources or ClawHub.",
        },
        warnings,
      );
    }

    candidates.sort((left, right) => this.compareCandidates(left, right, normalizedQuery));

    return ok({ candidates }, warnings);
  }

  async listRecommendedImportGroups(): Promise<Result<{ groups: ImportGroupCandidate[] }>> {
    return this.listRecommendedImportGroupsImpl();
  }

  async scanLocalImportGroups(
    localPath?: string,
    includeSecurityScan = false,
  ): Promise<Result<{ localScanGroups: LocalScanGroup[]; scanRevision: string }>> {
    return this.scanLocalImportGroupsImpl(localPath, includeSecurityScan);
  }

  async searchImportGroups(
    query: string,
  ): Promise<Result<{ groups: ImportGroupCandidate[]; exact: boolean }>> {
    return this.searchImportGroupsImpl(query);
  }

  async inspectSkillSecurity(
    sourceId: string,
    leafId: string,
    refresh = false,
  ): Promise<Result<{ sourceId: string; leafId: string; report: SecurityScanReport }>> {
    try {
      const { lockFile } = await this.readRuntimeAuthorityView();
      const leaf = lockFile.leafInventory.find((candidate) =>
        candidate.sourceId === sourceId && candidate.id === leafId,
      );
      if (!leaf) {
        return fail({ code: "SECURITY_SKILL_NOT_FOUND", message: `Skill '${leafId}' was not found in source '${sourceId}'.` });
      }
      const report = await this.securityScanner.scanSkillDirectory(leaf.absolutePath);
      // Refresh is intentionally accepted for protocol compatibility. The scanner's
      // content-hash cache already invalidates stale reports deterministically.
      void refresh;
      return ok({ sourceId, leafId, report });
    } catch (error) {
      return fail({
        code: "SECURITY_SCAN_UNAVAILABLE",
        message: `Security scan could not be completed: ${String(error)}`,
      });
    }
  }

  async previewImportSource(
    locator: string,
    includeSecurityScan = false,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportPreviewResult>> {
    const result = await this.previewImportSourceImpl(locator, includeSecurityScan, options);
    return this.attachPreparedSecurityScan(locator, result, includeSecurityScan);
  }

  async prepareImportSource(
    locator: string,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportPreparationResult>> {
    return this.prepareImportSourceImpl(locator, options);
  }

  async commitPreparedImportSource(
    preparationId: string,
    draft?: ImportDraft,
    scope: ProjectScope = { kind: "global" },
    acknowledgeSecurityWarnings = false,
    options?: { localMode?: LocalSourceMode },
  ): Promise<Result<ImportSourceResult>> {
    const localMode = options?.localMode ?? draft?.localMode;
    return this.runAuditedMutation(
      "import-source",
      {
        preparationId,
        selectedSkillUiIds: draft?.selectedSkills?.map((skill) => skill.uiId) ?? [],
        enabledTargets: draft?.enabledTargets ?? [],
        scope,
        acknowledgeSecurityWarnings,
        ...(localMode ? { localMode } : {}),
      },
      () => this.commitPreparedImportSourceImpl(
        preparationId,
        draft,
        undefined,
        undefined,
        scope,
        acknowledgeSecurityWarnings,
        localMode,
      ),
    );
  }

  async importSource(
    locator: string,
    draft?: ImportDraft,
    scope: ProjectScope = { kind: "global" },
    acknowledgeSecurityWarnings = false,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportSourceResult>> {
    const requestedLocalMode = options?.localMode ?? draft?.localMode;
    return this.runAuditedMutation(
      "import-source",
      {
        locator,
        selectedSkillUiIds: draft?.selectedSkills?.map((skill) => skill.uiId) ?? [],
        enabledTargets: draft?.enabledTargets ?? [],
        scope,
        acknowledgeSecurityWarnings,
        ...(requestedLocalMode ? { localMode: requestedLocalMode } : {}),
      },
      () => this.importSourceImpl(locator, draft, scope, acknowledgeSecurityWarnings, requestedLocalMode),
    );
  }

  async adoptExternalSource(
    paths: string[],
    options: AdoptExternalSourceOptions = {},
  ): Promise<Result<ExternalSourceSnapshot>> {
    return this.runAuditedMutation(
      "adopt-external-source",
      { paths, displayName: options.displayName ?? "" },
      () => this.externalSourceLifecycle.adopt(paths, options),
    );
  }

  async scanExternalCandidates(): Promise<Result<{ candidates: ExternalSkillCandidate[]; scannedAt: string }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      const ignoredOccurrenceFingerprints = await this.readIgnoredLocalScanFingerprints();
      const candidates = await this.workspaceBootstrapService.scanUnmanagedLocalSkills(
        state.manifest,
        state.lockFile,
        undefined,
        {
          ignoredOccurrenceFingerprints,
          customTargets: state.preferences.customTargets,
        },
      );
      return ok({
        candidates: candidates.map((candidate) => ({ ...candidate, observedTargets: candidate.observedTargets.map((target) => ({ ...target })) })),
        scannedAt: new Date().toISOString(),
      });
    });
  }

  async migrateExternalSkill(input: MigrateExternalSkillInput): Promise<Result<{
    sourceId: string;
    sourcePath: string;
    targetPaths: Array<{ target: DeploymentTargetId; path: string; strategy: "symlink" | "copy" }>;
  }>> {
    return this.runAuditedMutation(
      "add-source",
      { candidateId: input.candidateId, targetIds: input.targetIds },
      () => this.migrateExternalSkillImpl(input),
    );
  }

  async absorbLocalScanSkill(input: AbsorbLocalScanInput | AbsorbLocalScanCandidateInput): Promise<Result<AbsorbLocalScanResult>> {
    if ("candidateId" in input) {
      return this.runAuditedMutation(
        "import-source",
        { candidateId: input.candidateId, commitStrategy: input.commitStrategy, targetIds: input.targetIds },
        () => this.absorbScannedCandidate(input),
      );
    }
    return this.runAuditedMutation(
      "import-source",
      {
        mode: input.mode,
        targetSourceId: input.targetSourceId,
        skillCount: input.skills.length,
        targetIds: input.targetIds,
      },
      () => this.absorbLocalScanSkillImpl(input),
    );
  }

  private async migrateExternalSkillImpl(input: MigrateExternalSkillInput): Promise<Result<{
    sourceId: string;
    sourcePath: string;
    targetPaths: Array<{ target: DeploymentTargetId; path: string; strategy: "symlink" | "copy" }>;
  }>> {
    if (input.destination !== "managed-source") {
      return fail({ code: "MIGRATION_DESTINATION_INVALID", message: "External skills can only migrate to a managed source." });
    }
    const absorbed = await this.absorbScannedCandidate(input, input.strategyByTarget);
    if (!absorbed.ok) {
      return fail(absorbed.errors, absorbed.warnings);
    }
    const first = absorbed.data.absorbedSources[0];
    if (!first) {
      return fail({ code: "MIGRATION_FAILED", message: "No source was created during external skill migration." }, absorbed.warnings);
    }
    return ok({
      sourceId: first.sourceId,
      sourcePath: first.sourcePath,
      targetPaths: first.targetPaths,
    }, absorbed.warnings);
  }

  private async absorbScannedCandidate(
    input: AbsorbLocalScanCandidateInput,
    strategyByTarget?: AbsorbLocalScanInput["strategyByTarget"],
  ): Promise<Result<AbsorbLocalScanResult>> {
    const state = await this.stateStore.readState();
    const ignoredOccurrenceFingerprints = await this.readIgnoredLocalScanFingerprints();
    const candidates = await this.workspaceBootstrapService.scanUnmanagedLocalSkills(
      state.manifest,
      state.lockFile,
      undefined,
      {
        includeHashMatchedExternalCopies: true,
        ignoredOccurrenceFingerprints,
        customTargets: state.preferences.customTargets,
      },
    );
    const candidate = candidates.find((item) => item.candidateId === input.candidateId);
    if (!candidate || candidate.contentHash !== input.expectedContentHash
      || (input.sourcePath && path.resolve(expandHomePath(input.sourcePath)) !== path.resolve(candidate.path))) {
      return fail({ code: "CANDIDATE_STALE", message: "The external Skill changed before migration. Scan again and retry." });
    }

    const cleanupOnly = input.commitStrategy === "cleanup-only";
    const attach = input.commitStrategy === "attach-existing" || (!input.commitStrategy && !!input.matchedSourceId);
    if (attach || cleanupOnly) {
      const match = await this.resolveInstalledOverlapMatch(candidate, state.manifest, state.lockFile);
      if (!match || match.matchedSourceId !== input.matchedSourceId || (input.matchKind && match.matchKind !== input.matchKind)) {
        return fail({ code: "CANDIDATE_STALE", message: "The installed skill match changed. Scan again and retry." });
      }
      if (cleanupOnly && match.matchKind === "name-drift") {
        return fail({
          code: "DRIFT_CLEANUP_REQUIRES_CONFIRMATION",
          message: "Drifted local skill cannot be cleaned up through legacy cleanup-only without explicit confirmation.",
        });
      }
      if (attach && match.matchKind === "name-drift" && input.matchKind !== "name-drift") {
        return fail({
          code: "DRIFT_CONFIRMATION_REQUIRED",
          message: "Drifted local skill requires explicit drift confirmation before takeover.",
        });
      }
    }
    if (!cleanupOnly) {
      try {
        const report = await this.securityScanner.scanSkillDirectory(candidate.path);
        const summary = this.securityScanner.summary(report);
        if (summary.status === "failed") {
          return fail({ code: "SECURITY_SCAN_FAILED", message: `Security scan failed for '${candidate.displayName}'.` });
        }
        if (summary.status === "warnings" || summary.status === "partial" || summary.warningCount > 0 || summary.coverage === "partial") {
          return fail({
            code: "SECURITY_REVIEW_REQUIRED",
            message: `Security warnings require review via resolve-local-scan-group for '${candidate.displayName}'.`,
          });
        }
      } catch (error) {
        return fail({
          code: "SECURITY_SCAN_FAILED",
          message: `Security scan failed for '${candidate.displayName}': ${String(error)}`,
        });
      }
    }
    const candidateNameKey = (candidate.title || candidate.displayName).trim().toLowerCase();
    const siblingIdenticalCandidates = candidates.filter((item) =>
      item.contentHash === candidate.contentHash
      && (item.title || item.displayName).trim().toLowerCase() === candidateNameKey,
    );
    const mergedObservedTargets = new Map<string, {
      target: DeploymentTargetId;
      rootPath: string;
      targetPath: string;
    }>();
    const mergedOccurrences = new Map<string, LocalScanOccurrence>();
    for (const sibling of siblingIdenticalCandidates) {
      for (const observed of sibling.observedTargets) {
        const key = `${observed.target}\n${path.resolve(observed.targetPath)}`;
        if (!mergedObservedTargets.has(key)) {
          mergedObservedTargets.set(key, {
            target: observed.target,
            rootPath: observed.rootPath,
            targetPath: observed.targetPath,
          });
        }
      }
      for (const occurrence of sibling.occurrences ?? []) {
        if (!mergedOccurrences.has(occurrence.occurrenceId)) {
          mergedOccurrences.set(occurrence.occurrenceId, occurrence);
        }
      }
    }

    return this.absorbLocalScanSkillImpl({
      mode: cleanupOnly
        ? "cleanup-only"
        : attach
          ? "link-to-installed"
          : input.commitStrategy === "individual-sources-with-tag"
            ? "individual-sources-with-tag"
            : "managed-source",
      ...((attach || cleanupOnly) && input.matchedSourceId ? { targetSourceId: input.matchedSourceId } : {}),
      ...(input.autoTag ? { autoTag: input.autoTag } : {}),
      displayName: candidate.displayName,
      skills: [{
        candidateId: candidate.candidateId,
        skillPath: candidate.path,
        expectedContentHash: input.expectedContentHash,
        displayName: candidate.displayName,
        observedTargetPaths: [...mergedObservedTargets.values()],
        explicitRemovalOccurrences: [...mergedOccurrences.values()],
      }],
      targetIds: cleanupOnly ? [] : input.targetIds,
      ...(strategyByTarget ? { strategyByTarget } : {}),
    });
  }

  async resolveLocalScanGroup(
    input: ResolveLocalScanGroupInput,
  ): Promise<Result<ResolveLocalScanGroupResult>> {
    return this.runAuditedMutation(
      "import-source",
      {
        operationId: input.operationId,
        groupId: input.groupId,
        action: input.action,
        selectionCount: input.selections.length,
      },
      () => this.resolveLocalScanGroupImpl(input),
    );
  }

  private async resolveLocalScanGroupImpl(
    input: ResolveLocalScanGroupInput,
  ): Promise<Result<ResolveLocalScanGroupResult>> {
    const requestDigest = this.computeResolveRequestDigest(input);
    const persistedReceipt = await this.readPersistedLocalScanReceipt(input.operationId);
    if (persistedReceipt) {
      if (persistedReceipt.requestDigest !== requestDigest) {
        return fail({
          code: "OPERATION_ID_CONFLICT",
          message: `Operation '${input.operationId}' was already committed with a different request payload.`,
        });
      }
      return ok({ ...persistedReceipt.result, idempotentReplay: true });
    }
    const cached = this.resolvedLocalScanOperations.get(input.operationId);
    if (cached) {
      if (cached.requestDigest !== requestDigest) {
        return fail({
          code: "OPERATION_ID_CONFLICT",
          message: `Operation '${input.operationId}' was already committed with a different request payload.`,
        });
      }
      return ok({ ...cached.result, idempotentReplay: true });
    }
    if (input.selections.length === 0) {
      return fail({
        code: "SELECTIONS_REQUIRED",
        message: "At least one local skill selection is required.",
      });
    }
    if (input.action === "takeover" || input.action === "import") {
      const hasEmptyTargets = input.selections.some((sel) => sel.deployTargetIds.length === 0);
      if (hasEmptyTargets) {
        return fail({
          code: "DEPLOY_TARGETS_REQUIRED",
          message: `At least one deployment target is required for ${input.action}.`,
        });
      }
    }

    const state = await this.stateStore.readState();
    const ignoredOccurrenceFingerprints = await this.readIgnoredLocalScanFingerprints();
    const availableTargets = new Set(await this.getAvailableTargets());
    const scanned = await this.workspaceBootstrapService.scanUnmanagedLocalSkills(
      state.manifest,
      state.lockFile,
      undefined,
      {
        includeHashMatchedExternalCopies: true,
        ignoredOccurrenceFingerprints,
        customTargets: state.preferences.customTargets,
      },
    );
    const liveGroups = (await this.buildLocalScanGroups(
      scanned,
      state.manifest,
      state.lockFile,
      false,
      availableTargets,
    )).sort((left, right) => left.title.localeCompare(right.title));
    const liveRevision = this.computeLocalScanRevision(
      liveGroups,
      state.manifest,
      state.lockFile,
      ignoredOccurrenceFingerprints,
    );
    if (input.scanRevision && input.scanRevision !== liveRevision) {
      return fail({
        code: "CANDIDATE_STALE",
        message: "Local scan state changed since this group was scanned. Scan again and retry.",
      });
    }
    const liveGroup = liveGroups.find((group) => group.id === input.groupId);
    if (!liveGroup) {
      return fail({
        code: "CANDIDATE_STALE",
        message: `Local scan group '${input.groupId}' is no longer present. Scan again and retry.`,
      });
    }

    const occurrenceIndex = new Map<string, { occurrence: LocalScanOccurrence; skill: LocalSkillScanResult }>();
    for (const skill of scanned) {
      for (const occurrence of skill.occurrences ?? []) {
        occurrenceIndex.set(occurrence.occurrenceId, { occurrence, skill });
      }
    }

    type VerifiedSelection = {
      selection: ResolveLocalScanGroupInput["selections"][number];
      occurrences: LocalScanOccurrence[];
      representativeSkill: LocalSkillScanResult;
      resolvedRealPath: string;
      serverMatchedSourceId?: string;
      serverMatchedLeafId?: string;
      serverMatchKind?: "exact" | "name-drift";
    };

    const verifiedSelections: VerifiedSelection[] = [];
    const requestedOccurrenceIds = new Set<string>();
    for (const selection of input.selections) {
      const liveSkill = liveGroup.skills.find((skill) => skill.id === selection.skillId);
      const liveVariant = liveSkill?.variants.find((variant) => variant.id === selection.variantId);
      if (!liveSkill || !liveVariant || !liveVariant.importable) {
        return fail({
          code: "CANDIDATE_STALE",
          message: `Selected skill variant '${selection.skillId}/${selection.variantId}' is no longer available in '${input.groupId}'.`,
        });
      }
      if (liveVariant.contentHash !== selection.expectedContentHash) {
        return fail({
          code: "CANDIDATE_STALE",
          message: `Content hash for '${selection.skillId}' changed before applying. Scan again and retry.`,
        });
      }
      const allowedOccIds = new Set((liveVariant.occurrences ?? []).map((occ) => occ.occurrenceId));
      const matchedOccurrences: LocalScanOccurrence[] = [];
      let representativeSkill: LocalSkillScanResult | undefined;
      for (const occId of uniqueNonEmptyStrings(selection.occurrenceIds)) {
        if (!allowedOccIds.has(occId)) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `Occurrence '${occId}' does not belong to '${selection.skillId}/${selection.variantId}'.`,
          });
        }
        const entry = occurrenceIndex.get(occId);
        if (!entry) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `Local occurrence '${occId}' is no longer available. Scan again and retry.`,
          });
        }
        const liveOk = await this.verifyOccurrenceMatchesDisk(entry.occurrence, selection.expectedContentHash);
        if (!liveOk) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `Local skill at '${entry.occurrence.entryPath}' changed before applying. Scan again and retry.`,
          });
        }
        matchedOccurrences.push(entry.occurrence);
        requestedOccurrenceIds.add(occId);
        representativeSkill ??= entry.skill;
      }
      if (!representativeSkill || matchedOccurrences.length === 0) {
        return fail({
          code: "CANDIDATE_STALE",
          message: `No valid local occurrences were found for '${selection.skillId}'.`,
        });
      }
      const liveInstalledMatch = this.matchLocalScanInstalledSource(
        representativeSkill,
        state.manifest,
        state.lockFile,
      );
      const promotedSourceId = liveVariant.matchedSourceId
        ?? liveSkill.matchedSourceId
        ?? (liveGroup.provenance?.tier === "L1-installed" ? liveGroup.provenance.matchedSourceId : undefined)
        ?? liveInstalledMatch?.matchedSourceId;
      const promotedLeafId = liveVariant.matchedLeafId
        ?? liveSkill.matchedLeafId
        ?? liveInstalledMatch?.matchedLeafId;
      const promotedMatchKind = liveVariant.matchKind
        ?? liveSkill.matchKind
        ?? (liveGroup.provenance?.tier === "L1-installed" ? liveGroup.provenance.matchKind : undefined)
        ?? liveInstalledMatch?.matchKind;
      if (
        selection.matchedLeafId
        && promotedLeafId
        && selection.matchedLeafId !== promotedLeafId
      ) {
        return fail({
          code: "CANDIDATE_STALE",
          message: `Matched leaf '${selection.matchedLeafId}' does not match live leaf '${promotedLeafId}' for '${selection.skillId}'.`,
        });
      }
      const resolvedRealPath = await fs.realpath(matchedOccurrences[0]!.realPath)
        .catch(() => path.resolve(matchedOccurrences[0]!.realPath));
      verifiedSelections.push({
        selection,
        occurrences: matchedOccurrences,
        representativeSkill,
        resolvedRealPath,
        ...(promotedSourceId ? { serverMatchedSourceId: promotedSourceId } : {}),
        ...(promotedLeafId ? { serverMatchedLeafId: promotedLeafId } : {}),
        ...(promotedMatchKind ? { serverMatchKind: promotedMatchKind } : {}),
      });
    }

    const buildPostCommitOutcome = async (
      action: ResolveLocalScanGroupInput["action"],
      absorbedSources: ResolveLocalScanGroupResult["absorbedSources"],
      warnings: Warning[],
      extra: { autoTag?: string; convertedGitSourceId?: string } = {},
    ): Promise<Result<ResolveLocalScanGroupResult>> => {
      const postScan = await this.scanLocalImportGroupsImpl(undefined, true);
      if (!postScan.ok) {
        const result: ResolveLocalScanGroupResult = {
          operationId: input.operationId,
          groupId: input.groupId,
          action,
          resolvedOccurrenceIds: [...requestedOccurrenceIds],
          scanRevision: "",
          postScanVerified: false,
          absorbedSources,
          ...(extra.autoTag ? { autoTag: extra.autoTag } : {}),
          ...(extra.convertedGitSourceId ? { convertedGitSourceId: extra.convertedGitSourceId } : {}),
        };
        const receiptWarning = await this.persistLocalScanReceipt(input.operationId, requestDigest, result);
        return ok(result, [
          ...warnings,
          ...(receiptWarning ? [receiptWarning] : []),
          {
            code: "POST_COMMIT_RESCAN_FAILED",
            message: `Operation committed, but post-commit rescan failed: ${postScan.errors[0]?.message ?? "unknown error"}`,
          },
        ]);
      }
      const residual = this.findResidualOccurrenceIds(postScan.data.localScanGroups, requestedOccurrenceIds);
      if (residual.length > 0) {
        return fail({
          code: "POST_COMMIT_RESIDUAL_OCCURRENCES",
          message: `Resolved occurrences still appear after rescan: ${residual.join(", ")}`,
        }, warnings);
      }
      const remainingGroup = postScan.data.localScanGroups.find((group) => group.id === input.groupId);
      const result: ResolveLocalScanGroupResult = {
        operationId: input.operationId,
        groupId: input.groupId,
        action,
        resolvedOccurrenceIds: [...requestedOccurrenceIds],
        scanRevision: postScan.data.scanRevision,
        postScanVerified: true,
        ...(remainingGroup ? { remainingGroup } : {}),
        absorbedSources,
        ...(extra.autoTag ? { autoTag: extra.autoTag } : {}),
        ...(extra.convertedGitSourceId ? { convertedGitSourceId: extra.convertedGitSourceId } : {}),
      };
      const receiptWarning = await this.persistLocalScanReceipt(input.operationId, requestDigest, result);
      return ok(result, receiptWarning ? [...warnings, receiptWarning] : warnings);
    };

    // 1. Ignore: zero disk mutations, persist occurrence fingerprints into desktop workspace store.
    if (input.action === "ignore") {
      const now = new Date().toISOString();
      await this.desktopWorkspaceStore.update((current) => {
        const ignored = { ...(current.ignoredLocalScanOccurrences ?? {}) };
        for (const item of verifiedSelections) {
          for (const occ of item.occurrences) {
            ignored[occ.fingerprint] = {
              entryPath: occ.entryPath,
              entryKind: occ.entryKind,
              ...(occ.linkText !== undefined ? { linkText: occ.linkText } : {}),
              contentHash: occ.contentHash,
              fingerprint: occ.fingerprint,
              updatedAt: now,
            };
          }
        }
        return {
          ...current,
          ignoredLocalScanOccurrences: ignored,
        };
      });
      return buildPostCommitOutcome("ignore", [], []);
    }

    // 2. Cleanup: atomic transaction, never mutates manifest/bindings, blocks drift unless explicitly confirmed.
    if (input.action === "cleanup") {
      const bySourceId = new Map<string, VerifiedSelection[]>();
      for (const item of verifiedSelections) {
        const matchedSourceId = item.selection.matchedSourceId;
        if (!matchedSourceId) {
          return fail({
            code: "ABSORB_TARGET_SOURCE_REQUIRED",
            message: `matchedSourceId is required to clean up '${item.selection.skillId}'.`,
          });
        }
        if (!item.serverMatchedSourceId || item.serverMatchedSourceId !== matchedSourceId) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `The installed skill match for '${item.selection.skillId}' changed. Scan again and retry.`,
          });
        }
        if (
          (item.serverMatchKind === "name-drift" || item.selection.matchKind === "name-drift")
          && input.allowDriftCleanup !== true
        ) {
          return fail({
            code: "DRIFT_CLEANUP_REQUIRES_CONFIRMATION",
            message: `Skill '${item.selection.skillId}' differs from the installed version and cannot be cleaned up as an exact duplicate without explicit confirmation.`,
          });
        }
        const bucket = bySourceId.get(matchedSourceId) ?? [];
        bucket.push(item);
        bySourceId.set(matchedSourceId, bucket);
      }

      const absorbedSources: ResolveLocalScanGroupResult["absorbedSources"] = [];
      const warnings: Warning[] = [];
      for (const [sourceId, items] of bySourceId.entries()) {
        const verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }> = items.map((item) => ({
          candidateId: item.selection.candidateId ?? item.representativeSkill.candidateId,
          skillPath: item.representativeSkill.path,
          expectedContentHash: item.selection.expectedContentHash,
          displayName: item.representativeSkill.displayName,
          explicitRemovalOccurrences: item.occurrences,
          observedTargetPaths: item.occurrences.flatMap((occ) =>
            occ.readerTargetIds.map((target) => ({
              target,
              rootPath: occ.rootPath,
              targetPath: occ.entryPath,
            })),
          ),
          resolvedPath: item.resolvedRealPath,
        }));
        const cleaned = await this.cleanupOverlapExternalCopies(sourceId, verifiedSkills, {
          transactionTag: input.operationId,
          explicitRemovalMode: true,
        });
        if (!cleaned.ok) {
          return fail(cleaned.errors, [...warnings, ...cleaned.warnings]);
        }
        warnings.push(...cleaned.warnings);
        absorbedSources.push(...cleaned.data.absorbedSources);
      }

      return buildPostCommitOutcome("cleanup", absorbedSources, warnings);
    }

    // 3. Takeover or Import: validate deploy targets & security review first.
    const allDeployTargets = uniqueNonEmptyStrings(
      verifiedSelections.flatMap((item) => item.selection.deployTargetIds),
    );
    const unavailableTargets = allDeployTargets.filter((target) => !availableTargets.has(target));
    if (unavailableTargets.length > 0) {
      return fail({
        code: "TARGET_NOT_AVAILABLE",
        message: `Target(s) unavailable: ${unavailableTargets.join(", ")}.`,
      });
    }

    const securitySummaries: Array<{ key: string; summary: SecurityScanSummary }> = [];
    const seenVariantKeys = new Set<string>();
    for (const item of verifiedSelections) {
      const key = `${item.selection.variantId}:${item.selection.expectedContentHash}`;
      if (seenVariantKeys.has(key)) continue;
      seenVariantKeys.add(key);
      try {
        const report = await this.securityScanner.scanSkillDirectory(item.resolvedRealPath);
        const summary = this.securityScanner.summary(report);
        if (summary.status === "failed") {
          return fail({
            code: "SECURITY_SCAN_FAILED",
            message: `Security scan failed for '${item.selection.skillId}'.`,
          });
        }
        securitySummaries.push({ key, summary });
      } catch (error) {
        return fail({
          code: "SECURITY_SCAN_FAILED",
          message: `Security scan failed for '${item.selection.skillId}': ${String(error)}`,
        });
      }
    }
    const securityDigest = this.computeLocalScanSecurityDigest(securitySummaries);
    if (securityDigest && input.acknowledgedSecurityDigest !== securityDigest) {
      return fail({
        code: "SECURITY_REVIEW_REQUIRED",
        message: `Security warnings require review before continuing (${securityDigest}).`,
      });
    }

    // 3a. Takeover (attach to installed source)
    if (input.action === "takeover") {
      const bySourceId = new Map<string, VerifiedSelection[]>();
      for (const item of verifiedSelections) {
        const matchedSourceId = item.selection.matchedSourceId;
        if (!matchedSourceId) {
          return fail({
            code: "ABSORB_TARGET_SOURCE_REQUIRED",
            message: `matchedSourceId is required to take over '${item.selection.skillId}'.`,
          });
        }
        if (!item.serverMatchedSourceId || item.serverMatchedSourceId !== matchedSourceId) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `The installed skill match for '${item.selection.skillId}' changed. Scan again and retry.`,
          });
        }
        if (
          (item.serverMatchKind === "name-drift" || item.selection.matchKind === "name-drift")
          && item.selection.driftDecision !== "use-installed"
        ) {
          return fail({
            code: "DRIFT_CONFIRMATION_REQUIRED",
            message: `Drifted skill '${item.selection.skillId}' requires explicit confirmation before takeover.`,
          });
        }
        const bucket = bySourceId.get(matchedSourceId) ?? [];
        bucket.push(item);
        bySourceId.set(matchedSourceId, bucket);
      }

      const absorbedSources: ResolveLocalScanGroupResult["absorbedSources"] = [];
      const warnings: Warning[] = [];
      for (const [sourceId, items] of bySourceId.entries()) {
        const targetIds = uniqueNonEmptyStrings(items.flatMap((item) => item.selection.deployTargetIds));
        const verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }> = items.map((item) => ({
          candidateId: item.selection.candidateId ?? item.representativeSkill.candidateId,
          skillPath: item.representativeSkill.path,
          expectedContentHash: item.selection.expectedContentHash,
          displayName: item.representativeSkill.displayName,
          ...(item.serverMatchedLeafId ? { matchedLeafId: item.serverMatchedLeafId } : {}),
          targetIds: item.selection.deployTargetIds,
          explicitRemovalOccurrences: item.occurrences,
          observedTargetPaths: item.occurrences.flatMap((occ) =>
            occ.readerTargetIds.map((target) => ({
              target,
              rootPath: occ.rootPath,
              targetPath: occ.entryPath,
            })),
          ),
          resolvedPath: item.resolvedRealPath,
        }));
        const absorbed = await this.absorbIntoInstalledSource(
          sourceId,
          verifiedSkills,
          targetIds,
          {},
          { transactionTag: input.operationId, explicitRemovalMode: true },
        );
        if (!absorbed.ok) {
          return fail(absorbed.errors, [...warnings, ...absorbed.warnings]);
        }
        warnings.push(...absorbed.warnings);
        absorbedSources.push(...absorbed.data.absorbedSources);
      }

      return buildPostCommitOutcome("takeover", absorbedSources, warnings);
    }

    // 3b. Import (create managed source(s))
    const verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }> = verifiedSelections.map((item) => ({
      candidateId: item.selection.candidateId ?? item.representativeSkill.candidateId,
      skillPath: item.representativeSkill.path,
      expectedContentHash: item.selection.expectedContentHash,
      displayName: item.representativeSkill.displayName,
      targetIds: item.selection.deployTargetIds,
      explicitRemovalOccurrences: item.occurrences,
      observedTargetPaths: item.occurrences.flatMap((occ) =>
        occ.readerTargetIds.map((target) => ({
          target,
          rootPath: occ.rootPath,
          targetPath: occ.entryPath,
        })),
      ),
      resolvedPath: item.resolvedRealPath,
    }));

    const absorbedSources: ResolveLocalScanGroupResult["absorbedSources"] = [];
    const warnings: Warning[] = [];
    let resolvedAutoTag: string | undefined;

    if (input.commitStrategy === "individual-sources-with-tag") {
      const autoTag = input.autoTag?.trim() || undefined;
      resolvedAutoTag = autoTag;
      for (const skill of verifiedSkills) {
        const skillTargets = uniqueNonEmptyStrings(skill.targetIds ?? allDeployTargets);
        const managed = await this.absorbIntoManagedSource(
          [skill],
          skillTargets,
          {},
          skill.displayName ?? path.basename(skill.resolvedPath),
          { transactionTag: `${input.operationId}-${skill.displayName ?? "skill"}`, explicitRemovalMode: true },
        );
        if (!managed.ok) {
          return fail(managed.errors, [...warnings, ...managed.warnings]);
        }
        warnings.push(...managed.warnings);
        absorbedSources.push(...managed.data);
      }
      const uniqueSourceIds = uniqueNonEmptyStrings(absorbedSources.map((item) => item.sourceId));
      if (uniqueSourceIds.length > 0 && autoTag) {
        await this.desktopWorkspaceStore.update((current) => {
          const tagsByGroupKey = { ...current.groupTags.tagsByGroupKey };
          for (const sourceId of uniqueSourceIds) {
            const key = `source:${sourceId}`;
            const existing = tagsByGroupKey[key] ?? [];
            const existingIds = new Set(existing.map((tag) => tag.tagId ?? tag.title));
            if (!existingIds.has(autoTag)) {
              tagsByGroupKey[key] = [
                ...existing,
                { title: autoTag, accentRawValue: "accent" },
              ];
            }
          }
          return {
            ...current,
            groupTags: { ...current.groupTags, tagsByGroupKey },
          };
        });
      }
    } else {
      const managed = await this.absorbIntoManagedSource(
        verifiedSkills,
        allDeployTargets,
        {},
        input.displayName,
        { transactionTag: input.operationId, explicitRemovalMode: true },
      );
      if (!managed.ok) {
        return fail(managed.errors, [...warnings, ...managed.warnings]);
      }
      warnings.push(...managed.warnings);
      absorbedSources.push(...managed.data);
    }

    let convertedGitSourceId: string | undefined;
    if (input.gitUpstreamLocator?.trim()) {
      const createdLocalIds = uniqueNonEmptyStrings(absorbedSources.map((item) => item.sourceId));
      if (createdLocalIds.length > 0) {
        // Call internal impl directly (we are already inside runAuditedMutation) to avoid mutationQueue deadlock!
        const converted = await this.convertLocalSourcesToGitImpl({
          gitLocator: input.gitUpstreamLocator.trim(),
          localSourceIds: createdLocalIds,
        });
        if (converted.ok) {
          convertedGitSourceId = converted.data.targetSourceId;
          warnings.push(...converted.warnings);
        } else {
          warnings.push({
            code: "LOCAL_TO_GIT_CONVERSION_SKIPPED",
            message: converted.errors[0]?.message ?? "Unable to convert imported local source to Git repository.",
          });
        }
      }
    }

    return buildPostCommitOutcome("import", absorbedSources, warnings, {
      ...(resolvedAutoTag ? { autoTag: resolvedAutoTag } : {}),
      ...(convertedGitSourceId ? { convertedGitSourceId } : {}),
    });
  }

  private localScanReceiptsPath(): string {
    return path.join(this.stateStore.rootPath, "local-scan-receipts.json");
  }

  private computeResolveRequestDigest(input: ResolveLocalScanGroupInput): string {
    const normalized = {
      groupId: input.groupId,
      scanRevision: input.scanRevision ?? null,
      action: input.action,
      commitStrategy: input.commitStrategy ?? null,
      displayName: input.displayName ?? null,
      autoTag: input.autoTag ?? null,
      gitUpstreamLocator: input.gitUpstreamLocator ?? null,
      acknowledgedSecurityDigest: input.acknowledgedSecurityDigest ?? null,
      allowDriftCleanup: input.allowDriftCleanup ?? null,
      selections: [...input.selections]
        .map((sel) => ({
          skillId: sel.skillId,
          variantId: sel.variantId,
          occurrenceIds: [...sel.occurrenceIds].sort(),
          expectedContentHash: sel.expectedContentHash,
          deployTargetIds: [...sel.deployTargetIds].sort(),
          matchedSourceId: sel.matchedSourceId ?? null,
          matchedLeafId: sel.matchedLeafId ?? null,
          matchKind: sel.matchKind ?? null,
          driftDecision: sel.driftDecision ?? null,
        }))
        .sort((a, b) => Buffer.compare(Buffer.from(`${a.skillId}:${a.variantId}`, "utf8"), Buffer.from(`${b.skillId}:${b.variantId}`, "utf8"))),
    };
    return crypto.createHash("sha256").update(JSON.stringify(normalized), "utf8").digest("hex");
  }

  private async readPersistedLocalScanReceipt(
    operationId: string,
  ): Promise<{ requestDigest: string; result: ResolveLocalScanGroupResult } | undefined> {
    const file = await readJsonFile<{
      receipts?: Record<string, { requestDigest: string; result: ResolveLocalScanGroupResult; createdAt: string }>;
    } | undefined>(this.localScanReceiptsPath(), undefined).catch(() => undefined);
    return file?.receipts?.[operationId];
  }

  private async persistLocalScanReceipt(
    operationId: string,
    requestDigest: string,
    result: ResolveLocalScanGroupResult,
  ): Promise<Warning | undefined> {
    this.resolvedLocalScanOperations.set(operationId, { requestDigest, result });
    const receiptPath = this.localScanReceiptsPath();
    try {
      const existing = await readJsonFile<{
        receipts?: Record<string, { requestDigest: string; result: ResolveLocalScanGroupResult; createdAt: string }>;
      } | undefined>(receiptPath, undefined).catch(() => undefined);
      const receipts = { ...(existing?.receipts ?? {}) };
      receipts[operationId] = {
        requestDigest,
        result,
        createdAt: new Date().toISOString(),
      };
      const entries = Object.entries(receipts)
        .sort((a, b) => b[1].createdAt.localeCompare(a[1].createdAt))
        .slice(0, 50);
      await writeJsonFile(receiptPath, { receipts: Object.fromEntries(entries) });
      return undefined;
    } catch (error) {
      return {
        code: "LOCAL_SCAN_RECEIPT_WRITE_FAILED",
        message: `Unable to persist idempotency receipt for '${operationId}': ${String(error)}`,
      };
    }
  }

  private async readIgnoredLocalScanFingerprints(): Promise<Set<string>> {
    const workspace = await this.desktopWorkspaceStore.readReadonly().catch(() => undefined);
    const fingerprints = new Set<string>();
    for (const [key, entry] of Object.entries(workspace?.ignoredLocalScanOccurrences ?? {})) {
      fingerprints.add(entry.fingerprint || key);
    }
    return fingerprints;
  }

  private async verifyOccurrenceMatchesDisk(
    occurrence: LocalScanOccurrence,
    expectedContentHash: string,
  ): Promise<boolean> {
    if (occurrence.contentHash !== expectedContentHash) {
      return false;
    }
    const ownership = await this.resolveLocalImportTargetOwnership(occurrence.entryPath);
    if (!ownership) {
      return false;
    }
    const stats = await fs.lstat(occurrence.entryPath).catch(() => undefined);
    if (!stats) {
      return false;
    }
    if (occurrence.entryKind === "symlink") {
      if (!stats.isSymbolicLink()) return false;
      const linkText = await fs.readlink(occurrence.entryPath).catch(() => undefined);
      if (linkText !== occurrence.linkText) return false;
      const resolved = await fs.realpath(occurrence.entryPath).catch(() => undefined);
      if (!resolved || !(await pathExists(path.join(resolved, "SKILL.md")))) return false;
      const currentHash = await hashDirectory(resolved, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
      return currentHash === expectedContentHash;
    }
    if (!stats.isDirectory() || stats.isSymbolicLink()) return false;
    if (!(await pathExists(path.join(occurrence.entryPath, "SKILL.md")))) return false;
    const currentHash = await hashDirectory(occurrence.entryPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
    return currentHash === expectedContentHash;
  }

  private findResidualOccurrenceIds(
    groups: LocalScanGroup[],
    requestedOccurrenceIds: ReadonlySet<string>,
  ): string[] {
    const residual: string[] = [];
    for (const group of groups) {
      for (const skill of group.skills) {
        for (const variant of skill.variants) {
          for (const occ of variant.occurrences ?? []) {
            if (requestedOccurrenceIds.has(occ.occurrenceId)) {
              residual.push(occ.occurrenceId);
            }
          }
        }
      }
    }
    return residual;
  }

  private aggregateSecuritySummaries(
    summaries: SecurityScanSummary[],
  ): SecurityScanSummary | undefined {
    if (summaries.length === 0) return undefined;
    let status: SecurityScanSummary["status"] = "clean";
    let coverage: SecurityScanSummary["coverage"] = "complete";
    let warningCount = 0;
    let noteCount = 0;
    const findings: NonNullable<SecurityScanSummary["findings"]> = [];
    for (const summary of summaries) {
      warningCount += summary.warningCount;
      noteCount += summary.noteCount;
      if (summary.coverage === "partial") coverage = "partial";
      if (summary.status === "failed") {
        status = "failed";
      } else if (summary.status === "warnings" && status !== "failed") {
        status = "warnings";
      } else if (summary.status === "partial" && status === "clean") {
        status = "partial";
      }
      if (summary.findings) {
        findings.push(...summary.findings);
      }
    }
    if (warningCount > 0 && status === "clean") {
      status = "warnings";
    }
    const rootContentHash = crypto
      .createHash("sha256")
      .update(summaries.map((s) => s.rootContentHash).sort().join("\n"), "utf8")
      .digest("hex");
    return {
      status,
      coverage,
      warningCount,
      noteCount,
      rootContentHash,
      scannerRevision: summaries[0]!.scannerRevision,
      ...(findings.length > 0 ? { findings } : {}),
    };
  }

  private computeLocalScanSecurityDigest(
    entries: Array<{ key: string; summary: SecurityScanSummary }>,
  ): string | undefined {
    const requiringReview = entries
      .filter(({ summary }) =>
        summary.status === "warnings"
        || summary.status === "partial"
        || summary.warningCount > 0
        || summary.coverage === "partial",
      )
      .sort((left, right) =>
        Buffer.compare(Buffer.from(left.key, "utf8"), Buffer.from(right.key, "utf8")),
      );
    if (requiringReview.length === 0) return undefined;
    const hash = crypto.createHash("sha256");
    for (const { key, summary } of requiringReview) {
      hash.update(`${key}\0${summary.status}\0${summary.coverage}\0${summary.warningCount}\0${summary.noteCount}\0${summary.rootContentHash}\n`);
    }
    return `sec:${hash.digest("hex").slice(0, 24)}`;
  }

  private async absorbLocalScanSkillImpl(
    input: AbsorbLocalScanInput,
  ): Promise<Result<AbsorbLocalScanResult>> {
    if (input.skills.length === 0) {
      return fail({ code: "ABSORB_SKILLS_REQUIRED", message: "At least one local skill must be provided to absorb." });
    }

    const state = await this.stateStore.readState();
    const targetIds = uniqueNonEmptyStrings(input.targetIds);
    if (input.mode !== "cleanup-only") {
      const missingTargets = input.skills.some(
        (skill) => uniqueNonEmptyStrings(skill.targetIds ?? targetIds).length === 0,
      );
      if (missingTargets) {
        return fail({
          code: "DEPLOY_TARGETS_REQUIRED",
          message: `At least one deployment target is required for ${input.mode}.`,
        });
      }
    }
    const availableTargets = new Set(await this.getAvailableTargets());
    const unavailableTargets = targetIds.filter((target) => !availableTargets.has(target));
    if (unavailableTargets.length > 0) {
      return fail({ code: "TARGET_NOT_AVAILABLE", message: `Target(s) unavailable: ${unavailableTargets.join(", ")}.` });
    }

    const overrides = input.strategyByTarget ?? {};
    const mergedTargets = getMergedTargetDefinitions(
      state.preferences.customTargets,
      state.preferences.agentDisplayOrder,
      state.preferences.targetStrategyOverrides,
    );
    for (const [target, strategy] of Object.entries(overrides)) {
      const definition = mergedTargets.find((item) => item.id === target);
      if (!definition) {
        return fail({ code: "TARGET_NOT_FOUND", message: `Unknown target '${target}'.` });
      }
      if (!definition.isStrategyMutable && strategy !== definition.strategy) {
        return fail({
          code: "TARGET_STRATEGY_LOCKED",
          message: `${target} requires ${definition.strategy}. ${definition.copyWhy ?? "Strategy cannot be changed."}`,
        });
      }
    }

    // Re-verify every candidate's contentHash on disk before mutating anything.
    const verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }> = [];
    for (const item of input.skills) {
      const resolvedPath = await fs.realpath(item.skillPath).catch(() => path.resolve(item.skillPath));
      if (!(await pathExists(path.join(resolvedPath, "SKILL.md")))) {
        return fail({
          code: "CANDIDATE_STALE",
          message: `The external Skill at '${item.skillPath}' is no longer available. Scan again and retry.`,
        });
      }
      const currentHash = await hashDirectory(resolvedPath, { symlinkPolicy: "preserve-safe" });
      if (currentHash !== item.expectedContentHash) {
        return fail({
          code: "CANDIDATE_STALE",
          message: "The external Skill changed before migration. Scan again and retry.",
        });
      }
      if (input.mode !== "cleanup-only") {
        try {
          const report = await this.securityScanner.scanSkillDirectory(resolvedPath);
          const summary = this.securityScanner.summary(report);
          if (summary.status === "failed") {
            return fail({
              code: "SECURITY_SCAN_FAILED",
              message: `Security scan failed for '${item.displayName ?? path.basename(resolvedPath)}'.`,
            });
          }
          if (summary.status === "warnings" || summary.status === "partial" || summary.warningCount > 0 || summary.coverage === "partial") {
            return fail({
              code: "SECURITY_REVIEW_REQUIRED",
              message: `Security warnings require review via resolve-local-scan-group for '${item.displayName ?? path.basename(resolvedPath)}'.`,
            });
          }
        } catch (error) {
          return fail({
            code: "SECURITY_SCAN_FAILED",
            message: `Security scan failed for '${item.displayName ?? path.basename(resolvedPath)}': ${String(error)}`,
          });
        }
      }
      verifiedSkills.push({ ...item, resolvedPath });
    }

    if (input.mode === "cleanup-only") {
      if (!input.targetSourceId) {
        return fail({
          code: "ABSORB_TARGET_SOURCE_REQUIRED",
          message: "An installed targetSourceId is required for cleanup-only absorb.",
        });
      }
      return this.cleanupOverlapExternalCopies(
        input.targetSourceId,
        verifiedSkills,
      );
    }

    if (input.mode === "link-to-installed") {
      if (!input.targetSourceId) {
        return fail({
          code: "ABSORB_TARGET_SOURCE_REQUIRED",
          message: "An installed targetSourceId is required for link-to-installed absorb.",
        });
      }
      return this.absorbIntoInstalledSource(
        input.targetSourceId,
        verifiedSkills,
        targetIds,
        overrides,
      );
    }

    if (input.mode === "individual-sources-with-tag") {
      const autoTag = input.autoTag?.trim() || undefined;
      const absorbedSources: AbsorbLocalScanResult["absorbedSources"] = [];
      const warnings: Warning[] = [];
      for (const skill of verifiedSkills) {
        const skillTargets = uniqueNonEmptyStrings(skill.targetIds ?? targetIds);
        const result = await this.absorbIntoManagedSource(
          [skill],
          skillTargets,
          overrides,
          skill.displayName ?? path.basename(skill.resolvedPath),
        );
        if (!result.ok) {
          return fail(result.errors, [...warnings, ...result.warnings]);
        }
        warnings.push(...result.warnings);
        absorbedSources.push(...result.data);
      }

      const uniqueSourceIds = uniqueNonEmptyStrings(absorbedSources.map((item) => item.sourceId));
      if (uniqueSourceIds.length > 0 && autoTag) {
        await this.desktopWorkspaceStore.update((current) => {
          const tagsByGroupKey = { ...current.groupTags.tagsByGroupKey };
          for (const sourceId of uniqueSourceIds) {
            const key = `source:${sourceId}`;
            const existing = tagsByGroupKey[key] ?? [];
            const existingIds = new Set(existing.map((tag) => tag.tagId ?? tag.title));
            if (!existingIds.has(autoTag)) {
              tagsByGroupKey[key] = [
                ...existing,
                { title: autoTag, accentRawValue: "accent" },
              ];
            }
          }
          return {
            ...current,
            groupTags: { ...current.groupTags, tagsByGroupKey },
          };
        });
      }

      return ok({
        mode: input.mode,
        absorbedSources,
        ...(autoTag ? { autoTag } : {}),
      }, warnings);
    }

    const managed = await this.absorbIntoManagedSource(
      verifiedSkills,
      targetIds,
      overrides,
      input.displayName,
    );
    if (!managed.ok) {
      return fail(managed.errors, managed.warnings);
    }
    return ok({
      mode: input.mode,
      absorbedSources: managed.data,
    }, managed.warnings);
  }

  private async absorbIntoInstalledSource(
    targetSourceId: string,
    verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }>,
    targetIds: DeploymentTargetId[],
    strategyOverrides: Partial<Record<DeploymentTargetId, "symlink" | "copy">>,
    options?: { transactionTag?: string; explicitRemovalMode?: boolean },
  ): Promise<Result<AbsorbLocalScanResult>> {
    const state = await this.stateStore.readState();
    const existingSource = state.manifest.sources.find((candidate) => candidate.id === targetSourceId);
    const existingLock = state.lockFile.sources[targetSourceId];
    if (!existingSource || !existingLock) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Installed skills group '${targetSourceId}' was not found.`,
      });
    }
    if (existingSource.ownership === "external" || existingLock.ownership === "external") {
      return fail({
        code: "SOURCE_EXTERNAL",
        message: `Cannot link into externally managed source '${targetSourceId}'.`,
      });
    }

    let sourceLeafs = state.lockFile.leafInventory.filter(
      (leaf) => leaf.sourceId === targetSourceId && leaf.valid,
    );
    let refreshedSourceLeafs: LeafRecord[] | undefined;
    const findMatchingLeaf = (
      leafs: LeafRecord[],
      skill: AbsorbLocalScanSkillItem & { resolvedPath: string },
    ): LeafRecord | undefined => {
      if (skill.matchedLeafId) {
        const direct = leafs.find((leaf) => leaf.id === skill.matchedLeafId);
        if (direct) return direct;
      }
      const exactLeaf = leafs.find((leaf) => leaf.contentHash === skill.expectedContentHash);
      if (exactLeaf) return exactLeaf;
      const nameKey = (skill.displayName ?? path.basename(skill.resolvedPath)).trim().toLowerCase();
      return leafs.find((leaf) =>
        leaf.linkName.trim().toLowerCase() === nameKey
        || (leaf.name ?? "").trim().toLowerCase() === nameKey
        || leaf.title.trim().toLowerCase() === nameKey,
      );
    };

    const matchedLeafBySkill = new Map<string, LeafRecord>();
    let widenedRequestedPath = false;
    for (const skill of verifiedSkills) {
      let nameLeaf = findMatchingLeaf(sourceLeafs, skill);
      if (!nameLeaf && !refreshedSourceLeafs && existingLock.localPath && (await pathExists(existingLock.localPath))) {
        const rescanned = await this.inventoryService.scanSource(
          targetSourceId,
          existingLock.localPath,
          existingSource.displayName || targetSourceId,
          existingSource.requestedPath ? { requestedPath: existingSource.requestedPath } : {},
        );
        refreshedSourceLeafs = rescanned.leafs;
        sourceLeafs = rescanned.leafs.filter((leaf) => leaf.valid);
        nameLeaf = findMatchingLeaf(sourceLeafs, skill);
        // If an installed source had a narrow requestedPath (e.g. single subdir) and the absorbed
        // skill lives elsewhere in the same repo checkout, widen to the full repository.
        if (!nameLeaf && existingSource.requestedPath) {
          const fullRescanned = await this.inventoryService.scanSource(
            targetSourceId,
            existingLock.localPath,
            existingSource.displayName || targetSourceId,
            {},
          );
          const fullValid = fullRescanned.leafs.filter((leaf) => leaf.valid);
          const fullMatch = findMatchingLeaf(fullValid, skill);
          if (fullMatch) {
            refreshedSourceLeafs = fullRescanned.leafs;
            sourceLeafs = fullValid;
            nameLeaf = fullMatch;
            widenedRequestedPath = true;
          }
        }
      }
      if (!nameLeaf) {
        return fail({
          code: "ABSORB_LEAF_NOT_FOUND",
          message: `No matching skill leaf was found in installed source '${targetSourceId}' for '${skill.displayName ?? path.basename(skill.resolvedPath)}'.`,
        });
      }
      if (existingSource.requestedPath) {
        const normalizedPrefix = existingSource.requestedPath.replace(/^\.\/+/, "").replace(/\/+$/, "").toLowerCase();
        const leafRel = (nameLeaf.relativePath ?? "").replace(/^\.\/+/, "").toLowerCase();
        if (normalizedPrefix && leafRel !== normalizedPrefix && !leafRel.startsWith(`${normalizedPrefix}/`)) {
          widenedRequestedPath = true;
        }
      }
      matchedLeafBySkill.set(skill.resolvedPath, nameLeaf);
    }

    const transactionTag = options?.transactionTag ?? `absorb-${process.pid}-${crypto.randomUUID()}`;
    const explicitRemovalMode = options?.explicitRemovalMode === true;
    const backupInfo = await this.backupUnmanagedTargetDirectories(
      targetSourceId,
      verifiedSkills,
      matchedLeafBySkill,
      targetIds,
      transactionTag,
      explicitRemovalMode,
    );
    const isLiveLocal = existingSource.localMode === "live" || existingLock.localMode === "live";

    const protectedResult = await this.protectedGroupOperationService.execute<AbsorbLocalScanResult, void>(
      {
        kind: "update",
        sourceId: targetSourceId,
        sourceKind: existingSource.kind,
        ...(isLiveLocal ? { checkoutOwnership: "live-readonly" as const } : {}),
      },
      {
        promote: async () => ok(undefined),
        apply: async (_promoted, transaction) => {
          const freshState = await this.stateStore.readState();
          const nextManifest = this.cloneAuthorityManifest(freshState.manifest);
          const nextLockFile = this.cloneLockFile(freshState.lockFile);
          if (refreshedSourceLeafs) {
            nextLockFile.leafInventory = [
              ...nextLockFile.leafInventory.filter((leaf) => leaf.sourceId !== targetSourceId),
              ...refreshedSourceLeafs,
            ];
            if (nextLockFile.sources[targetSourceId]) {
              nextLockFile.sources[targetSourceId] = {
                ...nextLockFile.sources[targetSourceId]!,
                leafIds: refreshedSourceLeafs.filter((leaf) => leaf.valid).map((leaf) => leaf.id),
              };
            }
          }
          const nextPreferences = this.applyStrategyOverridesToPreferences(
            freshState.preferences,
            strategyOverrides,
          );
          const installed = nextManifest.sources.find(source => source.id === targetSourceId)!;
          installed.enabled = true;
          if (widenedRequestedPath && installed.requestedPath) {
            delete installed.requestedPath;
          }
          const currentBinding = nextManifest.bindings[targetSourceId] ?? {
            sourceId: targetSourceId,
            selectionMode: "selected" as const,
            selectedLeafIds: [],
            enabledTargets: [],
          };
          const liveLeafByLowerId = new Map<string, string>(
            nextLockFile.leafInventory
              .filter((leaf) => leaf.sourceId === targetSourceId && leaf.valid)
              .map((leaf) => [leaf.id.toLowerCase(), leaf.id]),
          );
          const canonicalExistingSelected = currentBinding.selectedLeafIds.map(
            (id) => liveLeafByLowerId.get(id.toLowerCase()) ?? id,
          );
          const matchedLeafIds = [...new Set([...matchedLeafBySkill.values()].map((leaf) => leaf.id))];
          const matchedLeafIdSet = new Set(matchedLeafIds);
          const allActiveLeafIdsForSource = currentBinding.selectionMode === "all"
            ? nextLockFile.leafInventory
                .filter((leaf) => leaf.sourceId === targetSourceId && leaf.valid)
                .map((leaf) => leaf.id)
            : uniqueNonEmptyStrings([...canonicalExistingSelected, ...matchedLeafIds]);
          const addsNewGroupTarget = targetIds.some((t) => !currentBinding.enabledTargets.includes(t));
          const isPartialLeafSubset = allActiveLeafIdsForSource.some((id) => !matchedLeafIdSet.has(id));
          const hasPerSkillTargetVariation = verifiedSkills.some((skill) => {
            if (!skill.targetIds || skill.targetIds.length === 0) return false;
            const skillSet = uniqueNonEmptyStrings(skill.targetIds);
            return skillSet.length !== targetIds.length || skillSet.some((t) => !targetIds.includes(t));
          });

          const nextEnabledTargets = uniqueNonEmptyStrings([
            ...currentBinding.enabledTargets,
            ...targetIds,
          ]);
          const nextSelectedLeafIds = currentBinding.selectionMode === "all"
            ? []
            : uniqueNonEmptyStrings([...canonicalExistingSelected, ...matchedLeafIds]);
          let nextEnabledTargetsByLeafId = currentBinding.enabledTargetsByLeafId
            ? { ...currentBinding.enabledTargetsByLeafId }
            : undefined;
          // Preserve existing destinations for unselected sibling leaves so partial takeover never deploys unrelated skills.
          if (addsNewGroupTarget && isPartialLeafSubset) {
            nextEnabledTargetsByLeafId = { ...(nextEnabledTargetsByLeafId ?? {}) };
            for (const leafId of allActiveLeafIdsForSource) {
              if (matchedLeafIdSet.has(leafId)) continue;
              if (!nextEnabledTargetsByLeafId[leafId]) {
                nextEnabledTargetsByLeafId[leafId] = [...currentBinding.enabledTargets];
              }
            }
          }
          if (nextEnabledTargetsByLeafId || hasPerSkillTargetVariation) {
            nextEnabledTargetsByLeafId = { ...(nextEnabledTargetsByLeafId ?? {}) };
            for (const skill of verifiedSkills) {
              const leaf = matchedLeafBySkill.get(skill.resolvedPath);
              if (!leaf) continue;
              const baseTargets = nextEnabledTargetsByLeafId[leaf.id] ?? currentBinding.enabledTargets;
              const skillTargets = skill.targetIds && skill.targetIds.length > 0 ? skill.targetIds : targetIds;
              nextEnabledTargetsByLeafId[leaf.id] = uniqueNonEmptyStrings([
                ...baseTargets,
                ...skillTargets,
              ]);
            }
          }
          nextManifest.bindings[targetSourceId] = {
            ...currentBinding,
            enabledTargets: nextEnabledTargets,
            selectedLeafIds: nextSelectedLeafIds,
            ...(nextEnabledTargetsByLeafId ? { enabledTargetsByLeafId: nextEnabledTargetsByLeafId } : {}),
          };

          const absorbLeafByPhysicalPath = new Map<string, string>();
          for (const skill of verifiedSkills) {
            const leaf = matchedLeafBySkill.get(skill.resolvedPath)!;
            for (const observed of skill.observedTargetPaths ?? []) {
              if (!explicitRemovalMode && !targetIds.includes(observed.target)) continue;
              const key = await this.physicalEntryKey(observed.targetPath);
              const lstat = await fs.lstat(observed.targetPath).catch(() => undefined);
              if (backupInfo.backedUpPhysicalPaths.has(key) || lstat?.isSymbolicLink()) {
                absorbLeafByPhysicalPath.set(key, leaf.id);
              }
            }
          }
          const adapters = this.createAdaptersForPreferences(nextPreferences);
          const planned = await this.deploymentReconciler.plan({
            manifest: nextManifest,
            lockFile: nextLockFile,
            absorbLeafByPhysicalPath,
            sourceIds: [targetSourceId],
            adapters,
            preferences: nextPreferences,
          });
          if (!planned.ok) {
            return fail(planned.errors, planned.warnings);
          }

          const preparedAbsorb = await this.prepareAbsorbActions(
            planned.data.actions,
            verifiedSkills,
            backupInfo.backedUpPhysicalPaths,
            {
              lockFile: nextLockFile,
              enabledTargets: nextEnabledTargets,
              explicitRemovalMode,
              transactionTag,
            },
          );
          if (!preparedAbsorb.ok) {
            return fail(preparedAbsorb.errors, planned.warnings);
          }
          const { cleanActions, replaceablePaths } = preparedAbsorb.data;
          const blockedRequired = cleanActions.filter(
            (action) =>
              action.kind === "blocked"
              && matchedLeafIds.includes(action.leafId)
              && targetIds.includes(action.target),
          );
          if (blockedRequired.length > 0) {
            return fail({
              code: "ABSORB_DEPLOYMENT_BLOCKED",
              message: `Deployment to ${blockedRequired.map((a) => `${a.target}:${a.targetPath}`).join(", ")} is blocked. External copies were kept intact.`,
            }, planned.warnings);
          }

          await transaction.prepareTargetMutations(
            this.deduplicateActionsForRecovery(cleanActions, replaceablePaths),
          );
          await transaction.preparePathRemovalMutations(
            [...replaceablePaths.values()].map((entry) => ({
              path: entry.targetPath,
              sourceId: targetSourceId,
              target: entry.target,
              rootKind: entry.rootKind,
            })),
          );
          const clearResult = await this.clearReplaceableUnmanagedTargets(replaceablePaths);
          if (!clearResult.ok) {
            return fail(clearResult.errors, planned.warnings);
          }

          const applied = await this.deploymentReconciler.apply({
            lockFile: nextLockFile,
            actions: cleanActions,
            adapters,
            ...(planned.data.routerPlan ? { routerPlan: planned.data.routerPlan as never } : {}),
          });
          if (!applied.ok) {
            return fail(applied.errors, [...planned.warnings, ...applied.warnings]);
          }

          const activeProjections = nextLockFile.projections.filter(
            (projection) => projection.sourceId === targetSourceId && projection.status === "active",
          );
          for (const skill of verifiedSkills) {
            const leaf = matchedLeafBySkill.get(skill.resolvedPath)!;
            const requiredTargets = skill.targetIds && skill.targetIds.length > 0 ? skill.targetIds : targetIds;
            for (const requiredTarget of requiredTargets) {
              const hasActive = activeProjections.some(
                (projection) => projection.leafId === leaf.id && projection.target === requiredTarget,
              );
              if (!hasActive) {
                return fail({
                  code: "ABSORB_DEPLOYMENT_INCOMPLETE",
                  message: `Required deployment for '${leaf.linkName}' on '${requiredTarget}' did not become active.`,
                }, [...planned.warnings, ...applied.warnings]);
              }
            }
          }

          await this.stateStore.writeState({
            ...freshState,
            manifest: nextManifest,
            lockFile: nextLockFile,
            preferences: nextPreferences,
          });

          return ok({
            mode: "link-to-installed",
            absorbedSources: verifiedSkills.map((skill) => {
              const leaf = matchedLeafBySkill.get(skill.resolvedPath)!;
              return {
                sourceId: targetSourceId,
                sourcePath: nextLockFile.sources[targetSourceId]?.localPath ?? existingLock.localPath,
                leafId: leaf.id,
                leafPath: leaf.absolutePath,
                backupIds: backupInfo.backupIdsBySkillPath.get(skill.resolvedPath) ?? [],
                targetPaths: activeProjections
                  .filter((projection) => projection.leafId === leaf.id && targetIds.includes(projection.target))
                  .map((projection) => ({
                    target: projection.target,
                    path: projection.targetPath,
                    strategy: projection.strategy,
                  })),
              };
            }),
          }, [...planned.warnings, ...applied.warnings]);
        },
      },
    );

    return protectedResult;
  }

  private async cleanupOverlapExternalCopies(
    targetSourceId: string,
    verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }>,
    options?: { transactionTag?: string; explicitRemovalMode?: boolean },
  ): Promise<Result<AbsorbLocalScanResult>> {
    const state = await this.stateStore.readState();
    const existingSource = state.manifest.sources.find((candidate) => candidate.id === targetSourceId);
    const existingLock = state.lockFile.sources[targetSourceId];
    if (!existingSource || !existingLock) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Installed skills group '${targetSourceId}' was not found.`,
      });
    }
    if (existingSource.ownership === "external" || existingLock.ownership === "external") {
      return fail({
        code: "SOURCE_EXTERNAL",
        message: `Cannot clean up overlaps for externally managed source '${targetSourceId}'.`,
      });
    }

    const transactionTag = options?.transactionTag ?? `cleanup-overlap-${process.pid}-${crypto.randomUUID()}`;
    const explicitRemovalMode = options?.explicitRemovalMode === true;
    const isLiveLocal = existingSource.localMode === "live" || existingLock.localMode === "live";

    return this.protectedGroupOperationService.execute<AbsorbLocalScanResult, void>(
      {
        kind: "update",
        sourceId: targetSourceId,
        sourceKind: existingSource.kind,
        ...(isLiveLocal ? { checkoutOwnership: "live-readonly" as const } : {}),
      },
      {
        promote: async () => ok(undefined),
        apply: async (_promoted, transaction) => {
          const freshState = await this.stateStore.readState();
          const managedPhysicalKeys = new Set<string>();
          for (const projection of freshState.lockFile.projections) {
            if (projection.status === "active") {
              managedPhysicalKeys.add(await this.physicalEntryKey(projection.targetPath));
            }
          }
          for (const projection of freshState.lockFile.routerProjections ?? []) {
            if (projection.status === "active") {
              managedPhysicalKeys.add(await this.physicalEntryKey(projection.routerPath));
              for (const stubPath of projection.stubPaths) {
                managedPhysicalKeys.add(await this.physicalEntryKey(stubPath));
              }
            }
          }
          for (const lockedSource of Object.values(freshState.lockFile.sources)) {
            if (lockedSource.localPath) {
              managedPhysicalKeys.add(await this.physicalEntryKey(lockedSource.localPath));
            }
          }

          type PlannedCleanupRemoval = {
            targetPath: string;
            physicalKey: string;
            isSymlink: boolean;
            expectedLinkText?: string;
            expectedContentHash: string;
            target: DeploymentTargetId;
            rootKind: "primary" | "compatibility" | "shared";
            skillResolvedPath: string;
          };
          const plannedRemovals: PlannedCleanupRemoval[] = [];
          const seenKeys = new Set<string>();

          for (const skill of verifiedSkills) {
            const candidatePaths: Array<{
              targetPath: string;
              expectedEntryKind?: "directory" | "symlink";
              expectedLinkText?: string;
              preferredTarget?: DeploymentTargetId;
              preferredRootKind?: "primary" | "compatibility" | "shared";
            }> = [];
            if (explicitRemovalMode && skill.explicitRemovalOccurrences && skill.explicitRemovalOccurrences.length > 0) {
              for (const occ of skill.explicitRemovalOccurrences) {
                candidatePaths.push({
                  targetPath: path.resolve(occ.entryPath),
                  expectedEntryKind: occ.entryKind,
                  ...(occ.linkText !== undefined ? { expectedLinkText: occ.linkText } : {}),
                  ...(occ.readerTargetIds[0] ? { preferredTarget: occ.readerTargetIds[0] } : {}),
                  preferredRootKind: occ.rootKind,
                });
              }
            } else {
              for (const observed of skill.observedTargetPaths ?? []) {
                candidatePaths.push({
                  targetPath: path.resolve(observed.targetPath),
                  preferredTarget: observed.target,
                });
              }
              candidatePaths.push({ targetPath: path.resolve(skill.skillPath) });
            }

            for (const candidate of candidatePaths) {
              const ownership = await this.resolveLocalImportTargetOwnership(candidate.targetPath);
              if (!ownership) continue;
              const physicalKey = await this.physicalEntryKey(candidate.targetPath);
              if (managedPhysicalKeys.has(physicalKey) || seenKeys.has(physicalKey)) {
                continue;
              }
              const stats = await fs.lstat(candidate.targetPath).catch(() => undefined);
              if (!stats) continue;
              if (candidate.expectedEntryKind === "symlink" && !stats.isSymbolicLink()) {
                return fail({
                  code: "CANDIDATE_STALE",
                  message: `Expected symlink at '${candidate.targetPath}' was replaced by a non-symlink before cleanup.`,
                });
              }
              if (candidate.expectedEntryKind === "directory" && (!stats.isDirectory() || stats.isSymbolicLink())) {
                return fail({
                  code: "CANDIDATE_STALE",
                  message: `Expected directory at '${candidate.targetPath}' was replaced before cleanup.`,
                });
              }
              if (stats.isSymbolicLink()) {
                const actualLinkText = await fs.readlink(candidate.targetPath).catch(() => undefined);
                if (candidate.expectedLinkText !== undefined && actualLinkText !== candidate.expectedLinkText) {
                  return fail({
                    code: "CANDIDATE_STALE",
                    message: `External symlink '${candidate.targetPath}' changed before cleanup.`,
                  });
                }
                const resolved = await fs.realpath(candidate.targetPath).catch(() => undefined);
                const actualHash = resolved
                  ? await hashDirectory(resolved, { symlinkPolicy: "preserve-safe" }).catch(() => undefined)
                  : undefined;
                if (actualHash !== skill.expectedContentHash) {
                  return fail({
                    code: "CANDIDATE_STALE",
                    message: `External symlink '${candidate.targetPath}' content changed before cleanup.`,
                  });
                }
                seenKeys.add(physicalKey);
                plannedRemovals.push({
                  targetPath: candidate.targetPath,
                  physicalKey,
                  isSymlink: true,
                  ...(actualLinkText !== undefined ? { expectedLinkText: actualLinkText } : {}),
                  expectedContentHash: skill.expectedContentHash,
                  target: candidate.preferredTarget ?? ownership.target,
                  rootKind: candidate.preferredRootKind ?? ownership.rootKind,
                  skillResolvedPath: skill.resolvedPath,
                });
              } else if (stats.isDirectory()) {
                const currentHash = await hashDirectory(candidate.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
                if (currentHash !== skill.expectedContentHash) {
                  return fail({
                    code: "CANDIDATE_STALE",
                    message: `External directory '${candidate.targetPath}' changed before cleanup.`,
                  });
                }
                seenKeys.add(physicalKey);
                plannedRemovals.push({
                  targetPath: candidate.targetPath,
                  physicalKey,
                  isSymlink: false,
                  expectedContentHash: skill.expectedContentHash,
                  target: candidate.preferredTarget ?? ownership.target,
                  rootKind: candidate.preferredRootKind ?? ownership.rootKind,
                  skillResolvedPath: skill.resolvedPath,
                });
              }
            }
          }

          await transaction.preparePathRemovalMutations(
            plannedRemovals.map((entry) => ({
              path: entry.targetPath,
              sourceId: targetSourceId,
              target: entry.target,
              rootKind: entry.rootKind,
            })),
          );

          const backupIdsBySkillPath = new Map<string, string[]>();
          for (const entry of plannedRemovals) {
            if (entry.isSymlink) {
              const linkNow = await fs.readlink(entry.targetPath).catch(() => undefined);
              if (entry.expectedLinkText !== undefined && linkNow !== entry.expectedLinkText) {
                return fail({
                  code: "CANDIDATE_STALE",
                  message: `External symlink '${entry.targetPath}' changed before unlink.`,
                });
              }
              await fs.unlink(entry.targetPath);
            } else {
              const hashNow = await hashDirectory(entry.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
              if (hashNow !== entry.expectedContentHash) {
                return fail({
                  code: "CANDIDATE_STALE",
                  message: `External directory '${entry.targetPath}' changed before archival.`,
                });
              }
              const manifest = await this.backupStore.archive({
                sourceId: targetSourceId,
                scope: "global-target",
                originalPath: entry.targetPath,
                reason: "pre-update",
                transactionId: transactionTag,
                originalContentHash: entry.expectedContentHash,
              });
              const hashAfterArchive = await hashDirectory(entry.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
              if (hashAfterArchive !== entry.expectedContentHash) {
                return fail({
                  code: "CANDIDATE_STALE",
                  message: `External directory '${entry.targetPath}' changed between archival and removal.`,
                });
              }
              const list = backupIdsBySkillPath.get(entry.skillResolvedPath) ?? [];
              list.push(manifest.backupId);
              backupIdsBySkillPath.set(entry.skillResolvedPath, list);
              await removePath(entry.targetPath);
            }
          }

          return ok({
            mode: "cleanup-only",
            absorbedSources: verifiedSkills.map((skill) => ({
              sourceId: targetSourceId,
              sourcePath: existingLock.localPath,
              leafId: "",
              leafPath: existingLock.localPath,
              backupIds: backupIdsBySkillPath.get(skill.resolvedPath) ?? [],
              targetPaths: [],
            })),
          });
        },
      },
    );
  }

  private async absorbIntoManagedSource(
    verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }>,
    targetIds: DeploymentTargetId[],
    strategyOverrides: Partial<Record<DeploymentTargetId, "symlink" | "copy">>,
    displayNameOverride?: string,
    options?: { transactionTag?: string; explicitRemovalMode?: boolean },
  ): Promise<Result<AbsorbLocalScanResult["absorbedSources"]>> {
    let stagingDir: string | undefined;
    let sourceLocator = verifiedSkills[0]!.resolvedPath;
    if (verifiedSkills.length > 1) {
      stagingDir = path.join(
        this.stateStore.rootPath,
        "catalog",
        `.absorb-stage-${process.pid}-${crypto.randomUUID()}`,
      );
      await ensureDir(stagingDir);
      const usedNames = new Set<string>();
      for (const skill of verifiedSkills) {
        let folderName = path.basename(skill.resolvedPath);
        if (usedNames.has(folderName)) {
          let suffix = 2;
          while (usedNames.has(`${folderName}-${suffix}`)) suffix += 1;
          folderName = `${folderName}-${suffix}`;
        }
        usedNames.add(folderName);
        await copyDirectory(skill.resolvedPath, path.join(stagingDir, folderName), {
          filterIgnored: true,
        });
      }
      sourceLocator = stagingDir;
    }

    const effectiveDisplayName = displayNameOverride?.trim()
      || (verifiedSkills.length === 1
        ? verifiedSkills[0]!.displayName ?? path.basename(verifiedSkills[0]!.resolvedPath)
        : "absorbed-skills");

    let preparationId: string | undefined;
    try {
      const prepared = await this.importPreparationService.prepareImportSource(sourceLocator, {
        project: false,
        displayNameOverride: effectiveDisplayName,
      }, { allowInternalSourcePath: true });
      if (!prepared.ok) {
        return fail(prepared.errors, prepared.warnings);
      }
      if (prepared.data.status !== "ready") {
        return fail({
          code: prepared.data.status === "failed" ? prepared.data.reasonCode : "IMPORT_PREPARE_FAILED",
          message: "Unable to prepare local skill for managed absorb.",
        }, prepared.warnings);
      }
      preparationId = prepared.data.preparationId;

      const preparation = (await this.importPreparationCacheStore.readImportPreparationCache())
        .records[preparationId];
      if (!preparation) {
        return fail({ code: "IMPORT_PREPARATION_MISSING", message: "Prepared absorb record was not found." }, prepared.warnings);
      }

      // Verify prepared checkout matches expected hashes before mutating authority or targets.
      if (verifiedSkills.length === 1) {
        const preparedHash = await hashDirectory(preparation.checkoutPath, { symlinkPolicy: "preserve-safe" });
        if (preparedHash !== verifiedSkills[0]!.expectedContentHash) {
          await this.importPreparationCacheStore.deleteImportPreparationRecord(preparationId);
          await removePath(preparation.checkoutPath).catch(() => {});
          return fail({
            code: "MIGRATION_HASH_MISMATCH",
            message: "Managed source hash does not match the scanned external Skill.",
          }, prepared.warnings);
        }
      }

      const canonicalCheckoutPath = path.join(
        this.stateStore.rootPath,
        "source",
        preparation.sourceKind,
        preparation.sourceId,
      );
      const transactionTag = options?.transactionTag ?? `absorb-${process.pid}-${crypto.randomUUID()}`;
      const explicitRemovalMode = options?.explicitRemovalMode === true;
      const backupInfo = await this.backupUnmanagedTargetDirectories(
        preparation.sourceId,
        verifiedSkills,
        undefined,
        targetIds,
        transactionTag,
        explicitRemovalMode,
      );

      type AbsorbPromotion = {
        sourceId: string;
        warnings: Warning[];
      };

      const protectedResult = await this.protectedGroupOperationService.execute<
        AbsorbLocalScanResult["absorbedSources"],
        AbsorbPromotion
      >(
        {
          kind: "import",
          sourceId: preparation.sourceId,
          sourceKind: preparation.sourceKind,
          checkoutPath: canonicalCheckoutPath,
          preparationId,
        },
        {
          promote: async () => {
            const committed = await this.importPreparationService.commitPreparedImportSource(preparationId!);
            if (!committed.ok) {
              return fail(committed.errors, committed.warnings);
            }
            if (committed.data.status !== "ready") {
              return fail({
                code: committed.data.reasonCode,
                message: `Unable to commit absorbed source: ${committed.data.reasonCode}`,
              }, committed.warnings);
            }
            return ok({
              sourceId: committed.data.sourceId,
              warnings: committed.warnings,
            });
          },
          apply: async (promoted, transaction) => {
            const freshState = await this.stateStore.readState();
            const nextManifest = this.cloneAuthorityManifest(freshState.manifest);
            const nextLockFile = this.cloneLockFile(freshState.lockFile);
            const nextPreferences = this.applyStrategyOverridesToPreferences(
              freshState.preferences,
              strategyOverrides,
            );

            const sourceLeafs = nextLockFile.leafInventory.filter(
              (leaf) => leaf.sourceId === promoted.sourceId && leaf.valid,
            );
            const matchedLeafBySkill = new Map<string, LeafRecord>();
            for (const skill of verifiedSkills) {
              const matched = sourceLeafs.find((leaf) => leaf.contentHash === skill.expectedContentHash)
                ?? (sourceLeafs.length === 1 ? sourceLeafs[0] : undefined);
              if (!matched) {
                return fail({
                  code: "MIGRATION_HASH_MISMATCH",
                  message: "Managed source leaf hash does not match the scanned external Skill.",
                }, promoted.warnings);
              }
              matchedLeafBySkill.set(skill.resolvedPath, matched);
            }

            const selectedLeafIds = uniqueNonEmptyStrings(
              [...matchedLeafBySkill.values()].map((leaf) => leaf.id),
            );
            const hasDistinctPerLeafTargets = verifiedSkills.length > 1
              && verifiedSkills.some((skill) => {
                const skillTargets = uniqueNonEmptyStrings(skill.targetIds ?? targetIds);
                return skillTargets.length !== targetIds.length
                  || skillTargets.some((t) => !targetIds.includes(t));
              });
            const enabledTargetsByLeafId = hasDistinctPerLeafTargets
              ? Object.fromEntries(
                  verifiedSkills.map((skill) => [
                    matchedLeafBySkill.get(skill.resolvedPath)!.id,
                    uniqueNonEmptyStrings(skill.targetIds ?? targetIds),
                  ]),
                )
              : undefined;
            nextManifest.bindings[promoted.sourceId] = {
              sourceId: promoted.sourceId,
              selectionMode: "selected",
              selectedLeafIds,
              enabledTargets: targetIds,
              ...(enabledTargetsByLeafId ? { enabledTargetsByLeafId } : {}),
            };

            const adapters = this.createAdaptersForPreferences(nextPreferences);
            const planned = await this.deploymentReconciler.plan({
              manifest: nextManifest,
              lockFile: nextLockFile,
              sourceIds: [promoted.sourceId],
              adapters,
              preferences: nextPreferences,
            });
            if (!planned.ok) {
              return fail(planned.errors, [...promoted.warnings, ...planned.warnings]);
            }

            const preparedAbsorb = await this.prepareAbsorbActions(
              planned.data.actions,
              verifiedSkills,
              backupInfo.backedUpPhysicalPaths,
              {
                lockFile: nextLockFile,
                enabledTargets: targetIds,
                explicitRemovalMode,
                transactionTag,
              },
            );
            if (!preparedAbsorb.ok) {
              return fail(preparedAbsorb.errors, [...promoted.warnings, ...planned.warnings]);
            }
            const { cleanActions, replaceablePaths } = preparedAbsorb.data;
            const blockedRequired = cleanActions.filter(
              (action) =>
                action.kind === "blocked"
                && selectedLeafIds.includes(action.leafId)
                && targetIds.includes(action.target),
            );
            if (blockedRequired.length > 0) {
              return fail({
                code: "ABSORB_DEPLOYMENT_BLOCKED",
                message: `Deployment to ${blockedRequired.map((a) => `${a.target}:${a.targetPath}`).join(", ")} is blocked. External copies were kept intact.`,
              }, [...promoted.warnings, ...planned.warnings]);
            }

            await transaction.prepareTargetMutations(
              this.deduplicateActionsForRecovery(cleanActions, replaceablePaths),
            );
            await transaction.preparePathRemovalMutations(
              [...replaceablePaths.values()].map((entry) => ({
                path: entry.targetPath,
                sourceId: promoted.sourceId,
                target: entry.target,
                rootKind: entry.rootKind,
              })),
            );
            const clearResult = await this.clearReplaceableUnmanagedTargets(replaceablePaths);
            if (!clearResult.ok) {
              return fail(clearResult.errors, [...promoted.warnings, ...planned.warnings]);
            }

            const applied = await this.deploymentReconciler.apply({
              lockFile: nextLockFile,
              actions: cleanActions,
              adapters,
              ...(planned.data.routerPlan ? { routerPlan: planned.data.routerPlan as never } : {}),
            });
            if (!applied.ok) {
              return fail(applied.errors, [...promoted.warnings, ...planned.warnings, ...applied.warnings]);
            }

            const activeProjections = nextLockFile.projections.filter(
              (projection) => projection.sourceId === promoted.sourceId && projection.status === "active",
            );
            for (const skill of verifiedSkills) {
              const leaf = matchedLeafBySkill.get(skill.resolvedPath)!;
              const requiredTargets = skill.targetIds && skill.targetIds.length > 0 ? skill.targetIds : targetIds;
              for (const requiredTarget of requiredTargets) {
                const hasActive = activeProjections.some(
                  (projection) => projection.leafId === leaf.id && projection.target === requiredTarget,
                );
                if (!hasActive) {
                  return fail({
                    code: "ABSORB_DEPLOYMENT_INCOMPLETE",
                    message: `Required deployment for '${leaf.linkName}' on '${requiredTarget}' did not become active.`,
                  }, [...promoted.warnings, ...planned.warnings, ...applied.warnings]);
                }
              }
            }

            await this.stateStore.writeState({
              ...freshState,
              manifest: nextManifest,
              lockFile: nextLockFile,
              preferences: nextPreferences,
            });

            const sourcePath = nextLockFile.sources[promoted.sourceId]?.localPath ?? canonicalCheckoutPath;
            return ok(
              verifiedSkills.map((skill) => {
                const leaf = matchedLeafBySkill.get(skill.resolvedPath)!;
                return {
                  sourceId: promoted.sourceId,
                  sourcePath,
                  leafId: leaf.id,
                  leafPath: leaf.absolutePath,
                  backupIds: backupInfo.backupIdsBySkillPath.get(skill.resolvedPath) ?? [],
                  targetPaths: activeProjections
                    .filter((projection) => projection.leafId === leaf.id)
                    .map((projection) => ({
                      target: projection.target,
                      path: projection.targetPath,
                      strategy: projection.strategy,
                    })),
                };
              }),
              [...prepared.warnings, ...promoted.warnings, ...planned.warnings, ...applied.warnings],
            );
          },
        },
      );

      return protectedResult;
    } finally {
      if (stagingDir) {
        await removePath(stagingDir).catch(() => {});
      }
    }
  }

  private applyStrategyOverridesToPreferences(
    preferences: PreferencesFile,
    overrides: Partial<Record<DeploymentTargetId, "symlink" | "copy">>,
  ): PreferencesFile {
    if (Object.keys(overrides).length === 0) {
      return preferences;
    }
    const targetStrategyOverrides = { ...(preferences.targetStrategyOverrides ?? {}) };
    const now = new Date().toISOString();
    for (const [target, strategy] of Object.entries(overrides)) {
      if (strategy) {
        targetStrategyOverrides[target] = { strategy, updatedAt: now, reason: "user" };
      }
    }
    return {
      ...preferences,
      targetStrategyOverrides,
    };
  }

  private deduplicateActionsForRecovery(
    actions: DeploymentAction[],
    replaceablePaths: ReadonlyMap<string, { targetPath: string }> = new Map(),
  ): DeploymentAction[] {
    const cleared = new Set([...replaceablePaths.values()].map(entry => path.resolve(entry.targetPath)));
    const seenPaths = new Set<string>();
    const deduped: DeploymentAction[] = [];
    for (const action of actions) {
      if (action.kind === "noop" || action.kind === "blocked") continue;
      const key = path.resolve(action.targetPath);
      if (seenPaths.has(key)) continue;
      seenPaths.add(key);
      // Clearing an unmanaged entry and applying its projection are separate disk mutations.
      if (cleared.has(key)) deduped.push({ ...action, kind: "remove" });
      deduped.push(action);
    }
    return deduped;
  }

  private async backupUnmanagedTargetDirectories(
    sourceId: string,
    verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }>,
    matchedLeafBySkill: ReadonlyMap<string, LeafRecord> | undefined,
    targetIds: DeploymentTargetId[],
    transactionId: string,
    explicitRemovalMode = false,
  ): Promise<{
    backedUpPhysicalPaths: Set<string>;
    backupIdsBySkillPath: Map<string, string[]>;
  }> {
    const backedUpPhysicalPaths = new Set<string>();
    const backupIdsBySkillPath = new Map<string, string[]>();
    const enabledSet = new Set(targetIds);

    for (const skill of verifiedSkills) {
      const candidateTargetPaths = new Set<string>();
      if (explicitRemovalMode && skill.explicitRemovalOccurrences && skill.explicitRemovalOccurrences.length > 0) {
        for (const occ of skill.explicitRemovalOccurrences) {
          candidateTargetPaths.add(path.resolve(occ.entryPath));
        }
      } else {
        for (const observed of skill.observedTargetPaths ?? []) {
          if (enabledSet.has(observed.target)) {
            candidateTargetPaths.add(path.resolve(observed.targetPath));
          }
        }
        // Also check if skillPath itself is inside an enabled agent target root.
        const ownership = await this.resolveLocalImportTargetOwnership(skill.skillPath);
        if (ownership && enabledSet.has(ownership.target)) {
          candidateTargetPaths.add(path.resolve(skill.skillPath));
        }
      }

      const backupIds: string[] = [];
      for (const targetPath of candidateTargetPaths) {
        const physicalKey = await this.physicalEntryKey(targetPath);
        if (backedUpPhysicalPaths.has(physicalKey)) {
          continue;
        }
        const stats = await fs.lstat(targetPath).catch(() => undefined);
        if (!stats || stats.isSymbolicLink()) {
          // Never delete or archive through external symlinks; only unlink the symlink during replacement.
          continue;
        }
        if (stats.isDirectory()) {
          const actualHash = await hashDirectory(targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
          if (actualHash !== skill.expectedContentHash) {
            continue;
          }
          const leafId = matchedLeafBySkill?.get(skill.resolvedPath)?.id;
          const manifest = await this.backupStore.archive({
            sourceId,
            ...(leafId ? { leafId } : {}),
            scope: "global-target",
            originalPath: targetPath,
            reason: "pre-update",
            transactionId,
            originalContentHash: actualHash,
          });
          backedUpPhysicalPaths.add(physicalKey);
          backupIds.push(manifest.backupId);
        }
      }
      backupIdsBySkillPath.set(skill.resolvedPath, backupIds);
    }

    return { backedUpPhysicalPaths, backupIdsBySkillPath };
  }

  private async prepareAbsorbActions(
    actions: DeploymentAction[],
    verifiedSkills: Array<AbsorbLocalScanSkillItem & { resolvedPath: string }>,
    backedUpPhysicalPaths: ReadonlySet<string>,
    secondaryCleanupContext?: {
      lockFile: LockFile;
      enabledTargets: DeploymentTargetId[];
      explicitRemovalMode?: boolean;
      transactionTag?: string;
    },
  ): Promise<Result<{
    cleanActions: DeploymentAction[];
    replaceablePaths: Map<string, {
      targetPath: string;
      isSymlink: boolean;
      target: DeploymentTargetId;
      rootKind: "primary" | "compatibility" | "shared";
      expectedContentHash?: string;
      expectedLinkText?: string;
    }>;
  }>> {
    const knownCandidateHashes = new Set(verifiedSkills.map((skill) => skill.expectedContentHash));
    const observedKeys = new Set<string>();
    const verifiedOccurrenceByKey = new Map<string, LocalScanOccurrence>();
    for (const skill of verifiedSkills) {
      observedKeys.add(await this.physicalEntryKey(skill.skillPath));
      for (const observed of skill.observedTargetPaths ?? []) {
        observedKeys.add(await this.physicalEntryKey(observed.targetPath));
      }
      for (const occ of skill.explicitRemovalOccurrences ?? []) {
        const key = await this.physicalEntryKey(occ.entryPath);
        observedKeys.add(key);
        verifiedOccurrenceByKey.set(key, occ);
      }
    }

    const replaceablePaths = new Map<string, {
      targetPath: string;
      isSymlink: boolean;
      target: DeploymentTargetId;
      rootKind: "primary" | "compatibility" | "shared";
      expectedContentHash?: string;
      expectedLinkText?: string;
    }>();
    const cleanActions: DeploymentAction[] = [];

    for (const action of actions) {
      if (action.kind !== "create" && action.kind !== "update") {
        cleanActions.push(action);
        continue;
      }

      const physicalKey = await this.physicalEntryKey(action.targetPath);
      const originalOcc = verifiedOccurrenceByKey.get(physicalKey);
      const stats = await fs.lstat(action.targetPath).catch(() => undefined);
      let shouldReplaceInPlace = false;

      if (stats?.isSymbolicLink()) {
        // External symlink at target path: preserve original verified linkText & reject retargeting.
        const linkText = await fs.readlink(action.targetPath).catch(() => undefined);
        if (originalOcc) {
          if (originalOcc.entryKind !== "symlink" || originalOcc.linkText !== linkText) {
            return fail({
              code: "CANDIDATE_STALE",
              message: `External symlink at '${action.targetPath}' was modified before replacement.`,
            });
          }
        }
        const resolvedLink = await fs.realpath(action.targetPath).catch(() => undefined);
        const linkHash = resolvedLink
          ? await hashDirectory(resolvedLink, { symlinkPolicy: "preserve-safe" }).catch(() => undefined)
          : undefined;
        if (originalOcc && linkHash !== originalOcc.contentHash) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `External symlink content at '${action.targetPath}' changed before replacement.`,
          });
        }
        if (
          observedKeys.has(physicalKey)
          || (linkHash !== undefined && knownCandidateHashes.has(linkHash))
        ) {
          shouldReplaceInPlace = true;
          if (!replaceablePaths.has(physicalKey)) {
            replaceablePaths.set(physicalKey, {
              targetPath: action.targetPath,
              isSymlink: true,
              target: action.target,
              rootKind: "primary",
              ...(linkHash ? { expectedContentHash: linkHash } : {}),
              ...(originalOcc?.linkText !== undefined
                ? { expectedLinkText: originalOcc.linkText }
                : linkText !== undefined
                  ? { expectedLinkText: linkText }
                  : {}),
            });
          }
        }
      } else if (stats?.isDirectory()) {
        const currentHash = await hashDirectory(action.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
        if (originalOcc && (originalOcc.entryKind !== "directory" || currentHash !== originalOcc.contentHash)) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `External directory at '${action.targetPath}' changed before replacement.`,
          });
        }
        if (backedUpPhysicalPaths.has(physicalKey) && currentHash && knownCandidateHashes.has(currentHash)) {
          shouldReplaceInPlace = true;
          if (!replaceablePaths.has(physicalKey)) {
            replaceablePaths.set(physicalKey, {
              targetPath: action.targetPath,
              isSymlink: false,
              target: action.target,
              rootKind: "primary",
              expectedContentHash: currentHash,
            });
          }
        } else if (currentHash && knownCandidateHashes.has(currentHash)) {
          await this.backupStore.archive({
            sourceId: action.sourceId,
            leafId: action.leafId,
            scope: "global-target",
            originalPath: action.targetPath,
            reason: "pre-update",
            transactionId: secondaryCleanupContext?.transactionTag ?? `absorb-inline-${process.pid}-${crypto.randomUUID()}`,
            originalContentHash: currentHash,
          });
          shouldReplaceInPlace = true;
          if (!replaceablePaths.has(physicalKey)) {
            replaceablePaths.set(physicalKey, {
              targetPath: action.targetPath,
              isSymlink: false,
              target: action.target,
              rootKind: "primary",
              expectedContentHash: currentHash,
            });
          }
        }
      }

      if (shouldReplaceInPlace) {
        const { relocateExternalToTargetPath: _ignored, ...rest } = action;
        cleanActions.push(rest);
      } else {
        cleanActions.push(action);
      }
    }

    // Also clear unmanaged copies located in secondary/shared roots or explicit selected occurrences
    // (e.g. ~/.agents/skills/<name> and ~/.hermes/skills/<name> when deploying only to ~/.codex/skills/<name>),
    // while strictly protecting active SkillFlow projections and live local source roots.
    if (secondaryCleanupContext) {
      const enabledSet = new Set(secondaryCleanupContext.enabledTargets);
      const explicitRemovalMode = secondaryCleanupContext.explicitRemovalMode === true;
      const protectedPhysicalKeys = new Set<string>();
      for (const action of actions) {
        protectedPhysicalKeys.add(await this.physicalEntryKey(action.targetPath));
      }
      for (const projection of secondaryCleanupContext.lockFile.projections) {
        if (projection.status === "active") {
          protectedPhysicalKeys.add(await this.physicalEntryKey(projection.targetPath));
        }
      }
      for (const projection of secondaryCleanupContext.lockFile.routerProjections ?? []) {
        if (projection.status === "active") {
          protectedPhysicalKeys.add(await this.physicalEntryKey(projection.routerPath));
          for (const stubPath of projection.stubPaths) {
            protectedPhysicalKeys.add(await this.physicalEntryKey(stubPath));
          }
        }
      }
      for (const lockedSource of Object.values(secondaryCleanupContext.lockFile.sources)) {
        if (lockedSource.localPath) {
          protectedPhysicalKeys.add(await this.physicalEntryKey(lockedSource.localPath));
        }
      }

      for (const skill of verifiedSkills) {
        const candidateRemovals: Array<{
          targetPath: string;
          expectedEntryKind?: "directory" | "symlink";
          preferredTarget?: DeploymentTargetId;
          preferredRootKind?: "primary" | "compatibility" | "shared";
          expectedLinkText?: string;
        }> = [];
        if (explicitRemovalMode && skill.explicitRemovalOccurrences && skill.explicitRemovalOccurrences.length > 0) {
          for (const occ of skill.explicitRemovalOccurrences) {
            candidateRemovals.push({
              targetPath: path.resolve(occ.entryPath),
              expectedEntryKind: occ.entryKind,
              ...(occ.readerTargetIds[0] ? { preferredTarget: occ.readerTargetIds[0] } : {}),
              preferredRootKind: occ.rootKind,
              ...(occ.linkText !== undefined ? { expectedLinkText: occ.linkText } : {}),
            });
          }
        } else {
          for (const observed of skill.observedTargetPaths ?? []) {
            if (enabledSet.has(observed.target)) {
              candidateRemovals.push({
                targetPath: path.resolve(observed.targetPath),
                preferredTarget: observed.target,
              });
            }
          }
          const skillOwnership = await this.resolveLocalImportTargetOwnership(skill.skillPath);
          if (skillOwnership && enabledSet.has(skillOwnership.target)) {
            candidateRemovals.push({
              targetPath: path.resolve(skill.skillPath),
              preferredTarget: skillOwnership.target,
              preferredRootKind: skillOwnership.rootKind,
            });
          }
        }

        for (const candidate of candidateRemovals) {
          const ownership = await this.resolveLocalImportTargetOwnership(candidate.targetPath);
          if (!ownership) {
            continue;
          }
          const physicalKey = await this.physicalEntryKey(candidate.targetPath);
          if (replaceablePaths.has(physicalKey) || protectedPhysicalKeys.has(physicalKey)) {
            continue;
          }
          const stats = await fs.lstat(candidate.targetPath).catch(() => undefined);
          if (!stats) continue;
          if (candidate.expectedEntryKind === "symlink" && !stats.isSymbolicLink()) {
            return fail({
              code: "CANDIDATE_STALE",
              message: `Expected symlink at '${candidate.targetPath}' was replaced by a non-symlink before removal.`,
            });
          }
          if (candidate.expectedEntryKind === "directory" && (!stats.isDirectory() || stats.isSymbolicLink())) {
            return fail({
              code: "CANDIDATE_STALE",
              message: `Expected directory at '${candidate.targetPath}' was replaced before removal.`,
            });
          }
          if (stats.isSymbolicLink()) {
            const actualLinkText = await fs.readlink(candidate.targetPath).catch(() => undefined);
            if (candidate.expectedLinkText !== undefined && actualLinkText !== candidate.expectedLinkText) {
              return fail({
                code: "CANDIDATE_STALE",
                message: `External symlink at '${candidate.targetPath}' changed before removal.`,
              });
            }
            const resolved = await fs.realpath(candidate.targetPath).catch(() => undefined);
            const actualHash = resolved
              ? await hashDirectory(resolved, { symlinkPolicy: "preserve-safe" }).catch(() => undefined)
              : undefined;
            if (actualHash !== skill.expectedContentHash) {
              return fail({
                code: "CANDIDATE_STALE",
                message: `External symlink content at '${candidate.targetPath}' changed before removal.`,
              });
            }
            replaceablePaths.set(physicalKey, {
              targetPath: candidate.targetPath,
              isSymlink: true,
              target: candidate.preferredTarget ?? ownership.target,
              rootKind: candidate.preferredRootKind ?? ownership.rootKind,
              expectedContentHash: skill.expectedContentHash,
              ...(actualLinkText !== undefined ? { expectedLinkText: actualLinkText } : {}),
            });
          } else if (stats.isDirectory() && backedUpPhysicalPaths.has(physicalKey)) {
            const actualHash = await hashDirectory(candidate.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
            if (actualHash !== skill.expectedContentHash) {
              return fail({
                code: "CANDIDATE_STALE",
                message: `External directory '${candidate.targetPath}' changed before removal.`,
              });
            }
            replaceablePaths.set(physicalKey, {
              targetPath: candidate.targetPath,
              isSymlink: false,
              target: candidate.preferredTarget ?? ownership.target,
              rootKind: candidate.preferredRootKind ?? ownership.rootKind,
              expectedContentHash: skill.expectedContentHash,
            });
          }
        }
      }
    }

    return ok({ cleanActions, replaceablePaths });
  }

  private async clearReplaceableUnmanagedTargets(
    replaceablePaths: ReadonlyMap<string, {
      targetPath: string;
      isSymlink: boolean;
      expectedContentHash?: string;
      expectedLinkText?: string;
    }>,
  ): Promise<Result<void>> {
    for (const entry of replaceablePaths.values()) {
      const stats = await fs.lstat(entry.targetPath).catch(() => undefined);
      if (!stats) {
        continue;
      }
      if (entry.isSymlink) {
        if (!stats.isSymbolicLink()) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `Expected symlink at '${entry.targetPath}' changed before unlink.`,
          });
        }
        if (entry.expectedLinkText !== undefined) {
          const actualLinkText = await fs.readlink(entry.targetPath).catch(() => undefined);
          if (actualLinkText !== entry.expectedLinkText) {
            return fail({
              code: "CANDIDATE_STALE",
              message: `Symlink target at '${entry.targetPath}' changed before unlink.`,
            });
          }
        }
        await fs.unlink(entry.targetPath);
      } else {
        if (!stats.isDirectory() || stats.isSymbolicLink()) {
          return fail({
            code: "CANDIDATE_STALE",
            message: `Expected directory at '${entry.targetPath}' changed before removal.`,
          });
        }
        if (entry.expectedContentHash) {
          const actualHash = await hashDirectory(entry.targetPath, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
          if (actualHash !== entry.expectedContentHash) {
            return fail({
              code: "CANDIDATE_STALE",
              message: `Directory content at '${entry.targetPath}' changed before removal.`,
            });
          }
        }
        await removePath(entry.targetPath);
      }
    }
    return ok(undefined);
  }

  private async physicalEntryKey(targetPath: string): Promise<string> {
    const resolved = path.resolve(targetPath);
    const parentReal = await fs.realpath(path.dirname(resolved)).catch(() => path.dirname(resolved));
    return path.join(parentReal, path.basename(resolved));
  }

  async refreshExternalSource(sourceId: string): Promise<Result<ExternalSourceSnapshot>> {
    return this.runAuditedMutation(
      "refresh-external-source",
      { sourceId },
      () => this.externalSourceLifecycle.refresh(sourceId, { forceVersionCheck: true }),
    );
  }

  async configureExternalSource(
    sourceId: string,
    options: ConfigureExternalSourceOptions,
  ): Promise<Result<SourceManifestRecord>> {
    return this.runAuditedMutation(
      "adopt-external-source",
      { sourceId, configuredUpdateSteps: options.updateSteps?.length ?? 0 },
      () => this.externalSourceLifecycle.configure(sourceId, options),
    );
  }

  async updateExternalSource(sourceId: string): Promise<Result<ExternalSourceSnapshot>> {
    return this.runAuditedMutation(
      "refresh-external-source",
      { sourceId, delegated: true },
      () => this.externalSourceLifecycle.update(sourceId),
    );
  }

  inspectStateMigration(): Promise<StateMigrationStatus> {
    return new StateMigrationService({ stateRoot: this.store.rootPath }).inspect();
  }

  migrateState(options: StateMigrationOptions): Promise<StateMigrationResult> {
    return this.runSerializedTask(async () => {
      const migration = new StateMigrationService({ stateRoot: this.store.rootPath });
      if (options.dryRun) {
        return migration.migrate(options);
      }
      const result = await withFileLock(
        path.join(this.store.rootPath, ".mutation.lock"),
        async () => {
          const status = await migration.inspect();
          const hasRecoveryJournal = await pathExists(
            path.join(this.store.rootPath, "recovery", "active.json"),
          );
          if (status.status === "migration-required" && hasRecoveryJournal) {
            throw new StateMigrationError({
              reasonCode: "RECOVERY_STATE_INCONSISTENT",
              diagnostics: [{
                code: "RECOVERY_STATE_INCONSISTENT",
                message: "State migration is blocked because a recovery journal exists beside V1 authority.",
                path: path.join(this.store.rootPath, "recovery", "active.json"),
                retryable: false,
              }],
            });
          }
          if (status.status === "current") {
            const recovered = await this.operationRecoveryService.recover();
            if (!recovered.ok) {
              throw new StateMigrationError({
                reasonCode: recovered.errors[0]?.code ?? "OPERATION_RECOVERY_FAILED",
                diagnostics: recovered.errors.map((error) => ({
                  code: error.code,
                  message: error.message,
                  retryable: true,
                })),
              });
            }
          }
          return migration.migrate(options);
        },
        {
          metadata: {
            command: "migrate-state",
            pid: process.pid,
            startedAt: new Date().toISOString(),
          },
        },
      );
      if (result.status === "migrated") {
        await this.warmRebuildableCacheAfterMigration();
      }
      return result;
    });
  }

  private async warmRebuildableCacheAfterMigration(): Promise<void> {
    await this.importDiscovery.refreshRecommendation("seed").catch(() => undefined);
    for (const feedId of ["official", "trending", "hot", "audits"] as const) {
      this.refreshImportRecommendationFeedInBackground(feedId);
    }

    const state = await this.stateStore.readState().catch(() => undefined);
    if (!state) {
      return;
    }
    const summaries = this.workflowService.getSummaries(
      state.manifest,
      state.lockFile,
      undefined,
      state.collections,
    );
    for (const summary of summaries) {
      this.refreshSourceMetadataInBackground(summary.source, summary.lock);
    }
  }

  async listWorkflows(): Promise<
    Result<{
      availableTargets: DeploymentTargetId[];
      summaries: WorkflowSummary[];
      pinnedSourceIds: string[];
      initialDrafts: Record<string, DraftBinding>;
      projectDrafts: ScopedSourceDrafts;
      recentProjects: RecentProject[];
      selectedProjectScope: ProjectScope;
      customTargets: PreferencesFile["customTargets"];
      agentDisplayOrder: PreferencesFile["agentDisplayOrder"];
      skillRouter: NonNullable<PreferencesFile["skillRouter"]>;
      groupCardEnrichmentBySourceId: Record<string, GroupCardEnrichmentSnapshot>;
    }>
  > {
    return this.runSerializedMutation(() => this.listWorkflowsImpl());
  }

  private async detectAvailableTargetsReadonly(
    preferences: PreferencesFile | undefined,
  ): Promise<DeploymentTargetId[]> {
    const adapters = this.createAdaptersForPreferences(
      preferences ?? this.emptyPreferencesForScope(),
    );
    const availableTargets: DeploymentTargetId[] = [];
    for (const adapter of adapters) {
      const detection = await adapter.detect();
      if (detection.available) {
        availableTargets.push(adapter.target);
      }
    }
    return availableTargets;
  }

  /** Pure read-only workflow snapshot: never initializes state, never reconciles preferences, never writes cache. */
  async listWorkflowsReadonly(): Promise<
    Result<{
      availableTargets: DeploymentTargetId[];
      summaries: WorkflowSummary[];
      pinnedSourceIds: string[];
      recentProjects: RecentProject[];
      selectedProjectScope: ProjectScope;
      initialized: boolean;
    }>
  > {
    try {
      const state = await this.stateStore.readStateReadonly();
      const availableTargets = await this.detectAvailableTargetsReadonly(state?.preferences);
      if (!state) {
        return ok(
          {
            availableTargets,
            summaries: [],
            pinnedSourceIds: [],
            recentProjects: [],
            selectedProjectScope: { kind: "global" },
            initialized: false,
          },
          [],
        );
      }
      const hiddenSourceIds = this.hiddenSourceIdsFromCollections(state.collections);
      const summaries = this.workflowService
        .getSummaries(state.manifest, state.lockFile, undefined, state.collections)
        .filter((summary) => !hiddenSourceIds.has(summary.source.id));
      return ok(
        {
          availableTargets,
          summaries,
          pinnedSourceIds: state.preferences.pinnedSourceIds,
          recentProjects: state.preferences.recentProjects,
          selectedProjectScope: state.preferences.selectedProjectScope,
          initialized: true,
        },
        [],
      );
    } catch (error) {
      return fail({
        code: "LIST_READONLY_FAILED",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  }

  async saveSettings(input: {
    customTargets?: PreferencesFile["customTargets"];
    agentDisplayOrder?: PreferencesFile["agentDisplayOrder"];
    skillUpdateAutomation?: SkillUpdateAutomationPolicy;
    skillRouter?: Partial<NonNullable<PreferencesFile["skillRouter"]>>;
    targetStrategyOverrides?: PreferencesFile["targetStrategyOverrides"];
  }): Promise<Result<{
    customTargets: PreferencesFile["customTargets"];
    agentDisplayOrder: PreferencesFile["agentDisplayOrder"];
    skillUpdateAutomation?: SkillUpdateAutomationPolicy;
    skillRouter: NonNullable<PreferencesFile["skillRouter"]>;
    targetStrategyOverrides: NonNullable<PreferencesFile["targetStrategyOverrides"]>;
  }>> {
    return this.runSerializedMutation(async () => {
      const preferences = (await this.readRuntimeAuthorityView()).preferences;
      const currentSkillRouter = preferences.skillRouter ?? {
        enabled: false,
        name: DEFAULT_SKILL_ROUTER_NAME,
        defaultTokenBudget: DEFAULT_SKILL_ROUTER_TOKEN_BUDGET,
        targets: {},
      };
      const saved = await this.writePreferences({
        ...preferences,
        ...(input.customTargets ? { customTargets: input.customTargets } : {}),
        ...(input.agentDisplayOrder ? { agentDisplayOrder: input.agentDisplayOrder } : {}),
        ...(input.skillUpdateAutomation ? { skillUpdateAutomation: input.skillUpdateAutomation } : {}),
        ...(input.skillRouter ? {
          skillRouter: {
            enabled: input.skillRouter.enabled ?? currentSkillRouter.enabled,
            name: input.skillRouter.name ?? currentSkillRouter.name,
            defaultTokenBudget: input.skillRouter.defaultTokenBudget ?? currentSkillRouter.defaultTokenBudget,
            targets: {
              ...currentSkillRouter.targets,
              ...(input.skillRouter.targets ?? {}),
            },
          },
        } : {}),
        ...(input.targetStrategyOverrides ? {
          targetStrategyOverrides: {
            ...(preferences.targetStrategyOverrides ?? {}),
            ...input.targetStrategyOverrides,
          },
        } : {}),
      });
      this.adapters = this.createAdaptersForPreferences(saved);
      return ok({
        customTargets: saved.customTargets,
        agentDisplayOrder: saved.agentDisplayOrder,
        ...(saved.skillUpdateAutomation ? { skillUpdateAutomation: saved.skillUpdateAutomation } : {}),
        skillRouter: saved.skillRouter!,
        targetStrategyOverrides: saved.targetStrategyOverrides ?? {},
      });
    });
  }

  async inspectSource(
    sourceId: string,
    scope: ProjectScope = { kind: "global" },
  ): Promise<
    Result<{
      summary: WorkflowSummary;
      source: RuntimeManifestSourceView;
      binding: SourceBindingSummary;
      leafs: LeafSummaryRecord[];
      deployments: DeploymentSummaryRecord[];
      routerSummary?: SkillRouterSummary[];
      virtualGroupSources?: VirtualGroupSource[];
      movedOutGroups?: WorkflowSummary["movedOutGroups"];
    }>
  > {
    return this.runSerializedMutation(() => this.inspectSourceImpl(sourceId, scope));
  }

  /** Pure read-only lookup of a registered source's local private note. Never writes to disk. */
  async getSourcePrivateNote(sourceId: string): Promise<Result<SourcePrivateNoteView>> {
    const sourceResult = await this.findRegisteredSourceReadonly(sourceId);
    if (!sourceResult.ok) return fail(sourceResult.errors, sourceResult.warnings);

    try {
      const key = buildSourcePrivateNoteKey(sourceResult.data.id);
      const snapshot = await this.desktopWorkspaceStore.readNoteReadonly(key);
      return ok({
        sourceId: sourceResult.data.id,
        sourceName: sourceResult.data.displayName,
        ...snapshot,
      });
    } catch (error) {
      return this.mapDesktopWorkspaceError(error);
    }
  }

  /**
   * Set (replace) a registered source's local private note in desktop.json.
   * Never mutates manifest, lock, preferences, or target deployments.
   */
  async setSourcePrivateNote(input: {
    sourceId: string;
    text: string;
    expectedRevision?: string;
    dryRun?: boolean;
  }): Promise<Result<SourcePrivateNoteMutationView>> {
    const normalizedText = normalizePrivateNoteText(input.text);
    if (normalizedText.length === 0) {
      return fail({
        code: "NOTE_TEXT_EMPTY",
        message: "Private note text cannot be empty. Use 'skill-flow note clear <sourceId>' to remove a note.",
      });
    }
    if (countPrivateNoteCodePoints(normalizedText) > PRIVATE_NOTE_MAX_CODE_POINTS) {
      return fail({
        code: "NOTE_TOO_LONG",
        message: `Private notes are limited to ${PRIVATE_NOTE_MAX_CODE_POINTS.toLocaleString("en-US")} characters.`,
      });
    }

    const sourceResult = await this.findRegisteredSourceReadonly(input.sourceId);
    if (!sourceResult.ok) return fail(sourceResult.errors, sourceResult.warnings);

    const source = sourceResult.data;
    const key = buildSourcePrivateNoteKey(source.id);

    try {
      if (input.dryRun) {
        const previous = await this.desktopWorkspaceStore.readNoteReadonly(key);
        if (input.expectedRevision !== undefined && previous.revision !== input.expectedRevision) {
          return this.noteConflictFailure(source.id, input.expectedRevision, previous.revision);
        }
        if (previous.exists && previous.text === normalizedText) {
          return ok({
            sourceId: source.id,
            sourceName: source.displayName,
            action: "unchanged",
            changed: false,
            previous,
            next: previous,
          });
        }
        return ok({
          sourceId: source.id,
          sourceName: source.displayName,
          action: previous.exists ? "update" : "create",
          changed: true,
          previous,
          next: {
            exists: true,
            text: normalizedText,
            updatedAt: null,
            revision: null,
          },
        });
      }

      const result = await this.desktopWorkspaceStore.compareAndSetNote(key, normalizedText, {
        ...(input.expectedRevision !== undefined ? { expectedRevision: input.expectedRevision } : {}),
      });
      return ok({
        sourceId: source.id,
        sourceName: source.displayName,
        ...result,
      });
    } catch (error) {
      if (error instanceof DesktopWorkspaceNoteConflictError) {
        return this.noteConflictFailure(source.id, error.expectedRevision, error.currentRevision);
      }
      return this.mapDesktopWorkspaceError(error);
    }
  }

  /**
   * Clear a registered source's local private note in desktop.json.
   * Never mutates manifest, lock, preferences, or target deployments.
   */
  async clearSourcePrivateNote(input: {
    sourceId: string;
    expectedRevision?: string;
    dryRun?: boolean;
  }): Promise<Result<SourcePrivateNoteMutationView>> {
    const sourceResult = await this.findRegisteredSourceReadonly(input.sourceId);
    if (!sourceResult.ok) return fail(sourceResult.errors, sourceResult.warnings);

    const source = sourceResult.data;
    const key = buildSourcePrivateNoteKey(source.id);

    try {
      if (input.dryRun) {
        const previous = await this.desktopWorkspaceStore.readNoteReadonly(key);
        if (input.expectedRevision !== undefined && previous.revision !== input.expectedRevision) {
          return this.noteConflictFailure(source.id, input.expectedRevision, previous.revision);
        }
        if (!previous.exists) {
          return ok({
            sourceId: source.id,
            sourceName: source.displayName,
            action: "unchanged",
            changed: false,
            previous,
            next: previous,
          });
        }
        return ok({
          sourceId: source.id,
          sourceName: source.displayName,
          action: "clear",
          changed: true,
          previous,
          next: toPrivateNoteSnapshot(undefined),
        });
      }

      const result = await this.desktopWorkspaceStore.compareAndSetNote(key, null, {
        ...(input.expectedRevision !== undefined ? { expectedRevision: input.expectedRevision } : {}),
      });
      return ok({
        sourceId: source.id,
        sourceName: source.displayName,
        ...result,
      });
    } catch (error) {
      if (error instanceof DesktopWorkspaceNoteConflictError) {
        return this.noteConflictFailure(source.id, error.expectedRevision, error.currentRevision);
      }
      return this.mapDesktopWorkspaceError(error);
    }
  }

  private async findRegisteredSourceReadonly(
    sourceId: string,
  ): Promise<Result<{ id: string; displayName: string }>> {
    const trimmed = sourceId.trim();
    if (!trimmed) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: "Skills group id cannot be empty.",
      });
    }
    const state = await this.stateStore.readStateReadonly();
    const source = state?.manifest.sources.find((item) => item.id === trimmed);
    if (!source) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${trimmed}' is not registered.`,
      });
    }
    return ok({ id: source.id, displayName: source.displayName });
  }

  private noteConflictFailure(
    sourceId: string,
    expectedRevision: string,
    currentRevision: string,
  ): Result<never> {
    return fail({
      code: "NOTE_CONFLICT",
      message: `Private note for '${sourceId}' was modified concurrently (expected revision '${expectedRevision}', current revision '${currentRevision}'). Run 'skill-flow note get ${sourceId} --json' to read the latest note and retry with '--expected-revision ${currentRevision}'.`,
    });
  }

  private mapDesktopWorkspaceError(error: unknown): Result<never> {
    if (error instanceof DesktopWorkspaceStoreError) {
      return fail({
        code: error.code,
        message: error.message,
      });
    }
    return fail({
      code: "DESKTOP_WORKSPACE_ERROR",
      message: error instanceof Error ? error.message : String(error),
    });
  }

  async getAgentEffectiveView(input: {
    agentId: DeploymentTargetId;
    scope: ProjectScope;
    sourceIds?: string[];
  }): Promise<Result<AgentEffectiveView>> {
    return this.runSerializedMutation(async () => {
      const runtimeView = await this.readRuntimeAuthorityView();
      const target = getMergedTargetDefinitions(
        runtimeView.preferences.customTargets,
        runtimeView.preferences.agentDisplayOrder,
      ).find((candidate) => candidate.id === input.agentId);
      if (!target) {
        return fail({
          code: "TARGET_NOT_FOUND",
          message: `Unknown target id '${input.agentId}'.`,
        });
      }

      const summaries = this.workflowService.getSummaries(
        manifestForScope(runtimeView.state, input.scope),
        runtimeView.lockFile,
        undefined,
        runtimeView.collections,
      );
      const requestedSourceIds = input.sourceIds ? new Set(uniqueNonEmptyStrings(input.sourceIds)) : undefined;
      const enabledGroupIds: string[] = [];
      const skills: AgentEffectiveView["skills"] = [];
      let estimatedTokenCount = 0;
      let hasEstimatedTokens = false;
      let incompleteTokenEstimate = false;

      for (const summary of summaries) {
        if (requestedSourceIds && !requestedSourceIds.has(summary.source.id)) continue;
        const targetBinding = summary.bindings.targets[input.agentId];
        if (!targetBinding?.enabled) continue;
        enabledGroupIds.push(summary.source.id);
        const selectedLeafIds = new Set(targetBinding.leafIds);
        for (const leaf of summary.leafs) {
          if (!selectedLeafIds.has(leaf.id)) continue;
          let estimatedTokens: number | undefined;
          try {
            const content = await fs.readFile(leaf.skillFilePath, "utf8");
            estimatedTokens = estimateSkillTokens(content);
            estimatedTokenCount += estimatedTokens;
            hasEstimatedTokens = true;
          } catch {
            incompleteTokenEstimate = true;
          }
          skills.push({
            sourceId: leaf.sourceId,
            leafId: leaf.id,
            groupTitle: summary.source.displayName,
            skillTitle: leaf.title,
            ...(estimatedTokens === undefined ? {} : { estimatedTokens }),
          });
        }
      }

      return ok({
        agentId: input.agentId,
        label: target.label,
        scope: input.scope,
        enabledGroupIds,
        skills,
        ...(hasEstimatedTokens && !incompleteTokenEstimate ? { estimatedTokenCount } : {}),
        incompleteTokenEstimate,
      });
    });
  }

  async copyAgentConfiguration(
    input: CopyAgentConfigurationInput,
  ): Promise<Result<CopyAgentConfigurationResult>> {
    return this.runSerializedMutation(async () => {
      const state = await this.readRuntimeAuthorityView();
      if (input.fromAgentId === input.toAgentId) {
        return fail({
          code: "COPY_AGENT_SAME_TARGET",
          message: "Source and target agents must be different.",
        });
      }
      const knownTargets = new Set(getMergedTargetDefinitions(
        state.preferences.customTargets,
        state.preferences.agentDisplayOrder,
      ).map((target) => target.id));
      for (const targetId of [input.fromAgentId, input.toAgentId]) {
        if (!knownTargets.has(targetId)) {
          return fail({ code: "TARGET_NOT_FOUND", message: `Unknown target id '${targetId}'.` });
        }
      }

      const groups = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections);
      const scoped = manifestForScope(state.state, input.scope);
      const sourceIdSet = input.sourceIds
        ? uniqueNonEmptyStrings(input.sourceIds)
        : groups.map(group => group.id);
      const affectedSourceIds: string[] = [];
      const changedSourceIds: string[] = [];
      const skippedSourceIds: string[] = [];
      const conflicts: CopyAgentConfigurationResult["conflicts"] = [];

      for (const sourceId of sourceIdSet) {
        if (this.isProjectedCard(state.state, sourceId)) {
          const group = groups.find(group => group.id === sourceId);
          if (!group) {
            conflicts.push({ sourceId, reason: "source-not-found" });
            continue;
          }
          affectedSourceIds.push(sourceId);
          const draft = copyGroupTarget(scoped, group, input.fromAgentId, input.toAgentId, input.conflictPolicy === "only-fill-empty");
          if (!draft) skippedSourceIds.push(sourceId);
          else {
            const result = await this.applyDraftImpl(sourceId, draft, input.scope);
            if (result.ok) changedSourceIds.push(sourceId);
            else conflicts.push({ sourceId, reason: result.errors[0]?.code ?? "apply-failed" });
          }
          continue;
        }
        const source = state.manifest.sources.find((candidate) => candidate.id === sourceId);
        const sourceLock = state.lockFile.sources[sourceId];
        if (!source) {
          conflicts.push({ sourceId, reason: "source-not-found" });
          continue;
        }
        if (!sourceLock) {
          conflicts.push({ sourceId, reason: "source-lock-missing" });
          continue;
        }
        affectedSourceIds.push(sourceId);
        const binding = this.bindingToSummary(
          state.manifest.bindings[sourceId],
          sourceLock.leafIds,
        );
        const initialDraft = this.draftFromBinding(sourceId, binding, state.lockFile);
        const fromDraft = this.resolveDraftForScope(
          sourceId,
          { [sourceId]: initialDraft },
          state.preferences,
          input.scope,
        );
        const toDraft = this.resolveDraftForScope(
          sourceId,
          { [sourceId]: initialDraft },
          state.preferences,
          input.scope,
        );
        const sourceAgentEnabled = fromDraft.enabledTargets.includes(input.fromAgentId);
        const targetAgentEnabled = toDraft.enabledTargets.includes(input.toAgentId);
        if (input.conflictPolicy === "only-fill-empty" && targetAgentEnabled) {
          skippedSourceIds.push(sourceId);
          continue;
        }
        const expectedUpdatedAt = input.scope.kind === "project"
          ? state.preferences.projectSourceDrafts[input.scope.projectId]?.[sourceId]?.updatedAt
          : undefined;
        const desiredTargets = toDraft.enabledTargets.filter((target) => target !== input.toAgentId);
        if (input.conflictPolicy === "replace-target-agent" && sourceAgentEnabled) {
          desiredTargets.push(input.toAgentId);
        } else if (input.conflictPolicy === "only-fill-empty" && sourceAgentEnabled) {
          desiredTargets.push(input.toAgentId);
        }
        if (JSON.stringify(desiredTargets) === JSON.stringify(toDraft.enabledTargets)) {
          skippedSourceIds.push(sourceId);
          continue;
        }
        const applied = await this.applyDraftImpl(
          sourceId,
          {
            ...toDraft,
            enabledTargets: desiredTargets,
            ...(expectedUpdatedAt === undefined ? {} : { expectedUpdatedAt }),
          },
          input.scope,
        );
        if (!applied.ok) {
          conflicts.push({ sourceId, reason: applied.errors[0]?.code ?? "apply-failed" });
          continue;
        }
        changedSourceIds.push(sourceId);
      }

      return ok({
        scope: input.scope,
        affectedSourceIds,
        changedSourceIds,
        skippedSourceIds,
        conflicts,
      });
    });
  }

  async bulkSourceOperation(
    input: BulkSourceOperation,
  ): Promise<Result<BulkSourceOperationResult>> {
    return this.runSerializedMutation(async () => {
      const sourceIds = uniqueNonEmptyStrings(input.sourceIds);
      if (sourceIds.length === 0) {
        return fail({ code: "SOURCE_IDS_REQUIRED", message: "At least one source id is required." });
      }
      const results: BulkSourceOperationResult["results"] = [];
      const scope = input.scope ?? { kind: "global" as const };

      if (input.operation === "add-tags") {
        const tagIds = uniqueNonEmptyStrings(input.tagIds ?? []);
        if (tagIds.length === 0) {
          return fail({ code: "TAG_IDS_REQUIRED", message: "At least one tag id is required." });
        }
        const updated = await this.desktopWorkspaceStore.update((current) => {
          const tagsByGroupKey = { ...current.groupTags.tagsByGroupKey };
          for (const sourceId of sourceIds) {
            const key = `source:${sourceId}`;
            const existing = tagsByGroupKey[key] ?? [];
            const existingIds = new Set(existing.map((tag) => tag.tagId ?? tag.title));
            tagsByGroupKey[key] = [
              ...existing,
              ...tagIds
                .filter((tagId) => !existingIds.has(tagId))
                .map((tagId) => ({ title: tagId, accentRawValue: "accent", tagId })),
            ];
            results.push({ sourceId, status: "changed" });
          }
          return {
            ...current,
            groupTags: { ...current.groupTags, tagsByGroupKey },
          };
        });
        void updated;
        return ok({ operation: input.operation, results });
      }

      for (const sourceId of sourceIds) {
        if (input.operation === "update") {
          const updated = await this.updateSourcesImpl([sourceId]);
          results.push(updated.ok
            ? { sourceId, status: "changed" }
            : { sourceId, status: "failed", message: updated.errors[0]?.message ?? "Update failed." });
          continue;
        }
        if (input.operation === "uninstall") {
          const uninstalled = await this.uninstallImpl([sourceId]);
          results.push(uninstalled.ok
            ? { sourceId, status: "changed" }
            : { sourceId, status: "failed", message: uninstalled.errors[0]?.message ?? "Uninstall failed." });
          continue;
        }

        const state = await this.readRuntimeAuthorityView();
        if (this.isProjectedCard(state.state, sourceId)) {
          const summary = await this.inspectSourceImpl(sourceId, scope, state);
          const applied = summary.ok ? await this.applyDraftImpl(sourceId, {
            selectedLeafIds: summary.data.binding.selectedLeafIds, enabledTargets: [...new Set(input.targetIds ?? [])],
          }, scope) : summary;
          results.push(applied.ok ? { sourceId, status: "changed" }
            : { sourceId, status: "failed", message: applied.errors[0]?.message ?? "Target update failed." });
          continue;
        }
        const source = state.manifest.sources.find((candidate) => candidate.id === sourceId);
        const sourceLock = state.lockFile.sources[sourceId];
        if (!source || !sourceLock) {
          results.push({ sourceId, status: "failed", message: "Source is not registered." });
          continue;
        }
        const binding = this.bindingToSummary(state.manifest.bindings[sourceId], sourceLock.leafIds);
        const initialDraft = this.draftFromBinding(sourceId, binding, state.lockFile);
        const draft = this.resolveDraftForScope(sourceId, { [sourceId]: initialDraft }, state.preferences, scope);
        const expectedUpdatedAt = scope.kind === "project"
          ? state.preferences.projectSourceDrafts[scope.projectId]?.[sourceId]?.updatedAt
          : undefined;
        const applied = await this.applyDraftImpl(sourceId, {
          ...draft,
          enabledTargets: [...new Set(input.targetIds ?? [])],
          ...(expectedUpdatedAt === undefined ? {} : { expectedUpdatedAt }),
        }, scope);
        results.push(applied.ok
          ? { sourceId, status: "changed" }
          : { sourceId, status: "failed", message: applied.errors[0]?.message ?? "Target update failed." });
      }

      return ok({ operation: input.operation, results });
    });
  }

  async inspectRouter(input: {
    target?: DeploymentTargetId;
    sourceId?: string;
  } = {}): Promise<Result<{
    preferences: NonNullable<PreferencesFile["skillRouter"]>;
    summaries: SkillRouterSummary[];
    projections: NonNullable<LockFile["routerProjections"]>;
  }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.readRuntimeAuthorityView();
      let sourceTargetFilter: Set<DeploymentTargetId> | undefined;
      if (input.sourceId) {
        const group = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections)
          .find(group => group.id === input.sourceId);
        if (!group) return fail({ code: "SOURCE_NOT_FOUND", message: `Unknown group '${input.sourceId}'.` });
        sourceTargetFilter = new Set(draftForGroup(state.manifest, group).enabledTargets);
      }
      const planned = await new SkillRouterPlanner().plan({
        manifest: state.manifest,
        lockFile: state.lockFile,
        preferences: state.preferences,
        adapters: this.createAdaptersForPreferences(state.preferences),
      });
      const matchesFilters = (target: DeploymentTargetId): boolean => {
        if (input.target && target !== input.target) return false;
        if (sourceTargetFilter && !sourceTargetFilter.has(target)) return false;
        return true;
      };
      const summaries = planned.summaries.filter((summary) => matchesFilters(summary.target));
      const projections = planned.projections.filter((projection) => matchesFilters(projection.target));
      return ok({
        preferences: effectiveSkillRouterPreferences(state.preferences),
        summaries,
        projections,
      }, planned.warnings);
    });
  }

  async setDirectSkillMode(input: {
    sourceId: string;
    leafId: string;
    target: DeploymentTargetId;
    mode: "direct" | "routed";
  }): Promise<Result<ApplyDraftResult>> {
    const state = await this.readRuntimeAuthorityView();
    const group = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections)
      .find(group => group.id === input.sourceId && group.leafs.some(leaf => leaf.id === input.leafId));
    if (!group) return fail({ code: "SOURCE_NOT_FOUND", message: `Unknown skill in group '${input.sourceId}'.` });
    const draft = draftForGroup(state.manifest, group);
    const current = new Set(draft.directLeafIdsByTarget?.[input.target] ?? []);
    if (input.mode === "direct") current.add(input.leafId);
    else current.delete(input.leafId);
    const directLeafIdsByTarget = {
      ...(draft.directLeafIdsByTarget ?? {}),
      [input.target]: [...current],
    };
    return this.applyDraft(input.sourceId, { ...draft, directLeafIdsByTarget });
  }

  async inspectSourceEnrichment(
    sourceId: string,
  ): Promise<
    Result<{
      sourceMetadata: SourceMetadataResult;
      sourceSnapshot?: UnifiedSourceSnapshot;
    }>
  > {
    return this.inspectSourceEnrichmentImpl(sourceId);
  }

  async inspectCollection(
    collectionId: string,
  ): Promise<Result<{ collection: SkillCollectionRecord; diagnostics: Diagnostic[] }>> {
    return this.runSerializedMutation(() => this.inspectCollectionImpl(collectionId));
  }

  private async inspectSourceImpl(
    sourceId: string,
    scope: ProjectScope,
    providedView?: RuntimeAuthoritySnapshot,
  ): Promise<
    Result<{
      summary: WorkflowSummary;
      source: RuntimeManifestSourceView;
      binding: SourceBindingSummary;
      leafs: LeafSummaryRecord[];
      deployments: DeploymentSummaryRecord[];
      routerSummary?: SkillRouterSummary[];
      virtualGroupSources?: VirtualGroupSource[];
      movedOutGroups?: WorkflowSummary["movedOutGroups"];
    }>
  > {
    const runtimeView = providedView ?? await this.readRuntimeAuthorityView();
    const { manifest, lockFile, preferences, collections } = runtimeView;
    if (this.isProjectedCard(runtimeView.state, sourceId)) {
      const scoped = manifestForScope(runtimeView.state, scope);
      const summary = this.workflowService.getSummaries(scoped, lockFile, undefined, collections, sourceId)
        .find(item => item.source.id === sourceId);
      if (summary) {
        const ids = new Set(summary.leafs.map(leaf => leaf.id));
        const deployments = lockFile.projections.filter(projection =>
          projection.projectId === (scope.kind === "project" ? scope.projectId : undefined) &&
          projection.status === "active" && ids.has(projection.leafId))
          .map(projection => this.deploymentSummaryFromProjection(projection));
        const routerSummary = (await new SkillRouterPlanner().plan({
          manifest, lockFile, preferences, adapters: this.createAdaptersForPreferences(preferences),
        })).summaries;
        return ok({ summary, source: summary.source, binding: summary.bindings, leafs: summary.leafs,
          deployments, routerSummary,
          ...(summary.virtualGroupMeta ? { virtualGroupSources: summary.virtualGroupMeta.sources } : {}),
          ...(summary.movedOutGroups ? { movedOutGroups: summary.movedOutGroups } : {}) });
      }
    }
    const source = manifest.sources.find((item) => item.id === sourceId);
    if (!source) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }

    const summary = this.workflowService.getSummaries(manifest, lockFile, undefined, collections).find((item) => item.source.id === sourceId);
    if (!summary) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Unable to inspect '${sourceId}' because no summary data was found.`,
      });
    }

    const binding = this.bindingToSummary(manifest.bindings[sourceId], lockFile.sources[sourceId]?.leafIds ?? []);
    const leafs = summary.leafs;
    const deployments = lockFile.projections
      .filter((deployment) => !deployment.projectId && deployment.sourceId === sourceId && deployment.status === "active")
      .map((deployment) => this.deploymentSummaryFromProjection(deployment));
    const routerSummary = (await new SkillRouterPlanner().plan({
      manifest,
      lockFile,
      preferences,
      adapters: this.createAdaptersForPreferences(preferences),
    })).summaries;

    if (scope.kind === "global") {
      return ok({ summary, source: this.manifestSourceToView(source), binding, leafs, deployments, routerSummary });
    }

    const initialDrafts: Record<string, DraftBinding> = {
      [sourceId]: this.draftFromBinding(sourceId, binding, lockFile),
    };
    const scopedDraft = this.resolveDraftForScope(sourceId, initialDrafts, preferences, scope);

    const scopedManifest = this.cloneAuthorityManifest(manifest);
    const prepared = this.prepareAuthorityManifestForDraft(scopedManifest, lockFile, sourceId, scopedDraft);
    if (!prepared.ok) {
      return fail(prepared.errors, prepared.warnings);
    }
    const scopedSource = prepared.data.manifest.sources.find((item) => item.id === sourceId) ?? source;
    const scopedSummary =
      this.workflowService.getSummaries(prepared.data.manifest, lockFile, undefined, collections).find((item) => item.source.id === sourceId)
      ?? summary;
    const scopedBinding = this.bindingToSummary(
      prepared.data.manifest.bindings[sourceId],
      lockFile.sources[sourceId]?.leafIds ?? [],
    );
    const scopedDeployments = scopedDraft.enabledTargets.length === 0
      ? []
      : await this.resolveScopedInspectDeployments(
        prepared.data.manifest,
        lockFile,
        sourceId,
        scope,
        scopedDraft.enabledTargets,
        preferences,
      );

    return ok({
      summary: scopedSummary,
      source: this.manifestSourceToView(scopedSource),
      binding: scopedBinding,
      leafs,
      deployments: scopedDeployments,
      routerSummary,
    });
  }

  private async inspectSourceEnrichmentImpl(
    sourceId: string,
  ): Promise<
    Result<{
      sourceMetadata: SourceMetadataResult;
      sourceSnapshot?: UnifiedSourceSnapshot;
    }>
  > {
    const localInspect = await this.inspectSource(sourceId);
    if (!localInspect.ok) {
      return fail(localInspect.errors, localInspect.warnings);
    }

    const { source, summary, leafs } = localInspect.data;
    if (source.kind === "virtual-group") return fail({ code: "NO_UPSTREAM", message: "Inspect the linked sources for upstream metadata." });
    const canonicalRepo = normalizeImportCanonicalRepo(source.locator)
      ?? (source.originLocator ? normalizeImportCanonicalRepo(source.originLocator) : undefined);
    const [sourceMetadata, sourceSnapshot] = await Promise.all([
      this.resolveSourceMetadata(source, summary.lock),
      canonicalRepo
        ? this.importDiscovery.resolveSource(canonicalRepo, {
            enrichSkillIds: leafs.map((leaf) => leaf.linkName),
          }).catch(() => undefined)
        : Promise.resolve(undefined),
    ]);

    return ok({ sourceMetadata, ...(sourceSnapshot ? { sourceSnapshot } : {}) });
  }

  private async inspectCollectionImpl(
    collectionId: string,
  ): Promise<Result<{ collection: SkillCollectionRecord; diagnostics: Diagnostic[] }>> {
    const state = await this.stateStore.readState();
    const collection = state.collections.collections[collectionId];
    if (!collection) {
      return fail({
        code: "COLLECTION_NOT_FOUND",
        message: `Collection '${collectionId}' is not registered.`,
      });
    }

    const diagnostics: Diagnostic[] = [];
    for (const member of collection.members) {
      const originLeaf = state.lockFile.leafInventory.find((leaf) =>
        leaf.sourceId === member.origin.sourceId && leaf.id === member.origin.leafId
      );
      if (!originLeaf) {
        diagnostics.push({
          code: "COLLECTION_ORIGIN_MISSING",
          message: `Collection origin '${member.origin.sourceId}:${member.origin.leafId}' is missing.`,
          retryable: false,
          details: {
            sourceId: member.origin.sourceId,
            leafId: member.origin.leafId,
            repoPath: member.origin.repoPath,
          },
        });
        continue;
      }

      const currentHash = await hashDirectory(
        originLeaf.absolutePath,
        { symlinkPolicy: "preserve-safe" },
      ).catch(() => undefined);
      if (!currentHash) {
        diagnostics.push({
          code: "COLLECTION_ORIGIN_UNAVAILABLE",
          message: `Collection origin '${member.origin.sourceId}:${member.origin.leafId}' is unavailable.`,
          retryable: true,
          details: {
            sourceId: member.origin.sourceId,
            leafId: member.origin.leafId,
            repoPath: member.origin.repoPath,
          },
        });
        continue;
      }

      if (currentHash !== member.origin.contentHashAtCapture) {
        diagnostics.push({
          code: "COLLECTION_ORIGIN_HASH_CHANGED",
          message: `Collection origin '${member.origin.sourceId}:${member.origin.leafId}' changed after capture.`,
          retryable: false,
          details: {
            sourceId: member.origin.sourceId,
            leafId: member.origin.leafId,
            repoPath: member.origin.repoPath,
            capturedHash: member.origin.contentHashAtCapture,
            currentHash,
          },
        });
      }
    }

    return ok({ collection, diagnostics });
  }

  private async listRecommendedImportGroupsImpl(): Promise<Result<{ groups: ImportGroupCandidate[] }>> {
    const manifest = await this.readManifestConsistently();
    const installedRepos = this.installedCanonicalRepos(manifest);
    const recommendations = await this.importDiscovery.resolveRecommendations([
      "seed",
      "official",
      "hot",
      "trending",
    ]);
    const groups = recommendations.groups
      .slice(0, 8)
      .map((canonicalRepo) =>
        this.buildImmediateImportGroupCandidate(recommendations.cachedSources, canonicalRepo, {
          installed: installedRepos.has(canonicalRepo),
        }),
      );

    this.prewarmImportPreviewSnapshots(groups, recommendations.cachedSources);

    return ok({ groups });
  }

  private async scanLocalImportGroupsImpl(
    localPath?: string,
    includeSecurityScan = false,
  ): Promise<Result<{ localScanGroups: LocalScanGroup[]; scanRevision: string }>> {
    try {
      const { manifest, lockFile, preferences } = await this.readRuntimeAuthorityView();
      const ignoredOccurrenceFingerprints = await this.readIgnoredLocalScanFingerprints();
      const availableTargets = new Set(await this.getAvailableTargets());
      const scanned = localPath
        ? await this.scanSingleLocalImportSkill(localPath, manifest, lockFile, preferences.customTargets)
        : await this.workspaceBootstrapService.scanUnmanagedLocalSkills(
          manifest,
          lockFile,
          undefined,
          {
            includeHashMatchedExternalCopies: true,
            ignoredOccurrenceFingerprints,
            customTargets: preferences.customTargets,
          },
        );
      let localScanGroups = await this.buildLocalScanGroups(
        scanned,
        manifest,
        lockFile,
        Boolean(localPath),
        availableTargets,
      );
      if (includeSecurityScan) {
        localScanGroups = await this.attachLocalSecurityScans(localScanGroups);
      }

      const sortedGroups = localScanGroups.sort((left, right) => left.title.localeCompare(right.title));
      const scanRevision = this.computeLocalScanRevision(sortedGroups, manifest, lockFile, ignoredOccurrenceFingerprints);
      const groupsWithRevision = sortedGroups.map((group) => ({ ...group, scanRevision }));

      return ok({
        localScanGroups: groupsWithRevision,
        scanRevision,
      });
    } catch (error) {
      return fail({
        code: "LOCAL_IMPORT_SCAN_FAILED",
        message: `Unable to scan local import groups: ${String(error)}`,
      });
    }
  }

  private computeLocalScanRevision(
    groups: LocalScanGroup[],
    manifest: ManifestFile,
    lockFile: LockFile,
    ignoredFingerprints: ReadonlySet<string>,
  ): string {
    const hash = crypto.createHash("sha256");
    const occurrenceFingerprints: string[] = [];
    for (const group of groups) {
      for (const skill of group.skills) {
        for (const variant of skill.variants) {
          for (const occ of variant.occurrences ?? []) {
            occurrenceFingerprints.push(`${group.id}\0${skill.id}\0${variant.id}\0${occ.fingerprint}`);
          }
        }
      }
    }
    occurrenceFingerprints.sort();
    for (const fp of occurrenceFingerprints) {
      hash.update(`${fp}\n`);
    }
    const ignoredSorted = [...ignoredFingerprints].sort();
    hash.update(`ignored:${ignoredSorted.join(",")}\n`);
    hash.update(`sources:${manifest.sources.map((s) => `${s.id}:${s.updatedAt}`).sort().join(",")}\n`);
    hash.update(`projections:${lockFile.projections.filter((p) => p.status === "active").map((p) => `${p.sourceId}:${p.leafId}:${p.target}:${p.targetPath}`).sort().join(",")}\n`);
    return `rev:${hash.digest("hex").slice(0, 24)}`;
  }

  private async attachLocalSecurityScans(groups: LocalScanGroup[]): Promise<LocalScanGroup[]> {
    const result: LocalScanGroup[] = [];
    for (const group of groups) {
      const skills: LocalScanGroup["skills"] = [];
      const groupSummaries: Array<{ key: string; summary: SecurityScanSummary }> = [];
      for (const skill of group.skills) {
        const variants: LocalScanSkillVariant[] = [];
        for (const variant of skill.variants) {
          let summary: SecurityScanSummary;
          try {
            const report = await this.securityScanner.scanSkillDirectory(variant.path);
            summary = this.securityScanner.summary(report);
          } catch {
            summary = {
              status: "failed",
              coverage: "partial",
              warningCount: 1,
              noteCount: 0,
              rootContentHash: variant.contentHash,
              scannerRevision: this.securityScanner.scannerRevision,
            };
          }
          variants.push({ ...variant, securityScan: summary });
          if (variant.importable) {
            groupSummaries.push({ key: `${variant.id}:${variant.contentHash}`, summary });
          }
        }
        skills.push({ ...skill, variants });
      }
      const aggregatedSecurityScan = this.aggregateSecuritySummaries(groupSummaries.map((item) => item.summary));
      const securityDigest = this.computeLocalScanSecurityDigest(groupSummaries);
      result.push({
        ...group,
        skills,
        ...(aggregatedSecurityScan ? { securityScan: aggregatedSecurityScan } : {}),
        ...(securityDigest ? { securityDigest } : {}),
      });
    }
    return result;
  }

  private async scanSingleLocalImportSkill(
    localPath: string,
    manifest: ManifestFile,
    lockFile: LockFile,
    customTargets?: PreferencesFile["customTargets"],
  ): Promise<LocalSkillScanResult[]> {
    const resolvedPath = await this.resolveLocalImportSkillPath(localPath);
    if (!resolvedPath) {
      throw new Error(`Local skill path must be a directory containing SKILL.md: ${localPath}`);
    }

    const unmanagedSkills = await this.workspaceBootstrapService.scanUnmanagedLocalSkills(
      manifest,
      lockFile,
      undefined,
      {
        includeHashMatchedExternalCopies: true,
        ...(customTargets ? { customTargets } : {}),
      },
    );
    const matchedUnmanagedSkill = unmanagedSkills.find((skill) => skill.path === resolvedPath);
    if (matchedUnmanagedSkill) {
      return [matchedUnmanagedSkill];
    }

    const metadata = await this.readLocalImportSkillMetadata(path.join(resolvedPath, "SKILL.md"));
    const displayName = path.basename(resolvedPath);
    const observedTargets = await this.detectLocalImportObservedTargets(resolvedPath);
    const contentHash = await hashDirectory(resolvedPath, { symlinkPolicy: "preserve-safe" });
    const lstat = await fs.lstat(resolvedPath).catch(() => undefined);
    const entryKind: "directory" | "symlink" = lstat?.isSymbolicLink() ? "symlink" : "directory";
    const linkText = entryKind === "symlink" ? await fs.readlink(resolvedPath).catch(() => undefined) : undefined;
    const fingerprint = computeLocalScanOccurrenceFingerprint({
      entryPath: resolvedPath,
      entryKind,
      ...(linkText !== undefined ? { linkText } : {}),
      contentHash,
    });
    const rootKind: "primary" | "compatibility" | "shared" =
      observedTargets[0]?.rootKind === "shared"
        ? "shared"
        : observedTargets[0]?.rootKind === "compatibility"
          ? "compatibility"
          : "primary";
    return [{
      candidateId: `candidate:${crypto.createHash("sha256").update(`${resolvedPath}\n${contentHash}`, "utf8").digest("hex")}`,
      path: resolvedPath,
      displayName,
      sourceId: deriveSourceId(resolvedPath),
      contentHash,
      importedFromTargets: observedTargets.map((target) => target.target),
      observedTargets,
      occurrences: [{
        occurrenceId: computeLocalScanOccurrenceId(fingerprint),
        entryPath: resolvedPath,
        realPath: resolvedPath,
        entryKind,
        ...(linkText !== undefined ? { linkText } : {}),
        contentHash,
        rootPath: observedTargets[0]?.rootPath ?? path.dirname(resolvedPath),
        rootKind,
        readerTargetIds: uniqueNonEmptyStrings(observedTargets.map((target) => target.target)),
        fingerprint,
      }],
      sharedRoots: [],
      suggestedTargetIds: [...new Set(observedTargets.map((target) => target.target))],
      title: metadata.title || displayName,
      description: metadata.description,
    }];
  }

  private async resolveLocalImportSkillPath(localPath: string): Promise<string | undefined> {
    const trimmed = this.stripImportLocatorQuotes(localPath.trim());
    if (!trimmed) {
      return undefined;
    }
    const expanded = trimmed.startsWith("~/")
      ? path.join(process.env.HOME ?? os.homedir(), trimmed.slice(2))
      : trimmed;
    const resolvedPath = path.resolve(expanded.startsWith("file://")
      ? decodeURIComponent(new URL(trimmed).pathname)
      : expanded);
    const stats = await fs.stat(resolvedPath).catch(() => undefined);
    if (!stats?.isDirectory()) {
      return undefined;
    }
    if (!(await pathExists(path.join(resolvedPath, "SKILL.md")))) {
      return undefined;
    }
    return await fs.realpath(resolvedPath).catch(() => resolvedPath);
  }

  private async detectLocalImportObservedTargets(skillPath: string): Promise<LocalSkillScanResult["observedTargets"]> {
    const observedTargets: LocalSkillScanResult["observedTargets"] = [];
    for (const target of TARGET_ORDER) {
      for (const rootPath of getTargetScanRoots(target).map((root) => path.resolve(root))) {
        const relative = path.relative(rootPath, skillPath);
        if (relative && !relative.startsWith("..") && !path.isAbsolute(relative)) {
          observedTargets.push({
            target,
            rootPath,
            targetPath: skillPath,
            rootKind: "write",
          });
        }
      }
    }
    return observedTargets;
  }

  private async readLocalImportSkillMetadata(
    skillFilePath: string,
  ): Promise<{ title: string; description: string }> {
    const content = (await fs.readFile(skillFilePath, "utf8")).replace(/\r\n?/g, "\n");
    const frontmatter = parseSkillFrontmatter(content);
    const title = frontmatter?.data.name?.trim() ?? "";
    const description = frontmatter?.data.description?.trim() ?? "";
    return { title, description };
  }

  private localScanPerSkillKey(skill: LocalSkillScanResult): string {
    const titleKey = (skill.title || skill.displayName).trim().toLowerCase();
    const dirKey = path.basename(skill.path).trim().toLowerCase();
    return `${titleKey}::${dirKey}`;
  }

  private async buildLocalScanGroups(
    scanned: LocalSkillScanResult[],
    manifest: ManifestFile,
    lockFile?: LockFile,
    explicitLocalPath = false,
    availableTargets?: ReadonlySet<DeploymentTargetId>,
  ): Promise<LocalScanGroup[]> {
    const agentsSkillLock = await readAgentsSkillLock();
    const homeDir = path.resolve(process.env.HOME ?? os.homedir());
    const agentsSkillsRoot = path.join(homeDir, ".agents", "skills");
    const realAgentsSkillsRoot = await fs.realpath(agentsSkillsRoot).catch(() => agentsSkillsRoot);

    type GroupBucket = {
      id: string;
      title: string;
      provenance?: LocalScanProvenance;
      commitStrategy?: LocalScanCommitStrategy;
      autoTag?: string;
      rootPath?: string;
      alreadyManagedGroup?: boolean;
      entries: Array<{
        skill: LocalSkillScanResult;
        matchKind?: "exact" | "name-drift";
        matchedSourceId?: string;
        matchedLeafId?: string;
        alreadyManaged: boolean;
      }>;
    };

    const buckets = new Map<string, GroupBucket>();
    let lazyCheckoutLeafIndex: Promise<Map<string, Array<{ sourceId: string; leafDir: string }>>> | undefined;
    const getCheckoutLeafIndex = () => {
      if (!lazyCheckoutLeafIndex) {
        lazyCheckoutLeafIndex = this.buildInstalledGitCheckoutLeafIndex(manifest, lockFile);
      }
      return lazyCheckoutLeafIndex;
    };
    const addToBucket = (
      bucketKey: string,
      meta: Omit<GroupBucket, "entries">,
      entry: GroupBucket["entries"][number],
    ) => {
      const existing = buckets.get(bucketKey);
      if (existing) {
        existing.entries.push(entry);
        return;
      }
      buckets.set(bucketKey, { ...meta, entries: [entry] });
    };

    for (const skill of scanned) {
      const alreadyManagedByLocator = this.isLocalScanAlreadyManagedByLocator(skill, manifest, lockFile);
      if (explicitLocalPath && alreadyManagedByLocator) {
        addToBucket(
          `managed:${skill.sourceId}`,
          {
            id: `local:${skill.sourceId}`,
            title: skill.title || skill.displayName,
            alreadyManagedGroup: true,
          },
          { skill, alreadyManaged: true },
        );
        continue;
      }

      // Step 2: L1 -> L2 -> L3 -> L4 -> L5 provenance matching
      const l1 = this.matchLocalScanInstalledSource(skill, manifest, lockFile);
      if (l1) {
        const installedSource = manifest.sources.find((source) => source.id === l1.matchedSourceId);
        const groupTitle = installedSource?.displayName ?? l1.matchedSourceId;
        const bucketKey = `l1:${l1.matchedSourceId}`;
        const groupId = `local:installed:${l1.matchedSourceId}`;
        const existingBucket = buckets.get(bucketKey);
        if (
          existingBucket
          && existingBucket.provenance?.tier === "L1-installed"
          && l1.matchKind === "name-drift"
        ) {
          existingBucket.provenance = {
            ...existingBucket.provenance,
            matchKind: "name-drift",
          };
        }
        addToBucket(
          bucketKey,
          {
            id: groupId,
            title: groupTitle,
            provenance: {
              tier: "L1-installed",
              matchedSourceId: l1.matchedSourceId,
              matchKind: l1.matchKind,
            },
            commitStrategy: "link-to-installed",
          },
          {
            skill,
            matchKind: l1.matchKind,
            matchedSourceId: l1.matchedSourceId,
            ...(l1.matchedLeafId ? { matchedLeafId: l1.matchedLeafId } : {}),
            alreadyManaged: false,
          },
        );
        continue;
      }

      // L2: Trusted Installer Metadata (~/.agents/.skill-lock.json v3, .clawhub/origin.json, plugin roots, host-app)
      const l2 = await this.matchLocalScanInstallerMetadata(
        skill,
        agentsSkillLock,
        agentsSkillsRoot,
        realAgentsSkillsRoot,
      );
      if (l2) {
        const existingInstalledFromL2 = this.findInstalledGitSourceByCanonicalRepo(
          manifest,
          lockFile,
          l2.provenance.upstreamLocator,
          l2.provenance.label,
        );
        if (existingInstalledFromL2) {
          const bucketKey = `l1:${existingInstalledFromL2.id}`;
          const existingBucket = buckets.get(bucketKey);
          if (existingBucket && existingBucket.provenance?.tier === "L1-installed") {
            existingBucket.provenance = {
              ...existingBucket.provenance,
              matchKind: "name-drift",
            };
          }
          addToBucket(
            bucketKey,
            {
              id: `local:installed:${existingInstalledFromL2.id}`,
              title: existingInstalledFromL2.displayName || existingInstalledFromL2.id,
              provenance: {
                tier: "L1-installed",
                matchedSourceId: existingInstalledFromL2.id,
                matchKind: "name-drift",
              },
              commitStrategy: "link-to-installed",
            },
            {
              skill,
              matchKind: "name-drift",
              matchedSourceId: existingInstalledFromL2.id,
              alreadyManaged: false,
            },
          );
          continue;
        }
        addToBucket(
          l2.bucketKey,
          {
            id: l2.id,
            title: l2.title,
            provenance: l2.provenance,
            commitStrategy: "group-source",
            ...(l2.rootPath ? { rootPath: l2.rootPath } : {}),
          },
          { skill, alreadyManaged: false },
        );
        continue;
      }

      // L3: Physical Path / Shared Git Repo Root (excluding shared agent roots; supports .git worktree files)
      const l3 = await detectGitRepoRootProvenance(skill.path, { homeDir });
      if (l3) {
        const existingInstalledFromL3 = this.findInstalledGitSourceByCanonicalRepo(
          manifest,
          lockFile,
          l3.remoteUrl,
        );
        if (existingInstalledFromL3) {
          const bucketKey = `l1:${existingInstalledFromL3.id}`;
          const existingBucket = buckets.get(bucketKey);
          if (existingBucket && existingBucket.provenance?.tier === "L1-installed") {
            existingBucket.provenance = {
              ...existingBucket.provenance,
              matchKind: "name-drift",
            };
          }
          addToBucket(
            bucketKey,
            {
              id: `local:installed:${existingInstalledFromL3.id}`,
              title: existingInstalledFromL3.displayName || existingInstalledFromL3.id,
              provenance: {
                tier: "L1-installed",
                matchedSourceId: existingInstalledFromL3.id,
                matchKind: "name-drift",
              },
              commitStrategy: "link-to-installed",
            },
            {
              skill,
              matchKind: "name-drift",
              matchedSourceId: existingInstalledFromL3.id,
              alreadyManaged: false,
            },
          );
          continue;
        }
        const repoTitle = path.basename(l3.repoRoot) || deriveDisplayName(l3.repoRoot);
        addToBucket(
          `l3-git:${l3.repoRoot}`,
          {
            id: `local:git:${deriveSourceId(l3.repoRoot)}`,
            title: repoTitle,
            provenance: {
              tier: "L3-git-root",
              repoRoot: l3.repoRoot,
              ...(l3.remoteUrl ? { remoteUrl: l3.remoteUrl } : {}),
            },
            commitStrategy: "group-source",
            rootPath: l3.repoRoot,
          },
          { skill, alreadyManaged: false },
        );
        continue;
      }

      // L4: SKILL.md frontmatter repository/homepage or README.md upstream Git URL
      const docSkillNames = [skill.title, skill.displayName, path.basename(skill.path)]
        .filter((value): value is string => Boolean(value?.trim()));
      const l4 = await detectSkillDocGitIdentity(skill.path, docSkillNames);
      if (l4) {
        const existingInstalled = this.findInstalledGitSourceByCanonicalRepo(
          manifest,
          lockFile,
          l4.identity.canonicalRepo,
        );
        if (existingInstalled) {
          const bucketKey = `l1:${existingInstalled.id}`;
          const existingBucket = buckets.get(bucketKey);
          if (existingBucket && existingBucket.provenance?.tier === "L1-installed") {
            existingBucket.provenance = {
              ...existingBucket.provenance,
              matchKind: "name-drift",
            };
          }
          addToBucket(
            bucketKey,
            {
              id: `local:installed:${existingInstalled.id}`,
              title: existingInstalled.displayName || existingInstalled.id,
              provenance: {
                tier: "L1-installed",
                matchedSourceId: existingInstalled.id,
                matchKind: "name-drift",
              },
              commitStrategy: "link-to-installed",
            },
            {
              skill,
              matchKind: "name-drift",
              matchedSourceId: existingInstalled.id,
              alreadyManaged: false,
            },
          );
          continue;
        }
        const canonicalLower = l4.identity.canonicalRepo.toLowerCase();
        addToBucket(
          `l4-doc-git:${canonicalLower}`,
          {
            id: `local:doc-git:${slugify(l4.identity.canonicalRepo) || deriveSourceId(l4.identity.canonicalRepo)}`,
            title: l4.identity.canonicalRepo,
            provenance: {
              tier: "L2-installer",
              label: l4.identity.canonicalRepo,
              upstreamLocator: l4.identity.gitLocator,
              installerKind: "skill-doc-url",
            },
            commitStrategy: "group-source",
          },
          { skill, alreadyManaged: false },
        );
        continue;
      }

      // L4.5: Lazy monorepo checkout fallback — if an already-installed Git checkout on disk
      // contains this skill (e.g. monorepo `libs/*/skills/` not yet in cached lockFile), match it to that Group.
      if (lockFile) {
        const checkoutMatch = await this.matchSkillAgainstCheckoutIndex(skill, await getCheckoutLeafIndex());
        if (checkoutMatch) {
          const installedSource = manifest.sources.find((source) => source.id === checkoutMatch.matchedSourceId);
          const groupTitle = installedSource?.displayName ?? checkoutMatch.matchedSourceId;
          const bucketKey = `l1:${checkoutMatch.matchedSourceId}`;
          const existingBucket = buckets.get(bucketKey);
          if (
            existingBucket
            && existingBucket.provenance?.tier === "L1-installed"
            && checkoutMatch.matchKind === "name-drift"
          ) {
            existingBucket.provenance = {
              ...existingBucket.provenance,
              matchKind: "name-drift",
            };
          }
          addToBucket(
            bucketKey,
            {
              id: `local:installed:${checkoutMatch.matchedSourceId}`,
              title: groupTitle,
              provenance: {
                tier: "L1-installed",
                matchedSourceId: checkoutMatch.matchedSourceId,
                matchKind: checkoutMatch.matchKind,
              },
              commitStrategy: "link-to-installed",
            },
            {
              skill,
              matchKind: checkoutMatch.matchKind,
              matchedSourceId: checkoutMatch.matchedSourceId,
              alreadyManaged: false,
            },
          );
          continue;
        }
      }

      // L5: Remaining ungrouped local skills — each independent skill gets its own card
      // (identical copies across agent roots were already merged into one entry by contentHash).
      const skillTitle = skill.title || skill.displayName || path.basename(skill.path);
      const skillSlug = slugify(skillTitle) || deriveSourceId(skill.path);
      addToBucket(
        `l5-skill:${skillSlug}`,
        {
          id: `local:skill:${skillSlug}`,
          title: skillTitle,
          provenance: { tier: "L5-unsorted" },
          commitStrategy: "individual-sources-with-tag",
        },
        { skill, alreadyManaged: false },
      );
    }

    // Pass 2: Corroborate remaining L5-unsorted skills against Git repo buckets already discovered
    // in this scan (e.g., `cua-sandboxes`, `cua-spaces`, `cua-volume`, `gui-automation`, `supercomputer`
    // merging into `trycua/cua` when `cua-driver` established the `trycua/cua` bucket).
    await this.corroborateUnsortedBucketsWithDiscoveredGitRepos(buckets);

    return [...buckets.values()].map((bucket) => this.finalizeLocalScanGroup(bucket, availableTargets, manifest));
  }

  private async corroborateUnsortedBucketsWithDiscoveredGitRepos(
    buckets: Map<string, {
      id: string;
      title: string;
      provenance?: LocalScanProvenance;
      commitStrategy?: LocalScanCommitStrategy;
      autoTag?: string;
      rootPath?: string;
      alreadyManagedGroup?: boolean;
      entries: Array<{
        skill: LocalSkillScanResult;
        matchKind?: "exact" | "name-drift";
        matchedSourceId?: string;
        alreadyManaged: boolean;
      }>;
    }>,
  ): Promise<void> {
    type DiscoveredGitBucket = {
      bucketKey: string;
      ownerLower: string;
      repoLower: string;
      parentRootSignature: string;
      parentRootCount: number;
    };

    const escapeRegex = (value: string) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const parentRootsForEntries = (
      entries: Array<{ skill: LocalSkillScanResult }>,
    ): { signature: string; count: number } => {
      const roots = [...new Set(entries.map((entry) => path.dirname(path.resolve(entry.skill.path))))].sort();
      return { signature: roots.join("\n"), count: roots.length };
    };

    const gitBuckets: DiscoveredGitBucket[] = [];
    for (const [bucketKey, bucket] of buckets.entries()) {
      if (bucketKey.startsWith("l5-skill:") || bucketKey.startsWith("managed:")) continue;
      let rawLocator: string | undefined;
      if (bucket.provenance?.tier === "L2-installer") {
        rawLocator = bucket.provenance.upstreamLocator ?? bucket.provenance.label;
      } else if (bucket.provenance?.tier === "L3-git-root") {
        rawLocator = bucket.provenance.remoteUrl;
      }
      const identity = normalizeGitRepoIdentity(rawLocator);
      if (!identity) continue;
      const rootInfo = parentRootsForEntries(bucket.entries);
      gitBuckets.push({
        bucketKey,
        ownerLower: identity.owner.toLowerCase(),
        repoLower: identity.repo.toLowerCase(),
        parentRootSignature: rootInfo.signature,
        parentRootCount: rootInfo.count,
      });
    }

    if (gitBuckets.length === 0) {
      return;
    }

    const l5Keys = [...buckets.keys()].filter((key) => key.startsWith("l5-skill:"));
    for (const l5Key of l5Keys) {
      const l5Bucket = buckets.get(l5Key);
      if (!l5Bucket || l5Bucket.entries.length === 0) continue;
      const representative = l5Bucket.entries[0]!.skill;
      const skillSlug = slugify(representative.title || representative.displayName || path.basename(representative.path));
      const l5RootInfo = parentRootsForEntries(l5Bucket.entries);

      const skillDocText = await fs
        .readFile(path.join(representative.path, "SKILL.md"), "utf8")
        .then((raw) => raw.slice(0, 8192).toLowerCase())
        .catch(() => "");

      const matchedGitKeys: string[] = [];
      for (const gitBucket of gitBuckets) {
        const repo = gitBucket.repoLower;
        const owner = gitBucket.ownerLower;

        const prefixMatch = repo.length >= 3 && skillSlug.startsWith(`${repo}-`);
        const ownerPathMatch = owner.length >= 3 && skillDocText.includes(`${owner}/`);
        const brandDomainRegex = new RegExp(
          `https?://(?:www\\.)?(?:${[repo, owner].filter((token) => token.length >= 3).map(escapeRegex).join("|")})\\.(?:ai|dev|io|com|org|sh)(?:[/"'\\s)]|$)`,
          "i",
        );
        const brandDomainMatch = (repo.length >= 3 || owner.length >= 3) && brandDomainRegex.test(skillDocText);
        const sharedMultiRootWithBrandWord =
          repo.length >= 3
          && l5RootInfo.count >= 2
          && l5RootInfo.signature === gitBucket.parentRootSignature
          && new RegExp(`\\b${escapeRegex(repo)}\\b`, "i").test(skillDocText);

        if (prefixMatch || ownerPathMatch || brandDomainMatch || sharedMultiRootWithBrandWord) {
          matchedGitKeys.push(gitBucket.bucketKey);
        }
      }

      if (matchedGitKeys.length === 1) {
        const targetBucket = buckets.get(matchedGitKeys[0]!);
        if (targetBucket) {
          targetBucket.entries.push(...l5Bucket.entries);
          buckets.delete(l5Key);
        }
      }
    }
  }

  private findInstalledGitSourceByCanonicalRepo(
    manifest: ManifestFile,
    lockFile: LockFile | undefined,
    ...rawCandidates: Array<string | undefined>
  ): SourceManifestRecord | undefined {
    for (const raw of rawCandidates) {
      const identity = normalizeGitRepoIdentity(raw);
      if (!identity) continue;
      const canonicalLower = identity.canonicalRepo.toLowerCase();
      const matched = manifest.sources.find((source) => {
        if (source.kind !== "git" || source.ownership === "external") return false;
        if (lockFile?.sources[source.id]?.ownership === "external") return false;
        const sourceIdentity = normalizeGitRepoIdentity(source.locator)
          ?? normalizeGitRepoIdentity(source.canonicalLocator);
        return sourceIdentity?.canonicalRepo.toLowerCase() === canonicalLower;
      });
      if (matched) return matched;
    }
    return undefined;
  }

  private async resolveInstalledOverlapMatch(
    skill: LocalSkillScanResult,
    manifest: ManifestFile,
    lockFile: LockFile,
  ): Promise<{ matchedSourceId: string; matchKind: "exact" | "name-drift" } | undefined> {
    const l1 = this.matchLocalScanInstalledSource(skill, manifest, lockFile);
    if (l1) return l1;

    const agentsSkillLock = await readAgentsSkillLock();
    const homeDir = path.resolve(process.env.HOME ?? os.homedir());
    const agentsSkillsRoot = path.join(homeDir, ".agents", "skills");
    const realAgentsSkillsRoot = await fs.realpath(agentsSkillsRoot).catch(() => agentsSkillsRoot);

    const l2 = await this.matchLocalScanInstallerMetadata(
      skill,
      agentsSkillLock,
      agentsSkillsRoot,
      realAgentsSkillsRoot,
    );
    if (l2) {
      const matched = this.findInstalledGitSourceByCanonicalRepo(
        manifest,
        lockFile,
        l2.provenance.upstreamLocator,
        l2.provenance.label,
      );
      if (matched) return { matchedSourceId: matched.id, matchKind: "name-drift" };
    }

    const l3 = await detectGitRepoRootProvenance(skill.path, { homeDir });
    if (l3) {
      const matched = this.findInstalledGitSourceByCanonicalRepo(manifest, lockFile, l3.remoteUrl);
      if (matched) return { matchedSourceId: matched.id, matchKind: "name-drift" };
    }

    const docSkillNames = [skill.title, skill.displayName, path.basename(skill.path)]
      .filter((value): value is string => Boolean(value?.trim()));
    const l4 = await detectSkillDocGitIdentity(skill.path, docSkillNames);
    if (l4) {
      const matched = this.findInstalledGitSourceByCanonicalRepo(
        manifest,
        lockFile,
        l4.identity.canonicalRepo,
      );
      if (matched) return { matchedSourceId: matched.id, matchKind: "name-drift" };
    }

    const checkoutIndex = await this.buildInstalledGitCheckoutLeafIndex(manifest, lockFile);
    return this.matchSkillAgainstCheckoutIndex(skill, checkoutIndex);
  }

  private async buildInstalledGitCheckoutLeafIndex(
    manifest: ManifestFile,
    lockFile: LockFile | undefined,
  ): Promise<Map<string, Array<{ sourceId: string; leafDir: string }>>> {
    const byDirName = new Map<string, Array<{ sourceId: string; leafDir: string }>>();
    if (!lockFile) {
      return byDirName;
    }

    const eligibleSources = manifest.sources.filter((source) => {
      if (source.kind !== "git" || source.ownership === "external") return false;
      const lock = lockFile.sources[source.id];
      return Boolean(lock && lock.ownership !== "external" && lock.localPath);
    });

    await Promise.all(
      eligibleSources.map(async (source) => {
        const localPath = lockFile.sources[source.id]!.localPath;
        if (!(await pathExists(localPath))) return;
        const skillFiles = await this.inventoryService
          .findSkillFilePaths(localPath, source.requestedPath)
          .catch(() => [] as string[]);
        for (const skillFilePath of skillFiles) {
          const leafDir = path.dirname(skillFilePath);
          const dirName = (
            path.resolve(leafDir) === path.resolve(localPath)
              ? (source.displayName || source.id)
              : path.basename(leafDir)
          ).trim().toLowerCase();
          if (!dirName) continue;
          const entries = byDirName.get(dirName) ?? [];
          entries.push({ sourceId: source.id, leafDir });
          byDirName.set(dirName, entries);
        }
      }),
    );

    return byDirName;
  }

  private async matchSkillAgainstCheckoutIndex(
    skill: LocalSkillScanResult,
    byDirName: Map<string, Array<{ sourceId: string; leafDir: string }>>,
  ): Promise<{ matchedSourceId: string; matchKind: "exact" | "name-drift" } | undefined> {
    const matchedBySource = new Map<string, string[]>();
    for (const candidateName of [skill.displayName, skill.title, path.basename(skill.path)]) {
      const normalized = candidateName?.trim().toLowerCase();
      if (!normalized) continue;
      for (const entry of byDirName.get(normalized) ?? []) {
        const dirs = matchedBySource.get(entry.sourceId) ?? [];
        if (!dirs.includes(entry.leafDir)) {
          dirs.push(entry.leafDir);
        }
        matchedBySource.set(entry.sourceId, dirs);
      }
    }

    if (matchedBySource.size !== 1) {
      return undefined;
    }

    const firstEntry = matchedBySource.entries().next().value;
    if (!firstEntry) {
      return undefined;
    }
    const [matchedSourceId, leafDirs] = firstEntry;
    if (skill.contentHash) {
      for (const leafDir of leafDirs) {
        const leafHash = await hashDirectory(leafDir, { symlinkPolicy: "preserve-safe" }).catch(() => undefined);
        if (leafHash === skill.contentHash) {
          return { matchedSourceId, matchKind: "exact" };
        }
      }
    }
    return { matchedSourceId, matchKind: "name-drift" };
  }

  private matchLocalScanInstalledSource(
    skill: LocalSkillScanResult,
    manifest: ManifestFile,
    lockFile?: LockFile,
  ): { matchedSourceId: string; matchKind: "exact" | "name-drift"; matchedLeafId?: string } | undefined {
    const exactMatches = new Set<string>(skill.matchedInstalledSourceIds ?? []);
    const nameMatches = new Set<string>(skill.matchedInstalledByNameSourceIds ?? []);
    const exactLeafIdsBySource = new Map<string, Set<string>>();
    const nameLeafIdsBySource = new Map<string, Set<string>>();

    if (lockFile) {
      const eligibleSourceIds = new Set(
        manifest.sources
          .filter((source) =>
            source.kind !== "collection"
            && source.ownership !== "external"
            && lockFile.sources[source.id]?.ownership !== "external",
          )
          .map((source) => source.id),
      );
      const skillNames = new Set(
        [skill.displayName, skill.title]
          .filter((value): value is string => Boolean(value?.trim()))
          .map((value) => value.trim().toLowerCase()),
      );
      for (const source of Object.values(lockFile.sources)) {
        if (!eligibleSourceIds.has(source.sourceId)) continue;
        if (skill.contentHash && source.contentHash === skill.contentHash) {
          exactMatches.add(source.sourceId);
        }
      }
      for (const leaf of lockFile.leafInventory ?? []) {
        if (!leaf.valid || !eligibleSourceIds.has(leaf.sourceId)) continue;
        if (skill.contentHash && leaf.contentHash === skill.contentHash) {
          exactMatches.add(leaf.sourceId);
          const set = exactLeafIdsBySource.get(leaf.sourceId) ?? new Set<string>();
          set.add(leaf.id);
          exactLeafIdsBySource.set(leaf.sourceId, set);
          continue;
        }
        const leafNames = [leaf.linkName, leaf.name, leaf.title]
          .filter((value): value is string => Boolean(value?.trim()))
          .map((value) => value.trim().toLowerCase());
        if (leafNames.some((leafName) => skillNames.has(leafName))) {
          nameMatches.add(leaf.sourceId);
          const set = nameLeafIdsBySource.get(leaf.sourceId) ?? new Set<string>();
          set.add(leaf.id);
          nameLeafIdsBySource.set(leaf.sourceId, set);
        }
      }
    }

    if (exactMatches.size === 1) {
      const matchedSourceId = [...exactMatches][0]!;
      const leafIds = exactLeafIdsBySource.get(matchedSourceId);
      const matchedLeafId = leafIds && leafIds.size === 1 ? [...leafIds][0] : undefined;
      return { matchedSourceId, matchKind: "exact", ...(matchedLeafId ? { matchedLeafId } : {}) };
    }
    if (exactMatches.size > 1) {
      // Ambiguous exact match across multiple installed groups -> fall through for disambiguation.
      return undefined;
    }

    const driftOnlyMatches = [...nameMatches].filter((sourceId) => !exactMatches.has(sourceId));
    if (driftOnlyMatches.length === 1) {
      const matchedSourceId = driftOnlyMatches[0]!;
      const leafIds = nameLeafIdsBySource.get(matchedSourceId);
      const matchedLeafId = leafIds && leafIds.size === 1 ? [...leafIds][0] : undefined;
      return { matchedSourceId, matchKind: "name-drift", ...(matchedLeafId ? { matchedLeafId } : {}) };
    }
    return undefined;
  }

  private async matchLocalScanInstallerMetadata(
    skill: LocalSkillScanResult,
    agentsSkillLock: Awaited<ReturnType<typeof readAgentsSkillLock>>,
    agentsSkillsRoot: string,
    realAgentsSkillsRoot: string,
  ): Promise<{
    bucketKey: string;
    id: string;
    title: string;
    provenance: Extract<LocalScanProvenance, { tier: "L2-installer" }>;
    rootPath?: string;
  } | undefined> {
    // 1. ~/.agents/.skill-lock.json (v3 format; never compare skillFolderHash with SkillFlow contentHash)
    if (agentsSkillLock) {
      const underAgentsRoot = isPathInside(agentsSkillsRoot, skill.path)
        || isPathInside(realAgentsSkillsRoot, skill.path)
        || skill.observedTargets.some((observed) =>
          isPathInside(agentsSkillsRoot, observed.targetPath)
          || isPathInside(realAgentsSkillsRoot, observed.targetPath),
        );
      if (underAgentsRoot || skill.observedTargets.length > 0) {
        const lookupKeys = [
          path.basename(skill.path),
          skill.displayName,
          skill.title,
        ].filter((value): value is string => Boolean(value?.trim()));
        for (const key of lookupKeys) {
          const entry = agentsSkillLock.skills[key];
          if (entry?.source) {
            const upstreamLocator = entry.sourceUrl || entry.source;
            return {
              bucketKey: `l2-agents-lock:${entry.source.toLowerCase()}`,
              id: `local:installer:${slugify(entry.source) || deriveSourceId(entry.source)}`,
              title: entry.source,
              provenance: {
                tier: "L2-installer",
                label: entry.source,
                ...(upstreamLocator ? { upstreamLocator } : {}),
                installerKind: "agents-skill-lock",
              },
            };
          }
        }
      }
    }

    // 2. .clawhub/origin.json
    const clawhub = await readClawHubOriginMetadata(skill.path);
    if (clawhub) {
      return {
        bucketKey: `l2-clawhub:${clawhub.slug.toLowerCase()}`,
        id: `local:installer:clawhub-${slugify(clawhub.slug) || deriveSourceId(clawhub.slug)}`,
        title: clawhub.label,
        provenance: {
          tier: "L2-installer",
          label: clawhub.label,
          upstreamLocator: clawhub.upstreamLocator,
          installerKind: "clawhub",
        },
      };
    }

    // 3. Known third-party plugin roots (/.cursor/extensions/, /.claude/plugins/)
    const candidatePaths = [
      skill.path,
      ...skill.observedTargets.map((observed) => observed.targetPath),
    ];
    const pluginRoot = detectPluginRootProvenance(candidatePaths);
    if (pluginRoot) {
      return {
        bucketKey: `l2-${pluginRoot.groupKey}`,
        id: `local:installer:${slugify(pluginRoot.label) || deriveSourceId(pluginRoot.pluginRoot)}`,
        title: pluginRoot.label,
        provenance: {
          tier: "L2-installer",
          label: pluginRoot.label,
          installerKind: "plugin-root",
        },
        rootPath: pluginRoot.pluginRoot,
      };
    }

    // 4. Host macOS application bundles (/Applications/<App>.app/...)
    const hostApp = detectHostAppProvenance(candidatePaths);
    if (hostApp) {
      return {
        bucketKey: `l2-${hostApp.groupKey}`,
        id: `local:app:${slugify(hostApp.appName) || deriveSourceId(hostApp.appRoot)}`,
        title: hostApp.appName,
        provenance: {
          tier: "L2-installer",
          label: hostApp.label,
          installerKind: "host-app",
        },
        rootPath: hostApp.appRoot,
      };
    }

    return undefined;
  }

  private finalizeLocalScanGroup(
    bucket: {
      id: string;
      title: string;
      provenance?: LocalScanProvenance;
      commitStrategy?: LocalScanCommitStrategy;
      autoTag?: string;
      rootPath?: string;
      alreadyManagedGroup?: boolean;
      entries: Array<{
        skill: LocalSkillScanResult;
        matchKind?: "exact" | "name-drift";
        matchedSourceId?: string;
        matchedLeafId?: string;
        alreadyManaged: boolean;
      }>;
    },
    availableTargets?: ReadonlySet<DeploymentTargetId>,
    manifest?: ManifestFile,
  ): LocalScanGroup {
    // Step 3-4: Group variants PER SKILL so multiple distinct skills in one group
    // are NEVER misclassified as version-conflict.
    const entriesBySkillKey = new Map<string, typeof bucket.entries>();
    for (const entry of bucket.entries) {
      const key = this.localScanPerSkillKey(entry.skill);
      const list = entriesBySkillKey.get(key) ?? [];
      list.push(entry);
      entriesBySkillKey.set(key, list);
    }

    const skills: LocalScanSkill[] = [];
    for (const skillEntries of entriesBySkillKey.values()) {
      const firstEntry = skillEntries[0]!;
      const first = firstEntry.skill;
      const skillId = first.displayName;
      const allManaged = skillEntries.every((entry) => entry.alreadyManaged);
      const distinctHashes = new Set(skillEntries.map((entry) => entry.skill.contentHash));
      const skillStatus: LocalScanGroupStatus = allManaged
        ? "already-managed"
        : distinctHashes.size > 1
          ? "version-conflict"
          : "local-only";
      const isNameDrift = skillEntries.some((entry) => entry.matchKind === "name-drift");
      const matchedSourceId = firstEntry.matchedSourceId;
      const matchedLeafId = firstEntry.matchedLeafId;
      const matchKind = isNameDrift ? "name-drift" : firstEntry.matchKind;

      const variantsByHash = new Map<string, LocalScanSkillVariant>();
      for (const entry of skillEntries) {
        const entryOccurrences = entry.skill.occurrences ?? [];
        const existing = variantsByHash.get(entry.skill.contentHash);
        if (existing) {
          const mergedByOccId = new Map<string, LocalScanOccurrence>();
          for (const occ of [...(existing.occurrences ?? []), ...entryOccurrences]) {
            const prev = mergedByOccId.get(occ.occurrenceId);
            if (prev) {
              mergedByOccId.set(occ.occurrenceId, {
                ...prev,
                readerTargetIds: uniqueNonEmptyStrings([...prev.readerTargetIds, ...occ.readerTargetIds]),
              });
            } else {
              mergedByOccId.set(occ.occurrenceId, occ);
            }
          }
          variantsByHash.set(entry.skill.contentHash, {
            ...existing,
            importable: existing.importable || !entry.alreadyManaged,
            occurrences: [...mergedByOccId.values()],
          });
          continue;
        }
        variantsByHash.set(entry.skill.contentHash, {
          id: `${skillId}:${entry.skill.contentHash}`,
          candidateId: entry.skill.candidateId,
          ...(entry.matchKind ? { matchKind: entry.matchKind } : {}),
          ...(entry.matchedSourceId ? { matchedSourceId: entry.matchedSourceId } : {}),
          ...(entry.matchedLeafId ? { matchedLeafId: entry.matchedLeafId } : {}),
          path: entry.skill.path,
          contentHash: entry.skill.contentHash,
          selectedByDefault: false,
          importable: !entry.alreadyManaged,
          occurrences: [...entryOccurrences],
        });
      }
      const variants = [...variantsByHash.values()];
      if (
        variants.length === 1
        && variants[0]?.importable
        && skillStatus !== "version-conflict"
        && !isNameDrift
      ) {
        variants[0] = { ...variants[0]!, selectedByDefault: true };
      }

      skills.push({
        id: skillId,
        title: first.title || first.displayName,
        status: skillStatus,
        variants,
        selectionRequired: skillStatus === "version-conflict" || isNameDrift,
        ...(matchedSourceId ? { matchedSourceId } : {}),
        ...(matchedLeafId ? { matchedLeafId } : {}),
        ...(matchKind ? { matchKind } : {}),
        candidateIds: uniqueNonEmptyStrings(skillEntries.map((entry) => entry.skill.candidateId)),
      });
    }

    skills.sort((left, right) => left.title.localeCompare(right.title));

    const groupStatus: LocalScanGroupStatus = skills.every((skill) => skill.status === "already-managed")
      ? "already-managed"
      : skills.some((skill) => skill.status === "version-conflict")
        ? "version-conflict"
        : "local-only";

    const sourcePaths = new Map<string, LocalScanSourcePath>();
    for (const entry of bucket.entries) {
      const occurrences = entry.skill.occurrences ?? [];
      const key = `${entry.skill.path}:${entry.skill.contentHash}`;
      const existing = sourcePaths.get(key);
      const rawTargets = occurrences.length > 0
        ? uniqueNonEmptyStrings(occurrences.flatMap((occ) => occ.readerTargetIds))
        : entry.skill.importedFromTargets;
      const filteredTargets = availableTargets
        ? rawTargets.filter((t) => availableTargets.has(t))
        : rawTargets;
      const effectiveTargets = filteredTargets.length > 0 ? filteredTargets : rawTargets;
      if (existing) {
        const mergedTargets = uniqueNonEmptyStrings([...(existing.targets ?? []), ...effectiveTargets]);
        sourcePaths.set(key, {
          ...existing,
          ...(mergedTargets[0] ? { target: mergedTargets[0] } : {}),
          ...(mergedTargets.length > 0 ? { targets: mergedTargets } : {}),
          alreadyManaged: existing.alreadyManaged && entry.alreadyManaged,
        });
      } else {
        const firstOcc = occurrences[0];
        sourcePaths.set(key, {
          path: entry.skill.path,
          ...(firstOcc ? { entryPath: firstOcc.entryPath, entryKind: firstOcc.entryKind, rootKind: firstOcc.rootKind } : {}),
          kind: this.localScanSourceKind(entry.skill),
          ...(effectiveTargets[0] ? { target: effectiveTargets[0] } : {}),
          ...(effectiveTargets.length > 0 ? { targets: effectiveTargets } : {}),
          contentHash: entry.skill.contentHash,
          alreadyManaged: entry.alreadyManaged,
        });
      }
    }

    const importChoices = this.buildLocalScanImportChoicesForGroup(
      bucket,
      skills,
      groupStatus,
      availableTargets,
      manifest,
    );

    return {
      id: bucket.id,
      title: bucket.title,
      status: groupStatus,
      sourcePaths: [...sourcePaths.values()],
      skills,
      importChoices,
      ...(bucket.provenance ? { provenance: bucket.provenance } : {}),
      ...(bucket.commitStrategy ? { commitStrategy: bucket.commitStrategy } : {}),
      ...(bucket.autoTag ? { autoTag: bucket.autoTag } : {}),
    };
  }

  private buildLocalScanImportChoicesForGroup(
    bucket: {
      id: string;
      rootPath?: string;
      provenance?: LocalScanProvenance;
      entries: Array<{ skill: LocalSkillScanResult; matchedSourceId?: string }>;
    },
    skills: LocalScanSkill[],
    status: LocalScanGroupStatus,
    availableTargets?: ReadonlySet<DeploymentTargetId>,
    manifest?: ManifestFile,
  ): LocalScanImportChoice[] {
    if (status === "already-managed") return [];
    const filterTargets = (targets: DeploymentTargetId[]): DeploymentTargetId[] => {
      const unique = uniqueNonEmptyStrings(targets);
      if (!availableTargets || availableTargets.size === 0) return unique;
      return unique.filter((target) => availableTargets.has(target));
    };
    const installedOverlapTargets: DeploymentTargetId[] = (() => {
      if (bucket.provenance?.tier !== "L1-installed" || !manifest) return [];
      const installedBinding = manifest.bindings[bucket.provenance.matchedSourceId];
      if (!installedBinding) return [];
      return filterTargets(bindingTargets(installedBinding));
    })();
    if (status === "version-conflict") {
      return skills.flatMap(({ id, variants }) => variants.flatMap(variant => {
        if (!variant.importable) return [];
        const copies = bucket.entries.filter(({ skill }) =>
          skill.contentHash === variant.contentHash && (skill.path === variant.path || skill.displayName === id));
        const picked = copies.find(({ skill }) => skill.path === variant.path)!.skill;
        return [{
          scanId: picked.candidateId,
          sourceChoiceId: variant.id,
          sourcePath: picked.path,
          rootPath: bucket.rootPath ?? picked.path,
          contentHash: picked.contentHash,
          variant: "single-source" as const,
          detectedSkills: [this.localScanDetectedSkill(picked)],
          selectedSkills: this.importSkillSelectionsForRepoPaths([picked.displayName]),
          enabledTargets: filterTargets(copies.flatMap(({ skill }) => skill.importedFromTargets)),
        }];
      }));
    }
    const representativeBySkillKey = new Map<string, LocalSkillScanResult>();
    const primaryTargets = new Set<DeploymentTargetId>();
    const allObservedTargets = new Set<DeploymentTargetId>();
    for (const entry of bucket.entries) {
      const key = this.localScanPerSkillKey(entry.skill);
      if (!representativeBySkillKey.has(key)) {
        representativeBySkillKey.set(key, entry.skill);
      }
      for (const occ of entry.skill.occurrences ?? []) {
        for (const target of occ.readerTargetIds) {
          allObservedTargets.add(target);
          if (occ.rootKind === "primary") {
            primaryTargets.add(target);
          }
        }
      }
      for (const target of entry.skill.importedFromTargets) {
        allObservedTargets.add(target);
      }
    }
    const uniqueSkills = [...representativeBySkillKey.values()];
    const first = uniqueSkills[0];
    const rootPath = bucket.rootPath ?? first?.path ?? "";
    const hasSelectionRequired = skills.some((skill) => skill.selectionRequired);
    const defaultEnabledTargets = installedOverlapTargets.length > 0
      ? installedOverlapTargets
      : filterTargets(
          primaryTargets.size > 0 ? [...primaryTargets] : [...allObservedTargets],
        );

    return [{
      scanId: first?.sourceId ?? bucket.id,
      sourceChoiceId: "local",
      rootPath,
      sourcePath: rootPath,
      variant: uniqueSkills.length > 1 ? "multi-source" : "single-source",
      detectedSkills: uniqueSkills.map((skill) => this.localScanDetectedSkill(skill)),
      selectedSkills: hasSelectionRequired
        ? []
        : this.importSkillSelectionsForRepoPaths(
            uniqueSkills.map((skill) => skill.displayName),
          ),
      enabledTargets: defaultEnabledTargets,
    }];
  }

  private isLocalScanAlreadyManagedByLocator(
    skill: LocalSkillScanResult,
    manifest: ManifestFile,
    lockFile?: LockFile,
  ): boolean {
    const resolvedSkillPath = path.resolve(skill.path);
    if (
      manifest.sources.some(
        (source) => source.kind === "local" && path.resolve(expandHomePath(source.locator)) === resolvedSkillPath,
      )
    ) {
      return true;
    }
    if (lockFile) {
      for (const source of Object.values(lockFile.sources)) {
        if (path.resolve(source.localPath) === resolvedSkillPath) {
          return true;
        }
      }
    }
    return false;
  }

  private localScanSourceKind(skill: LocalSkillScanResult): "target-agent" | "manual" {
    return skill.observedTargets.length > 0 ? "target-agent" : "manual";
  }

  private localScanSourcePath(skill: LocalSkillScanResult, alreadyManaged: boolean) {
    return {
      path: skill.path,
      kind: this.localScanSourceKind(skill),
      ...(skill.importedFromTargets[0] ? { target: skill.importedFromTargets[0] } : {}),
      contentHash: skill.contentHash,
      alreadyManaged,
    };
  }

  private localScanDetectedSkill(skill: LocalSkillScanResult) {
    return {
      leafId: skill.sourceId,
      sourcePath: skill.path,
      skillFilePath: path.join(skill.path, "SKILL.md"),
      relativePath: skill.displayName,
      displayName: skill.title || skill.displayName,
      contentHash: skill.contentHash,
      selector: {
        kind: "repoPath" as const,
        path: skill.displayName,
      },
    };
  }

  private importSkillSelectionsForRepoPaths(paths: string[]): RuntimeImportSkillSelection[] {
    return [...new Set(paths)].map((path) => ({
      uiId: path,
      selector: {
        kind: "repoPath" as const,
        path,
      },
    }));
  }

  private async searchImportGroupsImpl(
    query: string,
  ): Promise<Result<{ groups: ImportGroupCandidate[]; exact: boolean }>> {
    try {
      const normalizedQuery = query.trim();
      if (!normalizedQuery) {
        const recommended = await this.listRecommendedImportGroupsImpl();
        if (!recommended.ok) {
          return fail(recommended.errors, recommended.warnings);
        }
        return ok({ groups: recommended.data.groups, exact: false }, recommended.warnings);
      }

      const manifest = await this.readManifestConsistently();
      const installedRepos = this.installedCanonicalRepos(manifest);
      const directCandidate = await this.buildDirectImportGroupCandidate(
        normalizedQuery,
        manifest,
      );
      if (directCandidate) {
        return ok({
          groups: [directCandidate],
          exact: true,
        });
      }
      const exactLocator = this.importSourcePolicy.parseGitHubLocator(normalizedQuery);
      const exactRepo = exactLocator?.canonicalRepo;
      if (exactRepo) {
        const matchedSkillNames = this.importSourcePolicy.matchedSkillNames(exactLocator);
        const matchedSkills = matchedSkillNames.map((skillName) => ({
          skillId: skillName,
          title: skillName,
        }));
        try {
          const snapshot = await this.importDiscovery.resolveSource(exactRepo, {
            includeSkillDetails: false,
            refreshTrustInBackground: false,
          });
          const candidate = buildImportGroupCandidate({
            canonicalRepo: exactRepo,
            locator: exactLocator.originalLocator,
            installed: installedRepos.has(exactRepo),
            snapshot,
            ...(matchedSkills.length ? { matchedSkills } : {}),
          });
          return ok({
            groups: [{
              ...candidate,
              aliases: [exactLocator.originalLocator, ...candidate.aliases]
                .filter((value, index, values) => values.indexOf(value) === index),
            }],
            exact: true,
          });
        } catch (error) {
          const exactCandidate = this.buildImmediateImportGroupCandidate({}, exactRepo, {
            installed: installedRepos.has(exactRepo),
            ...(matchedSkills.length ? { matchedSkills } : {}),
          });
          const resolvedExactCandidate = exactLocator.originalLocator !== exactRepo
            ? {
                ...exactCandidate,
                locator: exactLocator.originalLocator,
                aliases: [exactLocator.originalLocator, ...exactCandidate.aliases]
                  .filter((value, index, values) => values.indexOf(value) === index),
              }
            : exactCandidate;

          if (
            resolvedExactCandidate.enrichState.status === "ready" ||
            resolvedExactCandidate.enrichState.status === "failed" &&
              resolvedExactCandidate.enrichState.reasonCode !== "provider_data_unavailable"
          ) {
            return ok({ groups: [resolvedExactCandidate], exact: true });
          }

          return ok({
            groups: [
              {
                ...resolvedExactCandidate,
                enrichState: {
                  status: "failed",
                  reasonCode: this.inferImportReasonCode(error),
                  retryable: this.importFailureRetryable(error),
                },
              },
            ],
            exact: true,
          });
        }
      }

      const importCache = await this.store.readImportDataCache();
      const searchSnapshot = await this.importDiscovery.resolveSearch(normalizedQuery);
      const grouped = groupSkillsDirectorySearchHits(searchSnapshot.hits).slice(0, 8);
      const groups = grouped.map((group) =>
        this.buildImmediateImportGroupCandidate(importCache.repos, group.canonicalRepo, {
          installed: installedRepos.has(group.canonicalRepo),
          matchedSkills: group.matchedSkills,
        }),
      );

      return ok({
        groups,
        exact: false,
      });
    } catch (error) {
      return fail({
        code: "IMPORT_SEARCH_FAILED",
        message: `Unable to search import groups: ${String(error)}`,
      });
    }
  }

  private resolveRequestedLocalMode(
    localPath: string,
    requestedMode?: LocalSourceMode | "auto",
  ): LocalSourceMode | undefined {
    if (requestedMode === "auto") {
      return recommendLocalMode(localPath);
    }
    return requestedMode;
  }

  private async prepareImportSourceImpl(
    locator: string,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportPreparationResult>> {
    const githubLocator = this.importSourcePolicy.parseGitHubLocator(locator);
    if (githubLocator) {
      return this.importPreparationService.prepareImportSource(githubLocator.locator, {
        project: false,
        ...(githubLocator.requestedPath ? { path: githubLocator.requestedPath } : {}),
      });
    }

    const directLocator = await this.importSourcePolicy.resolveDirectLocator(locator);
    const effectiveLocator = directLocator ?? locator.trim();
    const isLocalPath = path.isAbsolute(effectiveLocator) && await pathExists(effectiveLocator);
    const resolvedLocalMode = isLocalPath
      ? this.resolveRequestedLocalMode(effectiveLocator, options?.localMode)
      : undefined;

    if (isLocalPath && resolvedLocalMode === "live") {
      return this.prepareLiveLocalImportSource(effectiveLocator);
    }

    return this.importPreparationService.prepareImportSource(effectiveLocator, {
      project: false,
      ...(resolvedLocalMode ? { localMode: resolvedLocalMode } : {}),
    });
  }

  private async prepareLiveLocalImportSource(
    localPath: string,
  ): Promise<Result<ImportPreparationResult>> {
    const state = await this.stateStore.readState();
    const customTargetRoots = state.preferences.customTargets.map((target) => target.globalPath);
    const validated = await validateLiveLocalPath(
      localPath,
      this.stateStore.rootPath,
      customTargetRoots,
    );
    if (!validated.ok) {
      return ok({
        status: "failed",
        reasonCode: validated.code,
        retryable: false,
      }, [{ code: validated.code, message: validated.message }]);
    }

    const prepared = await this.sourceCheckoutService.prepareSourceCheckout(validated.realPath, {
      options: { localMode: "live" },
      existingSources: state.manifest.sources.map((source) => ({
        id: source.id,
        locator: source.locator,
        displayName: source.displayName,
        ...(source.kind === "local" ? { kind: "local" as const } : {}),
      })),
    });
    if (!prepared.ok) {
      return ok({
        status: "failed",
        reasonCode: prepared.errors[0]?.code ?? "LOCAL_IMPORT_FAILED",
        retryable: true,
      }, prepared.warnings);
    }

    let securityScanSummary: ImportPreparationResult extends { securityScan?: infer S } ? S : never;
    const warnings: Warning[] = [...prepared.warnings];
    try {
      const report = await this.securityScanner.scanSkillDirectory(validated.realPath);
      const summary = this.securityScanner.summary(report);
      securityScanSummary = summary as typeof securityScanSummary;
      if (summary.warningCount > 0 || summary.coverage === "partial") {
        warnings.push({
          code: "IMPORT_SECURITY_SCAN_WARNING",
          message: `Security scan found ${summary.warningCount} warning(s) with ${summary.coverage} coverage.`,
        });
      }
    } catch (error) {
      securityScanSummary = {
        status: "failed",
        coverage: "partial",
        warningCount: 1,
        noteCount: 0,
        rootContentHash: "unavailable",
        scannerRevision: this.securityScanner.scannerRevision,
      } as typeof securityScanSummary;
      warnings.push({
        code: "IMPORT_SECURITY_SCAN_FAILED",
        message: `Security scan could not complete: ${String(error)}`,
      });
    }

    const preparationId = `prep-${crypto.randomUUID()}`;
    const now = Date.now();
    const preparedAt = new Date(now).toISOString();
    const expiresAt = new Date(now + 24 * 60 * 60 * 1000).toISOString();
    const cacheKey = `${validated.realPath}#localMode=live`;
    await this.importPreparationCacheStore.writeImportPreparationRecord({
      id: preparationId,
      cacheKey,
      locator: validated.realPath,
      canonicalRepo: validated.realPath,
      sourceKind: "local",
      localMode: "live",
      ...(prepared.data.duplicateLeafs?.length ? { duplicateLeafs: prepared.data.duplicateLeafs } : {}),
      checkoutPath: validated.realPath,
      sourceId: prepared.data.sourceId,
      displayName: prepared.data.displayName,
      status: "ready",
      preparedAt,
      expiresAt,
      ...(securityScanSummary ? { securityScan: securityScanSummary } : {}),
    });

    return ok({
      status: "ready",
      preparationId,
      localMode: "live",
      ...(prepared.data.duplicateLeafs?.length ? { duplicateLeafs: prepared.data.duplicateLeafs } : {}),
      locator: validated.realPath,
      canonicalRepo: validated.realPath,
      preparedAt,
      expiresAt,
      ...(securityScanSummary ? { securityScan: securityScanSummary } : {}),
    }, warnings);
  }

  private async commitPreparedImportSourceImpl(
    preparationId: string,
    draft?: ImportDraft,
    canonicalRepo?: string,
    localSkillPath?: string,
    scope: ProjectScope = { kind: "global" },
    acknowledgeSecurityWarnings = false,
    localMode?: LocalSourceMode,
  ): Promise<Result<ImportSourceResult>> {
    return this.sourceLifecycle.commitPreparedImportSource(
      preparationId,
      draft,
      canonicalRepo,
      localSkillPath,
      scope,
      acknowledgeSecurityWarnings,
      localMode,
    );
  }

  private async previewImportSourceImpl(
    locator: string,
    includeSecurityScan = false,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportPreviewResult>> {
    void includeSecurityScan;
    await this.stateStore.init();
    const githubLocator = this.importSourcePolicy.parseGitHubLocator(locator);
    const canonicalRepo = githubLocator?.canonicalRepo;
    if (!canonicalRepo) {
      const localPreview = await this.previewDirectImportSource(locator, options);
      if (localPreview) {
        return localPreview;
      }

      return ok({
        status: "failed",
        reasonCode: "provider_not_supported",
        retryable: false,
      });
    }

    if (githubLocator.requestedPath) {
      const githubPreview = await this.previewGitHubImportSource(canonicalRepo, {
        requestedPath: githubLocator.requestedPath,
      });
      if (githubPreview) {
        return githubPreview;
      }
    }

    try {
      const snapshot = await this.importDiscovery.resolvePreviewSource(canonicalRepo);
      const availableTargets = await this.getAvailableTargets();
      const snapshotSkills = githubLocator.skillSelector
        ? this.filterImportSnapshotSkills(snapshot.skills, githubLocator.skillSelector, canonicalRepo)
        : snapshot.skills;
      if (githubLocator.skillSelector && snapshotSkills.length === 0) {
        const githubPreview = await this.previewGitHubImportSource(canonicalRepo, {
          skillSelector: githubLocator.skillSelector,
        });
        if (githubPreview) {
          return githubPreview;
        }
      }
      const sourceSelectionKey = `${canonicalRepo}#.`;
      const selectedSkills = snapshotSkills.map((skill) => {
        const selector = normalizeImportRepoPathSelector(skill.skillId);
        return {
          uiId: this.importPreviewUiId(sourceSelectionKey, selector.path),
          selector,
        };
      });
      return ok({
        status: "ready",
        version: 2,
        locator: githubLocator.locator,
        canonicalRepo,
        snapshot,
        selectedSkills,
        enabledTargets: [],
        skills: snapshotSkills.map((skill, index) => {
          const selection = selectedSkills[index]!;
          return {
            providerSkillId: skill.skillId,
            uiId: selection.uiId,
            title: skill.title,
            selector: selection.selector,
            origin: {
              provider: "github" as const,
              providerSkillId: skill.skillId,
              repoPath: selection.selector.path,
            },
            diagnostics: [],
            selectorAliases: [...new Set([skill.skillId, selection.selector.path])],
          };
        }),
        targets: availableTargets.map((target) => ({
          id: target,
          selectedByDefault: false,
        })),
      });
    } catch (error) {
      const githubPreview = await this.previewGitHubImportSource(canonicalRepo, {
        ...(githubLocator.skillSelector ? { skillSelector: githubLocator.skillSelector } : {}),
      });
      if (githubPreview) {
        return githubPreview;
      }

      return ok({
        status: "failed",
        reasonCode: this.inferImportReasonCode(error),
        retryable: this.importFailureRetryable(error),
      });
    }
  }

  private async attachPreparedSecurityScan(
    locator: string,
    result: Result<ImportPreviewResult>,
    includeSecurityScan: boolean,
  ): Promise<Result<ImportPreviewResult>> {
    if (!includeSecurityScan || !result.ok) {
      return result;
    }
    const preview = result.data;
    if (preview.status !== "ready" || preview.securityScan) return result;
    const normalizedLocator = locator.trim();
    const cache = await this.importPreparationCacheStore.readImportPreparationCache().catch(() => undefined);
    const preparation = cache
      ? Object.values(cache.records)
        .filter((record) => record.status === "ready" && (
          record.locator === normalizedLocator
          || record.canonicalRepo === preview.canonicalRepo
        ))
        .sort((left, right) => Date.parse(right.preparedAt) - Date.parse(left.preparedAt))[0]
      : undefined;
    if (!preparation?.securityScan) return result;
    return ok({ ...preview, securityScan: preparation.securityScan }, result.warnings);
  }

  private async importSourceImpl(
    locator: string,
    draft?: ImportDraft,
    scope: ProjectScope = { kind: "global" },
    acknowledgeSecurityWarnings = false,
    requestedLocalMode?: LocalSourceMode | "auto",
  ): Promise<Result<ImportSourceResult>> {
    const githubLocator = this.importSourcePolicy.parseGitHubLocator(locator);
    const normalizedLocator = githubLocator?.locator ?? locator.trim();
    const localSkillPath = githubLocator
      ? undefined
      : await this.resolveLocalImportSkillPath(normalizedLocator);
    const directLocator = githubLocator
      ? undefined
      : await this.importSourcePolicy.resolveDirectLocator(normalizedLocator);
    const isLocalPath = Boolean(directLocator && path.isAbsolute(directLocator) && await pathExists(directLocator));
    const resolvedLocalMode = isLocalPath
      ? this.resolveRequestedLocalMode(directLocator!, requestedLocalMode)
      : undefined;

    const preparation = isLocalPath && resolvedLocalMode === "live"
      ? await this.prepareLiveLocalImportSource(directLocator!)
      : await this.importPreparationService.prepareImportSource(normalizedLocator, {
        project: false,
        ...(githubLocator?.requestedPath ? { path: githubLocator.requestedPath } : {}),
        ...(resolvedLocalMode ? { localMode: resolvedLocalMode } : {}),
      });
    const importDraft = draft ?? (githubLocator?.skillSelector
      ? {
          selectedSkills: [{
            uiId: this.importPreviewUiId(
              `${githubLocator.canonicalRepo}#${githubLocator.requestedPath ?? "."}`,
              normalizeImportRepoPathSelector(githubLocator.skillSelector).path,
            ),
            selector: normalizeImportRepoPathSelector(githubLocator.skillSelector),
          }],
          enabledTargets: [],
        }
      : undefined);
    const canonicalRepo = githubLocator?.canonicalRepo ?? normalizeImportCanonicalRepo(normalizedLocator);
    if (!preparation.ok) {
      return ok({
        status: "failed",
        reasonCode: preparation.errors[0]?.code ?? "IMPORT_PREPARE_FAILED",
        retryable: true,
      }, preparation.warnings);
    }

    if (preparation.data.status === "failed") {
      return ok({
        status: "failed",
        reasonCode: preparation.data.reasonCode,
        retryable: preparation.data.retryable,
      }, preparation.warnings);
    }

    if (preparation.data.status !== "ready") {
      return ok({
        status: "failed",
        reasonCode: `IMPORT_PREPARATION_${preparation.data.status.toUpperCase()}`,
        retryable: true,
      }, preparation.warnings);
    }

    return this.commitPreparedImportSourceImpl(
      preparation.data.preparationId,
      importDraft,
      canonicalRepo,
      resolvedLocalMode === "live" ? undefined : localSkillPath,
      scope,
      acknowledgeSecurityWarnings,
      resolvedLocalMode,
    );
  }

  private async replaceLocalImportWithManagedSymlink(
    localSkillPath: string | undefined,
    sourceId: string,
    transaction?: OperationRecoveryTransaction,
  ): Promise<void> {
    if (!localSkillPath) {
      return;
    }
    const targetOwnership = await this.resolveLocalImportTargetOwnership(localSkillPath);
    if (!targetOwnership) {
      return;
    }
    const { lockFile } = await this.readRuntimeAuthorityView();
    const source = lockFile.sources[sourceId];
    if (!source?.localPath) {
      return;
    }
    const sourceLeafs = lockFile.leafInventory.filter(
      (leaf) => leaf.sourceId === sourceId && leaf.valid,
    );
    const localName = path.basename(localSkillPath).trim().toLowerCase();
    const matchedLeaf = sourceLeafs.length === 1
      ? sourceLeafs[0]
      : sourceLeafs.find((leaf) =>
        leaf.linkName.trim().toLowerCase() === localName
        || (leaf.name ?? "").trim().toLowerCase() === localName,
      );
    const linkTargetPath = matchedLeaf?.absolutePath ?? source.localPath;
    if (transaction) {
      await transaction.prepareManagedSymlinkMutation(
        localSkillPath,
        linkTargetPath,
        { sourceId, target: targetOwnership.target },
      );
    }
    await createSymlink(linkTargetPath, localSkillPath);
  }

  private async resolveLocalImportTargetOwnership(
    localSkillPath: string,
  ): Promise<{ target: DeploymentTargetId; rootPath: string; rootKind: "primary" | "compatibility" | "shared" } | undefined> {
    const { preferences } = await this.stateStore.readState();
    const detectedRoots = await Promise.all(
      this.createAdaptersForPreferences(preferences).map(async (adapter) => {
        const detection = await adapter.detect();
        return { target: adapter.target, rootPath: path.resolve(detection.rootPath), rootKind: "primary" as const };
      }),
    );
    const rootTargetCounts = new Map<string, Set<DeploymentTargetId>>();
    const allScanCandidates: Array<{ target: DeploymentTargetId; rootPath: string; isCompat: boolean }> = [];
    for (const target of TARGET_ORDER) {
      const compatRoots = new Set(
        TARGET_DEFINITIONS[target].compatReadRootCandidates.map((item) => path.resolve(item)),
      );
      for (const rootPath of getTargetScanRoots(target).map((item) => path.resolve(item))) {
        const set = rootTargetCounts.get(rootPath) ?? new Set<DeploymentTargetId>();
        set.add(target);
        rootTargetCounts.set(rootPath, set);
        allScanCandidates.push({ target, rootPath, isCompat: compatRoots.has(rootPath) });
      }
    }
    for (const custom of preferences.customTargets ?? []) {
      if (!custom.globalPath?.trim()) continue;
      const rootPath = path.resolve(expandHomePath(custom.globalPath));
      const set = rootTargetCounts.get(rootPath) ?? new Set<DeploymentTargetId>();
      set.add(custom.id);
      rootTargetCounts.set(rootPath, set);
      allScanCandidates.push({ target: custom.id, rootPath, isCompat: false });
    }
    const candidates: Array<{ target: DeploymentTargetId; rootPath: string; rootKind: "primary" | "compatibility" | "shared" }> = [
      ...detectedRoots,
      ...allScanCandidates.map((entry) => ({
        target: entry.target,
        rootPath: entry.rootPath,
        rootKind: ((rootTargetCounts.get(entry.rootPath)?.size ?? 0) > 1
          ? "shared"
          : entry.isCompat
            ? "compatibility"
            : "primary") as "primary" | "compatibility" | "shared",
      })),
    ];
    const resolvedInput = path.resolve(localSkillPath);
    for (const candidate of candidates) {
      const root = candidate.rootPath;
      if (path.dirname(resolvedInput) === root) {
        return candidate;
      }
      const resolvedRoot = await fs.realpath(root).catch(() => root);
      const resolvedParent = await fs.realpath(path.dirname(resolvedInput)).catch(() => path.dirname(resolvedInput));
      if (resolvedParent === resolvedRoot) {
        return candidate;
      }
    }
    return undefined;
  }

  private async resolveSourceMetadata(
    source: RuntimeManifestView["sources"][number],
    lock: WorkflowSummary["lock"],
  ): Promise<SourceMetadataResult> {
    const cachedEntry = (await this.store.readSourceMetadataCache())[source.id];
    if (cachedEntry) {
      if (!isSourceMetadataCacheExpired(cachedEntry)) {
        return sourceMetadataCacheEntryToResult(cachedEntry);
      }

      this.refreshSourceMetadataInBackground(source, lock, cachedEntry.provider);
      return sourceMetadataCacheEntryToResult(cachedEntry);
    }

    const metadataSource = this.sourceSummaryToMetadataSource(source);
    return this.refreshSourceMetadata(metadataSource, lock, inferSourceMetadataProvider(metadataSource));
  }

  private refreshSourceMetadataInBackground(
    source: RuntimeManifestView["sources"][number],
    lock: WorkflowSummary["lock"],
    providerHint?: SourceMetadataResult["provider"],
  ): void {
    if (source.kind === "virtual-group" || this.metadataRefreshesBySourceId.has(source.id)) {
      return;
    }

    const refresh = this.refreshSourceMetadata(this.sourceSummaryToMetadataSource(source), lock, providerHint)
      .then(() => undefined)
      .catch(() => undefined)
      .finally(() => {
        this.metadataRefreshesBySourceId.delete(source.id);
      });

    this.metadataRefreshesBySourceId.set(source.id, refresh);
  }

  private async refreshSourceMetadata(
    source: SourceManifestRecord,
    lock: WorkflowSummary["lock"],
    providerHint?: SourceMetadataResult["provider"],
  ): Promise<SourceMetadataResult> {
    try {
      const sourceMetadata = await fetchFreshSourceMetadata(source, lock, providerHint);
      await this.store.writeSourceMetadataEntry(
        sourceMetadataResultToCacheEntry({
          sourceId: source.id,
          result: sourceMetadata,
          checkedAt: new Date().toISOString(),
          expiresAt: new Date(Date.now() + SOURCE_METADATA_CACHE_TTL_MS).toISOString(),
        }),
      );
      return sourceMetadata;
    } catch (error) {
      const failedMetadata = buildFailedSourceMetadataResult(providerHint, error);
      await this.store.writeSourceMetadataEntry(
        sourceMetadataResultToCacheEntry({
          sourceId: source.id,
          result: failedMetadata,
          checkedAt: new Date().toISOString(),
          expiresAt: new Date(Date.now() + SOURCE_METADATA_CACHE_TTL_MS).toISOString(),
        }),
      );
      return failedMetadata;
    }
  }

  private sourceSummaryToMetadataSource(source: SourceSummaryRecord): SourceManifestRecord {
    if (source.kind === "virtual-group") throw new Error("Virtual groups have no upstream metadata.");
    return {
      id: source.id,
      kind: source.kind,
      locator: source.locator,
      canonicalLocator: source.originLocator ?? source.locator,
      displayName: source.displayName,
      enabled: true,
      createdAt: source.addedAt,
      updatedAt: source.addedAt,
      ...(source.requestedPath ? { requestedPath: source.requestedPath } : {}),
      ...(source.originRequestedPath ? { originRequestedPath: source.originRequestedPath } : {}),
    };
  }

  private installedCanonicalRepos(manifest: RuntimeManifestView | ManifestFile): Set<string> {
    return new Set(
      manifest.sources.flatMap((source) => {
        const canonicalRepo = normalizeImportCanonicalRepo(source.locator)
          ?? ("originLocator" in source && source.originLocator
            ? normalizeImportCanonicalRepo(source.originLocator)
            : "canonicalLocator" in source
              ? normalizeImportCanonicalRepo(source.canonicalLocator)
              : undefined);
        return canonicalRepo ? [canonicalRepo] : [];
      }),
    );
  }

  private buildImmediateImportGroupCandidate(
    cachedSources: ImportDataCache["repos"],
    canonicalRepo: string,
    options: {
      installed: boolean;
      matchedSkills?: Array<{
        skillId: string;
        title: string;
        installs?: number;
      }>;
    },
  ): ImportGroupCandidate {
    const normalizedRepo = normalizeImportCanonicalRepo(canonicalRepo) ?? canonicalRepo;
    const cachedRepo = cachedSources[normalizedRepo];
    const cachedSnapshot = cachedRepo?.data;

    if (cachedSnapshot) {
      return buildImportGroupCandidate({
        canonicalRepo: normalizedRepo,
        installed: options.installed,
        snapshot: cachedSnapshot,
        ...(options.matchedSkills ? { matchedSkills: options.matchedSkills } : {}),
      });
    }

    return {
      id: normalizedRepo,
      provider: "skills",
      locator: normalizedRepo,
      canonicalRepo: normalizedRepo,
      aliases: buildImportGroupCandidate({
        canonicalRepo: normalizedRepo,
        installed: options.installed,
      }).aliases,
      title: normalizedRepo.split("/")[1] ?? normalizedRepo,
      installed: options.installed,
      ...(options.matchedSkills?.length ? { matchedSkillNames: options.matchedSkills.map((skill) => skill.title) } : {}),
      ...(options.matchedSkills?.length ? { matchedSkills: options.matchedSkills } : {}),
      enrichState: { status: "loading" },
    };
  }

  private prewarmImportPreviewSnapshots(
    groups: ImportGroupCandidate[],
    cachedSources: ImportDataCache["repos"],
  ): void {
    let started = 0;
    for (const group of groups) {
      if (group.provider !== "skills" || group.installed) {
        continue;
      }
      const normalizedRepo = normalizeImportCanonicalRepo(group.canonicalRepo) ?? group.canonicalRepo;
      const cached = cachedSources[normalizedRepo];
      const cachedSnapshot = cached?.data;
      if (cached && cachedSnapshot && !isImportDataCacheExpired(cached)) {
        continue;
      }
      this.refreshImportSourceSnapshotInBackground(normalizedRepo);
      started += 1;
      if (started >= SkillFlowApp.importPreviewPrewarmLimit) {
        break;
      }
    }
  }

  private async buildDirectImportGroupCandidate(
    locator: string,
    manifest: ManifestFile,
  ): Promise<ImportGroupCandidate | null> {
    const resolvedLocator = await this.importSourcePolicy.resolveDirectLocator(locator);
    if (!resolvedLocator) {
      return null;
    }

    const aliases = [
      locator.trim(),
      resolvedLocator,
      path.isAbsolute(resolvedLocator) ? `file://${resolvedLocator}` : undefined,
    ].filter((value): value is string => Boolean(value))
      .filter((value, index, values) => values.indexOf(value) === index);

    return {
      id: resolvedLocator,
      provider: "skills",
      locator: resolvedLocator,
      canonicalRepo: resolvedLocator,
      aliases,
      title: parseHostedGitRepo(resolvedLocator)?.repo ?? deriveDisplayName(resolvedLocator),
      installed: this.isDirectImportLocatorInstalled(manifest, resolvedLocator),
      summary: `Import from ${resolvedLocator}`,
      enrichState: { status: "idle" },
    };
  }

  private isDirectImportLocatorInstalled(manifest: RuntimeManifestView | ManifestFile, locator: string): boolean {
    if (locator.startsWith("clawhub:")) {
      const sourceId = deriveSourceId(locator);
      return manifest.sources.some((source) => source.id === sourceId);
    }

    if (path.isAbsolute(locator)) {
      return manifest.sources.some(
        (source) => source.kind === "local" && path.resolve(source.locator) === locator,
      );
    }

    return manifest.sources.some((source) => source.locator === locator);
  }

  private refreshImportRecommendationFeedInBackground(feedId: ImportRecommendationFeedId): void {
    void this.importDiscovery.refreshRecommendation(feedId).catch(() => undefined);
  }

  private async previewDirectImportSource(
    locator: string,
    options?: { localMode?: LocalSourceMode | "auto" },
  ): Promise<Result<ImportPreviewResult> | null> {
    const resolvedLocator = await this.importSourcePolicy.resolveDirectLocator(locator);
    if (!resolvedLocator) {
      return null;
    }

    const isLocalPath = path.isAbsolute(resolvedLocator) && await pathExists(resolvedLocator);
    const resolvedLocalMode = isLocalPath
      ? this.resolveRequestedLocalMode(resolvedLocator, options?.localMode)
      : undefined;
    const preview = isLocalPath
      ? await this.sourceCheckoutService.previewSource(resolvedLocator, {
          localMode: resolvedLocalMode ?? "copy",
        })
      : await this.sourceCheckoutService.previewSource(resolvedLocator);
    if (!preview.ok) {
      return ok({
        status: "failed",
        reasonCode: this.inferImportReasonCode(preview.errors[0]),
        retryable: this.importFailureRetryable(preview.errors[0]),
      }, preview.warnings);
    }

    const availableTargets = await this.getAvailableTargets();

    const result = this.buildDirectImportPreviewResult(resolvedLocator, preview.data, availableTargets);
    if (result.status === "ready" && isLocalPath) {
      result.localMode = resolvedLocalMode ?? "copy";
      result.availability = "available";
    }
    return ok(result, preview.warnings);
  }

  private async previewGitHubImportSource(
    canonicalRepo: string,
    options: {
      requestedPath?: string;
      skillSelector?: string;
    } = {},
  ): Promise<Result<ImportPreviewResult> | null> {
    const normalizedRepo = normalizeImportCanonicalRepo(canonicalRepo);
    if (!normalizedRepo) {
      return null;
    }

    const locator = `https://github.com/${normalizedRepo}.git`;
    const preview = await this.sourceCheckoutService.previewSource(
      locator,
      options.requestedPath ? { path: options.requestedPath } : {},
    );
    if (!preview.ok) {
      return ok({
        status: "failed",
        reasonCode: this.inferImportReasonCode(preview.errors[0]),
        retryable: this.importFailureRetryable(preview.errors[0]),
      }, preview.warnings);
    }

    const availableTargets = await this.getAvailableTargets();
    return ok(
      this.buildDirectImportPreviewResult(
        locator,
        preview.data,
        availableTargets,
        normalizedRepo,
        {
          ...(options.requestedPath ? { requestedPath: options.requestedPath } : {}),
          ...(options.skillSelector ? { skillSelectors: [options.skillSelector] } : {}),
        },
      ),
      preview.warnings,
    );
  }

  private buildDirectImportPreviewResult(
    locator: string,
    preview: SourcePreview & { duplicateLeafs?: DuplicateLeafRecord[] },
    availableTargets: DeploymentTargetId[],
    canonicalRepo = locator,
    options: {
      requestedPath?: string;
      skillSelectors?: string[];
    } = {},
  ): ImportPreviewResult {
    const leafs = this.filterPreviewLeafs(preview.leafs, canonicalRepo, options);
    if (!leafs) {
      return {
        status: "failed",
        reasonCode: "provider_data_unavailable",
        retryable: false,
      };
    }

    const sourceSelectionKey = `${canonicalRepo}#${options.requestedPath ?? "."}`;
    const provider = this.importPreviewOriginProvider(locator, canonicalRepo);
    const skills = leafs.map((leaf) => {
      const id = leaf.relativePath === "." ? leaf.name ?? leaf.linkName : leaf.relativePath;
      const selector = normalizeImportRepoPathSelector(leaf.relativePath);
      const selectorPath = selector.path;
      return {
        providerSkillId: id,
        uiId: this.importPreviewUiId(sourceSelectionKey, selectorPath),
        title: leaf.title,
        ...(leaf.contentHash ? { contentHash: leaf.contentHash } : {}),
        selector,
        origin: {
          provider,
          providerSkillId: id,
          repoPath: selectorPath,
        },
        diagnostics: [],
        selectorAliases: [...new Set([id, leaf.name, leaf.relativePath].filter((value): value is string => Boolean(value)))],
      };
    });

    return {
      status: "ready",
      version: 2,
      locator,
      canonicalRepo,
      selectedSkills: skills.map((skill) => ({
        uiId: skill.uiId,
        selector: skill.selector,
      })),
      enabledTargets: [],
      skills,
      targets: availableTargets.map((target) => ({
        id: target,
        selectedByDefault: false,
      })),
      ...(preview.duplicateLeafs && preview.duplicateLeafs.length > 0
        ? { duplicateLeafs: preview.duplicateLeafs.map((item) => ({ ...item })) }
        : {}),
    };
  }

  private importPreviewUiId(sourceSelectionKey: string, selectorPath: string): string {
    const digest = crypto
      .createHash("sha256")
      .update(`${sourceSelectionKey}\0repoPath\0${selectorPath}`)
      .digest("base64url")
      .slice(0, 16);
    return `skill_${digest}`;
  }

  private importPreviewOriginProvider(
    locator: string,
    canonicalRepo: string,
  ): "github" | "git" | "local" | "archive" {
    if (path.isAbsolute(locator) || locator.startsWith(".")) {
      return "local";
    }
    if (
      /^https:\/\/github\.com\//i.test(locator) ||
      /^[^:/\s]+\/[^:/\s]+$/.test(canonicalRepo)
    ) {
      return "github";
    }
    return "git";
  }

  private filterImportSnapshotSkills(
    skills: UnifiedSourceSnapshot["skills"],
    selector: string,
    canonicalRepo: string,
  ): UnifiedSourceSnapshot["skills"] {
    return skills.filter((skill) =>
      this.importSourcePolicy.matchesSelector(
        selector,
        [skill.skillId, skill.title],
        canonicalRepo,
      )
    );
  }

  private filterPreviewLeafs<T extends SelectableLeaf>(
    leafs: T[],
    canonicalRepo: string,
    options: {
      requestedPath?: string;
      skillSelectors?: string[];
    } = {},
  ): T[] | undefined {
    let filteredLeafs = leafs;
    const requestedPath = this.importSourcePolicy.normalizeRequestedPath(options.requestedPath);
    if (requestedPath) {
      filteredLeafs = filteredLeafs.filter(
        (leaf) => leaf.relativePath === requestedPath || leaf.relativePath.startsWith(`${requestedPath}/`),
      );
      if (filteredLeafs.length === 0) {
        return undefined;
      }
    }

    if (!options.skillSelectors?.length) {
      return filteredLeafs;
    }

    const selectedLeafIds = this.resolveSelectedLeafIds(
      filteredLeafs,
      undefined,
      options.skillSelectors,
      canonicalRepo,
    );
    if (!selectedLeafIds.ok) {
      return undefined;
    }

    const selected = new Set(selectedLeafIds.data);
    return filteredLeafs.filter((leaf) => selected.has(leaf.id));
  }

  private stripImportLocatorQuotes(locator: string): string {
    if (locator.length < 2) {
      return locator;
    }

    const first = locator[0];
    const last = locator[locator.length - 1];
    if ((first === "'" && last === "'") || (first === "\"" && last === "\"")) {
      return locator.slice(1, -1).trim();
    }

    return locator;
  }

  private refreshImportSourceSnapshotInBackground(canonicalRepo: string): void {
    void this.importDiscovery.refreshSource(canonicalRepo).catch(() => undefined);
  }

  private async mapConcurrent<T, R>(
    items: readonly T[],
    concurrency: number,
    worker: (item: T, index: number) => Promise<R>,
  ): Promise<R[]> {
    if (items.length === 0) {
      return [];
    }

    const limit = Math.max(1, Math.min(concurrency, items.length));
    const results = new Array<R>(items.length);
    let nextIndex = 0;

    await Promise.all(
      Array.from({ length: limit }, async () => {
        while (nextIndex < items.length) {
          const currentIndex = nextIndex;
          nextIndex += 1;
          results[currentIndex] = await worker(items[currentIndex]!, currentIndex);
        }
      }),
    );

    return results;
  }

  private inferImportReasonCode(error: unknown): ImportReasonCode {
    if (
      this.hasErrorCode(error, "SKILLS_SEARCH_RATE_LIMITED") ||
      this.hasErrorCode(error, "SKILLS_SOURCE_RATE_LIMITED") ||
      this.hasErrorCode(error, "SKILLS_FEED_RATE_LIMITED") ||
      this.hasErrorCode(error, "GITHUB_RATE_LIMITED")
    ) {
      return "provider_rate_limited";
    }

    if (
      this.hasErrorCode(error, "SKILLS_SEARCH_RESPONSE_INVALID") ||
      this.hasErrorCode(error, "SKILLS_SOURCE_PARSE_FAILED")
    ) {
      return "provider_response_invalid";
    }

    if (
      this.hasErrorCode(error, "SKILLS_SOURCE_NOT_SUPPORTED") ||
      this.hasErrorCode(error, "SKILLS_SOURCE_NOT_FOUND") ||
      this.hasErrorCode(error, "SKILLS_PAGE_NOT_FOUND")
    ) {
      return "provider_data_unavailable";
    }

    return "provider_request_failed";
  }

  private importFailureRetryable(error: unknown): boolean {
    return this.inferImportReasonCode(error) !== "provider_response_invalid";
  }

  private hasErrorCode(error: unknown, code: string): error is Error & { code: string } {
    return typeof error === "object" && error !== null && "code" in error && error.code === code;
  }

  private async listWorkflowsImpl(): Promise<
    Result<{
      availableTargets: DeploymentTargetId[];
      summaries: WorkflowSummary[];
      pinnedSourceIds: string[];
      initialDrafts: Record<string, DraftBinding>;
      projectDrafts: ScopedSourceDrafts;
      recentProjects: RecentProject[];
      selectedProjectScope: ProjectScope;
      customTargets: PreferencesFile["customTargets"];
      agentDisplayOrder: PreferencesFile["agentDisplayOrder"];
      skillRouter: NonNullable<PreferencesFile["skillRouter"]>;
      groupCardEnrichmentBySourceId: Record<string, GroupCardEnrichmentSnapshot>;
    }>
  > {
    const runtimeView = await this.readRuntimeAuthorityView();
    const { manifest, lockFile, collections, preferences } = runtimeView;
    const reconciledPreferences = await this.reconcileProjectScopePreferences(runtimeView);
    const availableTargets = await this.getAvailableTargets();
    const groupCardEnrichmentBySourceId = await this.readCachedGroupCardEnrichmentBySourceId(
      manifest,
      lockFile,
    );
    const hiddenSourceIds = this.hiddenSourceIdsFromCollections(collections);
    const summaries = this.workflowService.getSummaries(manifest, lockFile, undefined, collections)
      .filter((summary) => !hiddenSourceIds.has(summary.source.id));
    return ok(
      {
        availableTargets,
        summaries,
        initialDrafts: buildInitialDrafts(summaries),
        projectDrafts: projectDraftsForCards(runtimeView.state, this.projectDraftsForPreferences(reconciledPreferences)),
        pinnedSourceIds: reconciledPreferences.pinnedSourceIds,
        recentProjects: reconciledPreferences.recentProjects,
        selectedProjectScope: reconciledPreferences.selectedProjectScope,
        customTargets: reconciledPreferences.customTargets,
        agentDisplayOrder: reconciledPreferences.agentDisplayOrder,
        skillRouter: effectiveSkillRouterPreferences(preferences),
        groupCardEnrichmentBySourceId,
      },
      [],
    );
  }

  async getConfigData(): Promise<
    Result<{ manifest: ManifestFile; lockFile: LockFile; summaries: WorkflowSummary[] }>
  > {
    return this.runSerializedMutation(() => this.getConfigDataImpl());
  }

  private async getConfigDataImpl(): Promise<
    Result<{ manifest: ManifestFile; lockFile: LockFile; summaries: WorkflowSummary[] }>
  > {
    const { manifest, lockFile, collections } = await this.readRuntimeAuthorityView();
    return ok(
      {
        manifest,
        lockFile,
        summaries: this.workflowService.getSummaries(manifest, lockFile, undefined, collections),
      },
      [],
    );
  }

  async bootstrapWorkspaceState(
    onEvent?: (event: BootstrapEvent) => void,
  ): Promise<
    Result<{
      availableTargets: DeploymentTargetId[];
      summaries: WorkflowSummary[];
      initialDrafts: Record<string, DraftBinding>;
      importedSourceIds: string[];
      pinnedSourceIds: string[];
      recentProjects: RecentProject[];
      selectedProjectScope: ProjectScope;
      projectDrafts: ScopedSourceDrafts;
      customTargets: PreferencesFile["customTargets"];
      agentDisplayOrder: PreferencesFile["agentDisplayOrder"];
      externalCandidates: ExternalSkillCandidate[];
      skillRouter: NonNullable<PreferencesFile["skillRouter"]>;
      groupCardEnrichmentBySourceId: Record<string, GroupCardEnrichmentSnapshot>;
      capabilities: { importDraftV2: true };
    }>
  > {
    return this.runAuditedMutation(
      "bootstrap",
      {},
      () => this.bootstrapWorkspaceStateImpl(onEvent),
    );
  }

  async refreshUsageObservations(options: {
    trigger?: UsageRefreshTrigger;
  } = {}): Promise<UsageRefreshSummary> {
    return this.usageService.refreshUsageObservations({
      trigger: options.trigger ?? "scheduled",
    });
  }

  async getUsageSnapshot(filters: UsageSnapshotFilters = {}): Promise<UsageSnapshot> {
    return this.usageService.getUsageSnapshot(filters);
  }

  private async bootstrapWorkspaceStateImpl(
    onEvent?: (event: BootstrapEvent) => void,
  ): Promise<
    Result<{
      availableTargets: DeploymentTargetId[];
      summaries: WorkflowSummary[];
      initialDrafts: Record<string, DraftBinding>;
      importedSourceIds: string[];
      pinnedSourceIds: string[];
      recentProjects: RecentProject[];
      selectedProjectScope: ProjectScope;
      projectDrafts: ScopedSourceDrafts;
      customTargets: PreferencesFile["customTargets"];
      agentDisplayOrder: PreferencesFile["agentDisplayOrder"];
      externalCandidates: ExternalSkillCandidate[];
      skillRouter: NonNullable<PreferencesFile["skillRouter"]>;
      groupCardEnrichmentBySourceId: Record<string, GroupCardEnrichmentSnapshot>;
      capabilities: { importDraftV2: true };
    }>
  > {
    const boot = await this.configCoordinator.bootstrapWorkspaceState(onEvent);
    if (!boot.ok) {
      return fail(boot.errors, boot.warnings);
    }
    const view = await this.readRuntimeAuthorityView();
    const preferences = await this.reconcileProjectScopePreferences(view);
    const groupCardEnrichmentBySourceId = await this.readCachedGroupCardEnrichmentBySourceId(
      boot.data.manifest,
      boot.data.lockFile,
    );
    return ok({
      availableTargets: boot.data.availableTargets,
      summaries: boot.data.summaries,
      initialDrafts: boot.data.initialDrafts,
      importedSourceIds: [],
      pinnedSourceIds: preferences.pinnedSourceIds,
      recentProjects: preferences.recentProjects,
      selectedProjectScope: preferences.selectedProjectScope,
      projectDrafts: projectDraftsForCards(view.state, this.projectDraftsForPreferences(preferences)),
      customTargets: preferences.customTargets,
      agentDisplayOrder: preferences.agentDisplayOrder,
      externalCandidates: boot.data.externalCandidates,
      skillRouter: effectiveSkillRouterPreferences(preferences),
      groupCardEnrichmentBySourceId,
      capabilities: { importDraftV2: true },
    });
  }

  private async readCachedGroupCardEnrichmentBySourceId(
    manifest: ManifestFile,
    lockFile: LockFile,
  ): Promise<Record<string, GroupCardEnrichmentSnapshot>> {
    const [sourceMetadataCache, importDataCache] = await Promise.all([
      this.store.readSourceMetadataCache(),
      this.store.readImportDataCache(),
    ]);
    const entries: Record<string, GroupCardEnrichmentSnapshot> = {};

    for (const source of manifest.sources) {
      const entry: GroupCardEnrichmentSnapshot = {};
      const sourceLock = lockFile.sources[source.id];
      const cachedMetadata = sourceMetadataCache[source.id];
      if (cachedMetadata) {
        entry.sourceMetadata = sourceMetadataCacheEntryToResult(cachedMetadata);
      }

      const canonicalRepo = [
        source.locator,
        source.canonicalLocator,
      ].reduce<string | undefined>((resolved, locator) => {
        if (resolved || typeof locator !== "string") {
          return resolved;
        }
        return normalizeImportCanonicalRepo(locator);
      }, undefined);
      const cachedSnapshot = canonicalRepo
        ? importDataCache.repos?.[canonicalRepo]?.data
        : undefined;
      if (cachedSnapshot) {
        entry.sourceSnapshot = cachedSnapshot;
      }

      if (sourceLock?.localPath) {
        entry.groupPath = sourceLock.localPath;
      }

      if (entry.sourceMetadata || entry.sourceSnapshot || entry.groupPath) {
        entries[source.id] = entry;
      }
    }

    return entries;
  }

  async togglePinnedSource(sourceId: string): Promise<Result<{ pinnedSourceIds: string[] }>> {
    return this.runSerializedMutation(() => this.togglePinnedSourceImpl(sourceId));
  }

  async renameSource(
    sourceId: string,
    displayName: string,
  ): Promise<Result<RenameSourceResult>> {
    return this.runSerializedMutation(() => this.renameSourceImpl(sourceId, displayName));
  }

  private async togglePinnedSourceImpl(
    sourceId: string,
  ): Promise<Result<{ pinnedSourceIds: string[] }>> {
    const state = await this.stateStore.readState();
    if (!state.manifest.virtualGroups?.[sourceId]?.id && !state.manifest.sources.some((source) => source.id === sourceId)) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }

    const pinnedSourceIds = state.preferences.pinnedSourceIds.includes(sourceId)
      ? state.preferences.pinnedSourceIds.filter((pinnedSourceId) => pinnedSourceId !== sourceId)
      : [...state.preferences.pinnedSourceIds, sourceId];
    await this.stateStore.writeState({
      ...state,
      preferences: {
        ...state.preferences,
        pinnedSourceIds,
      },
    });
    return ok({ pinnedSourceIds });
  }

  private async renameSourceImpl(
    sourceId: string,
    displayName: string,
  ): Promise<Result<RenameSourceResult>> {
    const trimmedDisplayName = displayName.trim();
    const state = await this.stateStore.readState();
    const group = state.manifest.virtualGroups?.[sourceId];
    if (group?.id) {
      const originalDisplayName = group.displayName;
      group.displayName = trimmedDisplayName || originalDisplayName;
      group.updatedAt = new Date().toISOString();
      await this.stateStore.writeState(state);
      return ok({ sourceId, displayName: group.displayName, originalDisplayName, isResetToOriginal: !trimmedDisplayName });
    }
    const manifestSource = state.manifest.sources.find((source) => source.id === sourceId);
    const lockSource = state.lockFile.sources[sourceId];

    if (!manifestSource || !lockSource) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }

    const originalDisplayName = deriveDisplayName(manifestSource.locator);
    const isResetToOriginal = trimmedDisplayName === "";
    const nextDisplayName = isResetToOriginal ? originalDisplayName : trimmedDisplayName;
    await this.stateStore.writeState({
      ...state,
      manifest: {
        ...state.manifest,
        sources: state.manifest.sources.map((source) =>
          source.id === sourceId
            ? { ...source, displayName: nextDisplayName, updatedAt: new Date().toISOString() }
            : source,
        ),
      },
    });
    return ok({
      sourceId,
      displayName: nextDisplayName,
      originalDisplayName,
      isResetToOriginal,
    });
  }

  async getAvailableTargets(): Promise<DeploymentTargetId[]> {
    const adapters = await this.refreshAdapters();
    const availableTargets: DeploymentTargetId[] = [];

    for (const adapter of adapters) {
      const detection = await adapter.detect();
      if (detection.available) {
        availableTargets.push(adapter.target);
      }
    }

    return availableTargets;
  }

  async importManifest(options: ImportManifestOptions): Promise<Result<ImportManifestResult>> {
    const result: ImportManifestResult = {
      imported: 0,
      skippedExisting: 0,
      skippedLocalMissing: 0,
      enabled: 0,
      inactive: 0,
      failed: 0,
      timedOut: 0,
    };
    const apply = options.apply === true && options.dryRun !== true;
    const knownTargets = await this.importManifestTargetIds();

    for (const entry of options.sources) {
      if (options.skipExisting && await this.importSourceExists(entry.source)) {
        result.skippedExisting += 1;
        continue;
      }
      if (options.skipLocalMissing && !(await this.importLocalSourceExists(entry.source))) {
        result.skippedLocalMissing += 1;
        continue;
      }

      const targets = [...new Set(entry.targets ?? [])];
      const unknownTargets = targets.filter((target) => !knownTargets.has(target));
      if (unknownTargets.length > 0) {
        result.failed += 1;
        const error = {
          code: "TARGET_NOT_FOUND",
          message: `Unknown target id(s): ${unknownTargets.join(", ")}.`,
        };
        if (options.continueOnError) {
          continue;
        }
        return fail(error);
      }
      if (targets.length > 0 && entry.skills !== "all") {
        result.failed += 1;
        const error = {
          code: "IMPORT_MANIFEST_SKILLS_REQUIRED",
          message: `Import manifest source ${entry.source} with targets must set skills to "all".`,
        };
        if (options.continueOnError) {
          continue;
        }
        return fail(error);
      }
      if (!apply) {
        if (entry.skills === "none" || targets.length === 0) {
          result.inactive += 1;
        } else {
          result.enabled += 1;
        }
        continue;
      }

      const added = await this.addSource(entry.source, { project: false });
      if (!added.ok) {
        result.failed += 1;
        if (options.continueOnError) {
          continue;
        }
        return fail(added.errors, added.warnings);
      }

      const selectedLeafIds = entry.skills === "none"
        ? []
        : added.data.leafs.map((leaf) => leaf.id);
      let applied: Awaited<ReturnType<SkillFlowApp["applyDraft"]>>;
      try {
        applied = await this.applyDraft(added.data.sourceId, {
          selectedLeafIds,
          enabledTargets: targets,
        });
      } catch (error) {
        await this.rollbackPreparedSourceInternal(added.data.sourceId);
        result.failed += 1;
        if (options.continueOnError) {
          continue;
        }
        return fail({
          code: "IMPORT_MANIFEST_APPLY_FAILED",
          message: error instanceof Error ? error.message : String(error),
        }, added.warnings);
      }
      if (!applied.ok) {
        await this.rollbackPreparedSourceInternal(added.data.sourceId);
        result.failed += 1;
        if (options.continueOnError) {
          continue;
        }
        return fail(applied.errors, [...added.warnings, ...applied.warnings]);
      }

      result.imported += 1;
      if (targets.length === 0) {
        result.inactive += 1;
      } else {
        result.enabled += 1;
      }
    }

    return ok(result);
  }

  private async importManifestTargetIds(): Promise<Set<DeploymentTargetId>> {
    const { preferences } = await this.readRuntimeAuthorityView();
    return new Set(
      getMergedTargetDefinitions(
        preferences.customTargets,
        preferences.agentDisplayOrder,
        preferences.targetStrategyOverrides,
      ).map((target) => target.id),
    );
  }

  private async importSourceExists(locator: string): Promise<boolean> {
    const { manifest } = await this.readRuntimeAuthorityView();
    const localPath = this.importLocalPath(locator);
    const sourceId = deriveSourceId(locator);
    return manifest.sources.some((source) =>
      source.locator === locator ||
      source.canonicalLocator === locator ||
      (localPath ? this.sourceMatchesLocalImport(source, localPath) : source.id === sourceId)
    );
  }

  private sourceMatchesLocalImport(source: ManifestFile["sources"][number], localPath: string): boolean {
    return [source.locator, source.canonicalLocator].some((locator) => {
      const sourcePath = this.importLocalPath(locator);
      return sourcePath ? sourcePath === localPath : false;
    });
  }

  private async importLocalSourceExists(locator: string): Promise<boolean> {
    const localPath = this.importLocalPath(locator);
    return localPath ? pathExists(localPath) : true;
  }

  private importLocalPath(locator: string): string | undefined {
    if (locator.startsWith("file://")) {
      return fileURLToPath(locator);
    }
    if (path.isAbsolute(locator) || locator.startsWith(".")) {
      return path.resolve(locator);
    }
    return undefined;
  }

  /** Pure read-only check for an active recovery journal without running recovery. */
  async hasActiveRecoveryJournal(): Promise<boolean> {
    try {
      await fs.lstat(path.join(this.store.rootPath, "recovery", "active.json"));
      return true;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") {
        return false;
      }
      throw error;
    }
  }

  /** Pure read-only dry-run plan for enable/disable/only/uninstall without modifying state, projections, audit, or recovery journal. */
  async planSourceMutation(input: {
    operation: "enable" | "disable" | "only" | "uninstall";
    sourceIds: string[];
    targets?: DeploymentTargetId[];
    allSkills?: boolean;
  }): Promise<
    Result<{
      operation: "enable" | "disable" | "only" | "uninstall";
      affectedSourceIds: string[];
      enabledSourceIds: string[];
      disabledSourceIds: string[];
      removedSourceIds: string[];
      affectedProjectionCount: number;
      targetIds: DeploymentTargetId[];
      requiresConfirmation: boolean;
      removalPlans?: Array<{
        sourceId: string;
        displayName: string;
        sourceKind: string;
        localMode?: LocalSourceMode;
        localImportMethod?: string;
        removalPolicy: string;
        checkoutPath?: string;
        originalPath?: string;
        canRestoreOriginal: boolean;
        projectionCount: number;
      }>;
    }>
  > {
    if (await this.hasActiveRecoveryJournal()) {
      return fail({
        code: "RECOVERY_REQUIRED",
        message: "An active recovery journal exists. Run a mutating command or doctor to complete recovery before planning.",
      });
    }
    const state = await this.stateStore.readStateReadonly();
    if (!state) {
      return fail({
        code: "STATE_NOT_INITIALIZED",
        message: "No SkillFlow state exists yet.",
      });
    }
    const requested = uniqueNonEmptyStrings(input.sourceIds);
    if (input.operation !== "uninstall" && this.hasProjectedCards(state)) {
      const planned = await this.prepareCardTargets(state, input.operation, requested, input.targets, input.allSkills);
      if (!planned.ok) return fail(planned.errors, planned.warnings);
      const { enabledSourceIds, disabledSourceIds, batch } = planned.data;
      return ok({ operation: input.operation, enabledSourceIds, disabledSourceIds, removedSourceIds: [],
        affectedSourceIds: [...enabledSourceIds, ...disabledSourceIds],
        affectedProjectionCount: batch.plan.actions.filter(action => action.kind !== "noop").length,
        targetIds: [...new Set(batch.plan.actions.map(action => action.target))], requiresConfirmation: false });
    }
    const sourceMap = new Map(state.manifest.sources.map((source) => [source.id, source]));
    const missing = requested.filter((id) => !sourceMap.has(id));
    if (missing.length > 0) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Unknown skills group id(s): ${missing.join(", ")}`,
      });
    }

    const requestedTargets = input.targets?.length
      ? uniqueNonEmptyStrings(input.targets)
      : undefined;
    if (requestedTargets) {
      const knownTargetIds = new Set(
        getMergedTargetDefinitions(
          state.preferences.customTargets,
          state.preferences.agentDisplayOrder,
          state.preferences.targetStrategyOverrides,
        ).map((target) => target.id),
      );
      const unknownTargets = requestedTargets.filter((target) => !knownTargetIds.has(target));
      if (unknownTargets.length > 0) {
        return fail({
          code: "TARGET_NOT_FOUND",
          message: `Unknown target id(s): ${unknownTargets.join(", ")}.`,
        });
      }
    }

    let enabledSourceIds: string[] = [];
    let disabledSourceIds: string[] = [];
    let removedSourceIds: string[] = [];
    const targetIdsBySourceId = new Map<string, DeploymentTargetId[]>();

    if (input.operation === "enable") {
      enabledSourceIds = requested;
    } else if (input.operation === "disable") {
      disabledSourceIds = requested;
    } else if (input.operation === "only") {
      enabledSourceIds = requested;
      const keep = new Set(requested);
      disabledSourceIds = state.manifest.sources
        .filter((source) => !keep.has(source.id))
        .map((source) => source.id);
    } else if (input.operation === "uninstall") {
      removedSourceIds = requested;
    }

    const affectedSet = new Set([...enabledSourceIds, ...disabledSourceIds, ...removedSourceIds]);
    if (input.operation !== "uninstall") {
      const externalIds = [...affectedSet].filter((id) => sourceMap.get(id)?.ownership === "external");
      if (externalIds.length > 0) {
        return fail({
          code: "SOURCE_EXTERNAL",
          message: `Skills group(s) are externally managed and cannot be deployed: ${externalIds.join(", ")}.`,
        });
      }
    }

    if (input.operation === "enable" || input.operation === "only") {
      for (const sourceId of enabledSourceIds) {
        const sourceLock = state.lockFile.sources[sourceId];
        if (!sourceLock) {
          return fail({
            code: "SOURCE_LOCK_MISSING",
            message: `${sourceId} is missing from authority lock sources.`,
          });
        }
        const summary = this.bindingToSummary(
          state.manifest.bindings[sourceId],
          sourceLock.leafIds,
        );
        const currentDraft = this.draftFromBinding(sourceId, summary, state.lockFile);
        const enabledTargets = requestedTargets ?? currentDraft.enabledTargets;
        if (enabledTargets.length === 0) {
          return fail({
            code: "TARGETS_REQUIRED",
            message: `Source ${sourceId} has no existing targets. Pass --targets codex,cline.`,
          });
        }
        const selectedLeafIds = currentDraft.selectedLeafIds.length > 0
          ? currentDraft.selectedLeafIds
          : input.allSkills
            ? [...sourceLock.leafIds]
            : [];
        if (selectedLeafIds.length === 0) {
          return fail({
            code: "SOURCE_SELECTION_REQUIRED",
            message: `Source ${sourceId} has no selected skills. Pass --all-skills to select all current skills before enabling targets.`,
          });
        }
        targetIdsBySourceId.set(sourceId, enabledTargets);
      }
    }

    const explicitTargets = requestedTargets;
    const resolvedTargets = explicitTargets
      ?? (input.operation === "enable" || input.operation === "only"
        ? uniqueNonEmptyStrings(
            enabledSourceIds.flatMap((sourceId) => targetIdsBySourceId.get(sourceId) ?? []),
          )
        : await this.detectAvailableTargetsReadonly(state.preferences));
    const affectedProjectionCount = state.lockFile.projections.filter((projection) =>
      affectedSet.has(projection.sourceId),
    ).length;

    const removalPlans = input.operation === "uninstall"
      ? removedSourceIds.map((sourceId) => {
          const source = sourceMap.get(sourceId)!;
          const lock = state.lockFile.sources[sourceId];
          const capabilities = resolveSourceCapabilities(source, lock);
          const originalPath = source.kind === "local" ? source.locator : undefined;
          const canRestoreOriginal = capabilities.removalPolicy === "preserve-managed"
            && Boolean(originalPath)
            && path.isAbsolute(originalPath!)
            && !isPathInside(this.stateStore.rootPath, originalPath!);
          const localMode = source.localMode ?? lock?.localMode;
          const localImportMethod = source.localImportMethod ?? lock?.localImportMethod;
          return {
            sourceId,
            displayName: source.displayName,
            sourceKind: source.kind,
            ...(localMode ? { localMode } : {}),
            ...(localImportMethod ? { localImportMethod } : {}),
            removalPolicy: capabilities.removalPolicy,
            ...(lock?.localPath ? { checkoutPath: lock.localPath } : {}),
            ...(originalPath ? { originalPath } : {}),
            canRestoreOriginal,
            projectionCount: state.lockFile.projections.filter((p) => p.sourceId === sourceId).length,
          };
        })
      : undefined;

    return ok(
      {
        operation: input.operation,
        affectedSourceIds: [...affectedSet],
        enabledSourceIds,
        disabledSourceIds,
        removedSourceIds,
        affectedProjectionCount,
        targetIds: resolvedTargets,
        requiresConfirmation: input.operation === "uninstall",
        ...(removalPlans ? { removalPlans } : {}),
      },
      [],
    );
  }

  /** Pure read-only dry-run plan for copyAgentConfiguration. */
  async planCopyAgentConfiguration(input: {
    fromAgentId: DeploymentTargetId;
    toAgentId: DeploymentTargetId;
    scope?: ProjectScope;
    sourceIds?: string[];
    conflictPolicy?: "only-fill-empty" | "replace-target-agent";
  }): Promise<
    Result<{
      fromAgentId: DeploymentTargetId;
      toAgentId: DeploymentTargetId;
      scope: ProjectScope;
      conflictPolicy: "only-fill-empty" | "replace-target-agent";
      changedSourceIds: string[];
      skippedSourceIds: string[];
      conflicts: Array<{ sourceId: string; reason: string }>;
      requiresConfirmation: boolean;
    }>
  > {
    if (await this.hasActiveRecoveryJournal()) {
      return fail({
        code: "RECOVERY_REQUIRED",
        message: "An active recovery journal exists. Run a mutating command or doctor to complete recovery before planning.",
      });
    }
    const state = await this.stateStore.readStateReadonly();
    if (!state) {
      return fail({
        code: "STATE_NOT_INITIALIZED",
        message: "No SkillFlow state exists yet.",
      });
    }
    const scope = input.scope ?? { kind: "global" };
    const conflictPolicy = input.conflictPolicy ?? "only-fill-empty";
    if (input.fromAgentId === input.toAgentId) {
      return fail({
        code: "COPY_AGENT_SAME_TARGET",
        message: "Source and target agents must be different.",
      });
    }
    const knownTargets = new Set(getMergedTargetDefinitions(
      state.preferences.customTargets,
      state.preferences.agentDisplayOrder,
      state.preferences.targetStrategyOverrides,
    ).map((target) => target.id));
    for (const targetId of [input.fromAgentId, input.toAgentId]) {
      if (!knownTargets.has(targetId)) {
        return fail({ code: "TARGET_NOT_FOUND", message: `Unknown target id '${targetId}'.` });
      }
    }
    const filterIds = input.sourceIds
      ? new Set(uniqueNonEmptyStrings(input.sourceIds))
      : undefined;
    const changedSourceIds: string[] = [];
    const skippedSourceIds: string[] = [];
    const conflicts: Array<{ sourceId: string; reason: string }> = [];

    const groups = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections);
    const scoped = manifestForScope(state, scope);
    const sourceIds = filterIds
      ? [...filterIds]
      : groups.map(group => group.id);
    for (const sourceId of sourceIds) {
      if (this.isProjectedCard(state, sourceId)) {
        const group = groups.find(group => group.id === sourceId);
        if (!group) conflicts.push({ sourceId, reason: "source-not-found" });
        else if (copyGroupTarget(scoped, group, input.fromAgentId, input.toAgentId, conflictPolicy === "only-fill-empty")) {
          changedSourceIds.push(sourceId);
        } else skippedSourceIds.push(sourceId);
        continue;
      }
      const source = state.manifest.sources.find((candidate) => candidate.id === sourceId);
      const sourceLock = state.lockFile.sources[sourceId];
      if (!source) {
        conflicts.push({ sourceId, reason: "source-not-found" });
        continue;
      }
      if (!sourceLock) {
        conflicts.push({ sourceId, reason: "source-lock-missing" });
        continue;
      }
      const binding = this.bindingToSummary(
        state.manifest.bindings[sourceId],
        sourceLock.leafIds,
      );
      const initialDraft = this.draftFromBinding(sourceId, binding, state.lockFile);
      const scopedDraft = this.resolveDraftForScope(
        sourceId,
        { [sourceId]: initialDraft },
        state.preferences,
        scope,
      );
      const fromEnabled = scopedDraft.enabledTargets.includes(input.fromAgentId);
      const toEnabled = scopedDraft.enabledTargets.includes(input.toAgentId);
      if (conflictPolicy === "only-fill-empty" && toEnabled) {
        skippedSourceIds.push(sourceId);
        continue;
      }
      const desiredTargets = scopedDraft.enabledTargets.filter((target) => target !== input.toAgentId);
      if (fromEnabled) {
        desiredTargets.push(input.toAgentId);
      }
      if (JSON.stringify(desiredTargets) === JSON.stringify(scopedDraft.enabledTargets)) {
        skippedSourceIds.push(sourceId);
      } else if (fromEnabled && !toEnabled) {
        changedSourceIds.push(source.id);
      } else if (!fromEnabled && toEnabled && conflictPolicy === "replace-target-agent") {
        changedSourceIds.push(source.id);
      } else {
        skippedSourceIds.push(source.id);
      }
    }

    return ok(
      {
        fromAgentId: input.fromAgentId,
        toAgentId: input.toAgentId,
        scope,
        conflictPolicy,
        changedSourceIds,
        skippedSourceIds,
        conflicts,
        requiresConfirmation: conflictPolicy === "replace-target-agent",
      },
      [],
    );
  }

  async enableSources(
    sourceIds: string[],
    targets?: DeploymentTargetId[],
    options: SourceTargetUpdateOptions = {},
  ): Promise<Result<SourceTargetUpdateResult>> {
    return this.runSerializedMutation(() => this.updateSourceTargets("enable", sourceIds, targets, options));
  }

  async disableSources(sourceIds: string[]): Promise<Result<SourceTargetUpdateResult>> {
    return this.runSerializedMutation(() => this.updateSourceTargets("disable", sourceIds));
  }

  async onlySources(
    sourceIds: string[],
    targets?: DeploymentTargetId[],
    options: SourceTargetUpdateOptions = {},
  ): Promise<Result<SourceTargetUpdateResult>> {
    return this.runSerializedMutation(() => this.updateSourceTargets("only", sourceIds, targets, options));
  }

  private isProjectedCard(state: StateStoreState, id: string) {
    return Boolean(state.manifest.virtualGroups?.[id]?.id || state.manifest.groupOwnershipBySourceId?.[id] ||
      state.manifest.bindings[id]?.enabledTargetsByLeafId ||
      Object.values(state.preferences.projectSourceDrafts).some(drafts => drafts[id]?.enabledTargetsByLeafId));
  }

  private async planGroupBatch(
    state: StateStoreState, manifest: ManifestFile, sourceIds: string[], scope: ProjectScope, leafIds?: Set<string>,
  ): Promise<Result<GroupBatch>> {
    let adapters = this.createAdaptersForPreferences(state.preferences);
    const unknown = sourceIds.flatMap(id => bindingTargets(manifest.bindings[id])).filter(target =>
      !adapters.some(adapter => adapter.target === target));
    if (unknown.length) return fail({ code: "TARGET_NOT_FOUND", message: `Unknown target '${unknown[0]}'.` });
    const projectId = scope.kind === "project" ? scope.projectId : undefined;
    let roots: TargetRootOverrides | undefined;
    if (scope.kind === "project") {
      const targets = [...new Set([
        ...sourceIds.flatMap(id => bindingTargets(manifest.bindings[id])),
        ...state.lockFile.projections.filter(item => item.projectId === projectId && sourceIds.includes(item.sourceId)
          && item.status === "active").map(item => item.target),
      ])];
      const resolved = targets.length
        ? await this.resolveProjectTargetRootOverrides(scope, targets, state.preferences)
        : ok({} as TargetRootOverrides);
      if (!resolved.ok) return fail(resolved.errors, resolved.warnings);
      roots = resolved.data;
      adapters = adapters.filter(adapter => resolved.data[adapter.target]);
      for (const adapter of adapters) {
        const detect = adapter.detect.bind(adapter);
        adapter.detect = async () => ({ ...await detect(), available: true, rootPath: resolved.data[adapter.target]! });
      }
    }
    const planned = await this.deploymentReconciler.plan({
      manifest, lockFile: state.lockFile, sourceIds, adapters,
      ...(projectId ? { projectId } : { preferences: state.preferences }),
    });
    if (!planned.ok) return fail(planned.errors, planned.warnings);
    const plan = planned.data;
    if (leafIds) {
      plan.actions = plan.actions.filter(action => leafIds.has(action.leafId));
      plan.blocked = plan.blocked.filter(action => leafIds.has(action.leafId));
    }
    if (projectId) plan.actions = plan.actions.map(action => ({ ...action, projectId }));
    return ok({ plan, adapters, ...(roots ? { trustedTargetRoots: roots } : {}),
      ...(plan.routerPlan ? { routerPlan: plan.routerPlan as SkillRouterPlan } : {}) }, planned.warnings);
  }

  private async prepareGroupDraft(
    state: StateStoreState, id: string, draft: DraftBinding, scope: ProjectScope,
  ): Promise<Result<{ batch: GroupBatch; manifest: ManifestFile; draft: DraftBinding }>> {
    const manifest = manifestForScope(state, scope);
    const group = projectWorkspaceGroups(manifest, state.lockFile, state.collections).find(group => group.id === id);
    if (!group?.leafs.length) return fail({ code: "GROUP_UNAVAILABLE", message: `No available skills in '${id}'.` });
    if (group.leafs.some(leaf => !state.lockFile.sources[leaf.sourceId] ||
        manifest.sources.find(source => source.id === leaf.sourceId)?.ownership === "external")) {
      return fail({ code: "INVALID_GROUP_MEMBER", message: "A linked source is unavailable." });
    }
    const sourceIds = editProjectedDraft(manifest, state, group, draft);
    const appliedDraft = { ...draft };
    if (scope.kind === "project") {
      const revisions = sourceIds.map(sourceId =>
        state.preferences.projectSourceDrafts[scope.projectId]?.[sourceId]?.updatedAt ?? "").sort();
      if (draft.expectedUpdatedAt && draft.expectedUpdatedAt !== revisions.at(-1)) {
        return fail({ code: "PROJECT_DRAFT_CONFLICT", message: "Project configuration changed. Refresh and retry." });
      }
      const now = new Date().toISOString();
      for (const sourceId of sourceIds) {
        const binding = manifest.bindings[sourceId]!;
        const selectedLeafIds = binding.selectionMode === "all" ? state.lockFile.sources[sourceId]!.leafIds : binding.selectedLeafIds;
        state.preferences = this.projectScopeRegistry.commitProjectDraft(state.preferences, scope.projectId,
          sourceId, { ...binding, selectedLeafIds }, now)!;
      }
      state.preferences = this.projectScopeRegistry.commitPolicy(state.preferences,
        this.projectScopeRegistry.resolvePolicy(state.preferences, scope.projectId)) ?? state.preferences;
      appliedDraft.expectedUpdatedAt = now;
    }
    const planned = await this.planGroupBatch(state, manifest, sourceIds, scope, new Set(group.leafs.map(leaf => leaf.id)));
    if (!planned.ok) return fail(planned.errors, planned.warnings);
    return ok({ batch: planned.data, manifest, draft: appliedDraft }, planned.warnings);
  }

  private async applyGroupDraft(
    state: StateStoreState, id: string, draft: DraftBinding, scope: ProjectScope, sync = true,
  ): Promise<Result<ApplyDraftResult>> {
    const next = structuredClone(state);
    const prepared = await this.prepareGroupDraft(next, id, draft, scope);
    if (!prepared.ok) return fail(prepared.errors, prepared.warnings);
    const committed = await commitGroupDeployment(this.stateStore, this.deploymentReconciler, next, [prepared.data.batch]);
    if (!committed.ok) return fail(committed.errors, committed.warnings);
    const scopeSync = sync && scope.kind === "project"
      ? await this.syncProjectScopeFiles(next, scope.projectId, this.projectScopeRegistry.resolvePolicy(next.preferences, scope.projectId))
      : undefined;
    const fresh = await this.buildApplyDraftFreshState(id, scope, { ...next, state: next });
    return ok({ actions: committed.data, draft: prepared.data.draft, ...fresh },
      [...committed.warnings, ...scopeSync?.warnings ?? []]);
  }

  async previewDraft(
    sourceId: string,
    draft: DraftBinding,
    scope: ProjectScope = { kind: "global" },
  ): Promise<Result<{ plan: DeploymentPlan; manifest: ManifestFile; lockFile: LockFile }>> {
    // config TUI state flow:
    //   draft -> previewDraft() -> plan only
    //   draft -> applyDraft()   -> plan + filesystem + manifest/lock writes
    if (await this.hasActiveRecoveryJournal()) {
      return fail({
        code: "RECOVERY_REQUIRED",
        message: "An active recovery journal exists. Run a mutating command or doctor to complete recovery before planning.",
      });
    }
    const state = await this.stateStore.readStateReadonly();
    if (!state) {
      return fail({
        code: "STATE_NOT_INITIALIZED",
        message: "No SkillFlow state exists yet.",
      });
    }
    if (this.isProjectedCard(state, sourceId) || draft.enabledTargetsByLeafId) {
      const prepared = await this.prepareGroupDraft(state, sourceId, draft, scope);
      if (!prepared.ok) return fail(prepared.errors, prepared.warnings);
      return ok({ plan: prepared.data.batch.plan, manifest: prepared.data.manifest, lockFile: state.lockFile }, prepared.warnings);
    }
    const adapters = this.createAdaptersForPreferences(state.preferences);
    if (scope.kind === "project") {
      if (!state.manifest.sources.some((source) => source.id === sourceId)) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }
      const initialDrafts: Record<string, DraftBinding> = {
        [sourceId]: this.draftFromBinding(
          sourceId,
          this.bindingToSummary(
            state.manifest.bindings[sourceId],
            state.lockFile.sources[sourceId]?.leafIds ?? [],
          ),
          state.lockFile,
        ),
      };
      const previousDraft = this.resolveDraftForScope(
        sourceId,
        initialDrafts,
        state.preferences,
        scope,
      );
      const previousPrepared = this.prepareAuthorityManifestForDraft(
        this.cloneAuthorityManifest(state.manifest),
        state.lockFile,
        sourceId,
        previousDraft,
      );
      if (!previousPrepared.ok) {
        return fail(previousPrepared.errors, previousPrepared.warnings);
      }
      const manifest = this.cloneAuthorityManifest(state.manifest);
      const lockFile = this.cloneLockFile(state.lockFile);
      const prepared = this.prepareAuthorityManifestForDraft(
        manifest,
        lockFile,
        sourceId,
        draft,
      );
      if (!prepared.ok) {
        return fail(prepared.errors, prepared.warnings);
      }
      const scopedTargets = [...new Set([
        ...previousDraft.enabledTargets,
        ...prepared.data.draft.enabledTargets,
      ])];
      const targetRootOverrides = scopedTargets.length === 0
        ? ok({} as TargetRootOverrides)
        : await this.resolveProjectTargetRootOverrides(scope, scopedTargets, state.preferences);
      if (!targetRootOverrides.ok) {
        return fail(
          targetRootOverrides.errors,
          [...prepared.warnings, ...targetRootOverrides.warnings],
        );
      }
      const scopedDeployments = scopedTargets.length === 0
        ? []
        : await this.findScopedDeploymentsOnDisk(
          previousPrepared.data.manifest,
          lockFile,
          sourceId,
          targetRootOverrides.data,
          adapters,
        );
      const scopedLockFile = this.cloneLockFileForScopedDeployments(
        lockFile,
        scopedDeployments,
        scope.projectId,
      );
      const scopedAdapters = adapters.map((adapter) => {
        const rootPath = targetRootOverrides.data[adapter.target];
        if (!rootPath) return adapter;
        const scopedAdapter = Object.create(adapter) as ChannelAdapter;
        scopedAdapter.detect = async () => ({
          ...(await adapter.detect()),
          available: true,
          rootPath,
        });
        return scopedAdapter;
      });
      const planned = await this.deploymentReconciler.plan({
        manifest: prepared.data.manifest,
        lockFile: scopedLockFile,
        sourceIds: [sourceId],
        adapters: scopedAdapters,
        projectId: scope.projectId,
        preferences: state.preferences,
      });
      if (!planned.ok) {
        return fail(planned.errors, [...prepared.warnings, ...planned.warnings]);
      }
      return ok(
        { plan: planned.data, manifest: prepared.data.manifest, lockFile: scopedLockFile },
        [...prepared.warnings, ...planned.warnings],
      );
    }
    const prepared = this.prepareAuthorityManifestForDraft(
      this.cloneAuthorityManifest(state.manifest),
      state.lockFile,
      sourceId,
      draft,
    );
    if (!prepared.ok) {
      return fail(prepared.errors, prepared.warnings);
    }

    const plan = await this.planForAffectedSources(
      prepared.data.manifest,
      state.lockFile,
      sourceId,
      state.preferences,
    );
    if (!plan.ok) {
      return fail(plan.errors, [...prepared.warnings, ...plan.warnings]);
    }
    return ok(
      { plan: plan.data, manifest: prepared.data.manifest, lockFile: state.lockFile },
      [...prepared.warnings, ...plan.warnings],
    );
  }

  async applyDraft(
    sourceId: string,
    draft: DraftBinding,
    scope: ProjectScope = { kind: "global" },
    options: { syncProjectScope?: boolean } = {},
  ): Promise<Result<ApplyDraftResult>> {
    return this.runAuditedMutation(
      "apply-draft",
      {
        sourceId,
        selectedLeafIds: draft.selectedLeafIds,
        enabledTargets: draft.enabledTargets,
        scope,
      },
      () => this.applyDraftAuditedImpl(sourceId, draft, scope, options),
    );
  }

  private async applyDraftAuditedImpl(
    sourceId: string,
    draft: DraftBinding,
    scope: ProjectScope,
    options: { syncProjectScope?: boolean },
  ): Promise<AuditedMutationResult<ApplyDraftResult>> {
    const beforeView = await this.readRuntimeAuthorityView();
    const before = await this.captureSourceAuditSnapshot(beforeView.manifest, beforeView.lockFile, sourceId);
    let writtenSnapshot: RuntimeAuthoritySnapshot | undefined;
    const result = await this.applyDraftImpl(sourceId, draft, scope, undefined, {
      initialView: beforeView,
      onWrittenSnapshot: (snapshot) => {
        writtenSnapshot = snapshot;
      },
    }, options);
    const afterView = writtenSnapshot ?? await this.readRuntimeAuthorityView();
    const after = await this.captureSourceAuditSnapshot(afterView.manifest, afterView.lockFile, sourceId);

    return {
      result,
      auditDetails: {
        stateTransition: {
          before,
          after,
        },
        actionSummary: this.summarizeDeploymentActions(result.ok ? result.data.actions : []),
      },
    };
  }

  private async applyDraftImpl(
    sourceId: string,
    draft: DraftBinding,
    scope: ProjectScope,
    transaction?: OperationRecoveryTransaction,
    perfHooks?: {
      initialView?: RuntimeAuthoritySnapshot;
      onWrittenSnapshot?: (snapshot: RuntimeAuthoritySnapshot) => void;
    },
    options: { syncProjectScope?: boolean } = {},
  ): Promise<Result<ApplyDraftResult>> {
    const initial = perfHooks?.initialView ?? await this.readRuntimeAuthorityView();
    if (!transaction && (this.isProjectedCard(initial.state, sourceId) || draft.enabledTargetsByLeafId)) {
      return this.applyGroupDraft(initial.state, sourceId, draft, scope, options.syncProjectScope);
    }
    if (scope.kind === "project") {
      const runtimeView = initial;
      const { state, manifest: authorityManifest, lockFile: authorityLockFile, preferences } = runtimeView;
      const manifest = this.cloneAuthorityManifest(state.manifest);
      const lockFile = this.cloneLockFile(state.lockFile);
      if (!manifest.sources.some((source) => source.id === sourceId)) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }

      const initialDrafts: Record<string, DraftBinding> = {
        [sourceId]: this.draftFromBinding(
          sourceId,
          this.bindingToSummary(
            authorityManifest.bindings[sourceId],
            authorityLockFile.sources[sourceId]?.leafIds ?? [],
          ),
          authorityLockFile,
        ),
      };
      const previousDraft = this.resolveDraftForScope(sourceId, initialDrafts, preferences, scope);
      const previousPrepared = this.prepareAuthorityManifestForDraft(
        this.cloneAuthorityManifest(state.manifest),
        lockFile,
        sourceId,
        previousDraft,
      );
      if (!previousPrepared.ok) {
        return fail(previousPrepared.errors, previousPrepared.warnings);
      }
      const prepared = this.prepareAuthorityManifestForDraft(manifest, lockFile, sourceId, draft);
      if (!prepared.ok) {
        return fail(prepared.errors, prepared.warnings);
      }
      const scopedTargets = [...new Set([
        ...previousDraft.enabledTargets,
        ...prepared.data.draft.enabledTargets,
      ])];
      const targetRootOverrides = scopedTargets.length === 0
        ? ok({} as TargetRootOverrides)
        : await this.resolveProjectTargetRoots(scope, scopedTargets);
      if (!targetRootOverrides.ok) {
        const preferencesAfterFailure = (await this.readRuntimeAuthorityView()).preferences;
        return {
          ok: false,
          data: {
            actions: [],
            draft: prepared.data.draft,
            recentProjects: preferencesAfterFailure.recentProjects,
            selectedProjectScope: preferencesAfterFailure.selectedProjectScope,
            projectDrafts: preferencesAfterFailure.projectSourceDrafts,
          },
          warnings: [...prepared.warnings, ...targetRootOverrides.warnings],
          errors: targetRootOverrides.errors,
        };
      }
      const scopedDeployments = scopedTargets.length === 0
        ? []
        : await this.findScopedDeploymentsOnDisk(
          previousPrepared.data.manifest,
          lockFile,
          sourceId,
          targetRootOverrides.data,
          this.createAdaptersForPreferences(preferences),
        );
      if (!this.projectScopeRegistry.matchesProjectDraftRevision(
        preferences,
        scope.projectId,
        sourceId,
        draft.expectedUpdatedAt,
      )) {
        return fail({
          code: "PROJECT_DRAFT_CONFLICT",
          message: `Project draft '${scope.projectId}/${sourceId}' changed while the previous update was in progress. Refresh the project configuration and try again.`,
        });
      }
      const committedPreferences = this.projectScopeRegistry.commitProjectDraft(
        preferences,
        scope.projectId,
        sourceId,
        prepared.data.draft,
        new Date().toISOString(),
        draft.expectedUpdatedAt,
      );
      if (!committedPreferences) {
        return fail({
          code: "PROJECT_DRAFT_CONFLICT",
          message: `Project draft '${scope.projectId}/${sourceId}' changed while the previous update was in progress. Refresh the project configuration and try again.`,
        });
      }
      const nextPreferences = this.projectScopeRegistry.commitPolicy(
        committedPreferences,
        this.projectScopeRegistry.resolvePolicy(committedPreferences, scope.projectId),
      ) ?? committedPreferences;
      const committedDraft = nextPreferences.projectSourceDrafts[scope.projectId]?.[sourceId];
      const appliedDraft: DraftBinding = committedDraft
        ? { ...prepared.data.draft, expectedUpdatedAt: committedDraft.updatedAt }
        : { ...prepared.data.draft };

      if (scopedTargets.length > 0) {
        const scopedLockFile = this.cloneLockFileForScopedDeployments(lockFile, scopedDeployments, scope.projectId);
        const scopedApply = await this.withScopedTargetRoots<Result<{ actions: DeploymentAction[] }>>(
          targetRootOverrides.data,
          async () => {
          const scopedAdapters = this.adapters;
          const reconciled = await this.deploymentReconciler.reconcile({
            manifest: prepared.data.manifest,
            lockFile: scopedLockFile,
            sourceIds: [sourceId],
            adapters: scopedAdapters,
            projectId: scope.projectId,
            trustedTargetRoots: targetRootOverrides.data,
          });
          if (!reconciled.ok) {
            return fail(
              reconciled.errors,
              [...prepared.warnings, ...reconciled.warnings],
            );
          }

          return ok(
            { actions: reconciled.data.actions },
            [...prepared.warnings, ...reconciled.warnings],
          );
          },
        );
        if (!scopedApply.ok) {
          return fail(scopedApply.errors, scopedApply.warnings);
        }

        const nextLockFile: LockFile = {
          ...lockFile,
          projections: [
            ...lockFile.projections.filter((projection) =>
              !(projection.projectId === scope.projectId && projection.sourceId === sourceId),
            ),
            ...scopedLockFile.projections.map((projection) => ({
              ...projection,
              projectId: scope.projectId,
            })),
          ],
        };
        const nextState = {
          ...state,
          lockFile: nextLockFile,
          preferences: nextPreferences,
        };
        await this.stateStore.writeState(nextState);
        const scopeSync = options.syncProjectScope === false
          ? undefined
          : await this.syncProjectScopeFiles(nextState, scope.projectId, this.projectScopeRegistry.resolvePolicy(nextPreferences, scope.projectId));
        const afterSnapshot: RuntimeAuthoritySnapshot = {
          manifest: nextState.manifest,
          lockFile: nextState.lockFile,
          preferences: nextState.preferences,
          collections: nextState.collections,
          state: nextState,
        };
        perfHooks?.onWrittenSnapshot?.(afterSnapshot);
        const freshState = await this.buildApplyDraftFreshState(sourceId, scope, afterSnapshot);
        return ok(
          {
            actions: scopedApply.data.actions,
            draft: appliedDraft,
            ...(freshState.summary ? { summary: freshState.summary } : {}),
            ...(freshState.inspect ? { inspect: freshState.inspect } : {}),
          },
          [...scopedApply.warnings, ...(scopeSync?.warnings ?? [])],
        );
      }

      const nextState = {
        ...state,
        lockFile: {
          ...lockFile,
          projections: lockFile.projections.filter((projection) =>
            !(projection.projectId === scope.projectId && projection.sourceId === sourceId),
          ),
        },
        preferences: nextPreferences,
      };
      await this.stateStore.writeState(nextState);
      const scopeSync = options.syncProjectScope === false
        ? undefined
        : await this.syncProjectScopeFiles(nextState, scope.projectId, this.projectScopeRegistry.resolvePolicy(nextPreferences, scope.projectId));
      const afterSnapshot: RuntimeAuthoritySnapshot = {
        manifest: nextState.manifest,
        lockFile: nextState.lockFile,
        preferences: nextState.preferences,
        collections: nextState.collections,
        state: nextState,
      };
      perfHooks?.onWrittenSnapshot?.(afterSnapshot);
      const freshState = await this.buildApplyDraftFreshState(sourceId, scope, afterSnapshot);
      return ok(
        {
          actions: [],
          draft: appliedDraft,
          ...(freshState.summary ? { summary: freshState.summary } : {}),
          ...(freshState.inspect ? { inspect: freshState.inspect } : {}),
        },
        [...prepared.warnings, ...(scopeSync?.warnings ?? [])],
      );
    }

    const state = initial.state;
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const projectProjections = lockFile.projections.filter((projection) => projection.projectId);
    lockFile.projections = lockFile.projections.filter((projection) => !projection.projectId);
    const prepared = this.prepareAuthorityManifestForDraft(manifest, lockFile, sourceId, draft);
    if (!prepared.ok) {
      return fail(prepared.errors, prepared.warnings);
    }

    const preferences = state.preferences;
    const reconciled = await this.reconcileAffectedSources(
      prepared.data.manifest,
      lockFile,
      sourceId,
      preferences,
      {
        // The planner still derives projected names from the full manifest, but a
        // protected import transaction may only mutate its own group.
        ...(transaction ? { transaction } : { previousManifest: state.manifest }),
      },
    );
    if (!reconciled.ok) {
      return fail(
        reconciled.errors,
        [...prepared.warnings, ...reconciled.warnings],
      );
    }
    const cleanupWarnings: Warning[] = [];
    const importedTargets = lockFile.sources[sourceId]?.importedFromTargets ?? [];
    const disabledImportedTargets = importedTargets.filter(
      (target) => !prepared.data.draft.enabledTargets.includes(target),
    );
    if (disabledImportedTargets.length > 0) {
      cleanupWarnings.push(
        ...await this.deploymentReconciler.cleanupImportedTargetPaths({
          manifest: prepared.data.manifest,
          lockFile,
          sourceIds: [sourceId],
          adapters: this.createAdaptersForPreferences(preferences),
          restrictedTargets: disabledImportedTargets,
        }),
      );
    }
    cleanupWarnings.push(
      ...await this.deploymentReconciler.cleanupDetachedTargetSymlinks({
        lockFile,
        sourceIds: [sourceId],
        adapters: this.createAdaptersForPreferences(preferences),
      }),
    );

    const nextState = {
      ...state,
      manifest: prepared.data.manifest,
      lockFile: {
        ...lockFile,
        projections: [...lockFile.projections, ...projectProjections],
      },
    };
    await this.stateStore.writeState(nextState);
    const afterSnapshot: RuntimeAuthoritySnapshot = {
      manifest: nextState.manifest,
      lockFile: nextState.lockFile,
      preferences: nextState.preferences,
      collections: nextState.collections,
      state: nextState,
    };
    perfHooks?.onWrittenSnapshot?.(afterSnapshot);

    const freshState = await this.buildApplyDraftFreshState(sourceId, scope, afterSnapshot);
    return ok(
      {
        actions: reconciled.data.actions,
        draft: prepared.data.draft,
        ...(freshState.summary ? { summary: freshState.summary } : {}),
        ...(freshState.inspect ? { inspect: freshState.inspect } : {}),
      },
      [
        ...prepared.warnings,
        ...reconciled.warnings,
        ...cleanupWarnings,
      ],
    );
  }

  private async buildApplyDraftFreshState(
    sourceId: string,
    scope: ProjectScope,
    providedView?: RuntimeAuthoritySnapshot,
  ): Promise<Pick<ApplyDraftResult, "summary" | "inspect">> {
    const inspected = await this.inspectSourceImpl(sourceId, scope, providedView);
    if (!inspected.ok) {
      return {};
    }

    return {
      summary: inspected.data.summary,
      inspect: inspected.data,
    };
  }

  private hasProjectedCards(state: StateStoreState) {
    return Boolean(state.manifest.virtualGroups || Object.values(state.manifest.bindings).some(binding => binding.enabledTargetsByLeafId));
  }

  private async prepareCardTargets(
    state: StateStoreState, mode: "enable" | "disable" | "only", ids: string[], targets?: string[], allSkills = false,
  ): Promise<Result<{ batch: GroupBatch; enabledSourceIds: string[]; disabledSourceIds: string[] }>> {
    const groups = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections);
    const requested = uniqueNonEmptyStrings(ids);
    for (const id of requested) {
      if (!groups.some(group => group.id === id)) return fail({ code: "SOURCE_NOT_FOUND", message: `Unknown group '${id}'.` });
    }
    const enabledSourceIds = mode === "disable" ? [] : requested;
    const disabledSourceIds = mode === "enable" ? [] : mode === "disable" ? requested
      : groups.filter(group => !requested.includes(group.id)).map(group => group.id);
    const affected = new Set<string>();
    const leafIds = new Set<string>();
    for (const group of groups) {
      const enable = enabledSourceIds.includes(group.id);
      if (!enable && !disabledSourceIds.includes(group.id)) continue;
      if (state.manifest.sources.find(source => source.id === group.id)?.ownership === "external") {
        return fail({ code: "SOURCE_EXTERNAL", message: `Cannot deploy external source '${group.id}'.` });
      }
      const current = draftForGroup(state.manifest, group);
      const selectedLeafIds = current.selectedLeafIds.length || !enable || !allSkills
        ? current.selectedLeafIds : group.leafs.map(leaf => leaf.id);
      const enabledTargets = enable ? targets?.length ? targets : current.enabledTargets : [];
      if (enable && !enabledTargets.length) return fail({ code: "TARGETS_REQUIRED", message: "Specify a target." });
      if (enable && !selectedLeafIds.length) return fail({ code: "SOURCE_SELECTION_REQUIRED", message: "Select at least one skill." });
      const draft = enable && !targets?.length ? { ...current, selectedLeafIds } : { selectedLeafIds, enabledTargets };
      for (const id of editProjectedDraft(state.manifest, state, group, draft)) affected.add(id);
      for (const leaf of group.leafs) leafIds.add(leaf.id);
    }
    const planned = await this.planGroupBatch(state, state.manifest, [...affected], { kind: "global" }, leafIds);
    if (!planned.ok) return fail(planned.errors, planned.warnings);
    return ok({ enabledSourceIds, disabledSourceIds, batch: planned.data });
  }

  private async updateSourceTargets(
    mode: "enable" | "disable" | "only",
    sourceIds: string[],
    targets?: DeploymentTargetId[],
    options: SourceTargetUpdateOptions = {},
  ): Promise<Result<SourceTargetUpdateResult>> {
    const state = await this.stateStore.readState();
    if (this.hasProjectedCards(state)) {
      const prepared = await this.prepareCardTargets(state, mode, sourceIds, targets, options.allSkills);
      if (!prepared.ok) return fail(prepared.errors, prepared.warnings);
      const { enabledSourceIds, disabledSourceIds, batch } = prepared.data;
      const applied = await commitGroupDeployment(this.stateStore, this.deploymentReconciler, state, [batch]);
      if (!applied.ok) return fail(applied.errors, applied.warnings);
      return ok({ enabledSourceIds, disabledSourceIds, actions: applied.data }, applied.warnings);
    }
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const preferences = state.preferences;
    const requestedSourceIds = uniqueNonEmptyStrings(sourceIds);
    const requestedSourceIdSet = new Set(requestedSourceIds);
    const allSourceIds = manifest.sources.map((source) => source.id);

    for (const sourceId of requestedSourceIds) {
      if (!manifest.sources.some((source) => source.id === sourceId)) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }
    }

    const requestedTargets = targets?.length ? uniqueNonEmptyStrings(targets) : undefined;
    if (requestedTargets) {
      const knownTargetIds = new Set(
        getMergedTargetDefinitions(
          preferences.customTargets,
          preferences.agentDisplayOrder,
          preferences.targetStrategyOverrides,
        ).map((target) => target.id),
      );
      const unknownTargets = requestedTargets.filter((target) => !knownTargetIds.has(target));
      if (unknownTargets.length > 0) {
        return fail({
          code: "TARGET_NOT_FOUND",
          message: `Unknown target id(s): ${unknownTargets.join(", ")}.`,
        });
      }
    }

    const enabledSourceIds = mode === "disable" ? [] : requestedSourceIds;
    const disabledSourceIds = mode === "only"
      ? allSourceIds.filter((sourceId) => !requestedSourceIdSet.has(sourceId))
      : mode === "disable"
        ? requestedSourceIds
        : [];
    const affectedSourceIds = [...new Set([...enabledSourceIds, ...disabledSourceIds])];
    const previousEnabledTargetsBySourceId = new Map(
      allSourceIds.map((sourceId) => [
        sourceId,
        this.getEnabledTargetsForSource(state.manifest, sourceId),
      ]),
    );
    const prepareWarnings: Warning[] = [];

    const currentDraftForSource = (sourceId: string): Result<DraftBinding> => {
      const sourceLock = lockFile.sources[sourceId];
      if (!sourceLock) {
        return fail({
          code: "SOURCE_LOCK_MISSING",
          message: `${sourceId} is missing from authority lock sources.`,
        });
      }

      const binding = manifest.bindings[sourceId];
      if (binding) {
        return ok(this.draftFromBinding(
          sourceId,
          this.bindingToSummary(binding, sourceLock.leafIds),
          lockFile,
        ));
      }

      return ok({
        selectedLeafIds: [...sourceLock.leafIds],
        enabledTargets: [],
      });
    };

    for (const sourceId of disabledSourceIds) {
      const currentDraft = currentDraftForSource(sourceId);
      if (!currentDraft.ok) {
        return fail(currentDraft.errors, currentDraft.warnings);
      }

      const prepared = this.prepareAuthorityManifestForDraft(manifest, lockFile, sourceId, {
        selectedLeafIds: currentDraft.data.selectedLeafIds,
        enabledTargets: [],
      });
      if (!prepared.ok) {
        return fail(prepared.errors, [...currentDraft.warnings, ...prepared.warnings]);
      }
      prepareWarnings.push(...currentDraft.warnings, ...prepared.warnings);
    }

    for (const sourceId of enabledSourceIds) {
      const currentDraft = currentDraftForSource(sourceId);
      if (!currentDraft.ok) {
        return fail(currentDraft.errors, currentDraft.warnings);
      }

      const enabledTargets = requestedTargets
        ? [...requestedTargets]
        : previousEnabledTargetsBySourceId.get(sourceId) ?? [];
      if (enabledTargets.length === 0) {
        return fail({
          code: "TARGETS_REQUIRED",
          message: `Source ${sourceId} has no existing targets. Pass --targets codex,cline.`,
        });
      }
      const selectedLeafIds = currentDraft.data.selectedLeafIds.length > 0
        ? currentDraft.data.selectedLeafIds
        : options.allSkills
          ? [...(lockFile.sources[sourceId]?.leafIds ?? [])]
          : [];

      const prepared = this.prepareAuthorityManifestForDraft(manifest, lockFile, sourceId, {
        selectedLeafIds,
        enabledTargets,
      });
      if (!prepared.ok) {
        return fail(prepared.errors, [...currentDraft.warnings, ...prepared.warnings]);
      }
      if (prepared.data.draft.selectedLeafIds.length === 0) {
        return fail({
          code: "SOURCE_SELECTION_REQUIRED",
          message: `Source ${sourceId} has no selected skills. Pass --all-skills to select all current skills before enabling targets.`,
        }, [...currentDraft.warnings, ...prepared.warnings]);
      }
      prepareWarnings.push(...currentDraft.warnings, ...prepared.warnings);
    }

    const previouslyProjectedSourceIds = lockFile.projections
      .filter((projection) => projection.status === "active")
      .map((projection) => projection.sourceId);
    const planSourceIds = allSourceIds.filter((sourceId) =>
      affectedSourceIds.includes(sourceId) ||
      this.hasActiveTargets(manifest, sourceId) ||
      previouslyProjectedSourceIds.includes(sourceId)
    );
    const reconciled = await this.deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: planSourceIds,
      adapters: this.createAdaptersForPreferences(preferences),
      preferences,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, [...prepareWarnings, ...reconciled.warnings]);
    }

    const cleanupWarnings: Warning[] = [];
    for (const sourceId of affectedSourceIds) {
      const importedTargets = lockFile.sources[sourceId]?.importedFromTargets ?? [];
      const nextTargets = this.getEnabledTargetsForSource(manifest, sourceId);
      const disabledImportedTargets = importedTargets.filter((target) =>
        !nextTargets.includes(target)
      );
      if (disabledImportedTargets.length > 0) {
        cleanupWarnings.push(
          ...await this.deploymentReconciler.cleanupImportedTargetPaths({
            manifest,
            lockFile,
            sourceIds: [sourceId],
            adapters: this.createAdaptersForPreferences(preferences),
            restrictedTargets: disabledImportedTargets,
          }),
        );
      }
    }
    cleanupWarnings.push(
      ...await this.deploymentReconciler.cleanupDetachedTargetSymlinks({
        lockFile,
        sourceIds: affectedSourceIds,
        adapters: this.createAdaptersForPreferences(preferences),
      }),
    );

    await this.stateStore.writeState({
      ...state,
      manifest,
      lockFile,
    });

    return ok(
      {
        enabledSourceIds,
        disabledSourceIds,
        actions: reconciled.data.actions,
      },
      [...prepareWarnings, ...reconciled.warnings, ...cleanupWarnings],
    );
  }

  private async expandGroupIds(ids: string[]): Promise<string[]> {
    if (!ids.some(id => id.startsWith("vg_"))) return ids;
    const state = await this.stateStore.readStateReadonly();
    if (!state) return ids;
    const groups = projectWorkspaceGroups(state.manifest, state.lockFile, state.collections);
    return [...new Set(ids.flatMap(id => {
      const group = groups.find(group => group.id === id && group.kind === "virtual-group");
      return group?.sources.length ? group.sources.map(source => source.sourceId) : [id];
    }))];
  }

  updateSource(id: string) { return this.updateSources([id]); }
  updateAll() { return this.updateSources(); }
  uninstallSource(id: string) { return this.uninstall([id]); }
  configure(id: string, draft: DraftBinding, scope?: ProjectScope) { return this.applyDraft(id, draft, scope); }
  applySourceConfiguration(id: string, draft: DraftBinding, scope?: ProjectScope) { return this.applyDraft(id, draft, scope); }

  async checkUpdates(options: SourceUpdateCheckOptions = {}): Promise<Result<UpdateCheckResult>> {
    return this.sourceUpdateCheckService.check(options.sourceIds ? { ...options, sourceIds: await this.expandGroupIds(options.sourceIds) } : options);
  }

  /** Dry-run update check: validates the recovery journal and never writes update cache or authority state. */
  async previewUpdateCheck(options: SourceUpdateCheckOptions = {}): Promise<Result<UpdateCheckResult>> {
    if (await this.hasActiveRecoveryJournal()) {
      return fail({
        code: "RECOVERY_REQUIRED",
        message: "An active recovery journal exists. Run a mutating command or doctor to complete recovery before planning.",
      });
    }
    return this.checkUpdates({ ...options, persistCache: false });
  }

  async updateSources(
    sourceIds?: string[],
    onProgress?: (progress: SourceUpdateProgress) => void,
    options: UpdateSourcesOptions = {},
  ): Promise<
    Result<SourceUpdateResult>
  > {
    return this.runAuditedMutation(
      "update-sources",
      { sourceIds: sourceIds ?? [] },
      async () => {
        const result = await this.updateSourcesImpl(sourceIds, onProgress, options);
        if (!result.ok) {
          return result;
        }
        const repaired = result.data.updated.filter((item) => item.repaired);
        return {
          result,
          auditDetails: {
            repairedSourceIds: repaired.map((item) => item.sourceId),
            repairReasons: repaired.map((item) => ({
              sourceId: item.sourceId,
              reason: item.repairReason,
            })),
            precheckFallbackSourceIds: result.data.precheckFallbackSourceIds ?? [],
          },
        };
      },
    );
  }

  private async updateSourcesImpl(
    sourceIds?: string[],
    onProgress?: (progress: SourceUpdateProgress) => void,
    options: UpdateSourcesOptions = {},
  ): Promise<Result<SourceUpdateResult>> {
    if (sourceIds) sourceIds = await this.expandGroupIds(sourceIds);
    const check = await this.sourceUpdateCheckService.check(sourceIds ? { sourceIds } : {});
    if (!check.ok) return fail(check.errors, check.warnings);

    const resolutions = new Map(
      (options.resolutions ?? []).map((resolution) => [`${resolution.sourceId}\0${resolution.leafId}`, resolution.action]),
    );
    const decisionsRequired: NonNullable<SourceUpdateResult["decisionsRequired"]> = [];
    const backups: NonNullable<SourceUpdateResult["backups"]> = [];
    for (const item of check.data.items) {
      if (item.status === "check-failed" || item.status === "unsupported") continue;
      const changed = item.localChanges.filter((change) => resolutions.get(`${item.sourceId}\0${change.leafId}`) !== "use-upstream");
      for (const change of changed) {
        decisionsRequired.push({
          sourceId: item.sourceId,
          leafId: change.leafId,
          reason: "changed-here",
          path: change.path,
        });
      }
      for (const diff of item.removed) {
        if (options.mode !== "apply-safe") continue;
        if (resolutions.get(`${item.sourceId}\0${diff.leafId}`) !== "use-upstream") {
          decisionsRequired.push({ sourceId: item.sourceId, leafId: diff.leafId, reason: "upstream-removed" });
        }
      }
    }
    if (decisionsRequired.length > 0) {
      return fail({
        code: "UPDATE_REQUIRES_DECISION",
        message: "Update was paused because local changes or upstream removals require an explicit resolution.",
      }, check.warnings, {
        status: "partial",
        updated: [],
        decisionsRequired,
      });
    }

    const transactionId = `update_${crypto.randomUUID()}`;
    for (const item of check.data.items) {
      for (const change of item.localChanges) {
        const action = resolutions.get(`${item.sourceId}\0${change.leafId}`);
        if (action !== "use-upstream") continue;
        try {
          const archived = await this.backupStore.archive({
            sourceId: item.sourceId,
            leafId: change.leafId,
            scope: change.scope === "source-checkout"
              ? "source-checkout"
              : change.scope === "project-target" ? "project-target" : "global-target",
            originalPath: change.path,
            ...(change.currentHash ? { originalContentHash: change.currentHash } : {}),
            reason: "changed-here",
            transactionId,
          });
          backups.push(...archived.records);
        } catch (error) {
          if (options.archive === "best-effort") continue;
          return fail({
            code: "UPDATE_BACKUP_FAILED",
            message: `Unable to archive local changes before updating '${item.sourceId}': ${String(error)}`,
          }, check.warnings, { status: "failed", updated: [], backups });
        }
      }
      for (const diff of item.removed) {
        if (resolutions.get(`${item.sourceId}\0${diff.leafId}`) !== "use-upstream") continue;
        for (const projection of item.affectedProjections.filter((candidate) => {
          const lock = check.data.items.find((candidateItem) => candidateItem.sourceId === item.sourceId);
          return lock !== undefined && candidate.targetPath.length > 0;
        })) {
          try {
            const archived = await this.backupStore.archive({
              sourceId: item.sourceId,
              leafId: diff.leafId,
              scope: projection.projectId ? "project-target" : "global-target",
              originalPath: projection.targetPath,
              reason: "upstream-removed",
              transactionId,
            });
            backups.push(...archived.records);
          } catch (error) {
            if (options.archive === "best-effort") continue;
            return fail({
              code: "UPDATE_BACKUP_FAILED",
              message: `Unable to archive removed skill '${diff.leafId}' before updating '${item.sourceId}': ${String(error)}`,
            }, check.warnings, { status: "failed", updated: [], backups });
          }
        }
      }
    }

    const updated = await this.sourceLifecycle.updateSources(sourceIds, onProgress);
    if (!updated.ok) return updated;
    return ok({ ...updated.data, ...(backups.length ? { backups } : {}) }, [...check.warnings, ...updated.warnings]);
  }

  previewCache(): Promise<Result<CachePlan>> {
    return previewCache(this.stateStore);
  }

  clearCache(digest: string, groups: CacheGroup[]): Promise<Result<CacheReceipt>> {
    return clearCache(this.stateStore, digest, groups);
  }

  async doctor(
    options: { projectPath?: string; includeProjectScope?: boolean; readonly?: boolean } = {},
  ): Promise<Result<DoctorReport>> {
    if (options.projectPath !== undefined) {
      return ok(await checkProjectHealth(options.projectPath, this.stateStore));
    }
    if (options.readonly) {
      return this.doctorReadonlyImpl();
    }
    return this.runAuditedMutation(
      "doctor",
      {},
      () => this.doctorImpl(),
    );
  }

  private async doctorReadonlyImpl(): Promise<Result<DoctorReport>> {
    try {
      const state = await this.stateStore.readStateReadonly();
      if (!state) {
        return ok(
          {
            scope: "global",
            status: "HEALTHY",
            issues: [],
          },
          [],
        );
      }
      const brokenSymlinks = await this.detectBrokenSymlinkIssues(state);
      const doctor = await this.doctorService.run(
        state.manifest,
        state.lockFile,
        state.preferences,
      );
      if (!doctor.ok) {
        return doctor;
      }
      const issues = [...brokenSymlinks, ...doctor.data.issues];
      const status =
        doctor.data.status === "BLOCKED"
          ? "BLOCKED"
          : issues.length > 0 && doctor.data.status === "HEALTHY"
            ? "PARTIAL"
            : doctor.data.status;
      return ok(
        {
          ...doctor.data,
          scope: "global",
          status,
          issues,
        },
        doctor.warnings,
      );
    } catch (error) {
      return fail({
        code: "DOCTOR_READONLY_FAILED",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  }

  private async doctorImpl(): Promise<Result<DoctorReport>> {
    const pruned = await this.pruneMissingCheckoutsImpl();
    if (!pruned.ok) {
      return fail(pruned.errors, pruned.warnings);
    }
    const preReconcileState = await this.stateStore.readState();
    const preReconcileBrokenSymlinks = await this.detectBrokenSymlinkIssues(preReconcileState);
    const reconciled = await this.sourceAuthorityService.reconcileInventory();
    if (!reconciled.ok) {
      return fail(reconciled.errors, reconciled.warnings);
    }
    const state = await this.stateStore.readState();
    const orphanWarnings = await this.deploymentReconciler.cleanupOrphanTargetSymlinks({
      manifest: state.manifest,
      lockFile: state.lockFile,
      adapters: this.createAdaptersForPreferences(state.preferences),
      stateRoot: this.store.rootPath,
    });
    const doctor = await this.doctorService.run(
      state.manifest,
      state.lockFile,
      state.preferences,
    );
    if (!doctor.ok) {
      return doctor;
    }
    return ok(
      {
        ...doctor.data,
        issues: [...preReconcileBrokenSymlinks, ...doctor.data.issues],
      },
      [...pruned.warnings, ...reconciled.warnings, ...orphanWarnings, ...doctor.warnings],
    );
  }

  async projectScopeStatus(options: {
    projectId?: string;
    projectPath?: string;
    includeWorktrees?: boolean;
  } = {}): Promise<Result<{ scopeStatus: ProjectScopeStatus }>> {
    try {
      const state = await this.stateStore.readStateReadonly();
      const project = options.projectId
        ? state?.preferences.recentProjects.find((item) => item.projectId === options.projectId)
        : options.projectPath
          ? state?.preferences.recentProjects.find((item) => item.projectPath && path.resolve(item.projectPath) === path.resolve(options.projectPath!))
          : undefined;
      const projectPath = project?.projectPath ?? options.projectPath;
      if (!projectPath) {
        return fail({ code: "PROJECT_NOT_FOUND", message: "A registered projectId or projectPath is required." });
      }
      const projectId = project?.projectId ?? options.projectId ?? path.resolve(projectPath);
      const policy = this.projectScopeRegistry.resolvePolicy(state?.preferences ?? this.emptyPreferencesForScope(), projectId);
      const status = await this.projectScopeSyncService.status({
        projectId,
        projectPath,
        policy,
        projections: state?.lockFile.projections ?? [],
      });
      return ok({ scopeStatus: status.status }, status.warnings);
    } catch (error) {
      return fail({ code: "PROJECT_SCOPE_STATUS_FAILED", message: error instanceof Error ? error.message : String(error) });
    }
  }

  async syncProjectScope(input: {
    projectId: string;
    mode?: "check" | "apply" | "cleanup";
    includeWorktrees?: boolean;
    expectedPolicyUpdatedAt?: string;
  }): Promise<Result<{ scopeStatus: ProjectScopeStatus; mutations: unknown[] }>> {
    if ((input.mode ?? "apply") === "check") {
      return this.checkProjectScopeSync(input.projectId, input.expectedPolicyUpdatedAt);
    }
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      const project = state.preferences.recentProjects.find((item) => item.projectId === input.projectId);
      if (!project?.projectPath) return fail({ code: "PROJECT_NOT_FOUND", message: `Project '${input.projectId}' is not registered or has no usable path.` });
      const policy = this.projectScopeRegistry.resolvePolicy(state.preferences, input.projectId);
      if (input.expectedPolicyUpdatedAt !== undefined && policy.updatedAt !== input.expectedPolicyUpdatedAt) {
        return fail({ code: "PROJECT_SCOPE_POLICY_CONFLICT", message: `Project scope policy '${input.projectId}' changed while the operation was in progress.` });
      }
      const synced = await this.syncProjectScopeFiles(state, input.projectId, policy);
      if (!synced.ok) return fail(synced.errors, synced.warnings);
      return ok({ scopeStatus: synced.data.scopeStatus, mutations: synced.data.mutations }, synced.warnings);
    });
  }

  /** Dry-run project sync: validates recovery and returns the pure-read check result. */
  async previewProjectScopeSync(input: {
    projectId: string;
  }): Promise<Result<{ scopeStatus: ProjectScopeStatus; mutations: unknown[] }>> {
    if (await this.hasActiveRecoveryJournal()) {
      return fail({
        code: "RECOVERY_REQUIRED",
        message: "An active recovery journal exists. Run a mutating command or doctor to complete recovery before planning.",
      });
    }
    return this.checkProjectScopeSync(input.projectId);
  }

  private async checkProjectScopeSync(
    projectId: string,
    expectedPolicyUpdatedAt?: string,
  ): Promise<Result<{ scopeStatus: ProjectScopeStatus; mutations: unknown[] }>> {
    const state = await this.stateStore.readStateReadonly();
    if (!state) {
      return fail({ code: "PROJECT_NOT_FOUND", message: `Project '${projectId}' is not registered or has no usable path.` });
    }
    const project = state.preferences.recentProjects.find((item) => item.projectId === projectId);
    if (!project?.projectPath) {
      return fail({ code: "PROJECT_NOT_FOUND", message: `Project '${projectId}' is not registered or has no usable path.` });
    }
    const policy = this.projectScopeRegistry.resolvePolicy(state.preferences, projectId);
    if (expectedPolicyUpdatedAt !== undefined && policy.updatedAt !== expectedPolicyUpdatedAt) {
      return fail({ code: "PROJECT_SCOPE_POLICY_CONFLICT", message: `Project scope policy '${projectId}' changed while the operation was in progress.` });
    }
    const status = await this.projectScopeSyncService.status({
      projectId,
      projectPath: project.projectPath,
      policy,
      projections: state.lockFile.projections,
    });
    return ok({ scopeStatus: status.status, mutations: [] }, status.warnings);
  }

  async setProjectSkillOverride(input: {
    projectId: string;
    target: "claude-code";
    entries: Array<{ sourceId: string; leafId: string; skillName: string; state: "off" | "inherit" }>;
    expectedPolicyUpdatedAt?: string;
  }): Promise<Result<{ scopeStatus: ProjectScopeStatus; mutations: unknown[] }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      const project = state.preferences.recentProjects.find((item) => item.projectId === input.projectId);
      if (!project?.projectPath) return fail({ code: "PROJECT_NOT_FOUND", message: `Project '${input.projectId}' is not registered or has no usable path.` });
      const previousPolicy = this.projectScopeRegistry.resolvePolicy(state.preferences, input.projectId);
      if (input.expectedPolicyUpdatedAt !== undefined && previousPolicy.updatedAt !== input.expectedPolicyUpdatedAt) {
        return fail({ code: "PROJECT_SCOPE_POLICY_CONFLICT", message: `Project scope policy '${input.projectId}' changed while the operation was in progress.` });
      }
      const nextEntries = new Map(previousPolicy.skillOverrides.map((entry) => [`${entry.sourceId}\0${entry.leafId}\0${entry.skillName}`, entry]));
      const now = new Date().toISOString();
      for (const entry of input.entries) {
        const key = `${entry.sourceId}\0${entry.leafId}\0${entry.skillName}`;
        if (entry.state === "inherit") nextEntries.delete(key);
        else nextEntries.set(key, {
          sourceId: entry.sourceId,
          leafId: entry.leafId,
          target: input.target,
          skillName: entry.skillName,
          state: "off",
          ownership: "skillflow",
          lastAppliedValue: "off",
          updatedAt: now,
        });
      }
      const policy = {
        ...previousPolicy,
        skillOverrides: [...nextEntries.values()],
        updatedAt: now,
      } satisfies ProjectScopePolicy;
      const preferences = this.projectScopeRegistry.commitPolicy(state.preferences, policy, input.expectedPolicyUpdatedAt);
      if (!preferences) return fail({ code: "PROJECT_SCOPE_POLICY_CONFLICT", message: `Project scope policy '${input.projectId}' changed while the operation was in progress.` });
      const nextState = { ...state, preferences };
      await this.stateStore.writeState(nextState);
      const synced = await this.syncProjectScopeFiles(nextState, input.projectId, policy, previousPolicy.skillOverrides);
      if (!synced.ok) return fail(synced.errors, synced.warnings);
      return ok({ scopeStatus: synced.data.scopeStatus, mutations: synced.data.mutations }, synced.warnings);
    });
  }

  private async syncProjectScopeFiles(
    state: RuntimeAuthoritySnapshot["state"],
    projectId: string,
    policy: ProjectScopePolicy,
    ownedSkillOverrides: ProjectSkillOverride[] = policy.skillOverrides,
    projectPathOverride?: string,
  ): Promise<Result<{ scopeStatus: ProjectScopeStatus; mutations: unknown[] }>> {
    const project = state.preferences.recentProjects.find((item) => item.projectId === projectId);
    const projectPath = projectPathOverride ?? project?.projectPath;
    if (!projectPath) return fail({ code: "PROJECT_NOT_FOUND", message: `Project '${projectId}' is not registered or has no usable path.` });
    const synced = await this.projectScopeSyncService.sync({
      projectId,
      projectPath,
      policy,
      projections: state.lockFile.projections,
      ownedSkillOverrides,
    });
    const warnings = [
      ...synced.warnings,
      ...synced.errors.map((error) => ({ code: error.code, message: error.message })),
    ];
    const evidence = synced.evidence.map((entry) => ({
      projectId,
      role: entry.role,
      path: entry.path,
      ownership: "skillflow" as const,
      ...(entry.beforeFingerprint ? { beforeFingerprint: entry.beforeFingerprint } : {}),
      ...(entry.mutationFingerprint ? { mutationFingerprint: entry.mutationFingerprint } : {}),
      updatedAt: new Date().toISOString(),
    }));
    const latest = await this.stateStore.readState();
    const nextLock = {
      ...latest.lockFile,
      projectFileEvidence: [
        ...(latest.lockFile.projectFileEvidence ?? []).filter((item) => item.projectId !== projectId),
        ...evidence,
      ],
    };
    if (JSON.stringify(nextLock) !== JSON.stringify(latest.lockFile)) {
      await this.stateStore.writeState({ ...latest, lockFile: nextLock });
    }
    const status = await this.projectScopeSyncService.status({ projectId, projectPath, policy, projections: nextLock.projections });
    return ok({ scopeStatus: status.status, mutations: evidence }, warnings);
  }

  private emptyPreferencesForScope(): PreferencesFile {
    return {
      schemaVersion: 2,
      migrationGeneration: "mg_unregistered" as PreferencesFile["migrationGeneration"],
      pinnedSourceIds: [],
      selectedProjectScope: { kind: "global" },
      recentProjects: [],
      projectSourceDrafts: {},
      customTargets: [],
      agentDisplayOrder: [],
      projectScopePolicies: {},
    };
  }

  private async detectBrokenSymlinkIssues(state: {
    manifest: ManifestFile;
    lockFile: LockFile;
  }): Promise<DoctorIssue[]> {
    const issues: DoctorIssue[] = [];
    for (const projection of state.lockFile.projections) {
      if (projection.status !== "active" || projection.strategy !== "symlink") {
        continue;
      }
      const stats = await fs.lstat(projection.targetPath).catch(() => undefined);
      if (!stats?.isSymbolicLink()) {
        continue;
      }
      const broken = await fs.stat(projection.targetPath).then(
        () => false,
        () => true,
      );
      if (!broken) {
        continue;
      }
      const source = state.manifest.sources.find((item) => item.id === projection.sourceId);
      const leaf = state.lockFile.leafInventory.find((item) => item.id === projection.leafId);
      issues.push({
        severity: "error",
        sourceId: projection.sourceId,
        ...(source ? { sourceLabel: source.displayName } : {}),
        target: projection.target,
        leafId: projection.leafId,
        ...(leaf ? { leafLabel: leaf.linkName } : {}),
        code: "BROKEN_SYMLINK",
        message: "Projected symlink is broken.",
      });
    }
    return issues;
  }

  async repairTargets(sourceIds?: string[]): Promise<Result<{ actions: DeploymentAction[] }>> {
    return this.runSerializedMutation(() => this.repairTargetsImpl(sourceIds));
  }

  async applyTargets(sourceIds?: string[]): Promise<Result<{ actions: DeploymentAction[] }>> {
    return this.runSerializedMutation(() => this.repairTargetsImpl(sourceIds));
  }

  async inspectTargetStatus(sourceIds?: string[]): Promise<Result<{ diagnostics: Diagnostic[] }>> {
    return this.runSerializedMutation(() => this.inspectTargetStatusImpl(sourceIds));
  }

  private async repairTargetsImpl(
    sourceIds?: string[],
  ): Promise<Result<{ actions: DeploymentAction[] }>> {
    const state = await this.stateStore.readState();
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const preferences = state.preferences;
    const adapters = this.createAdaptersForPreferences(preferences);
    const warnings: Warning[] = [];

    const requestedIds = sourceIds?.length
      ? await this.expandGroupIds(sourceIds)
      : manifest.sources.map((source) => source.id);
    for (const sourceId of requestedIds) {
      const source = manifest.sources.find((item) => item.id === sourceId);
      if (!source) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }
      if (source.ownership === "external" && sourceIds?.length) {
        return fail({
          code: "SOURCE_EXTERNAL",
          message: `Skills group '${sourceId}' is externally managed and cannot be repaired.`,
        });
      }
    }
    for (const sourceId of requestedIds) {
      const sourceLock = lockFile.sources[sourceId];
      if (
        sourceLock?.importMode === "bootstrap-detected" &&
        !this.hasActiveTargets(manifest, sourceId) &&
        !lockFile.projections.some((projection) =>
          projection.sourceId === sourceId && projection.status === "active"
        )
      ) {
        warnings.push({
          code: "REPAIR_TARGETS_SKIPPED_BOOTSTRAP_IMPORTED",
          message: `Skipped imported-only bootstrap source '${sourceId}' because it has no managed projection to repair.`,
        });
      }
    }
    const unknownTargetActions = this.blockUnknownTargetProjections(lockFile, requestedIds, adapters);
    const unknownTargetKeys = new Set(
      unknownTargetActions.map((action) =>
        this.projectionKey(action.sourceId, action.leafId, action.target)
      ),
    );
    lockFile.projections = lockFile.projections.map((projection) =>
      unknownTargetKeys.has(this.projectionKey(projection.sourceId, projection.leafId, projection.target))
        ? {
            ...projection,
            status: "blocked" as const,
            updatedAt: new Date().toISOString(),
          }
        : projection,
    );

    const planSourceIds = requestedIds.filter(
      (sourceId) =>
        manifest.sources.find((source) => source.id === sourceId)?.ownership !== "external" &&
        (this.hasActiveTargets(manifest, sourceId) ||
        lockFile.projections.some((projection) =>
          projection.sourceId === sourceId &&
          projection.status === "active" &&
          !unknownTargetKeys.has(this.projectionKey(projection.sourceId, projection.leafId, projection.target))
        )),
    );
    const reconciled = await this.deploymentReconciler.reconcile({
      manifest,
      lockFile,
      sourceIds: planSourceIds,
      adapters,
      preferences,
    });
    if (!reconciled.ok) {
      return fail(reconciled.errors, [...warnings, ...reconciled.warnings]);
    }

    await this.stateStore.writeState({
      ...state,
      manifest,
      lockFile,
    });
    return ok(
      { actions: [...reconciled.data.actions, ...unknownTargetActions] },
      [...warnings, ...reconciled.warnings],
    );
  }

  private async inspectTargetStatusImpl(
    sourceIds?: string[],
  ): Promise<Result<{ diagnostics: Diagnostic[] }>> {
    const state = await this.stateStore.readState();
    const manifest = this.cloneAuthorityManifest(state.manifest);
    const lockFile = this.cloneLockFile(state.lockFile);
    const preferences = state.preferences;
    const adapters = this.createAdaptersForPreferences(preferences);
    const requestedIds = sourceIds?.length
      ? sourceIds
      : manifest.sources.map((source) => source.id);
    for (const sourceId of requestedIds) {
      if (!manifest.sources.some((source) => source.id === sourceId)) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }
    }

    const unknownTargetActions = this.blockUnknownTargetProjections(lockFile, requestedIds, adapters);
    const planSourceIds = requestedIds.filter((sourceId) =>
      this.hasActiveTargets(manifest, sourceId) ||
      lockFile.projections.some((projection) =>
        projection.sourceId === sourceId && projection.status === "active"
      )
    );
    const planned = await this.planForSources(manifest, lockFile, planSourceIds, preferences, adapters);
    if (!planned.ok) {
      return fail(planned.errors, planned.warnings);
    }

    const diagnostics: Diagnostic[] = [
      ...this.deploymentActionDiagnostics(unknownTargetActions),
      ...planned.data.actions
        .filter((action) => action.kind !== "noop")
        .map((action) => ({
          code: "TARGET_PROJECTION_DRIFT",
          message: `Projection for '${action.sourceId}:${action.leafId}' on '${action.target}' needs ${action.kind}.`,
          retryable: true,
          details: {
            sourceId: action.sourceId,
            leafId: action.leafId,
            target: action.target,
            action: action.kind,
            targetPath: action.targetPath,
            ...(action.previousTargetPath ? { previousTargetPath: action.previousTargetPath } : {}),
          },
        })),
    ];
    return ok({ diagnostics }, planned.warnings);
  }

  private blockUnknownTargetProjections(
    lockFile: LockFile,
    sourceIds: string[],
    adapters: ChannelAdapter[],
  ): DeploymentAction[] {
    const knownTargets = new Set(adapters.map((adapter) => adapter.target));
    const requested = new Set(sourceIds);
    return lockFile.projections
      .filter((projection) =>
        projection.status === "active" &&
        requested.has(projection.sourceId) &&
        !knownTargets.has(projection.target)
      )
      .map((projection) => {
        const leaf = lockFile.leafInventory.find((item) => item.id === projection.leafId);
        return {
          kind: "blocked" as const,
          sourceId: projection.sourceId,
          leafId: projection.leafId,
          target: projection.target,
          strategy: projection.strategy,
          sourcePath: leaf?.absolutePath ?? "",
          targetPath: projection.targetPath,
          ...(projection.targetRootPath ? { targetRootPath: projection.targetRootPath } : {}),
          reason: `Target '${projection.target}' is not configured.`,
          contentHash: leaf?.contentHash ?? projection.contentHash,
          diagnostics: [{
            code: "TARGET_UNKNOWN",
            message: `Target '${projection.target}' is not configured.`,
            retryable: false,
            details: {
              sourceId: projection.sourceId,
              leafId: projection.leafId,
              target: projection.target,
              targetPath: projection.targetPath,
            },
          }],
        };
      });
  }

  private deploymentActionDiagnostics(actions: DeploymentAction[]): Diagnostic[] {
    return actions.flatMap((action) => {
      const diagnostics = (action as DeploymentAction & { diagnostics?: Diagnostic[] }).diagnostics;
      return diagnostics ?? [];
    });
  }

  private projectionKey(sourceId: string, leafId: string, target: DeploymentTargetId): string {
    return `${sourceId}\0${leafId}\0${target}`;
  }

  async repairSource(sourceIds?: string[]): Promise<Result<SourceUpdateResult>> {
    return this.runSerializedMutation(() => this.repairSourceImpl(sourceIds));
  }

  private async repairSourceImpl(sourceIds?: string[]): Promise<Result<SourceUpdateResult>> {
    return this.sourceAuthorityService.updateSources(sourceIds);
  }

  async repairState(
    sourceIds?: string[],
  ): Promise<Result<{ repairedSourceIds: string[]; removedDeploymentCount: number }>> {
    return this.runSerializedMutation(() => this.repairStateImpl(sourceIds));
  }

  private async repairStateImpl(
    sourceIds?: string[],
  ): Promise<Result<SourceRepairStateResult>> {
    return this.sourceLifecycle.repairState(
      sourceIds,
      () => this.pruneMissingCheckoutsImpl(),
    );
  }

  async uninstall(
    sourceIds: string[],
    options: SourceUninstallOptions = {},
  ): Promise<
    Result<SourceUninstallResult>
  > {
    return this.runAuditedMutation(
      "uninstall",
      { sourceIds, ...(options.disposition ? { disposition: options.disposition } : {}) },
      () => this.uninstallImpl(sourceIds, options),
    );
  }

  private async uninstallImpl(
    sourceIds: string[],
    options: SourceUninstallOptions = {},
  ): Promise<Result<SourceUninstallResult>> {
    const result = await this.sourceLifecycle.uninstall(sourceIds, options);
    if (!result.ok) {
      return result;
    }

    const state = await this.stateStore.readState();
    const projectSourceDrafts = this.projectScopeRegistry.pruneMissingSources(
      state.preferences.projectSourceDrafts,
      new Set(state.manifest.sources.map((source) => source.id)),
    );
    await this.stateStore.writeState({
      ...state,
      preferences: {
        ...state.preferences,
        projectSourceDrafts,
      },
    });
    return result;
  }

  async upsertProject(input: {
    projectId?: string;
    projectPath: string;
    title?: string;
  }): Promise<Result<{
    project: RecentProject;
    recentProjects: RecentProject[];
    selectedProjectScope: ProjectScope;
  }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      try {
        const upserted = await this.projectScopeRegistry.upsertProject(state.preferences, input);
        const nextState = {
          ...state,
          preferences: upserted.preferences,
        };
        await this.stateStore.writeState(nextState);
        return ok({
          project: upserted.project,
          recentProjects: upserted.preferences.recentProjects,
          selectedProjectScope: upserted.preferences.selectedProjectScope,
        });
      } catch (error) {
        return fail({
          code: "PROJECT_UPSERT_FAILED",
          message: error instanceof Error ? error.message : String(error),
        });
      }
    });
  }

  async forgetProject(projectId: string): Promise<Result<{
    recentProjects: RecentProject[];
    selectedProjectScope: ProjectScope;
    projectDrafts: ScopedSourceDrafts;
    projectCleanup: {
      status: "complete" | "unavailable" | "none";
      removedProjectionCount: number;
      message?: string;
    };
  }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      const normalizedProjectId = projectId.trim();
      if (!normalizedProjectId) {
        return fail({
          code: "PROJECT_ID_REQUIRED",
          message: "Project id cannot be empty.",
        });
      }

      const cleanup = await this.forgetProjectDeployments(state, normalizedProjectId);
      const project = state.preferences.recentProjects.find((item) => item.projectId === normalizedProjectId);
      const previousPolicy = this.projectScopeRegistry.resolvePolicy(state.preferences, normalizedProjectId);
      const preferences = this.projectScopeRegistry.forgetProject(
        state.preferences,
        normalizedProjectId,
      );
      const nextState = {
        ...state,
        lockFile: cleanup.lockFile,
        preferences,
      };
      await this.stateStore.writeState(nextState);
      const scopeCleanup = project?.projectPath
        ? await this.syncProjectScopeFiles(
          nextState,
          normalizedProjectId,
          { ...previousPolicy, exclude: { ...previousPolicy.exclude, enabled: false }, skillOverrides: [] },
          previousPolicy.skillOverrides,
          project.projectPath,
        )
        : undefined;
      return ok({
        recentProjects: preferences.recentProjects,
        selectedProjectScope: preferences.selectedProjectScope,
        projectDrafts: projectDraftsForCards(nextState, this.projectDraftsForPreferences(preferences)),
        projectCleanup: {
          ...cleanup.result,
          ...(scopeCleanup?.warnings.length ? { message: scopeCleanup.warnings.map((warning) => warning.message).join(" ") } : {}),
        },
      }, scopeCleanup?.warnings ?? []);
    });
  }

  async selectProjectScope(scope: ProjectScope): Promise<Result<{
    selectedProjectScope: ProjectScope;
    recentProjects: RecentProject[];
  }>> {
    return this.runSerializedMutation(async () => {
      const state = await this.stateStore.readState();
      try {
        const preferences = this.projectScopeRegistry.selectScope(state.preferences, scope);
        await this.stateStore.writeState({ ...state, preferences });
        return ok({
          selectedProjectScope: preferences.selectedProjectScope,
          recentProjects: preferences.recentProjects,
        }, []);
      } catch (error) {
        return fail({
          code: "PROJECT_SCOPE_NOT_FOUND",
          message: error instanceof Error ? error.message : String(error),
        });
      }
    });
  }

  private async forgetProjectDeployments(
    state: RuntimeAuthoritySnapshot["state"],
    projectId: string,
  ): Promise<{
    lockFile: LockFile;
    result: {
      status: "complete" | "unavailable" | "none";
      removedProjectionCount: number;
      message?: string;
    };
  }> {
    const project = state.preferences.recentProjects.find((item) => item.projectId === projectId);
    const persistedProjectProjections = state.lockFile.projections.filter((projection) =>
      projection.status === "active"
      && (
        projection.projectId === projectId
        || (
          Boolean(project?.projectPath)
          && projection.targetRootPath
          && isPathInside(project?.projectPath ?? "", projection.targetRootPath)
          && isPathInside(projection.targetRootPath, projection.targetPath)
        )
      ),
    );
    if (!project?.projectPath && persistedProjectProjections.length === 0) {
      return {
        lockFile: state.lockFile,
        result: {
          status: "unavailable",
          removedProjectionCount: 0,
          message: "The project path is unavailable, so project-local deployment files could not be inspected.",
        },
      };
    }

    const discoveredProjectDeployments: DeploymentSummaryRecord[] = [];
    const usableProjectPath = project?.projectPath
      ? await resolveUsableProjectPath(project.projectPath)
      : null;
    if (usableProjectPath) {
      const projectDrafts = state.preferences.projectSourceDrafts[projectId] ?? {};
      const adapters = this.createAdaptersForPreferences(state.preferences);
      for (const [sourceId, draft] of Object.entries(projectDrafts)) {
        const targets = bindingTargets(draft);
        if (targets.length === 0) {
          continue;
        }
        const targetRootOverrides = await this.resolveProjectTargetRootOverrides(
          { kind: "project", projectId },
          targets,
          state.preferences,
        );
        if (!targetRootOverrides.ok) {
          continue;
        }
        const prepared = this.prepareAuthorityManifestForDraft(
          this.cloneAuthorityManifest(state.manifest),
          state.lockFile,
          sourceId,
          draft,
        );
        if (!prepared.ok) {
          continue;
        }
        discoveredProjectDeployments.push(
          ...await this.findScopedDeploymentsOnDisk(
            prepared.data.manifest,
            state.lockFile,
            sourceId,
            targetRootOverrides.data,
            adapters,
          ),
        );
      }
    } else if (persistedProjectProjections.length === 0) {
      return {
        lockFile: state.lockFile,
        result: {
          status: "unavailable",
          removedProjectionCount: 0,
          message: `Project path '${project?.projectPath ?? projectId}' is unavailable, so project-local deployment files could not be inspected.`,
        },
      };
    }

    const projectDeployments = [
      ...persistedProjectProjections.map((projection) => this.deploymentSummaryFromProjection(projection)),
      ...discoveredProjectDeployments,
    ];
    const uniqueProjectDeployments = Array.from(
      new Map(projectDeployments.map((deployment) => [
        `${deployment.target}|${deployment.targetPath}`,
        deployment,
      ])).values(),
    );
    if (uniqueProjectDeployments.length === 0) {
      return {
        lockFile: state.lockFile,
        result: { status: "complete", removedProjectionCount: 0 },
      };
    }

    let cleanupFailed = false;
    const removablePersistedProjections = new Set<ProjectionRecord>();
    const removedTargetPaths = new Set<string>();
    for (const deployment of uniqueProjectDeployments) {
      const matchingPersistedProjections = persistedProjectProjections.filter((projection) =>
        projection.targetPath === deployment.targetPath
        && projection.sourceId === deployment.sourceId
        && projection.leafId === deployment.leafId
        && projection.target === deployment.target,
      );
      const hasPersistentOwner = state.lockFile.projections.some((candidate) =>
        candidate.targetPath === deployment.targetPath
        && !matchingPersistedProjections.includes(candidate),
      );
      if (hasPersistentOwner) {
        for (const projection of matchingPersistedProjections) {
          removablePersistedProjections.add(projection);
        }
        continue;
      }
      try {
        await removePath(deployment.targetPath);
        removedTargetPaths.add(deployment.targetPath);
        for (const projection of matchingPersistedProjections) {
          removablePersistedProjections.add(projection);
        }
      } catch {
        cleanupFailed = true;
      }
    }

    return {
      lockFile: {
        ...state.lockFile,
        projections: state.lockFile.projections.filter((projection) =>
          !removablePersistedProjections.has(projection),
        ),
      },
      result: {
        status: cleanupFailed ? "unavailable" : "complete",
        removedProjectionCount: removedTargetPaths.size,
        ...(cleanupFailed
          ? { message: `Some project-local deployment files for project '${projectId}' could not be removed.` }
          : {}),
      },
    };
  }

  private uniqueCollectionSourceId(
    displayName: string,
    manifest: ManifestFile,
    collections: CollectionsFile,
  ): string {
    const baseId = deriveSourceId(displayName) || "skill-collection";
    const usedIds = new Set([
      ...manifest.sources.map((source) => source.id),
      ...Object.keys(manifest.bindings),
      ...Object.keys(collections.collections),
    ]);
    let candidate = baseId;
    let suffix = 2;
    while (usedIds.has(candidate)) {
      candidate = `${baseId}-${suffix}`;
      suffix += 1;
    }
    return candidate;
  }

  private validateCollectionSkillRefs(
    skills: CollectionSkillRef[],
    manifest: ManifestFile,
    lockFile: LockFile,
  ): Result<CollectionSkillRef[]> {
    const includedSkills: CollectionSkillRef[] = [];
    const seen = new Set<string>();

    for (const skill of skills) {
      const sourceId = skill.sourceId.trim();
      const leafId = skill.leafId.trim();
      const source = manifest.sources.find((item) => item.id === sourceId);
      if (!source) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Skills group id '${sourceId}' is not registered.`,
        });
      }

      const sourceLock = lockFile.sources[sourceId];
      if (!sourceLock) {
        return fail({
          code: "SOURCE_LOCK_MISSING",
          message: `${sourceId} is missing from authority lock sources.`,
        });
      }

      const leaf = lockFile.leafInventory.find((item) => item.id === leafId);
      if (!leaf || leaf.sourceId !== sourceId || !sourceLock.leafIds.includes(leafId)) {
        return fail({
          code: "LEAF_NOT_FOUND",
          message: `Skill leaf '${leafId}' is not registered in skills group '${sourceId}'.`,
        });
      }

      const key = `${sourceId}\0${leafId}`;
      if (seen.has(key)) {
        continue;
      }
      seen.add(key);
      includedSkills.push({ sourceId, leafId });
    }

    return ok(includedSkills);
  }

  private findCollectionSkillNameConflict(
    skills: CollectionSkillRef[],
    lockFile: LockFile,
  ): { code: string; message: string } | undefined {
    const refsByName = new Map<string, Array<{ sourceId: string; leaf: LeafRecord }>>();

    for (const skill of skills) {
      const leaf = lockFile.leafInventory.find((item) => item.id === skill.leafId);
      if (!leaf) {
        continue;
      }
      const projectedName = leaf.linkName.trim();
      if (!projectedName) {
        continue;
      }
      refsByName.set(projectedName, [
        ...(refsByName.get(projectedName) ?? []),
        { sourceId: skill.sourceId, leaf },
      ]);
    }

    const duplicates = [...refsByName.entries()].filter(([, refs]) => refs.length > 1);
    if (duplicates.length === 0) {
      return undefined;
    }

    return {
      code: "COLLECTION_SKILL_NAME_CONFLICT",
      message: `Collection contains duplicate projected skill names: ${
        duplicates
          .map(([name, refs]) =>
            `${name} (${refs.map((ref) => `${ref.sourceId}:${ref.leaf.relativePath}`).join(", ")})`
          )
          .join("; ")
      }.`,
    };
  }

  private async materializeCollectionMembers(
    collectionId: string,
    skills: CollectionSkillRef[],
    manifest: ManifestFile,
    lockFile: LockFile,
    migrationGeneration: ManifestFile["migrationGeneration"],
    now: string,
  ): Promise<Result<{
    collectionRoot: string;
    members: SkillCollectionRecord["members"];
    leafs: LeafRecord[];
  }>> {
    try {
      const materialized = await materializeSkillCollectionMembers({
        stateRoot: this.stateStore.rootPath,
        collectionId,
        refs: skills,
        migrationGeneration,
        capturedAt: now,
        resolveOrigin: async (ref, index) => {
          const originSource = manifest.sources.find((source) => source.id === ref.sourceId);
          const originLock = lockFile.sources[ref.sourceId];
          const originLeaf = lockFile.leafInventory.find(
            (leaf) => leaf.id === ref.leafId && leaf.sourceId === ref.sourceId,
          );
          if (!originSource || !originLock || !originLeaf) {
            throw new SkillCollectionMemberOriginMissingError(collectionId, ref);
          }

          const label = originLeaf.title || originLeaf.linkName || `member-${index + 1}`;
          return {
            sourceId: ref.sourceId,
            leafId: ref.leafId,
            sourceLocator: originSource.locator,
            canonicalLocator: originLock.canonicalLocator,
            repoPath: originLeaf.relativePath,
            contentHashAtCapture: originLeaf.contentHash,
            sourcePath: originLeaf.absolutePath,
            title: label,
            description: originLeaf.description ?? "",
            selectorAliases: [originLeaf.id, originLeaf.relativePath],
          };
        },
      });

      return ok({
        collectionRoot: materialized.collectionRoot,
        members: materialized.members,
        leafs: materialized.leafs,
      });
    } catch (error) {
      if (error instanceof SkillCollectionMemberOriginMissingError) {
        return fail({
          code: "COLLECTION_MEMBER_ORIGIN_MISSING",
          message: `Skill leaf '${error.ref.leafId}' is not available for collection '${collectionId}'.`,
        });
      }
      return fail({
        code: "COLLECTION_MATERIALIZATION_FAILED",
        message: `Unable to materialize collection '${collectionId}': ${String(error)}`,
      });
    }
  }

  private collectionToViewRecord(collection: SkillCollectionRecord): CollectionViewRecord {
    return {
      id: collection.id,
      displayName: collection.displayName,
      includedSkills: collection.members.map((member) => ({
        sourceId: member.origin.sourceId,
        leafId: member.origin.leafId,
      })),
      hiddenSourceIds: [...collection.hiddenSourceIds],
      restoreSnapshots: Object.fromEntries(
        Object.entries(collection.restoreSelections).map(([sourceId, selection]) => [
          sourceId,
          {
            selectedLeafIds: [...selection.selectedLeafIds],
            enabledTargets: [...selection.enabledTargets],
          },
        ]),
      ),
      createdAt: collection.createdAt,
      updatedAt: collection.updatedAt,
    };
  }

  private bindingFromRestoreSelection(
    selection: SkillCollectionRecord["restoreSelections"][string],
    sourceLeafIds: string[],
  ): ManifestFile["bindings"][string] {
    const sourceLeafIdSet = new Set(sourceLeafIds);
    const selectedLeafIds = [...new Set(selection.selectedLeafIds)]
      .filter((leafId) => sourceLeafIdSet.has(leafId));
    const selectedLeafIdSet = new Set(selectedLeafIds);
    const selectsEveryCurrentLeaf =
      sourceLeafIds.length > 0 &&
      sourceLeafIds.every((leafId) => selectedLeafIdSet.has(leafId));

    return {
      sourceId: selection.sourceId,
      selectionMode: selectsEveryCurrentLeaf ? "all" : "selected",
      selectedLeafIds: selectsEveryCurrentLeaf ? [] : selectedLeafIds,
      enabledTargets: [...new Set(selection.enabledTargets)],
    };
  }

  private hiddenSourceIdsFromCollections(collections: CollectionsFile): Set<string> {
    return new Set(
      Object.values(collections.collections).flatMap((collection) => collection.hiddenSourceIds),
    );
  }

  private resolveDraftForScope(
    sourceId: string,
    initialDrafts: Record<string, DraftBinding>,
    preferences: PreferencesFile,
    scope: ProjectScope,
  ): DraftBinding {
    return this.projectScopeRegistry.resolveDraft(
      preferences,
      scope,
      sourceId,
      initialDrafts[sourceId] ?? EMPTY_DRAFT,
    );
  }

  private projectDraftsForPreferences(
    preferences: PreferencesFile,
  ): ScopedSourceDrafts {
    return Object.fromEntries(
      Object.entries(preferences.projectSourceDrafts).map(([projectId, drafts]) => [
        projectId,
        Object.fromEntries(
          Object.entries(drafts).map(([sourceId, draft]) => [
            sourceId,
            {
              selectedLeafIds: [...draft.selectedLeafIds],
              enabledTargets: [...draft.enabledTargets],
              ...(draft.enabledTargetsByLeafId ? { enabledTargetsByLeafId: structuredClone(draft.enabledTargetsByLeafId) } : {}),
              ...(draft.directLeafIdsByTarget ? {
                directLeafIdsByTarget: Object.fromEntries(
                  Object.entries(draft.directLeafIdsByTarget).map(([target, leafIds]) => [target, [...(leafIds ?? [])]]),
                ),
              } : {}),
              expectedUpdatedAt: draft.updatedAt,
            },
          ]),
        ),
      ]),
    );
  }

  private cloneAuthorityManifest(manifest: ManifestFile): ManifestFile {
    return structuredClone(manifest);
  }

  private cloneLockFile(lockFile: LockFile): LockFile {
    return {
      schemaVersion: lockFile.schemaVersion,
      migrationGeneration: lockFile.migrationGeneration,
      sources: Object.fromEntries(
        Object.entries(lockFile.sources).map(([sourceId, source]) => [
          sourceId,
          {
            ...source,
            revision: { ...source.revision },
            leafIds: [...source.leafIds],
            ...(source.observedPaths ? { observedPaths: source.observedPaths.map((item) => ({ ...item })) } : {}),
            ...(source.observedTargets
              ? { observedTargets: source.observedTargets.map((target) => ({ ...target })) }
              : {}),
          },
        ]),
      ),
      leafInventory: lockFile.leafInventory.map((leaf) => ({
        ...leaf,
        ...(leaf.selectors ? { selectors: {
          ...leaf.selectors,
          aliases: [...leaf.selectors.aliases],
        } } : {}),
        ...(leaf.diagnostics ? { diagnostics: leaf.diagnostics.map((diagnostic) => ({ ...diagnostic })) } : {}),
      })),
      projections: lockFile.projections.map((projection) => ({ ...projection })),
      ...(lockFile.routerProjections ? {
        routerProjections: lockFile.routerProjections.map((projection) => ({
          ...projection,
          routedSkills: projection.routedSkills.map((skill) => ({ ...skill })),
          stubPaths: [...projection.stubPaths],
          commandPaths: [...projection.commandPaths],
          readRules: projection.readRules.map((rule) => ({ ...rule })),
          budgetResult: {
            ...projection.budgetResult,
            includedLeafIds: [...projection.budgetResult.includedLeafIds],
            ...(projection.budgetResult.omittedLeafNames ? { omittedLeafNames: [...projection.budgetResult.omittedLeafNames] } : {}),
          },
        })),
      } : {}),
    };
  }

  private async pruneMissingCheckoutsImpl(): Promise<Result<{
    removedSourceIds: string[];
    missingLiveSourceIds?: string[];
    restoredLiveSourceIds?: string[];
  }>> {
    const sync = await this.syncStateStore.readReadonly();
    let state = await this.stateStore.readState();
    if (sync?.enabled && state.manifest.sources.some(source => !source.syncId && source.kind !== "collection" && source.ownership !== "external")) {
      state = (await this.portableSync.assignSyncIds()).authority;
    }
    const removedSourceIds: string[] = [];
    const missingLiveSourceIds: string[] = [];
    const restoredLiveSourceIds: string[] = [];
    const warnings: Warning[] = [];
    const nextLockSources = { ...state.lockFile.sources };
    let lockAvailabilityChanged = false;

    for (const source of state.manifest.sources) {
      const lock = state.lockFile.sources[source.id];
      if (!lock) {
        continue;
      }
      const isLiveLocal = source.localMode === "live" || lock.localMode === "live";
      if (await pathExists(lock.localPath)) {
        if (isLiveLocal && lock.availability === "missing") {
          nextLockSources[source.id] = {
            ...lock,
            localMode: "live",
            availability: "available",
          };
          restoredLiveSourceIds.push(source.id);
          lockAvailabilityChanged = true;
        }
        continue;
      }
      if (source.ownership === "external" || lock.ownership === "external") {
        warnings.push({
          code: "EXTERNAL_SOURCE_PATH_MISSING",
          message: `External source ${source.displayName} is unavailable at ${lock.localPath}; it was not removed or repaired.`,
        });
        continue;
      }
      if (isLiveLocal) {
        if (lock.availability !== "missing") {
          nextLockSources[source.id] = {
            ...lock,
            localMode: "live",
            availability: "missing",
          };
          lockAvailabilityChanged = true;
        }
        missingLiveSourceIds.push(source.id);
        warnings.push({
          code: "LIVE_SOURCE_PATH_MISSING",
          message: `Live local source ${source.displayName} is unavailable at ${lock.localPath}; bindings and projections were preserved.`,
        });
        continue;
      }

      // Retain explicit Copy and Git intent. Legacy untracked checkouts still use the old cleanup policy.
      if (source.syncId || sync?.enabled || sync?.syncIdBySourceId[source.id] || source.kind === "git"
        || source.localMode === "copy" || lock.localMode === "copy" || lock.availability === "blocked" || lock.availability === "missing") {
        if (!lock.availability || lock.availability === "available") {
          nextLockSources[source.id] = { ...lock, availability: "missing" };
          lockAvailabilityChanged = true;
        }
        warnings.push({ code: "SOURCE_CHECKOUT_MISSING", message: `Preserved unavailable source ${source.displayName}.` });
        continue;
      }
      removedSourceIds.push(source.id);
      warnings.push({
        code: "SOURCE_CHECKOUT_MISSING",
        message: `Removed ${source.displayName} because checkout is missing at ${lock.localPath}.`,
      });
      warnings.push(
        ...await this.deploymentReconciler.cleanupImportedTargetPaths({
          manifest: state.manifest,
          lockFile: state.lockFile,
          sourceIds: [source.id],
          adapters: this.createAdaptersForPreferences(state.preferences),
        }),
      );

      const projections = state.lockFile.projections.filter(
        (projection) => projection.sourceId === source.id,
      );
      for (const projection of projections) {
        if (!(await pathExists(projection.targetPath))) {
          continue;
        }
        if (
          !projection.targetRootPath ||
          !isPathInside(projection.targetRootPath, projection.targetPath)
        ) {
          warnings.push({
            code: "SOURCE_CHECKOUT_PRUNE_SKIPPED",
            message: `Skipped unmanaged deployment path ${projection.targetPath} while pruning ${source.displayName}.`,
          });
          continue;
        }
        try {
          const hasPersistentOwner = state.lockFile.projections.some((candidate) =>
            candidate.targetPath === projection.targetPath &&
            !(
              candidate.sourceId === projection.sourceId &&
              candidate.leafId === projection.leafId &&
              candidate.target === projection.target
            )
          );
          if (!hasPersistentOwner) {
            await removePath(projection.targetPath);
          }
        } catch (error) {
          return fail({
            code: "SOURCE_CHECKOUT_PRUNE_FAILED",
            message: `Unable to clean deployment ${projection.targetPath}: ${String(error)}`,
          }, warnings);
        }
      }
    }

    if (removedSourceIds.length === 0 && !lockAvailabilityChanged) {
      return ok({
        removedSourceIds: [],
        ...(missingLiveSourceIds.length > 0 ? { missingLiveSourceIds } : {}),
        ...(restoredLiveSourceIds.length > 0 ? { restoredLiveSourceIds } : {}),
      }, warnings);
    }

    const nextBindings = { ...state.manifest.bindings };
    for (const sourceId of removedSourceIds) {
      delete nextBindings[sourceId];
      delete nextLockSources[sourceId];
    }

    await this.stateStore.writeState({
      ...state,
      manifest: {
        ...state.manifest,
        sources: state.manifest.sources.filter((source) => !removedSourceIds.includes(source.id)),
        bindings: nextBindings,
      },
      lockFile: {
        ...state.lockFile,
        sources: nextLockSources,
        leafInventory: state.lockFile.leafInventory.filter(
          (leaf) => !removedSourceIds.includes(leaf.sourceId),
        ),
        projections: state.lockFile.projections.filter(
          (projection) => !removedSourceIds.includes(projection.sourceId),
        ),
      },
    });

    return ok({
      removedSourceIds,
      ...(missingLiveSourceIds.length > 0 ? { missingLiveSourceIds } : {}),
      ...(restoredLiveSourceIds.length > 0 ? { restoredLiveSourceIds } : {}),
    }, warnings);
  }

  private async readManifestConsistently(): Promise<ManifestFile> {
    return this.runSerializedMutation(async () => (await this.readRuntimeAuthorityView()).manifest);
  }

  private async readStateConsistently(): Promise<{ manifest: ManifestFile; lockFile: LockFile }> {
    return this.runSerializedMutation(async () => {
      const view = await this.readRuntimeAuthorityView();
      return { manifest: view.manifest, lockFile: view.lockFile };
    });
  }

  private async captureSourceAuditSnapshot(
    manifest: ManifestFile,
    lockFile: LockFile,
    sourceId: string,
  ): Promise<Record<string, unknown>> {
    const source = manifest.sources.find((item) => item.id === sourceId);
    const sourceLock = lockFile.sources[sourceId];
    const binding = manifest.bindings[sourceId];
    const projections = lockFile.projections.filter(
      (projection) => projection.sourceId === sourceId,
    );

    return {
      sourcePresent: Boolean(source),
      checkoutPath: sourceLock?.localPath,
      checkoutExists: sourceLock ? await pathExists(sourceLock.localPath) : false,
      selectedLeafIds: binding?.selectionMode === "all" ? sourceLock?.leafIds ?? [] : binding?.selectedLeafIds ?? [],
      enabledTargets: this.getEnabledTargetsForSource(manifest, sourceId),
      projectionCount: projections.length,
      projections: await Promise.all(
        projections.map(async (projection) => ({
          status: projection.status,
          target: projection.target,
          leafId: projection.leafId,
          targetPath: projection.targetPath,
          targetPathExists: await pathExists(projection.targetPath),
        })),
      ),
    };
  }

  private summarizeDeploymentActions(actions: DeploymentAction[]): Record<string, unknown> {
    return {
      total: actions.length,
      create: actions.filter((action) => action.kind === "create").length,
      update: actions.filter((action) => action.kind === "update").length,
      remove: actions.filter((action) => action.kind === "remove").length,
      noop: actions.filter((action) => action.kind === "noop").length,
      blocked: actions.filter((action) => action.kind === "blocked").length,
    };
  }

  private async runSerializedMutation<T>(task: () => Promise<T>): Promise<T> {
    return this.runSerializedTask(() => this.stateStore.withMutationLock(task));
  }

  private async recoverInterruptedOperation(): Promise<Result<void>> {
    const recovered = await this.operationRecoveryService.recover();
    return recovered.ok
      ? ok(undefined, recovered.warnings)
      : fail(recovered.errors, recovered.warnings);
  }

  private async recoverInterruptedOperationOrReturn<T>(
    fallback: Result<T>,
  ): Promise<Result<T>> {
    const recovered = await this.operationRecoveryService.recover();
    return recovered.ok
      ? fallback
      : fail(recovered.errors, recovered.warnings);
  }

  private async runSerializedTask<T>(task: () => Promise<T>): Promise<T> {
    const run = this.mutationQueue.then(task, task);
    this.mutationQueue = run.then(
      () => undefined,
      () => undefined,
    );
    return run;
  }

  private async runAuditedMutation<T>(
    mutation: AuditMutationName,
    details: Record<string, unknown>,
    task: () => Promise<AuditedMutationResult<T>>,
  ): Promise<Result<T>> {
    try {
      const taskResult = await this.runSerializedMutation(task);
      const normalized = this.normalizeAuditedMutationResult(taskResult);
      const result = normalized.result;
      await this.writeAuditEvent({
        timestamp: new Date().toISOString(),
        mutation,
        caller: this.currentAuditCaller(),
        status: result.ok ? "ok" : "error",
        details: {
          ...details,
          ...(normalized.auditDetails ?? {}),
        },
        warnings: result.warnings.map((warning) => ({
          code: warning.code,
          message: warning.message,
        })),
        errors: result.ok
          ? []
          : result.errors.map((error) => ({
            code: error.code,
            message: error.message,
          })),
      });
      return result;
    } catch (error) {
      await this.writeAuditEvent({
        timestamp: new Date().toISOString(),
        mutation,
        caller: this.currentAuditCaller(),
        status: "threw",
        details,
        warnings: [],
        errors: [{
          code: "UNCAUGHT_EXCEPTION",
          message: error instanceof Error ? error.message : String(error),
        }],
      });
      throw error;
    }
  }

  private normalizeAuditedMutationResult<T>(
    taskResult: AuditedMutationResult<T>,
  ): { result: Result<T>; auditDetails?: Record<string, unknown> } {
    if ("ok" in taskResult) {
      return { result: taskResult };
    }

    return taskResult;
  }

  private currentAuditCaller(): string {
    return process.env.SKILL_FLOW_CALLER?.trim()
      ?? "unknown";
  }

  private async writeAuditEvent(event: AuditEvent): Promise<void> {
    try {
      await this.store.appendAuditEvent(event);
    } catch {
      // Audit logging must never block the mutation itself.
    }
  }

  private draftFromBinding(
    sourceId: string,
    binding: SourceBindingSummary,
    lockFile: Pick<LockFile, "leafInventory">,
  ): DraftBinding {
    const leafIds = new Set(
      lockFile.leafInventory
        .filter((leaf) => leaf.sourceId === sourceId)
        .map((leaf) => leaf.id),
    );
    return this.draftFromBindingAllowedLeafIds(binding, leafIds);
  }

  private draftFromBindingAllowedLeafIds(
    binding: SourceBindingSummary,
    leafIds: Set<string>,
  ): DraftBinding {
    const enabledTargets = Object.entries(binding.targets)
      .filter(([, targetBinding]) => targetBinding?.enabled)
      .map(([target]) => target) as DeploymentTargetName[];
    const targetLeafIds = enabledTargets.flatMap((target) => binding.targets[target]?.leafIds ?? []);
    const selectedLeafIds = [
      ...new Set(
        (binding.selectedLeafIds && binding.selectedLeafIds.length > 0
          ? binding.selectedLeafIds
          : targetLeafIds.length > 0
            ? targetLeafIds
            : binding.resolvedSelectedLeafCount > 0
              ? [...leafIds]
              : []),
      ),
    ].filter((leafId) => leafIds.has(leafId));

    return {
      enabledTargets,
      selectedLeafIds,
      ...(binding.directLeafIdsByTarget ? {
        directLeafIdsByTarget: Object.fromEntries(
          Object.entries(binding.directLeafIdsByTarget).map(([target, ids]) => [target, [...(ids ?? [])].filter((leafId) => leafIds.has(leafId))]),
        ),
      } : {}),
    };
  }

  private buildAddDraft(
    sourceLeafs: SelectableLeaf[],
    requestedPath: string | undefined,
    availableTargets: DeploymentTargetId[],
    options: SkillFlowAddOptions,
  ): Result<DraftBinding> {
    if (options.draft) {
      return ok({
        enabledTargets: [...new Set(options.draft.enabledTargets)],
        selectedLeafIds: [...new Set(options.draft.selectedLeafIds)],
      });
    }

    const selectedLeafIdsResult = this.resolveSelectedLeafIds(
      sourceLeafs,
      requestedPath,
      options.skillNames,
    );
    if (!selectedLeafIdsResult.ok) {
      return fail(selectedLeafIdsResult.errors, selectedLeafIdsResult.warnings);
    }

    const enabledTargetsResult = this.resolveRequestedTargets(
      availableTargets,
      options.agentTargets ?? options.enabledTargets,
    );
    if (!enabledTargetsResult.ok) {
      return fail(enabledTargetsResult.errors, enabledTargetsResult.warnings);
    }

    return ok({
      enabledTargets: enabledTargetsResult.data,
      selectedLeafIds: selectedLeafIdsResult.data,
    });
  }

  private resolveImportDraftForPreparedSource(
    sourceLeafs: SelectableLeaf[],
    availableTargets: DeploymentTargetId[],
    canonicalRepo: string | undefined,
    draft?: ImportDraft,
  ): Result<DraftBinding> {
    if (!draft) {
      return ok({
        selectedLeafIds: sourceLeafs.map((leaf) => leaf.id),
        enabledTargets: [],
      });
    }

    const available = new Set(availableTargets);
    const enabledTargets = [...new Set(draft.enabledTargets)];
    const unsupported = enabledTargets.filter((target) => !available.has(target));
    if (unsupported.length > 0) {
      return fail({
        code: "ADD_AGENT_NOT_AVAILABLE",
        message: `Unknown or unavailable agent(s): ${unsupported.join(", ")}.`,
      });
    }

    if (draft.skillSelectionMode === "all") {
      return ok({
        selectedLeafIds: sourceLeafs.map((leaf) => leaf.id),
        enabledTargets,
      });
    }

    if (!draft.selectedSkills) {
      return fail({
        code: "IMPORT_DRAFT_SELECTED_SKILLS_REQUIRED",
        message: "Import draft must use selectedSkills selectors.",
      });
    }

    const selectedLeafIdsResult = this.resolveImportLeafIdsForSelectors(
      sourceLeafs,
      draft.selectedSkills,
      canonicalRepo,
    );
    if (!selectedLeafIdsResult.ok) {
      return fail(selectedLeafIdsResult.errors, selectedLeafIdsResult.warnings);
    }

    return ok({
      selectedLeafIds: selectedLeafIdsResult.data,
      enabledTargets,
    }, selectedLeafIdsResult.warnings);
  }

  private resolveImportLeafIdsForSelectors(
    sourceLeafs: SelectableLeaf[],
    selectedSkills: NonNullable<ImportDraft["selectedSkills"]>,
    canonicalRepo?: string,
  ): Result<string[]> {
    const matchedLeafIds: string[] = [];
    const warnings: Warning[] = [];

    for (const selected of selectedSkills) {
      if (selected.selector.kind !== "repoPath") {
        return fail({
          code: "IMPORT_SELECTOR_INVALID",
          message: `Unsupported import selector kind '${selected.selector.kind}'.`,
        });
      }

      let selectorPath: string;
      try {
        selectorPath = normalizeImportRepoPathSelector(selected.selector.path).path;
      } catch {
        return fail({
          code: "IMPORT_SELECTOR_INVALID",
          message: `Import selector '${selected.selector.path}' is invalid.`,
        });
      }

      const matches = sourceLeafs.filter((leaf) => leaf.relativePath === selectorPath);
      if (matches.length === 1) {
        matchedLeafIds.push(matches[0]!.id);
        continue;
      }
      if (matches.length > 1) {
        return fail({
          code: "IMPORT_SELECTOR_AMBIGUOUS",
          message: `Import selector '${selectorPath}' matched multiple skills.`,
        });
      }

      const fallbackMatches = this.findImportSelectorFallbackMatches(
        sourceLeafs,
        selectorPath,
        canonicalRepo,
      );
      if (fallbackMatches.length === 1) {
        matchedLeafIds.push(fallbackMatches[0]!.id);
        continue;
      }
      if (fallbackMatches.length > 1) {
        if (canonicalRepo) {
          const preferred = this.importSourcePolicy.pickPreferredLeaf(fallbackMatches);
          if (preferred) {
            matchedLeafIds.push(preferred.id);
            continue;
          }
        }

        warnings.push({
          code: "IMPORT_SELECTOR_AMBIGUOUS",
          message:
            `Import selector '${selectorPath}' matched multiple skills. ` +
            `Use a relative path such as '${fallbackMatches[0]!.relativePath}'.`,
        });
        continue;
      }

      warnings.push({
        code: "IMPORT_SELECTOR_NOT_FOUND",
        message: `Import selector '${selectorPath}' was not found in the prepared source.`,
      });
    }

    const selectedLeafIds = [...new Set(matchedLeafIds)];
    if (selectedLeafIds.length === 0 && selectedSkills.length > 0 && sourceLeafs.length > 0) {
      return ok(
        sourceLeafs.map((leaf) => leaf.id),
        [
          ...warnings,
          {
            code: "IMPORT_SELECTORS_UNRESOLVED_USED_ALL",
            message: "No selected import selectors matched the downloaded group, so all downloaded skills were selected.",
          },
        ],
      );
    }

    return ok(selectedLeafIds, warnings);
  }

  private findImportSelectorFallbackMatches(
    sourceLeafs: SelectableLeaf[],
    selectorPath: string,
    canonicalRepo: string | undefined,
  ): SelectableLeaf[] {
    return this.importSourcePolicy.findSelectorMatches(sourceLeafs, selectorPath, canonicalRepo);
  }

  private resolveSelectedLeafIds(
    sourceLeafs: SelectableLeaf[],
    requestedPath: string | undefined,
    skillNames?: string[],
    canonicalRepo?: string,
  ): Result<string[]> {
    if (!skillNames || skillNames.length === 0) {
      return ok(this.importSourcePolicy.selectLeafIdsForRequestedPath(sourceLeafs, requestedPath));
    }

    const requested = [...new Set(skillNames.map((skillName) => skillName.trim()).filter(Boolean))];
    const matchedLeafIds: string[] = [];

    for (const selector of requested) {
      const relativePathMatches = sourceLeafs.filter((leaf) => leaf.relativePath === selector);
      if (relativePathMatches.length === 1) {
        matchedLeafIds.push(relativePathMatches[0]!.id);
        continue;
      }
      if (relativePathMatches.length > 1) {
        return fail({
          code: "ADD_SKILL_SELECTOR_AMBIGUOUS",
          message: `Skill selector '${selector}' is ambiguous. Use a unique relative path.`,
        });
      }

      const fallbackMatches = this.importSourcePolicy.findSelectorMatches(
        sourceLeafs,
        selector,
        canonicalRepo,
      );
      if (fallbackMatches.length === 1) {
        matchedLeafIds.push(fallbackMatches[0]!.id);
        continue;
      }
      if (fallbackMatches.length > 1) {
        if (canonicalRepo) {
          const preferred = this.importSourcePolicy.pickPreferredLeaf(fallbackMatches);
          if (preferred) {
            matchedLeafIds.push(preferred.id);
            continue;
          }
        }

        return fail({
          code: "ADD_SKILL_SELECTOR_AMBIGUOUS",
          message:
            `Skill selector '${selector}' is ambiguous. ` +
            `Use a relative path such as '${fallbackMatches[0]!.relativePath}'.`,
        });
      }

      return fail({
        code: "ADD_SKILL_NOT_FOUND",
        message: `Unable to preselect skill(s): ${selector}.`,
      });
    }

    return ok([...new Set(matchedLeafIds)]);
  }

  private resolveRequestedTargets(
    availableTargets: DeploymentTargetId[],
    requestedTargets?: DeploymentTargetId[],
  ): Result<DeploymentTargetId[]> {
    if (!requestedTargets?.length) {
      return ok([...availableTargets]);
    }

    const available = new Set(availableTargets);
    const unsupported = [...new Set(requestedTargets)].filter((target) => !available.has(target));
    if (unsupported.length > 0) {
      return fail({
        code: "ADD_AGENT_NOT_AVAILABLE",
        message: `Unknown or unavailable agent(s): ${unsupported.join(", ")}.`,
      });
    }

    return ok([...new Set(requestedTargets)]);
  }

  private async rollbackPreparedSourceInternal(
    sourceId: string,
  ): Promise<Result<{ removed: string[] }>> {
    const state = await this.stateStore.readState();
    if (!state.manifest.sources.some((source) => source.id === sourceId)) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }

    if (state.lockFile.projections.some((projection) =>
      projection.sourceId === sourceId && projection.status === "active"
    )) {
      return fail({
        code: "ADD_ROLLBACK_HAS_DEPLOYMENTS",
        message: `Unable to roll back skills group id '${sourceId}' because deployments already exist.`,
      });
    }

    return this.sourceAuthorityService.removeSource([sourceId], {
      skipLocalBackup: true,
    });
  }

  private prepareAuthorityManifestForDraft(
    manifest: ManifestFile,
    lockFile: LockFile,
    sourceId: string,
    draft: DraftBinding,
  ): Result<{ manifest: ManifestFile; draft: DraftBinding; warnings: Warning[] }> {
    const source = manifest.sources.find((item) => item.id === sourceId);
    if (!source) {
      return fail({
        code: "SOURCE_NOT_FOUND",
        message: `Skills group id '${sourceId}' is not registered.`,
      });
    }
    if (source.ownership === "external") {
      return fail({
        code: "SOURCE_EXTERNAL",
        message: `Skills group '${sourceId}' is externally managed and cannot be deployed.`,
      });
    }

    const sourceLock = lockFile.sources[sourceId];
    if (!sourceLock) {
      return fail({
        code: "SOURCE_LOCK_MISSING",
        message: `${sourceId} is missing from authority lock sources.`,
      });
    }

    const enabledTargets = [...new Set(draft.enabledTargets)];
    const requestedLeafIds = [...new Set(draft.selectedLeafIds)];
    const conflictingLeafIds = this.findExactDuplicateAuthorityLeafSelections(
      manifest,
      lockFile,
      sourceId,
      requestedLeafIds,
      enabledTargets,
    );
    const selectedLeafIds = requestedLeafIds.filter((leafId) => !conflictingLeafIds.has(leafId));
    const normalizedDraft: DraftBinding = {
      enabledTargets,
      selectedLeafIds,
      ...(draft.enabledTargetsByLeafId ? { enabledTargetsByLeafId: structuredClone(draft.enabledTargetsByLeafId) } : {}),
      ...(draft.directLeafIdsByTarget ? {
        directLeafIdsByTarget: Object.fromEntries(
          Object.entries(draft.directLeafIdsByTarget).map(([target, ids]) => [
            target,
            [...new Set(ids ?? [])].filter((leafId) => selectedLeafIds.includes(leafId)),
          ]),
        ),
      } : {}),
    };
    const selectedLeafIdSet = new Set(selectedLeafIds);
    const selectsEveryCurrentLeaf =
      sourceLock.leafIds.length > 0 &&
      sourceLock.leafIds.every((leafId) => selectedLeafIdSet.has(leafId));
    manifest.bindings[sourceId] = {
      sourceId,
      selectionMode: selectsEveryCurrentLeaf ? "all" : "selected",
      selectedLeafIds: selectsEveryCurrentLeaf ? [] : selectedLeafIds,
      enabledTargets,
      ...(normalizedDraft.enabledTargetsByLeafId ? { enabledTargetsByLeafId: normalizedDraft.enabledTargetsByLeafId } : {}),
      ...(normalizedDraft.directLeafIdsByTarget ? { directLeafIdsByTarget: normalizedDraft.directLeafIdsByTarget } : {}),
    };

    const warnings = [...conflictingLeafIds].map((leafId) => ({
      code: "DUPLICATE_LEAF_SELECTION_SKIPPED",
      message: `${lockFile.leafInventory.find((leaf) => leaf.id === leafId)?.linkName ?? leafId} skipped because an identical skill is already selected in another skills group.`,
    }));

    return ok({ manifest, draft: normalizedDraft, warnings });
  }

  private findExactDuplicateAuthorityLeafSelections(
    manifest: ManifestFile,
    lockFile: LockFile,
    currentSourceId: string,
    requestedLeafIds: string[],
    enabledTargets: DeploymentTargetId[],
  ): Set<string> {
    const conflictingKeys = new Set<string>();

    for (const source of manifest.sources) {
      if (source.id === currentSourceId) {
        continue;
      }
      const binding = manifest.bindings[source.id];
      const sourceLock = lockFile.sources[source.id];
      if (!binding || !sourceLock) {
        continue;
      }
      for (const target of enabledTargets) {
        for (const leafId of resolveDesiredLeafIdsForTarget(target, binding, sourceLock.leafIds)) {
          const leaf = lockFile.leafInventory.find((item) => item.id === leafId);
          if (leaf) {
            conflictingKeys.add(this.getExactDuplicateKey(leaf));
          }
        }
      }
    }

    const conflicts = new Set<string>();
    for (const leafId of requestedLeafIds) {
      const leaf = lockFile.leafInventory.find((item) => item.id === leafId);
      if (leaf && conflictingKeys.has(this.getExactDuplicateKey(leaf))) {
        conflicts.add(leafId);
      }
    }
    return conflicts;
  }

  private getExactDuplicateKey(leaf: LeafRecord | LeafRecord): string {
    const name = "name" in leaf ? leaf.name : leaf.title;
    return `${leaf.linkName}\n${name}\n${leaf.description}`;
  }

  private async planForAffectedSources(
    manifest: ManifestFile,
    lockFile: LockFile,
    primarySourceId: string,
    preferences: PreferencesFile,
  ): Promise<Result<DeploymentPlan>> {
    const sourceIds = manifest.sources
      .map((source) => source.id)
      .filter((sourceId) => sourceId === primarySourceId || this.hasActiveTargets(manifest, sourceId));

    return this.planForSources(manifest, lockFile, sourceIds, preferences);
  }

  private async reconcileAffectedSources(
    manifest: ManifestFile,
    lockFile: LockFile,
    primarySourceId: string,
    preferences: PreferencesFile,
    options: {
      transaction?: OperationRecoveryTransaction;
      previousManifest?: ManifestFile;
    } = {},
  ): Promise<Result<{ actions: DeploymentAction[] }>> {
    const sourceIds = options.transaction
      ? [primarySourceId]
      : options.previousManifest
        ? this.selectAffectedReconcileSourceIds(
          options.previousManifest,
          manifest,
          lockFile,
          primarySourceId,
        )
        : manifest.sources
          .map((source) => source.id)
          .filter((sourceId) => sourceId === primarySourceId || this.hasActiveTargets(manifest, sourceId));

    const adapters = this.createAdaptersForPreferences(preferences);
    const planned = await this.deploymentReconciler.plan({
      manifest,
      lockFile,
      sourceIds,
      adapters, preferences,
    });
    if (!planned.ok) return planned;
    await options.transaction?.prepareTargetMutations(planned.data.actions);
    const applied = await this.deploymentReconciler.apply({
      lockFile,
      actions: planned.data.actions,
      adapters,
      ...(planned.data.routerPlan ? { routerPlan: planned.data.routerPlan as SkillRouterPlan } : {}),
    });
    if (!applied.ok) {
      return fail(applied.errors, [...planned.warnings, ...applied.warnings]);
    }
    return ok({ actions: planned.data.actions }, [...planned.warnings, ...applied.warnings]);
  }

  private selectAffectedReconcileSourceIds(
    previousManifest: ManifestFile,
    nextManifest: ManifestFile,
    lockFile: LockFile,
    primarySourceId: string,
  ): string[] {
    const affected = new Set<string>([primarySourceId]);
    const leafById = new Map(lockFile.leafInventory.map((leaf) => [leaf.id, leaf]));
    const primaryLeafIds = lockFile.sources[primarySourceId]?.leafIds ?? [];
    const primaryLinkNames = new Set(
      primaryLeafIds
        .map((leafId) => leafById.get(leafId)?.linkName)
        .filter((name): name is string => Boolean(name)),
    );

    const previousMaps = this.deploymentReconciler.projectedLinkNameMaps(previousManifest, lockFile);
    const nextMaps = this.deploymentReconciler.projectedLinkNameMaps(nextManifest, lockFile);
    const allTargets = new Set<DeploymentTargetId>([...previousMaps.keys(), ...nextMaps.keys()]);

    for (const target of allTargets) {
      const prevMap = previousMaps.get(target);
      const nextMap = nextMaps.get(target);
      const leafIds = new Set<string>([
        ...(prevMap ? prevMap.keys() : []),
        ...(nextMap ? nextMap.keys() : []),
      ]);
      for (const leafId of leafIds) {
        if (prevMap?.get(leafId) !== nextMap?.get(leafId)) {
          const ownerSourceId = leafById.get(leafId)?.sourceId;
          if (ownerSourceId) {
            affected.add(ownerSourceId);
          }
        }
      }
    }

    if (primaryLinkNames.size > 0) {
      for (const source of nextManifest.sources) {
        if (affected.has(source.id) || !this.hasActiveTargets(nextManifest, source.id)) {
          continue;
        }
        const sourceLeafIds = lockFile.sources[source.id]?.leafIds ?? [];
        if (sourceLeafIds.some((leafId) => {
          const linkName = leafById.get(leafId)?.linkName;
          return linkName ? primaryLinkNames.has(linkName) : false;
        })) {
          affected.add(source.id);
        }
      }
    }

    return nextManifest.sources
      .map((source) => source.id)
      .filter((sourceId) => affected.has(sourceId) && (sourceId === primarySourceId || this.hasActiveTargets(nextManifest, sourceId)));
  }

  private getEnabledTargetsForSource(
    manifest: RuntimeManifestView | ManifestFile,
    sourceId: string,
  ): DeploymentTargetId[] {
    const binding = manifest.bindings[sourceId];
    if (!binding) {
      return [];
    }
    if ("enabledTargets" in binding) {
      return bindingTargets(binding);
    }
    return Object.entries(binding.targets)
      .filter(([, targetBinding]) => targetBinding?.enabled)
      .map(([target]) => target as DeploymentTargetId);
  }

  private async planForSources(
    manifest: ManifestFile,
    lockFile: LockFile,
    sourceIds: string[],
    preferences: PreferencesFile,
    adapters?: ChannelAdapter[],
  ): Promise<Result<DeploymentPlan>> {
    return this.deploymentReconciler.plan({
      manifest,
      lockFile,
      sourceIds,
      adapters: adapters ?? this.createAdaptersForPreferences(preferences),
      preferences,
    });
  }

  // Project-local path application happens here: scope resolves to concrete target roots
  // before planner/applier mutate the filesystem.
  private async resolveProjectTargetRoots(
    scope: Extract<ProjectScope, { kind: "project" }>,
    targets: DeploymentTargetId[],
  ): Promise<Result<TargetRootOverrides>> {
    const { preferences } = await this.readRuntimeAuthorityView();
    return this.resolveProjectTargetRootOverrides(scope, targets, preferences);
  }

  private async resolveProjectTargetRootOverrides(
    scope: Extract<ProjectScope, { kind: "project" }>,
    targets: DeploymentTargetId[],
    preferences: Pick<PreferencesFile, "recentProjects" | "customTargets" | "agentDisplayOrder" | "targetStrategyOverrides">,
  ): Promise<Result<TargetRootOverrides>> {
    const projectPath = await resolveUsableProjectPath(preferences.recentProjects.find(
      (project) => project.projectId === scope.projectId,
    )?.projectPath);
    if (!projectPath) {
      return fail({
        code: "PROJECT_SCOPE_PATH_UNAVAILABLE",
        message: `Project scope '${scope.projectId}' is unavailable because its projectPath is missing or invalid, so project-local skills cannot be mounted.`,
      });
    }

    const overrides: TargetRootOverrides = {};
    const mergedTargets = getMergedTargetDefinitions(
      preferences.customTargets,
      preferences.agentDisplayOrder,
      preferences.targetStrategyOverrides,
    );
    for (const target of [...new Set(targets)]) {
      const mergedTarget = mergedTargets.find((candidate) => candidate.id === target);
      const resolvedPath = mergedTarget?.kind === "builtin"
        ? resolveDocumentedProjectSkillPath(target as DeploymentTargetName, projectPath)
        : mergedTarget?.projectPathTemplate
          ? path.join(projectPath, mergedTarget.projectPathTemplate)
          : null;
      if (!resolvedPath) {
        return fail({
          code: "PROJECT_SCOPE_PATH_UNAVAILABLE",
          message: `Target '${target}' does not expose a documented project-local skill path for project '${scope.projectId}'.`,
        });
      }
      overrides[target] = resolvedPath;
    }

    return ok(overrides);
  }

  private cloneLockFileForScopedDeployments(
    lockFile: LockFile,
    deployments: DeploymentSummaryRecord[],
    projectId: string,
  ): LockFile {
    return {
      ...lockFile,
      sources: Object.fromEntries(
        Object.entries(lockFile.sources).map(([sourceId, source]) => [
          sourceId,
          {
            sourceId: source.sourceId,
            canonicalLocator: source.canonicalLocator,
            revision: { ...source.revision },
            localPath: source.localPath,
            leafIds: [...source.leafIds],
          },
        ]),
      ),
      leafInventory: lockFile.leafInventory.map((leaf) => ({ ...leaf })),
      projections: deployments.map((deployment) => ({
        projectId,
        target: deployment.target,
        sourceId: deployment.sourceId,
        leafId: deployment.leafId,
        targetPath: deployment.targetPath,
        ...(deployment.targetRootPath ? { targetRootPath: deployment.targetRootPath } : {}),
        strategy: deployment.strategy,
        contentHash: deployment.contentHash,
        status: "active" as const,
        updatedAt: deployment.appliedAt,
      })),
    };
  }

  private async resolveScopedInspectDeployments(
    manifest: ManifestFile,
    lockFile: LockFile,
    sourceId: string,
    scope: Extract<ProjectScope, { kind: "project" }>,
    targets: DeploymentTargetId[],
    preferences?: PreferencesFile,
  ): Promise<DeploymentSummaryRecord[]> {
    const targetRootOverrides = preferences
      ? await this.resolveProjectTargetRootOverrides(scope, targets, preferences)
      : await this.resolveProjectTargetRoots(scope, targets);
    if (!targetRootOverrides.ok) {
      return [];
    }

    return this.findScopedDeploymentsOnDisk(
      manifest,
      lockFile,
      sourceId,
      targetRootOverrides.data,
      preferences ? this.createAdaptersForPreferences(preferences) : undefined,
    );
  }

  private async findScopedDeploymentsOnDisk(
    manifest: ManifestFile,
    lockFile: LockFile,
    sourceId: string,
    targetRootOverrides: TargetRootOverrides,
    adaptersOverride?: ChannelAdapter[],
  ): Promise<DeploymentSummaryRecord[]> {
    const source = manifest.sources.find((item) => item.id === sourceId);
    if (!source) {
      return [];
    }

    const binding = manifest.bindings[sourceId];
    const scopedDeployments: DeploymentSummaryRecord[] = [];
    const adapters = adaptersOverride ?? await this.refreshAdapters();
    const projectedLinkNameMaps = this.deploymentReconciler.projectedLinkNameMaps(manifest, lockFile);

    for (const [target, rootPath] of Object.entries(targetRootOverrides) as Array<[DeploymentTargetId, string]>) {
      if (!bindingTargets(binding).includes(target)) {
        continue;
      }

      const adapter = adapters.find((candidate) => candidate.target === target);
      if (!adapter) {
        continue;
      }

      const projectedLinkNames = projectedLinkNameMaps.get(target) ?? new Map();
      const sourceLock = lockFile.sources[sourceId];
      const leafIds = resolveDesiredLeafIdsForTarget(target, binding, sourceLock?.leafIds ?? []);
      for (const leafId of leafIds) {
        const leaf = lockFile.leafInventory.find((item) => item.id === leafId && item.valid);
        if (!leaf) {
          continue;
        }

        const deployment = await this.findManagedDeploymentOnDisk(
          source,
          leaf,
          target,
          adapter.strategy,
          rootPath,
          projectedLinkNames,
        );
        if (deployment) {
          scopedDeployments.push(deployment);
        }
      }
    }

    return scopedDeployments;
  }

  private async withScopedTargetRoots<T>(
    targetRootOverrides: TargetRootOverrides,
    operation: () => Promise<T>,
  ): Promise<T> {
    const adapters = await this.refreshAdapters();
    const restores = adapters.map((adapter) => {
      const overrideRootPath = targetRootOverrides[adapter.target]?.trim();
      if (!overrideRootPath) {
        return () => {};
      }

      const originalDetect = adapter.detect.bind(adapter);
      adapter.detect = async () => {
        const detection = await originalDetect();
        return {
          ...detection,
          available: true,
          rootPath: overrideRootPath,
        };
      };

      return () => {
        adapter.detect = originalDetect;
      };
    });

    try {
      return await operation();
    } finally {
      for (const restore of restores.reverse()) {
        restore();
      }
    }
  }

  private async findManagedDeploymentOnDisk(
    source: RuntimeManifestView["sources"][number] | ManifestFile["sources"][number],
    leaf: LeafRecord | LeafRecord,
    target: DeploymentTargetId,
    strategy: "symlink" | "copy",
    rootPath: string,
    projectedLinkNames: Map<string, string>,
    existing?: DeploymentSummaryRecord[][number],
  ): Promise<DeploymentSummaryRecord[][number] | undefined> {
    const projectedLinkName = projectedLinkNames.get(leaf.id) ?? leaf.linkName;
    const candidatePaths = buildProjectedSkillNameCandidates({
      preferredName: projectedLinkName,
      groupId: source.id,
      groupName: source.displayName,
      groupAuthor: getHostedGitOwner(source.locator),
      skillName: leaf.linkName,
    }).map((name) => path.join(rootPath, name));

    if (existing?.targetPath && !candidatePaths.includes(existing.targetPath)) {
      candidatePaths.unshift(existing.targetPath);
    }

    for (const targetPath of candidatePaths) {
      const matches = await this.matchesManagedProjection(strategy, targetPath, leaf);
      if (!matches) {
        continue;
      }

      return {
        sourceId: source.id,
        leafId: leaf.id,
        target,
        targetPath,
        targetRootPath:
          targetPath === existing?.targetPath && existing.targetRootPath
            ? existing.targetRootPath
            : rootPath,
        strategy,
        status: "active",
        contentHash: leaf.contentHash,
        appliedAt: existing?.appliedAt ?? new Date().toISOString(),
      };
    }

    return undefined;
  }

  private async matchesManagedProjection(
    strategy: "symlink" | "copy",
    targetPath: string,
    leaf: Pick<LeafRecord, "absolutePath" | "contentHash">,
  ): Promise<boolean> {
    try {
      const stats = await fs.lstat(targetPath);
      if (strategy === "symlink") {
        if (!stats.isSymbolicLink()) {
          return false;
        }
        const linked = await fs.readlink(targetPath);
        const resolved = path.resolve(path.dirname(targetPath), linked);
        return resolved === leaf.absolutePath;
      }

      if (!stats.isDirectory()) {
        return false;
      }
      const onDiskHash = await hashDirectory(targetPath, { symlinkPolicy: "preserve-safe" });
      return onDiskHash === leaf.contentHash;
    } catch {
      return false;
    }
  }

  private hasActiveTargets(manifest: ManifestFile, sourceId: string): boolean {
    return bindingTargets(manifest.bindings[sourceId]).length > 0;
  }

  private buildLocalCandidates(
    query: string,
    manifest: ManifestFile,
    lockFile: LockFile,
  ): SkillCandidate[] {
    return lockFile.leafInventory
      .filter((leaf) => {
        const source = manifest.sources.find((item) => item.id === leaf.sourceId);
        return this.matchesQuery(query, [
          leaf.title ?? leaf.name ?? leaf.linkName,
          leaf.title,
          leaf.relativePath.split("/").pop() ?? "",
        ]);
      })
      .map((leaf) => {
        const source = manifest.sources.find((item) => item.id === leaf.sourceId);
        return {
          id: `local:${leaf.id}`,
          title: this.getCandidateTitle(leaf),
          description: leaf.description,
          source: "local",
          sourceLabel: source
            ? this.formatSourceLabel(source.locator, source.displayName)
            : leaf.sourceId,
          sourceId: leaf.sourceId,
          sourceKind: source?.kind ?? "git",
          locator: source?.locator ?? leaf.sourceId,
          relativePath: leaf.relativePath,
          installed: true,
          action: { type: "none" },
        } satisfies SkillCandidate;
      });
  }

  private async searchBuiltinGitSource(
    locator: string,
    branch: string,
    sourceId: string,
    displayName: string,
    query: string,
    skillRoot?: string,
  ): Promise<{ candidates: SkillCandidate[]; warnings: Warning[] }> {
    const normalizedSkillRoot = this.importSourcePolicy.normalizeRequestedPath(skillRoot);
    const withinSkillRoot = (relativePath: string) =>
      !normalizedSkillRoot || relativePath === normalizedSkillRoot ||
      relativePath.startsWith(`${normalizedSkillRoot}/`);
    const checkoutPath = this.store.getCatalogCheckoutPath(sourceId);
    if (await pathExists(checkoutPath)) {
      const scanned = await this.inventoryService.scanSource(sourceId, checkoutPath, displayName);
      return {
        candidates: scanned.leafs
        .filter((leaf) => withinSkillRoot(leaf.relativePath))
        .filter((leaf) =>
          this.matchesQuery(query, [
            leaf.name ?? leaf.linkName,
            leaf.relativePath.split("/").pop() ?? "",
          ]),
        )
        .slice(0, 5)
        .map((leaf) => ({
          id: `builtin-git:${leaf.id}`,
          title: leaf.relativePath === "." ? displayName : leaf.relativePath.split("/").pop() ?? displayName,
          description: leaf.relativePath,
          source: "builtin-git",
          sourceLabel: this.formatSourceLabel(locator, displayName),
          sourceId,
          sourceKind: "git",
          locator,
          relativePath: leaf.relativePath,
          installed: false,
          action: {
            type: "add-git",
            locator,
            requestedPath: leaf.relativePath,
          },
        })),
        warnings: [],
      };
    }

    const builtinCatalog = await this.getBuiltinCatalogSkillPaths(locator, branch, sourceId);
    const skillPaths = builtinCatalog.skillPaths;
    const matchedPaths = skillPaths
      .filter((skillFilePath) => withinSkillRoot(skillFilePath.replace(/\/SKILL\.md$/, "")))
      .filter((skillFilePath) =>
        this.matchesQuery(query, [
          skillFilePath.replace(/\/SKILL\.md$/, "").split("/").pop() ?? "",
        ]),
      )
      .slice(0, 5);

    return {
      candidates: matchedPaths.map((skillFilePath) => {
        const relativePath = skillFilePath.replace(/\/SKILL\.md$/, "").replace(/^SKILL\.md$/, ".");
        const title =
          relativePath === "." ? displayName : relativePath.split("/").pop() ?? displayName;

        return {
          id: `builtin-git:${sourceId}:${relativePath}`,
          title,
          description: relativePath,
          source: "builtin-git",
          sourceLabel: this.formatSourceLabel(locator, displayName),
          sourceId,
          sourceKind: "git",
          locator,
          relativePath,
          installed: false,
          action: {
            type: "add-git",
            locator,
            requestedPath: relativePath,
          },
        };
      }),
      warnings: builtinCatalog.warnings,
    };
  }

  private async getBuiltinCatalogSkillPaths(
    locator: string,
    branch: string,
    sourceId: string,
  ): Promise<{ skillPaths: string[]; warnings: Warning[] }> {
    const indexPath = this.store.getCatalogIndexPath(sourceId);
    const cached = await readJsonFile<{ skillPaths?: string[]; updatedAt?: string }>(indexPath, {});
    const cachedSkillPaths = cached.skillPaths ?? [];
    const cachedUpdatedAt = cached.updatedAt ? Date.parse(cached.updatedAt) : Number.NaN;
    const cacheFresh =
      cachedSkillPaths.length > 0 &&
      Number.isFinite(cachedUpdatedAt) &&
      Date.now() - cachedUpdatedAt < 1000 * 60 * 60 * 6;

    if (cacheFresh) {
      return { skillPaths: cachedSkillPaths, warnings: [] };
    }

    try {
      const skillPaths = await fetchGitHubSkillPaths(locator, branch);
      await ensureDir(this.store.catalogRoot);
      await writeJsonFile(indexPath, {
        locator,
        branch,
        skillPaths,
        updatedAt: new Date().toISOString(),
      });
      return { skillPaths, warnings: [] };
    } catch (error) {
      if (cachedSkillPaths.length > 0) {
        return {
          skillPaths: cachedSkillPaths,
          warnings: [
            {
              code: "BUILTIN_SOURCE_STALE_CACHE_USED",
              message: `Unable to refresh built-in source '${locator}', using stale cached catalog: ${String(error)}`,
            },
          ],
        };
      }
      throw error;
    }
  }

  private matchesQuery(query: string, fields: string[]): boolean {
    const tokens = query.split(/\s+/).filter(Boolean);
    if (tokens.length === 0) {
      return true;
    }

    const haystack = this.normalizeSearchQuery(fields.join("\n"));
    return tokens.every((token) => haystack.includes(token));
  }

  private compareCandidates(
    left: SkillCandidate,
    right: SkillCandidate,
    query: string,
  ): number {
    const sourceRank = this.getSourceRank(left.source) - this.getSourceRank(right.source);
    if (sourceRank !== 0) {
      return sourceRank;
    }

    const leftScore = this.getQueryScore(left, query);
    const rightScore = this.getQueryScore(right, query);
    if (leftScore !== rightScore) {
      return rightScore - leftScore;
    }

    const leftPath = left.relativePath ?? "";
    const rightPath = right.relativePath ?? "";
    return (
      left.title.localeCompare(right.title) ||
      left.sourceLabel.localeCompare(right.sourceLabel) ||
      leftPath.localeCompare(rightPath)
    );
  }

  private getSourceRank(source: SkillCandidate["source"]): number {
    if (source === "local") {
      return 0;
    }
    if (source === "builtin-git") {
      return 1;
    }
    return 2;
  }

  private getQueryScore(candidate: SkillCandidate, query: string): number {
    const tokens = query.split(/\s+/).filter(Boolean);
    const titleField = this.normalizeSearchQuery(candidate.title);
    const pathTail = this.normalizeSearchQuery(
      (candidate.relativePath ?? "").split("/").pop() ?? "",
    );
    const fields = [
      titleField,
      pathTail,
    ];

    let score = 0;
    for (const token of tokens) {
      if (titleField === token || pathTail === token) {
        score += 12;
      } else if (titleField.startsWith(token) || pathTail.startsWith(token)) {
        score += 8;
      } else if (titleField.includes(token) || pathTail.includes(token)) {
        score += 4;
      }

      score += fields.filter((field) => field.includes(token)).length;
    }

    return score;
  }

  private getCandidateKey(candidate: SkillCandidate): string {
    if (candidate.sourceKind === "git") {
      return `${candidate.sourceId}:${candidate.relativePath ?? "."}`;
    }

    return candidate.locator;
  }

  private getCandidateTitle(leaf: LeafRecord | LeafRecord): string {
    const title = leaf.title.trim();
    if (title.length === 0 || /^\{[^}]+\}$/.test(title)) {
      return leaf.linkName || leaf.name || leaf.id;
    }
    return title;
  }

  private normalizeSearchQuery(value: string): string {
    return value.trim().toLowerCase().replace(/[_-]+/g, " ").replace(/\s+/g, " ");
  }

  async getAiSnapshot(): Promise<Result<AiSnapshot>> {
    return this.runAiOperation(() => this.aiService.getSnapshot());
  }

  async upsertAiProvider(
    input: UpsertAiProviderInput,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.upsertProvider(input));
  }

  async deleteAiProvider(
    providerId: string,
  ): Promise<Result<{ providerId: string; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.deleteProvider(providerId));
  }

  async setAiProviderRegion(
    providerId: string,
    regionId: string,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.setProviderRegion(providerId, regionId));
  }

  async toggleAiProvider(
    providerId: string,
    enabled: boolean,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.toggleProvider(providerId, enabled));
  }

  async setAiApiKey(
    providerId: string,
    apiKey: string,
  ): Promise<
    Result<{
      providerId: string;
      apiKeyConfigured: boolean;
      apiKeyHint?: string;
      snapshot: AiSnapshot;
    }>
  > {
    return this.runAiOperation(() => this.aiService.setApiKey(providerId, apiKey));
  }

  async clearAiApiKey(
    providerId: string,
  ): Promise<Result<{ providerId: string; apiKeyConfigured: false; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.clearApiKey(providerId));
  }

  async revealAiApiKey(
    providerId: string,
  ): Promise<Result<{ providerId: string; apiKey: string | null }>> {
    return this.runAiOperation(() => this.aiService.revealApiKey(providerId));
  }

  async fetchAiProviderModels(
    providerId: string,
    options?: { signal?: AbortSignal },
  ): Promise<
    Result<{
      providerId: string;
      models: string[];
      latencyMs: number;
      provider: AiProviderView;
      snapshot: AiSnapshot;
    }>
  > {
    return this.runAiOperation(() => this.aiService.fetchProviderModels(providerId, options));
  }

  async toggleAiProviderModel(
    providerId: string,
    modelId: string,
    enabled: boolean,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() =>
      this.aiService.toggleProviderModel(providerId, modelId, enabled),
    );
  }

  async addAiCustomModels(
    providerId: string,
    models: string | string[],
  ): Promise<
    Result<{
      providerId: string;
      addedModels: string[];
      provider: AiProviderView;
      snapshot: AiSnapshot;
    }>
  > {
    return this.runAiOperation(() => this.aiService.addCustomModels(providerId, models));
  }

  async selectAllAiModels(
    providerId: string,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.selectAllModels(providerId));
  }

  async clearAllAiModels(
    providerId: string,
  ): Promise<Result<{ provider: AiProviderView; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.clearAllModels(providerId));
  }

  async updateAiSettings(
    patch: UpdateAiSettingsInput,
  ): Promise<Result<{ settings: AiSettings; snapshot: AiSnapshot }>> {
    return this.runAiOperation(() => this.aiService.updateAiSettings(patch));
  }

  async testAiProviderConnection(
    providerId: string,
    options?: { signal?: AbortSignal },
  ): Promise<Result<AiConnectionTestResult>> {
    return this.runAiOperation(() => this.aiService.testProviderConnection(providerId, options));
  }

  async testAiProviderModel(
    providerId: string,
    modelId: string,
    options?: { signal?: AbortSignal },
  ): Promise<Result<AiConnectionTestResult>> {
    return this.runAiOperation(() =>
      this.aiService.testProviderModel(providerId, modelId, options),
    );
  }

  async draftSkillNote(input: DraftSkillNoteInput): Promise<Result<AiDraftNoteResult>> {
    return this.runAiOperation(() => this.aiService.draftSkillNote(input));
  }

  async draftGroupNote(input: DraftGroupNoteInput): Promise<Result<AiDraftNoteResult>> {
    return this.runAiOperation(() => this.aiService.draftGroupNote(input));
  }

  async fillMissingGroupNotes(
    input: FillMissingGroupNotesInput,
  ): Promise<Result<AiFillMissingNotesResult>> {
    return this.runAiOperation(() => this.aiService.fillMissingGroupNotes(input));
  }

  async translateDocument(
    input: TranslateDocumentInput,
  ): Promise<Result<AiDocumentTranslationResult>> {
    return this.runAiOperation(() => this.aiService.translateDocument(input));
  }

  async suggestGroupTags(input: SuggestGroupTagsInput): Promise<Result<SuggestGroupTagsResult>> {
    return this.runAiOperation(() => this.aiService.suggestGroupTags(input));
  }

  async detectLocalGitAssociations(
    input: { sourceId?: string; homeDir?: string } = {},
  ): Promise<Result<{ groups: LocalGitAssociationGroup[] }>> {
    const state = await this.stateStore.readStateReadonly();
    if (!state) {
      return ok({ groups: [] });
    }
    const groups = await detectLocalGitAssociationsCore(state.manifest, state.lockFile, {
      ...(input.homeDir ? { homeDir: input.homeDir } : {}),
      ...(input.sourceId ? { sourceIds: [input.sourceId] } : {}),
    });
    return ok({ groups });
  }

  async convertLocalSourcesToGit(input: {
    gitLocator: string;
    localSourceIds: string[];
    existingGitSourceId?: string;
  }): Promise<
    Result<{
      targetSourceId: string;
      targetDisplayName: string;
      canonicalRepo: string;
      gitLocator: string;
      createdNewGitSource: boolean;
      mergedLocalSourceIds: string[];
      matchedSkillNames: string[];
      migratedTagCount: number;
      migratedNoteCount: number;
    }>
  > {
    return this.runAuditedMutation(
      "convert-local-sources-to-git",
      {
        gitLocator: input.gitLocator,
        localSourceIds: input.localSourceIds,
        ...(input.existingGitSourceId ? { existingGitSourceId: input.existingGitSourceId } : {}),
      },
      () => this.convertLocalSourcesToGitImpl(input),
    );
  }

  private async convertLocalSourcesToGitImpl(input: {
    gitLocator: string;
    localSourceIds: string[];
    existingGitSourceId?: string;
  }): Promise<
    Result<{
      targetSourceId: string;
      targetDisplayName: string;
      canonicalRepo: string;
      gitLocator: string;
      createdNewGitSource: boolean;
      mergedLocalSourceIds: string[];
      matchedSkillNames: string[];
      migratedTagCount: number;
      migratedNoteCount: number;
    }>
  > {
    const uniqueLocalIds = uniqueNonEmptyStrings(input.localSourceIds);
    if (uniqueLocalIds.length === 0) {
      return fail({
        code: "LOCAL_GIT_SOURCES_REQUIRED",
        message: "At least one local skills group id is required.",
      });
    }

    const identity = normalizeGitRepoIdentity(input.gitLocator);
    if (!identity) {
      return fail({
        code: "LOCAL_GIT_INVALID_LOCATOR",
        message: `Invalid Git repository locator '${input.gitLocator}'.`,
      });
    }

    const initialState = await this.stateStore.readState();
    const localSnapshots: Array<{
      source: SourceManifestRecord;
      binding: SourceBinding | undefined;
      leafs: LeafRecord[];
      candidateNames: string[];
      contentHash?: string;
      pinned: boolean;
    }> = [];

    const pinnedSet = new Set(initialState.preferences.pinnedSourceIds);
    for (const localId of uniqueLocalIds) {
      const source = initialState.manifest.sources.find((item) => item.id === localId);
      const lock = initialState.lockFile.sources[localId];
      if (!source || !lock) {
        return fail({
          code: "SOURCE_NOT_FOUND",
          message: `Local skills group '${localId}' was not found.`,
        });
      }
      if (source.kind !== "local") {
        return fail({
          code: "LOCAL_GIT_NOT_LOCAL",
          message: `Skills group '${localId}' is not a local source.`,
        });
      }
      if (source.ownership === "external" || lock.ownership === "external") {
        return fail({
          code: "SOURCE_EXTERNAL",
          message: `Cannot convert externally managed source '${localId}'.`,
        });
      }

      const leafs = initialState.lockFile.leafInventory.filter(
        (leaf) => leaf.sourceId === localId && leaf.valid,
      );
      const candidateNames = uniqueNonEmptyStrings([
        ...leafs.flatMap((leaf) => [leaf.linkName, leaf.name ?? "", leaf.title]),
        source.displayName,
        source.id,
        path.basename(source.locator),
        path.basename(lock.localPath),
      ]);
      const contentHash = leafs.length === 1
        ? leafs[0]?.contentHash ?? lock.contentHash
        : lock.contentHash;
      localSnapshots.push({
        source,
        binding: initialState.manifest.bindings[localId],
        leafs,
        candidateNames,
        ...(contentHash ? { contentHash } : {}),
        pinned: pinnedSet.has(localId),
      });
    }

    // Resolve whether the target Git repository is already installed
    let existingGitSource: SourceManifestRecord | undefined;
    if (input.existingGitSourceId) {
      existingGitSource = initialState.manifest.sources.find(
        (item) =>
          item.id === input.existingGitSourceId
          && item.kind === "git"
          && item.ownership !== "external",
      );
    }
    if (!existingGitSource) {
      const targetKey = identity.canonicalRepo.toLowerCase();
      existingGitSource = initialState.manifest.sources.find((item) => {
        if (item.kind !== "git" || item.ownership === "external") return false;
        const itemIdentity = normalizeGitRepoIdentity(item.locator)
          ?? normalizeGitRepoIdentity(item.canonicalLocator);
        return itemIdentity?.canonicalRepo.toLowerCase() === targetKey;
      });
    }

    // Stage/acquire target Git source FIRST so network or match errors never disturb local sources.
    let targetSourceId: string;
    let targetDisplayName: string;
    let createdNewGitSource = false;
    const warnings: Warning[] = [];

    const addLocator = identity.host === "github.com" ? identity.canonicalRepo : identity.gitLocator;
    if (existingGitSource) {
      targetSourceId = existingGitSource.id;
      targetDisplayName = existingGitSource.displayName || existingGitSource.id;
    } else {
      const addResult = await this.addSourceImpl(addLocator, {
        project: false,
        ...(identity.requestedPath ? { path: identity.requestedPath } : {}),
      });
      if (!addResult.ok) {
        return fail(addResult.errors, addResult.warnings);
      }
      warnings.push(...addResult.warnings);
      targetSourceId = addResult.data.sourceId;
      targetDisplayName = identity.repo;
      createdNewGitSource = true;
    }

    // Verify that EVERY valid leaf in every local source matches a valid skill leaf in the target Git repo.
    const matchAgainstTarget = async () => {
      const state = await this.stateStore.readState();
      const acquiredSource = state.manifest.sources.find((item) => item.id === targetSourceId);
      if (acquiredSource?.displayName) {
        targetDisplayName = acquiredSource.displayName;
      }
      const leafs = state.lockFile.leafInventory.filter(
        (leaf) => leaf.sourceId === targetSourceId && leaf.valid,
      );
      const matched = new Map<string, LeafRecord>();
      const pairs: Array<{ localSourceId: string; oldLeafId: string; newLeafId: string }> = [];
      const unmatched: string[] = [];

      for (const snap of localSnapshots) {
        if (snap.leafs.length > 0) {
          let firstMatchedForSource: LeafRecord | undefined;
          for (const oldLeaf of snap.leafs) {
            const specificMatch = findMatchingLeaf(
              leafs,
              oldLeaf.contentHash,
              uniqueNonEmptyStrings([oldLeaf.linkName, oldLeaf.name ?? "", oldLeaf.title]),
            );
            if (!specificMatch) {
              unmatched.push(oldLeaf.title || oldLeaf.linkName || snap.source.displayName || snap.source.id);
              continue;
            }
            firstMatchedForSource ??= specificMatch;
            pairs.push({
              localSourceId: snap.source.id,
              oldLeafId: oldLeaf.id,
              newLeafId: specificMatch.id,
            });
          }
          if (firstMatchedForSource) {
            matched.set(snap.source.id, firstMatchedForSource);
          }
        } else {
          const matchedLeaf = findMatchingLeaf(leafs, snap.contentHash, snap.candidateNames);
          if (!matchedLeaf) {
            unmatched.push(snap.source.displayName || snap.source.id);
            continue;
          }
          matched.set(snap.source.id, matchedLeaf);
        }
      }
      return { state, leafs, matched, pairs, unmatched };
    };

    let matchAttempt = await matchAgainstTarget();

    // Monorepo fallback: if a newly cloned repo had top-level skills/ that hid a nested skill
    // (e.g. `libs/cua-driver/rust/Skills/cua-driver/SKILL.md`), locate the subpath and re-add scoped.
    if (matchAttempt.unmatched.length > 0 && createdNewGitSource) {
      const checkoutPath = matchAttempt.state.lockFile.sources[targetSourceId]?.localPath;
      if (checkoutPath) {
        const candidateNamesByLocalId = new Map(
          localSnapshots.map((snap) => [snap.source.id, snap.candidateNames]),
        );
        const discoveredSubpath = await findMatchingSkillSubpathInCheckout(
          checkoutPath,
          candidateNamesByLocalId,
        );
        if (discoveredSubpath && discoveredSubpath !== identity.requestedPath) {
          await this.rollbackPreparedSourceInternal(targetSourceId).catch(() => undefined);
          const scopedAdd = await this.addSourceImpl(addLocator, {
            project: false,
            path: discoveredSubpath,
          });
          if (scopedAdd.ok) {
            warnings.push(...scopedAdd.warnings);
            targetSourceId = scopedAdd.data.sourceId;
            matchAttempt = await matchAgainstTarget();
          } else {
            return fail(scopedAdd.errors, [...warnings, ...scopedAdd.warnings]);
          }
        }
      }
    }

    const targetLeafs = matchAttempt.leafs;
    const matchedLeafByLocalId = matchAttempt.matched;
    const leafIdMigrationPairs = matchAttempt.pairs;
    const unmatchedLocalIds = matchAttempt.unmatched;

    if (unmatchedLocalIds.length > 0) {
      if (createdNewGitSource) {
        await this.rollbackPreparedSourceInternal(targetSourceId).catch(() => undefined);
      }
      return fail({
        code: "LOCAL_GIT_SKILL_NOT_FOUND",
        message: `Repository '${identity.canonicalRepo}' does not contain matching skill(s): ${unmatchedLocalIds.join(", ")}. Local sources were left untouched.`,
      }, warnings);
    }

    // Snapshot desktop workspace metadata (tags & private notes) and archive managed local checkouts before removing them.
    const workspaceBefore = await this.desktopWorkspaceStore.readReadonly();
    const conversionTxTag = `convert-local-git-${process.pid}-${crypto.randomUUID()}`;
    const archivedBackupIds: string[] = [];
    const archivedBackupByLocalId = new Map<string, { backupId: string; backupPath: string; originalPath: string }>();
    for (const snap of localSnapshots) {
      const snapLock = matchAttempt.state.lockFile.sources[snap.source.id];
      const localPath = snapLock?.localPath;
      if (!localPath || snap.source.localMode === "live" || snapLock?.localMode === "live") {
        continue;
      }
      if (await pathExists(localPath)) {
        const stats = await fs.lstat(localPath).catch(() => undefined);
        if (stats?.isDirectory()) {
          const archived = await this.backupStore.archive({
            sourceId: snap.source.id,
            scope: "source-checkout",
            originalPath: localPath,
            reason: "pre-update",
            retentionClass: "pinned",
            transactionId: conversionTxTag,
            ...(snap.contentHash ? { originalContentHash: snap.contentHash } : {}),
          });
          archivedBackupIds.push(archived.backupId);
          const record = archived.records[0];
          if (record) {
            archivedBackupByLocalId.set(snap.source.id, {
              backupId: archived.backupId,
              backupPath: record.backupPath,
              originalPath: localPath,
            });
          }
        }
      }
    }

    // Remove the obsolete local sources (cleans up old target projections so Git projections won't collide).
    const uninstallResult = await this.uninstallImpl(uniqueLocalIds);
    if (!uninstallResult.ok) {
      if (createdNewGitSource) {
        await this.rollbackPreparedSourceInternal(targetSourceId).catch(() => undefined);
      }
      return fail(uninstallResult.errors, [...warnings, ...uninstallResult.warnings]);
    }
    warnings.push(...uninstallResult.warnings);

    // Compute merged binding & apply draft on the target Git source.
    const postUninstallState = await this.stateStore.readState();
    const existingTargetBinding = postUninstallState.manifest.bindings[targetSourceId];
    const matchedTargetLeafIds = uniqueNonEmptyStrings([
      ...leafIdMigrationPairs.map((pair) => pair.newLeafId),
      ...[...matchedLeafByLocalId.values()].map((leaf) => leaf.id),
    ]);
    const localEnabledTargets = uniqueNonEmptyStrings(
      localSnapshots.flatMap((snap) => snap.binding?.enabledTargets ?? []),
    );
    const mergedEnabledTargets = uniqueNonEmptyStrings([
      ...(existingTargetBinding?.enabledTargets ?? []),
      ...localEnabledTargets,
    ]);

    const keepAllExistingLeafs =
      !createdNewGitSource && existingTargetBinding?.selectionMode === "all";
    const mergedSelectedLeafIds = keepAllExistingLeafs
      ? targetLeafs.map((leaf) => leaf.id)
      : uniqueNonEmptyStrings([
          ...(existingTargetBinding?.selectedLeafIds ?? []),
          ...matchedTargetLeafIds,
        ]);

    // Preserve per-leaf target overrides when members (or an existing Git source) had different enabled targets.
    let mergedTargetsByLeafId: Record<string, DeploymentTargetId[]> | undefined;
    if (existingTargetBinding?.enabledTargetsByLeafId) {
      mergedTargetsByLeafId = structuredClone(existingTargetBinding.enabledTargetsByLeafId);
    }
    const targetSignatures = new Set<string>();
    if (!createdNewGitSource && existingTargetBinding && existingTargetBinding.enabledTargets.length > 0) {
      targetSignatures.add([...existingTargetBinding.enabledTargets].sort().join(","));
    }
    for (const snap of localSnapshots) {
      const targets = snap.binding?.enabledTargets ?? [];
      if (targets.length > 0) {
        targetSignatures.add([...targets].sort().join(","));
      }
      if (snap.binding?.enabledTargetsByLeafId) {
        for (const perLeafTargets of Object.values(snap.binding.enabledTargetsByLeafId)) {
          if (perLeafTargets.length > 0) {
            targetSignatures.add([...perLeafTargets].sort().join(","));
          }
        }
      }
    }
    if (targetSignatures.size > 1) {
      mergedTargetsByLeafId ??= {};
      if (!createdNewGitSource && existingTargetBinding) {
        for (const leafId of existingTargetBinding.selectedLeafIds) {
          if (!mergedTargetsByLeafId[leafId]) {
            mergedTargetsByLeafId[leafId] = [...existingTargetBinding.enabledTargets];
          }
        }
      }
      for (const snap of localSnapshots) {
        const snapPairs = leafIdMigrationPairs.filter((pair) => pair.localSourceId === snap.source.id);
        if (snapPairs.length > 0) {
          for (const pair of snapPairs) {
            const perLeaf = snap.binding?.enabledTargetsByLeafId?.[pair.oldLeafId]
              ?? snap.binding?.enabledTargets
              ?? [];
            if (perLeaf.length === 0) continue;
            mergedTargetsByLeafId[pair.newLeafId] = uniqueNonEmptyStrings([
              ...(mergedTargetsByLeafId[pair.newLeafId] ?? []),
              ...perLeaf,
            ]);
          }
        } else {
          const leaf = matchedLeafByLocalId.get(snap.source.id);
          const targets = snap.binding?.enabledTargets ?? [];
          if (!leaf || targets.length === 0) continue;
          mergedTargetsByLeafId[leaf.id] = uniqueNonEmptyStrings([
            ...(mergedTargetsByLeafId[leaf.id] ?? []),
            ...targets,
          ]);
        }
      }
    }

    const draft: DraftBinding = {
      enabledTargets: mergedEnabledTargets,
      selectedLeafIds: mergedSelectedLeafIds,
      ...(mergedTargetsByLeafId && Object.keys(mergedTargetsByLeafId).length > 0
        ? { enabledTargetsByLeafId: mergedTargetsByLeafId }
        : {}),
    };

    const rawApply = await this.applyDraftAuditedImpl(
      targetSourceId,
      draft,
      { kind: "global" },
      {},
    );
    const applyResult = "result" in rawApply ? rawApply.result : rawApply;
    if (!applyResult.ok) {
      if (createdNewGitSource) {
        await this.rollbackPreparedSourceInternal(targetSourceId).catch(() => undefined);
      }

      // Restore the removed local sources and their original projections so failed Git conversion never drops local skills.
      let restoredAllLocalSources = true;
      try {
        for (const snap of localSnapshots) {
          const archived = archivedBackupByLocalId.get(snap.source.id);
          if (archived && !(await pathExists(archived.originalPath)) && await pathExists(archived.backupPath)) {
            await ensureDir(path.dirname(archived.originalPath));
            await fs.cp(archived.backupPath, archived.originalPath, { recursive: true, dereference: false });
          }
        }

        await this.stateStore.withMutationLock(async () => {
          const latest = await this.stateStore.readState();
          const nextSources = [...latest.manifest.sources];
          const nextBindings = { ...latest.manifest.bindings };
          const nextLockSources = { ...latest.lockFile.sources };
          const nextLeafInventory = [...latest.lockFile.leafInventory];
          for (const snap of localSnapshots) {
            if (!nextSources.some((item) => item.id === snap.source.id)) {
              nextSources.push(structuredClone(snap.source));
            }
            if (snap.binding) {
              nextBindings[snap.source.id] = structuredClone(snap.binding);
            }
            const priorLock = matchAttempt.state.lockFile.sources[snap.source.id];
            if (priorLock && !nextLockSources[snap.source.id]) {
              nextLockSources[snap.source.id] = structuredClone(priorLock);
            }
            const priorLeafs = matchAttempt.state.lockFile.leafInventory.filter(
              (leaf) => leaf.sourceId === snap.source.id,
            );
            for (const leaf of priorLeafs) {
              if (!nextLeafInventory.some((existing) => existing.id === leaf.id)) {
                nextLeafInventory.push(structuredClone(leaf));
              }
            }
          }
          await this.stateStore.writeState({
            ...latest,
            manifest: {
              ...latest.manifest,
              sources: nextSources,
              bindings: nextBindings,
            },
            lockFile: {
              ...latest.lockFile,
              sources: nextLockSources,
              leafInventory: nextLeafInventory,
            },
          });
        });

        for (const snap of localSnapshots) {
          if (!snap.binding || snap.binding.enabledTargets.length === 0) continue;
          const restoreDraft: DraftBinding = {
            enabledTargets: [...snap.binding.enabledTargets],
            selectedLeafIds: [...snap.binding.selectedLeafIds],
            ...(snap.binding.enabledTargetsByLeafId
              ? { enabledTargetsByLeafId: structuredClone(snap.binding.enabledTargetsByLeafId) }
              : {}),
          };
          const reapplied = await this.applyDraftImpl(snap.source.id, restoreDraft, { kind: "global" });
          if (!reapplied.ok) {
            restoredAllLocalSources = false;
          }
        }
      } catch {
        restoredAllLocalSources = false;
      }

      if (restoredAllLocalSources) {
        warnings.push({
          code: "LOCAL_GIT_CONVERSION_RESTORED",
          message: `Restored original local source(s) after Git deployment failed.`,
        });
      }
      if (archivedBackupIds.length > 0) {
        warnings.push({
          code: "LOCAL_GIT_CONVERSION_BACKUPS_PRESERVED",
          message: `Preserved local source backup(s): ${archivedBackupIds.join(", ")}.`,
        });
      }
      return fail(applyResult.errors, [...warnings, ...applyResult.warnings]);
    }
    warnings.push(...applyResult.warnings);

    // Preserve pinned state if any converted local source was pinned.
    if (localSnapshots.some((snap) => snap.pinned)) {
      const latestState = await this.stateStore.readState();
      if (!latestState.preferences.pinnedSourceIds.includes(targetSourceId)) {
        await this.togglePinnedSourceImpl(targetSourceId);
      }
    }

    // Migrate tags and private notes in desktop.json to the target Git source.
    let migratedTagCount = 0;
    let migratedNoteCount = 0;
    if (workspaceBefore) {
      await this.desktopWorkspaceStore.update((current) => {
        const tagsByGroupKey = { ...current.groupTags.tagsByGroupKey };
        const targetTagKey = `source:${targetSourceId}`;
        const existingTargetTags = [...(tagsByGroupKey[targetTagKey] ?? [])];
        const existingTagIds = new Set(
          existingTargetTags.map((tag) => (tag.tagId ?? tag.title).toLowerCase()),
        );

        for (const localId of uniqueLocalIds) {
          const localTagKey = `source:${localId}`;
          const localTags = tagsByGroupKey[localTagKey] ?? [];
          for (const tag of localTags) {
            const key = (tag.tagId ?? tag.title).toLowerCase();
            if (!existingTagIds.has(key)) {
              existingTargetTags.push(tag);
              existingTagIds.add(key);
              migratedTagCount += 1;
            }
          }
          delete tagsByGroupKey[localTagKey];
        }
        if (existingTargetTags.length > 0) {
          tagsByGroupKey[targetTagKey] = existingTargetTags;
        }

        const privateNotesByKey = { ...current.privateNotesByKey };
        const targetGroupNoteKey = buildSourcePrivateNoteKey(targetSourceId);
        for (const localId of uniqueLocalIds) {
          const localGroupNoteKey = buildSourcePrivateNoteKey(localId);
          const localNote = privateNotesByKey[localGroupNoteKey];
          if (localNote) {
            if (!privateNotesByKey[targetGroupNoteKey]) {
              privateNotesByKey[targetGroupNoteKey] = localNote;
              migratedNoteCount += 1;
            }
            delete privateNotesByKey[localGroupNoteKey];
          }
        }
        for (const pair of leafIdMigrationPairs) {
          const oldKey = buildSkillPrivateNoteKey(pair.localSourceId, pair.oldLeafId);
          const newKey = buildSkillPrivateNoteKey(targetSourceId, pair.newLeafId);
          const localSkillNote = privateNotesByKey[oldKey];
          if (localSkillNote) {
            if (!privateNotesByKey[newKey]) {
              privateNotesByKey[newKey] = localSkillNote;
              migratedNoteCount += 1;
            }
            delete privateNotesByKey[oldKey];
          }
        }

        return {
          ...current,
          groupTags: {
            ...current.groupTags,
            tagsByGroupKey,
          },
          privateNotesByKey,
        };
      });
    }

    const matchedSkillNames = uniqueNonEmptyStrings(
      [...matchedLeafByLocalId.values()].map((leaf) => leaf.title || leaf.linkName),
    );
    return ok({
      targetSourceId,
      targetDisplayName,
      canonicalRepo: identity.canonicalRepo,
      gitLocator: identity.gitLocator,
      createdNewGitSource,
      mergedLocalSourceIds: uniqueLocalIds,
      matchedSkillNames,
      migratedTagCount,
      migratedNoteCount,
    }, warnings);
  }

  private async runAiOperation<T>(task: () => Promise<T>): Promise<Result<T>> {
    try {
      return ok(await task());
    } catch (error) {
      if (
        error instanceof AiServiceError
        || error instanceof AiConfigStoreError
        || error instanceof SecretStoreError
      ) {
        return fail({ code: error.code, message: error.message });
      }
      return fail({
        code: "AI_OPERATION_FAILED",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  }

  private async readAiSourceContext(sourceId: string): Promise<AiSourceContext | undefined> {
    const state = await this.stateStore.readStateReadonly();
    if (!state) return undefined;
    const source = state.manifest.sources.find((item) => item.id === sourceId);
    if (!source) return undefined;
    const lock = state.lockFile.sources[sourceId];
    const leafs = state.lockFile.leafInventory
      .filter((leaf) => leaf.sourceId === sourceId && leaf.valid)
      .map((leaf) => ({
        id: leaf.id,
        title: leaf.title,
        description: leaf.description,
        relativePath: leaf.relativePath,
        skillFilePath: leaf.skillFilePath,
      }));
    return {
      sourceId: source.id,
      displayName: source.displayName,
      ...(lock?.localPath ? { checkoutPath: lock.localPath } : {}),
      leafs,
    };
  }

  private formatSourceLabel(locator: string, displayName: string): string {
    if (locator.startsWith("clawhub:")) {
      return `${displayName}@clawhub`;
    }

    if (path.isAbsolute(locator)) {
      return `${displayName}@local`;
    }

    const repo = parseGitHubRepo(locator);
    if (!repo) {
      return displayName;
    }
    return `${displayName}@${repo.owner}`;
  }

}
