export type AiProviderKind = "remote-api" | "local-service";
export type AiProviderPresetKind = "vendor" | "relay" | "local";
export type AiProviderStatus =
  | "available"
  | "needs-config"
  | "connected"
  | "error"
  | "unavailable";
export type AiFeatureKind = "summary" | "translation" | "tags";

export type AiProviderRegion = {
  id: string;
  name: string;
  endpoint: string;
  lists?: boolean;
  website?: string;
  keysUrl?: string;
  models?: string[];
};

export type AiProviderPreset = {
  id: string;
  name: string;
  icon: string;
  kind: AiProviderPresetKind;
  sourceKind: AiProviderKind;
  endpoint: string;
  endpointPlaceholder?: string;
  note?: string;
  website?: string;
  keysUrl?: string;
  noKey?: boolean;
  noList?: boolean;
  regionLabel?: string;
  regions?: AiProviderRegion[];
  models?: string[];
};

export type AiModelProvider = {
  id: string;
  name: string;
  kind: AiProviderKind;
  presetId?: string;
  regionId?: string;
  icon?: string;
  endpoint: string;
  enabled: boolean;
  noKey?: boolean;
  noList?: boolean;
  createdAt: string;
  updatedAt: string;
};

export type AiModelCatalog = {
  providerId: string;
  availableModels: string[];
  enabledModels: string[];
  customModels: string[];
  lastFetchedAt?: string;
};

export type AiFeatureBindings = {
  defaultModelId?: string;
  summaryModelId?: string;
  translationModelId?: string;
  tagsModelId?: string;
};

export type AiSettings = {
  featureBindings: AiFeatureBindings;
  targetLanguage?: string;
  autoDraftNotesOnImport: boolean;
  enableTagSuggestions: boolean;
};

export const AI_CONFIG_SCHEMA_VERSION = 1 as const;

export type AiConfigFile = {
  schemaVersion: typeof AI_CONFIG_SCHEMA_VERSION;
  providers: AiModelProvider[];
  catalogs: Record<string, AiModelCatalog>;
  settings: AiSettings;
  updatedAt: string;
};

export type AiProviderView = AiModelProvider & {
  status: AiProviderStatus;
  apiKeyConfigured: boolean;
  apiKeyHint?: string;
  catalog: AiModelCatalog;
};

export type AiSnapshot = {
  schemaVersion: typeof AI_CONFIG_SCHEMA_VERSION;
  providers: AiProviderView[];
  settings: AiSettings;
  presets: AiProviderPreset[];
  hasWorkingProvider: boolean;
  updatedAt: string;
};

export type AiConnectionTestResult = {
  ok: boolean;
  latencyMs: number;
  message: string;
  status: AiProviderStatus;
  modelId?: string;
};

export type AiTagSuggestion = {
  title: string;
  isExisting: boolean;
  accentRawValue: string;
  tagId?: string;
};

export type AiDocumentTranslationResult = {
  translatedContent: string;
  targetLanguage: string;
  contentHash: string;
  providerId: string;
  providerName: string;
  modelId: string;
  translatedAt: string;
  fromCache: boolean;
};

export type AiDraftNoteResult =
  | {
      status: "saved";
      key: string;
      text: string;
      source: "ai";
      updatedAt: string;
      revision: string;
      providerId: string;
      providerName: string;
      modelId: string;
    }
  | {
      status: "needs-confirmation";
      key: string;
      existingText: string;
      existingSource: "user" | "ai";
      existingUpdatedAt: string;
    };

export type AiFillMissingNotesResult = {
  sourceId: string;
  groupNote: {
    status: "saved" | "skipped-existing" | "failed";
    text?: string;
    error?: string;
  };
  skillNotes: Array<{
    leafId: string;
    title: string;
    status: "saved" | "skipped-existing" | "failed";
    text?: string;
    error?: string;
  }>;
  savedCount: number;
  skippedCount: number;
  failedCount: number;
};

export const AI_MODEL_REF_SEPARATOR = "::" as const;

export function formatAiModelRef(providerId: string, modelId: string): string {
  return `${providerId}${AI_MODEL_REF_SEPARATOR}${modelId}`;
}

