export type MetricStatus =
  | "ok"
  | "stale"
  | "not_configured"
  | "auth_required"
  | "permission_denied"
  | "rate_limited"
  | "unavailable"
  | "parse_error"
  | "unknown";

export type SharingScope = "individual" | "shared_pool" | "unknown";

export type ConnectionProvider = "chrome_session" | "google_base" | "google_gcp" | "agy";

export type BillingCycle = "monthly" | "yearly" | "other";

export type AlertSeverity = "info" | "warning" | "critical";

export type SessionStatus =
  | "unlinked"
  | "logging_in"
  | "active"
  | "syncing"
  | "auth_required"
  | "error";

export type SyncModuleKey =
  | "identity"
  | "google_one"
  | "payments_subscriptions"
  | "payments_country"
  | "play_subscriptions"
  | "play_country"
  | "youtube"
  | "family"
  | "gcp_console"
  | "drive_api"
  | "gcp_api";

export type SyncModuleStatus =
  | "pending"
  | "running"
  | "ok"
  | "empty"
  | "auth_required"
  | "skipped"
  | "error";

export interface SyncModuleProgress {
  module: SyncModuleKey;
  label: string;
  status: SyncModuleStatus;
  detail?: string;
  updatedAt: string;
}

export interface SyncJobProgress {
  jobId: string;
  accountId: string;
  accountEmail: string;
  accountAlias: string;
  trigger: "login" | "manual" | "scheduled" | "startup";
  startedAt: string;
  finishedAt?: string;
  done: boolean;
  modules: SyncModuleProgress[];
}

