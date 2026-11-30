import { jobScheduleLabel } from '../lib/jobSchedule'
import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../Auth/useAuth'
import CleanerApplication from '../components/CleanerApplication'
import { isMissingJobReviewSchema, jobReviewSetupMessage } from '../lib/jobReviewSchema'
import { supabase } from '../lib/supabase'
import PagedList from '../components/PagedList'
import JobDetailsDialog from '../components/JobDetailsDialog'
import CleanerJobSubmitter from '../components/CleanerJobSubmitter'
import CustomerContact from '../components/CustomerContact'
import { useVisibleRefresh } from '../lib/useVisibleRefresh'

import cleanerArrival from '../assets/cleaner-arrival.jpg'
import './CleanerJobs.css'

const serviceNames = { normal: 'Normal cleaning', toilet: 'Toilet cleaning', deep: 'Deep cleaning + sofa' }

function JobFacts({ job }) {
  return <ul className="cleanerFacts" aria-label="Job details">
    <li>{job.floor_area_sqm} m²</li>
    <li>{job.requested_duration_minutes} min</li>
    <li>{job.requested_cleaner_count} {job.requested_cleaner_count === 1 ? 'cleaner' : 'cleaners'}</li>
  </ul>
}

const jobFields = 'id, service_type, floor_area_sqm, requested_duration_minutes, requested_cleaner_count'
function openJobsQuery(userId) {
  return supabase.from('cleaning_requests').select(jobFields + ', requested_start_at, city')
    .eq('status', 'open').eq('moderation_status', 'approved').neq('customer_id', userId)
    .order('created_at', { ascending: false }).order('id', { ascending: false })
}

