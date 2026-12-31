// Test-only Want bridge for external ArkUI smoke. It is deliberately not a product deep link:
// only the explicit harmonySmokeDestination parameter can request an allowlisted destination.
import type { Want } from '@kit.AbilityKit';
import type { ThreadRoute } from '../features/chat/thread-route';
import { app } from './app-state';
import { smokeDestination, SmokeNavigationPending } from './navigation-smoke-rules';

const STACK_KEY = 'rakazo.navigation.stack';
const pending = new SmokeNavigationPending();

function push(stack: NavPathStack, name: string): void {
  if (stack.getAllPathName().includes(name)) return;
  const route: ThreadRoute = { botId: '', groupId: '', title: 'Computers' };
  stack.pushPathByName(name, name === 'computers' ? route : null);
}

export function requestSmokeNavigation(want: Want): void {
  const target = want.parameters?.['harmonySmokeDestination'];
  const name = smokeDestination(want.action ?? '', typeof target === 'string' ? target : '');
  if (!name) return;
  if (app.phase !== 'me') {
    pending.clear();
    return;
  }
  const stack = AppStorage.get<NavPathStack>(STACK_KEY);
  if (stack === undefined) pending.set(name);
  else push(stack, name);
}

export function consumeSmokeNavigation(stack: NavPathStack): void {
  const name = pending.destination();
  if (pending.take(app.phase === 'me')) push(stack, name);
}

export function clearSmokeNavigation(): void {
  pending.clear();
}
