// Sanitize PostgREST .or() search terms while preserving international names.
// Only Unicode letters, numbers, underscores, and spaces remain.
export function sanitizeSearchTerm(value: string, maxLength: number): string {
  return value.trim().replace(/[^\\p{L}\\p{N}_ ]/gu, "").slice(0, maxLength);
}