export default function CleanerJobs({ applicationDraft, onApplicationDraft }) {
  const { user } = useAuth()
  const [reapplying, setReapplying] = useState(Boolean(applicationDraft))
  const [profile, setProfile] = useState(undefined)
  const [statusRevision, setStatusRevision] = useState(0)
  const [statusError, setStatusError] = useState('')
  const [availableRevision, setAvailableRevision] = useState(0)
  const [acceptedRevision, setAcceptedRevision] = useState(0)
  const [skippedJobs, setSkippedJobs] = useState([])
  const [openJob, setOpenJob] = useState(null)
  const loadAvailableJobs = useCallback(async (start, end, signal) => {
    let query = openJobsQuery(user.id)
    if (skippedJobs.length) query = query.not('id', 'in', '(' + skippedJobs.join(',') + ')')
    const result = await query.range(start, end).abortSignal(signal)
    return isMissingJobReviewSchema(result.error) ? { error: new Error(jobReviewSetupMessage) } : result
  }, [user.id, skippedJobs])
  const acceptedQuery = useCallback(() => supabase.from('bookings')
    .select(`
      id, status, customer_confirmed_at,
      request:cleaning_requests!inner(
        ${jobFields}, status, city, requested_start_at,
        address:request_addresses(address_line_1, address_line_2, postcode, city)
      )
    `)
    .eq('cleaner_id', user.id).neq('status', 'cancelled')
    .order('created_at', { ascending: false }).order('id', { ascending: false }), [user.id])

  const [busyJobId, setBusyJobId] = useState('')
  const [message, setMessage] = useState('')
  const [errorMessage, setErrorMessage] = useState('')
  const refreshStatus = useCallback(() => setStatusRevision(value => value + 1), [])
  const refreshAvailableJobs = useCallback(() => setAvailableRevision(value => value + 1), [])
  const refreshAcceptedJobs = useCallback(() => setAcceptedRevision(value => value + 1), [])
  const approvalStatus = profile?.approval_status
  useVisibleRefresh(refreshStatus, approvalStatus === 'pending')
  useVisibleRefresh(refreshAvailableJobs, approvalStatus === 'approved' && !busyJobId)
  useVisibleRefresh(refreshAcceptedJobs, approvalStatus === 'approved' && !busyJobId)

  useEffect(() => {
    const controller = new AbortController()
    supabase.from('cleaner_profiles').select('approval_status').eq('user_id', user.id)
      .abortSignal(controller.signal).maybeSingle().then(({ data, error }) => {
        if (controller.signal.aborted) return
        if (error) setStatusError('Could not load your cleaner application status.')
        else {
          setStatusError('')
          setProfile(data)
        }
      })
    return () => controller.abort()
  }, [user.id, statusRevision])

  async function acceptJob(requestId) {
    setBusyJobId(requestId)
    setMessage('')
    setErrorMessage('')
    const { error } = await supabase.rpc('accept_cleaning_job', { p_request_id: requestId })
    setBusyJobId('')
    if (error) setErrorMessage(error.message)
    else setMessage('Job accepted. The customer needs to confirm you before you can see their address and contact details.')
    refreshAvailableJobs()
    setAcceptedRevision(value => value + 1)
  }

  return (
    <main className="cleanerPage" aria-labelledby="cleaner-jobs-heading">
      <header className="card cleanerIntro">
        <div className="cleanerIntroCopy">
          {approvalStatus === 'approved' && <span className="cleanerAccessBadge">Approved cleaner</span>}
          <h1 id="cleaner-jobs-heading">Cleaner jobs</h1>
          <p>{approvalStatus === 'approved' ? 'Find your next clean and manage the bookings you’ve accepted.' : 'Apply to clean with Wash and track your application here.'}</p>
        </div>
        <img className="cleanerIntroPhoto" src={cleanerArrival} width="880" height="495" alt="" />
      </header>
      {(approvalStatus !== 'approved' || statusError) && <section className="card cleanerAccessPanel" aria-label="Cleaner application">
        {profile === undefined && !statusError && <p className="historyMessage" role="status">Loading cleaner profile…</p>}
        {(profile === null || (approvalStatus === 'rejected' && reapplying)) && (
          <CleanerApplication user={user} draft={applicationDraft} onDraftChange={onApplicationDraft} onSubmitted={application => {
            setProfile(application)
            onApplicationDraft(null)
            setReapplying(false)
          }} />
        )}
        {approvalStatus === 'pending' && <p className="historyMessage" role="status">Your application is in the admin review queue and is awaiting approval.</p>}
        {approvalStatus === 'rejected' && !reapplying && <>
          <p className="historyMessage">Your cleaner application was not approved. You can submit a new application for review.</p>
          <button type="button" className="signOut" onClick={() => setReapplying(true)}>Reapply as a cleaner</button>
        </>}
        {statusError && <p className="authError" role="alert">{statusError}</p>}
        {(statusError || approvalStatus === 'pending') && <button type="button" className="signOut" onClick={refreshStatus}>Check application status</button>}
      </section>}
      {message && approvalStatus === 'approved' && <p className="authMessage" role="status">{message}</p>}
      {errorMessage && <p className="authError" role="alert">{errorMessage}</p>}

      {approvalStatus === 'approved' && <div className="cleanerBoard">
        <section className="card cleanerPanel" aria-labelledby="cleaner-available-title">
          <div className="cleanerPanelHeader">
            <h2 id="cleaner-available-title">Available jobs</h2>
            <button type="button" className="signOut" onClick={refreshAvailableJobs} disabled={Boolean(busyJobId)}
              aria-label="Refresh available jobs">Refresh</button>
          </div>
          <p className="cleanerPanelHint">Review the area, schedule, and cleaning details before you accept.</p>
          {skippedJobs.length > 0 && <button type="button" className="signOut" onClick={() => setSkippedJobs([])}>Show declined jobs</button>}
          <PagedList key={skippedJobs.join(',')} loadPage={loadAvailableJobs} revision={availableRevision} label="available jobs"
            empty={<><strong>No open jobs right now.</strong><span>New jobs appear here after Wash approves them.</span></>} keepRowsOnRefresh>
            {job => <article className="cleanerJob" key={job.id}>
              <h3>{serviceNames[job.service_type] ?? job.service_type}</h3>
              <p className="cleanerLocation">{job.city || 'Area not specified'}</p>
              <JobFacts job={job} />
              <p className="cleanerSchedule">{jobScheduleLabel(job.requested_start_at)}</p>
              <div className="cleanerJobActions">
                <button type="button" className="signOut" aria-haspopup="dialog" onClick={() => setOpenJob({ job })}>View details</button>
                <button type="button" className="jobAccept" disabled={Boolean(busyJobId)} aria-busy={busyJobId === job.id}
                  onClick={() => acceptJob(job.id)}>{busyJobId === job.id ? 'Accepting…' : 'Accept job'}</button>
                <button type="button" className="signOut" disabled={Boolean(busyJobId)}
                  onClick={() => setSkippedJobs(ids => [...ids, job.id])}>Decline job</button>
              </div>
            </article>}
          </PagedList>
        </section>
        <section className="card cleanerPanel cleanerBookings" aria-labelledby="cleaner-accepted-title">
          <div className="cleanerPanelHeader"><h2 id="cleaner-accepted-title">Your accepted jobs</h2></div>
          <p className="cleanerPanelHint">Addresses and customer contact details for your bookings.</p>
          <PagedList keepRowsOnRefresh query={acceptedQuery} revision={acceptedRevision} label="accepted jobs"
            empty={<><strong>No accepted jobs yet.</strong><span>Accept an available job to add it here.</span></>}>
            {({ id, status, customer_confirmed_at: confirmedAt, request: job }) => {
              const address = job.address
              const canContact = Boolean(confirmedAt) && (status === 'accepted' || status === 'in_progress') && (job.status === 'assigned' || job.status === 'in_progress')
              return <article className="cleanerJob" key={id}>
                <span className="cleanerBookingStatus">{confirmedAt ? job.status.replaceAll('_', ' ') : 'Awaiting customer confirmation'}</span>
                <h3>{serviceNames[job.service_type] ?? job.service_type}</h3>
                <p className="cleanerLocation">{address ? [address.address_line_1, address.address_line_2, address.city, address.postcode].filter(Boolean).join(', ') : confirmedAt ? 'Address unavailable' : job.city || 'Area not specified'}</p>
                <JobFacts job={job} />
                <p className="cleanerSchedule">{jobScheduleLabel(job.requested_start_at)}</p>
                <div className="cleanerJobActions">
                  <button type="button" className="signOut" aria-haspopup="dialog" onClick={() => setOpenJob({ job, confirmed: Boolean(confirmedAt), contactBookingId: canContact ? id : null })}>View details</button>
                  {canContact && <CustomerContact bookingId={id} />}
                </div>
              </article>
            }}
          </PagedList>
        </section>
      </div>}
      {openJob && <JobDetailsDialog job={openJob.job} showMedia={Boolean(openJob.confirmed)} onClose={() => setOpenJob(null)}>
        {openJob.confirmed
          ? <CleanerJobSubmitter key={openJob.job.id} jobId={openJob.job.id} city={openJob.job.city} contactBookingId={openJob.contactBookingId} />
          : <p className="historyMessage">The address, customer details, and attachments become available after the customer confirms you.</p>}
      </JobDetailsDialog>}
    </main>
  )
}
