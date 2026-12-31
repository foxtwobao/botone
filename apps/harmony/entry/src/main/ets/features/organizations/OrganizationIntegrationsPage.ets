// OrganizationIntegrationsPage (B13, mobile (settings)/organization/integrations.tsx): a read-only
// inventory of the apps and MCP servers the organization's members connected, and how many of those
// connections are shared. Only its owner and admins see it, and only from an active Space of the
// organization; the counts are what the server saved, read once per visit and after each signal.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { captureContext, rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { decodeOrganizationIntegrations } from '../../contract/decode-organizations';
import type { OrganizationIntegrationView, OrganizationView } from '../../contract/decode-organizations';
import { followOrganizationChanges, organizationStore } from '../../stores/organization-store';
import { subscribeSpaceChange } from '../../realtime/roster';
import { canManageOrganizationMembers, organizationInventoryAvailable } from './organization-rules';
import { integrationSummary, inventoryNote, inventoryUnavailable } from './organization-presenter';

const EMPTY_INPUT: Record<string, Object> = {};

@ComponentV2
export struct OrganizationIntegrationsPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** The organization to show; the active one when empty. */
  @Param organizationId: string = '';
  @Local organization: OrganizationView | null = null;
  @Local listError: string = '';
  @Local listLoaded: boolean = false;
  /** The Space the inventory is read in: the organization's default, once it can be asked. */
  @Local spaceId: string = '';
  @Local rows: OrganizationIntegrationView[] = [];
  @Local loadError: string = '';
  @Local loaded: boolean = false;
  private requestId: number = 0;
  private offStore: (() => void) | null = null;
  private offSignal: (() => void) | null = null;
  private offInventory: (() => void) | null = null;

  aboutToAppear(): void {
    this.offStore = organizationStore.subscribe((): void => { this.follow(); });
    this.offSignal = followOrganizationChanges((): void => { void this.load(); });
    this.offInventory = subscribeSpaceChange((kind: string): void => {
      if (kind === 'integrationInventory') void this.load();
    });
    this.follow();
    void organizationStore.refresh();
  }

  aboutToDisappear(): void {
    this.requestId += 1;
    this.offStore?.();
    this.offSignal?.();
    this.offInventory?.();
    this.offStore = null;
    this.offSignal = null;
    this.offInventory = null;
  }

  /** The organization this page speaks for, mirrored from the store. */
  private follow(): void {
    const list = organizationStore.list;
    const before = this.spaceId;
    this.listError = organizationStore.error;
    this.listLoaded = list !== null;
    let organization = organizationStore.active();
    if (this.organizationId) {
      organization = null;
      for (const entry of list?.organizations ?? []) {
        if (entry.id === this.organizationId) organization = entry;
      }
    }
    this.organization = organization;
    // The inventory is read again only when the Space it lives in changes.
    if (before !== (this.available() ? organization?.defaultSpaceId ?? '' : '')) void this.load();
  }

  /** Whether the inventory can be asked for at all. */
  private available(): boolean {
    const organization = this.organization;
    return organization !== null && canManageOrganizationMembers(organization)
      && organizationInventoryAvailable(organization);
  }

  private async load(): Promise<void> {
    const requestId = ++this.requestId;
    this.loadError = '';
    this.spaceId = this.available() ? this.organization?.defaultSpaceId ?? '' : '';
    if (!this.spaceId) {
      this.rows = [];
      this.loaded = false;
      return;
    }
    try {
      const context = await captureContext(this.spaceId);
      const decoded = decodeOrganizationIntegrations(
        await rpc('organizations/integrations', EMPTY_INPUT, { context: context }),
      );
      if (decoded === null) throw new RpcError('Unexpected response from the server');
      if (requestId !== this.requestId) return;
      this.rows = decoded;
      this.loaded = true;
    } catch (err) {
      if (requestId !== this.requestId) return;
      this.loadError = errorText(err instanceof RpcError ? err as RpcError : null);
    }
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Integrations'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            if (this.listError && !this.listLoaded) {
              ErrorText({ message: this.listError })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void organizationStore.refresh(); },
              })
            } else if (this.loadError && this.listLoaded) {
              ErrorText({ message: this.loadError })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { void this.load(); },
              })
            } else if (!this.listLoaded) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else if (!this.available()) {
              ModelSettingsRow({
                title: this.organization !== null && canManageOrganizationMembers(this.organization)
                  ? inventoryUnavailable() : t('Only owners and admins can view integrations.'),
                interactive: false,
              })
            } else if (this.loadError) {
              ErrorText({ message: this.loadError })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
            } else if (!this.loaded) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else {
              Column() {
                ForEach(this.rows, (row: OrganizationIntegrationView): void => {
                  ModelSettingsRow({
                    title: integrationSummary(row).title,
                    detail: integrationSummary(row).detail,
                    interactive: false,
                  })
                }, (row: OrganizationIntegrationView): string => JSON.stringify(row))
                if (this.rows.length === 0) {
                  ModelSettingsRow({ title: t('No integrations recorded'), interactive: false })
                }
              }
              .width('100%')
              .clip(true)
              .borderRadius(12)
              Text(inventoryNote())
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .width('100%')
            }
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
