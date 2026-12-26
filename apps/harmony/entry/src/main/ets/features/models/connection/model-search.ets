// Compatible-model labels and search, independent of device URL parsing.
export function compatibleModelLabel(labels: Record<string, string> | undefined, id: string): string {
  if (labels !== undefined && Object.keys(labels).includes(id)) return labels[id] || id;
  return id;
}

export function filterCompatibleModels(rows: string[], labels: Record<string, string> | undefined,
  query: string): string[] {
  const terms = query.trim().toLowerCase().split(/\s+/).filter((term: string): boolean => !!term);
  if (terms.length === 0) return [...rows];
  return rows.filter((id: string): boolean => {
    const label = compatibleModelLabel(labels, id);
    const text = `${id} ${label} ${label.trim().replace(/\s+/g, ' ')}`.toLowerCase();
    return terms.every((term: string): boolean => text.includes(term));
  });
}
