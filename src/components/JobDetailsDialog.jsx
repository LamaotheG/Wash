import { jobScheduleLabel } from '../lib/jobSchedule'
import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { loadJobMedia } from '../lib/jobMedia'
import { isMissingJobReviewSchema, jobReviewSetupMessage } from '../lib/jobReviewSchema'
import './JobDetailsDialog.css'

const serviceNames = { normal: 'Normal cleaning', toilet: 'Toilet cleaning', deep: 'Deep cleaning + sofa' }

export default function JobDetailsDialog({ job, onClose, children, showMedia = true }) {
  const dialog = useRef(null)
  const [attempt, setAttempt] = useState(0)
  const [result, setResult] = useState(null)
  const current = result?.jobId === job.id && result.attempt === attempt ? result : null

  useLayoutEffect(() => {
    const element = dialog.current
    element.showModal()
    return () => element.close()
  }, [])

  useEffect(() => {
    if (!showMedia) return
    const controller = new AbortController()
    loadJobMedia(job.id, controller.signal)
      .then(files => {
        if (!controller.signal.aborted) setResult({ jobId: job.id, attempt, files })
      })
      .catch(error => {
        if (!controller.signal.aborted) {
          setResult({ jobId: job.id, attempt, error: isMissingJobReviewSchema(error) ? jobReviewSetupMessage : 'Could not load the attachments.' })
        }
      })
    return () => controller.abort()
  }, [job.id, attempt, showMedia])

  function close() {
    dialog.current.close()
    onClose()
  }

  const { address } = job
  const location = address ? [address.address_line_1, address.address_line_2,
    [address.postcode, address.city].filter(Boolean).join(' ')].filter(Boolean).join(', ') : job.city || 'Area not specified'

  return (
    <dialog ref={dialog} className="profileDialog jobDetailsDialog" aria-labelledby="job-details-title"
      onCancel={event => { event.preventDefault(); close() }}>
      <div className="profileDialogHeader">
        <h2 id="job-details-title">{serviceNames[job.service_type] ?? job.service_type}</h2>
        <button type="button" className="signOut" onClick={close}>Close</button>
      </div>
      <dl className="jobDetailsFacts">
        <div><dt>{address ? 'Address' : 'Area'}</dt><dd>{location}</dd></div>
        <div><dt>Floor area</dt><dd>{job.floor_area_sqm} m²</dd></div>
        <div><dt>Duration</dt><dd>{job.requested_duration_minutes} min</dd></div>
        <div><dt>Cleaners requested</dt><dd>{job.requested_cleaner_count}</dd></div>
        <div><dt>Schedule</dt><dd>{jobScheduleLabel(job.requested_start_at)}</dd></div>
      </dl>
      {children}
      {showMedia && <section aria-label="Job photos and videos">
        <h3>Photos and videos</h3>
        {!current && <p className="historyMessage" role="status">Loading attachments…</p>}
        {current?.error && <p className="authError" role="alert">{current.error}</p>}
        {current?.files?.length === 0 && <p className="historyMessage">No photos or videos were attached.</p>}
        {current?.files?.length > 0 && <ul className="jobMediaGrid">
          {current.files.map(file => <JobMediaItem key={file.object_path} file={file} />)}
        </ul>}
        {(current?.error || current?.files?.length > 0) && <button type="button" className="signOut" onClick={() => setAttempt(value => value + 1)}>
          {current.error ? 'Try again' : 'Reload media'}
        </button>}
      </section>}
    </dialog>
  )
}

function JobMediaItem({ file }) {
  const [failed, setFailed] = useState(false)

  return (
    <li>
      {file.url && !failed && (file.kind === 'video'
        ? <video src={file.url} controls playsInline preload="none" aria-label={file.name} onError={() => setFailed(true)} />
        : <img src={file.url} alt={file.name} decoding="async" loading="lazy" onError={() => setFailed(true)} />)}
      <p>{file.name}</p>
      {(!file.url || failed) && <p className="help">Could not preview this file. Reload the media or try a browser that supports this format.</p>}
    </li>
  )
}
