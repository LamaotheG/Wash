import { useEffect, useState } from 'react'

const pageSize = 25

// Keep one page in memory. The extra row tells us whether Next is available.
export default function PagedList({ label, query, loadPage, children, empty, revision = 0, keepRowsOnRefresh = false }) {
  const [page, setPage] = useState(0)
  const [attempt, setAttempt] = useState(0)
  const [result, setResult] = useState(null)
  const source = loadPage ?? query

  useEffect(() => {
    const controller = new AbortController()
    async function load() {
      const start = page * pageSize
      try {
        const { data, error } = loadPage
          ? await loadPage(start, start + pageSize, controller.signal)
          : await query().range(start, start + pageSize).abortSignal(controller.signal)
        if (error) throw error
        if (!controller.signal.aborted) {
          setResult({ source, page, revision, attempt, rows: data.slice(0, pageSize), hasNext: data.length > pageSize })
        }
      } catch (error) {
        if (!controller.signal.aborted) setResult(previous => {
          const retained = keepRowsOnRefresh && previous?.source === source && previous.page === page
          return {
            source, page, revision, attempt,
            rows: retained ? previous.rows : undefined,
            hasNext: retained && previous.hasNext,
            error: error.message || 'Could not load this page.',
          }
        })
      }
    }
    load()
    return () => controller.abort()
  }, [query, loadPage, source, page, revision, attempt, keepRowsOnRefresh])

  const samePage = result?.source === source && result.page === page
  const upToDate = samePage && result.revision === revision && result.attempt === attempt
  const current = (upToDate || (samePage && keepRowsOnRefresh && result.rows)) ? result : null

  return (
    <>
      {!current && <p className="historyMessage" role="status">Loading {label}…</p>}
      {upToDate && current?.error && <><p className="authError" role="alert">{current.rows ? 'Could not refresh. Showing the last loaded results.' : current.error}</p><button type="button" className="signOut" onClick={() => setAttempt(attempt + 1)}>Try again</button></>}
      {current?.rows?.length === 0 && <p className="historyMessage">{page ? 'No more results on this page.' : empty}</p>}
      {current?.rows?.map(children)}
      {(page > 0 || current?.hasNext) && <nav className="accountActions" aria-label={label + ' pages'}>
        <button type="button" className="signOut" disabled={!page} onClick={() => setPage(page - 1)}>Previous</button>
        <span className="historyMessage">Page {page + 1}</span>
        <button type="button" className="signOut" disabled={!current?.hasNext} onClick={() => setPage(page + 1)}>Next</button>
      </nav>}
    </>
  )
}