export interface AccountRecord {
  id: string;
  googleSub: string | null;
  email: string;
  alias: string;
  avatarUrl: string | null;
  tags: string[];
  notes: string;
  paymentsCountry: string;
  playCountry: string;
  aiPlanTier: string;
  aiPlanRole: "payer" | "shared" | "free" | "unknown";
  aiCreditsInfo: string;
  sessionProfileId: string | null;
  sessionStatus: SessionStatus;
  sessionLastVerifiedAt: string | null;
  isVerified: boolean;
  status: string;
  isDemo: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface ConnectionRecord {
  id: string;
  accountId: string;
  provider: ConnectionProvider;
  grantedScopes: string[];
  status: MetricStatus;
  lastErrorCode: string | null;
  lastOkAt: string | null;
  updatedAt: string;
}

export interface DriveStorageQuota {
  limitBytes: number | null;
  usageBytes: number | null;
  usageInDriveBytes: number | null;
  usageInDriveTrashBytes: number | null;
}

export interface FamilyMemberStorageEntry {
  memberName: string;
  memberEmail: string | null;
  usedBytes: number;
}

export interface GoogleOneStorageBreakdown {
  totalLimitBytes: number | null;
  totalUsedBytes: number | null;
  driveBytes: number | null;
  gmailBytes: number | null;
  photosBytes: number | null;
  otherBytes: number | null;
  familyMembersUsage: FamilyMemberStorageEntry[];
  planName?: string | null;
  isFamilyShared?: boolean;
}

export interface ResourcePoolRecord {
  id: string;
  provider: string;
  resourceType: string;
  externalId: string | null;
  ownerAccountId: string | null;
  sharingScope: SharingScope;
  label: string;
  capacityBytes: number | null;
  createdAt: string;
  updatedAt: string;
}

export interface SubscriptionRecord {
  id: string;
  payerAccountId: string;
  product: string;
  planName: string;
  channel: string;
  billingCycle: BillingCycle;
  regularAmountMinor: number;
  promoAmountMinor: number | null;
  promoEndsAt: string | null;
  currency: string;
  renewalAt: string | null;
  status: string;
  beneficiaryScope: "individual" | "family_shared" | "unknown";
  source: string;
  notes: string;
  updatedAt: string;
}

export interface FamilyGroupRecord {
  id: string;
  externalId: string | null;
  managerAccountId: string | null;
  label: string;
  notes: string;
  updatedAt: string;
}

export interface FamilyMemberRecord {
  familyId: string;
  accountId: string;
  role: string;
  status: string;
  joinedAt: string | null;
}

export interface FamilyDirectoryMemberRecord {
  id: string;
  familyId: string;
  linkedAccountId: string | null;
  memberEmail: string;
  memberName: string;
  role: string;
  status: string;
  storageUsedBytes: number | null;
  source: string;
  updatedAt: string;
}

export interface EntitlementRecord {
  id: string;
  accountId: string;
  subscriptionId: string | null;
  poolId: string | null;
  product: string;
  sharingScope: SharingScope;
  confirmedByUser: boolean;
  updatedAt: string;
}

export interface GCPBillingAccountRecord {
  billingAccountId: string;
  displayName: string;
  currency: string;
  open: boolean;
  estimatedMonthSpendMinor: number | null;
  bigqueryExportTable: string | null;
  source: string;
  updatedAt: string;
}

export interface GCPProjectRecord {
  projectNumber: string;
  projectId: string;
  displayName: string;
  billingAccountId: string | null;
  lifecycleState: string;
  source: string;
  updatedAt: string;
}

export interface GCPResourceRecord {
  id: string;
  projectNumber: string;
  resourceType: "vm" | "gpu" | "disk" | "static_ip" | "other";
  externalName: string;
  zoneOrRegion: string;
  status: string;
  attachedTo: string | null;
  isIdleCandidate: boolean;
  observedAt: string;
}

export interface GCPCreditRecord {
  id: string;
  accountId: string | null;
  billingAccountId: string | null;
  label: string;
  originalAmountMinor: number;
  remainingAmountMinor: number | null;
  currency: string;
  expiresAt: string | null;
  scopeNote: string;
  source: string;
  updatedAt: string;
}

export interface AccountResourceLink {
  accountId: string;
  resourceType: string;
  resourceId: string;
  accessRole: string;
  lastSeenAt: string;
}

export interface MetricLatestRecord {
  accountId: string;
  resourceType: string;
  resourceId: string;
  metricKey: string;
  lastOkValueJson: string | null;
  unit: string | null;
  currency: string | null;
  lastOkSource: string | null;
  lastOkAt: string | null;
  lastSyncStatus: MetricStatus;
  lastSyncAt: string;
  lastErrorCode: string | null;
  sharingScope: SharingScope;
  resetAt: string | null;
  expiresAt: string | null;
}

export interface SyncRunRecord {
  id: string;
  accountId: string | null;
  provider: string;
  trigger: string;
  startedAt: string;
  finishedAt: string | null;
  status: MetricStatus;
  errorCode: string | null;
}

export interface AlertEventRecord {
  id: string;
  ruleId: string | null;
  eventKey: string;
  title: string;
  body: string;
  severity: AlertSeverity;
  createdAt: string;
  acknowledgedAt: string | null;
}

export interface IngestLogRecord {
  id: string;
  accountId: string | null;
  pageType: string;
  source: string;
  matchedEmail: string;
  itemsImported: number;
  status: string;
  errorCode: string | null;
  createdAt: string;
}

// --- Dashboard View Models ---

export interface CurrencyMonthlyTotal {
  currency: string;
  monthlyEquivalentMinor: number;
  actualMonthlyDueMinor: number;
  activeSubscriptionCount: number;
}

export interface CurrencyCreditTotal {
  currency: string;
  remainingMinor: number;
  creditCount: number;
}

export interface StoragePoolOverview {
  id: string;
  label: string;
  isShared: boolean;
  memberAccountIds: string[];
  memberLabels: string[];
  capacityBytes: number | null;
  usedBytes: number | null;
  usagePercent: number | null;
}

export interface AccountDashboardRow {
  id: string;
  account: AccountRecord;
  connections: ConnectionRecord[];
  driveQuota: DriveStorageQuota | null;
  googleOneBreakdown: GoogleOneStorageBreakdown | null;
  driveSyncStatus: MetricStatus;
  driveSource: string | null;
  driveLastOkAt: string | null;
  driveErrorCode: string | null;
  storagePoolId: string | null;
  storagePoolLabel: string | null;
  activeSubscriptions: SubscriptionRecord[];
  familyId: string | null;
  familyLabel: string | null;
  familyRole: string | null;
  gcpProjectCount: number;
  gcpBillingAccountCount: number;
  gcpIdleResourceCount: number;
  agyStatus: MetricStatus;
  overallStatus: MetricStatus;
}

export interface OverviewSummary {
  totalAccounts: number;
  connectedAccounts: number;
  needsReauthAccounts: number;
  activeSubscriptionCount: number;
  currencyMonthlyTotals: CurrencyMonthlyTotal[];
  distinctStoragePoolCount: number;
  deduplicatedCapacityBytes: number;
  deduplicatedUsedBytes: number;
  accountsWithoutFixedLimitCount: number;
  gcpProjectCount: number;
  gcpBillingAccountCount: number;
  gcpIdleResourceCount: number;
  gcpCreditsCount: number;
  gcpRemainingCreditsByCurrency: CurrencyCreditTotal[];
  familyGroupCount: number;
  unacknowledgedAlertCount: number;
  upcomingRenewalCount: number;
}

export interface StorageHistoryPoint {
  id: string;
  observedAt: string;
  usageBytes: number;
  driveBytes: number | null;
  gmailBytes: number | null;
  photosBytes: number | null;
  otherServicesBytes: number | null;
  limitBytes: number | null;
}

export interface BrowserEnvironmentInfo {
  platform: string;
  hasDisplay: boolean;
  recommendedLoginMode: "desktop" | "remote_viewport";
  chromeDetected: boolean;
  chromePath: string | null;
  chromeName: string | null;
  dataDir: string;
  oauthClientConfigured: boolean;
  oauthClientIdPreview: string | null;
  syncIntervalMinutes: number;
  webhookUrlConfigured: boolean;
}

export interface DashboardSnapshot {
  summary: OverviewSummary;
  accountRows: AccountDashboardRow[];
  storagePools: StoragePoolOverview[];
  resourcePools: ResourcePoolRecord[];
  subscriptions: SubscriptionRecord[];
  familyGroups: FamilyGroupRecord[];
  familyMembers: FamilyMemberRecord[];
  familyDirectoryMembers: FamilyDirectoryMemberRecord[];
  gcpBillingAccounts: GCPBillingAccountRecord[];
  gcpProjects: GCPProjectRecord[];
  gcpResources: GCPResourceRecord[];
  gcpCredits: GCPCreditRecord[];
  accountResourceLinks: AccountResourceLink[];
  alerts: AlertEventRecord[];
  recentSyncRuns: SyncRunRecord[];
  recentIngestLogs: IngestLogRecord[];
  activeJobs: SyncJobProgress[];
  environment: BrowserEnvironmentInfo;
}

// --- Extractor Output Contracts ---

export interface ExtractedSubscription {
  product: string;
  planName: string;
  channel: string;
  billingCycle: BillingCycle;
  regularAmountMinor: number;
  promoAmountMinor?: number | null;
  promoEndsAt?: string | null;
  currency: string;
  renewalAt?: string | null;
  status: string;
  beneficiaryScope?: "individual" | "family_shared" | "unknown";
}

export interface ExtractedFamilyMember {
  name: string;
  email: string;
  role: "manager" | "member" | "invited";
  status: "active" | "invited";
  storageUsedBytes?: number | null;
}

export interface ExtractedGCPProject {
  projectId: string;
  projectNumber: string;
  displayName: string;
  billingAccountId?: string | null;
  lifecycleState?: string;
}

export interface ExtractedGCPBillingAccount {
  billingAccountId: string;
  displayName: string;
  currency: string;
  open: boolean;
  estimatedMonthSpendMinor?: number | null;
}

export interface ExtractedGCPCredit {
  label: string;
  billingAccountId?: string | null;
  originalAmountMinor: number;
  remainingAmountMinor?: number | null;
  currency: string;
  expiresAt?: string | null;
  scopeNote?: string;
}

export interface ModuleExtractionResult<T> {
  module: SyncModuleKey;
  status: SyncModuleStatus;
  detectedEmail: string | null;
  pageUrl?: string;
  data?: T;
  detail?: string;
}

export interface ExtractedIdentityData {
  email: string;
  displayName?: string | null;
  avatarUrl?: string | null;
}

export interface ExtractedGoogleOneData {
  breakdown: GoogleOneStorageBreakdown;
  aiPlanTier?: string | null;
  aiPlanRole?: "payer" | "shared" | "free" | "unknown";
  aiCreditsInfo?: string | null;
  subscriptions?: ExtractedSubscription[];
}

export interface ExtractedRegionData {
  paymentsCountry?: string | null;
  playCountry?: string | null;
}

export interface ExtractedFamilyData {
  inFamily: boolean;
  groupLabel?: string | null;
  members: ExtractedFamilyMember[];
}

export interface ExtractedGCPConsoleData {
  projects: ExtractedGCPProject[];
  billingAccounts: ExtractedGCPBillingAccount[];
  credits: ExtractedGCPCredit[];
}

export interface FullWebExtractionBundle {
  accountId: string;
  expectedEmail: string | null;
  detectedEmail: string | null;
  identity?: ModuleExtractionResult<ExtractedIdentityData>;
  googleOne?: ModuleExtractionResult<ExtractedGoogleOneData>;
  paymentsSubscriptions?: ModuleExtractionResult<ExtractedSubscription[]>;
  paymentsCountry?: ModuleExtractionResult<ExtractedRegionData>;
  playSubscriptions?: ModuleExtractionResult<ExtractedSubscription[]>;
  playCountry?: ModuleExtractionResult<ExtractedRegionData>;
  youtube?: ModuleExtractionResult<ExtractedSubscription[]>;
  family?: ModuleExtractionResult<ExtractedFamilyData>;
  gcpConsole?: ModuleExtractionResult<ExtractedGCPConsoleData>;
  capturedAt: string;
}

export interface RemoteLoginSessionInfo {
  loginId: string;
  accountId: string | null;
  mode: "desktop" | "remote_viewport";
  status: "starting" | "waiting_for_login" | "completing" | "completed" | "failed" | "cancelled";
  detectedEmail: string | null;
  currentUrl: string | null;
  message: string;
  wsPath?: string;
  startedAt: string;
}

export type ServerSSEEvent =
  | { type: "snapshot_updated"; timestamp: string; reason: string }
  | { type: "sync_progress"; job: SyncJobProgress }
  | { type: "login_status"; session: RemoteLoginSessionInfo }
  | { type: "toast"; level: "info" | "success" | "warning" | "error"; message: string };
