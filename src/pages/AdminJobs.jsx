import { jobScheduleLabel } from '../lib/jobSchedule'
import headerPhoto from '../assets/admin-cleaning-job.jpg'
import AdminPageHeader from '../components/AdminPageHeader'
import { useCallback, useState } from 'react'
import AdminJobSubmitter from '../components/AdminJobSubmitter'
import JobDetailsDialog from '../components/JobDetailsDialog'
import PagedList from '../components/PagedList'
import { jobAttachments } from '../lib/jobMedia'
import { isMissingJobReviewSchema, jobReviewSetupMessage } from '../lib/jobReviewSchema'
import { jobMediaBucket } from '../lib/request'
import { supabase } from '../lib/supabase'

const serviceNames = {
  normal: 'Normal cleaning',
  toilet: 'Toilet cleaning',
  deep: 'Deep cleaning + sofa',
}

function allJobsQuery(includeModeration = true, includeConfirmation = true) {
  return supabase.from('cleaning_requests')
    .select(`
      id, service_type, floor_area_sqm, requested_duration_minutes,
      requested_cleaner_count, requested_start_at, city, status${includeModeration ? ', moderation_status' : ''},
      address:request_addresses(address_line_1, address_line_2, city, postcode),
      booking:bookings(status${includeConfirmation ? ', customer_confirmed_at' : ''}, cleaner:profiles!bookings_cleaner_id_fkey(full_name))
    `)
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
}

function filteredJobsQuery(filter, includeConfirmation = true) {
  const query = allJobsQuery(true, includeConfirmation)
  if (filter === 'available') return query.eq('status', 'open').eq('moderation_status', 'approved')
  if (filter === 'pending') return query.eq('moderation_status', 'pending').in('status', ['open', 'awaiting_payment'])
  return query
}

