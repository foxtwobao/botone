// Public subset of the locally bundled core parser. No browser or network interfaces.
export interface ExportBot {
  name: string;
  exportId?: string;
}
export interface ExportGroup extends ExportBot {
  members: string[];
}
export interface ExportBundle {
  bots: ExportBot[];
  groups: ExportGroup[];
}
export interface BotIdentity extends ExportBot {
  id: string;
}
export interface GroupMember {
  botId: string;
  name: string;
}
export interface ImportedGroup {
  id: string;
  members: GroupMember[];
}
export interface Restored {
  bots: Map<string, BotIdentity>;
  groups: Map<string, ImportedGroup>;
}
export interface ResolvedGroup {
  key: string;
  name: string;
  importedBotIds: string[];
  notImportedNames: string[];
  missingMembers: string[];
  ambiguousMembers: string[];
  status: string;
}
export interface PlanStatus {
  kind: string;
}
export interface PlanItem {
  id: string;
  title: string;
  name?: string;
  content?: string;
  description?: string;
  containsKey?: boolean;
  size?: number;
  role?: string;
  status?: PlanStatus;
  warnings?: string[];
}
export interface PlanModel {
  id: string;
  title: string;
  status: string;
}
export interface SkippedItem {
  path: string;
  reason: string;
  blockedByOrganization?: boolean;
}
export interface ImportPlan {
  source: string;
  suggestedName: string;
  suggestedDescription: string;
  instructions: PlanItem[];
  memory: PlanItem[];
  skills: PlanItem[];
  mcpServers: PlanItem[];
  routines: PlanItem[];
  workspaceFiles?: PlanItem[];
  skipped: SkippedItem[];
  apiKeys: PlanItem[];
  leftovers: PlanItem[];
  model: PlanModel | null;
}
interface SelectionChoices {
  unchecked: Set<string>;
  modelUsable: boolean;
  destinations: Record<string, string>;
}
interface BundleOptions {
  requireBots: boolean;
}
interface ArchiveLimits {
  archiveBytes: number;
}
export interface ImportErrorData {
  reason?: string;
}
export interface GrokImportItemResult {
  bot?: BotIdentity;
  group?: ImportedGroup;
  error?: string;
  data?: ImportErrorData;
}
export interface GroupRequest {
  name: string;
  botIds: string[];
}
interface BatchFile {
  path: string;
  content: string;
}
interface BatchAgent {
  importKey: string;
  files: BatchFile[];
}
interface MemoryChoice {
  id: string;
  destination: string;
}
export interface AgentSelection {
  instructions: string[];
  memory: MemoryChoice[];
  model: boolean;
  skills: string[];
  mcpServers: string[];
  routines: string[];
  apiKeys: string[];
  leftovers: string[];
  workspaceFiles: string[];
}
interface BatchOptions {
  sent: BotIdentity[];
  path: string;
  keyFor: (id: string) => string;
  importBots: (input: Record<string, BatchAgent[]>) => Promise<GrokImportItemResult[]>;
  groups: ExportGroup[];
  bots: BotIdentity[];
  createdBots: Map<string, BotIdentity>;
  existingCreatedGroups: Map<string, ImportedGroup>;
  selectedGroupKeys: Set<string>;
  importGroups: (groups: GroupRequest[]) => Promise<GrokImportItemResult[]>;
}
export interface GroupFailure {
  kind: string;
  result?: GrokImportItemResult;
}
export interface BatchResult {
  kind: string;
  error?: Error;
  createdBots: Map<string, BotIdentity>;
  botResults: GrokImportItemResult[];
  createdGroups: Map<string, ImportedGroup>;
  failedGroups: Map<string, GroupFailure>;
  hadPartialGroup: boolean;
}
interface GrokCore {
  AGENT_IMPORT_NOT_FOUND: string;
  importBotBatch(options: BatchOptions): Promise<BatchResult>;
  GROK_BOT_EXPORT_PATH: string;
  GROK_BOT_EXPORT_PROMPT: string;
  GROK_BOT_EXPORT_MAX_LENGTH: number;
  GROK_BOT_REPLY_MAX_LENGTH: number;
  AGENT_IMPORT_ARCHIVE_LIMITS: ArchiveLimits;
  AGENT_IMPORT_MAX_TOTAL_LENGTH: number;
  AGENT_IMPORT_MAX_BATCH: number;
  BOT_INSTRUCTIONS_MAX_LENGTH: number;
  BOT_NAME_MAX_LENGTH: number;
  BOT_DESCRIPTION_MAX_LENGTH: number;
  parseGrokBotBundle(source: string, options?: BundleOptions): ExportBundle;
  readGrokBotArchive(
    data: Uint8Array,
    limits?: ArchiveLimits,
    options?: BundleOptions,
  ): ExportBundle;
  mergeGrokGroups(groups: ExportGroup[]): ExportGroup[];
  grokBotExportJson(bot: ExportBot): string;
  resolveGrokBotGroups(
    groups: ExportGroup[],
    bots: BotIdentity[],
    available: Map<string, BotIdentity>,
    restored?: Restored,
  ): ResolvedGroup[];
  agentImportUncheckedByDefault(plan: ImportPlan): string[];
  agentImportSelection(plan: ImportPlan, choices: SelectionChoices): AgentSelection;
}
declare const grok: GrokCore;
export default grok;
