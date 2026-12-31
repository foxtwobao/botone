// Debug-only smoke navigation is valid only inside the signed-in session that received it.
export function smokeNavigationEnabled(debug: boolean, phase: string): boolean {
  return debug && phase === 'me';
}

export function smokeDestination(action: string, value: string): string {
  if (action !== 'ohos.want.action.viewData') return '';
  return ['computers', 'board', 'collections', 'agentImport'].includes(value) ? value : '';
}

export class SmokeNavigationPending {
  private value: string = '';

  set(destination: string = 'computers'): void {
    this.value = destination;
  }

  destination(): string {
    return this.value;
  }

  take(signedIn: boolean): boolean {
    const pending = this.value.length > 0 && signedIn;
    this.clear();
    return pending;
  }

  clear(): void {
    this.value = '';
  }
}