export default function AdminJobs() {
  const [filter, setFilter] = useState('all')
  const [openJob, setOpenJob] = useState(null)
  const [confirmId, setConfirmId] = useState(null)
  const [deleting, setDeleting] = useState(false)
  const [approving, setApproving] = useState(false)
  const [revision, setRevision] = useState(0)
  const [notice, setNotice] = useState('')
  const [errorMessage, setErrorMessage] = useState('')
  const [needsSchemaUpdate, setNeedsSchemaUpdate] = useState(false)
  const busy = deleting || approving

  const loadJobs = useCallback(async (start, end, signal) => {
    let result = await filteredJobsQuery(filter).range(start, end).abortSignal(signal)
    if (!signal.aborted && result.error?.message?.includes('customer_confirmed_at')) {
      result = await filteredJobsQuery(filter, false).range(start, end).abortSignal(signal)
    }
    if (signal.aborted) return result

    const missingSchema = isMissingJobReviewSchema(result.error)
    setNeedsSchemaUpdate(missingSchema)
    if (!missingSchema) return result
    if (filter === 'all') return allJobsQuery(false, false).range(start, end).abortSignal(signal)
    return { error: new Error(jobReviewSetupMessage) }
  }, [filter])

  async function approveJob(jobId) {
    if (busy) return
    setApproving(true)
    setNotice('')
    setErrorMessage('')
    try {
      const { error } = await supabase.rpc('approve_cleaning_job', { p_request_id: jobId })
      if (error) throw error
      setNotice('Job approved.')
    } catch (error) {
      setErrorMessage(isMissingJobReviewSchema(error) ? jobReviewSetupMessage : error.message || 'Could not approve the job.')
    } finally {
      setApproving(false)
      setRevision(value => value + 1)
    }
  }

  function confirmDeletion(jobId) {
    setNotice('')
    setErrorMessage('')
    setConfirmId(jobId)
  }

  async function deleteJob(jobId) {
    if (busy) return
    setDeleting(true)
    setErrorMessage('')
    try {
      const { data: files, error: readError } = await jobAttachments(jobId)
      if (readError) throw readError
      const { data, error } = await supabase.rpc('delete_available_cleaning_job', { p_request_id: jobId })
      if (error) throw error
      setNotice(data === 'cancelled'
        ? 'Job removed from the board. The customer received a wallet credit.'
        : data === 'already_removed' ? 'This job was already removed from the board.' : 'Job deleted.')
      if (data === 'deleted' && files.length) {
        const { data: removed, error: storageError } = await supabase.storage.from(jobMediaBucket)
          .remove(files.map(file => file.object_path))
        if (storageError || removed.length !== files.length) setErrorMessage('The job was deleted. Some attachments still need to be removed from Storage.')
      }
    } catch (error) {
      if (isMissingJobReviewSchema(error)) setErrorMessage(jobReviewSetupMessage)
      else setErrorMessage(error.code === 'PGRST202' && error.message?.includes('delete_available_cleaning_job')
        ? 'Run 20261127000500_admin_delete_available_jobs.sql in the Wash Supabase SQL Editor, then try again.'
        : error.message || 'Could not delete this job. Please try again.')
    } finally {
      setConfirmId(null)
      setDeleting(false)
      setRevision(value => value + 1)
    }
  }

  return (
    <main className="adminWorkspace">
      <AdminPageHeader title="All cleaning jobs" photo={headerPhoto}>
        Review requests and attachments before publishing jobs to cleaners.
      </AdminPageHeader>
      <section className="card adminQueue" aria-label="Cleaning requests">
      <div className="accountActions jobFilters" role="group" aria-label="Job filters">
        {[['all', 'All jobs'], ['pending', 'Pending review'], ['available', 'Available only']].map(([value, label]) => (
          <button type="button" className="signOut" key={value} aria-pressed={filter === value}
            disabled={busy || (needsSchemaUpdate && value !== 'all')}
            onClick={() => { setFilter(value); setConfirmId(null) }}>{label}</button>
        ))}
      </div>
      {notice && <p className="authMessage" role="status">{notice}</p>}
      {errorMessage && <p className="authError" role="alert">{errorMessage}</p>}
      {needsSchemaUpdate && filter === 'all' && <>
        <p className="authMessage" role="status">{jobReviewSetupMessage} You can still open existing job details here.</p>
        <button type="button" className="signOut" onClick={() => setRevision(value => value + 1)}>Refresh jobs</button>
      </>}
      <PagedList key={filter} loadPage={loadJobs} revision={revision}
        label="cleaning jobs" empty={filter === 'pending' ? 'No jobs awaiting review.' : filter === 'available' ? 'No available jobs right now.' : 'No cleaning jobs on this page.'}>
        {(job) => {
          const address = job.address
          const booking = job.booking
          const needsReview = job.moderation_status === 'pending' && ['open', 'awaiting_payment'].includes(job.status)
          const location = address
            ? [address.address_line_1, address.address_line_2, [address.postcode, address.city].filter(Boolean).join(' ')].filter(Boolean).join(', ')
            : job.city || 'Address unavailable'

          return (
            <article className="jobItem" key={job.id}>
              <div className="jobDetails">
                <div className="adminRowTitle"><h2>{serviceNames[job.service_type] ?? job.service_type}</h2><span className="adminStatus" data-status={needsReview ? 'pending' : job.status}>{needsReview ? 'Pending review' : job.status.replaceAll('_', ' ')}</span></div>
                <p className="adminLocation">{location}</p>
                <span>{job.floor_area_sqm} m² · {job.requested_duration_minutes} min · {job.requested_cleaner_count} requested</span>
                <span>{jobScheduleLabel(job.requested_start_at)}</span>
                <span>{booking ? `Cleaner: ${booking.cleaner?.full_name || 'Name unavailable'} · ${booking.customer_confirmed_at === null && booking.status === 'accepted' ? 'Awaiting customer confirmation' : booking.status.replaceAll('_', ' ')}` : 'No cleaner assigned'}</span>
              </div>
              <div className="jobModeration">
                <button type="button" className="signOut" aria-haspopup="dialog" aria-label={'Open job details for ' + location} onClick={() => setOpenJob(job)}>Open</button>
                {needsReview && <button type="button" className="approveButton" disabled={busy || confirmId === job.id} onClick={() => approveJob(job.id)}>Approve job</button>}
                {!needsSchemaUpdate && job.status === 'open' && !booking && (confirmId === job.id ? (
                  <div className="jobDeleteConfirmation">
                    <p>Delete this job from the board?</p>
                    <div className="accountActions">
                      <button type="button" className="rejectButton" disabled={deleting} onClick={() => deleteJob(job.id)}>
                        {deleting ? 'Deleting…' : 'Confirm delete'}
                      </button>
                      <button type="button" className="signOut" disabled={deleting} onClick={() => setConfirmId(null)}>Cancel</button>
                    </div>
                  </div>
                ) : <button type="button" className="rejectButton" disabled={busy} onClick={() => confirmDeletion(job.id)}>Delete job</button>)}
              </div>
            </article>
          )
        }}
      </PagedList>
      </section>
      {openJob && <JobDetailsDialog job={openJob} onClose={() => setOpenJob(null)}>
        <AdminJobSubmitter key={openJob.id} jobId={openJob.id} />
      </JobDetailsDialog>}
    </main>
  )
}