export function parseAiModelRef(modelRef: string): { providerId?: string; modelId: string } {
  const trimmed = modelRef.trim();
  const sepIndex = trimmed.indexOf(AI_MODEL_REF_SEPARATOR);
  if (sepIndex > 0) {
    return {
      providerId: trimmed.slice(0, sepIndex),
      modelId: trimmed.slice(sepIndex + AI_MODEL_REF_SEPARATOR.length),
    };
  }
  return { modelId: trimmed };
}

export function createEmptyAiConfigFile(now = new Date(0).toISOString()): AiConfigFile {
  return {
    schemaVersion: AI_CONFIG_SCHEMA_VERSION,
    providers: [],
    catalogs: {},
    settings: {
      featureBindings: {},
      autoDraftNotesOnImport: false,
      enableTagSuggestions: false,
    },
    updatedAt: now,
  };
}

// Reference model lists aligned with Sourcely & Magpie presets (text/chat models only)
const ARK_PLAN_MODELS = [
  "ark-code-latest",
  "doubao-seed-evolving",
  "doubao-seed-2.1-pro",
  "doubao-seed-2.1-lite",
  "doubao-seed-2.0-mini",
  "minimax-m3",
  "glm-5.3",
  "glm-5.3-flash",
  "deepseek-v4.1-flash",
  "deepseek-v4-pro",
  "kimi-k3",
];

const ALIBABA_PLAN_MODELS = [
  "auto",
  "qwen4-max",
  "qwen3.8-max",
  "qwen3.8-flash",
  "qwen3.7-max",
  "qwen3.7-plus",
  "qwen3.6-flash",
  "deepseek-v4.1-flash",
  "deepseek-v4-pro",
  "glm-5.3",
];

