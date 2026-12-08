export async function collectReportRows(loadPage) {
  const size = 100
  const first = await loadPage(0, size)
  if (Array.isArray(first)) return first
  const rows = [...first.content]
  for (let page = 1; page < first.totalPages; page++) {
    const next = await loadPage(page, size)
    if (next.page !== page || next.totalPages !== first.totalPages || next.totalElements !== first.totalElements) {
      throw new Error('The report changed while loading. Refresh it and try again.')
    }
    rows.push(...next.content)
  }
  if (rows.length !== first.totalElements || new Set(rows.map(row => row.id)).size !== rows.length) {
    throw new Error('The complete report could not be loaded. Refresh it and try again.')
  }
  return rows
}
