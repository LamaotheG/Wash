import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import CustomerContact from './CustomerContact'

export default function CleanerJobSubmitter({ jobId, city, contactBookingId }) {
  const [attempt, setAttempt] = useState(0)
  const [result, setResult] = useState(null)
  const current = result?.attempt === attempt ? result : null

  useEffect(() => {
    const controller = new AbortController()
    supabase.rpc('get_cleaner_job_submitter', { p_request_id: jobId })
      .abortSignal(controller.signal).then(({ data, error }) => {
        if (!controller.signal.aborted) setResult({ attempt, data, error })
      })
    return () => controller.abort()
  }, [attempt, jobId])

  return (
    <section aria-labelledby="cleaner-job-submitter-title">
      <h3 id="cleaner-job-submitter-title">Submitted by</h3>
      {!current && <p className="historyMessage" role="status">Loading customer details…</p>}
      {current?.error && <>
        <p className="authError" role="alert">Could not load customer details.</p>
        <button type="button" className="signOut" onClick={() => setAttempt(value => value + 1)}>Retry customer details</button>
      </>}
      {current && !current.error && <dl className="jobDetailsFacts">
        <div><dt>Customer name</dt><dd>{current.data?.full_name || 'Unavailable'}</dd></div>
        <div><dt>Job area</dt><dd>{city || 'Area not specified'}</dd></div>
      </dl>}
      {contactBookingId && <CustomerContact bookingId={contactBookingId} />}
    </section>
  )
}
