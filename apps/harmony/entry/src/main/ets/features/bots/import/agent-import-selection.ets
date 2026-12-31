interface SelectionEntry {
  id: string;
  destination: string;
}

export function agentImportUncheckedByDefault(plan: Record<string, Object>): string[] {
  const unchecked: string[] = [];
  const skills = plan['skills'] as Object[] | undefined;
  const instructions = plan['instructions'] as Object[] | undefined;
  const memory = plan['memory'] as Object[] | undefined;
  if (skills !== undefined) {
    for (const raw of skills) {
      const item = raw as Record<string, Object>;
      const warnings = item['warnings'] as string[] | undefined;
      if (warnings !== undefined && (warnings.includes('runs_code') || warnings.includes('bundled_files'))) {
        unchecked.push(String(item['id']));
      }
    }
  }
  const pushStock = (items: Object[] | undefined): void => {
    if (items === undefined) {
      return;
    }
    for (const raw of items) {
      const item = raw as Record<string, Object>;
      if (item['stock'] === true) {
        unchecked.push(String(item['id']));
      }
    }
  };
  pushStock(instructions);
  pushStock(memory);
  const pushKeyed = (items: Object[] | undefined): void => {
    if (items === undefined) {
      return;
    }
    for (const raw of items) {
      const item = raw as Record<string, Object>;
      if (item['containsKey'] === true) {
        unchecked.push(String(item['id']));
      }
    }
  };
  pushKeyed(instructions);
  pushKeyed(memory);
  pushKeyed(skills);
  const routines = plan['routines'] as Object[] | undefined;
  if (routines !== undefined) {
    for (const raw of routines) {
      const item = raw as Record<string, Object>;
      if (looksLikeCredential(String(item['content'] ?? ''))) {
        unchecked.push(String(item['id']));
      }
    }
  }
  const workspaceFiles = plan['workspaceFiles'] as Object[] | undefined;
  if (workspaceFiles !== undefined) {
    for (const raw of workspaceFiles) {
      const item = raw as Record<string, Object>;
      unchecked.push(String(item['id']));
    }
  }
  return unchecked;
}

function looksLikeCredential(text: string): boolean {
  const patterns: RegExp[] = [
    /sk-(?:ant-(?:api\d\d-)?|or-v1-|proj-)?[A-Za-z0-9_-]{20,}/,
    /gh[pousr]_[A-Za-z0-9]{36,}/,
    /github_pat_[A-Za-z0-9_]{22,}/,
    /xox[abposr]-[A-Za-z0-9-]{10,}/,
    /(?:AKIA|ASIA)[0-9A-Z]{16}/,
    /AIza[0-9A-Za-z_-]{35}/,
    /glpat-[A-Za-z0-9_-]{20,}/,
    /hf_[A-Za-z0-9]{30,}/,
    /[rs]k_live_[A-Za-z0-9]{20,}/,
    /whsec_[A-Za-z0-9+/]{24,}/,
    /rk(?:z|pa)_[A-Za-z0-9_-]{20,}/,
    /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/,
  ];
  for (const pattern of patterns) {
    if (pattern.test(text)) {
      return true;
    }
  }
  return false;
}

function chosenIds(plan: Record<string, Object>, key: string, unchecked: Set<string>): string[] {
  const list = plan[key] as Object[] | undefined;
  const ids: string[] = [];
  if (list === undefined) {
    return ids;
  }
  for (const raw of list) {
    const item = raw as Record<string, Object>;
    const id = String(item['id']);
    if (!unchecked.has(id)) {
      ids.push(id);
    }
  }
  return ids;
}

function chosenWorking(plan: Record<string, Object>, key: string, unchecked: Set<string>): string[] {
  const list = plan[key] as Object[] | undefined;
  const ids: string[] = [];
  if (list === undefined) {
    return ids;
  }
  for (const raw of list) {
    const item = raw as Record<string, Object>;
    const id = String(item['id']);
    if (unchecked.has(id)) {
      continue;
    }
    const status = item['status'] as Record<string, Object> | undefined;
    const kind = status !== undefined ? String(status['kind'] ?? '') : 'ready';
    const warnings = item['warnings'] as string[] | undefined;
    if (kind === 'unsupported' || (warnings !== undefined && warnings.includes('unsupported_command'))) {
      continue;
    }
    ids.push(id);
  }
  return ids;
}

export function agentImportSelection(plan: Record<string, Object>, unchecked: Set<string>,
  modelUsable: boolean): Record<string, Object> {
  const memoryIds: SelectionEntry[] = [];
  const memory = plan['memory'] as Object[] | undefined;
  if (memory !== undefined) {
    for (const raw of memory) {
      const item = raw as Record<string, Object>;
      const id = String(item['id']);
      if (!unchecked.has(id)) {
        memoryIds.push({ id: id, destination: 'bot' });
      }
    }
  }
  const model = plan['model'] as Record<string, Object> | null | undefined;
  const modelId = model !== undefined && model !== null ? String(model['id']) : '';
  const body: Record<string, Object> = {};
  body['instructions'] = chosenIds(plan, 'instructions', unchecked);
  body['memory'] = memoryIds;
  body['skills'] = chosenWorking(plan, 'skills', unchecked);
  body['model'] = modelUsable && modelId.length > 0 && !unchecked.has(modelId);
  body['mcpServers'] = chosenWorking(plan, 'mcpServers', unchecked);
  body['routines'] = chosenIds(plan, 'routines', unchecked);
  body['apiKeys'] = chosenIds(plan, 'apiKeys', unchecked);
  body['leftovers'] = chosenIds(plan, 'leftovers', unchecked);
  body['workspaceFiles'] = chosenIds(plan, 'workspaceFiles', unchecked);
  return body;
}