export const AI_PROVIDER_PRESETS: AiProviderPreset[] = [
  // ---- Official Vendors (OpenAI-compatible) ----
  {
    id: "openai",
    name: "OpenAI",
    icon: "openai",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.openai.com/v1",
    website: "https://platform.openai.com",
    keysUrl: "https://platform.openai.com/api-keys",
    note: "GPT / o series official API",
    models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1", "o4-mini"],
  },
  {
    id: "google",
    name: "Google Gemini",
    icon: "gemini-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://generativelanguage.googleapis.com/v1beta/openai",
    website: "https://aistudio.google.com",
    keysUrl: "https://aistudio.google.com/apikey",
    note: "Gemini OpenAI-compatible API",
    models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite"],
  },
  {
    id: "deepseek",
    name: "DeepSeek",
    icon: "deepseek-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.deepseek.com/v1",
    website: "https://platform.deepseek.com",
    keysUrl: "https://platform.deepseek.com/api_keys",
    note: "High-efficiency reasoning & text models",
    models: ["deepseek-chat", "deepseek-reasoner"],
  },
  {
    id: "xai",
    name: "xAI",
    icon: "xai",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.x.ai/v1",
    website: "https://console.x.ai",
    keysUrl: "https://console.x.ai",
    note: "Grok series models",
    models: ["grok-3", "grok-3-mini"],
  },
  {
    id: "moonshot",
    name: "Kimi",
    icon: "kimi",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.moonshot.cn/v1",
    website: "https://platform.kimi.com",
    keysUrl: "https://platform.kimi.com/console/api-keys",
    note: "Long-context summaries & translation",
    regionLabel: "Region",
    regions: [
      {
        id: "cn",
        name: "China",
        endpoint: "https://api.moonshot.cn/v1",
        website: "https://platform.kimi.com",
        keysUrl: "https://platform.kimi.com/console/api-keys",
      },
      {
        id: "global",
        name: "Global",
        endpoint: "https://api.moonshot.ai/v1",
        website: "https://platform.kimi.ai",
        keysUrl: "https://platform.kimi.ai/console/api-keys",
      },
    ],
    models: ["kimi-k2-0905-preview", "kimi-k2-turbo-preview", "moonshot-v1-32k"],
  },
  {
    id: "kimi-code",
    name: "Kimi Code",
    icon: "kimi",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.kimi.com/coding/v1",
    website: "https://www.kimi.com/code",
    keysUrl: "https://www.kimi.com/code/console",
    note: "Kimi Code subscription endpoint",
    regionLabel: "Region",
    regions: [
      {
        id: "cn",
        name: "China",
        endpoint: "https://api.kimi.com/coding/v1",
        website: "https://www.kimi.com/code",
        keysUrl: "https://www.kimi.com/code/console",
      },
      {
        id: "global",
        name: "Global",
        endpoint: "https://api.kimi.ai/coding/v1",
        website: "https://www.kimi.ai/code",
        keysUrl: "https://www.kimi.ai/code/console",
      },
    ],
    models: ["kimi-for-coding"],
  },
  {
    id: "zhipu",
    name: "Zhipu GLM",
    icon: "zhipu-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://open.bigmodel.cn/api/paas/v4",
    website: "https://open.bigmodel.cn",
    keysUrl: "https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys",
    note: "Pay-as-you-go / Coding Plan",
    regionLabel: "Plan",
    regions: [
      { id: "api", name: "Pay as you go", endpoint: "https://open.bigmodel.cn/api/paas/v4" },
      { id: "coding", name: "Coding Plan", endpoint: "https://open.bigmodel.cn/api/coding/paas/v4" },
    ],
    models: ["glm-4.5", "glm-4.5-air", "glm-4-flash"],
  },
  {
    id: "zai",
    name: "Z.ai",
    icon: "zai",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.z.ai/api/paas/v4",
    website: "https://z.ai",
    keysUrl: "https://z.ai/manage-apikey/apikey-list",
    note: "GLM Global · multi-plan",
    regionLabel: "Plan",
    regions: [
      { id: "api", name: "Pay as you go", endpoint: "https://api.z.ai/api/paas/v4" },
      { id: "coding", name: "Coding Plan", endpoint: "https://api.z.ai/api/coding/paas/v4" },
    ],
    models: ["glm-4.5", "glm-4.5-air"],
  },
  {
    id: "minimax",
    name: "MiniMax",
    icon: "minimax-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.minimaxi.com/v1",
    website: "https://platform.minimaxi.com",
    keysUrl: "https://platform.minimaxi.com/user-center/basic-information/interface-key",
    note: "China / Global endpoints",
    regionLabel: "Region",
    regions: [
      {
        id: "cn",
        name: "China",
        endpoint: "https://api.minimaxi.com/v1",
        website: "https://platform.minimaxi.com",
        keysUrl: "https://platform.minimaxi.com/user-center/basic-information/interface-key",
      },
      {
        id: "global",
        name: "Global",
        endpoint: "https://api.minimax.io/v1",
        website: "https://platform.minimax.io",
        keysUrl: "https://platform.minimax.io/user-center/basic-information/interface-key",
      },
    ],
    models: ["MiniMax-M2.7", "MiniMax-M2.5", "MiniMax-M1", "MiniMax-Text-01"],
  },
  {
    id: "stepfun",
    name: "StepFun",
    icon: "stepfun-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.stepfun.com/step_plan/v1",
    website: "https://platform.stepfun.com",
    keysUrl: "https://platform.stepfun.com/interface-key",
    note: "Step Plan & Pay as you go",
    regionLabel: "Plan",
    regions: [
      {
        id: "plan-cn",
        name: "Step Plan · China",
        endpoint: "https://api.stepfun.com/step_plan/v1",
        website: "https://platform.stepfun.com",
        keysUrl: "https://platform.stepfun.com/interface-key",
      },
      {
        id: "api-cn",
        name: "Pay as you go · China",
        endpoint: "https://api.stepfun.com/v1",
        website: "https://platform.stepfun.com",
        keysUrl: "https://platform.stepfun.com/interface-key",
      },
      {
        id: "plan-global",
        name: "Step Plan · Global",
        endpoint: "https://api.stepfun.ai/step_plan/v1",
        website: "https://platform.stepfun.ai",
        keysUrl: "https://platform.stepfun.ai/interface-key",
      },
      {
        id: "api-global",
        name: "Pay as you go · Global",
        endpoint: "https://api.stepfun.ai/v1",
        website: "https://platform.stepfun.ai",
        keysUrl: "https://platform.stepfun.ai/interface-key",
      },
    ],
    models: ["step-2-mini", "step-2-16k"],
  },
  {
    id: "xiaomi",
    name: "Xiaomi MiMo",
    icon: "mimocode",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://token-plan-cn.xiaomimimo.com/v1",
    website: "https://platform.xiaomimimo.com",
    keysUrl: "https://platform.xiaomimimo.com/token-plan",
    note: "Token Plan · Pay as you go",
    regionLabel: "Plan",
    regions: [
      { id: "plan-cn", name: "Plan · China", endpoint: "https://token-plan-cn.xiaomimimo.com/v1" },
      { id: "plan-sgp", name: "Plan · Singapore", endpoint: "https://token-plan-sgp.xiaomimimo.com/v1" },
      { id: "plan-ams", name: "Plan · Europe", endpoint: "https://token-plan-ams.xiaomimimo.com/v1" },
      { id: "api", name: "Pay as you go", endpoint: "https://api.xiaomimimo.com/v1" },
    ],
    models: ["mimo-v2.6-pro", "mimo-v2.6-flash"],
  },
  {
    id: "longcat",
    name: "LongCat",
    icon: "longcat",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.longcat.chat/openai/v1",
    website: "https://longcat.chat/platform/docs/zh/api-docs",
    keysUrl: "https://longcat.chat/platform/api_keys",
    note: "Meituan LongCat official API",
    models: ["LongCat-Flash-Chat"],
  },
  {
    id: "baidu-qianfan",
    name: "Baidu Qianfan",
    icon: "baiducloud-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://qianfan.baidubce.com/v2/tokenplan/personal",
    website: "https://cloud.baidu.com/doc/qianfan/s/Dmrabu8b6",
    keysUrl: "https://console.bce.baidu.com/qianfan/resource/token-plan",
    note: "Token Plan · Pay as you go",
    regionLabel: "Plan",
    noList: true,
    regions: [
      { id: "personal", name: "Token Plan Personal", endpoint: "https://qianfan.baidubce.com/v2/tokenplan/personal" },
      { id: "team", name: "Token Plan Team", endpoint: "https://qianfan.baidubce.com/v2/tokenplan/team" },
      {
        id: "api",
        name: "Pay as you go",
        endpoint: "https://qianfan.baidubce.com/v2",
        lists: true,
        keysUrl: "https://console.bce.baidu.com/iam/#/iam/apikey/list",
      },
    ],
    models: [
      "qianfan-code-latest",
      "deepseek-v4.1-flash",
      "deepseek-v4-pro",
      "deepseek-v4-flash",
      "glm-5.3",
      "glm-5.3-flash",
    ],
  },
  {
    id: "tencent-cloud",
    name: "Tencent Cloud",
    icon: "tencentcloud-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://tokenhub.tencentmaas.com/plan/v3",
    website: "https://cloud.tencent.com/document/product/1823/130060",
    keysUrl: "https://console.cloud.tencent.com/tokenhub/tokenplan",
    note: "TokenHub Token Plan · Pay as you go",
    regionLabel: "Plan",
    regions: [
      {
        id: "plan",
        name: "Plan · China",
        endpoint: "https://tokenhub.tencentmaas.com/plan/v3",
        website: "https://cloud.tencent.com/document/product/1823/130060",
        keysUrl: "https://console.cloud.tencent.com/tokenhub/tokenplan",
        models: [
          "tc-code-latest",
          "auto",
          "glm-5.3",
          "kimi-k3",
          "deepseek-v4.1-flash",
          "deepseek-v4-pro",
          "minimax-m3",
          "minimax-m2.7",
          "hy4-preview",
        ],
      },
      {
        id: "cn",
        name: "Pay as you go · China",
        endpoint: "https://tokenhub.tencentmaas.com/v1",
        lists: true,
        website: "https://cloud.tencent.com/document/product/1823/130078",
        keysUrl: "https://console.cloud.tencent.com/tokenhub/apikey",
      },
      {
        id: "intl",
        name: "Pay as you go · Global",
        endpoint: "https://tokenhub-intl.tencentmaas.com/v1",
        lists: true,
        website: "https://www.tencentcloud.com/document/product/1300/78939",
        keysUrl: "https://console.tencentcloud.com/tokenhub/apikey",
      },
      {
        id: "enterprise-intl",
        name: "Enterprise · Global",
        endpoint: "https://tokenhub-intl.tencentmaas.com/plan/v3",
        website: "https://cloud.tencent.com/document/product/1823/130659",
        keysUrl: "https://console.tencentcloud.com/tokenhub/tokenplan",
        models: ["auto", "hy4-preview", "glm-5.3", "kimi-k3", "minimax-m3", "deepseek-v4.1-flash", "deepseek-v4-pro"],
      },
    ],
  },
  {
    id: "huaweicloud",
    name: "Huawei Cloud MaaS",
    icon: "huaweicloud-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.modelarts-maas.com/plan/v2",
    website: "https://support.huaweicloud.com/Token-plan-maas/tokenplan-maas-0001.html",
    keysUrl: "https://console.huaweicloud.com/modelarts/?#/model-studio/authmanage",
    note: "Token Plan · Pay as you go",
    regionLabel: "Plan",
    regions: [
      { id: "plan", name: "Token Plan", endpoint: "https://api.modelarts-maas.com/plan/v2" },
      { id: "api", name: "Pay as you go", endpoint: "https://api.modelarts-maas.com/openai/v1", lists: true },
    ],
    models: ["glm-5.3", "glm-5.1", "kimi-k2.6", "deepseek-v4.1-flash", "deepseek-v4-flash"],
  },
  {
    id: "volcengine",
    name: "Volcengine Ark",
    icon: "volcengine-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://ark.cn-beijing.volces.com/api/coding/v3",
    website: "https://www.volcengine.com/docs/82379/1925114",
    keysUrl: "https://ark.volcengine.com/region:cn-beijing/apikey",
    note: "Coding / Agent Plan",
    regionLabel: "Plan",
    noList: true,
    regions: [
      { id: "coding", name: "Coding Plan", endpoint: "https://ark.cn-beijing.volces.com/api/coding/v3", models: ARK_PLAN_MODELS },
      { id: "agent", name: "Agent Plan", endpoint: "https://ark.cn-beijing.volces.com/api/plan/v3", models: ARK_PLAN_MODELS },
      { id: "api", name: "Pay as you go", endpoint: "https://ark.cn-beijing.volces.com/api/v3", lists: true },
    ],
  },
  {
    id: "qwen",
    name: "Qwen",
    icon: "qwen-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1",
    website: "https://bailian.console.aliyun.com",
    keysUrl: "https://bailian.console.aliyun.com/?tab=model#/api-key",
    note: "Alibaba Cloud DashScope API",
    regionLabel: "Region",
    regions: [
      {
        id: "cn",
        name: "China",
        endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1",
        website: "https://bailian.console.aliyun.com",
        keysUrl: "https://bailian.console.aliyun.com/?tab=model#/api-key",
      },
      {
        id: "intl",
        name: "Global",
        endpoint: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1",
        website: "https://modelstudio.console.alibabacloud.com",
        keysUrl: "https://modelstudio.console.alibabacloud.com/?tab=playground#/api-key",
      },
    ],
    models: ["qwen-plus", "qwen-turbo", "qwen-max"],
  },
  {
    id: "bailian-token-plan",
    name: "Bailian Token Plan",
    icon: "bailian-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
    website: "https://help.aliyun.com/zh/model-studio/token-plan-overview",
    keysUrl: "https://bailian.console.aliyun.com/cn-beijing/subscription/token-plan/personal",
    note: "Alibaba Cloud Bailian subscription plan",
    regionLabel: "Region",
    regions: [
      {
        id: "cn-beijing",
        name: "China · Beijing",
        endpoint: "https://token-plan.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
        website: "https://help.aliyun.com/zh/model-studio/token-plan-overview",
        keysUrl: "https://bailian.console.aliyun.com/cn-beijing/subscription/token-plan/personal",
      },
      {
        id: "ap-southeast-1",
        name: "Global · Singapore",
        endpoint: "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1",
        website: "https://www.alibabacloud.com/help/en/model-studio/token-plan-personal-quick-start",
        keysUrl: "https://modelstudio.console.alibabacloud.com/ap-southeast-1/?tab=globalset#/efm/token_plan",
      },
    ],
    models: ALIBABA_PLAN_MODELS,
  },
  {
    id: "mistral",
    name: "Mistral",
    icon: "mistral-color",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.mistral.ai/v1",
    website: "https://console.mistral.ai",
    keysUrl: "https://console.mistral.ai/api-keys",
    note: "Mistral official API",
    models: ["mistral-small-latest", "mistral-large-latest"],
  },
  {
    id: "groq",
    name: "Groq",
    icon: "groq",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://api.groq.com/openai/v1",
    website: "https://console.groq.com",
    keysUrl: "https://console.groq.com/keys",
    note: "Ultra-fast LPU inference",
    models: ["llama-3.3-70b-versatile"],
  },
  {
    id: "ollama-cloud",
    name: "Ollama Cloud",
    icon: "ollama",
    kind: "vendor",
    sourceKind: "remote-api",
    endpoint: "https://ollama.com/v1",
    website: "https://docs.ollama.com/cloud",
    keysUrl: "https://ollama.com/settings/keys",
    note: "Ollama cloud-hosted models",
  },

  // ---- Relays & Aggregators ----
  {
    id: "openrouter",
    name: "OpenRouter",
    icon: "openrouter",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://openrouter.ai/api/v1",
    website: "https://openrouter.ai",
    keysUrl: "https://openrouter.ai/keys",
    note: "Unified multi-vendor LLM routing",
    models: ["openai/gpt-4o-mini", "anthropic/claude-sonnet-4", "google/gemini-2.5-flash"],
  },
  {
    id: "siliconflow",
    name: "SiliconFlow",
    icon: "siliconcloud-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://api.siliconflow.cn/v1",
    website: "https://cloud.siliconflow.cn",
    keysUrl: "https://cloud.siliconflow.cn/account/ak",
    note: "Hosted open-source models",
    regionLabel: "Region",
    regions: [
      {
        id: "cn",
        name: "China",
        endpoint: "https://api.siliconflow.cn/v1",
        website: "https://cloud.siliconflow.cn",
        keysUrl: "https://cloud.siliconflow.cn/account/ak",
      },
      {
        id: "intl",
        name: "Global",
        endpoint: "https://api.siliconflow.com/v1",
        website: "https://cloud.siliconflow.com",
        keysUrl: "https://cloud.siliconflow.com/account/ak",
      },
    ],
    models: ["Qwen/Qwen2.5-72B-Instruct", "deepseek-ai/DeepSeek-V3"],
  },
  {
    id: "modelscope",
    name: "ModelScope",
    icon: "modelscope-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://api-inference.modelscope.cn/v1",
    website: "https://modelscope.cn/docs/model-service/API-Inference/intro",
    keysUrl: "https://modelscope.cn/my/myaccesstoken",
    note: "ModelScope API-Inference",
  },
  {
    id: "together",
    name: "Together AI",
    icon: "together-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://api.together.xyz/v1",
    website: "https://api.together.ai",
    keysUrl: "https://api.together.ai/settings/api-keys",
    note: "Fast open-source model inference",
  },
  {
    id: "fireworks",
    name: "Fireworks",
    icon: "fireworks-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://api.fireworks.ai/inference/v1",
    website: "https://fireworks.ai",
    keysUrl: "https://app.fireworks.ai/settings/users/api-keys",
    note: "Low-latency open-source inference",
  },
  {
    id: "nvidia",
    name: "NVIDIA NIM",
    icon: "nvidia-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://integrate.api.nvidia.com/v1",
    website: "https://build.nvidia.com",
    keysUrl: "https://build.nvidia.com/settings/api-keys",
    note: "NVIDIA hosted inference endpoint",
  },
  {
    id: "aihubmix",
    name: "AiHubMix",
    icon: "aihubmix-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://aihubmix.com/v1",
    website: "https://aihubmix.com",
    keysUrl: "https://console.aihubmix.com/token",
    note: "Multi-vendor API relay",
    models: ["gpt-4o-mini", "claude-sonnet-4-20250514"],
  },
  {
    id: "302ai",
    name: "302.AI",
    icon: "ai302-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://api.302.ai/v1",
    website: "https://302.ai",
    keysUrl: "https://302.ai/api-keys/list",
    note: "Pay-as-you-go multi-model relay",
    models: ["gpt-4o-mini", "deepseek-chat"],
  },
  {
    id: "cherryin",
    name: "CherryIN",
    icon: "cherryin-color",
    kind: "relay",
    sourceKind: "remote-api",
    endpoint: "https://open.cherryin.ai/v1",
    website: "https://open.cherryin.ai",
    keysUrl: "https://open.cherryin.ai/console/token",
    note: "Multi-model API relay",
  },

  // ---- Local Services ----
  {
    id: "ollama",
    name: "Ollama",
    icon: "ollama",
    kind: "local",
    sourceKind: "local-service",
    endpoint: "http://localhost:11434/v1",
    endpointPlaceholder: "http://localhost:11434/v1",
    website: "https://ollama.com",
    noKey: true,
    note: "Local LLM server · 11434",
    models: ["qwen3:8b", "qwen2.5:7b", "llama3.2:3b"],
  },
  {
    id: "lmstudio",
    name: "LM Studio",
    icon: "lmstudio",
    kind: "local",
    sourceKind: "local-service",
    endpoint: "http://localhost:1234/v1",
    endpointPlaceholder: "http://localhost:1234/v1",
    website: "https://lmstudio.ai",
    noKey: true,
    note: "Local desktop server · 1234",
  },
  {
    id: "omlx",
    name: "oMLX",
    icon: "omlx",
    kind: "local",
    sourceKind: "local-service",
    endpoint: "http://localhost:8000/v1",
    endpointPlaceholder: "http://localhost:8000/v1",
    website: "https://omlx.ai",
    noKey: true,
    note: "Apple Silicon · 8000",
  },
  {
    id: "magpie",
    name: "Magpie Local Gateway",
    icon: "magpie",
    kind: "local",
    sourceKind: "local-service",
    endpoint: "http://127.0.0.1:3425/v1",
    endpointPlaceholder: "http://127.0.0.1:3425/v1",
    noKey: true,
    note: "Reuse Magpie local gateway · 3425",
  },
];

