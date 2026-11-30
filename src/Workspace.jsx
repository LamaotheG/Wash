import { lazy, Suspense, useEffect, useLayoutEffect, useRef, useState, useTransition } from 'react'
import { readTabDraft, writeTabDraft } from './lib/tabDraft'
import { createCleaningRequest } from './lib/request'
import { isFutureJobSchedule, jobScheduleLabel } from './lib/jobSchedule'
import { supabase } from './lib/supabase'
import CustomerDashboard from './pages/CustomerDashboard'
import RevealOnScroll from './components/RevealOnScroll'
import WorkspaceNav from './components/WorkspaceNav'
import MediaPreview from './components/MediaPreview'
import AccountProfile from './components/AccountProfile'
import { makePhotoPreview } from './lib/photoPreview'

const CleanerJobs = lazy(() => import('./pages/CleanerJobs'))
const AdminJobs = lazy(() => import('./pages/AdminJobs'))
const AdminDashboard = lazy(() => import('./pages/AdminDashboard'))
const maxMediaFiles = 8
const videoSizeLimit = 5_000_000

function mediaKind(file) {
  if (file.type.startsWith('image/')) return 'photo'
  if (file.type.startsWith('video/')) return 'video'
  if (file.type && file.type !== 'application/octet-stream') return null
  if (/\.(jpe?g|png|webp|avif|heic|heif|gif|bmp|svg|tiff?)$/i.test(file.name)) return 'photo'
  if (/\.(mp4|m4v|mov|webm|ogv|3gp|avi|mkv|mpe?g)$/i.test(file.name)) return 'video'
  return null
}

const services = {
  normal: { name: 'Normal Cleaning', icon: '🧹', description: 'Routine room and home cleaning.', times: [30, 60, 90, 120], small: 50, standard: 40 },
  toilet: { name: 'Toilet Cleaning', icon: '🫧', description: 'Focused bathroom and toilet care.', times: [30, 60, 90, 120], small: 70, standard: 50 },
  deep: { name: 'Deep Cleaning + Sofa', icon: '🛋️', description: 'Detailed cleaning with sofa care.', times: [60, 90, 120], small: 80, standard: 60 },
}
const sizeBands = [
  { label: 'Up to 20 m²', min: 0, max: 20 },
  { label: '21–50 m²', min: 21, max: 50 },
  { label: '51–100 m²', min: 51, max: 100 },
  { label: '101–150 m²', min: 101, max: 150 },
  { label: '151–200 m²', min: 151, max: 200 },
  { label: '201–250 m²', min: 201, max: 250 },
  { label: 'Over 250 m²', min: 251, max: Number.POSITIVE_INFINITY },
]

function CardHeading({ number, title, detail }) {
  return <div className="titleRow"><div className="step">{number}</div><div><h2>{title}</h2><p>{detail}</p></div></div>
}

