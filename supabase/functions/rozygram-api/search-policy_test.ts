import { sanitizeSearchTerm } from "./search-policy.ts";

Deno.test("search keeps Cyrillic names and spaces", () => {
  const actual = sanitizeSearchTerm("  Борис Иванов  ", 30);
  if (actual !== "Борис Иванов") throw new Error("Cyrillic characters were not preserved");
});

Deno.test("search keeps Latin, Arabic, CJK, digits and usernames", () => {
  const actual = sanitizeSearchTerm("Alice_42 مرحبا 東京", 40);
  if (actual !== "Alice_42 مرحبا 東京") throw new Error("International letters or digits were removed");
});

Deno.test("search removes PostgREST filter syntax and wildcard characters", () => {
  const actual = sanitizeSearchTerm("Анна%,(x). OR id.eq.1", 50);
  if (actual !== "Аннаx OR ideq1") throw new Error("Search grammar characters were not stripped");
});

Deno.test("search term length is bounded", () => {
  const actual = sanitizeSearchTerm("Оченьдлинноепоисковоеслово", 8);
  if (actual !== "Оченьдли") throw new Error("Search length limit was not enforced");
});