const AI_PRESET_ID_ALIASES: Record<string, string> = {
  "minimax-cn": "minimax",
  "qwen-cn": "qwen",
  "moonshot-cn": "moonshot",
  "kimi-code-cn": "kimi-code",
  "stepfun-cn": "stepfun",
  "qwen-token-plan": "bailian-token-plan",
  "alibaba-token-plan": "bailian-token-plan",
};

export function findAiProviderPreset(presetId?: string): AiProviderPreset | undefined {
  if (!presetId) return undefined;
  const resolved = AI_PRESET_ID_ALIASES[presetId] ?? presetId;
  return AI_PROVIDER_PRESETS.find((preset) => preset.id === resolved);
}

export function getAiPresetCandidateModels(preset?: AiProviderPreset, regionId?: string): string[] {
  if (!preset) return [];
  const region = regionId
    ? preset.regions?.find((item) => item.id === regionId)
    : preset.regions?.[0];
  return Array.from(new Set([...(region?.models ?? []), ...(preset.models ?? [])]));
}

const FORBIDDEN_ENDPOINT_QUERY_PARAMS = new Set([
  "apikey",
  "xapikey",
  "key",
  "token",
  "accesstoken",
  "refreshtoken",
  "secret",
  "password",
  "authorization",
  "auth",
]);

