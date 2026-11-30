import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'

export default function ApplicationIdentity({ applicantId }) {
  const [open, setOpen] = useState(false)
  return <details className="adminIdentifier" onToggle={e => setOpen(e.currentTarget.open)}>
    <summary>Identity details</summary>
    {open && <IdentityDetails applicantId={applicantId} />}
  </details>
}

function IdentityDetails({ applicantId }) {
  const [result, setResult] = useState(null)
  useEffect(() => {
    const controller = new AbortController()
    supabase.rpc('read_cleaner_application_identity', { p_applicant: applicantId })
      .abortSignal(controller.signal).then(response => {
        if (!controller.signal.aborted) setResult(response)
      })
    return () => controller.abort()
  }, [applicantId])
  if (!result) return <p role="status">Loading identity details…</p>
  if (result.error) return <p role="alert">Could not load identity details. Close and reopen to retry.</p>
  if (!result.data) return <p>No identity details supplied.</p>
  const { fullName, studentId, cardPhoto, profilePhoto, ic, address, selfie } = result.data
  if (studentId) return <dl className="adminApplicantFacts">
    <div><dt>Full name</dt><dd>{fullName}</dd></div>
    <div><dt>Student ID</dt><dd>{studentId}</dd></div>
    <div><dt>Profile picture</dt><dd>{profilePhoto ? <img width="144" src={'data:image/jpeg;base64,' + profilePhoto} alt="Applicant profile picture" /> : 'Not provided'}</dd></div>
    <div><dt>Student card photo</dt><dd><img width="480" src={'data:image/jpeg;base64,' + cardPhoto} alt="Applicant’s student card" /></dd></div>
  </dl>
  return <dl className="adminApplicantFacts">
    <div><dt>IC number</dt><dd>{ic || 'Not provided'}</dd></div>
    <div><dt>Home address</dt><dd>{address || 'Not provided'}</dd></div>
    <div><dt>Selfie</dt><dd>{selfie ? <img width="192" src={'data:image/jpeg;base64,' + selfie} alt="Applicant selfie" /> : 'Not provided'}</dd></div>
  </dl>
}
