// Debug-only smoke navigation is valid only inside the signed-in session that received it.
export function smokeNavigationEnabled(debug: boolean, phase: string): boolean {
  return debug && phase === 'me';
}

export class SmokeNavigationPending {
  private value: boolean = false;

  set(): void {
    this.value = true;
  }

  take(signedIn: boolean): boolean {
    const pending = this.value && signedIn;
    this.value = false;
    return pending;
  }

  clear(): void {
    this.value = false;
  }
}
