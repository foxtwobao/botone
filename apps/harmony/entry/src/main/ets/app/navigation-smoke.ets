// Test-only Want bridge for external ArkUI smoke. It is deliberately not a product deep link:
// only the explicit harmonySmokeDestination parameter can request the computers destination.
import type { Want } from '@kit.AbilityKit';
import type { ThreadRoute } from '../features/chat/thread-route';

const STACK_KEY = 'rakazo.navigation.stack';
let pending = false;

function requested(want: Want): boolean {
  return want.action === 'ohos.want.action.viewData'
    && want.parameters?.['harmonySmokeDestination'] === 'computers';
}

function push(stack: NavPathStack): void {
  if (stack.getAllPathName().includes('computers')) return;
  const route: ThreadRoute = { botId: '', groupId: '', title: 'Computers' };
  stack.pushPathByName('computers', route);
}

export function requestSmokeNavigation(want: Want): void {
  if (!requested(want)) return;
  const stack = AppStorage.get<NavPathStack>(STACK_KEY);
  if (stack === undefined) pending = true;
  else push(stack);
}

export function consumeSmokeNavigation(stack: NavPathStack): void {
  if (!pending) return;
  pending = false;
  push(stack);
}
