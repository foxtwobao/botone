import { currentSpaceSelectionGeneration } from '../../net/session';
import { currentScope } from '../../query/query-cache';

/** Capture before auth headers can fail. Reselecting the same Space is a new claim too. */
export function capturePageScope(): () => boolean {
  const scope = currentScope();
  const selection = currentSpaceSelectionGeneration();
  return (): boolean => selection === currentSpaceSelectionGeneration() && scope === currentScope();
}
