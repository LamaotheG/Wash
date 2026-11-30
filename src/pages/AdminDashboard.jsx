import ApplicationIdentity from '../components/ApplicationIdentity'
import headerPhoto from '../assets/admin-cleaner-interview.jpg'
import AdminPageHeader from '../components/AdminPageHeader'
import { useCallback, useState } from 'react'
import { loadApplicationsPage, reviewCleanerApplication } from '../lib/cleanerApplications'
import { useVisibleRefresh } from '../lib/useVisibleRefresh'
import PagedList from '../components/PagedList'

export default function AdminDashboard() {
  const [revision, setRevision] = useState(0)
  const [busyId, setBusyId] = useState('')
  const [errorMessage, setErrorMessage] = useState('')
  const [message, setMessage] = useState('')

  const refreshApplications = useCallback(() => setRevision(value => value + 1), [])
  useVisibleRefresh(refreshApplications, !busyId)

  async function reviewApplication(application, decision) {
    setBusyId(application.user_id)
    setErrorMessage('')
    setMessage('')
    const { data, error } = await reviewCleanerApplication(application, decision)
    setBusyId('')
    if (error) setErrorMessage(error.message)
    else setMessage(`Application ${data}.`)
    refreshApplications()
  }

  return (
    <main className="adminWorkspace adminPage">
      <AdminPageHeader title="Cleaner applications" photo={headerPhoto}>
        Review cleaner experience and service areas, then decide who can accept jobs.
      </AdminPageHeader>
      <section className="card adminQueue" aria-labelledby="applications-heading">
      <div className="adminQueueToolbar">
        <h2 id="applications-heading">Application queue</h2>
        <button type="button" className="signOut" onClick={refreshApplications} disabled={Boolean(busyId)}>Refresh applications</button>
      </div>
      {message && <p className="authMessage" role="status">{message}</p>}
      {errorMessage && <p className="authError" role="alert">{errorMessage}</p>}
      <PagedList label="cleaner applications" empty="No cleaner applications yet." loadPage={loadApplicationsPage} revision={revision} keepRowsOnRefresh>
        {(application) => <article className="applicationItem" key={application.user_id}>
          <div className="applicationDetails">
            <div className="adminRowTitle">
              <h3>{application.full_name || 'Name not provided'}</h3>
              <span className="adminStatus" data-status={application.approval_status}>{application.approval_status}</span>
            </div>
            <dl className="adminApplicantFacts">
              <div><dt>Service area</dt><dd>{application.service_area || 'Not specified'}</dd></div>
              <div><dt>Phone</dt><dd>{application.phone || 'Not provided'}</dd></div>
              <div><dt>Experience</dt><dd>{application.bio || 'No experience details provided.'}</dd></div>
            </dl>
            <ApplicationIdentity applicantId={application.user_id} />
            <details className="adminIdentifier"><summary>Applicant ID</summary><code>{application.user_id}</code></details>
          </div>
          <div className="applicationActions">
            <button type="button" className="approveButton" disabled={Boolean(busyId) || application.approval_status === 'approved'} onClick={() => reviewApplication(application, 'approved')}>{busyId === application.user_id ? 'Saving…' : 'Approve'}</button>
            <button type="button" className="rejectButton" disabled={Boolean(busyId) || application.approval_status === 'rejected'} onClick={() => reviewApplication(application, 'rejected')}>Reject</button>
          </div>
        </article>}
      </PagedList>
      </section>
    </main>
  )
}
