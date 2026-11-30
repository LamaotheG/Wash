import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'

export default function AdminJobSubmitter({ jobId }) {
  const [attempt, setAttempt] = useState(0)
  const [result, setResult] = useState(null)
  const current = result?.attempt === attempt ? result : null

  useEffect(() => {
    const controller = new AbortController()
    supabase.rpc('get_admin_job_submitter', { p_request_id: jobId })
      .abortSignal(controller.signal).then(({ data, error }) => {
        if (!controller.signal.aborted) setResult({ attempt, data, error })
      })
    return () => controller.abort()
  }, [attempt, jobId])

  return (
    <section aria-labelledby="job-submitter-title">
      <h3 id="job-submitter-title">Submitted by</h3>
      {!current && <p className="historyMessage" role="status">Loading customer details…</p>}
      {current?.error && <>
        <p className="authError" role="alert">{current.error.code === 'PGRST202'
          ? 'Run the admin job submitter migration in Supabase to view customer details.'
          : 'Could not load customer details.'}</p>
        <button type="button" className="signOut" onClick={() => setAttempt(value => value + 1)}>Retry customer details</button>
      </>}
      {current && !current.error && !current.data && <p className="historyMessage">Customer details are unavailable.</p>}
      {current?.data && <dl className="jobDetailsFacts">
        <div><dt>Full name</dt><dd>{current.data.full_name || 'Not provided'}</dd></div>
        <div><dt>Email</dt><dd>{current.data.email || 'Not provided'}</dd></div>
        <div><dt>Phone number</dt><dd>{current.data.phone || 'Not provided'}</dd></div>
        <div><dt>Account ID</dt><dd>{current.data.id}</dd></div>
      </dl>}
    </section>
  )
}