const ENDPOINT_CONTROL_CHAR_PATTERN = /[\u0000-\u001f\u007f]/;

export function normalizeAiProviderEndpoint(endpoint: string): string {
  return endpoint.trim().replace(/\/+$/, "");
}

export function assertSafeAiProviderEndpoint(
  endpoint: string,
  fieldPath = "endpoint",
): string {
  const trimmed = endpoint.trim();
  if (!trimmed || ENDPOINT_CONTROL_CHAR_PATTERN.test(trimmed)) {
    throw new Error(
      `${fieldPath} must be a non-empty http(s) URL without control characters.`,
    );
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new Error(`${fieldPath} is not a valid URL.`);
  }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new Error(
      `${fieldPath} must use http: or https: protocol (got '${parsed.protocol}').`,
    );
  }
  if (!parsed.hostname) {
    throw new Error(`${fieldPath} must include a hostname.`);
  }
  if (parsed.username.length > 0 || parsed.password.length > 0) {
    throw new Error(`${fieldPath} must not contain embedded URL credentials.`);
  }
  if (parsed.hash.length > 0) {
    throw new Error(`${fieldPath} must not contain a URL fragment.`);
  }
  for (const paramName of parsed.searchParams.keys()) {
    const normalizedParam = paramName.toLowerCase().replace(/[-_]/g, "");
    if (FORBIDDEN_ENDPOINT_QUERY_PARAMS.has(normalizedParam)) {
      throw new Error(
        `${fieldPath} must not contain credential query parameter '${paramName}'.`,
      );
    }
  }
  return normalizeAiProviderEndpoint(trimmed);
}