export default function Workspace({ user }) {
  const draftKey = `wash:booking:${user.id}`
  const [initialDraft] = useState(() => readTabDraft(draftKey))
  const [cleanerDraft, setCleanerDraft] = useState(null)
  const [address, setAddress] = useState(initialDraft.address ?? '')
  const [addressLine2, setAddressLine2] = useState(initialDraft.addressLine2 ?? '')
  const [postcode, setPostcode] = useState(initialDraft.postcode ?? '')
  const [addressCity, setAddressCity] = useState(initialDraft.addressCity ?? '')
  const [scheduledDate, setScheduledDate] = useState(initialDraft.scheduledDate ?? '')
  const [scheduledTime, setScheduledTime] = useState(initialDraft.scheduledTime ?? '')
  const [service, setService] = useState(initialDraft.service ?? '')
  const [floorAreaSqm, setFloorAreaSqm] = useState(initialDraft.floorAreaSqm ?? '')
  const [minutes, setMinutes] = useState(initialDraft.minutes ?? 0)
  const [customMinutes, setCustomMinutes] = useState(initialDraft.customMinutes ?? '')
  const [cleaners, setCleaners] = useState(initialDraft.cleaners ?? 0)
  const [media, setMedia] = useState([])
  const [mediaBusy, setMediaBusy] = useState(false)
  const [mediaMessage, setMediaMessage] = useState(initialDraft.hadMedia ? 'Your booking details were restored. Please add your photos or videos again before submitting.' : '')
  const [notice, setNotice] = useState('')
  const [saving, setSaving] = useState(false)
  const [signingOut, setSigningOut] = useState(false)
  const [signOutError, setSignOutError] = useState('')
  const [historyRefresh, setHistoryRefresh] = useState(0)
  const [activeTab, setActiveTab] = useState(null)
  const [switching, startTabTransition] = useTransition()
  const previousTab = useRef(activeTab)
  const [accountRole, setAccountRole] = useState(null)
  const [roleAttempt, setRoleAttempt] = useState(0)
  const [roleError, setRoleError] = useState(false)
  const userId = user.id
  const role = accountRole?.userId === userId ? accountRole?.role : null
  const isAdmin = role === 'admin'
  const signupIntent = accountRole?.signupIntent ?? user.user_metadata?.signup_intent
  const defaultTab = isAdmin || signupIntent === 'cleaner' ? 'cleaner' : 'customer'
  const unavailableTab = (isAdmin && activeTab === 'customer') || (!isAdmin && activeTab === 'admin')
  const workspaceTab = unavailableTab ? defaultTab : activeTab ?? defaultTab

  const customDuration = Number(customMinutes)
  const validCustomDuration = customDuration >= 150 && customDuration <= 1440 && customDuration % 30 === 0
  const duration = customMinutes ? (validCustomDuration ? customDuration : 0) : minutes
  const area = Number(floorAreaSqm)
  const size = area > 0 ? sizeBands.find((band) => area <= band.max)?.label || '' : ''
  const rate = service && size ? (area <= 20 ? services[service].small : services[service].standard) : 0
  const perCleaner = duration ? Math.round(rate * duration / 30) : 0
  const total = perCleaner * cleaners
  const scheduledStart = scheduledDate && scheduledTime
    ? new Date(`${scheduledDate}T${scheduledTime}:00+08:00`)
    : null
  const ready = Boolean(address.trim() && postcode.trim() && addressCity.trim() && scheduledStart && Number.isFinite(scheduledStart.getTime()) && service && Number.isInteger(area) && area > 0 && duration && cleaners)
  const mediaInput = useRef(null)
  const mediaSelection = useRef(0)
  const submissionKey = `${draftKey}:submission`
  const [initialSubmission] = useState(() => readTabDraft(submissionKey))
  const submission = useRef(initialSubmission)
  const [needsAttachments, setNeedsAttachments] = useState(Boolean(initialDraft.hadMedia))
  const submitInFlight = useRef(false)

  useEffect(() => {
    const draft = { address, addressLine2, postcode, addressCity, scheduledDate, scheduledTime, service, floorAreaSqm, minutes, customMinutes, cleaners, hadMedia: needsAttachments || media.length > 0 }
    writeTabDraft(draftKey, Object.values(draft).some(Boolean) ? draft : null)
  }, [draftKey, address, addressLine2, postcode, addressCity, scheduledDate, scheduledTime, service, floorAreaSqm, minutes, customMinutes, cleaners, media.length, needsAttachments])

  useEffect(() => {
    if (!saving && !mediaBusy && !media.length && !cleanerDraft?.studentId && !cleanerDraft?.cardPhoto && !cleanerDraft?.profilePhoto) return
    function warnBeforeReload(event) {
      event.preventDefault()
      event.returnValue = true
    }
    window.addEventListener('beforeunload', warnBeforeReload)
    return () => window.removeEventListener('beforeunload', warnBeforeReload)
  }, [saving, mediaBusy, media.length, cleanerDraft])

  useEffect(() => () => { mediaSelection.current += 1 }, [])

  async function chooseMedia(event) {
    const files = Array.from(event.target.files ?? [])
    event.target.value = ''
    if (!files.length || mediaBusy) return

    const candidates = []
    const messages = new Set()
    for (const file of files) {
      const kind = mediaKind(file)
      if (!kind || !file.size) messages.add('Choose a photo or video file with content.')
      else if (kind === 'video' && file.size >= videoSizeLimit) messages.add('Videos must be under 5 MB each.')
      else if (media.length + candidates.length >= maxMediaFiles) messages.add('You can add up to 8 files. Remove one to make room.')
      else candidates.push({ file, kind })
    }
    setMediaMessage([...messages].join(' '))
    if (!candidates.length) return

    const selection = ++mediaSelection.current
    setMediaBusy(true)
    try {
      // Decode one photo at a time to limit peak memory on phones.
      for (const [index, { file, kind }] of candidates.entries()) {
        const blob = kind === 'photo' ? await makePhotoPreview(file) : file
        if (selection !== mediaSelection.current) return
        const item = { id: `${selection}-${index}`, kind, name: file.name, blob, file }
        setMedia((previous) => [...previous, item])
        setNeedsAttachments(false)
      }
    } finally {
      if (selection === mediaSelection.current) setMediaBusy(false)
    }
  }

  function removeMedia(id) {
    setMedia((previous) => previous.filter((item) => item.id !== id))
    setMediaMessage('')
  }

  useEffect(() => {
    if (!userId) return
    const controller = new AbortController()
    function readProfile(columns) {
      return supabase.from('profiles').select(columns).eq('id', userId).abortSignal(controller.signal).single()
    }
    async function loadProfile() {
      let result = await readProfile('role, signup_intent')
      if (!controller.signal.aborted && result.error?.code === '42703') result = await readProfile('role')
      if (controller.signal.aborted) return
      setRoleError(Boolean(result.error))
      if (!result.error) setAccountRole({ userId, role: result.data.role, signupIntent: result.data.signup_intent })
    }
    loadProfile()
    return () => controller.abort()
  }, [userId, roleAttempt])

  useLayoutEffect(() => {
    if (previousTab.current !== workspaceTab) {
      window.scrollTo({ top: 0, behavior: 'instant' })
      previousTab.current = workspaceTab
    }
  }, [workspaceTab])

  function switchWorkspace(nextTab) {
    startTabTransition(() => setActiveTab(nextTab))
  }

  function chooseService(id) {
    if (id === service) return
    setService(id)
    if (!services[id].times.includes(minutes)) setMinutes(0)
    if (id === 'deep') setCustomMinutes('')
    setNotice('')
  }

  async function signOut() {
    if (signingOut) return
    setSigningOut(true)
    setSignOutError('')
    try {
      const { error } = await supabase.auth.signOut({ scope: 'local' })
      if (error) throw error
    } catch {
      setSignOutError('Could not sign out. Please try again.')
    } finally {
      setSigningOut(false)
    }
  }

  async function submitBooking(event) {
    event.preventDefault()
    if (submitInFlight.current || mediaBusy) return
    const missingField = [
      [!address.trim(), 'location', 'Enter the street address.'],
      [!postcode.trim(), 'postcode', 'Enter the postcode.'],
      [!addressCity.trim(), 'city', 'Enter the city.'],
      [!scheduledDate, 'cleaning-date', 'Choose a cleaning date.'],
      [!scheduledTime || !scheduledStart || !isFutureJobSchedule(scheduledStart), 'cleaning-start', 'Choose a cleaning date and time in the future.'],
      [!service, 'booking-service-normal', 'Choose a cleaning service.'],
      [!Number.isInteger(area) || area <= 0, 'floorArea', 'Enter a whole number greater than zero for the floor area.'],
      [!duration, customMinutes ? 'custom-duration' : 'booking-duration-first', 'Choose a valid cleaning duration.'],
      [!cleaners, 'booking-cleaners-1', 'Choose the number of cleaners.'],
      [needsAttachments, 'booking-add-media', 'Add your files again or choose to continue without attachments.'],
    ].find(([missing]) => missing)
    if (missingField) {
      document.getElementById(missingField[1])?.focus()
      setNotice(missingField[2])
      return
    }
    if (!ready) return
    submitInFlight.current = true
    setSaving(true)
    setNotice('')
    try {
      const request = {
        serviceType: service,
        floorAreaSqm: area,
        durationMinutes: duration,
        cleanerCount: cleaners,
        requestedStartAt: scheduledStart.toISOString(),
        city: addressCity.trim(),
        addressLine1: address.trim(),
        addressLine2: addressLine2.trim(),
        postcode: postcode.trim(),
        addressCity: addressCity.trim(),
      }
      const signature = JSON.stringify([request, media.map(item => item.id)])
      if (submission.current?.signature !== signature) {
        submission.current = { signature, id: crypto.randomUUID() }
      }
      writeTabDraft(submissionKey, media.length ? null : submission.current)
      const requestId = await createCleaningRequest(request, { userId, submissionId: submission.current.id, media })
      submission.current = null
      writeTabDraft(submissionKey, null)
      writeTabDraft(draftKey, null)
      setAddress('')
      setAddressLine2('')
      setPostcode('')
      setAddressCity('')
      setScheduledDate('')
      setScheduledTime('')
      setService('')
      setFloorAreaSqm('')
      setMinutes(0)
      setCustomMinutes('')
      setCleaners(0)
      setNeedsAttachments(false)
      setMedia([])
      setMediaMessage('')
      setNotice(`Request saved for admin review. Reference ${requestId}.`)
      setHistoryRefresh((value) => value + 1)
    } catch (error) {
      setNotice((error.message || 'Could not save your request.') + ' Your entries are still here. Review the error and try again.')
    } finally {
      submitInFlight.current = false
      setSaving(false)
    }
  }

  return (
    <div className="shell" id="page-top">
      <header className="topbar workspaceHeader">
        <a className="brand brandTop" href="#page-top" aria-label="Wash, back to top">
          <img className="logo" src="/favicon.svg?v=cobalt" alt="" width="44" height="44" /><span className="brandname">Wash</span>
        </a>
        {role && <WorkspaceNav activeTab={workspaceTab} isAdmin={isAdmin} onSelect={switchWorkspace} />}
        <div className="accountActions">
          {role && <AccountProfile user={user} isAdmin={isAdmin} />}
          <button type="button" className="signOut" disabled={signingOut} onClick={signOut}>
            {signingOut ? 'Signing out…' : 'Sign out'}
          </button>
        </div>
      </header>
      {roleError && <p className="authError" role="alert">Could not load your account permissions. <button type="button" className="signOut" onClick={() => setRoleAttempt(value => value + 1)}>Try again</button></p>}
      {signOutError && <p className="authError" role="alert">{signOutError}</p>}
      <div aria-busy={switching}>
      <Suspense fallback={<p className="historyMessage" role="status">Loading workspace…</p>}>
      <div className="workspacePage" key={workspaceTab}>
      {!role ? (!roleError && <p className="historyMessage" role="status">Loading workspace…</p>)
        : workspaceTab === 'admin' ? <AdminDashboard key={userId} /> : workspaceTab === 'cleaner' ? (
        isAdmin ? <AdminJobs /> : <CleanerJobs applicationDraft={cleanerDraft} onApplicationDraft={setCleanerDraft} />
      ) : <>
      <RevealOnScroll as="section" className="hero">
        <h1>Home cleaning that feels effortless.</h1>
        <p>Choose a service and see your estimate before sending a cleaning request.</p>
      </RevealOnScroll>

      <div className="layout">
        <main>
          <form id="cleaning-request-form" noValidate onSubmit={submitBooking} inert={saving}>
          <RevealOnScroll as="section" className="card">
            <CardHeading number="1" title="Location & media" detail="Enter the cleaning address and optionally add photos or videos." />
            <label htmlFor="location">Street address</label><input id="location" type="text" placeholder="House number and street" autoComplete="address-line1" value={address} onChange={(event) => setAddress(event.target.value)} />
            <div className="addressFields"><div><label htmlFor="addressLine2">Unit / apartment (optional)</label><input id="addressLine2" type="text" autoComplete="address-line2" value={addressLine2} onChange={(event) => setAddressLine2(event.target.value)} /></div><div><label htmlFor="postcode">Postcode</label><input id="postcode" type="text" autoComplete="postal-code" value={postcode} onChange={(event) => setPostcode(event.target.value)} /></div><div><label htmlFor="city">City</label><input id="city" type="text" autoComplete="address-level2" value={addressCity} onChange={(event) => setAddressCity(event.target.value)} /></div></div>
            <div className="upload">
              <button id="booking-add-media" type="button" className="signOut" aria-describedby="media-help" disabled={mediaBusy || saving} onClick={() => mediaInput.current?.click()}>
                {mediaBusy ? 'Preparing previews…' : 'Add photos or videos'}
              </button>
              <input ref={mediaInput} type="file" accept="image/*,video/*" multiple onChange={chooseMedia} hidden />
              <p id="media-help" className="help">Up to 8 files. Admins can review uploads. Your cleaner can view them after you confirm the booking. Videos must be under 5 MB.</p>
              {mediaMessage && <p className="authError" role="status">{mediaMessage}</p>}
              {needsAttachments && <button type="button" className="signOut" onClick={() => { setNeedsAttachments(false); setMediaMessage(''); setNotice('') }}>Continue without attachments</button>}
              {media.length > 0 && <ul className="previewGrid" aria-label="Selected photos and videos">
                {media.map((item) => <MediaPreview key={item.id} item={item} onRemove={removeMedia} disabled={saving} />)}
              </ul>}
            </div>
          </RevealOnScroll>

          <RevealOnScroll as="section" className="card">
            <CardHeading number="2" title="Schedule" detail="Choose when the cleaning should start. Times are in Malaysia time." />
            <div className="bookingSchedule">
              <label>Cleaning date<input id="cleaning-date" required type="date" value={scheduledDate} onChange={event => setScheduledDate(event.target.value)} /></label>
              <label>Start time<input id="cleaning-start" required type="time" value={scheduledTime} onChange={event => setScheduledTime(event.target.value)} /></label>
            </div>
          </RevealOnScroll>

          <RevealOnScroll as="section" className="card">
            <CardHeading number="3" title="Choose a service" detail="Select the cleaning service you need." />
            <div className="services">{Object.entries(services).map(([id, item]) => <button id={`booking-service-${id}`} type="button" aria-pressed={service === id} className={`service ${service === id ? 'active' : ''}`} key={id} onClick={() => chooseService(id)}><div className="icon">{item.icon}</div><strong>{item.name}</strong><small>{item.description}</small></button>)}</div>
          </RevealOnScroll>

          <RevealOnScroll as="section" className={`card ${!service ? 'locked' : ''}`}>
            <CardHeading number="4" title="Place size" detail="Enter the floor area in square metres (m²)." />
            <label htmlFor="floorArea">Floor area (m²)</label><input id="floorArea" disabled={!service} type="number" min="1" step="1" placeholder="e.g. 85" value={floorAreaSqm} onChange={(event) => { setFloorAreaSqm(event.target.value); setNotice('') }} />
            <p className="help areaHint">{size ? `Size range: ${size}.` : 'Enter a number greater than zero.'} The estimate currently uses the small-area rate up to 20 m² and the standard rate above that.</p>
          </RevealOnScroll>

          <RevealOnScroll as="section" className={`card ${!size ? 'locked' : ''}`}>
            <CardHeading number="5" title="Cleaning time" detail="Choose a duration. The displayed rate is per cleaner." />
            <div className="options">{service && services[service].times.map((item, index) => <button id={index === 0 ? 'booking-duration-first' : undefined} type="button" disabled={!size} aria-pressed={minutes === item && !customMinutes} className={`option ${minutes === item && !customMinutes ? 'active' : ''}`} key={item} onClick={() => { setMinutes(item); setCustomMinutes(''); setNotice('') }}><span className="left"><span className="radio" /><strong>{item} mins</strong></span><span className="pill">RM {Math.round(rate * item / 30)} / cleaner</span></button>)}</div>
            {(service === 'normal' || service === 'toilet') && <div className="customRow"><input id="custom-duration" disabled={!size} aria-label="Custom duration in minutes" aria-describedby="custom-duration-help" type="number" min="150" max="1440" step="30" placeholder="e.g. 150 minutes" value={customMinutes} onChange={(event) => setCustomMinutes(event.target.value)} aria-invalid={Boolean(customMinutes && !validCustomDuration)} /><span id="custom-duration-help" className="help">150–1,440 minutes, in 30-minute increments</span></div>}
          </RevealOnScroll>

          <RevealOnScroll as="section" className={`card ${!duration ? 'locked' : ''}`}>
            <CardHeading number="6" title="Number of cleaners" detail="Your total is the time price multiplied by the number of cleaners." />
            <div className="cleaners">{[1, 2, 3, 4].map((number) => <button id={`booking-cleaners-${number}`} type="button" disabled={!duration} aria-pressed={cleaners === number} className={`cleanerBtn ${cleaners === number ? 'active' : ''}`} key={number} onClick={() => { setCleaners(number); setNotice('') }}><b>{number}</b><span>{number === 1 ? 'cleaner' : 'cleaners'}</span></button>)}</div>
          </RevealOnScroll>
          </form>
        </main>

        <RevealOnScroll as="aside" className="card summary">
          <div className="totalBox"><div className="eyebrow">Estimated total</div><div className="total">RM {total}</div><div className="calc">{total ? `RM ${perCleaner} per cleaner × ${cleaners} ${cleaners === 1 ? 'cleaner' : 'cleaners'} = RM ${total}` : 'Complete the booking details to see your estimate.'}</div></div>
          <div className="sum">
            <div className="sumline"><span>Location</span><b>{addressCity.trim() || 'Not set'}</b></div><div className="sumline"><span>Schedule</span><b>{scheduledStart && Number.isFinite(scheduledStart.getTime()) ? jobScheduleLabel(scheduledStart) : 'Not set'}</b></div><div className="sumline"><span>Service</span><b>{service ? services[service].name : 'Not selected'}</b></div><div className="sumline"><span>Size</span><b>{floorAreaSqm ? `${floorAreaSqm} m²` : 'Not selected'}</b></div><div className="sumline"><span>Time</span><b>{duration ? `${duration} mins` : 'Not selected'}</b></div><div className="sumline"><span>Cleaners</span><b>{cleaners ? `${cleaners} ${cleaners === 1 ? 'cleaner' : 'cleaners'}` : 'Not selected'}</b></div><div className="sumline"><span>Media</span><b>{media.length} {media.length === 1 ? 'file' : 'files'} selected</b></div>
          </div>
          <button type="submit" form="cleaning-request-form" className="checkout" disabled={saving || mediaBusy}>{saving ? 'Saving request…' : 'Submit cleaning request'}</button>
          <div className="micro">Wash reviews your request before publishing it to the cleaner job board.</div>
          {notice && (notice.startsWith('Request saved')
            ? <div className="status" role="status">{notice} <a href="#cleaning-requests">View your requests</a></div>
            : <div className="authError" role="alert">{notice}</div>)}
        </RevealOnScroll>
      </div>
      <CustomerDashboard key={userId} customerId={userId} refreshKey={historyRefresh} />
      </>}
      </div>
      </Suspense>
      <footer>Wash · Cleaning Service Marketplace</footer>
      </div>
    </div>
  )
}

